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

    private func descendantTable(in view: NSView) -> NSTableView? {
        descendant(NSTableView.self, in: view)
    }

    private func descendant<View: NSView>(_ type: View.Type, in view: NSView) -> View? {
        if let match = view as? View { return match }
        return view.subviews.lazy.compactMap { self.descendant(type, in: $0) }.first
    }
}
