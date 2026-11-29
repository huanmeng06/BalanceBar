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
        let fields = panel.subviews.compactMap { $0 as? NSTextField }
        XCTAssertEqual(fields.count, 2)
        for field in fields {
            let textCell = try XCTUnwrap(field.cell)
            textCell.backgroundStyle = .emphasized
            XCTAssertEqual(textCell.backgroundStyle, .normal)
        }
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
        XCTAssertEqual(frames.rows[1].keyFrame?.minY, frames.rows[1].valueFrame.minY)
        XCTAssertEqual(frames.rows[1].valueFrame.minX, 10 + frames.keyWidth + 12)
        XCTAssertGreaterThan(frames.rows[2].valueFrame.height, 15)
        XCTAssertEqual(frames.height, frames.rows.reduce(6 + 5 + 6 + 2 + 5 + 4) { $0 + $1.valueFrame.height })

        let entry = try XCTUnwrap(DashboardLogEntry.parse(prefix + "Ready").first)
        let cell = DashboardLogCellView()
        cell.configure(entry: entry, timestamp: "14:51:41.995", layout: layout, filter: DashboardLogFilter(),
                       expandable: true, expanded: true, details: details, animate: false, toggle: {})
        let panel = try XCTUnwrap(cell.subviews.last)
        XCTAssertEqual(panel.frame.size.height, frames.height)
        let expected = frames.rows.flatMap { [$0.keyFrame, $0.valueFrame].compactMap { $0 } }
        XCTAssertEqual(panel.subviews.map(\.frame), expected)
        let keyField = try XCTUnwrap(panel.subviews.compactMap { $0 as? NSTextField }.first { $0.stringValue == longKey })
        XCTAssertLessThanOrEqual(keyField.intrinsicContentSize.width, keyField.frame.width)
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
        let meta = try XCTUnwrap(withSession.subviews.last as? NSTextField)
        let local = String(meta.stringValue.split(separator: " · ")[0])
        XCTAssertEqual(meta.stringValue, "\(local) · UTC 14:51:41.995Z · Session AE7E62F9")
        XCTAssertEqual(meta.toolTip, """
            Local time \(local)
            UTC 2026-11-28T14:51:41.995Z
            Session AE7E62F9-DE4F-4DAF-9221-0DA1DC1F5322
            """)
        XCTAssertEqual(withSession.subviews.filter { $0 is NSBox }.count, 1)
        XCTAssertEqual(withoutSession.subviews.count, 2)
        XCTAssertTrue(withoutSession.subviews.allSatisfy { $0 is NSTextField })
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
        let button = try XCTUnwrap(descendant(NSButton.self, in: viewer, where: { $0.imagePosition == .imageLeading }))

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

        let point = NSPoint(x: 0, y: table.rect(ofRow: 14).minY + 3)
        scroll.contentView.scroll(to: point)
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

        scroll.contentView.scroll(to: NSPoint(x: 0, y: table.bounds.maxY - scroll.contentView.bounds.height))
        waitUntil { button.isHidden }
        XCTAssertEqual(scroll.contentView.bounds.maxY, table.bounds.maxY, accuracy: 2)
    }

    @MainActor
    func testLiveRefreshWaitsForDetailEditorAndPreservesItsTextAttributes() throws {
        let source = LiveLogSource([prefix + "Ready; reason=timeout"])
        var time: TimeInterval = 0
        let page = DashboardLogsPage(now: { time }, visibility: { _ in true }, readSnapshot: source.read)
        let viewer = page.makeViewer()
        let window = DashboardSearchWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 320),
                                           styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = viewer
        viewer.layoutSubtreeIfNeeded()
        let table = try XCTUnwrap(descendantTable(in: viewer))
        let button = try XCTUnwrap(descendant(NSButton.self, in: viewer, where: { $0.imagePosition == .imageLeading }))
        waitUntil { table.numberOfRows == 1 }
        table.selectAll(nil)
        let expand = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: " ", charactersIgnoringModifiers: " ",
            isARepeat: false, keyCode: 49))
        table.keyDown(with: expand)
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: 0, makeIfNecessary: true))
        let fields = try XCTUnwrap(cell.subviews.last).subviews.compactMap { $0 as? NSTextField }.filter(\.isSelectable)
        XCTAssertEqual(fields.count, 2)
        for field in fields {
            XCTAssertTrue(window.makeFirstResponder(field))
            field.selectText(nil)
            let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
            let storage = try XCTUnwrap(editor.textStorage)
            XCTAssertEqual(storage.string, field.stringValue)
            let expected = field.attributedStringValue.attributes(at: 0, effectiveRange: nil)
            storage.enumerateAttributes(in: NSRange(location: 0, length: storage.length)) { attrs, _, _ in
                XCTAssertEqual(attrs[.font] as? NSFont, .monospacedSystemFont(ofSize: 11, weight: .regular))
                XCTAssertEqual(attrs[.foregroundColor] as? NSColor, expected[.foregroundColor] as? NSColor)
                XCTAssertEqual(attrs[.baselineOffset] as? NSNumber, expected[.baselineOffset] as? NSNumber)
                XCTAssertEqual((attrs[.paragraphStyle] as? NSParagraphStyle)?.minimumLineHeight, 15)
                XCTAssertEqual((attrs[.paragraphStyle] as? NSParagraphStyle)?.maximumLineHeight, 15)
            }
        }
        let activeField = try XCTUnwrap(fields.last)
        let editor = try XCTUnwrap(activeField.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 0, length: 5))
        source.set([prefix + "Ready; reason=timeout", prefix + "New entry"])
        time = 1
        postLogAppend()
        waitUntil { !button.isHidden }
        XCTAssertEqual(table.numberOfRows, 1)
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 5))
        XCTAssertTrue(window.makeFirstResponder(table))
        waitUntil { table.numberOfRows == 2 && button.isHidden }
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
            let bounds = panel.bounds
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(bounds.width * 2),
                pixelsHigh: Int(bounds.height * 2), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = bounds.size
            panel.cacheDisplay(in: bounds, to: bitmap)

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
