import AppKit
import Foundation
import UserNotifications

enum BalanceNotificationPermissionState: Equatable {
    case unknown
    case authorized
    case denied
}

/// How long macOS shows this app's notifications. Only the user can change it, in System Settings.
/// Info.plist asks for `persistent` as the initial choice.
enum BalanceNotificationAlertStyle: String {
    case off
    case banner
    case persistent
}

protocol BalanceNotificationClient: AnyObject {
    var onResponse: (([AnyHashable: Any], String) -> Void)? { get set }
    func authorizationStatus(completion: @escaping (BalanceNotificationPermissionState) -> Void)
    /// Nil while macOS has not been asked for permission or refuses it.
    func alertStyle(completion: @escaping (BalanceNotificationAlertStyle?) -> Void)
    func requestAuthorization(completion: @escaping (Bool) -> Void)
    func deliver(
        title: String,
        body: String,
        identifier: String,
        threadIdentifier: String,
        categoryIdentifier: String?,
        userInfo: [AnyHashable: Any]
    )
    func openSettings()
}

/// The only UserNotifications boundary used by the product. Keeping it
/// injectable makes permission, delivery, click routing, and coalescing
/// testable without presenting a system dialog in XCTest.
final class SystemBalanceNotificationClient: NSObject, BalanceNotificationClient, UNUserNotificationCenterDelegate {
    static let quotaAlertCategoryIdentifier = "balancebar.quota-alert"
    static let pauseActionIdentifier = "balancebar.action.pause-1h"
    static let openSettingsActionIdentifier = "balancebar.action.open-settings"

    var onResponse: (([AnyHashable: Any], String) -> Void)?
    private let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
        super.init()
        center.setNotificationCategories([
            UNNotificationCategory(
                identifier: Self.quotaAlertCategoryIdentifier,
                actions: [
                    UNNotificationAction(
                        identifier: Self.pauseActionIdentifier,
                        title: tr("notifications.action_pause_1h"),
                        options: []
                    ),
                    UNNotificationAction(
                        identifier: Self.openSettingsActionIdentifier,
                        title: tr("notifications.action_open_settings"),
                        options: [.foreground]
                    )
                ],
                intentIdentifiers: [],
                options: []
            )
        ])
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

    func alertStyle(completion: @escaping (BalanceNotificationAlertStyle?) -> Void) {
        center.getNotificationSettings { settings in
            guard settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional else {
                completion(nil)
                return
            }
            switch settings.alertStyle {
            case .alert: completion(.persistent)
            case .banner: completion(.banner)
            case .none: completion(.off)
            @unknown default: completion(nil)
            }
        }
    }

    func requestAuthorization(completion: @escaping (Bool) -> Void) {
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            completion(granted)
        }
    }

    func deliver(
        title: String,
        body: String,
        identifier: String,
        threadIdentifier: String,
        categoryIdentifier: String?,
        userInfo: [AnyHashable: Any]
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.threadIdentifier = threadIdentifier
        if let categoryIdentifier { content.categoryIdentifier = categoryIdentifier }
        content.userInfo = userInfo
        let request = UNNotificationRequest(
            identifier: identifier,
            content: content,
            trigger: nil
        )
        center.add(request) { error in
            if error != nil {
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
        onResponse?(response.notification.request.content.userInfo, response.actionIdentifier)
        completionHandler()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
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

    /// The last balances a provider reported, newest first. Several API keys
    /// can draw on one wallet; the site and an equal balance are the only
    /// signs of that.
    private struct WalletSample {
        struct Reading {
            let value: Double
            /// Position among all wallet readings, to tell which key reported last.
            let order: Int
        }

        static let depth = 3
        let sites: Set<String>
        let unit: String?
        let recent: [Reading]

        /// Keys refresh at different moments while the wallet is being spent,
        /// so one matching recent reading is enough.
        func sharesWallet(with other: WalletSample) -> Bool {
            !sites.isDisjoint(with: other.sites)
                && BalanceNotificationAmount.symbol(for: unit) == BalanceNotificationAmount.symbol(for: other.unit)
                && recent.contains { reading in other.recent.contains { Self.isSame(reading.value, $0.value) } }
        }

        /// No reading of `other` is as recent as the ones compared here, so a mismatch proves nothing.
        func isTooRecentToCompare(with other: WalletSample) -> Bool {
            guard let oldest = recent.last, let latest = other.recent.first else { return true }
            return latest.order < oldest.order
        }

        static func isSame(_ left: Double, _ right: Double) -> Bool { abs(left - right) < 0.005 }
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
    private var alertStyleStorage: BalanceNotificationAlertStyle?
    private var snapshots: [SnapshotKey: (snapshot: Snapshot, providerName: String)] = [:]
    /// Providers whose latest refresh failed and only re-showed old data. Their
    /// stored real sample is kept for the next real refresh, but must not be
    /// re-evaluated as current (permission re-check, enabling notifications).
    private var staleSampleKeys: Set<SnapshotKey> = []
    /// Signed-in account per agent for account-bound official quotas. A key
    /// present with a nil value means "known to be signed out".
    private var currentAccountScopes: [BalanceNotificationAgent: String?] = [:]
    private var resourceDescriptors: [SnapshotKey: [BalanceNotificationResourceDescriptor]] = [:]
    private var walletSamples: [SnapshotKey: WalletSample] = [:]
    private var walletReadingCount = 0
    /// Balance alerts held briefly so one refresh round yields one reminder per wallet.
    private var heldWalletAlerts: [BalanceNotificationAlert] = []
    private var walletFlush: DispatchWorkItem?
    private let walletAlertDelay: TimeInterval
    private let settingsCheckDelay: TimeInterval
    private var settingsCheck: DispatchWorkItem?
    /// Rules whose lines were edited since the last settings check. They wait for it, so a
    /// refresh that arrives while the user is still dragging does not remind about a passing value.
    private enum EditedRules: Hashable {
        case inheriting(defaultRuleID: String)
        case agent(BalanceNotificationAgent)
        case rule(BalanceNotificationResourceKey)
    }
    private var editedRules: Set<EditedRules> = []
    /// Providers whose stored reminder belongs to an earlier low of their wallet: another key saw
    /// the wallet recover since. Such a reminder must not silence the next one.
    private var outdatedReports: Set<SnapshotKey> = []
    /// How long the app waits for a refresh round, or for the user to finish editing.
    static let settleDelay: TimeInterval = 3

    var onPermissionStateChanged: ((BalanceNotificationPermissionState) -> Void)?
    /// Agents the clicked reminder applies to, in display order.
    var onOpenAgent: (([BalanceNotificationAgent]) -> Void)?
    /// Returns false when the website could not be opened.
    var openWebsite: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    var currentProviderID: ((BalanceNotificationAgent) -> String?)?
    var onOpenNotificationSettings: ((String) -> Void)?
    var onMenuStateChanged: (() -> Void)?
    var onResourceDescriptorsChanged: ((BalanceNotificationAgent, String) -> Void)?

    init(
        defaults: UserDefaults = .standard,
        client: BalanceNotificationClient = SystemBalanceNotificationClient(),
        walletAlertDelay: TimeInterval = 0,
        settingsCheckDelay: TimeInterval = 0
    ) {
        self.walletAlertDelay = walletAlertDelay
        self.settingsCheckDelay = settingsCheckDelay
        store = BalanceNotificationSettingsStore(defaults: defaults)
        self.client = client
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.resourceMetadataKey),
           let stored = try? JSONDecoder().decode([SnapshotKey: [ResourceMetadata]].self, from: data) {
            resourceMetadata = stored
        }
        // Earlier versions did not pass a new 5-hour default on to the other windows that follow it.
        var inherited = store.settings
        inherited.applyDefaultThresholdsToInheritingRules()
        if inherited != store.settings { store.replace(inherited) }
        queue.setSpecific(key: queueKey, value: ())
        client.onResponse = { [weak self] userInfo, actionIdentifier in
            guard let self,
                  let raw = userInfo["balancebar.agent"] as? String,
                  let agent = BalanceNotificationAgent(rawValue: raw) else { return }
            switch actionIdentifier {
            case SystemBalanceNotificationClient.pauseActionIdentifier:
                self.pause(for: 3_600)
            case SystemBalanceNotificationClient.openSettingsActionIdentifier:
                guard let providerID = userInfo["balancebar.provider"] as? String else { return }
                let segmentCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
                let provider = providerID.addingPercentEncoding(withAllowedCharacters: segmentCharacters) ?? providerID
                var route = "notifications/agent/\(agent.rawValue)/\(provider)"
                if let resourceID = userInfo["balancebar.resource"] as? String {
                    let resource = resourceID.addingPercentEncoding(withAllowedCharacters: segmentCharacters) ?? resourceID
                    route += "/\(resource)"
                }
                self.onOpenNotificationSettings?(route)
            case UNNotificationDefaultActionIdentifier:
                if self.settings.balanceClickTarget == .website,
                   let website = (userInfo["balancebar.website"] as? String).flatMap(URL.init(string:)),
                   self.openWebsite(website) { return }
                let agents = (userInfo["balancebar.agents"] as? [String])?.compactMap(BalanceNotificationAgent.init(rawValue:)) ?? []
                self.onOpenAgent?(agents.isEmpty ? [agent] : agents)
            default:
                break
            }
        }
        refreshPermission()
    }

    var alertStyle: BalanceNotificationAlertStyle? { onQueue { alertStyleStorage } }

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

    /// The user may have changed the style in System Settings while the app was in the background.
    private func refreshAlertStyle() {
        client.alertStyle { [weak self] style in
            guard let self else { return }
            self.onQueue {
                guard self.alertStyleStorage != style else { return }
                self.alertStyleStorage = style
                self.log("notification style read; style=\(style?.rawValue ?? "unavailable")")
                self.notifyPermissionStateChanged(self.permissionStateStorage)
            }
        }
    }

    func refreshPermission() {
        refreshAlertStyle()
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
            self.notifyMenuStateChanged()
            guard enabled else { return }
            self.scheduleSettingsCheck()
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
                                self.refreshAlertStyle()
                                self.scheduleSettingsCheck()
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
            if enabled { self.scheduleSettingsCheck() }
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
            if enabled { self.scheduleSettingsCheck() }
        }
    }

    func setProvidersEnabled(_ enabled: Bool, agent: BalanceNotificationAgent, providerIDs: [String]) {
        onQueue {
            self.store.update { settings in
                for providerID in providerIDs {
                    settings.setProviderEnabled(enabled, for: agent, providerID: providerID)
                }
            }
            if enabled { self.scheduleSettingsCheck() }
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
                settings.applyDefaultThresholdsToInheritingRules {
                    BalanceNotificationSettings.defaultRuleID(for: $0.key, kind: $0.kind) == resourceID
                }
            }
            self.scheduleSettingsCheck(edited: .inheriting(defaultRuleID: resourceID))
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
            self.scheduleSettingsCheck(edited: .agent(agent))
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
            self.scheduleSettingsCheck(edited: .rule(key))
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
            self.scheduleSettingsCheck(edited: .rule(key))
        }
    }

    func pause(for duration: TimeInterval?) {
        onQueue {
            self.store.update { settings in
                settings.pauseUntil = duration.map { Date().addingTimeInterval($0) }
                settings.pauseMode = duration == nil ? nil : .oneHour
            }
            self.notifyMenuStateChanged()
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
            self.notifyMenuStateChanged()
        }
    }

    func resume() {
        onQueue { self.store.update { settings in
            settings.pauseUntil = nil
            settings.pauseMode = nil
        }
            self.notifyMenuStateChanged()
            self.scheduleSettingsCheck()
        }
    }

    /// Checks the readings already at hand once the user stops editing, so a line
    /// raised above the current balance does not wait for the next refresh.
    private func scheduleSettingsCheck(edited: EditedRules? = nil) {
        guard settingsCheckDelay > 0 else { return }
        if let edited { editedRules.insert(edited) }
        settingsCheck?.cancel()
        let check = DispatchWorkItem { [weak self] in self?.runSettingsCheck() }
        settingsCheck = check
        queue.asyncAfter(deadline: .now() + settingsCheckDelay, execute: check)
    }

    func runSettingsCheck() {
        onQueue {
            settingsCheck?.cancel()
            settingsCheck = nil
            editedRules.removeAll()
            log("reminder check started; trigger=settings; samples=\(snapshots.count)")
            processStoredSnapshotsOnQueue()
            flushWalletAlerts()
        }
    }

    private func isBeingEdited(_ rule: BalanceNotificationResourceRule) -> Bool {
        editedRules.contains(.rule(rule.key)) || editedRules.contains(.agent(rule.key.agent))
            || (rule.usesGlobalDefaults && editedRules.contains(
                .inheriting(defaultRuleID: BalanceNotificationSettings.defaultRuleID(for: rule.key, kind: rule.kind))))
    }

    private func log(_ message: String, throttleKey: String? = nil, minimumInterval: TimeInterval = 0) {
        SwitchLog.write(message, category: "notifications", throttleKey: throttleKey, minimumInterval: minimumInterval)
    }

    func setShowsAccountEmail(_ shows: Bool) {
        onQueue { self.store.update { $0.showsAccountEmail = shows } }
    }

    func setBalanceClickTarget(_ target: BalanceNotificationClickTarget) {
        onQueue { self.store.update { $0.balanceClickTarget = target } }
    }

    /// macOS gives an app without a developer signature no reliable way to read whether a Focus is on
    /// or whether it is allowed there, so this does not depend on either.
    var showsFocusHint: Bool {
        onQueue { permissionStateStorage == .authorized && store.settings.globalEnabled && !store.settings.focusHintDismissed }
    }

    func dismissFocusHint() {
        onQueue { self.store.update { $0.focusHintDismissed = true } }
    }

    func sendTestNotification() {
        onQueue {
            guard self.permissionStateStorage == .authorized else { return }
            self.client.deliver(
                title: tr("notifications.test_title"),
                body: tr("notifications.test_body"),
                identifier: "balancebar.test",
                threadIdentifier: "balancebar.test",
                categoryIdentifier: nil,
                userInfo: [:]
            )
        }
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
    func process(
        snapshot: Snapshot,
        agent: BalanceNotificationAgent,
        providerID: String,
        providerName: String? = nil
    ) {
        process(snapshot: snapshot, agent: agent, providerID: providerID, providerName: providerName,
                adoptingLocalSettingsFrom: nil)
    }

    func process(
        snapshot: Snapshot,
        agent: BalanceNotificationAgent,
        providerID: String,
        providerName: String? = nil,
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
            let resolvedProviderName = providerName?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = resolvedProviderName.flatMap { $0.isEmpty ? nil : $0 }
                ?? (snapshot.provider.isEmpty ? providerID : snapshot.provider)
            self.storeSnapshotOnQueue(snapshot, agent: agent, providerID: providerID, providerName: name, wasStale: wasStale)
            self.processSnapshotOnQueue(snapshot, agent: agent, providerID: providerID, providerName: name)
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
        providerName: String,
        wasStale: Bool
    ) {
        let key = SnapshotKey(agent: agent, providerID: providerID)
        let previous = resourceDescriptors[key] ?? []
        snapshots[key] = (snapshot, providerName)
        let sites = snapshot.notificationContext.walletSites
        if snapshot.kind == .balance, !sites.isEmpty, let value = snapshot.amount {
            let old = walletSamples[key].flatMap { $0.sites == sites ? $0.recent : nil } ?? []
            walletReadingCount += 1
            let recent = [WalletSample.Reading(value: value, order: walletReadingCount)]
                + old.filter { !WalletSample.isSame($0.value, value) }
            walletSamples[key] = WalletSample(sites: sites, unit: snapshot.unit, recent: Array(recent.prefix(WalletSample.depth)))
            if !isLagging(key, in: walletMembers(of: key)) { endLow(ofWalletOf: key, recoveredTo: value) }
        } else {
            walletSamples.removeValue(forKey: key)
        }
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
        for (key, sample) in snapshots where (agent == nil || key.agent == agent) && (providerID == nil || key.providerID == providerID)
            && !staleSampleKeys.contains(key) && belongsToCurrentAccount(sample.snapshot, agent: key.agent) {
            processSnapshotOnQueue(sample.snapshot, agent: key.agent, providerID: key.providerID, providerName: sample.providerName)
        }
    }

    private func processSnapshotOnQueue(
        _ snapshot: Snapshot,
        agent: BalanceNotificationAgent,
        providerID: String,
        providerName: String
    ) {
        if let pauseUntil = store.settings.pauseUntil, pauseUntil <= Date() {
            store.update {
                $0.pauseUntil = nil
                $0.pauseMode = nil
            }
            notifyMenuStateChanged()
        }

        let descriptors = Self.descriptors(from: snapshot, agent: agent, providerID: providerID)
        let canDeliver = canDeliverNow && isReminderEnabled(SnapshotKey(agent: agent, providerID: providerID))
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
                // The stored sample is evaluated once by the settings check.
                if isBeingEdited(rule) { continue }
                let sampleKey = SnapshotKey(agent: agent, providerID: providerID)
                // This key was away while its wallet recovered. A new low is a new crossing;
                // an unchanged reading may still be the old one.
                if outdatedReports.contains(sampleKey), rule.lastValue.map({ !WalletSample.isSame($0, value) }) ?? true,
                   value < BalanceNotificationThresholdEvaluator.recoveryThreshold(for: rule) {
                    rule.stage = .normal
                    rule.lastValue = nil
                }
                let evaluation = BalanceNotificationThresholdEvaluator.evaluate(
                    rule: rule,
                    value: value,
                    resourceTitle: descriptor.title,
                    providerName: providerName
                )
                if let alert = evaluation.alert {
                    // Withheld crossings are evaluated again on every sample.
                    let reason = canDeliver ? nil : withheldReason(agent: agent, providerID: providerID, settings: settings)
                    log("reminder line crossed; agent=\(agent.rawValue); resource=\(descriptor.key.resourceID); "
                            + "stage=\(alert.stage.rawValue); result=\(reason.map { "withheld; reason=\($0)" } ?? "accepted")",
                        throttleKey: reason.map { "withheld|\(descriptor.key.storageKey)|\($0)" },
                        minimumInterval: reason == nil ? 0 : 3_600)
                }
                if canDeliver {
                    rule = evaluation.rule
                    settings.upsert(rule)
                    if evaluation.alert != nil || evaluation.recovered { outdatedReports.remove(sampleKey) }
                    if let alert = evaluation.alert {
                        pending.append(PendingAlert(alert: alert, recovery: false))
                    } else if evaluation.recovered && rule.recoveryEnabled {
                        pending.append(PendingAlert(
                            alert: BalanceNotificationAlert(
                                key: descriptor.key,
                                stage: .normal,
                                value: value,
                                unit: descriptor.unit,
                                resourceTitle: descriptor.title,
                                providerName: providerName
                            ),
                            recovery: true
                        ))
                    }
                } else if evaluation.recovered {
                    // Parent switches are delivery gates. Recovery still has to
                    // re-arm the crossing cycle while the Provider is off, or a
                    // reset during that window is lost forever.
                    settings.upsert(evaluation.rule)
                    outdatedReports.remove(sampleKey)
                }
            }
        }
        if canDeliver {
            deliver(pending, agent: agent)
        }
    }

    private var canDeliverNow: Bool {
        store.settings.globalEnabled
            && permissionStateStorage == .authorized
            && (store.settings.pauseUntil.map { $0 <= Date() } ?? true)
    }

    private func withheldReason(
        agent: BalanceNotificationAgent, providerID: String, settings: BalanceNotificationSettings
    ) -> String {
        if !settings.globalEnabled { return "reminders_off" }
        if !settings.isAgentEnabled(agent) { return "agent_off" }
        if !settings.isProviderEnabled(agent, providerID: providerID) { return "provider_off" }
        if permissionStateStorage != .authorized { return "no_permission" }
        return "paused"
    }

    private func isReminderEnabled(_ key: SnapshotKey) -> Bool {
        store.settings.isAgentEnabled(key.agent)
            && store.settings.isProviderEnabled(key.agent, providerID: key.providerID)
    }

    private func deliver(_ pending: [PendingAlert], agent: BalanceNotificationAgent) {
        guard !pending.isEmpty else { return }
        // A balance snapshot carries exactly one resource.
        if pending.count == 1, !pending[0].recovery, pending[0].alert.key.resourceID == "balance" {
            holdWalletAlert(pending[0].alert)
            return
        }
        let alerts = pending.filter { !$0.recovery }.map(\.alert)
        let recoveries = pending.filter(\.recovery).map(\.alert)
        let title: String
        let body: String
        let providerID = pending[0].alert.key.providerID
        let account = accountName(for: pending[0].alert)
        let isRecovery = alerts.isEmpty
        let isSingleAlert = alerts.count == 1 && recoveries.isEmpty
        if isRecovery {
            title = tr("notifications.recovered_title", arguments: [agent.title])
            body = recoveries.map {
                tr("notifications.recovery_line", arguments: [resourceTitle($0), formatValue($0)])
            }.joined(separator: "\n")
        } else if isSingleAlert {
            title = tr("notifications.quota_alert_title", arguments: [
                agent.title, resourceTitle(alerts[0]), formatValue(alerts[0])
            ])
            body = tr("notifications.quota_alert_body", arguments: [formatThreshold(alerts[0]), account])
        } else {
            title = alerts.count == 1
                ? tr("notifications.quota_alert_title", arguments: [
                    agent.title, resourceTitle(alerts[0]), formatValue(alerts[0])
                ])
                : tr("notifications.batch_alert_title", arguments: [agent.title, String(alerts.count)])
            // One low item already has its value in the title. Several each name their own line.
            var lines = alerts.count == 1
                ? [tr("notifications.quota_alert_body", arguments: [formatThreshold(alerts[0]), account])]
                : [itemList(alerts)]
            if !recoveries.isEmpty {
                lines.append(tr("notifications.recovered_items", arguments: [itemList(recoveries)]))
            }
            if alerts.count > 1 { lines.append(tr("notifications.account_line", arguments: [account])) }
            body = lines.joined(separator: "\n")
        }
        log("reminder sent; agent=\(agent.rawValue); low=\(alerts.count); restored=\(recoveries.count)")
        var userInfo: [AnyHashable: Any] = [
            "balancebar.agent": agent.rawValue,
            "balancebar.route": "agent-window",
            "balancebar.provider": providerID
        ]
        if isSingleAlert { userInfo["balancebar.resource"] = alerts[0].key.resourceID }
        client.deliver(
            title: title,
            body: body,
            identifier: isRecovery
                ? "balancebar.recovered.\(agent.rawValue).\(providerID)"
                : isSingleAlert
                    ? "balancebar.alert.\(agent.rawValue).\(providerID).\(alerts[0].key.resourceID)"
                    : "balancebar.alert.\(agent.rawValue).\(providerID).batch",
            threadIdentifier: "balancebar.agent.\(agent.rawValue)",
            categoryIdentifier: isRecovery ? nil : SystemBalanceNotificationClient.quotaAlertCategoryIdentifier,
            userInfo: userInfo
        )
    }

    // MARK: Balance reminders, one per wallet

    private func holdWalletAlert(_ alert: BalanceNotificationAlert) {
        guard walletSamples[snapshotKey(alert)] != nil else {
            deliverWalletAlerts([alert])
            return
        }
        heldWalletAlerts.append(alert)
        guard walletAlertDelay > 0 else { return flushWalletAlerts() }
        guard walletFlush == nil else { return }
        let flush = DispatchWorkItem { [weak self] in self?.flushWalletAlerts() }
        walletFlush = flush
        queue.asyncAfter(deadline: .now() + walletAlertDelay, execute: flush)
    }

    func flushWalletAlerts() {
        onQueue {
            walletFlush?.cancel()
            walletFlush = nil
            // The settings check decides about lines that are still being edited, and flushes again.
            func waits(_ alert: BalanceNotificationAlert) -> Bool {
                store.settings.rule(for: alert.key).map(isBeingEdited) ?? false
            }
            var remaining = heldWalletAlerts.filter { !waits($0) }
            heldWalletAlerts = heldWalletAlerts.filter(waits)
            while let first = remaining.first {
                let wallet = walletMembers(of: snapshotKey(first))
                let group = remaining.filter { wallet.contains(snapshotKey($0)) }
                remaining.removeAll { wallet.contains(snapshotKey($0)) }
                deliverWalletAlerts(group)
            }
        }
    }

    /// The provider itself and every known provider on the same wallet.
    private func walletMembers(of key: SnapshotKey) -> Set<SnapshotKey> {
        guard let sample = walletSamples[key] else { return [key] }
        return Set(walletSamples.filter { sample.sharesWallet(with: $0.value) }.keys).union([key])
    }

    /// The lines can change while an alert is held. It counts only while the rule stands behind it:
    /// editing a line starts the rule over.
    private func isCurrent(_ alert: BalanceNotificationAlert) -> Bool {
        guard let rule = store.settings.rule(for: alert.key), rule.enabled, rule.stage != .normal,
              let threshold = alert.threshold else { return false }
        return threshold == rule.firstThreshold || (rule.secondEnabled && threshold == rule.secondThreshold)
    }

    /// The alert with the wallet's latest balance and the lowest line that balance is below, or nil
    /// when it is not below one anymore.
    private func refreshed(_ alert: BalanceNotificationAlert, to value: Double?) -> BalanceNotificationAlert? {
        guard let value, let rule = store.settings.rule(for: alert.key) else { return alert }
        var lines = rule.secondEnabled ? [rule.secondThreshold] : []
        if alert.stage == .first { lines.append(rule.firstThreshold) }
        guard let line = lines.filter({ $0 > 0 && value <= $0 }).min() else { return nil }
        return BalanceNotificationAlert(key: alert.key, stage: alert.stage, value: value, unit: alert.unit,
                                        resourceTitle: alert.resourceTitle, providerName: alert.providerName, threshold: line)
    }

    /// Whether the key still shows a balance its wallet has moved on from: another key read the same
    /// value before its current one, and this key did not come up to it from below.
    private func isLagging(_ key: SnapshotKey, in wallet: Set<SnapshotKey>) -> Bool {
        guard let recent = walletSamples[key]?.recent, let value = recent.first?.value,
              recent.dropFirst().first.map({ $0.value > value }) ?? true else { return false }
        return wallet.contains { other in
            other != key && walletSamples[other]?.recent.dropFirst().contains { WalletSample.isSame($0.value, value) } == true
        }
    }

    /// The last reading of any key on the wallet that is not a lagging one.
    private func latestBalance(of wallet: Set<SnapshotKey>) -> Double? {
        let readings = wallet.filter { !isLagging($0, in: wallet) }.compactMap { walletSamples[$0]?.recent.first }
        return readings.max { $0.order < $1.order }?.value
    }

    private func balanceKey(_ key: SnapshotKey) -> BalanceNotificationResourceKey {
        .init(agent: key.agent, providerID: key.providerID, resourceID: "balance")
    }

    /// One key saw the wallet recover, which ends the current low for every key on it: alerts still
    /// held belong to the past, and reminders already sent no longer silence the next low. The other
    /// keys' rules stay as they are until those keys report again.
    private func endLow(ofWalletOf key: SnapshotKey, recoveredTo value: Double) {
        let ended = walletMembers(of: key).filter { member in
            guard let rule = store.settings.rule(for: balanceKey(member)), rule.stage != .normal else { return false }
            return value >= BalanceNotificationThresholdEvaluator.recoveryThreshold(for: rule)
        }
        outdatedReports.formUnion(ended.subtracting([key]))
        let held = heldWalletAlerts.count
        heldWalletAlerts.removeAll { ended.contains(snapshotKey($0)) }
        if heldWalletAlerts.count < held {
            log("balance reminder dropped; reason=recovered; count=\(held - heldWalletAlerts.count)")
        }
    }

    /// Whose identifier the wallet's reminder uses. The one it used before wins, unless that
    /// provider has reported since and turned out to draw on another wallet.
    private func alertOwner(of wallet: Set<SnapshotKey>, seenBy key: SnapshotKey) -> SnapshotKey? {
        let known = wallet.sorted(by: Self.stableOrder).compactMap { member in
            store.settings.rule(for: balanceKey(member))?.walletAlertOwner.map { SnapshotKey(agent: $0.agent, providerID: $0.providerID) }
        }
        return known.first { owner in
            guard !wallet.contains(owner), !staleSampleKeys.contains(owner),
                  let sample = walletSamples[key], let other = walletSamples[owner] else { return true }
            return sample.isTooRecentToCompare(with: other)
        }
    }

    private func rememberAlertOwner(_ owner: SnapshotKey, for members: Set<SnapshotKey>, unit: String?) {
        store.update { settings in
            for key in members {
                var rule = settings.rule(for: balanceKey(key), kind: .balance, unit: unit)
                rule.walletAlertOwner = balanceKey(owner)
                settings.upsert(rule)
            }
        }
    }

    private func deliverWalletAlerts(_ all: [BalanceNotificationAlert]) {
        let current = all.filter(isCurrent)
        // These keys read one wallet a moment apart. The last reading counts for all of them.
        let balance = current.first.flatMap { latestBalance(of: walletMembers(of: snapshotKey($0))) }
        let held = current.compactMap { refreshed($0, to: balance) }
        if let balance {
            store.update { settings in
                for alert in current {
                    guard var rule = settings.rule(for: alert.key) else { continue }
                    rule.lastValue = balance
                    // A small rise above the line is no recovery yet, but there is nothing to remind
                    // about now. Falling below the line again counts as a new crossing.
                    if !held.contains(where: { $0.key == alert.key && $0.stage == alert.stage }) {
                        rule.stage = alert.stage == .second && rule.firstThreshold > 0 ? .first : .normal
                    }
                    settings.upsert(rule)
                }
            }
        }
        if held.count < all.count {
            log("balance reminder dropped; reason=no_longer_current; count=\(all.count - held.count)")
        }
        // Settings can change while an alert is held. Undo the crossing so the
        // reminder comes back with the next sample once it is allowed again.
        let allowed = held.filter { canDeliverNow && isReminderEnabled(snapshotKey($0)) }
        for alert in held where !allowed.contains(alert) {
            store.update { settings in
                guard var rule = settings.rule(for: alert.key) else { return }
                rule.stage = .normal
                rule.lastValue = nil
                settings.upsert(rule)
            }
        }
        if allowed.count < held.count {
            log("balance reminder dropped; reason=settings_changed; count=\(held.count - allowed.count)")
        }
        guard let first = allowed.first else { return }
        let members = walletMembers(of: snapshotKey(first)).filter(isReminderEnabled)
        let heldKeys = Set(allowed.map(snapshotKey))
        let others = members.subtracting(heldKeys)
        // Another key on this wallet already reported this line or a lower one during this low.
        let reportedLines = others.subtracting(outdatedReports).compactMap { reportedLine(of: $0) }
        let fresh = allowed.filter { alert in
            !reportedLines.contains { $0 <= (alert.threshold ?? 0) }
        }
        guard let latest = fresh.min(by: { $0.value < $1.value }) else {
            log("balance reminder skipped; reason=wallet_already_reported; agent=\(first.key.agent.rawValue); wallet_keys=\(members.count)")
            // The new key belongs to the notification that is already there.
            let wallet = walletMembers(of: snapshotKey(first))
            let reporter = others.filter { reportedLine(of: $0) != nil }.min(by: Self.stableOrder)
            if let owner = alertOwner(of: wallet, seenBy: snapshotKey(first)) ?? reporter {
                rememberAlertOwner(owner, for: members, unit: first.unit)
            }
            return
        }
        // Keys that have not refreshed yet would cross their own lines on this
        // balance a moment later. Count them in now instead of alerting twice.
        var line = fresh.compactMap(\.threshold).min() ?? 0
        store.update { settings in
            for key in others {
                var rule = settings.rule(for: balanceKey(key), kind: .balance, unit: latest.unit)
                if isBeingEdited(rule) { continue }
                if outdatedReports.contains(key) {
                    rule.stage = .normal
                    rule.lastValue = nil
                }
                let evaluation = BalanceNotificationThresholdEvaluator.evaluate(
                    rule: rule, value: latest.value, resourceTitle: latest.resourceTitle)
                guard let alert = evaluation.alert else { continue }
                settings.upsert(evaluation.rule)
                outdatedReports.remove(key)
                line = min(line, alert.threshold ?? line)
            }
        }

        let agents = BalanceNotificationAgent.allCases.filter { agent in members.contains { $0.agent == agent } }
        let shown = displayedProvider(in: members)
        let name = shown == snapshotKey(latest) ? latest.providerName : snapshots[shown]?.providerName ?? latest.providerName
        var userInfo: [AnyHashable: Any] = [
            "balancebar.agent": shown.agent.rawValue,
            "balancebar.agents": agents.map(\.rawValue),
            "balancebar.route": "agent-window",
            "balancebar.provider": shown.providerID,
            "balancebar.resource": "balance"
        ]
        let websites = [shown] + members.sorted(by: Self.stableOrder)
        if let website = websites.lazy.compactMap({ self.website(of: $0) }).first {
            userInfo["balancebar.website"] = website.absoluteString
        }
        log("balance reminder sent; agents=\(agents.map(\.rawValue).joined(separator: ",")); wallet_keys=\(members.count); "
            + "crossed=\(fresh.count); website=\(userInfo["balancebar.website"] != nil)")
        // The same wallet keeps one identifier, also when keys join or leave it.
        let owner = alertOwner(of: walletMembers(of: snapshotKey(first)), seenBy: snapshotKey(first))
            ?? members.min(by: Self.stableOrder) ?? shown
        rememberAlertOwner(owner, for: members, unit: latest.unit)
        client.deliver(
            title: tr("notifications.balance_alert_title", arguments: [
                name, BalanceNotificationAmount.text(latest.value, unit: latest.unit, fixedDecimals: true)
            ]),
            body: tr("notifications.balance_alert_body", arguments: [
                BalanceNotificationAmount.text(line, unit: latest.unit, fixedDecimals: true), agentList(agents)
            ]),
            identifier: "balancebar.alert.\(owner.agent.rawValue).\(owner.providerID).balance",
            threadIdentifier: "balancebar.agent.\(owner.agent.rawValue)",
            categoryIdentifier: SystemBalanceNotificationClient.quotaAlertCategoryIdentifier,
            userInfo: userInfo
        )
    }

    private static func stableOrder(_ left: SnapshotKey, _ right: SnapshotKey) -> Bool {
        let agents = BalanceNotificationAgent.allCases
        let leftIndex = agents.firstIndex(of: left.agent) ?? 0
        let rightIndex = agents.firstIndex(of: right.agent) ?? 0
        return leftIndex == rightIndex ? left.providerID < right.providerID : leftIndex < rightIndex
    }

    private func snapshotKey(_ alert: BalanceNotificationAlert) -> SnapshotKey {
        SnapshotKey(agent: alert.key.agent, providerID: alert.key.providerID)
    }

    private func reportedLine(of key: SnapshotKey) -> Double? {
        guard let rule = store.settings.rule(for: balanceKey(key)) else { return nil }
        switch rule.stage {
        case .normal: return nil
        case .first:
            // A drop past both lines reports the lower one and stays at this stage.
            let passedBoth = rule.secondEnabled && rule.secondThreshold > 0
                && (rule.lastValue.map { $0 <= rule.secondThreshold } ?? false)
            return passedBoth ? rule.secondThreshold : rule.firstThreshold
        case .second: return rule.secondThreshold
        }
    }

    /// One wallet can carry several provider names. Prefer one that is in use,
    /// then the shortest.
    private func displayedProvider(in members: Set<SnapshotKey>) -> SnapshotKey {
        let current = members.filter { currentProviderID?($0.agent) == $0.providerID }
        let candidates = (current.isEmpty ? members : current).sorted(by: Self.stableOrder)
        return candidates.min { name(of: $0).count < name(of: $1).count } ?? candidates[0]
    }

    private func name(of key: SnapshotKey) -> String {
        snapshots[key]?.providerName ?? key.providerID
    }

    private func website(of key: SnapshotKey) -> URL? {
        guard let url = snapshots[key]?.snapshot.notificationContext.websiteURL,
              ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              url.host?.isEmpty == false, url.user == nil, url.password == nil else { return nil }
        return url
    }

    private func agentList(_ agents: [BalanceNotificationAgent]) -> String {
        let titles = agents.map(\.title)
        guard let last = titles.last, titles.count > 1 else { return titles.first ?? "" }
        let leading = titles.dropLast().joined(separator: tr("notifications.list_separator"))
        return tr("notifications.list_last", arguments: [leading, last])
    }

    // MARK: Reminder text

    /// "5-hour 18% (line 20%), 7-day 9% (line 10%)", or without lines for restored items.
    private func itemList(_ alerts: [BalanceNotificationAlert]) -> String {
        alerts.map { alert in
            let name: String
            switch alert.key.resourceID {
            case "five-hour": name = tr("notifications.five_hour_short")
            case "weekly": name = tr("notifications.seven_day_short")
            default: name = resourceTitle(alert)
            }
            return alert.threshold == nil
                ? tr("notifications.recovery_line", arguments: [name, formatValue(alert)])
                : tr("notifications.low_item", arguments: [name, formatValue(alert), formatThreshold(alert)])
        }.joined(separator: tr("notifications.item_separator"))
    }

    private func accountName(for alert: BalanceNotificationAlert) -> String {
        guard store.settings.showsAccountEmail, let snapshot = snapshots[snapshotKey(alert)]?.snapshot else {
            return alert.providerName
        }
        // The Codex prediction key is the signed-in account's email.
        let email = snapshot.notificationContext.accountEmail
            ?? (alert.key.agent == .gpt ? snapshot.quotaPredictionAccountKey : nil)
        guard let email = email?.trimmingCharacters(in: .whitespacesAndNewlines), email.contains("@") else {
            return alert.providerName
        }
        return email
    }

    private func formatValue(_ alert: BalanceNotificationAlert) -> String {
        format(alert.value, unit: alert.unit)
    }

    private func formatThreshold(_ alert: BalanceNotificationAlert) -> String {
        alert.threshold.map { format($0, unit: alert.unit) } ?? ""
    }

    private func format(_ value: Double, unit: String?) -> String {
        unit == "%" || unit == nil
            ? String(format: "%.0f%%", value)
            : BalanceNotificationAmount.text(value, unit: unit, fixedDecimals: true)
    }

    private func resourceTitle(_ alert: BalanceNotificationAlert) -> String {
        switch alert.key.resourceID {
        case "five-hour": return tr(.notificationFiveHour)
        case "weekly": return tr(.notificationSevenDay)
        case "balance": return tr("notifications.provider_balance", arguments: [alert.providerName])
        default: return alert.resourceTitle
        }
    }

    private func notifyMenuStateChanged() {
        let callback = onMenuStateChanged
        if Thread.isMainThread {
            callback?()
        } else {
            DispatchQueue.main.async { callback?() }
        }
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
