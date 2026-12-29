import AppKit

/// Both reminder lines on one colored track: red has reminded again, orange
/// has reminded, green is fine. The colors are ranges, so each line's name and
/// value sit above its own knob instead of next to a color.
final class QuotaThresholdSliders: NSStackView, NotificationProviderRowContent {
    private static let boundaries: [QuotaProgressColor] = [.orange, .red]

    /// The saved lines, which may sit between two stops of the track.
    private var values: [QuotaProgressColor: Int] = [.orange: 0, .red: 0]
    private var editingEnabled = true
    private let slider: QuotaColorThresholdSlider
    let captions = QuotaReminderLineCaptions()
    var firstSlider: NSSlider { thumb(.orange) }
    var secondSlider: NSSlider { thumb(.red) }
    var onChange: ((Double, Double) -> Void)?

    init(title: String) {
        slider = QuotaColorThresholdSlider(configuration: Self.configuration(first: 0, second: 0))
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        slider.boundaryLabel = { "\(title), \(Self.name(of: $0))" }
        slider.valueText = Self.text
        slider.onChange = { [weak self] in self?.commit($0) }
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        slider.showsValueBubble = false
        slider.onKnobCentersChange = { [weak self] in self?.captions.knobCenters = $0 }
        // First in the stack, so the leader lines end behind the knobs.
        addArrangedSubview(captions)
        addArrangedSubview(slider)
        setCustomSpacing(-QuotaReminderLineCaptions.sliderOverlap, after: captions)
        slider.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        captions.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        updateCaptions()
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(first: Double, second: Double) {
        values = [.orange: Int(first), .red: Int(second)]
        slider.configuration = Self.configuration(first: Int(first), second: Int(second))
        updateCaptions()
    }

    func setProviderRowEnabled(_ enabled: Bool) {
        guard editingEnabled != enabled else { return }
        editingEnabled = enabled
        slider.setEditingEnabled(enabled)
        updateCaptions()
        DashboardKeyViewLoop.invalidate(window)
    }

    private static func configuration(first: Int, second: Int) -> QuotaProgressColorConfiguration {
        var configuration = QuotaProgressColorConfiguration(
            enabledColors: [.red, .orange, .green], redUpperBound: second, orangeUpperBound: first, yellowUpperBound: 0)
        configuration.allowsEmptySegments = true
        return configuration.normalized()
    }

    private func thumb(_ color: QuotaProgressColor) -> NSSlider {
        let index = slider.nativeSliderBoundaryColors.firstIndex(of: color) ?? 0
        return slider.nativeThumbSliders[index]
    }

    /// Only the moved line changes. The other keeps its saved value even when
    /// the track can only show the nearest stop.
    private func commit(_ configuration: QuotaProgressColorConfiguration) {
        let shown = Self.configuration(first: values[.orange] ?? 0, second: values[.red] ?? 0)
        for color in Self.boundaries {
            if let value = configuration.boundary(after: color), value != shown.boundary(after: color) { values[color] = value }
        }
        updateCaptions()
        onChange?(Double(values[.orange] ?? 0), Double(values[.red] ?? 0))
    }

    private static func name(of color: QuotaProgressColor) -> String {
        tr(color == .red ? .notificationAlertAgain : .notificationAlert)
    }

    private static func text(_ value: Int) -> String {
        value == 0 ? tr("notifications.component.offPlaceholder") : "\(value)%"
    }

    private func updateCaptions() {
        let first = values[.orange] ?? 0, second = values[.red] ?? 0
        captions.isEnabled = editingEnabled
        captions.show(first == 0 ? tr("notifications.component.offPlaceholder")
                          : "\(Self.name(of: .orange)) \(Self.text(first))", for: .orange, isOff: first == 0)
        // Without a first reminder there is no second one to talk about.
        captions.show(first == 0 ? "" : second == 0 ? tr("notifications.component.secondOff")
                          : "\(Self.name(of: .red)) \(Self.text(second))", for: .red, isOff: second == 0)
    }
}

/// The name and value of each reminder line, centered above its knob and tied
/// to it by a leader line. Neighbors move apart when their knobs are close.
final class QuotaReminderLineCaptions: NSView {
    /// How far the leader lines reach into the slider's empty top margin.
    static let sliderOverlap: CGFloat = 9
    private static let leaderHeight: CGFloat = 14
    private static let bendOffset: CGFloat = 4
    private static let spacing: CGFloat = 12
    /// A label cell draws its text this far inside its frame.
    private static let textInset: CGFloat = 2
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)

    private let labels: [QuotaProgressColor: NSTextField]
    private var offColors: Set<QuotaProgressColor> = []
    var knobCenters: [QuotaProgressColor: CGFloat] = [:] { didSet { arrange() } }
    var isEnabled = true { didSet { updateColors() } }

    init() {
        labels = [.red: notificationLabel(""), .orange: notificationLabel("")]
        super.init(frame: .zero)
        for label in labels.values {
            label.font = Self.font
            label.lineBreakMode = .byTruncatingTail
            // The thumbs already speak their name and value.
            label.setAccessibilityElement(false)
            addSubview(label)
        }
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    private var textHeight: CGFloat { ceil(Self.font.ascender - Self.font.descender + Self.font.leading) }
    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: textHeight + Self.leaderHeight)
    }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// An empty text hides the caption and its leader line.
    func show(_ text: String, for color: QuotaProgressColor, isOff: Bool) {
        guard let label = labels[color] else { return }
        label.stringValue = text
        label.isHidden = text.isEmpty
        if isOff { offColors.insert(color) } else { offColors.remove(color) }
        updateColors()
        arrange()
    }

    func text(for color: QuotaProgressColor) -> String { labels[color]?.stringValue ?? "" }
    /// Where the text itself is, without the label's inner margins.
    func captionFrame(for color: QuotaProgressColor) -> NSRect? {
        labels[color].flatMap { $0.isHidden ? nil : $0.frame.insetBy(dx: Self.textInset, dy: 0) }
    }

    private func updateColors() {
        for (color, label) in labels {
            label.textColor = !isEnabled ? .disabledControlTextColor : offColors.contains(color) ? .secondaryLabelColor : .labelColor
        }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        arrange()
    }

    private func arrange() {
        guard bounds.width > 0 else { return }
        // The second line is never above the first, so red is always on the left.
        let shown = [QuotaProgressColor.red, .orange].compactMap { color -> (NSTextField, CGFloat, CGFloat)? in
            guard let label = labels[color], !label.isHidden, let center = knobCenters[color] else { return nil }
            return (label, center, ceil(label.cell?.cellSize.width ?? 0) - 2 * Self.textInset)
        }
        let origins = Self.origins(centers: shown.map(\.1), widths: shown.map(\.2), in: bounds.width)
        for ((label, _, width), x) in zip(shown, origins) {
            label.frame = NSRect(x: x, y: bounds.maxY - textHeight, width: min(width, bounds.width), height: textHeight)
                .insetBy(dx: -Self.textInset, dy: 0)
        }
        needsDisplay = true
    }

    /// Left edges of one or two captions, given left to right.
    static func origins(centers: [CGFloat], widths: [CGFloat], in width: CGFloat) -> [CGFloat] {
        var origins = zip(centers, widths).map { $0 - $1 / 2 }
        if origins.count == 2 {
            let overlap = origins[0] + widths[0] + spacing - origins[1]
            if overlap > 0 {
                origins[0] -= overlap / 2
                origins[1] += overlap / 2
            }
            origins[0] = max(0, origins[0])
            origins[1] = min(max(origins[1], origins[0] + widths[0] + spacing), width - widths[1])
            origins[0] = max(0, min(origins[0], origins[1] - spacing - widths[0]))
        } else if let only = origins.first {
            origins[0] = max(0, min(only, width - widths[0]))
        }
        return origins
    }

    override func draw(_ dirtyRect: NSRect) {
        let path = NSBezierPath()
        path.lineWidth = 1
        path.lineJoinStyle = .round
        let top = bounds.maxY - textHeight - 1
        for color in labels.keys {
            guard let center = knobCenters[color], let text = captionFrame(for: color) else { continue }
            let knob = floor(center) + 0.5
            // A caption that had to move aside gets a bent line, so it never points at its neighbor.
            let end = floor(min(max(center, text.minX + 4), max(text.minX + 4, text.maxX - 4))) + 0.5
            path.move(to: NSPoint(x: knob, y: bounds.minY))
            if abs(end - knob) >= 1 {
                let bend = floor(top - Self.bendOffset) + 0.5
                path.line(to: NSPoint(x: knob, y: bend))
                path.line(to: NSPoint(x: end, y: bend))
            }
            path.line(to: NSPoint(x: end, y: top))
        }
        (isEnabled ? NSColor.tertiaryLabelColor : .quaternaryLabelColor).setStroke()
        path.stroke()
    }
}
