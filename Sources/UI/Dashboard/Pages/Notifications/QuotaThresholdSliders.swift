import AppKit

private final class ThresholdSlider: NSSlider {
    var adjust: ((Int) -> Void)?
    /// Maps a clicked position to the value it may take.
    var aim: ((Double) -> Double)?
    var trackingEnded: (() -> Void)?

    /// A click on the track glides the knob to the click, and about a third of a second later AppKit
    /// writes that raw position back without sending an action. Correcting the value in the action is
    /// therefore undone, so the click itself has to land on an allowed value.
    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: aimed(event))
        trackingEnded?()
    }

    private func aimed(_ event: NSEvent) -> NSEvent {
        guard isEnabled, let aim, let cell = cell as? NSSliderCell else { return event }
        let knob = cell.knobRect(flipped: isFlipped), bar = cell.barRect(flipped: isFlipped)
        let travel = bar.width - knob.width, start = bar.minX + knob.width / 2
        var point = convert(event.locationInWindow, from: nil)
        guard travel > 0, !(knob.minX...knob.maxX).contains(point.x) else { return event }
        let range = maxValue - minValue
        point.x = start + travel * CGFloat((aim(minValue + Double((point.x - start) / travel) * range) - minValue) / range)
        return NSEvent.mouseEvent(
            with: event.type, location: convert(point, to: nil), modifierFlags: event.modifierFlags,
            timestamp: event.timestamp, windowNumber: event.windowNumber, context: nil,
            eventNumber: event.eventNumber, clickCount: event.clickCount, pressure: event.pressure
        ) ?? event
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 123, 125: adjust?(-5)
        case 124, 126: adjust?(5)
        default: super.keyDown(with: event)
        }
    }

    override func accessibilityPerformIncrement() -> Bool { changeByAccessibility(5) }
    override func accessibilityPerformDecrement() -> Bool { changeByAccessibility(-5) }

    private func changeByAccessibility(_ delta: Int) -> Bool {
        guard isEnabled else { return false }
        adjust?(delta)
        return true
    }
}

final class QuotaThresholdSliders: NSStackView, NotificationProviderRowContent {
    private var values = [0, 0]
    private var editingEnabled = true
    private let labels = [notificationLabel(tr(.notificationAlert)), notificationLabel(tr(.notificationAlertAgain))]
    private let readouts = [notificationLabel(""), notificationLabel("")]
    private let sliders = [ThresholdSlider(), ThresholdSlider()]
    private var refusedClick: (value: Int, reason: String)?
    var firstSlider: NSSlider { sliders[0] }
    var onChange: ((Double, Double) -> Void)?
    var onLimit: ((String?) -> Void)?

    init(title: String) {
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 6
        let font = NSFont.monospacedDigitSystemFont(ofSize: 14, weight: .regular)
        let width = ["100%", tr("notifications.component.offPlaceholder")].map {
            ceil($0.size(withAttributes: [.font: font]).width) + 4
        }.max() ?? 0
        for (index, slider) in sliders.enumerated() {
            let label = labels[index]
            label.font = .systemFont(ofSize: 14)
            label.setContentCompressionResistancePriority(.required, for: .horizontal)
            let readout = readouts[index]
            readout.font = font
            readout.alignment = .right
            readout.widthAnchor.constraint(equalToConstant: width).isActive = true
            label.setAccessibilityElement(false)
            readout.setAccessibilityElement(false)
            slider.setAccessibilityLabel("\(title), \(label.stringValue)")
            slider.minValue = 0
            slider.maxValue = 100
            slider.isContinuous = true
            slider.numberOfTickMarks = 21
            slider.tickMarkPosition = .below
            // Native tick-only mode rounds saved integers on assignment. Snap only during dragging.
            slider.allowsTickMarkValuesOnly = false
            slider.altIncrementValue = 5
            if #available(macOS 26.0, *) {
                slider.neutralValue = 0
                slider.tintProminence = .primary
            }
            slider.trackFillColor = .controlAccentColor
            slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
            slider.tag = index
            slider.target = self
            slider.action = #selector(drag(_:))
            slider.adjust = { [weak self] delta in
                guard let self else { return }
                change(values[index] + delta, at: index)
            }
            slider.aim = { [weak self] position in
                guard let self else { return position }
                let result = resolve(Self.tick(at: position), at: index)
                refusedClick = result.reason.map { (result.value, $0) }
                return Double(result.value)
            }
            slider.trackingEnded = { [weak self] in
                guard let self else { return }
                // A refused click is over at once, so its reason has to outlast the click.
                onLimit?(refusedClick?.value == values[index] ? refusedClick?.reason : nil)
                refusedClick = nil
                // Safety net for a glide that is still running when the mouse is released.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.updateControls() }
            }
            let line = NSStackView(views: [label, slider, readout])
            line.alignment = .centerY
            line.spacing = 10
            line.edgeInsets.left = ResourceRuleRow.indent
            addArrangedSubview(line)
            line.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        }
        labels[0].widthAnchor.constraint(equalTo: labels[1].widthAnchor).isActive = true
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(first: Double, second: Double) {
        values = [Int(first), Int(second)]
        updateControls()
    }

    func setProviderRowEnabled(_ enabled: Bool) {
        editingEnabled = enabled
        updateControls()
    }

    @objc private func drag(_ sender: NSSlider) {
        change(Self.tick(at: sender.doubleValue), at: sender.tag)
    }

    private static func tick(at position: Double) -> Int { Int((position / 5).rounded()) * 5 }

    /// The closest value this slider may take, and why it is not the proposed one.
    private func resolve(_ proposed: Int, at index: Int) -> (value: Int, reason: String?) {
        // A saved off-grid value can already be closer to its neighbour than the nearest legal tick.
        let floor = values[1] == 0 ? 0 : (values[1] / 5 + 1) * 5
        let ceiling = max(0, (values[0] - 1) / 5 * 5)
        let request = min(100, max(0, proposed))
        let value = index == 0 ? max(request, min(values[0], floor)) : min(request, max(values[1], ceiling))
        let limited = index == 0 ? request < floor : request > ceiling
        let key = index == 0 ? "notifications.component.firstMustExceedPercent" : "notifications.component.secondMustBeLowerPercent"
        return (value, limited ? tr(key, arguments: ["\(values[1 - index])%"]) : nil)
    }

    private func change(_ proposed: Int, at index: Int) {
        guard sliders[index].isEnabled else { updateControls(); return }
        let (value, reason) = resolve(proposed, at: index)
        onLimit?(reason)
        let previous = values[index]
        values[index] = value
        updateControls()
        if previous != value { onChange?(Double(values[0]), Double(values[1])) }
    }

    private func updateControls() {
        for (index, slider) in sliders.enumerated() {
            let value = values[index]
            if slider.doubleValue != Double(value) { slider.integerValue = value }
            let enabled = editingEnabled && (index == 0 || values[0] > 0)
            if slider.isEnabled != enabled {
                slider.isEnabled = enabled
                DashboardKeyViewLoop.invalidate(window)
            }
            let text = value == 0 ? tr("notifications.component.offPlaceholder") : "\(value)%"
            slider.setAccessibilityValueDescription(text)
            readouts[index].stringValue = text
            readouts[index].textColor = enabled ? (value == 0 ? .secondaryLabelColor : .labelColor) : .disabledControlTextColor
            labels[index].textColor = enabled ? .labelColor : .disabledControlTextColor
        }
    }
}
