import AppKit

final class DashboardLogsPage: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let viewer = DashboardLogViewer()
    private let table = DashboardLogTableView()
    private let scroll = DashboardLogScrollView()
    private let levelPicker = NSPopUpButton()
    private let search = DashboardLogSearchField()
    private let count = NSTextField(labelWithString: "")
    private let newLogsButton = DashboardLogNewEntriesButton()
    private let statusIcon = NSImageView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let statusStack = NSStackView()
    private var filter = DashboardLogFilter()
    private var searchTask: DispatchWorkItem?
    private var refreshGeneration = 0
    private var exportInProgress = false
    private var entries: [DashboardLogEntry] = []
    private var visibleEntries: [DashboardLogEntry] = []
    private var expandedIDs: Set<Int> = []
    private var timestamps: [String] = []
    private struct Notice: Equatable {
        let symbol: String
        let text: String
    }

    private var notices: [Notice] = []
    private var columnWidth: CGFloat = 0
    private let readSnapshot: () -> SwitchLog.ReadResult
    private let now: () -> TimeInterval
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private let visibilityOverride: ((NSView) -> Bool)?
    private let animateClipOrigin: (NSClipView, NSPoint) -> Void
    private var isVisible = false
    private var reading = false
    private var dirty = true
    private var lastRefreshStart: TimeInterval?
    private var scheduledRefresh: DispatchWorkItem?
    private var pendingUpdate: (result: SwitchLog.ReadResult, entries: [DashboardLogEntry])?
    private var latestEntries: [DashboardLogEntry]?
    private var nextLogID = 0
    private var unseenEntries: [DashboardLogEntry] = []
    private(set) var followsTail = true
    private(set) var isAnimatingDisclosure = false
    private var disclosureGeneration = 0
    private var isUserScrolling = false
    private var updatingRows = false
    #if DEBUG
    private var focusObservation: NSKeyValueObservation?
    #endif
    private var showingNewLogs = false
    private var announcedNewLogs = false

    private struct ScrollPosition {
        let id: Int?
        let offset: CGFloat
    }

    private let calendar = Calendar.autoupdatingCurrent
    private let clock = timestampFormatter("HH:mm:ss.SSS")
    private let datedClock = timestampFormatter("MM-dd HH:mm:ss.SSS")
    private let utcClock = timestampFormatter("HH:mm:ss.SSS'Z'", timeZone: TimeZone(secondsFromGMT: 0)!)

    init(
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        },
        visibility: ((NSView) -> Bool)? = nil,
        animateClipOrigin: @escaping (NSClipView, NSPoint) -> Void = { $0.animator().setBoundsOrigin($1) },
        readSnapshot: @escaping () -> SwitchLog.ReadResult = SwitchLog.readSnapshot
    ) {
        self.readSnapshot = readSnapshot
        self.now = now
        self.schedule = schedule
        visibilityOverride = visibility
        self.animateClipOrigin = animateClipOrigin
        super.init()
        configureViewer()
        observeLiveUpdates()
    }

    deinit {
        scheduledRefresh?.cancel()
        NotificationCenter.default.removeObserver(self)
    }

    func makeViewer() -> NSView {
        let selectedLevel = max(0, levelPicker.indexOfSelectedItem)
        levelPicker.removeAllItems()
        levelPicker.addItems(withTitles: [
            tr(.keyDashboardLogsPageFilterAll), tr(.keyDashboardLogsPageFilterInfo),
            tr(.keyDashboardLogsPageFilterWarning), tr(.keyDashboardLogsPageFilterError)
        ])
        levelPicker.selectItem(at: selectedLevel)
        levelPicker.setAccessibilityLabel(tr(.keyDashboardLogsPageFilterAccessibility))
        search.placeholderString = tr(.keyDashboardLogsPageSearch)
        search.setAccessibilityLabel(search.placeholderString)
        updateVisibility()
        return viewer
    }

    private func configureViewer() {
        let box = NSBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 1
        box.borderColor = .separatorColor
        box.fillColor = .textBackgroundColor
        box.contentViewMargins = .zero
        let background = NSView()
        box.contentView = background

        let bar = NSView()
        for control in [levelPicker, search, count] as [NSView] {
            bar.addSubview(control)
            control.translatesAutoresizingMaskIntoConstraints = false
        }
        let smallFont = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        levelPicker.controlSize = .small
        levelPicker.font = smallFont
        let toolbarLabelPriority = NSLayoutConstraint.Priority(NSLayoutConstraint.Priority.defaultHigh.rawValue + 1)
        levelPicker.setContentCompressionResistancePriority(toolbarLabelPriority, for: .horizontal)
        levelPicker.isEnabled = false
        levelPicker.target = self
        levelPicker.action = #selector(applyFilter)
        search.controlSize = .small
        search.font = smallFont
        search.isEnabled = false
        search.sendsSearchStringImmediately = false
        search.delegate = self
        search.onClear = { [weak self] in self?.clearSearch() }
        count.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
        count.textColor = .secondaryLabelColor
        count.alignment = .right
        count.isHidden = true
        count.setContentCompressionResistancePriority(toolbarLabelPriority, for: .horizontal)
        let preferredSearchWidth = search.widthAnchor.constraint(equalToConstant: 220)
        preferredSearchWidth.priority = .defaultHigh
        NSLayoutConstraint.activate([
            levelPicker.leadingAnchor.constraint(equalTo: bar.leadingAnchor, constant: 10),
            levelPicker.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            search.leadingAnchor.constraint(equalTo: levelPicker.trailingAnchor, constant: 8),
            search.centerYAnchor.constraint(equalTo: bar.centerYAnchor),
            preferredSearchWidth,
            search.widthAnchor.constraint(greaterThanOrEqualToConstant: 120),
            count.leadingAnchor.constraint(greaterThanOrEqualTo: search.trailingAnchor, constant: 12),
            count.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            count.centerYAnchor.constraint(equalTo: bar.centerYAnchor)
        ])

        let divider = NSBox()
        divider.boxType = .separator
        let column = NSTableColumn(identifier: NSUserInterfaceItemIdentifier("log"))
        column.minWidth = 0
        column.maxWidth = .greatestFiniteMagnitude
        column.resizingMask = .autoresizingMask
        table.addTableColumn(column)
        table.headerView = nil
        table.style = .inset
        table.selectionHighlightStyle = .regular
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = [.width]
        table.usesAutomaticRowHeights = false
        table.intercellSpacing = .zero
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
        table.onToggle = { [weak self] row in self?.changeExpansion(rows: IndexSet(integer: row), expand: nil) }
        table.onKeyExpansion = { [weak self] expand in
            guard let self else { return }
            self.changeExpansion(rows: self.table.selectedRowIndexes, expand: expand)
        }
        table.onCopy = { [weak self] in self?.copySelection() }
        table.menuForRow = { [weak self] row in self?.contextMenu(row: row) }
        table.onWidthChange = { [weak self] in self?.updateColumnWidth() }
        table.onRowInteraction = { [weak self] in self?.followsTail = false }
        scroll.onScrollWheel = { [weak self] in self?.updateTailFromUserScroll() }

        scroll.documentView = table
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = false
        scroll.verticalScrollElasticity = .none
        scroll.horizontalScrollElasticity = .none
        scroll.automaticallyAdjustsContentInsets = false
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        statusStack.orientation = .vertical
        statusStack.alignment = .centerX
        statusStack.spacing = 6
        status.textColor = .secondaryLabelColor
        status.font = .systemFont(ofSize: 12)
        status.alignment = .center
        statusStack.addArrangedSubview(statusIcon)
        statusStack.addArrangedSubview(status)
        statusStack.isHidden = true

        newLogsButton.target = self
        newLogsButton.action = #selector(jumpToNewLogs)
        newLogsButton.isHidden = true
        newLogsButton.acceptsPointer = false
        newLogsButton.alphaValue = 0

        viewer.addSubview(box)
        box.translatesAutoresizingMaskIntoConstraints = false
        for view in [bar, divider, scroll, statusStack, newLogsButton] {
            background.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: viewer.topAnchor, constant: 12),
            box.leadingAnchor.constraint(equalTo: viewer.leadingAnchor, constant: 16),
            box.trailingAnchor.constraint(equalTo: viewer.trailingAnchor, constant: -16),
            box.bottomAnchor.constraint(equalTo: viewer.bottomAnchor, constant: -12),
            bar.topAnchor.constraint(equalTo: background.topAnchor, constant: 1),
            bar.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 1),
            bar.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -1),
            bar.heightAnchor.constraint(equalToConstant: 36),
            divider.topAnchor.constraint(equalTo: bar.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            scroll.topAnchor.constraint(equalTo: divider.bottomAnchor),
            scroll.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: background.bottomAnchor, constant: -1),
            newLogsButton.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            newLogsButton.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -10),
            statusStack.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            statusStack.centerYAnchor.constraint(equalTo: scroll.centerYAnchor),
            statusStack.widthAnchor.constraint(lessThanOrEqualTo: scroll.widthAnchor, constant: -48),
            statusIcon.widthAnchor.constraint(equalToConstant: 24),
            statusIcon.heightAnchor.constraint(equalToConstant: 24)
        ])
    }

    private func observeLiveUpdates() {
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(logDidAppend), name: SwitchLog.didAppendNotification, object: nil)
        for name in [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification] {
            center.addObserver(self, selector: #selector(windowVisibilityDidChange(_:)), name: name, object: nil)
        }
        center.addObserver(self, selector: #selector(windowFocusDidChange(_:)),
                           name: DashboardSearchWindow.didChangeFirstResponder, object: nil)
        center.addObserver(self, selector: #selector(clipDidScroll),
                           name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        center.addObserver(self, selector: #selector(beginLiveScroll),
                           name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        center.addObserver(self, selector: #selector(endLiveScroll),
                           name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        scroll.contentView.postsBoundsChangedNotifications = true
        viewer.visibilityDidChange = { [weak self] in self?.updateVisibility() }
        #if DEBUG
        viewer.windowDidChange = { [weak self] in self?.observeResponder() }
        #endif
    }

    #if DEBUG
    private func observeResponder() {
        focusObservation = viewer.window?.observe(\.firstResponder, options: [.old, .new]) { [weak self] window, change in
            guard let self, self.isVisible, change.newValue.flatMap({ $0 }) === window,
                  let oldView = change.oldValue.flatMap({ $0 }) as? NSView,
                  oldView === self.table || oldView.isDescendant(of: self.table) else { return }
            assertionFailure("Diagnostic log focus fell back to the window\n" + Thread.callStackSymbols.joined(separator: "\n"))
        }
    }
    #endif

    @objc private func logDidAppend() {
        dirty = true
        scheduleRefresh()
    }

    @objc private func windowVisibilityDidChange(_ notification: Notification) {
        guard notification.object as? NSWindow === viewer.window else { return }
        if notification.name == NSWindow.willCloseNotification {
            setVisible(false)
        } else {
            updateVisibility()
        }
    }

    @objc private func windowFocusDidChange(_ notification: Notification) {
        guard notification.object as? NSWindow === viewer.window, pendingUpdate != nil else { return }
        // Finish the field-editor handoff before mutating the table.
        DispatchQueue.main.async { [weak self] in self?.applyPendingUpdate() }
    }

    func updateVisibility() {
        setVisible(visibilityOverride?(viewer) ?? viewer.isOnScreen)
    }

    private func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        refreshGeneration += 1
        scheduledRefresh?.cancel()
        scheduledRefresh = nil
        lastRefreshStart = nil
        reading = false
        dirty = true
        if visible { scheduleRefresh() }
        else { isUserScrolling = false }
    }

    private func scheduleRefresh() {
        guard isVisible, dirty, !reading, scheduledRefresh == nil else { return }
        let delay = lastRefreshStart.map { 1 - (now() - $0) } ?? 0
        if delay <= 0 {
            refresh()
        } else {
            let work = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.scheduledRefresh = nil
                self.scheduleRefresh()
            }
            scheduledRefresh = work
            schedule(delay, work)
        }
    }

    private func refresh() {
        reading = true
        dirty = false
        lastRefreshStart = now()
        let generation = refreshGeneration
        let readSnapshot = self.readSnapshot
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let snapshot = readSnapshot()
            let parsed: [DashboardLogEntry]
            if case let .data(text, _, _) = snapshot { parsed = DashboardLogEntry.parse(text) }
            else { parsed = [] }
            DispatchQueue.main.async {
                guard let self, generation == self.refreshGeneration else { return }
                self.reading = false
                self.stage(snapshot: snapshot, parsed: parsed)
                self.scheduleRefresh()
            }
        }
    }

    private var isSelectingDetailText: Bool {
        guard let text = viewer.window?.firstResponder as? DashboardLogDetailTextView else { return false }
        return text.isDescendant(of: table)
    }

    private func stage(snapshot: SwitchLog.ReadResult, parsed: [DashboardLogEntry]) {
        let previous = latestEntries ?? []
        let next = DashboardLogEntry.align(parsed, after: previous, nextID: &nextLogID)
        if case .data = snapshot {
            if latestEntries != nil, !followsTail || isSelectingDetailText {
                let previousIDs = Set(previous.map(\.id))
                unseenEntries.append(contentsOf: next.filter { !previousIDs.contains($0.id) })
            }
            latestEntries = next
        } else if case .empty = snapshot {
            latestEntries = []
        }
        pendingUpdate = (snapshot, next)
        applyPendingUpdate()
        updateNewLogsButton()
    }

    private func applyPendingUpdate() {
        guard isVisible, !isAnimatingDisclosure, !isUserScrolling, !isSelectingDetailText,
              let update = pendingUpdate else { return }
        pendingUpdate = nil
        let position = scrollPosition()
        let oldEntries = entries
        let oldVisible = visibleEntries
        let oldTimestamps = timestamps
        let oldNotices = notices
        let selected = selectedIDs()
        let overlap = DashboardLogEntry.overlap(from: oldEntries, to: update.entries)
        let retained = Set(oldEntries.suffix(overlap).map(\.id))
        let hasStableOverlap = overlap > 0 && oldEntries.suffix(overlap).map(\.id) == update.entries.prefix(overlap).map(\.id)
        entries = update.entries
        expandedIDs.formIntersection(entries.map(\.id))
        updateStatus(snapshot: update.result)
        updateDisplayedEntries()

        updatingRows = true
        if hasStableOverlap || oldEntries.isEmpty || entries.isEmpty {
            let replaceNotices = oldNotices != notices
            var removed = IndexSet(oldVisible.indices.filter { !retained.contains(oldVisible[$0].id) }
                .map { $0 + oldNotices.count })
            var inserted = IndexSet(visibleEntries.indices.filter { !retained.contains(visibleEntries[$0].id) }
                .map { $0 + notices.count })
            if replaceNotices {
                removed.insert(integersIn: 0..<oldNotices.count)
                inserted.insert(integersIn: 0..<notices.count)
            }
            if !removed.isEmpty || !inserted.isEmpty {
                table.relinquishDetailFocus(in: removed)
                table.beginUpdates()
                if !removed.isEmpty { table.removeRows(at: removed, withAnimation: []) }
                if !inserted.isEmpty { table.insertRows(at: inserted, withAnimation: []) }
                table.endUpdates()
            }
            if let first = visibleEntries.first, retained.contains(first.id),
               let oldIndex = oldVisible.firstIndex(where: { $0.id == first.id }),
               oldTimestamps[oldIndex] != timestamps.first {
                let row = notices.count
                table.noteHeightOfRows(withIndexesChanged: IndexSet(integer: row))
                if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? DashboardLogCellView {
                    configure(cell, row: row, animate: false)
                }
            }
        } else {
            table.reloadData()
        }
        let selection = selectionIndexes(for: selected)
        if table.selectedRowIndexes != selection { table.selectRowIndexes(selection, byExtendingSelection: false) }
        if followsTail {
            scrollToBottom()
        } else if let anchor = position.id, let row = row(forID: anchor) {
            scrollTo(y: table.rect(ofRow: row).minY + position.offset)
        } else if hasStableOverlap, !visibleEntries.isEmpty {
            scrollTo(y: table.rect(ofRow: notices.count).minY)
        } else {
            scrollToBottom()
        }
        updatingRows = false
        clearNewLogsIfFollowing()
    }

    private func updateStatus(snapshot: SwitchLog.ReadResult) {
        notices = []
        switch snapshot {
        case .data(_, let truncated, let warnings):
            if truncated {
                let text = tr(.keyDashboardLogsPagePreviewTruncated) + " " + tr(.keyDashboardLogsPageUseExport)
                notices.append(Notice(symbol: "info.circle", text: text))
            }
            if !warnings.isEmpty {
                let text = tr(.keyDashboardLogsPageReadWarning) + " · " + warnings.joined(separator: " | ")
                notices.append(Notice(symbol: "exclamationmark.triangle", text: text))
            }
            showStatus(tr(.keyDashboardLogsPageNoMatches))
        case .empty:
            showStatus(tr(.keyDashboardLogsPageNoLogsYet), symbol: "doc.text")
        case .failure(let message):
            showStatus(message, symbol: "exclamationmark.triangle")
        }
        levelPicker.isEnabled = !entries.isEmpty
        search.isEnabled = !entries.isEmpty
    }

    @objc private func beginLiveScroll() {
        isUserScrolling = true
    }

    @objc private func endLiveScroll() {
        updateTailFromUserScroll()
        isUserScrolling = false
        applyPendingUpdate()
    }

    @objc private func clipDidScroll() {
        if isUserScrolling { updateTailFromUserScroll() }
    }

    private func updateTailFromUserScroll() {
        guard !updatingRows, !isAnimatingDisclosure else { return }
        let clip = scroll.contentView.bounds
        followsTail = clip.maxY + 2 >= table.bounds.maxY
        clearNewLogsIfFollowing()
    }

    private func clearNewLogsIfFollowing() {
        if followsTail && !isSelectingDetailText {
            unseenEntries.removeAll()
            announcedNewLogs = false
        }
        updateNewLogsButton()
    }

    @objc private func jumpToNewLogs() {
        if isSelectingDetailText || viewer.window?.firstResponder === newLogsButton {
            viewer.window?.makeFirstResponder(table)
        }
        followsTail = true
        applyPendingUpdate()
        if !isAnimatingDisclosure { scrollToBottom() }
        clearNewLogsIfFollowing()
    }

    private func updateNewLogsButton() {
        let count = unseenEntries.lazy.filter(filter.matches).count
        let show = count > 0
        if show {
            newLogsButton.isHidden = false
            let number = count.formatted()
            newLogsButton.updateCount(count)
            if !announcedNewLogs {
                announcedNewLogs = true
                NSAccessibility.post(element: newLogsButton, notification: .announcementRequested, userInfo: [
                    .announcement: tr(.keyDashboardLogsPageNewLogsAnnouncement, arguments: [number]),
                    .priority: NSAccessibilityPriorityLevel.medium.rawValue
                ])
            }
        }
        guard show != showingNewLogs else { return }
        showingNewLogs = show
        newLogsButton.acceptsPointer = show
        if let point = viewer.window?.mouseLocationOutsideOfEventStream {
            table.enumerateAvailableRowViews { row, _ in
                (row as? DashboardLogRowView)?.updateHover(at: point)
            }
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.15
            newLogsButton.animator().alphaValue = show ? 1 : 0
        } completionHandler: { [weak self] in
            guard let self, !self.showingNewLogs else { return }
            self.newLogsButton.isHidden = true
        }
    }

    private func showStatus(_ message: String, symbol: String? = nil) {
        status.stringValue = message
        statusIcon.isHidden = symbol == nil
        statusIcon.image = symbol.flatMap { NSImage(systemSymbolName: $0, accessibilityDescription: nil) }
        statusIcon.contentTintColor = symbol == "exclamationmark.triangle" ? .systemOrange : .secondaryLabelColor
    }

    func controlTextDidChange(_ notification: Notification) {
        searchTask?.cancel()
        if search.stringValue.isEmpty {
            applyFilter()
        } else {
            let task = DispatchWorkItem { [weak self] in self?.applyFilter() }
            searchTask = task
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2, execute: task)
        }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        guard control === search, commandSelector == #selector(NSResponder.cancelOperation(_:)) else { return false }
        clearSearch()
        return true
    }

    func searchFieldDidEndSearching(_ sender: NSSearchField) {
        if sender.stringValue.isEmpty { applyFilter() }
    }

    private func clearSearch() {
        search.stringValue = ""
        if let editor = search.currentEditor() { editor.string = "" }
        applyFilter()
    }

    @objc private func applyFilter() {
        searchTask?.cancel()
        searchTask = nil
        let minimum: DashboardLogEntry.Level?
        switch levelPicker.indexOfSelectedItem {
        case 1: minimum = .info
        case 2: minimum = .warning
        case 3: minimum = .error
        default: minimum = nil
        }
        let next = DashboardLogFilter(minimumLevel: minimum, query: search.stringValue)
        guard next != filter else { return }
        let selected = selectedIDs()
        filter = next
        if !entries.isEmpty { showStatus(tr(.keyDashboardLogsPageNoMatches)) }
        updatingRows = true
        updateDisplayedEntries()
        table.reloadData()
        table.selectRowIndexes(selectionIndexes(for: selected), byExtendingSelection: false)
        if followsTail { scrollToBottom() }
        else if let row = table.selectedRowIndexes.first { table.scrollRowToVisible(row) }
        updatingRows = false
        clearNewLogsIfFollowing()
    }

    private func updateDisplayedEntries() {
        visibleEntries = entries.filter(filter.matches)
        var previous: Date?
        timestamps = visibleEntries.map { entry in
            guard let date = entry.date else {
                previous = nil
                return entry.rawTimestamp
            }
            let crossesDay = previous.map { !calendar.isDate($0, inSameDayAs: date) } ?? false
            previous = date
            return (crossesDay ? datedClock : clock).string(from: date)
        }
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        let total = formatter.string(from: NSNumber(value: entries.count)) ?? String(entries.count)
        let visible = formatter.string(from: NSNumber(value: visibleEntries.count)) ?? String(visibleEntries.count)
        count.isHidden = entries.isEmpty
        count.stringValue = filter.isActive
            ? tr(.keyDashboardLogsPageFilteredCount, arguments: [visible, total])
            : tr(.keyDashboardLogsPageCount, arguments: [total])
        statusStack.isHidden = !visibleEntries.isEmpty
    }

    private func selectionIndexes(for selected: Set<Int>) -> IndexSet {
        IndexSet(visibleEntries.indices.compactMap { index in
            selected.contains(visibleEntries[index].id) ? index + notices.count : nil
        })
    }

    private func selectedIDs() -> Set<Int> {
        Set(table.selectedRowIndexes.compactMap { entry(at: $0)?.id })
    }

    private func scrollPosition() -> ScrollPosition {
        let clip = scroll.contentView.bounds
        let visible = table.rows(in: clip)
        guard visible.location != NSNotFound else { return ScrollPosition(id: nil, offset: 0) }
        let selected = table.selectedRowIndexes.first { NSLocationInRange($0, visible) }
        let row = selected ?? max(notices.count, visible.location)
        let id = entry(at: row)?.id
        let offset = id == nil ? 0 : clip.minY - table.rect(ofRow: row).minY
        return ScrollPosition(id: id, offset: offset)
    }

    private func scrollTo(y: CGFloat) {
        let clip = scroll.contentView
        clip.scroll(to: NSPoint(x: 0, y: min(max(0, y), max(0, table.bounds.height - clip.bounds.height))))
        scroll.reflectScrolledClipView(clip)
    }

    private func scrollToBottom() {
        scrollTo(y: table.bounds.maxY)
    }

    private func entry(at row: Int) -> DashboardLogEntry? {
        let index = row - notices.count
        return visibleEntries.indices.contains(index) ? visibleEntries[index] : nil
    }

    private func row(forID id: Int) -> Int? {
        visibleEntries.firstIndex { $0.id == id }.map { $0 + notices.count }
    }

    func numberOfRows(in tableView: NSTableView) -> Int { notices.count + visibleEntries.count }

    func tableView(_ tableView: NSTableView, shouldSelectRow row: Int) -> Bool { entry(at: row) != nil }

    func tableViewSelectionDidChange(_ notification: Notification) {
        if !updatingRows, !table.selectedRowIndexes.isEmpty { followsTail = false }
    }

    func tableView(_ tableView: NSTableView, rowViewForRow row: Int) -> NSTableRowView? {
        guard let entry = entry(at: row) else { return nil }
        let view = DashboardLogRowView()
        view.level = entry.level
        return view
    }

    func tableView(_ tableView: NSTableView, viewFor tableColumn: NSTableColumn?, row: Int) -> NSView? {
        if row < notices.count {
            let notice = notices[row]
            return DashboardLogNoticeView(symbol: notice.symbol, text: notice.text)
        }
        let id = NSUserInterfaceItemIdentifier("entry")
        let view = table.makeView(withIdentifier: id, owner: nil) as? DashboardLogCellView ?? DashboardLogCellView()
        view.identifier = id
        configure(view, row: row, animate: false)
        return view
    }

    func tableView(_ tableView: NSTableView, heightOfRow row: Int) -> CGFloat {
        guard let entry = entry(at: row) else { return 22 }
        guard expandedIDs.contains(entry.id) else { return DashboardLogRowView.headerHeight }
        let layout = cellLayout(row: row)
        let details = detailLines(for: entry, showMessage: messageNeedsDetail(entry, layout: layout))
        return DashboardLogRowView.headerHeight + 2 * DashboardLogCellView.panelGap + DashboardLogCellView.detailHeight(details, width: layout.panelWidth)
    }

    private func cellLayout(row: Int) -> DashboardLogCellView.Layout {
        let index = row - notices.count
        let timestamp = timestamps[index]
        let showsDate = visibleEntries[index].date != nil && timestamp.count > 12
        let timeWidth = showsDate
            ? max(86, ceil((timestamp as NSString).size(withAttributes: [.font: DashboardLogCellView.timeFont]).width) + 4)
            : 86
        return .init(width: columnWidth > 0 ? columnWidth : table.bounds.width, timeWidth: timeWidth)
    }

    private func messageNeedsDetail(_ entry: DashboardLogEntry, layout: DashboardLogCellView.Layout) -> Bool {
        let message = DashboardLogEntry.displayText(entry.message)
        if message.contains(where: \.isNewline) { return true }
        return (message as NSString).size(withAttributes: [.font: DashboardLogCellView.messageFont]).width + 4 > layout.messageWidth
    }

    private func detailLines(for entry: DashboardLogEntry, showMessage: Bool) -> [DashboardLogDetailLine] {
        var lines: [DashboardLogDetailLine] = []
        if showMessage { lines.append(.init(kind: .message, value: DashboardLogEntry.displayText(entry.message))) }
        lines += entry.fields.map { .init(kind: .field, key: $0.key, value: DashboardLogEntry.displayText($0.value)) }
        if let session = entry.session, !session.isEmpty {
            let local = entry.date.map(datedClock.string(from:)) ?? entry.rawTimestamp
            let utc = entry.date.map(utcClock.string(from:)) ?? entry.rawTimestamp
            let sessionLabel = tr(.keyDashboardLogsPageSession)
            let tooltip = [
                "\(tr(.keyDashboardLogsPageLocalTime)) \(local)",
                "UTC \(entry.rawTimestamp)",
                "\(sessionLabel) \(session)"
            ].joined(separator: "\n")
            lines.append(.init(kind: .separator))
            lines.append(.init(kind: .metadata,
                value: "\(local) · UTC \(utc) · \(sessionLabel) \(session.prefix(8))", tooltip: tooltip))
        }
        return lines
    }

    private func configure(_ view: DashboardLogCellView, row: Int, animate: Bool, keepsClosingPanel: Bool = false) {
        guard let entry = entry(at: row) else { return }
        let layout = cellLayout(row: row)
        let showMessage = messageNeedsDetail(entry, layout: layout)
        let expanded = expandedIDs.contains(entry.id)
        view.configure(entry: entry, timestamp: timestamps[row - notices.count], layout: layout, filter: filter,
            expandable: showMessage || !entry.fields.isEmpty || expanded, expanded: expanded,
            details: expanded ? detailLines(for: entry, showMessage: showMessage) : [], animate: animate,
            keepsClosingPanel: keepsClosingPanel
        ) { [weak self] in
            guard let self, let current = self.row(forID: entry.id) else { return }
            self.changeExpansion(rows: IndexSet(integer: current), expand: nil)
        }
    }

    private func updateColumnWidth() {
        guard !isAnimatingDisclosure, let width = table.tableColumns.first?.width, width > 0, abs(width - columnWidth) > 0.5 else { return }
        columnWidth = width
        updatingRows = true
        defer { updatingRows = false }
        let expanded = IndexSet(expandedIDs.compactMap(row(forID:)))
        for row in expanded {
            if let entry = entry(at: row), entry.fields.isEmpty, !messageNeedsDetail(entry, layout: cellLayout(row: row)) {
                expandedIDs.remove(entry.id)
            }
        }
        if !expanded.isEmpty { table.noteHeightOfRows(withIndexesChanged: expanded) }
        table.enumerateAvailableRowViews { _, row in
            if let view = self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? DashboardLogCellView {
                self.configure(view, row: row, animate: false)
            }
        }
    }

    private func changeExpansion(rows: IndexSet, expand: Bool?) {
        var changed = IndexSet()
        for row in rows {
            guard let entry = entry(at: row) else { continue }
            let wasExpanded = expandedIDs.contains(entry.id)
            let shouldExpand = expand ?? (rows.count > 1 || !wasExpanded)
            guard shouldExpand != wasExpanded else { continue }
            if shouldExpand {
                guard !entry.fields.isEmpty || messageNeedsDetail(entry, layout: cellLayout(row: row)) else { continue }
            }
            changed.insert(row)
        }
        guard let anchor = changed.last else { return }
        let clip = scroll.contentView
        let visible = clip.bounds
        let anchorY = table.rect(ofRow: anchor).minY - visible.minY
        for row in changed {
            guard let entry = entry(at: row) else { continue }
            if expandedIDs.contains(entry.id) {
                expandedIDs.remove(entry.id)
            } else {
                expandedIDs.insert(entry.id)
            }
        }
        followsTail = false
        disclosureGeneration += 1
        let generation = disclosureGeneration
        isAnimatingDisclosure = true
        let duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : DashboardLogCellView.disclosureDuration
        let animate = duration > 0 && table.window != nil
        NSAnimationContext.runAnimationGroup { context in
            context.duration = animate ? duration : 0
            context.timingFunction = DashboardLogCellView.disclosureTiming
            // Install the expanded content before the row starts revealing it.
            for row in changed {
                if let view = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? DashboardLogCellView {
                    view.relinquishFocusIfNeeded(to: table)
                    configure(view, row: row, animate: animate, keepsClosingPanel: animate)
                }
            }
            table.noteHeightOfRows(withIndexesChanged: changed)
            let rect = table.rect(ofRow: anchor)
            var target = rect.minY - anchorY
            if let entry = entry(at: anchor), expandedIDs.contains(entry.id) {
                if rect.height >= visible.height || rect.minY < target {
                    target = rect.minY
                } else if rect.maxY > target + visible.height {
                    target = rect.maxY - visible.height
                }
            }
            let y = min(max(0, target), max(0, table.bounds.height - visible.height))
            animateClipOrigin(clip, NSPoint(x: 0, y: y))
        } completionHandler: { [weak self] in
            guard let self, generation == self.disclosureGeneration else { return }
            self.table.enumerateAvailableRowViews { _, row in
                if let entry = self.entry(at: row), !self.expandedIDs.contains(entry.id),
                   let cell = self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? DashboardLogCellView {
                    cell.removePanel()
                }
            }
            self.scroll.reflectScrolledClipView(clip)
            self.isAnimatingDisclosure = false
            self.updateColumnWidth()
            self.applyPendingUpdate()
            if self.followsTail && !self.isUserScrolling { self.scrollToBottom() }
        }
    }

    private func contextMenu(row: Int) -> NSMenu? {
        guard entry(at: row) != nil else { return nil }
        if !table.selectedRowIndexes.contains(row) {
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        table.window?.makeFirstResponder(table)
        let selectionCount = table.selectedRowIndexes.count
        let title = selectionCount == 1 ? tr(.keyDashboardLogsPageCopyLine)
            : tr(.keyDashboardLogsPageCopyLines, arguments: [String(selectionCount)])
        let menu = NSMenu()
        menu.autoenablesItems = false
        menu.addItem(menuItem(title, action: #selector(copySelection), keyEquivalent: "c"))
        menu.addItem(menuItem(tr(.keyDashboardLogsPageCopyMessage), action: #selector(copyMessage), enabled: selectionCount == 1))
        menu.addItem(.separator())
        menu.addItem(menuItem(tr(.keyDashboardLogsPageFilterCategory), action: #selector(filterToCategory), enabled: selectionCount == 1))
        return menu
    }

    private func menuItem(_ title: String, action: Selector, keyEquivalent: String = "", enabled: Bool = true) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: keyEquivalent)
        item.target = self
        item.isEnabled = enabled
        return item
    }

    @objc private func copySelection() {
        let lines = table.selectedRowIndexes.compactMap { entry(at: $0)?.rawLine }
        if !lines.isEmpty { copy(lines.joined(separator: "\n")) }
    }

    @objc private func copyMessage() {
        guard let entry = entry(at: table.selectedRow) else { return }
        copy(DashboardLogEntry.displayText(entry.message))
    }

    @objc private func filterToCategory() {
        guard let entry = entry(at: table.selectedRow) else { return }
        search.stringValue = "category:" + entry.category
        applyFilter()
    }

    private func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    private static func timestampFormatter(_ format: String, timeZone: TimeZone = .autoupdatingCurrent) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter
    }

    func reveal() {
        NSWorkspace.shared.open(SwitchLog.directoryURL)
    }

    func export() {
        guard !exportInProgress else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "BalanceBar-Diagnostics.log"
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            self.exportInProgress = true
            DispatchQueue.global(qos: .utility).async { [weak self] in
                do {
                    try SwitchLog.exportAll(to: url)
                    DispatchQueue.main.async { self?.exportInProgress = false }
                } catch {
                    DispatchQueue.main.async {
                        self?.exportInProgress = false
                        let alert = NSAlert()
                        alert.messageText = tr(.keyDashboardLogsPageExportFailed)
                        alert.informativeText = error.localizedDescription
                        alert.runModal()
                    }
                }
            }
        }
    }

}

private final class DashboardLogViewer: NSView {
    var visibilityDidChange: (() -> Void)?
    #if DEBUG
    var windowDidChange: (() -> Void)?
    #endif

    var isOnScreen: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
            && !isHiddenOrHasHiddenAncestor
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        #if DEBUG
        windowDidChange?()
        #endif
        visibilityDidChange?()
    }

    override func viewDidHide() {
        super.viewDidHide()
        visibilityDidChange?()
    }

    override func viewDidUnhide() {
        super.viewDidUnhide()
        visibilityDidChange?()
    }
}

private final class DashboardLogScrollView: NSScrollView {
    var onScrollWheel: (() -> Void)?

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        // Discrete mouse-wheel events may not start a live-scroll session.
        if event.phase == [] && event.momentumPhase == [] { onScrollWheel?() }
    }
}

final class DashboardLogTableView: NSTableView {
    var onToggle: ((Int) -> Void)?
    var onKeyExpansion: ((Bool?) -> Void)?
    var onCopy: (() -> Void)?
    var onRowInteraction: (() -> Void)?
    var menuForRow: ((Int) -> NSMenu?)?
    var onWidthChange: (() -> Void)?
    private var widthUpdateScheduled = false

    override func layout() {
        super.layout()
        guard !widthUpdateScheduled else { return }
        widthUpdateScheduled = true
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.widthUpdateScheduled = false
            self.onWidthChange?()
        }
    }

    override func mouseDown(with event: NSEvent) {
        handleMouseDown(with: event) { super.mouseDown(with: $0) }
    }

    func handleMouseDown(with event: NSEvent, selectUsingAppKit: (NSEvent) -> Void) {
        let point = convert(event.locationInWindow, from: nil)
        let row = row(at: point)
        guard row >= 0,
              let cell = view(atColumn: 0, row: row, makeIfNecessary: false) as? DashboardLogCellView else {
            selectUsingAppKit(event)
            return
        }

        let locationInCell = cell.convert(event.locationInWindow, from: nil)
        if point.y - rect(ofRow: row).minY >= DashboardLogRowView.headerHeight {
            if let field = cell.hitTest(cell.superview?.convert(event.locationInWindow, from: nil) ?? point) as? DashboardLogDetailTextView {
                window?.makeFirstResponder(field)
                field.mouseDown(with: event)
            } else {
                window?.makeFirstResponder(self)
                onRowInteraction?()
                selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            }
            return
        }
        if window?.firstResponder !== self { window?.makeFirstResponder(self) }
        onRowInteraction?()
        if cell.containsDisclosure(at: locationInCell) {
            onToggle?(row)
            return
        }
        selectUsingAppKit(event)
        if event.clickCount == 2 {
            onToggle?(row)
        }
    }

    override func reloadData() {
        relinquishDetailFocus()
        super.reloadData()
    }

    func relinquishDetailFocus(in rows: IndexSet? = nil) {
        guard let field = window?.firstResponder as? DashboardLogDetailTextView,
              field.isDescendant(of: self) else { return }
        if let rows {
            let row = row(for: field)
            guard row >= 0, rows.contains(row) else { return }
        }
        window?.makeFirstResponder(self)
    }

    override func validateProposedFirstResponder(_ responder: NSResponder, for event: NSEvent?) -> Bool {
        if let field = responder as? DashboardLogDetailTextView, field.isSelectable, !field.isEditable, field.isDescendant(of: self) {
            return true
        }
        return super.validateProposedFirstResponder(responder, for: event)
    }

    override func keyDown(with event: NSEvent) {
        guard event.modifierFlags.intersection([.shift, .control, .option, .command]).isEmpty else {
            super.keyDown(with: event)
            return
        }
        switch event.charactersIgnoringModifiers {
        case String(UnicodeScalar(NSRightArrowFunctionKey)!): onKeyExpansion?(true)
        case String(UnicodeScalar(NSLeftArrowFunctionKey)!): onKeyExpansion?(false)
        case " ": onKeyExpansion?(nil)
        default: super.keyDown(with: event)
        }
    }

    @objc func copy(_ sender: Any?) { onCopy?() }

    override func selectAll(_ sender: Any?) {
        let selectable = (0..<numberOfRows).filter { delegate?.tableView?(self, shouldSelectRow: $0) == true }
        selectRowIndexes(IndexSet(selectable), byExtendingSelection: false)
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        menuForRow?(row(at: convert(event.locationInWindow, from: nil)))
    }
}

final class DashboardLogNewEntriesButton: NSControl {
    private static let titleFont = NSFont.systemFont(ofSize: 11, weight: .semibold)
    private static let icon = NSImage(systemSymbolName: "arrow.down", accessibilityDescription: nil)?
        .withSymbolConfiguration(.init(pointSize: 10, weight: .semibold))
    private static let height: CGFloat = 24
    private static let padding: CGFloat = 12
    private static let spacing: CGFloat = 5
    private static let pressDuration: TimeInterval = 0.08

    private enum Appearance {
        case resting, hovering, pressed

        var darkening: CGFloat {
            switch self {
            case .resting: return 0
            case .hovering: return 0.08
            case .pressed: return 0.18
            }
        }

        var shadow: (opacity: Float, radius: CGFloat, offset: CGSize) {
            switch self {
            case .resting: return (0.22, 6, CGSize(width: 0, height: -2))
            case .hovering: return (0.26, 8, CGSize(width: 0, height: -3))
            case .pressed: return (0.14, 3, CGSize(width: 0, height: -1))
            }
        }
    }

    private(set) var title = ""
    let pillLayer = CALayer()
    private let fillLayer = CAShapeLayer()
    private let contentLayer = CALayer()
    private let reduceMotion: () -> Bool
    private let setCursor: (NSCursor) -> Void
    private var hover = false
    private var pressed = false
    private var trackingArea: NSTrackingArea?
    private var keyRelease: DispatchWorkItem?

    var acceptsPointer = true {
        didSet {
            guard oldValue != acceptsPointer else { return }
            window?.invalidateCursorRects(for: self)
            if acceptsPointer {
                hover = window.map { bounds.contains(convert($0.mouseLocationOutsideOfEventStream, from: nil)) } ?? false
                updatePill()
            } else if pressed {
                keyRelease?.cancel()
                keyRelease = nil
                hover = false
                endPress(activate: false)
            }
        }
    }

    override convenience init(frame frameRect: NSRect) {
        self.init(frame: frameRect, reduceMotion: { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion })
    }

    init(frame: NSRect = .zero, reduceMotion: @escaping () -> Bool,
         setCursor: @escaping (NSCursor) -> Void = { $0.set() }) {
        self.reduceMotion = reduceMotion
        self.setCursor = setCursor
        super.init(frame: frame)
        wantsLayer = true
        clipsToBounds = false
        layer?.masksToBounds = false
        pillLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        pillLayer.shadowColor = NSColor.black.cgColor
        pillLayer.addSublayer(fillLayer)
        pillLayer.addSublayer(contentLayer)
        layer?.addSublayer(pillLayer)
        focusRingType = .exterior
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        updatePill()
        NotificationCenter.default.addObserver(self, selector: #selector(updateColors),
            name: NSColor.systemColorsDidChangeNotification, object: nil)
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(reduceMotionDidChange),
            name: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        keyRelease?.cancel()
        NotificationCenter.default.removeObserver(self)
        NSWorkspace.shared.notificationCenter.removeObserver(self)
    }

    func updateCount(_ count: Int) {
        let number = count.formatted()
        let newTitle = tr(.keyDashboardLogsPageNewLogs, arguments: [count > 99 ? 99.formatted() + "+" : number])
        setAccessibilityLabel(tr(.keyDashboardLogsPageNewLogs, arguments: [number]))
        if title != newTitle {
            title = newTitle
            invalidateIntrinsicContentSize()
            updateContent()
        }
    }

    override var intrinsicContentSize: NSSize {
        let textWidth = (title as NSString).size(withAttributes: [.font: Self.titleFont]).width
        return NSSize(width: ceil(textWidth + (Self.icon?.size.width ?? 0) + Self.spacing + 2 * Self.padding),
                      height: Self.height)
    }

    private var shape: CGPath {
        CGPath(roundedRect: bounds, cornerWidth: Self.height / 2, cornerHeight: Self.height / 2, transform: nil)
    }

    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillLayer.bounds = bounds
        pillLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        pillLayer.shadowPath = shape
        fillLayer.frame = bounds
        fillLayer.path = shape
        contentLayer.frame = bounds
        CATransaction.commit()
        updateContent()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        updateContent()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        updateContent()
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    @objc private func updateColors() {
        updatePill()
        updateContent()
    }

    @objc private func reduceMotionDidChange() {
        if reduceMotion() { updatePill() }
    }

    private func updateContent() {
        guard bounds.width > 0, bounds.height > 0 else { return }
        let scale = window?.backingScaleFactor ?? 2
        guard let bitmap = CGContext(data: nil, width: Int(ceil(bounds.width * scale)),
                                     height: Int(ceil(bounds.height * scale)), bitsPerComponent: 8, bytesPerRow: 0,
                                     space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        bitmap.scaleBy(x: scale, y: scale)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: bitmap, flipped: false)
            let foreground = NSColor.alternateSelectedControlTextColor
            var x = Self.padding
            if let icon = Self.icon {
                let rect = NSRect(x: x, y: bounds.midY - icon.size.height / 2,
                                  width: icon.size.width, height: icon.size.height)
                icon.draw(in: rect)
                foreground.setFill()
                rect.fill(using: .sourceIn)
                x = rect.maxX + Self.spacing
            }
            let attributes: [NSAttributedString.Key: Any] = [.font: Self.titleFont, .foregroundColor: foreground]
            let text = title as NSString
            let textHeight = text.size(withAttributes: attributes).height
            text.draw(at: NSPoint(x: x, y: (bounds.height - textHeight) / 2), withAttributes: attributes)
            NSGraphicsContext.restoreGraphicsState()
        }

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        pillLayer.contentsScale = scale
        contentLayer.contentsScale = scale
        contentLayer.contents = bitmap.makeImage()
        CATransaction.commit()
    }

    private func updatePill(duration: TimeInterval = 0, spring: Bool = false) {
        let appearance: Appearance = pressed ? .pressed : (hover ? .hovering : .resting)
        let shouldReduceMotion = reduceMotion()
        let duration = shouldReduceMotion ? 0 : duration
        let scale: CGFloat = pressed && !shouldReduceMotion ? 0.95 : 1
        let shadow = appearance.shadow
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        setLayerValue(scale, for: "transform.scale", on: pillLayer, duration: duration, spring: spring)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = NSColor.controlAccentColor.withAlphaComponent(1)
            let fill = accent.blended(withFraction: appearance.darkening, of: .black) ?? accent
            setLayerValue(fill.cgColor, for: "fillColor", on: fillLayer, duration: duration)
        }
        setLayerValue(shadow.opacity, for: "shadowOpacity", on: pillLayer, duration: duration)
        setLayerValue(shadow.radius, for: "shadowRadius", on: pillLayer, duration: duration)
        setLayerValue(NSValue(size: shadow.offset), for: "shadowOffset", on: pillLayer, duration: duration)
        CATransaction.commit()
    }

    private func setLayerValue(_ value: Any, for key: String, on layer: CALayer,
                               duration: TimeInterval, spring: Bool = false) {
        let from = layer.presentation()?.value(forKeyPath: key) ?? layer.value(forKeyPath: key)
        layer.setValue(value, forKeyPath: key)
        guard duration > 0, let from else {
            layer.removeAnimation(forKey: key)
            return
        }
        let animation: CABasicAnimation
        if spring {
            let bounce = CASpringAnimation(keyPath: key)
            bounce.mass = 1
            bounce.stiffness = 420
            bounce.damping = 20
            bounce.initialVelocity = 0
            bounce.duration = 0.3
            animation = bounce
        } else {
            animation = CABasicAnimation(keyPath: key)
            animation.duration = duration
            animation.timingFunction = CAMediaTimingFunction(name: .easeOut)
        }
        animation.fromValue = from
        animation.toValue = value
        layer.add(animation, forKey: key)
    }

    override func hitTest(_ point: NSPoint) -> NSView? {
        acceptsPointer ? super.hitTest(point) : nil
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        if acceptsPointer { addCursorRect(bounds, cursor: .pointingHand) }
    }

    override func cursorUpdate(with event: NSEvent) {
        if acceptsPointer { setCursor(.pointingHand) }
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .cursorUpdate, .inVisibleRect, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        trackingArea = area
    }

    func setHover(_ hovering: Bool) {
        guard hover != hovering else { return }
        hover = hovering
        if !pressed { updatePill(duration: 0.12) }
    }

    override func mouseEntered(with event: NSEvent) {
        if acceptsPointer { setHover(true) }
    }

    override func mouseExited(with event: NSEvent) { setHover(false) }

    override var acceptsFirstResponder: Bool { isEnabled && acceptsPointer }
    override var focusRingMaskBounds: NSRect { bounds }
    override func drawFocusRingMask() { NSBezierPath(cgPath: shape).fill() }

    func beginPress() {
        guard !pressed, isEnabled, acceptsPointer else { return }
        pressed = true
        updatePill(duration: Self.pressDuration)
    }

    func endPress(activate: Bool) {
        guard pressed else { return }
        pressed = false
        updatePill(duration: activate ? 0.15 : 0.12, spring: activate)
        if activate { _ = accessibilityPerformPress() }
    }

    override func mouseDown(with event: NSEvent) {
        guard isEnabled, acceptsPointer, let window else { return }
        if keyRelease != nil {
            keyRelease?.cancel()
            keyRelease = nil
            endPress(activate: false)
        }
        hover = true
        beginPress()
        while let next = window.nextEvent(matching: [.leftMouseDragged, .leftMouseUp]) {
            let inside = acceptsPointer && bounds.contains(convert(next.locationInWindow, from: nil))
            hover = inside
            if next.type == .leftMouseUp {
                endPress(activate: inside)
                return
            }
            if inside {
                beginPress()
            } else {
                endPress(activate: false)
            }
        }
        endPress(activate: false)
    }

    override func keyDown(with event: NSEvent) {
        switch event.charactersIgnoringModifiers {
        case " ", "\r", "\u{3}":
            guard !event.isARepeat, keyRelease == nil, !pressed, isEnabled, acceptsPointer else { return }
            beginPress()
            if reduceMotion() {
                endPress(activate: true)
            } else {
                let release = DispatchWorkItem { [weak self] in
                    self?.keyRelease = nil
                    self?.endPress(activate: true)
                }
                keyRelease = release
                DispatchQueue.main.asyncAfter(deadline: .now() + Self.pressDuration, execute: release)
            }
        default:
            super.keyDown(with: event)
        }
    }

    override func accessibilityPerformPress() -> Bool {
        guard isEnabled, acceptsPointer, let action else { return false }
        return sendAction(action, to: target)
    }
}

private final class DashboardLogSearchField: NSSearchField {
    var onClear: (() -> Void)?

    override func cancelOperation(_ sender: Any?) { onClear?() }
}

private final class DashboardLogNoticeView: NSView {
    private let image: NSImageView
    private let label: NSTextField
    private let separator = NSBox()

    init(symbol: String, text: String) {
        image = NSImageView(image: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) ?? NSImage())
        label = NSTextField(labelWithString: text)
        super.init(frame: .zero)
        image.contentTintColor = symbol == "info.circle" ? .secondaryLabelColor : .systemOrange
        label.font = .systemFont(ofSize: 11)
        label.textColor = .secondaryLabelColor
        label.lineBreakMode = .byTruncatingTail
        label.toolTip = text
        separator.boxType = .separator
        addSubview(image)
        addSubview(label)
        addSubview(separator)
    }

    required init?(coder: NSCoder) { nil }

    override func layout() {
        super.layout()
        image.frame = NSRect(x: 10, y: 4, width: 14, height: 14)
        label.frame = NSRect(x: 30, y: 4, width: max(0, bounds.width - 40), height: 14)
        separator.frame = NSRect(x: 4, y: 0, width: max(0, bounds.width - 8), height: 1)
    }
}
