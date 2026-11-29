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

    func testRefreshRestoresDuplicateOccurrencesWithoutKeepingTrimmedRecords() {
        let previous = DashboardLogEntry.parse("duplicate\ntrimmed\nduplicate\nkeep")
        let current = DashboardLogEntry.parse("duplicate\nkeep\nappended")
        XCTAssertEqual(DashboardLogEntry.restoredIDs([0, 1, 3], from: previous, to: current), [1])
        XCTAssertEqual(DashboardLogEntry.restoredIDs([2, 3], from: previous, to: current), [0, 1])
    }

    @MainActor
    func testViewerRestoresSelectionAndExpansionAcrossRefresh() throws {
        let first = prefix + "first; key=one"
        let second = prefix + "second; key=two"
        let third = prefix + "third; key=three"
        let source = NSLock()
        var snapshots = [first + "\n" + second, second + "\n" + third]
        let page = DashboardLogsPage {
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

        page.refresh()
        let restored = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in
            table.selectedRowIndexes == IndexSet(integer: 0)
        }, object: nil)
        wait(for: [restored], timeout: 3)
        XCTAssertGreaterThan(table.rect(ofRow: 0).height, 20)
        XCTAssertEqual(table.rect(ofRow: 1).height, 20)
    }

    @MainActor
    func testViewerFiltersEntriesAndExcludesNoticesFromSelection() throws {
        let text = """
            \(prefix)starting
            [2026-11-28T14:51:41.995Z] [WARN] [refresh.transport] [session=pending] request timeout; reason=timeout
            [2026-11-28T14:51:41.995Z] [ERROR] [switch] [session=pending] request timeout
            """
        let page = DashboardLogsPage { .data(text, truncated: true, warnings: ["Example warning"]) }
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
        let page = DashboardLogsPage { .data(text, truncated: false, warnings: []) }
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
        XCTAssertEqual(frames.height, frames.rows.reduce(16 + 6 + 2 + 6 + 6) { $0 + $1.valueFrame.height })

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
        let page = DashboardLogsPage { .data(raw + "\n" + missing, truncated: false, warnings: []) }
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

    private func descendantTable(in view: NSView) -> NSTableView? {
        descendant(NSTableView.self, in: view)
    }

    private func descendant<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        if let match = view as? View { return match }
        return view.subviews.lazy.compactMap { self.descendant(type, in: $0) }.first
    }
}
