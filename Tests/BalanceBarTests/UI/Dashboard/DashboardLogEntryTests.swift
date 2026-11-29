import AppKit
import XCTest
@testable import BalanceBar

final class DashboardLogEntryTests: XCTestCase {
    private let prefix = "[2026-11-28T14:51:41.995Z] [DEBUG] [refresh] [session=AE7E62F9-DE4F-4DAF-9221-0DA1DC1F5322] "

    func testParsesCurrentLogRecord() throws {
        let raw = prefix + "provider refresh triggered; reason=activityUsage; client=codex; force=true"
        let entry = try XCTUnwrap(DashboardLogEntry.parse(raw).first)
        XCTAssertEqual(entry.id, 0)
        XCTAssertEqual(entry.date?.timeIntervalSince1970 ?? 0, 1_795_877_501.995, accuracy: 0.001)
        XCTAssertEqual(entry.rawTimestamp, "2026-11-28T14:51:41.995Z")
        XCTAssertEqual(entry.level, .debug)
        XCTAssertEqual(entry.category, "refresh")
        XCTAssertEqual(entry.session, "AE7E62F9-DE4F-4DAF-9221-0DA1DC1F5322")
        XCTAssertEqual(entry.message, "provider refresh triggered")
        XCTAssertEqual(entry.fields, [
            .init(key: "reason", value: "activityUsage"),
            .init(key: "client", value: "codex"),
            .init(key: "force", value: "true")
        ])
        XCTAssertEqual(entry.rawLine, raw)
    }

    func testSemicolonsAndAdditionalEquals() throws {
        let entry = try XCTUnwrap(DashboardLogEntry.parse(prefix + "failed; please retry; url=a?b=c; note.key-1=; invalid key=x").first)
        XCTAssertEqual(entry.message, "failed; please retry; invalid key=x")
        XCTAssertEqual(entry.fields, [.init(key: "url", value: "a?b=c"), .init(key: "note.key-1", value: "")])
    }

    func testPartialAndUnknownLinesArePreservedAndEmptyLinesAreSkipped() {
        let lines = ["=AE7E62F9] partial line", "", "[old timestamp] [TRACE] [legacy] [session=pending] message", "", prefix + "complete"]
        let entries = DashboardLogEntry.parse(lines.joined(separator: "\n"))
        XCTAssertEqual(entries.map(\.id), [0, 2, 4])
        XCTAssertEqual(entries.map(\.level), [nil, nil, .debug])
        for entry in entries.prefix(2) {
            XCTAssertEqual(entry.message, lines[entry.id])
            XCTAssertEqual(entry.rawLine, lines[entry.id])
            XCTAssertEqual(entry.rawTimestamp, "")
            XCTAssertEqual(entry.category, "")
            XCTAssertNil(entry.session)
            XCTAssertTrue(entry.fields.isEmpty)
        }
    }

    func testEscapesAreDecodedInOnePass() throws {
        let message = #"line\nnext\rreturn\\path\\n"#
        let raw = prefix + message + #"; value=line\nnext\\end"#
        let entry = try XCTUnwrap(DashboardLogEntry.parse(raw).first)
        XCTAssertEqual(entry.message, message)
        XCTAssertEqual(DashboardLogEntry.displayText(entry.message, folded: true), #"line next return\path\n"#)
        XCTAssertEqual(DashboardLogEntry.displayText(entry.message), "line\nnext\rreturn\\path\\n")
        XCTAssertEqual(DashboardLogEntry.displayText(entry.fields[0].value), "line\nnext\\end")
        XCTAssertEqual(entry.rawLine, raw)
    }

    func testInvalidDatePreservesRawTimestampAndPendingSession() throws {
        let entry = try XCTUnwrap(DashboardLogEntry.parse("[bad-date] [INFO] [] [session=pending] ready").first)
        XCTAssertNil(entry.date)
        XCTAssertEqual(entry.rawTimestamp, "bad-date")
        XCTAssertEqual(entry.level, .info)
        XCTAssertEqual(entry.session, "pending")
    }

    func testAlignsAppendsAndTrimmedPrefixesByPosition() {
        var nextID = 10
        let old = DashboardLogEntry.align(DashboardLogEntry.parse("first\nrepeat\nrepeat\nlast"), after: [], nextID: &nextID)
        let append = DashboardLogEntry.parse("first\nrepeat\nrepeat\nlast\nadded")
        XCTAssertEqual(DashboardLogEntry.overlap(from: old, to: append), 4)
        XCTAssertEqual(DashboardLogEntry.align(append, after: old, nextID: &nextID).map(\.id), [10, 11, 12, 13, 14])

        let trim = DashboardLogEntry.parse("repeat\nlast\nadded")
        XCTAssertEqual(DashboardLogEntry.overlap(from: old, to: trim), 2)
        XCTAssertEqual(DashboardLogEntry.align(trim, after: old, nextID: &nextID).map(\.id), [12, 13, 15])

        let replacement = DashboardLogEntry.parse("replacement\nrepeat")
        XCTAssertEqual(DashboardLogEntry.overlap(from: old, to: replacement), 0)
        XCTAssertEqual(DashboardLogEntry.align(replacement, after: old, nextID: &nextID).map(\.id), [16, 12])
        XCTAssertEqual(nextID, 17)
    }

    @MainActor
    func testViewerRestoresSelectionAndExpansionAcrossRefresh() throws {
        let first = prefix + "first; key=one"
        let second = prefix + "second; key=two"
        let third = prefix + "third; key=three"
        var time: TimeInterval = 0
        let source = NSLock()
        var snapshots = [first + "\n" + second, second + "\n" + third]
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }) {
            source.lock()
            defer { source.unlock() }
            return .data(snapshots.removeFirst(), truncated: false, warnings: [])
        }
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 320)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))

        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 2 }, object: nil)
        wait(for: [loaded], timeout: 3)
        table.selectRowIndexes(IndexSet([0, 1]), byExtendingSelection: false)
        let expand = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
            isARepeat: false, keyCode: 49
        ))
        table.keyDown(with: expand)
        XCTAssertGreaterThan(table.rect(ofRow: 0).height, 20)
        XCTAssertGreaterThan(table.rect(ofRow: 1).height, 20)

        let expandedView = table.view(atColumn: 0, row: 1, makeIfNecessary: true)
        XCTAssertNotNil(expandedView)

        time = 1
        NotificationCenter.default.post(name: SwitchLog.didAppendNotification, object: nil)
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            table.selectedRowIndexes == IndexSet(integer: 0)
        }, object: nil)
        wait(for: [restored], timeout: 3)
        XCTAssertGreaterThan(table.rect(ofRow: 0).height, 20)
        XCTAssertEqual(table.rect(ofRow: 1).height, 20)
        XCTAssertTrue(table.view(atColumn: 0, row: 0, makeIfNecessary: true) === expandedView)
    }

    @MainActor
    func testViewerFiltersEntriesAndExcludesNoticesFromSelection() throws {
        let text = """
            \(prefix)starting
            [2026-11-28T14:51:41.995Z] [WARN] [refresh.transport] [session=pending] request timeout; reason=timeout
            [2026-11-28T14:51:41.995Z] [ERROR] [switch] [session=pending] request timeout
            """
        let page = DashboardLogsPage(visibility: { _ in true }) { .data(text, truncated: true, warnings: ["Example warning"]) }
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 320)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let search = try XCTUnwrap(descendant(NSSearchField.self, in: viewer))

        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 5 }, object: nil)
        wait(for: [loaded], timeout: 3)
        table.selectAll(nil)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(2..<5))
        search.stringValue = "category:refresh timeout"
        let edit = Notification(name: NSControl.textDidChangeNotification, object: search)
        search.delegate?.controlTextDidChange?(edit)
        let filtered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 3 }, object: nil)
        wait(for: [filtered], timeout: 3)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 2))
        search.cancelOperation(nil)
        XCTAssertEqual(search.stringValue, "")
        XCTAssertEqual(table.numberOfRows, 5)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 3))
    }

    @MainActor
    func testMouseSelectionAndDisclosureAreIndependent() throws {
        let text = (0..<4).map { prefix + "Sample \($0); key=value" }.joined(separator: "\n")
        let page = DashboardLogsPage(visibility: { _ in true }) { .data(text, truncated: false, warnings: []) }
        let viewer = page.makeViewer()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 320),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendant(DashboardLogTableView.self, in: viewer))
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 4 }, object: nil)
        wait(for: [loaded], timeout: 3)
        XCTAssertTrue(window.makeFirstResponder(table))

        var anchor = 0
        func click(_ row: Int, x: CGFloat = 50, y: CGFloat = 10,
                   count: Int = 1, flags: NSEvent.ModifierFlags = [], selectsThroughAppKit: Bool = true) throws {
            let rect = table.rect(ofRow: row)
            let location = table.convert(NSPoint(x: x, y: rect.minY + y), to: nil)
            let down = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: location, modifierFlags: flags,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: count, pressure: 1))
            var forwarded = false
            table.handleMouseDown(with: down) { event in
                forwarded = true
                XCTAssertTrue(event === down)
                // Native tracking needs a live pointer. Apply the selection that this event requests.
                if flags.contains(.shift) {
                    table.selectRowIndexes(IndexSet(min(anchor, row)...max(anchor, row)), byExtendingSelection: false)
                } else {
                    anchor = row
                    table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: flags.contains(.command))
                }
            }
            XCTAssertEqual(forwarded, selectsThroughAppKit)
        }

        func isExpanded(_ row: Int) -> Bool { table.rect(ofRow: row).height > DashboardLogRowView.headerHeight }

        try click(0)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 0))
        XCTAssertFalse(isExpanded(0))

        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 1, makeIfNecessary: true) as? DashboardLogCellView)
        let arrowX = cell.convert(NSPoint(x: cell.bounds.width - 15, y: 10), to: table).x
        try click(1, x: arrowX, flags: .command, selectsThroughAppKit: false)
        XCTAssertTrue(isExpanded(1))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 0))

        try click(1, y: 26, selectsThroughAppKit: false)
        XCTAssertTrue(isExpanded(1))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 1))
        XCTAssertTrue(window.firstResponder === table)

        try click(1, count: 2)
        XCTAssertFalse(isExpanded(1))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 1))

        try click(3, flags: .shift)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(1...3))
        try click(0, flags: .command)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(0...3))
        XCTAssertFalse((0..<4).contains(where: isExpanded))

        try click(2)
        try click(2, count: 2)
        XCTAssertTrue(isExpanded(2))
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 2))
    }

    @MainActor
    func testExpandedPanelKeepsNormalTextStyleWhenHeaderIsEmphasized() throws {
        let entry = try XCTUnwrap(DashboardLogEntry.parse(prefix + "Ready; detail=value").first)
        let row = DashboardLogRowView()
        row.isSelected = true
        row.isEmphasized = true
        let cell = DashboardLogCellView()
        row.addSubview(cell)
        let details = [DashboardLogDetailLine(kind: .field, key: "detail", value: "value")]
        cell.configure(entry: entry, timestamp: "14:51:41.995", layout: .init(width: 580, timeWidth: 86),
                       filter: DashboardLogFilter(), expandable: true, expanded: true,
                       details: details, animate: false, toggle: {})

        let header = try XCTUnwrap(cell.subviews.first)
        let time = try XCTUnwrap(header.subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertEqual(row.interiorBackgroundStyle, .normal)
        XCTAssertEqual(time.textColor, .alternateSelectedControlTextColor)
        let panel = try XCTUnwrap(cell.subviews.last)
        let body = try XCTUnwrap(panel.subviews.first as? DashboardLogDetailTextView)
        let storage = try XCTUnwrap(body.textStorage)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .secondaryLabelColor)
        XCTAssertEqual(storage.attribute(.foregroundColor, at: 7, effectiveRange: nil) as? NSColor, .labelColor)
        row.isEmphasized = false
        XCTAssertEqual(time.textColor, .secondaryLabelColor)
        row.isEmphasized = true
        row.isSelected = false
        XCTAssertEqual(time.textColor, .secondaryLabelColor)
    }

    @MainActor
    func testAdaptivePanelLayoutMatchesActualFramesAndCategoryWidth() throws {
        let longKey = "window_occlusion_visible"
        let details: [DashboardLogDetailLine] = [
            .init(kind: .message, value: "Full message"),
            .init(kind: .field, key: longKey, value: "value"),
            .init(kind: .field, key: "reason", value: String(repeating: "x", count: 65)),
            .init(kind: .separator),
            .init(kind: .metadata, value: "11-28 14:51:41.995 · UTC 14:51:41.995Z · Session pending")
        ]
        let layout = DashboardLogCellView.Layout(width: 606, timeWidth: 86)
        XCTAssertEqual(DashboardLogCellView.categoryWidth, 150)
        XCTAssertEqual(layout.messageX, layout.categoryX + DashboardLogCellView.categoryWidth + 6)
        let frames = DashboardLogDetailLayout(details: details, width: layout.panelWidth)
        let measured = (longKey as NSString).size(withAttributes: [.font: details[1].font]).width
        XCTAssertEqual(longKey.count, 24)
        XCTAssertEqual(frames.keyWidth, ceil(measured))
        XCTAssertEqual(DashboardLogDetailLayout(details: [.init(kind: .field, key: "a", value: "")], width: 400).keyWidth, 40)
        XCTAssertEqual(DashboardLogDetailLayout(details: [
            .init(kind: .field, key: String(repeating: "a", count: 60), value: "")
        ], width: 400).keyWidth, 180)
        XCTAssertGreaterThan(frames.bodyFrame.height, 3 * 15)
        let cell = try makeExpandedCell(details: details, width: layout.width)
        let panel = try XCTUnwrap(cell.subviews.last)
        XCTAssertEqual(panel.frame.size.height, frames.height)
        XCTAssertEqual(panel.subviews.map(\.frame), [
            frames.bodyFrame, try XCTUnwrap(frames.separatorFrame), frames.metadataFrame
        ])
        let body = try XCTUnwrap(panel.subviews.first as? DashboardLogDetailTextView)
        XCTAssertTrue(body.string.contains("\(longKey)\tvalue"))
    }

    @MainActor
    func testDetailFieldValuesAlignAtTabStopIncludingOverlongKeys() throws {
        let longKey = String(repeating: "w", count: 32)
        let details: [DashboardLogDetailLine] = [
            .init(kind: .field, key: "reason", value: "first-value"),
            .init(kind: .field, key: "window_occlusion_visible", value: "second-value"),
            .init(kind: .field, key: longKey, value: "third-value")
        ]
        let cell = try makeExpandedCell(details: details, width: 660)
        let body = try XCTUnwrap(cell.subviews.last?.subviews.first as? DashboardLogDetailTextView)
        let manager = try XCTUnwrap(body.layoutManager)
        let container = try XCTUnwrap(body.textContainer)
        manager.ensureLayout(for: container)
        let string = body.string as NSString
        for detail in details {
            let valueIndex = string.range(of: detail.value).location
            let glyph = manager.glyphIndexForCharacter(at: valueIndex)
            let rect = manager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            XCTAssertEqual(rect.minX + manager.location(forGlyphAt: glyph).x, 192, accuracy: 0.5, detail.key)
        }
        let keyGlyph = manager.glyphIndexForCharacter(at: string.range(of: longKey).location)
        let valueGlyph = manager.glyphIndexForCharacter(at: string.range(of: "third-value").location)
        XCTAssertGreaterThan(manager.lineFragmentRect(forGlyphAt: valueGlyph, effectiveRange: nil).minY,
                             manager.lineFragmentRect(forGlyphAt: keyGlyph, effectiveRange: nil).minY)
        body.setSelectedRange(NSRange(location: 0, length: string.length))
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.declareTypes([.string], owner: nil)
        XCTAssertTrue(body.writeSelection(to: pasteboard, type: .string))
        XCTAssertEqual(pasteboard.string(forType: .string), details.map { "\($0.key)\t\($0.value)" }.joined(separator: "\n"))
    }

    @MainActor
    func testPanelCombinesMetadataAndOmitsItWithoutSession() throws {
        let previous = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previous }
        let raw = prefix + "Ready; reason=timeout"
        let missing = "[2026-11-28T14:51:41.995Z] [INFO] [refresh] [session=] Ready; reason=timeout"
        let page = DashboardLogsPage(visibility: { _ in true }) { .data(raw + "\n" + missing, truncated: false, warnings: []) }
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 320)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 2 }, object: nil)
        wait(for: [loaded], timeout: 3)

        table.selectAll(nil)
        let expand = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ",
            isARepeat: false, keyCode: 49))
        table.keyDown(with: expand)
        let withSession = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true)?.subviews.last)
        let withoutSession = try XCTUnwrap(table.view(atColumn: 0, row: 1, makeIfNecessary: true)?.subviews.last)
        let meta = try XCTUnwrap(withSession.subviews.last as? DashboardLogDetailTextView)
        let local = String(meta.string.split(separator: " · ")[0])
        XCTAssertEqual(meta.string, "\(local) · UTC 14:51:41.995Z · Session AE7E62F9")
        XCTAssertEqual(meta.toolTip, """
            Local time \(local)
            UTC 2026-11-28T14:51:41.995Z
            Session AE7E62F9-DE4F-4DAF-9221-0DA1DC1F5322
            """)
        XCTAssertEqual(withSession.subviews.filter { $0 is NSBox }.count, 1)
        XCTAssertEqual(withoutSession.subviews.count, 1)
        XCTAssertTrue(withoutSession.subviews.allSatisfy { $0 is DashboardLogDetailTextView })
    }

    @MainActor
    func testLiveRefreshCoalescesWhileVisibleAndRefreshesOnReturn() {
        let source = LiveLogSource()
        var time: TimeInterval = 0
        var scheduled: [(TimeInterval, DispatchWorkItem)] = []
        var visible = false
        let page = DashboardLogsPage(now: { time }, schedule: { scheduled.append(($0, $1)) },
                                     visibility: { _ in visible }, readSnapshot: source.read)
        _ = page.makeViewer()
        postLogAppend()
        XCTAssertEqual(source.readCount, 0)
        XCTAssertTrue(scheduled.isEmpty)

        visible = true
        page.updateVisibility()
        waitUntil { source.readCount == 1 }
        postLogAppend()
        postLogAppend()
        waitUntil { scheduled.count == 1 }
        XCTAssertEqual(scheduled[0].0, 1, accuracy: 0.0001)
        XCTAssertEqual(source.readCount, 1)
        time = 1
        scheduled.removeFirst().1.perform()
        waitUntil { source.readCount == 2 }

        postLogAppend()
        waitUntil { scheduled.count == 1 }
        let pending = scheduled.removeFirst().1
        visible = false
        page.updateVisibility()
        XCTAssertTrue(pending.isCancelled)
        postLogAppend()
        XCTAssertEqual(source.readCount, 2)
        XCTAssertTrue(scheduled.isEmpty)

        visible = true
        page.updateVisibility()
        waitUntil { source.readCount == 3 }
    }

    @MainActor
    func testLiveRowsPreserveScrollAndCountMatchingNewEntriesUntilCaughtUp() throws {
        let previous = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previous }
        let rows = (0..<40).map { prefix + "Row \($0); reason=fixture" }
        let source = LiveLogSource(rows)
        var time: TimeInterval = 0
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }, readSnapshot: source.read)
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 320)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let search = try XCTUnwrap(descendant(NSSearchField.self, in: viewer))
        let button = try XCTUnwrap(descendant(DashboardLogNewEntriesButton.self, in: viewer))

        waitUntil { table.numberOfRows == 40 }
        XCTAssertEqual(scroll.contentView.bounds.maxY, table.bounds.maxY, accuracy: 2)
        source.set(rows + [prefix + "At bottom"])
        time = 1
        postLogAppend()
        waitUntil { table.numberOfRows == 41 }
        XCTAssertEqual(scroll.contentView.bounds.maxY, table.bounds.maxY, accuracy: 2)
        XCTAssertTrue(button.isHidden)

        search.stringValue = "category:refresh"
        search.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: search))
        let filterApplied = expectation(description: "search debounce")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { filterApplied.fulfill() }
        wait(for: [filterApplied], timeout: 2)

        let insets = scroll.contentInsets
        let point = NSPoint(x: 0, y: table.rect(ofRow: 14).minY + 3)
        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        scroll.contentView.scroll(to: point)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        XCTAssertEqual(scroll.contentView.bounds.minY, point.y, accuracy: 0.5)
        source.set(Array(rows.dropFirst(3)) + [
            prefix + "At bottom", prefix + "Matches",
            "[2026-11-28T14:51:41.995Z] [INFO] [other] [session=pending] Filtered out"
        ], truncated: true)
        time = 2
        postLogAppend()
        waitUntil { table.numberOfRows == 40 && !button.isHidden }
        // Three entries were trimmed, then one nonselectable notice was added.
        XCTAssertEqual(scroll.contentView.bounds.minY, table.rect(ofRow: 12).minY + 3, accuracy: 0.5)
        XCTAssertEqual(button.title, "1 new log entries")
        XCTAssertTrue(NSEdgeInsetsEqual(scroll.contentInsets, insets))
        search.stringValue = "category:refresh Row"
        search.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: search))
        waitUntil { button.isHidden }
        XCTAssertTrue(NSEdgeInsetsEqual(scroll.contentInsets, insets))
        XCTAssertEqual(scroll.contentView.bounds.minY, table.rect(ofRow: 12).minY + 3, accuracy: 0.5)

        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: table.bounds.maxY - scroll.contentView.bounds.height))
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        waitUntil { button.isHidden }
        XCTAssertEqual(scroll.contentView.bounds.maxY, table.bounds.maxY, accuracy: 2)
    }

    @MainActor
    func testLiveRefreshWaitsForDetailSelection() throws {
        let source = LiveLogSource([prefix + "Ready; reason=timeout"])
        var time: TimeInterval = 0
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }, readSnapshot: source.read)
        let viewer = page.makeViewer()
        let window = DashboardSearchWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 320),
                                           styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let button = try XCTUnwrap(descendant(DashboardLogNewEntriesButton.self, in: viewer))
        waitUntil { table.numberOfRows == 1 }
        table.selectAll(nil)
        let expand = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
            isARepeat: false, keyCode: 49))
        table.keyDown(with: expand)
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let editor = try XCTUnwrap(cell.subviews.last?.subviews.last as? DashboardLogDetailTextView)
        XCTAssertTrue(window.makeFirstResponder(editor))
        editor.setSelectedRange(NSRange(location: 0, length: 5))
        source.set([prefix + "Ready; reason=timeout", prefix + "New entry"])
        time = 1
        postLogAppend()
        waitUntil { !button.isHidden }
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 5))
        XCTAssertTrue(window.makeFirstResponder(table))
        waitUntil { table.numberOfRows == 2 }
        XCTAssertFalse(button.isHidden)
        XCTAssertTrue(table.view(atColumn: 0, row: 0, makeIfNecessary: true) === cell)
    }

    @MainActor
    func testSwitchLogNotifiesForWritesAndViewerReadDoesNotWrite() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        SwitchLog.setTestingDirectory(directory)
        defer {
            SwitchLog.setTestingDirectory(nil)
            try? FileManager.default.removeItem(at: directory)
        }
        let appended = expectation(description: "session record and appended log record")
        appended.expectedFulfillmentCount = 2
        var notifications = 0
        let observer = NotificationCenter.default.addObserver(forName: SwitchLog.didAppendNotification, object: nil, queue: .main) { _ in
            notifications += 1
            if notifications <= 2 { appended.fulfill() }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        SwitchLog.startSession()
        SwitchLog.write("Viewer fixture", category: "test")
        wait(for: [appended], timeout: 3)
        let original = try Data(contentsOf: SwitchLog.fileURL)
        let page = DashboardLogsPage(visibility: { _ in true })
        let viewer = page.makeViewer()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        waitUntil { table.numberOfRows == 2 }
        XCTAssertEqual(try Data(contentsOf: SwitchLog.fileURL), original)
        XCTAssertEqual(notifications, 2)
    }

    @MainActor
    func testDetailPanelHasBalancedPixelSpacingInBothAppearances() throws {
        let details: [DashboardLogDetailLine] = [
            .init(kind: .message, value: "First Message"),
            .init(kind: .field, key: "reason", value: "Upper Field"),
            .init(kind: .separator),
            .init(kind: .metadata, value: "11-29 06:01:19.242 · UTC 11:01:19.242Z · Session A8DE3520")
        ]
        let entry = try XCTUnwrap(DashboardLogEntry.parse(prefix + "Ready; reason=timeout").first)
        let layout = DashboardLogCellView.Layout(width: 660, timeWidth: 86)
        let height = DashboardLogRowView.headerHeight
            + DashboardLogCellView.detailHeight(details, width: layout.panelWidth) + 2 * DashboardLogCellView.panelGap

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let cell = DashboardLogCellView()
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: layout.width, height: height),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = cell
            cell.configure(entry: entry, timestamp: "11:01:19.242", layout: layout, filter: DashboardLogFilter(),
                           expandable: true, expanded: true, details: details, animate: false, toggle: {})
            let panel = try XCTUnwrap(cell.subviews.last)
            let bitmap = try renderAt2x(panel)

            func pixel(_ x: Int, _ y: Int) -> NSColor {
                bitmap.colorAt(x: x, y: y)!.usingColorSpace(.deviceRGB)!
            }
            func differs(_ first: NSColor, _ second: NSColor) -> Bool {
                abs(first.redComponent - second.redComponent) > 0.06
                    || abs(first.alphaComponent - second.alphaComponent) > 0.06
            }
            let sampleX = bitmap.pixelsWide - 40
            let fillAlpha = pixel(sampleX, 2).alphaComponent
            let borderRows = (0..<bitmap.pixelsHigh).filter { pixel(sampleX, $0).alphaComponent - fillAlpha > 0.03 }
            let topBorder = try XCTUnwrap(borderRows.first)
            let bottomBorder = try XCTUnwrap(borderRows.last)
            XCTAssertEqual(topBorder, 0, appearance.rawValue)
            XCTAssertEqual(bottomBorder, bitmap.pixelsHigh - 1, appearance.rawValue)
            let inkRows = (2..<(bitmap.pixelsHigh - 2)).filter { y in
                let background = pixel(bitmap.pixelsWide - 14, y)
                return (22..<650).contains { x in differs(pixel(x, y), background) }
            }
            let first = try XCTUnwrap(inkRows.first)
            let last = try XCTUnwrap(inkRows.last)
            let above = CGFloat(first - topBorder) / 2
            let below = CGFloat(bottomBorder - last) / 2
            XCTAssertEqual(above, 9, accuracy: 1, appearance.rawValue)
            XCTAssertEqual(below, 9, accuracy: 1, appearance.rawValue)
            XCTAssertEqual(above, below, accuracy: 1, appearance.rawValue)
            XCTAssertEqual(panel.frame.minY - DashboardLogRowView.headerHeight, height - panel.frame.maxY, accuracy: 0.5)
            XCTAssertEqual(panel.frame.minY - DashboardLogRowView.headerHeight, 6, accuracy: 0.5)

            let separator = try XCTUnwrap(panel.subviews.first(where: { $0 is NSBox }))
            let separatorY = Int(separator.frame.minY * 2)
            let preceding = try XCTUnwrap(inkRows.last(where: { $0 < separatorY - 2 }))
            let following = try XCTUnwrap(inkRows.first(where: { $0 > separatorY + 2 }))
            let upperGap = CGFloat(separatorY - 1 - preceding) / 2
            let lowerGap = CGFloat(following - separatorY - 1) / 2
            XCTAssertEqual(upperGap, 6, accuracy: 1, appearance.rawValue)
            XCTAssertEqual(lowerGap, 6, accuracy: 1, appearance.rawValue)
            XCTAssertEqual(upperGap, lowerGap, accuracy: 1, appearance.rawValue)
        }
    }

    @MainActor
    func testDetailTextUsesOneLayoutBeforeAndAfterFocus() throws {
        let details: [DashboardLogDetailLine] = [
            .init(kind: .field, key: "reason", value: "timeout"),
            .init(kind: .field, key: "value", value: "123"),
            .init(kind: .separator),
            .init(kind: .metadata, value: "11-29 06:01:19.242 · UTC 11:01:19.242Z · Session A8DE3520")
        ]
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let cell = try makeExpandedCell(details: details, width: 660)
            let window = NSWindow(contentRect: cell.bounds, styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = cell
            let panel = try XCTUnwrap(cell.subviews.last)
            let blocks = panel.subviews.compactMap { $0 as? DashboardLogDetailTextView }
            XCTAssertEqual(blocks.count, 2)
            for block in blocks {
                XCTAssertTrue(window.makeFirstResponder(nil))
                let before = try renderAt2x(panel)
                let storage = try XCTUnwrap(block.textStorage)
                let attributes = storage.copy() as? NSAttributedString
                XCTAssertTrue(window.makeFirstResponder(block))
                XCTAssertTrue(window.firstResponder === block)
                XCTAssertEqual(block.selectedRange().length, 0)
                XCTAssertEqual(storage, attributes)
                storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attrs, _, _ in
                    XCTAssertEqual(attrs[.font] as? NSFont, .monospacedSystemFont(ofSize: 11, weight: .regular))
                    XCTAssertNotNil(attrs[.foregroundColor] as? NSColor)
                    XCTAssertEqual((attrs[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight, 15)
                    XCTAssertEqual((attrs[.paragraphStyle] as? NSParagraphStyle)?.maximumLineHeight, 15)
                }
                XCTAssertEqual(try bitmapBytes(renderAt2x(panel)), try bitmapBytes(before), appearance.rawValue)
            }
        }
    }

    @MainActor
    func testNewEntriesButtonCapsTitleAndRendersOpaqueOverLightAndDarkContent() throws {
        let original = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = original }
        let button = DashboardLogNewEntriesButton(reduceMotion: { true })
        let actions = DashboardLogTestActionTarget()
        button.target = actions
        button.action = #selector(DashboardLogTestActionTarget.press)
        button.updateCount(100)
        XCTAssertEqual(button.title, "99+ 条新日志")
        XCTAssertEqual(button.accessibilityLabel(), "100 条新日志")
        XCTAssertTrue(button.acceptsFirstResponder)
        XCTAssertTrue(button.accessibilityPerformPress())
        for character in [" ", "\r"] {
            let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, characters: character, charactersIgnoringModifiers: character,
                isARepeat: false, keyCode: character == " " ? 49 : 36))
            button.keyDown(with: key)
        }
        XCTAssertEqual(actions.presses, 3)

        let size = button.intrinsicContentSize
        XCTAssertEqual(size.height, 24)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: size.width + 30, height: size.height + 30))
        host.wantsLayer = true
        host.addSubview(button)
        button.frame = NSRect(origin: NSPoint(x: 15, y: 15), size: size)
        button.layoutSubtreeIfNeeded()
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            host.appearance = NSAppearance(named: appearance)
            host.layer?.backgroundColor = NSColor.black.cgColor
            let black = try renderAt2x(host)
            host.layer?.backgroundColor = NSColor.white.cgColor
            let white = try renderAt2x(host)
            let center = NSPoint(x: button.frame.midX, y: button.frame.midY)
            for y in 30..<78 {
                for x in 30..<Int(button.frame.maxX * 2) {
                    let dx = (CGFloat(x) + 0.5) / 2 - center.x
                    let dy = (CGFloat(y) + 0.5) / 2 - center.y
                    let edgeDistance = max(0, abs(dx) - (size.width / 2 - 12))
                    // Exclude the antialiased outline, where pixels intentionally blend.
                    guard hypot(edgeDistance, dy) < 11.25 else { continue }
                    XCTAssertEqual(black.colorAt(x: x, y: y), white.colorAt(x: x, y: y), appearance.rawValue)
                }
            }
            XCTAssertNotEqual(black.colorAt(x: 0, y: 0), white.colorAt(x: 0, y: 0))
        }
    }

    @MainActor
    func testNewEntriesButtonOwnsCursorAndSuppressesCoveredRowHoverUntilFadeOut() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 160),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let host = try XCTUnwrap(window.contentView)
        let row = DashboardLogRowView(frame: NSRect(x: 0, y: 30, width: 400, height: 90))
        host.addSubview(row)
        let text = DashboardLogDetailTextView(frame: NSRect(x: 50, y: 25, width: 300, height: 40),
                                              text: NSAttributedString(string: "Selectable log text"), singleLine: true)
        row.addSubview(text)
        var cursors: [NSCursor] = []
        let button = DashboardLogNewEntriesButton(frame: NSRect(x: 130, y: 93, width: 140, height: 24),
                                                  reduceMotion: { true }, setCursor: { cursors.append($0) })
        host.addSubview(button)
        let point = row.convert(NSPoint(x: 200, y: 12), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        XCTAssertIdentical(dashboardLogHitView(in: window, at: point), button)
        text.cursorUpdate(with: event)
        text.mouseMoved(with: event)
        XCTAssertEqual(cursors, [.pointingHand, .pointingHand])
        row.updateHover(at: point)
        XCTAssertFalse(row.hovered)

        button.acceptsPointer = false
        XCTAssertFalse(button.isHidden)
        XCTAssertNil(button.hitTest(point))
        XCTAssertNotIdentical(dashboardLogHitView(in: window, at: point), button)
        row.updateHover(at: point)
        XCTAssertTrue(row.hovered)
    }

    @MainActor
    func testNewEntriesButtonPressReleaseAndReducedMotion() throws {
        var reduced = false
        let button = DashboardLogNewEntriesButton(frame: NSRect(x: 40, y: 30, width: 140, height: 24),
                                                  reduceMotion: { reduced })
        button.layoutSubtreeIfNeeded()
        let pill = button.pillLayer
        let actions = DashboardLogTestActionTarget()
        button.target = actions
        button.action = #selector(DashboardLogTestActionTarget.press)
        XCTAssertEqual(pill.anchorPoint, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(pill.position, NSPoint(x: 70, y: 12))
        button.frame.size.width = 180
        button.needsLayout = true
        button.layoutSubtreeIfNeeded()
        XCTAssertEqual(pill.position, NSPoint(x: 90, y: 12))
        XCTAssertEqual(pill.anchorPoint, CGPoint(x: 0.5, y: 0.5))

        button.setHover(true)
        XCTAssertEqual(pill.shadowRadius, 8)
        button.beginPress()
        XCTAssertEqual(try XCTUnwrap(pill.value(forKeyPath: "transform.scale") as? Double), 0.95, accuracy: 0.001)
        XCTAssertEqual(pill.shadowRadius, 3)
        XCTAssertEqual(pill.animation(forKey: "transform.scale")?.duration, 0.08)
        button.endPress(activate: true)
        XCTAssertEqual(actions.presses, 1)
        XCTAssertEqual(pill.value(forKeyPath: "transform.scale") as? Double, 1)
        XCTAssertEqual(pill.shadowRadius, 8)
        let spring = try XCTUnwrap(pill.animation(forKey: "transform.scale") as? CASpringAnimation)
        XCTAssertEqual(spring.stiffness, 420)
        XCTAssertEqual(spring.damping, 20)
        XCTAssertEqual(spring.duration, 0.3)
        button.endPress(activate: true)
        button.beginPress()
        button.setHover(false)
        button.endPress(activate: false)
        XCTAssertEqual(actions.presses, 1)
        XCTAssertEqual(pill.shadowRadius, 6)
        XCTAssertEqual(pill.animation(forKey: "transform.scale")?.duration, 0.12)

        reduced = true
        button.beginPress()
        XCTAssertEqual(pill.value(forKeyPath: "transform.scale") as? Double, 1)
        XCTAssertEqual(pill.shadowRadius, 3)
        XCTAssertTrue(pill.animationKeys()?.isEmpty ?? true)
        button.endPress(activate: false)
        XCTAssertEqual(actions.presses, 1)
    }

    @MainActor
    func testNewEntriesButtonMouseTrackingPreservesListFocusAndKeyboardReleasesAfterPress() throws {
        let window = DashboardLogButtonTestWindow(contentRect: NSRect(x: 0, y: 0, width: 400, height: 160),
                                                   styleMask: [.titled], backing: .buffered, defer: false)
        let page = DashboardLogsPage(visibility: { _ in true }) {
            .data(self.prefix + "Focusable row; detail=example", truncated: false, warnings: [])
        }
        let host = page.makeViewer()
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: host))
        waitUntil { table.numberOfRows == 1 }
        let button = DashboardLogNewEntriesButton(frame: NSRect(x: 130, y: 93, width: 140, height: 24),
                                                  reduceMotion: { false })
        host.addSubview(button)
        let actions = DashboardLogTestActionTarget()
        button.target = actions
        button.action = #selector(DashboardLogTestActionTarget.press)
        XCTAssertTrue(window.makeFirstResponder(table))
        XCTAssertIdentical(window.firstResponder, table)
        func mouse(_ type: NSEvent.EventType, x: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: 105), modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        let down = try mouse(.leftMouseDown, x: 200)
        window.trackingEvents = try [mouse(.leftMouseDragged, x: 280), mouse(.leftMouseUp, x: 280)]
        button.mouseDown(with: down)
        XCTAssertEqual(actions.presses, 0)
        XCTAssertIdentical(window.firstResponder, table)
        window.trackingEvents = try [mouse(.leftMouseDragged, x: 280), mouse(.leftMouseDragged, x: 200),
                                     mouse(.leftMouseUp, x: 200)]
        button.mouseDown(with: down)
        XCTAssertEqual(actions.presses, 1)
        XCTAssertIdentical(window.firstResponder, table)

        XCTAssertTrue(window.makeFirstResponder(button))
        let key = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49))
        button.keyDown(with: key)
        XCTAssertEqual(actions.presses, 1)
        XCTAssertEqual(button.pillLayer.animation(forKey: "transform.scale")?.duration, 0.08)
        waitUntil { actions.presses == 2 }
        XCTAssertTrue(button.pillLayer.animation(forKey: "transform.scale") is CASpringAnimation
            || button.pillLayer.value(forKeyPath: "transform.scale") as? Double == 1)
        withExtendedLifetime(page) {}
    }

    @MainActor
    func testDisclosureAndLiveScrollDeferRefreshAndPreserveTheSelectedAnchor() throws {
        let rows = (0..<40).map { prefix + "Row \($0); reason=fixture" }
        let source = LiveLogSource(rows)
        var time: TimeInterval = 0
        var scrollTargets: [NSPoint] = []
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }, animateClipOrigin: { clip, target in
            scrollTargets.append(target)
            clip.animator().setBoundsOrigin(target)
        }, readSnapshot: source.read)
        let window = DashboardSearchWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 320),
                                           styleMask: [.titled], backing: .buffered, defer: false)
        let viewer = page.makeViewer()
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer) as? DashboardLogTableView)
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let clip = scroll.contentView
        let button = try XCTUnwrap(descendant(DashboardLogNewEntriesButton.self, in: viewer))
        let center = NotificationCenter.default
        waitUntil { table.numberOfRows == 40 }
        XCTAssertTrue(page.followsTail)
        let originAtBottom = clip.bounds.minY
        table.selectRowIndexes(IndexSet(integer: 36), byExtendingSelection: false)
        XCTAssertFalse(page.followsTail)
        source.set(rows + [prefix + "First new record"])
        time = 1
        postLogAppend()
        waitUntil { table.numberOfRows == 41 && !button.isHidden }
        XCTAssertEqual(clip.bounds.minY, originAtBottom, accuracy: 1)

        center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        let reviewedRow = 26
        clip.scroll(to: .init(x: 0, y: table.rect(ofRow: reviewedRow).minY - 40))
        table.selectRowIndexes(IndexSet(integer: reviewedRow), byExtendingSelection: false)
        let screenY = table.rect(ofRow: reviewedRow).minY - clip.bounds.minY
        table.onToggle?(reviewedRow)
        waitUntil { !page.isAnimatingDisclosure }
        XCTAssertEqual(scrollTargets.count, 1)
        XCTAssertEqual(table.rect(ofRow: reviewedRow).minY - clip.bounds.minY, screenY, accuracy: 1)
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: reviewedRow, makeIfNecessary: true))
        let editor = try XCTUnwrap(cell.subviews.last?.subviews.last as? DashboardLogDetailTextView)
        XCTAssertTrue(window.makeFirstResponder(editor))
        table.onToggle?(reviewedRow)
        XCTAssertIdentical(window.firstResponder, table)

        source.set(Array(rows.dropFirst(3)) + [prefix + "First new record", prefix + "Second new record"])
        time = 2
        postLogAppend()
        waitUntil { source.readCount == 3 && !page.isAnimatingDisclosure }
        XCTAssertEqual(table.numberOfRows, 41)
        XCTAssertEqual(scrollTargets.count, 2)
        let yAfterCollapse = table.rect(ofRow: reviewedRow).minY - clip.bounds.minY
        center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        waitUntil { table.numberOfRows == 39 }
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: reviewedRow - 3))
        XCTAssertEqual(table.rect(ofRow: reviewedRow - 3).minY - clip.bounds.minY, yAfterCollapse, accuracy: 1)

        center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        clip.scroll(to: .init(x: 0, y: table.bounds.maxY - clip.bounds.height))
        center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        XCTAssertTrue(page.followsTail)
        source.set(Array(rows.dropFirst(3)) + [prefix + "First new record", prefix + "Second new record", prefix + "Third new record"])
        time = 3
        postLogAppend()
        waitUntil { table.numberOfRows == 40 && button.isHidden }
        XCTAssertEqual(clip.bounds.maxY, table.bounds.maxY, accuracy: 1)
    }

    @MainActor
    func testTallDisclosureAndBottomCollapseUseOneScrollTargetEach() throws {
        let rows = (0..<30).map { index in
            prefix + (index == 29 ? "Tall panel " + String(repeating: "long log text ", count: 300) : "Row \(index)")
        }
        let source = LiveLogSource(rows)
        var targets: [CGFloat] = []
        let page = DashboardLogsPage(visibility: { _ in true }, animateClipOrigin: { clip, target in
            targets.append(target.y)
            clip.animator().setBoundsOrigin(target)
        }, readSnapshot: source.read)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 320),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let viewer = page.makeViewer()
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer) as? DashboardLogTableView)
        let clip = try XCTUnwrap(table.enclosingScrollView?.contentView)
        waitUntil { table.numberOfRows == 30 }
        table.onToggle?(29)
        waitUntil { !page.isAnimatingDisclosure }
        XCTAssertEqual(targets.count, 1)
        XCTAssertEqual(clip.bounds.minY, table.rect(ofRow: 29).minY, accuracy: 1)

        clip.scroll(to: .init(x: 0, y: table.bounds.maxY - clip.bounds.height))
        table.onToggle?(29)
        waitUntil { !page.isAnimatingDisclosure }
        XCTAssertEqual(targets.count, 2)
        XCTAssertEqual(try XCTUnwrap(targets.last), table.bounds.maxY - clip.bounds.height, accuracy: 1)
        XCTAssertEqual(clip.bounds.maxY, table.bounds.maxY, accuracy: 1)
    }

    @MainActor
    func testPanelIsReusedAndFocusReturnsToTableBeforeReplacementOrReload() throws {
        let page = DashboardLogsPage(visibility: { _ in true }) {
            .data(self.prefix + "Focusable row; detail=example", truncated: false, warnings: [])
        }
        let window = DashboardSearchWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 320),
                                           styleMask: [.titled], backing: .buffered, defer: false)
        let viewer = page.makeViewer()
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer) as? DashboardLogTableView)
        waitUntil { table.numberOfRows == 1 }
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true) as? DashboardLogCellView)
        let point = cell.convert(NSPoint(x: cell.bounds.width - 15, y: 10), to: nil)
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        XCTAssertIdentical(window.firstResponder, window)
        table.handleMouseDown(with: click) { _ in XCTFail("Disclosure click should not select a row") }
        XCTAssertIdentical(window.firstResponder, table)
        XCTAssertEqual(table.selectedRow, 0)
        waitUntil { !page.isAnimatingDisclosure }

        let entry = try XCTUnwrap(DashboardLogEntry.parse(prefix + "Focusable row; detail=example").first)
        let columns = DashboardLogCellView.Layout(width: cell.bounds.width, timeWidth: 86)
        let details = [DashboardLogDetailLine(kind: .field, key: "detail", value: "example")]
        func configure(width: CGFloat) {
            cell.configure(entry: entry, timestamp: "14:51:41.995", layout: .init(width: width, timeWidth: 86),
                           filter: .init(), expandable: true, expanded: true, details: details, animate: false, toggle: {})
        }

        configure(width: columns.width)
        let panel = try XCTUnwrap(cell.subviews.last)
        let editor = try XCTUnwrap(panel.subviews.first as? DashboardLogDetailTextView)
        XCTAssertTrue(window.makeFirstResponder(editor))
        configure(width: columns.width)
        XCTAssertIdentical(cell.subviews.last, panel)
        XCTAssertIdentical(window.firstResponder, editor)
        configure(width: columns.width - 10)
        XCTAssertNotIdentical(cell.subviews.last, panel)
        XCTAssertIdentical(window.firstResponder, table)

        let newEditor = try XCTUnwrap(cell.subviews.last?.subviews.first as? DashboardLogDetailTextView)
        XCTAssertTrue(window.makeFirstResponder(newEditor))
        table.reloadData()
        XCTAssertIdentical(window.firstResponder, table)
    }

    @MainActor
    func testDisclosureKeepsPendingRecordsUntilTheAnimationEnds() throws {
        let rows = (0..<24).map { prefix + "Row \($0); reason=fixture" }
        var time: TimeInterval = 0
        let source = LiveLogSource(rows)
        var animationChecked = false
        weak var indicator: DashboardLogNewEntriesButton?
        var page: DashboardLogsPage!
        defer { page = nil }
        page = DashboardLogsPage(now: { time }, visibility: { _ in true }, animateClipOrigin: { clip, target in
            // Pump the run loop inside the animation transaction to deliver the read before it finishes.
            source.set(rows + [self.prefix + "New entry"])
            time = 1
            self.postLogAppend()
            self.waitUntil { source.readCount == 2 && indicator?.isHidden == false }
            let table = clip.documentView as? NSTableView
            XCTAssertTrue(page.isAnimatingDisclosure)
            XCTAssertEqual(table?.numberOfRows, 24)
            clip.animator().setBoundsOrigin(target)
            animationChecked = true
        }, readSnapshot: source.read)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 320),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let viewer = page.makeViewer()
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer) as? DashboardLogTableView)
        let button = try XCTUnwrap(descendant(DashboardLogNewEntriesButton.self, in: viewer))
        indicator = button
        waitUntil { table.numberOfRows == 24 }
        table.onToggle?(20)
        XCTAssertTrue(animationChecked)
        waitUntil { table.numberOfRows == 25 && !button.isHidden }
        XCTAssertFalse(page.isAnimatingDisclosure)
        XCTAssertFalse(page.followsTail)
    }

    private func makeExpandedCell(details: [DashboardLogDetailLine], width: CGFloat) throws -> DashboardLogCellView {
        let entry = try XCTUnwrap(DashboardLogEntry.parse(prefix + "Ready").first)
        let layout = DashboardLogCellView.Layout(width: width, timeWidth: 86)
        let height = DashboardLogRowView.headerHeight
            + DashboardLogCellView.detailHeight(details, width: layout.panelWidth) + 2 * DashboardLogCellView.panelGap
        let cell = DashboardLogCellView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        cell.configure(entry: entry, timestamp: "14:51:41.995", layout: layout, filter: DashboardLogFilter(),
                       expandable: true, expanded: true, details: details, animate: false, toggle: {})
        return cell
    }

    private func renderAt2x(_ view: NSView) throws -> NSBitmapImageRep {
        let bounds = view.bounds
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2),
            pixelsHigh: Int(bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
            isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = bounds.size
        view.cacheDisplay(in: bounds, to: bitmap)
        return bitmap
    }

    private func bitmapBytes(_ bitmap: NSBitmapImageRep) throws -> Data {
        Data(bytes: try XCTUnwrap(bitmap.bitmapData), count: bitmap.bytesPerRow * bitmap.pixelsHigh)
    }

    private func postLogAppend() {
        NotificationCenter.default.post(name: SwitchLog.didAppendNotification, object: nil)
    }

    private func waitUntil(_ condition: @escaping () -> Bool, file: StaticString = #filePath, line: UInt = #line) {
        if condition() { return }
        let ready = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in condition() }, object: nil)
        XCTAssertEqual(XCTWaiter.wait(for: [ready], timeout: 3), .completed, file: file, line: line)
    }

    private func descendantTable(in view: NSView) -> NSTableView? {
        descendant(NSTableView.self, in: view)
    }

    private func descendant<View: NSView>(_ type: View.Type, in view: NSView, where matches: (View) -> Bool = { _ in true }) -> View? {
        if let match = view as? View, matches(match) { return match }
        for child in view.subviews {
            if let match = descendant(type, in: child, where: matches) { return match }
        }
        return nil
    }
}

private final class LiveLogSource {
    private let lock = NSLock()
    private var count = 0
    private var result: SwitchLog.ReadResult

    init(_ lines: [String] = []) {
        result = lines.isEmpty ? .empty : .data(lines.joined(separator: "\n"), truncated: false, warnings: [])
    }

    var readCount: Int { lock.withLock { count } }

    func set(_ lines: [String], truncated: Bool = false) {
        lock.withLock { result = .data(lines.joined(separator: "\n"), truncated: truncated, warnings: []) }
    }

    func read() -> SwitchLog.ReadResult {
        lock.withLock {
            count += 1
            return result
        }
    }
}

private final class DashboardLogTestActionTarget: NSObject {
    private(set) var presses = 0
    @objc func press() { presses += 1 }
}

private final class DashboardLogButtonTestWindow: NSWindow {
    var trackingEvents: [NSEvent] = []

    override func nextEvent(matching mask: NSEvent.EventTypeMask) -> NSEvent? {
        trackingEvents.isEmpty ? nil : trackingEvents.removeFirst()
    }
}
