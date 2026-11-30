import AppKit
import SQLite3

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
    static let levelFont = NSFont.systemFont(ofSize: 10, weight: .semibold)
    static let dateWidth = ceil(("00-00" as NSString).size(withAttributes: [.font: timeFont]).width) + 4
    static let timeWidth = ceil(("00:00:00.000" as NSString).size(withAttributes: [.font: timeFont]).width) + 4
    static let valueFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    struct Layout {
        static let horizontalPadding: CGFloat = 16
        var width: CGFloat
        var dateX: CGFloat { Self.horizontalPadding + DashboardLogRowView.inset + 6 }
        var timeX: CGFloat { dateX + DashboardLogCellView.dateWidth + 6 }
        var levelX: CGFloat { timeX + DashboardLogCellView.timeWidth + 6 }
        var categoryX: CGFloat { levelX + 56 + 6 }
        var messageX: CGFloat { categoryX + DashboardLogCellView.categoryWidth + 6 }
        var messageWidth: CGFloat { max(0, width - Self.horizontalPadding - DashboardLogRowView.inset - 6 - messageX) }
    }

    private let header = DashboardLogRowHeader()
    private let date = NSTextField(labelWithString: "")
    private let time = NSTextField(labelWithString: "")
    private let level = NSTextField(labelWithString: "")
    private let category = NSTextField(labelWithString: "")
    private let message = NSTextField(labelWithString: "")
    private let dot = NSView()
    private var entry: DashboardLogEntry?
    private var filter = DashboardLogFilter()
    var isRowEmphasized = false {
        didSet { if oldValue != isRowEmphasized { updateColors() } }
    }

    override var isFlipped: Bool { true }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        let row = superview as? DashboardLogRowView
        isRowEmphasized = row?.isSelected == true && row?.isEmphasized == true
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        clipsToBounds = true
        addSubview(header)
        for view in [date, time, level, category, message, dot] as [NSView] {
            header.addSubview(view)
        }
        for label in [date, time, level, category, message] {
            label.lineBreakMode = .byTruncatingTail
            label.maximumNumberOfLines = 1
        }
        date.font = Self.timeFont
        time.font = Self.timeFont
        level.font = Self.levelFont
        category.font = Self.valueFont
        message.font = Self.messageFont
        dot.wantsLayer = true
        dot.layer?.cornerRadius = 3
    }

    required init?(coder: NSCoder) { nil }

    func configure(entry: DashboardLogEntry, date dateText: String?, time timeText: String, layout: Layout, filter: DashboardLogFilter) {
        self.entry = entry
        self.filter = filter
        header.frame = NSRect(x: 0, y: 0, width: layout.width, height: DashboardLogRowView.headerHeight)
        date.frame = NSRect(x: layout.dateX, y: 3, width: Self.dateWidth, height: 14)
        time.frame = NSRect(x: layout.timeX, y: 3, width: Self.timeWidth, height: 14)
        let levelX = layout.levelX
        dot.frame = NSRect(x: levelX, y: 7, width: 6, height: 6)
        level.frame = NSRect(x: levelX + 10, y: 3, width: 46, height: 14)
        category.frame = NSRect(x: layout.categoryX, y: 3, width: Self.categoryWidth, height: 14)
        message.frame = NSRect(x: layout.messageX, y: 3, width: layout.messageWidth, height: 14)
        category.toolTip = entry.category.isEmpty ? nil : entry.category
        date.stringValue = dateText ?? ""
        time.stringValue = timeText
        level.stringValue = entry.level?.rawValue ?? ""
        dot.isHidden = entry.level == nil
        updateColors()

        header.setAccessibilityLabel([
            entry.level?.accessibilityName ?? "", entry.category,
            DashboardLogEntry.displayText(entry.message, folded: true), dateText ?? "", timeText
        ].filter { !$0.isEmpty }.joined(separator: ", "))
    }

    private func updateColors() {
        guard let entry else { return }
        let emphasized = isRowEmphasized
        let selectedText = NSColor.alternateSelectedControlTextColor
        date.textColor = emphasized ? selectedText : .tertiaryLabelColor
        time.textColor = emphasized ? selectedText : .secondaryLabelColor
        level.textColor = emphasized ? selectedText : entry.level?.color
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = level.textColor?.cgColor
        }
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

private final class DashboardLogRowHeader: NSView {
    override var isFlipped: Bool { true }
    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .staticText }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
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
    enum Kind { case header, message, field, metadata }

    let kind: Kind
    var key = ""
    var value = ""
    var tooltip: String? = nil
    var level: DashboardLogEntry.Level? = nil

    var font: NSFont {
        kind == .message ? .systemFont(ofSize: 12) : .monospacedSystemFont(ofSize: 11, weight: .regular)
    }

    static let lineHeight: CGFloat = 15

    static func fieldAnnotation(key: String, value: String) -> String? {
        guard key == "sqlite_code", let code = Int32(value), let message = sqlite3_errstr(code) else { return nil }
        let description = String(cString: message)
        return description.isEmpty || description == "unknown error" ? nil : description
    }
}

private extension NSAttributedString.Key {
    static let logCopiedText = Self("BalanceBar.logCopiedText")
}

struct DashboardLogDetailLayout {
    private static let fieldLineBreak = try! NSRegularExpression(pattern: #"\r\n|\r|\n"#)

    let keyWidth: CGFloat
    let header: NSAttributedString
    let headerFrame: NSRect
    let body: NSAttributedString
    let bodyAccessibilityLabel: String
    let metadata: NSAttributedString
    let metadataTooltip: String?
    let bodyFrame: NSRect
    let separatorFrame: NSRect?
    let metadataFrame: NSRect
    let height: CGFloat

    init(details: [DashboardLogDetailLine], width: CGFloat, filter: DashboardLogFilter = .init()) {
        let contentWidth = max(1, width - 24)
        let header = NSMutableAttributedString()
        if let line = details.first(where: { $0.kind == .header }) {
            let style = Self.paragraph()
            style.lineBreakMode = .byTruncatingTail
            if let level = line.level {
                header.append(NSAttributedString(string: "● \(level.rawValue)", attributes: [
                    .font: DashboardLogCellView.levelFont, .foregroundColor: level.color, .paragraphStyle: style
                ]))
            }
            for (text, font) in [(line.key, DashboardLogCellView.valueFont), (line.value, DashboardLogCellView.timeFont)]
                where !text.isEmpty {
                header.append(NSAttributedString(string: (header.length == 0 ? "" : "   ") + text, attributes: [
                    .font: font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style
                ]))
            }
        }
        self.header = header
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
                let key = NSMutableAttributedString(string: line.key + "\t" + (wrapsKey ? "\u{2028}" : ""), attributes: [
                    .font: line.font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style
                ])
                if wrapsKey {
                    key.addAttribute(.logCopiedText, value: "", range: NSRange(location: key.length - 1, length: 1))
                }
                body.append(key)
            default:
                continue
            }
            let value = NSMutableAttributedString(attributedString: DashboardLogCellView.highlighted(
                line.value, font: line.font, color: .labelColor, filter: filter, paragraph: style))
            if line.kind == .field {
                let range = NSRange(location: 0, length: value.length)
                let original = line.value as NSString
                for match in Self.fieldLineBreak.matches(in: line.value, range: range).reversed() {
                    value.replaceCharacters(in: match.range, with: "\u{2028}")
                    value.addAttribute(.logCopiedText, value: original.substring(with: match.range),
                                       range: NSRange(location: match.range.location, length: 1))
                }
            }
            if line.kind == .field, let annotation = DashboardLogDetailLine.fieldAnnotation(key: line.key, value: line.value) {
                value.append(NSAttributedString(string: " · " + annotation, attributes: [
                    .font: line.font, .foregroundColor: NSColor.secondaryLabelColor, .paragraphStyle: style,
                    .logCopiedText: ""
                ]))
            }
            body.append(value)
            if index < bodyLines.count - 1 {
                body.append(NSAttributedString(string: "\n", attributes: [.font: line.font, .foregroundColor: NSColor.labelColor, .paragraphStyle: style]))
            }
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
        let headerHeight = Self.textHeight(header, width: contentWidth, singleLine: true)
        headerFrame = NSRect(x: 12, y: 10, width: contentWidth, height: headerHeight)
        bodyFrame = NSRect(x: 12, y: headerFrame.maxY + (headerHeight > 0 ? 6 : 0),
                           width: contentWidth, height: bodyHeight)
        if metadataHeight > 0 {
            let separatorY = bodyFrame.maxY + 6
            separatorFrame = NSRect(x: 12, y: separatorY, width: contentWidth, height: 1)
            metadataFrame = NSRect(x: 12, y: separatorY + 7, width: contentWidth, height: metadataHeight)
        } else {
            separatorFrame = nil
            metadataFrame = .zero
        }
        height = max(bodyFrame.maxY, metadataFrame.maxY) + 10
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

    override var writablePasteboardTypes: [NSPasteboard.PasteboardType] { [.string] }

    override func writeSelection(to pasteboard: NSPasteboard, type: NSPasteboard.PasteboardType) -> Bool {
        guard type == .string, let storage = textStorage else { return false }
        let source = storage.string as NSString
        let selected = selectedRanges.map { selection in
            var text = ""
            storage.enumerateAttribute(.logCopiedText, in: selection.rangeValue) { replacement, range, _ in
                if let replacement = replacement as? String {
                    text += String(repeating: replacement, count: range.length)
                } else {
                    text += source.substring(with: range)
                }
            }
            return text
        }
        return pasteboard.setString(selected.joined(separator: "\n"), forType: type)
    }
}

final class DashboardLogDetailDocument: NSView {
    private let details: [DashboardLogDetailLine]
    private let filter: DashboardLogFilter
    let heading = DashboardLogDetailTextView(frame: .zero, text: NSAttributedString(), singleLine: true)
    let body = DashboardLogDetailTextView(frame: .zero, text: NSAttributedString(), singleLine: false)
    private let metadata = DashboardLogDetailTextView(frame: .zero, text: NSAttributedString(), singleLine: true)
    private let separator = NSBox()

    override var isFlipped: Bool { true }

    init(details: [DashboardLogDetailLine], filter: DashboardLogFilter, width: CGFloat) {
        self.details = details
        self.filter = filter
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: 0))
        separator.boxType = .separator
        addSubview(heading)
        addSubview(body)
        addSubview(separator)
        addSubview(metadata)
        updateLayout()
    }

    required init?(coder: NSCoder) { nil }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = frame.width != newSize.width
        super.setFrameSize(newSize)
        if widthChanged { updateLayout() }
    }

    private func updateLayout() {
        let layout = DashboardLogDetailLayout(details: details, width: frame.width, filter: filter)
        heading.frame = layout.headerFrame
        heading.isHidden = layout.header.length == 0
        heading.setAccessibilityLabel(layout.header.string)
        if heading.textStorage?.isEqual(to: layout.header) == false {
            heading.textStorage?.setAttributedString(layout.header)
        }
        body.frame = layout.bodyFrame
        metadata.frame = layout.metadataFrame
        separator.frame = layout.separatorFrame ?? .zero
        body.setAccessibilityLabel(layout.bodyAccessibilityLabel)
        metadata.setAccessibilityLabel(layout.metadata.string)
        metadata.toolTip = layout.metadataTooltip
        if body.textStorage?.isEqual(to: layout.body) == false { body.textStorage?.setAttributedString(layout.body) }
        if metadata.textStorage?.isEqual(to: layout.metadata) == false { metadata.textStorage?.setAttributedString(layout.metadata) }
        metadata.isHidden = layout.separatorFrame == nil
        separator.isHidden = metadata.isHidden
        super.setFrameSize(NSSize(width: frame.width, height: layout.height))
    }
}

func dashboardLogHitView(in window: NSWindow?, at point: NSPoint) -> NSView? {
    guard let content = window?.contentView else { return nil }
    return content.hitTest(content.superview?.convert(point, from: nil) ?? point)
}
