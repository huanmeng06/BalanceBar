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

/// One "Remind" amount, laid out like a value row in System Settings. The whole row is the
/// text input: there is no bezel, focus ring or background, only the caret and the selection.
final class BalanceAmountRow: NSView, DashboardTextInputRegion {
    private static let minimumHeight: CGFloat = 37
    static var offTitle: String { tr("notifications.component.offPlaceholder") }

    let field: NSTextField
    private let editor: DashboardSettingsComponents.CompactNumericFieldAccessory
    private let label: NSTextField
    private let message = notificationLabel("", wraps: true)
    /// The currency symbol before the digits, or "Off" in place of an empty amount.
    private let unitLabel = notificationLabel("")
    private var unitTrailing: NSLayoutConstraint!
    private var fieldWidth: CGFloat = 0
    private var symbol = ""
    private var messageTimer: Timer?
    var messageText: String { message.isHidden ? "" : message.stringValue }

    init(title: String, accessibilityTitle: String, index: Int, delegate: NSTextFieldDelegate) {
        label = notificationLabel(title)
        editor = DashboardSettingsComponents.makeNumericTextField(capacityTemplate: "0000000000.00", delegate: delegate)
        field = editor.field
        super.init(frame: .zero)
        let font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        field.isBezeled = false
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = font
        field.tag = index
        field.setAccessibilityLabel(accessibilityTitle)
        field.setAccessibilityPlaceholderValue(Self.offTitle)
        fieldWidth = DashboardSettingsComponents.compactNumericWidth(for: field, capacityTemplate: editor.capacityTemplate)
        editor.setFieldWidth(fieldWidth)
        label.font = .systemFont(ofSize: 14)
        label.setAccessibilityElement(false)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)
        label.setContentHuggingPriority(.required, for: .horizontal)
        unitLabel.font = font
        unitLabel.setAccessibilityElement(false)
        message.font = .systemFont(ofSize: 12)
        message.alignment = .right
        message.isHidden = true
        message.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        message.setContentCompressionResistancePriority(.required, for: .vertical)
        let separator = NSBox()
        separator.boxType = .separator
        for view in [separator, label, message, editor, unitLabel] as [NSView] {
            view.translatesAutoresizingMaskIntoConstraints = false
            addSubview(view)
        }
        unitTrailing = unitLabel.trailingAnchor.constraint(equalTo: trailingAnchor)
        let naturalHeight = heightAnchor.constraint(equalToConstant: Self.minimumHeight)
        naturalHeight.priority = .defaultHigh
        NSLayoutConstraint.activate([
            separator.topAnchor.constraint(equalTo: topAnchor),
            separator.leadingAnchor.constraint(equalTo: leadingAnchor, constant: index == 0 ? 0 : ResourceRuleRow.indent),
            separator.trailingAnchor.constraint(equalTo: trailingAnchor),
            separator.heightAnchor.constraint(equalToConstant: DashboardSettingsComponents.settingsSeparatorHeight),
            label.leadingAnchor.constraint(equalTo: leadingAnchor, constant: ResourceRuleRow.indent),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            editor.trailingAnchor.constraint(equalTo: trailingAnchor),
            editor.centerYAnchor.constraint(equalTo: centerYAnchor),
            unitTrailing,
            unitLabel.firstBaselineAnchor.constraint(equalTo: field.firstBaselineAnchor),
            message.leadingAnchor.constraint(equalTo: label.trailingAnchor, constant: 12),
            message.trailingAnchor.constraint(equalTo: unitLabel.leadingAnchor, constant: -10),
            message.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: Self.minimumHeight),
            heightAnchor.constraint(greaterThanOrEqualTo: message.heightAnchor, constant: 6),
            naturalHeight
        ])
    }

    required init?(coder: NSCoder) { nil }
    deinit { messageTimer?.invalidate() }

    override func layout() {
        super.layout()
        // Wrapping is measured in the alignment rect, which is narrower than the frame.
        let width = message.alignmentRect(forFrame: message.frame).width
        if width > 0, abs(message.preferredMaxLayoutWidth - width) > 0.5 { message.preferredMaxLayoutWidth = width }
    }

    /// While editing, clicks on the digits still place the caret. Everywhere else the row answers.
    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let hit = super.hitTest(point) else { return nil }
        return field.currentEditor() != nil && hit.isDescendant(of: field) ? hit : self
    }

    override func mouseDown(with event: NSEvent) {
        guard field.currentEditor() == nil else { return }
        // Leaving the other row first can change whether this one is available.
        window?.makeFirstResponder(nil)
        if field.isEnabled { field.selectText(nil) }
    }

    override func resetCursorRects() {
        if field.isEnabled { addCursorRect(bounds, cursor: .iBeam) }
    }

    func update(available: Bool, symbol: String) {
        self.symbol = symbol
        let color: NSColor = available ? .labelColor : .disabledControlTextColor
        label.textColor = color
        field.textColor = color
        if field.isEnabled != available {
            field.isEnabled = available
            window?.invalidateCursorRects(for: self)
            DashboardKeyViewLoop.invalidate(window)
        }
        showUnit(for: field.currentEditor()?.string ?? field.stringValue)
    }

    /// Keeps the symbol against the digits without resizing the field under its editor.
    /// "Off" is drawn here too: a field placeholder ignores the disabled color.
    func showUnit(for input: String) {
        let width = ceil(input.size(withAttributes: [.font: field.font ?? .systemFont(ofSize: 14)]).width)
        unitLabel.stringValue = input.isEmpty ? Self.offTitle : symbol
        unitLabel.textColor = !field.isEnabled ? .disabledControlTextColor : input.isEmpty ? .secondaryLabelColor : .labelColor
        unitTrailing.constant = -min(width, fieldWidth)
    }

    func showMessage(_ text: String?, color: NSColor = .systemRed, for duration: TimeInterval? = nil) {
        messageTimer?.invalidate()
        messageTimer = nil
        message.stringValue = text ?? ""
        message.textColor = color
        message.isHidden = text == nil
        guard let text else { return }
        // No frame marks the row, so the reason must not depend on seeing the color.
        NSAccessibility.post(element: field, notification: .announcementRequested, userInfo: [
            .announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue
        ])
        guard let duration else { return }
        let timer = Timer(timeInterval: duration, repeats: false) { [weak self] _ in self?.showMessage(nil) }
        messageTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }
}

final class BalanceThresholdFields: NSStackView, NSTextFieldDelegate, NotificationProviderRowContent {
    private static let increment = 0.10
    private var values = [0.0, 0.0]
    private var rows: [BalanceAmountRow] = []
    private var editingEnabled = true
    private var unit: String?
    var firstField: NSTextField { rows[0].field }
    var onChange: ((Double, Double) -> Void)?

    init(unit: String?) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        for index in 0...1 {
            let row = BalanceAmountRow(
                title: tr(index == 0 ? .notificationAlert : .notificationAlertAgain),
                accessibilityTitle: tr(index == 0 ? "notifications.component.firstTitle" : "notifications.component.secondTitle"),
                index: index, delegate: self
            )
            rows.append(row)
            addArrangedSubview(row)
            row.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        apply(first: 0, second: 0, unit: unit)
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { discardDrafts() }
        super.viewWillMove(toWindow: newWindow)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
    }

    func apply(first: Double, second: Double, unit: String?) {
        self.unit = unit
        values = [first, first > 0 ? second : 0]
        updateControls()
    }

    private func formattedInput(_ value: Double) -> String {
        value > 0 ? String(format: "%.2f", value) : ""
    }

    private func money(_ value: Double) -> String {
        ResourceRuleRow.balance(value, unit: unit, fixedDecimals: true)
    }

    func setProviderRowEnabled(_ enabled: Bool) {
        editingEnabled = enabled
        if enabled { updateControls() } else { discardDrafts() }
    }

    func discardDrafts() {
        for row in rows {
            if row.field.currentEditor() != nil { row.field.abortEditing() }
            row.showMessage(nil)
        }
        updateControls()
    }

    private func updateControls() {
        for (index, row) in rows.enumerated() {
            let available = editingEnabled && (index == 0 || values[0] > 0)
            if !available, row.field.currentEditor() != nil { row.field.abortEditing() }
            // A refresh must not replace what is being typed.
            if row.field.currentEditor() == nil { row.field.stringValue = formattedInput(values[index]) }
            row.update(available: available, symbol: ResourceRuleRow.balanceSymbol(for: unit))
            row.field.setAccessibilityValueDescription(
                values[index] == 0 ? BalanceAmountRow.offTitle : money(values[index])
            )
        }
    }

    private func adjust(at index: Int, up: Bool, shift: Bool) {
        let row = rows[index]
        guard row.field.isEnabled else { return }
        if let editor = row.field.currentEditor(), !submit(editor.string, at: index) { return }
        let delta = Self.increment * (shift ? 10 : 1)
        let proposed = max(0, ((values[index] + (up ? delta : -delta)) * 100).rounded() / 100)
        let reason = index == 0 && proposed == 0 && values[1] > 0
            ? tr("notifications.component.firstMustExceedValue", arguments: [money(values[1])])
            : validationError(proposed, at: index)
        if let reason {
            row.showMessage(reason, color: .systemOrange, for: 1.8)
        } else {
            row.showMessage(nil)
            save(proposed, at: index)
        }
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
            return tr("notifications.component.firstMustExceedValue", arguments: [money(values[1])])
        }
        if index == 1, amount > 0, amount >= values[0] {
            return tr("notifications.component.secondMustBeLowerValue", arguments: [money(values[0])])
        }
        return nil
    }

    /// Saves valid input. Otherwise keeps it in place with the reason, so it can be corrected.
    private func submit(_ input: String, at index: Int) -> Bool {
        let amount = amount(from: input)
        let reason = validationError(amount, at: index)
        rows[index].showMessage(reason)
        guard let amount, reason == nil else { return false }
        save(amount, at: index)
        return true
    }

    private func save(_ amount: Double, at index: Int) {
        let before = values
        values[index] = amount
        if values[0] == 0 { values[1] = 0 }
        rows[index].field.currentEditor()?.string = formattedInput(amount)
        updateControls()
        if before != values { onChange?(values[0], values[1]) }
    }

    func controlTextDidChange(_ notification: Notification) {
        guard let field = notification.object as? NSTextField else { return }
        rows[field.tag].showUnit(for: field.currentEditor()?.string ?? field.stringValue)
        rows[field.tag].showMessage(nil)
    }

    /// Leaving the row. An amount on screen outside editing is always the one in effect,
    /// so rejected input goes back to the saved amount and the row says why.
    func controlTextDidEndEditing(_ notification: Notification) {
        guard let field = notification.object as? NSTextField, field.isEnabled else { return }
        let index = field.tag
        if let reason = validationError(amount(from: field.stringValue), at: index) {
            rows[index].showMessage(reason, for: 4)
        } else {
            _ = submit(field.stringValue, at: index)
        }
        field.stringValue = formattedInput(values[index])
        rows[index].showUnit(for: field.stringValue)
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        let index = control.tag
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)):
            if submit(textView.string, at: index) { window?.makeFirstResponder(nil) }
        case #selector(NSResponder.cancelOperation(_:)):
            textView.string = formattedInput(values[index])
            rows[index].showMessage(nil)
            window?.makeFirstResponder(nil)
        case #selector(NSResponder.moveUp(_:)), #selector(NSResponder.moveDown(_:)),
             #selector(NSResponder.moveUpAndModifySelection(_:)), #selector(NSResponder.moveDownAndModifySelection(_:)):
            let shiftUp = commandSelector == #selector(NSResponder.moveUpAndModifySelection(_:))
            let shiftDown = commandSelector == #selector(NSResponder.moveDownAndModifySelection(_:))
            let up = shiftUp || commandSelector == #selector(NSResponder.moveUp(_:))
            let shift = shiftUp || shiftDown || NSApp.currentEvent?.modifierFlags.contains(.shift) == true
            adjust(at: index, up: up, shift: shift)
        default: return false
        }
        return true
    }

    var isSecondEnabledForTesting: Bool { rows[1].field.isEnabled }
    func messageForTesting(second: Bool) -> String { rows[second ? 1 : 0].messageText }
    /// Types an amount, then leaves the row.
    func enterForTesting(_ input: String, second: Bool) {
        let field = rows[second ? 1 : 0].field
        field.stringValue = input
        controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
    }
}

final class NotificationProviderMessages: NSStackView, NotificationProviderRowContent {
    func setProviderRowEnabled(_ enabled: Bool) {
        for case let label as NSTextField in arrangedSubviews {
            label.textColor = enabled ? .secondaryLabelColor : .disabledControlTextColor
        }
    }

    static let spacing: CGFloat = 7

    /// Extra inset that lines the copy up with the summary text beside a warning icon.
    var textIndent: CGFloat = 0 {
        didSet {
            edgeInsets.left = SettingsRowView.horizontalPadding + textIndent
            textWidth?.constant = -(2 * SettingsRowView.horizontalPadding + textIndent)
            needsLayout = true
        }
    }
    private var textWidth: NSLayoutConstraint?

    init(showsWaiting: Bool) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = Self.spacing
        edgeInsets = NSEdgeInsets(top: 10, left: SettingsRowView.horizontalPadding, bottom: 5, right: 0)
        detachesHiddenViews = true
        if showsWaiting {
            let waiting = notificationLabel(tr("notifications.no_resource_data"), wraps: true)
            waiting.textColor = .secondaryLabelColor
            waiting.font = .systemFont(ofSize: 12)
            addArrangedSubview(waiting)
            textWidth = waiting.widthAnchor.constraint(equalTo: widthAnchor, constant: -2 * SettingsRowView.horizontalPadding)
            textWidth?.isActive = true
        } else {
            isHidden = true
        }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func layout() {
        super.layout()
        let width = bounds.width - 2 * SettingsRowView.horizontalPadding - textIndent
        guard width > 0 else { return }
        for case let label as NSTextField in arrangedSubviews where abs(label.preferredMaxLayoutWidth - width) > 0.5 {
            label.preferredMaxLayoutWidth = width
        }
    }
}

final class NotificationAgentNavigationRow: NSView {
    private let detail = notificationLabel("", wraps: true)
    private let agentTitle: String
    private var committedSubtitleHeight: CGFloat = 0
    private var heightCommitIsScheduled = false
    var onOpen: (() -> Void)?
    var isEnabled = true {
        didSet { setAccessibilityEnabled(isEnabled) }
    }

    func setSubtitle(_ subtitle: NSAttributedString) {
        detail.attributedStringValue = subtitle
        setAccessibilityLabel("\(agentTitle), \(subtitle.string)")
        needsLayout = true
    }

    override func layout() {
        super.layout()
        scheduleSubtitleHeightCommit()
    }

    /// The section caches its measured height, so it must hear when the subtitle starts or stops
    /// wrapping. Deferred because invalidating inside layout() can loop the constraint pass.
    private func scheduleSubtitleHeightCommit() {
        guard !heightCommitIsScheduled else { return }
        heightCommitIsScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            heightCommitIsScheduled = false
            let height = detail.frame.height
            guard abs(height - committedSubtitleHeight) > 0.5 else { return }
            committedSubtitleHeight = height
            SettingsSectionView.enclosing(self)?.cardView.invalidateHostedSettingsRowHeight()
        }
    }

    init(agent: BalanceNotificationAgent, subtitle: String) {
        agentTitle = agent.title
        super.init(frame: .zero)
        let icon = DashboardRefreshPage.agentIconStrip(agent.iconResourceName.map { [$0] } ?? [], pointSize: 20)
        icon.setAccessibilityElement(false)
        let title = notificationLabel(agent.title)
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        detail.stringValue = subtitle
        detail.font = .systemFont(ofSize: 12)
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

/// Moves every row that is opening or closing, then lays the window out once.
private final class ProviderDisclosureClock: NSObject {
    static let shared = ProviderDisclosureClock()
    private var rows: [NotificationProviderDisclosureRow] = []
    private var link: CADisplayLink?
    private var timer: Timer?
    private var lastTick: CFTimeInterval = 0

    func add(_ row: NotificationProviderDisclosureRow) {
        if !rows.contains(where: { $0 === row }) { rows.append(row) }
        guard timer == nil else { return }
        lastTick = CACurrentMediaTime()
        let link = row.displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        // Display links stop while the display sleeps or the window is off screen. Carry on without one.
        let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            guard let self, CACurrentMediaTime() - lastTick > 0.03 else { return }
            tick()
        }
        self.timer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    func remove(_ row: NotificationProviderDisclosureRow) {
        rows.removeAll { $0 === row }
        guard rows.isEmpty else { return }
        link?.invalidate()
        link = nil
        timer?.invalidate()
        timer = nil
    }

    @objc private func tick() {
        lastTick = CACurrentMediaTime()
        let moving = rows
        moving.forEach { $0.stepDisclosure() }
        moving.first?.window?.layoutIfNeeded()
        moving.forEach { $0.followContent() }
    }
}

final class NotificationProviderDisclosureRow: NSView {
    private static let disclosureSize: CGFloat = 16
    private static let headerSpacing: CGFloat = 7
    private static let titleInset = disclosureSize + headerSpacing
    private static let accessorySpacing: CGFloat = 14

    private let disclosure = NSButton(title: "", target: nil, action: nil)
    private let chevron = NSImageView(image: NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil) ?? NSImage())
    private let providerLabel = notificationLabel("", wraps: true)
    private let subtitleLine = NSStackView()
    private let subtitleLabel = notificationLabel("", wraps: true)
    private let toggle = NSSwitch()
    private let contentContainer = NotificationProviderContentContainer()
    private var clipHeight: NSLayoutConstraint!
    private var contentBottom: NSLayoutConstraint?
    private var disclosureTransition: (start: CFTimeInterval, height: CGFloat, angle: CGFloat, opacity: CGFloat)?
    /// Follows the content into view while it opens. Off when many rows move together.
    private var keepsContentVisible = false
    private let accessorySlot = NSView()
    private var accessoryObservation: NSKeyValueObservation?
    private let warning = NSImageView(image: NSImage(systemSymbolName: "exclamationmark.triangle", accessibilityDescription: nil) ?? NSImage())
    private var pressedHeader = false
    private static let maximumNoteWidth: CGFloat = 140
    private var tagWidth: CGFloat = 0
    /// Includes the note, so VoiceOver can tell apart providers with the same name.
    private let spokenName: String
    private var accessoryWidth: CGFloat {
        accessorySlot.isHidden ? 0 : accessorySlot.fittingSize.width + Self.accessorySpacing
    }
    private var headerLine: NSView?
    var onToggleExpanded: (() -> Void)?
    var onSwitchChanged: ((Bool) -> Void)?
    var contentView: NSView? { didSet { installContentView() } }
    /// A control for the expanded content, shown beside the switch only while expanded.
    var headerAccessory: NSView? { didSet { installHeaderAccessory() } }
    var subtitle: String = "" {
        didSet { subtitleCopy = nil; showSubtitle() }
    }
    var isExpanded = false {
        didSet {
            if !isExpanded {
                if let fields = contentView as? BalanceThresholdFields { fields.discardDrafts() }
                if let stack = contentView as? NSStackView {
                    for case let row as ResourceRuleRow in stack.arrangedSubviews { row.balanceFields?.discardDrafts() }
                }
            }
            updateAccessoryVisibility()
            updateDisclosureAccessibility()
            if disclosureTransition == nil { finishDisclosure() }
        }
    }
    var isOn = true {
        didSet {
            updateOnState()
        }
    }
    var isEnabled = true {
        didSet {
            disclosure.isEnabled = isEnabled
            toggle.isEnabled = isEnabled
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
        showSubtitle()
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

    /// The note comes first: it belongs to the name, while the tag is a state.
    init(providerName: String, note: String? = nil, subtitle: String = "", tag: String? = nil) {
        spokenName = [providerName, note].compactMap { $0 }.joined(separator: ", ")
        super.init(frame: .zero)
        providerLabel.stringValue = providerName
        providerLabel.font = .systemFont(ofSize: 14, weight: .semibold)
        providerLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        self.subtitle = subtitle
        subtitleLabel.stringValue = subtitle
        subtitleLabel.font = .systemFont(ofSize: 12)
        toggle.controlSize = .mini
        toggle.target = self
        toggle.action = #selector(switchChanged)
        toggle.setAccessibilityLabel(tr("notifications.component.providerReminder", arguments: [spokenName]))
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
        let tags = [note, tag].compactMap { $0 }.map {
            let label = SourceAudienceTagView(text: $0.replacingOccurrences(of: "\n", with: " "), height: 14,
                                              horizontalPadding: 5, maximumWidth: Self.maximumNoteWidth)
            for orientation: NSLayoutConstraint.Orientation in [.horizontal, .vertical] {
                label.setContentHuggingPriority(.required, for: orientation)
                label.setContentCompressionResistancePriority(.required, for: orientation)
            }
            label.toolTip = label.isTruncated ? $0 : nil
            tagWidth += label.fittingSize.width + Self.headerSpacing
            return label
        }
        accessorySlot.isHidden = true
        let titleLine = NSStackView(views: [disclosure, providerLabel] + tags + [NSView(), accessorySlot, toggle])
        titleLine.orientation = .horizontal
        titleLine.distribution = .fill
        titleLine.alignment = .centerY
        titleLine.spacing = Self.headerSpacing
        titleLine.setCustomSpacing(Self.accessorySpacing, after: accessorySlot)
        titleLine.heightAnchor.constraint(greaterThanOrEqualToConstant: 24).isActive = true
        subtitleLabel.isHidden = subtitle.isEmpty
        warning.contentTintColor = .systemOrange
        warning.isHidden = true
        warning.setAccessibilityElement(false)
        subtitleLine.spacing = 4
        subtitleLine.alignment = .firstBaseline
        subtitleLine.addArrangedSubview(warning)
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

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil, disclosureTransition != nil { finishDisclosure() }
        super.viewWillMove(toWindow: newWindow)
    }

    required init?(coder: NSCoder) { nil }
    private func isHeader(_ point: NSPoint) -> Bool {
        guard let headerLine, bounds.contains(point), !toggle.convert(toggle.bounds, to: self).contains(point) else { return false }
        if let headerAccessory, !headerAccessory.isHiddenOrHasHiddenAncestor,
           headerAccessory.convert(headerAccessory.bounds, to: self).contains(point) { return false }
        var frame = headerLine.convert(headerLine.bounds, to: self)
        if !subtitleLine.isHidden { frame = frame.union(subtitleLine.convert(subtitleLine.bounds, to: self)) }
        return frame.contains(point)
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(nil)
        pressedHeader = isEnabled && isHeader(convert(event.locationInWindow, from: nil))
    }

    override func mouseUp(with event: NSEvent) {
        defer { pressedHeader = false }
        if pressedHeader && isHeader(convert(event.locationInWindow, from: nil)) { toggleExpanded() }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        guard let superview, isHeader(convert(point, from: superview)) else { return super.hitTest(point) }
        return self
    }

    /// Where to mark one of several resources. A provider's only resource is the whole row, so that is nil.
    func revealArea(of resource: ResourceRuleRow) -> NSRect? {
        guard resource.heading.superview != nil else { return nil }
        // Rows of this class are not flipped: maxY is the top.
        var area = convert(resource.bounds, from: resource)
        area.size.height -= Self.revealTopGap
        let rows = (contentView as? NSStackView)?.arrangedSubviews.filter { !$0.isHidden }
        if rows?.last === resource {
            area.size.height = area.maxY - bounds.minY
            area.origin.y = bounds.minY
        }
        return area
    }
    /// Keeps the mark off the text above it.
    private static let revealTopGap: CGFloat = 5

    @objc private func toggleExpanded() {
        guard isEnabled else { return }
        Self.setExpanded(!isExpanded, rows: [self], keepingContentVisible: true)
        onToggleExpanded?()
    }

    /// Opens or closes any number of rows together, with one layout pass per frame.
    static func setExpanded(_ expanded: Bool, rows: [NotificationProviderDisclosureRow], keepingContentVisible: Bool = false) {
        let rows = rows.filter { $0.isExpanded != expanded }
        guard let window = rows.first?.window, window.isVisible, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
            for row in rows {
                row.finishDisclosure()
                row.isExpanded = expanded
            }
            if expanded, keepingContentVisible {
                rows.first?.window?.layoutIfNeeded()
                rows.first?.keepExpandedContentVisible()
            }
            return
        }
        window.layoutIfNeeded()
        for row in rows {
            row.keepsContentVisible = keepingContentVisible
            row.beginDisclosure()
        }
        window.layoutIfNeeded()
        let start = CACurrentMediaTime()
        for row in rows where row.disclosureTransition != nil {
            row.disclosureTransition?.start = start
            ProviderDisclosureClock.shared.add(row)
        }
    }

    private func beginDisclosure() {
        guard contentView != nil else { isExpanded.toggle(); return }
        // Start from what is on screen, even when reversing mid-transition.
        let height = contentContainer.bounds.height
        let opacity = height > 0 ? contentContainer.alphaValue : 0
        disclosureTransition = (0, height, chevron.frameCenterRotation, opacity)
        contentBottom?.isActive = false
        contentView?.isHidden = false
        contentContainer.alphaValue = opacity
        clipHeight.constant = height
        clipHeight.isActive = true
        isExpanded.toggle()
    }

    private var disclosureDuration: TimeInterval { isExpanded ? 0.28 : 0.24 }

    /// Opening makes room first and then reveals the content; closing hides the content first.
    /// Text is therefore never readable while the clip edge cuts through it.
    fileprivate func stepDisclosure() {
        guard let transition = disclosureTransition else { return }
        let elapsed = CACurrentMediaTime() - transition.start
        guard elapsed < disclosureDuration else { finishDisclosure(); return }
        let progress = CGFloat(elapsed / disclosureDuration)
        let movement = isExpanded ? 1 - pow(1 - progress, 4) : progress * progress * (3 - 2 * progress)
        let fade = CGFloat(min(1, max(0, isExpanded ? (elapsed - 0.09) / 0.18 : elapsed / 0.09)))
        let height = isExpanded ? contentView?.bounds.height ?? 0 : 0
        let angle: CGFloat = isExpanded ? 90 : 0
        clipHeight.constant = transition.height + (height - transition.height) * movement
        chevron.frameCenterRotation = transition.angle + (angle - transition.angle) * movement
        contentContainer.alphaValue = transition.opacity + ((isExpanded ? 1 : 0) - transition.opacity) * fade
    }

    fileprivate func followContent() {
        if isExpanded, keepsContentVisible { keepExpandedContentVisible() }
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

    private var warningWidth: CGFloat { warning.isHidden ? 0 : warning.intrinsicContentSize.width + subtitleLine.spacing }

    @objc private func switchChanged() {
        guard isEnabled else { return }
        isOn = toggle.state == .on
        onSwitchChanged?(isOn)
    }

    private func updateDisclosureAccessibility() {
        disclosure.setAccessibilityLabel(tr(isExpanded ? "notifications.component.collapseProvider" : "notifications.component.expandProvider", arguments: [spokenName]))
        disclosure.setAccessibilityExpanded(isExpanded)
        disclosure.state = isExpanded ? .on : .off
    }

    private func finishDisclosure() {
        ProviderDisclosureClock.shared.remove(self)
        disclosureTransition = nil
        contentContainer.alphaValue = 1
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
        let innerWidth = bounds.width - 2 * SettingsRowView.horizontalPadding - Self.titleInset
        let subtitleWidth = innerWidth - warningWidth
        let nameWidth = innerWidth - toggle.intrinsicContentSize.width - 2 * Self.headerSpacing - tagWidth - accessoryWidth
        for (label, width) in [(providerLabel, nameWidth), (subtitleLabel, subtitleWidth)]
            where width > 1 && abs(label.preferredMaxLayoutWidth - width) > 0.5 {
            label.preferredMaxLayoutWidth = width
        }
    }

    private func updateOnState() {
        providerLabel.textColor = isEnabled ? .labelColor : .disabledControlTextColor
        chevron.alphaValue = isEnabled ? 1 : 0.42
        headerLine?.subviews.compactMap { $0 as? SourceAudienceTagView }.forEach { $0.alphaValue = isEnabled ? 1 : 0.42 }
        subtitleLine.alphaValue = isEnabled ? 1 : 0.42
        let state: NSControl.StateValue = isOn ? .on : .off
        if toggle.state != state { toggle.state = state }
        if isOn && isEnabled {
            restoreContentControlStates()
        } else {
            disableContentControls(in: contentContainer)
        }
    }
    private func updateSubtitleColor() {
        warning.isHidden = !subtitleUsesWarningColor
        subtitleLabel.textColor = subtitleUsesWarningColor ? .systemOrange : .secondaryLabelColor
        alignMessages()
    }

    private func alignMessages() {
        guard let stack = contentView as? NSStackView else { return }
        for case let messages as NotificationProviderMessages in stack.arrangedSubviews where messages.textIndent != warningWidth {
            messages.textIndent = warningWidth
        }
    }

    private func installHeaderAccessory() {
        accessorySlot.subviews.forEach { $0.removeFromSuperview() }
        accessoryObservation = nil
        defer { updateAccessoryVisibility() }
        guard let headerAccessory else { return }
        headerAccessory.removeFromSuperview()
        headerAccessory.translatesAutoresizingMaskIntoConstraints = false
        accessorySlot.addSubview(headerAccessory)
        NSLayoutConstraint.activate([
            headerAccessory.leadingAnchor.constraint(equalTo: accessorySlot.leadingAnchor),
            headerAccessory.trailingAnchor.constraint(equalTo: accessorySlot.trailingAnchor),
            headerAccessory.topAnchor.constraint(equalTo: accessorySlot.topAnchor),
            headerAccessory.bottomAnchor.constraint(equalTo: accessorySlot.bottomAnchor)
        ])
        accessoryObservation = headerAccessory.observe(\.isHidden) { [weak self] _, _ in self?.updateAccessoryVisibility() }
    }

    /// The name keeps the whole line until the accessory is really there.
    private func updateAccessoryVisibility() {
        let hidden = !isExpanded || headerAccessory?.isHidden != false
        guard accessorySlot.isHidden != hidden else { return }
        accessorySlot.isHidden = hidden
        needsLayout = true
    }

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
                // The content brings its own trailing inset; line its controls up with the switch.
                contentView.trailingAnchor.constraint(equalTo: contentContainer.trailingAnchor,
                                                      constant: SettingsRowView.horizontalPadding),
                contentView.topAnchor.constraint(equalTo: contentContainer.topAnchor)
            ])
        }
        alignMessages()
        updateOnState()
        finishDisclosure()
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

/// The same card and row as every other setting, marked by a symbol tile.
/// Only the tile carries a color.
class NotificationBanner: NSView {
    let actionButton: NSButton
    /// Only on banners the user may put away.
    private(set) var closeButton: NSButton?
    var onAction: (() -> Void)?
    var onClose: (() -> Void)?

    fileprivate init(frame: NSRect, searchID: LocalizationKey, title: String, detail: String, action: String,
                     symbolName: String, color: NSColor, closeLabel: String? = nil) {
        actionButton = NSButton(title: action, target: nil, action: nil)
        super.init(frame: frame)
        actionButton.bezelStyle = .rounded
        actionButton.target = self
        actionButton.action = #selector(performAction)
        var accessory: NSView = actionButton
        if let closeLabel {
            let close = NotificationCloseButton(label: closeLabel)
            close.target = self
            close.action = #selector(performClose)
            closeButton = close
            let stack = NSStackView(views: [actionButton, close])
            stack.spacing = 8
            accessory = stack
        }
        let row = SettingsRowView(
            searchID: searchID, title: title, detail: detail, accessoryView: accessory,
            leadingAccessory: NotificationSymbolTile(symbolName: symbolName, color: color)
        )
        let card = SettingsSectionView(title: "", contentViews: [row])
        card.translatesAutoresizingMaskIntoConstraints = false
        addSubview(card)
        NSLayoutConstraint.activate([
            card.leadingAnchor.constraint(equalTo: leadingAnchor),
            card.trailingAnchor.constraint(equalTo: trailingAnchor),
            card.topAnchor.constraint(equalTo: topAnchor),
            card.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }
    @objc private func performAction() { onAction?() }
    @objc private func performClose() { onClose?() }
}

final class NotificationPermissionBanner: NotificationBanner {
    init(frame: NSRect = .zero) {
        super.init(frame: frame, searchID: .notificationPermission,
                   title: tr("notifications.component.permissionTitle"), detail: tr("notifications.component.permissionBody"),
                   action: tr("notifications.component.openSettings"), symbolName: "bell.slash.fill", color: .systemOrange)
    }

    required init?(coder: NSCoder) { nil }
}

final class NotificationFocusBanner: NotificationBanner {
    init() {
        super.init(frame: .zero, searchID: .notificationFocusHint, title: tr(.notificationFocusHint),
                   detail: tr(.notificationFocusHintDetail, arguments: [SystemSettingsWording.current.name(.allowedApps)]),
                   action: tr(.notificationOpenFocusSettings), symbolName: "moon.fill", color: .systemIndigo,
                   closeLabel: tr(.notificationFocusHintClose))
    }

    required init?(coder: NSCoder) { nil }
}

/// A bare cross that shows a backdrop under the pointer and a darker one while pressed.
/// The backdrop has the height and corners of the push button beside it.
final class NotificationCloseButton: NSButton {
    private static let side: CGFloat = 24
    private static let cornerRadius: CGFloat = 6
    private var hoverArea: NSTrackingArea?
    private(set) var isHovered = false {
        didSet {
            guard isHovered != oldValue else { return }
            contentTintColor = isHovered ? .labelColor : .secondaryLabelColor
            needsDisplay = true
        }
    }

    init(label: String) {
        super.init(frame: .zero)
        image = NSImage(systemSymbolName: "xmark", accessibilityDescription: nil)
        imagePosition = .imageOnly
        isBordered = false
        symbolConfiguration = .init(pointSize: 11, weight: .semibold)
        contentTintColor = .secondaryLabelColor
        toolTip = label
        setAccessibilityLabel(label)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: Self.side),
            heightAnchor.constraint(equalToConstant: Self.side)
        ])
    }

    required init?(coder: NSCoder) { nil }

    /// The symbol's own insets would stretch the backdrop.
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsetsZero }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
        // Scrolling moves the button without any mouse event.
        guard let window else { isHovered = false; return }
        isHovered = window.isKeyWindow && visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil))
    }

    override func mouseEntered(with event: NSEvent) { isHovered = true }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidHide() {
        super.viewDidHide()
        isHovered = false
    }

    override func draw(_ dirtyRect: NSRect) {
        if isHovered || isHighlighted {
            (isHighlighted ? NSColor.tertiaryLabelColor : .quaternaryLabelColor).setFill()
            NSBezierPath(roundedRect: bounds, xRadius: Self.cornerRadius, yRadius: Self.cornerRadius).fill()
        }
        super.draw(dirtyRect)
    }
}

/// White symbol on a colored rounded square, as in System Settings.
private final class NotificationSymbolTile: NSView {
    private static let side: CGFloat = 26
    private let color: NSColor

    init(symbolName: String, color: NSColor) {
        self.color = color
        super.init(frame: .zero)
        let symbol = NSImageView(image: NSImage(systemSymbolName: symbolName, accessibilityDescription: nil) ?? NSImage())
        symbol.symbolConfiguration = .init(pointSize: 14, weight: .medium)
        symbol.contentTintColor = .white
        symbol.translatesAutoresizingMaskIntoConstraints = false
        addSubview(symbol)
        setAccessibilityElement(false)
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: Self.side),
            symbol.centerXAnchor.constraint(equalTo: centerXAnchor),
            symbol.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        color.setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 6, yRadius: 6).fill()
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
