import Foundation
import XCTest
@testable import BalanceBar

final class BalanceAPIClientTests: XCTestCase {
    private struct StubResult {
        let statusCode: Int
        let data: Data?
        let error: Error?

        init(statusCode: Int = 200, data: Data? = nil, error: Error? = nil) {
            self.statusCode = statusCode
            self.data = data
            self.error = error
        }
    }

    /// Offline `URLProtocol` stub: every request is answered by the current
    /// `onRequest` handler without touching the network.
    private final class StubURLProtocol: URLProtocol {
        private static let stateLock = NSLock()
        private static var requestHandler: ((URLRequest) -> StubResult)?
        private static var recordedRequests: [URLRequest] = []

        static func reset() {
            stateLock.lock()
            requestHandler = nil
            recordedRequests = []
            stateLock.unlock()
        }

        static func setHandler(_ handler: @escaping (URLRequest) -> StubResult) {
            stateLock.lock()
            requestHandler = handler
            stateLock.unlock()
        }

        static var requestCount: Int {
            stateLock.lock()
            defer { stateLock.unlock() }
            return recordedRequests.count
        }

        static var lastRequest: URLRequest? {
            stateLock.lock()
            defer { stateLock.unlock() }
            return recordedRequests.last
        }

        override class func canInit(with request: URLRequest) -> Bool { true }

        override class func canonicalRequest(for request: URLRequest) -> URLRequest {
            request
        }

        override func startLoading() {
            let result: StubResult
            let request = Self.record(request)
            Self.stateLock.lock()
            let handler = Self.requestHandler
            Self.stateLock.unlock()
            if let handler {
                result = handler(request)
            } else {
                result = StubResult(statusCode: 200, data: Data(#"{"balance":"0"}"#.utf8))
            }
            if let error = result.error {
                client?.urlProtocol(self, didFailWithError: error)
                return
            }
            let response = HTTPURLResponse(
                url: request.url!,
                statusCode: result.statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let data = result.data {
                client?.urlProtocol(self, didLoad: data)
            }
            client?.urlProtocolDidFinishLoading(self)
        }

        override func stopLoading() {}

        private static func record(_ request: URLRequest) -> URLRequest {
            stateLock.lock()
            recordedRequests.append(request)
            stateLock.unlock()
            return request
        }
    }

    private var session: URLSession!

    override func setUp() {
        super.setUp()
        StubURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubURLProtocol.self]
        session = URLSession(configuration: configuration)
    }

    override func tearDown() {
        session.finishTasksAndInvalidate()
        session = nil
        StubURLProtocol.reset()
        super.tearDown()
    }

    private func makeQuery(
        url: String = "https://provider.example.test/v1/usage",
        apiKey: String = "fixture-sanitized-key",
        timeoutSeconds: Int = 15,
        additionalHeaders: [String: String] = [:]
    ) -> BalanceQuery {
        BalanceQuery(
            url: url,
            websiteURL: URL(string: "https://provider.example.test"),
            apiKey: apiKey,
            intervalMinutes: 30,
            timeoutSeconds: timeoutSeconds,
            isRightCode: false,
            subscriptionPrefix: "/codex",
            nativeBalanceProvider: nil,
            isNewAPI: false,
            additionalHeaders: additionalHeaders
        )
    }

    private func balanceBody(_ amount: String = "12.50", unit: String = "CNY") -> Data {
        Data(#"{"balance":"\#(amount)","quota":{"unit":"\#(unit)"}}"#.utf8)
    }

    private func waitForResult(
        _ client: BalanceAPIClient,
        query: BalanceQuery,
        clientName: AssistantClient = .codex,
        providerID: String = "provider-1"
    ) throws -> Result<BalanceAPIResult, BalanceAPIClientError> {
        let expectation = expectation(description: "balance request completed")
        var captured: Result<BalanceAPIResult, BalanceAPIClientError>?
        let started = client.fetchBalance(
            query: query,
            client: clientName,
            providerID: providerID
        ) { result in
            captured = result
            expectation.fulfill()
        }
        XCTAssertTrue(started, "request should have started")
        wait(for: [expectation], timeout: 2)
        return try XCTUnwrap(captured)
    }

    // MARK: - Request construction and headers

    func testRequestConstructionAppliesMethodURLTimeoutAuthorizationAcceptAndExtraHeaders() throws {
        let query = makeQuery(
            url: "https://provider.example.test/v1/usage",
            apiKey: "fixture-sanitized-key",
            timeoutSeconds: 7,
            additionalHeaders: [
                "Content-Type": "application/json",
                "New-Api-User": "fixture-user-1",
                "User-Agent": "cc-switch/1.0"
            ]
        )
        StubURLProtocol.setHandler { request in
            StubResult(statusCode: 200, data: self.balanceBody("8.25", unit: "USD"))
        }

        let result = try waitForResult(BalanceAPIClient(session: session), query: query)

        guard case .success(let response) = result else {
            return XCTFail("expected success, got \(result)")
        }
        XCTAssertEqual(response.output.amount, 8.25, accuracy: 0.000001)
        XCTAssertEqual(response.output.unit, "USD")
        XCTAssertEqual(StubURLProtocol.requestCount, 1)

        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(request.url?.absoluteString, query.url)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.timeoutInterval, 7)
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Authorization"),
            "Bearer fixture-sanitized-key"
        )
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
        XCTAssertEqual(request.value(forHTTPHeaderField: "New-Api-User"), "fixture-user-1")
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "cc-switch/1.0")
    }

    func testAdditionalHeadersApplyAfterDefaultsAndCanOverrideSameName() throws {
        let query = makeQuery(
            apiKey: "fixture-sanitized-key",
            additionalHeaders: ["Accept": "application/vnd.provider+json"]
        )
        StubURLProtocol.setHandler { request in
            StubResult(statusCode: 200, data: self.balanceBody())
        }

        _ = try waitForResult(BalanceAPIClient(session: session), query: query)

        let request = try XCTUnwrap(StubURLProtocol.lastRequest)
        XCTAssertEqual(
            request.value(forHTTPHeaderField: "Accept"),
            "application/vnd.provider+json",
            "additional headers keep their existing priority over the default Accept"
        )
    }

    func testHTTPSValidationRejectsNonHTTPSAndDoesNotLeakInFlightState() throws {
        let client = BalanceAPIClient(session: session)
        let expectation = expectation(description: "non-HTTPS rejected")
        var captured: Result<BalanceAPIResult, BalanceAPIClientError>?
        let started = client.fetchBalance(
            query: makeQuery(url: "http://provider.example.test/v1/usage"),
            client: .codex,
            providerID: "provider-1"
        ) { result in
            captured = result
            expectation.fulfill()
        }
        wait(for: [expectation], timeout: 2)

        XCTAssertTrue(started)
        guard case .failure(.nonHTTPS)? = captured else {
            return XCTFail("expected nonHTTPS failure, got \(String(describing: captured))")
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 0, "non-HTTPS must not hit the transport")
        XCTAssertFalse(
            client.isRequestInFlight(client: .codex, providerID: "provider-1"),
            "non-HTTPS rejection must not leave in-flight state"
        )

        // A subsequent HTTPS request for the same key must still start.
        StubURLProtocol.setHandler { _ in
            StubResult(statusCode: 200, data: self.balanceBody("3.5", unit: "CNY"))
        }
        let second = try waitForResult(client, query: makeQuery())
        guard case .success(let response) = second else {
            return XCTFail("expected success after non-HTTPS rejection, got \(second)")
        }
        XCTAssertEqual(response.output.amount, 3.5, accuracy: 0.000001)
    }

    // MARK: - Failure handling and cleanup

    func testTransportErrorSurfacesErrorAndReleasesInFlight() throws {
        let client = BalanceAPIClient(session: session)
        StubURLProtocol.setHandler { _ in
            StubResult(error: URLError(.timedOut))
        }

        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
        let result = try waitForResult(client, query: makeQuery())
        guard case .failure(.transport(let error)) = result else {
            return XCTFail("expected transport failure, got \(result)")
        }
        let nsError = error as NSError
        XCTAssertEqual(nsError.domain, NSURLErrorDomain)
        XCTAssertEqual(nsError.code, URLError.timedOut.rawValue)
        XCTAssertFalse(
            client.isRequestInFlight(client: .codex, providerID: "provider-1"),
            "transport failure must release in-flight state"
        )

        // Same key can start again immediately.
        StubURLProtocol.setHandler { _ in
            StubResult(statusCode: 200, data: self.balanceBody("1.25", unit: "USD"))
        }
        let retry = try waitForResult(client, query: makeQuery())
        guard case .success(let response) = retry else {
            return XCTFail("expected success after transport failure, got \(retry)")
        }
        XCTAssertEqual(response.output.amount, 1.25, accuracy: 0.000001)
    }

    func testHTTPErrorSurfacesStatusAndReleasesInFlight() throws {
        let client = BalanceAPIClient(session: session)
        StubURLProtocol.setHandler { _ in
            StubResult(statusCode: 503, data: Data(#"{"error":"unavailable"}"#.utf8))
        }

        let result = try waitForResult(client, query: makeQuery())
        guard case .failure(.httpStatus(503)) = result else {
            return XCTFail("expected httpStatus 503, got \(result)")
        }
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
    }

    func testInvalidJSONSurfacesErrorAndReleasesInFlight() throws {
        let client = BalanceAPIClient(session: session)
        StubURLProtocol.setHandler { _ in
            StubResult(statusCode: 200, data: Data("{not-json".utf8))
        }

        let result = try waitForResult(client, query: makeQuery())
        guard case .failure(.invalidJSON(let dataSize, _)) = result else {
            return XCTFail("expected invalidJSON, got \(result)")
        }
        XCTAssertEqual(dataSize, "{not-json".utf8.count)
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
    }

    func testUnsupportedFormatSurfacesErrorAndReleasesInFlight() throws {
        let client = BalanceAPIClient(session: session)
        StubURLProtocol.setHandler { _ in
            StubResult(
                statusCode: 200,
                data: Data(#"{"data":{"unexpected":true}}"#.utf8)
            )
        }

        let result = try waitForResult(client, query: makeQuery())
        guard case .failure(.unsupportedFormat(let dataSize)) = result else {
            return XCTFail("expected unsupportedFormat, got \(result)")
        }
        XCTAssertEqual(dataSize, #"{"data":{"unexpected":true}}"#.utf8.count)
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
    }

    func testSuccessReleasesInFlightAndReusesBalanceResponseParser() throws {
        let client = BalanceAPIClient(session: session)
        StubURLProtocol.setHandler { _ in
            StubResult(statusCode: 200, data: self.balanceBody("17", unit: "USD"))
        }

        let result = try waitForResult(client, query: makeQuery())
        guard case .success(let response) = result else {
            return XCTFail("expected success, got \(result)")
        }
        XCTAssertEqual(response.output.amount, 17, accuracy: 0.000001)
        XCTAssertEqual(response.output.unit, "USD")
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
    }

    // MARK: - Concurrent deduplication and consumer fan-out

    func testPrefetchFirstThenMainRefreshReceivesSharedResponseAndKeyCanBeReused() throws {
        let client = BalanceAPIClient(session: session)
        let firstStarted = DispatchSemaphore(value: 0)
        let releaseFirst = DispatchSemaphore(value: 0)
        let requestCounter = AtomicCounter()
        StubURLProtocol.setHandler { _ in
            if requestCounter.increment() == 1 {
                firstStarted.signal()
                releaseFirst.wait()
            }
            return StubResult(statusCode: 200, data: self.balanceBody("9.75", unit: "CNY"))
        }

        let prefetchCompletion = expectation(description: "quick-switch prefetch completed")
        let mainRefreshCompletion = expectation(description: "main refresh completed")
        var prefetchResult: Result<BalanceAPIResult, BalanceAPIClientError>?
        var mainRefreshResult: Result<BalanceAPIResult, BalanceAPIClientError>?
        let prefetchStarted = client.fetchBalance(
            query: makeQuery(),
            client: .codex,
            providerID: "provider-1"
        ) { result in
            prefetchResult = result
            prefetchCompletion.fulfill()
        }
        XCTAssertTrue(prefetchStarted)
        XCTAssertEqual(firstStarted.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(client.isRequestInFlight(client: .codex, providerID: "provider-1"))

        // The main refresh joins the prefetch transport and retains its own
        // callback, so both UI consumers observe the shared response.
        let mainRefreshStarted = client.fetchBalance(
            query: makeQuery(),
            client: .codex,
            providerID: "provider-1"
        ) { result in
            mainRefreshResult = result
            mainRefreshCompletion.fulfill()
        }
        XCTAssertFalse(mainRefreshStarted, "same-key main refresh must reuse the prefetch transport")
        XCTAssertEqual(StubURLProtocol.requestCount, 1)

        // Release the first request; it completes and releases its key.
        releaseFirst.signal()
        wait(for: [prefetchCompletion, mainRefreshCompletion], timeout: 2)
        guard case .success(let prefetchResponse)? = prefetchResult else {
            return XCTFail("expected prefetch success, got \(String(describing: prefetchResult))")
        }
        guard case .success(let mainResponse)? = mainRefreshResult else {
            return XCTFail("expected main refresh success, got \(String(describing: mainRefreshResult))")
        }
        XCTAssertEqual(prefetchResponse.output.amount, 9.75, accuracy: 0.000001)
        XCTAssertEqual(mainResponse.output.amount, 9.75, accuracy: 0.000001)
        XCTAssertEqual(prefetchResponse.output.unit, "CNY")
        XCTAssertEqual(mainResponse.output.unit, "CNY")
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))

        // A different provider key starts its own transport request.
        let otherCompletion = expectation(description: "other provider completed")
        let otherStarted = client.fetchBalance(
            query: makeQuery(),
            client: .codex,
            providerID: "provider-2"
        ) { _ in
            otherCompletion.fulfill()
        }
        XCTAssertTrue(otherStarted, "different provider key must not be deduplicated")
        wait(for: [otherCompletion], timeout: 2)
        XCTAssertEqual(StubURLProtocol.requestCount, 2)

        // A different client with the same provider ID starts its own request.
        let claudeCompletion = expectation(description: "claude client completed")
        let claudeStarted = client.fetchBalance(
            query: makeQuery(),
            client: .claude,
            providerID: "provider-1"
        ) { _ in
            claudeCompletion.fulfill()
        }
        XCTAssertTrue(claudeStarted, "different client must not be deduplicated")
        wait(for: [claudeCompletion], timeout: 2)
        XCTAssertEqual(StubURLProtocol.requestCount, 3)

        // Same key starts again after release.
        let thirdCompletion = expectation(description: "third request completed")
        let thirdStarted = client.fetchBalance(
            query: makeQuery(),
            client: .codex,
            providerID: "provider-1"
        ) { _ in
            thirdCompletion.fulfill()
        }
        XCTAssertTrue(thirdStarted, "key must be reusable after completion")
        wait(for: [thirdCompletion], timeout: 2)
        XCTAssertEqual(StubURLProtocol.requestCount, 4)
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
    }

    func testClientCanBeReleasedBeforeResponseAndRequestStillFinishesAndCleansUp() throws {
        let requestStarted = expectation(description: "request reached transport")
        let requestFinished = expectation(description: "request completed after client release")
        let releaseResponse = DispatchSemaphore(value: 0)
        StubURLProtocol.setHandler { _ in
            requestStarted.fulfill()
            releaseResponse.wait()
            return StubResult(statusCode: 200, data: self.balanceBody("6.5", unit: "USD"))
        }

        var client: BalanceAPIClient? = BalanceAPIClient(session: session)
        weak var weakClient = client
        var captured: Result<BalanceAPIResult, BalanceAPIClientError>?
        let started = client!.fetchBalance(
            query: makeQuery(),
            client: .codex,
            providerID: "provider-lifecycle"
        ) { result in
            captured = result
            requestFinished.fulfill()
        }
        XCTAssertTrue(started)
        wait(for: [requestStarted], timeout: 2)

        // The URLSession completion must retain cleanup state, not the client
        // instance, so releasing the client cannot drop the result or key cleanup.
        client = nil
        XCTAssertNil(weakClient)
        releaseResponse.signal()

        wait(for: [requestFinished], timeout: 2)
        guard case .success(let response)? = captured else {
            return XCTFail("expected success after client release, got \(String(describing: captured))")
        }
        XCTAssertEqual(response.output.amount, 6.5, accuracy: 0.000001)
        XCTAssertEqual(response.output.unit, "USD")
        XCTAssertEqual(StubURLProtocol.requestCount, 1)
    }

    // MARK: - Timeout retry on a fresh session (#770)

    func testTimeoutThenSuccessRetriesOnceAndLogsWithoutSecrets() throws {
        let logDirectory = try makeLogDirectory()
        defer { removeLogDirectory(logDirectory) }
        let counter = AtomicCounter()
        StubURLProtocol.setHandler { _ in
            counter.increment() == 1
                ? StubResult(error: URLError(.timedOut))
                : StubResult(statusCode: 200, data: self.balanceBody("4.5", unit: "USD"))
        }
        let client = BalanceAPIClient(session: session)

        let result = try waitForResult(client, query: makeQuery())

        guard case .success(let response) = result else {
            return XCTFail("expected success after retry, got \(result)")
        }
        XCTAssertEqual(response.output.amount, 4.5, accuracy: 0.000001)
        XCTAssertEqual(StubURLProtocol.requestCount, 2, "timeout retries exactly once")
        XCTAssertEqual(StubURLProtocol.lastRequest?.value(forHTTPHeaderField: "Authorization"),
                       "Bearer fixture-sanitized-key", "retry keeps the original request")
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))

        let log = try readTransportLog()
        XCTAssertTrue(log.contains("balance transport failed; kind=transport; error_code=-1001; attempt=initial; elapsed_ms="), log)
        XCTAssertTrue(log.contains("next=retry_fresh_session"), log)
        XCTAssertTrue(log.contains("balance transport recovered on retry; attempt=retry; elapsed_ms="), log)
        XCTAssertTrue(log.contains("reused_connection=") || log.contains("connection_metrics=unavailable"), log)
        XCTAssertFalse(log.contains("provider.example.test"), "logs must not include the URL")
        XCTAssertFalse(log.contains("fixture-sanitized-key"), "logs must not include the API key")
        XCTAssertFalse(log.contains("Authorization"), "logs must not include request headers")

        // Later requests use the fresh session and still go through the injected stub.
        let next = try waitForResult(client, query: makeQuery())
        guard case .success = next else { return XCTFail("expected success, got \(next)") }
        XCTAssertEqual(StubURLProtocol.requestCount, 3)
    }

    func testTimeoutTwiceReturnsTimeoutAfterOneRetry() throws {
        StubURLProtocol.setHandler { _ in StubResult(error: URLError(.timedOut)) }
        let client = BalanceAPIClient(session: session)

        let result = try waitForResult(client, query: makeQuery())

        guard case .failure(.transport(let error)) = result else {
            return XCTFail("expected transport failure, got \(result)")
        }
        XCTAssertEqual((error as NSError).domain, NSURLErrorDomain)
        XCTAssertEqual((error as NSError).code, URLError.timedOut.rawValue)
        XCTAssertEqual(StubURLProtocol.requestCount, 2, "only one retry")
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
    }

    func testNonTimeoutFailuresAreNotRetriedAndAreLogged() throws {
        let logDirectory = try makeLogDirectory()
        defer { removeLogDirectory(logDirectory) }
        let cases: [(StubResult, String)] = [
            (StubResult(statusCode: 500, data: Data("{}".utf8)), "kind=http_status; http_status=500"),
            (StubResult(statusCode: 401, data: Data("{}".utf8)), "kind=http_status; http_status=401"),
            (StubResult(statusCode: 200, data: Data("{not-json".utf8)), "kind=invalid_json; data_size=9"),
            (StubResult(error: URLError(.notConnectedToInternet)), "kind=transport; error_code=-1009")
        ]
        for (index, (stub, expectedLog)) in cases.enumerated() {
            StubURLProtocol.setHandler { _ in stub }
            let result = try waitForResult(BalanceAPIClient(session: session), query: makeQuery())
            guard case .failure = result else { return XCTFail("expected failure, got \(result)") }
            XCTAssertEqual(StubURLProtocol.requestCount, index + 1, "\(expectedLog) must not retry")
            let log = try readTransportLog()
            XCTAssertTrue(log.contains(expectedLog), log)
        }
        XCTAssertFalse(try readTransportLog().contains("next=retry_fresh_session"))
    }

    func testWaiterJoiningDuringRetryReceivesOnlyTheFinalResult() throws {
        let counter = AtomicCounter()
        let retryStarted = DispatchSemaphore(value: 0)
        let releaseRetry = DispatchSemaphore(value: 0)
        StubURLProtocol.setHandler { _ in
            guard counter.increment() > 1 else { return StubResult(error: URLError(.timedOut)) }
            retryStarted.signal()
            releaseRetry.wait()
            return StubResult(statusCode: 200, data: self.balanceBody("2", unit: "USD"))
        }
        let client = BalanceAPIClient(session: session)
        let first = expectation(description: "first consumer")
        let joined = expectation(description: "joined consumer")
        var results: [Result<BalanceAPIResult, BalanceAPIClientError>] = []
        let lock = NSLock()
        let record: (Result<BalanceAPIResult, BalanceAPIClientError>, XCTestExpectation) -> Void = { result, done in
            lock.lock(); results.append(result); lock.unlock()
            done.fulfill()
        }

        XCTAssertTrue(client.fetchBalance(query: makeQuery(), client: .codex, providerID: "provider-1") { record($0, first) })
        XCTAssertEqual(retryStarted.wait(timeout: .now() + 2), .success)
        XCTAssertTrue(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
        XCTAssertFalse(client.fetchBalance(query: makeQuery(), client: .codex, providerID: "provider-1") { record($0, joined) },
                       "a consumer arriving during the retry joins the same request")
        releaseRetry.signal()

        wait(for: [first, joined], timeout: 2)
        XCTAssertEqual(results.count, 2, "each consumer gets exactly one result")
        for result in results {
            guard case .success(let response) = result else { return XCTFail("expected final success, got \(result)") }
            XCTAssertEqual(response.output.amount, 2, accuracy: 0.000001)
        }
        XCTAssertEqual(StubURLProtocol.requestCount, 2)
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
    }

    func testCancelDuringRetryReturnsCancelledAndReleasesKey() throws {
        let counter = AtomicCounter()
        let retryStarted = DispatchSemaphore(value: 0)
        let releaseRetry = DispatchSemaphore(value: 0)
        StubURLProtocol.setHandler { _ in
            guard counter.increment() > 1 else { return StubResult(error: URLError(.timedOut)) }
            retryStarted.signal()
            releaseRetry.wait()
            return StubResult(statusCode: 200, data: self.balanceBody())
        }
        let client = BalanceAPIClient(session: session)
        let query = makeQuery()
        let completed = expectation(description: "cancelled consumer")
        var captured: Result<BalanceAPIResult, BalanceAPIClientError>?
        XCTAssertTrue(client.fetchBalance(query: query, client: .codex, providerID: "provider-1") { result in
            captured = result
            completed.fulfill()
        })
        XCTAssertEqual(retryStarted.wait(timeout: .now() + 2), .success)

        client.cancelBalance(query: query, client: .codex, providerID: "provider-1")

        wait(for: [completed], timeout: 2)
        guard case .failure(.transport(let error))? = captured else {
            return XCTFail("expected cancellation, got \(String(describing: captured))")
        }
        XCTAssertEqual((error as NSError).code, URLError.cancelled.rawValue)
        XCTAssertFalse(client.isRequestInFlight(client: .codex, providerID: "provider-1"))
        releaseRetry.signal()
        // Let the released stub finish; the consumer must not be called again.
        let settle = expectation(description: "settle")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { settle.fulfill() }
        wait(for: [settle], timeout: 2)
    }

    /// A timeout must not invalidate a client-owned session while another
    /// request is between choosing that session and creating its task on it:
    /// `dataTask` would then raise an exception that ends the process.
    func testTimeoutSwapWaitsForConcurrentTaskCreationOnOwnedSession() {
        let provider = BalanceAPIClient.SessionProvider(
            session: nil, ownedConfiguration: session.configuration)
        let request = URLRequest(url: URL(string: "https://provider.example.test/v1/usage")!)
        var stale: URLSession!
        _ = provider.makeTask { stale = $0; return $0.dataTask(with: request) }

        let sessionChosen = DispatchSemaphore(value: 0)
        let swapFinished = DispatchSemaphore(value: 0)
        let retryCompleted = expectation(description: "retry on the fresh session")
        DispatchQueue.global().async {
            sessionChosen.wait()
            provider.makeTask(replacing: stale) { fresh in
                XCTAssertFalse(fresh === stale, "the retry must not reuse the stale session")
                return fresh.dataTask(with: request) { _, _, error in
                    XCTAssertNil(error)
                    retryCompleted.fulfill()
                }
            }.resume()
            swapFinished.signal()
        }

        let concurrentCompleted = expectation(description: "request created before the swap")
        var swappedEarly = false
        let task = provider.makeTask { chosen in
            XCTAssertTrue(chosen === stale)
            sessionChosen.signal()
            swappedEarly = swapFinished.wait(timeout: .now() + 0.5) == .success
            // Creating the task on an invalidated session would end the test process.
            return (swappedEarly ? self.session : chosen).dataTask(with: request) { _, _, error in
                XCTAssertNil(error)
                concurrentCompleted.fulfill()
            }
        }
        XCTAssertFalse(swappedEarly, "session was retired before the concurrent task was created")
        if !swappedEarly {
            XCTAssertEqual(swapFinished.wait(timeout: .now() + 2), .success)
        }
        // The stale session is invalidated by now; its existing task still runs.
        task.resume()
        wait(for: [retryCompleted, concurrentCompleted], timeout: 2)
    }

    private func makeLogDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        SwitchLog.setTestingDirectory(directory)
        return directory
    }

    private func removeLogDirectory(_ directory: URL) {
        SwitchLog.setTestingDirectory(nil)
        try? FileManager.default.removeItem(at: directory)
    }

    /// Reads the log after earlier asynchronous writes have been flushed.
    private func readTransportLog() throws -> String {
        _ = SwitchLog.readRecentEntries(limit: 1)
        return try String(contentsOf: SwitchLog.fileURL, encoding: .utf8)
    }

    private final class AtomicCounter {
        private let lock = NSLock()
        private var value = 0

        func increment() -> Int {
            lock.lock()
            defer { lock.unlock() }
            value += 1
            return value
        }
    }
}
