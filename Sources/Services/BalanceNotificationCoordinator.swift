import AppKit
import Foundation
import UserNotifications

enum BalanceNotificationPermissionState: Equatable {
    case unknown
    case authorized
    case denied
}

protocol BalanceNotificationClient: AnyObject {
    var onResponse: (([AnyHashable: Any]) -> Void)? { get set }
    func authorizationStatus(completion: @escaping (BalanceNotificationPermissionState) -> Void)
    func requestAuthorization(completion: @escaping (Bool) -> Void)
    func deliver(title: String, body: String, userInfo: [AnyHashable: Any])
    func openSettings()
}

/// The only UserNotifications boundary used by the product. Keeping it
/// injectable makes permission, delivery, click routing, and coalescing
/// testable without presenting a system dialog in XCTest.
final class SystemBalanceNotificationClient: NSObject, BalanceNotificationClient, UNUserNotificationCenterDelegate {
    var onResponse: (([AnyHashable: Any]) -> Void)?
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
        super.init()
        center.delegate = self
    }

    func authorizationStatus(completion: @escaping (BalanceNotificationPermissionState) -> Void) {
        center.getNotificationSettings { settings in
            let state: BalanceNotificationPermissionState
            switch settings.authorizationStatus {
            case .authorized, .provisional, .ephemeral:
                state = .authorized
            case .denied:
                state = .denied
            case .notDetermined:
                state = .unknown
            @unknown default:
                state = .denied
            }
            completion(state)
        }
    }

    func requestAuthorization(completion: @escaping (Bool) -> Void) {
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            completion(granted)
        }
    }

    func deliver(title: String, body: String, userInfo: [AnyHashable: Any]) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.userInfo = userInfo
        let request = UNNotificationRequest(
            identifier: "balancebar.notification.\(UUID().uuidString)",
            content: content,
            trigger: nil
        )
        center.add(request) { error in
            if let error {
                SwitchLog.write(
                    "notification delivery failed; error_category=notification_delivery",
                    level: .warning,
                    category: "notifications"
                )
            }
        }
    }

    func openSettings() {
        let bundleID = Bundle.main.bundleIdentifier ?? "com.huanmeng06.BalanceBar.app"
        let urls = [
            URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?bundleIdentifier=\(bundleID)"),
            URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings?bundleIdentifier=\(bundleID)")
        ].compactMap { $0 }
        let opened = urls.contains { NSWorkspace.shared.open($0) }
        if !opened {
            SwitchLog.write(
                "notification settings could not be opened",
                level: .warning,
                category: "notifications"
            )
        }
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        onResponse?(response.notification.request.content.userInfo)
        completionHandler()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}

final class BalanceNotificationCoordinator {
    private struct SnapshotKey: Hashable, Codable {
        let agent: BalanceNotificationAgent
        let providerID: String
    }

    private struct PendingAlert {
        let alert: BalanceNotificationAlert
        let recovery: Bool
    }

    private let store: BalanceNotificationSettingsStore
    private struct ResourceMetadata: Codable, Equatable {
        let key: BalanceNotificationResourceKey
        let title: String
        let kind: BalanceNotificationResourceKind
        let unit: String?

        var descriptor: BalanceNotificationResourceDescriptor {
            .init(key: key, title: title, kind: kind, value: nil, unit: unit)
        }
    }

    private static let resourceMetadataKey = "balancebar.notificationResources.v1"
    private let defaults: UserDefaults
    private var resourceMetadata: [SnapshotKey: [ResourceMetadata]] = [:]
    private var failureReasons: [SnapshotKey: String] = [:]
    private let client: BalanceNotificationClient
    private let queue = DispatchQueue(label: "local.balancebar.notifications")
    private let queueKey = DispatchSpecificKey<Void>()
    private var permissionStateStorage: BalanceNotificationPermissionState = .unknown
    private var snapshots: [SnapshotKey: Snapshot] = [:]
    /// Providers whose latest refresh failed and only re-showed old data. Their
    /// stored real sample is kept for the next real refresh, but must not be
    /// re-evaluated as current (permission re-check, enabling notifications).
    private var staleSampleKeys: Set<SnapshotKey> = []
    /// Signed-in account per agent for account-bound official quotas. A key
    /// present with a nil value means "known to be signed out".
    private var currentAccountScopes: [BalanceNotificationAgent: String?] = [:]
    private var resourceDescriptors: [SnapshotKey: [BalanceNotificationResourceDescriptor]] = [:]

    var onPermissionStateChanged: ((BalanceNotificationPermissionState) -> Void)?
    var onOpenAgent: ((BalanceNotificationAgent) -> Void)?
    var onResourceDescriptorsChanged: ((BalanceNotificationAgent, String) -> Void)?

    init(
        defaults: UserDefaults = .standard,
        client: BalanceNotificationClient = SystemBalanceNotificationClient()
    ) {
        store = BalanceNotificationSettingsStore(defaults: defaults)
        self.client = client
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.resourceMetadataKey),
           let stored = try? JSONDecoder().decode([SnapshotKey: [ResourceMetadata]].self, from: data) {
            resourceMetadata = stored
        }
        queue.setSpecific(key: queueKey, value: ())
        client.onResponse = { [weak self] userInfo in
            guard let self,
                  let raw = userInfo["balancebar.agent"] as? String,
                  let agent = BalanceNotificationAgent(rawValue: raw) else { return }
            self.onOpenAgent?(agent)
        }
        refreshPermission()
    }

    var permissionState: BalanceNotificationPermissionState {
        onQueue { permissionStateStorage }
    }

    var settings: BalanceNotificationSettings {
        onQueue { store.settings }
    }

    struct MonitoredNotificationTarget: Equatable {
        let client: AssistantClient
        let providerIDs: Set<String>?
    }

    /// Agents that still need notification-driven snapshots. The AppDelegate
    /// reuses the existing provider timer to keep those snapshots current even
    /// when they are not `activeClient`.
    func monitoredAssistantClients() -> [AssistantClient] {
        monitoredNotificationTargets().map(\.client)
    }

    /// A nil provider set refreshes all providers for an enabled Agent with
    /// default-on providers. Otherwise, target explicit opt-ins and providers
    /// that still need recovery samples, including when their Agent is off.
    func monitoredNotificationTargets() -> [MonitoredNotificationTarget] {
        onQueue {
            guard store.settings.globalEnabled else { return [] }
            return BalanceNotificationAgent.dashboardCases.compactMap { agent in
                guard let client = agent.assistantClient else { return nil }
                let agentEnabled = store.settings.isAgentEnabled(agent)
                if agentEnabled, store.settings.unlistedProvidersEnabled {
                    return MonitoredNotificationTarget(client: client, providerIDs: nil)
                }
                let pendingIDs = Set(
                    store.settings.resourceRules
                        .filter { $0.key.agent == agent && $0.stage != .normal }
                        .map(\.key.providerID)
                )
                let enabledIDs = agentEnabled
                    ? Set(store.settings.providerPreferences
                        .filter { $0.agent == agent && $0.enabled }
                        .map(\.providerID))
                    : []
                let providerIDs = enabledIDs.union(pendingIDs)
                guard !providerIDs.isEmpty else { return nil }
                return MonitoredNotificationTarget(client: client, providerIDs: providerIDs)
            }
        }
    }

    /// UI actions enqueue persistence/evaluation work so a native switch or
    /// popup can finish its AppKit animation without waiting on the serial
    /// notification state queue.
    func performAsync(_ work: @escaping () -> Void) {
        queue.async(execute: work)
    }

    func refreshPermission() {
        client.authorizationStatus { [weak self] state in
            guard let self else { return }
            self.onQueue {
                self.permissionStateStorage = state
                self.notifyPermissionStateChanged(state)
                if state == .authorized {
                    self.processStoredSnapshotsOnQueue()
                }
            }
        }
    }

    /// Persist the in-app switch before asking macOS. A denial therefore never
    /// erases the user's rules; the Dashboard can show the disabled state and
    /// offer a direct System Settings action.
    func setGlobalEnabled(_ enabled: Bool) {
        onQueue {
            self.store.update { $0.globalEnabled = enabled }
            guard enabled else { return }
            self.client.authorizationStatus { [weak self] status in
                guard let self else { return }
                self.onQueue {
                    switch status {
                    case .authorized:
                        self.permissionStateStorage = .authorized
                        self.notifyPermissionStateChanged(.authorized)
                    case .denied:
                        self.permissionStateStorage = .denied
                        self.notifyPermissionStateChanged(.denied)
                    case .unknown:
                        self.client.requestAuthorization { [weak self] granted in
                            guard let self else { return }
                            self.onQueue {
                                let next: BalanceNotificationPermissionState = granted ? .authorized : .denied
                                self.permissionStateStorage = next
                                self.notifyPermissionStateChanged(next)
                            }
                        }
                    }
                }
            }
        }
    }

    func openSystemSettings() {
        client.openSettings()
    }

    func setAgentEnabled(_ enabled: Bool, agent: BalanceNotificationAgent) {
        onQueue {
            self.store.update { $0.setAgentEnabled(enabled, for: agent) }
        }
    }

    func adoptLocalOfficialSettings(agent: BalanceNotificationAgent, from sourceID: String, to targetID: String) {
        onQueue {
            var settings = store.settings
            let adopted = settings.adoptLocalOfficialSettings(agent: agent, from: sourceID, to: targetID)
            guard settings.localOfficialAdoptedAgents != store.settings.localOfficialAdoptedAgents else { return }
            store.replace(settings)
            if adopted {
                let count = settings.resourceRules.filter { $0.key.agent == agent && $0.key.providerID == targetID }.count
                SwitchLog.write("notification settings adopted; agent=\(agent.rawValue); rules=\(count)")
            }
        }
    }

    func setProviderEnabled(
        _ enabled: Bool,
        agent: BalanceNotificationAgent,
        providerID: String
    ) {
        onQueue {
            self.store.update { $0.setProviderEnabled(enabled, for: agent, providerID: providerID) }
        }
    }

    func setProvidersEnabled(_ enabled: Bool, agent: BalanceNotificationAgent, providerIDs: [String]) {
        onQueue {
            self.store.update { settings in
                for providerID in providerIDs {
                    settings.setProviderEnabled(enabled, for: agent, providerID: providerID)
                }
            }
        }
    }

    /// Updates one shared window rule. Existing Agent/resource overrides remain
    /// untouched; inherited rules immediately follow the new values.
    func updateGlobalRule(
        resourceID: String,
        kind: BalanceNotificationResourceKind,
        firstThreshold: Double,
        secondThreshold: Double
    ) {
        onQueue {
            let first = BalanceNotificationResourceRule.normalizedFirstThreshold(
                firstThreshold,
                kind: kind
            )
            let second = BalanceNotificationResourceRule.normalizedSecondThreshold(
                secondThreshold,
                firstThreshold: first,
                kind: kind
            )
            self.store.update { settings in
                settings.setGlobalThresholds(
                    for: resourceID,
                    first: first,
                    second: second
                )
                for index in settings.resourceRules.indices where
                    settings.resourceRules[index].usesGlobalDefaults &&
                    settings.resourceRules[index].key.resourceID == resourceID {
                    var rule = settings.resourceRules[index]
                    rule.firstThreshold = first
                    rule.secondThreshold = second
                    rule.secondEnabled = second > 0
                    rule.stage = .normal
                    rule.lastValue = nil
                    settings.clearParkedProgress(for: rule.key)
                    settings.resourceRules[index] = rule
                }
            }
        }
    }

    /// Restores Default Rules inheritance for every persisted override on the
    /// Agent, including orphan Provider IDs that are no longer in CC Switch.
    /// Resource `enabled` stays independent: restoring thresholds must not
    /// reopen a resource the user turned off.
    func applyGlobalRules(to agent: BalanceNotificationAgent) {
        onQueue {
            self.store.update { settings in
                for index in settings.resourceRules.indices where
                    settings.resourceRules[index].key.agent == agent {
                    var rule = settings.resourceRules[index]
                    let defaults = settings.globalThresholds(for: rule.key, kind: rule.kind)
                    let first = BalanceNotificationResourceRule.normalizedFirstThreshold(
                        defaults.first,
                        kind: rule.kind
                    )
                    let second = BalanceNotificationResourceRule.normalizedSecondThreshold(
                        defaults.second,
                        firstThreshold: first,
                        kind: rule.kind
                    )
                    let secondEnabled = second > 0
                    let thresholdsChanged = rule.firstThreshold != first
                        || rule.secondThreshold != second
                        || rule.secondEnabled != secondEnabled
                    rule.usesGlobalDefaults = true
                    rule.firstThreshold = first
                    rule.secondThreshold = second
                    rule.secondEnabled = secondEnabled
                    if thresholdsChanged {
                        rule.stage = .normal
                        rule.lastValue = nil
                        settings.clearParkedProgress(for: rule.key)
                    }
                    settings.resourceRules[index] = rule
                }
            }
        }
    }

    func updateRule(
        key: BalanceNotificationResourceKey,
        kind: BalanceNotificationResourceKind,
        unit: String?,
        change: (inout BalanceNotificationResourceRule) -> Void
    ) {
        onQueue {
            self.store.update { settings in
                var rule = settings.rule(for: key, kind: kind, unit: unit)
                let old = rule
                change(&rule)
                rule.firstThreshold = BalanceNotificationResourceRule.normalizedFirstThreshold(
                    rule.firstThreshold,
                    kind: kind
                )
                rule.secondThreshold = BalanceNotificationResourceRule.normalizedSecondThreshold(
                    rule.secondThreshold,
                    firstThreshold: rule.firstThreshold,
                    kind: kind
                )
                // Changing a threshold starts a fresh crossing cycle. This is
                // what makes enabling a rule while already below 20% useful.
                if old.firstThreshold != rule.firstThreshold
                    || old.secondThreshold != rule.secondThreshold
                    || old.secondEnabled != rule.secondEnabled
                    || old.kind != rule.kind
                    || old.unit != rule.unit
                    || old.enabled != rule.enabled {
                    rule.stage = .normal
                    rule.lastValue = nil
                    settings.clearParkedProgress(for: key)
                }
                if old.firstThreshold != rule.firstThreshold
                    || old.secondThreshold != rule.secondThreshold
                    || old.secondEnabled != rule.secondEnabled
                    || old.kind != rule.kind
                    || old.unit != rule.unit {
                    rule.usesGlobalDefaults = false
                }
                settings.upsert(rule)
            }
        }
    }

    /// Changes only the source of one resource rule. Inherited rules continue
    /// to resolve from the shared Default Rules values; custom rules retain
    /// their saved thresholds and can be edited on the Agent page.
    func setRuleUsesGlobalDefaults(
        _ usesGlobalDefaults: Bool,
        key: BalanceNotificationResourceKey,
        kind: BalanceNotificationResourceKind,
        unit: String?
    ) {
        onQueue {
            self.store.update { settings in
                var rule = settings.rule(for: key, kind: kind, unit: unit)
                rule.usesGlobalDefaults = usesGlobalDefaults
                if usesGlobalDefaults {
                    let thresholds = settings.globalThresholds(for: key, kind: kind)
                    rule.firstThreshold = thresholds.first
                    rule.secondThreshold = thresholds.second
                    rule.secondEnabled = thresholds.second > 0
                    rule.stage = .normal
                    rule.lastValue = nil
                    settings.clearParkedProgress(for: key)
                }
                settings.upsert(rule)
            }
        }
    }

    func pause(for duration: TimeInterval?) {
        onQueue {
            self.store.update { settings in
                settings.pauseUntil = duration.map { Date().addingTimeInterval($0) }
                settings.pauseMode = duration == nil ? nil : .oneHour
            }
        }
    }

    /// Store the absolute local-day boundary selected by the UI. Subsequent
    /// display-zone changes only reformat this instant.
    func pause(until deadline: Date) {
        onQueue {
            self.store.update {
                $0.pauseUntil = deadline
                $0.pauseMode = .today
            }
        }
    }

    func resume() {
        onQueue { self.store.update { settings in
            settings.pauseUntil = nil
            settings.pauseMode = nil
        } }
    }

    func resourceDescriptors(
        agent: BalanceNotificationAgent,
        providerID: String
    ) -> [BalanceNotificationResourceDescriptor] {
        onQueue {
            let key = SnapshotKey(agent: agent, providerID: providerID)
            if let descriptors = resourceDescriptors[key] { return descriptors }
            // Older adapter snapshots stored the source kind as the title.
            return resourceMetadata[key]?.filter {
                $0.kind != .quotaPercent || !Self.excludesQuotaWindow($0.title, agent: agent)
            }.map(\.descriptor) ?? []
        }
    }

    func isProviderStale(agent: BalanceNotificationAgent, providerID: String) -> Bool {
        onQueue { staleSampleKeys.contains(SnapshotKey(agent: agent, providerID: providerID)) }
    }

    func refreshFailureReason(agent: BalanceNotificationAgent, providerID: String) -> String? {
        onQueue { failureReasons[SnapshotKey(agent: agent, providerID: providerID)] }
    }

    private func markSampleStale(_ key: SnapshotKey, reason: String? = nil) {
        let changedReason = reason != nil && failureReasons[key] != reason
        if let reason { failureReasons[key] = reason }
        if staleSampleKeys.insert(key).inserted || changedReason {
            notifyResourceDescriptorsChanged(key.agent, providerID: key.providerID)
        }
    }

    /// Called from the existing render/quick-switch callbacks. No timer or
    /// provider request is owned here; one source snapshot is evaluated once.
    func process(snapshot: Snapshot, agent: BalanceNotificationAgent, providerID: String) {
        process(snapshot: snapshot, agent: agent, providerID: providerID, adoptingLocalSettingsFrom: nil)
    }

    func process(
        snapshot: Snapshot,
        agent: BalanceNotificationAgent,
        providerID: String,
        adoptingLocalSettingsFrom localProviderID: String?
    ) {
        let key = SnapshotKey(agent: agent, providerID: providerID)
        // Data kept on screen after a failed refresh must neither trigger an
        // alert nor replace the last real sample used for later evaluation.
        if let reason = snapshot.staleReason {
            onQueue { self.markSampleStale(key, reason: reason) }
            return
        }
        onQueue {
            // A late result from an account that is no longer signed in is not
            // a sample of the current account.
            guard self.belongsToCurrentAccount(snapshot, agent: agent) else { return }
            if let localProviderID {
                // Adopt before evaluating the first sample: evaluation can
                // persist an inherited rule even while the target is disabled.
                self.adoptLocalOfficialSettings(agent: agent, from: localProviderID, to: providerID)
            }
            let wasStale = self.staleSampleKeys.remove(key) != nil
            self.storeSnapshotOnQueue(snapshot, agent: agent, providerID: providerID, wasStale: wasStale)
            self.processSnapshotOnQueue(snapshot, agent: agent, providerID: providerID)
        }
    }

    /// The latest request for these providers failed. Rules and the stored
    /// sample stay; until a real refresh arrives, the sample is not
    /// re-evaluated as current.
    func invalidateCurrentSamples(agent: BalanceNotificationAgent, providerIDs: Set<String>, reason: String? = nil) {
        onQueue {
            for providerID in providerIDs {
                self.markSampleStale(SnapshotKey(agent: agent, providerID: providerID), reason: reason)
            }
        }
    }

    /// Records the account currently signed in for `agent`. Stored samples of
    /// any other account are never re-evaluated, independent of which provider
    /// IDs the refresh side still remembers.
    func setCurrentAccountScope(_ scope: String?, agent: BalanceNotificationAgent) {
        onQueue { self.currentAccountScopes[agent] = .some(scope) }
    }

    /// False only for an account-bound sample whose account is known not to
    /// be the signed-in one.
    private func belongsToCurrentAccount(_ snapshot: Snapshot, agent: BalanceNotificationAgent) -> Bool {
        guard let scope = snapshot.notificationAccountScope,
              let current = currentAccountScopes[agent] else { return true }
        return current == scope
    }

    private func storeSnapshotOnQueue(
        _ snapshot: Snapshot,
        agent: BalanceNotificationAgent,
        providerID: String,
        wasStale: Bool
    ) {
        let key = SnapshotKey(agent: agent, providerID: providerID)
        let previous = resourceDescriptors[key] ?? []
        snapshots[key] = snapshot
        let descriptors = Self.descriptors(
            from: snapshot,
            agent: agent,
            providerID: providerID
        )
        resourceDescriptors[key] = descriptors
        failureReasons.removeValue(forKey: key)
        let metadata = descriptors.map { ResourceMetadata(key: $0.key, title: $0.title, kind: $0.kind, unit: $0.unit) }
        if resourceMetadata[key] != metadata {
            resourceMetadata[key] = metadata
            if let data = try? JSONEncoder().encode(resourceMetadata) {
                defaults.set(data, forKey: Self.resourceMetadataKey)
            }
        }
        if wasStale || previous != descriptors {
            notifyResourceDescriptorsChanged(agent, providerID: providerID)
        }
    }

    private func processStoredSnapshotsOnQueue(
        agent: BalanceNotificationAgent? = nil,
        providerID: String? = nil
    ) {
        for (key, snapshot) in snapshots where (agent == nil || key.agent == agent) && (providerID == nil || key.providerID == providerID)
            && !staleSampleKeys.contains(key) && belongsToCurrentAccount(snapshot, agent: key.agent) {
            processSnapshotOnQueue(snapshot, agent: key.agent, providerID: key.providerID)
        }
    }

    private func processSnapshotOnQueue(
        _ snapshot: Snapshot,
        agent: BalanceNotificationAgent,
        providerID: String
    ) {
        if let pauseUntil = store.settings.pauseUntil, pauseUntil <= Date() {
            store.update { $0.pauseUntil = nil }
        }

        let descriptors = Self.descriptors(from: snapshot, agent: agent, providerID: providerID)
        let canDeliver = store.settings.globalEnabled
            && store.settings.isAgentEnabled(agent)
            && store.settings.isProviderEnabled(agent, providerID: providerID)
            && permissionStateStorage == .authorized
            && (store.settings.pauseUntil.map { $0 <= Date() } ?? true)
        var pending: [PendingAlert] = []
        store.update { settings in
            for descriptor in descriptors {
                guard let value = descriptor.value else { continue }
                var rule = settings.rule(
                    for: descriptor.key,
                    kind: descriptor.kind,
                    unit: descriptor.unit
                )
                // Thresholds are shared; crossing progress is the account's own.
                if settings.activateProgress(&rule, scope: snapshot.notificationAccountScope) {
                    settings.upsert(rule)
                }
                let evaluation = BalanceNotificationThresholdEvaluator.evaluate(
                    rule: rule,
                    value: value,
                    resourceTitle: descriptor.title
                )
                if canDeliver {
                    rule = evaluation.rule
                    settings.upsert(rule)
                    if let alert = evaluation.alert {
                        pending.append(PendingAlert(alert: alert, recovery: false))
                    } else if evaluation.recovered && rule.recoveryEnabled {
                        pending.append(PendingAlert(
                            alert: BalanceNotificationAlert(
                                key: descriptor.key,
                                stage: .normal,
                                value: value,
                                unit: descriptor.unit,
                                resourceTitle: descriptor.title
                            ),
                            recovery: true
                        ))
                    }
                } else if evaluation.recovered {
                    // Parent switches are delivery gates. Recovery still has to
                    // re-arm the crossing cycle while the Provider is off, or a
                    // reset during that window is lost forever.
                    settings.upsert(evaluation.rule)
                }
            }
        }
        if canDeliver {
            deliver(pending, agent: agent)
        }
    }

    private func deliver(_ pending: [PendingAlert], agent: BalanceNotificationAgent) {
        guard !pending.isEmpty else { return }
        let alerts = pending.map(\.alert)
        let recoveries = pending.filter(\.recovery)
        let title: String
        let body: String
        if recoveries.count == pending.count {
            title = tr("notifications.recovered_title", arguments: [agent.title])
            body = pending.map { formatValue($0.alert) }.joined(separator: "\n")
        } else if alerts.count == 1 {
            let alert = alerts[0]
            title = tr(
                alert.stage == .second
                    ? "notifications.second_alert_title"
                    : "notifications.first_alert_title",
                arguments: [agent.title, alert.resourceTitle]
            )
            body = formatValue(alert)
        } else {
            title = tr("notifications.batch_title", arguments: [agent.title, String(alerts.count)])
            body = alerts.map { formatValue($0) }.joined(separator: "\n")
        }
        client.deliver(
            title: title,
            body: body,
            userInfo: [
                "balancebar.agent": agent.rawValue,
                "balancebar.route": "agent-window"
            ]
        )
    }

    private func formatValue(_ alert: BalanceNotificationAlert) -> String {
        switch alert.key.agent {
        case .gpt, .claude, .gemini, .grok:
            if alert.unit == "%" || alert.unit == nil {
                return tr(
                    "notifications.quota_value",
                    arguments: [String(format: "%.0f", alert.value)]
                )
            }
            return tr(
                "notifications.balance_value",
                arguments: [formatBalance(alert.value, unit: alert.unit)]
            )
        }
    }

    private func formatBalance(_ value: Double, unit: String?) -> String {
        let number = String(format: "%.2f", value)
        guard let unit, !unit.isEmpty else { return "\(number) USD" }
        if ["$", "€", "£", "¥"].contains(unit) {
            return "\(unit)\(number)"
        }
        return "\(number) \(unit)"
    }

    private func notifyPermissionStateChanged(_ state: BalanceNotificationPermissionState) {
        let callback = onPermissionStateChanged
        if Thread.isMainThread {
            callback?(state)
        } else {
            DispatchQueue.main.async { callback?(state) }
        }
    }

    private func notifyResourceDescriptorsChanged(
        _ agent: BalanceNotificationAgent,
        providerID: String
    ) {
        let callback = onResourceDescriptorsChanged
        if Thread.isMainThread {
            callback?(agent, providerID)
        } else {
            DispatchQueue.main.async { callback?(agent, providerID) }
        }
    }

    private func onQueue<T>(_ work: () -> T) -> T {
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return work()
        }
        return queue.sync(execute: work)
    }

    private static func excludesQuotaWindow(_ sourceKey: String?, agent: BalanceNotificationAgent) -> Bool {
        agent == .claude && (sourceKey == "seven_day_sonnet" || sourceKey == "seven_day_opus")
    }

    private static func descriptors(
        from snapshot: Snapshot,
        agent: BalanceNotificationAgent,
        providerID: String
    ) -> [BalanceNotificationResourceDescriptor] {
        switch snapshot.kind {
        case .official:
            return snapshot.officialQuotaWindows.enumerated().compactMap { index, window in
                if excludesQuotaWindow(window.sourceKey, agent: agent) { return nil }
                let id: String
                switch window.kind {
                case .fiveHour: id = "five-hour"
                case .sevenDay: id = "weekly"
                case .other: id = "quota-\(index)"
                }
                let title = window.label.isEmpty ? window.daysText : window.label
                return BalanceNotificationResourceDescriptor(
                    key: BalanceNotificationResourceKey(agent: agent, providerID: providerID, resourceID: id),
                    title: title,
                    kind: .quotaPercent,
                    value: window.remaining,
                    unit: "%"
                )
            }
        case .balance:
            return [BalanceNotificationResourceDescriptor(
                key: BalanceNotificationResourceKey(agent: agent, providerID: providerID, resourceID: "balance"),
                title: tr("notifications.balance_resource"),
                kind: .balance,
                value: snapshot.amount,
                unit: snapshot.unit
            )]
        case .placeholder, .error:
            return []
        }
    }
}
