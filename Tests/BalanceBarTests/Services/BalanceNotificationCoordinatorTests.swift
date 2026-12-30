import Foundation
import XCTest
@testable import BalanceBar

extension BalanceNotificationCoordinatorTests {
    func testReloadDropsLegacyClaudeModelResourcesWithoutChangingRules() throws {
        let suite = "BalanceNotificationCoordinatorTests.LegacyModelResources.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let provider = "claude-official"
        let original = BalanceNotificationCoordinator(defaults: defaults, client: client)
        let windows: [(OfficialQuotaWindow.Kind, String)] = [
            (.fiveHour, "5h"), (.sevenDay, "7d"), (.other, "seven_day_sonnet"), (.other, "seven_day_opus")
        ]
        original.process(snapshot: .official("Claude", 88, "Weekly", nil, Date(), windows: windows.map {
            .init(kind: $0.0, remaining: 88, label: $0.1, daysText: $0.1, reset: nil, durationSeconds: nil)
        }), agent: .claude, providerID: provider)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: provider, resourceID: "weekly")
        original.updateRule(key: key, kind: .quotaPercent, unit: "%") { $0.firstThreshold = 35 }

        let restarted = BalanceNotificationCoordinator(defaults: defaults, client: client)
        let cached = restarted.resourceDescriptors(agent: .claude, providerID: provider)
        XCTAssertEqual(cached.map(\.key.resourceID), ["five-hour", "weekly"])
        XCTAssertTrue(cached.allSatisfy { $0.value == nil })
        XCTAssertEqual(restarted.settings.rule(for: key)?.firstThreshold, 35)
    }

    func testClaudeModelWindowsRemainInSnapshotButAreExcludedFromAlerts() throws {
        let suite = "BalanceNotificationCoordinatorTests.ClaudeModelWindows.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        let quota = try OfficialQuotaResponseParser.parse(object: [
            "five_hour": ["utilization": 10],
            "seven_day": ["utilization": 12],
            "seven_day_sonnet": ["utilization": 99],
            "seven_day_opus": ["utilization": 99]
        ], client: .claude)
        XCTAssertEqual(quota.windows.count, 4)
        coordinator.process(snapshot: .official("Claude", 90, "Weekly", nil, Date(), windows: quota.windows),
                            agent: .claude, providerID: "claude")
        XCTAssertEqual(coordinator.resourceDescriptors(agent: .claude, providerID: "claude").map(\.key.resourceID),
                       ["five-hour", "weekly"])
        XCTAssertTrue(client.deliveries.isEmpty)
    }

    private func legacyData(from settings: BalanceNotificationSettings) throws -> Data {
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(settings)) as? [String: Any])
        object.removeValue(forKey: "unlistedProvidersEnabled")
        return try JSONSerialization.data(withJSONObject: object)
    }

    func testNewInstallGlobalSwitchDeliversWithoutAgentOrProviderOverrides() {
        let suite = "BalanceNotificationCoordinatorTests.NewInstall.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)

        XCTAssertFalse(coordinator.settings.globalEnabled)
        coordinator.setGlobalEnabled(true)
        for agent in BalanceNotificationAgent.allCases {
            XCTAssertTrue(coordinator.settings.isAgentEnabled(agent))
            XCTAssertTrue(coordinator.settings.isProviderEnabled(agent, providerID: "unlisted"))
            coordinator.process(snapshot: .balance("Provider", 4, "USD", nil, Date()),
                agent: agent, providerID: "unlisted")
        }

        XCTAssertEqual(client.deliveries.count, BalanceNotificationAgent.allCases.count)
    }

    func testLegacyDisabledGlobalResetsAgentAndProviderSelections() throws {
        var settings = BalanceNotificationSettings()
        settings.agentEnabled[BalanceNotificationAgent.claude.rawValue] = false
        settings.setProviderEnabled(false, for: .claude, providerID: "provider-a")
        let migrated = try JSONDecoder().decode(BalanceNotificationSettings.self, from: legacyData(from: settings))

        XCTAssertTrue(BalanceNotificationAgent.allCases.allSatisfy(migrated.isAgentEnabled))
        XCTAssertTrue(migrated.providerPreferences.isEmpty)
        XCTAssertTrue(migrated.unlistedProvidersEnabled)
    }

    func testLegacyEnabledGlobalPreservesListedProviderScope() throws {
        let suite = "BalanceNotificationCoordinatorTests.LegacyScope.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        var settings = BalanceNotificationSettings()
        settings.globalEnabled = true
        settings.setAgentEnabled(false, for: .gpt)
        settings.setProviderEnabled(true, for: .claude, providerID: "provider-a")
        settings.setProviderEnabled(true, for: .gpt, providerID: "provider-a")
        defaults.set(try legacyData(from: settings), forKey: BalanceNotificationSettingsStore.storageKey)
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        let migrated = coordinator.settings

        XCTAssertTrue(migrated.isAgentEnabled(.claude))
        XCTAssertTrue(migrated.isProviderEnabled(.claude, providerID: "provider-a"))
        XCTAssertFalse(migrated.isProviderEnabled(.claude, providerID: "provider-b"))
        XCTAssertFalse(migrated.unlistedProvidersEnabled)
        let sample = Snapshot.balance("Provider", 4, "USD", nil, Date())
        coordinator.process(snapshot: sample, agent: .claude, providerID: "provider-b")
        coordinator.process(snapshot: sample, agent: .gpt, providerID: "provider-a")
        XCTAssertTrue(client.deliveries.isEmpty)
        coordinator.process(snapshot: sample, agent: .claude, providerID: "provider-a")
        XCTAssertEqual(client.deliveries.count, 1)
    }

    func testDisabledLegacyRuleMigratesToZeroThresholds() throws {
        var settings = BalanceNotificationSettings()
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "provider-a", resourceID: "weekly")
        settings.resourceRules = [.init(key: key, kind: .quotaPercent, enabled: false, firstThreshold: 20,
            secondEnabled: true, secondThreshold: 5, recoveryEnabled: true, usesGlobalDefaults: true)]
        let migrated = try JSONDecoder().decode(BalanceNotificationSettings.self, from: legacyData(from: settings))
        let rule = try XCTUnwrap(migrated.rule(for: key))
        let evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 4, resourceTitle: "Weekly")

        XCTAssertTrue(rule.enabled)
        XCTAssertEqual(rule.firstThreshold, 0)
        XCTAssertEqual(rule.secondThreshold, 0)
        XCTAssertFalse(rule.secondEnabled)
        XCTAssertFalse(rule.usesGlobalDefaults)
        XCTAssertTrue(rule.recoveryEnabled)
        XCTAssertNil(evaluation.alert)
    }

    func testLegacySecondOnlyRuleMigratesAndAlertsAtMovedThreshold() throws {
        var settings = BalanceNotificationSettings()
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "provider-a", resourceID: "weekly")
        settings.resourceRules = [.init(key: key, kind: .quotaPercent, firstThreshold: 0,
            secondEnabled: true, secondThreshold: 10)]
        let migrated = try JSONDecoder().decode(BalanceNotificationSettings.self, from: legacyData(from: settings))
        var rule = try XCTUnwrap(migrated.rule(for: key))

        XCTAssertEqual(rule.firstThreshold, 10)
        XCTAssertEqual(rule.secondThreshold, 0)
        XCTAssertFalse(rule.secondEnabled)
        let previous = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 15, resourceTitle: "Weekly")
        XCTAssertNil(previous.alert)
        rule = previous.rule
        let evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 9, resourceTitle: "Weekly")
        XCTAssertEqual(evaluation.alert?.stage, .first)
        XCTAssertNil(BalanceNotificationThresholdEvaluator.evaluate(
            rule: evaluation.rule, value: 8, resourceTitle: "Weekly").alert)
    }

    func testLegacyMigrationClearsInactiveSecondThresholdAndMovesGlobalSecondOnlyDefaults() throws {
        var settings = BalanceNotificationSettings()
        settings.setGlobalThresholds(for: "five-hour", first: 0, second: 10)
        settings.setGlobalThresholds(for: "weekly", first: 0, second: 15)
        settings.setGlobalThresholds(for: "balance", first: 0, second: 2.5)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "provider-a", resourceID: "weekly")
        settings.resourceRules = [.init(key: key, kind: .quotaPercent, secondThreshold: 5, stage: .first, lastValue: 12)]

        let migrated = try JSONDecoder().decode(BalanceNotificationSettings.self, from: legacyData(from: settings))
        XCTAssertEqual(migrated.globalFiveHourFirstThreshold, 10)
        XCTAssertEqual(migrated.globalSevenDayFirstThreshold, 15)
        XCTAssertEqual(migrated.globalBalanceFirstThreshold, 2.5)
        XCTAssertEqual(migrated.globalFiveHourSecondThreshold, 0)
        XCTAssertEqual(migrated.globalSevenDaySecondThreshold, 0)
        XCTAssertEqual(migrated.globalBalanceSecondThreshold, 0)
        XCTAssertEqual(migrated.rule(for: key)?.secondThreshold, 0)
        XCTAssertEqual(migrated.rule(for: key)?.stage, .first)
        XCTAssertEqual(migrated.rule(for: key)?.lastValue, 12)
    }

    func testLegacyMigrationPersistsOnceAndKeepsLaterAgentChanges() throws {
        let suite = "BalanceNotificationCoordinatorTests.Migration.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = try legacyData(from: BalanceNotificationSettings())
        defaults.set(legacy, forKey: BalanceNotificationSettingsStore.storageKey)

        let migrated = BalanceNotificationSettingsStore(defaults: defaults)
        let saved = try XCTUnwrap(defaults.data(forKey: BalanceNotificationSettingsStore.storageKey))
        let savedFields = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        XCTAssertEqual(savedFields["unlistedProvidersEnabled"] as? Bool, true)
        migrated.update { $0.setAgentEnabled(false, for: .claude) }

        XCTAssertFalse(BalanceNotificationSettingsStore(defaults: defaults).settings.isAgentEnabled(.claude))
    }

    func testMonitoredTargetsIncludeAllDefaultProvidersAndPreserveLegacyScope() throws {
        let suite = "BalanceNotificationCoordinatorTests.MonitoredDefaults.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)

        let allTargets = coordinator.monitoredNotificationTargets()
        XCTAssertEqual(Set(allTargets.map(\.client)), [.codex, .claude, .grok])
        XCTAssertTrue(allTargets.allSatisfy { $0.providerIDs == nil })

        coordinator.setAgentEnabled(false, agent: .claude)
        XCTAssertNil(coordinator.monitoredNotificationTargets().first { $0.client == .claude })

        var legacy = BalanceNotificationSettings()
        legacy.globalEnabled = true
        legacy.setProviderEnabled(true, for: .claude, providerID: "listed")
        defaults.set(try legacyData(from: legacy), forKey: BalanceNotificationSettingsStore.storageKey)
        let legacyCoordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        let legacyTarget = try XCTUnwrap(legacyCoordinator.monitoredNotificationTargets().first { $0.client == .claude })
        XCTAssertEqual(legacyTarget.providerIDs, ["listed"])
    }

    func testFirstRestoredClaudeSampleAdoptsSettingsBeforeCreatingAccountRule() throws {
        let suite = "BalanceNotificationCoordinatorTests.RestoredClaude.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let localID = LocalOfficialProvider.id(for: .claude)
        let restoredID = "restored-claude"
        let localKey = BalanceNotificationResourceKey(agent: .claude, providerID: localID, resourceID: "five-hour")
        BalanceNotificationSettingsStore(defaults: defaults).update {
            $0.globalEnabled = true
            $0.setAgentEnabled(true, for: .claude)
            $0.setProviderEnabled(true, for: .claude, providerID: localID)
            $0.upsert(.init(key: localKey, kind: .quotaPercent, firstThreshold: 42))
        }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        var sample = Snapshot.official("Claude", 30, "5h", nil, Date(), windows: [
            .init(kind: .fiveHour, remaining: 30, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil)
        ])
        sample.notificationAccountScope = "fixture"
        coordinator.process(snapshot: sample, agent: .claude, providerID: restoredID,
            adoptingLocalSettingsFrom: localID)

        let persisted = BalanceNotificationSettingsStore(defaults: defaults).settings
        let target = BalanceNotificationResourceKey(agent: .claude, providerID: restoredID, resourceID: "five-hour")
        XCTAssertTrue(persisted.isProviderEnabled(.claude, providerID: restoredID))
        XCTAssertEqual(persisted.rule(for: target)?.firstThreshold, 42)
        XCTAssertEqual(persisted.localOfficialAdoptedAgents, ["claude"])
        XCTAssertEqual(client.deliveries.count, 1, "the first sample uses the adopted threshold")
    }

    func testLocalOfficialSettingsAdoptOnceWithoutProgressOrOverwriting() throws {
        var settings = try JSONDecoder().decode(BalanceNotificationSettings.self, from: Data("{}".utf8))
        XCTAssertFalse(settings.adoptLocalOfficialSettings(agent: .gpt, from: "local", to: "official"))
        XCTAssertTrue(settings.localOfficialAdoptedAgents.isEmpty)
        settings.setProviderEnabled(true, for: .gpt, providerID: "local")
        var rule = BalanceNotificationResourceRule(
            key: .init(agent: .gpt, providerID: "local", resourceID: "five-hour"),
            kind: .quotaPercent, firstThreshold: 42, lastValue: 17)
        rule.progressScope = "fixture"
        settings.resourceRules = [rule]
        XCTAssertTrue(settings.adoptLocalOfficialSettings(agent: .gpt, from: "local", to: "official"))
        XCTAssertTrue(settings.isProviderEnabled(.gpt, providerID: "official"))
        let copied = try XCTUnwrap(settings.rule(for: .init(agent: .gpt, providerID: "official", resourceID: "five-hour")))
        XCTAssertEqual(copied.firstThreshold, 42)
        XCTAssertEqual(copied.stage, .normal)
        XCTAssertNil(copied.lastValue)
        XCTAssertNil(copied.progressScope)
        XCTAssertEqual(settings.rule(for: rule.key), rule)
        XCTAssertFalse(settings.adoptLocalOfficialSettings(agent: .gpt, from: "local", to: "another"))
        settings.setProviderEnabled(true, for: .claude, providerID: "local")
        settings.setProviderEnabled(false, for: .claude, providerID: "official")
        XCTAssertFalse(settings.adoptLocalOfficialSettings(agent: .claude, from: "local", to: "official"))
        XCTAssertFalse(settings.isProviderEnabled(.claude, providerID: "official"))
        let decoded = try JSONDecoder().decode(BalanceNotificationSettings.self, from: JSONEncoder().encode(settings))
        XCTAssertEqual(decoded.localOfficialAdoptedAgents, ["gpt", "claude"])
    }
}

final class BalanceNotificationCoordinatorTests: XCTestCase {
    func testThresholdCrossingSecondAlertAndHysteresisRearm() {
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "p", resourceID: "weekly")
        var rule = BalanceNotificationResourceRule(
            key: key,
            kind: .quotaPercent,
            firstThreshold: 20,
            secondEnabled: true,
            secondThreshold: 5
        )

        var evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 21, resourceTitle: "Weekly")
        XCTAssertNil(evaluation.alert)
        rule = evaluation.rule
        evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 19, resourceTitle: "Weekly")
        XCTAssertEqual(evaluation.alert?.stage, .first)
        rule = evaluation.rule
        evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 19.8, resourceTitle: "Weekly")
        XCTAssertNil(evaluation.alert, "threshold jitter must not re-arm")
        rule = evaluation.rule
        evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 4, resourceTitle: "Weekly")
        XCTAssertEqual(evaluation.alert?.stage, .second)
        rule = evaluation.rule
        evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 100, resourceTitle: "Weekly")
        XCTAssertTrue(evaluation.recovered)
        rule = evaluation.rule
        evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 19, resourceTitle: "Weekly")
        XCTAssertEqual(evaluation.alert?.stage, .first)
    }

    func testZeroFirstThresholdKeepsSecondReminderAndRearmsFromSecond() {
        XCTAssertEqual(
            BalanceNotificationResourceRule.normalizedSecondThreshold(
                5,
                firstThreshold: 0,
                kind: .quotaPercent
            ),
            5
        )
        XCTAssertEqual(
            BalanceNotificationResourceRule.normalizedSecondThreshold(
                25,
                firstThreshold: 20,
                kind: .quotaPercent
            ),
            19
        )

        let key = BalanceNotificationResourceKey(agent: .gpt, providerID: "openai", resourceID: "weekly")
        var rule = BalanceNotificationResourceRule(
            key: key,
            kind: .quotaPercent,
            firstThreshold: 0,
            secondEnabled: true,
            secondThreshold: 5
        )
        var evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 21, resourceTitle: "Weekly")
        XCTAssertNil(evaluation.alert)
        rule = evaluation.rule
        evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 4, resourceTitle: "Weekly")
        XCTAssertEqual(evaluation.alert?.stage, .second)
        rule = evaluation.rule
        evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 4.5, resourceTitle: "Weekly")
        XCTAssertNil(evaluation.alert)
        rule = evaluation.rule
        evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 100, resourceTitle: "Weekly")
        XCTAssertTrue(evaluation.recovered)
        rule = evaluation.rule
        evaluation = BalanceNotificationThresholdEvaluator.evaluate(rule: rule, value: 4, resourceTitle: "Weekly")
        XCTAssertEqual(evaluation.alert?.stage, .second)
    }

    func testSettingsStorePersistsGlobalAgentProviderAndRules() {
        let suiteName = "BalanceNotificationCoordinatorTests.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let key = BalanceNotificationResourceKey(agent: .gpt, providerID: "openai", resourceID: "five-hour")
        let store = BalanceNotificationSettingsStore(defaults: defaults)
        store.update { settings in
            settings.globalEnabled = true
            settings.setAgentEnabled(true, for: .gpt)
            settings.setProviderEnabled(true, for: .gpt, providerID: "openai")
            settings.upsert(BalanceNotificationResourceRule(key: key, kind: .quotaPercent, firstThreshold: 25))
        }

        let reloaded = BalanceNotificationSettingsStore(defaults: defaults).settings
        XCTAssertTrue(reloaded.globalEnabled)
        XCTAssertTrue(reloaded.isAgentEnabled(.gpt))
        XCTAssertTrue(reloaded.isProviderEnabled(.gpt, providerID: "openai"))
        XCTAssertEqual(reloaded.rule(for: key)?.firstThreshold, 25)
    }

    func testSettingsChangesDoNotDeliverSynchronously() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.SettingsChanges.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        let snapshot = Snapshot.official(
            "Provider",
            10,
            "Weekly",
            nil,
            Date(),
            windows: [
                OfficialQuotaWindow(
                    kind: .fiveHour,
                    remaining: 18,
                    label: "5h",
                    daysText: "5h",
                    reset: nil,
                    durationSeconds: nil
                )
            ]
        )

        // Store a low snapshot while notifications are not configured yet.
        coordinator.process(snapshot: snapshot, agent: .gpt, providerID: "openai")
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .gpt)
        coordinator.setProviderEnabled(true, agent: .gpt, providerID: "openai")

        XCTAssertTrue(client.deliveries.isEmpty)

        // A refresh evaluates the new settings without waiting for the settings check.
        coordinator.process(snapshot: snapshot, agent: .gpt, providerID: "openai")
        XCTAssertEqual(client.deliveries.count, 1)
    }

    func testStaleSnapshotKeptAfterRateLimitNeverAlertsOrChangesThresholdState() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.Stale.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        func snapshot(_ remaining: Double, stale: Bool = false) -> Snapshot {
            var snapshot = Snapshot.official("Claude Official", remaining, "5h", nil, Date(), windows: [
                OfficialQuotaWindow(kind: .fiveHour, remaining: remaining, label: "5h", daysText: "5h",
                    reset: nil, durationSeconds: nil)
            ])
            if stale { snapshot.staleReason = "HTTP 429" }
            return snapshot
        }

        coordinator.process(snapshot: snapshot(18), agent: .claude, providerID: "claude-official")
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .claude)
        coordinator.setProviderEnabled(true, agent: .claude, providerID: "claude-official")

        coordinator.process(snapshot: snapshot(18, stale: true), agent: .claude, providerID: "claude-official")
        XCTAssertTrue(client.deliveries.isEmpty, "a kept 429 snapshot is not a new sample after a settings change")
        coordinator.process(snapshot: snapshot(18), agent: .claude, providerID: "claude-official")
        XCTAssertEqual(client.deliveries.count, 1, "the next real refresh alerts")

        coordinator.process(snapshot: snapshot(100, stale: true), agent: .claude, providerID: "claude-official")
        coordinator.process(snapshot: snapshot(18), agent: .claude, providerID: "claude-official")
        XCTAssertEqual(client.deliveries.count, 1, "stale data must not re-arm the threshold")

        coordinator.process(snapshot: snapshot(100), agent: .claude, providerID: "claude-official")
        coordinator.process(snapshot: snapshot(18), agent: .claude, providerID: "claude-official")
        XCTAssertEqual(client.deliveries.count, 2, "a real recovery re-arms the reminder")
    }

    func testPermissionRecheckDuringRateLimitDoesNotAlertFromLastRealSample() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.StaleRecheck.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        func snapshot(_ remaining: Double, stale: Bool = false) -> Snapshot {
            var snapshot = Snapshot.official("Claude Official", remaining, "5h", nil, Date(), windows: [
                OfficialQuotaWindow(kind: .fiveHour, remaining: remaining, label: "5h", daysText: "5h",
                    reset: nil, durationSeconds: nil)
            ])
            if stale { snapshot.staleReason = "HTTP 429" }
            return snapshot
        }

        // Real low quota while notifications are off, then the user enables them.
        coordinator.process(snapshot: snapshot(18), agent: .claude, providerID: "claude-official")
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .claude)
        coordinator.setProviderEnabled(true, agent: .claude, providerID: "claude-official")
        XCTAssertTrue(client.deliveries.isEmpty)

        // The next refresh is rate-limited; reactivating the app re-checks permission.
        coordinator.process(snapshot: snapshot(18, stale: true), agent: .claude, providerID: "claude-official")
        coordinator.refreshPermission()
        XCTAssertTrue(client.deliveries.isEmpty, "a permission re-check must not treat the pre-429 sample as current")

        // The first successful refresh is a real sample and alerts normally.
        coordinator.process(snapshot: snapshot(18), agent: .claude, providerID: "claude-official")
        XCTAssertEqual(client.deliveries.count, 1)
    }

    func testClaudeAccountSwitchInvalidatesPreviousAccountSampleUntilNewAccountRefreshes() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.AccountSwitch.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        func snapshot(_ remaining: Double) -> Snapshot {
            .official("Claude Official", remaining, "5h", nil, Date(), windows: [
                OfficialQuotaWindow(kind: .fiveHour, remaining: remaining, label: "5h", daysText: "5h",
                    reset: nil, durationSeconds: nil)
            ])
        }

        // Account A's real low sample is stored while notifications are off.
        coordinator.process(snapshot: snapshot(18), agent: .claude, providerID: "claude-official")
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .claude)
        coordinator.setProviderEnabled(true, agent: .claude, providerID: "claude-official")
        XCTAssertTrue(client.deliveries.isEmpty)

        // Switch to account B; its first request fails with an error card (no snapshot).
        coordinator.invalidateCurrentSamples(agent: .claude, providerIDs: ["claude-official"])
        coordinator.refreshPermission()
        XCTAssertTrue(client.deliveries.isEmpty, "account A's sample must not alert for account B")

        // Account B's first successful refresh is evaluated normally.
        coordinator.process(snapshot: snapshot(18), agent: .claude, providerID: "claude-official")
        XCTAssertEqual(client.deliveries.count, 1)
    }

    func testCrossingProgressIsIsolatedPerAccountWhileThresholdsAreShared() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.AccountProgress.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .claude)
        coordinator.setProviderEnabled(true, agent: .claude, providerID: "claude-official")
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "claude-official", resourceID: "five-hour")
        coordinator.updateRule(key: key, kind: .quotaPercent, unit: "%") { $0.recoveryEnabled = true }
        func process(_ remaining: Double, account: String) {
            var snapshot = Snapshot.official("Claude Official", remaining, "5h", nil, Date(), windows: [
                OfficialQuotaWindow(kind: .fiveHour, remaining: remaining, label: "5h", daysText: "5h",
                    reset: nil, durationSeconds: 18_000)
            ])
            snapshot.notificationAccountScope = account
            coordinator.setCurrentAccountScope(account, agent: .claude)
            coordinator.process(snapshot: snapshot, agent: .claude, providerID: "claude-official")
        }

        process(80, account: "A")
        process(18, account: "A")
        XCTAssertEqual(client.deliveries.count, 1, "account A crosses the first threshold")

        process(18, account: "B")
        XCTAssertEqual(client.deliveries.count, 2, "account B's own first crossing still alerts")
        process(80, account: "B")
        XCTAssertEqual(client.deliveries.count, 3, "B recovers from B's own alert")
        process(90, account: "B")
        XCTAssertEqual(client.deliveries.count, 3)

        process(18, account: "A")
        XCTAssertEqual(client.deliveries.count, 3, "returning to A restores A's progress: no duplicate first alert")

        // Account C starts high while A is still alerted: never A's recovery.
        process(80, account: "C")
        XCTAssertEqual(client.deliveries.count, 3, "another account's normal quota is not A's recovery")

        // A shared threshold change starts a fresh cycle for every account.
        coordinator.updateRule(key: key, kind: .quotaPercent, unit: "%") { $0.firstThreshold = 25 }
        process(18, account: "A")
        XCTAssertEqual(client.deliveries.count, 4)
    }

    func testApplyGlobalRulesRestoresInheritanceWithoutReenablingResources() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.ApplyGlobalRules.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let key = BalanceNotificationResourceKey(
            agent: .gpt,
            providerID: "provider-a",
            resourceID: "five-hour"
        )
        let orphanKey = BalanceNotificationResourceKey(
            agent: .gpt,
            providerID: "deleted-provider",
            resourceID: "five-hour"
        )
        let store = BalanceNotificationSettingsStore(defaults: defaults)
        store.update { settings in
            settings.upsert(BalanceNotificationResourceRule(
                key: key,
                kind: .quotaPercent,
                enabled: false,
                firstThreshold: 10,
                secondEnabled: true,
                secondThreshold: 2,
                usesGlobalDefaults: false
            ))
            settings.upsert(BalanceNotificationResourceRule(
                key: orphanKey,
                kind: .quotaPercent,
                enabled: false,
                firstThreshold: 8,
                secondEnabled: true,
                secondThreshold: 3,
                usesGlobalDefaults: false
            ))
        }

        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.applyGlobalRules(to: .gpt)

        let restored = try! XCTUnwrap(coordinator.settings.rule(for: key))
        XCTAssertFalse(restored.enabled)
        XCTAssertTrue(restored.usesGlobalDefaults)
        XCTAssertEqual(restored.firstThreshold, coordinator.settings.globalFiveHourFirstThreshold)
        XCTAssertEqual(restored.secondThreshold, coordinator.settings.globalFiveHourSecondThreshold)
        XCTAssertEqual(restored.secondEnabled, coordinator.settings.globalFiveHourSecondThreshold > 0)

        let orphan = try! XCTUnwrap(coordinator.settings.rule(for: orphanKey))
        XCTAssertFalse(orphan.enabled)
        XCTAssertTrue(orphan.usesGlobalDefaults)
        XCTAssertEqual(orphan.firstThreshold, coordinator.settings.globalFiveHourFirstThreshold)
        XCTAssertFalse(coordinator.settings.hasCustomRules(for: .gpt))
    }

    func testProviderOffDoesNotDeliverAndRearmsAfterReset() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.ProviderGate.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .gpt)
        coordinator.setProviderEnabled(true, agent: .gpt, providerID: "openai")
        let weeklyKey = BalanceNotificationResourceKey(
            agent: .gpt,
            providerID: "openai",
            resourceID: "weekly"
        )
        coordinator.updateRule(key: weeklyKey, kind: .quotaPercent, unit: "%") { rule in
            rule.firstThreshold = 20
            rule.secondEnabled = true
            rule.secondThreshold = 5
        }

        func snapshot(_ fiveHour: Double, _ weekly: Double) -> Snapshot {
            Snapshot.official(
                "Provider",
                weekly,
                "Weekly",
                nil,
                Date(),
                windows: [
                    OfficialQuotaWindow(
                        kind: .fiveHour,
                        remaining: fiveHour,
                        label: "5h",
                        daysText: "5h",
                        reset: nil,
                        durationSeconds: nil
                    ),
                    OfficialQuotaWindow(
                        kind: .sevenDay,
                        remaining: weekly,
                        label: "Weekly",
                        daysText: "Weekly",
                        reset: nil,
                        durationSeconds: nil
                    )
                ]
            )
        }

        coordinator.process(snapshot: snapshot(80, 21), agent: .gpt, providerID: "openai")
        coordinator.process(snapshot: snapshot(80, 19), agent: .gpt, providerID: "openai")
        coordinator.process(snapshot: snapshot(80, 4), agent: .gpt, providerID: "openai")
        XCTAssertEqual(client.deliveries.count, 2)
        XCTAssertEqual(coordinator.settings.rule(for: weeklyKey)?.stage, .second)

        coordinator.setProviderEnabled(false, agent: .gpt, providerID: "openai")
        coordinator.process(snapshot: snapshot(80, 4), agent: .gpt, providerID: "openai")
        XCTAssertEqual(client.deliveries.count, 2, "Provider OFF must not deliver")
        XCTAssertEqual(coordinator.settings.rule(for: weeklyKey)?.stage, .second)

        coordinator.process(snapshot: snapshot(80, 100), agent: .gpt, providerID: "openai")
        XCTAssertEqual(client.deliveries.count, 2, "reset while Provider is OFF must not deliver")
        XCTAssertEqual(coordinator.settings.rule(for: weeklyKey)?.stage, .normal)

        coordinator.setProviderEnabled(true, agent: .gpt, providerID: "openai")
        coordinator.process(snapshot: snapshot(80, 15), agent: .gpt, providerID: "openai")
        XCTAssertEqual(client.deliveries.count, 3, "re-armed cycle should first-alert after Provider ON")
        XCTAssertEqual(coordinator.settings.rule(for: weeklyKey)?.stage, .first)
    }

    func testPermissionDenialKeepsConfigurationAndCoalescesAgentResources() {
        let client = FakeBalanceNotificationClient(status: .unknown, requestResult: false)
        let suiteName = "BalanceNotificationCoordinatorTests.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        XCTAssertEqual(coordinator.permissionState, .denied)
        XCTAssertTrue(coordinator.settings.globalEnabled)
        XCTAssertEqual(client.deliveries.count, 0)

        let authorized = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let live = BalanceNotificationCoordinator(defaults: defaults, client: authorized)
        live.setAgentEnabled(true, agent: .claude)
        live.setProviderEnabled(true, agent: .claude, providerID: "provider-a")
        let snapshot = Snapshot.official(
            "Provider A",
            10,
            "Weekly",
            nil,
            Date(),
            windows: [
                OfficialQuotaWindow(kind: .fiveHour, remaining: 18, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil),
                OfficialQuotaWindow(kind: .sevenDay, remaining: 17, label: "Weekly", daysText: "Weekly", reset: nil, durationSeconds: nil)
            ]
        )
        live.process(snapshot: snapshot, agent: .claude, providerID: "provider-a")
        XCTAssertEqual(authorized.deliveries.count, 1, "same-agent resources should be coalesced")
        XCTAssertEqual(
            authorized.deliveries[0].title,
            tr("notifications.batch_alert_title", arguments: ["Claude", "2"])
        )
        XCTAssertEqual(
            authorized.deliveries[0].body,
            [
                tr("notifications.low_item", arguments: [tr("notifications.five_hour_short"), "18%", "20%"])
                    + tr("notifications.item_separator")
                    + tr("notifications.low_item", arguments: [tr("notifications.seven_day_short"), "17%", "20%"]),
                tr("notifications.account_line", arguments: ["Provider A"])
            ].joined(separator: "\n")
        )
        XCTAssertEqual(authorized.deliveries[0].identifier, "balancebar.alert.claude.provider-a.batch")
        XCTAssertEqual(authorized.deliveries[0].threadIdentifier, "balancebar.agent.claude")
        XCTAssertEqual(authorized.deliveries[0].categoryIdentifier, SystemBalanceNotificationClient.quotaAlertCategoryIdentifier)
        XCTAssertNil(authorized.deliveries[0].userInfo["balancebar.resource"])
        XCTAssertEqual(authorized.deliveries[0].userInfo["balancebar.provider"] as? String, "provider-a")
        XCTAssertFalse(authorized.deliveries[0].body.contains("⟦"))
    }

    func testDeliveredNotificationBodiesUseExactLocalizedValuesAndBalanceFormat() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.Bodies.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .gpt)
        coordinator.setProviderEnabled(true, agent: .gpt, providerID: "openai")
        coordinator.process(
            snapshot: Snapshot.official(
                "OpenAI",
                18,
                "5h",
                nil,
                Date(),
                windows: [
                    OfficialQuotaWindow(
                        kind: .fiveHour,
                        remaining: 18,
                        label: "5h",
                        daysText: "5h",
                        reset: nil,
                        durationSeconds: nil
                    )
                ]
            ),
            agent: .gpt,
            providerID: "openai"
        )
        XCTAssertEqual(client.deliveries.count, 1)
        XCTAssertEqual(
            client.deliveries[0].title,
            tr("notifications.quota_alert_title", arguments: ["ChatGPT", tr(.notificationFiveHour), "18%"])
        )
        XCTAssertEqual(
            client.deliveries[0].body,
            tr("notifications.quota_alert_body", arguments: ["20%", "OpenAI"])
        )
        XCTAssertEqual(client.deliveries[0].identifier, "balancebar.alert.gpt.openai.five-hour")
        XCTAssertEqual(client.deliveries[0].threadIdentifier, "balancebar.agent.gpt")
        XCTAssertEqual(client.deliveries[0].categoryIdentifier, SystemBalanceNotificationClient.quotaAlertCategoryIdentifier)
        XCTAssertEqual(client.deliveries[0].userInfo["balancebar.resource"] as? String, "five-hour")
        XCTAssertEqual(client.deliveries[0].userInfo["balancebar.provider"] as? String, "openai")
        XCTAssertFalse(client.deliveries[0].body.contains("⟦"))
        XCTAssertFalse(client.deliveries[0].body.contains("5h"))

        coordinator.setAgentEnabled(true, agent: .grok)
        coordinator.setProviderEnabled(true, agent: .grok, providerID: "grok-1")
        coordinator.process(
            snapshot: Snapshot.balance("Grok Custom", 1.23, "USD", nil, Date()),
            agent: .grok,
            providerID: "grok-1"
        )
        XCTAssertEqual(client.deliveries.count, 2)
        XCTAssertEqual(
            client.deliveries[1].title,
            tr("notifications.balance_alert_title", arguments: ["Grok Custom", "$1.23"])
        )
        XCTAssertEqual(
            client.deliveries[1].body,
            tr("notifications.balance_alert_body", arguments: ["$5.00", "Grok"])
        )
        XCTAssertEqual(client.deliveries[1].identifier, "balancebar.alert.grok.grok-1.balance")
        XCTAssertEqual(client.deliveries[1].categoryIdentifier, SystemBalanceNotificationClient.quotaAlertCategoryIdentifier)
        XCTAssertFalse(client.deliveries[1].body.contains("1.23 USD"))
        XCTAssertFalse(client.deliveries[1].body.contains("USD1.23"))
        XCTAssertFalse(client.deliveries[1].body.contains("⟦"))
        XCTAssertEqual(
            tr("notifications.quota_alert_title", arguments: ["Claude", "5 小时额度", "18%"], language: .simplifiedChinese),
            "Claude 5 小时额度只剩 18%"
        )
        XCTAssertEqual(
            tr("notifications.balance_alert_body", arguments: ["$1.00", "Grok"], language: .traditionalChineseTaiwan),
            "低於提醒線 $1.00，影響 Grok"
        )
    }

    func testRepeatedQuotaStagesReuseIdentifierAndKeepResourceRouting() throws {
        let suite = "BalanceNotificationCoordinatorTests.StableIdentifier.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "claude-official", resourceID: "five-hour")

        func sample(_ remaining: Double) -> Snapshot {
            .official("Claude Official", remaining, "5h", nil, Date(), windows: [
                .init(kind: .fiveHour, remaining: remaining, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil)
            ])
        }
        coordinator.process(snapshot: sample(18), agent: .claude, providerID: key.providerID)
        coordinator.process(snapshot: sample(4), agent: .claude, providerID: key.providerID)

        XCTAssertEqual(client.deliveries.count, 2)
        XCTAssertEqual(client.deliveries[0].identifier, "balancebar.alert.claude.claude-official.five-hour")
        XCTAssertEqual(client.deliveries[1].identifier, client.deliveries[0].identifier)
        XCTAssertEqual(client.deliveries[0].title, tr("notifications.quota_alert_title", arguments: [
            "Claude", tr(.notificationFiveHour), "18%"
        ]))
        XCTAssertEqual(client.deliveries[1].title, tr("notifications.quota_alert_title", arguments: [
            "Claude", tr(.notificationFiveHour), "4%"
        ]))
        XCTAssertEqual(client.deliveries[1].body,
                       tr("notifications.quota_alert_body", arguments: ["5%", "Claude Official"]))
        XCTAssertEqual(client.deliveries[1].threadIdentifier, "balancebar.agent.claude")
        XCTAssertEqual(client.deliveries[1].userInfo["balancebar.agent"] as? String, "claude")
        XCTAssertEqual(client.deliveries[1].userInfo["balancebar.route"] as? String, "agent-window")
        XCTAssertEqual(client.deliveries[1].userInfo["balancebar.provider"] as? String, "claude-official")
        XCTAssertEqual(client.deliveries[1].userInfo["balancebar.resource"] as? String, "five-hour")
    }

    func testPermissionReplayUsesExplicitProviderName() throws {
        let suite = "BalanceNotificationCoordinatorTests.ProviderNameReplay.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .denied, requestResult: false)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        let snapshot = Snapshot.official("Claude Official", 18, "5h", nil, Date(), windows: [
            .init(kind: .fiveHour, remaining: 18, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil)
        ])
        coordinator.process(snapshot: snapshot, agent: .claude, providerID: "work", providerName: "Work Claude")
        XCTAssertTrue(client.deliveries.isEmpty)

        client.status = .authorized
        coordinator.refreshPermission()
        let delivery = try XCTUnwrap(client.deliveries.first)
        XCTAssertEqual(client.deliveries.count, 1)
        XCTAssertEqual(delivery.body, tr("notifications.quota_alert_body", arguments: ["20%", "Work Claude"]))
    }

    func testMixedBatchKeepsRecoveryAndLowQuotaLines() throws {
        let suite = "BalanceNotificationCoordinatorTests.MixedBatch.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "work", resourceID: "five-hour")
        coordinator.updateRule(key: key, kind: .quotaPercent, unit: "%") { $0.recoveryEnabled = true }

        func sample(_ fiveHour: Double, _ weekly: Double) -> Snapshot {
            .official("Work Claude", weekly, "Weekly", nil, Date(), windows: [
                .init(kind: .fiveHour, remaining: fiveHour, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil),
                .init(kind: .sevenDay, remaining: weekly, label: "Weekly", daysText: "Weekly", reset: nil, durationSeconds: nil)
            ])
        }
        coordinator.process(snapshot: sample(18, 63), agent: .claude, providerID: "work")
        coordinator.process(snapshot: sample(63, 18), agent: .claude, providerID: "work")

        XCTAssertEqual(client.deliveries.count, 2)
        let batch = try XCTUnwrap(client.deliveries.last)
        XCTAssertEqual(batch.identifier, "balancebar.alert.claude.work.batch")
        XCTAssertEqual(batch.title, tr("notifications.quota_alert_title", arguments: [
            "Claude", tr(.notificationSevenDay), "18%"
        ]))
        XCTAssertEqual(batch.body, [
            tr("notifications.quota_alert_body", arguments: ["20%", "Work Claude"]),
            tr("notifications.recovered_items", arguments: [tr("notifications.five_hour_short") + " 63%"])
        ].joined(separator: "\n"))
    }

    func testRecoveryNotificationUsesProviderScopedIdentifierAndNoActions() throws {
        let suite = "BalanceNotificationCoordinatorTests.RecoveryDelivery.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "provider-a", resourceID: "five-hour")
        coordinator.updateRule(key: key, kind: .quotaPercent, unit: "%") { $0.recoveryEnabled = true }
        coordinator.process(snapshot: .official("Claude Official", 18, "5h", nil, Date(), windows: [
            .init(kind: .fiveHour, remaining: 18, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil)
        ]), agent: .claude, providerID: "provider-a")
        coordinator.process(snapshot: .official("Claude Official", 63, "5h", nil, Date(), windows: [
            .init(kind: .fiveHour, remaining: 63, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil)
        ]), agent: .claude, providerID: "provider-a")

        XCTAssertEqual(client.deliveries.count, 2)
        XCTAssertEqual(client.deliveries[1].identifier, "balancebar.recovered.claude.provider-a")
        XCTAssertNil(client.deliveries[1].categoryIdentifier)
        XCTAssertEqual(client.deliveries[1].body, tr("notifications.recovery_line", arguments: [
            tr(.notificationFiveHour), "63%"
        ]))
    }

    func testNotificationActionsAndTestReminder() throws {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(client: client)
        var openedAgent: BalanceNotificationAgent?
        var openedRoute: String?
        coordinator.onOpenAgent = { openedAgent = $0.first }
        coordinator.onOpenNotificationSettings = { openedRoute = $0 }
        let userInfo: [AnyHashable: Any] = [
            "balancebar.agent": "claude",
            "balancebar.route": "agent-window",
            "balancebar.provider": "provider A",
            "balancebar.resource": "five-hour"
        ]

        client.simulateResponse(userInfo, actionIdentifier: "com.apple.UNNotificationDefaultActionIdentifier")
        XCTAssertEqual(openedAgent, .claude)
        client.simulateResponse(userInfo, actionIdentifier: SystemBalanceNotificationClient.pauseActionIdentifier)
        XCTAssertEqual(coordinator.settings.pauseUntil?.timeIntervalSinceNow ?? 0, 3_600, accuracy: 5)
        client.simulateResponse(userInfo, actionIdentifier: SystemBalanceNotificationClient.openSettingsActionIdentifier)
        XCTAssertEqual(openedRoute, "notifications/agent/claude/provider%20A/five-hour")

        openedRoute = nil
        var providerOnlyInfo = userInfo
        providerOnlyInfo.removeValue(forKey: "balancebar.resource")
        client.simulateResponse(providerOnlyInfo, actionIdentifier: SystemBalanceNotificationClient.openSettingsActionIdentifier)
        XCTAssertEqual(openedRoute, "notifications/agent/claude/provider%20A")

        coordinator.setGlobalEnabled(false)
        coordinator.pause(for: 3_600)
        coordinator.sendTestNotification()
        XCTAssertEqual(client.deliveries.count, 1)
        XCTAssertEqual(client.deliveries[0].identifier, "balancebar.test")
        XCTAssertEqual(client.deliveries[0].title, tr("notifications.test_title"))
        XCTAssertEqual(client.deliveries[0].body, tr("notifications.test_body"))
        XCTAssertEqual(client.deliveries[0].threadIdentifier, "balancebar.test")
        XCTAssertNil(client.deliveries[0].categoryIdentifier)
    }

    func testAlertStyleFollowsSystemSettings() throws {
        XCTAssertEqual(Bundle(for: BalanceNotificationCoordinator.self).object(forInfoDictionaryKey: "NSUserNotificationAlertStyle") as? String,
                       "alert", "new installs ask macOS for notifications that stay on screen")
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        client.style = .banner
        let coordinator = BalanceNotificationCoordinator(client: client)
        XCTAssertEqual(coordinator.alertStyle, .banner)
        var changes = 0
        coordinator.onPermissionStateChanged = { _ in changes += 1 }
        client.style = .persistent
        coordinator.refreshPermission()
        XCTAssertEqual(coordinator.alertStyle, .persistent)
        XCTAssertGreaterThan(changes, 0, "an open settings page must refresh")
        client.status = .denied
        coordinator.refreshPermission()
        XCTAssertNil(coordinator.alertStyle)
    }

    func testTestReminderRequiresAuthorizedPermission() {
        let client = FakeBalanceNotificationClient(status: .denied, requestResult: false)
        let coordinator = BalanceNotificationCoordinator(client: client)
        coordinator.sendTestNotification()
        XCTAssertTrue(client.deliveries.isEmpty)
    }

    func testMonitoredAssistantClientsFollowGlobalAndAgentGates() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.Monitored.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        BalanceNotificationSettingsStore(defaults: defaults).update {
            $0.unlistedProvidersEnabled = false
        }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        XCTAssertEqual(coordinator.monitoredAssistantClients(), [])

        coordinator.setGlobalEnabled(true)
        XCTAssertEqual(coordinator.monitoredAssistantClients(), [])

        coordinator.setAgentEnabled(true, agent: .claude)
        coordinator.setAgentEnabled(true, agent: .grok)
        coordinator.setAgentEnabled(true, agent: .gemini)
        XCTAssertEqual(coordinator.monitoredAssistantClients(), [])

        coordinator.setProviderEnabled(true, agent: .claude, providerID: "claude-1")
        coordinator.setProviderEnabled(false, agent: .claude, providerID: "claude-2")
        coordinator.setProviderEnabled(true, agent: .grok, providerID: "grok-1")
        XCTAssertEqual(Set(coordinator.monitoredAssistantClients()), [.claude, .grok])
        let claudeTarget = coordinator.monitoredNotificationTargets().first { $0.client == .claude }
        XCTAssertEqual(claudeTarget?.providerIDs, ["claude-1"])
        let grokTarget = coordinator.monitoredNotificationTargets().first { $0.client == .grok }
        XCTAssertEqual(grokTarget?.providerIDs, ["grok-1"])

        coordinator.setAgentEnabled(false, agent: .claude)
        XCTAssertEqual(Set(coordinator.monitoredAssistantClients()), [.grok])
        XCTAssertNil(coordinator.monitoredNotificationTargets().first { $0.client == .claude })
    }

    func testMonitoredTargetsKeepDisabledProvidersUntilRecovery() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.PendingRearm.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        BalanceNotificationSettingsStore(defaults: defaults).update {
            $0.unlistedProvidersEnabled = false
        }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .claude)
        coordinator.setProviderEnabled(true, agent: .claude, providerID: "claude-1")
        coordinator.setProviderEnabled(false, agent: .claude, providerID: "claude-2")
        let weeklyKey = BalanceNotificationResourceKey(
            agent: .claude,
            providerID: "claude-1",
            resourceID: "weekly"
        )
        coordinator.updateRule(key: weeklyKey, kind: .quotaPercent, unit: "%") { rule in
            rule.firstThreshold = 20
            rule.secondEnabled = true
            rule.secondThreshold = 5
        }

        func snapshot(_ weekly: Double) -> Snapshot {
            Snapshot.official(
                "Claude",
                weekly,
                "Weekly",
                nil,
                Date(),
                windows: [
                    OfficialQuotaWindow(
                        kind: .fiveHour,
                        remaining: 80,
                        label: "5h",
                        daysText: "5h",
                        reset: nil,
                        durationSeconds: nil
                    ),
                    OfficialQuotaWindow(
                        kind: .sevenDay,
                        remaining: weekly,
                        label: "Weekly",
                        daysText: "Weekly",
                        reset: nil,
                        durationSeconds: nil
                    )
                ]
            )
        }

        coordinator.process(snapshot: snapshot(21), agent: .claude, providerID: "claude-1")
        coordinator.process(snapshot: snapshot(19), agent: .claude, providerID: "claude-1")
        coordinator.process(snapshot: snapshot(4), agent: .claude, providerID: "claude-1")
        XCTAssertEqual(coordinator.settings.rule(for: weeklyKey)?.stage, .second)

        coordinator.setProviderEnabled(false, agent: .claude, providerID: "claude-1")
        let pending = coordinator.monitoredNotificationTargets().first { $0.client == .claude }
        XCTAssertEqual(pending?.providerIDs, ["claude-1"])
        XCTAssertFalse(pending?.providerIDs?.contains("claude-2") ?? true)

        coordinator.process(snapshot: snapshot(100), agent: .claude, providerID: "claude-1")
        XCTAssertEqual(coordinator.settings.rule(for: weeklyKey)?.stage, .normal)
        XCTAssertEqual(
            coordinator.monitoredNotificationTargets().first { $0.client == .claude },
            nil
        )
    }

    func testMonitoredTargetsKeepPendingProvidersWhenAgentIsOff() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let suiteName = "BalanceNotificationCoordinatorTests.AgentPendingRearm.\(UUID().uuidString)"
        let defaults = try! XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .claude)
        coordinator.setProviderEnabled(true, agent: .claude, providerID: "claude-1")
        coordinator.setProviderEnabled(false, agent: .claude, providerID: "claude-2")
        let weeklyKey = BalanceNotificationResourceKey(
            agent: .claude,
            providerID: "claude-1",
            resourceID: "weekly"
        )
        coordinator.updateRule(key: weeklyKey, kind: .quotaPercent, unit: "%") { rule in
            rule.firstThreshold = 20
            rule.secondEnabled = true
            rule.secondThreshold = 5
        }

        func snapshot(_ weekly: Double) -> Snapshot {
            Snapshot.official(
                "Claude",
                weekly,
                "Weekly",
                nil,
                Date(),
                windows: [
                    OfficialQuotaWindow(
                        kind: .fiveHour,
                        remaining: 80,
                        label: "5h",
                        daysText: "5h",
                        reset: nil,
                        durationSeconds: nil
                    ),
                    OfficialQuotaWindow(
                        kind: .sevenDay,
                        remaining: weekly,
                        label: "Weekly",
                        daysText: "Weekly",
                        reset: nil,
                        durationSeconds: nil
                    )
                ]
            )
        }

        coordinator.process(snapshot: snapshot(21), agent: .claude, providerID: "claude-1")
        coordinator.process(snapshot: snapshot(19), agent: .claude, providerID: "claude-1")
        coordinator.process(snapshot: snapshot(4), agent: .claude, providerID: "claude-1")
        XCTAssertEqual(coordinator.settings.rule(for: weeklyKey)?.stage, .second)

        coordinator.setAgentEnabled(false, agent: .claude)
        let pending = coordinator.monitoredNotificationTargets().first { $0.client == .claude }
        XCTAssertEqual(pending?.providerIDs, ["claude-1"])
        XCTAssertFalse(pending?.providerIDs?.contains("claude-2") ?? true)

        coordinator.process(snapshot: snapshot(100), agent: .claude, providerID: "claude-1")
        XCTAssertEqual(coordinator.settings.rule(for: weeklyKey)?.stage, .normal)
        XCTAssertEqual(client.deliveries.count, 2, "Agent OFF must not deliver during reset")
        XCTAssertEqual(
            coordinator.monitoredNotificationTargets().first { $0.client == .claude },
            nil
        )
        XCTAssertFalse(coordinator.settings.isAgentEnabled(.claude))
    }

    func testNotificationClickRoutesOnlyToAgentCallback() {
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(client: client)
        var opened: [BalanceNotificationAgent] = []
        coordinator.onOpenAgent = { opened = $0 }
        client.simulateResponse(["balancebar.agent": "grok", "balancebar.route": "agent-window"])
        XCTAssertEqual(opened, [.grok])
    }
}

/// Several API keys can draw on one wallet, within an Agent or across Agents.
final class BalanceNotificationWalletTests: XCTestCase {
    private var client: FakeBalanceNotificationClient!
    private var coordinator: BalanceNotificationCoordinator!

    override func setUpWithError() throws {
        let suite = "BalanceNotificationWalletTests.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        // Tests flush held alerts themselves.
        coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client, walletAlertDelay: 600, settingsCheckDelay: 600)
        coordinator.setGlobalEnabled(true)
        coordinator.updateGlobalRule(resourceID: "balance", kind: .balance, firstThreshold: 1, secondThreshold: 0.5)
        coordinator.runSettingsCheck()
    }

    private func send(_ value: Double, _ agent: BalanceNotificationAgent, _ id: String, name: String = "tokenshop",
                      site: String? = "tokenshop.test", website: String? = "https://tokenshop.test/console") {
        var snapshot = Snapshot.balance(name, value, "USD", nil, Date())
        snapshot.notificationContext = .init(walletSites: Set([site].compactMap { $0 }), websiteURL: website.flatMap(URL.init(string:)))
        coordinator.process(snapshot: snapshot, agent: agent, providerID: id, providerName: name)
    }

    private func setLines(_ first: Double, _ second: Double, _ agent: BalanceNotificationAgent, _ id: String) {
        coordinator.updateRule(key: .init(agent: agent, providerID: id, resourceID: "balance"), kind: .balance, unit: "USD") {
            $0.firstThreshold = first
            $0.secondThreshold = second
            $0.secondEnabled = second > 0
        }
    }

    private func body(_ line: String, _ agents: String) -> String {
        tr("notifications.balance_alert_body", arguments: [line, agents])
    }

    private var chatGPTAndGrok: String { tr("notifications.list_last", arguments: ["ChatGPT", "Grok"]) }

    func testOneRoundGivesOneReminderPerWalletAndNamesEveryAgent() throws {
        send(0.31, .gpt, "a")
        send(0.31, .gpt, "b", name: "tokenshop pro")
        send(0.31, .grok, "c")
        send(0.62, .gpt, "z", name: "znbcode", site: "znbcode.test")
        XCTAssertTrue(client.deliveries.isEmpty, "alerts wait for the rest of the round")
        coordinator.flushWalletAlerts()

        XCTAssertEqual(client.deliveries.count, 2)
        let shared = try XCTUnwrap(client.deliveries.first)
        XCTAssertEqual(shared.title, tr("notifications.balance_alert_title", arguments: ["tokenshop", "$0.31"]))
        XCTAssertEqual(shared.body, body("$0.50", chatGPTAndGrok), "a drop past both lines names the lower one")
        XCTAssertEqual(shared.identifier, "balancebar.alert.gpt.a.balance")
        XCTAssertEqual(shared.userInfo["balancebar.agents"] as? [String], ["gpt", "grok"])
        XCTAssertEqual(client.deliveries[1].body, body("$1.00", "ChatGPT"))
    }

    func testAPIAddressesOfOneRelayShareAWalletThroughTheirWebsite() throws {
        func sites(_ api: String, website: String) throws -> Set<String> {
            try XCTUnwrap(BalanceQuery.make(
                settingsText: #"{"apiKey":"k","baseUrl":"\#(api)"}"#,
                metaText: #"{"usage_script":{"enabled":true,"code":"fetch({ url: \"{{baseUrl}}/v1/usage\" })"}}"#,
                websiteText: website, appType: "codex")).notificationContext.walletSites
        }
        let first = try sites("https://api.relay.test", website: "https://www.relay.test/console")
        let second = try sites("https://mirror.other.test", website: "https://relay.test")
        XCTAssertEqual(first, ["api.relay.test", "relay.test"])
        XCTAssertEqual(second, ["mirror.other.test", "relay.test"])
        for (agent, id, sites) in [(BalanceNotificationAgent.gpt, "a", first), (.grok, "b", second)] {
            var snapshot = Snapshot.balance("relay", 0.8, "USD", nil, Date())
            snapshot.notificationContext.walletSites = sites
            coordinator.process(snapshot: snapshot, agent: agent, providerID: id, providerName: "relay")
        }
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.body), [body("$1.00", chatGPTAndGrok)])
    }

    func testRaisingTheLineChecksTheKnownBalanceOnceEditingStops() {
        send(3, .gpt, "a")
        send(3, .grok, "b")
        coordinator.flushWalletAlerts()
        for line in [2.0, 4, 6] {
            coordinator.updateGlobalRule(resourceID: "balance", kind: .balance, firstThreshold: line, secondThreshold: 0.5)
        }
        XCTAssertTrue(client.deliveries.isEmpty, "nothing is sent while editing")
        coordinator.runSettingsCheck()
        XCTAssertEqual(client.deliveries.map(\.body), [body("$6.00", chatGPTAndGrok)])

        coordinator.runSettingsCheck()
        coordinator.setProviderEnabled(false, agent: .gpt, providerID: "a")
        coordinator.setProviderEnabled(true, agent: .gpt, providerID: "a")
        coordinator.runSettingsCheck()
        XCTAssertEqual(client.deliveries.count, 1, "a line that was already reported stays silent")
    }

    func testSettingsCheckRunsByItselfAfterTheDelay() throws {
        let suite = "BalanceNotificationWalletTests.Delay.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client, settingsCheckDelay: 0.05)
        coordinator.process(snapshot: .balance("Relay", 0.4, "USD", nil, Date()), agent: .gpt, providerID: "a")
        coordinator.setGlobalEnabled(true)
        XCTAssertTrue(client.deliveries.isEmpty)
        let delivered = expectation(for: NSPredicate { _, _ in client.deliveries.count == 1 }, evaluatedWith: nil)
        wait(for: [delivered], timeout: 3)
    }

    func testDifferentBalancesOnOneSiteStaySeparate() {
        send(0.90, .gpt, "a")
        send(0.70, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.body), [body("$1.00", "ChatGPT"), body("$1.00", "Grok")])
    }

    func testKeyThatRefreshesLaterDoesNotRepeatTheReminder() {
        send(3, .gpt, "a")
        send(3, .grok, "b")
        send(0.99, .gpt, "a")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.body), [body("$1.00", chatGPTAndGrok)])

        send(0.97, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.count, 1)

        send(0.40, .grok, "b")
        coordinator.flushWalletAlerts()
        send(0.40, .gpt, "a")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.count, 2, "the second line still reminds, once")
        XCTAssertEqual(client.deliveries[1].body, body("$0.50", chatGPTAndGrok))
        XCTAssertEqual(client.deliveries[1].identifier, client.deliveries[0].identifier)
    }

    func testUnknownKeyJoiningAfterTheReminderStaysSilent() {
        send(0.31, .gpt, "a")
        coordinator.flushWalletAlerts()
        send(0.31, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.count, 1)
    }

    func testEachDifferentLineRemindsOnce() {
        setLines(5, 0, .gpt, "a")
        setLines(1, 0, .grok, "b")
        coordinator.runSettingsCheck()
        for value in [6.0, 4, 0.9] {
            send(value, .gpt, "a")
            send(value, .grok, "b")
            coordinator.flushWalletAlerts()
        }
        XCTAssertEqual(client.deliveries.map(\.body), [body("$5.00", chatGPTAndGrok), body("$1.00", chatGPTAndGrok)])
    }

    func testDropPastDifferentLinesRemindsOnceWithTheLowest() {
        setLines(5, 0, .gpt, "a")
        setLines(1, 0, .grok, "b")
        coordinator.runSettingsCheck()
        send(6, .gpt, "a")
        send(6, .grok, "b")
        send(0.8, .gpt, "a")
        coordinator.flushWalletAlerts()
        send(0.8, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.body), [body("$1.00", chatGPTAndGrok)])
    }

    func testDisabledProviderIsNeitherNamedNorCounted() {
        coordinator.setProviderEnabled(false, agent: .grok, providerID: "b")
        send(0.8, .grok, "b")
        send(0.8, .gpt, "a")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.body), [body("$1.00", "ChatGPT")])
    }

    func testPauseWhileHeldKeepsTheReminderForLater() {
        send(0.8, .gpt, "a")
        coordinator.pause(for: 3_600)
        coordinator.flushWalletAlerts()
        XCTAssertTrue(client.deliveries.isEmpty)
        coordinator.resume()
        send(0.8, .gpt, "a")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.count, 1)
    }

    func testHeldReminderEndsWhenItsLineIsTurnedOffOrTheBalanceRecovers() {
        send(0.80, .gpt, "a")
        setLines(0, 0, .gpt, "a")
        coordinator.flushWalletAlerts()
        coordinator.runSettingsCheck()
        XCTAssertTrue(client.deliveries.isEmpty, "both lines are off")

        send(0.80, .grok, "b")
        send(3, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertTrue(client.deliveries.isEmpty, "the balance is fine again")
    }

    func testHeldReminderSurvivesAnEditThatKeepsItsLine() {
        send(0.80, .gpt, "a")
        coordinator.setRuleUsesGlobalDefaults(false, key: .init(agent: .gpt, providerID: "a", resourceID: "balance"), kind: .balance, unit: "USD")
        coordinator.flushWalletAlerts()
        XCTAssertTrue(client.deliveries.isEmpty, "it waits for the settings check")
        coordinator.runSettingsCheck()
        XCTAssertEqual(client.deliveries.map(\.body), [body("$1.00", "ChatGPT")])
    }

    func testNextLowOfAWalletRemindsAlthoughAnotherKeyMissedTheRecovery() {
        for failed in [true, false] {
            let (a, b) = failed ? ("a1", "b1") : ("a2", "b2")
            let site = failed ? "one.test" : "two.test"
            for value in [3.0, 0.80] {
                send(value, .gpt, a, site: site)
                send(value, .grok, b, site: site)
                coordinator.flushWalletAlerts()
            }
            let before = client.deliveries.count
            if failed { coordinator.invalidateCurrentSamples(agent: .grok, providerIDs: [b], reason: "offline") }
            send(4, .gpt, a, site: site)
            send(0.70, .gpt, a, site: site)
            coordinator.flushWalletAlerts()
            XCTAssertEqual(client.deliveries.count, before + 1, "failed=\(failed)")
            // The other key comes back on the same low.
            send(0.70, .grok, b, site: site)
            coordinator.flushWalletAlerts()
            XCTAssertEqual(client.deliveries.count, before + 1, "failed=\(failed): one low, one reminder")
        }
    }

    func testKeyThatLagsBehindDoesNotCountAsARecovery() {
        send(3, .gpt, "a")
        send(3, .grok, "b")
        send(0.80, .gpt, "a")
        coordinator.flushWalletAlerts()
        send(3, .grok, "b")
        send(0.80, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.count, 1)
    }

    func testReturningKeyRemindsAboutANewLowItSeesFirst() {
        send(0.80, .gpt, "a")
        send(0.80, .grok, "b")
        coordinator.flushWalletAlerts()
        coordinator.invalidateCurrentSamples(agent: .grok, providerIDs: ["b"], reason: "offline")
        send(4, .gpt, "a")
        coordinator.invalidateCurrentSamples(agent: .gpt, providerIDs: ["a"], reason: "offline")
        send(0.80, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.count, 1, "an unchanged reading can still be the old one")
        send(0.60, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.count, 2)
    }

    func testWalletKeepsItsIdentifierWhileKeysJoinAndFail() {
        send(0.80, .grok, "b")
        coordinator.flushWalletAlerts()
        send(0.80, .gpt, "a")
        coordinator.flushWalletAlerts()
        send(0.40, .gpt, "a")
        send(0.40, .grok, "b")
        coordinator.flushWalletAlerts()
        coordinator.invalidateCurrentSamples(agent: .grok, providerIDs: ["b"], reason: "offline")
        for value in [9.0, 8, 7, 6, 0.90] { send(value, .gpt, "a") }
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.identifier), Array(repeating: "balancebar.alert.grok.b.balance", count: 3))
    }

    func testKeyThatMovesToAnotherWalletGetsItsOwnIdentifier() {
        send(0.80, .grok, "b")
        send(0.80, .gpt, "a")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.identifier), ["balancebar.alert.gpt.a.balance"])
        for value in [9.0, 8, 7] { send(value, .grok, "b") }
        for value in [5, 4, 3.5] { send(value, .gpt, "a") }
        send(0.70, .gpt, "a")
        coordinator.flushWalletAlerts()
        send(0.60, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.dropFirst().map(\.identifier),
                       ["balancebar.alert.gpt.a.balance", "balancebar.alert.grok.b.balance"], "two wallets, two notifications")
    }

    func testRefreshWhileEditingWaitsForTheFinalLine() {
        func quota(_ fiveHour: Double, _ weekly: Double) {
            coordinator.process(snapshot: .official("Claude Official", fiveHour, "5h", nil, Date(), windows: [
                .init(kind: .fiveHour, remaining: fiveHour, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil),
                .init(kind: .sevenDay, remaining: weekly, label: "7d", daysText: "7d", reset: nil, durationSeconds: nil)
            ]), agent: .claude, providerID: "claude")
        }
        quota(40, 80)
        coordinator.updateGlobalRule(resourceID: "five-hour", kind: .quotaPercent, firstThreshold: 45, secondThreshold: 5)
        quota(39, 18)
        XCTAssertEqual(client.deliveries.map(\.identifier), ["balancebar.alert.claude.claude.weekly"], "only the edited rule waits")
        coordinator.updateGlobalRule(resourceID: "five-hour", kind: .quotaPercent, firstThreshold: 50, secondThreshold: 5)
        quota(38, 18)
        coordinator.runSettingsCheck()
        XCTAssertEqual(client.deliveries.count, 2)
        XCTAssertEqual(client.deliveries.last?.title, tr("notifications.quota_alert_title", arguments: ["Claude", tr(.notificationFiveHour), "38%"]))
        XCTAssertEqual(client.deliveries.last?.body, tr("notifications.quota_alert_body", arguments: ["50%", "Claude Official"]))
    }

    func testRecoveryOfTheWalletEndsEveryHeldReminder() {
        send(0.80, .gpt, "a")
        send(0.80, .grok, "b")
        send(3, .gpt, "a")
        coordinator.flushWalletAlerts()
        XCTAssertTrue(client.deliveries.isEmpty, "the wallet recovered while the other key's alert was held")

        send(0.70, .gpt, "a")
        send(0.70, .grok, "b")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.body), [body("$1.00", chatGPTAndGrok)], "the next low reminds once")
    }

    func testHeldReminderShowsTheLatestBalance() {
        func title(_ amount: String) -> String { tr("notifications.balance_alert_title", arguments: ["tokenshop", amount]) }
        for value in [0.70, 3, 0.90] { send(value, .gpt, "a") }
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.title), [title("$0.90")], "not the amount from before the top-up")

        // Between the lines again: the first line still applies, the second reminds later.
        for value in [0.40, 0.60] { send(value, .claude, "c", site: "c.test") }
        coordinator.flushWalletAlerts()
        send(0.45, .claude, "c", site: "c.test")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.dropFirst().map(\.title), [title("$0.60"), title("$0.45")])
        XCTAssertEqual(client.deliveries.dropFirst().map(\.body), [body("$1.00", "Claude"), body("$0.50", "Claude")])
    }

    func testBalanceJustAboveTheLineRemindsOnlyWhenItFallsAgain() {
        for value in [0.90, 1.02] { send(value, .gpt, "a") }
        coordinator.flushWalletAlerts()
        XCTAssertTrue(client.deliveries.isEmpty)
        send(0.95, .gpt, "a")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.count, 1)
    }

    func testKeyThatJoinedSilentlyKeepsTheIdentifierWithoutTheFirstKey() {
        for failed in [true, false] {
            let (owner, joined, site) = failed ? ("b1", "a1", "one.test") : ("b2", "a2", "two.test")
            let before = client.deliveries.count
            send(0.80, .grok, owner, site: site)
            coordinator.flushWalletAlerts()
            send(0.80, .gpt, joined, site: site)
            coordinator.flushWalletAlerts()
            XCTAssertEqual(client.deliveries.count, before + 1)
            // The first key fails, or simply does not refresh for a while.
            if failed { coordinator.invalidateCurrentSamples(agent: .grok, providerIDs: [owner], reason: "offline") }
            for value in [3.0, 4, 5, 0.90] { send(value, .gpt, joined, site: site) }
            coordinator.flushWalletAlerts()
            XCTAssertEqual(client.deliveries.suffix(2).map(\.identifier),
                           Array(repeating: "balancebar.alert.grok.\(owner).balance", count: 2), "failed=\(failed)")
        }
    }

    private func sendOtherWindow(_ value: Double, to coordinator: BalanceNotificationCoordinator) {
        coordinator.process(snapshot: .official("Codex Official", value, "30d", nil, Date(), windows: [
            .init(kind: .other, remaining: value, label: "30d", daysText: "30d", reset: nil, durationSeconds: nil)
        ]), agent: .gpt, providerID: "codex")
    }

    func testWindowThatFollowsTheFiveHourDefaultWaitsForItsFinalLine() {
        sendOtherWindow(60, to: coordinator)
        coordinator.updateGlobalRule(resourceID: "five-hour", kind: .quotaPercent, firstThreshold: 45, secondThreshold: 5)
        sendOtherWindow(39, to: coordinator)
        XCTAssertTrue(client.deliveries.isEmpty)
        coordinator.updateGlobalRule(resourceID: "five-hour", kind: .quotaPercent, firstThreshold: 50, secondThreshold: 5)
        sendOtherWindow(38, to: coordinator)
        coordinator.runSettingsCheck()
        XCTAssertEqual(client.deliveries.map(\.body), [tr("notifications.quota_alert_body", arguments: ["50%", "Codex Official"])])

        // Its own rule is not touched by the default.
        let key = BalanceNotificationResourceKey(agent: .gpt, providerID: "codex", resourceID: "quota-0")
        coordinator.updateRule(key: key, kind: .quotaPercent, unit: "%") { $0.firstThreshold = 30 }
        coordinator.updateGlobalRule(resourceID: "five-hour", kind: .quotaPercent, firstThreshold: 60, secondThreshold: 5)
        XCTAssertEqual(coordinator.settings.rule(for: key)?.firstThreshold, 30)
    }

    func testLaunchPassesTheFiveHourDefaultOnToRulesSavedWithoutIt() throws {
        let suite = "BalanceNotificationWalletTests.Inherit.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = BalanceNotificationResourceKey(agent: .gpt, providerID: "codex", resourceID: "quota-0")
        var saved = BalanceNotificationSettings()
        saved.globalEnabled = true
        saved.setGlobalThresholds(for: "five-hour", first: 50, second: 5)
        saved.upsert(.init(key: key, kind: .quotaPercent, unit: "%", firstThreshold: 20, secondEnabled: true, secondThreshold: 5,
                           stage: .first, lastValue: 18, usesGlobalDefaults: true))
        BalanceNotificationSettingsStore(defaults: defaults).replace(saved)
        let client = FakeBalanceNotificationClient(status: .authorized, requestResult: true)
        for launch in 0..<2 {
            let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
            XCTAssertEqual(coordinator.settings.rule(for: key)?.firstThreshold, 50)
            sendOtherWindow(38, to: coordinator)
            XCTAssertEqual(client.deliveries.count, 1, "launch \(launch): progress is reset only when the line changed")
        }
    }

    func testLatestReadingOfAnyKeyDecidesAHeldReminder() {
        // (readings while held, title amount, line)
        let cases: [([(BalanceNotificationAgent, Double)], String?, String)] = [
            ([(.gpt, 0.57), (.grok, 0.60)], "$0.60", "$1.00"),
            ([(.gpt, 0.16), (.grok, 0.16), (.gpt, 0.56)], "$0.56", "$1.00"),
            ([(.gpt, 0.68), (.grok, 2.05)], nil, "")
        ]
        for (index, item) in cases.enumerated() {
            let (readings, amount, line) = item
            let before = client.deliveries.count
            func read(_ agent: BalanceNotificationAgent, _ value: Double) { send(value, agent, "\(agent)\(index)", site: "case\(index).test") }
            for value in [5, 2.55] {
                read(.gpt, value)
                read(.grok, value)
            }
            readings.forEach { read($0.0, $0.1) }
            coordinator.flushWalletAlerts()
            let sent = client.deliveries.dropFirst(before)
            XCTAssertEqual(sent.map(\.title), amount.map { [tr("notifications.balance_alert_title", arguments: ["tokenshop", $0])] } ?? [], "case \(index)")
            XCTAssertEqual(sent.map(\.body), amount == nil ? [] : [body(line, chatGPTAndGrok)], "case \(index)")
            // Whatever was said before, falling below the second line reminds once.
            read(.gpt, 0.31)
            read(.grok, 0.31)
            coordinator.flushWalletAlerts()
            XCTAssertEqual(client.deliveries.count, before + sent.count + 1, "case \(index)")
            XCTAssertEqual(client.deliveries.last?.body, body("$0.50", chatGPTAndGrok), "case \(index)")
        }
    }

    func testReminderUsesTheNameInUse() {
        coordinator.currentProviderID = { $0 == .gpt ? "long" : nil }
        send(0.8, .gpt, "short", name: "shop")
        send(0.8, .gpt, "long", name: "shop in use")
        coordinator.flushWalletAlerts()
        XCTAssertEqual(client.deliveries.map(\.title),
                       [tr("notifications.balance_alert_title", arguments: ["shop in use", "$0.80"])])
        XCTAssertEqual(client.deliveries.first?.userInfo["balancebar.provider"] as? String, "long")
    }

    func testClickOpensWebsiteOnlyWhenChosenAndFallsBackToAgents() throws {
        var openedAgents: [[BalanceNotificationAgent]] = []
        var openedURLs: [URL] = []
        var websiteWorks = true
        coordinator.onOpenAgent = { openedAgents.append($0) }
        coordinator.openWebsite = { openedURLs.append($0); return websiteWorks }
        send(0.8, .gpt, "a")
        send(0.8, .grok, "b")
        coordinator.flushWalletAlerts()
        let userInfo = try XCTUnwrap(client.deliveries.first?.userInfo)

        client.simulateResponse(userInfo)
        XCTAssertEqual(openedAgents, [[.gpt, .grok]], "the Agent is the default")
        XCTAssertTrue(openedURLs.isEmpty)

        coordinator.setBalanceClickTarget(.website)
        client.simulateResponse(userInfo)
        XCTAssertEqual(openedURLs.map(\.absoluteString), ["https://tokenshop.test/console"])
        XCTAssertEqual(openedAgents.count, 1)

        websiteWorks = false
        client.simulateResponse(userInfo)
        XCTAssertEqual(openedAgents.count, 2)

        send(0.8, .claude, "c", site: "other.test", website: nil)
        coordinator.flushWalletAlerts()
        client.simulateResponse(try XCTUnwrap(client.deliveries.last?.userInfo))
        XCTAssertEqual(openedAgents.last, [.claude], "no website configured")
        XCTAssertEqual(openedURLs.count, 2)
    }

    func testAccountEmailIsOptInAndFallsBackToTheProviderName() {
        func quota(_ remaining: Double, email: String?) -> Snapshot {
            var snapshot = Snapshot.official("Claude Official", remaining, "5h", nil, Date(), windows: [
                .init(kind: .fiveHour, remaining: remaining, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil)
            ])
            snapshot.notificationContext.accountEmail = email
            return snapshot
        }
        XCTAssertFalse(coordinator.settings.showsAccountEmail)
        coordinator.process(snapshot: quota(18, email: "me@example.com"), agent: .claude, providerID: "one")
        coordinator.setShowsAccountEmail(true)
        coordinator.process(snapshot: quota(18, email: "me@example.com"), agent: .claude, providerID: "two")
        coordinator.process(snapshot: quota(18, email: nil), agent: .claude, providerID: "three")
        XCTAssertEqual(client.deliveries.map(\.body), ["Claude Official", "me@example.com", "Claude Official"].map {
            tr("notifications.quota_alert_body", arguments: ["20%", $0])
        })
    }

    func testNewSettingsDecodeFromOlderAndUnknownData() throws {
        var settings = BalanceNotificationSettings()
        settings.showsAccountEmail = true
        settings.balanceClickTarget = .website
        let data = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(BalanceNotificationSettings.self, from: data)
        XCTAssertTrue(decoded.showsAccountEmail)
        XCTAssertEqual(decoded.balanceClickTarget, .website)

        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["showsAccountEmail"] = nil
        object["balanceClickTarget"] = "future"
        let older = try JSONDecoder().decode(BalanceNotificationSettings.self,
                                             from: JSONSerialization.data(withJSONObject: object))
        XCTAssertFalse(older.showsAccountEmail)
        XCTAssertEqual(older.balanceClickTarget, .agent)
    }
}

final class FakeBalanceNotificationClient: BalanceNotificationClient {
    var onResponse: (([AnyHashable: Any], String) -> Void)?
    var status: BalanceNotificationPermissionState
    let requestResult: Bool
    private let deliveriesLock = NSLock()
    private var storedDeliveries: [(title: String, body: String, identifier: String, threadIdentifier: String,
                                    categoryIdentifier: String?, userInfo: [AnyHashable: Any])] = []
    /// Delivery happens on the notification queue while tests read from another thread.
    var deliveries: [(title: String, body: String, identifier: String, threadIdentifier: String,
                      categoryIdentifier: String?, userInfo: [AnyHashable: Any])] {
        deliveriesLock.lock(); defer { deliveriesLock.unlock() }
        return storedDeliveries
    }

    init(status: BalanceNotificationPermissionState, requestResult: Bool) {
        self.status = status
        self.requestResult = requestResult
    }

    func authorizationStatus(completion: @escaping (BalanceNotificationPermissionState) -> Void) {
        completion(status)
    }

    var style = BalanceNotificationAlertStyle.persistent
    func alertStyle(completion: @escaping (BalanceNotificationAlertStyle?) -> Void) {
        completion(status == .authorized ? style : nil)
    }

    func requestAuthorization(completion: @escaping (Bool) -> Void) {
        status = requestResult ? .authorized : .denied
        completion(requestResult)
    }

    func deliver(title: String, body: String, identifier: String, threadIdentifier: String,
                 categoryIdentifier: String?, userInfo: [AnyHashable: Any]) {
        deliveriesLock.lock(); defer { deliveriesLock.unlock() }
        storedDeliveries.append((title, body, identifier, threadIdentifier, categoryIdentifier, userInfo))
    }

    func openSettings() {}

    func simulateResponse(
        _ userInfo: [AnyHashable: Any],
        actionIdentifier: String = "com.apple.UNNotificationDefaultActionIdentifier"
    ) {
        onResponse?(userInfo, actionIdentifier)
    }
}
