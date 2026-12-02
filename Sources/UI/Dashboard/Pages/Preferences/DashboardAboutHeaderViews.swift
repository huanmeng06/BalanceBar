import AppKit

final class DashboardAboutDescription: NSTextField {
    private let descriptionText: String

    init(_ text: String) {
        descriptionText = text
        super.init(frame: .zero)
        stringValue = text
        isEditable = false
        isSelectable = false
        isBordered = false
        drawsBackground = false
        font = .systemFont(ofSize: 13)
        textColor = .secondaryLabelColor
        alignment = .center
        maximumNumberOfLines = 0
        lineBreakMode = .byWordWrapping
        cell?.wraps = true
        setAccessibilityLabel(text)
    }

    required init?(coder: NSCoder) { nil }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: super.intrinsicContentSize.height)
    }

    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        guard newSize.width > 0, newSize.width != preferredMaxLayoutWidth, let font else { return }
        preferredMaxLayoutWidth = newSize.width
        let width = NSAttributedString(string: descriptionText, attributes: [.font: font]).size().width
        if width > newSize.width,
           let comma = descriptionText.firstIndex(where: { $0 == "，" || $0 == "," }) {
            let split = descriptionText.index(after: comma)
            stringValue = String(descriptionText[..<split]) + "\n"
                + descriptionText[split...].trimmingCharacters(in: .whitespaces)
        } else {
            stringValue = descriptionText
        }
        invalidateIntrinsicContentSize()
    }
}

final class DashboardAboutCapsule: NSView, DashboardRevealBackgroundTarget {
    let button: DashboardAboutActionButton
    private let tint: NSColor?
    private var optionsObserver: NSObjectProtocol?

    init(title: String, color: NSColor? = nil, destination: URL? = nil,
         openURL: ((URL) -> Bool)? = nil) {
        tint = color
        button = DashboardAboutActionButton(title: title + (destination == nil ? "" : " ↗")) {
            if let destination { _ = openURL?(destination) }
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 11
        let value: NSView
        if destination != nil {
            button.isBordered = false
            button.capsuleStyle = true
            button.setAccessibilityRole(.link)
            button.setAccessibilityLabel(title)
            button.onHover = { [weak self] _ in self?.applyColors() }
            button.onPress = { [weak self] in self?.applyColors() }
            value = button
        } else {
            let label = NSTextField(labelWithString: title)
            label.font = .monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            label.textColor = tint == nil ? .labelColor : .white
            value = label
        }
        value.translatesAutoresizingMaskIntoConstraints = false
        addSubview(value)
        let padding: CGFloat = destination == nil ? 10 : 0
        NSLayoutConstraint.activate([
            heightAnchor.constraint(equalToConstant: 22),
            value.leadingAnchor.constraint(equalTo: leadingAnchor, constant: padding),
            value.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -padding)
        ])
        if destination != nil {
            value.topAnchor.constraint(equalTo: topAnchor).isActive = true
            value.bottomAnchor.constraint(equalTo: bottomAnchor).isActive = true
        } else {
            value.centerYAnchor.constraint(equalTo: centerYAnchor).isActive = true
        }
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.applyColors() }
        applyColors()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
            let background = tint ?? SettingsSectionCardView.fillColor(in: effectiveAppearance)
            let shade: CGFloat = button.pressed ? 0.16 : (button.hoverController?.hoveredTarget === button ? 0.08 : 0)
            layer?.backgroundColor = (shade == 0 ? background : background.shadow(withLevel: shade) ?? background).cgColor
            layer?.borderWidth = contrast || tint == nil ? 1 : 0
            layer?.borderColor = NSColor.separatorColor.cgColor
            if button.superview != nil {
                button.attributedTitle = NSAttributedString(string: button.title, attributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold),
                    .foregroundColor: NSColor.white
                ])
            }
        }
    }
}

final class DashboardAboutHaloView: NSView {
    private let glow = CAGradientLayer()
    private let falloff = CAGradientLayer()
    private var windowObservers: [NSObjectProtocol] = []
    private var optionsObserver: NSObjectProtocol?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(false)
        glow.startPoint = CGPoint(x: 0.20, y: 0.5)
        glow.endPoint = CGPoint(x: 0.80, y: 0.5)
        falloff.type = .radial
        falloff.startPoint = CGPoint(x: 0.5, y: 0.5)
        falloff.endPoint = CGPoint(x: 1, y: 1)
        falloff.locations = [0, 0.30, 0.64, 1]
        falloff.colors = [1.0, 0.85, 0.32, 0].map { NSColor.white.withAlphaComponent($0).cgColor }
        glow.mask = falloff
        layer?.addSublayer(glow)
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.applyAppearance() }
        applyAppearance()
    }

    required init?(coder: NSCoder) { nil }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    deinit {
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.bounds = CGRect(origin: .zero, size: bounds.size)
        glow.position = CGPoint(x: bounds.midX, y: bounds.midY)
        falloff.frame = glow.bounds
        CATransaction.commit()
        syncAnimation()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyAppearance()
    }

    private func applyAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let opacity: CGFloat = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 0.5 : 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        glow.colors = [
            NSColor(srgbRed: 31 / 255, green: 181 / 255, blue: 176 / 255, alpha: (dark ? 0.26 : 0.38) * opacity).cgColor,
            NSColor(srgbRed: 245 / 255, green: 137 / 255, blue: 31 / 255, alpha: (dark ? 0.22 : 0.34) * opacity).cgColor
        ]
        CATransaction.commit()
        syncAnimation()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        windowObservers.forEach(NotificationCenter.default.removeObserver)
        windowObservers.removeAll()
        if let window {
            let center = NotificationCenter.default
            for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeOcclusionStateNotification] {
                windowObservers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.syncAnimation()
                })
            }
            if let clipView = enclosingScrollView?.contentView {
                clipView.postsBoundsChangedNotifications = true
                windowObservers.append(center.addObserver(forName: NSView.boundsDidChangeNotification, object: clipView, queue: .main) { [weak self] _ in
                    self?.syncAnimation()
                })
            }
        }
        syncAnimation()
    }

    override func viewDidHide() {
        super.viewDidHide()
        syncAnimation()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        syncAnimation()
    }

    private func syncAnimation() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let window, window.isKeyWindow, window.occlusionState.contains(.visible),
              !isHiddenOrHasHiddenAncestor, !visibleRect.isEmpty else {
            glow.removeAnimation(forKey: "drift")
            return
        }
        guard glow.animation(forKey: "drift") == nil else { return }
        let drift = CABasicAnimation(keyPath: "transform")
        drift.fromValue = NSValue(caTransform3D: CATransform3DIdentity)
        drift.toValue = NSValue(caTransform3D: CATransform3DScale(CATransform3DMakeTranslation(9, 6, 0), 1.08, 1.08, 1))
        drift.duration = 10
        drift.autoreverses = true
        drift.repeatCount = .infinity
        drift.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        glow.add(drift, forKey: "drift")
    }
}
