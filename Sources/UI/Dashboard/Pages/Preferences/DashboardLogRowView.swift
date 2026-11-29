import AppKit

final class DashboardLogRowView: NSTableRowView {
    static let headerHeight: CGFloat = 20
    static let inset: CGFloat = 4

    var level: DashboardLogEntry.Level?
    private(set) var hovered = false
    private var hoverTrackingArea: NSTrackingArea?

    private var headerRect: NSRect {
        NSRect(x: Self.inset, y: 0, width: max(0, bounds.width - 2 * Self.inset), height: Self.headerHeight)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: headerRect,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
        if let window { updateHover(at: window.mouseLocationOutsideOfEventStream) }
    }

    override func mouseEntered(with event: NSEvent) { updateHover(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { updateHover(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { updateHover(at: event.locationInWindow) }

    func updateHover(at point: NSPoint) {
        let hit = dashboardLogHitView(in: window, at: point)
        // Transparent headers can be hit through to the table itself.
        let overRow = hit === self || hit?.isDescendant(of: self) == true || hit is DashboardLogTableView
        let hovering = headerRect.contains(convert(point, from: nil)) && overRow
        guard hovering != hovered else { return }
        hovered = hovering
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
    private struct PanelKey: Equatable {
        let entryID: Int
        let width: CGFloat
        let filter: DashboardLogFilter
        let showsMessage: Bool
    }

    private var panel: NSView?
    private var panelKey: PanelKey?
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
        clipsToBounds = true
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
        keepsClosingPanel: Bool = false, toggle: @escaping () -> Void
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

        guard expanded else {
            if !keepsClosingPanel { removePanel() }
            return
        }
        let key = PanelKey(entryID: entry.id, width: layout.panelWidth, filter: filter,
                           showsMessage: details.first?.kind == .message)
        if key != panelKey {
            removePanel()
            let detailPanel = DashboardLogDetailPanel(details: details, filter: filter, width: layout.panelWidth)
            addSubview(detailPanel)
            panel = detailPanel
            panelKey = key
        }
        panel?.frame.origin = NSPoint(x: layout.categoryX, y: DashboardLogRowView.headerHeight + Self.panelGap)
    }

    override func prepareForReuse() {
        removePanel()
        super.prepareForReuse()
    }

    func relinquishFocusIfNeeded(to table: NSView) {
        guard let panel, let focused = window?.firstResponder as? NSView, focused.isDescendant(of: panel) else { return }
        window?.makeFirstResponder(table)
    }

    func removePanel() {
        var ancestor = superview
        while let view = ancestor, !(view is NSTableView) { ancestor = view.superview }
        if let table = ancestor { relinquishFocusIfNeeded(to: table) }
        panel?.removeFromSuperview()
        panel = nil
        panelKey = nil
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
        paragraph: NSParagraphStyle? = nil
    ) -> NSAttributedString {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = wrapping
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph ?? style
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

    static let lineHeight: CGFloat = 15
}

struct DashboardLogDetailLayout {
    let keyWidth: CGFloat
    let body: NSAttributedString
    let bodyAccessibilityLabel: String
    let metadata: NSAttributedString
    let metadataTooltip: String?
    let bodyFrame: NSRect
    let separatorFrame: NSRect?
    let metadataFrame: NSRect
    let height: CGFloat

    init(details: [DashboardLogDetailLine], width: CGFloat, filter: DashboardLogFilter = .init()) {
        let contentWidth = max(1, width - 20)
        let fields = details.filter { $0.kind == .field }
        let widestKey = fields.map { ($0.key as NSString).size(withAttributes: [.font: $0.font]).width }.max() ?? 0
        keyWidth = min(180, max(40, ceil(widestKey)))
        let valueX = keyWidth + 12

        let body = NSMutableAttributedString()
        var spoken: [String] = []
        let bodyLines = details.filter { $0.kind == .field || $0.kind == .message }
        for (index, line) in bodyLines.enumerated() {
            let style = Self.paragraph()
            switch line.kind {
            case .message:
                style.lineBreakMode = .byWordWrapping
                style.paragraphSpacing = 6
                spoken.append(line.value)
            case .field:
                style.lineBreakMode = .byCharWrapping
                style.tabStops = [NSTextTab(textAlignment: .left, location: valueX)]
                style.defaultTabInterval = valueX
                style.headIndent = valueX
                style.paragraphSpacing = 2
                spoken.append("\(line.key): \(line.value)")
                let keyWidth = (line.key as NSString).size(withAttributes: [.font: line.font]).width
                let wrapsKey = keyWidth > self.keyWidth || valueX >= contentWidth
                body.append(NSAttributedString(string: line.key + "\t" + (wrapsKey ? "\u{2028}" : ""), attributes: [
                    .font: line.font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style
                ]))
            default:
                continue
            }
            let value = line.kind == .field
                ? line.value.replacingOccurrences(of: "\r\n", with: "\u{2028}")
                    .replacingOccurrences(of: "\n", with: "\u{2028}")
                    .replacingOccurrences(of: "\r", with: "\u{2028}")
                : line.value
            body.append(DashboardLogCellView.highlighted(value + (index < bodyLines.count - 1 ? "\n" : ""),
                font: line.font, color: .labelColor, filter: filter, paragraph: style))
        }
        self.body = body
        bodyAccessibilityLabel = spoken.joined(separator: "\n")

        if let line = details.first(where: { $0.kind == .metadata }) {
            let style = Self.paragraph()
            style.lineBreakMode = .byTruncatingTail
            metadata = NSAttributedString(string: line.value, attributes: [
                .font: line.font, .foregroundColor: NSColor.tertiaryLabelColor, .paragraphStyle: style
            ])
            metadataTooltip = line.tooltip
        } else {
            metadata = NSAttributedString()
            metadataTooltip = nil
        }

        let bodyHeight = Self.textHeight(body, width: contentWidth, singleLine: false)
        let metadataHeight = Self.textHeight(metadata, width: contentWidth, singleLine: true)
        // Optical insets account for the glyphs' position inside TextKit's 15pt line fragments.
        let topInset: CGFloat = 5
        let bottomInset: CGFloat = 7.5
        bodyFrame = NSRect(x: 10, y: topInset, width: contentWidth, height: bodyHeight)
        if metadataHeight > 0 {
            let separatorY = bodyFrame.maxY + (bodyHeight > 0 ? 6 : 0)
            separatorFrame = NSRect(x: 10, y: separatorY, width: contentWidth, height: 1)
            metadataFrame = NSRect(x: 10, y: separatorY + 2.5, width: contentWidth, height: metadataHeight)
        } else {
            separatorFrame = nil
            metadataFrame = .zero
        }
        height = max(bodyFrame.maxY, metadataFrame.maxY) + bottomInset
    }

    private static func paragraph() -> NSMutableParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.minimumLineHeight = DashboardLogDetailLine.lineHeight
        style.maximumLineHeight = DashboardLogDetailLine.lineHeight
        return style
    }

    static func configure(_ container: NSTextContainer, singleLine: Bool) {
        container.lineFragmentPadding = 0
        container.maximumNumberOfLines = singleLine ? 1 : 0
        container.lineBreakMode = singleLine ? .byTruncatingTail : .byWordWrapping
    }

    private static func textHeight(_ text: NSAttributedString, width: CGFloat, singleLine: Bool) -> CGFloat {
        guard text.length > 0 else { return 0 }
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: width, height: .greatestFiniteMagnitude))
        configure(container, singleLine: singleLine)
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        manager.ensureLayout(for: container)
        return ceil(manager.usedRect(for: container).maxY)
    }
}

final class DashboardLogDetailTextView: NSTextView {
    private let storage: NSTextStorage

    init(frame: NSRect, text: NSAttributedString, singleLine: Bool) {
        let storage = NSTextStorage(attributedString: text)
        let manager = NSLayoutManager()
        let container = NSTextContainer(size: NSSize(width: frame.width, height: .greatestFiniteMagnitude))
        DashboardLogDetailLayout.configure(container, singleLine: singleLine)
        storage.addLayoutManager(manager)
        manager.addTextContainer(container)
        self.storage = storage
        super.init(frame: frame, textContainer: container)
        isEditable = false
        isSelectable = true
        isRichText = true
        drawsBackground = false
        isVerticallyResizable = false
        isHorizontallyResizable = false
        textContainerInset = .zero
        isContinuousSpellCheckingEnabled = false
        isGrammarCheckingEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        container.widthTracksTextView = true
    }

    required init?(coder: NSCoder) { nil }

    override func cursorUpdate(with event: NSEvent) {
        if !routeCursorUpdate(with: event) { super.cursorUpdate(with: event) }
    }

    override func mouseMoved(with event: NSEvent) {
        if !routeCursorUpdate(with: event) { super.mouseMoved(with: event) }
    }

    private func routeCursorUpdate(with event: NSEvent) -> Bool {
        guard let hit = dashboardLogHitView(in: window, at: event.locationInWindow),
              hit !== self, !hit.isDescendant(of: self) else { return false }
        hit.cursorUpdate(with: event)
        return true
    }

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string else { return false }
        let selected = selectedRanges.map { (string as NSString).substring(with: $0.rangeValue) }
        // Drop the layout break after an overlong key while keeping its tab delimiter.
        let text = selected.joined(separator: "\n").replacingOccurrences(of: "\t\u{2028}", with: "\t")
        return pasteboard.setString(text.replacingOccurrences(of: "\u{2028}", with: "\n"), forType: type)
    }
}

private final class DashboardLogDetailPanel: NSView {
    override var isFlipped: Bool { true }

    init(details: [DashboardLogDetailLine], filter: DashboardLogFilter, width: CGFloat) {
        let layout = DashboardLogDetailLayout(details: details, width: width, filter: filter)
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: layout.height))
        if layout.body.length > 0 {
            let body = DashboardLogDetailTextView(frame: layout.bodyFrame, text: layout.body, singleLine: false)
            body.setAccessibilityLabel(layout.bodyAccessibilityLabel)
            addSubview(body)
        }
        if let separatorFrame = layout.separatorFrame {
            let separator = NSBox(frame: separatorFrame)
            separator.boxType = .separator
            addSubview(separator)
            let metadata = DashboardLogDetailTextView(frame: layout.metadataFrame, text: layout.metadata, singleLine: true)
            metadata.toolTip = layout.metadataTooltip
            metadata.setAccessibilityLabel(layout.metadata.string)
            addSubview(metadata)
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

func dashboardLogHitView(in window: NSWindow?, at point: NSPoint) -> NSView? {
    guard let content = window?.contentView else { return nil }
    return content.hitTest(content.superview?.convert(point, from: nil) ?? point)
}
