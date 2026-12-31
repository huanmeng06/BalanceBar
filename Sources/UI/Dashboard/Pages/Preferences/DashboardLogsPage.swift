import AppKit

final class DashboardLogsPage: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    private let viewer = DashboardLogViewer()
    private let table = DashboardLogTableView()
    private let scroll = DashboardLogScrollView()
    private let listPane = NSView()
    private lazy var listHeight = listPane.heightAnchor.constraint(equalToConstant: 96)
    private let detailDivider = NSBox()
    private lazy var detailDividerHeight = detailDivider.heightAnchor.constraint(equalToConstant: 0)
    private lazy var statusCenter = statusStack.centerYAnchor.constraint(equalTo: scroll.centerYAnchor)
    private let detailPane = NSView()
    private let detailScroll = DashboardLogDetailScrollView()
    private var measuredViewportHeight: CGFloat?
    private let detailPlaceholder = NSTextField(labelWithString: "")
    private var detailKey: DetailSelection?
    private var detailLanguage: AppLanguage?
    private var detailDocument: DashboardLogDetailDocument?
    private lazy var detailHeight = detailPane.heightAnchor.constraint(equalToConstant: 0)

    private enum DetailSelection: Equatable {
        case hidden
        case none
        case multiple(Int)
        case entry(Int, DashboardLogFilter)
    }
    private let levelPicker = HoverBezelPopUpButton(frame: .zero, pullsDown: false)
    private let search = DashboardLogSearchField()
    private let count = DashboardLogCountLabel(labelWithString: "")
    private let infoBadge = DashboardLogInfoBadge()
    private lazy var countTrailing = count.trailingAnchor.constraint(equalTo: infoBadge.trailingAnchor)
    private let exportOverride: (() -> Void)?
    private let newLogsButton = DashboardLogNewEntriesButton()
    private let statusIcon = NSImageView()
    private let status = NSTextField(wrappingLabelWithString: "")
    private let statusStack = NSStackView()
    private let clearFiltersButton = DashboardLogClearFiltersButton()
    private var filter = DashboardLogFilter()
    private var searchTask: DispatchWorkItem?
    private var refreshGeneration = 0
    private var exportInProgress = false
    private var entries: [DashboardLogEntry] = []
    private var visibleEntries: [DashboardLogEntry] = []
    private struct Timestamp: Equatable {
        let date: String?
        let time: String
    }
    private var timestamps: [Timestamp] = []
    private struct Notice: Equatable {
        let symbol: String
        let text: String
    }

    private var notices: [Notice] = []
    private var columnWidth: CGFloat = 0
    private let searchesRetainedLogs: Bool
    private var history: SwitchLog.HistoryResult?
    private var appliedHistory: SwitchLog.HistoryResult?
    private var scanCancellation: DispatchWorkItem?
    private var searching = false
    private var changesScope = false
    private var tailLimited = false
    private let readSnapshot: () -> SwitchLog.ReadResult
    private let now: () -> TimeInterval
    private let schedule: (TimeInterval, DispatchWorkItem) -> Void
    private let visibilityOverride: ((NSView) -> Bool)?
    private var isVisible = false
    private var reading = false
    private var dirty = true
    private var lastRefreshStart: TimeInterval?
    private var scheduledRefresh: DispatchWorkItem?
    private var pendingUpdate: (result: SwitchLog.ReadResult, entries: [DashboardLogEntry])?
    private var latestEntries: [DashboardLogEntry]?
    private var nextLogID = 0
    private var unseenIDs: Set<Int> = []
    private(set) var followsTail = true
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

    private var calendar = Calendar(identifier: .gregorian)
    private let dateClock = timestampFormatter("MM-dd")
    private var displayTimeZone: TimeZone?
    private let clock = timestampFormatter("HH:mm:ss.SSS")
    private let datedClock = timestampFormatter("MM-dd HH:mm:ss.SSS")
    private let utcClock = timestampFormatter("HH:mm:ss.SSS'Z'", timeZone: TimeZone(secondsFromGMT: 0)!)

    init(
        now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime },
        schedule: @escaping (TimeInterval, DispatchWorkItem) -> Void = { delay, work in
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        },
        visibility: ((NSView) -> Bool)? = nil,
        exportOverride: (() -> Void)? = nil,
        readSnapshot: (() -> SwitchLog.ReadResult)? = nil
    ) {
        self.readSnapshot = readSnapshot ?? { SwitchLog.readRecentEntries() }
        self.searchesRetainedLogs = readSnapshot == nil
        self.exportOverride = exportOverride
        self.now = now
        self.schedule = schedule
        visibilityOverride = visibility
        super.init()
        configureViewer()
        updateTimeZone(.autoupdatingCurrent)
        observeLiveUpdates()
    }

    deinit {
        scheduledRefresh?.cancel()
        scanCancellation?.cancel()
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
        clearFiltersButton.title = tr(.keyDashboardLogsPageClearFilters)
        clearFiltersButton.setAccessibilityLabel(clearFiltersButton.title)
        updateDetail()
        updateVisibility()
        return viewer
    }

    private func configureViewer() {
        let box = DashboardLogBorderBox()
        box.boxType = .custom
        box.cornerRadius = 8
        box.borderWidth = 0
        box.fillColor = .textBackgroundColor
        box.contentViewMargins = .zero
        let background = NSView()
        box.contentView = background

        let bar = NSView()
        for control in [levelPicker, search, count, infoBadge] as [NSView] {
            bar.addSubview(control)
            control.translatesAutoresizingMaskIntoConstraints = false
        }
        let smallFont = NSFont.systemFont(ofSize: NSFont.systemFontSize(for: .small))
        levelPicker.controlSize = .small
        levelPicker.font = smallFont
        levelPicker.alignment = .left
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
        infoBadge.isHidden = true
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
            countTrailing,
            infoBadge.trailingAnchor.constraint(equalTo: bar.trailingAnchor, constant: -12),
            infoBadge.centerYAnchor.constraint(equalTo: count.centerYAnchor),
            infoBadge.widthAnchor.constraint(equalToConstant: 16),
            infoBadge.heightAnchor.constraint(equalToConstant: 16),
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
        table.style = .plain
        table.selectionHighlightStyle = .regular
        table.columnAutoresizingStyle = .lastColumnOnlyAutoresizingStyle
        table.autoresizingMask = [.width]
        table.usesAutomaticRowHeights = false
        table.rowHeight = DashboardLogRowView.headerHeight
        table.intercellSpacing = .zero
        table.allowsMultipleSelection = true
        table.allowsEmptySelection = true
        table.usesAlternatingRowBackgroundColors = false
        table.backgroundColor = .clear
        table.dataSource = self
        table.delegate = self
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
        statusStack.addArrangedSubview(clearFiltersButton)
        statusStack.isHidden = true
        status.maximumNumberOfLines = 2
        status.lineBreakMode = .byTruncatingTail
        clearFiltersButton.target = self
        clearFiltersButton.action = #selector(clearFilters)
        clearFiltersButton.isHidden = true

        newLogsButton.target = self
        newLogsButton.action = #selector(jumpToNewLogs)
        newLogsButton.isHidden = true
        newLogsButton.acceptsPointer = false
        newLogsButton.alphaValue = 0

        detailDivider.boxType = .separator
        detailPlaceholder.textColor = .secondaryLabelColor
        detailPlaceholder.font = .systemFont(ofSize: 12)
        detailPlaceholder.alignment = .center
        detailScroll.hasVerticalScroller = true
        detailScroll.autohidesScrollers = true
        detailScroll.drawsBackground = false
        detailScroll.borderType = .noBorder
        detailScroll.verticalScrollElasticity = .none
        detailScroll.automaticallyAdjustsContentInsets = false
        detailPane.addSubview(detailScroll)
        detailScroll.translatesAutoresizingMaskIntoConstraints = false
        detailPane.addSubview(detailPlaceholder)
        detailPlaceholder.translatesAutoresizingMaskIntoConstraints = false
        detailScroll.layoutDetails = { [weak self] in self?.layoutDetails() }
        viewer.viewportDidChange = { [weak self] in self?.measureViewport() }

        for view in [scroll, statusStack, newLogsButton] {
            listPane.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            detailHeight,
            detailScroll.topAnchor.constraint(equalTo: detailPane.topAnchor),
            detailScroll.leadingAnchor.constraint(equalTo: detailPane.leadingAnchor),
            detailScroll.trailingAnchor.constraint(equalTo: detailPane.trailingAnchor),
            detailScroll.bottomAnchor.constraint(equalTo: detailPane.bottomAnchor),
            detailPlaceholder.centerYAnchor.constraint(equalTo: detailPane.centerYAnchor),
            detailPlaceholder.leadingAnchor.constraint(equalTo: detailPane.leadingAnchor, constant: 12),
            detailPlaceholder.trailingAnchor.constraint(equalTo: detailPane.trailingAnchor, constant: -12)
        ])

        viewer.addSubview(box)
        box.translatesAutoresizingMaskIntoConstraints = false
        for view in [bar, divider, listPane, detailDivider, detailPane] {
            background.addSubview(view)
            view.translatesAutoresizingMaskIntoConstraints = false
        }
        NSLayoutConstraint.activate([
            box.topAnchor.constraint(equalTo: viewer.topAnchor, constant: 12),
            box.leadingAnchor.constraint(equalTo: viewer.leadingAnchor, constant: 16),
            box.trailingAnchor.constraint(equalTo: viewer.trailingAnchor, constant: -16),
            box.bottomAnchor.constraint(equalTo: viewer.bottomAnchor, constant: -12),
            bar.topAnchor.constraint(equalTo: background.topAnchor),
            bar.leadingAnchor.constraint(equalTo: background.leadingAnchor, constant: 1),
            bar.trailingAnchor.constraint(equalTo: background.trailingAnchor, constant: -1),
            bar.heightAnchor.constraint(equalToConstant: 36),
            divider.topAnchor.constraint(equalTo: bar.bottomAnchor),
            divider.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            divider.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            divider.heightAnchor.constraint(equalToConstant: 1),
            listPane.topAnchor.constraint(equalTo: divider.bottomAnchor),
            listPane.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            listPane.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            listHeight,
            detailDivider.topAnchor.constraint(equalTo: listPane.bottomAnchor),
            detailDivider.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            detailDivider.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            detailDividerHeight,
            detailPane.topAnchor.constraint(equalTo: detailDivider.bottomAnchor),
            detailPane.bottomAnchor.constraint(equalTo: background.bottomAnchor),
            detailPane.leadingAnchor.constraint(equalTo: bar.leadingAnchor),
            detailPane.trailingAnchor.constraint(equalTo: bar.trailingAnchor),
            scroll.topAnchor.constraint(equalTo: listPane.topAnchor),
            scroll.leadingAnchor.constraint(equalTo: listPane.leadingAnchor),
            scroll.trailingAnchor.constraint(equalTo: listPane.trailingAnchor),
            scroll.bottomAnchor.constraint(equalTo: listPane.bottomAnchor),
            newLogsButton.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            newLogsButton.bottomAnchor.constraint(equalTo: scroll.bottomAnchor, constant: -10),
            statusStack.centerXAnchor.constraint(equalTo: scroll.centerXAnchor),
            statusCenter,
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

    func updateVisibility() {
        setVisible(visibilityOverride?(viewer) ?? viewer.isOnScreen)
    }

    private func setVisible(_ visible: Bool) {
        guard visible != isVisible else { return }
        isVisible = visible
        invalidateRead()
        if visible { scheduleRefresh() }
        else { isUserScrolling = false }
    }

    private func invalidateRead() {
        refreshGeneration += 1
        scanCancellation?.cancel()
        pendingUpdate = nil
        searching = false
        scheduledRefresh?.cancel()
        scheduledRefresh = nil
        lastRefreshStart = nil
        reading = false
        dirty = true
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
        let filter = self.filter
        let usesHistory = searchesRetainedLogs && filter.isActive
        let previous = history
        let cancellation = DispatchWorkItem {}
        scanCancellation = cancellation
        if usesHistory && previous == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
                guard let self, self.refreshGeneration == generation, self.reading else { return }
                self.searching = true
                self.updateCountAndHint()
            }
        }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let result = usesHistory ? SwitchLog.searchHistory(filter: filter, continuing: previous,
                                                               cancel: { cancellation.isCancelled }) : nil
            guard !cancellation.isCancelled else { return }
            let snapshot: SwitchLog.ReadResult
            if let result {
                snapshot = .data(result.lines.joined(separator: "\n"), truncated: result.limited, warnings: [])
            } else {
                snapshot = readSnapshot()
            }
            let parsed: [DashboardLogEntry]
            if case let .data(text, _, _) = snapshot { parsed = DashboardLogEntry.parse(text) }
            else { parsed = [] }
            DispatchQueue.main.async {
                guard let self, generation == self.refreshGeneration else { return }
                self.reading = false
                self.searching = false
                self.history = result
                self.stage(snapshot: snapshot, parsed: parsed)
                self.scheduleRefresh()
            }
        }
    }

    private func stage(snapshot: SwitchLog.ReadResult, parsed: [DashboardLogEntry]) {
        let previous = latestEntries ?? []
        let next = DashboardLogEntry.align(parsed, after: previous, nextID: &nextLogID)
        if case .data = snapshot {
            let nextIDs = Set(next.map(\.id))
            unseenIDs.formIntersection(nextIDs)
            if latestEntries != nil, !followsTail, !changesScope {
                unseenIDs.formUnion(nextIDs.subtracting(previous.map(\.id)))
            }
            latestEntries = next
        } else if case .empty = snapshot {
            latestEntries = []
            unseenIDs.removeAll()
        }
        pendingUpdate = (snapshot, next)
        applyPendingUpdate()
        updateNewLogsButton()
    }

    private func applyPendingUpdate() {
        guard isVisible, !isUserScrolling,
              let update = pendingUpdate else { return }
        pendingUpdate = nil
        let position = scrollPosition()
        let oldEntries = entries
        let oldVisible = visibleEntries
        let oldTimestamps = timestamps
        let oldNotices = notices
        let selected = selectedIDs()
        let selectedLines = changesScope ? oldVisible.filter { selected.contains($0.id) }.map(\.rawLine) : []
        let replaceScope = changesScope
        changesScope = false
        appliedHistory = history
        let overlap = DashboardLogEntry.overlap(from: oldEntries, to: update.entries)
        let retained = Set(oldEntries.suffix(overlap).map(\.id))
        let hasStableOverlap = overlap > 0 && oldEntries.suffix(overlap).map(\.id) == update.entries.prefix(overlap).map(\.id)
        entries = update.entries
        updatingRows = true
        updateStatus(snapshot: update.result)
        let listResized = updateDisplayedEntries()
        if !replaceScope && (hasStableOverlap || oldEntries.isEmpty || entries.isEmpty) {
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
                table.beginUpdates()
                if !removed.isEmpty { table.removeRows(at: removed, withAnimation: []) }
                if !inserted.isEmpty { table.insertRows(at: inserted, withAnimation: []) }
                table.endUpdates()
            }
            if let first = visibleEntries.first, retained.contains(first.id),
               let oldIndex = oldVisible.firstIndex(where: { $0.id == first.id }),
               oldTimestamps[oldIndex] != timestamps.first {
                let row = notices.count
                if let cell = table.view(atColumn: 0, row: row, makeIfNecessary: false) as? DashboardLogCellView {
                    configure(cell, row: row)
                }
            }
        } else {
            table.reloadData()
        }
        var restored = replaceScope ? Set<Int>() : selected
        if replaceScope {
            var missing = selectedLines
            for entry in visibleEntries.reversed() {
                if let index = missing.lastIndex(of: entry.rawLine) {
                    restored.insert(entry.id)
                    missing.remove(at: index)
                }
            }
        }
        let selection = selectionIndexes(for: restored)
        if table.selectedRowIndexes != selection { table.selectRowIndexes(selection, byExtendingSelection: false) }
        updateDetail()
        if listResized { viewer.layoutSubtreeIfNeeded() }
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
        if followsTail {
            clearNewLogsIfFollowing()
        } else {
            markVisibleNewLogsSeen()
        }
    }

    private func updateStatus(snapshot: SwitchLog.ReadResult) {
        notices = []
        tailLimited = false
        switch snapshot {
        case .data(_, let truncated, let warnings):
            tailLimited = truncated
            if !warnings.isEmpty {
                let text = tr(.keyDashboardLogsPageReadWarning) + " · " + warnings.joined(separator: " | ")
                notices.append(Notice(symbol: "exclamationmark.triangle", text: text))
            }
            if let appliedHistory {
                showStatus(tr(.keyDashboardLogsPageHistoryEmpty, arguments: [historyPeriod(appliedHistory)]))
            } else {
                showStatus(tr(.keyDashboardLogsPageNoMatches))
            }
        case .empty:
            showStatus(tr(.keyDashboardLogsPageNoLogsYet), symbol: "doc.text")
        case .failure(let message):
            showStatus(message, symbol: "exclamationmark.triangle")
        }
        levelPicker.isEnabled = !entries.isEmpty || appliedHistory != nil
        search.isEnabled = levelPicker.isEnabled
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
        if !followsTail { markVisibleNewLogsSeen() }
    }

    private func markVisibleNewLogsSeen() {
        guard !updatingRows, !unseenIDs.isEmpty else { return }
        let bounds = scroll.contentView.bounds
        let visible = table.rows(in: bounds)
        guard visible.location != NSNotFound, visible.length > 0 else { return }

        // Read through the last fully revealed row in the filtered list.
        var lastSeen = NSMaxRange(visible) - 1
        if table.rect(ofRow: lastSeen).maxY > bounds.maxY + 0.5 { lastSeen -= 1 }
        guard lastSeen >= notices.count else { return }
        for entry in visibleEntries.prefix(lastSeen - notices.count + 1) {
            unseenIDs.remove(entry.id)
        }
        if unseenIDs.isEmpty { announcedNewLogs = false }
        updateNewLogsButton()
    }

    private func updateTailFromUserScroll() {
        guard !updatingRows else { return }
        let clip = scroll.contentView.bounds
        followsTail = clip.maxY + 2 >= table.bounds.maxY
        clearNewLogsIfFollowing()
    }

    private func clearNewLogsIfFollowing() {
        if followsTail {
            unseenIDs.removeAll()
            announcedNewLogs = false
        }
        updateNewLogsButton()
    }

    @objc private func jumpToNewLogs() {
        if viewer.window?.firstResponder === newLogsButton {
            viewer.window?.makeFirstResponder(table)
        }
        followsTail = true
        applyPendingUpdate()
        scrollToBottom()
        clearNewLogsIfFollowing()
    }

    private func updateNewLogsButton() {
        let count = (latestEntries ?? []).lazy.filter { self.unseenIDs.contains($0.id) && self.filter.matches($0) }.count
        let rowsHeight = CGFloat(table.numberOfRows) * DashboardLogRowView.headerHeight
        let show = count > 0 && rowsHeight > DashboardAdvancedPage.logListMaxHeight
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
        status.toolTip = symbol == "exclamationmark.triangle" ? message : nil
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
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: task)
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

    @objc private func clearFilters() {
        if viewer.window?.firstResponder === clearFiltersButton {
            viewer.window?.makeFirstResponder(search)
        }
        levelPicker.selectItem(at: 0)
        followsTail = true
        clearSearch()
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
        if searchesRetainedLogs {
            invalidateRead()
            history = nil
            appliedHistory = nil
            changesScope = true
            if !next.isActive { followsTail = true }
            scheduleRefresh()
        }
        if !entries.isEmpty { showStatus(tr(.keyDashboardLogsPageNoMatches)) }
        updatingRows = true
        let listResized = updateDisplayedEntries()
        table.reloadData()
        table.selectRowIndexes(selectionIndexes(for: selected), byExtendingSelection: false)
        updateDetail()
        if listResized { viewer.layoutSubtreeIfNeeded() }
        if followsTail { scrollToBottom() }
        else if let row = table.selectedRowIndexes.first { table.scrollRowToVisible(row) }
        updatingRows = false
        clearNewLogsIfFollowing()
    }

    private func updateDisplayedEntries() -> Bool {
        visibleEntries = entries.filter(filter.matches)
        updateTimestamps()
        updateCountAndHint()
        return updateListHeight()
    }

    private func updateTimestamps() {
        var previous: Date?
        timestamps = visibleEntries.map { entry in
            guard let date = entry.date else {
                previous = nil
                return Timestamp(date: nil, time: entry.rawTimestamp)
            }
            let showsDate = previous.map { !calendar.isDate($0, inSameDayAs: date) } ?? true
            previous = date
            return Timestamp(date: showsDate ? dateClock.string(from: date) : nil, time: clock.string(from: date))
        }
    }

    func updateTimeZone(_ timeZone: TimeZone) {
        guard displayTimeZone != timeZone else { return }
        displayTimeZone = timeZone
        calendar.timeZone = timeZone
        for formatter in [dateClock, clock, datedClock] { formatter.timeZone = timeZone }
        updateTimestamps()
        configureVisibleRows()
        detailKey = nil
        updateDetail()
    }

    private func historyPeriod(_ result: SwitchLog.HistoryResult) -> String {
        let seconds = max(0, result.scannedFrom.map { Date().timeIntervalSince($0) } ?? 0)
        let (value, unit): (Int, Duration.UnitsFormatStyle.Unit)
        if seconds < 3_600 { (value, unit) = (Int(seconds / 60), .minutes) }
        else if seconds < 48 * 3_600 { (value, unit) = (Int(seconds / 3_600), .hours) }
        else { (value, unit) = (Int(seconds / 86_400), .days) }
        let duration: Duration = switch unit {
        case .minutes: .seconds(value * 60)
        case .hours: .seconds(value * 3_600)
        default: .seconds(value * 86_400)
        }
        return duration.formatted(.units(allowed: [unit], width: .wide, zeroValueUnits: .show(length: 1))
            .locale(Locale(identifier: AppLanguage.resolved.resourceLocalization)))
    }

    private func updateCountAndHint() {
        var hint: String?
        let exportTitle = tr(.keyDashboardLogsPageExport)
        let limit = SwitchLog.viewerEntryLimit.formatted(.number.locale(Locale(identifier: AppLanguage.resolved.resourceLocalization)))
        var warns = false
        count.isHidden = entries.isEmpty && appliedHistory == nil && !searching
        if searching {
            count.stringValue = tr(.keyDashboardLogsPageSearching)
        } else if let result = appliedHistory {
            let key: LocalizationKey = result.limited ? .keyDashboardLogsPageRecentMatches : .keyDashboardLogsPageMatches
            count.stringValue = tr(key, arguments: [visibleEntries.count.formatted()])
            hint = result.limited
                ? tr(.keyDashboardLogsPageHistoryLimited, arguments: [limit, exportTitle])
                : tr(.keyDashboardLogsPageHistoryScanned, arguments: [historyPeriod(result), exportTitle])
            warns = !result.warnings.isEmpty
            if warns {
                hint = (hint ?? "") + " " + tr(.keyDashboardLogsPageHistoryWarnings, arguments: [result.warnings.count.formatted()])
            }
        } else if filter.isActive {
            count.stringValue = tr(.keyDashboardLogsPageMatches, arguments: [visibleEntries.count.formatted()])
        } else if tailLimited && !entries.isEmpty {
            count.stringValue = tr(.keyDashboardLogsPageRecent, arguments: [entries.count.formatted()])
        } else {
            count.stringValue = tr(.keyDashboardLogsPageCount, arguments: [entries.count.formatted()])
        }
        if hint == nil, appliedHistory == nil, tailLimited, !count.isHidden, !searching {
            hint = tr(.keyDashboardLogsPageRecentLimit, arguments: [limit, exportTitle])
        }
        let showsTruncation = hint != nil
        infoBadge.setWarning(warns)
        infoBadge.hint = hint
        infoBadge.isHidden = !showsTruncation
        countTrailing.constant = showsTruncation ? -20 : 0
    }

    static func listHeight(notices: Int, rows: Int, showsIcon: Bool) -> CGFloat {
        let noticeHeight = CGFloat(notices) * DashboardLogRowView.headerHeight
        if rows == 0 { return noticeHeight + (showsIcon ? 96 : 72) }
        return min(DashboardAdvancedPage.logListMaxHeight, noticeHeight + CGFloat(rows) * DashboardLogRowView.headerHeight)
    }

    private func updateListHeight() -> Bool {
        let hasEntries = !visibleEntries.isEmpty
        let showsIcon = !statusIcon.isHidden
        let height = Self.listHeight(notices: notices.count, rows: visibleEntries.count, showsIcon: showsIcon)
        statusStack.isHidden = hasEntries
        let hidesClear = hasEntries || !search.isEnabled || !filter.isActive
        if hidesClear, viewer.window?.firstResponder === clearFiltersButton {
            viewer.window?.makeFirstResponder(search.isEnabled ? search : table)
        }
        clearFiltersButton.isHidden = hidesClear
        statusStack.orientation = showsIcon ? .vertical : .horizontal
        statusStack.alignment = showsIcon ? .centerX : .centerY
        statusCenter.constant = CGFloat(notices.count) * DashboardLogRowView.headerHeight / 2
        detailDivider.isHidden = !hasEntries
        detailPane.isHidden = !hasEntries
        detailDividerHeight.constant = hasEntries ? 1 : 0
        let changed = listHeight.constant != height
        resizeDetailPane(listHeight: height)
        return changed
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
        guard !updatingRows else { return }
        if !table.selectedRowIndexes.isEmpty { followsTail = false }
        updateDetail()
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
        configure(view, row: row)
        return view
    }

    private func detailLines(for entry: DashboardLogEntry) -> [DashboardLogDetailLine] {
        let local = entry.date.map(datedClock.string(from:)) ?? entry.rawTimestamp
        var lines = [
            DashboardLogDetailLine(kind: .header, key: entry.category, value: local, level: entry.level),
            DashboardLogDetailLine(kind: .message, value: DashboardLogEntry.displayText(entry.message))
        ]
        lines += entry.fields.map { .init(kind: .field, key: $0.key, value: DashboardLogEntry.displayText($0.value)) }
        if let session = entry.session, !session.isEmpty {
            let utc = entry.date.map(utcClock.string(from:)) ?? entry.rawTimestamp
            let sessionLabel = tr(.keyDashboardLogsPageSession)
            let tooltip = [
                "\(tr(.keyDashboardLogsPageLocalTime)) \(local)",
                "UTC \(entry.rawTimestamp)",
                "\(sessionLabel) \(session)"
            ].joined(separator: "\n")
            lines.append(.init(kind: .metadata,
                value: "UTC \(utc) · \(sessionLabel) \(session.prefix(8))", tooltip: tooltip))
        }
        return lines
    }

    private func configure(_ view: DashboardLogCellView, row: Int) {
        guard let entry = entry(at: row) else { return }
        let timestamp = timestamps[row - notices.count]
        view.configure(entry: entry, date: timestamp.date, time: timestamp.time,
                       layout: .init(width: columnWidth > 0 ? columnWidth : table.bounds.width), filter: filter)
    }

    private func updateColumnWidth() {
        guard let width = table.tableColumns.first?.width, width > 0, abs(width - columnWidth) > 0.5 else { return }
        columnWidth = width
        configureVisibleRows()
    }

    private func configureVisibleRows() {
        table.enumerateAvailableRowViews { _, row in
            if let view = self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? DashboardLogCellView {
                self.configure(view, row: row)
            }
        }
    }

    private func updateDetail() {
        let selection = table.selectedRowIndexes
        let selected = selection.count == 1 ? entry(at: selection.first ?? -1) : nil
        let key: DetailSelection
        if visibleEntries.isEmpty {
            key = .hidden
        } else if let selected {
            key = .entry(selected.id, filter)
        } else if selection.count > 1 {
            key = .multiple(selection.count)
        } else {
            key = .none
        }
        let language = AppLanguage.resolved
        guard key != detailKey || language != detailLanguage else { return }
        detailKey = key
        detailLanguage = language

        if let focused = viewer.window?.firstResponder as? NSView, focused.isDescendant(of: detailPane) {
            viewer.window?.makeFirstResponder(table)
        }
        detailScroll.documentView = nil
        detailDocument = nil
        detailPlaceholder.isHidden = selected != nil
        if let selected {
            let document = DashboardLogDetailDocument(details: detailLines(for: selected), filter: filter,
                                                      width: detailScroll.contentSize.width)
            detailScroll.documentView = document
            detailDocument = document
            detailScroll.contentView.scroll(to: .zero)
            detailScroll.reflectScrolledClipView(detailScroll.contentView)
            viewer.needsLayout = true
        } else {
            detailPlaceholder.stringValue = selection.count > 1
                ? tr(.keyDashboardLogsPageMultipleSelection, arguments: [selection.count.formatted()])
                : tr(.keyDashboardLogsPageSelectEntry)
        }
    }

    private func measureViewport() {
        let viewport = viewer.enclosingScrollView
        let visibleHeight = viewport.map { $0.contentView.bounds.height - $0.contentInsets.top - $0.contentInsets.bottom }
            .flatMap { $0 > 0 ? $0 : nil }
        if abs((visibleHeight ?? 0) - (measuredViewportHeight ?? 0)) > 0.5 {
            measuredViewportHeight = visibleHeight
            resizeDetailPane(listHeight: listHeight.constant)
        }
    }

    private func layoutDetails() {
        guard let document = detailDocument else { return }
        let width = detailScroll.contentSize.width
        guard abs(document.frame.width - width) > 0.5 else { return }
        document.setFrameSize(NSSize(width: width, height: document.frame.height))
    }

    private func resizeDetailPane(listHeight: CGFloat) {
        let height = visibleEntries.isEmpty ? nil : measuredViewportHeight.map {
            DashboardAdvancedPage.logDetailPaneHeight(visibleHeight: $0, listHeight: listHeight)
        } ?? 240

        if listHeight != self.listHeight.constant { self.listHeight.constant = listHeight }
        if detailHeight.constant != (height ?? 0) { detailHeight.constant = height ?? 0 }
        viewer.updateHeights(list: listHeight, detail: height)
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

    @objc func export() {
        if let exportOverride {
            exportOverride()
            return
        }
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

// Draw the border without NSBox subtracting it from the content height.
private final class DashboardLogBorderBox: NSBox {
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NSColor.separatorColor.setStroke()
        let border = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                                  xRadius: cornerRadius, yRadius: cornerRadius)
        border.lineWidth = 1
        border.stroke()
    }
}

private final class DashboardLogViewer: NSView {
    private var listHeight: CGFloat = 96
    private var detailHeight: CGFloat?
    var viewportDidChange: (() -> Void)?

    func updateHeights(list: CGFloat, detail: CGFloat?) {
        guard listHeight != list || detailHeight != detail else { return }
        let previousHeight = intrinsicContentSize.height
        listHeight = list
        detailHeight = detail
        guard intrinsicContentSize.height != previousHeight else { return }
        heightDidChange()
    }

    private func heightDidChange() {
        invalidateIntrinsicContentSize()
        if let section = SettingsSectionView.enclosing(self) {
            section.invalidateIntrinsicContentSize()
            section.needsLayout = true
        }
    }

    private var viewportObservation: NSObjectProtocol?
    var visibilityDidChange: (() -> Void)?
    #if DEBUG
    var windowDidChange: (() -> Void)?
    #endif

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: DashboardAdvancedPage.logViewerHeight(listHeight: listHeight, detailHeight: detailHeight))
    }

    var isOnScreen: Bool {
        guard let window else { return false }
        return window.isVisible && !window.isMiniaturized && window.occlusionState.contains(.visible)
            && !isHiddenOrHasHiddenAncestor
    }

    deinit {
        if let viewportObservation { NotificationCenter.default.removeObserver(viewportObservation) }
    }

    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        observeViewport()
    }

    private func observeViewport() {
        if let viewportObservation { NotificationCenter.default.removeObserver(viewportObservation) }
        viewportObservation = nil
        if let clip = enclosingScrollView?.contentView {
            clip.postsFrameChangedNotifications = true
            viewportObservation = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: clip, queue: nil
            ) { [weak self] _ in
                self?.viewportDidChange?()
            }
        }
        viewportDidChange?()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        observeViewport()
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

final class DashboardLogDetailScrollView: NSScrollView {
    var layoutDetails: (() -> Void)?

    override func layout() {
        super.layout()
        layoutDetails?()
    }

    override func scrollWheel(with event: NSEvent) {
        if let documentView, documentView.frame.height > contentView.bounds.height {
            super.scrollWheel(with: event)
        } else {
            nextResponder?.scrollWheel(with: event)
        }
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
        if row(at: point) >= 0 {
            if window?.firstResponder !== self { window?.makeFirstResponder(self) }
            onRowInteraction?()
        }
        selectUsingAppKit(event)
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

private final class DashboardLogCountLabel: NSTextField {
    override func alignmentRect(forFrame frame: NSRect) -> NSRect { frame }
    override func frame(forAlignmentRect alignmentRect: NSRect) -> NSRect { alignmentRect }
}

final class DashboardLogInfoBadge: NSView {
    private let icon = NSImageView()
    var makePresenter: (NSView) -> DashboardHoverTooltipPresenter = { DashboardHoverTooltipPresenter(owner: $0) }
    private lazy var presenter = makePresenter(self)
    private var warns = false
    private var hoverArea: NSTrackingArea?

    var hint: String? {
        didSet {
            guard hint != oldValue else { return }
            presenter.dismiss()
            setAccessibilityLabel(hint)
        }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        icon.frame = bounds
        icon.autoresizingMask = [.width, .height]
        icon.setAccessibilityElement(false)
        addSubview(icon)
        setWarning(false)
        setAccessibilityElement(true)
        setAccessibilityRole(.staticText)
    }

    required init?(coder: NSCoder) { nil }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    func setWarning(_ warning: Bool) {
        guard icon.image == nil || warns != warning else { return }
        warns = warning
        icon.image = NSImage(systemSymbolName: warning ? "exclamationmark.triangle" : "info.circle", accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 12, weight: .regular))
        icon.contentTintColor = warning ? .systemOrange : .secondaryLabelColor
    }

    override func hitTest(_ point: NSPoint) -> NSView? { super.hitTest(point) == nil ? nil : self }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverArea { removeTrackingArea(hoverArea) }
        let area = NSTrackingArea(rect: .zero,
            options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(area)
        hoverArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        if let hint { presenter.scheduleShow(text: hint, relativeTo: bounds, preferredEdge: .minY) }
    }

    override func mouseExited(with event: NSEvent) { presenter.dismiss() }
    override func mouseDown(with event: NSEvent) {}
    override func mouseUp(with event: NSEvent) {}

    override func viewDidHide() {
        super.viewDidHide()
        presenter.dismiss()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        presenter.dismiss()
        let center = NotificationCenter.default
        center.removeObserver(self)
        if let window {
            center.addObserver(self, selector: #selector(dismissHint),
                               name: NSWindow.didResignKeyNotification, object: window)
            if let clip = enclosingScrollView?.contentView {
                clip.postsBoundsChangedNotifications = true
                center.addObserver(self, selector: #selector(dismissHint),
                                   name: NSView.boundsDidChangeNotification, object: clip)
            }
        }
    }

    @objc private func dismissHint() { presenter.dismiss() }
}

private final class DashboardLogClearFiltersButton: NSButton {
    private var pointerInside = false

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        isBordered = false
        setButtonType(.momentaryChange)
        font = .systemFont(ofSize: 12)
        focusRingType = .exterior
    }

    required init?(coder: NSCoder) { nil }

    override var title: String {
        didSet { updateTitle() }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateTitle()
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        addCursorRect(bounds, cursor: .pointingHand)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.filter { $0.owner === self }.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .inVisibleRect, .activeInKeyWindow],
                                       owner: self))
    }

    override func mouseEntered(with event: NSEvent) {
        pointerInside = true
        updateTitle()
    }

    override func mouseExited(with event: NSEvent) {
        pointerInside = false
        updateTitle()
    }

    override func keyDown(with event: NSEvent) {
        if event.charactersIgnoringModifiers == "\r" || event.charactersIgnoringModifiers == "\u{3}" {
            performClick(nil)
        } else {
            super.keyDown(with: event)
        }
    }

    private func updateTitle() {
        attributedTitle = NSAttributedString(string: title, attributes: [
            .font: NSFont.systemFont(ofSize: 12),
            .foregroundColor: NSColor.controlAccentColor,
            .underlineStyle: pointerInside ? NSUnderlineStyle.single.rawValue : 0
        ])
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
        let padding = DashboardLogCellView.Layout.horizontalPadding
        image.frame = NSRect(x: padding + 10, y: 4, width: 14, height: 14)
        label.frame = NSRect(x: padding + 30, y: 4, width: max(0, bounds.width - 2 * padding - 40), height: 14)
        separator.frame = NSRect(x: padding + 4, y: 0, width: max(0, bounds.width - 2 * padding - 8), height: 1)
    }
}
