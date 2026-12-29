import AppKit
import QuartzCore

final class ResourceRuleRow: NSStackView, NotificationProviderRowContent {
    /// How far "Remind" and "Remind again" amounts sit inside the title above them.
    static let indent: CGFloat = 18

    let heading: SettingsRowView
    let quotaSliders: QuotaThresholdSliders?
    let balanceFields: BalanceThresholdFields?
    let restoreButton: NSButton
    private let current = notificationLabel("", wraps: true)
    private let minimumTitleHeight: NSLayoutConstraint
    private var measuredWidth: CGFloat = 0
    private let unit: String?
    private var currentText = ""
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
        body.edgeInsets = NSEdgeInsets(top: 0, left: inset, bottom: 4, right: inset)
        addArrangedSubview(body)
        body.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        editor.widthAnchor.constraint(equalTo: widthAnchor, constant: -2 * inset).isActive = true
        let change: (Double, Double) -> Void = { [weak self] first, second in self?.onChange?(first, second) }
        quotaSliders?.onChange = change
        balanceFields?.onChange = change
        restoreButton.target = self
        restoreButton.action = #selector(restore)
        restoreButton.setAccessibilityLabel("\(title), \(restoreButton.title)")
        setRestoreAvailable(false)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    /// For a provider whose own summary already names its only resource. Its header takes the restore
    /// button. An empty heading left in place would keep remeasuring itself.
    func removeHeading() {
        heading.removeFromSuperview()
        body.edgeInsets.top = 10
        if balanceFields != nil { body.edgeInsets.bottom = 0 }
    }

    override func layout() {
        guard heading.superview != nil else { super.layout(); return }
        // Allow long translations to wrap beside the title. Reserve the space up front.
        let available = bounds.width - 2 * SettingsRowView.horizontalPadding - SettingsRowView.contentSpacing
            - restoreButton.fittingSize.width - SettingsRowView.titleAccessorySpacing
        if available > 1, abs(available - measuredWidth) > 0.5 {
            measuredWidth = available
            let titleWidth = heading.titleLabel.cell?.cellSize.width ?? 0
            let width = floor(available - min(titleWidth, available * 0.47))
            current.preferredMaxLayoutWidth = width
            minimumTitleHeight.constant = [(current, width), (heading.titleLabel, available - width)].map {
                ceil($0.cell?.cellSize(forBounds: NSRect(x: 0, y: 0, width: $1, height: 1000)).height ?? 0)
            }.max() ?? 0
        }
        super.layout()
    }

    func apply(first: Double, second: Double, detail: String = "", canRestore: Bool) {
        currentText = detail
        updateCurrentText()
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

    private func updateCurrentText() {
        if heading.superview != nil, current.stringValue != currentText {
            current.stringValue = currentText
            heading.invalidateAfterContentChange()
        }
        current.textColor = editingEnabled ? .secondaryLabelColor : .disabledControlTextColor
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
        updateCurrentText()
        quotaSliders?.setProviderRowEnabled(enabled)
        balanceFields?.setProviderRowEnabled(enabled)
        restoreButton.isEnabled = enabled && !restoreButton.isHidden
    }

    @objc private func restore() {
        balanceFields?.discardDrafts()
        onRestore?()
    }

    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    static func balanceSymbol(for unit: String?) -> String { BalanceNotificationAmount.symbol(for: unit) }

    static func balance(_ value: Double, unit: String?, fixedDecimals: Bool = false) -> String {
        BalanceNotificationAmount.text(value, unit: unit, fixedDecimals: fixedDecimals)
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
