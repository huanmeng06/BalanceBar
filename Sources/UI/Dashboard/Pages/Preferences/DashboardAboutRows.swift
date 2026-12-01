import AppKit

final class DashboardAboutKeyValueRow: NSView {
    let nameLabel: NSTextField
    let valueView: NSView
    private let controls: DashboardAdaptiveControlsStackView?
    private let line: NSStackView
    private let body: NSStackView

    static func nameWidth(for names: [String]) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13)]
        let widest = names.map { ($0 as NSString).size(withAttributes: attributes).width }.max() ?? 0
        return min(120, max(64, ceil(widest)))
    }

    static func label(_ text: String, lines: Int = 1) -> NSTextField {
        let label = lines == 1 ? DashboardAboutLabel(labelWithString: text) : DashboardAboutLabel(wrappingLabelWithString: text)
        label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
        label.textColor = .labelColor
        label.isSelectable = false
        label.maximumNumberOfLines = lines
        label.lineBreakMode = .byTruncatingTail
        label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return label
    }

    init(name: String, nameWidth: CGFloat, value: NSView, controls: DashboardAdaptiveControlsStackView? = nil) {
        nameLabel = Self.label(name)
        valueView = value
        self.controls = controls
        line = NSStackView(views: [nameLabel, value])
        body = NSStackView(views: [line])
        super.init(frame: .zero)
        DashboardPageSearch.markSearchableRow(self)
        nameLabel.font = .systemFont(ofSize: 13)
        nameLabel.textColor = .secondaryLabelColor
        nameLabel.widthAnchor.constraint(equalToConstant: nameWidth).isActive = true
        value.setContentHuggingPriority(.defaultLow, for: .horizontal)
        value.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        line.alignment = .centerY
        line.spacing = 12
        body.orientation = .vertical
        body.alignment = .trailing
        body.spacing = 6
        body.translatesAutoresizingMaskIntoConstraints = false
        addSubview(body)
        NSLayoutConstraint.activate([
            body.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 16),
            body.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
            body.topAnchor.constraint(greaterThanOrEqualTo: topAnchor, constant: 6),
            body.bottomAnchor.constraint(lessThanOrEqualTo: bottomAnchor, constant: -6),
            body.centerYAnchor.constraint(equalTo: centerYAnchor),
            line.widthAnchor.constraint(equalTo: body.widthAnchor),
            heightAnchor.constraint(greaterThanOrEqualToConstant: 40)
        ])
        if let controls { line.addArrangedSubview(controls) }
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        arrangeControls()
        super.layout()
        let labels = (valueView as? NSStackView)?.arrangedSubviews ?? [valueView]
        for case let label as NSTextField in labels where label.maximumNumberOfLines > 1
            && label.bounds.width > 0 && label.preferredMaxLayoutWidth != label.bounds.width {
            label.preferredMaxLayoutWidth = label.bounds.width
            label.invalidateIntrinsicContentSize()
        }
    }

    func refreshControls() {
        controls?.invalidateLayoutAfterContentChange()
        arrangeControls()
        needsLayout = true
    }

    private func arrangeControls() {
        guard let controls, bounds.width > 0 else { return }
        let available = bounds.width - 32 - nameLabel.fittingSize.width - 12
        let controlsWidth = controls.arrangedSubviews.filter { !$0.isHidden }
            .map { $0.fittingSize.width }.reduce(0, +) + controls.spacing
        let goBelow = available < controlsWidth + 12 + 100
        if goBelow != (controls.superview === body) {
            controls.removeFromSuperview()
            (goBelow ? body : line).addArrangedSubview(controls)
        }
        controls.updateAvailableRowWidth(max(1, available))
    }
}

final class DashboardAboutStatusIndicator: NSView {
    private let spinner = NSProgressIndicator()
    private var optionsObserver: NSObjectProtocol?
    var kind: DashboardUpdatePresentation.StatusKind = .idle {
        didSet { updateIndicator() }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setAccessibilityElement(false)
        widthAnchor.constraint(equalToConstant: 12).isActive = true
        heightAnchor.constraint(equalToConstant: 12).isActive = true
        spinner.frame = NSRect(x: 0, y: 0, width: 12, height: 12)
        spinner.style = .spinning
        spinner.controlSize = .small
        spinner.isDisplayedWhenStopped = false
        spinner.setAccessibilityElement(false)
        addSubview(spinner)
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.needsDisplay = true }
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateIndicator()
    }

    private func updateIndicator() {
        if kind == .busy, window != nil { spinner.startAnimation(nil) }
        else { spinner.stopAnimation(nil) }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let color: NSColor
        switch kind {
        case .idle: color = .tertiaryLabelColor
        case .upToDate: color = .systemGreen
        case .updateAvailable: color = .systemOrange
        case .failed: color = .systemRed
        case .busy: return
        }
        let dot = NSBezierPath(ovalIn: NSRect(x: 2, y: 2, width: 8, height: 8))
        color.setFill()
        dot.fill()
        if NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast {
            NSColor.separatorColor.setStroke()
            dot.lineWidth = 1
            dot.stroke()
        }
    }
}

final class DashboardAboutLabel: NSTextField {
    override var alignmentRectInsets: NSEdgeInsets { NSEdgeInsets() }
}

final class DashboardAboutLinkIconView: NSView {
    enum Icon {
        case github(NSImage?), releaseNotes, feedback, ccSwitch

        var image: NSImage? {
            let symbol: String
            switch self {
            case .github(let image): return image?.copy() as? NSImage
            case .releaseNotes: symbol = "doc.text"
            case .feedback: symbol = "exclamationmark.bubble"
            case .ccSwitch: symbol = "arrow.left.arrow.right"
            }
            return NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 15, weight: .semibold))
        }

        func background(dark: Bool) -> NSColor {
            let components: (CGFloat, CGFloat, CGFloat)
            switch self {
            case .github: components = dark ? (90, 94, 102) : (58, 61, 66)
            case .releaseNotes: components = (10, 132, 255)
            case .feedback: components = (249, 123, 28)
            case .ccSwitch: components = (53, 173, 179)
            }
            return NSColor(srgbRed: components.0 / 255, green: components.1 / 255, blue: components.2 / 255, alpha: 1)
        }
    }

    private let icon: Icon
    private let face = CALayer()
    private let sheen = CAGradientLayer()
    private let topHighlight = CALayer()
    private var optionsObserver: NSObjectProtocol?

    init(_ icon: Icon) {
        self.icon = icon
        super.init(frame: .zero)
        wantsLayer = true
        clipsToBounds = false
        setAccessibilityElement(false)
        widthAnchor.constraint(equalToConstant: 26).isActive = true
        heightAnchor.constraint(equalToConstant: 26).isActive = true
        layer?.cornerRadius = 7
        layer?.cornerCurve = .continuous
        face.cornerRadius = 7
        face.cornerCurve = .continuous
        face.masksToBounds = true
        sheen.colors = [NSColor.white.withAlphaComponent(0.22).cgColor, NSColor.white.withAlphaComponent(0).cgColor]
        sheen.locations = [0, 0.6]
        topHighlight.backgroundColor = NSColor.white.withAlphaComponent(0.35).cgColor
        face.addSublayer(sheen)
        face.addSublayer(topHighlight)
        layer?.addSublayer(face)

        let artwork = NSImageView()
        artwork.image = icon.image
        artwork.image?.isTemplate = true
        artwork.contentTintColor = .white
        artwork.imageScaling = .scaleProportionallyUpOrDown
        artwork.setAccessibilityElement(false)
        artwork.translatesAutoresizingMaskIntoConstraints = false
        addSubview(artwork)
        NSLayoutConstraint.activate([
            artwork.widthAnchor.constraint(equalToConstant: 15),
            artwork.heightAnchor.constraint(equalToConstant: 15),
            artwork.centerXAnchor.constraint(equalTo: centerXAnchor),
            artwork.centerYAnchor.constraint(equalTo: centerYAnchor)
        ])
        optionsObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in self?.updateAppearance() }
        updateAppearance()
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        if let optionsObserver { NSWorkspace.shared.notificationCenter.removeObserver(optionsObserver) }
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        face.frame = bounds
        sheen.frame = face.bounds
        let topIsMinY = face.isGeometryFlipped
        sheen.startPoint = CGPoint(x: 0.5, y: topIsMinY ? 0 : 1)
        sheen.endPoint = CGPoint(x: 0.5, y: topIsMinY ? 1 : 0)
        topHighlight.frame = CGRect(x: 0, y: topIsMinY ? 0 : bounds.height - 0.5, width: bounds.width, height: 0.5)
        layer?.shadowPath = CGPath(roundedRect: bounds, cornerWidth: 7, cornerHeight: 7, transform: nil)
        CATransaction.commit()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateAppearance()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateAppearance()
    }

    private func updateAppearance() {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let increasedContrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast
        let scale = window?.backingScaleFactor ?? 1
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            face.backgroundColor = icon.background(dark: dark).cgColor
            face.borderColor = NSColor.separatorColor.cgColor
        }
        face.borderWidth = increasedContrast ? 1 : 0
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = increasedContrast ? 0 : 0.18
        layer?.shadowOffset = CGSize(width: 0, height: -0.5)
        layer?.shadowRadius = 1
        face.contentsScale = scale
        sheen.contentsScale = scale
        topHighlight.contentsScale = scale
        CATransaction.commit()
    }
}
