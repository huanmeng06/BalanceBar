import XCTest
@testable import BalanceBar

final class DashboardLogFilterTests: XCTestCase {
    private let entries = DashboardLogEntry.parse("""
        partial
        [2026-11-28T14:51:41.995Z] [DEBUG] [refresh] [session=pending] started
        [2026-11-28T14:51:41.995Z] [INFO] [refresh.transport] [session=pending] request timeout; detail=slow
        [2026-11-28T14:51:41.995Z] [WARN] [refresh] [session=pending] slow; detail=TIMEOUT
        [2026-11-28T14:51:41.995Z] [ERROR] [switch] [session=pending] timeout
        """)

    func testLevelThresholds() {
        for (minimum, expected) in [
            (nil, [0, 1, 2, 3, 4]), (.info, [2, 3, 4]), (.warning, [3, 4]), (.error, [4])
        ] as [(DashboardLogEntry.Level?, [Int])] {
            let filter = DashboardLogFilter(minimumLevel: minimum)
            XCTAssertEqual(entries.filter(filter.matches).map(\.id), expected)
        }
    }

    func testKeywordMatchesRawLineWithoutCaseSensitivity() {
        XCTAssertEqual(entries.filter(DashboardLogFilter(query: "TiMeOuT").matches).map(\.id), [2, 3, 4])
        XCTAssertEqual(entries.filter(DashboardLogFilter(query: "session=PENDING").matches).map(\.id), [1, 2, 3, 4])
    }

    func testCategoryPrefixAndKeywordAreCombined() {
        XCTAssertEqual(entries.filter(DashboardLogFilter(query: "category:REFRESH").matches).map(\.id), [1, 2, 3])
        XCTAssertEqual(entries.filter(DashboardLogFilter(query: "category:refresh timeout").matches).map(\.id), [2, 3])
        XCTAssertTrue(entries.filter(DashboardLogFilter(query: "category:transport").matches).isEmpty)
    }

    func testUnicodePrefilterPreservesCaseFoldingAndCanonicalEquivalence() throws {
        for (query, message) in [("K", "k"), ("余额", "余额"), ("café", "cafe\u{301}"), ("STRASSE", "Straße")] {
            let raw = "[2026-11-28T14:51:41.995Z] [INFO] [refresh] [session=pending] " + message
            let entry = try XCTUnwrap(DashboardLogEntry.parse(raw).first)
            let filter = DashboardLogFilter(query: query)
            XCTAssertTrue(filter.matches(entry), query)
            XCTAssertTrue(Data(raw.utf8).withUnsafeBytes { filter.mayMatch($0[...]) }, query)
        }
    }

    func testNonASCIISearchTermsRejectImpossibleASCIIRecords() {
        let raw = "plain ASCII log"
        for query in ["余额", "エラー", "ログ", "오류", "ошибка", "über", "erreur é", "：", "“",
                      "category:分类", "category:refresh 余额"] {
            let filter = DashboardLogFilter(query: query)
            XCTAssertFalse(Data(raw.utf8).withUnsafeBytes { filter.mayMatch($0[...]) }, query)
        }
    }

    func testUnicodeCategoryPreservesASCIIMatchesAndConservativeExceptions() {
        let raw = "[2026-11-28T14:51:41.995Z] [INFO] [kelvin] [session=pending] ready"
        let filter = DashboardLogFilter(query: "category:Kelvin")
        XCTAssertTrue(DashboardLogEntry.parse(raw).contains(where: filter.matches))
        for candidate in [filter, .init(query: "x\u{0345}"), .init(query: "category:x\u{1E9A}")] {
            XCTAssertTrue(Data(raw.utf8).withUnsafeBytes { candidate.mayMatch($0[...]) })
        }
    }

    func testHighlightsRepeatedKeywordsInMessageCategoryAndFieldValues() throws {
        let entry = try XCTUnwrap(DashboardLogEntry.parse(
            "[2026-11-28T14:51:41.995Z] [WARN] [refresh.timeout] [session=pending] Timeout then TIMEOUT; reason=timeout"
        ).first)
        let filter = DashboardLogFilter(query: "category:refresh timeout")
        for (text, expected) in [
            (entry.message, ["Timeout", "TIMEOUT"]), (entry.category, ["timeout"]), (entry.fields[0].value, ["timeout"])
        ] {
            XCTAssertEqual(filter.highlightRanges(in: text).map { String(text[$0]) }, expected)
            XCTAssertTrue(DashboardLogFilter(query: "category:refresh").highlightRanges(in: text).isEmpty)
        }
    }
}
