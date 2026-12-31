import AppKit
import OSLog

enum QuotaThresholdSliderMath {
    static let logicalTicks = Array(stride(from: 0, through: 100, by: 5))
    /// The scale mirrors the same 5% grid used by snapping so the
    /// dots are dense enough to be useful across a wide settings window.
    static let displayTicks = logicalTicks
    /// AppKit supplies the small set of native scale ticks underneath the
    /// denser contrast overlay. Keeping these independent avoids a continuous
    /// stock slider bar under the coloured quota track.
    static let nativeScaleTicks = [0, 25, 50, 75, 100]

    static func snapped(_ value: Double) -> Int {
        guard value.isFinite else { return 0 }
        return min(100, max(0, Int((value / 5).rounded()) * 5))
    }
}

/// Each boundary owns one native slider. macOS 26 gives it the Liquid Glass knob
/// and its glide and rebound only while the cell's drawing methods and the
/// slider's `mouseDown` are not overridden, so this class observes the slider
/// without overriding either and hides just the native bar.
private final class ThresholdInteractionSlider: NSSlider {
    let boundaryColor: QuotaProgressColor
    var onTrackingChanged: ((Double) -> Void)?
    var onTrackingEnded: (() -> Void)?
    var onKeyboardStep: ((_ delta: Int, _ isRepeat: Bool) -> Void)?

    init(boundaryColor: QuotaProgressColor) {
        self.boundaryColor = boundaryColor
        super.init(frame: .zero)
        if #unavailable(macOS 26.0) { cell = QuotaThresholdKnobCell() }
        configureCell()
        setAccessibilityElement(true)
        setAccessibilityRole(.slider)
        setAccessibilityMinValue(0)
        setAccessibilityMaxValue(100)
    }

    required init?(coder: NSCoder) { nil }

    private func configureCell() {
        minValue = 0
        maxValue = 100
        doubleValue = 0
        sliderType = .linear
        controlSize = .regular
        isContinuous = true
        // Native stops let AppKit own the snapping, glide, lift and rebound.
        // Correcting the value afterwards would make its glass knob jump.
        numberOfTickMarks = QuotaThresholdSliderMath.logicalTicks.count
        allowsTickMarkValuesOnly = true
        trackFillColor = .clear
        target = self
        action = #selector(valueChanged(_:))
    }

    var isNativeBarHidden: Bool {
        if cell is QuotaThresholdKnobCell { return true }
        let layers = nativeBarLayers
        return !layers.isEmpty && layers.allSatisfy(\.isHidden)
    }

    /// The bar layers are the only ones as thin as the public `barRect`; the
    /// knob and its glass layers are all taller. macOS 26 puts them directly in
    /// the slider's inner view, macOS 27 one container layer deeper.
    private var nativeBarLayers: [CALayer] {
        guard let cell = cell as? NSSliderCell else { return [] }
        let maximumHeight = cell.barRect(flipped: isFlipped).height + 1
        let children: [CALayer] = subviews.compactMap(\.layer).flatMap { $0.sublayers ?? [] }
        let grandchildren: [CALayer] = children.flatMap { $0.sublayers ?? [] }
        return (children + grandchildren)
            .filter { $0.frame.height > 0 && $0.frame.height <= maximumHeight }
    }

    /// AppKit rebuilds these layers when the knob lifts into glass and when it
    /// settles, so this runs before every commit. If a system version renders
    /// the bar some other way, correct track colours win over the glass knob.
    func hideNativeBar() {
        guard !(cell is QuotaThresholdKnobCell) else { return }
        let layers = nativeBarLayers
        guard layers.isEmpty else {
            passesWithoutNativeBar = 0
            let visible = layers.filter { !$0.isHidden }
            guard !visible.isEmpty else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            visible.forEach { $0.isHidden = true }
            CATransaction.commit()
            return
        }
        guard window?.occlusionState.contains(.visible) == true, !isHiddenOrHasHiddenAncestor,
              !bounds.isEmpty, !needsLayout else { return }
        passesWithoutNativeBar += 1
        guard passesWithoutNativeBar >= Self.passesBeforeKnobCellFallback else { return }
        Self.logger.notice("quota native slider bar layers not found; using the custom knob cell")
        let value = doubleValue
        let enabled = isEnabled
        cell = QuotaThresholdKnobCell()
        configureCell()
        doubleValue = value
        isEnabled = enabled
        needsDisplay = true
    }

    private var passesWithoutNativeBar = 0
    private static let passesBeforeKnobCellFallback = 20

    @objc private func valueChanged(_ sender: NSSlider) {
        Self.logger.debug("quota native slider valueChanged color=\(self.boundaryColor.rawValue, privacy: .public) raw=\(sender.doubleValue, privacy: .public)")
        onTrackingChanged?(sender.doubleValue)
        if NSApp.currentEvent?.type == .leftMouseUp { onTrackingEnded?() }
    }

    override func keyDown(with event: NSEvent) {
        guard let characters = event.charactersIgnoringModifiers else {
            super.keyDown(with: event)
            return
        }
        switch characters {
        case "\u{F702}", "\u{F700}": onKeyboardStep?(-5, event.isARepeat)
        case "\u{F703}", "\u{F701}": onKeyboardStep?(5, event.isARepeat)
        default: super.keyDown(with: event)
        }
    }

    private static let logger = Logger(subsystem: "com.huanmeng06.BalanceBar", category: "QuotaThresholdSlider")
}

/// Leaves the semantic colour track visible by not drawing the native bar.
/// Overriding cell drawing also makes AppKit use its non-glass knob, so this is
/// only for systems without the Liquid Glass slider.
private final class QuotaThresholdKnobCell: NSSliderCell {
    override func drawBar(inside rect: NSRect, flipped: Bool) {}
}

/// Lays out after its sibling sliders. AppKit can rebuild their bar layers in the
/// layout phase of any commit.
private final class QuotaNativeBarHidingView: NSView {
    var onLayout: (() -> Void)?

    override func layout() {
        super.layout()
        onLayout?()
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// The semantic colour track is a single continuous source beneath the native
/// knobs.
private final class QuotaThresholdTrackView: NSView {
    weak var owner: QuotaColorThresholdSlider?

    override func draw(_ dirtyRect: NSRect) {
        owner?.drawTrack(in: self)
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class QuotaNativeScaleSlider: NSSlider {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        minValue = 0
        maxValue = 100
        doubleValue = 0
        sliderType = .linear
        controlSize = .regular
        isContinuous = true
        autoresizingMask = []
        numberOfTickMarks = QuotaThresholdSliderMath.nativeScaleTicks.count
        tickMarkPosition = .below
        allowsTickMarkValuesOnly = false
        target = nil
        action = nil
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Clips one stock scale slider down to the exact rect returned by AppKit for
/// its single native tick. Each clip is independent so the other stock
/// slider content cannot form one continuous scale bar.
private final class QuotaNativeTickClipView: NSView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        autoresizesSubviews = false
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Adds the higher-contrast point presentation requested for the scale while
/// the stock AppKit sliders continue to provide the underlying tick positions.
private final class QuotaScaleTickOverlay: NSView {
    static let dotDiameter: CGFloat = 2
    private(set) var tickCenters: [CGFloat] = [] {
        didSet { needsDisplay = true }
    }

    var usesSecondaryLabelColor: Bool { tickColor.isEqual(NSColor.secondaryLabelColor) }

    private let tickColor = NSColor.secondaryLabelColor

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    func setTickCenters(_ centers: [CGFloat]) {
        tickCenters = centers
    }

    override func draw(_ dirtyRect: NSRect) {
        let diameter = Self.dotDiameter
        let y = bounds.midY - diameter / 2
        tickColor.setFill()
        for center in tickCenters {
            let dot = NSRect(x: center - diameter / 2, y: y, width: diameter, height: diameter)
            guard dot.intersects(dirtyRect) else { continue }
            NSBezierPath(roundedRect: dot, xRadius: 0.5, yRadius: 0.5).fill()
        }
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

/// Owns only the scale underneath the quota slider. Keeping this separate from
/// the semantic track prevents native tick rendering from changing the
/// colour-track drawing or native slider event path.
final class DashboardSliderScaleView: NSView {
    private let nativeSliders = QuotaThresholdSliderMath.nativeScaleTicks.map { _ in
        QuotaNativeScaleSlider(frame: .zero)
    }
    private let nativeTickClipViews = QuotaThresholdSliderMath.nativeScaleTicks.map { _ in
        QuotaNativeTickClipView(frame: .zero)
    }
    private let tickOverlay = QuotaScaleTickOverlay(frame: .zero)
    var positionForValue: ((Int) -> CGFloat?)?

    var displayTicks: [Int] { QuotaThresholdSliderMath.displayTicks }
    var resolvedTickCenters: [Int: CGFloat] {
        Dictionary(uniqueKeysWithValues: displayTicks.compactMap { value in
            positionForValue?(value).map { (value, $0) }
        })
    }
    var nativeTickMarkCount: Int { nativeSliders.first?.numberOfTickMarks ?? 0 }
    var nativeTickRendererCount: Int { nativeSliders.count }
    var nativeTickMarkPosition: NSSlider.TickMarkPosition {
        nativeSliders.first?.tickMarkPosition ?? .below
    }
    var allowsNativeTickMarkValuesOnly: Bool {
        nativeSliders.first?.allowsTickMarkValuesOnly ?? false
    }
    var usesNativeTickMarks: Bool {
        nativeSliders.count == QuotaThresholdSliderMath.nativeScaleTicks.count && nativeSliders.allSatisfy { slider in
            slider.numberOfTickMarks == QuotaThresholdSliderMath.nativeScaleTicks.count &&
                slider.cell.map { type(of: $0) == NSSliderCell.self } ?? false
        }
    }
    var allRenderersUseStockCells: Bool { usesNativeTickMarks }
    var textLabelCount: Int { subviews.compactMap { $0 as? NSTextField }.count }
    var nativeTickCenters: [Int: CGFloat] {
        Dictionary(uniqueKeysWithValues: nativeSliders.enumerated().map { index, slider in
            let tickRect = slider.rectOfTickMark(at: index)
            let center = slider.convert(NSPoint(x: tickRect.midX, y: tickRect.midY), to: self)
            let value = QuotaThresholdSliderMath.nativeScaleTicks[index]
            return (value, center.x)
        })
    }
    var nativeTickBandsInScaleView: [NSRect] {
        nativeSliders.enumerated().map { index, slider in
            let tickRect = slider.rectOfTickMark(at: index)
            return slider.convert(tickRect, to: self)
        }
    }
    var nativeTickClipFrames: [NSRect] { nativeTickClipViews.map(\.frame) }
    var highContrastTickCount: Int { tickOverlay.tickCenters.count }
    var highContrastTickCenters: [CGFloat] { tickOverlay.tickCenters }
    var usesSecondaryLabelColorForHighContrastTicks: Bool { tickOverlay.usesSecondaryLabelColor }
    var highContrastTickDiameter: CGFloat { QuotaScaleTickOverlay.dotDiameter }
    var nativeTickMarksAreFullyVisible: Bool {
        guard nativeSliders.count == QuotaThresholdSliderMath.nativeScaleTicks.count else { return false }
        return zip(nativeSliders, nativeTickClipViews).enumerated().allSatisfy { index, pair in
            let (slider, clipView) = pair
            let tickRect = slider.rectOfTickMark(at: index)
            let rectInClip = slider.convert(tickRect, to: clipView)
            let intersection = rectInClip.intersection(clipView.bounds)
            return intersection.width > 0 && intersection.height > 0
        }
    }
    var nativeTickClipsAreDiscrete: Bool {
        let frames = nativeTickClipFrames
        return frames.count == QuotaThresholdSliderMath.nativeScaleTicks.count && zip(frames, frames.dropFirst()).allSatisfy {
            !$0.intersects($1)
        }
    }
    var requiredHeight: CGFloat {
        max(nativeSliders.first?.rectOfTickMark(at: 0).height ?? 0, QuotaScaleTickOverlay.dotDiameter)
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        autoresizesSubviews = false
        for (slider, clipView) in zip(nativeSliders, nativeTickClipViews) {
            clipView.addSubview(slider)
            addSubview(clipView)
        }
        addSubview(tickOverlay)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }

        let lowerEndpoint = positionForValue?(0) ?? bounds.minX
        let upperEndpoint = positionForValue?(100) ?? bounds.maxX
        let sliderWidth = max(1, abs(upperEndpoint - lowerEndpoint))
        let sliderOriginX = min(lowerEndpoint, upperEndpoint)
        let sliderHeight = max(28, nativeSliders.first?.intrinsicContentSize.height ?? 28)
        tickOverlay.frame = bounds

        for (index, pair) in zip(nativeSliders, nativeTickClipViews).enumerated() {
            let (slider, clipView) = pair
            clipView.frame = bounds
            slider.frame = NSRect(x: 0, y: 0, width: sliderWidth, height: sliderHeight)
            clipView.layoutSubtreeIfNeeded()
            let tickRect = slider.rectOfTickMark(at: index)
            let tickCenterX = sliderOriginX + tickRect.midX
            clipView.frame = NSRect(
                x: tickCenterX - tickRect.width / 2,
                y: bounds.minY,
                width: tickRect.width,
                height: min(tickRect.height, bounds.height)
            )
            slider.frame = NSRect(
                x: sliderOriginX - clipView.frame.minX,
                y: -tickRect.minY,
                width: sliderWidth,
                height: sliderHeight
            )
        }
        tickOverlay.setTickCenters(displayTicks.compactMap { positionForValue?($0) })
    }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

enum QuotaThresholdTrackGeometry {
    static func customColorTrackRect(from nativeBarRect: NSRect) -> NSRect {
        nativeBarRect
    }
}

final class QuotaColorThresholdSlider: NSControl {
    struct DebugThumbState: Equatable {
        let color: QuotaProgressColor
        let minimumValue: Double
        let maximumValue: Double
        let value: Double
        let knobMidX: CGFloat
        let knobMidY: CGFloat
    }

    /// A render-observable portion of the coloured track, used to verify that
    /// it follows the native knob during continuous tracking.
    struct DebugColorTrackSegment: Equatable {
        let color: QuotaProgressColor
        let frame: NSRect
    }

    private var configurationStorage: QuotaProgressColorConfiguration
    private var boundarySliders: [QuotaProgressColor: ThresholdInteractionSlider] = [:]
    private let trackView = QuotaThresholdTrackView()
    private let scaleView = DashboardSliderScaleView()
    private var activeBoundaryColor: QuotaProgressColor?
    private var trackingColor: QuotaProgressColor?
    private var focusedColor: QuotaProgressColor?
    private var nativeBarObserver: CFRunLoopObserver?
    private var trackingMonitor: Any?
    /// The stop a pressed native slider may still report after an external
    /// configuration has replaced it.
    private var supersededTrackedStop: Int?
    private var drawnBoundaryCenters: [CGFloat?] = []
    private let nativeBarHidingView = QuotaNativeBarHidingView(frame: .zero)
    private var hidesNativeBarsInLayoutUntil: TimeInterval = 0
    private let geometryProbe: NSSlider = {
        let slider = NSSlider()
        slider.minValue = 0
        slider.maxValue = 100
        slider.doubleValue = 0
        slider.sliderType = .linear
        slider.controlSize = .regular
        slider.isContinuous = true
        slider.numberOfTickMarks = 0
        slider.trackFillColor = .clear
        return slider
    }()
    /// A knob that leaves no room for the color on one side of it. Until it is released there it can
    /// still come back, so the stored configuration keeps that color at its smallest range.
    private var squeeze: (knob: QuotaProgressColor, stop: Int, color: QuotaProgressColor)?

    /// Knobs whose boundary is gone. They finish their glide while they and the removed colors fade out.
    private struct Departure {
        /// All colors before the change.
        let colors: [QuotaProgressColor]
        let sliders: [QuotaProgressColor: ThresholdInteractionSlider]
        var elapsed: TimeInterval = 0
        var presence: CGFloat { max(0, 1 - CGFloat(elapsed / QuotaColorThresholdSlider.fadeOutTime)) }
    }

    static let fadeOutTime: TimeInterval = 0.25
    /// A released knob still lands on its stop and turns from glass back to white before it may fade.
    static let landingTime: TimeInterval = 0.3
    private var landing: DispatchWorkItem?
    private var departure: Departure?
    private var departureLink: CADisplayLink?
    private var lastDepartureFrame: CFTimeInterval?
    private var reconciledColors: [QuotaProgressColor] = []
    var animatesForTesting: Bool?

    var axis: MenuBarQuotaValueMode = .remaining {
        didSet {
            guard oldValue != axis else { return }
            refreshConfigurationPresentation(reconcile: true)
        }
    }

    // The complement is its own inverse: use it at both boundaries between the UI and storage.
    private func axisValue(_ value: Int) -> Int { axis == .used ? 100 - value : value }
    private func axisValue(_ value: Double) -> Double { axis == .used ? 100 - value : value }

    var onChange: ((QuotaProgressColorConfiguration) -> Void)?
    /// The stop the user chose for one boundary, also when the knob already sat there.
    /// A page may have saved a value between two stops that this track can only show rounded.
    var onPick: ((QuotaProgressColor, Int) -> Void)?
    /// Names a boundary for VoiceOver. The default is its color.
    var boundaryLabel: ((QuotaProgressColor) -> String)? { didSet { synchronizeBoundarySliders() } }
    /// The VoiceOver text of a value.
    var valueText: (Int) -> String = { "\($0)%" } { didSet { synchronizeBoundarySliders() } }
    /// Lets a knob reach its neighbor or the end of the track, as long as more than two colors are left.
    /// Called with the color that has no room there and the configuration without it, once the knob
    /// stays: on release, or at once for the keyboard and VoiceOver.
    var onRemoveColor: ((QuotaProgressColor, QuotaProgressColorConfiguration) -> Void)?
    /// Reports the value at every knob, in the direction of `axis`.
    var onShownValuesChange: (([QuotaProgressColor: Int]) -> Void)? { didSet { synchronizeBoundarySliders() } }
    /// Reports every knob center in this view's coordinates, also while AppKit animates a knob.
    var onKnobCentersChange: (([QuotaProgressColor: CGFloat]) -> Void)?
    private var reportedKnobCenters: [QuotaProgressColor: CGFloat] = [:]
    var configuration: QuotaProgressColorConfiguration {
        get { configurationStorage }
        set { applyExternalConfiguration(newValue.normalized()) }
    }
    /// Logical thumb count: one boundary between each adjacent enabled colour.
    var thumbCount: Int { activeBoundaries.count }
    var thumbIdentitySet: Set<ObjectIdentifier> { Set(boundarySliders.values.map(ObjectIdentifier.init)) }
    var nativeThumbSliders: [NSSlider] { activeBoundaries.compactMap { slider(for: $0.0) } }
    var nativeSliderBoundaryColors: [QuotaProgressColor] { activeBoundaries.compactMap { slider(for: $0.0)?.boundaryColor } }
    var nativeSliderIdentityByColor: [QuotaProgressColor: ObjectIdentifier] {
        Dictionary(uniqueKeysWithValues: boundarySliders.map { ($0.key, ObjectIdentifier($0.value)) })
    }
    var nativeSliderCellIdentityByColor: [QuotaProgressColor: ObjectIdentifier] {
        Dictionary(uniqueKeysWithValues: boundarySliders.compactMap { color, slider in
            slider.cell.map { (color, ObjectIdentifier($0)) }
        })
    }
    var debugScaleTicks: [Int] { scaleView.displayTicks }
    var debugScaleTickCenters: [Int: CGFloat] { scaleView.resolvedTickCenters }
    var debugScaleGeometryTickCenters: [Int: CGFloat] {
        Dictionary(uniqueKeysWithValues: scaleView.displayTicks.compactMap { value in
            stableKnobCenter(for: value).map { (value, $0) }
        })
    }
    var debugScaleNativeTickMarkCount: Int { scaleView.nativeTickMarkCount }
    var debugScaleNativeTickRendererCount: Int { scaleView.nativeTickRendererCount }
    var debugScaleNativeTickMarkPosition: NSSlider.TickMarkPosition { scaleView.nativeTickMarkPosition }
    var debugScaleAllowsNativeTickMarkValuesOnly: Bool { scaleView.allowsNativeTickMarkValuesOnly }
    var debugScaleUsesNativeTickMarks: Bool { scaleView.usesNativeTickMarks }
    var debugScaleAllRenderersUseStockCells: Bool { scaleView.allRenderersUseStockCells }
    var debugScaleTextLabelCount: Int { scaleView.textLabelCount }
    var debugScaleNativeTickCenters: [Int: CGFloat] { scaleView.nativeTickCenters }
    var debugScaleNativeTickBands: [NSRect] { scaleView.nativeTickBandsInScaleView }
    var debugScaleNativeTickClipFrames: [NSRect] { scaleView.nativeTickClipFrames }
    var debugScaleNativeTickMarksAreFullyVisible: Bool { scaleView.nativeTickMarksAreFullyVisible }
    var debugScaleNativeTickClipsAreDiscrete: Bool { scaleView.nativeTickClipsAreDiscrete }
    var debugScaleHighContrastTickCount: Int { scaleView.highContrastTickCount }
    var debugScaleHighContrastTickCenters: [CGFloat] { scaleView.highContrastTickCenters }
    var debugScaleUsesSecondaryLabelColorForHighContrastTicks: Bool {
        scaleView.usesSecondaryLabelColorForHighContrastTicks
    }
    var debugScaleHighContrastTickDiameter: CGFloat { scaleView.highContrastTickDiameter }
    var debugScaleRequiredHeight: CGFloat { scaleView.requiredHeight }
    var debugScaleFrame: NSRect { scaleView.frame }
    var debugSliderFrame: NSRect { sliderFrame }
    var debugScaleGapBelowNativeTrack: CGFloat { nativeTrackRect.minY - scaleView.frame.maxY }
    var debugScaleDrawsBelowKnobs: Bool {
        guard let scaleIndex = subviews.firstIndex(where: { $0 === scaleView }) else { return false }
        return nativeThumbSliders.allSatisfy { knob in
            guard let knobIndex = subviews.firstIndex(where: { $0 === knob }) else { return false }
            return scaleIndex < knobIndex
        }
    }
    var debugScaleDoesNotHitTest: Bool {
        scaleView.hitTest(NSPoint(x: scaleView.bounds.midX, y: scaleView.bounds.midY)) == nil
    }
    var debugNativeSliderAlphaByColor: [QuotaProgressColor: CGFloat] {
        Dictionary(uniqueKeysWithValues: boundarySliders.map { ($0.key, $0.value.alphaValue) })
    }
    var usesNSSliderThumbs: Bool { nativeThumbSliders.allSatisfy { $0.superview === self } }
    var usesCustomSliderCell: Bool { nativeThumbSliders.contains { !($0.cell is NSSliderCell) } }
    /// The single custom source for the semantic colour track.
    var debugColorTrackSourceFrames: [NSRect] { [trackView.frame] }
    var debugNativeSliderBarIsSuppressed: Bool { boundarySliders.values.allSatisfy(\.isNativeBarHidden) }
    var debugNativeTrackRect: NSRect { nativeTrackRect }
    var debugCustomColorTrackRect: NSRect {
        QuotaThresholdTrackGeometry.customColorTrackRect(from: nativeTrackRect)
    }
    var debugRenderedColorBoundaryCenters: [QuotaProgressColor: CGFloat] {
        Dictionary(uniqueKeysWithValues: activeBoundaries.compactMap { color, _ in
            stableKnobCenter(for: color).map { (color, $0) }
        })
    }
    var debugRenderedColorTrackSegments: [DebugColorTrackSegment] {
        renderedColorTrackSegments(in: self)
    }
    var debugHasContinuousColorTrackUnderNativeKnob: Bool {
        activeBoundaries.allSatisfy { color, _ in
            guard let knob = knobRect(for: color) else { return false }
            return renderedColorTrackSegments(in: self).contains {
                $0.frame.minX <= knob.midX && $0.frame.maxX >= knob.midX && $0.frame.intersects(knob)
            }
        }
    }
    var debugDepartingColorTrackSegments: [DebugColorTrackSegment] { departingColorTrackSegments(in: self) }
    var debugDepartingSliders: [NSSlider] { departure.map { Array($0.sliders.values) } ?? [] }
    var debugThumbStates: [DebugThumbState] {
        layoutSubtreeIfNeeded()
        return activeBoundaries.compactMap { color, value in
            guard let knob = knobRect(for: color), let cell = cell(for: color), let slider = slider(for: color) else { return nil }
            return DebugThumbState(
                color: color,
                minimumValue: cell.minValue,
                maximumValue: cell.maxValue,
                value: slider.doubleValue,
                knobMidX: knob.midX,
                knobMidY: knob.midY
            )
        }
    }

    init(configuration: QuotaProgressColorConfiguration) {
        configurationStorage = configuration.normalized()
        super.init(frame: .zero)
        identifier = NSUserInterfaceItemIdentifier("quotaProgressThresholdSlider")
        setAccessibilityRole(.group)

        trackView.owner = self
        trackView.wantsLayer = false
        nativeBarHidingView.onLayout = { [weak self] in self?.hideNativeBars() }
        addSubview(trackView)
        reconcileBoundarySliders()
        scaleView.positionForValue = { [weak self] value in
            guard let self else { return nil }
            guard let center = self.stableKnobCenter(for: value) else { return nil }
            return center - self.scaleView.frame.minX + self.scaleView.bounds.minX
        }
        scaleView.setAccessibilityElement(false)
        // Keep the scale in the same vertical position, but below every knob.
        // A dot aligned with a boundary must disappear behind its knob rather
        // than being painted on top of it.
        addSubview(scaleView, positioned: .above, relativeTo: trackView)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let nativeBarObserver { CFRunLoopObserverInvalidate(nativeBarObserver) }
        if let trackingMonitor { NSEvent.removeMonitor(trackingMonitor) }
    }

    func teardown() {
        trackingColor = nil
        squeeze = nil
        finishDeparture()
        synchronizeBoundarySliders()
        invalidateVisuals()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { teardown() }
        updateNativeBarObserver()
        updateTrackingMonitor()
    }

    /// Observes presses without handling them, so the event still reaches the
    /// native slider's own view.
    private func updateTrackingMonitor() {
        if let trackingMonitor { NSEvent.removeMonitor(trackingMonitor) }
        trackingMonitor = nil
        guard window != nil else { return }
        trackingMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .leftMouseUp]) { [weak self] event in
            self?.observeTracking(event)
            return event
        }
    }

    private func observeTracking(_ event: NSEvent) {
        guard event.type == .leftMouseDown else {
            // The native slider handles the release after this monitor returns.
            DispatchQueue.main.async { [weak self] in
                guard let self, let trackingColor = self.trackingColor else { return }
                self.finishTracking(color: trackingColor)
            }
            return
        }
        guard event.window === window else { return }
        // Pressing anything but the landing knob would otherwise bring its color back.
        if let squeeze, pressedKnob(event) != squeeze.knob { removeSqueezedColor() }
        if let color = pressedKnob(event) { beginTracking(color: color) }
    }

    private func pressedKnob(_ event: NSEvent) -> QuotaProgressColor? {
        guard let contentView = window?.contentView,
              let hitView = (contentView.superview ?? contentView).hitTest(event.locationInWindow) else { return nil }
        return boundarySliders.first { hitView.isDescendant(of: $0.value) }?.key
    }

    /// Runs just before Core Animation's own commit observer (order 2,000,000),
    /// including while a native drag spins the event-tracking run loop mode.
    private func updateNativeBarObserver() {
        if let nativeBarObserver { CFRunLoopObserverInvalidate(nativeBarObserver) }
        nativeBarObserver = nil
        guard window != nil else { return }
        let activities: CFRunLoopActivity = [.beforeWaiting, .exit]
        let observer = CFRunLoopObserverCreateWithHandler(nil, activities.rawValue, true, 1_999_000) { [weak self] _, _ in
            guard let self else { return }
            self.hideNativeBars()
            self.keepColorTrackOnKnobs()
            self.reportKnobCenters()
            // Only while the native knob can still be animating.
            if self.trackingColor != nil || ProcessInfo.processInfo.systemUptime < self.hidesNativeBarsInLayoutUntil {
                self.nativeBarHidingView.needsLayout = true
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
        nativeBarObserver = observer
    }

    private func hideNativeBars() {
        boundarySliders.values.forEach { $0.hideNativeBar() }
        departure?.sliders.values.forEach { $0.hideNativeBar() }
    }

    /// AppKit animates the knobs without telling this view, so redraw the colour
    /// track in the same frame whenever a knob is no longer where it was drawn.
    private func keepColorTrackOnKnobs() {
        guard activeBoundaries.map({ knobRect(for: $0.0)?.midX }) != drawnBoundaryCenters else { return }
        trackView.needsDisplay = true
        trackView.displayIfNeeded()
    }

    private func reportKnobCenters() {
        guard let onKnobCentersChange else { return }
        var centers = departure?.sliders.compactMapValues { knobRect(of: $0)?.midX } ?? [:]
        for (color, _) in activeBoundaries { centers[color] = stableKnobCenter(for: color) }
        guard centers != reportedKnobCenters else { return }
        reportedKnobCenters = centers
        onKnobCentersChange(centers)
    }

    override var intrinsicContentSize: NSSize {
        NSSize(
            width: 300,
            height: Self.sliderRegionHeight + scaleView.requiredHeight
        )
    }

    private static let sliderRegionHeight: CGFloat = 34
    private static let scaleGapBelowNativeTrack: CGFloat = 3

    private var sliderRegionFrame: NSRect {
        let height = min(Self.sliderRegionHeight, max(0, bounds.height))
        return NSRect(
            x: bounds.minX,
            y: bounds.maxY - height,
            width: bounds.width,
            height: height
        )
    }
    private var sliderFrame: NSRect {
        let region = sliderRegionFrame
        return NSRect(x: region.minX, y: region.midY - 14, width: region.width, height: 28)
    }
    private var scaleFrame: NSRect {
        let scaleHeight = scaleView.requiredHeight
        let desiredMinY = stableNativeTrackRect.minY - scaleHeight - Self.scaleGapBelowNativeTrack
        return NSRect(
            x: bounds.minX,
            y: max(bounds.minY, desiredMinY),
            width: bounds.width,
            height: min(scaleHeight, max(0, bounds.height))
        )
    }
    private var nativeTrackRect: NSRect {
        guard let slider = boundarySliders.values.first,
              let cell = slider.cell as? NSSliderCell else {
            return sliderFrame
        }
        return slider.convert(cell.barRect(flipped: slider.isFlipped), to: self)
    }
    private var stableNativeTrackRect: NSRect {
        geometryProbe.frame = sliderFrame
        geometryProbe.doubleValue = 100
        geometryProbe.doubleValue = 0
        geometryProbe.layoutSubtreeIfNeeded()
        guard let cell = geometryProbe.cell as? NSSliderCell else { return sliderFrame }
        let bar = cell.barRect(flipped: geometryProbe.isFlipped)
        return NSRect(
            x: geometryProbe.frame.minX + bar.minX,
            y: geometryProbe.frame.minY + bar.minY,
            width: bar.width,
            height: bar.height
        )
    }
    private var activeBoundaries: [(QuotaProgressColor, Int)] {
        configurationStorage.enabledColorsInOrder.dropLast().compactMap { color in
            configurationStorage.boundary(after: color).map { (color, squeeze?.knob == color ? squeeze?.stop ?? $0 : $0) }
        }
    }

    private func slider(for color: QuotaProgressColor) -> ThresholdInteractionSlider? {
        boundarySliders[color]
    }

    override func layout() {
        super.layout()
        trackView.frame = bounds
        for slider in boundarySliders.values { slider.frame = sliderFrame }
        departure?.sliders.values.forEach { $0.frame = sliderFrame }
        synchronizeBoundarySliders()
        scaleView.frame = scaleFrame
        reportKnobCenters()
        invalidateVisuals()
    }

    private func makeBoundarySlider(for color: QuotaProgressColor) -> ThresholdInteractionSlider {
        let slider = ThresholdInteractionSlider(boundaryColor: color)
        slider.onTrackingChanged = { [weak self] value in
            self?.applyTrackedBoundaryChange(color: color, value: value)
        }
        slider.onTrackingEnded = { [weak self] in self?.finishTracking(color: color) }
        slider.onKeyboardStep = { [weak self] in self?.stepBoundary(color: color, by: $0, isRepeat: $1) }
        addSubview(slider)
        return slider
    }

    private func reconcileBoundarySliders() {
        let orderedColors = activeBoundaries.map(\.0)
        let wanted = Set(orderedColors)
        finishDeparture()
        let leaving = boundarySliders.filter { !wanted.contains($0.key) }
        leaving.keys.forEach { boundarySliders.removeValue(forKey: $0) }
        startDeparture(of: leaving, from: reconciledColors)
        reconciledColors = configurationStorage.enabledColorsInOrder
        for color in orderedColors where boundarySliders[color] == nil {
            boundarySliders[color] = makeBoundarySlider(for: color)
        }
        if activeBoundaryColor == nil || !wanted.contains(activeBoundaryColor!) {
            activeBoundaryColor = activeBoundaries.first?.0
        }
        addSubview(nativeBarHidingView)
        synchronizeBoundarySliders()
        needsLayout = true
        needsDisplay = true
    }

    private func startDeparture(of sliders: [QuotaProgressColor: ThresholdInteractionSlider], from colors: [QuotaProgressColor]) {
        guard !sliders.isEmpty else { return }
        // For a moment after a release AppKit draws the knob in a glass layer that ignores any
        // opacity set on the slider, so a slider that was never pressed fades in its place.
        let wasJustReleased = ProcessInfo.processInfo.systemUptime < hidesNativeBarsInLayoutUntil
        let sliders = wasJustReleased ? sliders.mapValues(replacement) : sliders
        for slider in sliders.values {
            slider.onTrackingChanged = nil
            slider.onTrackingEnded = nil
            slider.onKeyboardStep = nil
            slider.setAccessibilityElement(false)
        }
        departure = Departure(colors: colors, sliders: sliders)
        guard animatesForTesting ?? (window?.occlusionState.contains(.visible) == true && !isHiddenOrHasHiddenAncestor
            && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) else { return finishDeparture() }
        guard animatesForTesting == nil else { return }
        let link = displayLink(target: self, selector: #selector(departureLinkFired(_:)))
        link.add(to: .main, forMode: .common)
        departureLink = link
    }

    private func replacement(for slider: ThresholdInteractionSlider) -> ThresholdInteractionSlider {
        let replacement = ThresholdInteractionSlider(boundaryColor: slider.boundaryColor)
        replacement.frame = slider.frame
        replacement.doubleValue = slider.doubleValue
        replacement.isEnabled = slider.isEnabled
        addSubview(replacement)
        slider.removeFromSuperview()
        return replacement
    }

    @objc private func departureLinkFired(_ link: CADisplayLink) {
        let elapsed = lastDepartureFrame.map { link.targetTimestamp - $0 } ?? link.duration
        lastDepartureFrame = link.targetTimestamp
        advanceDeparture(by: min(max(elapsed, 0), 1.0 / 30))
    }

    func advanceDeparture(by time: TimeInterval) {
        departure?.elapsed += time
        guard let departure, departure.presence > 0 else { return finishDeparture() }
        departure.sliders.values.forEach { $0.alphaValue = departure.presence }
        trackView.needsDisplay = true
    }

    /// The link retains this view, so it only lives while something fades.
    private func finishDeparture() {
        departureLink?.invalidate()
        departureLink = nil
        lastDepartureFrame = nil
        guard let departure else { return }
        self.departure = nil
        departure.sliders.values.forEach { $0.removeFromSuperview() }
        trackView.needsDisplay = true
    }

    private func synchronizeBoundarySliders() {
        for (color, value) in activeBoundaries {
            guard let slider = slider(for: color) else { continue }
            // Writing even an unchanged value restarts the native animation.
            let stop = Double(axisValue(value))
            if trackingColor != color, abs(slider.doubleValue - stop) > 0.01 { slider.doubleValue = stop }
            updateInteractionAccessibility(for: color, value: value)
        }
        onShownValuesChange?(Dictionary(uniqueKeysWithValues: activeBoundaries.map { ($0.0, axisValue($0.1)) }))
    }

    /// The last two colors always stay.
    private var canRemoveColor: Bool { onRemoveColor != nil && configurationStorage.enabledColors.count > 2 }

    private func allowedAxisRange(for color: QuotaProgressColor) -> ClosedRange<Double> {
        guard let range = configurationStorage.allowedRange(after: color) else { return 0...100 }
        // One step further, the color on that side has no room left.
        let extra = canRemoveColor ? QuotaProgressColorConfiguration.step : 0
        let first = axisValue(range.lowerBound - extra)
        let second = axisValue(range.upperBound + extra)
        return Double(min(first, second))...Double(max(first, second))
    }

    private func applyExternalConfiguration(_ value: QuotaProgressColorConfiguration) {
        guard value != configurationStorage else { return }
        let colorsChanged = configurationStorage.enabledColors != value.enabledColors
        if let trackingColor, let slider = slider(for: trackingColor), let boundary = value.boundary(after: trackingColor),
           boundary != activeBoundaries.first(where: { $0.0 == trackingColor })?.1 {
            supersededTrackedStop = QuotaThresholdSliderMath.snapped(slider.doubleValue)
            slider.doubleValue = Double(axisValue(boundary))
        }
        configurationStorage = value
        refreshConfigurationPresentation(reconcile: colorsChanged)
    }

    private func refreshConfigurationPresentation(reconcile: Bool) {
        squeeze = nil
        if reconcile {
            trackingColor = nil
            if let focusedColor, !configurationStorage.enabledColors.contains(focusedColor) { self.focusedColor = nil }
            reconcileBoundarySliders()
        } else {
            synchronizeBoundarySliders()
        }
        needsDisplay = true
        needsLayout = true
        invalidateVisuals()
    }

    private func beginTracking(color: QuotaProgressColor) {
        // The next release starts its own landing.
        landing?.cancel()
        nativeBarHidingView.needsLayout = true
        supersededTrackedStop = nil
        activeBoundaryColor = color
        focusedColor = color
        trackingColor = color
        invalidateVisuals()
    }

    private func applyTrackedBoundaryChange(color: QuotaProgressColor, value: Double) {
        let old = configurationStorage.boundary(after: color) ?? 0
        guard let slider = slider(for: color) else { return }
        if trackingColor == color, let supersededTrackedStop {
            guard QuotaThresholdSliderMath.snapped(value) != supersededTrackedStop else {
                slider.doubleValue = Double(axisValue(old))
                return
            }
            self.supersededTrackedStop = nil
        }
        let allowedRange = allowedAxisRange(for: color)
        let rawAxisValue = min(allowedRange.upperBound, max(allowedRange.lowerBound, value))
        if abs(slider.doubleValue - rawAxisValue) > 0.01 { slider.doubleValue = rawAxisValue }
        let rawStoredValue = axisValue(rawAxisValue)
        let snappedValue = QuotaThresholdSliderMath.snapped(rawStoredValue)
        let snappedAxisValue = Double(axisValue(snappedValue))
        if abs(slider.doubleValue - snappedAxisValue) > 0.01 {
            slider.doubleValue = snappedAxisValue
        }
        let updated = configurationStorage.settingBoundary(after: color, to: snappedValue)
        guard let actual = updated.boundary(after: color) else { return }
        let didChangeConfiguration = updated != configurationStorage
        configurationStorage = updated
        squeeze = squeezedColor(by: color, at: snappedValue).map { (color, snappedValue, $0) }
        synchronizeBoundarySliders()
        invalidateVisuals()
        onPick?(color, actual)
        if didChangeConfiguration {
            onChange?(updated)
            sendAction(action, to: target)
        }
        if trackingColor != color { removeSqueezedColor() }
    }

    private func squeezedColor(by knob: QuotaProgressColor, at stop: Int) -> QuotaProgressColor? {
        let colors = configurationStorage.enabledColorsInOrder
        guard canRemoveColor, let range = configurationStorage.allowedRange(after: knob),
              let index = colors.firstIndex(of: knob) else { return nil }
        return stop < range.lowerBound ? knob : stop > range.upperBound ? colors[index + 1] : nil
    }

    private func removeSqueezedColor() {
        guard let squeeze, trackingColor == nil else { return }
        self.squeeze = nil
        var remaining = configurationStorage.settingEnabled(squeeze.color, to: false)
        // A knob that outlives the color after it stays where it was released.
        if squeeze.knob != squeeze.color { remaining = remaining.settingBoundary(after: squeeze.knob, to: squeeze.stop) }
        onRemoveColor?(squeeze.color, remaining)
    }

    private func stepBoundary(color: QuotaProgressColor, by delta: Int, isRepeat: Bool) {
        guard let value = configurationStorage.boundary(after: color) else { return }
        // Holding the key down stops at the last range. Only a new press removes a color.
        if isRepeat, squeezedColor(by: color, at: axisValue(axisValue(value) + delta)) != nil { return }
        activeBoundaryColor = color
        applyTrackedBoundaryChange(color: color, value: Double(axisValue(value) + delta))
    }

    private func finishTracking(color: QuotaProgressColor) {
        guard trackingColor == color else { return }
        // Every value has already arrived through the slider's action.
        trackingColor = nil
        supersededTrackedStop = nil
        hidesNativeBarsInLayoutUntil = ProcessInfo.processInfo.systemUptime + 1
        synchronizeBoundarySliders()
        invalidateVisuals()
        guard squeeze != nil else { return }
        // Until the knob has landed it can still be grabbed again and pulled back.
        let landing = DispatchWorkItem { [weak self] in self?.removeSqueezedColor() }
        self.landing = landing
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.landingTime, execute: landing)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var acceptsFirstResponder: Bool { isEnabled }

    func setEditingEnabled(_ enabled: Bool) {
        guard isEnabled != enabled else { return }
        isEnabled = enabled
        alphaValue = enabled ? 1 : 0.45
        boundarySliders.values.forEach { $0.isEnabled = enabled }
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        let local = superview.map { convert(point, from: $0) } ?? point
        guard isEnabled, bounds.contains(local),
              let color = hitThumb(at: local) ?? nearestBoundary(to: local.x),
              let slider = slider(for: color) else { return nil }
        // Choose between the stacked sliders, then let the chosen one resolve
        // its own hit view: AppKit's native tracking lives in that inner view.
        return slider.hitTest(local) ?? slider
    }

    func applyRawThumbValueForTesting(_ value: Double, after color: QuotaProgressColor) {
        activeBoundaryColor = color
        applyTrackedBoundaryChange(color: color, value: value)
    }

    func setNativeSliderPresentationValueForTesting(_ value: Double, after color: QuotaProgressColor) {
        slider(for: color)?.doubleValue = value
    }

    func setTrackingColorForTesting(_ color: QuotaProgressColor?) {
        if trackingColor != color {
            trackingColor = nil
            synchronizeBoundarySliders()
        }
        if let color, let value = configurationStorage.boundary(after: color) {
            activeBoundaryColor = color
            slider(for: color)?.doubleValue = Double(axisValue(value))
            trackingColor = color
        } else {
            trackingColor = nil
            synchronizeBoundarySliders()
        }
    }

    func beginTrackingForTesting(_ color: QuotaProgressColor) {
        beginTracking(color: color)
    }

    func finishTrackingForTesting(_ color: QuotaProgressColor) {
        finishTracking(color: color)
    }

    private func cell(for color: QuotaProgressColor) -> NSSliderCell? {
        slider(for: color)?.cell as? NSSliderCell
    }

    private func knobRect(for color: QuotaProgressColor) -> NSRect? {
        slider(for: color).flatMap(knobRect(of:))
    }

    private func knobRect(of slider: NSSlider) -> NSRect? {
        guard let cell = slider.cell as? NSSliderCell else { return nil }
        let knob = cell.knobRect(flipped: slider.isFlipped)
        return slider.convert(knob, to: self)
    }

    private func stableKnobCenter(for color: QuotaProgressColor) -> CGFloat? {
        knobRect(for: color)?.midX
    }

    private func stableKnobCenter(for value: Int) -> CGFloat? {
        geometryProbe.frame = sliderFrame
        // The probe is intentionally not attached to a window. Force the
        // cell to refresh even when the requested value equals its initial
        // value, otherwise AppKit can report a zero-sized 0% knob on the
        // first geometry query.
        geometryProbe.doubleValue = value == 0 ? 100 : 0
        geometryProbe.doubleValue = Double(value)
        geometryProbe.layoutSubtreeIfNeeded()
        guard let cell = geometryProbe.cell as? NSSliderCell else { return nil }
        return geometryProbe.frame.minX + cell.knobRect(flipped: geometryProbe.isFlipped).midX
    }

    private func hitThumb(at point: NSPoint) -> QuotaProgressColor? {
        activeBoundaries.compactMap { color, _ -> (QuotaProgressColor, CGFloat)? in
            guard let rect = knobRect(for: color), rect.insetBy(dx: -4, dy: -4).contains(point) else { return nil }
            return (color, abs(rect.midX - point.x))
        }.min(by: isPreferredThumb)?.0
    }

    private func nearestBoundary(to x: CGFloat) -> QuotaProgressColor? {
        activeBoundaries.map { color, _ in (color, abs((knobRect(for: color)?.midX ?? 0) - x)) }
            .min(by: isPreferredThumb)?.0
    }

    /// Two knobs can share the 0 stop. Only the one that can leave it is useful there.
    private func isPreferredThumb(_ left: (QuotaProgressColor, CGFloat), _ right: (QuotaProgressColor, CGFloat)) -> Bool {
        guard abs(left.1 - right.1) < 0.5 else { return left.1 < right.1 }
        func canMove(_ color: QuotaProgressColor) -> Bool {
            let range = allowedAxisRange(for: color)
            return range.lowerBound < range.upperBound
        }
        return canMove(left.0) && !canMove(right.0)
    }

    private func updateInteractionAccessibility(for color: QuotaProgressColor, value: Int) {
        let label: String
        switch color {
        case .red: label = tr(.keyDashboardMenuPageColorRed)
        case .orange: label = tr(.keyDashboardMenuPageColorOrange)
        case .yellow: label = tr(.keyDashboardMenuPageColorYellow)
        case .green: label = tr(.keyDashboardMenuPageColorGreen)
        }
        slider(for: color)?.setAccessibilityLabel(boundaryLabel?(color) ?? label)
        let displayValue = axisValue(value)
        slider(for: color)?.setAccessibilityMinValue(Int(slider(for: color)?.minValue ?? 0))
        slider(for: color)?.setAccessibilityMaxValue(Int(slider(for: color)?.maxValue ?? 100))
        slider(for: color)?.setAccessibilityValue(displayValue)
        slider(for: color)?.setAccessibilityValueDescription(valueText(displayValue))
    }

    private func invalidateVisuals() {
        // The semantic track and the native knobs share the same presentation
        // values, so redraw them together after tracking or configuration changes.
        trackView.needsDisplay = true
        for slider in boundarySliders.values { slider.needsDisplay = true }
    }

    fileprivate func drawTrack(in trackView: QuotaThresholdTrackView) {
        drawnBoundaryCenters = activeBoundaries.map { knobRect(for: $0.0)?.midX }
        drawColorTrack(in: trackView)
    }

    private func drawColorTrack(in drawingView: NSView) {
        let track = drawingView.convert(nativeTrackRect, from: self)
        let colorTrack = QuotaThresholdTrackGeometry.customColorTrackRect(from: track)
        let trackPath = NSBezierPath(
            roundedRect: colorTrack,
            xRadius: colorTrack.height / 2,
            yRadius: colorTrack.height / 2
        )
        NSGraphicsContext.saveGraphicsState()
        trackPath.addClip()
        for segment in renderedColorTrackSegments(in: drawingView) {
            segment.color.nsColor.setFill()
            NSBezierPath(rect: segment.frame).fill()
        }
        for segment in departingColorTrackSegments(in: drawingView) {
            segment.color.nsColor.withAlphaComponent(departure?.presence ?? 0).setFill()
            NSBezierPath(rect: segment.frame).fill()
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    private func renderedColorTrackSegments(in drawingView: NSView) -> [DebugColorTrackSegment] {
        colorTrackSegments(of: configurationStorage.enabledColorsInOrder, in: drawingView)
    }

    /// The removed colors between the knobs that enclosed them.
    private func departingColorTrackSegments(in drawingView: NSView) -> [DebugColorTrackSegment] {
        guard let departure else { return [] }
        return colorTrackSegments(of: departure.colors, in: drawingView)
            .filter { !configurationStorage.enabledColors.contains($0.color) }
    }

    private func colorTrackSegments(of colors: [QuotaProgressColor], in drawingView: NSView) -> [DebugColorTrackSegment] {
        let track = drawingView.convert(nativeTrackRect, from: self)
        let colorTrack = QuotaThresholdTrackGeometry.customColorTrackRect(from: track)
        let boundaryXs = colors.dropLast().map { color -> CGFloat in
            guard let slider = slider(for: color) ?? departure?.sliders[color], let knob = knobRect(of: slider) else { return track.minX }
            return drawingView.convert(NSPoint(x: knob.midX, y: bounds.midY), from: self).x
        }.sorted()
        let segmentXs = [colorTrack.minX] + boundaryXs + [colorTrack.maxX]
        let displayedColors = axis == .used ? Array(colors.reversed()) : colors
        return displayedColors.enumerated().map { index, color in
            DebugColorTrackSegment(
                color: color,
                frame: NSRect(
                    x: segmentXs[index],
                    y: colorTrack.minY,
                    width: segmentXs[index + 1] - segmentXs[index],
                    height: colorTrack.height
                )
            )
        }
    }

    private static let logger = Logger(subsystem: "com.huanmeng06.BalanceBar", category: "QuotaThresholdSlider")

}
