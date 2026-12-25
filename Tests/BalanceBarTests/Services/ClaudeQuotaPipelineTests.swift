import Foundation
import XCTest
@testable import BalanceBar

/// Offline transport for the pipeline: no Keychain, network or home directory is touched.
private final class PipelineStubProtocol: URLProtocol {
    struct Reply {
        var status = 200
        var data = Data()
        var headers: [String: String] = [:]
        var error: URLError?
        var beforeDelivery: (() -> Void)?
    }

    private static let lock = NSLock()
    private static var reply = Reply()
    private static var resetCardReply: Reply?
    private static var requests = 0
    private static var authorization: [String] = []
    private static var resetCardRequests = 0

    static func reset(_ reply: Reply = Reply()) {
        lock.withLock {
            self.reply = reply
            resetCardReply = nil
            requests = 0
            authorization = []
            resetCardRequests = 0
        }
    }

    static func set(_ reply: Reply) {
        lock.lock(); self.reply = reply; lock.unlock()
    }

    static func setResetCardReply(_ reply: Reply) {
        lock.withLock { resetCardReply = reply }
    }

    static var resetCardRequestCount: Int { lock.withLock { resetCardRequests } }
    static var authorizationHeaders: [String] { lock.withLock { authorization } }
    static var requestCount: Int { lock.lock(); defer { lock.unlock() }; return requests }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.lock.lock()
        Self.requests += 1
        Self.authorization.append(request.value(forHTTPHeaderField: "Authorization") ?? "")
        let isResetCard = request.url?.query?.contains("cedar_ember=1") == true
        if isResetCard { Self.resetCardRequests += 1 }
        let reply = (isResetCard ? Self.resetCardReply : nil) ?? Self.reply
        Self.lock.unlock()
        reply.beforeDelivery?()
        if let error = reply.error {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: reply.status, httpVersion: nil, headerFields: reply.headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private final class MutableCredentialReader: OfficialQuotaCredentialReading {
    private let lock = NSLock()
    private var token: String?
    private var expiry: Date?
    init(token: String?) { self.token = token }
    func set(_ value: String?, expiresAt: Date? = nil) { lock.withLock { token = value; expiry = expiresAt } }
    func claudeCredentials() -> ClaudeStoredCredentials { lock.withLock { .init(accessToken: token, planType: nil, expiresAt: expiry) } }
    func codexAccessToken() -> String? { nil }
    func codexAccountProfile() -> CodexAccountProfile? { nil }
    func claudeAccessToken() -> String? { lock.lock(); defer { lock.unlock() }; return token }
}

private final class PipelineClock: SchedulerClock {
    private let lock = NSLock()
    private var value: Date
    init(_ date: Date) { value = date }
    var now: Date { lock.lock(); defer { lock.unlock() }; return value }
    func advance(by interval: TimeInterval) { lock.lock(); value.addTimeInterval(interval); lock.unlock() }
}

/// Blocks the first account-file read until released, to prove startup stays off the caller's thread.
private final class GatedConfigurationReader: AccountConfigurationReading {
    let entered = DispatchSemaphore(value: 0)
    let release = DispatchSemaphore(value: 0)
    private let data: Data
    init(data: Data) { self.data = data }
    func readData(from url: URL) throws -> Data {
        entered.signal()
        release.wait()
        return data
    }
}

/// Records confirmation-retry delays and runs them only when the test fires them.
private final class ManualRetryTimer: SchedulerTimer {
    private(set) var delays: [TimeInterval] = []
    private var works: [() -> Void] = []

    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) {
        delays.append(delay)
        works.append(work)
    }

    func fireFirst() { guard !works.isEmpty else { return }; works.removeFirst()() }
}

private final class LockedLines {
    private let lock = NSLock()
    private var values: [String] = []
    func append(_ line: String) { lock.lock(); values.append(line); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return values }
}

final class ClaudeQuotaPipelineTests: XCTestCase {
    private var directory: URL!
    private var session: URLSession!
    private var clock: PipelineClock!
    private var reader: MutableCredentialReader!
    private var official: OfficialQuotaClient!
    private var pipelines: [ClaudeQuotaPipeline] = []
    private var lastIdentity: ClaudeAccountIdentityProvider!
    private var lastInbox: SnapshotInbox?
    private let diagnosticLines = LockedLines()

    private static let start = Date(timeIntervalSince1970: 1_700_000_000) // 2023-11-14T22:13:20Z
    /// Reset times of the stubbed official `usage` response above.
    private static let usageFiveReset = Date(timeIntervalSince1970: 1_700_017_200) // 2023-11-15T03:00:00Z
    private static let usageSevenReset = Date(timeIntervalSince1970: 1_700_438_400) // 2023-11-20T00:00:00Z
    /// The seven-day reset of the `nearReset` stub (2023-11-21T00:00:00Z).
    private static let nearResetSevenReset = Date(timeIntervalSince1970: 1_700_000_000 + 524_800)
    private static let isoFormatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()
    private static let usage = Data(#"{"five_hour":{"utilization":23,"resets_at":"2023-11-15T03:00:00Z"},"seven_day":{"utilization":41,"resets_at":"2023-11-20T00:00:00Z"}}"#.utf8)
    private static let usageWithResetGrant = Data(#"{"five_hour":{"utilization":23,"resets_at":"2023-11-15T03:00:00Z"},"seven_day":{"utilization":41,"resets_at":"2023-11-20T00:00:00Z"},"cedar_ember":{"eligible":true,"grants":[{"id":"cached-grant","type":"full","resets_left":2,"ends_at":"2027-01-22T00:00:00Z","clears":["five_hour","seven_day"]}]}}"#.utf8)
    /// `usageWithResetGrant` after one card was used: the five-hour window restarted early.
    private static let usageAfterCardUsed = Data(#"{"five_hour":{"utilization":0,"resets_at":"2023-11-15T03:20:00Z"},"seven_day":{"utilization":1,"resets_at":"2023-11-20T00:00:00Z"},"cedar_ember":{"eligible":true,"grants":[{"id":"cached-grant","type":"full","resets_left":1,"ends_at":"2027-01-22T00:00:00Z","clears":["five_hour","seven_day"]}]}}"#.utf8)
    private static let nextCycle = Data(#"{"five_hour":{"utilization":2,"resets_at":"2023-11-15T08:00:00Z"},"seven_day":{"utilization":42,"resets_at":"2023-11-20T00:00:00Z"}}"#.utf8)
    /// Old-cycle data whose five-hour reset lies only a minute ahead, so a test can cross it
    /// while still inside Claude V1's five-minute minimum interval.
    private static let nearReset = Data(#"{"five_hour":{"utilization":23,"resets_at":1700000060},"seven_day":{"utilization":41,"resets_at":"2023-11-21T00:00:00Z"}}"#.utf8)

    /// Claude V1 timing with a short coalescing window for deterministic stub round trips.
    private var claudeV1TestConfiguration: FetchSchedulerConfiguration {
        var configuration = FetchSchedulerConfiguration.claudeV1
        configuration.coalescingWindow = 0.02
        return configuration
    }

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("BalanceBar-ClaudePipeline-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [PipelineStubProtocol.self]
        session = URLSession(configuration: configuration)
        PipelineStubProtocol.reset(.init(data: Self.usage))
        clock = PipelineClock(Self.start)
        reader = MutableCredentialReader(token: "token-1")
        official = OfficialQuotaClient(session: session, credentialReader: reader, now: { [clock] in clock!.now })
        try writeAccount("account-a", email: "a@example.com")
    }

    override func tearDown() {
        pipelines.removeAll()
        session.invalidateAndCancel()
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private var configurationURL: URL { directory.appendingPathComponent("claude.json") }

    private func writeAccount(_ uuid: String, email: String, organization: String = "org") throws {
        let object = ["oauthAccount": ["accountUuid": uuid, "emailAddress": email, "organizationUuid": organization]]
        try JSONSerialization.data(withJSONObject: object).write(to: configurationURL, options: .atomic)
    }

    private func makePipeline(
        reader configurationReader: AccountConfigurationReading = DefaultAccountConfigurationReader(),
        realtimeTracker: ClaudeRealtimeTracker? = nil,
        configuration: FetchSchedulerConfiguration? = nil,
        confirmationTimer: SchedulerTimer = DispatchSchedulerTimer(),
        loginRecheckTimer: SchedulerTimer = DispatchSchedulerTimer(),
        withTracker: Bool = false,
        withInbox: Bool = false,
        sourceValidity: @escaping () -> ClaudeSourceValidity = { .defaults },
        egressGuard: ClaudeEgressGuard? = nil,
        tokenRefresher: ClaudeTokenAutoRefresher? = nil
    ) -> ClaudeQuotaPipeline {
        let identityQueue = DispatchQueue(label: "test.pipeline.identity")
        let identity = ClaudeAccountIdentityProvider(
            configurationURL: configurationURL, reader: configurationReader,
            workQueue: identityQueue, coalescingInterval: 0.02, now: { [clock] in clock!.now })
        lastIdentity = identity
        var resolved = configuration ?? FetchSchedulerConfiguration()
        resolved.coalescingWindow = 0.02
        let tracker = withTracker
            ? (realtimeTracker ?? ClaudeRealtimeTracker(now: { [clock] in clock!.now }))
            : realtimeTracker
        let inbox = withInbox
            ? SnapshotInbox(
                inboxDirectory: inboxDirectoryURL, identity: identity,
                configuration: SnapshotInboxConfiguration(io: QuotaIOConfiguration(watchCoalescingInterval: 0.05)),
                now: { [clock] in clock!.now })
            : nil
        lastInbox = inbox
        let pipeline = ClaudeQuotaPipeline(
            client: official, identity: identity, identityQueue: identityQueue,
            stateDirectory: directory.appendingPathComponent("state", isDirectory: true),
            schedulerClock: clock, confirmationTimer: confirmationTimer, loginRecheckTimer: loginRecheckTimer,
            schedulerConfiguration: resolved,
            realtimeTracker: tracker,
            snapshotInbox: inbox,
            sourceValidity: sourceValidity,
            egressGuard: egressGuard, tokenRefresher: tokenRefresher,
            now: { [clock] in clock!.now },
            diagnostics: { [diagnosticLines] message, _ in diagnosticLines.append(message) })
        pipelines.append(pipeline)
        return pipeline
    }

    /// Writes a BalanceBar Mod snapshot for the account `email` into the pipeline's inbox.
    private func placeModSnapshot(
        five: Double,
        seven: Double,
        observedAt: Date,
        fiveReset: Date? = nil,
        sevenReset: Date? = nil,
        omitResets: Bool = false,
        omitSevenDay: Bool = false,
        email: String = "a@example.com",
        emailHash: String? = nil,
        organization: String? = "org",
        as name: String = "balancebar-mod-test.json"
    ) throws {
        var fiveHour: [String: Any] = ["used_percentage": five]
        var sevenHour: [String: Any] = ["used_percentage": seven]
        if !omitResets {
            fiveHour["resets_at"] = Self.isoFormatter.string(from: fiveReset ?? Self.usageFiveReset)
            sevenHour["resets_at"] = Self.isoFormatter.string(from: sevenReset ?? Self.usageSevenReset)
        }
        var object: [String: Any] = [
            "updated_at": Self.isoFormatter.string(from: observedAt),
            "five_hour": fiveHour,
            "source": "balancebar-mod",
            "account": ["email_hash": emailHash ?? SnapshotInbox.emailHash(email)],
        ]
        if !omitSevenDay { object["seven_day"] = sevenHour }
        if let organization {
            object["account"] = [
                "email_hash": emailHash ?? SnapshotInbox.emailHash(email),
                "organization_hash": SnapshotInbox.hash(organization),
            ]
        }
        try FileManager.default.createDirectory(at: inboxDirectoryURL, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: object)
            .write(to: inboxDirectoryURL.appendingPathComponent(name), options: .atomic)
    }

    private func pollUntil(timeout: TimeInterval = 3, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return condition()
    }

    private var inboxDirectoryURL: URL { directory.appendingPathComponent("inbox", isDirectory: true) }

    private func waitForRequests(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while PipelineStubProtocol.requestCount < count, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(PipelineStubProtocol.requestCount, count, file: file, line: line)
    }

    private func waitForState(
        _ pipeline: ClaudeQuotaPipeline, timeout: TimeInterval = 3,
        file: StaticString = #filePath, line: UInt = #line,
        where predicate: (ClaudeQuotaState) -> Bool
    ) -> ClaudeQuotaState? {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            pipeline.waitUntilIdle()
            if let state = pipeline.latestState, predicate(state) { return state }
            Thread.sleep(forTimeInterval: 0.01)
        }
        XCTFail("pipeline never reached the expected state; latest: \(String(describing: pipeline.latestState))", file: file, line: line)
        return nil
    }

    private func quiet(_ pipeline: ClaudeQuotaPipeline) {
        pipeline.waitUntilIdle()
        Thread.sleep(forTimeInterval: 0.2)
        pipeline.waitUntilIdle()
    }

    // MARK: Startup

    func testStartupBuildsEngineAndLoadsAccountOffTheCallingThread() throws {
        let gate = GatedConfigurationReader(data: try Data(contentsOf: configurationURL))
        let pipeline = makePipeline(reader: gate)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        // The gated reader has not been released yet, so no state can exist if start/request did not block on file IO.
        XCTAssertNil(pipeline.latestState)
        XCTAssertEqual(gate.entered.wait(timeout: .now() + 2), .success)
        gate.release.signal()
        gate.release.signal()
        let state = waitForState(pipeline) { !$0.windows.isEmpty }
        XCTAssertEqual(state?.windows.map(\.remaining), [77, 59])
    }

    func testOfficialReadStopsBeingLiveAfterTenMinutes() throws {
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status == .realtime(.oauthAPI, at: Self.start) })
        clock.advance(by: ClaudeSourceValidity.defaults.oauth + 1)
        pipeline.tick()
        pipeline.waitUntilIdle()
        XCTAssertEqual(pipeline.latestState?.status, .official(at: Self.start, source: .oauthAPI),
                       "an old official read is no longer live; the slot shows its age and source")
    }

    func testFirstLaunchReadsOnceAndPublishesOfficialStatus() throws {
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        let state = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertEqual(state.status, .realtime(.oauthAPI, at: Self.start), "a fresh official read is live, labelled with its source")
        XCTAssertNil(state.failure)
        XCTAssertEqual(state.updatedAt, Self.start)
        XCTAssertEqual(state.windows.map(\.label), [tr(.keyResponseParsers5HourQuota), tr(.keyResponseParsers7DayQuota)])
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1)
    }

    func testClaudeResetCardsUseCacheAcrossRestartAndWaitThirtyMinutesBetweenReads() throws {
        PipelineStubProtocol.set(.init(data: Self.usageWithResetGrant))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.start()
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)

        let first = try XCTUnwrap(waitForState(pipeline) { $0.bankedReset?.availableCount == 2 })
        XCTAssertEqual(first.bankedReset?.cards.first?.titleText, tr(.keyCodexBankedResetFullResetTitle))
        XCTAssertEqual(PipelineStubProtocol.requestCount, 2, "one usage read and one reset-grant read")
        XCTAssertTrue(FileManager.default.fileExists(atPath:
            directory.appendingPathComponent("state/claude-reset-cards.json").path))

        let restarted = makePipeline(configuration: claudeV1TestConfiguration)
        restarted.start()
        restarted.setResetCardDemand(true)
        let restored = try XCTUnwrap(waitForState(restarted) { $0.bankedReset?.availableCount == 2 })
        XCTAssertEqual(restored.bankedReset?.ownerEmail, "a@example.com")
        XCTAssertEqual(restored.bankedReset, first.bankedReset,
            "the matching account's raw cache restores before another official usage read")
        XCTAssertEqual(PipelineStubProtocol.requestCount, 2)

        // A normal five-minute Claude usage poll does not repeat the secondary endpoint.
        clock.advance(by: 5 * 60)
        restarted.requestFetch(reason: .scheduled)
        _ = try XCTUnwrap(waitForState(restarted) { $0.updatedAt == Self.start.addingTimeInterval(5 * 60) })
        quiet(restarted)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 3)

        clock.advance(by: 25 * 60)
        restarted.requestFetch(reason: .scheduled)
        _ = try XCTUnwrap(waitForState(restarted) { $0.updatedAt == Self.start.addingTimeInterval(30 * 60) })
        waitForRequests(5)
        XCTAssertEqual(ClaudeQuotaPipeline.bankedResetRefreshInterval, 30 * 60)
    }

    /// The card was used on claude.ai: the official read shows its five-hour window started
    /// over early, so the cards are read again without waiting out the 30-minute interval.
    func testClaudeResetCardsRefetchWhenACardWindowResetsEarly() throws {
        PipelineStubProtocol.set(.init(data: Self.usageWithResetGrant))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 2 })
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 1)

        PipelineStubProtocol.set(.init(data: Self.usageAfterCardUsed))
        clock.advance(by: 5 * 60)
        pipeline.requestFetch(reason: .scheduled)
        XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 1 })
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2)

        // The new window is the baseline now; the same reading is not another early reset.
        clock.advance(by: 5 * 60)
        pipeline.requestFetch(reason: .scheduled)
        XCTAssertNotNil(waitForState(pipeline) { $0.updatedAt == self.clock.now })
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2)
    }

    /// After a restart the cards come from the cache without a new card read, so the first
    /// official read has to become the comparison point for spotting a used card.
    func testClaudeResetCardsRefetchAfterEarlyResetWhenCardsCameFromCache() throws {
        PipelineStubProtocol.set(.init(data: Self.usageWithResetGrant))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.start()
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 2 })
        quiet(pipeline)

        let restarted = makePipeline(configuration: claudeV1TestConfiguration)
        restarted.start()
        restarted.setResetCardDemand(true)
        XCTAssertNotNil(waitForState(restarted) { $0.bankedReset?.availableCount == 2 })
        clock.advance(by: 5 * 60)
        restarted.requestFetch(reason: .scheduled)
        XCTAssertNotNil(waitForState(restarted) { $0.updatedAt == self.clock.now })
        quiet(restarted)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 1, "cached cards still honor the 30-minute interval")

        PipelineStubProtocol.set(.init(data: Self.usageAfterCardUsed))
        clock.advance(by: 5 * 60)
        restarted.requestFetch(reason: .scheduled)
        XCTAssertNotNil(waitForState(restarted) { $0.bankedReset?.availableCount == 1 })
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2)
    }

    func testClaudeManualRefreshRereadsResetCardsButNeverSkipsA429() throws {
        PipelineStubProtocol.set(.init(data: Self.usageWithResetGrant))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 2 })

        clock.advance(by: 5 * 60)
        pipeline.requestFetch(reason: .manual)
        XCTAssertTrue(pollUntil { PipelineStubProtocol.resetCardRequestCount == 2 })
        quiet(pipeline)

        PipelineStubProtocol.setResetCardReply(.init(status: 429, headers: ["Retry-After": "600"]))
        clock.advance(by: 5 * 60)
        pipeline.requestFetch(reason: .manual)
        XCTAssertTrue(pollUntil { PipelineStubProtocol.resetCardRequestCount == 3 })
        quiet(pipeline)

        clock.advance(by: 5 * 60)
        pipeline.requestFetch(reason: .manual)
        XCTAssertNotNil(waitForState(pipeline) { $0.updatedAt == self.clock.now })
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 3, "a manual refresh waits out Retry-After")
        XCTAssertEqual(pipeline.latestState?.bankedReset?.availableCount, 2, "a 429 keeps the last cards")
    }

    private static let usageWithoutCards = Data(#"{"five_hour":{"utilization":0,"resets_at":null},"seven_day":{"utilization":0,"resets_at":null},"cedar_ember":{"eligible":true,"grants":[]}}"#.utf8)

    private func pipelineShowingOneResetCard() -> ClaudeQuotaPipeline {
        PipelineStubProtocol.set(.init(data: Self.usageAfterCardUsed))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 1 })
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 1)
        return pipeline
    }

    /// The scheduler answers a manual refresh within five minutes from the recent quota result;
    /// the cards are still read again.
    func testClaudeManualRefreshRereadsResetCardsWhenQuotaResultIsReused() {
        let pipeline = pipelineShowingOneResetCard()
        PipelineStubProtocol.set(.init(data: Self.usageWithoutCards))
        clock.advance(by: 59)
        pipeline.requestFetch(reason: .manual)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 1, "early reads stay 60 seconds apart")

        clock.advance(by: 61)
        pipeline.requestFetch(reason: .manual)
        XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 0 })
        quiet(pipeline)
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("skip=recentResult") })
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 3, "the quota request itself is still reused")
    }

    func testClaudeManualRefreshRereadsResetCardsDuringAnAutomaticQuotaRead() {
        let pipeline = pipelineShowingOneResetCard()
        clock.advance(by: 5 * 60)
        let held = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        PipelineStubProtocol.set(.init(data: Self.usageAfterCardUsed, beforeDelivery: {
            held.signal()
            _ = resume.wait(timeout: .now() + 3)
        }))
        PipelineStubProtocol.setResetCardReply(.init(data: Self.usageWithoutCards))
        pipeline.requestFetch(reason: .scheduled)
        XCTAssertEqual(held.wait(timeout: .now() + 2), .success)
        pipeline.requestFetch(reason: .manual)
        quiet(pipeline)
        resume.signal()
        XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 0 })
        quiet(pipeline)
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("skip=coalescedIntoInFlight") })
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2, "one card read answers the click")
    }

    /// A card read already in flight may predate the card's use, so the click stays pending.
    func testClaudeManualRefreshDuringACardReadIsAnsweredByALaterRead() {
        let pipeline = pipelineShowingOneResetCard()
        clock.advance(by: 120)
        let held = DispatchSemaphore(value: 0)
        let resume = DispatchSemaphore(value: 0)
        PipelineStubProtocol.setResetCardReply(.init(data: Self.usageAfterCardUsed, beforeDelivery: {
            held.signal()
            _ = resume.wait(timeout: .now() + 3)
        }))
        pipeline.requestFetch(reason: .manual)
        XCTAssertEqual(held.wait(timeout: .now() + 2), .success)
        pipeline.requestFetch(reason: .manual)
        quiet(pipeline)
        resume.signal()
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2)

        PipelineStubProtocol.setResetCardReply(.init(data: Self.usageWithoutCards))
        clock.advance(by: 3 * 60)
        pipeline.requestFetch(reason: .scheduled)
        XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 0 })
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 3)
    }

    /// Older versions wrote a 429 wait only to the throttle file.
    func testClaudeUpgradeHonorsAnOlderVersionsRetryAfter() throws {
        PipelineStubProtocol.set(.init(data: Self.usageWithResetGrant))
        PipelineStubProtocol.setResetCardReply(.init(status: 429, headers: ["Retry-After": "2400"]))
        let old = makePipeline(configuration: claudeV1TestConfiguration)
        old.setResetCardDemand(true)
        old.requestFetch(reason: .initial)
        waitForRequests(2)
        quiet(old)
        try FileManager.default.removeItem(at: directory.appendingPathComponent("state/claude-reset-rate-limit.json"))

        PipelineStubProtocol.setResetCardReply(.init(data: Self.usageWithResetGrant))
        clock.advance(by: 1200)
        // The second restart reads the migrated file instead of the older throttle.
        for _ in 0..<2 {
            let upgraded = makePipeline(configuration: claudeV1TestConfiguration)
            upgraded.setResetCardDemand(true)
            upgraded.requestFetch(reason: .manual)
            XCTAssertNotNil(waitForState(upgraded) { $0.updatedAt == self.clock.now })
            quiet(upgraded)
            XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 1, "the older Retry-After still holds")
            clock.advance(by: 5 * 60)
        }

        clock.advance(by: 601)
        let later = makePipeline(configuration: claudeV1TestConfiguration)
        later.setResetCardDemand(true)
        later.requestFetch(reason: .manual)
        XCTAssertNotNil(waitForState(later) { $0.bankedReset?.availableCount == 2 })
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2)
    }

    /// Without a 429, a restart must not turn the regular interval into a rate limit.
    func testClaudeRestartWithoutA429KeepsEarlyResetCardReads() {
        let first = pipelineShowingOneResetCard()
        first.waitUntilIdle()
        PipelineStubProtocol.set(.init(data: Self.usageWithoutCards))
        clock.advance(by: 5 * 60)
        let restarted = makePipeline(configuration: claudeV1TestConfiguration)
        restarted.setResetCardDemand(true)
        restarted.requestFetch(reason: .manual)
        XCTAssertNotNil(waitForState(restarted) { $0.bankedReset?.availableCount == 0 })
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2)
    }

    func testClaudeResetCardEarlyResetDetection() {
        let date = Self.start
        let reset = date.addingTimeInterval(3600)
        let baseline = ["five_hour": ClaudeQuotaPipeline.OfficialWindowMark(usedPercentage: 40, resetsAt: reset)]
        func early(_ used: Double, _ resetsAt: Date?, keys: Set<String> = ["five_hour"], at now: Date = date) -> Bool {
            ClaudeQuotaPipeline.windowsResetEarly(
                baseline: baseline,
                current: ["five_hour": .init(usedPercentage: used, resetsAt: resetsAt)],
                keys: keys, at: now)
        }
        XCTAssertFalse(early(45, reset), "usage only grows within a window")
        XCTAssertFalse(early(39, reset), "small noise is not a reset")
        XCTAssertTrue(early(0, reset), "usage fell within the same window")
        XCTAssertTrue(early(0, date.addingTimeInterval(5 * 3600)), "a new window started early")
        XCTAssertFalse(early(0, date.addingTimeInterval(5 * 3600), at: reset.addingTimeInterval(1)),
            "a window that ran out on time is a normal rollover")
        XCTAssertFalse(early(0, reset, keys: ["seven_day"]), "windows the card does not clear are ignored")
    }

    func testClaudeFailedResetAttemptSurvivesDemandRefreshWithoutCache() throws {
        PipelineStubProtocol.setResetCardReply(.init(error: URLError(.networkConnectionLost)))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        waitForRequests(2)
        quiet(pipeline)
        XCTAssertNil(pipeline.latestState?.bankedReset)

        clock.advance(by: 5 * 60)
        // Standard official refresh reasserts the demand before requesting usage again.
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .scheduled)
        XCTAssertNotNil(waitForState(pipeline) { $0.updatedAt == self.clock.now })
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 1)

        clock.advance(by: 25 * 60)
        pipeline.setResetCardDemand(true)
        XCTAssertTrue(pollUntil { PipelineStubProtocol.resetCardRequestCount == 2 })
    }

    func testClaudeFailedResetAttemptDoesNotRewindToOlderSuccessfulCache() throws {
        PipelineStubProtocol.setResetCardReply(.init(data: Self.usageWithResetGrant))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 2 })

        PipelineStubProtocol.setResetCardReply(.init(error: URLError(.networkConnectionLost)))
        clock.advance(by: 30 * 60)
        pipeline.setResetCardDemand(true)
        XCTAssertTrue(pollUntil { PipelineStubProtocol.resetCardRequestCount == 2 })
        quiet(pipeline)

        clock.advance(by: 5 * 60)
        pipeline.setResetCardDemand(false)
        pipeline.setResetCardDemand(true)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2)
        XCTAssertEqual(pipeline.latestState?.bankedReset?.availableCount, 2, "Claude keeps its last successful grants")
    }

    func testClaudeResetRateLimitRequiresBothThirtyMinutesAndRetryAfter() throws {
        PipelineStubProtocol.setResetCardReply(.init(status: 429, headers: ["Retry-After": "60"]))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        waitForRequests(2)
        quiet(pipeline)

        clock.advance(by: 60)
        pipeline.setResetCardDemand(true)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 1, "a short Retry-After is not a waiver")

        PipelineStubProtocol.setResetCardReply(.init(status: 429, headers: ["Retry-After": "2400"]))
        clock.advance(by: 29 * 60)
        pipeline.setResetCardDemand(true)
        XCTAssertTrue(pollUntil { PipelineStubProtocol.resetCardRequestCount == 2 })
        quiet(pipeline)

        clock.advance(by: 30 * 60)
        pipeline.setResetCardDemand(true)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2, "a longer Retry-After still applies")

        clock.advance(by: 10 * 60)
        pipeline.setResetCardDemand(true)
        XCTAssertTrue(pollUntil { PipelineStubProtocol.resetCardRequestCount == 3 })
    }

    func testClaudeResetRetryAfterSurvivesRestartWithoutAnySuccessfulCache() throws {
        PipelineStubProtocol.setResetCardReply(.init(status: 429, headers: ["Retry-After": "2400"]))
        do {
            let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
            pipeline.setResetCardDemand(true)
            pipeline.requestFetch(reason: .initial)
            waitForRequests(2)
            quiet(pipeline)
            XCTAssertNil(pipeline.latestState?.bankedReset)
            XCTAssertFalse(FileManager.default.fileExists(atPath:
                directory.appendingPathComponent("state/claude-reset-cards.json").path))
        }
        pipelines.removeAll()

        clock.advance(by: 5 * 60)
        let restarted = makePipeline(configuration: claudeV1TestConfiguration)
        restarted.setResetCardDemand(true)
        restarted.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(restarted) { $0.updatedAt == self.clock.now })
        quiet(restarted)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 1, "restart must not forget the 30-minute floor")

        clock.advance(by: 25 * 60)
        restarted.requestFetch(reason: .scheduled)
        XCTAssertNotNil(waitForState(restarted) { $0.updatedAt == self.clock.now })
        quiet(restarted)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 1, "at 30 minutes the server backoff still applies")

        PipelineStubProtocol.setResetCardReply(.init(data: Self.usageWithResetGrant))
        clock.advance(by: 10 * 60)
        restarted.requestFetch(reason: .scheduled)
        XCTAssertNotNil(waitForState(restarted) { $0.bankedReset?.availableCount == 2 })
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2, "one retry is allowed at 40 minutes")
    }

    func testClaudeResetNetworkFailureSurvivesRestartWithoutOverwritingSuccessfulCards() throws {
        let cacheURL = directory.appendingPathComponent("state/claude-reset-cards.json")
        let originalCache: Data
        do {
            PipelineStubProtocol.setResetCardReply(.init(data: Self.usageWithResetGrant))
            let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
            pipeline.setResetCardDemand(true)
            pipeline.requestFetch(reason: .initial)
            XCTAssertNotNil(waitForState(pipeline) { $0.bankedReset?.availableCount == 2 })
            originalCache = try Data(contentsOf: cacheURL)

            clock.advance(by: 30 * 60)
            PipelineStubProtocol.setResetCardReply(.init(error: URLError(.networkConnectionLost)))
            pipeline.setResetCardDemand(true)
            XCTAssertTrue(pollUntil { PipelineStubProtocol.resetCardRequestCount == 2 })
            quiet(pipeline)
        }
        pipelines.removeAll()

        clock.advance(by: 5 * 60)
        let restarted = makePipeline(configuration: claudeV1TestConfiguration)
        restarted.setResetCardDemand(true)
        restarted.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(restarted) { $0.updatedAt == self.clock.now && $0.bankedReset?.availableCount == 2 })
        quiet(restarted)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2, "the failed attempt, not the older success, sets the interval")
        XCTAssertEqual(try Data(contentsOf: cacheURL), originalCache)
    }

    func testClaudeResetThrottleRestoresOnlyForMatchingAccount() throws {
        PipelineStubProtocol.setResetCardReply(.init(status: 429, headers: ["Retry-After": "2400"]))
        do {
            let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
            pipeline.setResetCardDemand(true)
            pipeline.requestFetch(reason: .initial)
            waitForRequests(2)
            quiet(pipeline)
        }
        pipelines.removeAll()

        clock.advance(by: 5 * 60)
        try writeAccount("account-b", email: "b@example.com")
        PipelineStubProtocol.setResetCardReply(.init(data: Self.usageWithResetGrant))
        let restarted = makePipeline(configuration: claudeV1TestConfiguration)
        restarted.setResetCardDemand(true)
        restarted.requestFetch(reason: .initial)
        let state = try XCTUnwrap(waitForState(restarted) { $0.bankedReset?.availableCount == 2 })
        XCTAssertEqual(state.predictionAccountKey, "b@example.com")
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 2, "account A's reset throttle must not block B")
    }

    func testClaudeRelaySwitchWhileResetEgressCheckPendingPreventsTransport() throws {
        let lock = NSLock()
        let held = expectation(description: "reset-card egress probe is pending")
        var pending: ((ClaudeEgressGuard.ProbeResult) -> Void)?
        var probes = 0
        let trace = EgressTrace(ip: "203.0.113.7", country: "US")
        let guardrail = ClaudeEgressGuard(
            settings: { .init(enabled: true, allowedIPs: [trace.ip]) },
            probe: { completion in
                let shouldHold = lock.withLock {
                    probes += 1
                    if probes == 2 { pending = completion; return true }
                    return false
                }
                if shouldHold { held.fulfill() } else { completion(.success(trace)) }
            }, diagnostics: { _ in })
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, egressGuard: guardrail)
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        wait(for: [held], timeout: 3)

        // This is the relay transition: cache demand remains on, official demand is withdrawn.
        pipeline.setDemand(false)
        pipeline.waitUntilIdle()
        try XCTUnwrap(lock.withLock { pending })(.success(trace))
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1)
        XCTAssertEqual(PipelineStubProtocol.resetCardRequestCount, 0)

        pipeline.setDemand(true)
        pipeline.setResetCardDemand(true)
        XCTAssertTrue(pollUntil { PipelineStubProtocol.resetCardRequestCount == 1 },
            "the canceled preflight was not a network attempt and must not consume the interval")
    }

    func testClaudeResetCacheDoesNotCrossAccountSwitch() throws {
        PipelineStubProtocol.set(.init(data: Self.usageWithResetGrant))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.start()
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        let first = try XCTUnwrap(waitForState(pipeline) { $0.bankedReset?.availableCount == 2 })

        try writeAccount("account-b", email: "b@example.com")
        let changed = try XCTUnwrap(waitForState(pipeline) {
            $0.accountEpoch != first.accountEpoch && $0.bankedReset == nil
        })
        XCTAssertEqual(changed.predictionAccountKey, "b@example.com")
    }

    func testClaudeResetCardsDoNotFetchDuringUnauthorizedPause() throws {
        PipelineStubProtocol.set(.init(status: 401, data: Data("{}".utf8)))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.start()
        pipeline.setResetCardDemand(true)
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .unauthorized })
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "the reset endpoint is not called after a 401")

        clock.advance(by: ClaudeQuotaPipeline.bankedResetRefreshInterval)
        pipeline.requestFetch(reason: .scheduled)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1,
            "the main usage request remains paused and reset-card demand cannot bypass it")
    }

    func testResetCardCacheDoesNotWakeOfficialReadsWithoutQuotaDemand() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.start()
        pipeline.setDemand(false)
        pipeline.setResetCardDemand(true)
        pipeline.waitUntilIdle()

        try writeAccount("account-b", email: "b@example.com")
        XCTAssertTrue(pollUntil {
            self.lastIdentity.accountIdentity?.stableID == "claude:account-b:org"
        }, "the account monitor still follows local account changes for cache scoping")
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0,
            "reading relay-card cache and observing an account switch must not send official usage or reset requests")
    }

    func testRelayStartupRestoresNewlySignedInAccountsResetCacheWithoutOfficialRequests() throws {
        try writeAccount("account-b", email: "b@example.com")
        let stateDirectory = directory.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        let payload: [String: Any] = [
            "eligible": true,
            "grants": [[
                "id": "relay-cache-card",
                "type": "full",
                "resets_left": 1,
                "clears": ["five_hour"],
                "ends_at": "2027-01-22T00:00:00Z",
            ]],
        ]
        let cache: [String: Any] = [
            "accountKey": try XCTUnwrap(ClaudeSourceTimeline.accountKey(forStableID: "claude:account-b:org")),
            "fetchedAt": Self.isoFormatter.string(from: Self.start),
            "payload": payload,
        ]
        let data = try JSONSerialization.data(withJSONObject: cache)
        try data.write(to: stateDirectory.appendingPathComponent("claude-reset-cards.json"))

        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.start()
        pipeline.setDemand(false)
        pipeline.setResetCardDemand(true)
        let state = try XCTUnwrap(waitForState(pipeline) { $0.bankedReset?.cards.first?.id == "relay-cache-card" })
        XCTAssertEqual(state.accountEpoch, .initial)
        XCTAssertEqual(state.bankedReset?.availableCount, 1)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0,
            "a relay selected at startup restores the matching account cache without reading Claude's official endpoints")
    }

    func testPendingResetConfirmationDoesNotFetchWithoutOfficialDemand() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.start()
        pipeline.setDemand(true)
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1)

        clock.advance(by: Self.usageFiveReset.timeIntervalSince(Self.start) + 1)
        pipeline.setDemand(false)
        pipeline.tick()
        pipeline.waitUntilIdle()
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1,
            "a pending merge-engine reset confirmation must stay local while the relay is selected")
    }

    private struct RefreshStub: ClaudeExecutableLocating, ClaudeRefreshCommandRunning {
        let action: () -> Void
        func locate() -> String? { "/fixture/claude" }
        func run(executablePath: String, arguments: [String], environment: [String: String], timeout: TimeInterval) -> ModCommandResult? {
            action()
            return .init(exitCode: 0, stdout: "", stderr: "")
        }
    }

    private func makeTokenRefresher(enabled: @escaping () -> Bool = { true }, logs: LockedLines = LockedLines(),
                                    run: @escaping () -> Void) -> ClaudeTokenAutoRefresher {
        let trace = EgressTrace(ip: "203.0.113.7", country: "US", route: .init())
        let guardrail = EgressGuardFixture(.init(enabled: true, allowedIPs: [trace.ip]), reply: .success(trace)).makeGuard()
        var pause: String?
        let cli = RefreshStub(action: run)
        return ClaudeTokenAutoRefresher(isEnabled: enabled, egressGuard: guardrail, route: { .init() },
            probe: { _, _, completion in completion(.success(trace)) }, settings: { nil },
            credentials: { [official] in
                official!.claudeTokenRefreshCredentials()
            }, modAvailability: { .available }, modOperationInProgress: { false }, locator: cli, runner: cli,
            loadPause: { pause }, savePause: { pause = $0 }, now: { [clock] in clock!.now }, log: logs.append)
    }

    func testExpiredTokenRefreshesBeforeFirstQuotaRequest() throws {
        reader.set("token-1", expiresAt: Self.start)
        let refresher = makeTokenRefresher { [reader] in
            reader!.set("token-2", expiresAt: Self.start.addingTimeInterval(3600))
        }
        let pipeline = makePipeline(tokenRefresher: refresher)
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertEqual(PipelineStubProtocol.authorizationHeaders.first, "Bearer token-2")
        XCTAssertEqual(refresher.state, .succeeded(at: Self.start))
    }

    func testInvalidRefreshStillDelivers401AndOnlyRunsOnce() throws {
        reader.set("token-1", expiresAt: Self.start)
        PipelineStubProtocol.set(.init(status: 401))
        let logs = LockedLines()
        let refresher = makeTokenRefresher(logs: logs) {}
        let pipeline = makePipeline(tokenRefresher: refresher)
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.failure == .unauthorized })
        quiet(pipeline)
        XCTAssertTrue(pipeline.tokenAutoRefreshNeedsRelogin)
        XCTAssertEqual(PipelineStubProtocol.authorizationHeaders, ["Bearer token-1"])
        XCTAssertEqual(logs.all.filter { $0.hasPrefix("token refresh started") }.count, 1)
    }

    func test401RefreshesWhenTokenExpiresDuringRequest() throws {
        // Initially fresh; advance the clock after the stub receives the request, before delivery.
        let expiry = Self.start.addingTimeInterval(1)
        reader.set("token-1", expiresAt: expiry)
        let logs = LockedLines()
        PipelineStubProtocol.set(.init(status: 401, beforeDelivery: { [clock] in clock!.advance(by: 1) }))
        let refresher = makeTokenRefresher(logs: logs) { [reader] in
            reader!.set("token-2", expiresAt: Self.start.addingTimeInterval(3600))
            PipelineStubProtocol.set(.init(data: Self.usage))
        }
        let pipeline = makePipeline(tokenRefresher: refresher)
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertEqual(Array(PipelineStubProtocol.authorizationHeaders.prefix(2)), ["Bearer token-1", "Bearer token-2"])
        XCTAssertTrue(logs.all.contains { $0.hasPrefix("token refresh started; trigger=unauthorized") })
    }

    func test401BeforeExpiryDoesNotTriggerTokenRefresh() throws {
        reader.set("token-1", expiresAt: Self.start.addingTimeInterval(3600))
        PipelineStubProtocol.set(.init(status: 401))
        let refresher = makeTokenRefresher { XCTFail("An unexpired credential must not trigger the CLI") }
        let pipeline = makePipeline(tokenRefresher: refresher)
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.failure == .unauthorized })
        quiet(pipeline)
        XCTAssertEqual(refresher.state, .idle)
        XCTAssertFalse(pipeline.tokenAutoRefreshNeedsRelogin)
    }

    // MARK: Egress guard (Issue #686)

    /// Settings and probe replies for the egress guard; the probe never touches the network.
    private final class EgressGuardFixture {
        private let lock = NSLock()
        private var settingsValue: ClaudeEgressGuardSettings
        private var reply: ClaudeEgressGuard.ProbeResult
        private var probeCount = 0
        init(_ settings: ClaudeEgressGuardSettings, reply: ClaudeEgressGuard.ProbeResult) {
            settingsValue = settings
            self.reply = reply
        }
        var settings: ClaudeEgressGuardSettings {
            get { lock.withLock { settingsValue } }
            set { lock.withLock { settingsValue = newValue } }
        }
        func setReply(_ value: ClaudeEgressGuard.ProbeResult) { lock.withLock { reply = value } }
        var probes: Int { lock.withLock { probeCount } }
        func makeGuard() -> ClaudeEgressGuard {
            ClaudeEgressGuard(
                settings: { [self] in settings },
                probe: { [self] completion in
                    let result = lock.withLock { () -> ClaudeEgressGuard.ProbeResult in probeCount += 1; return reply }
                    completion(result)
                },
                diagnostics: { _ in })
        }
    }

    func testEgressGuardSwitchedOffSendsNothingAndShowsNoFailure() throws {
        let fixture = EgressGuardFixture(.disabled, reply: .success(EgressTrace(ip: "203.0.113.7", country: "US")))
        let pipeline = makePipeline(egressGuard: fixture.makeGuard())
        pipeline.requestFetch(reason: .initial)
        let state = try XCTUnwrap(waitForState(pipeline) { $0.officialDisabled })
        XCTAssertNil(state.failure, "official requests turned off is not a failure")
        quiet(pipeline)
        pipeline.requestFetch(reason: .manual)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0, "no request reaches Anthropic while the guard is off")
        XCTAssertEqual(fixture.probes, 0, "the egress IP is not even probed while the guard is off")
    }

    func testEgressGuardMismatchKeepsTheRequestLocal() throws {
        let fixture = EgressGuardFixture(.init(enabled: true, allowedIPs: ["203.0.113.7"]), reply: .success(EgressTrace(ip: "198.51.100.9", country: "US")))
        let pipeline = makePipeline(egressGuard: fixture.makeGuard())
        pipeline.requestFetch(reason: .initial)
        let state = try XCTUnwrap(waitForState(pipeline) { $0.failure == .egressGuard(.mismatch) })
        XCTAssertFalse(state.officialDisabled)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0)
        XCTAssertEqual(fixture.probes, 1)
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("egress_guard; block=mismatch") })
        XCTAssertFalse(diagnosticLines.all.contains { $0.contains("198.51.100.9") }, "the egress IP never enters the log")
    }

    func testEgressGuardUnsupportedRegionKeepsTheRequestLocal() throws {
        let fixture = EgressGuardFixture(.init(enabled: true, allowedIPs: ["203.0.113.7"]),
                                         reply: .success(EgressTrace(ip: "203.0.113.7", country: "CN")))
        let pipeline = makePipeline(egressGuard: fixture.makeGuard())
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .egressGuard(.unsupportedRegion) })
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0, "an allowlisted IP in an unsupported region still sends nothing")
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("egress_guard; block=unsupported_region") })
    }

    func testEgressGuardBlocksWhenTheProxyRouteChangedAfterTheCheck() throws {
        // The probe went through proxy A; the usage request would now go out directly.
        let checkedRoute = CCSwitchProxyConfiguration(httpsProxy: URL(string: "http://127.0.0.1:7890"))
        let fixture = EgressGuardFixture(.init(enabled: true, allowedIPs: ["203.0.113.7"]),
                                         reply: .success(EgressTrace(ip: "203.0.113.7", country: "US", route: checkedRoute)))
        let pipeline = makePipeline(egressGuard: fixture.makeGuard())
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .egressGuard(.checkFailed) })
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0, "a usage request never takes a route the guard did not check")
    }

    func testEgressGuardSwitchedOffAfterThePassSendsNothing() throws {
        // Reads 1–2 are the guard's own check (which passes); from read 3 on — the send-time
        // re-check, as when the switch is turned off while the token is read — it is off.
        let lock = NSLock()
        var reads = 0
        let egressGuard = ClaudeEgressGuard(
            settings: {
                lock.withLock {
                    reads += 1
                    return reads <= 2 ? .init(enabled: true, allowedIPs: ["203.0.113.7"]) : .disabled
                }
            },
            probe: { $0(.success(EgressTrace(ip: "203.0.113.7", country: "US"))) },
            diagnostics: { _ in })
        let pipeline = makePipeline(egressGuard: egressGuard)
        pipeline.requestFetch(reason: .initial)
        let state = try XCTUnwrap(waitForState(pipeline) { $0.officialDisabled })
        XCTAssertNil(state.failure, "switched off is shown as off, not as a failure")
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0, "the stale pass never lets the request out")
    }

    func testEgressGuardCheckFailureAndMissingTargetsBlock() throws {
        let fixture = EgressGuardFixture(.init(enabled: true, allowedIPs: []), reply: .success(EgressTrace(ip: "203.0.113.7", country: "US")))
        let pipeline = makePipeline(egressGuard: fixture.makeGuard())
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .egressGuard(.noTargets) })
        XCTAssertEqual(fixture.probes, 0)

        fixture.settings = .init(enabled: true, allowedIPs: ["203.0.113.7"])
        fixture.setReply(.failure(.urlError(.timedOut)))
        pipeline.egressGuardSettingsChanged()
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .egressGuard(.checkFailed) })
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0)
    }

    func testEgressGuardMatchSendsTheUsageRequest() throws {
        let fixture = EgressGuardFixture(.init(enabled: true, allowedIPs: ["198.51.100.1", "203.0.113.7"]), reply: .success(EgressTrace(ip: "203.0.113.7", country: "US")))
        let pipeline = makePipeline(egressGuard: fixture.makeGuard())
        pipeline.requestFetch(reason: .initial)
        let state = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertNil(state.failure)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1)
        XCTAssertEqual(fixture.probes, 1)
    }

    func testEgressGuardSettingsChangeRetriesAtOnceAfterBlocks() throws {
        let fixture = EgressGuardFixture(.disabled, reply: .success(EgressTrace(ip: "198.51.100.9", country: "US")))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, egressGuard: fixture.makeGuard())
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.officialDisabled })

        // Turned on with the wrong list: blocked, and the automatic retry waits.
        fixture.settings = .init(enabled: true, allowedIPs: ["203.0.113.7"])
        pipeline.egressGuardSettingsChanged()
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .egressGuard(.mismatch) && !$0.officialDisabled })
        pipeline.requestFetch(reason: .scheduled)
        quiet(pipeline)
        XCTAssertEqual(fixture.probes, 1, "an automatic retry after a block waits instead of probing again")
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("skip=egressGuardBlocked") })

        // The right IP is added: the next request goes out at once.
        fixture.settings = .init(enabled: true, allowedIPs: ["203.0.113.7", "198.51.100.9"])
        pipeline.egressGuardSettingsChanged()
        let state = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertNil(state.failure)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1)

        // Switched off again: official requests are off and the failure-free state is kept.
        fixture.settings = .disabled
        pipeline.egressGuardSettingsChanged()
        let off = try XCTUnwrap(waitForState(pipeline) { $0.officialDisabled })
        XCTAssertNil(off.failure)
        XCTAssertFalse(off.windows.isEmpty, "the last values stay visible while official requests are off")
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1)
    }

    // MARK: Restart

    func testRestartShowsLastOfficialValuesWithoutARequestAndDropsAnotherAccount() throws {
        let first = makePipeline()
        first.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(first) { !$0.windows.isEmpty })
        first.flush()
        pipelines.removeAll()

        let sameAccount = makePipeline()
        sameAccount.start()
        let restored = try XCTUnwrap(waitForState(sameAccount) { !$0.windows.isEmpty })
        XCTAssertEqual(restored.windows.map(\.remaining), [77, 59])
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "a restart alone does not read the server")
        sameAccount.flush()
        pipelines.removeAll()

        try writeAccount("account-b", email: "b@example.com")
        let otherAccount = makePipeline()
        otherAccount.start()
        let empty = try XCTUnwrap(waitForState(otherAccount) { _ in true })
        XCTAssertTrue(empty.windows.isEmpty, "another account never inherits the previous account's numbers")
    }

    func testRateLimitCooldownSurvivesRestart() throws {
        PipelineStubProtocol.set(.init(status: 429, headers: ["Retry-After": "1800"]))
        let first = makePipeline()
        first.requestFetch(reason: .initial)
        let limited = try XCTUnwrap(waitForState(first) { $0.failure == .rateLimited })
        XCTAssertNil(limited.updatedAt)
        let until = try XCTUnwrap(first.manualRefreshBlockedUntil())
        XCTAssertEqual(until.timeIntervalSince(Self.start), 1_800, accuracy: 1)
        pipelines.removeAll()

        PipelineStubProtocol.set(.init(data: Self.usage))
        let restarted = makePipeline()
        restarted.requestFetch(reason: .initial)
        quiet(restarted)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "the restarted app waits out the server's cooldown")
        XCTAssertNotNil(restarted.manualRefreshBlockedUntil())
        clock.advance(by: 1_801)
        XCTAssertNil(restarted.manualRefreshBlockedUntil())
        restarted.requestFetch(reason: .manual)
        XCTAssertNotNil(waitForState(restarted) { !$0.windows.isEmpty })
    }

    // MARK: Credentials and accounts

    func testUnauthorizedPausesUntilTheCredentialChangesForTheSameAccount() throws {
        PipelineStubProtocol.set(.init(status: 401))
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .unauthorized })
        clock.advance(by: 600)
        pipeline.requestFetch(reason: .scheduled)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "an unchanged rejected credential is not retried")

        // Same account, refreshed token: reads resume.
        PipelineStubProtocol.set(.init(data: Self.usage))
        reader.set("token-2")
        clock.advance(by: 3) // the credential probe is shared for two seconds
        pipeline.requestFetch(reason: .scheduled)
        let state = waitForState(pipeline) { !$0.windows.isEmpty }
        XCTAssertNil(state?.failure)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 2)
    }

    /// Issue #562: after a 401 the pause outlives a restart, and a manual refresh used to be skipped
    /// without any visible state.
    func testManualRefreshDuringPersistedUnauthorizedPauseShowsLoginExpiredAndRecoversWithTheCredential() throws {
        PipelineStubProtocol.set(.init(status: 401))
        let first = makePipeline()
        first.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(first) { $0.failure == .unauthorized })
        pipelines.removeAll()

        let restarted = makePipeline()
        restarted.requestFetch(reason: .manual)
        quiet(restarted)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "the paused credential is not retried")
        XCTAssertEqual(restarted.latestState?.failure, .unauthorized, "the skipped manual refresh must be visible")
        XCTAssertTrue(restarted.isLoginExpired())
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("skip=unauthorizedPaused") && $0.contains("reasons=manual") },
                      "the skip reason is logged: \(diagnosticLines.all)")

        PipelineStubProtocol.set(.init(data: Self.usage))
        reader.set("token-2")
        clock.advance(by: 3)
        restarted.requestFetch(reason: .manual)
        let state = waitForState(restarted) { !$0.windows.isEmpty }
        XCTAssertNil(state?.failure)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 2)
        XCTAssertFalse(restarted.isLoginExpired(), "the login-expired hint is gone once a read succeeds")
    }

    func testManualRefreshDuringCooldownKeepsTheWaitAndLogsTheSkip() throws {
        PipelineStubProtocol.set(.init(status: 429, headers: ["Retry-After": "1800"]))
        let first = makePipeline()
        first.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(first) { $0.failure == .rateLimited })
        pipelines.removeAll()

        let restarted = makePipeline()
        restarted.requestFetch(reason: .manual)
        quiet(restarted)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1)
        XCTAssertEqual(restarted.latestState?.failure, .rateLimited)
        XCTAssertEqual(restarted.manualRefreshBlockedUntil()?.timeIntervalSince(Self.start) ?? 0, 1_800, accuracy: 1)
        XCTAssertFalse(restarted.isLoginExpired(), "a 429 wait is not a login problem")
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("skip=cooldown") && $0.contains("cooldown_remaining=") })
    }

    func testManualRefreshRightAfterASuccessIsSkippedInsideTheManualWindow() throws {
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { !$0.windows.isEmpty })

        clock.advance(by: 10)
        pipeline.requestFetch(reason: .manual)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "a read inside the manual window is not repeated")
        XCTAssertNil(pipeline.latestState?.failure, "a just-refreshed skip is a hint, not a failure")
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("skip=recentResult") })

        clock.advance(by: 61)
        pipeline.requestFetch(reason: .manual)
        waitForRequests(2)
    }

    func testSameAccountCredentialRefreshKeepsEpochAndScope() throws {
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        let first = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        reader.set("token-2")
        clock.advance(by: 180)
        pipeline.requestFetch(reason: .scheduled)
        let second = try XCTUnwrap(waitForState(pipeline) { $0.updatedAt == Self.start.addingTimeInterval(180) })
        XCTAssertEqual(first.accountEpoch, second.accountEpoch)
        XCTAssertEqual(first.accountScope, second.accountScope)
        XCTAssertFalse((first.accountScope ?? "").contains("a@example.com"), "the scope is an opaque hash")
    }

    /// Issue #584: the state carries the normalized account key that scopes
    /// quota prediction evidence, and it follows the signed-in account.
    func testPredictionAccountKeyIsNormalizedAndTracksTheSignedInAccount() throws {
        XCTAssertNil(ClaudeQuotaPipeline.predictionAccountKey(for: nil))
        XCTAssertNil(ClaudeQuotaPipeline.predictionAccountKey(
            for: AccountIdentity(stableID: "id", email: "  ", idSource: .emailFallback)))
        XCTAssertEqual(ClaudeQuotaPipeline.predictionAccountKey(
            for: AccountIdentity(stableID: "id", email: " A@Example.COM ", idSource: .accountUUID)), "a@example.com")

        // The evidence journal is keyed by the stable account ID, not the
        // email: same-email Claude accounts must stay isolated (PR #587 review).
        XCTAssertNil(ClaudeQuotaPipeline.predictionEvidenceKey(for: nil))
        XCTAssertNil(ClaudeQuotaPipeline.predictionEvidenceKey(
            for: AccountIdentity(stableID: "claude:acc-1:org", email: " ", idSource: .accountUUID)))
        let sameEmailA = AccountIdentity(stableID: "claude:acc-1:org", email: "a@example.com", idSource: .accountUUID)
        let sameEmailB = AccountIdentity(stableID: "claude:acc-2:org", email: "a@example.com", idSource: .accountUUID)
        XCTAssertEqual(ClaudeQuotaPipeline.predictionEvidenceKey(for: sameEmailA), "claude:acc-1:org")
        XCTAssertEqual(ClaudeQuotaPipeline.predictionEvidenceKey(for: sameEmailB), "claude:acc-2:org")
        XCTAssertEqual(ClaudeQuotaPipeline.predictionAccountKey(for: sameEmailA),
                       ClaudeQuotaPipeline.predictionAccountKey(for: sameEmailB), "the menu key stays email-based")

        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        let first = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertEqual(first.predictionAccountKey, "a@example.com")
        XCTAssertEqual(first.predictionEvidenceKey, "claude:account-a:org")

        PipelineStubProtocol.set(.init(data: Self.nextCycle))
        try writeAccount("account-b", email: "B@Example.com")
        let second = try XCTUnwrap(waitForState(pipeline) {
            $0.accountEpoch != first.accountEpoch && !$0.windows.isEmpty
        })
        XCTAssertEqual(second.predictionAccountKey, "b@example.com", "the key is lowercased and never reused across accounts")
        XCTAssertEqual(second.predictionEvidenceKey, "claude:account-b:org")
    }

    func testAccountSwitchClearsOldValuesBumpsEpochAndReadsTheNewAccount() throws {
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        let first = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 180) // one request token refills
        PipelineStubProtocol.set(.init(data: Self.nextCycle))
        try writeAccount("account-b", email: "b@example.com")
        let second = try XCTUnwrap(waitForState(pipeline) { $0.accountEpoch != first.accountEpoch && !$0.windows.isEmpty })
        XCTAssertNotEqual(first.accountScope, second.accountScope)
        XCTAssertEqual(second.windows.first?.remaining, 98, "the new account shows only its own reading")
        XCTAssertEqual(PipelineStubProtocol.requestCount, 2)
    }

    // MARK: Failures keep the last official values

    func testNetworkFailureKeepsValuesAndRecoversOnTheNextRead() throws {
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        PipelineStubProtocol.set(.init(error: URLError(.notConnectedToInternet)))
        clock.advance(by: 180)
        pipeline.requestFetch(reason: .scheduled)
        let failed = try XCTUnwrap(waitForState(pipeline) { $0.failure != nil })
        XCTAssertEqual(failed.failure, .transport(.possibleProxy(.notConnectedToInternet)),
            "connection failures carry both the proxy hint and the original error code")
        XCTAssertEqual(failed.windows.map(\.remaining), [77, 59], "offline keeps the last official numbers")
        XCTAssertEqual(failed.status, .error(at: Self.start, source: .oauthAPI))

        PipelineStubProtocol.set(.init(data: Self.usage))
        clock.advance(by: 360)
        pipeline.requestFetch(reason: .scheduled)
        let recovered = try XCTUnwrap(waitForState(pipeline) { $0.failure == nil && $0.updatedAt == Self.start.addingTimeInterval(540) })
        XCTAssertEqual(recovered.status, .realtime(.oauthAPI, at: Self.start.addingTimeInterval(540)))
    }

    func testMissingCredentialsAndInvalidResponsesAreReportedWithoutLosingValues() throws {
        reader.set(nil)
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .missingCredentials })
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0, "no token means no request")

        reader.set("token-1")
        PipelineStubProtocol.set(.init(data: Data("{}".utf8)))
        clock.advance(by: 180)
        pipeline.requestFetch(reason: .manual)
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .invalidResponse })
    }

    func testSigningInAgainIsPickedUpFromTheAccountFileWithoutAManualRefresh() throws {
        reader.set(nil)
        let recheck = ManualRetryTimer()
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, loginRecheckTimer: recheck)
        pipeline.requestFetch(reason: .initial)
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == .missingCredentials })
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0)

        // `claude auth login` stores a token and rewrites ~/.claude.json for the same account.
        reader.set("token-1")
        try writeAccount("account-a", email: "a@example.com")
        let deadline = Date().addingTimeInterval(3)
        while recheck.delays.isEmpty, Date() < deadline { pipeline.waitUntilIdle(); Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(recheck.delays.first, ClaudeQuotaPipeline.loginRecheckSettleDelay)
        clock.advance(by: ClaudeQuotaPipeline.loginRecheckSettleDelay + 1) // the settle delay outlives the credential cache
        recheck.fireFirst()
        waitForRequests(1)
        XCTAssertNotNil(waitForState(pipeline) { $0.failure == nil && !$0.windows.isEmpty })

        // Healthy again: later rewrites of the file read nothing.
        try writeAccount("account-a", email: "a@example.com")
        quiet(pipeline)
        XCTAssertEqual(recheck.delays.count, 1)
    }

    // MARK: Reset handling

    func testPassingTheResetTimeRequestsConfirmationAndANewCycleIsConfirmed() throws {
        var notified: [Snapshot] = []
        let lock = NSLock()
        let pipeline = makePipeline()
        pipeline.onNotification = { snapshot in lock.lock(); notified.append(snapshot); lock.unlock() }
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        // 03:00Z has passed: the window waits for a fresh official reading.
        clock.advance(by: 5 * 3_600)
        PipelineStubProtocol.set(.init(data: Self.nextCycle))
        pipeline.tick()
        waitForRequests(2)
        let confirmed = try XCTUnwrap(waitForState(pipeline) { $0.windows.first?.remaining == 98 })
        XCTAssertEqual(confirmed.status, .realtime(.oauthAPI, at: clock.now))
        lock.lock()
        XCTAssertEqual(notified.last?.officialQuotaWindows.first?.remaining, 98, "the confirmed new cycle reaches the notification rules")
        lock.unlock()
    }

    func testStaleReadingAfterTheResetTimeStaysPendingUntilConfirmed() throws {
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 5 * 3_600)
        PipelineStubProtocol.set(.init(data: Self.usage)) // server still reports the old cycle
        pipeline.tick()
        waitForRequests(2)
        let state = try XCTUnwrap(waitForState(pipeline) {
            if case .resetPending = $0.status { return true }
            return false
        })
        XCTAssertEqual(state.windows.first?.remaining, 100,
                       "an old-cycle reading is not a confirmation; the card shows the window as already reset")
    }

    /// Issue #580: crossing the reset deadline inside the automatic minimum interval still
    /// dispatches the official confirmation immediately instead of skipping it.
    func testResetConfirmationDispatchesImmediatelyDespiteRecentSuccess() throws {
        PipelineStubProtocol.set(.init(data: Self.nearReset))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration)
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        clock.advance(by: 120) // past the five-hour deadline, inside the 5-minute minimum interval
        PipelineStubProtocol.set(.init(data: Self.nextCycle))
        pipeline.tick()
        waitForRequests(2)

        let confirmed = try XCTUnwrap(waitForState(pipeline) { $0.windows.first?.remaining == 98 })
        XCTAssertEqual(confirmed.status, .realtime(.oauthAPI, at: clock.now), "the new cycle is confirmed without waiting")
    }

    /// Issue #580: while the reset waits for official confirmation, a manual refresh reaches
    /// the server instead of being silently skipped by the recent-result window.
    func testManualRefreshDuringPendingResetReachesTheServerAndExplainsItself() throws {
        PipelineStubProtocol.set(.init(data: Self.nearReset))
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration)
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        clock.advance(by: 120)
        // The confirmation request fails to parse, so no success updates the suppression window.
        PipelineStubProtocol.set(.init(data: Data("not json".utf8)))
        pipeline.tick()
        waitForRequests(2)
        quiet(pipeline)
        XCTAssertEqual(pipeline.latestState?.display.state, .resetPendingConfirmation)

        // 121 s clears the failure backoff while staying inside Claude V1's 5-minute manual window.
        clock.advance(by: 121)
        PipelineStubProtocol.set(.init(data: Self.nextCycle))
        pipeline.requestFetch(reason: .manual)
        waitForRequests(3)
        let confirmed = try XCTUnwrap(waitForState(pipeline) { $0.windows.first?.remaining == 98 })
        XCTAssertEqual(confirmed.status, .realtime(.oauthAPI, at: clock.now))
    }

    /// Issue #580: an unconfirmed reset keeps retrying the official read on a 1 → 2 minute
    /// cadence until the new cycle arrives.
    func testPendingResetRetriesConfirmationUntilTheNewCycleArrives() throws {
        PipelineStubProtocol.set(.init(data: Self.nearReset))
        let retryTimer = ManualRetryTimer()
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, confirmationTimer: retryTimer)
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        clock.advance(by: 120)
        PipelineStubProtocol.set(.init(data: Data("not json".utf8)))
        pipeline.tick()
        waitForRequests(2)
        quiet(pipeline)
        XCTAssertEqual(retryTimer.delays, [60], "the first retry is armed one minute out")

        clock.advance(by: 121) // past the failure backoff
        PipelineStubProtocol.set(.init(data: Self.nextCycle))
        retryTimer.fireFirst()
        waitForRequests(3)
        let confirmed = try XCTUnwrap(waitForState(pipeline) { $0.windows.first?.remaining == 98 })
        XCTAssertEqual(confirmed.status, .realtime(.oauthAPI, at: clock.now))
        XCTAssertEqual(retryTimer.delays, [60, 120], "the cadence backs off while confirmation is pending")
    }

    /// A window past its reset with no newer reading shows as already reset (untouched, full
    /// window length) instead of the stale reading; the card projects "now + length" for display.
    func testCardWindowShowsAlreadyResetWhilePending() {
        let display = QuotaWindowDisplay(
            kind: .fiveHour, usedPercentage: 70, resetsAt: Self.start.addingTimeInterval(-60),
            isEstimated: false, state: .resetPendingConfirmation, hoverTextKey: "quota.merge.hover.reset_pending_confirmation")
        let model = QuotaDisplayModel(
            windows: [display], isEstimated: false,
            state: .resetPendingConfirmation, hoverTextKey: "quota.merge.hover.reset_pending_confirmation")
        let windows = ClaudeQuotaPipeline.cardWindows(from: model, now: Self.start)
        XCTAssertEqual(windows.map(\.kind), [.fiveHour])
        XCTAssertEqual(windows.first?.remaining, 100)
        XCTAssertEqual(windows.first?.reset, ResponseParsingSupport.resetDescription(5 * 3_600, now: Self.start))
        XCTAssertNil(windows.first?.resetAt, "no server reset yet; the card projects now + 5h when drawing")
        let projected = windows.first?.projectingIdleReset(now: Self.start)
        XCTAssertEqual(projected?.resetAt, Self.start.addingTimeInterval(5 * 3_600))

        // Outside the pending state an unknown reset stays unknown.
        let inProgress = QuotaWindowDisplay(
            kind: .fiveHour, usedPercentage: 70, resetsAt: Self.start.addingTimeInterval(-60),
            isEstimated: false, state: .inProgress, hoverTextKey: "quota.merge.hover.in_progress")
        let plain = ClaudeQuotaPipeline.cardWindows(
            from: QuotaDisplayModel(windows: [inProgress], isEstimated: false, state: .inProgress, hoverTextKey: "quota.merge.hover.in_progress"),
            now: Self.start)
        XCTAssertNil(plain.first?.reset)
    }

    // MARK: Manual-test fixtures (PR "如何人工测试" steps 6 and 7)

    func testDocumentedCooldownFileDisablesReadsAfterRestart() throws {
        let stateDirectory = directory.appendingPathComponent("state", isDirectory: true)
        try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
        let json: [String: Any] = ["cooldownUntil": Self.start.timeIntervalSince1970 + 3_600,
                                   "consecutiveRateLimitBackoffs": 1, "isUnauthorizedPaused": false]
        try JSONSerialization.data(withJSONObject: json).write(to: stateDirectory.appendingPathComponent("claude-fetch-scheduler.json"))
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 0, "no request while the cooldown lasts")
        XCTAssertEqual(try XCTUnwrap(pipeline.manualRefreshBlockedUntil()).timeIntervalSince(Self.start), 3_600, accuracy: 1)
    }

    func testDocumentedResetTimeEditMakesTheWindowPendingAfterRestart() throws {
        let first = makePipeline()
        first.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(first) { !$0.windows.isEmpty })
        first.flush()
        pipelines.removeAll()

        // Same edit as the documented python snippet: every `resetsAt` becomes ten minutes ago, as
        // seconds since 2001-01-01 (JSONEncoder's Date format).
        let file = directory.appendingPathComponent("state/claude-quota-merge.json")
        let reference = Self.start.timeIntervalSince1970 - 978_307_200 - 600
        func fix(_ value: Any) -> Any {
            if var dictionary = value as? [String: Any] {
                for (key, inner) in dictionary {
                    dictionary[key] = key == "resetsAt" && inner is NSNumber ? reference : fix(inner)
                }
                return dictionary
            }
            if let array = value as? [Any] { return array.map(fix) }
            return value
        }
        let edited = fix(try JSONSerialization.jsonObject(with: Data(contentsOf: file)))
        try JSONSerialization.data(withJSONObject: edited).write(to: file)

        let restarted = makePipeline()
        restarted.start()
        restarted.setDemand(true)
        restarted.tick()
        let pending = try XCTUnwrap(waitForState(restarted) {
            if case .resetPending = $0.status { return true }
            return false
        })
        XCTAssertEqual(pending.display.window(for: .fiveHour)?.state, .resetPendingConfirmation)
        // The next read of the new cycle confirms the reset and clears the pending state.
        PipelineStubProtocol.set(.init(data: Self.nextCycle))
        clock.advance(by: 5 * 3_600)
        restarted.tick()
        let confirmed = try XCTUnwrap(waitForState(restarted) { $0.windows.first?.remaining == 98 })
        XCTAssertEqual(confirmed.status, .realtime(.oauthAPI, at: clock.now))
    }

    // MARK: - Mod snapshots through the inbox (Issue #596)

    private func mergeWindowKeys(_ pipeline: ClaudeQuotaPipeline) -> Set<String> {
        Set((pipeline.mergeStateForDiagnostics?.windows ?? [:]).keys)
    }

    func testAccountSwitchNotifiesTheModSnapshotEventSink() throws {
        final class EventBox {
            private let lock = NSLock()
            private var values: [ClaudeQuotaPipeline.ModSnapshotEvent] = []
            func append(_ value: ClaudeQuotaPipeline.ModSnapshotEvent) { lock.lock(); values.append(value); lock.unlock() }
            func snapshot() -> [ClaudeQuotaPipeline.ModSnapshotEvent] { lock.lock(); defer { lock.unlock() }; return values }
        }
        let events = EventBox()
        let pipeline = makePipeline(withInbox: true)
        pipeline.modSnapshotEventSink = { if case .formatChecked = $0.kind { return }; events.append($0) }
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        let first = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertFalse(events.snapshot().contains { $0.kind == .accountChanged })

        try writeAccount("account-b", email: "b@example.com")
        _ = try XCTUnwrap(waitForState(pipeline) { $0.accountEpoch != first.accountEpoch && !$0.windows.isEmpty })
        XCTAssertTrue(
            pollUntil { events.snapshot().contains { $0.kind == .accountChanged } },
            "an account switch must tell the settings entry to drop the old account's evidence")
    }

    func testModSnapshotEventSinkReceivesAcceptancesAndInboxRejections() throws {
        final class EventBox {
            private let lock = NSLock()
            private var values: [ClaudeQuotaPipeline.ModSnapshotEvent] = []
            func append(_ value: ClaudeQuotaPipeline.ModSnapshotEvent) { lock.lock(); values.append(value); lock.unlock() }
            func snapshot() -> [ClaudeQuotaPipeline.ModSnapshotEvent] { lock.lock(); defer { lock.unlock() }; return values }
        }
        let events = EventBox()
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.modSnapshotEventSink = { if case .formatChecked = $0.kind { return }; events.append($0) }  // format verdicts are covered by SnapshotInboxTests
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertTrue(events.snapshot().isEmpty, "official reads never produce Mod snapshot events")

        // A changed snapshot on the official cycle is accepted: one processed event per window.
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        XCTAssertTrue(pollUntil { events.snapshot().count >= 2 })
        let acceptances = events.snapshot().prefix(2)
        for (event, window) in zip(acceptances, [QuotaWindowKind.fiveHour, .sevenDay]) {
            XCTAssertEqual(event.kind, .processed(accepted: true))
            XCTAssertEqual(event.window, window)
            XCTAssertEqual(event.observedAt, Self.start.addingTimeInterval(310))
        }

        // A snapshot from a foreign account is rejected before emission and reported once.
        try placeModSnapshot(
            five: 30, seven: 50, observedAt: Self.start.addingTimeInterval(320),
            emailHash: "sha256:0000000000000000000000000000000000000000000000000000000000000000",
            as: "foreign.json")
        XCTAssertTrue(pollUntil { events.snapshot().count >= 3 })
        XCTAssertEqual(events.snapshot().count, 3, "no extra events beyond two acceptances and one rejection")
        XCTAssertEqual(events.snapshot()[2].kind, .rejected(reason: .accountEmailHashMismatch))
        XCTAssertNil(events.snapshot()[2].window)
    }

    func testStaleModSnapshotBeforeTheFirstOfficialReadIsNotReportedAsRejected() throws {
        final class EventBox {
            private let lock = NSLock()
            private var values: [ClaudeQuotaPipeline.ModSnapshotEvent] = []
            func append(_ value: ClaudeQuotaPipeline.ModSnapshotEvent) { lock.lock(); values.append(value); lock.unlock() }
            func snapshot() -> [ClaudeQuotaPipeline.ModSnapshotEvent] { lock.lock(); defer { lock.unlock() }; return values }
        }
        let events = EventBox()
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.modSnapshotEventSink = { if case .formatChecked = $0.kind { return }; events.append($0) }
        pipeline.start()

        // Found at launch, written before this account became active, with no official reading to
        // check it against yet: dropped, but it must not leave a "rejected" status behind.
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(-3600))
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.unverifiedSnapshotRejections } >= 1 })
        quiet(pipeline)
        XCTAssertTrue(events.snapshot().isEmpty)
    }

    func testStaleModSnapshotAfterRestartWithRestoredOfficialStateIsNotReportedUntilTheOfficialReadLands() throws {
        final class EventBox {
            private let lock = NSLock()
            private var values: [ClaudeQuotaPipeline.ModSnapshotEvent] = []
            func append(_ value: ClaudeQuotaPipeline.ModSnapshotEvent) { lock.lock(); values.append(value); lock.unlock() }
            func snapshot() -> [ClaudeQuotaPipeline.ModSnapshotEvent] { lock.lock(); defer { lock.unlock() }; return values }
        }
        // First run: an official read is merged and persisted.
        let first = makePipeline(configuration: claudeV1TestConfiguration)
        first.start()
        first.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(first) { !$0.windows.isEmpty })
        quiet(first)

        // Restart with the same account: the persisted official state comes back, but this launch
        // has not read the official quota yet.
        let events = EventBox()
        let second = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        second.modSnapshotEventSink = { if case .formatChecked = $0.kind { return }; events.append($0) }
        second.start()
        try placeModSnapshot(
            five: 90, seven: 95, observedAt: Self.start.addingTimeInterval(1),
            fiveReset: Self.start.addingTimeInterval(100_000), sevenReset: Self.start.addingTimeInterval(200_000))
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.unverifiedSnapshotRejections } >= 1 })
        quiet(second)
        XCTAssertTrue(events.snapshot().isEmpty, "the restored cache is not an official read of this launch")

        // Once the official read lands, a snapshot on another cycle is a real conflict again.
        let requestsBefore = PipelineStubProtocol.requestCount
        clock.advance(by: 600)
        second.requestFetch(reason: .manual)
        XCTAssertTrue(pollUntil { PipelineStubProtocol.requestCount > requestsBefore })
        quiet(second)
        try placeModSnapshot(
            five: 91, seven: 96, observedAt: Self.start.addingTimeInterval(2),
            fiveReset: Self.start.addingTimeInterval(100_000), sevenReset: Self.start.addingTimeInterval(200_000),
            as: "after-official-read.json")
        XCTAssertTrue(pollUntil { events.snapshot().contains { $0.kind == .rejected(reason: .cycleUnverified) } })
    }

    func testRestartReportsRestoredLiveModReadingsAsAcceptedOnlyWhileFresh() throws {
        final class EventBox {
            private let lock = NSLock()
            private var values: [ClaudeQuotaPipeline.ModSnapshotEvent] = []
            func append(_ value: ClaudeQuotaPipeline.ModSnapshotEvent) { lock.lock(); values.append(value); lock.unlock() }
            func snapshot() -> [ClaudeQuotaPipeline.ModSnapshotEvent] { lock.lock(); defer { lock.unlock() }; return values }
        }
        // First run: an official read, then a Mod snapshot that is displayed and persisted.
        let first = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        first.start()
        first.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(first) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        let observedAt = Self.start.addingTimeInterval(310)
        try placeModSnapshot(five: 25, seven: 42, observedAt: observedAt)
        _ = try XCTUnwrap(waitForState(first) { $0.windows.first?.remaining == 75 })
        quiet(first)

        // Restart while the Mod readings are still valid: the card shows them as live, so the
        // settings entry hears they were accepted instead of calling the Mod silent.
        let events = EventBox()
        let second = makePipeline(configuration: claudeV1TestConfiguration)
        second.modSnapshotEventSink = { if case .formatChecked = $0.kind { return }; events.append($0) }
        second.start()
        quiet(second)
        XCTAssertEqual(events.snapshot().map(\.kind), [.processed(accepted: true), .processed(accepted: true)])
        XCTAssertEqual(events.snapshot().map(\.window), [.fiveHour, .sevenDay])
        XCTAssertEqual(events.snapshot().map(\.observedAt), [observedAt, observedAt])
        quiet(second)

        // Restart after the readings expired: nothing live to report.
        clock.advance(by: 24 * 3_600)
        let expiredEvents = EventBox()
        let third = makePipeline(configuration: claudeV1TestConfiguration)
        third.modSnapshotEventSink = { if case .formatChecked = $0.kind { return }; expiredEvents.append($0) }
        third.start()
        quiet(third)
        XCTAssertTrue(expiredEvents.snapshot().isEmpty)
    }

    func testModSnapshotDisplaysAndSuppressesAutomaticReadsWhileFresh() throws {
        let pipeline = makePipeline(
            configuration: claudeV1TestConfiguration, withTracker: true, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        // A changed snapshot on the official cycle is displayed and counts as evidence.
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        let realtime = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertEqual(realtime.display.window(for: .fiveHour)?.usedPercentage, 25)
        XCTAssertEqual(realtime.display.window(for: .sevenDay)?.usedPercentage, 42)

        // Past the official minimum interval, a scheduled read is skipped as realtime-fresh.
        pipeline.requestFetch(reason: .scheduled)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1)
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("skip=realtimeSourceFresh") })

        // Past the manual window and still fresh, a manual refresh is served by the free path
        // and the notice reports the local source.
        clock.advance(by: 61)
        pipeline.requestFetch(reason: .manual)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1)

        // A byte-identical snapshot rewrite (same production time) is a whole-snapshot replay:
        // the inbox does not even emit it, so it can neither refresh the display nor extend
        // freshness. (A same-value snapshot with a later production time is evidence; see
        // the #634 tests.) Had it been emitted as evidence, the tracker would stay fresh
        // until start+486 and both the notice and the scheduled read below would disagree.
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.suppressedReplayCount } >= 1 })
        clock.advance(by: 65) // start+431; the changed snapshot's evidence expired at start+430
        pipeline.requestFetch(reason: .scheduled)
        waitForRequests(2)
    }

    func testModSnapshotOnAnUnrelatedCycleIsRejectedAfterOfficialBaseline() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        try placeModSnapshot(
            five: 90, seven: 95, observedAt: Self.start.addingTimeInterval(1),
            fiveReset: Self.start.addingTimeInterval(100_000), sevenReset: Self.start.addingTimeInterval(200_000))
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil {
            inbox.adapters.contains { adapter in
                if case let .degraded(reason) = adapter.health,
                   reason.contains("cycle_unverified_against_official") { return true }
                return false
            }
        }, "a snapshot that cannot be tied to the official cycle is rejected as a whole")
        let state = try XCTUnwrap(pipeline.latestState)
        XCTAssertEqual(state.display.window(for: .fiveHour)?.usedPercentage, 23)
        XCTAssertEqual(state.display.window(for: .sevenDay)?.usedPercentage, 41)
        XCTAssertEqual(state.status, .realtime(.oauthAPI, at: Self.start))
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "rejected Mod data must not suppress the official read")
        XCTAssertEqual(mergeWindowKeys(pipeline), ["five_hour", "seven_day"])
    }

    func testModSnapshotStartingAnUnstartedOfficialWindowIsAcceptedWithinOneWindowLength() throws {
        PipelineStubProtocol.set(.init(data: Data(
            #"{"five_hour":{"utilization":0,"resets_at":null},"seven_day":{"utilization":41,"resets_at":"2023-11-20T00:00:00Z"}}"#.utf8)))
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        let inbox = try XCTUnwrap(lastInbox)

        // A reset beyond one five-hour window cannot belong to the cycle the first use started.
        try placeModSnapshot(
            five: 2, seven: 41, observedAt: Self.start.addingTimeInterval(5),
            fiveReset: Self.start.addingTimeInterval(6 * 3600))
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.unverifiedSnapshotRejections } >= 1 })
        quiet(pipeline)
        XCTAssertEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 0)

        // A legacy snapshot without an organization hash cannot be attributed by the range check.
        try placeModSnapshot(
            five: 2, seven: 41, observedAt: Self.start.addingTimeInterval(7),
            fiveReset: Self.start.addingTimeInterval(5 * 3600), organization: nil)
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.unverifiedSnapshotRejections } >= 2 })
        quiet(pipeline)
        XCTAssertEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 0)
        // One file write can reach the watcher more than once, so a rejected snapshot may be counted
        // twice; what matters below is that the valid snapshot adds no rejection of its own.
        let rejectionsBeforeAttributed = inbox.queue.sync { inbox.unverifiedSnapshotRejections }

        // The first use of the unstarted window is attributed before the official read catches up.
        try placeModSnapshot(
            five: 2, seven: 41, observedAt: Self.start.addingTimeInterval(10),
            fiveReset: Self.start.addingTimeInterval(5 * 3600))
        let attributed = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 2 })
        XCTAssertTrue(attributed.status.isNativeRealtime)
        XCTAssertEqual(inbox.queue.sync { inbox.unverifiedSnapshotRejections }, rejectionsBeforeAttributed)

        // A later snapshot on an earlier cycle must not replace the cycle the Mod already holds.
        try placeModSnapshot(
            five: 1, seven: 41, observedAt: Self.start.addingTimeInterval(20),
            fiveReset: Self.start.addingTimeInterval(4 * 3600))
        quiet(pipeline)
        let held = try XCTUnwrap(pipeline.latestState?.display.window(for: .fiveHour))
        XCTAssertEqual(held.usedPercentage, 2)
        XCTAssertEqual(held.resetsAt, Self.start.addingTimeInterval(5 * 3600))
    }

    /// The official API is unreachable when the five-hour window ends, so a legacy Mod snapshot
    /// (no organization hash) confirms the next cycle and the engine drops the official baseline.
    private func confirmResetWithLegacyModSnapshot(
        _ pipeline: ClaudeQuotaPipeline, newReset: Date
    ) throws -> SnapshotInbox {
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        let inbox = try XCTUnwrap(lastInbox)
        clock.advance(by: 5 * 3_600)
        pipeline.tick()
        _ = try XCTUnwrap(waitForState(pipeline) {
            if case .resetPending = $0.status { return true }
            return false
        })
        try placeModSnapshot(
            five: 0, seven: 41, observedAt: clock.now.addingTimeInterval(1), fiveReset: newReset,
            organization: nil)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.resetsAt == newReset })
        return inbox
    }

    func testLegacyModSnapshotsOfTheCycleItConfirmedAreAcceptedWithoutOfficialBaseline() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        let newReset = Self.start.addingTimeInterval(10 * 3600)
        let inbox = try confirmResetWithLegacyModSnapshot(pipeline, newReset: newReset)
        XCTAssertEqual(inbox.queue.sync { inbox.unverifiedSnapshotRejections }, 0)

        try placeModSnapshot(
            five: 4, seven: 41, observedAt: clock.now.addingTimeInterval(60), fiveReset: newReset,
            organization: nil)
        let advanced = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 4 })
        XCTAssertEqual(advanced.display.window(for: .fiveHour)?.resetsAt, newReset)
        XCTAssertEqual(inbox.queue.sync { inbox.unverifiedSnapshotRejections }, 0)
    }

    func testLegacyModSnapshotOnAnotherCycleIsStillRejectedAfterModConfirmedReset() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        let newReset = Self.start.addingTimeInterval(10 * 3600)
        let inbox = try confirmResetWithLegacyModSnapshot(pipeline, newReset: newReset)

        for (index, reset) in [newReset.addingTimeInterval(3600), newReset.addingTimeInterval(-3600)].enumerated() {
            try placeModSnapshot(
                five: 5, seven: 41, observedAt: clock.now.addingTimeInterval(60 + Double(index)), fiveReset: reset,
                organization: nil)
            XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.unverifiedSnapshotRejections } >= index + 1 })
        }
        quiet(pipeline)
        let held = try XCTUnwrap(pipeline.latestState?.display.window(for: .fiveHour))
        XCTAssertEqual(held.usedPercentage, 0)
        XCTAssertEqual(held.resetsAt, newReset)
    }

    func testModReadingBelowTheOfficialValueWithinToleranceStillCountsAsLiveEvidence() throws {
        let pipeline = makePipeline(
            configuration: claudeV1TestConfiguration, withTracker: true, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        // The official API says 41 for the 7-day window; the Mod rounds it down to 40. The display
        // never moves backwards, yet the Mod window is evidence that the local source is alive.
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 40, observedAt: Self.start.addingTimeInterval(310))
        let realtime = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertEqual(realtime.display.window(for: .fiveHour)?.usedPercentage, 25)
        XCTAssertEqual(realtime.display.window(for: .sevenDay)?.usedPercentage, 41, "the display never moves backwards")

        pipeline.requestFetch(reason: .scheduled)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "both windows are fresh local evidence")
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("skip=realtimeSourceFresh") })
    }

    func testModBelowDisplayWithinToleranceLabelsTheSlotAsModWithoutChangingValues() throws {
        let pipeline = makePipeline(
            configuration: claudeV1TestConfiguration, withTracker: true, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        let official = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertEqual(official.status.liveSource, .oauthAPI)

        // Both Mod values sit one point below the official ones: evidence only, never displayed.
        clock.advance(by: 5)
        try placeModSnapshot(five: 22, seven: 40, observedAt: Self.start.addingTimeInterval(5))
        let live = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertEqual(live.display.window(for: .fiveHour)?.usedPercentage, 23)
        XCTAssertEqual(live.display.window(for: .sevenDay)?.usedPercentage, 41)

        // Once the Mod stops renewing, the label follows the displayed (official) reading again.
        clock.advance(by: 130)
        pipeline.tick()
        pipeline.waitUntilIdle()
        let stale = try XCTUnwrap(pipeline.latestState)
        XCTAssertNotEqual(stale.status.liveSource, .mod)
        XCTAssertEqual(stale.display.window(for: .fiveHour)?.usedPercentage, 23)
        XCTAssertEqual(stale.display.window(for: .sevenDay)?.usedPercentage, 41)
    }

    func testRescannedOldModSnapshotDoesNotCreateFreshness() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(5))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })

        // Later the same file is rewritten byte for byte (inbox rescan): the whole-snapshot
        // replay is suppressed upstream and the freshness measured from the snapshot's own
        // observation time has long expired, so nothing turns fresh.
        clock.advance(by: 300)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(5))
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.suppressedReplayCount } >= 1 })
        pipeline.requestFetch(reason: .scheduled)
        waitForRequests(2)
        // The resumed official read recalibrates the display, as it always may.
        _ = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 23 })
    }

    func testRejectedSnapshotDoesNotBecomeTheReplayBaseline() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        let inbox = try XCTUnwrap(lastInbox)

        // A snapshot from a concurrent session that the merge engine rejects (usage would
        // move backwards) must not overwrite the replay baseline.
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(5))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        clock.advance(by: 305)
        try placeModSnapshot(five: 24, seven: 41, observedAt: Self.start.addingTimeInterval(310))
        XCTAssertTrue(pollUntil {
            self.diagnosticLines.all.contains { $0.contains("reason=usage_decreased_within_cycle") }
        })

        // The previously adopted values arrive again: they are a replay of the adopted
        // baseline, not new evidence, and must not re-extend freshness. Had the rejected
        // snapshot become the baseline, this write would be emitted and adopted again.
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(5))
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.suppressedReplayCount } >= 1 })
        clock.advance(by: 75) // start+380; the adopted evidence expired at start+125
        pipeline.requestFetch(reason: .scheduled)
        waitForRequests(2)
    }

    func testSnapshotRejectedBeforeTheOfficialBaselineDoesNotSuppressTheSameValueLater() throws {
        // Startup race: the inbox scan delivers a snapshot before any official read exists,
        // so the merge engine rejects it. It must not become the replay baseline either.
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(1))
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertEqual(inbox.queue.sync { inbox.suppressedReplayCount }, 0)

        // The same values measured again, now with the official baseline in place: fresh
        // evidence, displayed instead of being filtered as a replay of a rejected snapshot.
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(10))
        let attributed = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertEqual(attributed.display.window(for: .fiveHour)?.usedPercentage, 25)
    }

    func testModSupersetWindowsAndForeignInboxSourcesNeverReachTheClaudeEngine() throws {
        try FileManager.default.createDirectory(at: inboxDirectoryURL, withIntermediateDirectories: true)
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        // Mod superset: the extra windows must not create engine state or reset confirmations.
        let superset: [String: Any] = [
            "updated_at": Self.isoFormatter.string(from: Self.start.addingTimeInterval(1)),
            "five_hour": ["used_percentage": 90, "resets_at": Self.isoFormatter.string(from: Self.start.addingTimeInterval(100_000))],
            "seven_day": ["used_percentage": 95, "resets_at": Self.isoFormatter.string(from: Self.start.addingTimeInterval(200_000))],
            "source": "balancebar-mod",
            "account": ["email_hash": SnapshotInbox.emailHash("a@example.com")],
            "windows": [
                ["kind": "five_hour", "used_percentage": 90],
                ["kind": "seven_day", "used_percentage": 95],
                ["kind": "sonnet_context", "used_percentage": 12],
                ["kind": "extra_usage", "used_percentage": 35],
            ],
        ]
        try JSONSerialization.data(withJSONObject: superset)
            .write(to: inboxDirectoryURL.appendingPathComponent("balancebar-mod-superset.json"))
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil {
            // The official cycle is known, so the superset snapshot is rejected wholesale by the
            // cycle verification and never displays.
            inbox.adapters.contains { adapter in
                if case let .degraded(reason) = adapter.health,
                   reason.contains("cycle_unverified_against_official") { return true }
                return false
            }
        })

        // An unrelated inbox source with plausible values must be ignored entirely.
        let foreign: [String: Any] = [
            "updated_at": Self.isoFormatter.string(from: Self.start.addingTimeInterval(1)),
            "five_hour": ["used_percentage": 24, "resets_at": Self.isoFormatter.string(from: Self.usageFiveReset)],
            "source": "some-other-tool",
        ]
        try JSONSerialization.data(withJSONObject: foreign)
            .write(to: inboxDirectoryURL.appendingPathComponent("foreign.json"))
        quiet(pipeline)
        XCTAssertEqual(mergeWindowKeys(pipeline), ["five_hour", "seven_day"])
        let state = try XCTUnwrap(pipeline.latestState)
        XCTAssertEqual(state.display.window(for: .fiveHour)?.usedPercentage, 23)
        XCTAssertEqual(state.display.window(for: .sevenDay)?.usedPercentage, 41)
    }

    func testAccountSwitchRejectsThePreviousAccountModSnapshots() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(5))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })

        try writeAccount("account-b", email: "b@example.com")
        // The switch clears the card and reads the new account officially.
        _ = try XCTUnwrap(waitForState(pipeline) {
            $0.display.window(for: .fiveHour)?.usedPercentage == 23
                && $0.display.window(for: .fiveHour)?.state == .inProgress
        })
        // The old account's snapshot cannot prove it belongs to account B.
        try placeModSnapshot(five: 30, seven: 43, observedAt: Self.start.addingTimeInterval(10))
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil { inbox.adapters.contains { adapter in
            if case let .degraded(reason) = adapter.health, reason.contains("does not match") { return true }
            return false
        } }, "the foreign snapshot should be rejected by the inbox")
        quiet(pipeline)
        XCTAssertEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 23)

        // Account B's own snapshot is attributed and displayed.
        try placeModSnapshot(five: 24, seven: 42, observedAt: Self.start.addingTimeInterval(20), email: "b@example.com")
        let attributed = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertEqual(attributed.display.window(for: .fiveHour)?.usedPercentage, 24)
    }

    func testConcurrentModSessionUsageRegressionIsRejected() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        try placeModSnapshot(five: 26, seven: 42, observedAt: Self.start.addingTimeInterval(5))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 26 })

        // A concurrent session wrote an older measurement later: the display never regresses.
        try placeModSnapshot(five: 24, seven: 42, observedAt: Self.start.addingTimeInterval(10))
        XCTAssertTrue(pollUntil {
            self.diagnosticLines.all.contains { $0.contains("reason=usage_decreased_within_cycle") }
        })
        quiet(pipeline)
        XCTAssertEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 26)

        // Growth is still accepted.
        try placeModSnapshot(five: 27, seven: 42, observedAt: Self.start.addingTimeInterval(15))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 27 })
    }

    func testModSnapshotUnverifiableAgainstOfficialCycleFallsBackToOfficial() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        let inbox = try XCTUnwrap(lastInbox)

        // The snapshot only carries an email hash; a different cycle cannot be tied to this
        // account's official calibration, so the whole snapshot is rejected.
        try placeModSnapshot(
            five: 24, seven: 42, observedAt: Self.start.addingTimeInterval(5),
            fiveReset: Self.start.addingTimeInterval(50_000), sevenReset: Self.start.addingTimeInterval(90_000))
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.unverifiedSnapshotRejections } >= 1 })
        XCTAssertEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 23)

        // Mixed cycles: one matching window must not carry a snapshot whose other window
        // fails verification (no A's 5h next to B's 7d).
        try placeModSnapshot(
            five: 24, seven: 42, observedAt: Self.start.addingTimeInterval(6),
            sevenReset: Self.start.addingTimeInterval(90_000))
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.unverifiedSnapshotRejections } >= 2 })
        quiet(pipeline)
        XCTAssertEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 23)

        // Without reset times the cycle cannot be verified either.
        try placeModSnapshot(five: 24, seven: 42, observedAt: Self.start.addingTimeInterval(7), omitResets: true)
        XCTAssertTrue(pollUntil { inbox.queue.sync { inbox.unverifiedSnapshotRejections } >= 3 })
        quiet(pipeline)
        XCTAssertEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 23)

        // The same values on the official cycle are attributed and displayed.
        try placeModSnapshot(five: 24, seven: 42, observedAt: Self.start.addingTimeInterval(10))
        let attributed = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertEqual(attributed.display.window(for: .fiveHour)?.usedPercentage, 24)
    }

    func testFreshModSnapshotOverridesUnauthorizedErrorStatus() throws {
        let pipeline = makePipeline(
            configuration: claudeV1TestConfiguration, withTracker: true, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        PipelineStubProtocol.set(.init(status: 401))
        clock.advance(by: 600)
        pipeline.requestFetch(reason: .manual)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.failure == .unauthorized })

        try placeModSnapshot(five: 24, seven: 41, observedAt: clock.now)
        let state = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertEqual(state.failure, .unauthorized, "the official read is still paused; only the card status recovers")

        // Past the real-time freshness (the default 2 minutes) the reading is no longer valid
        // evidence, so the failure matters again and the slot shows how old the data is.
        clock.advance(by: ClaudeSourceValidity.defaults.mod + 5)
        pipeline.tick()
        pipeline.waitUntilIdle()
        guard case .error(_, .mod?) = pipeline.latestState?.status else {
            return XCTFail("expected error once local data went stale, got \(String(describing: pipeline.latestState?.status))")
        }
    }

    func testLongerLocalValidityKeepsFailedReadsFromTurningTheCardRed() throws {
        var validity = ClaudeSourceValidity.defaults
        validity.mod = 600
        let tracker = ClaudeRealtimeTracker(validity: { validity }, now: { [clock] in clock!.now })
        let pipeline = makePipeline(
            realtimeTracker: tracker, configuration: claudeV1TestConfiguration,
            withInbox: true, sourceValidity: { validity })
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        PipelineStubProtocol.set(.init(status: 401))
        clock.advance(by: 600)
        pipeline.requestFetch(reason: .manual)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.failure == .unauthorized })
        try placeModSnapshot(five: 24, seven: 41, observedAt: clock.now)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })

        clock.advance(by: 400) // well past the default 2 minutes, inside the chosen 10
        pipeline.tick()
        pipeline.waitUntilIdle()
        XCTAssertTrue(pipeline.latestState?.status.isNativeRealtime ?? false, "the chosen validity keeps the slot live")
    }

    func testSourceValidityChoiceDrivesTheStatusImmediately() throws {
        var validity = ClaudeSourceValidity.defaults
        validity.mod = 300
        let tracker = ClaudeRealtimeTracker(validity: { validity }, now: { [clock] in clock!.now })
        let pipeline = makePipeline(
            realtimeTracker: tracker, configuration: claudeV1TestConfiguration,
            withInbox: true, sourceValidity: { validity })
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        let at = Self.start.addingTimeInterval(5)
        clock.advance(by: 5)
        try placeModSnapshot(five: 24, seven: 41, observedAt: at)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })

        clock.advance(by: 200) // 200 s old: stale by default, live under the chosen 5 minutes
        pipeline.tick()
        pipeline.waitUntilIdle()
        XCTAssertEqual(pipeline.latestState?.status, .realtime(.mod, at: at))

        validity.mod = 60
        pipeline.sourceValidityChanged()
        pipeline.waitUntilIdle()
        XCTAssertEqual(pipeline.latestState?.status, .official(at: at, source: .mod),
                       "shortening the validity takes effect without waiting for new data")
    }

    func testOAuthValidityControlsHowLongAnOfficialReadStaysLive() throws {
        var validity = ClaudeSourceValidity.defaults
        validity.oauth = 1_800
        let pipeline = makePipeline(sourceValidity: { validity })
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status == .realtime(.oauthAPI, at: Self.start) })
        clock.advance(by: 1_200)
        pipeline.tick()
        pipeline.waitUntilIdle()
        XCTAssertEqual(pipeline.latestState?.status, .realtime(.oauthAPI, at: Self.start))
        clock.advance(by: 700)
        pipeline.tick()
        pipeline.waitUntilIdle()
        XCTAssertEqual(pipeline.latestState?.status, .official(at: Self.start, source: .oauthAPI))
    }

    func testLongerModValidityKeepsSkippingOfficialReadsPastTheDefaultFreshness() throws {
        var validity = ClaudeSourceValidity.defaults
        validity.mod = 600
        let tracker = ClaudeRealtimeTracker(validity: { validity }, now: { [clock] in clock!.now })
        let pipeline = makePipeline(
            realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true,
            sourceValidity: { validity })
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })

        clock.advance(by: 250) // 250 s after the snapshot: past the default 2 minutes
        pipeline.requestFetch(reason: .scheduled)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "the chosen validity still suppresses the official read")
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("skip=realtimeSourceFresh") })

        validity.mod = 120
        pipeline.sourceValidityChanged()
        quiet(pipeline)
        pipeline.requestFetch(reason: .scheduled)
        waitForRequests(2)
    }

    func testModUnavailableKeepsLastReadingButStopsLiveStatusAndLetsOfficialReadResume() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        let producedAt = Self.start.addingTimeInterval(310)
        try placeModSnapshot(five: 25, seven: 42, observedAt: producedAt)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })

        // Uninstalled while the reading is still inside its validity: live eligibility ends at
        // once, the value and its production time stay, and the scheduler no longer defers.
        pipeline.modBecameUnavailable(reason: .uninstalled)
        let stale = try XCTUnwrap(waitForState(pipeline) { !$0.status.isNativeRealtime })
        XCTAssertEqual(stale.status, .official(at: producedAt, source: .mod))
        XCTAssertEqual(stale.display.window(for: .fiveHour)?.usedPercentage, 25)
        XCTAssertNil(stale.failure, "an uninstall is not an OAuth failure")
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("claude mod suspended; reason=uninstalled") })
        pipeline.requestFetch(reason: .scheduled)
        waitForRequests(2)
    }

    func testReinstalledModNeedsASnapshotProducedAfterTheUninstallToBeLiveAgain() throws {
        final class EventBox {
            private let lock = NSLock()
            private var values: [ClaudeQuotaPipeline.ModSnapshotEvent] = []
            func append(_ value: ClaudeQuotaPipeline.ModSnapshotEvent) { lock.lock(); values.append(value); lock.unlock() }
            func snapshot() -> [ClaudeQuotaPipeline.ModSnapshotEvent] { lock.lock(); defer { lock.unlock() }; return values }
        }
        let events = EventBox()
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.modSnapshotEventSink = { if case .formatChecked = $0.kind { return }; events.append($0) }
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })

        clock.advance(by: 15) // start+320
        pipeline.modBecameUnavailable(reason: .uninstalled)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.status.isNativeRealtime })

        // A snapshot produced before the uninstall (old evidence) is displayed but is not live.
        let old = Self.start.addingTimeInterval(315)
        try placeModSnapshot(five: 26, seven: 43, observedAt: old)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 26 })
        XCTAssertEqual(pipeline.latestState?.status, .official(at: old, source: .mod))

        // A newer snapshot while the Mod is still uninstalled/disabled stays non-live too.
        let whileUnavailable = Self.start.addingTimeInterval(322)
        try placeModSnapshot(five: 27, seven: 44, observedAt: whileUnavailable)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 27 })
        XCTAssertEqual(pipeline.latestState?.status, .official(at: whileUnavailable, source: .mod))
        let lines = diagnosticLines.all
        XCTAssertTrue(lines.contains { $0.contains("claude mod snapshot not live evidence; reason=snapshot_before_suspension") })
        XCTAssertTrue(lines.contains { $0.contains("claude mod snapshot not live evidence; reason=snapshot_while_mod_unavailable") })
        // Neither late snapshot is reported to the settings entry as trusted evidence.
        let reported = events.snapshot().filter { $0.kind != .processed(accepted: false) }
        XCTAssertEqual(reported.count, 2, "only the pre-uninstall snapshot's two windows were accepted")

        // Once detection confirms the Mod is back, the first snapshot produced afterwards
        // restores `实时 · Mod`.
        clock.advance(by: 3) // start+323: re-enabled after that snapshot was produced
        pipeline.modBecameAvailable()
        pipeline.waitUntilIdle()
        // Rescanning the snapshot written while the Mod was off must not resume live status.
        try placeModSnapshot(five: 27, seven: 44, observedAt: whileUnavailable)
        quiet(pipeline)
        XCTAssertFalse(try XCTUnwrap(pipeline.latestState).status.isNativeRealtime)
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("claude mod available confirmed; suspended=true") })
        XCTAssertTrue(diagnosticLines.all.contains {
            $0.contains("claude mod snapshot not live evidence; reason=snapshot_before_available_confirmation")
        })
        clock.advance(by: 7) // start+330
        let fresh = Self.start.addingTimeInterval(325)
        try placeModSnapshot(five: 28, seven: 45, observedAt: fresh)
        let live = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertEqual(live.status, .realtime(.mod, at: fresh))
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("claude mod live resumed; window=") })
        pipeline.requestFetch(reason: .scheduled)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "live Mod evidence defers the official read again")
    }

    // MARK: Issue #634 (Gate F1–F3)

    private final class RequestCounter {
        private let lock = NSLock()
        private var value = 0
        func increment() { lock.lock(); value += 1; lock.unlock() }
        var count: Int { lock.lock(); defer { lock.unlock() }; return value }
    }

    private func refreshedEvidenceLines() -> Int {
        diagnosticLines.all.filter { $0.contains("claude native observation refreshed evidence") }.count
    }

    /// Lets catch-up rescans land: several 0.05 s watcher coalescing windows plus the
    /// 0.1 s half-write retry.
    private func settleWatcher() { Thread.sleep(forTimeInterval: 0.3) }

    /// F1: an unchanged integer percentage must still keep the Mod live. The newer snapshot is not
    /// merged again, but it renews the local evidence; a re-read of the same file adds nothing.
    func testSameValueNewerModSnapshotRenewsLiveEvidenceButAFileRereadDoesNot() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        // Let directory catch-up rescans settle so the adopted baseline is in place.
        settleWatcher()
        quiet(pipeline)
        XCTAssertEqual(refreshedEvidenceLines(), 0)

        clock.advance(by: 100) // start+405: the first snapshot is 95 s old
        let producedAt = Self.start.addingTimeInterval(400)
        try placeModSnapshot(five: 25, seven: 42, observedAt: producedAt)
        XCTAssertTrue(pollUntil { refreshedEvidenceLines() == 2 }, "one line per standard window")
        quiet(pipeline)
        XCTAssertEqual(tracker.lastTrustedRealtimeObservationAt, producedAt)
        XCTAssertEqual(try XCTUnwrap(pipeline.latestState).display.window(for: .fiveHour)?.usedPercentage, 25)

        // The identical file again (same production time) is a replay: no further evidence.
        try placeModSnapshot(five: 25, seven: 42, observedAt: producedAt)
        quiet(pipeline)
        XCTAssertEqual(refreshedEvidenceLines(), 2)

        // 155 s after the first snapshot only the renewed evidence keeps the slot live.
        clock.advance(by: 60)
        pipeline.tick()
        pipeline.waitUntilIdle()
        XCTAssertTrue(try XCTUnwrap(pipeline.latestState).status.isNativeRealtime)
        pipeline.requestFetch(reason: .scheduled)
        quiet(pipeline)
        XCTAssertEqual(PipelineStubProtocol.requestCount, 1, "renewed Mod evidence still defers the official read")
    }

    /// F2: after an uninstall/reinstall the first snapshot produced after the confirmation resumes
    /// live status even though its values equal the pre-uninstall snapshot.
    func testReinstalledModResumesWithASameValueSnapshot() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        settleWatcher()
        quiet(pipeline)

        clock.advance(by: 15) // start+320
        pipeline.modBecameUnavailable(reason: .uninstalled)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.status.isNativeRealtime })
        clock.advance(by: 3)
        pipeline.modBecameAvailable()
        pipeline.waitUntilIdle()
        clock.advance(by: 7) // start+330
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(326))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("claude mod live resumed; window=") })
    }

    /// F3: a snapshot produced after the suspension asks for one availability check; once the check
    /// confirms the Mod, that same snapshot resumes live status (no card visibility, no next snapshot).
    func testSnapshotAfterSuspensionTriggersDetectionAndResumesOnceConfirmed() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        let requests = RequestCounter()
        pipeline.modDetectionRequester = { requests.increment() }
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        settleWatcher()
        quiet(pipeline)

        clock.advance(by: 15) // start+320
        pipeline.modBecameUnavailable(reason: .disabled)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.status.isNativeRealtime })
        clock.advance(by: 10) // start+330
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(325))
        XCTAssertTrue(pollUntil { requests.count == 1 }, "the snapshot asks for one detection")
        quiet(pipeline)
        XCTAssertFalse(try XCTUnwrap(pipeline.latestState).status.isNativeRealtime, "not live before the check confirms")

        pipeline.modBecameAvailable()
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        let lines = diagnosticLines.all
        XCTAssertTrue(lines.contains { $0.contains("claude mod live resumed; window=five_hour; trigger=snapshot_detection") })
        XCTAssertTrue(lines.contains { $0.contains("detection_requested=true") })
        XCTAssertEqual(requests.count, 1)
    }

    /// F3 safety: neither a snapshot produced before the suspension nor one whose detection found
    /// the Mod still unavailable may be revived by a later confirmation.
    func testOldOrUnconfirmedSnapshotsNeverResumeLiveStatus() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        let requests = RequestCounter()
        pipeline.modDetectionRequester = { requests.increment() }
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        settleWatcher()
        quiet(pipeline)

        clock.advance(by: 15) // start+320
        pipeline.modBecameUnavailable(reason: .uninstalled)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.status.isNativeRealtime })
        // Produced before the suspension: no detection, no candidate.
        try placeModSnapshot(five: 26, seven: 43, observedAt: Self.start.addingTimeInterval(315))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 26 })
        quiet(pipeline)
        XCTAssertEqual(requests.count, 0)
        pipeline.modBecameAvailable()
        quiet(pipeline)
        XCTAssertFalse(try XCTUnwrap(pipeline.latestState).status.isNativeRealtime)

        // Produced after the suspension, but the check it triggered found the Mod still off.
        pipeline.modBecameUnavailable(reason: .uninstalled)
        pipeline.waitUntilIdle()
        clock.advance(by: 10)
        try placeModSnapshot(five: 27, seven: 44, observedAt: Self.start.addingTimeInterval(328))
        XCTAssertTrue(pollUntil { requests.count == 1 })
        pipeline.modBecameUnavailable(reason: .uninstalled)
        pipeline.waitUntilIdle()
        pipeline.modBecameAvailable()
        quiet(pipeline)
        XCTAssertFalse(try XCTUnwrap(pipeline.latestState).status.isNativeRealtime,
                       "a snapshot from before an unavailable verdict never resumes")
    }

    /// B1: no detection request is ever swallowed by a rate limit. After a check found the Mod
    /// still unavailable, a single new snapshot a few seconds later must be able to trigger the
    /// next check and then resume live status.
    func testSingleSnapshotAfterAnUnavailableVerdictStillTriggersDetectionAndResumes() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        let requests = RequestCounter()
        pipeline.modDetectionRequester = { requests.increment() }
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        settleWatcher()
        quiet(pipeline)

        clock.advance(by: 15) // start+320
        pipeline.modBecameUnavailable(reason: .disabled)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.status.isNativeRealtime })
        clock.advance(by: 5) // start+325: a snapshot from a stray session
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(324))
        XCTAssertTrue(pollUntil { requests.count == 1 })
        quiet(pipeline)
        clock.advance(by: 2)
        pipeline.modBecameUnavailable(reason: .disabled, checkedAt: clock.now) // the check: still off
        pipeline.waitUntilIdle()

        clock.advance(by: 8) // re-enabled; the only new snapshot, well inside 30 s of the last check
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(334))
        XCTAssertTrue(pollUntil { requests.count == 2 }, "the next snapshot asks for its own check")
        quiet(pipeline)
        pipeline.modBecameAvailable()
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        XCTAssertTrue(diagnosticLines.all.contains { $0.contains("trigger=snapshot_detection") })
    }

    /// A check that was already running when the snapshot arrived does not cover it: an
    /// "unavailable" verdict from that older check leaves the candidate waiting for the follow-up.
    func testUnavailableVerdictOfACheckThatPredatesTheSnapshotKeepsTheCandidate() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        let requests = RequestCounter()
        pipeline.modDetectionRequester = { requests.increment() }
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        settleWatcher()
        quiet(pipeline)

        clock.advance(by: 15) // start+320
        pipeline.modBecameUnavailable(reason: .disabled)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.status.isNativeRealtime })
        let checkStartedAt = clock.now
        clock.advance(by: 5)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(324))
        XCTAssertTrue(pollUntil { requests.count == 1 })
        quiet(pipeline)
        pipeline.modBecameUnavailable(reason: .disabled, checkedAt: checkStartedAt) // older check
        pipeline.waitUntilIdle()
        pipeline.modBecameAvailable() // the queued follow-up check
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
    }

    /// B1 end to end with the real wiring (`ModSyncCoordinator.bind`) and a fake `claude`:
    /// disable, a stray snapshot, re-enable inside the 30 s window, one new snapshot, no
    /// settings card visible anywhere.
    func testDisableReenableWithinTheThrottleWindowResumesThroughTheRealCoordinatorChain() throws {
        final class PluginState: ModCommandRunning {
            private let lock = NSLock()
            private var enabled = true
            private var lists = 0
            func setEnabled(_ value: Bool) { lock.lock(); enabled = value; lock.unlock() }
            var listCalls: Int { lock.lock(); defer { lock.unlock() }; return lists }
            func run(executablePath: String, arguments: [String]) -> ModCommandResult? {
                if arguments == ModInstallPlan.versionArguments {
                    return ModCommandResult(exitCode: 0, stdout: "2.1.291 (Claude Code)", stderr: "")
                }
                lock.lock(); defer { lock.unlock() }
                lists += 1
                let list: [[String: Any]] = [[
                    "id": "balancebar-mod@balancebar-mods", "scope": "user", "enabled": enabled,
                    "version": "1.0.0", "installedAt": "2026-10-20T08:00:00.000Z"]]
                let data = (try? JSONSerialization.data(withJSONObject: list)) ?? Data()
                return ModCommandResult(exitCode: 0, stdout: String(decoding: data, as: UTF8.self), stderr: "")
            }
        }
        struct Locator: ClaudeExecutableLocating { func locate() -> String? { "/bin/claude" } }
        final class Preference: ModPromptPreferenceStoring { var isPromptDismissed = false }
        let plugin = PluginState()
        let workQueue = DispatchQueue(label: "test.b1.detector")
        let coordinator = ModSyncCoordinator(
            controller: ModOnboardingController(
                installer: ModInstaller(
                    locator: Locator(), runner: plugin, prepareInbox: { true },
                    workQueue: workQueue, callbackQueue: .main),
                preference: Preference()),
            detector: ModSyncDetector(
                locator: Locator(), runner: plugin, inboxDirectory: inboxDirectoryURL,
                workQueue: workQueue, callbackQueue: .main),
            activityProvider: { false })
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        coordinator.bind(to: pipeline)
        func pump(_ condition: () -> Bool) -> Bool {
            let deadline = Date().addingTimeInterval(5)
            while Date() < deadline {
                if condition() { return true }
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            }
            return condition()
        }
        func pipelineState(_ predicate: (ClaudeQuotaState) -> Bool) -> Bool {
            pump { pipeline.waitUntilIdle(); return pipeline.latestState.map(predicate) ?? false }
        }
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        XCTAssertTrue(pipelineState { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(310))
        XCTAssertTrue(pipelineState { $0.status.isNativeRealtime })
        RunLoop.main.run(until: Date().addingTimeInterval(0.5))

        // The Mod is disabled; a periodic check (any caller) finds out.
        plugin.setEnabled(false)
        clock.advance(by: 15) // start+320
        coordinator.startDetectionIfNeeded(force: true)
        XCTAssertTrue(pipelineState { !$0.status.isNativeRealtime })

        // A stray session still writes a snapshot: it triggers one check, which says "still off".
        clock.advance(by: 5)
        let callsBefore = plugin.listCalls
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(324))
        XCTAssertTrue(pump { plugin.listCalls > callsBefore }, "the snapshot triggers a check")
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        pipeline.waitUntilIdle()
        XCTAssertFalse(try XCTUnwrap(pipeline.latestState).status.isNativeRealtime)

        // Re-enabled seconds later; the only new snapshot triggers the next check at once.
        plugin.setEnabled(true)
        clock.advance(by: 8)
        let callsAfterStray = plugin.listCalls
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(334))
        XCTAssertTrue(pump { plugin.listCalls > callsAfterStray }, "a second check inside the 30 s window")
        XCTAssertTrue(pipelineState { $0.status.isNativeRealtime }, "live again without a further snapshot")
    }

    /// A Mod reading that moved backwards inside the cycle is rejected for that window only. The other
    /// window is still updated in real time, so the slot must not fall back to the stale/orange look.
    func testModReadingKeepsTheSlotLiveWhenOneWindowIsRejected() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        try placeModSnapshot(five: 24, seven: 40, observedAt: Self.start.addingTimeInterval(5))
        let state = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 24 })
        XCTAssertEqual(state.display.window(for: .sevenDay)?.usedPercentage, 41, "the lower seven-day value is rejected")
        XCTAssertEqual(state.status.liveSource, .mod)

        // Two minutes after that reading the slot shows its age and source.
        clock.advance(by: 130)
        pipeline.tick()
        pipeline.waitUntilIdle()
        XCTAssertEqual(pipeline.latestState?.status.liveSource, nil)
        XCTAssertEqual(pipeline.latestState?.status, .official(at: Self.start.addingTimeInterval(5), source: .mod))
    }

    func testModPartialWindowChangeKeepsWholeSnapshotAsEvidence() throws {
        let tracker = ClaudeRealtimeTracker(now: { [clock] in clock!.now })
        let pipeline = makePipeline(realtimeTracker: tracker, configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        try placeModSnapshot(five: 24, seven: 42, observedAt: Self.start.addingTimeInterval(5))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })

        // One window changed, the other repeated its value: the whole snapshot is fresh evidence, so both windows are re-recorded.
        clock.advance(by: 10)
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(15))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 25 })
        // The unchanged window's evidence moved with this snapshot (start+15 + 120s); a
        // per-window replay rule would have left it at start+5 + 120s and expired by now.
        clock.advance(by: 115) // start+125
        XCTAssertTrue(pipeline.latestState?.status.isNativeRealtime ?? false)
    }

    func testCompleteModNextCycleConfirmsPendingResetAndShowsLiveWithoutOfficialConfirmation() throws {
        PipelineStubProtocol.set(.init(data: Self.nearReset))
        let retryTimer = ManualRetryTimer()
        let pipeline = makePipeline(
            configuration: claudeV1TestConfiguration, confirmationTimer: retryTimer, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 120)
        pipeline.tick()
        waitForRequests(2)

        // The Mod's snapshot carries the next five-hour cycle with its reset time. Its seven-day
        // window still describes the current official cycle, so the snapshot passes the
        // snapshot-atomic cycle verification and establishes the new cycle by itself.
        try placeModSnapshot(
            five: 2, seven: 42, observedAt: Self.start.addingTimeInterval(125),
            fiveReset: Self.start.addingTimeInterval(10_000), sevenReset: Self.nearResetSevenReset)
        let live = try XCTUnwrap(waitForState(pipeline) {
            $0.display.window(for: .fiveHour)?.usedPercentage == 2 && $0.status.isNativeRealtime
        })
        XCTAssertEqual(live.display.window(for: .fiveHour)?.state, .inProgress)
        XCTAssertNil(pipeline.mergeStateForDiagnostics?.windows[QuotaWindowKind.fiveHour.rawValue]?.pendingResetOf,
                     "no waiting for official confirmation")
    }

    func testIncompleteModSnapshotCannotEstablishTheNextCycleWhileResetIsPending() throws {
        PipelineStubProtocol.set(.init(data: Self.nearReset))
        let pipeline = makePipeline(
            configuration: claudeV1TestConfiguration, confirmationTimer: ManualRetryTimer(), withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 120)
        pipeline.tick()
        waitForRequests(2)

        try placeModSnapshot(
            five: 2, seven: 42, observedAt: Self.start.addingTimeInterval(125),
            fiveReset: Self.start.addingTimeInterval(10_000), sevenReset: Self.nearResetSevenReset,
            omitSevenDay: true)
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil {
            inbox.adapters.contains { adapter in
                if case let .degraded(reason) = adapter.health, reason.contains("cycle_unverified") { return true }
                return false
            }
        }, "a snapshot without both windows cannot confirm the next cycle")
        quiet(pipeline)
        XCTAssertNotNil(pipeline.mergeStateForDiagnostics?.windows[QuotaWindowKind.fiveHour.rawValue]?.pendingResetOf)
        XCTAssertNotEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 2)
    }

    func testModSnapshotProducedBeforeTheAccountWasActiveIsRejectedWithoutOfficialBaseline() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        // No official read: the email hash cannot tell two organizations of one email apart, so a
        // snapshot produced before this account became active here is not attributed to it.
        try placeModSnapshot(five: 90, seven: 95, observedAt: Self.start.addingTimeInterval(-3_600))
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil {
            inbox.adapters.contains { adapter in
                if case let .degraded(reason) = adapter.health, reason.contains("cycle_unverified") { return true }
                return false
            }
        })
        quiet(pipeline)
        XCTAssertNotEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 90)

        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(10))
        let live = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 25 })
        XCTAssertTrue(live.status.isNativeRealtime)
    }

    func testSameEmailOtherOrganizationSnapshotIsRejectedAndNewOrganizationSnapshotIsAcceptedWithoutBaseline() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        try placeModSnapshot(five: 20, seven: 40, observedAt: Self.start.addingTimeInterval(10),
                             as: "balancebar-mod-aaaa-org1.json")
        let first = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 20 })

        // Switch to another organization of the same account and email; no official read happened.
        clock.advance(by: 60)
        try writeAccount("account-a", email: "a@example.com", organization: "org-2")
        _ = try XCTUnwrap(waitForState(pipeline) { $0.accountEpoch != first.accountEpoch })

        // A session still running under the old organization writes a fresh snapshot: rejected.
        clock.advance(by: 30)
        try placeModSnapshot(five: 77, seven: 88, observedAt: clock.now, as: "balancebar-mod-aaaa-org1.json")
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil {
            inbox.adapters.contains { adapter in
                if case let .degraded(reason) = adapter.health, reason.contains("organization hash") { return true }
                return false
            }
        })
        quiet(pipeline)
        XCTAssertNotEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 77)

        // The new organization writes its own file: accepted.
        clock.advance(by: 10)
        try placeModSnapshot(five: 30, seven: 50, observedAt: clock.now, organization: "org-2",
                             as: "balancebar-mod-aaaa-org2.json")
        let live = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 30 })
        XCTAssertTrue(live.status.isNativeRealtime)
    }

    func testLegacyModSnapshotWithoutOrganizationIsRejectedWithoutBaselineButAcceptedWithOne() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        try placeModSnapshot(five: 25, seven: 42, observedAt: Self.start.addingTimeInterval(10), organization: nil)
        let inbox = try XCTUnwrap(lastInbox)
        XCTAssertTrue(pollUntil {
            inbox.adapters.contains { adapter in
                if case let .degraded(reason) = adapter.health, reason.contains("cycle_unverified") { return true }
                return false
            }
        })
        quiet(pipeline)
        XCTAssertNotEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 25)

        // With an official baseline the cycle check governs and the legacy snapshot is unchanged behavior.
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        clock.advance(by: 305)
        try placeModSnapshot(five: 26, seven: 43, observedAt: Self.start.addingTimeInterval(310), organization: nil)
        let live = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 26 })
        XCTAssertTrue(live.status.isNativeRealtime)
    }

    func testModReadingContradictingTheOfficialValueIsRejectedAndLoggedAsAConflict() throws {
        let pipeline = makePipeline(configuration: claudeV1TestConfiguration, withInbox: true)
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        // Official five-hour value is 23; a Mod reading of 10 is far below the rounding tolerance.
        try placeModSnapshot(five: 10, seven: 42, observedAt: Self.start.addingTimeInterval(5))
        XCTAssertTrue(pollUntil {
            self.diagnosticLines.all.contains {
                $0.contains("claude source conflict") && $0.contains("reason=lower_than_displayed")
            }
        })
        quiet(pipeline)
        XCTAssertEqual(pipeline.latestState?.display.window(for: .fiveHour)?.usedPercentage, 23)
        let conflict = try XCTUnwrap(diagnosticLines.all.first { $0.contains("claude source conflict") })
        XCTAssertFalse(conflict.contains("@"), "the conflict line carries no account data")
    }

    // MARK: Source timeline (Issue #619)

    func testSourceTimelineRecordsOfficialReadsAndFailureRuns() throws {
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertEqual(pipeline.sourceTimeline.snapshot().readings.map(\.source), [.oauthAPI])
        XCTAssertEqual(pipeline.sourceTimeline.snapshot().readings.first?.observedAt, Self.start)

        PipelineStubProtocol.set(.init(error: URLError(.notConnectedToInternet)))
        clock.advance(by: 180)
        pipeline.requestFetch(reason: .scheduled)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.failure != nil })
        XCTAssertEqual(pipeline.sourceTimeline.snapshot().failures, [
            ClaudeSourceTimeline.FailureRun(start: Self.start.addingTimeInterval(180), end: nil, kind: .network)
        ])

        PipelineStubProtocol.set(.init(data: Self.usage))
        clock.advance(by: 360)
        pipeline.requestFetch(reason: .scheduled)
        _ = try XCTUnwrap(waitForState(pipeline) { $0.failure == nil && $0.updatedAt == Self.start.addingTimeInterval(540) })
        let snapshot = pipeline.sourceTimeline.snapshot()
        XCTAssertEqual(snapshot.failures.first?.end, Self.start.addingTimeInterval(540), "the next adopted read ends the run")
        XCTAssertEqual(snapshot.readings.map(\.observedAt), [Self.start, Self.start.addingTimeInterval(540)])
        XCTAssertEqual(snapshot.readings.last?.expiresAt, Self.start.addingTimeInterval(540 + ClaudeSourceValidity.defaults.oauth))
    }

    func testSourceTimelineRecordsOnlyAdoptedLocalReadingsAndFollowsValidityChanges() throws {
        var validity = ClaudeSourceValidity.defaults
        let pipeline = makePipeline(
            configuration: claudeV1TestConfiguration, withTracker: true, withInbox: true,
            sourceValidity: { validity })
        pipeline.start()
        pipeline.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })

        clock.advance(by: 5)
        try placeModSnapshot(five: 24, seven: 42, observedAt: Self.start.addingTimeInterval(5))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.status.isNativeRealtime })
        clock.advance(by: 5)
        try placeModSnapshot(five: 25, seven: 43, observedAt: Self.start.addingTimeInterval(10))
        _ = try XCTUnwrap(waitForState(pipeline) { $0.display.window(for: .fiveHour)?.usedPercentage == 25 })
        // An older Mod snapshot that would move both windows backwards is rejected and never drawn.
        try placeModSnapshot(five: 24, seven: 42, observedAt: Self.start.addingTimeInterval(8), as: "balancebar-mod-old.json")
        XCTAssertTrue(pollUntil {
            self.diagnosticLines.all.contains { $0.contains("reason=usage_decreased_within_cycle") }
        })
        pipeline.waitUntilIdle()

        let readings = pipeline.sourceTimeline.snapshot().readings
        XCTAssertEqual(readings.map(\.source), [.oauthAPI, .mod, .mod], "one entry per adopted 5h/7d pair")
        XCTAssertEqual(readings.map(\.observedAt), [0, 5, 10].map { Self.start.addingTimeInterval($0) })

        // A longer Mod validity stretches the reading that is still valid now.
        validity.mod = 300
        pipeline.sourceValidityChanged()
        XCTAssertEqual(pipeline.sourceTimeline.snapshot().readings.last?.expiresAt, Self.start.addingTimeInterval(310))
    }

    func testSourceTimelineSurvivesARelaunchForTheSameAccount() throws {
        let first = makePipeline()
        first.requestFetch(reason: .initial)
        _ = try XCTUnwrap(waitForState(first) { !$0.windows.isEmpty })
        first.flush()
        first.sourceTimeline.flushPendingSave()

        clock.advance(by: 120)
        let relaunched = makePipeline()
        relaunched.start()
        _ = try XCTUnwrap(waitForState(relaunched) { !$0.windows.isEmpty })
        XCTAssertEqual(relaunched.sourceTimeline.snapshot().readings.map(\.observedAt), [Self.start])
    }

    func testSourceTimelineIsClearedOnAccountSwitch() throws {
        let pipeline = makePipeline()
        pipeline.requestFetch(reason: .initial)
        let first = try XCTUnwrap(waitForState(pipeline) { !$0.windows.isEmpty })
        XCTAssertFalse(pipeline.sourceTimeline.snapshot().readings.isEmpty)
        clock.advance(by: 180)
        PipelineStubProtocol.set(.init(data: Self.nextCycle))
        try writeAccount("account-b", email: "b@example.com")
        _ = try XCTUnwrap(waitForState(pipeline) { $0.accountEpoch != first.accountEpoch && !$0.windows.isEmpty })
        XCTAssertEqual(
            pipeline.sourceTimeline.snapshot().readings.map(\.observedAt), [Self.start.addingTimeInterval(180)],
            "only the new account's read remains")
    }
}

private extension StatusSlotState {
    /// Live from the Mod (a fresh official read is also `.realtime(.oauthAPI)`).
    var isNativeRealtime: Bool {
        liveSource == .mod
    }

    var liveSource: StatusSlotLiveSource? {
        if case let .realtime(source, _) = self { return source }
        return nil
    }
}
