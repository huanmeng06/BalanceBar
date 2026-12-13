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

final class BalanceThresholdFields: NSStackView, NSTextFieldDelegate, NotificationProviderRowContent {
    private var values = [0.0, 0.0]
    private var fields: [NSTextField] = []
    private var labels: [NSTextField] = []
    private var editors: [DashboardSettingsComponents.CompactNumericFieldAccessory] = []
    private var steppers: [NSStepper] = []
    private var currencyPrefixes: [NSTextField] = []
    private let error = notificationLabel("", wraps: true)
    private var editingEnabled = true
    private var unit: String?
    var onChange: ((Double, Double) -> Void)?

    init(unit: String?) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 5

        let group = NSStackView()
        group.orientation = .vertical
        group.alignment = .leading
        group.spacing = 6
        group.edgeInsets = NSEdgeInsets(top: 7, left: 9, bottom: 7, right: 9)
        group.wantsLayer = true
        group.layer?.cornerRadius = 6
        group.layer?.borderWidth = 1
        for index in 0...1 {
            let title = tr(index == 0 ? "notifications.component.firstTitle" : "notifications.component.secondTitle")
            let label = notificationLabel(title, wraps: true)
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
            label.setContentHuggingPriority(.defaultLow, for: .horizontal)
            labels.append(label)
            let currency = notificationLabel("")
            currency.font = .systemFont(ofSize: NSFont.systemFontSize)
            currency.textColor = .secondaryLabelColor
            currency.setAccessibilityElement(false)
            currencyPrefixes.append(currency)
            let stepper = NSStepper()
            stepper.controlSize = .regular
            stepper.minValue = 0
            stepper.maxValue = Double.greatestFiniteMagnitude
            stepper.increment = 0.10
            stepper.valueWraps = false
            stepper.tag = index
            stepper.target = self
            stepper.action = #selector(step(_:))
            stepper.setAccessibilityLabel(title)
            let editor = DashboardSettingsComponents.makeNumericTextField(
                capacityTemplate: "0000.00", trailingViews: [stepper], delegate: self
            )
            editor.setHuggingPriority(.required, for: .horizontal)
            editor.addSubview(currency)
            currency.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                currency.leadingAnchor.constraint(equalTo: editor.field.leadingAnchor, constant: 7),
                currency.centerYAnchor.constraint(equalTo: editor.field.centerYAnchor)
            ])
            editor.setCustomSpacing(2, after: editor.field)
            editors.append(editor)
            editor.field.tag = index
            editor.field.placeholderString = tr("notifications.component.offPlaceholder")
            editor.field.setAccessibilityLabel(title)
            fields.append(editor.field)
            steppers.append(stepper)

            let line = NSView()
            for view in [label as NSView, editor] {
                view.translatesAutoresizingMaskIntoConstraints = false
                line.addSubview(view)
            }
            group.addArrangedSubview(line)
            let minimumHeight = line.heightAnchor.constraint(equalTo: editor.heightAnchor)
            minimumHeight.priority = .defaultHigh
            NSLayoutConstraint.activate([
                line.widthAnchor.constraint(equalTo: group.widthAnchor, constant: -18),
                label.leadingAnchor.constraint(equalTo: line.leadingAnchor),
                label.trailingAnchor.constraint(equalTo: editor.leadingAnchor, constant: -8),
                editor.trailingAnchor.constraint(equalTo: line.trailingAnchor),
                label.centerYAnchor.constraint(equalTo: line.centerYAnchor),
                editor.centerYAnchor.constraint(equalTo: line.centerYAnchor),
                line.heightAnchor.constraint(greaterThanOrEqualTo: label.heightAnchor),
                line.heightAnchor.constraint(greaterThanOrEqualTo: editor.heightAnchor),
                minimumHeight
            ])
            if index == 0 {
                let divider = NSBox()
                divider.boxType = .separator
                group.addArrangedSubview(divider)
                divider.widthAnchor.constraint(equalTo: line.widthAnchor).isActive = true
            }
        }
        editors[0].leadingAnchor.constraint(equalTo: editors[1].leadingAnchor).isActive = true
        addArrangedSubview(group)
        addArrangedSubview(error)
        group.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        error.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        error.textColor = .systemRed
        error.isHidden = true
        apply(first: 0, second: 0, unit: unit)
        updateBorder()
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateBorder()
    }

    private func updateBorder() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            arrangedSubviews.first?.layer?.borderColor = NSColor.separatorColor.cgColor
        }
    }

    override func layout() {
        super.layout()
        labels.forEach(updateWrapWidth)
        updateWrapWidth(error)
    }

    private func updateWrapWidth(_ label: NSTextField) {
        let width = label.bounds.width
        guard width > 0, abs(label.preferredMaxLayoutWidth - width) > 0.5 else { return }
        label.preferredMaxLayoutWidth = width
    }

    func apply(first: Double, second: Double, unit: String?) {
        self.unit = unit
        values = [first, first > 0 ? second : 0]
        let symbol = ResourceRuleRow.balanceSymbol(for: unit)
        let widths = zip(editors, currencyPrefixes).map { editor, currency -> CGFloat in
            let field = editor.field
            let font = field.font ?? .systemFont(ofSize: NSFont.systemFontSize)
            let baseWidth = DashboardSettingsComponents.compactNumericWidth(
                for: field, capacityTemplate: editor.capacityTemplate
            )
            let symbolWidth = ceil(symbol.size(withAttributes: [.font: currency.font ?? font]).width)
            let placeholderWidth = ceil((field.placeholderString ?? "").size(withAttributes: [.font: font]).width)
            return max(baseWidth + symbolWidth + 10, placeholderWidth + 20)
        }
        let fieldWidth = widths.max() ?? 1
        editors.forEach { $0.setFieldWidth(fieldWidth) }
        updateControls()
    }

    private func formattedInput(_ value: Double) -> String {
        value > 0 ? String(format: "%.2f", value) : ""
    }

    func setProviderRowEnabled(_ enabled: Bool) {
        editingEnabled = enabled
        updateControls()
    }

    private func updateControls() {
        for index in fields.indices {
            let available = editingEnabled && (index == 0 || values[0] > 0)
            let field = fields[index]
            if field.currentEditor() == nil {
                field.stringValue = formattedInput(values[index])
            }
            currencyPrefixes[index].stringValue = field.stringValue.isEmpty
                ? "" : ResourceRuleRow.balanceSymbol(for: unit)
            if field.isEnabled != available { field.isEnabled = available }
            steppers[index].isEnabled = available
            steppers[index].doubleValue = values[index]
        }
    }

    @objc private func step(_ sender: NSStepper) {
        let index = sender.tag
        let value = (sender.doubleValue * 100).rounded() / 100
        guard fields[index].isEnabled, value != values[index], validationError(value, at: index) == nil else {
            sender.doubleValue = values[index]
            return
        }
        commit(value, at: index)
    }

    private func amount(from input: String) -> Double? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: ",", with: ".")
        if text.isEmpty { return 0 }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, text.contains(where: { $0.isASCII && $0.isNumber }),
              parts.allSatisfy({ $0.allSatisfy { $0.isASCII && $0.isNumber } }),
              parts.count == 1 || parts[1].count <= 2 else { return nil }
        return Double(text)
    }

    private func validationError(_ amount: Double?, at index: Int) -> String? {
        guard let amount, amount >= 0, (amount * 100).isFinite else { return tr("notifications.component.invalidAmount") }
        if index == 0, amount > 0, amount <= values[1] {
            return tr("notifications.component.firstMustExceedValue", arguments: [ResourceRuleRow.balance(values[1], unit: unit)])
        }
        if index == 1, amount > 0, amount >= values[0] {
            return tr("notifications.component.secondMustBeLowerValue", arguments: [ResourceRuleRow.balance(values[0], unit: unit)])
        }
        return nil
    }

    private func showError(_ message: String?) {
        error.stringValue = message ?? ""
        error.isHidden = message == nil
    }

    private func commit(_ amount: Double?, at index: Int) {
        guard fields[index].isEnabled else { return }
        let message = validationError(amount, at: index)
        showError(message)
        guard let amount, message == nil else {
            updateControls()
            return
        }
        let before = values
        values[index] = amount
        if values[0] == 0 { values[1] = 0 }
        updateControls()
        if before != values { onChange?(values[0], values[1]) }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        let input = field.currentEditor()?.string ?? field.stringValue
        currencyPrefixes[field.tag].stringValue = input.isEmpty ? "" : ResourceRuleRow.balanceSymbol(for: unit)
        showError(validationError(amount(from: input), at: field.tag))
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        commit(amount(from: field.stringValue), at: field.tag)
        field.stringValue = formattedInput(values[field.tag])
        currencyPrefixes[field.tag].stringValue = field.stringValue.isEmpty ? "" : ResourceRuleRow.balanceSymbol(for: unit)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        textView.string = formattedInput(values[control.tag])
        fields[control.tag].stringValue = formattedInput(values[control.tag])
        currencyPrefixes[control.tag].stringValue = fields[control.tag].stringValue.isEmpty
            ? "" : ResourceRuleRow.balanceSymbol(for: unit)
        showError(nil)
        return true
    }

    var isSecondEnabledForTesting: Bool { fields[1].isEnabled }
    var errorForTesting: String { error.stringValue }
    func enterForTesting(_ input: String, second: Bool) {
        let field = fields[second ? 1 : 0]
        field.stringValue = input
        controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
    }

    func stepForTesting(second: Bool, up: Bool) {
        let stepper = steppers[second ? 1 : 0]
        guard stepper.isEnabled else { return }
        stepper.doubleValue = max(stepper.minValue, stepper.doubleValue + (up ? stepper.increment : -stepper.increment))
        stepper.sendAction(stepper.action, to: stepper.target)
    }
}

final class NotificationProviderMessages: NSStackView {
    static let spacing: CGFloat = 7

    init(showsWaiting: Bool) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = Self.spacing
        edgeInsets.left = SettingsRowView.horizontalPadding
        detachesHiddenViews = true
        if showsWaiting {
            let waiting = notificationLabel(tr("notifications.no_resource_data"), wraps: true)
            waiting.textColor = .secondaryLabelColor
            waiting.font = .systemFont(ofSize: 12)
            addArrangedSubview(waiting)
            waiting.widthAnchor.constraint(equalTo: widthAnchor, constant: -SettingsRowView.horizontalPadding).isActive = true
        } else {
            isHidden = true
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let width = bounds.width - SettingsRowView.horizontalPadding
        guard width > 0 else { return }
        for case let label as NSTextField in arrangedSubviews where abs(label.preferredMaxLayoutWidth - width) > 0.5 {
            label.preferredMaxLayoutWidth = width
        }
    }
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

private final class NotificationProviderContentContainer: NSView {
    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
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
    private let contentContainer = NotificationProviderContentContainer()
    private var clipHeight: NSLayoutConstraint!
    private var contentBottom: NSLayoutConstraint?
    private var disclosureTimer: Timer?
    private var defersSubtitle = false
    private var shouldDimRow: Bool { !isEnabled || !isOn }
    private var headerLine: NSView?
    var onToggleExpanded: (() -> Void)?
    var onSwitchChanged: ((Bool) -> Void)?
    var contentView: NSView? { didSet { installContentView() } }
    var subtitle: String = "" {
        didSet { subtitleCopy = nil; if !defersSubtitle { showSubtitle() } }
    }
    var isExpanded = false {
        didSet {
            updateCurrentValueHover()
            updateDisclosureAccessibility()
            if disclosureTimer == nil && !defersSubtitle { finishDisclosure() }
        }
    }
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
        let copy = NSMutableAttributedString(string: subtitle, attributes: [
            .font: subtitleLabel.font ?? NSFont.systemFont(ofSize: 12)
        ])
        let range = (subtitle as NSString).range(of: suffix, options: .backwards)
        guard range.location != NSNotFound else { return }
        copy.addAttribute(.foregroundColor, value: NSColor.controlAccentColor, range: range)
        subtitleCopy = copy
        if !defersSubtitle { subtitleLabel.attributedStringValue = copy }
    }
    private var subtitleCopy: NSAttributedString?

    private func showSubtitle() {
        subtitleLabel.stringValue = subtitle
        if let subtitleCopy, subtitleCopy.string == subtitle {
            subtitleLabel.attributedStringValue = subtitleCopy
        }
        subtitleLine.isHidden = subtitle.isEmpty
        subtitleLabel.isHidden = subtitle.isEmpty
        updateSubtitleColor()
    }
    var subtitleUsesWarningColor = false { didSet { updateSubtitleColor() } }
    var subtitleIsHiddenForTesting: Bool { subtitleLabel.isHidden }

    init(providerName: String, subtitle: String = "", tag: String? = nil) {
        super.init(frame: .zero)
        providerLabel.stringValue = providerName
        providerLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        providerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.subtitle = subtitle
        subtitleLabel.stringValue = subtitle
        subtitleLabel.font = .systemFont(ofSize: 12)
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
        titleLine.distribution = .fill
        titleLine.alignment = .centerY
        titleLine.spacing = Self.headerSpacing
        titleLine.heightAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        subtitleLabel.isHidden = subtitle.isEmpty
        subtitleLine.addArrangedSubview(subtitleLabel)
        subtitleLine.isHidden = subtitle.isEmpty
        subtitleLine.edgeInsets.left = Self.titleInset
        let stack = NSStackView(views: [titleLine, subtitleLine, contentContainer])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 5
        stack.distribution = .fill
        stack.setHuggingPriority(.required, for: .vertical)
        stack.detachesHiddenViews = true
        stack.setCustomSpacing(0, after: subtitleLine)
        contentContainer.clipsToBounds = true
        clipHeight = contentContainer.heightAnchor.constraint(equalToConstant: 0)
        for row in [titleLine, subtitleLine, contentContainer] {
            row.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        headerLine = titleLine
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let naturalBottom = stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -SettingsRowView.verticalPadding)
        naturalBottom.priority = .defaultHigh
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: SettingsRowView.horizontalPadding),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -SettingsRowView.horizontalPadding),
            stack.topAnchor.constraint(equalTo: topAnchor, constant: SettingsRowView.verticalPadding),
            stack.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -SettingsRowView.verticalPadding),
            naturalBottom
        ])
        updateOnState()
        updateDisclosureAccessibility()
        finishDisclosure()
    }

    deinit { disclosureTimer?.invalidate() }

    required init?(coder: NSCoder) { nil }
    override func mouseDown(with event: NSEvent) {
        guard let headerLine else { return }
        let point = convert(event.locationInWindow, from: nil)
        if headerLine.convert(headerLine.bounds, to: self).contains(point) {
            toggleExpanded()
        } else {
            window?.makeFirstResponder(nil)
        }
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
        guard let window, window.isVisible, contentView != nil,
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            disclosureTimer?.invalidate()
            disclosureTimer = nil
            defersSubtitle = false
            isExpanded.toggle()
            onToggleExpanded?()
            if isExpanded {
                self.window?.layoutIfNeeded()
                keepExpandedContentVisible()
            }
            return
        }

        window.layoutIfNeeded()
        let previousSubtitleHeight = visibleSubtitleHeight
        let previousContentHeight = contentContainer.bounds.height
        let previousAngle = chevron.frameCenterRotation
        disclosureTimer?.invalidate()
        contentBottom?.isActive = false
        contentContainer.isHidden = false
        contentView?.isHidden = false
        // Keep the current geometry until the first frame, even when reversing mid-transition.
        clipHeight.constant = previousContentHeight
        clipHeight.isActive = true
        defersSubtitle = true
        isExpanded.toggle()
        onToggleExpanded?()
        if isExpanded {
            defersSubtitle = false
            showSubtitle()
            window.layoutIfNeeded()
        }
        let from = max(0, previousContentHeight + previousSubtitleHeight - visibleSubtitleHeight)
        clipHeight.constant = from
        let start = CACurrentMediaTime()
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self, weak window] timer in
            guard let self else { timer.invalidate(); return }
            let progress = min(1, (CACurrentMediaTime() - start) / 0.2)
            let fraction = CGFloat(progress * progress * (3 - 2 * progress))
            let target = self.isExpanded ? (self.contentView?.bounds.height ?? 0)
                : max(0, self.measuredSubtitleHeight - self.visibleSubtitleHeight)
            self.clipHeight.constant = from + (target - from) * fraction
            self.chevron.frameCenterRotation = previousAngle + ((self.isExpanded ? 90 : 0) - previousAngle) * fraction
            if progress == 1 { self.finishDisclosure() }
            window?.layoutIfNeeded()
            if self.isExpanded { self.keepExpandedContentVisible() }
        }
        disclosureTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func keepExpandedContentVisible() {
        guard let scrollView = enclosingScrollView, let document = scrollView.documentView else { return }
        let clip = scrollView.contentView
        let card = convert(bounds, to: document)
        let visible = scrollView.documentVisibleRect
        let top = document.isFlipped ? card.minY - visible.minY : card.maxY - visible.maxY
        let bottom = document.isFlipped ? card.maxY - visible.maxY : card.minY - visible.minY
        let delta: CGFloat
        if card.height > visible.height {
            delta = top
        } else if document.isFlipped ? bottom > 0 : bottom < 0 {
            delta = bottom
        } else {
            return
        }
        guard abs(delta) > 0.5 else { return }
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: clip.bounds.minY + delta))
        scrollView.reflectScrolledClipView(clip)
    }

    private var visibleSubtitleHeight: CGFloat {
        subtitleLine.isHidden ? 0 : subtitleLine.bounds.height
    }

    private var measuredSubtitleHeight: CGFloat {
        guard !subtitle.isEmpty else { return 0 }
        if subtitleLabel.stringValue == subtitle && !subtitleLine.isHidden { return visibleSubtitleHeight }
        let label = notificationLabel(subtitle, wraps: true)
        label.font = subtitleLabel.font
        return ceil(label.cell?.cellSize(forBounds: NSRect(x: 0, y: 0,
                    width: max(1, contentContainer.bounds.width - Self.titleInset), height: 1000)).height ?? 0)
    }

    @objc private func switchChanged() {
        guard isEnabled else { return }
        isOn = toggle.state == .on
        onSwitchChanged?(isOn)
    }

    private func updateDisclosureAccessibility() {
        disclosure.setAccessibilityLabel(tr(isExpanded ? "notifications.component.collapseProvider" : "notifications.component.expandProvider", arguments: [providerLabel.stringValue]))
        disclosure.setAccessibilityExpanded(isExpanded)
        disclosure.state = isExpanded ? .on : .off
    }

    private func finishDisclosure() {
        disclosureTimer?.invalidate()
        disclosureTimer = nil
        defersSubtitle = false
        showSubtitle()
        let showsContent = isExpanded && contentView != nil
        chevron.frameCenterRotation = isExpanded ? 90 : 0
        contentView?.isHidden = !showsContent
        clipHeight.isActive = false
        contentBottom?.isActive = showsContent
        if !showsContent {
            clipHeight.constant = 0
            clipHeight.isActive = true
        }
    }

    override func layout() {
        super.layout()
        let nameWidth = providerLabel.bounds.width
        let subtitleWidth = max(0, bounds.width - 2 * SettingsRowView.horizontalPadding - Self.titleInset)
        guard (nameWidth > 1 && abs(providerLabel.preferredMaxLayoutWidth - nameWidth) > 0.5)
            || (subtitleWidth > 1 && abs(subtitleLabel.preferredMaxLayoutWidth - subtitleWidth) > 0.5) else { return }
        // NSTextField invalidates its intrinsic size when the wrap width changes.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let widths = [providerLabel.bounds.width, max(0, bounds.width - 2 * SettingsRowView.horizontalPadding - Self.titleInset)]
            for (label, width) in zip([providerLabel, subtitleLabel], widths)
                where width > 1 && abs(label.preferredMaxLayoutWidth - width) > 0.5 {
                label.preferredMaxLayoutWidth = width
            }
        }
    }

    private func updateOnState() {
        let state: NSControl.StateValue = isOn ? .on : .off
        if toggle.state != state { toggle.state = state }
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
        contentBottom = nil
        if let contentView {
            contentView.translatesAutoresizingMaskIntoConstraints = false
            contentContainer.addSubview(contentView)
            contentBottom = contentView.bottomAnchor.constraint(equalTo: contentContainer.bottomAnchor)
            NSLayoutConstraint.activate([
                contentView.leadingAnchor.constraint(equalTo: contentContainer.leadingAnchor,
                                                     constant: Self.titleInset - SettingsRowView.horizontalPadding),
                contentView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor),
                contentView.topAnchor.constraint(equalTo: contentContainer.topAnchor)
            ])
        }
        updateOnState()
        updateCurrentValueHover()
        finishDisclosure()
    }

    private func updateCurrentValueHover() {
        guard let stack = contentView as? NSStackView else { return }
        for case let resource as ResourceRuleRow in stack.arrangedSubviews {
            resource.slider?.allowsCurrentValueHover = isExpanded
        }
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
