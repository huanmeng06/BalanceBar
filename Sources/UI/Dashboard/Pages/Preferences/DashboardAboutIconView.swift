import AppKit

// AppKit delivers drag-out/drag-back tracking highlights through the cell.
private final class DashboardAboutIconCell: NSButtonCell {
    override func highlight(_ flag: Bool, withFrame cellFrame: NSRect, in controlView: NSView) {
        super.highlight(flag, withFrame: cellFrame, in: controlView)
        (controlView as? DashboardAboutIconButton)?.trackHighlight(flag)
    }
}

final class DashboardAboutIconButton: DashboardAboutActionButton {
    override class var cellClass: AnyClass? {
        get { DashboardAboutIconCell.self }
        set {}
    }

    weak var icon: DashboardAboutIconView?
    private var isTrackingMouse = false

    override func mouseDown(with event: NSEvent) {
        guard isEnabled else { return }
        beginMouseTracking()
        defer { endMouseTracking() }
        super.mouseDown(with: event)
    }

    func beginMouseTracking() {
        isTrackingMouse = true
        icon?.beginMousePress()
        hoverController?.beginPress(on: self)
        highlight(true)
    }

    func endMouseTracking() {
        highlight(false)
        isTrackingMouse = false
    }

    override func highlight(_ flag: Bool) {
        super.highlight(flag)
        trackHighlight(flag)
    }

    fileprivate func trackHighlight(_ flag: Bool) {
        if isTrackingMouse { icon?.setPressed(flag) }
    }

    override func activate() {
        if isTrackingMouse { icon?.releaseMousePress() }
        else { icon?.activateFromKeyboard() }
        super.activate()
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case " ", "\r", "\u{3}":
            if isEnabled, !event.isARepeat { activate() }
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled else { return false }
        icon?.activateFromAccessibility()
        return true
    }
}

private final class DashboardAboutSpinCompletion: NSObject, CAAnimationDelegate {
    let onStop: (Bool) -> Void

    init(onStop: @escaping (Bool) -> Void) { self.onStop = onStop }

    func animationDidStop(_ anim: CAAnimation, finished flag: Bool) { onStop(flag) }
}

final class DashboardAboutIconView: NSView {
    private let image = BalanceBarAppIcon.image()
    private let hapticPerformer: NSHapticFeedbackPerformer
    private let reduceMotion: () -> Bool
    let spinLayer = CALayer()
    let pressShade = CALayer()
    private let shadeMask = CALayer()
    private var optionsObserver: NSObjectProtocol?
    private var isHovering = false
    private var isPressed = false
    private var didSendPressFeedback = false
    private var spinGeneration = 0
    private var keyboardRelease: DispatchWorkItem?

    init(hapticPerformer: NSHapticFeedbackPerformer = NSHapticFeedbackManager.defaultPerformer,
         reduceMotion: @escaping () -> Bool = { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }) {
        self.hapticPerformer = hapticPerformer
        self.reduceMotion = reduceMotion
        super.init(frame: .zero)
        wantsLayer = true
        spinLayer.contentsGravity = .resizeAspect
        shadeMask.contentsGravity = .resizeAspect
        pressShade.mask = shadeMask
        pressShade.backgroundColor = NSColor.black.cgColor
        pressShade.opacity = 0
        spinLayer.addSublayer(pressShade)
        layer?.addSublayer(spinLayer)
        updateArtwork()

        let button = DashboardAboutIconButton(title: "", action: {})
        button.icon = self
        button.identifier = .init("about.appIcon")
        button.isBordered = false
        button.setAccessibilityLabel("BalanceBar")
        button.onHover = { [weak self] hovering in self?.updateHover(hovering) }
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            widthAnchor.constraint(equalToConstant: 140),
            heightAnchor.constraint(equalToConstant: 140),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateMotionPreference() }
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        keyboardRelease?.cancel()
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spinLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        spinLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        spinLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        pressShade.frame = spinLayer.bounds
        shadeMask.frame = pressShade.bounds
        CATransaction.commit()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil { cancelInteraction() }
        updateArtwork()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateArtwork()
    }

    private func updateArtwork() {
        let scale = window?.backingScaleFactor ?? 1
        var rect = CGRect(x: 0, y: 0, width: 140 * scale, height: 140 * scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spinLayer.contentsScale = scale
        spinLayer.contents = image.cgImage(forProposedRect: &rect, context: nil, hints: nil)
        shadeMask.contentsScale = scale
        shadeMask.contents = spinLayer.contents
        CATransaction.commit()
    }

    private var restingScale: Double { isHovering ? 1.04 : 1 }

    private func updateHover(_ hovering: Bool) {
        isHovering = hovering
        guard !isPressed, keyboardRelease == nil else { return }
        animateScale(to: restingScale, duration: 0.35, spring: .hover)
    }

    func beginMousePress() {
        cancelKeyboardPress()
        didSendPressFeedback = false
    }

    func setPressed(_ pressed: Bool) {
        guard pressed != isPressed else { return }
        isPressed = pressed
        if pressed, !didSendPressFeedback {
            didSendPressFeedback = true
            hapticPerformer.perform(.generic, performanceTime: .now)
        }
        animateScale(to: pressed ? 0.94 : restingScale, duration: pressed ? 0.12 : 0.15)
        animateShade(to: pressed ? 0.08 : 0, duration: pressed ? 0.12 : 0.15)
    }

    func releaseMousePress() {
        release(landingFeedback: true)
    }

    func activateFromKeyboard() {
        guard !isPressed else { return }
        cancelKeyboardPress()
        animateScale(to: 0.94, duration: 0.08)
        animateShade(to: 0.08, duration: 0.08)
        let work = DispatchWorkItem { [weak self] in
            self?.keyboardRelease = nil
            self?.release(landingFeedback: false)
        }
        keyboardRelease = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
    }

    func activateFromAccessibility() {
        if keyboardRelease != nil {
            cancelKeyboardPress()
            animateScale(to: restingScale, duration: 0.1)
            animateShade(to: 0, duration: 0.1)
        }
        spin()
    }

    private func release(landingFeedback: Bool) {
        isPressed = false
        animateScale(to: restingScale, duration: 0, spring: .release)
        animateShade(to: 0, duration: 0.1)
        spin(landingFeedback: landingFeedback)
    }

    private func cancelKeyboardPress() {
        keyboardRelease?.cancel()
        keyboardRelease = nil
    }

    private func cancelSpin() {
        spinGeneration += 1
        spinLayer.removeAnimation(forKey: "spin")
    }

    private func cancelInteraction() {
        cancelKeyboardPress()
        cancelSpin()
        isPressed = false
        isHovering = false
        animateScale(to: 1, duration: 0)
        animateShade(to: 0, duration: 0)
    }

    func updateMotionPreference() {
        if reduceMotion() {
            cancelKeyboardPress()
            cancelSpin()
        }
        animateScale(to: isPressed ? 0.94 : restingScale, duration: 0)
        animateShade(to: isPressed ? 0.08 : 0, duration: 0)
    }

    private enum SpringStyle { case hover, release }

    private func animateScale(to target: Double, duration: CFTimeInterval, spring: SpringStyle? = nil) {
        let keyPath = "transform.scale"
        let previous = (spinLayer.presentation() ?? spinLayer).value(forKeyPath: keyPath)
        let reduced = reduceMotion()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        spinLayer.setValue(reduced ? 1 : target, forKeyPath: keyPath)
        CATransaction.commit()
        spinLayer.removeAnimation(forKey: "press")
        guard !reduced, duration > 0 || spring != nil else { return }
        let animation: CABasicAnimation
        if let spring {
            let bounce = CASpringAnimation(keyPath: keyPath)
            if spring == .release {
                // Keep the visible overshoot near 2%, with the spring settling within 0.45 s.
                bounce.mass = 1
                bounce.stiffness = 1680
                bounce.damping = 38
                bounce.duration = bounce.settlingDuration
            } else {
                bounce.damping = 14
                bounce.duration = duration
            }
            animation = bounce
        } else {
            animation = CABasicAnimation(keyPath: keyPath)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        animation.fromValue = previous
        animation.toValue = target
        spinLayer.add(animation, forKey: "press")
    }

    private func animateShade(to opacity: Float, duration: CFTimeInterval) {
        let start = (pressShade.presentation() ?? pressShade).opacity
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pressShade.opacity = opacity
        CATransaction.commit()
        pressShade.removeAnimation(forKey: "press")
        guard !reduceMotion(), duration > 0 else { return }
        let animation = CABasicAnimation(keyPath: "opacity")
        animation.fromValue = start
        animation.toValue = opacity
        animation.duration = duration
        animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        pressShade.add(animation, forKey: "press")
    }

    func spin(reduceMotion: Bool? = nil, landingFeedback: Bool = false) {
        guard !(reduceMotion ?? self.reduceMotion()) else { return }
        let start = spinLayer.presentation()?.value(forKeyPath: "transform.rotation.z") as? Double ?? 0
        let fullTurn = 2 * Double.pi
        let finish = (start / fullTurn).rounded() * fullTurn - fullTurn
        let animation = CAKeyframeAnimation(keyPath: "transform.rotation.z")
        animation.values = [start, finish - 0.012 * fullTurn, finish + 0.004 * fullTurn, finish]
        animation.keyTimes = [0, 0.80, 0.92, 1]
        animation.timingFunctions = [CAMediaTimingFunction(name: .easeInEaseOut),
                                     CAMediaTimingFunction(name: .easeOut), CAMediaTimingFunction(name: .easeOut)]
        animation.duration = 0.9
        spinGeneration += 1
        let generation = spinGeneration
        if landingFeedback {
            animation.delegate = DashboardAboutSpinCompletion { [weak self] finished in
                guard let self, finished, generation == spinGeneration, window?.isVisible == true, !self.reduceMotion() else { return }
                spinGeneration += 1
                hapticPerformer.perform(.alignment, performanceTime: .now)
            }
        }
        spinLayer.add(animation, forKey: "spin")
    }

}
