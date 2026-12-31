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
        slider.onPick = { [weak self] in self?.commit($1, for: $0) }
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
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
    private func commit(_ value: Int, for color: QuotaProgressColor) {
        guard values[color] != value else { return }
        values[color] = value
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

/// The text of each boundary on a color track, such as the name and value of a
/// reminder line, centered above its knob and tied to it by a leader line.
/// Neighbors move apart when their knobs are close.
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
    /// A caption on its way out fades together with its knob and stays whole next to the others,
    /// instead of quickly giving way to the one that takes its place.
    var leavesWithKnob = false

    private let captionsByColor: [QuotaProgressColor: Caption]
    /// The colors from left to right. Reversing them moves every caption across
    /// its neighbors, so they fade in at their new places instead.
    var order: [QuotaProgressColor] {
        didSet {
            guard order != oldValue else { return }
            captions.forEach { $0.presence = 0 }
            arrange()
        }
    }
    private var captions: [Caption] { order.compactMap { captionsByColor[$0] } }
    private var arrangedWidth: CGFloat = 0
    private var displayLink: CADisplayLink?
    private var lastFrame: CFTimeInterval?
    var animatesForTesting: Bool?
    var knobCenters: [QuotaProgressColor: CGFloat] = [:] { didSet { arrange() } }
    var isEnabled = true { didSet { updateColors() } }

    /// The second reminder line is never above the first, so red is on the left there.
    init(order: [QuotaProgressColor] = [.red, .orange]) {
        self.order = order
        captionsByColor = Dictionary(uniqueKeysWithValues: order.map { ($0, Caption()) })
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
        guard let caption = captionsByColor[color], caption.text != text || caption.isOff != isOff else { return }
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

    func text(for color: QuotaProgressColor) -> String { captionsByColor[color]?.text ?? "" }
    /// Where the text itself is, without the label's inner margins.
    func captionFrame(for color: QuotaProgressColor) -> NSRect? {
        guard let caption = captionsByColor[color], caption.isShown else { return nil }
        return textFrame(caption)
    }
    /// The part of a caption that is on screen, also while it goes away.
    func visibleFrame(for color: QuotaProgressColor) -> NSRect {
        guard let clip = captionsByColor[color]?.clip, !clip.isHidden else { return .zero }
        return clip.frame
    }
    func captionOpacity(for color: QuotaProgressColor) -> CGFloat { captionsByColor[color]?.presence ?? 0 }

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
        let shown = zip(captions, order).compactMap { caption, color in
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
        let step = CGFloat(time), rate = CGFloat(Self.glideRate), fade = CGFloat(time / Self.fadeTime), fadeOut = CGFloat(time / (leavesWithKnob ? QuotaColorThresholdSlider.fadeOutTime : Self.fadeTime))
        let decay = CGFloat(exp(-Self.glideRate * time))
        for caption in captions {
            let distance = caption.x - caption.targetX, push = caption.velocity + rate * distance
            caption.x = caption.targetX + (distance + push * step) * decay
            caption.velocity = (caption.velocity - rate * push * step) * decay
            if abs(caption.targetX - caption.x) < 0.25, abs(caption.velocity) < 10 {
                caption.x = caption.targetX
                caption.velocity = 0
            }
            caption.presence = caption.isShown ? min(1, caption.presence + fade) : max(0, caption.presence - fadeOut)
            caption.rewording = min(1, caption.rewording + fade)
        }
        if leavesWithKnob { pushLeavingCaptionsAside() }
        if captions.allSatisfy(\.isSettled) { stopDisplayLink() }
        place()
    }

    private func pushLeavingCaptionsAside() {
        let captions = captions
        for (index, caption) in captions.enumerated() where !caption.isShown {
            if let next = captions[(index + 1)...].first(where: \.isShown) {
                caption.x = min(caption.x, next.x - Self.spacing - caption.width)
            }
            if let previous = captions[..<index].last(where: \.isShown) {
                caption.x = max(caption.x, previous.x + previous.width + Self.spacing)
            }
            caption.targetX = caption.x
            caption.velocity = 0
        }
    }

    private func place() {
        let captions = captions
        for (index, caption) in captions.enumerated() {
            let frame = textFrame(caption).insetBy(dx: -Self.textInset, dy: 0)
            var outgoingWidth: CGFloat = 0
            caption.outgoing.isHidden = caption.rewording == 1
            if !caption.outgoing.isHidden { outgoingWidth = ceil(caption.outgoing.cell?.cellSize.width ?? 0) }
            var visible = frame
            visible.size.width = max(frame.width, outgoingWidth)
            // A caption on its way out makes room for the ones that stay.
            if let next = captions[(index + 1)...].first(where: { $0.presence > 0 }), next.isShown || !caption.isShown {
                visible.size.width = max(0, min(visible.width, textFrame(next).minX - Self.spacing / 2 - frame.minX))
            }
            if !caption.isShown, let previous = captions[..<index].last(where: \.isShown) {
                let cut = min(visible.width, max(0, textFrame(previous).maxX + Self.spacing / 2 - visible.minX))
                visible.origin.x += cut
                visible.size.width -= cut
            }
            caption.clip.frame = visible
            caption.clip.isHidden = caption.presence == 0 || visible.width == 0
            caption.clip.alphaValue = caption.presence
            caption.label.frame = NSRect(x: frame.minX - visible.minX, y: 0, width: frame.width, height: frame.height)
            caption.outgoing.frame = NSRect(x: frame.minX - visible.minX, y: 0, width: outgoingWidth, height: frame.height)
            // The two wordings barely overlap, which would be unreadable.
            caption.label.alphaValue = min(1, max(0, (caption.rewording - 0.4) / 0.6))
            caption.outgoing.alphaValue = max(0, 1 - caption.rewording / 0.6)
        }
        needsDisplay = true
    }

    /// Left edges of the captions, given left to right. Captions that would touch
    /// form a group, which stays centered over where its members want to be.
    static func origins(centers: [CGFloat], widths: [CGFloat], in width: CGFloat) -> [CGFloat] {
        // Without the room its predecessors take up, each caption only has to stay right of the last one.
        var offsets: [CGFloat] = [], end: CGFloat = 0
        for width in widths {
            offsets.append(end)
            end += width + spacing
        }
        let highest = max(0, width - (end - spacing))
        var groups: [(position: CGFloat, count: CGFloat)] = []
        for (index, offset) in offsets.enumerated() {
            var group = (position: centers[index] - widths[index] / 2 - offset, count: CGFloat(1))
            while let last = groups.last, last.position > group.position {
                let count = last.count + group.count
                group = ((last.position * last.count + group.position * group.count) / count, count)
                groups.removeLast()
            }
            groups.append(group)
        }
        let positions = groups.flatMap { Array(repeating: min(highest, max(0, $0.position)), count: Int($0.count)) }
        return zip(positions, offsets).map(+)
    }

    override func draw(_ dirtyRect: NSRect) {
        let top = bounds.maxY - textHeight - 1
        let color: NSColor = isEnabled ? .tertiaryLabelColor : .quaternaryLabelColor
        // Two knobs can meet. Their lines then replace each other instead of adding up to a darker one,
        // and the one that stays wins.
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        context.saveGState()
        context.beginTransparencyLayer(auxiliaryInfo: nil)
        defer {
            context.endTransparencyLayer()
            context.restoreGState()
        }
        context.setBlendMode(.copy)
        for (caption, boundary) in zip(captions, order).sorted(by: { $0.0.presence < $1.0.presence }) {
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
            context.setAlpha(opacity)
            color.setStroke()
            path.stroke()
        }
    }
}
