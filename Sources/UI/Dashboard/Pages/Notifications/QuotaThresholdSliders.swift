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
///
/// A new value can move a caption far from where it was, remove its neighbor
/// and reword it, all at once. So captions glide and fade to where they belong.
final class QuotaReminderLineCaptions: NSView {
    private final class Caption {
        let label = notificationLabel("")
        /// The previous wording while it fades out.
        let outgoing = notificationLabel("")
        /// Cuts the text off where the neighbor passes over it.
        let clip = NSView()
        var isShown = false
        var isOff = false
        var text = ""
        var width: CGFloat = 0
        var x: CGFloat = 0
        var targetX: CGFloat = 0
        var velocity: CGFloat = 0
        /// 0 is invisible, 1 is fully shown.
        var presence: CGFloat = 0
        /// How far the outgoing wording has given way to the current one.
        var rewording: CGFloat = 1

        var isSettled: Bool { x == targetX && presence == (isShown ? 1 : 0) && rewording == 1 }

        func settle() {
            x = targetX
            velocity = 0
            presence = isShown ? 1 : 0
            rewording = 1
        }
    }

    /// How far the leader lines reach into the slider's empty top margin.
    static let sliderOverlap: CGFloat = 9
    private static let leaderHeight: CGFloat = 14
    private static let bendOffset: CGFloat = 4
    private static let spacing: CGFloat = 12
    /// A label cell draws its text this far inside its frame.
    private static let textInset: CGFloat = 2
    private static let font = NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .regular)
    /// Stiffness of the critically damped spring that moves a caption. It starts
    /// softly, arrives in about a fifth of a second and never overshoots.
    private static let glideRate = 34.0
    private static let fadeTime: TimeInterval = 0.12

    private let red = Caption()
    private let orange = Caption()
    /// The second line is never above the first, so red is always on the left.
    private var captions: [Caption] { [red, orange] }
    private var arrangedWidth: CGFloat = 0
    private var displayLink: CADisplayLink?
    private var lastFrame: CFTimeInterval?
    var animatesForTesting: Bool?
    var knobCenters: [QuotaProgressColor: CGFloat] = [:] { didSet { arrange() } }
    var isEnabled = true { didSet { updateColors() } }

    init() {
        super.init(frame: .zero)
        for caption in captions {
            caption.clip.clipsToBounds = true
            caption.clip.isHidden = true
            addSubview(caption.clip)
            for label in [caption.outgoing, caption.label] {
                label.font = Self.font
                label.lineBreakMode = .byTruncatingTail
                // The thumbs already speak their name and value.
                label.setAccessibilityElement(false)
                caption.clip.addSubview(label)
            }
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
        let caption = caption(for: color)
        guard caption.text != text || caption.isOff != isOff else { return }
        caption.text = text
        caption.isShown = !text.isEmpty
        // A caption on its way out keeps its last wording.
        if caption.isShown {
            // Only the percentage changes during most of a drag. That needs no fade.
            if caption.presence > 0, caption.isOff != isOff {
                caption.outgoing.stringValue = caption.label.stringValue
                caption.outgoing.textColor = caption.label.textColor
                caption.rewording = 0
            }
            caption.isOff = isOff
            caption.label.stringValue = text
            caption.width = ceil(caption.label.cell?.cellSize.width ?? 0) - 2 * Self.textInset
        }
        updateColors()
        arrange()
    }

    private func caption(for color: QuotaProgressColor) -> Caption { color == .red ? red : orange }
    func text(for color: QuotaProgressColor) -> String { caption(for: color).text }
    /// Where the text itself is, without the label's inner margins.
    func captionFrame(for color: QuotaProgressColor) -> NSRect? {
        let caption = caption(for: color)
        return caption.isShown ? textFrame(caption) : nil
    }
    /// The part of a caption that is on screen, also while it goes away.
    func visibleFrame(for color: QuotaProgressColor) -> NSRect {
        let clip = caption(for: color).clip
        return clip.isHidden ? .zero : clip.frame
    }
    func captionOpacity(for color: QuotaProgressColor) -> CGFloat { caption(for: color).presence }

    private func textFrame(_ caption: Caption) -> NSRect {
        let scale = window?.backingScaleFactor ?? 2
        return NSRect(x: (caption.x * scale).rounded() / scale, y: bounds.maxY - textHeight,
                      width: min(caption.width, bounds.width), height: textHeight)
    }

    private func updateColors() {
        for caption in captions {
            caption.label.textColor = !isEnabled ? .disabledControlTextColor : caption.isOff ? .secondaryLabelColor : .labelColor
        }
        needsDisplay = true
    }

    override func layout() {
        super.layout()
        arrange()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { finishAnimation() }
    }

    private var animates: Bool {
        animatesForTesting ?? (window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
    }

    private func arrange() {
        // Until the slider has laid out its knobs, there is no place to start a glide from.
        guard bounds.width > 0, !knobCenters.isEmpty else { return }
        let shown = [(red, QuotaProgressColor.red), (orange, .orange)].compactMap { caption, color in
            knobCenters[color].flatMap { caption.isShown ? (caption, $0) : nil }
        }
        let origins = Self.origins(centers: shown.map(\.1), widths: shown.map(\.0.width), in: bounds.width)
        for ((caption, _), x) in zip(shown, origins) {
            caption.targetX = x
            // Nobody saw where it was before.
            if caption.presence == 0 { caption.x = x }
        }
        // A resized window moves the knobs without any glide.
        let resized = arrangedWidth != bounds.width
        arrangedWidth = bounds.width
        if resized || !animates {
            finishAnimation()
        } else if !captions.allSatisfy(\.isSettled) {
            startAnimation()
        }
        place()
    }

    private func startAnimation() {
        guard displayLink == nil else { return }
        let link = displayLink(target: self, selector: #selector(displayLinkFired(_:)))
        // A native slider drag spins its own run loop mode.
        link.add(to: .main, forMode: .common)
        displayLink = link
    }

    /// The link retains this view, so it only lives while something moves.
    private func stopDisplayLink() {
        displayLink?.invalidate()
        displayLink = nil
        lastFrame = nil
    }

    private func finishAnimation() {
        stopDisplayLink()
        captions.forEach { $0.settle() }
        place()
    }

    @objc private func displayLinkFired(_ link: CADisplayLink) {
        let elapsed = lastFrame.map { link.targetTimestamp - $0 } ?? link.duration
        lastFrame = link.targetTimestamp
        // A late frame must not turn the glide back into a jump.
        advance(by: min(max(elapsed, 0), 1.0 / 30))
    }

    func advance(by time: TimeInterval) {
        let step = CGFloat(time), rate = CGFloat(Self.glideRate), fade = CGFloat(time / Self.fadeTime)
        let decay = CGFloat(exp(-Self.glideRate * time))
        for caption in captions {
            let distance = caption.x - caption.targetX, push = caption.velocity + rate * distance
            caption.x = caption.targetX + (distance + push * step) * decay
            caption.velocity = (caption.velocity - rate * push * step) * decay
            if abs(caption.targetX - caption.x) < 0.25, abs(caption.velocity) < 10 {
                caption.x = caption.targetX
                caption.velocity = 0
            }
            caption.presence = caption.isShown ? min(1, caption.presence + fade) : max(0, caption.presence - fade)
            caption.rewording = min(1, caption.rewording + fade)
        }
        if captions.allSatisfy(\.isSettled) { stopDisplayLink() }
        place()
    }

    private func place() {
        for caption in captions {
            let frame = textFrame(caption).insetBy(dx: -Self.textInset, dy: 0)
            var outgoingWidth: CGFloat = 0
            caption.outgoing.isHidden = caption.rewording == 1
            if !caption.outgoing.isHidden { outgoingWidth = ceil(caption.outgoing.cell?.cellSize.width ?? 0) }
            var visible = frame
            visible.size.width = max(frame.width, outgoingWidth)
            if caption === red, orange.presence > 0 {
                visible.size.width = max(0, min(visible.width, textFrame(orange).minX - Self.spacing / 2 - frame.minX))
            }
            caption.clip.frame = visible
            caption.clip.isHidden = caption.presence == 0 || visible.width == 0
            caption.clip.alphaValue = caption.presence
            caption.label.frame = NSRect(origin: .zero, size: frame.size)
            caption.outgoing.frame = NSRect(x: 0, y: 0, width: outgoingWidth, height: frame.height)
            // The two wordings barely overlap, which would be unreadable.
            caption.label.alphaValue = min(1, max(0, (caption.rewording - 0.4) / 0.6))
            caption.outgoing.alphaValue = max(0, 1 - caption.rewording / 0.6)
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
        let top = bounds.maxY - textHeight - 1
        let color: NSColor = isEnabled ? .tertiaryLabelColor : .quaternaryLabelColor
        for (caption, boundary) in [(red, QuotaProgressColor.red), (orange, .orange)] {
            let opacity = caption.presence
            guard let center = knobCenters[boundary], opacity > 0 else { continue }
            let text = textFrame(caption), knob = floor(center) + 0.5
            // A caption that had to move aside gets a bent line, so it never points at its neighbor.
            let end = floor(min(max(center, text.minX + 4), max(text.minX + 4, text.maxX - 4))) + 0.5
            let path = NSBezierPath()
            path.lineWidth = 1
            path.lineJoinStyle = .round
            path.move(to: NSPoint(x: knob, y: bounds.minY))
            if abs(end - knob) >= 1 {
                let bend = floor(top - Self.bendOffset) + 0.5
                path.line(to: NSPoint(x: knob, y: bend))
                path.line(to: NSPoint(x: end, y: bend))
            }
            path.line(to: NSPoint(x: end, y: top))
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current?.cgContext.setAlpha(opacity)
            color.setStroke()
            path.stroke()
            NSGraphicsContext.restoreGraphicsState()
        }
    }
}
