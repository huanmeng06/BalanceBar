import Foundation
import SQLite3
import XCTest
@testable import BalanceBar

final class ProviderRefreshCoordinatorTests: XCTestCase {
    private var temporaryDirectoryURL: URL!
    private var databaseURL: URL!
    private var repository: CCSwitchRepository!
    private var session: URLSession!
    private var sessionLifetime: FixtureSessionLifetime!
    private var coordinators: [ProviderRefreshCoordinator] = []

    override func setUpWithError() throws {
        try super.setUpWithError()
        temporaryDirectoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("BalanceBar-ProviderRefresh-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: temporaryDirectoryURL,
            withIntermediateDirectories: true
        )
        databaseURL = temporaryDirectoryURL.appendingPathComponent("cc-switch.db")
        try createFixtureDatabase()
        repository = CCSwitchRepository(
            databaseURL: databaseURL,
            appSettingsURL: temporaryDirectoryURL.appendingPathComponent("settings.json"),
            homeDirectoryURL: temporaryDirectoryURL
        )
        let codex = temporaryDirectoryURL.appendingPathComponent(".codex")
        try FileManager.default.createDirectory(at: codex, withIntermediateDirectories: true)
        try Data("model_provider = \"custom\"\n[model_providers.custom]\nbase_url = \"https://codex.provider.test\"\n".utf8).write(to: codex.appendingPathComponent("config.toml"))
        try Data(#"{"OPENAI_API_KEY":"fixture-key"}"#.utf8).write(to: codex.appendingPathComponent("auth.json"))
        try FileManager.default.createDirectory(at: repository.deviceStateURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"apps":{"codex":{"mode":"direct"}}}"#.utf8).write(to: repository.deviceStateURL)
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [DelayedBalanceURLProtocol.self]
        sessionLifetime = FixtureSessionLifetime()
        session = URLSession(configuration: configuration, delegate: sessionLifetime, delegateQueue: nil)
        DelayedBalanceURLProtocol.reset()
    }

    override func tearDown() {
        // Prevent queued refresh work from creating tasks against an invalid
        // session, then wait for cancellation before deleting database fixtures.
        coordinators.forEach { $0.stop() }
        session?.invalidateAndCancel()
        XCTAssertTrue(sessionLifetime.waitUntilInvalidated(), "fixture session did not finish cancellation")
        XCTAssertTrue(DelayedBalanceURLProtocol.waitUntilIdle(), "fixture protocol workers did not finish")
        coordinators.forEach { $0.stop() } // Drain late callbacks, which are now rejected.
        coordinators.removeAll()
        session = nil
        sessionLifetime = nil
        DelayedBalanceURLProtocol.reset()
        repository = nil
        if let temporaryDirectoryURL {
            UserDefaults.standard.removePersistentDomain(forName: temporaryDirectoryURL.lastPathComponent + ".Aggregation")
            try? FileManager.default.removeItem(at: temporaryDirectoryURL)
        }
        super.tearDown()
    }

    func testClaudeMissingCredentialsReasonGivesReloginGuidance() {
        XCTAssertEqual(
            ProviderRefreshCoordinator.claudeFailureReason(.missingCredentials),
            tr(.keyClaudeRefreshLoginExpired)
        )
        XCTAssertEqual(
            ProviderRefreshCoordinator.claudeFailureReason(.unauthorized),
            tr(.keyClaudeRefreshLoginExpired) + " (HTTP 401)"
        )
        XCTAssertEqual(
            ProviderRefreshCoordinator.claudeFailureReason(.credentialsUnreadable),
            tr(.keyClaudeRefreshCredentialsUnreadable, arguments: [SystemSettingsWording.current.name(.alwaysAllow)])
        )
        // An explicit language reaches the button's name as well as the sentence.
        XCTAssertEqual(
            ProviderRefreshCoordinator.claudeFailureReason(.credentialsUnreadable, language: .japanese),
            tr(.keyClaudeRefreshCredentialsUnreadable,
               arguments: [SystemSettingsWording.current.name(.alwaysAllow, language: .japanese)], language: .japanese)
        )
        XCTAssertEqual(
            ProviderRefreshCoordinator.claudeFailureReason(.noAccount),
            tr(.keyClaudeRefreshNoSubscriptionAccount)
        )
    }

    func testClaudeFailureRecoveryMatchesWhatTheUserCanDo() {
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureRecovery(.missingCredentials), .copySignInCommand)
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureRecovery(.unauthorized), .copySignInCommand)
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureRecovery(.noAccount), .copySignInCommand)
        // Running claude does not fix an unreadable keychain; no button.
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureRecovery(.credentialsUnreadable), .none)
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureRecovery(.rateLimited), .openUsagePage)
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureRecovery(.http(500)), .openUsagePage)
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureRecovery(.egressGuard(.mismatch)), .openEgressGuardSettings)
    }

    func testClaudeEgressGuardReasonsNameEachBlock() {
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureReason(.egressGuard(.mismatch)),
                       tr(.keyClaudeRefreshEgressGuardMismatch))
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureReason(.egressGuard(.checkFailed)),
                       tr(.keyClaudeRefreshEgressGuardCheckFailed))
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureReason(.egressGuard(.noTargets)),
                       tr(.keyClaudeRefreshEgressGuardNoTargets))
        XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureReason(.egressGuard(.unsupportedRegion)),
                       tr(.keyClaudeRefreshEgressGuardUnsupportedRegion))
        let reasons = [ClaudeEgressGuardBlock.mismatch, .checkFailed, .noTargets, .unsupportedRegion]
            .map { ProviderRefreshCoordinator.claudeFailureReason(.egressGuard($0)) }
        XCTAssertEqual(Set(reasons).count, 4, "each block has its own reason, distinct from network errors")
        XCTAssertFalse(reasons.contains(ProviderRefreshCoordinator.claudeFailureReason(
            .transport(.possibleProxy(.timedOut)))))
    }

    func testOfficialNetworkErrorsReuseBalanceLocalizationInEveryLanguage() {
        let codes: [URLError.Code] = [.timedOut, .notConnectedToInternet, .networkConnectionLost,
            .cannotFindHost, .cannotConnectToHost, .secureConnectionFailed, .cancelled]
        let errors = codes.map { (OfficialQuotaTransportError.urlError($0), URLError($0) as Error) }
            + [(.unknown, NSError(domain: "fixture", code: 1))]
        for language in AppLanguage.allCases where language != .system {
            for (error, input) in errors {
                let reason = ProviderRefreshCoordinator.localizedBalanceNetworkErrorReason(input, language: language)
                for client in [AssistantClient.claude, .codex] {
                    let actual = client == .claude
                        ? ProviderRefreshCoordinator.claudeFailureReason(.transport(error), language: language)
                        : ProviderRefreshCoordinator.officialFailureReason(.transport(error), client: client, language: language)
                    XCTAssertEqual(actual, tr(.keyProviderRefreshCoordinatorOfficialValueValue,
                        arguments: [client.displayName, reason], language: language), "\(language), \(client), \(error)")
                }
            }
            let reason = ProviderRefreshCoordinator.localizedBalanceNetworkErrorReason(URLError(.timedOut), language: language)
            let proxy = tr(.keyProviderRefreshCoordinatorOfficialPossibleProxy, arguments: [reason], language: language)
            XCTAssertNotEqual(proxy, reason)
            XCTAssertTrue(proxy.contains(reason))
            XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureReason(.transport(.possibleProxy(.timedOut)), language: language),
                tr(.keyProviderRefreshCoordinatorOfficialValueValue, arguments: [AssistantClient.claude.displayName, proxy], language: language))
        }
    }

    func testOfficialHTTPAndParseFailuresAreDistinctInEveryLanguage() throws {
        let retryAt = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-01T12:34:00Z"))
        let shanghai = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        for language in AppLanguage.allCases where language != .system {
            let cases: [(ClaudeQuotaFailure, OfficialQuotaClientError, LocalizationKey, [String])] = [
                (.rateLimited, .httpStatus(statusCode: 429, dataSize: 0), .keyProviderRefreshCoordinatorOfficialRateLimited, []),
                (.http(403), .httpStatus(statusCode: 403, dataSize: 0), .keyProviderRefreshCoordinatorOfficialHTTPError, ["Codex", "403"]),
                (.http(500), .httpStatus(statusCode: 500, dataSize: 0), .keyProviderRefreshCoordinatorOfficialServerError, ["500"]),
                (.http(502), .httpStatus(statusCode: 502, dataSize: 0), .keyProviderRefreshCoordinatorOfficialServerError, ["502"]),
                (.invalidResponse, .invalidJSON(dataSize: 1), .keyProviderRefreshCoordinatorOfficialInvalidResponse, []),
                (.invalidResponse, .unsupportedFormat(dataSize: 1), .keyProviderRefreshCoordinatorOfficialInvalidResponse, []),
            ]
            var rendered = Set<String>()
            for (claude, codex, key, arguments) in cases {
                let expected = tr(key, arguments: arguments, language: language)
                let claudeArguments = arguments.map { $0 == "Codex" ? AssistantClient.claude.displayName : $0 }
                XCTAssertEqual(ProviderRefreshCoordinator.claudeFailureReason(claude, language: language),
                    tr(key, arguments: claudeArguments, language: language))
                XCTAssertEqual(ProviderRefreshCoordinator.officialFailureReason(codex, client: .codex, language: language), expected)
                rendered.insert(expected)
            }
            var snapshot = Snapshot.providerError("Official", reason: tr(.keyProviderRefreshCoordinatorOfficialRateLimited, language: language), cachedBalance: nil)
            XCTAssertNil(snapshot.officialRetryReason(timeZone: shanghai, language: language))
            snapshot.officialRetryAt = retryAt
            let timed = try XCTUnwrap(snapshot.officialRetryReason(timeZone: shanghai, language: language))
            XCTAssertEqual(timed, tr(.keyProviderRefreshCoordinatorOfficialRateLimitedUntil, arguments: ["20:34"], language: language))
            rendered.insert(timed)
            XCTAssertEqual(rendered.count, 6, "only the two equivalent parse errors share a reason in \(language)")
        }
    }

    func testOfficialRequestsTurnedOffShowADashInsteadOfTheFailureMark() {
        var off = Snapshot.providerError("Claude", reason: tr(.keyClaudeRefreshEgressGuardDisabled), cachedBalance: nil)
        XCTAssertEqual(off.menuBarPrimary, "!")
        off.officialSourceDisabled = true
        XCTAssertEqual(off.menuBarPrimary, "–")
        XCTAssertEqual(off.menuBarTitle, " –")
        XCTAssertEqual(off.menuBarToolTip, "Claude · \(tr(.keyClaudeRefreshEgressGuardDisabled))")
    }

    func testStoppedCoordinatorRejectsLateCallbacksAndRefreshesAgainstInvalidatedSession() throws {
        let started = expectation(description: "delayed transport started")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        DelayedBalanceURLProtocol.setHandler { _ in
            started.fulfill()
            return .init(data: Data(#"{"balance":9,"quota":{"unit":"USD"}}"#.utf8), statusCode: 200, delayUntil: release)
        }
        var publications = 0
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            actions: .init(currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
                isActiveClient: { _ in true }, render: { _ in publications += 1 },
                storeClientSnapshot: { _, _, _ in publications += 1 },
                quickSwitchSummaryChanged: { _ in publications += 1 },
                notificationSnapshot: { _, _, _ in publications += 1 }))
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: ["codex-custom"])
        wait(for: [started], timeout: 2)
        coordinator.stop()
        session.invalidateAndCancel()
        XCTAssertTrue(sessionLifetime.waitUntilInvalidated())
        // These used to create a task in an invalidated session (fatal NSException).
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex)
        coordinator.prefetchCurrentBalance(for: .claude)
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        coordinator.resetCadence()
        coordinator.performAsync { XCTFail("stopped queued work must not run") }
        release.signal()
        XCTAssertTrue(DelayedBalanceURLProtocol.waitUntilIdle())
        coordinator.stop() // Idempotent owner-queue barrier drains rejected callbacks.
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        XCTAssertEqual(publications, 0)
        XCTAssertTrue(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .defaultValue).isEmpty)
    }

    private func waitUntil(_ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, !condition() { Thread.sleep(forTimeInterval: 0.005) }
    }

    /// #533: low API balance stored while reminders are off -> reminders on -> request fails ->
    /// permission re-check must not alert from the stale sample -> real refresh alerts normally.
    private func assertAPIFailureNeverAlertsFromStaleSample(
        refresh: (ProviderRefreshCoordinator, CCSwitchProvider) -> Void
    ) throws {
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        let (notifications, notificationClient, enableNotifications) = notificationHarness(providerID: current.id, agent: .gpt)
        let lock = NSLock()
        var invalidations = 0
        var samples = 0
        var actions = makeActions()
        wire(&actions, to: notifications)
        let forwardSample = actions.notificationSnapshot
        let forwardInvalidation = actions.notificationSamplesInvalidated
        actions.notificationSnapshot = { client, id, snapshot in
            forwardSample?(client, id, snapshot); lock.lock(); samples += 1; lock.unlock()
        }
        actions.notificationSamplesInvalidated = { client, ids, reason in
            forwardInvalidation?(client, ids, reason); lock.lock(); invalidations += 1; lock.unlock()
        }
        func count(_ value: () -> Int) -> Int { lock.lock(); defer { lock.unlock() }; return value() }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session), actions: actions)

        // A low balance sample is stored while reminders are still off.
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "3.00") }
        refresh(coordinator, current)
        waitUntil { count { samples } == 1 }
        XCTAssertEqual(count { samples }, 1)
        enableNotifications()
        XCTAssertTrue(notificationClient.deliveries.isEmpty)

        // The balance endpoint now fails; reactivating the app re-checks permission.
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: Data(), statusCode: 500) }
        refresh(coordinator, current)
        waitUntil { count { invalidations } == 1 }
        XCTAssertEqual(count { invalidations }, 1)
        notifications.refreshPermission()
        waitForCoordinator(coordinator)
        XCTAssertTrue(notificationClient.deliveries.isEmpty, "a failed API request must not re-evaluate the stale balance")

        // The first real refresh alerts normally.
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "3.00") }
        refresh(coordinator, current)
        waitUntil { count { samples } == 2 }
        waitUntil { notificationClient.deliveries.count == 1 }
        XCTAssertEqual(notificationClient.deliveries.count, 1)
    }

    func testBalanceHTTPFailuresKeepCachedAmountAndDistinguishCredentialsFromServerErrors() throws {
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        var actions = makeActions()
        var expectedRender = expectation(description: "initial balance")
        var rendered: Snapshot?
        actions.ownedRender = { _, snapshot in
            rendered = snapshot
            expectedRender.fulfill()
        }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session), actions: actions)
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "3.34") }
        func refresh() {
            coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
            wait(for: [expectedRender], timeout: 3)
        }
        refresh()
        let successful = try XCTUnwrap(rendered)
        XCTAssertEqual(successful.kind, .balance)
        let failures: [(Int, LocalizationKey)] = [
            (401, .keyProviderRefreshCoordinatorBalanceAPIKeyInvalid),
            (403, .keyProviderRefreshCoordinatorBalanceAPIKeyInvalid),
            (503, .keyProviderRefreshCoordinatorTheBalanceEndpointReturnedAnError),
        ]
        for (status, key) in failures {
            expectedRender = expectation(description: "HTTP \(status) renders")
            DelayedBalanceURLProtocol.setHandler { _ in .init(data: Data(), statusCode: status) }
            refresh()
            let failure = try XCTUnwrap(rendered)
            XCTAssertTrue(failure.hasCachedBalance)
            XCTAssertEqual(failure.amount, successful.amount)
            XCTAssertEqual(failure.date, successful.date)
            XCTAssertEqual(failure.message, tr(key, language: AppLanguage.resolved) + " (HTTP \(status))")
        }
    }

    func testStandardAPIBalanceFailureNeverAlertsFromStaleSampleUntilRefreshSucceeds() throws {
        try assertAPIFailureNeverAlertsFromStaleSample { coordinator, current in
            coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        }
    }

    func testQuickSwitchAPIBalanceFailureNeverAlertsFromStaleSampleUntilRefreshSucceeds() throws {
        try assertAPIFailureNeverAlertsFromStaleSample { coordinator, current in
            coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: [current.id])
        }
    }

    func testStopWaitsForOwnerWorkBeforeCallerInvalidatesTransport() throws {
        let entered = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let stopped = expectation(description: "stop finishes after queued owner work")
        let stopStarted = DispatchSemaphore(value: 0)
        let stopReturned = DispatchSemaphore(value: 0)
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session), actions: makeActions())
        coordinator.performAsync {
            entered.signal()
            release.wait()
        }
        waitForEvent(entered)
        DispatchQueue.global().async {
            stopStarted.signal()
            coordinator.stop()
            stopReturned.signal()
            stopped.fulfill()
        }
        waitForEvent(stopStarted)
        XCTAssertEqual(stopReturned.wait(timeout: .now() + 0.05), .timedOut, "stop cannot return while owner work is still running")
        release.signal()
        wait(for: [stopped], timeout: 3)
        session.invalidateAndCancel()
        XCTAssertTrue(sessionLifetime.waitUntilInvalidated())
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex)
        coordinator.stop()
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 0)
    }

    func testDelayedInactiveClientPrefetchIsCachedWithoutReplacingActiveSnapshot() throws {
        let claudeStarted = DispatchSemaphore(value: 0)
        let releaseClaude = DispatchSemaphore(value: 0)
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.host == "claude.provider.test" {
                claudeStarted.signal()
                releaseClaude.wait()
                return DelayedBalanceURLProtocol.success(amount: "1.30")
            }
            return DelayedBalanceURLProtocol.success(amount: "28.00", unit: "USD")
        }

        let recorder = PublicationRecorder()
        let activeClient = ActiveClientBox(.codex)
        let claudeStored = expectation(description: "inactive Claude snapshot cached")
        let codexRendered = expectation(description: "active Codex snapshot rendered")
        let actions = ProviderRefreshActions(
            currentProvider: { [repository] client in
                repository?.loadCurrent(appType: client.appType)
            },
            isActiveClient: { [activeClient] client in
                activeClient.value == client
            },
            render: { snapshot in
                recorder.recordRender(snapshot)
                if snapshot.provider == "Codex Custom" {
                    codexRendered.fulfill()
                }
            },
            storeClientSnapshot: { client, providerID, snapshot in
                recorder.store(snapshot, client: client, providerID: providerID)
                if client == .claude {
                    claudeStored.fulfill()
                }
            },
            quickSwitchSummaryChanged: { _ in },
        )
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh"),
            actions: actions
        )

        let codexCurrent = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(
            current: codexCurrent,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        coordinator.prefetchCurrentBalance(for: .claude)

        XCTAssertEqual(claudeStarted.wait(timeout: .now() + 2), .success)
        wait(for: [codexRendered], timeout: 2)
        XCTAssertEqual(recorder.rendered.map(\.provider), ["Codex Custom"])

        releaseClaude.signal()
        wait(for: [claudeStored], timeout: 2)

        XCTAssertEqual(recorder.rendered.map(\.provider), ["Codex Custom"])
        XCTAssertEqual(recorder.stored[.claude]?.providerID, "claude-custom")
        XCTAssertEqual(recorder.stored[.claude]?.snapshot.kind, .balance)

        // The cached Claude result remains available for a later client switch.
        activeClient.value = .claude
        XCTAssertEqual(try XCTUnwrap(recorder.stored[.claude]?.snapshot.amount), 1.30, accuracy: 0.000001)
    }

    func testNonOfficialCodexBalanceAddsResetCardsFromSeparateRead() throws {
        try setCurrentProvider("codex-custom")
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.path.contains("rate-limit-reset-credits") == true {
                return DelayedBalanceURLProtocol.Reply(
                    data: Data(#"{"available_count":1,"credits":[{"id":"relay-card","reset_type":"codex_rate_limits","status":"available","expires_at":"2099-01-01T00:00:00Z"}]}"#.utf8),
                    statusCode: 200
                )
            }
            return DelayedBalanceURLProtocol.success(amount: "12.34", unit: "USD")
        }
        let suiteName = "ProviderRefreshCoordinatorTests.NonOfficialResetCards.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.showBankedReset = true
        preferences.showNonOfficialBankedReset = true

        let rendered = expectation(description: "balance and attached reset-card snapshots")
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let cache = makeResetCardCache()
        rendered.expectedFulfillmentCount = 2
        let lock = NSLock()
        var snapshots: [Snapshot] = []
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-codex-token", codexEmail: "owner@example.com")
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            codexResetCardCache: cache,
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
                isActiveClient: { _ in true },
                render: { snapshot in
                    lock.lock(); snapshots.append(snapshot); lock.unlock()
                    rendered.fulfill()
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in }
            ),
            refreshPreferences: preferences,
            now: { now }
        )

        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        XCTAssertFalse(current.isOfficial)
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        wait(for: [rendered], timeout: 3)
        waitForCoordinator(coordinator)

        lock.lock(); let captured = snapshots; lock.unlock()
        let balance = try XCTUnwrap(captured.last)
        XCTAssertEqual(balance.kind, .balance)
        XCTAssertEqual(try XCTUnwrap(balance.amount), 12.34, accuracy: 0.000001)
        XCTAssertEqual(balance.bankedReset?.availableCount, 1)
        XCTAssertEqual(balance.bankedReset?.ownerEmail, "owner@example.com")
        XCTAssertEqual(balance.bankedReset?.cards.first?.id, "relay-card")
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        let stored = try XCTUnwrap(cache.load(now: now))
        XCTAssertEqual(stored.reset, balance.bankedReset)

        for (showCards, showNonOfficialCards) in [(true, true), (false, true), (true, false)] {
            preferences.showBankedReset = showCards
            preferences.showNonOfficialBankedReset = showNonOfficialCards
            let directRendered = expectation(description: "balance after restart without Codex login")
            var directSnapshot: Snapshot?
            let direct = makeCoordinator(
                repository: repository,
                officialQuotaClient: OfficialQuotaClient(session: session,
                    credentialReader: FixtureCredentialReader(codexToken: nil)),
                codexResetCardCache: cache,
                actions: ProviderRefreshActions(
                    currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
                    isActiveClient: { _ in true },
                    render: { snapshot in
                        guard snapshot.kind == .balance, directSnapshot == nil else { return }
                        directSnapshot = snapshot
                        directRendered.fulfill()
                    },
                    storeClientSnapshot: { _, _, _ in },
                    quickSwitchSummaryChanged: { _ in }),
                refreshPreferences: preferences,
                now: { now })
            let before = DelayedBalanceURLProtocol.requestCount
            direct.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
            wait(for: [directRendered], timeout: 3)
            waitForCoordinator(direct)
            XCTAssertEqual(try XCTUnwrap(directSnapshot).bankedReset,
                showCards && showNonOfficialCards ? stored.reset : nil)
            XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, before + 1)
            XCTAssertEqual(cache.load(now: now)?.reset, stored.reset)
            direct.stop()
        }
    }

    func testNonOfficialCodexResetCardFailureKeepsSuccessfulBalance() throws {
        try setCurrentProvider("codex-custom")
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.path.contains("rate-limit-reset-credits") == true {
                return DelayedBalanceURLProtocol.Reply(data: Data("{}".utf8), statusCode: 500)
            }
            return DelayedBalanceURLProtocol.success(amount: "9.87", unit: "USD")
        }
        let suiteName = "ProviderRefreshCoordinatorTests.NonOfficialResetFailure.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.showNonOfficialBankedReset = true

        let rendered = expectation(description: "balance and isolated reset-card fallback")
        let cache = makeResetCardCache()
        let prior = CodexBankedReset(cards: [], ownerEmail: "previous@example.com")
        cache.save(prior, accountKey: prior.ownerEmail, fetchedAt: .now)
        rendered.expectedFulfillmentCount = 2
        let lock = NSLock()
        var snapshots: [Snapshot] = []
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-codex-token")
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            codexResetCardCache: cache,
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
                isActiveClient: { _ in true },
                render: { snapshot in
                    lock.lock(); snapshots.append(snapshot); lock.unlock()
                    rendered.fulfill()
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in }
            ),
            refreshPreferences: preferences
        )

        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        wait(for: [rendered], timeout: 3)
        waitForCoordinator(coordinator)

        lock.lock(); let captured = snapshots; lock.unlock()
        let balance = try XCTUnwrap(captured.last)
        XCTAssertEqual(balance.kind, .balance)
        XCTAssertEqual(try XCTUnwrap(balance.amount), 9.87, accuracy: 0.000001)
        XCTAssertNil(balance.bankedReset)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        XCTAssertEqual(cache.load(now: .now)?.reset, prior)
    }

    func testNonOfficialCodexResetFailureClearsPriorCardsButKeepsAttemptThrottle() throws {
        try setCurrentProvider("codex-custom")
        let clock = TestClock(date: Date())
        let cardInterval = ProviderRefreshCoordinator.nonOfficialResetCardRefreshInterval
        let lock = NSLock()
        var resetRequests = 0
        var balanceRequests = 0
        var onRender: ((Snapshot) -> Void)?
        var latest: Snapshot?
        DelayedBalanceURLProtocol.setHandler { request in
            guard request.url?.path.contains("rate-limit-reset-credits") == true else {
                let count = lock.withLock { balanceRequests += 1; return balanceRequests }
                return DelayedBalanceURLProtocol.success(amount: count < 3 ? "9.87" : "6.54", unit: "USD")
            }
            let count = lock.withLock { resetRequests += 1; return resetRequests }
            if count == 2 { return .init(data: Data("{}".utf8), statusCode: 500) }
            return .init(data: Data(#"{"available_count":1,"credits":[{"id":"relay-card","reset_type":"codex_rate_limits","status":"available","expires_at":"2099-01-01T00:00:00Z"}]}"#.utf8), statusCode: 200)
        }
        let suiteName = "ProviderRefreshCoordinatorTests.NonOfficialResetEviction.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.showBankedReset = true
        preferences.showNonOfficialBankedReset = true
        let actions = ProviderRefreshActions(
            currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
            isActiveClient: { _ in true },
            render: { snapshot in latest = snapshot; onRender?(snapshot) },
            storeClientSnapshot: { _, _, _ in }, quickSwitchSummaryChanged: { _ in })
        let coordinator = makeCoordinator(repository: repository,
            officialQuotaClient: OfficialQuotaClient(session: session, credentialReader: FixtureCredentialReader(codexToken: "fixture-token")),
            actions: actions, refreshPreferences: preferences, now: { clock.now })
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        func refresh(rendering description: String, where matches: @escaping (Snapshot) -> Bool) throws -> Snapshot {
            let rendered = expectation(description: description)
            var result: Snapshot?
            onRender = { snapshot in
                guard result == nil, matches(snapshot) else { return }
                result = snapshot
                rendered.fulfill()
            }
            defer { onRender = nil }
            coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
            wait(for: [rendered], timeout: 3)
            return try XCTUnwrap(result)
        }
        _ = try refresh(rendering: "successful reset credits") { $0.bankedReset?.availableCount == 1 }

        clock.advance(by: cardInterval)
        let failed = try refresh(rendering: "balance preserved after reset failure") {
            lock.withLock { resetRequests == 2 } && $0.bankedReset == nil
        }
        XCTAssertEqual(failed.kind, .balance)
        XCTAssertEqual(failed.amount, 9.87)

        clock.advance(by: cardInterval - 1)
        let stillHidden = try refresh(rendering: "a new balance inside the reset throttle") { $0.amount == 6.54 }
        XCTAssertEqual(lock.withLock { resetRequests }, 2)
        XCTAssertNil(stillHidden.bankedReset)

        waitForCoordinator(coordinator)
        let drained = expectation(description: "all balance and reset-cache publications drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
        XCTAssertEqual(latest?.amount, 6.54, "cached reset state must not republish an older balance after a success")
        XCTAssertEqual(latest?.date, stillHidden.date)

        clock.advance(by: 1)
        _ = try refresh(rendering: "reset credits recover at the next allowed attempt") {
            lock.withLock { resetRequests == 3 } && $0.bankedReset?.availableCount == 1
        }
    }

    func testResetPreferenceChangeRendersCacheAndDoesNotRefetchBalance() throws {
        try setCurrentProvider("codex-custom")
        let lock = NSLock()
        var requestPaths: [String] = []
        DelayedBalanceURLProtocol.setHandler { request in
            lock.lock(); requestPaths.append(request.url?.path ?? ""); lock.unlock()
            if request.url?.path.contains("rate-limit-reset-credits") == true {
                return DelayedBalanceURLProtocol.Reply(data: Data(#"{"available_count":0,"credits":[]}"#.utf8), statusCode: 200)
            }
            return DelayedBalanceURLProtocol.success(amount: "12.34", unit: "USD")
        }
        let suiteName = "ProviderRefreshCoordinatorTests.ResetPreferenceNoBalanceRefresh.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.showBankedReset = false
        preferences.showNonOfficialBankedReset = true

        let rendered = expectation(description: "initial balance rendered")
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-codex-token")),
            balanceAPIClient: BalanceAPIClient(session: session),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
                isActiveClient: { _ in true },
                render: { snapshot in
                    if snapshot.kind == .balance { rendered.fulfill() }
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in }),
            refreshPreferences: preferences)

        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        wait(for: [rendered], timeout: 3)
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        preferences.showBankedReset = true
        XCTAssertTrue(preferences.showBankedReset)
        XCTAssertTrue(preferences.showNonOfficialBankedReset)
        coordinator.resetCardsPreferenceChanged()
        waitForCoordinator(coordinator)
        waitForRequestCount(2)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        lock.lock(); let paths = requestPaths; lock.unlock()
        XCTAssertEqual(paths.filter { $0.contains("rate-limit-reset-credits") }.count, 1)
        XCTAssertEqual(paths.filter { !$0.contains("rate-limit-reset-credits") }.count, 1,
            "changing reset-card preferences does not issue another provider balance request")
    }

    func testNonOfficialCodexResetCardsSkipTransportWithoutLocalLogin() throws {
        try setCurrentProvider("codex-custom")
        DelayedBalanceURLProtocol.setHandler { request in
            XCTAssertFalse(request.url?.path.contains("rate-limit-reset-credits") == true)
            return DelayedBalanceURLProtocol.success(amount: "5.00", unit: "USD")
        }
        let suiteName = "ProviderRefreshCoordinatorTests.NonOfficialResetNoLogin.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.showBankedReset = true
        preferences.showNonOfficialBankedReset = true
        let rendered = expectation(description: "balance rendered without Codex login")
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(session: session,
                credentialReader: FixtureCredentialReader(codexToken: nil)),
            balanceAPIClient: BalanceAPIClient(session: session),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
                isActiveClient: { _ in true },
                render: { snapshot in
                    if snapshot.kind == .balance {
                        XCTAssertNil(snapshot.bankedReset)
                        rendered.fulfill()
                    }
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in }),
            refreshPreferences: preferences)
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        wait(for: [rendered], timeout: 3)
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1, "only the balance request reaches the transport")
    }

    func testLateResetCardResponseCannotReplaceNewerBalanceSnapshot() throws {
        try setCurrentProvider("codex-custom")
        let resetStarted = expectation(description: "reset-card read started")
        let initialBalance = expectation(description: "initial balance rendered")
        let refreshedBalance = expectation(description: "newer balance rendered")
        let refreshedWithCards = expectation(description: "latest balance receives delayed reset cards")
        let gate = DispatchSemaphore(value: 0)
        let stateLock = NSLock()
        var balanceRequests = 0
        var rendered: [Snapshot] = []
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.path.contains("rate-limit-reset-credits") == true {
                resetStarted.fulfill()
                return DelayedBalanceURLProtocol.Reply(
                    data: Data(#"{"available_count":1,"credits":[{"id":"late-card","reset_type":"codex_rate_limits","status":"available","expires_at":"2099-01-01T00:00:00Z"}]}"#.utf8),
                    statusCode: 200,
                    delayUntil: gate)
            }
            stateLock.lock()
            balanceRequests += 1
            let amount = balanceRequests == 1 ? "12.34" : "98.76"
            stateLock.unlock()
            return DelayedBalanceURLProtocol.success(amount: amount, unit: "USD")
        }
        defer { gate.signal() }
        let suiteName = "ProviderRefreshCoordinatorTests.NonOfficialResetRace.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.showBankedReset = true
        preferences.showNonOfficialBankedReset = true
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-codex-token")),
            balanceAPIClient: BalanceAPIClient(session: session),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
                isActiveClient: { _ in true },
                render: { snapshot in
                    stateLock.lock(); rendered.append(snapshot); stateLock.unlock()
                    if snapshot.kind == .balance, snapshot.amount == 12.34 { initialBalance.fulfill() }
                    if snapshot.kind == .balance, snapshot.amount == 98.76 {
                        if snapshot.bankedReset == nil { refreshedBalance.fulfill() }
                        if snapshot.bankedReset?.cards.first?.id == "late-card" { refreshedWithCards.fulfill() }
                    }
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in }),
            refreshPreferences: preferences)
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        wait(for: [resetStarted, initialBalance], timeout: 3)

        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false,
            userInitiated: true)
        wait(for: [refreshedBalance], timeout: 3)
        gate.signal()
        wait(for: [refreshedWithCards], timeout: 3)
        waitForCoordinator(coordinator)

        stateLock.lock(); let snapshots = rendered; stateLock.unlock()
        let latest = try XCTUnwrap(snapshots.last(where: { $0.bankedReset?.cards.first?.id == "late-card" }))
        XCTAssertEqual(try XCTUnwrap(latest.amount), 98.76, accuracy: 0.001,
            "a reset-card response arriving after a newer balance must re-render that newer snapshot")
    }

    func testMissingUsageScriptShowsConfigurationReason() throws {
        try withDatabase { db in
            try execute(db, sql: """
                UPDATE providers SET settings_config = '{"env":{"ANTHROPIC_API_KEY":"fixture-key"}}', meta = '{}'
                WHERE app_type = 'claude' AND is_current = 1
                """)
        }
        let rendered = expectation(description: "config failure card rendered")
        let lock = NSLock()
        var card: Snapshot?
        let actions = ProviderRefreshActions(
            currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
            isActiveClient: { _ in true },
            render: { snapshot in
                lock.lock(); card = snapshot; lock.unlock()
                rendered.fulfill()
            },
            storeClientSnapshot: { _, _, _ in },
            quickSwitchSummaryChanged: { _ in }
        )
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            actions: actions
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "claude"))
        XCTAssertEqual(current.queryFailure, .usageScriptMissing)
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: true, switched: false)
        wait(for: [rendered], timeout: 3)
        lock.lock(); let result = card; lock.unlock()
        XCTAssertEqual(result?.kind, .error)
        XCTAssertEqual(result?.message, BalanceQueryFailure.usageScriptMissing.userVisibleReason(language: .selected))
    }

    func testProviderChangeDuringRequestDropsLateCallback() throws {
        let requestStarted = DispatchSemaphore(value: 0)
        let releaseRequest = DispatchSemaphore(value: 0)
        DelayedBalanceURLProtocol.setHandler { _ in
            requestStarted.signal()
            releaseRequest.wait()
            return DelayedBalanceURLProtocol.success(amount: "9.00")
        }

        let recorder = PublicationRecorder()
        let callbackCompleted = expectation(description: "late callback completed")
        let actions = ProviderRefreshActions(
            currentProvider: { [repository] client in repository?.loadCurrent(appType: client.appType) },
            isActiveClient: { _ in true },
            render: { recorder.recordRender($0) },
            storeClientSnapshot: { client, providerID, snapshot in
                recorder.store(snapshot, client: client, providerID: providerID)
            },
            quickSwitchSummaryChanged: { _ in callbackCompleted.fulfill() },
        )
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-stale"),
            actions: actions
        )

        let codexCurrent = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(
            current: codexCurrent,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        XCTAssertEqual(requestStarted.wait(timeout: .now() + 2), .success)
        try setCurrentProvider("codex-replacement")
        releaseRequest.signal()

        wait(for: [callbackCompleted], timeout: 2)
        XCTAssertTrue(recorder.rendered.isEmpty)
        XCTAssertTrue(recorder.stored.isEmpty)
    }

    func testConcurrentStandardRefreshReadsAreConfinedToCoordinatorQueue() throws {
        DelayedBalanceURLProtocol.setHandler { _ in
            DelayedBalanceURLProtocol.success(amount: "12.00")
        }
        let dateSource = ConcurrentDateSource(date: Date(timeIntervalSince1970: 1_700_000_000))
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-confinement"),
            actions: makeActions(),
            now: { dateSource.read() }
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))

        DispatchQueue.concurrentPerform(iterations: 32) { _ in
            coordinator.refreshStandardProvider(
                current: current,
                client: .codex,
                forceBalance: false,
                switched: false
            )
        }

        waitForEvent(dateSource.firstRead)
        dateSource.releaseFirstRead()
        waitForCoordinator(coordinator)

        XCTAssertEqual(
            dateSource.maximumConcurrentReads,
            1,
            "cadence reads must never execute concurrently"
        )
    }

    func testStandardProviderCadenceRetainsConfiguredIntervalAndResetBehavior() throws {
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let summaryUpdated = DispatchSemaphore(value: 0)
        let responseCounter = IncrementingCounter()
        DelayedBalanceURLProtocol.setHandler { _ in
            let amount = responseCounter.next()
            return DelayedBalanceURLProtocol.success(amount: "\(amount).00")
        }
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-standard-cadence"),
            actions: makeActions { _ in summaryUpdated.signal() },
            now: { clock.now }
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        let interval = TimeInterval(max(current.query?.intervalMinutes ?? 1, 1) * 60)

        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        clock.advance(by: interval - 1)
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        clock.advance(by: 1)
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)

        coordinator.resetCadence()
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)
    }

    func testAbsentDatabasePublishesLocalCodexOfficialQuota() throws {
        try FileManager.default.removeItem(at: databaseURL)
        try FileManager.default.removeItem(at: temporaryDirectoryURL.appendingPathComponent(".codex/config.toml"))
        let resolver = CurrentProviderResolver(repository: repository)
        let provider = try XCTUnwrap(resolver.currentProvider(.codex))
        let rendered = expectation(description: "local official quota rendered")
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "0.00") }
        let officialClient = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
            parser: IncrementingOfficialQuotaParser(counter: IncrementingCounter()))
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: officialClient,
            balanceAPIClient: BalanceAPIClient(session: session), queue: DispatchQueue(label: "test.local-official"),
            actions: ProviderRefreshActions(
                currentProvider: resolver.currentProvider, isActiveClient: { $0 == .codex },
                render: { snapshot in
                    guard snapshot.kind == .official else { return }
                    XCTAssertFalse(snapshot.officialQuotaWindows.isEmpty)
                    rendered.fulfill()
                }, storeClientSnapshot: { _, _, _ in }, quickSwitchSummaryChanged: { _ in }))
        coordinator.refreshStandardProvider(current: provider, client: .codex, forceBalance: true, switched: true)
        wait(for: [rendered], timeout: 3)
    }

    func testBackgroundLocalCodexPollUsesOfficialCadenceAndDeliversNotification() throws {
        try FileManager.default.removeItem(at: databaseURL)
        try FileManager.default.removeItem(at: temporaryDirectoryURL.appendingPathComponent(".codex/config.toml"))
        let suite = "ProviderRefreshCoordinatorTests.LocalCodex.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let notifications = BalanceNotificationCoordinator(defaults: defaults, client: client)
        let providerID = LocalOfficialProvider.id(for: .codex)
        notifications.setGlobalEnabled(true)
        let target = try XCTUnwrap(notifications.monitoredNotificationTargets().first { $0.client == .codex })
        XCTAssertNil(target.providerIDs)
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let sample = DispatchSemaphore(value: 0)
        let resolver = CurrentProviderResolver(repository: repository)
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "0.00") }
        let coordinator = makeCoordinator(repository: repository,
            officialQuotaClient: OfficialQuotaClient(session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: IncrementingOfficialQuotaParser(counter: IncrementingCounter())),
            actions: ProviderRefreshActions(
                currentProvider: resolver.currentProvider, isActiveClient: { $0 == .claude },
                render: { _ in XCTFail("background Codex quota must not replace the Claude card") },
                storeClientSnapshot: { _, _, _ in }, quickSwitchSummaryChanged: { _ in },
                notificationSnapshot: { agent, id, snapshot in
                    XCTAssertEqual(agent, .codex)
                    XCTAssertEqual(id, providerID)
                    notifications.process(snapshot: snapshot, agent: .gpt, providerID: id)
                    sample.signal()
                }),
            now: { clock.now })
        func poll() {
            coordinator.refreshQuickSwitchSummaries(force: false, for: target.client, providerIDs: target.providerIDs)
        }
        poll()
        waitForEvent(sample)
        XCTAssertEqual(client.deliveries.count, 1)
        clock.advance(by: 3)
        poll()
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        clock.advance(by: 57)
        poll()
        waitForEvent(sample)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        XCTAssertEqual(client.deliveries.count, 1, "the next low sample does not repeat the alert")
    }

    func testOfficialProviderCadenceRetainsSixtySecondIntervalAndResetBehavior() throws {
        try setCurrentProvider("codex-replacement")
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let summaryUpdated = DispatchSemaphore(value: 0)
        let responseCounter = IncrementingCounter()
        DelayedBalanceURLProtocol.setHandler { _ in
            DelayedBalanceURLProtocol.success(amount: "0.00")
        }
        let officialClient = OfficialQuotaClient(
            session: session,
            credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
            parser: IncrementingOfficialQuotaParser(counter: responseCounter)
        )
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: officialClient,
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-official-cadence"),
            actions: makeActions { _ in summaryUpdated.signal() },
            now: { clock.now }
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))

        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        clock.advance(by: 59)
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        clock.advance(by: 1)
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)

        coordinator.resetCadence()
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)
    }

    func testConfiguredOfficialCadenceHonorsSelectedIntervalForCodex() throws {
        try setCurrentProvider("codex-replacement")
        let suite = "OfficialCadence.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.officialUsageRefreshInterval = 60
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let ready = DispatchSemaphore(value: 0)
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: Data("{}".utf8), statusCode: 200) }
        let coordinator = makeCoordinator(repository: repository,
            officialQuotaClient: OfficialQuotaClient(session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture"),
                parser: IncrementingOfficialQuotaParser(counter: IncrementingCounter())),
            actions: makeActions { _ in ready.signal() }, refreshPreferences: preferences, now: { clock.now })
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        waitForEvent(ready)
        clock.advance(by: 179)
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        clock.advance(by: 1)
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: false, switched: false)
        waitForEvent(ready)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
    }

    private func useClaudeOfficialProvider() throws -> CCSwitchProvider {
        try withDatabase { database in
            try execute(database, sql: "UPDATE providers SET name = 'Claude Official', category = 'official', settings_config = '{}', meta = '{}' WHERE app_type = 'claude'")
        }
        return try XCTUnwrap(repository.loadCurrent(appType: "claude"))
    }

    private static let claudeUsage = Data(#"{"five_hour":{"utilization":23,"resets_at":"2099-01-01T05:00:00Z"},"seven_day":{"utilization":41,"resets_at":"2099-01-07T00:00:00Z"}}"#.utf8)

    func testOfficialRefreshUsesUsageCreditsAndDoesNotCallResetCreditList() throws {
        try setCurrentProvider("codex-replacement")
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour,
            remaining: 80,
            label: "5-hour quota",
            daysText: "5 hours",
            reset: "5h",
            durationSeconds: 5 * 3_600
        )
        let sevenDay = OfficialQuotaWindow(
            kind: .sevenDay,
            remaining: 45,
            label: "7-day quota",
            daysText: "7 days",
            reset: "7d",
            durationSeconds: 7 * 86_400
        )
        let bankedReset = CodexBankedReset(cards: [
                CodexBankedResetCard(
                    id: "usage-card",
                    resetType: "codex_rate_limits",
                    titleText: tr(.keyCodexBankedResetFullResetTitle),
                    expiresAt: Date(timeIntervalSince1970: 1_700_086_400),
                    expiresText: "Expires later"
                )
            ])
        let requestLock = NSLock()
        var requestPaths: [String] = []
        DelayedBalanceURLProtocol.setHandler { request in
            requestLock.lock()
            requestPaths.append(request.url?.path ?? "")
            requestLock.unlock()
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertFalse((request.url?.path ?? "").contains("consume"))
            if request.url?.path == "/api/forecast" {
                XCTAssertEqual(request.url?.host, "codex-reset.com")
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                return DelayedBalanceURLProtocol.Reply(
                    data: ResponseParsersTests.codexResetIssueJSON,
                    statusCode: 200
                )
            }
            return DelayedBalanceURLProtocol.Reply(
                data: Data(#"{"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000}}}"#.utf8),
                statusCode: 200
            )
        }
        let rendered = expectation(description: "official snapshot with usage credits")
        let cache = makeResetCardCache()
        rendered.expectedFulfillmentCount = 2
        var captured: Snapshot?
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: FixedOfficialQuotaParser(
                    windows: [fiveHour, sevenDay],
                    bankedReset: bankedReset
                )
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            codexResetCardCache: cache,
            queue: DispatchQueue(label: "test.provider-refresh-banked-reset-usage"),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in
                    repository?.loadCurrent(appType: client.appType)
                },
                isActiveClient: { _ in true },
                render: { snapshot in
                    captured = snapshot
                    rendered.fulfill()
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in },
            )
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        wait(for: [rendered], timeout: 2)
        XCTAssertEqual(try XCTUnwrap(captured).officialQuotaWindows.map(\.kind), [.fiveHour, .sevenDay])
        XCTAssertEqual(try XCTUnwrap(captured).bankedReset?.availableCount, 1)
        XCTAssertEqual(cache.load(now: Date(timeIntervalSince1970: 1_700_000_000))?.reset.cards.first?.id, "usage-card")
        XCTAssertEqual(try XCTUnwrap(captured).resetForecast.probability24h, .percent(24))
        XCTAssertEqual(try XCTUnwrap(captured).resetForecast.probability48h, .percent(42))
        XCTAssertEqual(try XCTUnwrap(captured).resetForecast.confidence, .low)
        requestLock.lock()
        let paths = requestPaths
        requestLock.unlock()
        XCTAssertEqual(paths.filter { $0.contains("rate-limit-reset-credits") }, [])
        XCTAssertEqual(paths.filter { $0.contains("consume") }, [])
        XCTAssertTrue(paths.contains("/api/forecast"))
    }

    func testOfficialRefreshHidesBankedResetWhenCreditListFailsAndKeepsQuotaWindows() throws {
        try setCurrentProvider("codex-replacement")
        let cache = makeResetCardCache()
        let prior = CodexBankedReset(cards: [], ownerEmail: "previous@example.com")
        cache.save(prior, accountKey: prior.ownerEmail, fetchedAt: .now)
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour,
            remaining: 80,
            label: "5-hour quota",
            daysText: "5 hours",
            reset: "5h",
            durationSeconds: 5 * 3_600
        )
        let sevenDay = OfficialQuotaWindow(
            kind: .sevenDay,
            remaining: 45,
            label: "7-day quota",
            daysText: "7 days",
            reset: "7d",
            durationSeconds: 7 * 86_400
        )
        let requestLock = NSLock()
        var requestPaths: [String] = []
        DelayedBalanceURLProtocol.setHandler { request in
            requestLock.lock()
            requestPaths.append(request.url?.path ?? "")
            requestLock.unlock()
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertFalse((request.url?.path ?? "").contains("consume"))
            if request.url?.path.contains("rate-limit-reset-credits") == true {
                return DelayedBalanceURLProtocol.Reply(
                    data: Data(#"{"error":"fixture-list-unavailable"}"#.utf8),
                    statusCode: 500
                )
            }
            if request.url?.path == "/api/forecast" {
                return DelayedBalanceURLProtocol.Reply(
                    data: ResponseParsersTests.codexResetIssueJSON,
                    statusCode: 200
                )
            }
            return DelayedBalanceURLProtocol.Reply(
                data: Data(#"{"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000}}}"#.utf8),
                statusCode: 200
            )
        }
        let rendered = expectation(description: "official snapshot after list failure")
        var captured: Snapshot?
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: FixedOfficialQuotaParser(
                    windows: [fiveHour, sevenDay],
                    bankedResetNeedsCreditList: true
                )
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            codexResetCardCache: cache,
            queue: DispatchQueue(label: "test.provider-refresh-banked-reset-list-failure"),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in
                    repository?.loadCurrent(appType: client.appType)
                },
                isActiveClient: { _ in true },
                render: { snapshot in
                    captured = snapshot
                    rendered.fulfill()
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in },
            )
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        wait(for: [rendered], timeout: 2)
        let snapshot = try XCTUnwrap(captured)
        XCTAssertEqual(snapshot.officialQuotaWindows.map(\.kind), [.fiveHour, .sevenDay])
        XCTAssertEqual(snapshot.officialQuotaWindows.map(\.remaining), [80, 45])
        XCTAssertNil(snapshot.bankedReset)
        XCTAssertEqual(snapshot.resetForecast, .unavailable)
        XCTAssertEqual(cache.load(now: .now)?.reset, prior)
        requestLock.lock()
        let paths = requestPaths
        requestLock.unlock()
        XCTAssertTrue(paths.contains { $0.contains("/backend-api/wham/usage") })
        XCTAssertTrue(paths.contains { $0.contains("/backend-api/wham/rate-limit-reset-credits") })
        XCTAssertFalse(paths.contains { $0.contains("consume") })
        XCTAssertFalse(paths.contains("/api/forecast"))
    }

    func testOfficialRefreshDrawsBankedResetDetailsFromReadOnlyCreditList() throws {
        try setCurrentProvider("codex-replacement")
        let fixedNow = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-03T01:32:00Z"))
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour,
            remaining: 80,
            label: "5-hour quota",
            daysText: "5 hours",
            reset: "5h",
            durationSeconds: 5 * 3_600
        )
        let sevenDay = OfficialQuotaWindow(
            kind: .sevenDay,
            remaining: 45,
            label: "7-day quota",
            daysText: "7 days",
            reset: "7d",
            durationSeconds: 7 * 86_400
        )
        DelayedBalanceURLProtocol.setHandler { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertFalse((request.url?.path ?? "").contains("consume"))
            if request.url?.path.contains("rate-limit-reset-credits") == true {
                return DelayedBalanceURLProtocol.Reply(
                    data: Data(#"{"available_count":1,"credits":[{"id":"RateLimitResetCredit_list","reset_type":"codex_rate_limits","status":"available","expires_at":"2026-10-04T01:32:00Z"}]}"#.utf8),
                    statusCode: 200
                )
            }
            if request.url?.path == "/api/forecast" {
                XCTAssertNil(request.value(forHTTPHeaderField: "Authorization"))
                XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
                return DelayedBalanceURLProtocol.Reply(
                    data: ResponseParsersTests.codexResetIssueJSON,
                    statusCode: 200
                )
            }
            return DelayedBalanceURLProtocol.Reply(
                data: Data(#"{"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000}}}"#.utf8),
                statusCode: 200
            )
        }
        let rendered = expectation(description: "official snapshot after list success")
        let cache = makeResetCardCache()
        rendered.expectedFulfillmentCount = 2
        var captured: Snapshot?
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: FixedOfficialQuotaParser(
                    windows: [fiveHour, sevenDay],
                    bankedResetNeedsCreditList: true
                )
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            codexResetCardCache: cache,
            queue: DispatchQueue(label: "test.provider-refresh-banked-reset-list-success"),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in
                    repository?.loadCurrent(appType: client.appType)
                },
                isActiveClient: { _ in true },
                render: { snapshot in
                    captured = snapshot
                    rendered.fulfill()
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in },
            ),
            now: { fixedNow }
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        wait(for: [rendered], timeout: 2)
        let snapshot = try XCTUnwrap(captured)
        XCTAssertEqual(snapshot.officialQuotaWindows.map(\.kind), [.fiveHour, .sevenDay])
        XCTAssertEqual(snapshot.bankedReset?.availableCount, 1)
        XCTAssertEqual(snapshot.bankedReset?.cards.first?.resetType, "codex_rate_limits")
        XCTAssertEqual(cache.load(now: fixedNow)?.reset, snapshot.bankedReset)
        XCTAssertEqual(snapshot.resetForecast.probability24h, .percent(24))
        XCTAssertEqual(snapshot.resetForecast.probability48h, .percent(42))
        XCTAssertEqual(snapshot.resetForecast.confidence, .low)
    }

    func testOfficialRefreshKeepsBankedResetWhenForecastFails() throws {
        try setCurrentProvider("codex-replacement")
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour,
            remaining: 80,
            label: "5-hour quota",
            daysText: "5 hours",
            reset: "5h",
            durationSeconds: 5 * 3_600
        )
        let bankedReset = CodexBankedReset(cards: [
                CodexBankedResetCard(
                    id: "usage-card",
                    resetType: "codex_rate_limits",
                    titleText: tr(.keyCodexBankedResetFullResetTitle),
                    expiresAt: Date(timeIntervalSince1970: 1_700_086_400),
                    expiresText: "Expires later"
                )
            ])
        DelayedBalanceURLProtocol.setHandler { request in
            XCTAssertEqual(request.httpMethod, "GET")
            if request.url?.path == "/api/forecast" {
                return DelayedBalanceURLProtocol.Reply(
                    data: Data("{}".utf8),
                    statusCode: 500
                )
            }
            return DelayedBalanceURLProtocol.Reply(
                data: Data(#"{"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000}}}"#.utf8),
                statusCode: 200
            )
        }
        let rendered = expectation(description: "official snapshot after forecast failure")
        rendered.expectedFulfillmentCount = 2
        var captured: Snapshot?
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: FixedOfficialQuotaParser(
                    windows: [fiveHour],
                    bankedReset: bankedReset
                )
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-forecast-failure"),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in
                    repository?.loadCurrent(appType: client.appType)
                },
                isActiveClient: { _ in true },
                render: { snapshot in
                    captured = snapshot
                    rendered.fulfill()
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in },
            )
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        wait(for: [rendered], timeout: 2)
        let snapshot = try XCTUnwrap(captured)
        XCTAssertEqual(snapshot.bankedReset?.availableCount, 1)
        XCTAssertEqual(snapshot.resetForecast, .unavailable)
        XCTAssertEqual(snapshot.resetForecast.probability24h.displayText, "--%")
        XCTAssertEqual(snapshot.resetForecast.confidence.displayText(), "--")
    }

    func testOfficialRefreshRendersQuotaBeforeForecastAndHonorsSixtySecondTTL() throws {
        try setCurrentProvider("codex-replacement")
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour,
            remaining: 80,
            label: "5-hour quota",
            daysText: "5 hours",
            reset: "5h",
            durationSeconds: 5 * 3_600
        )
        let bankedReset = CodexBankedReset(cards: [
            CodexBankedResetCard(
                id: "usage-card",
                resetType: "codex_rate_limits",
                titleText: tr(.keyCodexBankedResetFullResetTitle),
                expiresAt: Date(timeIntervalSince1970: 1_700_086_400),
                expiresText: "Expires later"
            )
        ])
        let forecastStarted = DispatchSemaphore(value: 0)
        let releaseForecast = DispatchSemaphore(value: 0)
        let requestLock = NSLock()
        var forecastCount = 0
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.path == "/api/forecast" {
                requestLock.lock()
                forecastCount += 1
                requestLock.unlock()
                forecastStarted.signal()
                releaseForecast.wait()
                return DelayedBalanceURLProtocol.Reply(
                    data: ResponseParsersTests.codexResetIssueJSON,
                    statusCode: 200
                )
            }
            return DelayedBalanceURLProtocol.Reply(
                data: Data(#"{"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000}}}"#.utf8),
                statusCode: 200
            )
        }
        let firstQuota = expectation(description: "quota rendered before forecast")
        let firstForecast = expectation(description: "forecast filled after quota")
        let cached = expectation(description: "cached forecast reused")
        let refreshed = expectation(description: "ttl expired refetches")
        let snapshotLock = NSLock()
        var snapshots: [Snapshot] = []
        var phase = 0
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: FixedOfficialQuotaParser(
                    windows: [fiveHour],
                    bankedReset: bankedReset
                )
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-forecast-ttl"),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in
                    repository?.loadCurrent(appType: client.appType)
                },
                isActiveClient: { _ in true },
                render: { snapshot in
                    snapshotLock.lock()
                    snapshots.append(snapshot)
                    let currentPhase = phase
                    if currentPhase == 0, snapshots.count == 1 {
                        snapshotLock.unlock()
                        firstQuota.fulfill()
                        return
                    }
                    if currentPhase == 0, snapshot.resetForecast.hasAnyValue {
                        phase = 1
                        snapshotLock.unlock()
                        firstForecast.fulfill()
                        return
                    }
                    if currentPhase == 1, snapshot.resetForecast.isCached {
                        phase = 2
                        snapshotLock.unlock()
                        cached.fulfill()
                        return
                    }
                    if currentPhase == 2,
                       snapshot.resetForecast.hasAnyValue,
                       !snapshot.resetForecast.isCached {
                        phase = 3
                        snapshotLock.unlock()
                        refreshed.fulfill()
                        return
                    }
                    snapshotLock.unlock()
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in },
            ),
            now: { clock.now }
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        wait(for: [firstQuota], timeout: 2)
        snapshotLock.lock()
        let firstSnapshot = snapshots[0]
        snapshotLock.unlock()
        XCTAssertEqual(firstSnapshot.bankedReset?.availableCount, 1)
        XCTAssertEqual(firstSnapshot.resetForecast, .unavailable)
        XCTAssertEqual(forecastStarted.wait(timeout: .now() + 2), .success)
        releaseForecast.signal()
        wait(for: [firstForecast], timeout: 2)
        snapshotLock.lock()
        let filled = snapshots.last
        snapshotLock.unlock()
        XCTAssertEqual(filled?.resetForecast.probability24h, .percent(24))
        XCTAssertFalse(filled?.resetForecast.isCached ?? true)

        clock.advance(by: 30)
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        wait(for: [cached], timeout: 2)
        requestLock.lock()
        let countAfterCache = forecastCount
        requestLock.unlock()
        XCTAssertEqual(countAfterCache, 1)
        snapshotLock.lock()
        let cachedSnapshot = snapshots.last
        snapshotLock.unlock()
        XCTAssertEqual(cachedSnapshot?.resetForecast.probability24h, .percent(24))
        XCTAssertEqual(cachedSnapshot?.resetForecast.isCached, true)

        clock.advance(by: ProviderRefreshCoordinator.codexResetForecastTTL)
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        XCTAssertEqual(forecastStarted.wait(timeout: .now() + 2), .success)
        releaseForecast.signal()
        wait(for: [refreshed], timeout: 2)
        requestLock.lock()
        let countAfterTTL = forecastCount
        requestLock.unlock()
        XCTAssertEqual(countAfterTTL, 2)
        snapshotLock.lock()
        let refreshedSnapshot = snapshots.last
        snapshotLock.unlock()
        XCTAssertEqual(refreshedSnapshot?.resetForecast.isCached, false)
    }

    func testOfficialRefreshKeepsCachedForecastWhenLaterFetchFails() throws {
        try setCurrentProvider("codex-replacement")
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour,
            remaining: 80,
            label: "5-hour quota",
            daysText: "5 hours",
            reset: "5h",
            durationSeconds: 5 * 3_600
        )
        let bankedReset = CodexBankedReset(cards: [
            CodexBankedResetCard(
                id: "usage-card",
                resetType: "codex_rate_limits",
                titleText: tr(.keyCodexBankedResetFullResetTitle),
                expiresAt: Date(timeIntervalSince1970: 1_700_086_400),
                expiresText: "Expires later"
            )
        ])
        let requestLock = NSLock()
        var forecastStatus = 200
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.path == "/api/forecast" {
                requestLock.lock()
                let status = forecastStatus
                requestLock.unlock()
                return DelayedBalanceURLProtocol.Reply(
                    data: status == 200 ? ResponseParsersTests.codexResetIssueJSON : Data("{}".utf8),
                    statusCode: status
                )
            }
            return DelayedBalanceURLProtocol.Reply(
                data: Data(#"{"rate_limit":{"primary_window":{"used_percent":20,"limit_window_seconds":18000}}}"#.utf8),
                statusCode: 200
            )
        }
        let first = expectation(description: "first forecast success")
        let fallback = expectation(description: "failed fetch keeps cache")
        first.expectedFulfillmentCount = 2
        fallback.expectedFulfillmentCount = 2
        let phaseLock = NSLock()
        var waitingForFallback = false
        var captured: Snapshot?
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: FixedOfficialQuotaParser(
                    windows: [fiveHour],
                    bankedReset: bankedReset
                )
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-forecast-cache-fallback"),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] client in
                    repository?.loadCurrent(appType: client.appType)
                },
                isActiveClient: { _ in true },
                render: { snapshot in
                    captured = snapshot
                    phaseLock.lock()
                    let isFallback = waitingForFallback
                    phaseLock.unlock()
                    if isFallback {
                        fallback.fulfill()
                    } else {
                        first.fulfill()
                    }
                },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in },
            ),
            now: { clock.now }
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        wait(for: [first], timeout: 2)
        XCTAssertEqual(captured?.resetForecast.probability24h, .percent(24))
        let updatedAt = captured?.resetForecast.updatedAt

        requestLock.lock()
        forecastStatus = 500
        requestLock.unlock()
        clock.advance(by: ProviderRefreshCoordinator.codexResetForecastTTL)
        phaseLock.lock()
        waitingForFallback = true
        phaseLock.unlock()
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        wait(for: [fallback], timeout: 2)
        XCTAssertEqual(captured?.resetForecast.probability24h, .percent(24))
        XCTAssertEqual(captured?.resetForecast.probability48h, .percent(42))
        XCTAssertEqual(captured?.resetForecast.updatedAt, updatedAt)
        XCTAssertEqual(captured?.resetForecast.isCached, true)
        XCTAssertEqual(captured?.bankedReset?.availableCount, 1)
    }

    func testQuickSwitchCadenceRetainsSixtySecondIntervalAndResetBehavior() throws {
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let summaryUpdated = DispatchSemaphore(value: 0)
        let responseCounter = IncrementingCounter()
        DelayedBalanceURLProtocol.setHandler { _ in
            let amount = responseCounter.next()
            return DelayedBalanceURLProtocol.success(amount: "\(amount).00")
        }
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-quick-switch-cadence"),
            actions: makeActions { _ in summaryUpdated.signal() },
            now: { clock.now }
        )

        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        clock.advance(by: 59)
        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        clock.advance(by: 1)
        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)

        coordinator.resetCadence()
        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)
    }

    func testQuickSwitchCadenceIsTrackedPerClientAndFeedsNotificationSnapshots() throws {
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let summaryUpdated = DispatchSemaphore(value: 0)
        let snapshotLock = NSLock()
        var snapshotClients: [AssistantClient] = []
        let responseCounter = IncrementingCounter()
        DelayedBalanceURLProtocol.setHandler { _ in
            let amount = responseCounter.next()
            return DelayedBalanceURLProtocol.success(amount: "\(amount).00")
        }
        let actions = ProviderRefreshActions(
            currentProvider: { [repository] client in
                repository?.loadCurrent(appType: client.appType)
            },
            isActiveClient: { client in
                client == .codex
            },
            render: { _ in },
            storeClientSnapshot: { _, _, _ in },
            quickSwitchSummaryChanged: { _ in summaryUpdated.signal() },
            notificationSnapshot: { client, _, _ in
                snapshotLock.lock()
                snapshotClients.append(client)
                snapshotLock.unlock()
            }
        )
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-quick-switch-per-client"),
            actions: actions,
            now: { clock.now }
        )

        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)

        coordinator.refreshQuickSwitchSummaries(force: false, for: .claude)
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)

        coordinator.refreshQuickSwitchSummaries(force: false, for: .grok)
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)

        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)

        clock.advance(by: 60)
        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 4)

        snapshotLock.lock()
        let clients = Set(snapshotClients)
        snapshotLock.unlock()
        XCTAssertEqual(clients, [.codex, .claude, .grok])
    }

    func testNotificationRefreshRequestsOnlyEnabledProviders() throws {
        try withDatabase { database in
            try execute(
                database,
                sql: """
                INSERT INTO providers VALUES (
                    'claude-extra', 'Claude Extra',
                    '{"api_key":"fixture-key","base_url":"https://claude-extra.provider.test"}',
                    '{"usage_script":{"enabled":true,"accessToken":"fixture-key","baseUrl":"https://claude-extra.provider.test","code":"url: `{{baseUrl}}/usage`"}}',
                    'custom', 'https://claude-extra.provider.test', 'claude', 0, 2, 2
                );
                """
            )
        }
        let responseCounter = IncrementingCounter()
        DelayedBalanceURLProtocol.setHandler { _ in
            let amount = responseCounter.next()
            return DelayedBalanceURLProtocol.success(amount: "\(amount).00")
        }
        let summaryUpdated = DispatchSemaphore(value: 0)
        let snapshotLock = NSLock()
        var snapshotProviderIDs: [String] = []
        let actions = ProviderRefreshActions(
            currentProvider: { [repository] client in
                repository?.loadCurrent(appType: client.appType)
            },
            isActiveClient: { client in
                client == .codex
            },
            render: { _ in },
            storeClientSnapshot: { _, _, _ in },
            quickSwitchSummaryChanged: { _ in summaryUpdated.signal() },
            notificationSnapshot: { _, providerID, _ in
                snapshotLock.lock()
                snapshotProviderIDs.append(providerID)
                snapshotLock.unlock()
            }
        )
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-notification-enabled-providers"),
            actions: actions
        )

        coordinator.refreshQuickSwitchSummaries(force: true, for: .claude)
        waitForEvent(summaryUpdated)
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        snapshotLock.lock()
        XCTAssertEqual(Set(snapshotProviderIDs), ["claude-custom", "claude-extra"])
        snapshotLock.unlock()

        coordinator.refreshQuickSwitchSummaries(
            force: true,
            for: .claude,
            providerIDs: ["claude-custom"]
        )
        waitForEvent(summaryUpdated)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)
        snapshotLock.lock()
        XCTAssertEqual(snapshotProviderIDs.last, "claude-custom")
        snapshotLock.unlock()
    }

    func testDisabledProviderWithPendingAlertStillRefreshesUntilRearm() throws {
        try withDatabase { database in
            try execute(
                database,
                sql: """
                INSERT INTO providers VALUES (
                    'claude-extra', 'Claude Extra',
                    '{"api_key":"fixture-key","base_url":"https://claude-extra.provider.test"}',
                    '{"usage_script":{"enabled":true,"accessToken":"fixture-key","baseUrl":"https://claude-extra.provider.test","code":"url: `{{baseUrl}}/usage`"}}',
                    'custom', 'https://claude-extra.provider.test', 'claude', 0, 2, 2
                );
                """
            )
        }
        let notificationClient = RecordingBalanceNotificationClient()
        let suiteName = "ProviderRefreshCoordinatorTests.PendingRearm.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        BalanceNotificationSettingsStore(defaults: defaults).update {
            $0.unlistedProvidersEnabled = false
        }
        let notifications = BalanceNotificationCoordinator(
            defaults: defaults,
            client: notificationClient
        )
        notifications.setGlobalEnabled(true)
        notifications.setAgentEnabled(true, agent: .claude)
        notifications.setProviderEnabled(true, agent: .claude, providerID: "claude-custom")
        notifications.setProviderEnabled(false, agent: .claude, providerID: "claude-extra")
        let balanceKey = BalanceNotificationResourceKey(
            agent: .claude,
            providerID: "claude-custom",
            resourceID: "balance"
        )
        notifications.updateRule(key: balanceKey, kind: .balance, unit: "USD") { rule in
            rule.firstThreshold = 20
            rule.secondEnabled = true
            rule.secondThreshold = 5
        }

        func balanceSnapshot(_ amount: Double) -> Snapshot {
            Snapshot.balance("Claude Custom", amount, "USD", nil, Date())
        }
        notifications.process(snapshot: balanceSnapshot(21), agent: .claude, providerID: "claude-custom")
        notifications.process(snapshot: balanceSnapshot(19), agent: .claude, providerID: "claude-custom")
        notifications.process(snapshot: balanceSnapshot(4), agent: .claude, providerID: "claude-custom")
        XCTAssertEqual(notificationClient.deliveries.count, 2)
        XCTAssertEqual(notifications.settings.rule(for: balanceKey)?.stage, .second)

        notifications.setProviderEnabled(false, agent: .claude, providerID: "claude-custom")
        let pending = notifications.monitoredNotificationTargets().first { $0.client == .claude }
        XCTAssertEqual(pending?.providerIDs, ["claude-custom"])

        let amounts = AmountQueue(["100.00", "15.00"])
        DelayedBalanceURLProtocol.setHandler { _ in
            DelayedBalanceURLProtocol.success(amount: amounts.next())
        }
        let processed = DispatchSemaphore(value: 0)
        let snapshotLock = NSLock()
        var snapshotProviderIDs: [String] = []
        let actions = ProviderRefreshActions(
            currentProvider: { [repository] client in
                repository?.loadCurrent(appType: client.appType)
            },
            isActiveClient: { client in
                client == .codex
            },
            render: { _ in },
            storeClientSnapshot: { _, _, _ in },
            quickSwitchSummaryChanged: { _ in },
            notificationSnapshot: { _, providerID, snapshot in
                notifications.process(
                    snapshot: snapshot,
                    agent: .claude,
                    providerID: providerID
                )
                snapshotLock.lock()
                snapshotProviderIDs.append(providerID)
                snapshotLock.unlock()
                processed.signal()
            }
        )
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-pending-rearm"),
            actions: actions
        )

        let target = try XCTUnwrap(notifications.monitoredNotificationTargets().first { $0.client == .claude })
        coordinator.refreshQuickSwitchSummaries(
            force: true,
            for: .claude,
            providerIDs: target.providerIDs
        )
        waitForEvent(processed)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        snapshotLock.lock()
        XCTAssertEqual(snapshotProviderIDs, ["claude-custom"])
        snapshotLock.unlock()
        XCTAssertEqual(notificationClient.deliveries.count, 2, "Provider OFF must not deliver during reset")
        XCTAssertEqual(notifications.settings.rule(for: balanceKey)?.stage, .normal)
        XCTAssertEqual(
            notifications.monitoredNotificationTargets().first { $0.client == .claude },
            nil
        )

        notifications.setProviderEnabled(true, agent: .claude, providerID: "claude-custom")
        let enabled = try XCTUnwrap(notifications.monitoredNotificationTargets().first { $0.client == .claude })
        XCTAssertEqual(enabled.providerIDs, ["claude-custom"])
        coordinator.refreshQuickSwitchSummaries(
            force: true,
            for: .claude,
            providerIDs: enabled.providerIDs
        )
        waitForEvent(processed)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        XCTAssertEqual(notificationClient.deliveries.count, 3)
        XCTAssertEqual(notifications.settings.rule(for: balanceKey)?.stage, .first)
    }

    func testDisabledAgentWithPendingAlertStillRefreshesUntilRearm() throws {
        try withDatabase { database in
            try execute(
                database,
                sql: """
                INSERT INTO providers VALUES (
                    'claude-extra', 'Claude Extra',
                    '{"api_key":"fixture-key","base_url":"https://claude-extra.provider.test"}',
                    '{"usage_script":{"enabled":true,"accessToken":"fixture-key","baseUrl":"https://claude-extra.provider.test","code":"url: `{{baseUrl}}/usage`"}}',
                    'custom', 'https://claude-extra.provider.test', 'claude', 0, 2, 2
                );
                """
            )
        }
        let notificationClient = RecordingBalanceNotificationClient()
        let suiteName = "ProviderRefreshCoordinatorTests.AgentPendingRearm.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        BalanceNotificationSettingsStore(defaults: defaults).update {
            $0.unlistedProvidersEnabled = false
        }
        let notifications = BalanceNotificationCoordinator(
            defaults: defaults,
            client: notificationClient
        )
        notifications.setGlobalEnabled(true)
        notifications.setAgentEnabled(true, agent: .claude)
        notifications.setProviderEnabled(true, agent: .claude, providerID: "claude-custom")
        notifications.setProviderEnabled(false, agent: .claude, providerID: "claude-extra")
        let balanceKey = BalanceNotificationResourceKey(
            agent: .claude,
            providerID: "claude-custom",
            resourceID: "balance"
        )
        notifications.updateRule(key: balanceKey, kind: .balance, unit: "USD") { rule in
            rule.firstThreshold = 20
            rule.secondEnabled = true
            rule.secondThreshold = 5
        }

        func balanceSnapshot(_ amount: Double) -> Snapshot {
            Snapshot.balance("Claude Custom", amount, "USD", nil, Date())
        }
        notifications.process(snapshot: balanceSnapshot(21), agent: .claude, providerID: "claude-custom")
        notifications.process(snapshot: balanceSnapshot(19), agent: .claude, providerID: "claude-custom")
        notifications.process(snapshot: balanceSnapshot(4), agent: .claude, providerID: "claude-custom")
        XCTAssertEqual(notificationClient.deliveries.count, 2)
        XCTAssertEqual(notifications.settings.rule(for: balanceKey)?.stage, .second)

        notifications.setAgentEnabled(false, agent: .claude)
        let pending = notifications.monitoredNotificationTargets().first { $0.client == .claude }
        XCTAssertEqual(pending?.providerIDs, ["claude-custom"])
        XCTAssertFalse(pending?.providerIDs?.contains("claude-extra") ?? true)

        let amounts = AmountQueue(["100.00", "15.00"])
        DelayedBalanceURLProtocol.setHandler { _ in
            DelayedBalanceURLProtocol.success(amount: amounts.next())
        }
        let processed = DispatchSemaphore(value: 0)
        let snapshotLock = NSLock()
        var snapshotProviderIDs: [String] = []
        let actions = ProviderRefreshActions(
            currentProvider: { [repository] client in
                repository?.loadCurrent(appType: client.appType)
            },
            isActiveClient: { client in
                client == .codex
            },
            render: { _ in },
            storeClientSnapshot: { _, _, _ in },
            quickSwitchSummaryChanged: { _ in },
            notificationSnapshot: { _, providerID, snapshot in
                notifications.process(
                    snapshot: snapshot,
                    agent: .claude,
                    providerID: providerID
                )
                snapshotLock.lock()
                snapshotProviderIDs.append(providerID)
                snapshotLock.unlock()
                processed.signal()
            }
        )
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-agent-pending-rearm"),
            actions: actions
        )

        let target = try XCTUnwrap(notifications.monitoredNotificationTargets().first { $0.client == .claude })
        coordinator.refreshQuickSwitchSummaries(
            force: true,
            for: .claude,
            providerIDs: target.providerIDs
        )
        waitForEvent(processed)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        snapshotLock.lock()
        XCTAssertEqual(snapshotProviderIDs, ["claude-custom"])
        snapshotLock.unlock()
        XCTAssertEqual(notificationClient.deliveries.count, 2, "Agent OFF must not deliver during reset")
        XCTAssertEqual(notifications.settings.rule(for: balanceKey)?.stage, .normal)
        XCTAssertEqual(
            notifications.monitoredNotificationTargets().first { $0.client == .claude },
            nil
        )

        notifications.setAgentEnabled(true, agent: .claude)
        let enabled = try XCTUnwrap(notifications.monitoredNotificationTargets().first { $0.client == .claude })
        XCTAssertEqual(enabled.providerIDs, ["claude-custom"])
        coordinator.refreshQuickSwitchSummaries(
            force: true,
            for: .claude,
            providerIDs: enabled.providerIDs
        )
        waitForEvent(processed)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        XCTAssertEqual(notificationClient.deliveries.count, 3)
        XCTAssertEqual(notifications.settings.rule(for: balanceKey)?.stage, .first)
    }

    func testOfficialQuickSwitchSummaryReformatsCachedWindowsForPreferenceWithoutRefetching() throws {
        try setCurrentProvider("codex-replacement")
        DelayedBalanceURLProtocol.setHandler { _ in
            DelayedBalanceURLProtocol.success(amount: "0.00")
        }
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour,
            remaining: 80,
            label: "5-hour quota",
            daysText: "5 hours",
            reset: "5h",
            durationSeconds: 5 * 3_600
        )
        let sevenDay = OfficialQuotaWindow(
            kind: .sevenDay,
            remaining: 45,
            label: "7-day quota",
            daysText: "7 days",
            reset: "7d",
            durationSeconds: 7 * 86_400
        )
        let summaryUpdated = DispatchSemaphore(value: 0)
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: FixedOfficialQuotaParser(windows: [fiveHour, sevenDay])
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-official-quick-switch-presentation"),
            actions: makeActions { providerID in
                if providerID == "codex-replacement" {
                    summaryUpdated.signal()
                }
            }
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))

        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        waitForEvent(summaryUpdated)
        waitForCoordinator(coordinator)

        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        XCTAssertEqual(
            coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour)["codex-replacement"],
            "80% / 5 hours"
        )
        XCTAssertEqual(
            coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .sevenDay)["codex-replacement"],
            "45% / 7 days"
        )
        // Reformatting the same cached payload for the other preference is
        // presentation-only and must not start another quota request.
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
    }

    func testQuickSwitchOfficialCallbackUsesStructuredWindowsAndPreservesBalanceSummary() throws {
        DelayedBalanceURLProtocol.setHandler { _ in
            DelayedBalanceURLProtocol.success(amount: "28.00", unit: "USD")
        }
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour,
            remaining: 80,
            label: "5-hour quota",
            daysText: "5 hours",
            reset: "5h",
            durationSeconds: 5 * 3_600
        )
        let sevenDay = OfficialQuotaWindow(
            kind: .sevenDay,
            remaining: 45,
            label: "7-day quota",
            daysText: "7 days",
            reset: "7d",
            durationSeconds: 7 * 86_400
        )
        let officialUpdated = DispatchSemaphore(value: 0)
        let balanceUpdated = DispatchSemaphore(value: 0)
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: FixedOfficialQuotaParser(windows: [fiveHour, sevenDay])
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-quick-switch-official-payload"),
            actions: makeActions { providerID in
                switch providerID {
                case "codex-replacement": officialUpdated.signal()
                case "codex-custom": balanceUpdated.signal()
                default: break
                }
            }
        )

        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex)
        waitForEvent(officialUpdated)
        waitForEvent(balanceUpdated)
        waitForCoordinator(coordinator)

        let fiveHourSummaries = coordinator.quickSwitchSummariesSnapshot(
            preferredQuotaWindow: .fiveHour
        )
        let sevenDaySummaries = coordinator.quickSwitchSummariesSnapshot(
            preferredQuotaWindow: .sevenDay
        )
        XCTAssertEqual(fiveHourSummaries["codex-replacement"], "80% / 5 hours")
        XCTAssertEqual(sevenDaySummaries["codex-replacement"], "45% / 7 days")
        XCTAssertEqual(sevenDaySummaries["codex-custom"], fiveHourSummaries["codex-custom"])
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
    }

    func testQuickSwitchOfficialLateResponseIsDroppedAfterSameTokenConfigurationChange() throws {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.path.contains("wham/usage") == true {
                started.signal()
                return .init(data: Data(), statusCode: 200, delayUntil: release)
            }
            return DelayedBalanceURLProtocol.success(amount: "28.00")
        }
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour, remaining: 80, label: "5-hour quota", daysText: "5 hours",
            reset: "5h", durationSeconds: 5 * 3_600
        )
        let sevenDay = OfficialQuotaWindow(
            kind: .sevenDay, remaining: 45, label: "7-day quota", daysText: "7 days",
            reset: "7d", durationSeconds: 7 * 86_400
        )
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: FixedOfficialQuotaParser(windows: [fiveHour, sevenDay])
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            actions: makeActions()
        )
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex)
        XCTAssertEqual(started.wait(timeout: .now() + 2), .success)
        waitForCoordinator(coordinator)
        // This test owns response ordering, not concurrent SQLite writers.
        // Mutate on the owner queue while the old transport is still gated.
        let changedConfiguration = expectation(description: "official revision changed while request pending")
        var mutationError: Error?
        coordinator.performAsync {
            do {
                try self.withDatabase { db in
                    try self.execute(db, sql: "UPDATE providers SET name='Renamed Official' WHERE id='codex-replacement'")
                }
            } catch { mutationError = error }
            changedConfiguration.fulfill()
        }
        wait(for: [changedConfiguration], timeout: 2)
        if let mutationError { throw mutationError }
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, configurationChanged: true)
        release.signal()
        waitForCoordinator(coordinator)
        XCTAssertNil(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour, client: .codex)["codex-replacement"])
    }

    func testOfficialQuickSwitchSummaryUsesFallbacksWithoutKeepingStaleWindows() throws {
        try setCurrentProvider("codex-replacement")
        DelayedBalanceURLProtocol.setHandler { _ in
            DelayedBalanceURLProtocol.success(amount: "0.00")
        }
        let fiveHour = OfficialQuotaWindow(
            kind: .fiveHour,
            remaining: 80,
            label: "5-hour quota",
            daysText: "5 hours",
            reset: "5h",
            durationSeconds: 5 * 3_600
        )
        let sevenDay = OfficialQuotaWindow(
            kind: .sevenDay,
            remaining: 45,
            label: "7-day quota",
            daysText: "7 days",
            reset: "7d",
            durationSeconds: 7 * 86_400
        )
        let windows = MutableOfficialQuotaWindows([fiveHour, sevenDay])
        let summaryUpdated = DispatchSemaphore(value: 0)
        let coordinator = makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(
                session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture-token"),
                parser: MutableOfficialQuotaParser(windows: windows)
            ),
            balanceAPIClient: BalanceAPIClient(session: session),
            queue: DispatchQueue(label: "test.provider-refresh-official-quick-switch-fallback"),
            actions: makeActions { providerID in
                if providerID == "codex-replacement" {
                    summaryUpdated.signal()
                }
            }
        )
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))

        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: true,
            switched: false
        )
        waitForEvent(summaryUpdated)
        waitForCoordinator(coordinator)

        windows.set([sevenDay])
        coordinator.resetCadence()
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForEvent(summaryUpdated)
        waitForCoordinator(coordinator)
        XCTAssertEqual(
            coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour)["codex-replacement"],
            "45% / 7 days"
        )

        windows.set([fiveHour])
        coordinator.resetCadence()
        coordinator.refreshStandardProvider(
            current: current,
            client: .codex,
            forceBalance: false,
            switched: false
        )
        waitForEvent(summaryUpdated)
        waitForCoordinator(coordinator)
        XCTAssertEqual(
            coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour)["codex-replacement"],
            "80% / 5 hours"
        )
        XCTAssertEqual(
            coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .sevenDay)["codex-replacement"],
            "80% / 5 hours"
        )
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)
    }


    func testOfficialObservationDetectsResetRestoresAfterRestartAndClearsAtEpisodeBoundaries() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        var coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .watching)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .observed)
        coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .observed)

        fixture.update { $0.forecast = ObservationFixture.forecast(episode: "second") }
        clock.advance(by: ProviderRefreshCoordinator.codexResetForecastTTL + 1)
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .notEligible)
        fixture.update { $0.windows = ObservationFixture.windows(70, 80, cycle: 2) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .watching)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 3) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .observed)
        fixture.update { $0.forecast = ObservationFixture.forecast(episode: nil, signal: false) }
        clock.advance(by: ProviderRefreshCoordinator.codexResetForecastTTL + 1)
        let ended = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        XCTAssertNil(ended.resetForecast.officialSignal)
        XCTAssertNil(store.load(providerID: "codex-replacement", accountKey: "a@example.com"))
    }

    func testOfficialObservationDoesNotConfirmUnusedFullQuotasOrSingleWindowRecovery() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 1) }
        let coordinator = try observationCoordinator(fixture, store: observationStore())
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .notEligible)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .notEligible)
        fixture.update { $0.windows = ObservationFixture.windows(80, 90, cycle: 2) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .watching)
        fixture.update { $0.windows = ObservationFixture.windows(100, 90, cycle: 3) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .watching)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 3) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .watching)
    }

    func testOfficialObservationIgnoresPartialAndFailedQuotaResponses() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let coordinator = try observationCoordinator(fixture, store: store)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        let previous = try XCTUnwrap(store.load(providerID: "codex-replacement", accountKey: "a@example.com")).observation.previousSample
        fixture.update { $0.windows = Array(ObservationFixture.windows(100, 100, cycle: 2).prefix(1)) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .watching)
        XCTAssertEqual(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation.previousSample, previous)
        fixture.update { $0.quotaStatus = 503 }
        XCTAssertNotNil(try observationRefresh(coordinator, fixture: fixture).staleReason, "the failure keeps the earlier data (Issue #674)")
        XCTAssertEqual(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation.previousSample, previous)
        fixture.update { $0.quotaStatus = 200; $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .observed)
    }

    func testOfficialObservationDropsLateAccountAResponseAndStartsAccountBIndependently() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let coordinator = try observationCoordinator(fixture, store: store)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        let previous = store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        fixture.update {
            $0.windows = ObservationFixture.windows(100, 100, cycle: 2)
            $0.quotaGate = (started, release)
        }
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        waitForEvent(started)
        XCTAssertEqual(fixture.lastAuthorization, "Bearer token-a@example.com")
        fixture.update {
            $0.email = "b@example.com"
            $0.windows = ObservationFixture.windows(100, 100, cycle: 3)
            $0.quotaGate = nil
        }
        let rendered = expectation(description: "only account B response renders")
        var snapshots: [Snapshot] = []
        fixture.onRender = { snapshots.append($0); rendered.fulfill() }
        // Register B while A is still in flight: they must use distinct transports.
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: true, switched: false)
        waitForCoordinator(coordinator)
        release.signal()
        wait(for: [rendered], timeout: 3)
        waitForCoordinator(coordinator)
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots.first?.officialQuotaWindows, ObservationFixture.windows(100, 100, cycle: 3))
        XCTAssertEqual(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation, previous)
        let b = try XCTUnwrap(store.load(providerID: "codex-replacement", accountKey: "b@example.com"))
        XCTAssertEqual(b.observation.state, .notEligible)
        XCTAssertEqual(b.observation.previousSample, CodexResetQuotaSample.make(from: ObservationFixture.windows(100, 100, cycle: 3)))

    }

    func testAnonymousOfficialSignalNeverRestoresObservedStateAcrossRestart() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.forecast = ObservationFixture.forecast(episode: nil) }
        let store = try observationStore()
        var coordinator = try observationCoordinator(fixture, store: store)
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .watching)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .observed)
        XCTAssertNil(store.load(providerID: "codex-replacement", accountKey: "a@example.com"))
        // Also reject the anonymous entry written by previous versions.
        var legacy = CodexResetObservation()
        legacy.observe(try XCTUnwrap(CodexResetQuotaSample.make(from: ObservationFixture.windows(70, 80, cycle: 1))), now: Date())
        legacy.observe(try XCTUnwrap(CodexResetQuotaSample.make(from: ObservationFixture.windows(100, 100, cycle: 2))), now: Date())
        store.save(providerID: "codex-replacement", accountKey: "a@example.com", episodeKey: "active", observation: legacy)
        coordinator = try observationCoordinator(fixture, store: store)
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .notEligible)
        XCTAssertNil(store.load(providerID: "codex-replacement", accountKey: "a@example.com"))
    }

    func testOfficialObservationSurvivesCreditFailureAndPresentsWithoutCards() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let coordinator = try observationCoordinator(fixture, store: store)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        fixture.update {
            $0.windows = ObservationFixture.windows(100, 100, cycle: 2)
            $0.needsCreditList = true
            $0.creditGate = (started, release)
        }
        let rendered = expectation(description: "credit failure still renders observation")
        var snapshot: Snapshot?
        fixture.onRender = { snapshot = $0; rendered.fulfill() }
        coordinator.refreshStandardProvider(current: try XCTUnwrap(repository.loadCurrent(appType: "codex")), client: .codex, forceBalance: true, switched: false)
        waitForEvent(started)
        waitForCoordinator(coordinator)
        XCTAssertEqual(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation.state, .observed)
        release.signal()
        wait(for: [rendered], timeout: 2)
        let result = try XCTUnwrap(snapshot)
        XCTAssertNil(result.bankedReset)
        XCTAssertTrue(result.resetForecast.isOfficialResetConfirmed)
        XCTAssertTrue(result.officialQuotaMenuPresentation(lunaReserveDisplayMode: .disabled, hideExhaustedQuota: false).resetForecast.isOfficialResetConfirmed)
        XCTAssertEqual(result.officialQuotaWindows, ObservationFixture.windows(100, 100, cycle: 2))
        XCTAssertEqual(fixture.forecastRequestCount, 1)
    }

    func testUnavailableAndFailedForecastRetriesWhileSuccessfulForecastCacheHolds() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.forecast = Data("{}".utf8) }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: observationStore(), clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        XCTAssertEqual(fixture.forecastRequestCount, 1)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: ProviderRefreshCoordinator.codexResetForecastRetryInterval - 1)
        _ = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(fixture.forecastRequestCount, 1)
        clock.advance(by: 1)
        fixture.update { $0.forecastStatus = 503 }
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        XCTAssertEqual(fixture.forecastRequestCount, 2)
        _ = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(fixture.forecastRequestCount, 2)
        clock.advance(by: ProviderRefreshCoordinator.codexResetForecastRetryInterval)
        fixture.update { $0.forecastStatus = 200; $0.forecast = ObservationFixture.forecast(episode: "recovered") }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .watching)
        XCTAssertEqual(fixture.forecastRequestCount, 3)
        clock.advance(by: ProviderRefreshCoordinator.codexResetForecastTTL - 1)
        _ = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(fixture.forecastRequestCount, 3, "successful forecast keeps its 60-second cache")
    }

    func testForecastRecoveryBeforeResetRetainsConsumptionEvidence() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.forecastStatus = 503 }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: observationStore(), clock: clock)
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast, .unavailable)

        // T+1 minute: signal becomes available while both quotas still show usage.
        clock.advance(by: 60)
        fixture.update { $0.forecastStatus = 200 }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .watching)
        XCTAssertEqual(fixture.forecastRequestCount, 2)

        // T+90 seconds: the same episode resets. The successful cache is sufficient.
        clock.advance(by: 30)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialResetObservation, .observed)
        XCTAssertEqual(fixture.forecastRequestCount, 2)
    }

    func testStandardAndQuickSwitchShareLocalCredentialQuotaTransport() throws {
        let fixture = ObservationFixture()
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        fixture.update { $0.hasBankedReset = false; $0.quotaGate = (started, release) }
        let coordinator = try observationCoordinator(fixture, store: observationStore())
        let rendered = expectation(description: "standard consumer receives shared result")
        let summary = expectation(description: "quick switch consumer receives shared result")
        fixture.onRender = { _ in rendered.fulfill() }
        fixture.onSummary = { summary.fulfill() }
        coordinator.refreshStandardProvider(current: try XCTUnwrap(repository.loadCurrent(appType: "codex")), client: .codex, forceBalance: true, switched: false)
        waitForEvent(started)
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: ["codex-replacement"])
        waitForCoordinator(coordinator)
        release.signal()
        wait(for: [rendered, summary], timeout: 3)
        XCTAssertEqual(fixture.quotaRequestCount, 1)
        XCTAssertEqual(fixture.forecastRequestCount, 0)
        XCTAssertEqual(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour)["codex-replacement"], "70% / 5h")
    }

    func testStandardAndQuickSwitchKeepDifferentAccountsInSeparateTransports() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        fixture.update { $0.hasBankedReset = false; $0.quotaGate = (started, release) }
        let coordinator = try observationCoordinator(fixture, store: store)
        let summary = expectation(description: "only B result updates summary")
        fixture.onSummary = { summary.fulfill() }
        coordinator.refreshStandardProvider(current: try XCTUnwrap(repository.loadCurrent(appType: "codex")), client: .codex, forceBalance: true, switched: false)
        waitForEvent(started)
        fixture.update {
            $0.email = "b@example.com"
            $0.windows = ObservationFixture.windows(100, 100, cycle: 2)
            $0.quotaGate = nil
        }
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: ["codex-replacement"])
        waitForCoordinator(coordinator)
        release.signal()
        wait(for: [summary], timeout: 3)
        waitForCoordinator(coordinator)
        XCTAssertEqual(fixture.quotaRequestCount, 2)
        XCTAssertEqual(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour)["codex-replacement"], "100% / 5h")
        XCTAssertNil(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com"))
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "b@example.com")?.previousSample, CodexResetQuotaSample.make(from: ObservationFixture.windows(100, 100, cycle: 2)))
    }

    func testQuickSwitchStoredTokenChangeDiscardsOldAccountResponse() throws {
        func setToken(_ token: String) throws {
            try withDatabase { database in
                try execute(database, sql: "UPDATE providers SET settings_config = '{\"auth\":{\"tokens\":{\"access_token\":\"\(token)\"}}}' WHERE id = 'codex-replacement'")
            }
        }
        let fixture = ObservationFixture()
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        fixture.update { $0.quotaGate = (started, release); $0.hasBankedReset = false }
        let coordinator = try observationCoordinator(fixture, store: observationStore())
        try setToken("stored-A")
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: ["codex-replacement"])
        waitForEvent(started)
        try setToken("stored-B")
        fixture.update { $0.quotaGate = nil; $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        let summary = expectation(description: "B summary")
        fixture.onSummary = { summary.fulfill() }
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: ["codex-replacement"])
        wait(for: [summary], timeout: 3)
        XCTAssertEqual(fixture.quotaRequestCount, 2)
        XCTAssertEqual(fixture.lastAuthorization, "Bearer stored-B")
        let stale = expectation(description: "A must not publish")
        stale.isInverted = true
        fixture.onSummary = { stale.fulfill() }
        release.signal()
        wait(for: [stale], timeout: 0.3)
        waitForCoordinator(coordinator)
        XCTAssertEqual(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour)["codex-replacement"], "100% / 5h")
    }

    func testColdStartCreditFailuresPersistQuotaEvidenceUntilSignalCanBeFetched() throws {
        let fixture = ObservationFixture()
        fixture.update {
            $0.hasBankedReset = false; $0.needsCreditList = true
            $0.forecast = ObservationFixture.forecast(episode: "first", publishedAt: Date(timeIntervalSince1970: 1_799_999_999))
        }
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        var coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast, .unavailable)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")?.state, .watching)
        XCTAssertEqual(fixture.forecastRequestCount, 0)
        clock.advance(by: 60)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture).resetForecast, .unavailable)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")?.state, .observed)
        XCTAssertEqual(fixture.forecastRequestCount, 0)
        // Forecast can recover much later; evidence remains within the current quota cycle.
        clock.advance(by: 3_600)
        fixture.update { $0.hasBankedReset = true; $0.needsCreditList = false }
        coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        let recovered = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        XCTAssertTrue(recovered.resetForecast.isOfficialResetConfirmed)
        XCTAssertEqual(fixture.forecastRequestCount, 1)
    }

    func testColdStartNoCardsQuotaJournalDoesNotAdvanceOnPartialOrFailedSnapshots() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.hasBankedReset = false }
        let store = try observationStore()
        let coordinator = try observationCoordinator(fixture, store: store)
        _ = try observationRefresh(coordinator, fixture: fixture)
        let trusted = store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")
        fixture.update { $0.windows = Array(ObservationFixture.windows(100, 100, cycle: 2).prefix(1)) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com"), trusted)
        fixture.update { $0.quotaStatus = 503 }
        _ = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com"), trusted)
        fixture.update { $0.quotaStatus = 200; $0.email = "b@example.com"; $0.windows = ObservationFixture.windows(100, 100, cycle: 2); $0.hasBankedReset = true }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .notEligible)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com"), trusted)
    }

    func testUnassignedResetEvidenceDoesNotConfirmSignalPublishedAfterReset() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.hasBankedReset = false }
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 60)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 60)
        var object = try JSONSerialization.jsonObject(with: ObservationFixture.forecast(episode: "later")) as! [String: Any]
        var signal = object["official_signal"] as! [String: Any]
        signal["at"] = ISO8601DateFormatter().string(from: clock.now)
        object["official_signal"] = signal
        let data = try JSONSerialization.data(withJSONObject: object)
        fixture.update { $0.hasBankedReset = true; $0.forecast = data }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .notEligible)
    }

    func testAnonymousSignalDoesNotRestoreUnassignedResetEvidence() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.hasBankedReset = false; $0.forecast = ObservationFixture.forecast(episode: nil) }
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        var coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 60)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        fixture.update { $0.hasBankedReset = true }
        coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .notEligible)
    }

    func testExpiredUnassignedQuotaCycleCannotConfirmANewSignal() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.hasBankedReset = false }
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        var coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 604_801)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2); $0.hasBankedReset = true }
        coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .notEligible)
    }

    func testCachedOrdinaryForecastDoesNotEraseEvidenceBeforeFirstSignal() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.forecast = ObservationFixture.forecast(episode: nil, signal: false) }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: observationStore(), clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        let published = clock.now.addingTimeInterval(30)
        clock.advance(by: 40)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 10)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        XCTAssertNil(try observationRefresh(coordinator, fixture: fixture).resetForecast.officialSignal)
        clock.advance(by: 421)
        fixture.update { $0.forecast = ObservationFixture.forecast(episode: "first", publishedAt: published) }
        XCTAssertTrue(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.isOfficialResetConfirmed)
        XCTAssertEqual(fixture.forecastRequestCount, 2)
    }

    func testNewSignalCanAdoptProvisionalCachedEventOnlyWithinPublicationWindow() throws {
        for (publicationOffset, validateA) in [(15.0, false), (45.0, false), (15.0, true)] {
            let fixture = ObservationFixture()
            let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
            let store = try observationStore()
            let coordinator = try observationCoordinator(fixture, store: store, clock: clock)
            _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
            let published = clock.now.addingTimeInterval(publicationOffset)
            clock.advance(by: 30)
            _ = try observationRefresh(coordinator, fixture: fixture)
            clock.advance(by: 15)
            fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
            _ = try observationRefresh(coordinator, fixture: fixture)
            XCTAssertNil(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation.confirmedDetectedAt)
            clock.advance(by: 421)
            if validateA {
                _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
                let observation = try XCTUnwrap(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation)
                XCTAssertEqual(observation.confirmedDetectedAt, observation.detectedAt)
                XCTAssertNotNil(observation.confirmedDetectedAt)
                clock.advance(by: 601)
            }
            fixture.update { $0.forecast = ObservationFixture.forecast(episode: "second", publishedAt: published) }
            let result = try observationRefresh(coordinator, fixture: fixture, renders: 2)
            XCTAssertEqual(result.resetForecast.isOfficialResetConfirmed, publicationOffset < 30 && !validateA)
            XCTAssertEqual(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.episodeKey, "tweet_id:second")
        }
    }

    func testStableUndatedSignalDoesNotAdoptHistoricalResetEvidence() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.hasBankedReset = false }
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        var coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 60)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")?.state, .observed)
        fixture.update { $0.hasBankedReset = true; $0.forecast = ObservationFixture.forecast(episode: "undated-new") }
        coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        XCTAssertFalse(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.isOfficialResetConfirmed)
        fixture.update { $0.windows = ObservationFixture.windows(70, 80, cycle: 2) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 60)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 3) }
        XCTAssertTrue(try observationRefresh(coordinator, fixture: fixture).resetForecast.isOfficialResetConfirmed)
    }

    func testDatedSignalCannotAdoptTransitionWhoseBaselinePredatesPublication() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.hasBankedReset = false }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: observationStore(), clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 60)
        let publication = clock.now
        clock.advance(by: 60)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        fixture.update { $0.hasBankedReset = true; $0.forecast = ObservationFixture.forecast(episode: "new", publishedAt: publication) }
        XCTAssertFalse(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.isOfficialResetConfirmed)
    }

    func testNewSignalDoesNotInheritConsumptionOnlySeenBeforePublication() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.hasBankedReset = false }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: observationStore(), clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 60)
        let publication = clock.now
        clock.advance(by: 60)
        fixture.update {
            $0.windows = ObservationFixture.windows(100, 100, cycle: 1)
            $0.hasBankedReset = true
            $0.forecast = ObservationFixture.forecast(episode: "new", publishedAt: publication)
        }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialResetObservation, .notEligible)
        clock.advance(by: 60)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        XCTAssertFalse(try observationRefresh(coordinator, fixture: fixture).resetForecast.isOfficialResetConfirmed)
    }

    func testQuotaJournalPreservesRolloverAtExpiredResetTimeUntilForecastRecovers() throws {
        let fixture = ObservationFixture()
        fixture.update {
            $0.hasBankedReset = false
            $0.forecast = ObservationFixture.forecast(episode: "rollover", publishedAt: Date(timeIntervalSince1970: 1_799_999_999))
        }
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        var coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 604_860)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")?.state, .observed)
        clock.advance(by: 60)
        fixture.update { $0.hasBankedReset = true }
        XCTAssertTrue(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.isOfficialResetConfirmed)
    }

    func testLateCreditReplyWithIdenticalQuotaCannotReplaceNewerCards() throws {
        let fixture = ObservationFixture()
        let coordinator = try observationCoordinator(fixture, store: observationStore())
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        fixture.update { $0.needsCreditList = true; $0.creditGate = (started, release) }
        coordinator.refreshStandardProvider(current: try XCTUnwrap(repository.loadCurrent(appType: "codex")), client: .codex, forceBalance: true, switched: false)
        waitForEvent(started)
        fixture.update { $0.needsCreditList = false; $0.creditGate = nil }
        XCTAssertNotNil(try observationRefresh(coordinator, fixture: fixture).bankedReset)
        let stale = expectation(description: "same quota older credit response must not render")
        stale.isInverted = true
        fixture.onRender = { _ in stale.fulfill() }
        release.signal()
        wait(for: [stale], timeout: 0.3)
        waitForCoordinator(coordinator)
    }

    func testUsageAfterProvisionalResetDoesNotEraseEventBeforeFreshB() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        clock.advance(by: 20)
        let publicationB = clock.now
        clock.advance(by: 10)
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 10)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        let event = try XCTUnwrap(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")?.detectedAt)
        clock.advance(by: 10)
        fixture.update { $0.windows = ObservationFixture.windows(80, 90, cycle: 2) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")?.detectedAt, event)
        clock.advance(by: 421)
        fixture.update { $0.forecast = ObservationFixture.forecast(episode: "B", publishedAt: publicationB) }
        XCTAssertTrue(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.isOfficialResetConfirmed)
    }

    func testNewQuotaEventDuringCachedAIsNotPinnedToAsEarlierDetectedAt() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        clock.advance(by: 10)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
        XCTAssertTrue(try observationRefresh(coordinator, fixture: fixture).resetForecast.isOfficialResetConfirmed)
        let oldDetected = store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation.detectedAt
        clock.advance(by: 10)
        let publicationB = clock.now
        clock.advance(by: 10)
        fixture.update { $0.windows = ObservationFixture.windows(70, 80, cycle: 2) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        clock.advance(by: 10)
        fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 3) }
        _ = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertNotEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")?.detectedAt, oldDetected)
        clock.advance(by: 421)
        fixture.update { $0.forecastStatus = 503 }
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        clock.advance(by: 60)
        fixture.update { $0.forecastStatus = 200; $0.forecast = ObservationFixture.forecast(episode: "B", publishedAt: publicationB) }
        XCTAssertTrue(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.isOfficialResetConfirmed)
        XCTAssertEqual(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.episodeKey, "tweet_id:B")
    }

    func testLateCreditReplyCannotOverwriteNewerQuotaFailureOrAdvanceObservation() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        clock.advance(by: 601)
        fixture.update {
            $0.needsCreditList = true; $0.creditGate = (started, release)
            $0.windows = ObservationFixture.windows(100, 100, cycle: 2)
        }
        coordinator.refreshStandardProvider(current: try XCTUnwrap(repository.loadCurrent(appType: "codex")), client: .codex, forceBalance: true, switched: false)
        waitForEvent(started)
        fixture.update { $0.quotaStatus = 503; $0.needsCreditList = false; $0.creditGate = nil }
        XCTAssertNotNil(try observationRefresh(coordinator, fixture: fixture).staleReason, "the failure keeps the earlier data (Issue #674)")
        let trusted = store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation
        let journal = store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")
        let forecastRequests = fixture.forecastRequestCount
        let stale = expectation(description: "old credits cannot overwrite latest error")
        stale.isInverted = true
        fixture.onRender = { _ in stale.fulfill() }
        release.signal()
        wait(for: [stale], timeout: 0.3)
        waitForCoordinator(coordinator)
        XCTAssertEqual(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation, trusted)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com"), journal)
        XCTAssertEqual(fixture.forecastRequestCount, forecastRequests)
        fixture.update { $0.quotaStatus = 200 }
        XCTAssertEqual(try observationRefresh(coordinator, fixture: fixture, renders: 2).kind, .official)
    }

    func testLateCreditReplyCannotRewindNewerQuotaEvidenceOrRender() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        fixture.update { $0.needsCreditList = true; $0.creditGate = (started, release) }
        coordinator.refreshStandardProvider(current: try XCTUnwrap(repository.loadCurrent(appType: "codex")), client: .codex, forceBalance: true, switched: false)
        waitForEvent(started)
        fixture.update {
            $0.needsCreditList = false
            $0.creditGate = nil
            $0.windows = ObservationFixture.windows(100, 100, cycle: 2)
        }
        XCTAssertTrue(try observationRefresh(coordinator, fixture: fixture).resetForecast.isOfficialResetConfirmed)
        let trusted = store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation
        let journal = store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")
        let stale = expectation(description: "late older quota must not render")
        stale.isInverted = true
        fixture.onRender = { _ in stale.fulfill() }
        release.signal()
        wait(for: [stale], timeout: 0.3)
        waitForCoordinator(coordinator)
        XCTAssertEqual(store.load(providerID: "codex-replacement", accountKey: "a@example.com")?.observation, trusted)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com"), journal)
    }

    private func predictionWindows(now: Date, five: Double = 40, seven: Double = 40,
                                   weeklyReset: Date? = nil) -> [OfficialQuotaWindow] {
        [.init(kind: .fiveHour, remaining: five, label: "5h", daysText: "5h", reset: nil,
            durationSeconds: 18_000, resetAt: now.addingTimeInterval(9000)),
         .init(kind: .sevenDay, remaining: seven, label: "7d", daysText: "7d", reset: nil,
            durationSeconds: 604_800, resetAt: weeklyReset ?? now.addingTimeInterval(300_000))]
    }

    func testPredictionContextsUseQuotaJournalWithoutForecastAndDeduplicateResetOnRestart() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = TestClock(date: base)
        fixture.update { $0.windows = predictionWindows(now: base); $0.hasBankedReset = false; $0.forecastStatus = 503 }
        var coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        let first = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(first.quotaPredictionAccountKey, "a@example.com")
        XCTAssertEqual(first.quotaPredictionContexts.compactMap(\.inferredCycleStart).count, 2)
        XCTAssertEqual(fixture.forecastRequestCount, 0)
        clock.advance(by: 1)
        let reset = base.addingTimeInterval(604_800)
        fixture.update { $0.windows = predictionWindows(now: base, five: 100, seven: 100, weeklyReset: reset) }
        let refreshed = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertNil(refreshed.quotaPredictionContexts.first { $0.cycle.kind == .fiveHour }?.inferredCycleStart)
        XCTAssertEqual(refreshed.quotaPredictionContexts.first { $0.cycle.kind == .sevenDay }?.inferredCycleStart, base)
        XCTAssertEqual(store.loadQuotaEvidence(providerID: "codex-replacement", accountKey: "a@example.com")?.state, .observed)
        XCTAssertFalse(refreshed.resetForecast.isOfficialResetConfirmed, "No announcement request is required for prediction invalidation")
        // Recreate coordinator as at restart; the same journal event must not re-invalidate a new cycle.
        clock.advance(by: 18_144)
        fixture.update { $0.windows = predictionWindows(now: base, five: 100, seven: 90, weeklyReset: reset) }
        coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        let resumed = try observationRefresh(coordinator, fixture: fixture)
        let weekly = try XCTUnwrap(resumed.quotaPredictionContexts.first { $0.cycle.kind == .sevenDay })
        XCTAssertEqual(weekly.inferredCycleStart, base)
        XCTAssertNotNil(OfficialQuotaUsagePrediction.make(for: resumed.officialQuotaWindows[1], cycleStart: weekly.inferredCycleStart, now: clock.now))
        XCTAssertEqual(fixture.forecastRequestCount, 0)
    }

    func testPredictionRefillPersistsThroughFailuresPartialWindowsAndAccountSwitch() throws {
        let fixture = ObservationFixture()
        let store = try observationStore()
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = TestClock(date: base)
        fixture.update { $0.windows = predictionWindows(now: base); $0.hasBankedReset = false }
        var coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture)
        fixture.update { $0.windows = predictionWindows(now: base, five: 60, seven: 30) }
        let refill = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertNil(refill.quotaPredictionContexts.first { $0.cycle.kind == .fiveHour }?.inferredCycleStart)
        XCTAssertNotNil(refill.quotaPredictionContexts.first { $0.cycle.kind == .sevenDay }?.inferredCycleStart)
        fixture.update { $0.quotaStatus = 503 }
        XCTAssertNotNil(try observationRefresh(coordinator, fixture: fixture).staleReason, "the failure keeps the earlier data (Issue #674)")
        fixture.update { $0.quotaStatus = 200; $0.windows = [predictionWindows(now: base, five: 55)[0]] }
        coordinator = try observationCoordinator(fixture, store: store, clock: clock)
        XCTAssertNil(try observationRefresh(coordinator, fixture: fixture).quotaPredictionContexts.first?.inferredCycleStart)
        fixture.update { $0.email = "b@example.com" }
        let other = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(other.quotaPredictionAccountKey, "b@example.com")
        XCTAssertNotNil(other.quotaPredictionContexts.first?.inferredCycleStart)
        fixture.update { $0.email = "a@example.com" }
        XCTAssertNil(try observationRefresh(coordinator, fixture: fixture).quotaPredictionContexts.first?.inferredCycleStart)
        fixture.update { $0.windows = [predictionWindows(now: base, seven: 25)[1]] }
        XCTAssertNotNil(try observationRefresh(coordinator, fixture: fixture).quotaPredictionContexts.first?.inferredCycleStart,
            "Missing five-hour window cannot invalidate healthy weekly basis")
    }

    private func observationStore() throws -> CodexResetObservationStore {
        let name = "BalanceBarTests.coordinator-observation.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        addTeardownBlock { defaults.removePersistentDomain(forName: name) }
        return CodexResetObservationStore(defaults: defaults)
    }

    private func observationCoordinator(
        _ fixture: ObservationFixture,
        store: CodexResetObservationStore,
        aiDeadlineStore: CodexResetAIDeadlineStore? = nil,
        clock: TestClock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
    ) throws -> ProviderRefreshCoordinator {
        try setCurrentProvider("codex-replacement")
        DelayedBalanceURLProtocol.setHandler { fixture.reply($0) }
        return makeCoordinator(
            repository: repository,
            officialQuotaClient: OfficialQuotaClient(session: session, credentialReader: fixture, parser: fixture, now: { clock.now }),
            codexResetObservationStore: store,
            codexResetAIDeadlineStore: aiDeadlineStore,
            queue: DispatchQueue(label: "test.observation.\(UUID().uuidString)"),
            actions: ProviderRefreshActions(
                currentProvider: { [repository] in repository?.loadCurrent(appType: $0.appType) },
                isActiveClient: { _ in true },
                render: { fixture.onRender?($0) },
                storeClientSnapshot: { _, _, _ in },
                quickSwitchSummaryChanged: { _ in fixture.onSummary?() }
            ),
            now: { clock.now }
        )
    }

    private func observationRefresh(_ coordinator: ProviderRefreshCoordinator, fixture: ObservationFixture, renders: Int = 1) throws -> Snapshot {
        let rendered = expectation(description: "official refresh publications")
        rendered.expectedFulfillmentCount = renders
        var snapshots: [Snapshot] = []
        fixture.onRender = { snapshots.append($0); rendered.fulfill() }
        coordinator.refreshStandardProvider(current: try XCTUnwrap(repository.loadCurrent(appType: "codex")), client: .codex, forceBalance: true, switched: false)
        wait(for: [rendered], timeout: 3)
        waitForCoordinator(coordinator)
        return try XCTUnwrap(snapshots.last)
    }

    private func makeResetCardCache() -> CodexResetCardCacheStore {
        CodexResetCardCacheStore(fileURL: temporaryDirectoryURL.appendingPathComponent("\(UUID().uuidString).json"))
    }

    private func makeAIDeadlineStore() -> CodexResetAIDeadlineStore {
        CodexResetAIDeadlineStore(fileURL: temporaryDirectoryURL.appendingPathComponent("\(UUID().uuidString).json"))
    }

    private func makeCoordinator(
        repository: CCSwitchRepository,
        officialQuotaClient: OfficialQuotaClient,
        // nil uses the stubbed session: a default real client sent third-party balance
        // requests to the network, so stub-counted waits only ever ended by timeout.
        balanceAPIClient: BalanceAPIClient? = nil,
        balanceProgressStore: ProviderBalanceProgressStore = ProviderBalanceProgressStore(),
        codexResetObservationStore: CodexResetObservationStore = CodexResetObservationStore(),
        codexResetCardCache: CodexResetCardCacheStore? = nil,
        codexResetAIDeadlineStore: CodexResetAIDeadlineStore? = nil,
        queue: DispatchQueue = DispatchQueue(label: "test.provider-refresh.owner"),
        actions: ProviderRefreshActions,
        refreshPreferences: AppPreferences? = nil,
        claudeQuota: ClaudeQuotaPipeline? = nil,
        now: @escaping () -> Date = Date.init
    ) -> ProviderRefreshCoordinator {
        let coordinator = ProviderRefreshCoordinator(repository: repository, officialQuotaClient: officialQuotaClient,
            balanceAPIClient: balanceAPIClient ?? BalanceAPIClient(session: session),
            balanceProgressStore: balanceProgressStore,
            codexResetObservationStore: codexResetObservationStore,
            codexResetCardCache: codexResetCardCache ?? makeResetCardCache(),
            codexResetAIDeadlineStore: codexResetAIDeadlineStore ?? makeAIDeadlineStore(),
            queue: queue, actions: actions,
            refreshPreferences: refreshPreferences, claudeQuota: claudeQuota, now: now)
        coordinators.append(coordinator)
        return coordinator
    }

    private func makeActions(
        _ quickSwitchSummaryChanged: @escaping (String) -> Void = { _ in }
    ) -> ProviderRefreshActions {
        ProviderRefreshActions(
            currentProvider: { [repository] client in
                repository?.loadCurrent(appType: client.appType)
            },
            isActiveClient: { _ in true },
            render: { _ in },
            storeClientSnapshot: { _, _, _ in },
            quickSwitchSummaryChanged: quickSwitchSummaryChanged,
        )
    }

    private func waitForCoordinator(_ coordinator: ProviderRefreshCoordinator) {
        let finished = DispatchSemaphore(value: 0)
        coordinator.performAsync { finished.signal() }
        waitForEvent(finished)
    }

    private func waitForEvent(_ event: DispatchSemaphore) {
        XCTAssertEqual(event.wait(timeout: .now() + 2), .success)
    }

    private func createFixtureDatabase() throws {
        try withDatabase { database in
            try execute(
                database,
                sql: """
                CREATE TABLE providers (
                    id TEXT NOT NULL,
                    name TEXT NOT NULL,
                    settings_config TEXT NOT NULL,
                    meta TEXT NOT NULL,
                    category TEXT,
                    website_url TEXT,
                    app_type TEXT NOT NULL,
                    is_current INTEGER NOT NULL,
                    sort_index INTEGER,
                    created_at INTEGER NOT NULL,
                    PRIMARY KEY (id, app_type)
                );
                CREATE TABLE proxy_config (
                    app_type TEXT,
                    live_takeover_active INTEGER,
                    enabled INTEGER
                );
                CREATE TABLE proxy_live_backup (app_type TEXT);
                INSERT INTO proxy_config VALUES ('codex', 0, 1);
                INSERT INTO providers VALUES (
                    'codex-custom', 'Codex Custom',
                    '{"api_key":"fixture-key","base_url":"https://codex.provider.test"}',
                    '{"usage_script":{"enabled":true,"accessToken":"fixture-key","baseUrl":"https://codex.provider.test","code":"url: `{{baseUrl}}/usage`"}}',
                    'custom', 'https://codex.provider.test', 'codex', 1, 1, 1
                );
                INSERT INTO providers VALUES (
                    'codex-replacement', 'Codex Replacement', '{}', '{}',
                    'official', NULL, 'codex', 0, 2, 2
                );
                INSERT INTO providers VALUES (
                    'claude-custom', 'Claude Custom',
                    '{"api_key":"fixture-key","base_url":"https://claude.provider.test"}',
                    '{"usage_script":{"enabled":true,"accessToken":"fixture-key","baseUrl":"https://claude.provider.test","code":"url: `{{baseUrl}}/usage`"}}',
                    'custom', 'https://claude.provider.test', 'claude', 1, 1, 1
                );
                INSERT INTO providers VALUES (
                    'grok-custom', 'Grok Custom',
                    '{"api_key":"fixture-key","base_url":"https://grok.provider.test"}',
                    '{"usage_script":{"enabled":true,"accessToken":"fixture-key","baseUrl":"https://grok.provider.test","code":"url: `{{baseUrl}}/usage`"}}',
                    'custom', 'https://grok.provider.test', 'grokbuild', 1, 1, 1
                );
                """
            )
        }
    }

    private func setCurrentProvider(_ providerID: String) throws {
        try withDatabase { database in
            try execute(
                database,
                sql: "UPDATE providers SET is_current = CASE WHEN id = '\(providerID)' THEN 1 ELSE 0 END WHERE app_type = 'codex'"
            )
        }
    }

    private func withDatabase<T>(_ body: (OpaquePointer) throws -> T) throws -> T {
        var database: OpaquePointer?
        let code = sqlite3_open_v2(
            databaseURL.path,
            &database,
            SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX,
            nil
        )
        guard code == SQLITE_OK, let database else {
            if let database { sqlite3_close(database) }
            throw fixtureError("failed to open fixture database; sqlite code=\(code)")
        }
        sqlite3_busy_timeout(database, 1_000)
        defer { sqlite3_close(database) }
        return try body(database)
    }

    private func execute(_ database: OpaquePointer, sql: String) throws {
        var errorMessage: UnsafeMutablePointer<CChar>?
        let code = sqlite3_exec(database, sql, nil, nil, &errorMessage)
        defer {
            if let errorMessage { sqlite3_free(errorMessage) }
        }
        guard code == SQLITE_OK else {
            let message = errorMessage.map { String(cString: $0) } ?? "unknown sqlite error"
            throw fixtureError("fixture SQL failed; sqlite code=\(code); extended=\(sqlite3_extended_errcode(database)); system_errno=\(sqlite3_system_errno(database)); error=\(message)")
        }
    }

    private func fixtureError(_ message: String) -> NSError {
        NSError(domain: "BalanceBar.ProviderRefreshCoordinatorTests", code: 1, userInfo: [
            NSLocalizedDescriptionKey: message
        ])
    }
}

private final class ActiveClientBox {
    var value: AssistantClient

    init(_ value: AssistantClient) {
        self.value = value
    }
}

private final class PublicationRecorder {
    private let lock = NSLock()
    private(set) var rendered: [Snapshot] = []
    private(set) var stored: [AssistantClient: (providerID: String, snapshot: Snapshot)] = [:]

    func recordRender(_ snapshot: Snapshot) {
        lock.lock()
        rendered.append(snapshot)
        lock.unlock()
    }

    func store(_ snapshot: Snapshot, client: AssistantClient, providerID: String) {
        lock.lock()
        stored[client] = (providerID, snapshot)
        lock.unlock()
    }
}

private struct FixtureCredentialReader: OfficialQuotaCredentialReading {
    let codexToken: String?
    var claudeToken: String? = nil
    var codexEmail: String? = nil

    func codexAccessToken() -> String? { codexToken }
    func codexAccountProfile() -> CodexAccountProfile? { codexEmail.map { CodexAccountProfile(email: $0, planType: nil) } }
    func claudeAccessToken() -> String? { claudeToken }
}

private struct IncrementingOfficialQuotaParser: OfficialQuotaParsing {
    let counter: IncrementingCounter

    func parse(
        data: Data,
        client: AssistantClient
    ) throws -> OfficialQuotaResponseParser.Output {
        OfficialQuotaResponseParser.Output(
            windows: [
                OfficialQuotaWindow(
                    kind: .sevenDay,
                    remaining: Double(counter.next()),
                    label: "fixture",
                    daysText: "fixture-days",
                    reset: nil,
                    durationSeconds: 7 * 86_400
                )
            ]
        )
    }
}

private struct FixedOfficialQuotaParser: OfficialQuotaParsing {
    let windows: [OfficialQuotaWindow]
    let bankedReset: CodexBankedReset?
    let bankedResetNeedsCreditList: Bool

    init(
        windows: [OfficialQuotaWindow],
        bankedReset: CodexBankedReset? = nil,
        bankedResetNeedsCreditList: Bool = false
    ) {
        self.windows = windows
        self.bankedReset = bankedReset
        self.bankedResetNeedsCreditList = bankedResetNeedsCreditList
    }

    func parse(
        data: Data,
        client: AssistantClient
    ) throws -> OfficialQuotaResponseParser.Output {
        OfficialQuotaResponseParser.Output(
            windows: windows,
            bankedReset: bankedReset,
            bankedResetNeedsCreditList: bankedResetNeedsCreditList
        )
    }
}

private final class MutableOfficialQuotaWindows {
    private let lock = NSLock()
    private var value: [OfficialQuotaWindow]

    init(_ value: [OfficialQuotaWindow]) {
        self.value = value
    }

    func set(_ value: [OfficialQuotaWindow]) {
        lock.lock()
        self.value = value
        lock.unlock()
    }

    func get() -> [OfficialQuotaWindow] {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}

private struct MutableOfficialQuotaParser: OfficialQuotaParsing {
    let windows: MutableOfficialQuotaWindows

    func parse(
        data: Data,
        client: AssistantClient
    ) throws -> OfficialQuotaResponseParser.Output {
        OfficialQuotaResponseParser.Output(windows: windows.get())
    }
}

private final class TestClock {
    private let lock = NSLock()
    private var value: Date

    init(date: Date) {
        value = date
    }

    var now: Date {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    func advance(by interval: TimeInterval) {
        lock.lock()
        value.addTimeInterval(interval)
        lock.unlock()
    }
}

private final class RecordingBalanceNotificationClient: BalanceNotificationClient {
    var onResponse: (([AnyHashable: Any], String) -> Void)?
    var status: BalanceNotificationPermissionState = .authorized
    private(set) var deliveries: [(title: String, body: String, identifier: String, threadIdentifier: String,
                                   categoryIdentifier: String?, userInfo: [AnyHashable: Any])] = []

    func authorizationStatus(completion: @escaping (BalanceNotificationPermissionState) -> Void) {
        completion(status)
    }

    func alertStyle(completion: @escaping (BalanceNotificationAlertStyle?) -> Void) { completion(.persistent) }

    func requestAuthorization(completion: @escaping (Bool) -> Void) {
        completion(true)
    }

    func deliver(title: String, body: String, identifier: String, threadIdentifier: String,
                 categoryIdentifier: String?, userInfo: [AnyHashable: Any]) {
        deliveries.append((title, body, identifier, threadIdentifier, categoryIdentifier, userInfo))
    }

    func openSettings() {}
}

private final class AmountQueue {
    private let lock = NSLock()
    private var amounts: [String]

    init(_ amounts: [String]) {
        self.amounts = amounts
    }

    func next() -> String {
        lock.lock()
        defer { lock.unlock() }
        guard !amounts.isEmpty else { return "0.00" }
        return amounts.removeFirst()
    }
}

private final class IncrementingCounter {
    private let lock = NSLock()
    private var value = 0

    func next() -> Int {
        lock.lock()
        value += 1
        let nextValue = value
        lock.unlock()
        return nextValue
    }
}

private final class ConcurrentDateSource {
    private let lock = NSLock()
    private let date: Date
    let firstRead = DispatchSemaphore(value: 0)
    private let releaseGate = DispatchSemaphore(value: 0)
    private var readCount = 0
    private var activeReads = 0
    private var maximumActiveReads = 0

    init(date: Date) {
        self.date = date
    }

    var maximumConcurrentReads: Int {
        lock.lock()
        defer { lock.unlock() }
        return maximumActiveReads
    }

    func read() -> Date {
        lock.lock()
        readCount += 1
        let shouldHold = readCount == 1
        activeReads += 1
        maximumActiveReads = max(maximumActiveReads, activeReads)
        lock.unlock()

        if shouldHold {
            firstRead.signal()
            releaseGate.wait()
        }

        lock.lock()
        activeReads -= 1
        lock.unlock()
        return date
    }

    func releaseFirstRead() {
        releaseGate.signal()
    }
}

private final class FixtureSessionLifetime: NSObject, URLSessionDelegate, @unchecked Sendable {
    private let lock = NSLock()
    private var invalidated = false
    private let finished = DispatchSemaphore(value: 0)
    func urlSession(_ session: URLSession, didBecomeInvalidWithError error: Error?) {
        lock.lock(); invalidated = true; lock.unlock()
        finished.signal()
    }
    func waitUntilInvalidated() -> Bool {
        lock.lock(); let done = invalidated; lock.unlock()
        return done || finished.wait(timeout: .now() + 3) == .success
    }
}

private final class DelayedBalanceURLProtocol: URLProtocol {
    struct Reply {
        let data: Data
        let statusCode: Int
        let delayUntil: DispatchSemaphore?
        let headers: [String: String]
        /// Fails the request at the transport level instead of answering.
        var transportError: URLError? = nil

        init(data: Data, statusCode: Int, delayUntil: DispatchSemaphore? = nil, headers: [String: String] = [:]) {
            self.data = data
            self.statusCode = statusCode
            self.delayUntil = delayUntil
            self.headers = headers
        }

        static func transportFailure(_ code: URLError.Code = .notConnectedToInternet) -> Reply {
            var reply = Reply(data: Data(), statusCode: 0)
            reply.transportError = URLError(code)
            return reply
        }
    }

    private static let lock = NSLock()
    private static var handler: ((URLRequest) -> Reply)?
    private static var recordedRequestCount = 0
    private static let workers = DispatchGroup()
    private let deliveryLock = NSRecursiveLock()
    private var stopped = false

    static func waitUntilIdle() -> Bool { workers.wait(timeout: .now() + 3) == .success }

    static func reset() {
        lock.lock()
        handler = nil
        recordedRequestCount = 0
        lock.unlock()
    }

    static func setHandler(_ handler: @escaping (URLRequest) -> Reply) {
        lock.lock()
        self.handler = handler
        lock.unlock()
    }

    static var requestCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return recordedRequestCount
    }

    static func success(amount: String, unit: String = "USD") -> Reply {
        Reply(
            data: Data(#"{"balance":"\#(amount)","quota":{"unit":"\#(unit)"}}"#.utf8),
            statusCode: 200
        )
    }

    override class func canInit(with request: URLRequest) -> Bool { true }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.workers.enter()
        Self.lock.lock()
        Self.recordedRequestCount += 1
        let handler = Self.handler
        Self.lock.unlock()

        let reply = handler?(request) ?? Self.success(amount: "0")

        if let gate = reply.delayUntil {
            DispatchQueue.global().async {
                defer { Self.workers.leave() }
                // A cancelled request must not leave a worker blocked on a
                // test gate that intentionally has no further successful reply.
                while gate.wait(timeout: .now() + 0.01) == .timedOut {
                    self.deliveryLock.lock(); let cancelled = self.stopped; self.deliveryLock.unlock()
                    if cancelled { return }
                }
                self.deliver(reply)
            }
        } else {
            defer { Self.workers.leave() }
            deliver(reply)
        }
    }

    private func deliver(_ reply: Reply) {
        deliveryLock.lock()
        defer { deliveryLock.unlock() }
        guard !stopped else { return }
        if let error = reply.transportError {
            client?.urlProtocol(self, didFailWithError: error)
            return
        }
        let response = HTTPURLResponse(
            url: request.url!,
            statusCode: reply.statusCode,
            httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"].merging(reply.headers) { _, header in header }
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: reply.data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {
        deliveryLock.lock(); stopped = true; deliveryLock.unlock()
    }
}


/// Uses a real account and asynchronous URLSession transport, with no auth-file
/// or network dependencies. Locking permits account changes during a response.
// MARK: Codex official failures (Issue #674)

extension ProviderRefreshCoordinatorTests {
    func testCodexRetryDeadlineReachesErrorAndRetainedQuotaSnapshots() throws {
        let until = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-01T12:34:00Z"))
        let clock = TestClock(date: until.addingTimeInterval(-120))
        let fixture = ObservationFixture()
        fixture.update { $0.quotaStatus = 429; $0.quotaRetryAfter = "120" }
        let coordinator = try observationCoordinator(fixture, store: try observationStore(), clock: clock)
        let error = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(error.kind, .error)
        XCTAssertEqual(error.officialRetryAt, until)
        XCTAssertEqual(error.message, tr(.keyProviderRefreshCoordinatorOfficialRateLimited))

        clock.advance(by: 120)
        fixture.update { $0.quotaStatus = 200 }
        let fresh = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        XCTAssertNil(fresh.officialRetryAt)

        clock.advance(by: 120)
        fixture.update { $0.quotaStatus = 429; $0.quotaRetryAfter = "180" }
        let stale = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(stale.kind, .official)
        XCTAssertEqual(stale.officialQuotaWindows.map(\.remaining), fresh.officialQuotaWindows.map(\.remaining))
        XCTAssertEqual(stale.staleReason, tr(.keyProviderRefreshCoordinatorOfficialRateLimited))
        XCTAssertEqual(stale.officialRetryAt, until.addingTimeInterval(300))
    }

    func testCodexRejectedTokenWithoutEarlierDataShowsLoginExpiredCardWithCodexLoginButton() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.quotaStatus = 401 }
        let coordinator = try observationCoordinator(fixture, store: try observationStore())
        let error = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(error.kind, .error)
        let reason = tr(.keyCodexRefreshLoginExpired) + " (HTTP 401)"
        XCTAssertEqual(error.message, reason)
        XCTAssertEqual(error.menuBarToolTip,
            "\(error.provider) · \(tr(.keySnapshotFailedToLoadQuotaReason, arguments: [reason]))")
        XCTAssertFalse(error.message?.contains(tr(.keyProviderRefreshCoordinatorOfficialValueTheQuotaEndpointReturnedAnError,
            arguments: ["Codex"])) == true, "a rejected token is not a server error")
        XCTAssertEqual(error.failureClient, .codex)
        XCTAssertEqual(error.failureRecovery, .copySignInCommand)
        XCTAssertEqual(error.accountUnavailableReason, .codexLoginExpired)

        fixture.update { $0.quotaStatus = 403 }
        let forbidden = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(forbidden.accountUnavailableReason, .codexLoginExpired)
        XCTAssertEqual(forbidden.message, tr(.keyCodexRefreshLoginExpired) + " (HTTP 403)")
    }

    func testCodexSignedOutWithoutEarlierDataPointsAtCodexLogin() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.signedOut = true }
        let coordinator = try observationCoordinator(fixture, store: try observationStore())
        let error = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(error.kind, .error)
        XCTAssertEqual(error.message, tr(.keyCodexRefreshSignedOut))
        XCTAssertEqual(error.failureClient, .codex)
        XCTAssertEqual(error.failureRecovery, .copySignInCommand)
        XCTAssertEqual(error.accountUnavailableReason, .codexSignedOut)
        XCTAssertEqual(fixture.quotaRequestCount, 0, "a signed-out request never leaves the machine")
    }

    func testCodexNetworkFailureWithoutEarlierDataShowsCodexErrorCardWithCodexUsagePage() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.quotaTransportFailure = true }
        let coordinator = try observationCoordinator(fixture, store: try observationStore())
        let error = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(error.kind, .error)
        XCTAssertEqual(error.failureClient, .codex, "the card must not fall back to Claude's usage page")
        XCTAssertEqual(error.failureRecovery, .openUsagePage)
        XCTAssertNil(error.accountUnavailableReason, "a network failure says nothing about the account")

        fixture.update { $0.quotaTransportFailure = false; $0.quotaStatus = 503 }
        let server = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(server.kind, .error)
        XCTAssertEqual(server.failureClient, .codex)
        XCTAssertEqual(server.failureRecovery, .openUsagePage)
    }

    func testCodexNetworkFailureKeepsEarlierWindowsAsStaleData() throws {
        let fixture = ObservationFixture()
        fixture.update { $0.localPlanType = "plus"; $0.quotaPlanType = "free" }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_800_000_000))
        let coordinator = try observationCoordinator(fixture, store: try observationStore(), clock: clock)
        let fresh = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        XCTAssertEqual(fresh.kind, .official)
        XCTAssertNil(fresh.staleReason)
        XCTAssertEqual(fresh.codexPlanType, "free")

        fixture.update { $0.quotaTransportFailure = true }
        clock.advance(by: 120)
        let stale = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(stale.kind, .official, "one network failure keeps the card's data")
        XCTAssertEqual(stale.officialQuotaWindows.map(\.remaining), fresh.officialQuotaWindows.map(\.remaining))
        XCTAssertEqual(stale.date, fresh.date, "the card keeps the last successful refresh time")
        XCTAssertEqual(stale.codexPlanType, "free")
        XCTAssertNotNil(stale.staleReason)
        XCTAssertEqual(stale.failureClient, .codex)
        XCTAssertEqual(stale.failureRecovery, .openUsagePage)
        XCTAssertNil(stale.accountUnavailableReason, "a network failure says nothing about the account")

        // A later login failure still keeps the same account's data, with the codex login guidance.
        fixture.update { $0.quotaTransportFailure = false; $0.quotaStatus = 401 }
        let expired = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(expired.kind, .official)
        XCTAssertEqual(expired.staleReason, tr(.keyCodexRefreshLoginExpired) + " (HTTP 401)")
        XCTAssertEqual(expired.failureRecovery, .copySignInCommand)
        XCTAssertEqual(expired.accountUnavailableReason, .codexLoginExpired)
        XCTAssertEqual(expired.date, fresh.date)
    }

    func testCodexFailureNeverKeepsAnotherAccountsData() throws {
        let fixture = ObservationFixture()
        let coordinator = try observationCoordinator(fixture, store: try observationStore())
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 2)
        fixture.update { $0.email = "b@example.com"; $0.quotaStatus = 401 }
        let error = try observationRefresh(coordinator, fixture: fixture)
        XCTAssertEqual(error.kind, .error, "account A's windows must not stand in for account B")
        XCTAssertEqual(error.accountUnavailableReason, .codexLoginExpired)
    }
}

private final class ObservationFixture: OfficialQuotaCredentialReading, OfficialQuotaParsing {
    struct State {
        var email = "a@example.com"
        var localPlanType: String?
        var quotaPlanType: String?
        var windows = ObservationFixture.windows(70, 80, cycle: 1)
        var forecast = ObservationFixture.forecast(episode: "first")
        var quotaStatus = 200
        var quotaRetryAfter: String?
        var forecastStatus = 200
        var needsCreditList = false
        var hasBankedReset = true
        var quotaRequests = 0
        var quotaGate: (DispatchSemaphore, DispatchSemaphore)?
        var creditGate: (DispatchSemaphore, DispatchSemaphore)?
        var authorization: String?
        var forecastRequests = 0
        /// Shared AI reset service (Issue #773).
        var aiDeadline = Data()
        var aiDeadlineStatus = 200
        var aiDeadlineRequests = 0
        var aiDeadlineGate: DispatchSemaphore?
        /// `~/.codex/auth.json` has no token (Issue #674).
        var signedOut = false
        /// The usage request fails at the transport level.
        var quotaTransportFailure = false
    }
    private let lock = NSLock()
    private var state = State()
    var onRender: ((Snapshot) -> Void)?
    var onSummary: (() -> Void)?
    func update(_ change: (inout State) -> Void) { lock.lock(); defer { lock.unlock() }; change(&state) }
    private func read() -> State { lock.lock(); defer { lock.unlock() }; return state }
    var lastAuthorization: String? { read().authorization }
    var forecastRequestCount: Int { read().forecastRequests }
    var aiDeadlineRequestCount: Int { read().aiDeadlineRequests }
    var quotaRequestCount: Int { read().quotaRequests }
    func codexAccessToken() -> String? { codexRequestCredentials().accessToken }
    func codexAccountProfile() -> CodexAccountProfile? {
        let state = read()
        return CodexAccountProfile(email: state.email, planType: state.localPlanType)
    }
    func claudeAccessToken() -> String? { nil }
    func codexRequestCredentials() -> CodexRequestCredentials {
        let state = read()
        if state.signedOut { return CodexRequestCredentials(accessToken: nil, accountKey: nil) }
        return CodexRequestCredentials(accessToken: "token-" + state.email, accountKey: state.email)
    }
    func parse(data: Data, client: AssistantClient) throws -> OfficialQuotaResponseParser.Output {
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let values = object["windows"] as! [[String: Any]]
        let windows = values.map {
            OfficialQuotaWindow(kind: OfficialQuotaWindow.Kind(rawValue: $0["kind"] as! Int)!, remaining: $0["remaining"] as! Double, label: $0["label"] as! String, daysText: $0["label"] as! String, reset: nil, durationSeconds: $0["duration"] as? Double, resetAt: ($0["resetAt"] as? Double).map(Date.init(timeIntervalSince1970:)))
        }
        return OfficialQuotaResponseParser.Output(windows: windows,
            bankedReset: (object["hasBankedReset"] as! Bool) ? CodexBankedReset(cards: []) : nil,
            bankedResetNeedsCreditList: object["needsCreditList"] as! Bool, planType: object["plan_type"] as? String)
    }
    func reply(_ request: URLRequest) -> DelayedBalanceURLProtocol.Reply {
        let state = read()
        if request.url?.path == "/api/forecast" {
            update { $0.forecastRequests += 1 }
            return .init(data: state.forecast, statusCode: state.forecastStatus)
        }
        if request.url == CodexResetAIDeadline.serviceURL {
            update { $0.aiDeadlineRequests += 1 }
            return .init(data: state.aiDeadline, statusCode: state.aiDeadlineStatus, delayUntil: state.aiDeadlineGate)
        }
        if request.url?.path.contains("credits") == true {
            if let gate = state.creditGate { gate.0.signal() }
            return .init(data: Data("{}".utf8), statusCode: 503, delayUntil: state.creditGate?.1)
        }
        update { $0.authorization = request.value(forHTTPHeaderField: "Authorization"); $0.quotaRequests += 1 }
        if let gate = state.quotaGate { gate.0.signal() }
        if state.quotaTransportFailure { return .transportFailure() }
        let windows: [[String: Any]] = state.windows.map {
            var value: [String: Any] = ["kind": $0.kind.rawValue, "remaining": $0.remaining, "label": $0.label]
            value["duration"] = $0.durationSeconds
            value["resetAt"] = $0.resetAt?.timeIntervalSince1970
            return value
        }
        var payload: [String: Any] = ["windows": windows, "needsCreditList": state.needsCreditList, "hasBankedReset": state.hasBankedReset]
        payload["plan_type"] = state.quotaPlanType
        let data = try! JSONSerialization.data(withJSONObject: payload)
        return .init(data: data, statusCode: state.quotaStatus, delayUntil: state.quotaGate?.1,
                     headers: state.quotaRetryAfter.map { ["Retry-After": $0] } ?? [:])
    }
    static func windows(_ five: Double, _ seven: Double, cycle: Int) -> [OfficialQuotaWindow] {
        [.init(kind: .fiveHour, remaining: five, label: "5h", daysText: "5h", reset: nil, durationSeconds: 18_000),
         .init(kind: .sevenDay, remaining: seven, label: "7d", daysText: "7d", reset: nil, durationSeconds: 604_800, resetAt: Date(timeIntervalSince1970: 1_800_000_000 + Double(cycle) * 604_800))]
    }
    static func forecast(episode: String?, signal: Bool = true, publishedAt: Date? = nil) -> Data {
        var official: [String: Any] = episode.map { ["tweet_id": $0, "score": ["value": 80]] } ?? ["score": ["value": 80]]
        if let publishedAt { official["at"] = ISO8601DateFormatter().string(from: publishedAt) }
        return try! JSONSerialization.data(withJSONObject: ["official_signal": signal ? official as Any : NSNull(), "probabilities": ["rounded_24h": 24, "rounded_48h": 42]])
    }
}

extension ProviderRefreshCoordinatorTests {
    private func aggregationFixture(members: [String] = [], route: String = "codex-custom") throws -> CCSwitchAggregationRepository {
        let url = temporaryDirectoryURL.appendingPathComponent("live-state.json")
        try JSONSerialization.data(withJSONObject: ["apps": ["codex": ["mode": "proxy", "attached": true,
            "proxy_route": route, "stack": ["enabled": true, "members": members]]]]).write(to: url, options: .atomic)
        return CCSwitchAggregationRepository(repository: repository, stateURL: url, isRunning: { true })
    }

    private func addAggregationMembers(_ count: Int) throws {
        try withDatabase { db in
            for i in 0..<count {
                try execute(db, sql: "INSERT INTO providers SELECT 'member-\(i)', 'Codex Custom', settings_config, meta, category, website_url, app_type, 0, 10, 10 FROM providers WHERE id='codex-custom'")
            }
        }
    }

    private func aggregationCoordinator(official: OfficialQuotaClient? = nil,
                                        codexResetCardCache: CodexResetCardCacheStore? = nil,
                                        _ changed: @escaping ([AggregatedProviderDisplay], Bool) -> Void) -> ProviderRefreshCoordinator {
        var actions = makeActions()
        actions.aggregationChanged = changed
        let defaults = UserDefaults(suiteName: temporaryDirectoryURL.lastPathComponent + ".Aggregation")!
        return makeCoordinator(repository: repository,
            officialQuotaClient: official ?? OfficialQuotaClient(session: session, credentialReader: FixtureCredentialReader(codexToken: "fixture-token")),
            balanceAPIClient: BalanceAPIClient(session: session),
            balanceProgressStore: ProviderBalanceProgressStore(defaults: defaults),
            codexResetObservationStore: CodexResetObservationStore(defaults: defaults),
            codexResetCardCache: codexResetCardCache,
            actions: actions)
    }

    func testConfiguredAggregationKeepsOfficialAndAPICadencesIndependent() throws {
        let reader = try aggregationFixture(members: ["codex-custom"], route: "codex-replacement")
        let suite = "AggregationCadence.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.officialUsageRefreshInterval = 60
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let counter = IncrementingCounter()
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.host == "codex.provider.test" {
                return DelayedBalanceURLProtocol.success(amount: String(counter.next()))
            }
            return .init(data: Data("{}".utf8), statusCode: 200)
        }
        let first = expectation(description: "both providers initially fresh")
        let api = expectation(description: "API independently refreshes after three seconds")
        var initialDelivered = false
        var apiDelivered = false
        var actions = makeActions()
        actions.aggregationChanged = { displays, _ in
            if displays.filter({ $0.status == .fresh }).count == 2, !initialDelivered {
                initialDelivered = true
                first.fulfill()
            }
            if displays.contains(where: { $0.identity.providerID == "codex-custom" && $0.snapshot.amount == 2 }), !apiDelivered {
                apiDelivered = true
                api.fulfill()
            }
        }
        let window = OfficialQuotaWindow(kind: .fiveHour, remaining: 80, label: "5h",
            daysText: "5 hours", reset: nil, durationSeconds: 18_000)
        let coordinator = makeCoordinator(repository: repository,
            officialQuotaClient: OfficialQuotaClient(session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture"),
                parser: FixedOfficialQuotaParser(windows: [window])),
            balanceAPIClient: BalanceAPIClient(session: session), actions: actions,
            refreshPreferences: preferences, now: { clock.now })
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [first], timeout: 3)
        clock.advance(by: 3)
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true, forceAPIBalance: true) }
        wait(for: [api], timeout: 3)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3, "official quota must not follow API's three-second cadence")
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true, forceAPIBalance: false) }
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3, "API trailing window can end independently")
    }

    func testStartupAggregationPreparationReturnsMembershipBeforeRequestsFinish() throws {
        try addAggregationMembers(1)
        let reader = try aggregationFixture(members: ["member-0"])
        let requestGate = DispatchSemaphore(value: 0)
        defer { requestGate.signal() }
        DelayedBalanceURLProtocol.setHandler { _ in
            .init(
                data: Data(#"{"balance":"4.73","quota":{"unit":"USD"}}"#.utf8),
                statusCode: 200,
                delayUntil: requestGate
            )
        }
        let coordinator = aggregationCoordinator { _, _ in }

        let startup = try XCTUnwrap(coordinator.prepareAggregationForStartup(reader: reader))

        XCTAssertEqual(Set(startup.displays.map(\.entry.providerID)), Set(["codex-custom", "member-0"]))
        XCTAssertEqual(
            startup.displays.first(where: { $0.entry.role == .default })?.entry.providerID,
            "codex-custom"
        )
        XCTAssertTrue(startup.displays.allSatisfy { $0.status == .loading })
        XCTAssertEqual(startup.quickSwitchSafety, .blockedAggregation)
    }

    func testAggregationBoundsConcurrentRequestsAndCancelsRemovedMembers() throws {
        try addAggregationMembers(6)
        let reader = try aggregationFixture(members: (0..<6).map { "member-\($0)" })
        let gate = DispatchSemaphore(value: 0)
        defer { for _ in 0..<7 { gate.signal() } }
        let started = expectation(description: "two active transports")
        started.expectedFulfillmentCount = 2
        DelayedBalanceURLProtocol.setHandler { _ in
            started.fulfill()
            return .init(data: Data(#"{"balance":"4.73","quota":{"unit":"USD"}}"#.utf8), statusCode: 200, delayUntil: gate)
        }
        let coordinator = aggregationCoordinator { _, _ in }
        coordinator.performAsync { XCTAssertTrue(coordinator.refreshAggregation(reader: reader, force: true)) }
        wait(for: [started], timeout: 3)
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        coordinator.stopAggregation()
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
    }

    func testAggregationNewMemberBypassesOtherProvidersTTLAndManualRefreshesAll() throws {
        try addAggregationMembers(1)
        let reader = try aggregationFixture()
        let first = expectation(description: "first provider fresh")
        let added = expectation(description: "new member fresh")
        let refreshed = expectation(description: "manual all fresh")
        var phase = 0
        var firstDone = false
        var addedDone = false
        var refreshedDone = false
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "4.73") }
        let coordinator = aggregationCoordinator { displays, _ in
            let fresh = displays.filter { $0.status == .fresh }
            for display in fresh {
                XCTAssertEqual(display.snapshot.progressPercentage, 100)
                XCTAssertEqual(display.snapshot.balanceProgressContext?.baselineCents, 473)
                XCTAssertNotNil(display.snapshot.balanceProgressContext?.baselineObservedAt)
                XCTAssertNil(display.snapshot.balanceRecharge)
            }
            if phase == 0, fresh.count == 1, !firstDone { firstDone = true; first.fulfill() }
            if phase == 1, fresh.count == 2, !addedDone { addedDone = true; added.fulfill() }
            if phase == 2, fresh.count == 2, DelayedBalanceURLProtocol.requestCount == 4, !refreshedDone {
                refreshedDone = true; refreshed.fulfill()
            }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [first], timeout: 3)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        _ = try aggregationFixture(members: ["member-0"])
        coordinator.performAsync { phase = 1; _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [added], timeout: 3)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        coordinator.performAsync { phase = 2; _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [refreshed], timeout: 3)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 4)
    }

    // MARK: - #673 aggregation keeps showing why the database is unavailable

    func testAggregationDatabaseMissingShowsOpenCCSwitchCardAndRecovers() throws {
        let reader = try aggregationFixture()
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "4.73") }
        let lock = NSLock()
        var latest: [AggregatedProviderDisplay] = []
        let first = expectation(description: "fresh before the failure")
        var firstDone = false
        var awaitingRecovery = false
        var recoveredExpectation: XCTestExpectation?
        let coordinator = aggregationCoordinator { displays, _ in
            lock.lock(); latest = displays; lock.unlock()
            if displays.contains(where: { $0.status == .fresh }), !firstDone { firstDone = true; first.fulfill() }
            if awaitingRecovery, displays.contains(where: { $0.status == .fresh }) {
                awaitingRecovery = false
                recoveredExpectation?.fulfill()
            }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [first], timeout: 3)

        let backup = repository.databaseURL.appendingPathExtension("bak")
        try FileManager.default.moveItem(at: repository.databaseURL, to: backup)
        for _ in 0..<2 {
            coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        }
        waitForCoordinator(coordinator)
        lock.lock(); let failed = latest; lock.unlock()
        XCTAssertFalse(failed.isEmpty)
        for display in failed {
            XCTAssertEqual(display.status, .error)
            XCTAssertEqual(display.snapshot.message, tr(.keyCCSwitchDatabaseUnavailable))
        }

        let recovered = expectation(description: "fresh again after the database returns")
        coordinator.performAsync { awaitingRecovery = true }
        waitForCoordinator(coordinator)
        recoveredExpectation = recovered
        try FileManager.default.moveItem(at: backup, to: repository.databaseURL)
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [recovered], timeout: 3)
    }

    func testAggregationBusyDatabaseStaysSilentUntilThreshold() throws {
        let reader = try aggregationFixture()
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "4.73") }
        let lock = NSLock()
        var latest: [AggregatedProviderDisplay] = []
        let first = expectation(description: "fresh before the lock")
        var firstDone = false
        let coordinator = aggregationCoordinator { displays, _ in
            lock.lock(); latest = displays; lock.unlock()
            if displays.contains(where: { $0.status == .fresh }), !firstDone { firstDone = true; first.fulfill() }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [first], timeout: 3)
        try withDatabase { db in
            try execute(db, sql: "BEGIN EXCLUSIVE")
            defer { try? execute(db, sql: "ROLLBACK") }
            for _ in 1..<CCSwitchReadFailureTracker.busyThreshold {
                coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
            }
            waitForCoordinator(coordinator)
            lock.lock(); let early = latest; lock.unlock()
            XCTAssertTrue(early.allSatisfy { $0.snapshot.message != tr(.keyCCSwitchDatabaseBusy) }, "occasional BUSY must not bother the user")
            coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
            waitForCoordinator(coordinator)
            lock.lock(); let late = latest; lock.unlock()
            XCTAssertTrue(late.allSatisfy { $0.snapshot.message == tr(.keyCCSwitchDatabaseBusy) })
        }
    }

    func testAggregationConfigChangeRejectsInFlightSameIDAndNeverReusesWrongBalance() throws {
        let reader = try aggregationFixture()
        let oldStarted = expectation(description: "old configuration in flight")
        let newFresh = expectation(description: "new configuration fresh")
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        DelayedBalanceURLProtocol.setHandler { request in
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key" {
                oldStarted.fulfill()
                return .init(data: Data(#"{"balance":"99.00"}"#.utf8), statusCode: 200, delayUntil: gate)
            }
            return DelayedBalanceURLProtocol.success(amount: "2.67", unit: "CNY")
        }
        var done = false
        let coordinator = aggregationCoordinator { displays, _ in
            guard let display = displays.first, display.status == .fresh else { return }
            XCTAssertEqual(display.snapshot.amount, 2.67)
            XCTAssertEqual(display.snapshot.unit, "CNY")
            if !done { done = true; newFresh.fulfill() }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [oldStarted], timeout: 3)
        try withDatabase { db in
            try execute(db, sql: "UPDATE providers SET meta=replace(meta, 'fixture-key', 'new-fixture-key') WHERE id='codex-custom'")
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [newFresh], timeout: 3)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
    }

    func testAggregationLocalFailureKeepsOnlyItsOwnTrustedSnapshotAndRecovers() throws {
        try addAggregationMembers(1)
        let reader = try aggregationFixture(members: ["member-0"])
        let fresh = expectation(description: "both providers fresh")
        let stale = expectation(description: "cached failure marked stale")
        let restored = expectation(description: "network recovery")
        var phase = 0
        var freshDone = false
        var staleDone = false
        var restoredDone = false
        DelayedBalanceURLProtocol.setHandler { _ in
            DelayedBalanceURLProtocol.success(amount: "4.73")
        }
        let coordinator = aggregationCoordinator { displays, _ in
            if phase == 0, displays.count == 2, displays.allSatisfy({ $0.status == .fresh }), !freshDone {
                freshDone = true; fresh.fulfill()
            }
            if phase == 1, displays.count == 2, displays.allSatisfy({ $0.status == .stale }), !staleDone {
                XCTAssertTrue(displays.allSatisfy { $0.snapshot.amount == 4.73 && $0.fetchedAt != nil && $0.reason != nil })
                staleDone = true; stale.fulfill()
            }
            if phase == 2, displays.count == 2, displays.allSatisfy({ $0.status == .fresh }), !restoredDone {
                restoredDone = true; restored.fulfill()
            }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [fresh], timeout: 3)
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: Data(), statusCode: 429) }
        coordinator.performAsync { phase = 1; _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [stale], timeout: 3)
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "4.73") }
        coordinator.performAsync { phase = 2; _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [restored], timeout: 3)
    }
}

extension ProviderRefreshCoordinatorTests {
    func testAggregationOfficialDefaultKeepsFullQuotaResetCardsAndThirdPartyCurrency() throws {
        let reader = try aggregationFixture(members: ["codex-custom"], route: "codex-replacement")
        let windows = ObservationFixture.windows(80, 45, cycle: 1)
        let banked = CodexBankedReset(cards: [CodexBankedResetCard(id: "fixture-card", resetType: "codex_rate_limits",
            titleText: "Fixture reset", expiresAt: Date().addingTimeInterval(3600), expiresText: nil)])
        let cache = makeResetCardCache()
        let ready = expectation(description: "full official and independent balance")
        var done = false
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.host == "codex-reset.com" { return .init(data: Data(#"{"probabilities":{"rounded_24h":24,"rounded_48h":42}}"#.utf8), statusCode: 200) }
            return DelayedBalanceURLProtocol.success(amount: "2.67", unit: "CNY")
        }
        let official = OfficialQuotaClient(session: session, credentialReader: FixtureCredentialReader(codexToken: "fixture-token", codexEmail: "local@example.com"),
            parser: FixedOfficialQuotaParser(windows: windows, bankedReset: banked))
        let coordinator = aggregationCoordinator(official: official, codexResetCardCache: cache) { displays, _ in
            guard displays.count == 2, displays.allSatisfy({ $0.status == .fresh }), !done else { return }
            done = true
            XCTAssertEqual(displays.first(where: { $0.entry.role == .default })!.entry.role, .default)
            XCTAssertEqual(displays.first(where: { $0.entry.role == .default })!.snapshot.kind, .official)
            XCTAssertEqual(displays.first(where: { $0.entry.role == .default })!.snapshot.officialQuotaWindows.map(\.remaining), [80, 45])
            XCTAssertEqual(displays.first(where: { $0.entry.role == .default })!.snapshot.bankedReset?.cards.first?.id, "fixture-card")
            XCTAssertEqual(displays.first(where: { $0.entry.role == .default })!.snapshot.resetForecast.probability24h, .percent(24))
            XCTAssertEqual(displays.first(where: { $0.entry.role == .member })!.snapshot.kind, .balance)
            XCTAssertEqual(displays.first(where: { $0.entry.role == .member })!.snapshot.unit, "CNY")
            XCTAssertEqual(displays.first(where: { $0.entry.role == .member })!.snapshot.amount, 2.67)
            XCTAssertNil(displays.first(where: { $0.entry.role == .member })!.account)
            ready.fulfill()
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [ready], timeout: 3)
        let cached = try XCTUnwrap(cache.load(now: Date()))
        XCTAssertEqual(cached.reset.cards.map(\.id), ["fixture-card"])
        XCTAssertEqual(cached.reset.ownerEmail, "local@example.com")
    }

    func testAggregationStoredTokenShowsResetCardsWithoutWritingCache() throws {
        try withDatabase { db in
            try execute(db, sql: """
                UPDATE providers SET settings_config='{"auth":{"tokens":{"access_token":"fixture-stored-token"}}}'
                WHERE id='codex-replacement'
                """)
        }
        let reader = try aggregationFixture(route: "codex-replacement")
        let now = Date()
        let storedCard = CodexBankedResetCard(id: "stored-card", resetType: "codex_rate_limits",
            titleText: "Stored token reset", expiresAt: now.addingTimeInterval(3600), expiresText: nil)
        let localCard = CodexBankedResetCard(id: "local-card", resetType: "codex_rate_limits",
            titleText: "Local reset", expiresAt: now.addingTimeInterval(3600), expiresText: nil)
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url?.host == "codex-reset.com" {
                return .init(data: Data(), statusCode: 503)
            }
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-stored-token")
            return .init(data: Data("{}".utf8), statusCode: 200)
        }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: "fixture-local-token", codexEmail: "local@example.com"),
            parser: FixedOfficialQuotaParser(windows: ObservationFixture.windows(80, 45, cycle: 1),
                bankedReset: CodexBankedReset(cards: [storedCard])))

        for hasExistingCache in [false, true] {
            let cache = makeResetCardCache()
            if hasExistingCache {
                cache.save(CodexBankedReset(cards: [localCard]), accountKey: "local@example.com",
                    fetchedAt: now.addingTimeInterval(-60))
            }
            let before = cache.load(now: now)
            if hasExistingCache {
                XCTAssertEqual(before?.reset.cards.map(\.id), ["local-card"])
            }
            let ready = expectation(description: "stored token reset card published (seeded cache: \(hasExistingCache))")
            var done = false
            let coordinator = aggregationCoordinator(official: official, codexResetCardCache: cache) { displays, _ in
                guard displays.count == 1, let display = displays.first, display.status == .fresh, !done else { return }
                done = true
                XCTAssertEqual(display.identity.providerID, "codex-replacement")
                XCTAssertEqual(display.snapshot.bankedReset?.cards.map(\.id), ["stored-card"])
                ready.fulfill()
            }
            defer { coordinator.stop() }
            coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
            wait(for: [ready], timeout: 3)
            let after = cache.load(now: now)
            XCTAssertEqual(after?.reset, before?.reset)
            XCTAssertEqual(after?.fetchedAt, before?.fetchedAt)
        }
    }

    func testAggregationAccountChangeDiscardsOldOfficialRequestAndCache() throws {
        let reader = try aggregationFixture(route: "codex-replacement")
        let fixture = ObservationFixture()
        let started = DispatchSemaphore(value: 0)
        let gate = DispatchSemaphore(value: 0)
        defer { gate.signal() }
        fixture.update { $0.quotaGate = (started, gate) }
        DelayedBalanceURLProtocol.setHandler { fixture.reply($0) }
        let ready = expectation(description: "new account quota")
        var done = false
        let official = OfficialQuotaClient(session: session, credentialReader: fixture, parser: fixture)
        let coordinator = aggregationCoordinator(official: official) { displays, _ in
            guard let display = displays.first, display.status == .fresh, !done else { return }
            done = true
            XCTAssertEqual(display.account?.state, .available("b@example.com"))
            XCTAssertEqual(display.snapshot.officialQuotaWindows.first?.remaining, 10)
            ready.fulfill()
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        waitForEvent(started)
        fixture.update { $0.email = "b@example.com"; $0.windows = ObservationFixture.windows(10, 20, cycle: 1); $0.quotaGate = nil }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [ready], timeout: 3)
        XCTAssertEqual(fixture.quotaRequestCount, 2)
    }

    func testAggregationMissingPlanTypeFallsBackToLocalAccountAfterFreeResponse() throws {
        let reader = try aggregationFixture(route: "codex-replacement")
        let fixture = ObservationFixture()
        fixture.update {
            $0.localPlanType = "plus"
            $0.quotaPlanType = "free"
            $0.hasBankedReset = false
        }
        DelayedBalanceURLProtocol.setHandler { fixture.reply($0) }
        let free = expectation(description: "first quota response uses the API plan")
        let fallback = expectation(description: "second quota response uses the local plan")
        let official = OfficialQuotaClient(session: session, credentialReader: fixture, parser: fixture)
        let coordinator = aggregationCoordinator(official: official) { displays, _ in
            guard let display = displays.first, display.status == .fresh else { return }
            XCTAssertEqual(display.account?.state, .available("a@example.com"))
            if display.snapshot.codexPlanType == "free" {
                XCTAssertEqual(display.account?.subscription, .free)
                free.fulfill()
            } else {
                XCTAssertEqual(display.account?.subscription, .plus)
                fallback.fulfill()
            }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [free], timeout: 3)
        fixture.update { $0.quotaPlanType = nil }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [fallback], timeout: 3)
        XCTAssertEqual(fixture.quotaRequestCount, 2)
    }
}

extension ProviderRefreshCoordinatorTests {
    func testAggregationUnchangedSyncDoesNotRepublishPresentation() throws {
        let reader = try aggregationFixture()
        let ready = expectation(description: "fresh balance")
        var done = false
        var publications = 0
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "4.73") }
        let coordinator = aggregationCoordinator { displays, _ in
            publications += 1
            if displays.first?.status == .fresh, !done { done = true; ready.fulfill() }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [ready], timeout: 3)
        waitForCoordinator(coordinator)
        let previous = publications
        coordinator.performAsync { for _ in 0..<20 { _ = coordinator.refreshAggregation(reader: reader, force: false) } }
        waitForCoordinator(coordinator)
        XCTAssertEqual(publications, previous)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
    }

    func testAggregationStoredTokenQuotaActuallyStopsWhenOfficialDefaultIsRemoved() throws {
        try addAggregationMembers(4)
        try withDatabase { db in
            try execute(db, sql: "UPDATE providers SET settings_config='{\"auth\":{\"tokens\":{\"access_token\":\"fixture-stored-token\"}}}' WHERE id='codex-replacement'")
        }
        let reader = try aggregationFixture(members: (0..<4).map { "member-\($0)" }, route: "codex-replacement")
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StoppedAggregationQuotaProtocol.self]
        let stoppedSession = URLSession(configuration: configuration)
        defer { stoppedSession.invalidateAndCancel(); StoppedAggregationQuotaProtocol.reset() }
        StoppedAggregationQuotaProtocol.reset()
        let started = expectation(description: "stored token transport started")
        let stopped = expectation(description: "stored token transport stopLoading observed")
        StoppedAggregationQuotaProtocol.onStart = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-stored-token")
            started.fulfill()
        }
        StoppedAggregationQuotaProtocol.onStop = { stopped.fulfill() }
        let official = OfficialQuotaClient(session: stoppedSession, credentialReader: FixtureCredentialReader(codexToken: "different-local-token"))
        var actions = makeActions()
        let defaults = UserDefaults(suiteName: temporaryDirectoryURL.lastPathComponent + ".Aggregation")!
        var sawOldOfficialData = false
        var newDefaultPublished = false
        let newDefaultReady = expectation(description: "replacement default publishes its own fresh data")
        actions.aggregationChanged = { displays, _ in
            if displays.contains(where: { $0.identity.providerID == "codex-replacement" && $0.status == .fresh }) { sawOldOfficialData = true }
            if let current = displays.first(where: { $0.entry.role == .default }), current.identity.providerID == "codex-custom", current.status == .fresh, !newDefaultPublished {
                newDefaultPublished = true
                newDefaultReady.fulfill()
            }
        }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            balanceAPIClient: BalanceAPIClient(session: stoppedSession), balanceProgressStore: ProviderBalanceProgressStore(defaults: defaults),
            codexResetObservationStore: CodexResetObservationStore(defaults: defaults), actions: actions)
        defer { coordinator.stop() }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [started], timeout: 3)
        _ = try aggregationFixture(members: (0..<4).map { "member-\($0)" }, route: "codex-custom")
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [stopped, newDefaultReady], timeout: 3)
        waitForCoordinator(coordinator)
        let credentials = CodexRequestCredentials(accessToken: "fixture-stored-token", accountKey: nil)
        XCTAssertFalse(official.isRequestInFlight(client: .codex, providerID: "codex-replacement",
            credentialSource: .storedAccessToken, requestCredentials: credentials, storedAccessToken: "fixture-stored-token"))
        XCTAssertFalse(sawOldOfficialData)
        XCTAssertLessThanOrEqual(StoppedAggregationQuotaProtocol.maximumActive, 2)
        coordinator.stopAggregation()
        waitForCoordinator(coordinator)
    }
}

private final class StoppedAggregationQuotaProtocol: URLProtocol {
    private static let lock = NSLock()
    private static var active = 0
    private static var maximum = 0
    static var onStart: ((URLRequest) -> Void)?
    static var onStop: (() -> Void)?
    private var counted = false
    private var isQuota = false
    static var maximumActive: Int { lock.lock(); defer { lock.unlock() }; return maximum }
    static func reset() { lock.lock(); defer { lock.unlock() }; active = 0; maximum = 0; onStart = nil; onStop = nil }
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        isQuota = request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-stored-token"
        Self.lock.lock(); counted = true; Self.active += 1; Self.maximum = max(Self.maximum, Self.active); Self.lock.unlock()
        if isQuota { Self.onStart?(request); return }
        let response = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(#"{"balance":"4.73","quota":{"unit":"USD"}}"#.utf8))
        finishActive()
        client?.urlProtocolDidFinishLoading(self)
    }
    private func finishActive() {
        Self.lock.lock(); defer { Self.lock.unlock() }
        if counted { counted = false; Self.active -= 1 }
    }
    override func stopLoading() {
        finishActive()
        if isQuota { Self.onStop?() }
    }
}

extension ProviderRefreshCoordinatorTests {
    func testConfigurationEventsRespectTTLButSourceChangeAndManualRefreshQueryImmediately() throws {
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let changed = DispatchSemaphore(value: 0)
        let counter = IncrementingCounter()
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "\(counter.next()).00") }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session), actions: makeActions { _ in changed.signal() }, now: { clock.now })
        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForEvent(changed)
        for _ in 0..<20 { coordinator.refreshQuickSwitchSummaries(force: false, for: .codex, configurationChanged: true) }
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        try withDatabase { db in
            try execute(db, sql: "UPDATE providers SET name='Codex renamed' WHERE id='codex-custom'")
        }
        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex, configurationChanged: true)
        waitForEvent(changed)
        waitForEvent(changed)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex)
        waitForEvent(changed)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)
    }

    func testStandardProviderConfigurationRevisionBypassesTTLWithoutForcingUnchangedSources() throws {
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let initial = expectation(description: "initial source rendered")
        let replaced = expectation(description: "changed source rendered")
        var renderCount = 0
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "4.73") }
        var actions = makeActions()
        actions = ProviderRefreshActions(currentProvider: actions.currentProvider, isActiveClient: actions.isActiveClient,
            render: { _ in
                renderCount += 1
                if renderCount == 1 { initial.fulfill() } else { replaced.fulfill() }
            }, storeClientSnapshot: actions.storeClientSnapshot, quickSwitchSummaryChanged: actions.quickSwitchSummaryChanged)
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session), actions: actions, now: { clock.now })
        let current = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: false, switched: false)
        wait(for: [initial], timeout: 2)
        for _ in 0..<20 { coordinator.refreshStandardProvider(current: current, client: .codex, forceBalance: false, switched: false) }
        waitForCoordinator(coordinator)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        try withDatabase { db in try execute(db, sql: "UPDATE providers SET name='Renamed' WHERE id='codex-custom'") }
        let replacement = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        XCTAssertNotEqual(replacement.configurationRevision, current.configurationRevision)
        coordinator.refreshStandardProvider(current: replacement, client: .codex, forceBalance: false, switched: false)
        wait(for: [replaced], timeout: 2)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
    }
}

extension ProviderRefreshCoordinatorTests {
    func testStandardProviderIgnoresLateResponseAfterAPIKeyChange() throws {
        let oldStarted = expectation(description: "old key request started")
        let rendered = expectation(description: "new key balance rendered")
        let releaseOld = DispatchSemaphore(value: 0)
        defer { releaseOld.signal() }
        DelayedBalanceURLProtocol.setHandler { request in
            if request.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key" {
                oldStarted.fulfill()
                return .init(data: Data(#"{"balance":"3","quota":{"unit":"USD"}}"#.utf8), statusCode: 200, delayUntil: releaseOld)
            }
            return DelayedBalanceURLProtocol.success(amount: "20")
        }
        let lock = NSLock()
        var snapshots: [Snapshot] = []
        var stored: [(String, Snapshot)] = []
        var notifications: [Snapshot] = []
        var actions = makeActions()
        actions = ProviderRefreshActions(
            currentProvider: actions.currentProvider,
            isActiveClient: actions.isActiveClient,
            render: { snapshot in
                lock.lock(); snapshots.append(snapshot); lock.unlock(); rendered.fulfill()
            },
            storeClientSnapshot: { _, providerID, snapshot in
                lock.lock(); stored.append((providerID, snapshot)); lock.unlock()
            },
            quickSwitchSummaryChanged: { _ in },
            notificationSnapshot: { _, _, snapshot in
                lock.lock(); notifications.append(snapshot); lock.unlock()
            }
        )
        let coordinator = makeCoordinator(
            repository: repository, officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session), actions: actions
        )
        let original = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        coordinator.refreshStandardProvider(current: original, client: .codex, forceBalance: true, switched: false)
        wait(for: [oldStarted], timeout: 2)
        try withDatabase { db in
            try execute(db, sql: "UPDATE providers SET meta=replace(meta, 'fixture-key', 'new-key'), settings_config=replace(settings_config, 'fixture-key', 'new-key') WHERE id='codex-custom'")
        }
        let replacement = try XCTUnwrap(repository.loadCurrent(appType: "codex"))
        XCTAssertNotEqual(replacement.configurationRevision, original.configurationRevision)
        coordinator.refreshStandardProvider(current: replacement, client: .codex, forceBalance: true, switched: false)
        wait(for: [rendered], timeout: 2)
        releaseOld.signal()
        waitForCoordinator(coordinator)
        lock.lock(); let published = snapshots; let cached = stored; let notified = notifications; lock.unlock()
        XCTAssertEqual(published.map(\.amount), [20])
        XCTAssertEqual(cached.map(\.1.amount), [20])
        XCTAssertEqual(notified.map(\.amount), [20])
        XCTAssertEqual(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .defaultValue, client: .codex)["codex-custom"], "$20.00")
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
    }

    func testQuickSwitchSummaryIsClearedWhenConfigurationRevisionChangesAndRefreshFails() throws {
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "3") }
        let changed = DispatchSemaphore(value: 0)
        let summaryCleared = expectation(description: "summary cleared after revision change")
        var summaryNotifications = 0
        let coordinator = makeCoordinator(
            repository: repository, officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session),
            actions: makeActions { _ in
                changed.signal()
                summaryNotifications += 1
                if summaryNotifications == 2 { summaryCleared.fulfill() }
            }
        )
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: ["codex-custom"])
        waitForEvent(changed)
        XCTAssertEqual(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .defaultValue, client: .codex)["codex-custom"], "$3.00")
        try withDatabase { db in
            try execute(db, sql: """
                UPDATE providers SET settings_config='{"api_key":"new-key","base_url":"https://codex.provider.test"}',
                    meta='{"usage_script":{"enabled":true,"accessToken":"new-key","baseUrl":"https://codex.provider.test","code":"url: `{{baseUrl}}/usage`"}}'
                WHERE id='codex-custom'
                """)
        }
        DelayedBalanceURLProtocol.setHandler { _ in
            .init(data: Data(), statusCode: 401)
        }
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: ["codex-custom"], configurationChanged: true)
        wait(for: [summaryCleared], timeout: 2)
        XCTAssertNil(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .defaultValue, client: .codex)["codex-custom"])
    }
}


extension ProviderRefreshCoordinatorTests {
    func testSharedQueryRejectedLateResponseDoesNotPublishOrNotify() throws {
        try withDatabase { db in
            try execute(db, sql: """
                INSERT INTO providers SELECT 'claude-wallet-peer', 'Peer', settings_config, meta,
                    category, website_url, app_type, 0, 2, 2 FROM providers WHERE id='claude-custom'
                """)
        }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: temporaryDirectoryURL.lastPathComponent + ".Wallet"))
        defer { defaults.removePersistentDomain(forName: temporaryDirectoryURL.lastPathComponent + ".Wallet") }
        let oldStarted = DispatchSemaphore(value: 0)
        let releaseOld = DispatchSemaphore(value: 0)
        defer { releaseOld.signal() }
        let counter = IncrementingCounter()
        DelayedBalanceURLProtocol.setHandler { _ in
            switch counter.next() {
            case 1: return DelayedBalanceURLProtocol.success(amount: "3")
            case 2:
                oldStarted.signal()
                return .init(data: Data(#"{"balance":20,"quota":{"unit":"USD"}}"#.utf8), statusCode: 200, delayUntil: releaseOld)
            default: return DelayedBalanceURLProtocol.success(amount: "13")
            }
        }
        let published = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var values: [(String, Snapshot)] = []
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let coordinator = makeCoordinator(repository: repository,
            officialQuotaClient: OfficialQuotaClient(), balanceAPIClient: BalanceAPIClient(session: session),
            balanceProgressStore: ProviderBalanceProgressStore(defaults: defaults),
            queue: DispatchQueue(label: "test.shared-wallet-observations"),
            actions: .init(currentProvider: { _ in nil }, isActiveClient: { _ in false }, render: { _ in },
                storeClientSnapshot: { _, _, _ in }, quickSwitchSummaryChanged: { _ in },
                notificationSnapshot: { _, id, snapshot in
                    lock.lock(); values.append((id, snapshot)); lock.unlock(); published.signal()
                }), now: { clock.now })
        coordinator.refreshQuickSwitchSummaries(force: true, for: .claude, providerIDs: ["claude-custom"])
        waitForEvent(published)
        coordinator.refreshQuickSwitchSummaries(force: true, for: .claude, providerIDs: ["claude-custom"])
        waitForEvent(oldStarted)
        clock.advance(by: 60)
        coordinator.refreshQuickSwitchSummaries(force: true, for: .claude, providerIDs: ["claude-wallet-peer"])
        waitForEvent(published)
        releaseOld.signal()
        waitForCoordinator(coordinator)
        XCTAssertEqual(published.wait(timeout: .now() + 0.2), .timedOut)
        lock.lock(); let snapshots = values; lock.unlock()
        XCTAssertEqual(snapshots.map { $0.0 }, ["claude-custom", "claude-wallet-peer"])
        XCTAssertEqual(snapshots.map { $0.1.amount }, [3, 13])
        XCTAssertNil(snapshots[0].1.balanceRecharge)
        XCTAssertNotNil(snapshots[0].1.balanceProgressContext)
        XCTAssertNotNil(snapshots[0].1.progressPercentage)
        XCTAssertEqual(snapshots[1].1.balanceRecharge?.amountCents, 1000)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)
    }
}


extension ProviderRefreshCoordinatorTests {
    func testCodexSameNameDifferentKeysHaveIndependentHistoryAndNotifications() throws {
        try withDatabase { db in
            try execute(db, sql: """
                INSERT INTO providers SELECT 'codex-wallet-peer', 'Codex Custom', settings_config, replace(meta, 'fixture-key', 'peer-key'),
                    category, website_url, app_type, 0, 2, 2 FROM providers WHERE id='codex-custom'
                """)
        }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: temporaryDirectoryURL.lastPathComponent + ".Wallet"))
        defer { defaults.removePersistentDomain(forName: temporaryDirectoryURL.lastPathComponent + ".Wallet") }
        let oldStarted = DispatchSemaphore(value: 0)
        let releaseOld = DispatchSemaphore(value: 0)
        defer { releaseOld.signal() }
        let counter = IncrementingCounter()
        DelayedBalanceURLProtocol.setHandler { _ in
            switch counter.next() {
            case 1: return DelayedBalanceURLProtocol.success(amount: "3")
            case 2:
                oldStarted.signal()
                return .init(data: Data(#"{"balance":20,"quota":{"unit":"USD"}}"#.utf8), statusCode: 200, delayUntil: releaseOld)
            default: return DelayedBalanceURLProtocol.success(amount: "13")
            }
        }
        let published = DispatchSemaphore(value: 0)
        let lock = NSLock()
        var values: [(String, Snapshot)] = []
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let coordinator = makeCoordinator(repository: repository,
            officialQuotaClient: OfficialQuotaClient(), balanceAPIClient: BalanceAPIClient(session: session),
            balanceProgressStore: ProviderBalanceProgressStore(defaults: defaults),
            queue: DispatchQueue(label: "test.shared-wallet-observations"),
            actions: .init(currentProvider: { _ in nil }, isActiveClient: { _ in false }, render: { _ in },
                storeClientSnapshot: { _, _, _ in }, quickSwitchSummaryChanged: { _ in },
                notificationSnapshot: { _, id, snapshot in
                    lock.lock(); values.append((id, snapshot)); lock.unlock(); published.signal()
                }), now: { clock.now })
        coordinator.refreshStandardProvider(current: try XCTUnwrap(repository.loadCurrent(appType: "codex")),
            client: .codex, forceBalance: true, switched: false)
        waitForEvent(published)
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: ["codex-custom"])
        waitForEvent(oldStarted)
        clock.advance(by: 60)
        let reader = try aggregationFixture(route: "codex-wallet-peer")
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        waitForEvent(published)
        releaseOld.signal()
        waitForEvent(published)
        lock.lock(); let snapshots = values; lock.unlock()
        XCTAssertEqual(snapshots.map { $0.0 }, ["codex-custom", "codex-wallet-peer", "codex-custom"])
        XCTAssertEqual(snapshots.map { $0.1.amount }, [3, 13, 20])
        XCTAssertNil(snapshots[0].1.balanceRecharge)
        XCTAssertNotNil(snapshots[0].1.balanceProgressContext)
        XCTAssertNotNil(snapshots[0].1.progressPercentage)
        XCTAssertNil(snapshots[1].1.balanceRecharge)
        XCTAssertEqual(snapshots[2].1.balanceRecharge?.amountCents, 1700)
        XCTAssertEqual(snapshots[2].1.date, clock.now)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3)
    }
}

extension ProviderRefreshCoordinatorTests {
    func testAggregationSortRepublishesTagsWithinTTLWithoutStartingRequests() throws {
        try withDatabase { db in
            try execute(db, sql: "ALTER TABLE providers ADD COLUMN notes TEXT")
            try execute(db, sql: "UPDATE providers SET notes='Grok' WHERE id='codex-custom'")
            try execute(db, sql: """
                INSERT INTO providers SELECT 'peer', name, settings_config, meta, category, website_url,
                    app_type, 0, 3, 3, 'GPT' FROM providers WHERE id='codex-custom'
                """)
        }
        let reader = try aggregationFixture(members: ["peer"])
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "3.73") }
        let first = expectation(description: "initial fresh notes")
        let reordered = expectation(description: "sort-only publication")
        var initialPublished = false
        var reorderPublished = false
        let coordinator = aggregationCoordinator { displays, _ in
            guard displays.count == 2, displays.allSatisfy({ $0.status == .fresh }) else { return }
            let notes = AggregationWalletPresentation.cards(displays).first?.groupedNotes
            if notes == ["Grok", "GPT"], !initialPublished { initialPublished = true; first.fulfill() }
            if notes == ["GPT", "Grok"], !reorderPublished { reorderPublished = true; reordered.fulfill() }
        }
        defer { coordinator.stopAggregation() }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [first], timeout: 3)
        let requests = DelayedBalanceURLProtocol.requestCount
        XCTAssertEqual(requests, 2)
        try withDatabase { db in try execute(db, sql: "UPDATE providers SET sort_index=0 WHERE id='peer'") }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [reordered], timeout: 3)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, requests)
    }
}

extension ProviderRefreshCoordinatorTests {
    func testTransientAggregationReadFailuresRetainTrustedMembershipAndBlockSwitch() throws {
        try addAggregationMembers(1)
        let reader = try aggregationFixture(members: ["member-0"])
        let validState = try Data(contentsOf: reader.stateURL)
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "3") }
        let ready = expectation(description: "trusted members")
        var latest: [AggregatedProviderDisplay] = []
        var blocked = false
        var announced = false
        let coordinator = aggregationCoordinator { displays, protection in
            latest = displays; blocked = protection
            if displays.count == 2 && displays.allSatisfy({ $0.status == .fresh }) && !announced {
                announced = true; ready.fulfill()
            }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [ready], timeout: 3)
        func verifyUntrusted() {
            let checked = expectation(description: "trusted cache retained")
            coordinator.performAsync {
                XCTAssertTrue(coordinator.refreshAggregation(reader: reader, force: false))
                XCTAssertEqual(latest.count, 2)
                XCTAssertTrue(latest.allSatisfy { $0.snapshot.kind == .balance && $0.snapshot.amount == 3 })
                XCTAssertTrue(blocked)
                checked.fulfill()
            }
            wait(for: [checked], timeout: 3)
        }
        try Data("broken".utf8).write(to: reader.stateURL, options: .atomic)
        verifyUntrusted()
        try validState.write(to: reader.stateURL, options: .atomic)
        try withDatabase { db in
            try execute(db, sql: "BEGIN EXCLUSIVE")
            defer { sqlite3_exec(db, "ROLLBACK", nil, nil, nil) }
            verifyUntrusted()
        }
        try FileManager.default.removeItem(at: reader.stateURL)
        verifyUntrusted()
        try validState.write(to: reader.stateURL, options: .atomic)
        let inactive = try JSONSerialization.data(withJSONObject: ["apps": ["codex": ["mode": "direct"]]])
        try inactive.write(to: reader.stateURL, options: .atomic)
        let exited = expectation(description: "confirmed direct clears aggregation")
        coordinator.performAsync {
            XCTAssertFalse(coordinator.refreshAggregation(reader: reader, force: false))
            XCTAssertTrue(latest.isEmpty)
            XCTAssertFalse(blocked)
            exited.fulfill()
        }
        wait(for: [exited], timeout: 3)
        coordinator.stopAggregation()
    }

    func testConfirmedMissingAggregationStateExitsAfterAbsenceWindow() throws {
        try addAggregationMembers(1)
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let url = temporaryDirectoryURL.appendingPathComponent("live-state.json")
        try JSONSerialization.data(withJSONObject: ["apps": ["codex": ["mode": "proxy", "attached": true,
            "proxy_route": "codex-custom", "stack": ["enabled": true, "members": ["member-0"]]]]]).write(to: url, options: .atomic)
        let reader = CCSwitchAggregationRepository(repository: repository, stateURL: url, isRunning: { true }, now: { clock.now })
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "3") }
        let ready = expectation(description: "trusted members")
        var latest: [AggregatedProviderDisplay] = []
        var blocked = false
        var announced = false
        let coordinator = aggregationCoordinator { displays, protection in
            latest = displays; blocked = protection
            if displays.count == 2 && displays.allSatisfy({ $0.status == .fresh }) && !announced {
                announced = true; ready.fulfill()
            }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [ready], timeout: 3)
        try FileManager.default.removeItem(at: url)
        let missing = expectation(description: "transient missing retains members")
        coordinator.performAsync {
            XCTAssertTrue(coordinator.refreshAggregation(reader: reader, force: false))
            XCTAssertEqual(latest.count, 2)
            XCTAssertTrue(blocked)
            missing.fulfill()
        }
        wait(for: [missing], timeout: 3)
        clock.advance(by: CCSwitchAggregationRepository.confirmedAbsenceInterval)
        let exited = expectation(description: "confirmed absence clears aggregation")
        coordinator.performAsync {
            XCTAssertFalse(coordinator.refreshAggregation(reader: reader, force: false))
            XCTAssertTrue(latest.isEmpty)
            XCTAssertTrue(blocked)
            exited.fulfill()
        }
        wait(for: [exited], timeout: 3)
        coordinator.stopAggregation()
    }

    func testQuickSwitchSummarySameProviderIDIsIsolatedByClient() throws {
        try withDatabase { db in
            try execute(db, sql: "UPDATE providers SET id='codex-custom' WHERE id='claude-custom' AND app_type='claude'")
        }
        DelayedBalanceURLProtocol.setHandler { request in
            DelayedBalanceURLProtocol.success(amount: request.url?.host == "claude.provider.test" ? "3" : "13")
        }
        let changed = expectation(description: "both independent summaries")
        changed.expectedFulfillmentCount = 2
        let actions = makeActions { _ in changed.fulfill() }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(),
            balanceAPIClient: BalanceAPIClient(session: session), actions: actions)
        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex, providerIDs: ["codex-custom"])
        coordinator.refreshQuickSwitchSummaries(force: true, for: .claude, providerIDs: ["codex-custom"])
        wait(for: [changed], timeout: 3)
        XCTAssertEqual(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .defaultValue, client: .codex)["codex-custom"], "$13.00")
        XCTAssertEqual(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .defaultValue, client: .claude)["codex-custom"], "$3.00")
    }
}

extension ProviderRefreshCoordinatorTests {
    func testLegacyMissingStateDoesNotDisableDirectQuickSwitch() throws {
        try withDatabase { db in
            try execute(db, sql: "UPDATE proxy_config SET enabled = 0, live_takeover_active = 0 WHERE app_type = 'codex'")
        }
        let reader = CCSwitchAggregationRepository(repository: repository,
            read: { _ in throw CocoaError(.fileReadNoSuchFile) })
        let checked = expectation(description: "legacy direct fallback")
        var blocked = true
        let coordinator = aggregationCoordinator { displays, protection in
            XCTAssertTrue(displays.isEmpty)
            blocked = protection
        }
        coordinator.performAsync {
            XCTAssertFalse(coordinator.refreshAggregation(reader: reader, force: false))
            XCTAssertFalse(blocked)
            checked.fulfill()
        }
        wait(for: [checked], timeout: 2)
        coordinator.stopAggregation()
    }
}

extension ProviderRefreshCoordinatorTests {
    func testUntrustedAggregationRetriesAndRecoversAfterAtomicReplacement() throws {
        try addAggregationMembers(1)
        let reader = try aggregationFixture(members: ["member-0"])
        let valid = try Data(contentsOf: reader.stateURL)
        let initial = expectation(description: "initial trusted aggregation")
        let recovered = expectation(description: "retry recovered without manual refresh")
        var phase = 0
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "3") }
        let coordinator = aggregationCoordinator { displays, blocked in
            XCTAssertEqual(displays.count, 2)
            XCTAssertTrue(blocked)
            if displays.allSatisfy({ $0.status == .fresh }) {
                if phase == 0 { phase = 1; initial.fulfill() }
                else if phase == 2 { phase = 3; recovered.fulfill() }
            }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [initial], timeout: 3)
        coordinator.performAsync {
            do {
                try Data("incomplete".utf8).write(to: reader.stateURL, options: .atomic)
                XCTAssertTrue(coordinator.refreshAggregation(reader: reader, force: false))
                phase = 2
                try valid.write(to: reader.stateURL, options: .atomic)
            } catch { XCTFail("fixture replacement failed") }
        }
        wait(for: [recovered], timeout: 4)
        coordinator.stopAggregation()
    }
}

// MARK: - PR #508 review regressions

private final class AtomicFlag {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
    func clear() { lock.lock(); value = false; lock.unlock() }
}

extension ProviderRefreshCoordinatorTests {
    private static let claudeUsageB = Data(#"{"five_hour":{"utilization":90,"resets_at":"2099-01-01T05:00:00Z"},"seven_day":{"utilization":95,"resets_at":"2099-01-07T00:00:00Z"}}"#.utf8)

    private func preferences(interval: TimeInterval) -> AppPreferences {
        let suite = "PR508.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.officialUsageRefreshInterval = interval
        return preferences
    }

    private static let claudeLowUsage = Data(#"{"five_hour":{"utilization":82,"resets_at":"2099-01-01T05:00:00Z"},"seven_day":{"utilization":10,"resets_at":"2099-01-07T00:00:00Z"}}"#.utf8)

    /// Wires a real notification coordinator exactly like the app composition.
    private func notificationHarness(providerID: String, agent: BalanceNotificationAgent = .claude) -> (BalanceNotificationCoordinator, FakeBalanceNotificationClient, () -> Void) {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suite = "PR508.Notifications.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let notifications = BalanceNotificationCoordinator(defaults: defaults, client: client)
        let enable = {
            notifications.setGlobalEnabled(true)
            notifications.setAgentEnabled(true, agent: agent)
            notifications.setProviderEnabled(true, agent: agent, providerID: providerID)
        }
        return (notifications, client, enable)
    }

    private func wire(_ actions: inout ProviderRefreshActions, to notifications: BalanceNotificationCoordinator) {
        actions.notificationSnapshot = { client, providerID, snapshot in
            notifications.process(snapshot: snapshot, agent: client == .claude ? .claude : .gpt, providerID: providerID)
        }
        actions.notificationSamplesInvalidated = { client, ids, _ in
            notifications.invalidateCurrentSamples(agent: client == .claude ? .claude : .gpt, providerIDs: ids)
        }
        actions.notificationAccountScopeChanged = { client, scope in
            notifications.setCurrentAccountScope(scope, agent: client == .claude ? .claude : .gpt)
        }
    }

    func testQuickSwitchDoesNotReloadLargeProviderListOnEveryThreeSecondPoll() throws {
        for index in 0..<250 {
            try withDatabase { db in
                try execute(db, sql: """
                    INSERT INTO providers VALUES (
                        'codex-bench-\(index)', 'Benchmark \(index)',
                        '{"api_key":"fixture-key","base_url":"https://provider.example"}',
                        '{"usage_script":{"enabled":true,"baseUrl":"https://provider.example","code":"url: `{{baseUrl}}/usage`"}}',
                        'custom', 'https://provider.example', 'codex', 0, \(index + 10), \(index + 10)
                    )
                    """)
            }
        }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let readsLock = NSLock()
        var reads = 0
        repository.loadSummarySourcesObserver = { _ in readsLock.lock(); reads += 1; readsLock.unlock() }
        defer { repository.loadSummarySourcesObserver = nil }
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "10.00") }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(session: session),
            actions: makeActions(), now: { clock.now })

        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex, providerIDs: ["codex-custom"])
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline, DelayedBalanceURLProtocol.requestCount == 0 { Thread.sleep(forTimeInterval: 0.005) }
        waitForCoordinator(coordinator)
        XCTAssertEqual(repository.loadSummarySources(appType: "codex").count, 252)
        readsLock.lock(); let initialReads = reads; readsLock.unlock()
        XCTAssertGreaterThan(initialReads, 0)

        for _ in 0..<19 {
            clock.advance(by: 3)
            coordinator.refreshQuickSwitchSummaries(force: false, for: .codex, providerIDs: ["codex-custom"])
            waitForCoordinator(coordinator)
        }
        readsLock.lock(); XCTAssertEqual(reads, initialReads, "60 seconds of timer polls must not reload all 252 provider configurations"); readsLock.unlock()

        clock.advance(by: 3)
        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex, providerIDs: ["codex-custom"])
        waitForCoordinator(coordinator)
        readsLock.lock(); XCTAssertGreaterThan(reads, initialReads); readsLock.unlock()
    }

    func testConcurrentSummaryCompletionsReadOnlyTheirOwnProviderRows() throws {
        try withDatabase { db in
            for index in 0..<250 {
                try execute(db, sql: """
                    INSERT INTO providers VALUES (
                        'codex-bench-\(index)', 'Benchmark \(index)',
                        '{"api_key":"fixture-key","base_url":"https://provider.example"}',
                        '{"usage_script":{"enabled":true,"baseUrl":"https://provider.example","code":"url: `{{baseUrl}}/usage`"}}',
                        'custom', 'https://provider.example', 'codex', 0, \(index + 10), \(index + 10)
                    )
                    """)
            }
        }
        let sources = repository.loadSummarySources(appType: "codex")
        XCTAssertTrue(sources.contains(where: \.isOfficial), "the official callback path must be covered too")
        let readsLock = NSLock()
        var fullReads = 0
        var rowReads: [[String]] = []
        repository.loadSummarySourcesObserver = { ids in
            readsLock.lock(); defer { readsLock.unlock() }
            if let ids { rowReads.append(ids) } else { fullReads += 1 }
        }
        defer { repository.loadSummarySourcesObserver = nil }
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "10.00") }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: "fixture")),
            balanceAPIClient: BalanceAPIClient(session: session), actions: makeActions())

        coordinator.refreshQuickSwitchSummaries(force: true, for: .codex)
        let deadline = Date().addingTimeInterval(10)
        while Date() < deadline {
            readsLock.lock(); let done = rowReads.count >= sources.count; readsLock.unlock()
            if done { break }
            Thread.sleep(forTimeInterval: 0.01)
        }
        waitForCoordinator(coordinator)

        readsLock.lock(); defer { readsLock.unlock() }
        XCTAssertEqual(fullReads, 1, "only the refresh itself may read the whole provider list")
        XCTAssertEqual(rowReads.count, sources.count, "each completion verifies exactly its own row")
        XCTAssertTrue(rowReads.allSatisfy { $0.count == 1 })
        XCTAssertEqual(Set(rowReads.map { $0[0] }), Set(sources.map(\.id)))
    }

    func testQuickSwitchPollsSkipAggregationMembersAndScriptlessAPIProvidersUntilTTL() throws {
        try addAggregationMembers(1)
        try withDatabase { db in
            try execute(db, sql: """
                INSERT INTO providers VALUES (
                    'codex-no-script', 'No Script', '{"api_key":"fixture-key","base_url":"https://provider.example"}',
                    '{}', 'custom', 'https://provider.example', 'codex', 0, 20, 20
                )
                """)
            try execute(db, sql: "INSERT INTO providers SELECT 'codex-direct', 'Codex Direct', settings_config, meta, category, website_url, app_type, 0, 21, 21 FROM providers WHERE id='codex-custom'")
            // Official completions reread providers; this test isolates API members.
            try execute(db, sql: "DELETE FROM providers WHERE app_type = 'codex' AND category = 'official'")
        }
        let reader = try aggregationFixture(members: ["member-0"])
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let readsLock = NSLock()
        var reads = 0
        DelayedBalanceURLProtocol.setHandler { _ in DelayedBalanceURLProtocol.success(amount: "10.00") }
        let aggregated = expectation(description: "aggregation member fresh")
        let direct = expectation(description: "direct API summary delivered")
        direct.assertForOverFulfill = false
        var aggregatedDelivered = false
        var actions = makeActions()
        actions.aggregationChanged = { displays, _ in
            guard !aggregatedDelivered, displays.contains(where: { $0.status == .fresh }) else { return }
            aggregatedDelivered = true
            aggregated.fulfill()
        }
        actions.notificationSnapshot = { _, providerID, _ in
            if providerID == "codex-direct" { direct.fulfill() }
        }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: "fixture")),
            balanceAPIClient: BalanceAPIClient(session: session), actions: actions, now: { clock.now })
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: true) }
        wait(for: [aggregated], timeout: 3)
        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        wait(for: [direct], timeout: 3)
        waitForCoordinator(coordinator)
        repository.loadSummarySourcesObserver = { _ in readsLock.lock(); reads += 1; readsLock.unlock() }
        defer { repository.loadSummarySourcesObserver = nil }

        for _ in 0..<19 {
            clock.advance(by: 3)
            coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
            waitForCoordinator(coordinator)
        }
        readsLock.lock(); XCTAssertEqual(reads, 0, "aggregation members and providers without a script must not force a reload on every poll"); readsLock.unlock()

        clock.advance(by: 3)
        coordinator.refreshQuickSwitchSummaries(force: false, for: .codex)
        waitForCoordinator(coordinator)
        readsLock.lock(); XCTAssertGreaterThan(reads, 0, "the shared 60-second API TTL still reloads"); readsLock.unlock()
    }

    func testManualQuickSwitchRefreshHonorsCodexOfficialIntervalButStillRefreshesAPIBalances() throws {
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let lock = NSLock()
        var officialRequests = 0
        var balanceRequests = 0
        DelayedBalanceURLProtocol.setHandler { request in
            lock.lock(); defer { lock.unlock() }
            if request.url?.host == "chatgpt.com" {
                officialRequests += 1
                return .init(data: Data("{}".utf8), statusCode: 200)
            }
            balanceRequests += 1
            return DelayedBalanceURLProtocol.success(amount: "\(balanceRequests)")
        }
        let coordinator = makeCoordinator(repository: repository,
            officialQuotaClient: OfficialQuotaClient(session: session,
                credentialReader: FixtureCredentialReader(codexToken: "fixture"),
                parser: IncrementingOfficialQuotaParser(counter: IncrementingCounter())),
            balanceAPIClient: BalanceAPIClient(session: session),
            actions: makeActions(), refreshPreferences: preferences(interval: 60), now: { clock.now })
        func manualRefresh(expectedTransport: Int) {
            coordinator.refreshQuickSwitchSummaries(force: true, for: .codex)
            waitForCoordinator(coordinator)
            let deadline = Date().addingTimeInterval(3)
            while Date() < deadline, DelayedBalanceURLProtocol.requestCount < expectedTransport {
                Thread.sleep(forTimeInterval: 0.005)
            }
            XCTAssertTrue(DelayedBalanceURLProtocol.waitUntilIdle())
            waitForCoordinator(coordinator)
        }

        manualRefresh(expectedTransport: 2)
        clock.advance(by: 10)
        manualRefresh(expectedTransport: 3)
        clock.advance(by: 49)                       // t = 59
        manualRefresh(expectedTransport: 4)
        lock.lock()
        XCTAssertEqual(officialRequests, 1, "repeated manual refresh must not bypass the official interval")
        XCTAssertEqual(balanceRequests, 3, "manual refresh still refreshes API balances immediately")
        lock.unlock()
        clock.advance(by: 1)                        // t = 60
        manualRefresh(expectedTransport: 6)
        lock.lock(); XCTAssertEqual(officialRequests, 2); lock.unlock()
    }
}

// MARK: - PR #508 second review regressions

extension ProviderRefreshCoordinatorTests {
    private static let claudeUsageC = Data(#"{"five_hour":{"utilization":50,"resets_at":"2099-01-01T05:00:00Z"},"seven_day":{"utilization":60,"resets_at":"2099-01-07T00:00:00Z"}}"#.utf8)

    private func claudeSummaryText(_ coordinator: ProviderRefreshCoordinator, providerID: String) -> String? {
        coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour, client: .claude)[providerID]
    }

}

// MARK: - INT-1: Claude official path on the quota modules

extension TestClock: SchedulerClock {}

/// Lets a test switch the Claude token (Keychain) independently of the account file.
private final class SwitchableClaudeReader: OfficialQuotaCredentialReading {
    private let lock = NSLock()
    private var token: String?
    init(token: String?) { self.token = token }
    func set(_ value: String?) { lock.lock(); token = value; lock.unlock() }
    func codexAccessToken() -> String? { nil }
    func codexAccountProfile() -> CodexAccountProfile? { nil }
    func claudeAccessToken() -> String? { lock.lock(); defer { lock.unlock() }; return token }
}

/// One account file plus the pipeline that watches it.
private final class ClaudePipelineHarness {
    let pipeline: ClaudeQuotaPipeline
    let identity: ClaudeAccountIdentityProvider
    let directory: URL

    init(directory: URL, pipeline: ClaudeQuotaPipeline, identity: ClaudeAccountIdentityProvider) {
        self.directory = directory
        self.pipeline = pipeline
        self.identity = identity
    }

    var configurationURL: URL { directory.appendingPathComponent("claude.json") }

    func writeAccount(_ uuid: String, email: String) throws {
        let object = ["oauthAccount": ["accountUuid": uuid, "emailAddress": email, "organizationUuid": "org"]]
        try JSONSerialization.data(withJSONObject: object).write(to: configurationURL, options: .atomic)
    }

    /// Account switches reach the pipeline through file events; wait for the epoch bump.
    func waitForEpoch(after epoch: AccountEpoch, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while identity.accountEpoch == epoch, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertNotEqual(identity.accountEpoch, epoch, "account change was not observed", file: file, line: line)
    }
}

extension ProviderRefreshCoordinatorTests {
    private func makeClaudeHarness(
        official: OfficialQuotaClient, clock: TestClock, accountUUID: String? = "account-a", email: String = "a@example.com"
    ) throws -> ClaudePipelineHarness {
        let directory = temporaryDirectoryURL.appendingPathComponent("claude-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let identityQueue = DispatchQueue(label: "test.claude.identity")
        let identity = ClaudeAccountIdentityProvider(
            configurationURL: directory.appendingPathComponent("claude.json"),
            workQueue: identityQueue, coalescingInterval: 0.02, now: { clock.now })
        var configuration = FetchSchedulerConfiguration.claudeV1
        configuration.coalescingWindow = 0.02
        let pipeline = ClaudeQuotaPipeline(
            client: official, identity: identity, identityQueue: identityQueue,
            stateDirectory: directory.appendingPathComponent("state", isDirectory: true),
            schedulerClock: clock, schedulerConfiguration: configuration, now: { clock.now })
        let harness = ClaudePipelineHarness(directory: directory, pipeline: pipeline, identity: identity)
        if let accountUUID { try harness.writeAccount(accountUUID, email: email) }
        return harness
    }

    private func claudeActions(
        activeClaude: Bool = true,
        render: @escaping (Snapshot) -> Void
    ) -> ProviderRefreshActions {
        ProviderRefreshActions(
            currentProvider: { [repository] in repository?.loadCurrent(appType: $0.appType) },
            isActiveClient: { $0 == .claude && activeClaude }, render: render,
            storeClientSnapshot: { _, _, _ in }, quickSwitchSummaryChanged: { _ in })
    }

    /// Requests reach transport after the scheduler's short coalescing window.
    private func waitForRequestCount(_ count: Int, file: StaticString = #filePath, line: UInt = #line) {
        let deadline = Date().addingTimeInterval(3)
        while DelayedBalanceURLProtocol.requestCount < count, Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, count, file: file, line: line)
    }

    /// For "no request happens" assertions: outlast the coalescing window first.
    private func settleQuietly(_ coordinator: ProviderRefreshCoordinator, _ harness: ClaudePipelineHarness) {
        settle(coordinator, harness)
        Thread.sleep(forTimeInterval: 0.2)
        settle(coordinator, harness)
    }

    private func waitUntil(_ description: String, file: StaticString = #filePath, line: UInt = #line, _ condition: () -> Bool) {
        let deadline = Date().addingTimeInterval(3)
        while !condition(), Date() < deadline { Thread.sleep(forTimeInterval: 0.01) }
        XCTAssertTrue(condition(), "timed out waiting: \(description)", file: file, line: line)
    }

    private func settle(_ coordinator: ProviderRefreshCoordinator, _ harness: ClaudePipelineHarness) {
        harness.pipeline.waitUntilIdle()
        waitForCoordinator(coordinator)
        let drained = expectation(description: "main queue drained")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 2)
    }

    private static let claudeFallback = Data(#"{"five_hour":{"utilization":23,"resets_at":"2099-01-01T05:00:00Z"},"seven_day":{"utilization":41,"resets_at":"2099-01-07T00:00:00Z"}}"#.utf8)

    func testClaudeStandardRefreshRendersMergedWindowsWithStatusSlotAndHonorsCadence() throws {
        let current = try useClaudeOfficialProvider()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        DelayedBalanceURLProtocol.setHandler { request in
            XCTAssertEqual(request.url?.path, "/api/oauth/usage")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer claude-fixture")
            XCTAssertEqual(request.value(forHTTPHeaderField: "anthropic-beta"), "oauth-2025-04-20")
            return .init(data: Self.claudeUsage, statusCode: 200)
        }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "claude-fixture"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let start = clock.now
        let rendered = (0..<2).map { expectation(description: "Claude quota publication \($0)") }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: claudeActions { snapshot in
                XCTAssertEqual(snapshot.kind, .official)
                XCTAssertEqual(snapshot.provider, "Claude Official")
                XCTAssertEqual(snapshot.officialQuotaWindows.map(\.remaining), [77, 59])
                XCTAssertTrue(snapshot.officialQuotaWindows.allSatisfy { $0.resetAt != nil })
                XCTAssertEqual(snapshot.resetForecast, .unavailable, "Claude never inherits Codex reset forecasts")
                XCTAssertNil(snapshot.bankedReset)
                XCTAssertNotNil(snapshot.notificationAccountScope)
                // The slot shows "refreshing" while a read is in flight and the read time afterwards.
                if snapshot.quotaStatus == .realtime(.oauthAPI, at: start) { rendered[0].fulfill() }
                if snapshot.quotaStatus == .realtime(.oauthAPI, at: start.addingTimeInterval(300)) { rendered[1].fulfill() }
            }, claudeQuota: harness.pipeline, now: { clock.now })
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        wait(for: [rendered[0]], timeout: 3)

        clock.advance(by: 299)
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        settleQuietly(coordinator, harness)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1, "the calibration interval is five minutes")
        clock.advance(by: 1)
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        wait(for: [rendered[1]], timeout: 3)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2)
    }

    /// Issue #584: the Claude official snapshot carries account-scoped
    /// prediction contexts equivalent to Codex. The shared journal advances
    /// with a new cycle, suppresses a same-cycle refill, and never reuses
    /// another account's basis.
    func testClaudeOfficialSnapshotCarriesAccountScopedPredictionContexts() throws {
        let current = try useClaudeOfficialProvider()
        let base = Date(timeIntervalSince1970: 1_700_000_000)
        let clock = TestClock(date: base)
        let formatter = ISO8601DateFormatter()
        func usage(fiveUtilization: Int, fiveReset: Date, sevenUtilization: Int, sevenReset: Date) throws -> Data {
            let object: [String: Any] = [
                "five_hour": ["utilization": fiveUtilization, "resets_at": formatter.string(from: fiveReset)],
                "seven_day": ["utilization": sevenUtilization, "resets_at": formatter.string(from: sevenReset)],
                // A non-standard sibling window must never become a prediction basis.
                "seven_day_sonnet": ["utilization": 10, "resets_at": formatter.string(from: sevenReset)]
            ]
            return try JSONSerialization.data(withJSONObject: object)
        }
        var reply = try usage(fiveUtilization: 60, fiveReset: base.addingTimeInterval(9_000),
            sevenUtilization: 41, sevenReset: base.addingTimeInterval(302_400))
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: reply, statusCode: 200) }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "claude-fixture"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        // The prediction journal is durable and keyed by the fixture account's
        // stable ID, so it must not be shared with the standard defaults: an
        // earlier Claude sample written with the real clock (or by a previous
        // run) leaves a `lastSampleAt` ahead of this test clock and the store
        // then refuses every sample, which reads as "no contexts".
        let defaultsSuite = "ClaudePredictionContexts.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsSuite))
        defer { defaults.removePersistentDomain(forName: defaultsSuite) }
        let initialPublication = expectation(description: "initial Claude contexts")
        let nextCyclePublication = expectation(description: "next-cycle Claude contexts")
        let switchedAccountPublication = expectation(description: "switched-account Claude contexts")
        var snapshots: [Snapshot] = []
        var step = 1
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            codexResetObservationStore: CodexResetObservationStore(defaults: defaults),
            actions: claudeActions { snapshot in
                guard snapshot.kind == .official else { return }
                snapshots.append(snapshot)
                let fiveHourRemaining = snapshot.officialQuotaWindows.first { $0.kind == .fiveHour }?.remaining
                switch step {
                case 1:
                    if snapshot.quotaPredictionAccountKey == "a@example.com", fiveHourRemaining == 40 {
                        step = 2
                        initialPublication.fulfill()
                    }
                case 2:
                    if snapshot.quotaPredictionAccountKey == "a@example.com", fiveHourRemaining == 90 {
                        step = 3
                        nextCyclePublication.fulfill()
                    }
                default:
                    if snapshot.quotaPredictionAccountKey == "a@example.com",
                       fiveHourRemaining == 95 {
                        switchedAccountPublication.fulfill()
                    }
                }
            }, claudeQuota: harness.pipeline, now: { clock.now })

        func fiveHourWindow(of snapshot: Snapshot) throws -> OfficialQuotaWindow {
            try XCTUnwrap(snapshot.officialQuotaWindows.first { $0.kind == .fiveHour })
        }
        func sevenDayWindow(of snapshot: Snapshot) throws -> OfficialQuotaWindow {
            try XCTUnwrap(snapshot.officialQuotaWindows.first { $0.kind == .sevenDay })
        }

        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        wait(for: [initialPublication], timeout: 3)
        settle(coordinator, harness)
        let initial = try XCTUnwrap(snapshots.last { $0.quotaPredictionAccountKey == "a@example.com" })
        let kinds = Set(initial.quotaPredictionContexts.map { $0.cycle.kind })
        XCTAssertEqual(kinds, [.fiveHour, .sevenDay], "only the two standard windows become prediction bases")
        let initialFiveHour = try XCTUnwrap(initial.quotaPredictionContexts.first { $0.cycle.kind == .fiveHour })
        XCTAssertEqual(initialFiveHour.inferredCycleStart, base.addingTimeInterval(-9_000))
        let initialSevenDay = try XCTUnwrap(initial.quotaPredictionContexts.first { $0.cycle.kind == .sevenDay })
        XCTAssertEqual(initialSevenDay.inferredCycleStart, base.addingTimeInterval(-302_400))
        guard case .runsOut(let seconds)? = OfficialQuotaUsagePrediction.make(
            for: try fiveHourWindow(of: initial), cycleStart: initialFiveHour.inferredCycleStart, now: clock.now) else {
            return XCTFail("the five-hour window must qualify for an exhaustion estimate")
        }
        XCTAssertEqual(seconds, 6_000, accuracy: 0.001)
        XCTAssertEqual(OfficialQuotaUsagePrediction.make(
            for: try sevenDayWindow(of: initial), cycleStart: initialSevenDay.inferredCycleStart, now: clock.now), .lastsUntilReset)

        clock.advance(by: 10_000)
        reply = try usage(fiveUtilization: 10, fiveReset: base.addingTimeInterval(27_000),
            sevenUtilization: 30, sevenReset: base.addingTimeInterval(302_400))
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        wait(for: [nextCyclePublication], timeout: 3)
        settle(coordinator, harness)
        let nextCycle = try XCTUnwrap(snapshots.last {
            $0.quotaPredictionAccountKey == "a@example.com"
                && $0.officialQuotaWindows.first { $0.kind == .fiveHour }?.remaining == 90
        })
        let advancedFiveHour = try XCTUnwrap(nextCycle.quotaPredictionContexts.first { $0.cycle.kind == .fiveHour })
        XCTAssertEqual(advancedFiveHour.inferredCycleStart, base.addingTimeInterval(9_000),
            "a rolled-over cycle starts a fresh basis; the old one is never reused")
        XCTAssertNil(nextCycle.quotaPredictionContexts.first { $0.cycle.kind == .sevenDay }?.inferredCycleStart,
            "a refill inside the same seven-day cycle suppresses its basis")
        guard case .runsOut(let advancedSeconds)? = OfficialQuotaUsagePrediction.make(
            for: try fiveHourWindow(of: nextCycle), cycleStart: advancedFiveHour.inferredCycleStart, now: clock.now) else {
            return XCTFail("the new five-hour cycle must qualify for an exhaustion estimate")
        }
        XCTAssertEqual(advancedSeconds, 9_000, accuracy: 0.001)

        // PR #587 review: two Claude accounts sharing one email but not an
        // account UUID are different accounts. Same reset cycle, higher
        // remaining — an email-keyed journal would misread this as a refill.
        let epochBeforeSwitch = harness.identity.accountEpoch
        reply = try usage(fiveUtilization: 5, fiveReset: base.addingTimeInterval(27_000),
            sevenUtilization: 35, sevenReset: base.addingTimeInterval(302_400))
        clock.advance(by: 180) // one request token refills
        try harness.writeAccount("account-b", email: "a@example.com")
        harness.waitForEpoch(after: epochBeforeSwitch)
        wait(for: [switchedAccountPublication], timeout: 3)
        settle(coordinator, harness)
        let switched = try XCTUnwrap(snapshots.last {
            $0.quotaPredictionAccountKey == "a@example.com"
                && $0.officialQuotaWindows.first { $0.kind == .fiveHour }?.remaining == 95
        })
        XCTAssertEqual(switched.quotaPredictionAccountKey, "a@example.com",
            "the menu key stays email-based across the same-email switch")
        let switchedFiveHour = try XCTUnwrap(switched.quotaPredictionContexts.first { $0.cycle.kind == .fiveHour })
        XCTAssertEqual(switchedFiveHour.inferredCycleStart, base.addingTimeInterval(9_000),
            "same-email accounts keep separate journals; the prior account's 90% baseline never suppresses this 95% reading as a refill")
    }

    func testClaudeStandardSummaryAndActivityBurstShareOneScheduledRequest() throws {
        let current = try useClaudeOfficialProvider()
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: Self.claudeUsage, statusCode: 200) }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "fixture"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let first = expectation(description: "initial quota")
        var rendered = 0
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: claudeActions { snapshot in
                XCTAssertEqual(snapshot.kind, .official, "a burst must not replace success with an error")
                rendered += 1
                first.fulfill()
            }, claudeQuota: harness.pipeline, now: { clock.now })
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: true, switched: true)
        coordinator.refreshQuickSwitchSummaries(force: true, for: .claude)
        coordinator.prefetchCurrentBalance(for: .claude)
        wait(for: [first], timeout: 3)
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: true, switched: false)
        coordinator.refreshQuickSwitchSummaries(force: true, for: .claude)
        settleQuietly(coordinator, harness)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        XCTAssertEqual(rendered, 1)
        XCTAssertFalse(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour, client: .claude).isEmpty)
    }

    func testInactiveClaudePrefetchStoresSnapshotAndNotifiesOncePerProvider() throws {
        _ = try useClaudeOfficialProvider()
        try withDatabase { database in
            try execute(database, sql: "UPDATE providers SET name = 'Work Claude' WHERE app_type = 'claude' AND is_current = 1")
        }
        let current = try XCTUnwrap(repository.loadCurrent(appType: "claude"))
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: Self.claudeUsage, statusCode: 200) }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "claude-fixture"))
        let harness = try makeClaudeHarness(official: official, clock: TestClock(date: Date()))
        let stored = expectation(description: "inactive Claude quota cached")
        let notified = expectation(description: "adapter notified")
        var actions = ProviderRefreshActions(
            currentProvider: { [repository] in repository?.loadCurrent(appType: $0.appType) },
            isActiveClient: { $0 == .codex },
            render: { _ in XCTFail("inactive Claude must not replace active Codex") },
            storeClientSnapshot: { client, id, snapshot in
                XCTAssertEqual(client, .claude)
                XCTAssertEqual(id, current.id)
                XCTAssertEqual(snapshot.officialQuotaWindows.map(\.remaining), [77, 59])
                stored.fulfill()
            }, quickSwitchSummaryChanged: { _ in })
        actions.notificationSnapshot = { client, id, snapshot in
            XCTAssertEqual(client, .claude)
            XCTAssertEqual(id, current.id)
            XCTAssertEqual(snapshot.provider, "Work Claude")
            XCTAssertEqual(snapshot.officialQuotaWindows.map(\.remaining), [77, 59])
            notified.fulfill()
        }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: actions, claudeQuota: harness.pipeline)
        coordinator.prefetchCurrentBalance(for: .claude)
        wait(for: [stored, notified], timeout: 3)
        settle(coordinator, harness)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1)
        XCTAssertFalse(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour, client: .claude).isEmpty)
        XCTAssertTrue(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour, client: .codex).isEmpty)
    }

    /// At launch Codex can be active while Claude readings already arrive. The Provider that
    /// becomes known later still needs the newest one, without waiting for another reading.
    func testClaudeReadingBeforeItsProviderIsKnownReachesNotificationsLaterExactlyOnce() throws {
        _ = try useClaudeOfficialProvider()
        try withDatabase { database in
            try execute(database, sql: """
                UPDATE providers SET name = 'Work Claude' WHERE app_type = 'claude' AND is_current = 1;
                INSERT INTO providers VALUES ('claude-peer', 'Personal Claude', '{}', '{}', 'official', NULL, 'claude', 0, 2, 2);
                """)
        }
        let current = try XCTUnwrap(repository.loadCurrent(appType: "claude"))
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        // A per-model window must not keep the shared ones from being caught up.
        let usage = Data(#"{"five_hour":{"utilization":23,"resets_at":"2099-01-01T05:00:00Z"},"seven_day":{"utilization":41,"resets_at":"2099-01-07T00:00:00Z"},"seven_day_opus":{"utilization":12,"resets_at":"2099-01-07T00:00:00Z"}}"#.utf8)
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: usage, statusCode: 200) }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "claude-fixture"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let lock = NSLock()
        var delivered: [(id: String, name: String, remaining: [Double])] = []
        var actions = claudeActions { _ in }
        actions.notificationSnapshot = { _, id, snapshot in
            lock.withLock { delivered.append((id, snapshot.provider, snapshot.officialQuotaWindows.filter { $0.kind != .other }.map(\.remaining))) }
        }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: actions, claudeQuota: harness.pipeline, now: { clock.now })

        harness.pipeline.start()
        harness.pipeline.setDemand(true)
        harness.pipeline.requestFetch(reason: .initial)
        waitUntil("the reading arrived") { harness.pipeline.latestState?.windows.isEmpty == false }
        settle(coordinator, harness)
        XCTAssertTrue(lock.withLock { delivered.isEmpty }, "no Claude Provider is known yet")

        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: true)
        settleQuietly(coordinator, harness)
        XCTAssertEqual(lock.withLock { delivered.map(\.id) }, [current.id])
        XCTAssertEqual(lock.withLock { delivered.first?.name }, "Work Claude")
        XCTAssertEqual(lock.withLock { delivered.first?.remaining }, [77, 59])
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1, "catching up never sends a request")

        coordinator.refreshQuickSwitchSummaries(force: false, for: .claude)
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        settleQuietly(coordinator, harness)
        XCTAssertEqual(lock.withLock { delivered.map(\.id) }, [current.id, "claude-peer"])
        XCTAssertEqual(lock.withLock { delivered.map(\.name) }, ["Work Claude", "Personal Claude"])
        XCTAssertEqual(lock.withLock { delivered.last?.remaining }, [77, 59])
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 1, "both providers share the same reading")
    }

    /// A reading of the previous account must not reach a Provider that appears after the switch.
    func testClaudeReadingOfAnotherAccountIsNeverCaughtUp() throws {
        let current = try useClaudeOfficialProvider()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let accountBUnavailable = AtomicFlag()
        DelayedBalanceURLProtocol.setHandler { _ in
            accountBUnavailable.isSet ? .init(data: Data(), statusCode: 429) : .init(data: Self.claudeUsage, statusCode: 200)
        }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "claude-fixture"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let delivered = AtomicFlag()
        var actions = claudeActions { _ in }
        actions.notificationSnapshot = { _, _, _ in delivered.set() }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: actions, claudeQuota: harness.pipeline, now: { clock.now })
        harness.pipeline.start()
        harness.pipeline.setDemand(true)
        harness.pipeline.requestFetch(reason: .initial)
        waitUntil("account A's reading arrived") { harness.pipeline.latestState?.windows.isEmpty == false }

        accountBUnavailable.set()
        clock.advance(by: QuotaConstants.requestTokenRefillInterval)
        let epoch = harness.identity.accountEpoch
        try harness.writeAccount("account-b", email: "b@example.com")
        harness.waitForEpoch(after: epoch)
        waitForRequestCount(2)
        settle(coordinator, harness)
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: true)
        settleQuietly(coordinator, harness)
        XCTAssertFalse(delivered.isSet)
    }

    func testClaudeFailuresWithoutCachedDataRenderErrorsWithFailureStatus() throws {
        let current = try useClaudeOfficialProvider()
        for (token, status, data) in [
            (nil as String?, 200, Self.claudeUsage),
            ("fixture", 401, Data()),
            ("fixture", 429, Data()),
            ("fixture", 200, Data("not-json".utf8)),
            ("fixture", 200, Data("{}".utf8))
        ] {
            DelayedBalanceURLProtocol.setHandler { _ in .init(data: data, statusCode: status) }
            let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
            let official = OfficialQuotaClient(session: session,
                credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: token), now: { clock.now })
            let harness = try makeClaudeHarness(official: official, clock: clock)
            let rendered = expectation(description: "Claude error replaces placeholder (\(status), \(token ?? "no token"))")
            let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
                actions: claudeActions { snapshot in
                    XCTAssertEqual(snapshot.kind, .error)
                    XCTAssertEqual(snapshot.provider, "Claude Official")
                    guard case .error? = snapshot.quotaStatus else { return XCTFail("error cards carry the failure status") }
                    if status == 429 { XCTAssertTrue(snapshot.message?.contains("429") == true) }
                    let reason = snapshot.officialRetryReason(timeZone: .autoupdatingCurrent) ?? snapshot.message
                    XCTAssertNotNil(reason)
                    XCTAssertEqual(snapshot.menuBarToolTip,
                        "Claude Official · \(tr(.keySnapshotFailedToLoadQuotaReason, arguments: [reason ?? ""]))")
                    rendered.fulfill()
                }, claudeQuota: harness.pipeline, now: { clock.now })
            coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: true, switched: false)
            wait(for: [rendered], timeout: 3)
            coordinator.stop()
        }
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 4, "missing credentials must not start transport")
    }

    func testClaudeLatePrefetchIsDroppedAfterProviderConfigurationChanges() throws {
        _ = try useClaudeOfficialProvider()
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        DelayedBalanceURLProtocol.setHandler { _ in
            started.signal()
            return .init(data: Self.claudeUsage, statusCode: 200, delayUntil: release)
        }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "fixture"))
        let harness = try makeClaudeHarness(official: official, clock: TestClock(date: Date()))
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: ProviderRefreshActions(
                currentProvider: { [repository] in repository?.loadCurrent(appType: $0.appType) },
                isActiveClient: { _ in true },
                render: { _ in XCTFail("obsolete configuration must not render") },
                storeClientSnapshot: { _, _, _ in XCTFail("obsolete configuration must not cache") },
                quickSwitchSummaryChanged: { _ in }), claudeQuota: harness.pipeline)
        coordinator.prefetchCurrentBalance(for: .claude)
        waitForEvent(started)
        try withDatabase { database in
            try execute(database, sql: "UPDATE providers SET name = 'Changed Claude' WHERE app_type = 'claude'")
        }
        release.signal()
        XCTAssertTrue(DelayedBalanceURLProtocol.waitUntilIdle())
        settle(coordinator, harness)
        XCTAssertTrue(coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour, client: .claude).isEmpty)
    }

    /// Issue #521 review case: several official entries share one request, the first entry is
    /// edited and the account is switched while the request is in flight. Nothing may publish
    /// the previous account's quota, and the new account is read right after.
    func testAccountSwitchWhileSharedRequestIsInFlightPublishesNoPreviousAccountQuota() throws {
        let current = try useClaudeOfficialProvider()
        try withDatabase { db in
            for index in 0..<2 {
                try execute(db, sql: "INSERT INTO providers SELECT 'claude-official-\(index)', name, settings_config, meta, category, website_url, app_type, 0, \(index + 20), \(index + 20) FROM providers WHERE app_type = 'claude' LIMIT 1")
            }
        }
        let started = DispatchSemaphore(value: 0)
        let releaseA = DispatchSemaphore(value: 0)
        let accountB = AtomicFlag()
        DelayedBalanceURLProtocol.setHandler { _ in
            if accountB.isSet { return .init(data: Self.claudeUsageB, statusCode: 200) }
            started.signal()
            return .init(data: Self.claudeUsage, statusCode: 200, delayUntil: releaseA)
        }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "token"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let lock = NSLock()
        var renderedRemaining: [[Double]] = []
        let accountBRendered = expectation(description: "account B renders")
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: claudeActions { snapshot in
                guard snapshot.kind == .official else { return }
                lock.lock(); renderedRemaining.append(snapshot.officialQuotaWindows.map(\.remaining)); lock.unlock()
                if snapshot.officialQuotaWindows.map(\.remaining) == [10, 5] { accountBRendered.fulfill() }
            }, claudeQuota: harness.pipeline, now: { clock.now })
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: true)
        coordinator.refreshQuickSwitchSummaries(force: true, for: .claude)
        waitForEvent(started)

        try withDatabase { database in
            try execute(database, sql: "UPDATE providers SET name = 'Edited' WHERE id = '\(current.id)'")
        }
        let epoch = harness.identity.accountEpoch
        try harness.writeAccount("account-b", email: "b@example.com")
        harness.waitForEpoch(after: epoch)
        accountB.set()
        releaseA.signal()
        // The next poll targets the edited Provider revision.
        let edited = try XCTUnwrap(repository.loadCurrent(appType: "claude"))
        coordinator.refreshStandardProvider(current: edited, client: .claude, forceBalance: false, switched: false)

        wait(for: [accountBRendered], timeout: 5)
        settle(coordinator, harness)
        lock.lock(); let rendered = renderedRemaining; lock.unlock()
        XCTAssertFalse(rendered.contains([77, 59]), "the previous account's quota must never be published")
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2, "one shared request per account")
        let summaries = coordinator.quickSwitchSummariesSnapshot(preferredQuotaWindow: .fiveHour, client: .claude)
        XCTAssertFalse(summaries.values.contains { $0.contains("77") }, "no summary may show account A's value")
    }

    func testClaudeRateLimitKeepsSameAccountQuotaVisibleAsErrorAndInvalidatesNotificationSample() throws {
        let current = try useClaudeOfficialProvider()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let rateLimited = AtomicFlag()
        DelayedBalanceURLProtocol.setHandler { _ in
            rateLimited.isSet ? .init(data: Data(), statusCode: 429) : .init(data: Self.claudeUsage, statusCode: 200)
        }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "fixture"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let lock = NSLock()
        var renders: [Snapshot] = []
        var next: XCTestExpectation?
        var awaitStale = false
        var notified: [Snapshot] = []
        var invalidated: [Set<String>] = []
        var actions = claudeActions { snapshot in
            lock.lock(); renders.append(snapshot); lock.unlock()
            if snapshot.kind == .official, (snapshot.staleReason != nil) == awaitStale { next?.fulfill(); next = nil }
        }
        actions.notificationSnapshot = { _, _, snapshot in lock.lock(); notified.append(snapshot); lock.unlock() }
        actions.notificationSamplesInvalidated = { _, ids, _ in lock.lock(); invalidated.append(ids); lock.unlock() }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: actions, claudeQuota: harness.pipeline, now: { clock.now })

        next = expectation(description: "fresh quota")
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        wait(for: [next!], timeout: 3)
        let fresh = try XCTUnwrap(renders.last)
        XCTAssertNil(harness.pipeline.manualRefreshBlockedUntil())

        rateLimited.set()
        awaitStale = true
        clock.advance(by: 300)
        next = expectation(description: "rate-limited, data kept")
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        wait(for: [next!], timeout: 3)
        let stale = try XCTUnwrap(renders.last)
        XCTAssertEqual(stale.officialQuotaWindows.map(\.remaining), fresh.officialQuotaWindows.map(\.remaining))
        XCTAssertEqual(stale.date, fresh.date, "the card keeps the last successful refresh time")
        XCTAssertEqual(stale.quotaStatus, .error(at: fresh.date, source: .oauthAPI))
        XCTAssertTrue(stale.staleReason?.contains("429") == true)
        let until = try XCTUnwrap(harness.pipeline.manualRefreshBlockedUntil(), "menu refresh waits for the server cooldown")
        XCTAssertEqual(stale.officialRetryAt, until)
        XCTAssertEqual(stale.staleReason, tr(.keyProviderRefreshCoordinatorOfficialRateLimited))
        XCTAssertGreaterThanOrEqual(until.timeIntervalSince(clock.now), 300 - 1, "first 429 without Retry-After waits 5 minutes")
        settle(coordinator, harness)
        lock.lock()
        XCTAssertEqual(notified.count, 1, "kept 429 data is never a real notification sample")
        XCTAssertTrue(invalidated.contains { $0.contains(current.id) }, "notifications learn the stored sample is no longer current")
        lock.unlock()

        // The cooldown survives until its end, then a real sample is published again.
        clock.advance(by: 120)
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: true, switched: false, userInitiated: true)
        settle(coordinator, harness)
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 2, "a manual refresh cannot bypass the 429 cooldown")
        rateLimited.clear()
        awaitStale = false
        clock.advance(by: until.timeIntervalSince(clock.now) + 1)
        XCTAssertNil(harness.pipeline.manualRefreshBlockedUntil())
        next = expectation(description: "recovered quota")
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: true, switched: false, userInitiated: true)
        wait(for: [next!], timeout: 3)
        settle(coordinator, harness)
        lock.lock(); XCTAssertEqual(notified.count, 2); lock.unlock()
    }

    func testClaudeTokenRefreshForSameAccountKeepsDataButAnotherAccountClearsIt() throws {
        let current = try useClaudeOfficialProvider()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: Self.claudeUsage, statusCode: 200) }
        let reader = SwitchableClaudeReader(token: "token-1")
        let official = OfficialQuotaClient(session: session, credentialReader: reader, now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let lock = NSLock()
        var kinds: [Snapshot.Kind] = []
        var next: XCTestExpectation?
        var scopes: [String?] = []
        var actions = claudeActions { snapshot in
            lock.lock(); kinds.append(snapshot.kind); lock.unlock()
            if snapshot.kind == .official { next?.fulfill(); next = nil }
        }
        actions.notificationAccountScopeChanged = { _, scope in lock.lock(); scopes.append(scope); lock.unlock() }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: actions, claudeQuota: harness.pipeline, now: { clock.now })

        next = expectation(description: "token 1")
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        wait(for: [next!], timeout: 3)

        reader.set("token-2")
        clock.advance(by: 300)
        next = expectation(description: "rotated token, same account")
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: true, switched: false, userInitiated: true)
        wait(for: [next!], timeout: 3)
        settle(coordinator, harness)
        lock.lock()
        XCTAssertFalse(kinds.contains(.placeholder), "a refreshed token for the same account is not an account switch")
        XCTAssertEqual(Set(scopes.compactMap { $0 }).count, 1, "notification progress keeps one identity across token refresh")
        lock.unlock()

        // Both automatic reads spent the shared request budget; let one token refill.
        clock.advance(by: QuotaConstants.requestTokenRefillInterval)
        let epoch = harness.identity.accountEpoch
        next = expectation(description: "another account")
        try harness.writeAccount("account-b", email: "b@example.com")
        harness.waitForEpoch(after: epoch)
        wait(for: [next!], timeout: 5)
        waitForRequestCount(3)
        settle(coordinator, harness)
        lock.lock()
        XCTAssertTrue(kinds.contains(.placeholder), "a different account clears the previous account's quota")
        XCTAssertEqual(Set(scopes.compactMap { $0 }).count, 2)
        lock.unlock()
        XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, 3, "the new account is read without waiting for the old interval")
    }

    /// Summary refreshes only start the pipeline; the scheduler's own timer owns the cadence,
    /// so neither the Codex refresh setting nor the 3 s poll can send Claude requests.
    func testClaudeSummaryRefreshesNeverDriveRequestsForAnyRefreshSetting() throws {
        _ = try useClaudeOfficialProvider()
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: Self.claudeUsage, statusCode: 200) }
        for interval: TimeInterval in [30, 60] {
            let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
            let official = OfficialQuotaClient(session: session,
                credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "summary-\(Int(interval))"), now: { clock.now })
            let harness = try makeClaudeHarness(official: official, clock: clock)
            let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
                actions: makeActions(), refreshPreferences: preferences(interval: interval),
                claudeQuota: harness.pipeline, now: { clock.now })
            let before = DelayedBalanceURLProtocol.requestCount
            coordinator.refreshQuickSwitchSummaries(force: false, for: .claude)
            waitForRequestCount(before + 1)
            settle(coordinator, harness)

            for step: TimeInterval in [interval, 180, 300] {
                clock.advance(by: step)
                coordinator.refreshQuickSwitchSummaries(force: false, for: .claude)
                settleQuietly(coordinator, harness)
            }
            XCTAssertEqual(DelayedBalanceURLProtocol.requestCount, before + 1, "setting \(Int(interval)) s does not drive Claude reads")
            coordinator.stop()
            coordinators.removeAll { $0 === coordinator }
        }
    }

    func testClaudeAccountSwitchNeverAlertsFromPreviousAccountAndNewAccountAlertsNormally() throws {
        let current = try useClaudeOfficialProvider()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let bState = AtomicFlag()
        DelayedBalanceURLProtocol.setHandler { _ in
            bState.isSet ? .init(data: Data(), statusCode: 429) : .init(data: Self.claudeLowUsage, statusCode: 200)
        }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "token"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let (notifications, notificationClient, enableNotifications) = notificationHarness(providerID: current.id)
        var actions = claudeActions { _ in }
        wire(&actions, to: notifications)
        let firstSample = expectation(description: "account A's low snapshot reached the notifier")
        firstSample.assertForOverFulfill = false
        let forwardSample = actions.notificationSnapshot
        actions.notificationSnapshot = { client, providerID, snapshot in
            forwardSample?(client, providerID, snapshot)
            if snapshot.kind == .official, snapshot.staleReason == nil { firstSample.fulfill() }
        }
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: actions, claudeQuota: harness.pipeline, now: { clock.now })

        // Account A's low sample is stored while notifications are still off.
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        wait(for: [firstSample], timeout: 3)
        enableNotifications()
        XCTAssertTrue(notificationClient.deliveries.isEmpty)

        // Account B signs in and its first read is rate limited: A's low sample must not alert for B.
        bState.set()
        clock.advance(by: QuotaConstants.requestTokenRefillInterval)
        let epoch = harness.identity.accountEpoch
        try harness.writeAccount("account-b", email: "b@example.com")
        harness.waitForEpoch(after: epoch)
        waitForRequestCount(2)
        // The request count rises when the request *starts*; wait for the 429 to be applied
        // (it sets the manual-refresh block) so the account scope has reached the notifier.
        waitUntil("account B's 429 was applied") { harness.pipeline.manualRefreshBlockedUntil() != nil }
        settle(coordinator, harness)
        notifications.refreshPermission()
        XCTAssertTrue(notificationClient.deliveries.isEmpty, "account A's low sample must not alert for account B")
        XCTAssertNotNil(harness.pipeline.manualRefreshBlockedUntil())

        // B's first real sample is evaluated with B's own progress.
        bState.clear()
        clock.advance(by: 1_000)
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: true, switched: false, userInitiated: true)
        waitForRequestCount(3)
        // Again the response is still in flight when the request count rises: wait for the alert.
        waitUntil("account B's alert was delivered") {
            notifications.refreshPermission()
            return !notificationClient.deliveries.isEmpty
        }
        settle(coordinator, harness)
        notifications.refreshPermission()
        XCTAssertEqual(notificationClient.deliveries.count, 1, "account B's real low quota alerts normally")
    }
    func testLowQuotaNotifiesOnceAndRepeatedReadsDoNotRepeatIt() throws {
        let current = try useClaudeOfficialProvider()
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        DelayedBalanceURLProtocol.setHandler { _ in .init(data: Self.claudeLowUsage, statusCode: 200) }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "token"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let (notifications, notificationClient, enableNotifications) = notificationHarness(providerID: current.id)
        enableNotifications()
        var actions = claudeActions { _ in }
        wire(&actions, to: notifications)
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: actions, claudeQuota: harness.pipeline, now: { clock.now })

        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        waitForRequestCount(1)
        waitUntil("the first low reading was delivered") { !notificationClient.deliveries.isEmpty }
        XCTAssertEqual(notificationClient.deliveries.count, 1, "the first low reading alerts once")

        for round in 2...3 {
            clock.advance(by: 360)
            coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
            waitForRequestCount(round)
            settle(coordinator, harness)
            notifications.refreshPermission()
        }
        XCTAssertEqual(notificationClient.deliveries.count, 1, "later reads of the same crossing never repeat the alert")
    }

    func testProxyRequiredFailureTextIsShownOnTheCardWithoutCachedData() throws {
        let current = try useClaudeOfficialProvider()
        let hint = tr(.keyProviderRefreshCoordinatorOfficialPossibleProxy,
            arguments: [tr(.keyProviderRefreshCoordinatorNoInternetConnection)])
        let reason = tr(.keyProviderRefreshCoordinatorOfficialValueValue, arguments: [AssistantClient.claude.displayName, hint])
        DelayedBalanceURLProtocol.setHandler { _ in .transportFailure() }
        let clock = TestClock(date: Date(timeIntervalSince1970: 1_700_000_000))
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: nil, claudeToken: "token"), now: { clock.now })
        let harness = try makeClaudeHarness(official: official, clock: clock)
        let rendered = expectation(description: "proxy hint rendered")
        let coordinator = makeCoordinator(repository: repository, officialQuotaClient: official,
            actions: claudeActions { snapshot in
                guard snapshot.kind == .error else { return }
                XCTAssertEqual(snapshot.message, reason)
                rendered.fulfill()
            }, claudeQuota: harness.pipeline, now: { clock.now })
        coordinator.refreshStandardProvider(current: current, client: .claude, forceBalance: false, switched: false)
        wait(for: [rendered], timeout: 3)
    }
}

/// Issue #773: the AI deadline of the shared reset service, checked against the live post.
extension ProviderRefreshCoordinatorTests {
    private typealias AIFixture = CodexResetAIDeadlineFixture

    private func aiDeadlineFixture(service: Data = AIFixture.service(), status: Int = 200) -> ObservationFixture {
        let fixture = ObservationFixture()
        fixture.update {
            $0.forecast = AIFixture.forecast()
            $0.aiDeadline = service
            $0.aiDeadlineStatus = status
        }
        return fixture
    }

    /// Adopts the captured deadline and leaves it in `store`, as an earlier launch would.
    private func adoptAIDeadline(into store: CodexResetAIDeadlineStore) throws {
        let fixture = aiDeadlineFixture()
        let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store,
            clock: TestClock(date: AIFixture.now))
        let snapshot = try observationRefresh(coordinator, fixture: fixture, renders: 3)
        XCTAssertEqual(snapshot.resetForecast.officialSignal?.targetAt, AIFixture.deadline)
        coordinator.stop()
    }

    /// Lets a service response that must not cause another render reach the coordinator.
    private func waitForAIDeadlineRequests(_ count: Int, _ fixture: ObservationFixture,
                                           _ coordinator: ProviderRefreshCoordinator) {
        let arrived = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in fixture.aiDeadlineRequestCount >= count }, object: nil)
        wait(for: [arrived], timeout: 3)
        XCTAssertTrue(DelayedBalanceURLProtocol.waitUntilIdle())
        let settled = expectation(description: "session callbacks drained")
        session.delegateQueue.addOperation { settled.fulfill() }
        wait(for: [settled], timeout: 3)
        waitForCoordinator(coordinator)
        XCTAssertEqual(fixture.aiDeadlineRequestCount, count)
    }

    func testForecastIsShownBeforeSlowAIServiceAndThenGainsItsDeadline() throws {
        let gate = DispatchSemaphore(value: 0)
        let fixture = aiDeadlineFixture()
        fixture.update { $0.aiDeadlineGate = gate }
        let store = makeAIDeadlineStore()
        let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store,
            clock: TestClock(date: AIFixture.now))

        let waiting = try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast
        XCTAssertEqual(waiting.officialSignal?.probability, .percent(83))
        XCTAssertNil(waiting.officialSignal?.targetAt)

        let updated = expectation(description: "deadline published")
        var latest: CodexResetForecast?
        fixture.onRender = { latest = $0.resetForecast; updated.fulfill() }
        gate.signal()
        wait(for: [updated], timeout: 3)
        let result = try XCTUnwrap(latest)
        XCTAssertEqual(result.officialSignal?.targetAt, AIFixture.deadline)
        XCTAssertEqual(result.officialSignal?.windowKind, .deadline)
        XCTAssertEqual(result.officialSignal?.episodeKey, waiting.officialSignal?.episodeKey)
        XCTAssertEqual(result.officialResetObservation, waiting.officialResetObservation)
        XCTAssertEqual(store.load()?.deadlineAt, AIFixture.deadline)
    }

    func testAIServiceFailureKeepsProbabilityOnlyResult() throws {
        for (service, status) in [(Data(), 500), (Data(), 404), (Data("<html>".utf8), 200),
                                  (AIFixture.serviceUncertain, 200), (AIFixture.serviceError, 200),
                                  (AIFixture.service(schema: 2), 200), (AIFixture.service(postID: "1"), 200)] {
            let fixture = aiDeadlineFixture(service: service, status: status)
            let store = makeAIDeadlineStore()
            let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store,
                clock: TestClock(date: AIFixture.now))
            var last: Snapshot?
            last = try observationRefresh(coordinator, fixture: fixture, renders: 2)
            // A third render would over-fulfil the expectation above or replace this value.
            fixture.onRender = { last = $0; XCTFail("a failed service must not publish again") }
            waitForAIDeadlineRequests(1, fixture, coordinator)
            XCTAssertNil(last?.resetForecast.officialSignal?.targetAt)
            XCTAssertEqual(last?.resetForecast.officialSignal?.probability, .percent(83))
            XCTAssertNil(store.load())
            coordinator.stop()
        }
    }

    func testStructuredTimeOrMissingSignalNeverAsksAIService() throws {
        let window = ["target_at": "2026-12-27T23:00:00Z", "target_kind": "deadline"]
        for forecast in [AIFixture.forecast(window: window), AIFixture.forecast(signal: false)] {
            let fixture = aiDeadlineFixture()
            fixture.update { $0.forecast = forecast }
            let coordinator = try observationCoordinator(fixture, store: observationStore(),
                clock: TestClock(date: AIFixture.now))
            let result = try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast
            XCTAssertNotEqual(result.officialSignal?.targetAt, AIFixture.deadline)
            XCTAssertEqual(fixture.aiDeadlineRequestCount, 0)
            coordinator.stop()
        }
    }

    func testAdoptedDeadlineStaysAtZeroWhenServiceTurnsUncertainAndEndsWithNewPost() throws {
        let fixture = aiDeadlineFixture()
        let store = makeAIDeadlineStore()
        let clock = TestClock(date: AIFixture.now)
        let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store, clock: clock)
        _ = try observationRefresh(coordinator, fixture: fixture, renders: 3)

        fixture.update { $0.aiDeadline = AIFixture.serviceUncertain }
        clock.advance(by: 3 * 3_600)
        let expired = try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast
        waitForAIDeadlineRequests(2, fixture, coordinator)
        XCTAssertEqual(expired.officialSignal?.targetAt, AIFixture.deadline)
        XCTAssertEqual(expired.remainingCountdownMinutes(now: clock.now), 0)
        XCTAssertTrue(expired.isOfficialWindowDeadlineCountdown)
        XCTAssertEqual(store.load()?.deadlineAt, AIFixture.deadline)

        fixture.update { $0.forecast = AIFixture.forecast(postID: "2137000000000000000", text: "Another one soon") }
        clock.advance(by: ProviderRefreshCoordinator.codexResetForecastTTL + 1)
        let replaced = try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast
        XCTAssertNotNil(replaced.officialSignal)
        XCTAssertNil(replaced.officialSignal?.targetAt)
        XCTAssertNil(store.load())
    }

    func testWithdrawnOrEditedPostDropsSavedDeadline() throws {
        for forecast in [AIFixture.forecast(signal: false),
                         AIFixture.forecast(text: String(repeating: " ", count: 200)),
                         AIFixture.forecast(text: AIFixture.text.replacingOccurrences(of: "4pm", with: "6pm"))] {
            let store = makeAIDeadlineStore()
            try adoptAIDeadline(into: store)
            let fixture = aiDeadlineFixture()
            fixture.update { $0.forecast = forecast }
            let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store,
                clock: TestClock(date: AIFixture.now))
            let result = try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast
            XCTAssertNil(result.officialSignal?.targetAt)
            XCTAssertNil(store.load())
            coordinator.stop()
        }
    }

    func testRestartKeepsDeadlineOfUnchangedPostWhenServiceFails() throws {
        for (service, status) in [(AIFixture.serviceError, 200), (Data(), 503)] {
            let store = makeAIDeadlineStore()
            try adoptAIDeadline(into: store)
            let fixture = aiDeadlineFixture(service: service, status: status)
            let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store,
                clock: TestClock(date: AIFixture.now))
            let result = try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast
            waitForAIDeadlineRequests(1, fixture, coordinator)
            XCTAssertEqual(result.officialSignal?.targetAt, AIFixture.deadline)
            XCTAssertEqual(result.remainingCountdownMinutes(now: AIFixture.now), 120)
            XCTAssertEqual(store.load()?.deadlineAt, AIFixture.deadline)
            coordinator.stop()
        }
    }

    func testTruncatedSummaryAdoptsDeadlineAndKeepsItAfterRestart() throws {
        let store = makeAIDeadlineStore()
        let service = AIFixture.service(text: AIFixture.longText)
        // The second launch gets nothing from the service and relies on the saved deadline.
        for (service, renders) in [(service, 3), (AIFixture.serviceError, 2)] {
            let fixture = aiDeadlineFixture(service: service)
            fixture.update { $0.forecast = AIFixture.forecast(text: AIFixture.summary(of: AIFixture.longText)) }
            let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store,
                clock: TestClock(date: AIFixture.now))
            let result = try observationRefresh(coordinator, fixture: fixture, renders: renders).resetForecast
            XCTAssertEqual(result.officialSignal?.targetAt, AIFixture.deadline)
            coordinator.stop()
        }
        XCTAssertEqual(store.load(), CodexResetAIDeadline.parse(data: service))
    }

    func testRestartNeverShowsOldDeadlineForNewPost() throws {
        let store = makeAIDeadlineStore()
        try adoptAIDeadline(into: store)
        let fixture = aiDeadlineFixture()
        fixture.update { $0.forecast = AIFixture.forecast(postID: "2137000000000000000", text: "Another one soon") }
        let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store,
            clock: TestClock(date: AIFixture.now))
        let rendered = expectation(description: "refresh publications")
        rendered.expectedFulfillmentCount = 2
        fixture.onRender = {
            XCTAssertNil($0.resetForecast.officialSignal?.targetAt)
            rendered.fulfill()
        }
        coordinator.refreshStandardProvider(current: try XCTUnwrap(repository.loadCurrent(appType: "codex")),
            client: .codex, forceBalance: true, switched: false)
        wait(for: [rendered], timeout: 3)
        waitForAIDeadlineRequests(1, fixture, coordinator)
        XCTAssertNil(store.load())
    }

    func testFailedForecastRequestKeepsSavedDeadlineForLaterCheck() throws {
        let store = makeAIDeadlineStore()
        try adoptAIDeadline(into: store)
        let fixture = aiDeadlineFixture(service: AIFixture.serviceError)
        fixture.update { $0.forecastStatus = 500 }
        let clock = TestClock(date: AIFixture.now)
        let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store, clock: clock)
        XCTAssertNil(try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast.officialSignal)
        XCTAssertEqual(store.load()?.deadlineAt, AIFixture.deadline)
        XCTAssertEqual(fixture.aiDeadlineRequestCount, 0)

        fixture.update { $0.forecastStatus = 200 }
        clock.advance(by: ProviderRefreshCoordinator.codexResetForecastTTL + 1)
        let recovered = try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast
        XCTAssertEqual(recovered.officialSignal?.targetAt, AIFixture.deadline)
    }

    func testDamagedSavedDeadlineDoesNotAffectProbability() throws {
        let url = temporaryDirectoryURL.appendingPathComponent("damaged-ai-deadline.json")
        try Data(#"{"version":1,"deadline":{"#.utf8).write(to: url)
        let fixture = aiDeadlineFixture(service: AIFixture.serviceError)
        let coordinator = try observationCoordinator(fixture, store: observationStore(),
            aiDeadlineStore: CodexResetAIDeadlineStore(fileURL: url), clock: TestClock(date: AIFixture.now))
        let result = try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast
        XCTAssertEqual(result.officialSignal?.probability, .percent(83))
        XCTAssertEqual(result.probability24h, .percent(10))
        XCTAssertNil(result.officialSignal?.targetAt)
    }

    func testOutOfRangeSavedDeadlineOfSamePostIsIgnoredAfterRestart() throws {
        let url = temporaryDirectoryURL.appendingPathComponent("out-of-range-ai-deadline.json")
        let store = CodexResetAIDeadlineStore(fileURL: url)
        try adoptAIDeadline(into: store)
        try AIFixture.damage("deadlineAt", to: 8.2e19, in: Data(contentsOf: url)).write(to: url)
        let fixture = aiDeadlineFixture(service: AIFixture.serviceError)
        let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store,
            clock: TestClock(date: AIFixture.now))
        let result = try observationRefresh(coordinator, fixture: fixture, renders: 2).resetForecast
        XCTAssertEqual(result.officialSignal?.probability, .percent(83))
        XCTAssertEqual(result.probability24h, .percent(10))
        XCTAssertNil(result.officialSignal?.targetAt)
    }

    func testNewDeadlineForSamePostReplacesSavedOne() throws {
        let store = makeAIDeadlineStore()
        try adoptAIDeadline(into: store)
        let fixture = aiDeadlineFixture(service: AIFixture.service(deadline: "2026-12-28T02:00:00Z"))
        let coordinator = try observationCoordinator(fixture, store: observationStore(), aiDeadlineStore: store,
            clock: TestClock(date: AIFixture.now))
        let result = try observationRefresh(coordinator, fixture: fixture, renders: 3).resetForecast
        XCTAssertEqual(result.officialSignal?.targetAt, AIFixture.date("2026-12-28T02:00:00Z"))
        XCTAssertEqual(store.load()?.deadlineAt, AIFixture.date("2026-12-28T02:00:00Z"))
    }

    func testAIDeadlineDoesNotChangeResetConfirmation() throws {
        for (service, adopts) in [(AIFixture.service(), true), (AIFixture.serviceError, false)] {
            let fixture = aiDeadlineFixture(service: service)
            let coordinator = try observationCoordinator(fixture, store: observationStore(),
                clock: TestClock(date: AIFixture.now))
            let before = try observationRefresh(coordinator, fixture: fixture, renders: adopts ? 3 : 2).resetForecast
            XCTAssertEqual(before.officialResetObservation, .watching)
            XCTAssertFalse(before.isOfficialResetConfirmed)
            fixture.update { $0.windows = ObservationFixture.windows(100, 100, cycle: 2) }
            let after = try observationRefresh(coordinator, fixture: fixture).resetForecast
            XCTAssertEqual(after.officialResetObservation, .observed)
            XCTAssertNil(after.remainingCountdownSeconds(now: AIFixture.now))
            coordinator.stop()
        }
    }

    func testAggregationRowGainsDeadlineThatArrivesAfterItsRequestFinished() throws {
        let reader = try aggregationFixture(members: [], route: "codex-replacement")
        let gate = DispatchSemaphore(value: 0)
        let shown = expectation(description: "forecast shown while the service is pending")
        let updated = expectation(description: "deadline added to the same row")
        var phase = 0
        DelayedBalanceURLProtocol.setHandler { request in
            if request.url == CodexResetForecastParser.forecastURL { return .init(data: AIFixture.forecast(), statusCode: 200) }
            if request.url == CodexResetAIDeadline.serviceURL {
                return .init(data: AIFixture.service(), statusCode: 200, delayUntil: gate)
            }
            return .init(data: Data("{}".utf8), statusCode: 200)
        }
        let official = OfficialQuotaClient(session: session,
            credentialReader: FixtureCredentialReader(codexToken: "fixture-token", codexEmail: "local@example.com"),
            parser: FixedOfficialQuotaParser(windows: ObservationFixture.windows(80, 45, cycle: 1),
                bankedReset: CodexBankedReset(cards: [])))
        let coordinator = aggregationCoordinator(official: official) { displays, _ in
            guard let row = displays.first(where: { $0.snapshot.kind == .official }), row.status == .fresh,
                  let signal = row.snapshot.resetForecast.officialSignal else { return }
            if phase == 0 {
                XCTAssertNil(signal.targetAt)
                phase = 1
                shown.fulfill()
            } else if phase == 1, signal.targetAt == AIFixture.deadline {
                XCTAssertEqual(row.snapshot.officialQuotaWindows.map(\.remaining), [80, 45])
                phase = 2
                updated.fulfill()
            }
        }
        coordinator.performAsync { _ = coordinator.refreshAggregation(reader: reader, force: false) }
        wait(for: [shown], timeout: 3)
        gate.signal()
        wait(for: [updated], timeout: 3)
    }
}
