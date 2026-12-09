import AppKit
import QuartzCore

final class ResourceRuleRow: NSStackView, NotificationProviderRowContent {
    let heading: SettingsRowView
    let slider: QuotaColorThresholdSlider?
    let balanceFields: BalanceThresholdFields?
    let restoreButton: NSButton
    private let currentBalance = notificationLabel("")
    private let explanation = notificationLabel("", wraps: true)
    private let kind: BalanceNotificationResourceKind
    private let unit: String?
    private var currentDetail: NSAttributedString?
    private var canRestore = false
    private var editingEnabled = true
    var pendingEdits = 0

    var onChange: ((Double, Double) -> Void)?
    var onRestore: (() -> Void)?

    init(title: String, searchID: LocalizationKey? = nil, kind: BalanceNotificationResourceKind, unit: String?,
         isInsideProviderCard: Bool = false) {
        self.kind = kind
        self.unit = unit
        restoreButton = NSButton(title: DashboardSettingsFormattedCopy.restoreDefaultsTitle(), target: nil, action: nil)
        DashboardMenuPage.configureQuotaColorResetButton(restoreButton)
        let titleFont = NSFont.systemFont(ofSize: isInsideProviderCard ? 13 : 14, weight: .semibold)
        if kind == .quotaPercent {
            slider = QuotaColorThresholdSlider(configuration: .default)
            slider?.allowsZeroBoundaries = true
            balanceFields = nil
            heading = SettingsRowView(
                title: title, accessoryView: restoreButton, minimumHeight: 25,
                bottomPadding: 0, alignAccessoryWithTitle: true, titleFont: titleFont
            )
        } else {
            slider = nil
            balanceFields = BalanceThresholdFields(unit: unit)
            heading = SettingsRowView(title: title, titleAccessory: currentBalance, accessoryView: restoreButton,
                                      minimumHeight: 25, bottomPadding: 4, alignAccessoryWithTitle: true, titleFont: titleFont)
        }

        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        heading.settingsSearchID = searchID?.rawValue
        addArrangedSubview(heading)
        heading.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        if let slider {
            let body = NSStackView(views: [slider, explanation])
            body.orientation = .vertical
            body.alignment = .leading
            body.edgeInsets = NSEdgeInsets(top: 0, left: SettingsRowView.horizontalPadding,
                                          bottom: SettingsRowView.verticalPadding, right: SettingsRowView.horizontalPadding)
            body.spacing = 5
            explanation.font = .systemFont(ofSize: 12)
            explanation.textColor = .secondaryLabelColor
            addArrangedSubview(body)
            body.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            slider.widthAnchor.constraint(equalTo: widthAnchor, constant: -2 * SettingsRowView.horizontalPadding).isActive = true
            explanation.widthAnchor.constraint(equalTo: slider.widthAnchor).isActive = true
            slider.onChange = { [weak self] values in
                self?.change(first: Double(values.yellowUpperBound), second: Double(values.redUpperBound))
            }
        }
        if let balanceFields {
            currentBalance.textColor = .secondaryLabelColor
            currentBalance.font = .systemFont(ofSize: 12)
            let body = NSStackView(views: [balanceFields])
            body.orientation = .vertical
            body.edgeInsets = NSEdgeInsets(top: 0, left: SettingsRowView.horizontalPadding,
                                          bottom: SettingsRowView.verticalPadding, right: SettingsRowView.horizontalPadding)
            addArrangedSubview(body)
            body.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            balanceFields.widthAnchor.constraint(equalTo: widthAnchor,
                                                  constant: -2 * SettingsRowView.horizontalPadding).isActive = true
        }
        balanceFields?.onChange = { [weak self] first, second in self?.change(first: first, second: second) }
        restoreButton.target = self
        restoreButton.action = #selector(restore)
        restoreButton.setAccessibilityLabel("\(title), \(restoreButton.title)")
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(first: Double, second: Double, current: Double? = nil, detail: NSAttributedString? = nil, canRestore: Bool) {
        if let slider {
            if pendingEdits == 0 {
                slider.configuration = QuotaProgressColorConfiguration(
                    enabledColors: [.red, .yellow, .green], redUpperBound: Int(second), orangeUpperBound: 0,
                    yellowUpperBound: Int(first)
                )
            }
            let marker = current.map { Int($0.rounded()) }
            if slider.currentValueMarker != marker { slider.currentValueMarker = marker }
        }
        guard pendingEdits == 0 else { return }
        balanceFields?.apply(first: first, second: second, unit: unit)
        currentBalance.stringValue = detail?.string ?? ""
        if kind == .balance { heading.invalidateAfterContentChange() }
        currentDetail = detail
        setRestoreAvailable(canRestore)
        updateCopy(first: first, second: second)
    }

    func setRestoreAvailable(_ available: Bool) {
        canRestore = available
        restoreButton.isEnabled = editingEnabled && available
    }

    func setProviderRowEnabled(_ enabled: Bool) {
        editingEnabled = enabled
        slider?.setEditingEnabled(enabled)
        slider?.alphaValue = 1
        balanceFields?.setProviderRowEnabled(enabled)
        restoreButton.isEnabled = enabled && canRestore
    }

    private func change(first: Double, second: Double) {
        guard editingEnabled else { return }
        updateCopy(first: first, second: second)
        onChange?(first, second)
    }

    @objc private func restore() { onRestore?() }

    private func updateCopy(first: Double, second: Double) {
        guard kind == .quotaPercent else { return }
        if first > 0 && second > 0 {
            explanation.stringValue = tr("notifications.quota_twice", arguments: [Self.percent(first), Self.percent(second)])
        } else if first > 0 || second > 0 {
            explanation.stringValue = tr("notifications.quota_once", arguments: [Self.percent(max(first, second))])
        } else {
            explanation.stringValue = tr("notifications.component.none")
        }
        let detail = currentDetail ?? NSAttributedString(string: "")
        if heading.detailLabel.attributedStringValue != detail {
            if heading.detailLabel.stringValue != detail.string {
                heading.updateDetail(detail.string)
            }
            heading.detailLabel.attributedStringValue = detail
            heading.invalidateAfterContentChange()
        }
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
