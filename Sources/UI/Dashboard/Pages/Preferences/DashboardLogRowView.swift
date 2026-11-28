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

    override var interiorBackgroundStyle: NSView.BackgroundStyle {
        isSelected && isEmphasized ? .emphasized : .normal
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
    private static let valueFont = NSFont.monospacedSystemFont(ofSize: 11, weight: .regular)

    struct Layout {
        var width: CGFloat
        var timeWidth: CGFloat

        var categoryX: CGFloat { DashboardLogRowView.inset + 6 + timeWidth + 6 + 56 + 6 }
        var messageX: CGFloat { categoryX + 120 + 6 }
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
    private let chevron = NSImageView()
    /// Fixed 14pt slot the chevron rotates inside; layout moves the slot, never the rotated image.
    private let chevronSlot = DashboardLogFlippedView()
    private var panel: NSView?
    private var entry: DashboardLogEntry?
    private var filter = DashboardLogFilter()
    private var chevronExpanded = false
    private var style: NSView.BackgroundStyle = .normal

    override var isFlipped: Bool { true }

    /// Kept local on purpose: NSTableCellView would forward the emphasized style to every
    /// descendant control, which turns the detail panel's text white on its light fill.
    /// Header colors are applied explicitly in `updateColors()`.
    override var backgroundStyle: NSView.BackgroundStyle {
        get { style }
        set {
            style = newValue
            updateColors()
        }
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
        chevron.image = NSImage(systemSymbolName: "chevron.right", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
        chevron.imageScaling = .scaleNone
        chevron.frame = NSRect(x: 0, y: 0, width: 14, height: 14)
        chevronSlot.addSubview(chevron)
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
        category.frame = NSRect(x: layout.categoryX, y: 3, width: 120, height: 14)
        message.frame = NSRect(x: layout.messageX, y: 3, width: layout.messageWidth, height: 14)
        chevronSlot.frame = NSRect(x: layout.chevronX, y: 3, width: 14, height: 14)
        time.stringValue = timestamp
        level.stringValue = entry.level?.rawValue ?? ""
        dot.isHidden = entry.level == nil
        chevronSlot.isHidden = !expandable
        if expanded != chevronExpanded {
            chevronExpanded = expanded
            // frameCenterRotation turns around the image's own center; in the flipped slot
            // +90° is clockwise, so chevron.right points down when expanded.
            let rotation: CGFloat = expanded ? 90 : 0
            if animate {
                NSAnimationContext.runAnimationGroup { context in
                    context.duration = 0.15
                    context.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    chevron.animator().frameCenterRotation = rotation
                }
            } else {
                chevron.frameCenterRotation = rotation
            }
        }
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
            detailPanel.frame.origin = NSPoint(x: layout.categoryX, y: DashboardLogRowView.headerHeight + 1)
            addSubview(detailPanel)
            panel = detailPanel
        }
    }

    private func updateColors() {
        guard let entry else { return }
        let emphasized = backgroundStyle == .emphasized
        let selectedText = NSColor.alternateSelectedControlTextColor
        time.textColor = emphasized ? selectedText : .secondaryLabelColor
        level.textColor = emphasized ? selectedText : entry.level?.color
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = level.textColor?.cgColor
        }
        chevron.contentTintColor = emphasized ? selectedText : .tertiaryLabelColor
        category.attributedStringValue = Self.highlighted(entry.category, font: Self.valueFont,
            color: emphasized ? selectedText : .secondaryLabelColor, filter: filter, emphasized: emphasized)
        message.attributedStringValue = Self.highlighted(DashboardLogEntry.displayText(entry.message, folded: true),
            font: Self.messageFont, color: emphasized ? selectedText : .labelColor, filter: filter, emphasized: emphasized)
    }

    fileprivate static func highlighted(
        _ text: String, font: NSFont, color: NSColor, filter: DashboardLogFilter,
        emphasized: Bool = false, wrapping: NSLineBreakMode = .byTruncatingTail
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.lineBreakMode = wrapping
        let result = NSMutableAttributedString(string: text, attributes: [
            .font: font, .foregroundColor: color, .paragraphStyle: paragraph
        ])
        let highlight = emphasized ? NSColor.white.withAlphaComponent(0.28) : NSColor.systemYellow.withAlphaComponent(0.30)
        for range in filter.highlightRanges(in: text) {
            result.addAttribute(.backgroundColor, value: highlight, range: NSRange(range, in: text))
        }
        return result
    }
}

private final class DashboardLogFlippedView: NSView {
    override var isFlipped: Bool { true }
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

    var valueOffset: CGFloat { key.isEmpty ? 0 : 70 }

    func height(contentWidth: CGFloat) -> CGFloat {
        switch kind {
        case .separator: return 1
        case .metadata: return 14
        case .message, .field:
            let width = max(1, contentWidth - valueOffset)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = lineBreak
            let rect = (value as NSString).boundingRect(
                with: NSSize(width: width, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font, .paragraphStyle: paragraph]
            )
            return max(14, ceil(rect.height) + 1)
        }
    }
}

private final class DashboardLogDetailPanel: NSView {
    override var isFlipped: Bool { true }

    init(details: [DashboardLogDetailLine], filter: DashboardLogFilter, width: CGFloat) {
        super.init(frame: NSRect(x: 0, y: 0, width: width,
                                 height: Self.height(details: details, width: width)))
        var y: CGFloat = 7
        for (index, line) in details.enumerated() {
            if index > 0 { y += Self.spacing(after: details[index - 1], before: line) }
            let contentWidth = max(1, width - 20)
            let height = line.height(contentWidth: contentWidth)
            if line.kind == .separator {
                let separator = NSBox(frame: NSRect(x: 10, y: y, width: contentWidth, height: 1))
                separator.boxType = .separator
                addSubview(separator)
            } else {
                if !line.key.isEmpty {
                    let key = NSTextField(labelWithString: line.key)
                    key.font = .systemFont(ofSize: 11)
                    key.textColor = .secondaryLabelColor
                    key.lineBreakMode = .byTruncatingTail
                    key.toolTip = line.key
                    key.setAccessibilityElement(false)
                    key.frame = NSRect(x: 10, y: y, width: 64, height: 14)
                    addSubview(key)
                }
                let value = NSTextField(wrappingLabelWithString: "")
                value.isSelectable = true
                value.maximumNumberOfLines = line.kind == .metadata ? 1 : 0
                value.lineBreakMode = line.lineBreak
                if let cell = value.cell as? NSTextFieldCell {
                    cell.usesSingleLineMode = line.kind == .metadata
                    cell.wraps = line.kind != .metadata
                    cell.isScrollable = false
                }
                value.attributedStringValue = DashboardLogCellView.highlighted(
                    line.value, font: line.font, color: line.kind == .metadata ? .secondaryLabelColor : .labelColor,
                    filter: line.kind == .metadata ? DashboardLogFilter() : filter, wrapping: line.lineBreak
                )
                if !line.key.isEmpty { value.setAccessibilityLabel("\(line.key): \(line.value)") }
                value.toolTip = line.tooltip
                value.frame = NSRect(x: 10 + line.valueOffset, y: y,
                                     width: max(1, contentWidth - line.valueOffset), height: height)
                addSubview(value)
            }
            y += height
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

    static func height(details: [DashboardLogDetailLine], width: CGFloat) -> CGFloat {
        details.enumerated().reduce(CGFloat(14)) { height, item in
            let (index, line) = item
            let gap = index > 0 ? spacing(after: details[index - 1], before: line) : 0
            return height + gap + line.height(contentWidth: max(1, width - 20))
        }
    }

    private static func spacing(after previous: DashboardLogDetailLine, before next: DashboardLogDetailLine) -> CGFloat {
        previous.kind == next.kind ? 2 : 6
    }
}

extension DashboardLogCellView {
    static func detailHeight(_ details: [DashboardLogDetailLine], width: CGFloat) -> CGFloat {
        DashboardLogDetailPanel.height(details: details, width: width)
    }
}
