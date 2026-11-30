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
    func testViewerFiltersEntriesAndExcludesNoticesFromSelection() throws {
        let text = """
            \(prefix)starting
            [2026-11-28T14:51:41.995Z] [WARN] [refresh.transport] [session=pending] request timeout; reason=timeout
            [2026-11-28T14:51:41.995Z] [ERROR] [switch] [session=pending] request timeout
            """
        let page = DashboardLogsPage(visibility: { _ in true }) { .data(text, truncated: true, warnings: ["Example warning"]) }
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 440)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let search = try XCTUnwrap(descendant(NSSearchField.self, in: viewer))

        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 4 }, object: nil)
        wait(for: [loaded], timeout: 3)
        let info = try XCTUnwrap(descendant(DashboardLogInfoBadge.self, in: viewer))
        XCTAssertFalse(info.isHidden)
        table.selectAll(nil)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(1..<4))
        search.stringValue = "category:refresh timeout"
        let edit = Notification(name: NSControl.textDidChangeNotification, object: search)
        search.delegate?.controlTextDidChange?(edit)
        let filtered = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 2 }, object: nil)
        wait(for: [filtered], timeout: 3)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 1))
        search.cancelOperation(nil)
        XCTAssertEqual(search.stringValue, "")
        XCTAssertEqual(table.numberOfRows, 4)
        XCTAssertEqual(table.selectedRowIndexes, IndexSet(integer: 2))
        XCTAssertEqual(table.rowHeight, 20)
        XCTAssertTrue((0..<table.numberOfRows).allSatisfy { table.rect(ofRow: $0).height == 20 })
    }

    @MainActor
    func testSelectedLogHeaderUsesEmphasisColors() throws {
        let entry = try XCTUnwrap(DashboardLogEntry.parse(prefix + "Ready; detail=value").first)
        let row = DashboardLogRowView()
        row.isSelected = true
        row.isEmphasized = true
        let cell = DashboardLogCellView()
        row.addSubview(cell)
        cell.configure(entry: entry, date: "11-28", time: "14:51:41.995", layout: .init(width: 580),
                       filter: DashboardLogFilter())

        let header = try XCTUnwrap(cell.subviews.first)
        let time = try XCTUnwrap(header.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == "14:51:41.995" })
        XCTAssertEqual(row.interiorBackgroundStyle, .normal)
        XCTAssertEqual(time.textColor, .alternateSelectedControlTextColor)
        row.isEmphasized = false
        XCTAssertEqual(time.textColor, .secondaryLabelColor)
        row.isEmphasized = true
        row.isSelected = false
        XCTAssertEqual(time.textColor, .secondaryLabelColor)
    }

    @MainActor
    func testAdaptiveDetailLayoutMatchesActualFramesAndCategoryWidth() throws {
        let longKey = "window_occlusion_visible"
        let details: [DashboardLogDetailLine] = [
            .init(kind: .message, value: "Full message"),
            .init(kind: .field, key: longKey, value: "value"),
            .init(kind: .field, key: "reason", value: String(repeating: "x", count: 65)),
            .init(kind: .metadata, value: "11-28 14:51:41.995 · UTC 14:51:41.995Z · Session pending")
        ]
        let layout = DashboardLogCellView.Layout(width: 606)
        XCTAssertEqual(DashboardLogCellView.categoryWidth, 150)
        XCTAssertEqual(layout.messageX, layout.categoryX + DashboardLogCellView.categoryWidth + 6)
        let frames = DashboardLogDetailLayout(details: details, width: 420)
        let measured = (longKey as NSString).size(withAttributes: [.font: details[1].font]).width
        XCTAssertEqual(longKey.count, 24)
        XCTAssertEqual(frames.keyWidth, ceil(measured))
        XCTAssertEqual(DashboardLogDetailLayout(details: [.init(kind: .field, key: "a", value: "")], width: 400).keyWidth, 40)
        XCTAssertEqual(DashboardLogDetailLayout(details: [
            .init(kind: .field, key: String(repeating: "a", count: 60), value: "")
        ], width: 400).keyWidth, 180)
        XCTAssertGreaterThan(frames.bodyFrame.height, 3 * 15)
        let panel = DashboardLogDetailDocument(details: details, filter: .init(), width: 420)
        XCTAssertEqual(panel.frame.size.height, frames.height)
        XCTAssertEqual(panel.subviews.filter { !$0.isHidden }.map(\.frame), [
            frames.bodyFrame, try XCTUnwrap(frames.separatorFrame), frames.metadataFrame
        ])
        let body = panel.body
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
        let panel = DashboardLogDetailDocument(details: details, filter: .init(), width: 660)
        let body = panel.body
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
    func testDetailCopyPreservesValueLineBreaksAndRemovesLayoutBreaks() throws {
        let longKey = String(repeating: "w", count: 32)
        let details: [DashboardLogDetailLine] = [
            .init(kind: .field, key: "reason", value: "\nsecond line\r\nthird line\rfourth\u{2028}fifth"),
            .init(kind: .field, key: longKey, value: "ordinary value")
        ]
        let document = DashboardLogDetailDocument(details: details, filter: .init(), width: 660)
        let body = document.body
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        pasteboard.declareTypes([.string], owner: nil)
        body.setSelectedRange(NSRange(location: 0, length: (body.string as NSString).length))
        XCTAssertTrue(body.writeSelection(to: pasteboard, type: .string))
        XCTAssertEqual(pasteboard.string(forType: .string), details.map { "\($0.key)\t\($0.value)" }.joined(separator: "\n"))

        let breakOnly = (body.string as NSString).range(of: "\u{2028}")
        body.setSelectedRange(breakOnly)
        XCTAssertTrue(body.writeSelection(to: pasteboard, type: .string))
        XCTAssertEqual(pasteboard.string(forType: .string), "\n")
    }

    @MainActor
    func testDetailsCombineMetadataAndOmitItWithoutSession() throws {
        let previous = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previous }
        let raw = prefix + "Ready; reason=timeout"
        let missing = "[2026-11-28T14:51:41.995Z] [INFO] [refresh] [session=] Ready; reason=timeout"
        let page = DashboardLogsPage(visibility: { _ in true }) { .data(raw + "\n" + missing, truncated: false, warnings: []) }
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 440)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 2 }, object: nil)
        wait(for: [loaded], timeout: 3)

        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let withSession = try XCTUnwrap(descendant(DashboardLogDetailDocument.self, in: viewer))
        let meta = try XCTUnwrap(withSession.subviews.last as? DashboardLogDetailTextView)
        let local = String(withSession.heading.string.suffix(18))
        XCTAssertEqual(meta.string, "UTC 14:51:41.995Z · Session AE7E62F9")
        XCTAssertEqual(meta.toolTip, """
            Local time \(local)
            UTC 2026-11-28T14:51:41.995Z
            Session AE7E62F9-DE4F-4DAF-9221-0DA1DC1F5322
            """)
        XCTAssertEqual(withSession.subviews.filter { $0 is NSBox }.count, 1)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        let withoutSession = try XCTUnwrap(descendant(DashboardLogDetailDocument.self, in: viewer))
        XCTAssertEqual(withoutSession.subviews.filter { !$0.isHidden }.count, 2)
        XCTAssertEqual(withoutSession.body.string, "Ready\nreason\ttimeout")
    }

    @MainActor
    func testDateColumnsAndDetailsFollowDisplayTimeZone() throws {
        let rows = ["04:52:20.028", "05:52:20.028", "16:52:20.028"].map {
            "[2026-11-28T\($0)Z] [ERROR] [provider.read] [session=pending] Failed; sqlite_code=5"
        }
        let page = DashboardLogsPage(visibility: { _ in true }) { .data(rows.joined(separator: "\n"), truncated: false, warnings: []) }
        page.updateTimeZone(try XCTUnwrap(TimeZone(identifier: "America/New_York")))
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 420)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        waitUntil { table.numberOfRows == 3 }
        func labels(_ row: Int) throws -> [NSTextField] {
            let cell = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true))
            return try XCTUnwrap(cell.subviews.first).subviews.compactMap { $0 as? NSTextField }
        }
        XCTAssertEqual(try labels(0).prefix(2).map(\.stringValue), ["11-27", "23:52:20.028"])
        XCTAssertEqual(try labels(1).first?.stringValue, "11-28")
        XCTAssertEqual(try labels(2).first?.stringValue, "")
        XCTAssertEqual(try labels(0).map { $0.frame.minX }, try labels(1).map { $0.frame.minX })
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        let clip = try XCTUnwrap(table.enclosingScrollView?.contentView)
        let origin = clip.bounds.origin
        page.updateTimeZone(try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai")))
        XCTAssertEqual(try labels(0).prefix(2).map(\.stringValue), ["11-28", "12:52:20.028"])
        XCTAssertEqual(try labels(1).first?.stringValue, "")
        XCTAssertEqual(try labels(2).first?.stringValue, "11-29")
        XCTAssertEqual(table.selectedRow, 0)
        XCTAssertEqual(clip.bounds.origin, origin)
        let detail = try XCTUnwrap(descendant(DashboardLogDetailDocument.self, in: viewer))
        XCTAssertEqual(detail.heading.string, "● ERROR   provider.read   11-28 12:52:20.028")
        XCTAssertEqual(detail.heading.textStorage?.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .systemRed)
        let metadata = try XCTUnwrap(detail.subviews.last as? NSTextView)
        XCTAssertTrue(metadata.string.hasPrefix("UTC 04:52:20.028Z · "))
        XCTAssertFalse(metadata.string.contains("12:52:20.028"))
        table.selectRowIndexes(IndexSet([0, 1]), byExtendingSelection: false)
        XCTAssertNil(descendant(DashboardLogDetailDocument.self, in: viewer))
    }

    @MainActor
    func testSQLiteAnnotationsAreDisplayOnly() throws {
        let raw = prefix + "Failed; sqlite_code=5"
        let entry = try XCTUnwrap(DashboardLogEntry.parse(raw).first)
        let filter = DashboardLogFilter(query: "locked")
        XCTAssertFalse(filter.matches(entry))
        XCTAssertEqual(entry.rawLine, raw)
        let values = ["5", "10", "abc"]
        let document = DashboardLogDetailDocument(
            details: values.map { .init(kind: .field, key: "sqlite_code", value: $0) },
            filter: filter, width: 420
        )
        XCTAssertEqual(document.body.string, "sqlite_code\t5 · database is locked\nsqlite_code\t10 · disk I/O error\nsqlite_code\tabc")
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        let string = document.body.string as NSString
        document.body.setSelectedRange(string.range(of: "5 · database is locked"))
        XCTAssertTrue(document.body.writeSelection(to: pasteboard, type: .string))
        XCTAssertEqual(pasteboard.string(forType: .string), "5")
        document.body.setSelectedRange(NSRange(location: 0, length: string.length))
        XCTAssertTrue(document.body.writeSelection(to: pasteboard, type: .string))
        XCTAssertEqual(pasteboard.string(forType: .string), values.map { "sqlite_code\t\($0)" }.joined(separator: "\n"))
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
        viewer.frame.size = NSSize(width: 620, height: 440)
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
        XCTAssertEqual(scroll.contentView.bounds.minY, point.y, accuracy: 0.5)
        source.set(Array(rows.dropFirst(3)) + [
            prefix + "At bottom", prefix + "Matches",
            "[2026-11-28T14:51:41.995Z] [INFO] [other] [session=pending] Filtered out"
        ], truncated: true)
        time = 2
        postLogAppend()
        waitUntil { !button.isHidden }
        XCTAssertEqual(table.numberOfRows, 41)
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        waitUntil { table.numberOfRows == 39 }
        // Three entries were trimmed. Truncation lives in the toolbar.
        XCTAssertEqual(scroll.contentView.bounds.minY, table.rect(ofRow: 11).minY + 3, accuracy: 0.5)
        XCTAssertEqual(button.title, "1 new log entries")
        XCTAssertTrue(NSEdgeInsetsEqual(scroll.contentInsets, insets))
        search.stringValue = "category:refresh Row"
        search.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: search))
        waitUntil { button.isHidden }
        XCTAssertTrue(NSEdgeInsetsEqual(scroll.contentInsets, insets))
        XCTAssertEqual(scroll.contentView.bounds.minY, table.rect(ofRow: 11).minY + 3, accuracy: 0.5)

        NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: table.bounds.maxY - scroll.contentView.bounds.height))
        NotificationCenter.default.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        waitUntil { button.isHidden }
        XCTAssertEqual(scroll.contentView.bounds.maxY, table.bounds.maxY, accuracy: 2)
    }

    @MainActor
    func testNonLiveScrollMarksFullyRevealedRowsSeenWithoutFollowing() throws {
        let previous = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previous }

        let rows = (0..<160).map { prefix + "Event \($0)" }
        let source = LiveLogSource(Array(rows.prefix(100)))
        var time: TimeInterval = 0
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }, readSnapshot: source.read)
        let viewer = page.makeViewer()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 580),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let clip = scroll.contentView
        let button = try XCTUnwrap(descendant(DashboardLogNewEntriesButton.self, in: viewer))
        waitUntil { table.numberOfRows == 100 }

        table.selectRowIndexes(IndexSet(integer: 50), byExtendingSelection: false)
        table.scrollRowToVisible(50)
        let originalY = clip.bounds.minY
        source.set(Array(rows.prefix(150)))
        time = 1
        postLogAppend()
        waitUntil { table.numberOfRows == 150 }
        XCTAssertEqual(clip.bounds.minY, originalY, accuracy: 0.5)
        XCTAssertEqual(button.title, "50 new log entries")

        let lastSeen = table.rect(ofRow: 119)
        clip.scroll(to: NSPoint(x: 0, y: lastSeen.maxY + 10 - clip.bounds.height))
        XCTAssertEqual(button.title, "30 new log entries")
        XCTAssertFalse(page.followsTail)

        XCTAssertTrue(window.makeFirstResponder(table))
        table.selectRowIndexes(IndexSet(integer: 119), byExtendingSelection: false)
        let arrow = String(UnicodeScalar(NSDownArrowFunctionKey)!)
        let down = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: arrow,
            charactersIgnoringModifiers: arrow, isARepeat: false, keyCode: 125))
        for _ in 120..<150 { table.keyDown(with: down) }
        XCTAssertEqual(table.selectedRow, 149)
        waitUntil { button.isHidden }
        XCTAssertFalse(page.followsTail)

        source.set(Array(rows.prefix(155)))
        time = 2
        postLogAppend()
        waitUntil { table.numberOfRows == 155 }
        XCTAssertEqual(button.title, "5 new log entries")
        table.scrollRowToVisible(154)
        waitUntil { button.isHidden }
        XCTAssertFalse(page.followsTail)
    }

    @MainActor
    func testNewRowsThatFitInPreviewAreSeenBeforeListGrows() throws {
        let previous = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previous }

        let rows = (0..<18).map { prefix + "Event \($0)" }
        let source = LiveLogSource(Array(rows.prefix(3)))
        var time: TimeInterval = 0
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }, readSnapshot: source.read)
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 580)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let button = try XCTUnwrap(descendant(DashboardLogNewEntriesButton.self, in: viewer))
        waitUntil { table.numberOfRows == 3 }
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)

        source.set(Array(rows.prefix(5)))
        time = 1
        postLogAppend()
        waitUntil { table.numberOfRows == 5 }
        XCTAssertTrue(button.isHidden)

        source.set(rows)
        time = 2
        postLogAppend()
        waitUntil { table.numberOfRows == 18 }
        XCTAssertEqual(button.title, "5 new log entries")
        XCTAssertFalse(page.followsTail)
    }

    @MainActor
    func testUnreadCountStaysWithinSuccessivePreviewWindows() throws {
        let previous = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previous }

        func record(_ index: Int) -> String {
            prefix + "Log \(index); result=\(index.isMultiple(of: 2) ? "match" : "other")"
        }
        let source = LiveLogSource((0..<40).map(record))
        var time: TimeInterval = 0
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }, readSnapshot: source.read)
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 362)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let search = try XCTUnwrap(descendant(NSSearchField.self, in: viewer))
        let button = try XCTUnwrap(descendant(DashboardLogNewEntriesButton.self, in: viewer))
        waitUntil { table.numberOfRows == 40 }
        table.selectRowIndexes(IndexSet(integer: 38), byExtendingSelection: false)
        search.stringValue = "result=match"
        search.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: search))
        waitUntil { table.numberOfRows == 20 }

        for step in 1...5 {
            let start = step * 20
            source.set((start..<(start + 40)).map(record))
            time += 1
            postLogAppend()
            waitUntil { table.view(atColumn: 0, row: 19, makeIfNecessary: true)?
                .subviews.first?.accessibilityLabel()?.contains("Log \(start + 38)") == true }
            // The compact viewport reveals 13 of the 20 matching entries.
            XCTAssertEqual(button.title, "7 new log entries")
        }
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
    func testDetailTextUsesOneLayoutBeforeAndAfterFocus() throws {
        let details: [DashboardLogDetailLine] = [
            .init(kind: .field, key: "reason", value: "timeout"),
            .init(kind: .field, key: "value", value: "123"),
            .init(kind: .metadata, value: "11-29 06:01:19.242 · UTC 11:01:19.242Z · Session A8DE3520")
        ]
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let panel = DashboardLogDetailDocument(details: details, filter: .init(), width: 660)
            let window = NSWindow(contentRect: panel.bounds, styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: appearance)
            window.contentView = panel
            let blocks = panel.subviews.compactMap { $0.isHidden ? nil : $0 as? DashboardLogDetailTextView }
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
        var cursors: [NSCursor] = []
        let button = DashboardLogNewEntriesButton(frame: NSRect(x: 130, y: 93, width: 140, height: 24),
                                                  reduceMotion: { true }, setCursor: { cursors.append($0) })
        host.addSubview(button)
        let point = row.convert(NSPoint(x: 200, y: 12), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))
        XCTAssertIdentical(dashboardLogHitView(in: window, at: point), button)
        button.cursorUpdate(with: event)
        XCTAssertEqual(cursors, [.pointingHand])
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
    func testFixedRowsAndSelectedDetailSurviveLiveTrimWithTextFocus() throws {
        let previous = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previous }
        let rows = (0..<95).map { prefix + "Message \($0); reason=fixture; value=example" }
        let source = LiveLogSource(rows)
        var time: TimeInterval = 0
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }, readSnapshot: source.read)
        let viewer = page.makeViewer()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 660, height: 440),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendant(DashboardLogTableView.self, in: viewer))
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let clip = scroll.contentView
        let placeholder = try XCTUnwrap(descendant(NSTextField.self, in: viewer, where: {
            $0.stringValue == "Select a log entry to view its details"
        }))
        let button = try XCTUnwrap(descendant(DashboardLogNewEntriesButton.self, in: viewer))
        waitUntil { table.numberOfRows == rows.count }
        XCTAssertEqual(placeholder.stringValue, "Select a log entry to view its details")
        XCTAssertNil(descendant(DashboardLogDetailDocument.self, in: viewer))

        let row = 61
        let oldY = table.rect(ofRow: row - 2).minY + 3
        clip.scroll(to: .init(x: 0, y: oldY))
        let click = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown,
            location: table.convert(.init(x: 50, y: table.rect(ofRow: row).midY), to: nil), modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        table.handleMouseDown(with: click) { _ in
            table.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
        }
        XCTAssertIdentical(window.firstResponder, table)
        XCTAssertFalse(page.followsTail)
        let document = try XCTUnwrap(descendant(DashboardLogDetailDocument.self, in: viewer))
        let text = document.body
        XCTAssertEqual(text.string, "Message 61\nreason\tfixture\nvalue\texample")
        XCTAssertTrue(window.makeFirstResponder(text))
        XCTAssertIdentical(window.firstResponder, text)
        let range = NSRange(location: 2, length: 5)
        text.setSelectedRange(range)
        let detailHeight = document.frame.height

        source.set(Array(rows.dropFirst(30)) + (95..<125).map { prefix + "Message \($0); reason=fixture" }, truncated: false)
        time = 1
        postLogAppend()
        waitUntil { table.selectedRow == row - 30 }
        XCTAssertEqual(table.numberOfRows, 95)
        XCTAssertTrue((0..<table.numberOfRows).allSatisfy { table.rect(ofRow: $0).height == 20 })
        XCTAssertEqual(clip.bounds.minY, oldY - 30 * 20)
        XCTAssertIdentical(descendant(DashboardLogDetailDocument.self, in: viewer), document)
        XCTAssertIdentical(window.firstResponder, text)
        XCTAssertEqual(text.selectedRange(), range)
        XCTAssertEqual(document.frame.height, detailHeight)
        XCTAssertEqual(scroll.frame.height, 260)
        XCTAssertFalse(button.isHidden)

        table.selectRowIndexes(IndexSet([35, 36]), byExtendingSelection: false)
        XCTAssertEqual(placeholder.stringValue, "2 selected. Press ⌘C to copy.")
        XCTAssertNil(descendant(DashboardLogDetailDocument.self, in: viewer))
        XCTAssertIdentical(window.firstResponder, table)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        source.set(Array(rows.dropFirst(31)) + (95..<125).map { prefix + "Message \($0); reason=fixture" })
        time = 2
        postLogAppend()
        waitUntil { table.selectedRow == -1 }
        XCTAssertEqual(placeholder.stringValue, "Select a log entry to view its details")
        XCTAssertNil(descendant(DashboardLogDetailDocument.self, in: viewer))
    }

    @MainActor
    func testViewportHeightIsIndependentOfSelectionAndLongDetailsScroll() throws {
        let shortFields = (1...5).map { "field_\($0)=short" }
        let longFields = (1...40).map { "field_\($0)=" + String(repeating: "long value ", count: 15) }
        let rows = [prefix + (["Five fields"] + shortFields).joined(separator: "; "),
                    prefix + (["Forty fields"] + longFields).joined(separator: "; ")]
        let page = DashboardLogsPage(visibility: { _ in true }) {
            .data(rows.joined(separator: "\n"), truncated: false, warnings: [])
        }
        let viewer = page.makeViewer()
        let host = DashboardAdvancedPage.makePinnedLogViewer(viewer)
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 650, height: 1200))
        let pageScroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 650, height: 760))
        pageScroll.automaticallyAdjustsContentInsets = false
        pageScroll.documentView = container
        let window = NSWindow(contentRect: pageScroll.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = pageScroll
        container.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: container.topAnchor),
            host.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: container.trailingAnchor)
        ])
        func layout() {
            container.layoutSubtreeIfNeeded()
            container.layoutSubtreeIfNeeded()
        }
        layout()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let list = try XCTUnwrap(table.enclosingScrollView)
        waitUntil { table.numberOfRows == 2 }
        func assertHeights(_ detail: CGFloat, line: UInt = #line) {
            let total = DashboardAdvancedPage.logViewerHeight(listHeight: 40, detailHeight: detail)
            XCTAssertEqual(viewer.intrinsicContentSize.height, total, accuracy: 0.5, line: line)
            XCTAssertEqual(host.frame.height, total, accuracy: 0.5, line: line)
            XCTAssertEqual(list.frame.height, 40, accuracy: 0.5, line: line)
        }
        layout()
        assertHeights(634)

        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        layout()
        let short = try XCTUnwrap(descendant(DashboardLogDetailDocument.self, in: viewer))
        let text = short.body
        let textContainer = try XCTUnwrap(text.textContainer)
        let manager = try XCTUnwrap(text.layoutManager)
        manager.ensureLayout(for: textContainer)
        XCTAssertLessThanOrEqual(manager.usedRect(for: textContainer).maxY, text.frame.height)
        XCTAssertEqual(text.string.split(separator: "\n").count, 6)
        let details = try XCTUnwrap(short.enclosingScrollView as? DashboardLogDetailScrollView)
        XCTAssertLessThan(short.frame.height, details.contentView.bounds.height)
        assertHeights(634)

        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        layout()
        let long = try XCTUnwrap(descendant(DashboardLogDetailDocument.self, in: viewer))
        let wideHeight = long.frame.height
        XCTAssertGreaterThan(wideHeight, 300)
        XCTAssertGreaterThan(wideHeight, details.contentView.bounds.height)
        details.contentView.scroll(to: NSPoint(x: 0, y: 100))
        XCTAssertEqual(details.contentView.bounds.minY, 100)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        table.selectRowIndexes(IndexSet(integer: 1), byExtendingSelection: false)
        XCTAssertEqual(details.contentView.bounds.minY, 0)
        assertHeights(634)

        window.setContentSize(NSSize(width: 470, height: 760))
        container.frame.size.width = 470
        layout()
        let resized = try XCTUnwrap(descendant(DashboardLogDetailDocument.self, in: viewer))
        XCTAssertGreaterThan(resized.frame.height, wideHeight)
        let narrowHeight = resized.frame.height
        assertHeights(634)
        viewer.needsLayout = true
        layout()
        XCTAssertEqual(resized.frame.height, narrowHeight)

        table.selectAll(nil)
        layout()
        XCTAssertNil(descendant(DashboardLogDetailDocument.self, in: viewer))
        assertHeights(634)
        table.deselectAll(nil)
        window.setContentSize(NSSize(width: 470, height: 600))
        layout()
        assertHeights(474)
        layout()
        assertHeights(474)
    }

    func testDetailPaneHeightUsesTheViewportAndMinimum() {
        XCTAssertEqual(DashboardAdvancedPage.logDetailPaneHeight(visibleHeight: 480, listHeight: 260), 134)
        XCTAssertEqual(DashboardAdvancedPage.logDetailPaneHeight(visibleHeight: 760, listHeight: 260), 414)
        XCTAssertEqual(DashboardAdvancedPage.logDetailPaneHeight(visibleHeight: 760, listHeight: 80), 594)
        XCTAssertEqual(DashboardAdvancedPage.logDetailPaneHeight(visibleHeight: 300, listHeight: 260), 120)
    }

    func testListHeightIncludesNoticesAndCapsVisibleRows() {
        XCTAssertEqual(DashboardLogsPage.listHeight(notices: 1, rows: 0, showsIcon: false), 92)
        XCTAssertEqual(DashboardLogsPage.listHeight(notices: 0, rows: 0, showsIcon: true), 96)
        XCTAssertEqual(DashboardLogsPage.listHeight(notices: 1, rows: 3, showsIcon: false), 80)
        XCTAssertEqual(DashboardLogsPage.listHeight(notices: 0, rows: 13, showsIcon: false), 260)
        XCTAssertEqual(DashboardLogsPage.listHeight(notices: 0, rows: 500, showsIcon: false), 260)
    }

    @MainActor
    func testTruncationMovesToToolbarWithoutMovingTheListOrExporting() throws {
        let rows = (0..<40).map { prefix + "Event \($0)" }
        let source = LiveLogSource(rows)
        var time: TimeInterval = 0
        var exports = 0
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true },
                                     exportOverride: { exports += 1 }, readSnapshot: source.read)
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 562)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let clip = try XCTUnwrap(table.enclosingScrollView?.contentView)
        let info = try XCTUnwrap(descendant(DashboardLogInfoBadge.self, in: viewer))
        let toolbar = try XCTUnwrap(info.superview)
        let count = try XCTUnwrap(toolbar.subviews.compactMap { $0 as? NSTextField }.first { !($0 is NSSearchField) })
        waitUntil { table.numberOfRows == 40 }
        viewer.layoutSubtreeIfNeeded()
        XCTAssertTrue(info.isHidden)
        XCTAssertEqual(count.frame.maxX, toolbar.bounds.maxX - 12, accuracy: 0.5)
        table.selectRowIndexes(IndexSet(integer: 12), byExtendingSelection: false)
        let y = table.rect(ofRow: 9).minY + 3
        clip.scroll(to: NSPoint(x: 0, y: y))
        source.set(rows + [prefix + "Appended"], truncated: true)
        time = 1
        postLogAppend()
        waitUntil { table.numberOfRows == 41 }
        viewer.layoutSubtreeIfNeeded()
        XCTAssertFalse(info.isHidden)
        XCTAssertEqual(clip.bounds.minY, y, accuracy: 0.5)
        XCTAssertEqual(table.selectedRow, 12)
        XCTAssertEqual(count.frame.maxX, info.frame.minX - 4, accuracy: 0.5)
        XCTAssertEqual(info.frame.size, NSSize(width: 16, height: 16))
        let hint = tr(.keyDashboardLogsPageRecentLimit, arguments: [
            SwitchLog.viewerEntryLimit.formatted(.number.locale(Locale(identifier: AppLanguage.resolved.resourceLocalization))),
            tr(.keyDashboardLogsPageExport)
        ])
        XCTAssertNil(info.toolTip)
        XCTAssertEqual(info.accessibilityLabel(), hint)
        XCTAssertEqual(info.accessibilityRole(), .staticText)
        XCTAssertFalse(info.acceptsFirstResponder)
        XCTAssertFalse((info as NSView) is NSControl)

        let relay = DashboardPreferencePageRelay()
        relay.onExportLog = { page.export() }
        let advanced = DashboardAdvancedPage().make(.init(relay: relay, logViewer: nil))
        let export = try XCTUnwrap(descendant(NSButton.self, in: advanced, where: {
            $0.action == #selector(DashboardPreferencePageRelay.exportLog(_:))
        }))
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: .zero, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
            if type == .leftMouseDown { info.mouseDown(with: event) }
            else { info.mouseUp(with: event) }
        }
        XCTAssertEqual(exports, 0)
        XCTAssertTrue(export.sendAction(export.action, to: export.target))
        XCTAssertEqual(exports, 1)

        source.set(rows + [prefix + "Appended"])
        time = 2
        postLogAppend()
        waitUntil { info.isHidden }
        viewer.layoutSubtreeIfNeeded()
        XCTAssertEqual(count.frame.maxX, toolbar.bounds.maxX - 12, accuracy: 0.5)
    }

    @MainActor
    func testInfoBadgeSchedulesAndDismissesSharedHoverTooltip() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 240),
                              styleMask: [.titled], backing: .buffered, defer: false)
        let scroll = NSScrollView(frame: window.contentView!.bounds)
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 480))
        scroll.documentView = document
        window.contentView = scroll
        let badge = DashboardLogInfoBadge(frame: NSRect(x: 10, y: 10, width: 16, height: 16))
        let probe = DiagnosticHintPopoverProbe()
        var reduceMotion = false
        var presenter: DashboardHoverTooltipPresenter?
        badge.makePresenter = { owner in
            let result = DashboardHoverTooltipPresenter(owner: owner, reduceMotion: { reduceMotion }, makePopover: { probe })
            presenter = result
            return result
        }
        badge.hint = "Diagnostic history hint"
        document.addSubview(badge)
        let hover = try XCTUnwrap(NSEvent.mouseEvent(with: .mouseMoved, location: .zero,
            modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil, eventNumber: 0, clickCount: 0, pressure: 0))

        badge.mouseEntered(with: hover)
        badge.mouseExited(with: hover)
        let delayElapsed = expectation(description: "hover delay elapsed")
        DispatchQueue.main.asyncAfter(deadline: .now() + DashboardTextTooltip.hoverDelay + 0.05) {
            delayElapsed.fulfill()
        }
        wait(for: [delayElapsed], timeout: 2)
        XCTAssertFalse(probe.isShown)

        badge.mouseEntered(with: hover)
        XCTAssertFalse(probe.isShown)
        waitUntil { probe.isShown }
        XCTAssertEqual(presenter?.isShown, true)
        XCTAssertTrue(probe.animates)
        XCTAssertEqual(probe.edge, .minY)
        let controller = try XCTUnwrap(probe.contentViewController as? DashboardTextTooltipViewController)
        XCTAssertNotNil(descendant(NSTextField.self, in: controller.view, where: { $0.stringValue == badge.hint }))
        badge.mouseDown(with: hover)
        badge.mouseUp(with: hover)
        XCTAssertTrue(probe.isShown)
        badge.mouseExited(with: hover)
        XCTAssertFalse(probe.isShown)
        XCTAssertEqual(probe.closeAnimation, false)

        reduceMotion = true
        badge.mouseEntered(with: hover)
        waitUntil { probe.isShown }
        XCTAssertFalse(probe.animates)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 20))
        XCTAssertFalse(probe.isShown)

        badge.mouseEntered(with: hover)
        waitUntil { probe.isShown }
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertFalse(probe.isShown)

        badge.mouseEntered(with: hover)
        waitUntil { probe.isShown }
        badge.isHidden = true
        XCTAssertFalse(probe.isShown)
        badge.isHidden = false

        badge.mouseEntered(with: hover)
        waitUntil { probe.isShown }
        badge.removeFromSuperview()
        XCTAssertFalse(probe.isShown)
    }

    @MainActor
    func testCompactFilterStatusGrowsWithLiveErrorsAndCanClearFilters() throws {
        let language = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = language }
        let lines = (0..<30).map { prefix + "Event \($0)" }
        let source = LiveLogSource(lines)
        source.set(lines, truncated: true)
        var time: TimeInterval = 0
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }, readSnapshot: source.read)
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 362)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let scroll = try XCTUnwrap(table.enclosingScrollView)
        let picker = try XCTUnwrap(descendant(NSPopUpButton.self, in: viewer))
        let search = try XCTUnwrap(descendant(NSSearchField.self, in: viewer))
        let clear = try XCTUnwrap(descendant(NSButton.self, in: viewer, where: { $0.title == tr(.keyDashboardLogsPageClearFilters) }))
        waitUntil { table.numberOfRows == 30 }

        picker.selectItem(at: 3)
        XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
        XCTAssertEqual(table.numberOfRows, 0)
        viewer.layoutSubtreeIfNeeded()
        XCTAssertEqual(scroll.frame.height, 72)
        XCTAssertEqual(viewer.intrinsicContentSize.height, DashboardAdvancedPage.logViewerHeight(listHeight: 72, detailHeight: nil))
        XCTAssertFalse(clear.isHidden)
        let stack = try XCTUnwrap(clear.superview)
        let center = scroll.convert(NSPoint(x: stack.bounds.midX, y: stack.bounds.midY), from: stack)
        XCTAssertEqual(center.y, 36, accuracy: 1)

        func error(_ index: Int) -> String {
            "[2026-11-28T14:51:41.995Z] [ERROR] [refresh] [session=pending] Error \(index)"
        }
        source.set(lines + [error(0)], truncated: true)
        time = 1
        postLogAppend()
        waitUntil { table.numberOfRows == 1 }
        XCTAssertEqual(scroll.frame.height, 20)
        XCTAssertLessThanOrEqual(table.rect(ofRow: 0).maxY, scroll.contentView.bounds.maxY)
        XCTAssertEqual(viewer.intrinsicContentSize.height, DashboardAdvancedPage.logViewerHeight(listHeight: 20, detailHeight: 240))
        XCTAssertTrue(clear.isHidden)

        source.set(lines + (0..<14).map(error), truncated: true)
        time = 2
        postLogAppend()
        waitUntil { table.numberOfRows == 14 }
        XCTAssertEqual(scroll.frame.height, 260)
        search.stringValue = "impossible"
        search.delegate?.controlTextDidChange?(Notification(name: NSControl.textDidChangeNotification, object: search))
        waitUntil { !clear.isHidden }
        clear.performClick(nil)
        XCTAssertEqual(picker.indexOfSelectedItem, 0)
        XCTAssertTrue(search.stringValue.isEmpty)
        XCTAssertTrue(page.followsTail)
        XCTAssertEqual(scroll.contentView.bounds.maxY, table.bounds.maxY, accuracy: 2)
        XCTAssertTrue(clear.isHidden)
    }

    @MainActor
    func testEmptyAndFailedSnapshotsUseCompactIconStatus() throws {
        for result: SwitchLog.ReadResult in [.empty, .failure("Read error with a diagnostic explanation")] {
            let page = DashboardLogsPage(visibility: { _ in true }) { result }
            let viewer = page.makeViewer()
            viewer.frame.size = NSSize(width: 620, height: 157)
            viewer.layoutSubtreeIfNeeded()
            let table = try XCTUnwrap(descendantTable(in: viewer))
            let scroll = try XCTUnwrap(table.enclosingScrollView)
            let label = result == .empty ? tr(.keyDashboardLogsPageNoLogsYet) : "Read error with a diagnostic explanation"
            waitUntil { self.descendant(NSTextField.self, in: viewer, where: { $0.stringValue == label }) != nil }
            XCTAssertEqual(scroll.frame.height, 96)
            XCTAssertEqual(viewer.intrinsicContentSize.height, 157)
            let clear = try XCTUnwrap(descendant(NSButton.self, in: viewer, where: { $0.title == tr(.keyDashboardLogsPageClearFilters) }))
            XCTAssertTrue(clear.isHidden)
            let status = try XCTUnwrap(descendant(NSTextField.self, in: viewer, where: { $0.stringValue == label }))
            XCTAssertEqual(status.maximumNumberOfLines, 2)
            if result != .empty { XCTAssertEqual(status.toolTip, label) }
        }
    }

    func testRecentReaderCapsCompleteLinesAndFillsFromLatestArchive() throws {
        try withLogDirectory { directory in
            let rows = (0..<3000).map { prefix + "Event \($0)" }
            func check(_ expected: [String], truncated: Bool) throws {
                guard case let .data(text, actual, warnings) = SwitchLog.readRecentEntries() else {
                    return XCTFail("Expected recent rows")
                }
                XCTAssertEqual(text.components(separatedBy: "\n"), expected)
                XCTAssertEqual(actual, truncated)
                XCTAssertTrue(warnings.isEmpty)
            }
            try rows.joined(separator: "\n").write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)
            try check(Array(rows.suffix(1000)), truncated: true)
            try rows.prefix(800).joined(separator: "\n").write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)
            try check(Array(rows.prefix(800)), truncated: false)
            try rows.prefix(2700).joined(separator: "\n").write(to: directory.appendingPathComponent("debug-001.log"), atomically: true, encoding: .utf8)
            try rows.suffix(300).joined(separator: "\n").write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)
            try check(Array(rows.suffix(1000)), truncated: true)
        }
    }

    func testOversizedTerminatedRecordReportsPreviewWarning() throws {
        try withLogDirectory { _ in
            let row = prefix + String(repeating: "x", count: 3 * 1024 * 1024) + "\n"
            try row.write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)
            guard case let .failure(message) = SwitchLog.readRecentEntries() else {
                return XCTFail("Expected an oversized-record warning")
            }
            XCTAssertTrue(message.contains("超过预览限制"))
        }
    }

    func testHistoryRechecksLimitAfterPruningAnArchive() throws {
        try withLogDirectory { directory in
            let path = directory.appendingPathComponent("debug-001.log")
            try (prefix + "old\n").write(to: path, atomically: true, encoding: .utf8)
            let rows = (0..<1000).map { prefix + "current \($0)\n" }
            try rows.joined().write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)
            let filter = DashboardLogFilter(minimumLevel: .debug)
            let initial = try XCTUnwrap(SwitchLog.searchHistory(filter: filter, cancel: { false }))
            XCTAssertTrue(initial.limited)
            try FileManager.default.removeItem(at: path)
            let updated = try XCTUnwrap(SwitchLog.searchHistory(filter: filter, continuing: initial, cancel: { false }))
            let full = try XCTUnwrap(SwitchLog.searchHistory(filter: filter, cancel: { false }))
            XCTAssertEqual(updated.lines, full.lines)
            XCTAssertEqual(updated.limited, full.limited)
            XCTAssertFalse(updated.limited)
        }
    }

    func testHistorySkipsUnreadableArchiveAndReadsOnlyNewBytesUntilRecovery() throws {
        try withLogDirectory { directory in
            let archive = directory.appendingPathComponent("debug-001.log")
            let older = prefix + "older\n"
            try older.write(to: archive, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: archive.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.path) }
            let current = prefix + "current\n"
            try current.write(to: SwitchLog.fileURL, atomically: false, encoding: .utf8)
            let filter = DashboardLogFilter(minimumLevel: .debug)
            let initial = try XCTUnwrap(SwitchLog.searchHistory(filter: filter, cancel: { false }))
            XCTAssertEqual(initial.warnings, [archive.lastPathComponent])
            XCTAssertEqual(initial.lines, [String(current.dropLast())])
            let appended = prefix + "appended\n"
            let handle = try FileHandle(forWritingTo: SwitchLog.fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: Data(appended.utf8))
            let next = try XCTUnwrap(SwitchLog.searchHistory(filter: filter, continuing: initial, cancel: { false }))
            XCTAssertEqual(next.warnings, initial.warnings)
            XCTAssertEqual(next.bytesRead, appended.utf8.count)
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: archive.path)
            let recovered = try XCTUnwrap(SwitchLog.searchHistory(filter: filter, continuing: next, cancel: { false }))
            XCTAssertTrue(recovered.warnings.isEmpty)
            XCTAssertEqual(recovered.lines, [older, current, appended].map { String($0.dropLast()) })
        }
    }

    func testHistoryScanDoesNotHoldFileLockWhileReading() throws {
        try withLogDirectory { _ in
            let row = prefix + String(repeating: "x", count: 100) + "\n"
            try String(repeating: row, count: 12_000).write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)
            let writerFinished = DispatchSemaphore(value: 0)
            var checks = 0
            var writeResult: DispatchTimeoutResult?
            let result = SwitchLog.searchHistory(filter: .init(minimumLevel: .error), cancel: {
                checks += 1
                if checks == 3 {
                    DispatchQueue.global().async {
                        SwitchLog.write("Concurrent fixture")
                        _ = SwitchLog.readRecentEntries()
                        writerFinished.signal()
                    }
                    writeResult = writerFinished.wait(timeout: .now() + .milliseconds(50))
                }
                return false
            })
            if writeResult == .timedOut { _ = writerFinished.wait(timeout: .now() + 3) }
            XCTAssertNotNil(result)
            XCTAssertEqual(writeResult, .success)
            XCTAssertTrue(try String(contentsOf: SwitchLog.fileURL, encoding: .utf8).contains("Concurrent fixture"))
        }
    }

    @MainActor
    func testLogDetailsRelocalizeWithoutChangingSelection() throws {
        let previous = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previous }
        let row = prefix + "Entry"
        let page = DashboardLogsPage(visibility: { _ in true }) { .data(row, truncated: false, warnings: []) }
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 322)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        waitUntil { table.numberOfRows == 1 }
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        AppLanguage.selected = .simplifiedChinese
        XCTAssertIdentical(page.makeViewer(), viewer)
        XCTAssertEqual(table.selectedRow, 0)
        let detail = try XCTUnwrap(descendant(DashboardLogDetailDocument.self, in: viewer))
        let metadata = try XCTUnwrap(detail.subviews.last as? NSTextView)
        XCTAssertTrue(metadata.string.contains(tr(.keyDashboardLogsPageSession)))
        XCTAssertFalse(metadata.string.contains("Session"))
        table.deselectAll(nil)
        AppLanguage.selected = .english
        _ = page.makeViewer()
        XCTAssertNotNil(descendant(NSTextField.self, in: viewer, where: {
            !$0.isHidden && $0.stringValue == tr(.keyDashboardLogsPageSelectEntry)
        }))
    }

    func testUnicodeHistorySearchFindsMatchesInFiftyFiveMiB() throws {
        try withLogDirectory { directory in
            let row = prefix + String(repeating: "a", count: 100) + "\n"
            let archive = String(repeating: row, count: 5 * 1024 * 1024 / row.utf8.count)
            let match = "[2026-11-28T14:51:41.995Z] [DEBUG] [分类] [session=pending] 余额 エラー ログ 오류 ошибка über erreur é ： “"
            for index in 0..<11 {
                let target = index == 10 ? SwitchLog.fileURL : directory.appendingPathComponent("debug-\(100 + index).log")
                try (archive + (index == 0 ? match + "\n" : "")).write(to: target, atomically: true, encoding: .utf8)
            }
            let optimized = !_isDebugAssertConfiguration()
            let queries = optimized
                ? ["余额", "エラー", "ログ", "오류", "ошибка", "über", "erreur é", "：", "“", "category:分类"]
                : ["余额", "category:分类"]
            for query in queries {
                let start = ProcessInfo.processInfo.systemUptime
                let result = try XCTUnwrap(SwitchLog.searchHistory(filter: .init(query: query), cancel: { false }))
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                XCTAssertEqual(result.lines, [match], query)
                XCTAssertGreaterThan(result.bytesRead, 55_000_000, query)
                if optimized { XCTAssertLessThan(elapsed, 0.5, query) }
                print("Diagnostic history scan for \(query): \(result.bytesRead) bytes, \(elapsed) seconds")
            }
        }
    }

    @MainActor
    func testCompactLogListHasNoVerticalInsetWhenSelectingFirstEntry() throws {
        let rows = (0..<4).map { prefix + "Event \($0)" }
        let page = DashboardLogsPage(visibility: { _ in true }) { .data(rows.joined(separator: "\n"), truncated: false, warnings: []) }
        let viewer = page.makeViewer()
        viewer.frame.size = NSSize(width: 620, height: 382)
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let clip = try XCTUnwrap(table.enclosingScrollView?.contentView)
        waitUntil { table.numberOfRows == 4 }
        XCTAssertEqual(table.style, .plain)
        XCTAssertEqual(table.frame.height, 80)
        XCTAssertEqual(table.rect(ofRow: 0).minY, 0)
        XCTAssertEqual(clip.bounds.minY, 0)
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        table.scrollRowToVisible(0)
        XCTAssertEqual(clip.bounds.minY, 0)
        XCTAssertEqual(table.rect(ofRow: 3).maxY, clip.bounds.maxY)
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let labels = try XCTUnwrap(cell.subviews.first).subviews.compactMap { $0 as? NSTextField }
        let date = try XCTUnwrap(labels.first)
        let message = try XCTUnwrap(labels.last)
        XCTAssertEqual(table.convert(date.bounds, from: date).minX, 26)
        XCTAssertEqual(table.convert(message.bounds, from: message).maxX, table.bounds.width - 26, accuracy: 0.5)
    }

    func testHistoryFindsOlderErrorsAndContinuesAcrossRotation() throws {
        try withLogDirectory { directory in
            let warning = "[2026-11-28T14:51:41.995Z] [ERROR] [refresh] [session=pending] "
            let errors = (0..<3).map { warning + "Error \($0) Straße" }
            let archive = directory.appendingPathComponent("debug-001.log")
            try (errors.joined(separator: "\n") + "\n").write(to: archive, atomically: true, encoding: .utf8)
            for number in 2...10 {
                try (prefix + "Debug\n").write(to: directory.appendingPathComponent("debug-\(number + 100).log"), atomically: true, encoding: .utf8)
            }
            let current = prefix + "Current\n"
            try current.write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)
            let filter = DashboardLogFilter(minimumLevel: .error)
            let initial = try XCTUnwrap(SwitchLog.searchHistory(filter: filter, cancel: { false }))
            XCTAssertEqual(initial.lines, errors)
            XCTAssertFalse(initial.limited)
            XCTAssertNotNil(initial.scannedFrom)

            let more = (3..<6).map { warning + "Error \($0)" }
            let appended = more.joined(separator: "\n") + "\n"
            try (current + appended).write(to: SwitchLog.fileURL, atomically: false, encoding: .utf8)
            let next = try XCTUnwrap(SwitchLog.searchHistory(filter: filter, continuing: initial, cancel: { false }))
            XCTAssertEqual(next.lines, errors + more)
            XCTAssertEqual(next.bytesRead, appended.utf8.count)

            try FileManager.default.moveItem(at: SwitchLog.fileURL, to: directory.appendingPathComponent("debug-999.log"))
            let rotated = warning + "After rotation\n"
            try rotated.write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)
            let afterRotation = try XCTUnwrap(SwitchLog.searchHistory(filter: filter, continuing: next, cancel: { false }))
            XCTAssertEqual(afterRotation.lines, errors + more + [String(rotated.dropLast())])
            XCTAssertEqual(afterRotation.bytesRead, rotated.utf8.count)

            let textFilter = DashboardLogFilter(query: "category:REFRESH Straße")
            let full = DashboardLogEntry.parse((errors + more + [rotated]).joined(separator: "\n"))
            XCTAssertEqual(SwitchLog.searchHistory(filter: textFilter, cancel: { false })?.lines,
                           full.filter(textFilter.matches).map(\.rawLine))
            var checks = 0
            XCTAssertNil(SwitchLog.searchHistory(filter: filter, cancel: {
                checks += 1
                return checks == 3
            }))
        }
    }

    func testHistoryStopsAfterNewestMatchesWithoutReadingOlderArchives() throws {
        try withLogDirectory { directory in
            let archive = directory.appendingPathComponent("debug-001.log")
            try (prefix + "Old archive\n").write(to: archive, atomically: true, encoding: .utf8)
            let rows = (0..<1050).map { prefix + "Match \($0)" }
            let current = rows.joined(separator: "\n")
            try current.write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)
            let result = try XCTUnwrap(SwitchLog.searchHistory(filter: .init(query: "MATCH"), cancel: { false }))
            XCTAssertEqual(result.lines, Array(rows.suffix(1000)))
            XCTAssertTrue(result.limited)
            XCTAssertEqual(result.bytesRead, current.utf8.count)
        }
    }

    @MainActor
    func testViewerSwitchesBetweenTailAndRetainedHistory() throws {
        try withLogDirectory { directory in
            let locale = AppLanguage.selected
            AppLanguage.selected = .english
            defer { AppLanguage.selected = locale }
            let current = (0..<1010).map { prefix + "Current \($0)" }
            let historical = "[2026-11-28T14:51:41.995Z] [ERROR] [refresh] [session=pending] Older error"
            try historical.write(to: directory.appendingPathComponent("debug-001.log"), atomically: true, encoding: .utf8)
            try current.joined(separator: "\n").write(to: SwitchLog.fileURL, atomically: true, encoding: .utf8)

            let page = DashboardLogsPage(visibility: { _ in true })
            let viewer = page.makeViewer()
            viewer.frame.size = NSSize(width: 620, height: 562)
            viewer.layoutSubtreeIfNeeded()
            let table = try XCTUnwrap(descendantTable(in: viewer))
            let picker = try XCTUnwrap(descendant(NSPopUpButton.self, in: viewer))
            let hint = try XCTUnwrap(descendant(DashboardLogInfoBadge.self, in: viewer))
            let count = try XCTUnwrap(hint.superview?.subviews.compactMap { $0 as? NSTextField }
                .first { !($0 is NSSearchField) })
            waitUntil { table.numberOfRows == 1000 }
            XCTAssertEqual(count.stringValue, "Latest \(1000.formatted()) entries")

            picker.selectItem(at: 3)
            XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
            waitUntil { table.numberOfRows == 1 }
            XCTAssertEqual(count.stringValue, "Entries found: 1")
            XCTAssertTrue(hint.accessibilityLabel()?.contains("Searched all retained logs") == true)

            picker.selectItem(at: 0)
            XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
            waitUntil { table.numberOfRows == 1000 }
            XCTAssertEqual(count.stringValue, "Latest \(1000.formatted()) entries")
            XCTAssertTrue(page.followsTail)
        }
    }

    private func withLogDirectory(_ body: (URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        SwitchLog.setTestingDirectory(directory)
        defer {
            SwitchLog.setTestingDirectory(nil)
            try? FileManager.default.removeItem(at: directory)
        }
        try body(directory)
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

private final class DiagnosticHintPopoverProbe: NSPopover {
    private var showing = false
    private var controller: NSViewController?
    private var size = NSSize.zero
    private(set) var edge: NSRectEdge?
    private(set) var closeAnimation: Bool?
    override var isShown: Bool { showing }
    override var contentViewController: NSViewController? {
        get { controller }
        set { controller = newValue }
    }
    override var contentSize: NSSize {
        get { size }
        set { size = newValue }
    }
    override func show(relativeTo positioningRect: NSRect, of positioningView: NSView, preferredEdge: NSRectEdge) {
        edge = preferredEdge
        showing = true
    }
    override func close() {
        closeAnimation = animates
        showing = false
    }
}
