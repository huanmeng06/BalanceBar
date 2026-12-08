import AppKit
import QuartzCore

final class ResourceRuleRow: NSStackView, NotificationProviderRowContent {
    let heading: SettingsRowView
    let slider: QuotaColorThresholdSlider?
    let balanceMenu: BalanceThresholdPopUps?
    let restoreButton: NSButton
    private let explanation = notificationLabel("", wraps: true)
    private let kind: BalanceNotificationResourceKind
    private let unit: String?
    private var currentDetail: NSAttributedString?
    private var canRestore = false
    private var editingEnabled = true
    var pendingEdits = 0

    var onChange: ((Double, Double) -> Void)?
    var onRestore: (() -> Void)?

    init(title: String, searchID: LocalizationKey? = nil, kind: BalanceNotificationResourceKind, unit: String?) {
        self.kind = kind
        self.unit = unit
        restoreButton = NSButton(title: DashboardSettingsFormattedCopy.restoreDefaultsTitle(), target: nil, action: nil)
        DashboardMenuPage.configureQuotaColorResetButton(restoreButton)
        if kind == .quotaPercent {
            slider = QuotaColorThresholdSlider(configuration: .default)
            slider?.allowsZeroBoundaries = true
            balanceMenu = nil
            heading = SettingsRowView(
                title: title, accessoryView: restoreButton, minimumHeight: 25,
                bottomPadding: 0, alignAccessoryWithTitle: true
            )
        } else {
            slider = nil
            let menu = BalanceThresholdPopUps(unit: unit)
            balanceMenu = menu
            let accessory = BalanceRuleAccessory(menu: menu, restore: restoreButton)
            heading = SettingsRowView(title: title, detail: "", accessoryView: accessory)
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
            explanation.font = .systemFont(ofSize: 11)
            explanation.textColor = .secondaryLabelColor
            addArrangedSubview(body)
            body.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
            slider.widthAnchor.constraint(equalTo: widthAnchor, constant: -2 * SettingsRowView.horizontalPadding).isActive = true
            explanation.widthAnchor.constraint(equalTo: slider.widthAnchor).isActive = true
            slider.onChange = { [weak self] values in
                self?.change(first: Double(values.yellowUpperBound), second: Double(values.redUpperBound))
            }
        }
        balanceMenu?.onChange = { [weak self] first, second in self?.change(first: first, second: second) }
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
        balanceMenu?.apply(first: first, second: second, unit: unit)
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
        balanceMenu?.setProviderRowEnabled(enabled)
        restoreButton.isEnabled = enabled && canRestore
    }

    private func change(first: Double, second: Double) {
        guard editingEnabled else { return }
        updateCopy(first: first, second: second)
        onChange?(first, second)
    }

    @objc private func restore() { onRestore?() }

    private func updateCopy(first: Double, second: Double) {
        let value: (Double) -> String = { [kind, unit] amount in
            kind == .quotaPercent ? Self.percent(amount) : Self.balance(amount, unit: unit)
        }
        let summary: String
        if first > 0 && second > 0 {
            summary = tr(kind == .balance ? "notifications.balance_twice" : "notifications.quota_twice",
                         arguments: [value(first), value(second)])
        } else if first > 0 || second > 0 {
            summary = tr(kind == .balance ? "notifications.balance_once" : "notifications.quota_once",
                         arguments: [value(max(first, second))])
        } else {
            summary = tr("notifications.component.none")
        }
        let detail = NSMutableAttributedString(attributedString: currentDetail ?? NSAttributedString(string: ""))
        if kind == .balance {
            if detail.length > 0 { detail.append(NSAttributedString(string: "\n")) }
            detail.append(NSAttributedString(string: summary))
        } else {
            explanation.stringValue = summary
        }
        if heading.detailLabel.attributedStringValue != detail {
            if heading.detailLabel.stringValue != detail.string {
                heading.updateDetail(detail.string)
            }
            heading.detailLabel.attributedStringValue = detail
            heading.invalidateAfterContentChange()
        }
    }

    static func percent(_ value: Double) -> String { "\(Int(value.rounded()))%" }

    static func balance(_ value: Double, unit: String?, fixedDecimals: Bool = false) -> String {
        let amount = fixedDecimals || value.rounded() != value ? String(format: "%.2f", value) : String(format: "%.0f", value)
        switch unit?.uppercased() {
        case nil, "", "$", "USD": return "$\(amount)"
        case "CNY", "RMB", "¥": return "¥\(amount)"
        case "€", "£": return "\(unit ?? "")\(amount)"
        default: return "\(amount) \(unit ?? "")"
        }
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


private final class BalanceRuleAccessory: NSStackView, SettingsRowAccessoryLayout {
    private let balanceControls: BalanceThresholdPopUps
    private let restore: NSButton

    init(menu: BalanceThresholdPopUps, restore: NSButton) {
        self.balanceControls = menu
        self.restore = restore
        super.init(frame: .zero)
        addArrangedSubview(menu)
        addArrangedSubview(restore)
        // Start with the compact arrangement until SettingsRowView supplies a width.
        orientation = .vertical
        alignment = .trailing
        spacing = 10
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    let minimumInlineLabelWidth = SettingsRowView.minimumInlineLabelWidth

    var naturalAccessoryWidth: CGFloat {
        let widths = [balanceControls.intrinsicContentSize.width, restore.intrinsicContentSize.width]
        return orientation == .horizontal ? widths.reduce(0, +) + spacing : widths.max() ?? 0
    }

    override var intrinsicContentSize: NSSize {
        let heights = [balanceControls.intrinsicContentSize.height, restore.intrinsicContentSize.height]
        let height = orientation == .horizontal ? heights.max() ?? 0 : heights.reduce(0, +) + spacing
        return NSSize(width: naturalAccessoryWidth, height: height)
    }

    func updateAvailableRowWidth(_ width: CGFloat) {
        let horizontalWidth = balanceControls.intrinsicContentSize.width + restore.intrinsicContentSize.width + spacing
        let desired: NSUserInterfaceLayoutOrientation = width >= horizontalWidth ? .horizontal : .vertical
        guard desired != orientation else { return }
        orientation = desired
        alignment = desired == .horizontal ? .centerY : .trailing
        invalidateIntrinsicContentSize()
    }
}
