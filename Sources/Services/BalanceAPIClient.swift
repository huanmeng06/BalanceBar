import Foundation
import CryptoKit

/// Errors surfaced by `BalanceAPIClient` for third-party balance requests.
/// Values never include the request URL, Authorization header, or any other
/// credential material so diagnostics stay safe to log.
enum BalanceAPIClientError: Error {
    case nonHTTPS
    case transport(Error)
    case httpStatus(Int)
    case invalidJSON(dataSize: Int, underlying: Error)
    case unsupportedFormat(dataSize: Int)
}

/// A successfully decoded third-party balance response.
struct BalanceAPIResult {
    let output: BalanceResponseParser.Output
    let dataSize: Int
}

/// Executes third-party Provider balance requests and reuses
/// `BalanceResponseParser` for response decoding.
///
/// The transport (`URLSession`) is injectable so tests can run entirely
/// offline through a `URLProtocol` stub. Concurrent requests for the same
/// `client` + `providerID` key share one transport request, and every consumer
/// receives its result. The key is always released on completion, transport
/// error, HTTP error, or parse failure.
///
/// A request that times out is retried once on a new session built from the
/// same configuration, and later requests keep using that new session, so a
/// stale pooled connection cannot keep every request timing out (#770).
final class BalanceAPIClient {
    private typealias Completion = (Result<BalanceAPIResult, BalanceAPIClientError>) -> Void

    /// Owns in-flight state independently from the API client so a request can
    /// finish and release its key even after the client itself is gone.
    private final class InFlightRegistry {
        private struct Entry {
            let token: UUID
            var completions: [Completion]
            var task: URLSessionDataTask?
        }
        private let lock = NSLock()
        private var entries: [String: Entry] = [:]

        func register(key: String, completion: @escaping Completion) -> UUID? {
            lock.lock(); defer { lock.unlock() }
            if entries[key] != nil {
                entries[key]?.completions.append(completion)
                return nil
            }
            let token = UUID()
            entries[key] = Entry(token: token, completions: [completion])
            return token
        }

        func attach(_ task: URLSessionDataTask, key: String, token: UUID) {
            lock.lock(); defer { lock.unlock() }
            guard entries[key]?.token == token else { task.cancel(); return }
            entries[key]?.task = task
        }

        func contains(prefix: String) -> Bool {
            lock.lock(); defer { lock.unlock() }
            return entries.keys.contains { $0.dropLast(65) == prefix }
        }

        func finish(key: String, token: UUID, result: Result<BalanceAPIResult, BalanceAPIClientError>) {
            lock.lock()
            guard entries[key]?.token == token else { lock.unlock(); return }
            let completions = entries.removeValue(forKey: key)?.completions ?? []
            lock.unlock()
            completions.forEach { $0(result) }
        }

        func cancel(key: String) {
            lock.lock()
            let entry = entries.removeValue(forKey: key)
            lock.unlock()
            finishCancel(entry)
        }

        func cancel(prefix: String) {
            lock.lock()
            let matches = entries.filter { $0.key == prefix || $0.key.hasPrefix(prefix + ":") }
            for key in matches.keys { entries.removeValue(forKey: key) }
            lock.unlock()
            matches.values.forEach { finishCancel($0) }
        }

        private func finishCancel(_ entry: Entry?) {
            entry?.task?.cancel()
            entry?.completions.forEach { $0(.failure(.transport(URLError(.cancelled)))) }
        }
    }

    /// Holds the session requests use. Shared with request callbacks so a
    /// timeout can swap in a fresh session even after the client is gone.
    /// Not private so tests can control the timing of concurrent swaps.
    final class SessionProvider {
        private let lock = NSLock()
        private let configuration: URLSessionConfiguration
        private var current: URLSession
        private var ownsCurrent: Bool

        /// - Parameter ownedConfiguration: Used when `session` is `nil`.
        init(session: URLSession?, ownedConfiguration: URLSessionConfiguration = .default) {
            if let session {
                configuration = session.configuration
                current = session
                ownsCurrent = false
            } else {
                configuration = ownedConfiguration
                current = URLSession(configuration: configuration)
                ownsCurrent = true
            }
        }

        /// Creates a task on the current session. When `stale` is still current
        /// it is first replaced with a new session that has no pooled
        /// connections; only sessions this client created are invalidated.
        ///
        /// `create` runs under the lock: creating a task on an invalidated
        /// session raises an uncatchable exception, so a session must not be
        /// retired between being chosen and having the task created on it.
        /// Tasks created before the invalidation still run to completion.
        func makeTask(
            replacing stale: URLSession? = nil,
            _ create: (URLSession) -> URLSessionDataTask
        ) -> URLSessionDataTask {
            lock.lock()
            var retired: URLSession?
            if let stale, current === stale {
                if ownsCurrent { retired = stale }
                current = URLSession(configuration: configuration)
                ownsCurrent = true
            }
            let task = create(current)
            lock.unlock()
            retired?.finishTasksAndInvalidate()
            return task
        }
    }

    /// Captures connection metrics for failure diagnostics.
    private final class MetricsRecorder: NSObject, URLSessionTaskDelegate {
        private let lock = NSLock()
        private var metrics: URLSessionTaskMetrics?

        func urlSession(_ session: URLSession, task: URLSessionTask, didFinishCollecting metrics: URLSessionTaskMetrics) {
            lock.lock(); self.metrics = metrics; lock.unlock()
        }

        /// Connection facts only: never the URL, headers, or credentials.
        var summary: String {
            lock.lock(); defer { lock.unlock() }
            guard let transaction = metrics?.transactionMetrics.last else {
                return "connection_metrics=unavailable"
            }
            return "reused_connection=\(transaction.isReusedConnection); "
                + "protocol=\(transaction.networkProtocolName ?? "unknown"); "
                + "proxy=\(transaction.isProxyConnection)"
        }
    }

    private enum Attempt: String {
        case initial
        case retry
    }

    private let sessions: SessionProvider
    private let inFlight = InFlightRegistry()

    /// - Parameter session: Injected transport for tests. When `nil`, the
    ///   client creates and owns its own session instead of `URLSession.shared`,
    ///   which can never be discarded after a stale-connection timeout.
    init(session: URLSession? = nil) {
        self.sessions = SessionProvider(session: session)
    }

    /// Stable key identifying one third-party balance request.
    static func requestKey(client: AssistantClient, providerID: String) -> String {
        "balance:\(client.rawValue):\(providerID)"
    }

    /// Configured query identity prevents consumers of changed credentials from
    /// joining an old transport. No secret is retained in registry keys.
    private static func scopedRequestKey(query: BalanceQuery, client: AssistantClient, providerID: String) -> String {
        let headers = query.additionalHeaders.sorted { $0.key < $1.key }.map { [$0.key, $0.value] }
        let fields: [Any] = [query.url, query.apiKey, query.timeoutSeconds, query.isRightCode,
                            query.subscriptionPrefix, String(describing: query.nativeBalanceProvider), query.isNewAPI, headers]
        let data = (try? JSONSerialization.data(withJSONObject: fields)) ?? Data()
        let scope = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        return requestKey(client: client, providerID: providerID) + ":" + scope
    }

    func cancelBalance(query: BalanceQuery, client: AssistantClient, providerID: String) {
        inFlight.cancel(key: Self.scopedRequestKey(query: query, client: client, providerID: providerID))
    }

    func cancelBalance(client: AssistantClient, providerID: String) {
        inFlight.cancel(prefix: Self.requestKey(client: client, providerID: providerID))
    }

    /// Whether a third-party balance request for this key is currently
    /// in flight. Exposed for tests that verify cleanup after completion,
    /// transport error, HTTP error, and parse failures.
    func isRequestInFlight(client: AssistantClient, providerID: String) -> Bool {
        inFlight.contains(prefix: Self.requestKey(client: client, providerID: providerID))
    }

    /// Starts a third-party balance request.
    ///
    /// - Returns: `false` when a request for the same `client`/`providerID`
    ///   is already in flight and this consumer was attached to it; `true`
    ///   when this call started the transport request.
    @discardableResult
    func fetchBalance(
        query: BalanceQuery,
        client: AssistantClient,
        providerID: String,
        completion: @escaping (Result<BalanceAPIResult, BalanceAPIClientError>) -> Void
    ) -> Bool {
        guard let url = URL(string: query.url),
              url.scheme?.lowercased() == "https" else {
            completion(.failure(.nonHTTPS))
            return true
        }

        let key = Self.scopedRequestKey(query: query, client: client, providerID: providerID)
        let registry = inFlight
        guard let token = registry.register(key: key, completion: completion) else {
            SwitchLog.write("balance transport coalesced; scope_omitted=true", level: .debug, category: "refresh.transport")
            return false
        }
        SwitchLog.write("balance transport started; scope_omitted=true", level: .debug, category: "refresh.transport")

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = TimeInterval(query.timeoutSeconds)
        request.setValue("Bearer \(query.apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        for (name, value) in query.additionalHeaders {
            request.setValue(value, forHTTPHeaderField: name)
        }

        Self.send(request, query: query, key: key, token: token, attempt: .initial,
                  sessions: sessions, registry: registry)
        return true
    }

    /// Runs one transport attempt. A first attempt that times out is retried
    /// once on a fresh session inside the same in-flight entry, so consumers
    /// only ever see the final result and `cancelBalance` cancels the retry.
    private static func send(
        _ request: URLRequest,
        query: BalanceQuery,
        key: String,
        token: UUID,
        attempt: Attempt,
        replacing stale: URLSession? = nil,
        sessions: SessionProvider,
        registry: InFlightRegistry
    ) {
        let recorder = MetricsRecorder()
        let startedAt = Date()
        let task = sessions.makeTask(replacing: stale) { session in
            session.dataTask(with: request) { data, response, error in
                let result = Self.result(data: data, response: response, error: error, query: query)
                let elapsedMS = Int(Date().timeIntervalSince(startedAt) * 1_000)
                let retry = attempt == .initial && Self.isTimeout(result)
                Self.log(result, attempt: attempt, elapsedMS: elapsedMS,
                         connection: recorder.summary, retrying: retry)
                guard !retry else {
                    send(request, query: query, key: key, token: token, attempt: .retry,
                         replacing: session, sessions: sessions, registry: registry)
                    return
                }
                registry.finish(key: key, token: token, result: result)
            }
        }
        task.delegate = recorder
        registry.attach(task, key: key, token: token)
        task.resume()
    }

    private static func result(
        data: Data?,
        response: URLResponse?,
        error: Error?,
        query: BalanceQuery
    ) -> Result<BalanceAPIResult, BalanceAPIClientError> {
        if let error {
            return .failure(.transport(error))
        }
        guard let http = response as? HTTPURLResponse,
              (200..<300).contains(http.statusCode),
              let data else {
            return .failure(.httpStatus((response as? HTTPURLResponse)?.statusCode ?? -1))
        }
        do {
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
            if let output = try? BalanceResponseParser.parse(object: object, query: query) {
                return .success(BalanceAPIResult(output: output, dataSize: data.count))
            }
            return .failure(.unsupportedFormat(dataSize: data.count))
        } catch let error {
            return .failure(.invalidJSON(dataSize: data.count, underlying: error))
        }
    }

    private static func isTimeout(_ result: Result<BalanceAPIResult, BalanceAPIClientError>) -> Bool {
        guard case .failure(.transport(let error)) = result else { return false }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain && nsError.code == URLError.timedOut.rawValue
    }

    /// Writes failures and retry recoveries to `refresh.transport`. Only error
    /// codes and connection metrics are logged, never the URL, API key, headers,
    /// or error descriptions (which can embed the URL).
    private static func log(
        _ result: Result<BalanceAPIResult, BalanceAPIClientError>,
        attempt: Attempt,
        elapsedMS: Int,
        connection: String,
        retrying: Bool
    ) {
        let suffix = "attempt=\(attempt.rawValue); elapsed_ms=\(elapsedMS); \(connection); scope_omitted=true"
        let failure: String
        var level = SwitchLog.Level.warning
        switch result {
        case .success:
            guard attempt == .retry else { return }
            SwitchLog.write("balance transport recovered on retry; \(suffix)", level: .info, category: "refresh.transport")
            return
        case .failure(.transport(let error)):
            let nsError = error as NSError
            let isURLError = nsError.domain == NSURLErrorDomain
            if isURLError && nsError.code == URLError.cancelled.rawValue { level = .debug }
            failure = "kind=transport; error_code=\(isURLError ? String(nsError.code) : "non_url_error")"
        case .failure(.httpStatus(let status)):
            failure = "kind=http_status; http_status=\(status)"
        case .failure(.invalidJSON(let dataSize, _)):
            failure = "kind=invalid_json; data_size=\(dataSize)"
        case .failure(.unsupportedFormat(let dataSize)):
            failure = "kind=unsupported_format; data_size=\(dataSize)"
        case .failure(.nonHTTPS):
            failure = "kind=non_https"
        }
        let next = retrying ? "; next=retry_fresh_session" : ""
        SwitchLog.write("balance transport failed; \(failure); \(suffix)\(next)", level: level, category: "refresh.transport")
    }
}
