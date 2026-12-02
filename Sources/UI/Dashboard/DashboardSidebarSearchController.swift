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
    let scrollView = NSScrollView()
    let table = DashboardSearchResultsTableView()
    private let emptyLabel = NSTextField(labelWithString: "")
    private let showsDarkIcons: Bool
    private(set) var results: [DashboardSettingsIndex.Entry] = []
    var onOpen: ((DashboardSettingsIndex.Entry) -> Void)?
    private var isUpdating = false

    init(layoutPolicy: DashboardSidebarScrollLayoutPolicy, capabilities: DashboardPlatformCapabilities) {
        showsDarkIcons = capabilities.usesNativeWindowSurface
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
        emptyLabel.textColor = .secondaryLabelColor
        emptyLabel.translatesAutoresizingMaskIntoConstraints = false
        table.addSubview(emptyLabel)
        NSLayoutConstraint.activate([
            emptyLabel.leadingAnchor.constraint(equalTo: table.leadingAnchor, constant: 12),
            emptyLabel.topAnchor.constraint(equalTo: table.topAnchor, constant: 10),
        ])
    }

    func update(_ results: [DashboardSettingsIndex.Entry]) {
        let emptyText = tr(.keyDashboardSearchNoResults)
        let accessibilityText = tr(.keyDashboardSearchResultCount, arguments: [String(results.count)])
        let announcesChange = accessibilityText != table.accessibilityLabel() || self.results != results
        emptyLabel.stringValue = emptyText
        emptyLabel.isHidden = !results.isEmpty
        table.setAccessibilityLabel(accessibilityText)
        if self.results != results {
            let selectedID = result(at: table.selectedRow)?.id
            let offset = DashboardPageScrollPosition.visualOffsetY(of: scrollView)
            isUpdating = true
            self.results = results
            table.reloadData()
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
                element: table, notification: .announcementRequested,
                userInfo: [.announcement: results.isEmpty ? emptyText : accessibilityText,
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
        guard !results.isEmpty else { return }
        isUpdating = true
        results = []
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

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        guard let result = result(at: row) else { return nil }
        let icon = NSImageView(image: DashboardSidebarIconRenderer.shared.image(
            for: result.page, appearance: tableView.effectiveAppearance,
            scale: tableView.window?.backingScaleFactor ?? 1, usesDarkIcons: showsDarkIcons
        ))
        icon.setAccessibilityElement(false)
        icon.widthAnchor.constraint(equalToConstant: DashboardSidebarIconRenderer.imageSize).isActive = true
        let title = NSTextField(labelWithString: result.title)
        title.font = .systemFont(ofSize: 13, weight: .medium)
        let path = NSTextField(labelWithString: result.path)
        path.font = .systemFont(ofSize: 11)
        path.textColor = .secondaryLabelColor
        for label in [title, path] {
            label.lineBreakMode = .byTruncatingTail
            label.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        }
        let labels = NSStackView(views: [title, path])
        labels.orientation = .vertical
        labels.alignment = .leading
        labels.spacing = 2
        let stack = NSStackView(views: [icon, labels])
        stack.alignment = .centerY
        stack.spacing = 6
        stack.edgeInsets = NSEdgeInsets(top: 0, left: 5, bottom: 0, right: 5)
        let cell = NSTableCellView()
        cell.addSubview(stack)
        stack.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: cell.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: cell.trailingAnchor),
            stack.centerYAnchor.constraint(equalTo: cell.centerYAnchor),
        ])
        cell.setAccessibilityLabel("\(result.title), \(result.path)")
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
