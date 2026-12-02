import AppKit

class DashboardAboutActionButton: NSButton, DashboardAboutHoverTarget {
    var onActivate: () -> Void
    var highlightsRow = false { didSet { wantsLayer = highlightsRow } }
    var capsuleStyle = false
    var onHover: ((Bool) -> Void)?
    var onPress: (() -> Void)?
    private var linkFont: NSFont?
    private var mutedLink = false
    private var linkTitle: String?
    weak var hoverController: DashboardAboutHoverController?
    private(set) var pressed = false

    var isHoverEnabled: Bool { isEnabled && (linkTitle != nil || onHover != nil) }

    var hoverRect: NSRect {
        guard linkTitle != nil, !highlightsRow else { return bounds }
        let size = attributedTitle.size()
        return NSRect(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2 - 2,
                      width: size.width, height: size.height + 4).intersection(bounds)
    }

    private var isPointerOver: Bool { hoverController?.hoveredTarget === self }

    init(title: String, action: @escaping () -> Void) {
        onActivate = action
        super.init(frame: .zero)
        self.title = title
        setButtonType(.momentaryPushIn)
        target = self
        self.action = #selector(activate)
        focusRingType = .default
    }

    required init?(coder: NSCoder) { nil }

    static func link(
        _ title: String, font: NSFont, muted: Bool = false,
        accessibilityTitle: String? = nil, help: String? = nil, arrow: Bool = false,
        action: @escaping () -> Void
    ) -> DashboardAboutActionButton {
        let button = DashboardAboutActionButton(title: title, action: action)
        button.linkTitle = title + (arrow ? " ↗" : "")
        button.linkFont = font
        button.mutedLink = muted
        button.font = font
        button.isBordered = false
        button.bezelStyle = .regularSquare
        button.setAccessibilityRole(.link)
        button.setAccessibilityLabel(accessibilityTitle ?? title)
        button.setAccessibilityHelp(help)
        button.toolTip = help
        button.updateLinkAppearance()
        return button
    }

    @objc func activate() {
        onActivate()
        hoverController?.refresh()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if isHoverEnabled { addCursorRect(hoverRect, cursor: .pointingHand) }
    }

    override func mouseDown(with event: NSEvent) {
        let alreadyFocused = window?.firstResponder === self
        if capsuleStyle { refusesFirstResponder = true }
        if highlightsRow || capsuleStyle {
            pressed = true
            hoverController?.beginPress(on: self)
            updateLinkAppearance()
            onPress?()
        }
        defer {
            if capsuleStyle {
                refusesFirstResponder = false
                if !alreadyFocused, window?.firstResponder === self { window?.makeFirstResponder(nil) }
            }
            if pressed {
                pressed = false
                updateLinkAppearance()
                onPress?()
            }
            hoverController?.endPress(on: self)
        }
        super.mouseDown(with: event)
    }

    func applyHover(_ hovered: Bool) {
        updateLinkAppearance()
        onHover?(hovered)
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateLinkAppearance()
    }

    private func updateLinkAppearance() {
        guard let linkTitle, let linkFont else { return }
        if highlightsRow {
            guard let row = superview, let card = row.superview as? SettingsSectionCardView else {
                layer?.backgroundColor = nil
                return
            }
            let rows = card.arrangedSubviews.filter { $0 is SettingsRowView && !$0.isHidden }
            let first = row === rows.first
            let last = row === rows.last
            let flipped = layer?.isGeometryFlipped == true
            var corners: CACornerMask = []
            if flipped ? first : last { corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
            if flipped ? last : first { corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
            layer?.cornerRadius = corners.isEmpty ? 0 : SettingsSectionView.cornerRadius
            layer?.maskedCorners = corners
            layer?.cornerCurve = card.layer?.cornerCurve ?? .circular
            let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            let opacity: CGFloat = pressed ? (dark ? 0.12 : 0.10) : (dark ? 0.07 : 0.05)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            effectiveAppearance.performAsCurrentDrawingAppearance {
                layer?.backgroundColor = isPointerOver || pressed ? NSColor.labelColor.withAlphaComponent(opacity).cgColor : nil
            }
            CATransaction.commit()
        } else {
            attributedTitle = NSAttributedString(string: linkTitle, attributes: [
                .font: linkFont,
                .foregroundColor: isPointerOver
                    ? (mutedLink ? NSColor.secondaryLabelColor : .labelColor)
                    : (mutedLink ? NSColor.tertiaryLabelColor : .secondaryLabelColor),
                .underlineStyle: isPointerOver ? NSUnderlineStyle.single.rawValue : 0
            ])
        }
    }

    override var acceptsFirstResponder: Bool { isEnabled }

    override func draw(_ dirtyRect: NSRect) {
        guard capsuleStyle else { return super.draw(dirtyRect) }
        let title = attributedTitle
        let size = title.size()
        title.draw(at: NSPoint(x: bounds.midX - size.width / 2, y: bounds.midY - size.height / 2))
    }

    override var intrinsicContentSize: NSSize {
        let size = super.intrinsicContentSize
        if capsuleStyle { return NSSize(width: size.width + 20, height: size.height) }
        if mutedLink { return NSSize(width: ceil(attributedTitle.size().width), height: size.height) }
        return size
    }

    override var alignmentRectInsets: NSEdgeInsets {
        guard mutedLink else { return super.alignmentRectInsets }
        var insets = super.alignmentRectInsets
        insets.left = 0
        insets.right = 0
        return insets
    }

    override var focusRingMaskBounds: NSRect { highlightsRow ? bounds.insetBy(dx: 2, dy: 2) : bounds }

    override func drawFocusRingMask() {
        if capsuleStyle {
            NSBezierPath(roundedRect: bounds, xRadius: 11, yRadius: 11).fill()
        } else if highlightsRow {
            NSBezierPath(roundedRect: focusRingMaskBounds, xRadius: 5, yRadius: 5).fill()
        } else {
            super.drawFocusRingMask()
        }
    }

    override func keyDown(with event: NSEvent) {
        if accessibilityRole() == .link, event.charactersIgnoringModifiers == "\r" {
            performClick(nil)
        } else {
            super.keyDown(with: event)
        }
    }
}
