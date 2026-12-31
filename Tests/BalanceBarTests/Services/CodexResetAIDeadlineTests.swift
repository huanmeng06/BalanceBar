import Foundation
import XCTest
@testable import BalanceBar

/// Issue #773. Payloads are the two public responses captured on 2026-12-27, trimmed to the
/// fields the app reads plus the ones it must ignore.
enum CodexResetAIDeadlineFixture {
    static let postID = "2136995950824673692"
    static let text = "Plus reset got a bit stuck, but done now. Tomorrow there is another one to celebrate the holidays. Lands by 4pm PST. https://t.co/kNRVie2zPr"
    /// Issue #787: the website cuts `summary` at 200 characters. Blank lines leave fewer than
    /// 200 once collapsed.
    static let longText = "Happy holidays!\n\n" + String(repeating: "Thanks for building with us. ", count: 8)
        + "\n\nReset lands tomorrow by 4pm PST"
    static let deadline = date("2026-12-28T00:00:00Z")
    /// After the service result's own `valid_until` (20:32:08Z).
    static let now = date("2026-12-27T22:00:00Z")

    static func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    /// Cuts by Unicode scalar, so the cut may fall inside a composed character.
    static func summary(of text: String, length: Int = 200) -> String {
        String(String.UnicodeScalarView(text.unicodeScalars.prefix(length)))
    }

    static func forecast(postID: String? = postID, text: String = text, window: [String: Any]? = nil,
                         signal: Bool = true) -> Data {
        var official: [String: Any] = [
            "summary": text, "at": "2026-12-27T01:21:52.000Z", "kind": "signal",
            "score": ["band": "promise", "base": 83, "modifiers": [String](), "value": 83] as [String: Any],
            "signal_type": "promise", "signal_tier": "likely", "window": window as Any? ?? NSNull()
        ]
        official["tweet_id"] = postID
        return json(["mode": "announced", "updated_at": "2026-12-27T20:24:49.263Z", "confidence": "medium",
            "probabilities": ["rounded_24h": 10, "rounded_48h": 19, "commitment": 0.83, "signal_percent": 83],
            "official_signal": signal ? official as Any : NSNull()])
    }

    static func service(schema: Any = 1, status: String = "deadline", kind: String = "explicit_deadline",
                        postID: String = postID, text: String = text,
                        deadline: String? = "2026-12-28T00:00:00Z") -> Data {
        json(["schema_version": schema, "generated_at": "2026-12-27T20:02:08Z",
            "last_verified_at": "2026-12-27T20:02:08Z", "valid_until": "2026-12-27T20:32:08Z",
            "status": status, "source": "https://codex-reset.com/", "diagnostics": ["ai_cached"],
            "signal": ["post_id": postID, "text": text, "published_at": "2026-12-27T01:21:52Z",
                "context_complete": true, "conversation_id": postID, "parent": NSNull()] as [String: Any],
            "observation": ["kind": kind, "deadline_at": deadline as Any? ?? NSNull(), "evidence": "Lands by 4pm PST",
                "method": "ai_interpreted", "diagnostic": "validated",
                "timezone_policy": "pacific-local-v1"] as [String: Any]])
    }

    static let serviceUncertain = service(status: "uncertain", kind: "uncertain", deadline: nil)
    static let serviceError = json(["schema_version": 1, "generated_at": "2026-12-27T21:00:00Z",
        "last_verified_at": NSNull(), "valid_until": "2026-12-27T21:00:00Z", "status": "error",
        "source": "https://codex-reset.com/", "signal": NSNull(), "diagnostics": ["upstream_failed"],
        "observation": ["kind": "uncertain", "deadline_at": NSNull(), "evidence": NSNull(), "method": NSNull(),
            "diagnostic": "upstream_failed", "timezone_policy": "pacific-local-v1"] as [String: Any]])

    /// A saved file that still decodes, with one deadline field replaced.
    static func damage(_ field: String, to value: Any, in saved: Data) throws -> Data {
        var file = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        var deadline = try XCTUnwrap(file["deadline"] as? [String: Any])
        XCTAssertNotNil(deadline[field])
        deadline[field] = value
        file["deadline"] = deadline
        return try JSONSerialization.data(withJSONObject: file)
    }

    private static func json(_ object: [String: Any]) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }
}

final class CodexResetAIDeadlineTests: XCTestCase {
    private typealias Fixture = CodexResetAIDeadlineFixture
    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private var fileURL: URL { directory.appendingPathComponent("codex-reset-ai-deadline.json") }
    private var store: CodexResetAIDeadlineStore { CodexResetAIDeadlineStore(fileURL: fileURL) }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func resolve(forecast: Data = Fixture.forecast(), service: Data) -> CodexResetForecast {
        let parsed = CodexResetForecastParser.parse(data: forecast, now: Fixture.now)
        guard let deadline = CodexResetAIDeadline.parse(data: service) else { return parsed }
        return parsed.applyingAIDeadline(deadline)
    }

    func testCapturedPayloadsShowWindowDeadlineCountdownAfterValidUntil() throws {
        let plain = CodexResetForecastParser.parse(data: Fixture.forecast(), now: Fixture.now)
        XCTAssertNil(plain.officialSignal?.targetAt)
        XCTAssertEqual(plain.officialHintText(language: .simplifiedChinese),
            tr(.keyCodexBankedResetOfficialHintNoTime, language: .simplifiedChinese))

        let result = resolve(service: Fixture.service())
        let signal = try XCTUnwrap(result.officialSignal)
        XCTAssertEqual(signal.targetAt, Fixture.deadline)
        XCTAssertEqual(signal.windowKind, .deadline)
        XCTAssertTrue(result.isOfficialWindowDeadlineCountdown)
        XCTAssertTrue(result.showsOfficialWindowDeadlineProgress)
        XCTAssertEqual(result.remainingCountdownMinutes(now: Fixture.now), 120)
        XCTAssertFalse(result.isOfficialResetConfirmed)

        // Only the time fields differ from today's result.
        XCTAssertEqual(signal.probability, .percent(83))
        XCTAssertEqual(signal.episodeKey, plain.officialSignal?.episodeKey)
        XCTAssertEqual(signal.publishedAt, plain.officialSignal?.publishedAt)
        XCTAssertEqual(result.probability24h, plain.probability24h)
        XCTAssertEqual(result.probability48h, plain.probability48h)
        XCTAssertEqual(result.officialResetObservation, plain.officialResetObservation)
    }

    func testUnusableServiceResultsLeaveForecastUnchanged() {
        let plain = CodexResetForecastParser.parse(data: Fixture.forecast(), now: Fixture.now)
        let rejected: [(String, Data)] = [
            ("other post", Fixture.service(postID: "2136995950824673693")),
            ("other text", Fixture.service(text: Fixture.text.replacingOccurrences(of: "4pm", with: "5pm"))),
            ("case edit", Fixture.service(text: Fixture.text.lowercased())),
            ("uncertain", Fixture.serviceUncertain),
            ("error", Fixture.serviceError),
            ("status and kind disagree", Fixture.service(kind: "approximate_window")),
            ("uncertain with a time", Fixture.service(status: "uncertain")),
            ("unknown version", Fixture.service(schema: 2)),
            ("text version", Fixture.service(schema: "1")),
            ("missing time", Fixture.service(deadline: nil)),
            ("bad time", Fixture.service(deadline: "tomorrow")),
            ("time before the post", Fixture.service(deadline: "2026-12-27T01:21:51Z")),
            ("time equal to the post", Fixture.service(deadline: "2026-12-27T01:21:52Z")),
            ("not JSON", Data("<html>404</html>".utf8)),
            ("empty object", Data("{}".utf8))
        ]
        for (name, data) in rejected {
            XCTAssertEqual(resolve(service: data), plain, name)
        }
    }

    func testOnlyWhitespaceDifferencesInTextAreIgnored() {
        let spaced = "  " + Fixture.text.replacingOccurrences(of: ". ", with: ".\n\n ") + "\n"
        XCTAssertEqual(resolve(service: Fixture.service(text: spaced)).officialSignal?.targetAt, Fixture.deadline)
        XCTAssertEqual(resolve(forecast: Fixture.forecast(text: spaced), service: Fixture.service()).officialSignal?.targetAt,
            Fixture.deadline)
    }

    func testTruncatedSummaryTakesDeadlineOfSamePost() {
        let summary = Fixture.summary(of: Fixture.longText)
        XCTAssertLessThan(summary.split(whereSeparator: \.isWhitespace).joined(separator: " ").unicodeScalars.count, 200)
        // The 200th scalar is the first of the three people in one family emoji.
        let emojiText = String(repeating: "a", count: 199) + "👨‍👩‍👧 reset lands by 4pm PST"

        for (name, text) in [("blank lines", Fixture.longText), ("inside an emoji", emojiText)] {
            let result = resolve(forecast: Fixture.forecast(text: Fixture.summary(of: text)), service: Fixture.service(text: text))
            XCTAssertEqual(result.officialSignal?.targetAt, Fixture.deadline, name)
        }
    }

    func testSummaryThatIsNotACutOfSamePostIsRejected() {
        let summary = Fixture.summary(of: Fixture.longText)
        let rejected = [
            ("other post", Fixture.forecast(postID: "2136995950824673693", text: summary)),
            ("edited", Fixture.forecast(text: summary.replacingOccurrences(of: "building", with: "working"))),
            ("short", Fixture.forecast(text: Fixture.summary(of: Fixture.longText, length: 199)))
        ]
        for (name, forecast) in rejected {
            let result = resolve(forecast: forecast, service: Fixture.service(text: Fixture.longText))
            XCTAssertNotNil(result.officialSignal, name)
            XCTAssertNil(result.officialSignal?.targetAt, name)
        }
    }

    /// The service's own tests read the same file, so both sides keep one rule.
    func testSummaryMatchingCasesSharedWithService() throws {
        struct Case: Decodable {
            let name, text, summary: String
            let matches: Bool
        }
        let url = try TestRepositoryRoot.locate(from: #filePath)
            .appendingPathComponent("services/reset-service/tests/fixtures/summary_matching.json")
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: url))
        XCTAssertFalse(cases.isEmpty)
        for item in cases {
            let result = resolve(forecast: Fixture.forecast(text: item.summary), service: Fixture.service(text: item.text))
            XCTAssertEqual(result.officialSignal?.targetAt, item.matches ? Fixture.deadline : nil, item.name)
        }
    }

    func testStructuredWebsiteTimeWinsOverAIDeadline() throws {
        let window = ["target_at": "2026-12-27T23:00:00Z", "target_kind": "deadline"]
        let result = resolve(forecast: Fixture.forecast(window: window), service: Fixture.service())
        XCTAssertEqual(result.officialSignal?.targetAt, Fixture.date("2026-12-27T23:00:00Z"))
        XCTAssertFalse(try XCTUnwrap(result.officialSignal).acceptsAIDeadline)
    }

    func testAIDeadlineWinsOverLocalPhrase() {
        let phrase = "Tomorrow by 4pm PST"
        let local = CodexResetForecastParser.parse(data: Fixture.forecast(text: phrase), now: Fixture.now)
        XCTAssertEqual(local.officialSignal?.targetAt, Fixture.date("2026-12-28T00:00:00Z"))
        XCTAssertEqual(local.officialSignal?.targetSource, .summaryPhrase)
        let result = resolve(forecast: Fixture.forecast(text: phrase),
            service: Fixture.service(text: phrase, deadline: "2026-12-28T01:00:00Z"))
        XCTAssertEqual(result.officialSignal?.targetAt, Fixture.date("2026-12-28T01:00:00Z"))
    }

    func testPostWithoutIdentityNeverTakesAIDeadline() throws {
        let result = resolve(forecast: Fixture.forecast(postID: nil), service: Fixture.service())
        XCTAssertNil(result.officialSignal?.targetAt)
        XCTAssertFalse(try XCTUnwrap(result.officialSignal).acceptsAIDeadline)
    }

    func testStoreRoundTripsAndTreatsDamagedDataAsNothingSaved() throws {
        XCTAssertNil(store.load())
        let deadline = try XCTUnwrap(CodexResetAIDeadline.parse(data: Fixture.service()))
        store.save(deadline)
        XCTAssertEqual(store.load(), deadline)

        let saved = try Data(contentsOf: fileURL)
        let futureVersion = String(decoding: saved, as: UTF8.self)
            .replacingOccurrences(of: #""version":1"#, with: #""version":2"#)
        XCTAssertNotEqual(Data(futureVersion.utf8), saved)
        for damaged in [saved.dropLast(4), Data("not json".utf8), Data(), Data("{}".utf8), Data(futureVersion.utf8)] {
            try damaged.write(to: fileURL)
            XCTAssertNil(store.load())
        }
        // Still decodable, but unusable: the first value would overflow the countdown's Int.
        for (field, value) in [("deadlineAt", 8.2e19 as Any), ("deadlineAt", -1e300),
                               ("deadlineAt", 1e12), ("deadlineAt", 0), ("postID", ""), ("postText", " ")] {
            try CodexResetAIDeadlineFixture.damage(field, to: value, in: saved).write(to: fileURL)
            XCTAssertNil(store.load(), "\(field)=\(value)")
        }
        store.save(deadline)
        XCTAssertEqual(store.load(), deadline)
        store.clear()
        XCTAssertNil(store.load())
        XCTAssertFalse(FileManager.default.fileExists(atPath: fileURL.path))
    }
}
