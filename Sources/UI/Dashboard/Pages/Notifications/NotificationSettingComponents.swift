import AppKit
import QuartzCore

func notificationLabel(_ text: String, wraps: Bool = false) -> NSTextField {
    let label = wraps ? NSTextField(wrappingLabelWithString: text) : NSTextField(labelWithString: text)
    label.isSelectable = false
    return label
}

protocol NotificationProviderRowContent: AnyObject {
    func setProviderRowEnabled(_ enabled: Bool)
}

final class BalanceThresholdPopUps: NSView, NSTextFieldDelegate, NSPopoverDelegate, NotificationProviderRowContent {
    private enum Choice: Equatable {
        case amount(Double)
        case custom
        case disabled
    }

    private var firstPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private var secondPopUp = NSPopUpButton(frame: .zero, pullsDown: false)
    private let firstLabel = notificationLabel("")
    private let secondLabel = notificationLabel("")
    private let popover = NSPopover()
    private let controls = NSStackView()
    private var popupWidths: [NSLayoutConstraint] = []
    private var firstValue = 0.0
    private var secondValue = 0.0
    private var unit: String?
    private var customKind = 0
    private var customController: BalanceThresholdCustomPopoverController?
    private var isProviderRowEnabled = true

    var onChange: ((Double, Double) -> Void)?

    init(unit: String?) {
        self.unit = unit
        super.init(frame: .zero)
        firstPopUp = DashboardSettingsComponents.makePopUpButton(
            items: [], selectedIndex: nil, target: self, action: #selector(selectionChanged(_:))
        )
        secondPopUp = DashboardSettingsComponents.makePopUpButton(
            items: [], selectedIndex: nil, target: self, action: #selector(selectionChanged(_:))
        )
        for popup in [firstPopUp, secondPopUp] {
            popup.setContentHuggingPriority(.required, for: .horizontal)
            popupWidths.append(popup.widthAnchor.constraint(equalToConstant: 76))
        }
        NSLayoutConstraint.activate(popupWidths)
        firstPopUp.autoenablesItems = false
        secondPopUp.autoenablesItems = false
        firstLabel.stringValue = tr("notifications.component.alert")
        secondLabel.stringValue = tr("notifications.component.secondAlert")
        firstPopUp.setAccessibilityLabel(tr("notifications.component.alert"))
        secondPopUp.setAccessibilityLabel(tr("notifications.component.secondAlert"))
        for label in [firstLabel, secondLabel] {
            label.font = .systemFont(ofSize: 12)
            label.textColor = .secondaryLabelColor
        }
        firstPopUp.target = self
        firstPopUp.action = #selector(selectionChanged(_:))
        secondPopUp.target = self
        secondPopUp.action = #selector(selectionChanged(_:))
        let firstStack = NSStackView(views: [firstLabel, firstPopUp])
        let secondStack = NSStackView(views: [secondLabel, secondPopUp])
        firstStack.spacing = 7
        secondStack.spacing = 7
        controls.addArrangedSubview(firstStack)
        controls.addArrangedSubview(secondStack)
        let stack = controls
        stack.alignment = .centerY
        stack.orientation = .horizontal
        stack.spacing = 18
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        apply(first: 0, second: 0, unit: unit)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        let width = firstLabel.intrinsicContentSize.width + secondLabel.intrinsicContentSize.width
            + popupWidths.map(\.constant).reduce(0, +) + 14 + controls.spacing
        return NSSize(width: width, height: max(firstPopUp.intrinsicContentSize.height, secondPopUp.intrinsicContentSize.height))
    }

    func apply(first: Double, second: Double, unit: String?) {
        self.unit = unit
        firstValue = max(0, first)
        secondValue = firstValue == 0 ? 0 : max(0, second)
        rebuild(firstPopUp, kind: 0)
        rebuild(secondPopUp, kind: 1)
        updatePopupEnabledStates()
        if firstValue == 0 { secondPopUp.title = "—" }
        let width = max(76, [firstPopUp, secondPopUp].map(Self.closedPopupWidth).max() ?? 0)
        popupWidths.forEach { $0.constant = width }
        invalidateIntrinsicContentSize()
    }

    private static func closedPopupWidth(_ popup: NSPopUpButton) -> CGFloat {
        let font = popup.font ?? .systemFont(ofSize: NSFont.systemFontSize)
        return ceil((popup.title as NSString).size(withAttributes: [.font: font]).width) + 54
    }

    func setProviderRowEnabled(_ enabled: Bool) {
        isProviderRowEnabled = enabled
        updatePopupEnabledStates()
    }

    private func updatePopupEnabledStates() {
        firstPopUp.isEnabled = isProviderRowEnabled
        secondPopUp.isEnabled = isProviderRowEnabled && firstValue > 0
    }

    private func rebuild(_ popup: NSPopUpButton, kind: Int) {
        popup.autoenablesItems = false
        popup.menu?.autoenablesItems = false
        let current = kind == 0 ? firstValue : secondValue
        popup.removeAllItems()
        let presets = (unit?.uppercased() == "¥" || unit?.uppercased() == "CNY" || unit?.uppercased() == "RMB")
            ? [100.0, 50, 20, 10, 5]
            : [20.0, 10, 5, 2, 1]
        let amounts = Array(Set(presets + (current > 0 ? [current] : []))).sorted(by: >)
        for amount in amounts {
            let item = NSMenuItem(title: formatted(amount, unit: unit), action: nil, keyEquivalent: "")
            item.representedObject = Choice.amount(amount)
            item.isEnabled = kind == 0 ? (secondValue == 0 || amount > secondValue) : amount < firstValue
            popup.menu?.addItem(item)
        }
        popup.menu?.addItem(.separator())
        let none = NSMenuItem(title: tr("notifications.component.none"), action: nil, keyEquivalent: "")
        none.representedObject = Choice.amount(0)
        none.isEnabled = kind == 0 || firstValue > 0
        popup.menu?.addItem(none)
        let custom = NSMenuItem(title: tr("notifications.component.custom"), action: nil, keyEquivalent: "")
        custom.representedObject = Choice.custom
        popup.menu?.addItem(custom)
        let hasDisabled = kind == 0 ? secondValue > 0 : true
        if hasDisabled {
            let detailKey = kind == 0 ? "notifications.component.firstMustExceed" : "notifications.component.secondMustBeLower"
            let detail = NSMenuItem(title: tr(detailKey), action: nil, keyEquivalent: "")
            detail.isEnabled = false
            popup.menu?.addItem(detail)
        }
        popup.selectItem(withTitle: current == 0 ? tr("notifications.component.none") : formatted(current, unit: unit))
        popup.autoenablesItems = false
        popup.menu?.autoenablesItems = false
    }

    @objc private func selectionChanged(_ sender: NSPopUpButton) {
        guard let choice = sender.selectedItem?.representedObject as? Choice else { return }
        let isSecond = sender === secondPopUp
        switch choice {
        case .amount(let amount):
            if isSecond {
                secondValue = amount
            } else {
                firstValue = amount
                if amount == 0 { secondValue = 0 }
            }
            apply(first: firstValue, second: secondValue, unit: unit)
            onChange?(firstValue, secondValue)
        case .custom:
            customKind = isSecond ? 1 : 0
            rebuild(sender, kind: customKind)
            showCustomPopover(from: sender)
        case .disabled:
            break
        }
    }

    private func showCustomPopover(from sender: NSView) {
        let controller = BalanceThresholdCustomPopoverController(
            title: tr(customKind == 0 ? "notifications.component.firstTitle" : "notifications.component.secondTitle"),
            unit: unit,
            value: customKind == 0 ? firstValue : secondValue,
            validate: { [weak self] value in self?.validationError(for: value) }
        )
        controller.onComplete = { [weak self] value in
            guard let self else { return }
            if self.customKind == 0 {
                self.firstValue = value
                if self.secondValue >= value { self.secondValue = 0 }
            } else {
                self.secondValue = value
            }
            self.apply(first: self.firstValue, second: self.secondValue, unit: self.unit)
            self.onChange?(self.firstValue, self.secondValue)
            self.customController?.onCancel?()
        }
        controller.onCancel = { [weak self] in self?.popover.performClose(nil) }
        customController = controller
        popover.contentViewController = controller
        popover.delegate = self
        popover.behavior = .transient
        popover.show(relativeTo: sender.bounds, of: sender, preferredEdge: .maxY)
    }

    func popoverDidClose(_ notification: Notification) {
        apply(first: firstValue, second: secondValue, unit: unit)
    }

    private func validationError(for value: Double?) -> String? {
        guard let value, value.isFinite, value > 0 else { return tr("notifications.component.invalidAmount") }
        if customKind == 0, secondValue > 0, value <= secondValue {
            return tr("notifications.component.firstMustExceedValue", arguments: [formatted(secondValue, unit: unit)])
        }
        if customKind == 1, value >= firstValue {
            return tr("notifications.component.secondMustBeLowerValue", arguments: [formatted(firstValue, unit: unit)])
        }
        return nil
    }

    private func formatted(_ value: Double, unit: String?) -> String {
        let formatter = NumberFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = value.rounded() == value ? 0 : 2
        formatter.maximumFractionDigits = 2
        let fallback = value.rounded() == value ? String(format: "%.0f", value) : String(format: "%.2f", value)
        let amount = formatter.string(from: NSNumber(value: value)) ?? fallback
        let symbol = unit ?? "USD"
        return ["$", "€", "£", "¥"].contains(symbol) ? "\(symbol)\(amount)" : "\(amount) \(symbol)"
    }

    var firstMenuItemsForTesting: [NSMenuItem] { firstPopUp.menu?.items ?? [] }
    var secondMenuItemsForTesting: [NSMenuItem] { secondPopUp.menu?.items ?? [] }
    var isSecondEnabledForTesting: Bool { secondPopUp.isEnabled }
    var secondTitleForTesting: String { secondPopUp.title }
    var firstTitleForTesting: String { firstPopUp.title }
    var firstMenuTitlesForTesting: [String] { firstMenuItemsForTesting.map(\.title) }
    var secondMenuTitlesForTesting: [String] { secondMenuItemsForTesting.map(\.title) }

    func selectAmountForTesting(_ amount: Double, second: Bool) {
        if second {
            secondValue = amount
        } else {
            firstValue = amount
            if amount == 0 { secondValue = 0 }
        }
        apply(first: firstValue, second: secondValue, unit: unit)
        onChange?(firstValue, secondValue)
    }

    func customValidationMessageForTesting(_ value: Double?, second: Bool) -> String? {
        customKind = second ? 1 : 0
        return validationError(for: value)
    }

    func formattedAmountForTesting(_ value: Double) -> String { formatted(value, unit: unit) }

    func selectCustomForTesting(second: Bool) {
        let popup = second ? secondPopUp : firstPopUp
        let item = popup.menu?.items.first { ($0.representedObject as? Choice) == .custom }
        popup.select(item)
        selectionChanged(popup)
    }

    func closePopoverForTesting() { popover.performClose(nil) }
}

final class BalanceThresholdCustomPopoverController: NSViewController {
    private let titleText: String
    private let unit: String?
    private let validate: (Double?) -> String?
    private lazy var field = DashboardSettingsComponents.makeNumericTextField(
        value: "",
        placeholder: "0.01",
        capacityTemplate: DashboardSettingsComponents.amountCapacityTemplate,
        delegate: self
    )
    private let errorLabel = notificationLabel("")
    private let completeButton = NSButton(title: tr("notifications.component.complete"), target: nil, action: nil)
    var onComplete: ((Double) -> Void)?
    var onCancel: (() -> Void)?

    init(title: String, unit: String?, value: Double, validate: @escaping (Double?) -> String?) {
        titleText = title
        self.unit = unit
        self.validate = validate
        super.init(nibName: nil, bundle: nil)
        self.field.field.stringValue = value > 0 ? String(format: "%.2f", value) : ""
    }

    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let title = notificationLabel(titleText)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let unitLabel = notificationLabel(unit ?? "USD")
        let cancelButton = NSButton(title: tr("notifications.component.cancel"), target: self, action: #selector(cancel))
        completeButton.target = self
        completeButton.action = #selector(finishCustomEntry)
        field.field.target = self
        field.field.action = #selector(finishCustomEntry)
        errorLabel.textColor = .systemRed
        errorLabel.font = .systemFont(ofSize: 11)
        let input = NSStackView(views: [field, unitLabel])
        input.orientation = .horizontal
        input.spacing = 7
        let buttons = NSStackView(views: [cancelButton, completeButton])
        buttons.orientation = .horizontal
        buttons.alignment = .trailing
        buttons.spacing = 8
        let stack = NSStackView(views: [title, input, errorLabel, buttons])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.translatesAutoresizingMaskIntoConstraints = false
        let content = NSView(frame: NSRect(x: 0, y: 0, width: 280, height: 136))
        content.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
            stack.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),
            stack.topAnchor.constraint(equalTo: content.topAnchor, constant: 12),
            stack.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -12),
            field.widthAnchor.constraint(equalToConstant: 145)
        ])
        view = content
        validateCurrentValue()
    }

    private func validateCurrentValue() {
        let raw = field.field.stringValue
        let fractionDigits = raw.split(separator: ".", omittingEmptySubsequences: false).dropFirst().first?.count ?? 0
        let value = Double(raw)
        let error = fractionDigits > 2 ? tr("notifications.component.invalidAmount") : validate(value)
        errorLabel.stringValue = error ?? ""
        completeButton.isEnabled = error == nil
    }

    var errorMessageForTesting: String { errorLabel.stringValue }
    var isCompleteEnabledForTesting: Bool { completeButton.isEnabled }
    func handleEscapeForTesting() -> Bool {
        control(field.field, textView: NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:)))
    }
    func setInputForTesting(_ value: String) {
        _ = view
        field.field.stringValue = value
        validateCurrentValue()
    }

    @objc private func finishCustomEntry() {
        validateCurrentValue()
        guard completeButton.isEnabled, let value = Double(field.field.stringValue) else { return }
        onComplete?(value)
        onCancel?()
    }

    @objc private func cancel() { onCancel?() }

    override func cancelOperation(_ sender: Any?) { onCancel?() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        onCancel?()
        return true
    }
}

extension BalanceThresholdCustomPopoverController: NSTextFieldDelegate {
    func controlTextDidChange(_ obj: Notification) { validateCurrentValue() }
}

final class NotificationAgentNavigationRow: NSView {
    private let detail = notificationLabel("", wraps: true)
    private let agentTitle: String
    var onOpen: (() -> Void)?
    var isEnabled = true {
        didSet { setAccessibilityEnabled(isEnabled) }
    }

    func setSubtitle(_ subtitle: NSAttributedString) {
        detail.attributedStringValue = subtitle
        setAccessibilityLabel("\(agentTitle), \(subtitle.string)")
    }

    init(agent: BalanceNotificationAgent, subtitle: String) {
        agentTitle = agent.title
        super.init(frame: .zero)
        let icon = DashboardRefreshPage.agentIconStrip(agent.iconResourceName.map { [$0] } ?? [], pointSize: 20)
        icon.setAccessibilityElement(false)
        let title = notificationLabel(agent.title)
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        detail.stringValue = subtitle
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        let labels = NSStackView(views: [title, detail])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil) ?? NSImage())
        chevron.contentTintColor = .tertiaryLabelColor
        let stack = NSStackView(views: [icon, labels, NSView(), chevron])
        detail.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
        labels.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SettingsRowView.horizontalPadding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SettingsRowView.horizontalPadding),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: SettingsRowView.verticalPadding),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -SettingsRowView.verticalPadding)
        ])
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("\(agent.title), \(subtitle)")
        focusRingType = .default
    }

    required init?(coder: NSCoder) { nil }
    override var acceptsFirstResponder: Bool { isEnabled }
    override var canBecomeKeyView: Bool { isEnabled }
    override var focusRingMaskBounds: NSRect { bounds.insetBy(dx: -2, dy: -2) }
    override func drawFocusRingMask() {
        NSBezierPath(roundedRect: bounds.insetBy(dx: 2, dy: 2), xRadius: 6, yRadius: 6).fill()
    }
    override func mouseDown(with event: NSEvent) { if isEnabled { onOpen?() } }
    override func keyDown(with event: NSEvent) {
        guard isEnabled, let characters = event.charactersIgnoringModifiers,
              characters == " " || characters == "\r" || characters == "\u{3}" else {
            super.keyDown(with: event)
            return
        }
        onOpen?()
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        onOpen?()
        return true
    }
}

final class NotificationProviderDisclosureRow: NSView {
    private static let disclosureSize: CGFloat = 16
    private static let headerSpacing: CGFloat = 7
    private static let titleInset = disclosureSize + headerSpacing

    private let disclosure = NSButton(title: "", target: nil, action: nil)
    private let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil) ?? NSImage())
    private let providerLabel = notificationLabel("", wraps: true)
    private let subtitleLine = NSStackView()
    private let subtitleLabel = notificationLabel("", wraps: true)
    private let toggle = NSSwitch()
    private let contentContainer = NSView()
    private var collapsedHeight: NSLayoutConstraint?
    private var expandedContentHeight: CGFloat = 0
    private var contentOpacity: CGFloat { 1 }
    private var shouldDimRow: Bool { !isEnabled || !isOn }
    private var headerLine: NSView?
    var onToggleExpanded: (() -> Void)?
    var onSwitchChanged: ((Bool) -> Void)?
    var contentView: NSView? { didSet { installContentView() } }
    var subtitle: String = "" {
        didSet {
            subtitleLabel.stringValue = subtitle
            subtitleLine.isHidden = subtitle.isEmpty
            subtitleLabel.isHidden = subtitle.isEmpty
            updateSubtitleColor()
        }
    }
    var isExpanded = false { didSet { updateExpandedState() } }
    var isOn = true {
        didSet {
            alphaValue = shouldDimRow ? 0.42 : 1
            updateOnState()
        }
    }
    var isEnabled = true {
        didSet {
            disclosure.isEnabled = isEnabled
            toggle.isEnabled = isEnabled
            alphaValue = shouldDimRow ? 0.42 : 1
            updateOnState()
        }
    }

    func accentSubtitleSuffix(_ suffix: String) {
        let copy = NSMutableAttributedString(string: subtitle)
        let range = (subtitle as NSString).range(of: suffix, options: .backwards)
        guard range.location != NSNotFound else { return }
        copy.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: range)
        subtitleLabel.attributedStringValue = copy
    }
    var subtitleUsesWarningColor = false { didSet { updateSubtitleColor() } }
    var subtitleIsHiddenForTesting: Bool { subtitleLabel.isHidden }

    init(providerName: String, subtitle: String = "", tag: String? = nil) {
        super.init(frame: .zero)
        providerLabel.stringValue = providerName
        providerLabel.font = .systemFont(ofSize: 13, weight: .semibold)
        providerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.subtitle = subtitle
        subtitleLabel.stringValue = subtitle
        subtitleLabel.font = .systemFont(ofSize: 11)
        toggle.controlSize = .small
        toggle.target = self
        toggle.action = #selector(switchChanged)
        toggle.setAccessibilityLabel(tr("notifications.component.providerReminder", arguments: [providerName]))
        disclosure.bezelStyle = .inline
        disclosure.isBordered = false
        disclosure.imagePosition = .imageOnly
        disclosure.imageScaling = .scaleNone
        NSLayoutConstraint.activate([
            disclosure.widthAnchor.constraint(equalToConstant: Self.disclosureSize),
            disclosure.heightAnchor.constraint(equalToConstant: Self.disclosureSize)
        ])
        chevron.frame = NSRect(x: 0, y: 0, width: Self.disclosureSize, height: Self.disclosureSize)
        chevron.imageScaling = .scaleNone
        chevron.setAccessibilityElement(false)
        chevron.wantsLayer = true
        disclosure.addSubview(chevron)
        disclosure.target = self
        disclosure.action = #selector(toggleExpanded)
        disclosure.setAccessibilityElement(true)
        let tagLabel = SourceAudienceTagView(text: tag ?? "", height: 14, horizontalPadding: 5)
        for orientation: NSLayoutConstraint.Orientation in [.horizontal, .vertical] {
            tagLabel.setContentHuggingPriority(.required, for: orientation)
            tagLabel.setContentCompressionResistancePriority(.required, for: orientation)
        }
        tagLabel.isHidden = tag == nil
        let titleLine = NSStackView(views: [disclosure, providerLabel, tagLabel, NSView(), toggle])
        titleLine.orientation = .horizontal
        titleLine.alignment = .centerY
        titleLine.spacing = Self.headerSpacing
        titleLine.heightAnchor.constraint(equalToConstant: 24).isActive = true
        subtitleLabel.isHidden = subtitle.isEmpty
        subtitleLine.addArrangedSubview(subtitleLabel)
        subtitleLine.isHidden = subtitle.isEmpty
        subtitleLine.edgeInsets.left = Self.titleInset
        let stack = NSStackView(views: [titleLine, subtitleLine, contentContainer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.distribution = .gravityAreas
        stack.setHuggingPriority(.required, for: .vertical)
        stack.detachesHiddenViews = true
        contentContainer.clipsToBounds = true
        collapsedHeight = contentContainer.heightAnchor.constraint(equalToConstant: 0)
        for row in [titleLine, subtitleLine, contentContainer] {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        headerLine = titleLine
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SettingsRowView.horizontalPadding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SettingsRowView.horizontalPadding),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: SettingsRowView.verticalPadding),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -SettingsRowView.verticalPadding)
        ])
        updateOnState()
        updateExpandedState()
    }

    required init?(coder: NSCoder) { nil }
    override func mouseDown(with event: NSEvent) {
        toggleExpanded()
    }
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview else { return super.hitTest(point) }
        let localPoint = convert(point, from: superview)
        guard let headerLine else { return super.hitTest(point) }
        let headerFrame = headerLine.convert(headerLine.bounds, to: self)
        guard bounds.contains(localPoint),
              headerFrame.contains(localPoint) else {
            return super.hitTest(point)
        }
        let hit = super.hitTest(point)
        return hit === chevron ? disclosure : (hit === toggle || hit === disclosure ? hit : self)
    }
    @objc private func toggleExpanded() {
        guard isEnabled else { return }
        guard let root = window?.contentView, window?.isVisible == true,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            isExpanded.toggle()
            onToggleExpanded?()
            return
        }

        root.layoutSubtreeIfNeeded()
        let expanding = !isExpanded
        if expanding {
            collapsedHeight?.isActive = true
            contentContainer.isHidden = false
            contentContainer.alphaValue = 0
            root.layoutSubtreeIfNeeded()
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.2
            context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            context.allowsImplicitAnimation = true
            isExpanded = expanding
            onToggleExpanded?()
            root.layoutSubtreeIfNeeded()
        } completionHandler: { [weak self] in
            guard let self else { return }
            if !isExpanded { contentContainer.isHidden = true }
        }
    }
    @objc private func switchChanged() {
        guard isEnabled else { return }
        isOn = toggle.state == .on
        onSwitchChanged?(isOn)
    }

    private func updateExpandedState() {
        contentContainer.isHidden = false
        collapsedHeight?.isActive = true
        let animationEnabled = NSAnimationContext.current.allowsImplicitAnimation
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            && window?.isVisible == true
        let targetHeight = isExpanded ? expandedContentHeight : 0
        if animationEnabled {
            contentContainer.animator().alphaValue = isExpanded ? contentOpacity : 0
            collapsedHeight?.animator().constant = targetHeight
            chevron.animator().frameCenterRotation = isExpanded ? -90 : 0
        } else {
            collapsedHeight?.constant = targetHeight
            contentContainer.alphaValue = isExpanded ? contentOpacity : 0
            chevron.frameCenterRotation = isExpanded ? -90 : 0
            contentContainer.isHidden = !isExpanded
        }
        disclosure.setAccessibilityLabel(tr(isExpanded ? "notifications.component.collapseProvider" : "notifications.component.expandProvider", arguments: [providerLabel.stringValue]))
        disclosure.setAccessibilityExpanded(isExpanded)
        disclosure.state = isExpanded ? .on : .off
    }
    private func updateOnState() {
        toggle.state = isOn ? .on : .off
        contentContainer.alphaValue = isExpanded ? contentOpacity : 0
        if isOn && isEnabled {
            restoreContentControlStates()
        } else {
            disableContentControls(in: contentContainer)
        }
    }
    private func updateSubtitleColor() { subtitleLabel.textColor = subtitleUsesWarningColor ? .systemOrange : .secondaryLabelColor }
    private func installContentView() {
        restoreContentControlStates()
        contentContainer.subviews.forEach { $0.removeFromSuperview() }
        guard let contentView else { return }
        contentView.translatesAutoresizingMaskIntoConstraints = false
        contentContainer.addSubview(contentView)
        let bottom = contentView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
        bottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            contentView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor, constant: Self.titleInset),
            contentView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
            contentView.topAnchor.constraint(equalTo: contentContainer.topAnchor),
            bottom
        ])
        updateOnState()
        collapsedHeight?.isActive = false
        expandedContentHeight = max(contentView.fittingSize.height, contentContainer.fittingSize.height)
        collapsedHeight?.constant = 0
        collapsedHeight?.isActive = true
        updateExpandedState()
    }
    private var contentControlEnabledStates: [ObjectIdentifier: (NSControl, Bool)] = [:]

    private func disableContentControls(in view: NSView) {
        if let managedContent = view as? NotificationProviderRowContent {
            managedContent.setProviderRowEnabled(false)
            return
        }
        for subview in view.subviews {
            if let control = subview as? NSControl {
                let identifier = ObjectIdentifier(control)
                if contentControlEnabledStates[identifier] == nil {
                    contentControlEnabledStates[identifier] = (control, control.isEnabled)
                }
                control.isEnabled = false
            }
            disableContentControls(in: subview)
        }
    }

    private func restoreContentControlStates() {
        setProviderRowEnabled(true, in: contentContainer)
        for (_, state) in contentControlEnabledStates { state.0.isEnabled = state.1 }
        contentControlEnabledStates.removeAll()
    }

    private func setProviderRowEnabled(_ enabled: Bool, in view: NSView) {
        if let managedContent = view as? NotificationProviderRowContent {
            managedContent.setProviderRowEnabled(enabled)
            return
        }
        for subview in view.subviews { setProviderRowEnabled(enabled, in: subview) }
    }
}

final class NotificationPermissionBanner: NSView {
    private let actionButton = NSButton(title: tr("notifications.component.openSettings"), target: nil, action: nil)
    var onAction: (() -> Void)?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        let icon = NSImageView(image: NSImage(systemSymbolName: "bell.slash", accessibilityDescription: nil) ?? NSImage())
        icon.contentTintColor = .systemOrange
        let title = notificationLabel(tr("notifications.component.permissionTitle"))
        title.font = .systemFont(ofSize: 13, weight: .semibold)
        let detail = notificationLabel(tr("notifications.component.permissionBody"), wraps: true)
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        let text = NSStackView(views: [title, detail])
        text.orientation = .vertical
        text.alignment = .leading
        text.spacing = 3
        actionButton.target = self
        actionButton.action = #selector(performAction)
        let stack = NSStackView(views: [icon, text, actionButton])
        stack.orientation = .horizontal
        stack.alignment = .centerY
        stack.spacing = 10
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        wantsLayer = true
        layer?.cornerRadius = 8
        updateBackgroundColor()
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 10),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -10),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -8)
        ])
    }

    required init?(coder: NSCoder) { nil }
    @objc private func performAction() { onAction?() }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBackgroundColor()
    }

    private func updateBackgroundColor() {
        let highContrastAppearances: [NSAppearance.Name] = [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua]
        let highContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ||
            appearance.map { highContrastAppearances.contains($0.name) } == true ||
            highContrastAppearances.contains(effectiveAppearance.name)
        layer?.backgroundColor = NSColor.systemOrange.withAlphaComponent(highContrast ? 0.28 : 0.12).cgColor
    }
}

extension BalanceNotificationAgent {
    var iconResourceName: String? {
        switch self {
        case .gpt: "CodexIcon"
        case .claude: "Claude"
        case .grok: "GrokIdle"
        case .gemini: nil
        }
    }
}
