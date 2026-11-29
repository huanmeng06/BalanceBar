import AppKit

final class DashboardLogRowView: NSTableRowView {
    static let headerHeight: CGFloat = 20
    static let inset: CGFloat = 4

    var level: DashboardLogEntry.Level?
    private var hovered = false

    private var headerRect: NSRect {
        NSRect(x: Self.inset, y: 0, width: max(0, bounds.width - 2 * Self.inset), height: Self.headerHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(
            rect: headerRect, options: [.mouseEnteredAndExited, .activeInKeyWindow], owner: self
        ))
        updateHover()
    }

    override func mouseEntered(with event: NSEvent) { updateHover() }
    override func mouseExited(with event: NSEvent) { updateHover() }

    private func updateHover() {
        hovered = window.map { headerRect.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
        needsDisplay = true
    }

    override func drawBackground(in dirtyRect: NSRect) {
        guard !isSelected else { return }
        let contrast = NSWorkspace.shared.accessibilityDisplayShouldIncreaseContrast ? 2.0 : 1.0
        let color: NSColor
        if hovered {
            color = .quaternaryLabelColor
        } else {
            switch level {
            case .warning: color = .systemOrange.withAlphaComponent(0.08 * contrast)
            case .error: color = .systemRed.withAlphaComponent(0.10 * contrast)
            default: return
            }
        }
        fillHeader(color)
    }

    override var interiorBackgroundStyle: NSView.BackgroundStyle { .normal }

    override var isSelected: Bool {
        didSet { syncCellEmphasis() }
    }

    override var isEmphasized: Bool {
        didSet { syncCellEmphasis() }
    }

    override func didAddSubview(_ subview: NSView) {
        super.didAddSubview(subview)
        (subview as? DashboardLogCellView)?.isRowEmphasized = isSelected && isEmphasized
    }

    private func syncCellEmphasis() {
        for case let cell as DashboardLogCellView in subviews {
            cell.isRowEmphasized = isSelected && isEmphasized
        }
    }

    override func drawSelection(in dirtyRect: NSRect) {
        fillHeader(isEmphasized ? .controlAccentColor : .unemphasizedSelectedContentBackgroundColor)
    }

    private func fillHeader(_ color: NSColor) {
        color.setFill()
        NSBezierPath(roundedRect: headerRect, xRadius: 4, yRadius: 4).fill()
    }
}

final class DashboardLogCellView: NSTableCellView {
    static let messageFont = NSFont.systemFont(ofSize: 11.5)
    static let timeFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular)
    static let categoryWidth: CGFloat = 150
    static let panelGap: CGFloat = 6
    static let disclosureDuration: TimeInterval = 0.2
    static let disclosureTiming = CAMediaTimingFunction(controlPoints: 0.2, 0.8, 0.2, 1)
    private static let valueFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    struct Layout {
        var width: CGFloat
        var timeWidth: CGFloat

        var categoryX: CGFloat { DashboardLogRowView.inset + 6 + timeWidth + 6 + 56 + 6 }
        var messageX: CGFloat { categoryX + DashboardLogCellView.categoryWidth + 6 }
        var chevronX: CGFloat { max(messageX, width - DashboardLogRowView.inset - 6 - 14) }
        var messageWidth: CGFloat { max(0, chevronX - 6 - messageX) }
        var panelWidth: CGFloat { max(1, width - categoryX - 28) }
    }

    private let header = DashboardLogRowHeader()
    private let time = NSTextField(labelWithString: "")
    private let level = NSTextField(labelWithString: "")
    private let category = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private let dot = NSView()
    private let chevronSlot = DashboardLogChevronSlot()
    private let chevron = CALayer()
    private static let chevronSymbol = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
    private var panel: NSView?
    private var entry: DashboardLogEntry?
    private var filter = DashboardLogFilter()
    private var disclosureTrackingArea: NSTrackingArea?
    private var disclosureHovered = false
    private var chevronColor: CGColor?
    private var chevronScale: CGFloat = 0

    var isRowEmphasized = false {
        didSet { if oldValue != isRowEmphasized { updateColors() } }
    }

    override var isFlipped: Bool { true }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        let row = superview as? DashboardLogRowView
        isRowEmphasized = row?.isSelected == true && row?.isEmphasized == true
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateChevronImage()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateChevronImage()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        addSubview(header)
        for view in [time, level, category, message, dot, chevronSlot] as [NSView] {
            header.addSubview(view)
        }
        for label in [time, level, category, message] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
        }
        time.font = Self.timeFont
        level.font = .systemFont(ofSize: 10, weight: .semibold)
        category.font = Self.valueFont
        message.font = Self.messageFont
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
        chevronSlot.wantsLayer = true
        chevron.bounds = NSRect(x: 0, y: 0, width: 14, height: 14)
        chevron.position = NSPoint(x: 7, y: 7)
        chevron.contentsGravity = .center
        chevronSlot.layer?.addSublayer(chevron)
    }

    required init?(coder: NSCoder) { nil }

    func configure(
        entry: DashboardLogEntry, timestamp: String, layout: Layout, filter: DashboardLogFilter,
        expandable: Bool, expanded: Bool, details: [DashboardLogDetailLine], animate: Bool,
        toggle: @escaping () -> Void
    ) {
        self.entry = entry
        self.filter = filter
        header.frame = NSRect(x: 0, y: 0, width: layout.width, height: DashboardLogRowView.headerHeight)
        time.frame = NSRect(x: DashboardLogRowView.inset + 6, y: 3, width: layout.timeWidth, height: 14)
        let levelX = layout.categoryX - 62
        dot.frame = NSRect(x: levelX, y: 7, width: 6, height: 6)
        level.frame = NSRect(x: levelX + 10, y: 3, width: 46, height: 14)
        category.frame = NSRect(x: layout.categoryX, y: 3, width: Self.categoryWidth, height: 14)
        message.frame = NSRect(x: layout.messageX, y: 3, width: layout.messageWidth, height: 14)
        chevronSlot.frame = NSRect(x: layout.chevronX, y: 3, width: 14, height: 14)
        category.toolTip = entry.category.isEmpty ? nil : entry.category
        time.stringValue = timestamp
        level.stringValue = entry.level?.rawValue ?? ""
        dot.isHidden = entry.level == nil
        chevronSlot.isHidden = !expandable
        setChevronExpanded(expanded, animate: animate)
        updateDisclosureTrackingArea()
        updateColors()

        header.setAccessibilityLabel([
            entry.level?.accessibilityName ?? "", entry.category,
            DashboardLogEntry.displayText(entry.message, folded: true), timestamp
        ].filter { !$0.isEmpty }.joined(separator: ", "))
        header.setAccessibilityRole(expandable ? .disclosureTriangle : .staticText)
        header.setAccessibilityExpanded(expanded)
        header.toggle = expandable ? toggle : nil

        panel?.removeFromSuperview()
        panel = nil
        if expanded {
            let detailPanel = DashboardLogDetailPanel(details: details, filter: filter, width: layout.panelWidth)
            detailPanel.frame.origin = NSPoint(x: layout.categoryX, y: DashboardLogRowView.headerHeight + Self.panelGap)
            addSubview(detailPanel)
            panel = detailPanel
        }
    }

    private var disclosureRect: NSRect {
        let left = chevronSlot.frame.minX - 7
        return NSRect(x: left, y: 0, width: max(0, header.frame.width - left),
                      height: DashboardLogRowView.headerHeight)
    }

    func containsDisclosure(at point: NSPoint) -> Bool {
        !chevronSlot.isHidden && disclosureRect.contains(point)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        updateDisclosureTrackingArea()
    }

    private func updateDisclosureTrackingArea() {
        if let area = disclosureTrackingArea {
            removeTrackingArea(area)
            disclosureTrackingArea = nil
        }
        if !chevronSlot.isHidden && !disclosureRect.isEmpty {
            let area = NSTrackingArea(rect: disclosureRect, options: [.mouseEnteredAndExited, .activeInKeyWindow],
                                      owner: self)
            addTrackingArea(area)
            disclosureTrackingArea = area
        }
        let hovered = window.map { containsDisclosure(at: convert($0.mouseLocationOutsideOfEventStream, from: nil)) }
        setDisclosureHovered(hovered == true)
    }

    override func mouseEntered(with event: NSEvent) { setDisclosureHovered(true) }
    override func mouseExited(with event: NSEvent) { setDisclosureHovered(false) }

    private func setDisclosureHovered(_ hovered: Bool) {
        guard disclosureHovered != hovered else { return }
        disclosureHovered = hovered
        updateChevronImage()
    }

    private func setChevronExpanded(_ expanded: Bool, animate: Bool) {
        let keyPath = "transform.rotation.z"
        let target = expanded ? -CGFloat.pi / 2 : 0
        let current = chevron.value(forKeyPath: keyPath) as? CGFloat ?? 0
        guard abs(current - target) > 0.0001 else { return }
        let from = chevron.presentation()?.value(forKeyPath: keyPath) as? CGFloat ?? current
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        chevron.setValue(target, forKeyPath: keyPath)
        if animate {
            let animation = CABasicAnimation(keyPath: keyPath)
            animation.fromValue = from
            animation.toValue = target
            animation.duration = Self.disclosureDuration
            animation.timingFunction = Self.disclosureTiming
            chevron.add(animation, forKey: "disclosure")
        } else {
            chevron.removeAnimation(forKey: "disclosure")
        }
        CATransaction.commit()
    }

    private func updateChevronImage() {
        guard !chevronSlot.isHidden, let symbol = Self.chevronSymbol else { return }
        let color: NSColor = isRowEmphasized ? .alternateSelectedControlTextColor
            : (disclosureHovered ? .secondaryLabelColor : .tertiaryLabelColor)
        let scale = window?.backingScaleFactor ?? 2
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let resolvedColor = color.cgColor
            guard resolvedColor != chevronColor || scale != chevronScale else { return }
            let size = chevron.bounds.size
            guard let bitmap = CGContext(data: nil, width: Int(size.width * scale), height: Int(size.height * scale),
                                         bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                         bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            bitmap.scaleBy(x: scale, y: scale)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
            let origin = NSPoint(x: (size.width - symbol.size.width) / 2, y: (size.height - symbol.size.height) / 2)
            symbol.draw(at: origin, from: .zero, operation: .sourceOver, fraction: 1)
            NSGraphicsContext.restoreGraphicsState()
            bitmap.setBlendMode(.sourceIn)
            bitmap.setFillColor(resolvedColor)
            bitmap.fill(NSRect(origin: .zero, size: size))

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            chevron.contentsScale = scale
            chevron.contents = bitmap.makeImage()
            CATransaction.commit()
            chevronColor = resolvedColor
            chevronScale = scale
        }
    }

    private func updateColors() {
        guard let entry else { return }
        let emphasized = isRowEmphasized
        let selectedText = NSColor.alternateSelectedControlTextColor
        time.textColor = emphasized ? selectedText : .secondaryLabelColor
        level.textColor = emphasized ? selectedText : entry.level?.color
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = level.textColor?.cgColor
        }
        updateChevronImage()
        category.attributedStringValue = Self.highlighted(entry.category, font: Self.valueFont,
            color: emphasized ? selectedText : .secondaryLabelColor, filter: filter, emphasized: emphasized)
        message.attributedStringValue = Self.highlighted(DashboardLogEntry.displayText(entry.message, folded: true),
            font: Self.messageFont, color: emphasized ? selectedText : .labelColor, filter: filter, emphasized: emphasized)
    }

    fileprivate static func highlighted(
        _ text: String, font: NSFont, color: NSColor, filter: DashboardLogFilter,
        emphasized: Bool = false, wrapping: NSLineBreakMode = .byTruncatingTail,
        paragraph: NSParagraphStyle? = nil, baselineOffset: CGFloat = 0
    ) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = wrapping
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph ?? style, .baselineOffset: baselineOffset
        ])
        let highlight = emphasized ? NSColor.white.withAlphaComponent(0.28) : NSColor.systemYellow.withAlphaComponent(0.30)
        for range in filter.highlightRanges(in: text) {
            result.addAttribute(.backgroundColor, value: highlight, range: NSRange(range, in: text))
        }
        return result
    }
}

private final class DashboardLogChevronSlot: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
}

private final class DashboardLogRowHeader: NSView {
    var toggle: (() -> Void)?

    override var isFlipped: Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func accessibilityPerformPress() -> Bool {
        guard let toggle else { return false }
        toggle()
        return true
    }
}

extension DashboardLogEntry.Level {
    var color: NSColor {
        switch self {
        case .debug: return .tertiaryLabelColor
        case .info: return .systemBlue
        case .warning: return .systemOrange
        case .error: return .systemRed
        }
    }

    var accessibilityName: String {
        switch self {
        case .debug: return tr(.keyDashboardLogsPageLevelDebug)
        case .info: return tr(.keyDashboardLogsPageLevelInfo)
        case .warning: return tr(.keyDashboardLogsPageLevelWarning)
        case .error: return tr(.keyDashboardLogsPageLevelError)
        }
    }
}

struct DashboardLogDetailLine {
    enum Kind { case message, field, metadata, separator }

    let kind: Kind
    var key = ""
    var value = ""
    var tooltip: String? = nil

    var font: NSFont {
        kind == .message ? DashboardLogCellView.messageFont : .monospacedSystemFont(ofSize: 11, weight: .regular)
    }

    var lineBreak: NSLineBreakMode {
        switch kind {
        case .message: return .byWordWrapping
        case .field: return .byCharWrapping
        default: return .byTruncatingTail
        }
    }

    static let lineHeight: CGFloat = 15

    var baselineOffset: CGFloat {
        (Self.lineHeight - (font.ascender - font.descender)) / 2 - 0.5
    }

    func paragraph(wrapping: NSLineBreakMode? = nil) -> NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = wrapping ?? lineBreak
        style.minimumLineHeight = Self.lineHeight
        style.maximumLineHeight = Self.lineHeight
        return style
    }

    func height(valueWidth: CGFloat) -> CGFloat {
        switch kind {
        case .separator: return 1
        case .metadata: return Self.lineHeight
        case .message, .field:
            let rect = (value as NSString).boundingRect(
                with: NSSize(width: max(1, valueWidth - 4), height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font, .paragraphStyle: paragraph()]
            )
            return max(Self.lineHeight, ceil(rect.height / Self.lineHeight) * Self.lineHeight)
        }
    }
}

struct DashboardLogDetailLayout {
    struct Row {
        let keyFrame: NSRect?
        let valueFrame: NSRect
    }

    let keyWidth: CGFloat
    let rows: [Row]
    let height: CGFloat

    init(details: [DashboardLogDetailLine], width: CGFloat) {
        let contentWidth = max(1, width - 20)
        let widestKey = details.lazy.filter { $0.kind == .field }.map {
            ($0.key as NSString).size(withAttributes: [.font: $0.font]).width
        }.max() ?? 0
        keyWidth = min(180, max(40, ceil(widestKey)))
        let fieldValueOffset = keyWidth + 12
        // NSTextField's glyphs sit inside the 15pt line box. These insets
        // account for that space and the separator's native stroke.
        let topInset: CGFloat = 6
        let bottomInset: CGFloat = 5
        var y = topInset
        var frames: [Row] = []
        for (index, line) in details.enumerated() {
            if index > 0 {
                let previous = details[index - 1].kind
                switch (previous, line.kind) {
                case (_, .separator): y += 5
                case (.separator, _): y += 4
                case let (before, after) where before == after: y += 2
                default: y += 6
                }
            }
            let offset = line.kind == .field ? fieldValueOffset : 0
            let valueWidth = max(1, contentWidth - offset)
            let lineHeight = line.height(valueWidth: valueWidth)
            // NSTextField draws text with an inset. The key can use 4pt of the gap.
            let keyFrame = line.kind == .field
                ? NSRect(x: 10, y: y, width: keyWidth + 4, height: DashboardLogDetailLine.lineHeight)
                : nil
            frames.append(Row(keyFrame: keyFrame, valueFrame: NSRect(x: 10 + offset, y: y, width: valueWidth, height: lineHeight)))
            y += lineHeight
        }
        rows = frames
        height = y + bottomInset
    }
}

final class DashboardLogDetailTextField: NSTextField {
    override class var cellClass: AnyClass? {
        get { DashboardLogDetailTextCell.self }
        set {}
    }
}

private final class DashboardLogDetailTextCell: NSTextFieldCell {
    override var backgroundStyle: NSView.BackgroundStyle {
        get { .normal }
        set {}
    }
}

private final class DashboardLogDetailPanel: NSView {
    override var isFlipped: Bool { true }

    init(details: [DashboardLogDetailLine], filter: DashboardLogFilter, width: CGFloat) {
        let layout = DashboardLogDetailLayout(details: details, width: width)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: layout.height))
        for (line, frames) in zip(details, layout.rows) {
            if line.kind == .separator {
                let separator = NSBox(frame: frames.valueFrame)
                separator.boxType = .separator
                addSubview(separator)
                continue
            }
            if let keyFrame = frames.keyFrame {
                let key = DashboardLogDetailTextField(labelWithString: "")
                key.lineBreakMode = .byTruncatingTail
                key.maximumNumberOfLines = 1
                key.attributedStringValue = NSAttributedString(string: line.key, attributes: [
                    .font: line.font, .foregroundColor: NSColor.secondaryLabelColor,
                    .paragraphStyle: line.paragraph(wrapping: .byTruncatingTail), .baselineOffset: line.baselineOffset
                ])
                key.toolTip = line.key
                key.setAccessibilityElement(false)
                key.frame = keyFrame
                addSubview(key)
            }
            let value = DashboardLogDetailTextField(wrappingLabelWithString: "")
            let color: NSColor = line.kind == .metadata ? .tertiaryLabelColor : .labelColor
            value.isSelectable = true
            value.isEditable = false
            value.allowsEditingTextAttributes = true
            value.font = line.font
            value.textColor = color
            value.maximumNumberOfLines = line.kind == .metadata ? 1 : 0
            value.lineBreakMode = line.lineBreak
            if let cell = value.cell as? NSTextFieldCell {
                cell.usesSingleLineMode = line.kind == .metadata
                cell.wraps = line.kind != .metadata
                cell.isScrollable = false
            }
            value.attributedStringValue = DashboardLogCellView.highlighted(
                line.value, font: line.font, color: color,
                filter: line.kind == .metadata ? DashboardLogFilter() : filter,
                paragraph: line.paragraph(), baselineOffset: line.baselineOffset
            )
            if !line.key.isEmpty { value.setAccessibilityLabel("\(line.key): \(line.value)") }
            value.toolTip = line.tooltip
            value.frame = frames.valueFrame
            addSubview(value)
        }
    }

    required init?(coder: NSCoder) { nil }

    override func draw(_ dirtyRect: NSRect) {
        let outline = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor.labelColor.withAlphaComponent(0.045).setFill()
        outline.fill()
        NSColor.separatorColor.setStroke()
        outline.stroke()
    }

}

extension DashboardLogCellView {
    static func detailHeight(_ details: [DashboardLogDetailLine], width: CGFloat) -> CGFloat {
        DashboardLogDetailLayout(details: details, width: width).height
    }
}
