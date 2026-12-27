import AppKit
import QuartzCore

final class ResourceRuleRow: NSStackView, NotificationProviderRowContent {
    /// How far "Remind" and "Remind again" sit inside the title above them, for sliders and amounts alike.
    static let indent: CGFloat = 18

    let heading: SettingsRowView
    let quotaSliders: QuotaThresholdSliders?
    let balanceFields: BalanceThresholdFields?
    let restoreButton: NSButton
    private let current = notificationLabel("", wraps: true)
    private let limitSamples: [NSTextField]
    private let minimumTitleHeight: NSLayoutConstraint
    private var measuredWidth: CGFloat = 0
    private let unit: String?
    private var currentText = ""
    private var limitTimer: Timer?
    private var showLimitElsewhere: ((String?) -> Void)?
    private var editingEnabled = true
    private let body: NSStackView
    var pendingEdits = 0

    var onChange: ((Double, Double) -> Void)?
    var onRestore: (() -> Void)?

    init(title: String, searchID: LocalizationKey? = nil, kind: BalanceNotificationResourceKind, unit: String?) {
        self.unit = unit
        restoreButton = NSButton(title: DashboardSettingsFormattedCopy.restoreDefaultsTitle(), target: nil, action: nil)
        DashboardMenuPage.configureQuotaColorResetButton(restoreButton)
        // It resets one item, so it stays below the buttons that act on a whole section.
        restoreButton.controlSize = .small
        // The slot keeps the title and controls stationary when the button disappears.
        let slot = NSView()
        slot.addSubview(restoreButton)
        restoreButton.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            restoreButton.topAnchor.constraint(equalTo: slot.topAnchor),
            restoreButton.bottomAnchor.constraint(equalTo: slot.bottomAnchor),
            restoreButton.leadingAnchor.constraint(equalTo: slot.leadingAnchor),
            restoreButton.trailingAnchor.constraint(equalTo: slot.trailingAnchor)
        ])
        current.font = .systemFont(ofSize: 12)
        current.textColor = .secondaryLabelColor
        heading = SettingsRowView(title: title, titleAccessory: current, accessoryView: slot,
                                  minimumHeight: 25, allowsCompactHeight: true,
                                  bottomPadding: kind == .balance ? 7 : 4, alignAccessoryWithTitle: true)
        // Balance rows explain their limits in place, beside the amount.
        let keys = kind == .quotaPercent
            ? ["notifications.component.firstMustExceedPercent", "notifications.component.secondMustBeLowerPercent"] : []
        limitSamples = keys.map { key in
            let label = notificationLabel(tr(key, arguments: ["100%"]), wraps: true)
            label.font = .systemFont(ofSize: 12)
            return label
        }
        minimumTitleHeight = heading.titleHeaderStack.heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        minimumTitleHeight.isActive = true
        let editor: NSView
        switch kind {
        case .quotaPercent:
            let sliders = QuotaThresholdSliders(title: title)
            editor = sliders
            quotaSliders = sliders
            balanceFields = nil
        case .balance:
            let fields = BalanceThresholdFields(unit: unit)
            editor = fields
            balanceFields = fields
            quotaSliders = nil
        }
        body = NSStackView(views: [editor])
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        heading.settingsSearchID = searchID?.rawValue
        addArrangedSubview(heading)
        heading.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        let inset = SettingsRowView.horizontalPadding
        body.orientation = .vertical
        body.edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: kind == .balance ? 4 : SettingsRowView.verticalPadding, right: inset)
        addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        editor.widthAnchor.constraint(equalTo: widthAnchor, constant: -2 * inset).isActive = true
        let change: (Double, Double) -> Void = { [weak self] first, second in self?.onChange?(first, second) }
        quotaSliders?.onChange = change
        balanceFields?.onChange = change
        quotaSliders?.onLimit = { [weak self] message in self?.showLimit(message) }
        restoreButton.target = self
        restoreButton.action = #selector(restore)
        restoreButton.setAccessibilityLabel("\(title), \(restoreButton.title)")
        setRestoreAvailable(false)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// For a provider whose own summary already names its only resource. Its header takes the restore
    /// button and shows the limits. An empty heading left in place would keep remeasuring itself.
    func removeHeading(showingLimitsWith show: @escaping (String?) -> Void) {
        heading.removeFromSuperview()
        showLimitElsewhere = show
        body.edgeInsets.top = 10
        if balanceFields != nil { body.edgeInsets.bottom = 0 }
    }

    override func layout() {
        guard heading.superview != nil else { super.layout(); return }
        // Allow long translations to wrap beside the title. Reserve the space before tracking starts.
        let available = bounds.width - 2 * SettingsRowView.horizontalPadding - SettingsRowView.contentSpacing
            - restoreButton.fittingSize.width - SettingsRowView.titleAccessorySpacing
        if available > 1, abs(available - measuredWidth) > 0.5 {
            measuredWidth = available
            let titleWidth = heading.titleLabel.cell?.cellSize.width ?? 0
            let width = floor(available - min(titleWidth, available * 0.47))
            current.preferredMaxLayoutWidth = width
            // A wide hint can also push the title onto a second line, so its height counts as well.
            minimumTitleHeight.constant = (limitSamples.map { ($0, width) } + [(heading.titleLabel, available - width)]).map {
                ceil($0.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: $1, height: 1000)).height ?? 0)
            }.max() ?? 0
        }
        super.layout()
    }

    func apply(first: Double, second: Double, detail: String = "", canRestore: Bool) {
        currentText = detail
        if limitTimer == nil { showLimit(nil) }
        guard pendingEdits == 0 else { return }
        quotaSliders?.apply(first: first, second: second)
        balanceFields?.apply(first: first, second: second, unit: unit)
        setRestoreAvailable(canRestore)
    }

    func restoreValues(first: Double, second: Double) {
        quotaSliders?.apply(first: first, second: second)
        balanceFields?.apply(first: first, second: second, unit: unit)
        setRestoreAvailable(false)
    }

    private func showLimit(_ message: String?) {
        limitTimer?.invalidate()
        limitTimer = nil
        showLimitElsewhere?(message)
        let text = message ?? currentText
        if showLimitElsewhere == nil, current.stringValue != text {
            current.stringValue = text
            heading.invalidateAfterContentChange()
        }
        current.textColor = editingEnabled ? (message == nil ? .secondaryLabelColor : .systemOrange) : .disabledControlTextColor
        guard message != nil else { return }
        let timer = Timer(timeInterval: 1.8, repeats: false) { [weak self] _ in self?.showLimit(nil) }
        limitTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func setRestoreAvailable(_ available: Bool) {
        if !available, window?.firstResponder === restoreButton {
            let first: NSView? = quotaSliders?.firstSlider ?? balanceFields?.firstField
            window?.makeFirstResponder(first)
        }
        restoreButton.isEnabled = editingEnabled && available
        guard restoreButton.isHidden == available else { return }
        restoreButton.isHidden = !available
        DashboardKeyViewLoop.invalidate(window)
    }

    func setProviderRowEnabled(_ enabled: Bool) {
        editingEnabled = enabled
        heading.titleLabel.textColor = enabled ? .labelColor : .disabledControlTextColor
        showLimit(nil)
        quotaSliders?.setProviderRowEnabled(enabled)
        balanceFields?.setProviderRowEnabled(enabled)
        restoreButton.isEnabled = enabled && !restoreButton.isHidden
    }

    @objc private func restore() {
        balanceFields?.discardDrafts()
        showLimit(nil)
        onRestore?()
    }

    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    static func balanceSymbol(for unit: String?) -> String {
        switch unit?.uppercased() {
        case nil, "", "$", "USD": "$"
        case "CNY", "RMB", "¥": "¥"
        case "€", "£": unit ?? ""
        default: unit ?? ""
        }
    }

    static func balance(_ value: Double, unit: String?, fixedDecimals: Bool = false) -> String {
        let amount = fixedDecimals || value.rounded() != value ? String(format: "%.2f", value) : String(format: "%.0f", value)
        let symbol = balanceSymbol(for: unit)
        return ["$", "¥", "€", "£"].contains(symbol) ? "\(symbol)\(amount)" : "\(amount) \(symbol)"
    }

    func highlight() {
        wantsLayer = true
        layer?.backgroundColor = NSColor.controlAccentColor.withAlphaComponent(0.18).cgColor
        layer?.cornerRadius = 8
        DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let layer = self?.layer else { return }
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.25)
            layer.backgroundColor = NSColor.clear.cgColor
            CATransaction.commit()
        }
    }
}
