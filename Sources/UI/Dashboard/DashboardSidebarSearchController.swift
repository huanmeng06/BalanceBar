import AppKit

final class DashboardSearchResultsTableView: NSTableView {
    private(set) var isSelectingWithMouse = false

    override func mouseDown(with event: NSEvent) {
        isSelectingWithMouse = true
        defer { isSelectingWithMouse = false }
        super.mouseDown(with: event)
    }
}

final class DashboardSidebarSearchController: NSObject, NSTableViewDataSource, NSTableViewDelegate {
    private struct ResultCopy: Equatable {
        let titleMatches: [NSRange]
        let snippet: String?
        let snippetMatches: [NSRange]

        init(entry: DashboardSettingsIndex.Entry, words: [String]) {
            titleMatches = DashboardSettingsIndex.matchRanges(in: entry.title, words: words)
            let context = entry.keywords + [entry.pageTitle] + [entry.group].compactMap { $0 }
            let descriptionWords = words.filter { word in
                !context.contains { DashboardSettingsIndex.matchRange(in: $0, for: word) != nil }
            }
            let copy = titleMatches.isEmpty
                ? (entry.descriptions + entry.expandedDescriptions).first {
                    !DashboardSettingsIndex.matchRanges(in: $0, words: descriptionWords).isEmpty
                }
                : nil
            snippet = copy?.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            snippetMatches = snippet.map { DashboardSettingsIndex.matchRanges(in: $0, words: words) } ?? []
        }
    }

    let view = NSView()
    private let scrollView = NSScrollView()
    let table = DashboardSearchResultsTableView()
    private let emptyView: DashboardSidebarSearchEmptyView
    private let showsDarkIcons: Bool
    private(set) var results: [DashboardSettingsIndex.Entry] = []
    private var resultCopy: [ResultCopy] = []
    var onOpen: ((DashboardSettingsIndex.Entry) -> Void)?
    private var isUpdating = false

    init(layoutPolicy: DashboardSidebarScrollLayoutPolicy, capabilities: DashboardPlatformCapabilities, searchHeader: NSView) {
        showsDarkIcons = capabilities.usesNativeWindowSurface
        emptyView = DashboardSidebarSearchEmptyView(searchHeader: searchHeader)
        super.init()
        let column = NSTableColumn(identifier: .init("settingsSearch"))
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .sourceList
        table.rowSizeStyle = .custom
        table.rowHeight = 38
        table.intercellSpacing.height = 2
        table.allowsEmptySelection = true
        table.backgroundColor = .clear
        table.delegate = self
        table.dataSource = self
        table.target = self
        table.action = #selector(clickResult)
        scrollView.documentView = table
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        layoutPolicy.apply(to: scrollView)
        for child in [scrollView, emptyView] {
            child.frame = view.bounds
            child.autoresizingMask = [.width, .height]
            view.addSubview(child)
        }
    }

    func update(_ results: [DashboardSettingsIndex.Entry], query: String) {
        let previousTitle = emptyView.fullTitle
        emptyView.update(query: results.isEmpty ? query.trimmingCharacters(in: .whitespacesAndNewlines) : nil)
        let emptyTitle = emptyView.fullTitle
        let accessibilityText = tr(.keyDashboardSearchResultCount, arguments: [String(results.count)])
        let announcesChange = emptyTitle.map { $0 != previousTitle }
            ?? (accessibilityText != table.accessibilityLabel() || self.results != results)
        table.setAccessibilityElement(emptyTitle == nil)
        table.setAccessibilityLabel(accessibilityText)
        let words = DashboardSettingsIndex.words(query)
        let copy = results.map { ResultCopy(entry: $0, words: words) }
        if self.results != results || resultCopy != copy {
            let selectedID = result(at: table.selectedRow)?.id
            let offset = DashboardPageScrollPosition.visualOffsetY(of: scrollView)
            let heightsChanged = IndexSet(copy.indices.filter {
                !resultCopy.indices.contains($0) || (copy[$0].snippet == nil) != (resultCopy[$0].snippet == nil)
            })
            isUpdating = true
            self.results = results
            resultCopy = copy
            table.reloadData()
            table.noteHeightOfRows(withIndexesChanged: heightsChanged)
            if let index = results.firstIndex(where: { $0.id == selectedID }) {
                table.selectRowIndexes(IndexSet(integer: index), byExtendingSelection: false)
            } else {
                table.deselectAll(nil)
            }
            DashboardPageScrollPosition.restore(visualOffsetY: offset, in: scrollView)
            isUpdating = false
        }
        if announcesChange, scrollView.window != nil {
            NSAccessibility.post(
                element: emptyTitle == nil ? table : emptyView, notification: .announcementRequested,
                userInfo: [.announcement: emptyTitle ?? accessibilityText,
                           .priority: NSAccessibilityPriorityLevel.medium.rawValue]
            )
        }
    }

    func focusFirst() -> Bool {
        guard !results.isEmpty, let window = table.window, window.makeFirstResponder(table) else { return false }
        if table.selectedRow == -1 {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        }
        table.scrollRowToVisible(table.selectedRow)
        return true
    }

    func clear() {
        emptyView.update(query: nil)
        guard !results.isEmpty else { return }
        isUpdating = true
        results = []
        resultCopy = []
        table.deselectAll(nil)
        table.reloadData()
        DashboardPageScrollPosition.restore(visualOffsetY: 0, in: scrollView)
        isUpdating = false
    }

    func openFirst() -> Bool {
        guard let first = results.first else { return false }
        onOpen?(first)
        return true
    }

    func numberOfRows(in tableView: NSTableView) -> Int { results.count }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        resultCopy[row].snippet == nil ? tableView.rowHeight : 53
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let result = result(at: row) else { return nil }
        let icon = NSImageView(image: DashboardSidebarIconRenderer.shared.image(
            for: result.page, appearance: tableView.effectiveAppearance,
            scale: tableView.window?.backingScaleFactor ?? 1, usesDarkIcons: showsDarkIcons
        ))
        icon.setAccessibilityElement(false)
        let copy = resultCopy[row]
        let title = DashboardSearchMatchLabel(text: result.title, matches: copy.titleMatches, fontSize: 13, weight: .medium)
        let path = NSTextField(labelWithString: result.path)
        path.font = .systemFont(ofSize: 11)
        path.textColor = .secondaryLabelColor
        var textRows: [NSTextField] = [title, path]
        if let snippet = copy.snippet {
            textRows.append(DashboardSearchMatchLabel(text: snippet, matches: copy.snippetMatches,
                                                     fontSize: 11, weight: .regular, isSnippet: true))
        }
        for label in textRows {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let labels = NSStackView(views: textRows)
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        let cell = DashboardSearchResultCell(textRows: textRows)
        cell.addSubview(icon)
        cell.addSubview(labels)
        icon.translatesAutoresizingMaskIntoConstraints = false
        labels.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            icon.leadingAnchor.constraint(equalTo: cell.leadingAnchor, constant: 5),
            icon.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
            icon.widthAnchor.constraint(equalToConstant: DashboardSidebarIconRenderer.imageSize),
            icon.heightAnchor.constraint(equalTo: icon.widthAnchor),
            labels.leadingAnchor.constraint(equalTo: icon.trailingAnchor, constant: 6),
            labels.trailingAnchor.constraint(equalTo: cell.trailingAnchor, constant: -5),
            labels.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        for label in textRows {
            label.widthAnchor.constraint(equalTo: labels.widthAnchor).isActive = true
        }
        cell.setAccessibilityLabel(([result.title, result.path] + [copy.snippet].compactMap { $0 }).joined(separator: ", "))
        return cell
    }

    func tableViewSelectionDidChange(_ notification: Notification) {
        guard !isUpdating, let entry = result(at: table.selectedRow) else { return }
        // A mouse click also fires the action, including on an already selected row.
        if table.isSelectingWithMouse { return }
        onOpen?(entry)
    }

    @objc private func clickResult() {
        guard let entry = result(at: table.clickedRow) else { return }
        onOpen?(entry)
    }

    private func result(at row: Int) -> DashboardSettingsIndex.Entry? {
        results.indices.contains(row) ? results[row] : nil
    }
}

private final class DashboardSearchResultCell: NSTableCellView {
    private let textRows: [NSTextField]

    init(textRows: [NSTextField]) {
        self.textRows = textRows
        super.init(frame: .zero)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var backgroundStyle: NSView.BackgroundStyle {
        didSet {
            let emphasized = backgroundStyle == .emphasized
            for (index, label) in textRows.enumerated() {
                let color: NSColor = emphasized ? .alternateSelectedControlTextColor
                    : (index == 0 ? .labelColor : .secondaryLabelColor)
                label.textColor = color
                (label as? DashboardSearchMatchLabel)?.updateText()
            }
        }
    }
}

private final class DashboardSearchMatchLabel: NSTextField {
    private let text: String
    private let matches: [NSRange]
    private let baseFont: NSFont
    private let emphasisFont: NSFont
    private let isSnippet: Bool

    init(text: String, matches: [NSRange], fontSize: CGFloat, weight: NSFont.Weight, isSnippet: Bool = false) {
        self.text = text
        self.matches = matches
        baseFont = .systemFont(ofSize: fontSize, weight: weight)
        emphasisFont = .systemFont(ofSize: fontSize, weight: .semibold)
        self.isSnippet = isSnippet
        super.init(frame: .zero)
        isEditable = false
        isSelectable = false
        isBezeled = false
        drawsBackground = false
        usesSingleLineMode = true
        font = baseFont
        textColor = isSnippet ? .secondaryLabelColor : .labelColor
        updateText()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func setFrameSize(_ newSize: NSSize) {
        let widthChanged = frame.width != newSize.width
        super.setFrameSize(newSize)
        if isSnippet && widthChanged { updateText() }
    }

    func updateText() {
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.lineBreakMode = .byTruncatingTail
        let attributes: [NSAttributedString.Key: Any] = [
            .font: baseFont, .foregroundColor: textColor ?? NSColor.labelColor,
            .paragraphStyle: paragraphStyle
        ]
        let value = NSMutableAttributedString(string: text, attributes: attributes)
        for range in matches {
            value.addAttribute(.font, value: emphasisFont, range: range)
        }
        if isSnippet, value.size().width > bounds.width - 4,
           let match = matches.first, let range = Range(match, in: text) {
            // Keep a little context without letting it push the first match
            // behind the label's trailing ellipsis at narrow sidebar widths.
            let leadWidth = max(0, bounds.width - 8 - ceil(value.attributedSubstring(from: match).size().width))
            var start = range.lowerBound
            let allowance = min(leadWidth, bounds.width / 4)
            let ellipsisWidth = ("…" as NSString).size(withAttributes: [.font: baseFont]).width
            while start > text.startIndex {
                let previous = text.index(before: start)
                let prefix = NSRange(previous..<range.lowerBound, in: text)
                if value.attributedSubstring(from: prefix).size().width + ellipsisWidth > allowance { break }
                start = previous
            }
            if start > text.startIndex {
                let removed = NSRange(text.startIndex..<start, in: text)
                value.replaceCharacters(in: removed, with: NSAttributedString(string: "…", attributes: attributes))
            }
        }
        if attributedStringValue != value { attributedStringValue = value }
    }
}

private final class DashboardSidebarSearchEmptyView: NSView {
    static let identifier = NSUserInterfaceItemIdentifier("dashboard.search.empty")
    private weak var searchHeader: NSView?
    private let icon = NSImageView()
    private let title = NSTextField(wrappingLabelWithString: "")
    private let detail = NSTextField(wrappingLabelWithString: "")
    private var query: String?
    private(set) var fullTitle: String?

    override var isFlipped: Bool { true }

    init(searchHeader: NSView) {
        self.searchHeader = searchHeader
        super.init(frame: .zero)
        identifier = Self.identifier
        isHidden = true
        icon.image = NSImage(systemSymbolName: "magnifyingglass", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 40, weight: .regular))
        icon.imageScaling = .scaleProportionallyDown
        icon.contentTintColor = .tertiaryLabelColor
        icon.setAccessibilityElement(false)
        title.font = .systemFont(ofSize: 15, weight: .bold)
        title.textColor = .labelColor
        title.lineBreakMode = .byCharWrapping
        title.maximumNumberOfLines = 2
        detail.font = .systemFont(ofSize: 13)
        detail.textColor = .secondaryLabelColor
        for label in [title, detail] {
            label.alignment = .center
            label.isSelectable = false
        }
        for child in [icon, title, detail] { addSubview(child) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func update(query: String?) {
        self.query = query
        fullTitle = query.map { tr(.keyDashboardSearchNoResultsFor, arguments: [$0]) }
        isHidden = query == nil
        title.setAccessibilityLabel(fullTitle)
        detail.stringValue = fullTitle == nil ? "" : tr(.keyDashboardSearchTryAgain)
        needsLayout = true
    }

    override func layout() {
        super.layout()
        guard let query, let fullTitle, bounds.width > 36 else { return }
        let width = bounds.width - 32
        let measure = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        // Leave room for the cell's text margins when measuring the wrapped title.
        let textWidth = width - 4
        let font = title.font ?? .boldSystemFont(ofSize: 15)
        let twoLineHeight = ceil(NSLayoutManager().defaultLineHeight(for: font) * 2)
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byCharWrapping
        func fits(_ text: String) -> Bool {
            let rect = (text as NSString).boundingRect(
                with: NSSize(width: textWidth, height: .greatestFiniteMagnitude),
                options: [.usesLineFragmentOrigin, .usesFontLeading],
                attributes: [.font: font, .paragraphStyle: style]
            )
            return ceil(rect.height) <= twoLineHeight
        }
        var visibleTitle = fullTitle
        if !fits(fullTitle) {
            let characters = Array(query)
            func shortenedTitle(keeping count: Int) -> String {
                let shortenedQuery = String(characters.prefix(count)) + "…" + String(characters.suffix(count))
                return tr(.keyDashboardSearchNoResultsFor, arguments: [shortenedQuery])
            }
            var lower = 0
            var upper = characters.count / 2
            while lower < upper {
                let count = (lower + upper + 1) / 2
                if fits(shortenedTitle(keeping: count)) { lower = count } else { upper = count - 1 }
            }
            visibleTitle = shortenedTitle(keeping: lower)
        }
        title.stringValue = visibleTitle
        let titleHeight = ceil(title.cell?.cellSize(forBounds: measure).height ?? 0)
        let detailHeight = ceil(detail.cell?.cellSize(forBounds: measure).height ?? 0)
        let iconSize: CGFloat = 44
        let height = iconSize + 12 + titleHeight + 4 + detailHeight
        var top = safeAreaInsets.top
        if let searchHeader, searchHeader.window === window, window != nil {
            top = max(top, convert(searchHeader.bounds, from: searchHeader).maxY)
        }
        let availableHeight = max(0, bounds.height - top - safeAreaInsets.bottom)
        let y = top + max(0, min(availableHeight * 0.45 - height / 2, availableHeight - height))
        icon.frame = NSRect(x: (bounds.width - iconSize) / 2, y: y, width: iconSize, height: iconSize)
        title.frame = NSRect(x: 16, y: icon.frame.maxY + 12, width: width, height: titleHeight)
        detail.frame = NSRect(x: 16, y: title.frame.maxY + 4, width: width, height: detailHeight)
    }
}
