import Foundation

/// The notification hierarchy is deliberately independent from
/// `AssistantClient`. CC Switch currently exposes three client integrations,
/// while the Dashboard contract reserves a row for Gemini as well.
enum BalanceNotificationAgent: String, CaseIterable, Codable, Hashable {
    case gpt
    case claude
    case gemini
    case grok

    /// Dashboard rows currently represent the three integrations with live
    /// provider refresh sources. Gemini remains in the persisted model for
    /// forward compatibility with the notification contract.
    static let dashboardCases: [Self] = [.gpt, .claude, .grok]

    var title: String {
        switch self {
        case .gpt: return "ChatGPT"
        case .claude: return "Claude"
        case .gemini: return "Gemini"
        case .grok: return "Grok"
        }
    }

    var assistantClient: AssistantClient? {
        switch self {
        case .gpt: return .codex
        case .claude: return .claude
        case .gemini: return nil
        case .grok: return .grok
        }
    }
}

enum BalanceNotificationResourceKind: String, Codable, Hashable {
    case quotaPercent
    case balance
}

struct BalanceNotificationResourceKey: Codable, Hashable, Equatable {
    let agent: BalanceNotificationAgent
    let providerID: String
    let resourceID: String

    init(agent: BalanceNotificationAgent, providerID: String, resourceID: String) {
        self.agent = agent
        self.providerID = providerID
        self.resourceID = resourceID
    }

    var storageKey: String {
        "\(agent.rawValue)|\(providerID)|\(resourceID)"
    }
}

enum BalanceNotificationAlertStage: String, Codable, Equatable {
    case normal
    case first
    case second
}

struct BalanceNotificationResourceRule: Codable, Equatable {
    let key: BalanceNotificationResourceKey
    var kind: BalanceNotificationResourceKind
    /// The source unit is stored with the rule so a balance threshold never
    /// silently changes currency when CC Switch changes provider data.
    var unit: String?
    var enabled: Bool
    var firstThreshold: Double
    var secondEnabled: Bool
    var secondThreshold: Double
    var recoveryEnabled: Bool
    var stage: BalanceNotificationAlertStage
    var lastValue: Double?
    /// Account that `stage`/`lastValue` belong to (an opaque hash), for
    /// resources whose quota follows the signed-in account. Thresholds and
    /// switches are shared; crossing progress never moves between accounts.
    var progressScope: String?
    /// True when this rule still inherits the global default for its kind.
    /// Once an Agent/resource threshold is edited, the coordinator marks it
    /// as a local override so later global changes leave it untouched.
    var usesGlobalDefaults: Bool
    /// The provider whose identifier the wallet's last balance reminder used. Keys can join or
    /// leave a wallet, and the next reminder still has to replace that one.
    var walletAlertOwner: BalanceNotificationResourceKey?

    private enum CodingKeys: String, CodingKey {
        case key
        case kind
        case unit
        case enabled
        case firstThreshold
        case secondEnabled
        case secondThreshold
        case recoveryEnabled
        case stage
        case lastValue
        case progressScope
        case usesGlobalDefaults
        case walletAlertOwner
    }

    init(
        key: BalanceNotificationResourceKey,
        kind: BalanceNotificationResourceKind,
        unit: String? = nil,
        enabled: Bool = true,
        firstThreshold: Double? = nil,
        secondEnabled: Bool = false,
        secondThreshold: Double? = nil,
        recoveryEnabled: Bool = false,
        stage: BalanceNotificationAlertStage = .normal,
        lastValue: Double? = nil,
        usesGlobalDefaults: Bool = false
    ) {
        self.key = key
        self.kind = kind
        self.unit = unit
        self.enabled = enabled
        let defaultFirst = kind == .quotaPercent ? 20 : 5
        let resolvedFirst = firstThreshold ?? Double(defaultFirst)
        self.firstThreshold = Self.normalizedFirstThreshold(resolvedFirst, kind: kind)
        self.secondEnabled = secondEnabled
        let defaultSecond = kind == .quotaPercent ? 5 : max(0.01, self.firstThreshold / 2)
        let resolvedSecond = secondThreshold ?? defaultSecond
        self.secondThreshold = Self.normalizedSecondThreshold(
            resolvedSecond,
            firstThreshold: self.firstThreshold,
            kind: kind
        )
        self.recoveryEnabled = recoveryEnabled
        self.stage = stage
        self.lastValue = lastValue?.isFinite == true ? lastValue : nil
        self.usesGlobalDefaults = usesGlobalDefaults
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        key = try container.decode(BalanceNotificationResourceKey.self, forKey: .key)
        kind = try container.decode(BalanceNotificationResourceKind.self, forKey: .kind)
        unit = try container.decodeIfPresent(String.self, forKey: .unit)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        firstThreshold = try container.decodeIfPresent(Double.self, forKey: .firstThreshold)
            ?? (kind == .quotaPercent ? 20 : 5)
        secondEnabled = try container.decodeIfPresent(Bool.self, forKey: .secondEnabled) ?? false
        secondThreshold = try container.decodeIfPresent(Double.self, forKey: .secondThreshold)
            ?? (kind == .quotaPercent ? 5 : max(0.01, firstThreshold / 2))
        recoveryEnabled = try container.decodeIfPresent(Bool.self, forKey: .recoveryEnabled) ?? false
        stage = try container.decodeIfPresent(BalanceNotificationAlertStage.self, forKey: .stage) ?? .normal
        lastValue = try container.decodeIfPresent(Double.self, forKey: .lastValue)
        progressScope = try container.decodeIfPresent(String.self, forKey: .progressScope)
        usesGlobalDefaults = try container.decodeIfPresent(Bool.self, forKey: .usesGlobalDefaults) ?? false
        walletAlertOwner = try container.decodeIfPresent(BalanceNotificationResourceKey.self, forKey: .walletAlertOwner)
    }

    static func normalizedFirstThreshold(
        _ value: Double,
        kind: BalanceNotificationResourceKind
    ) -> Double {
        guard value.isFinite else { return kind == .quotaPercent ? 20 : 5 }
        switch kind {
        case .quotaPercent:
            return min(100, max(0, value.rounded()))
        case .balance:
            return max(0, (value * 100).rounded() / 100)
        }
    }

    static func normalizedSecondThreshold(
        _ value: Double,
        firstThreshold: Double,
        kind: BalanceNotificationResourceKind
    ) -> Double {
        let normalized: Double
        switch kind {
        case .quotaPercent:
            normalized = min(100, max(0, value.rounded()))
        case .balance:
            normalized = max(0, (value * 100).rounded() / 100)
        }
        // Empty/0 means "no reminder" on every threshold. Only clamp the
        // second value below the first when both reminders are active.
        guard normalized > 0, firstThreshold > 0 else { return normalized }
        let step: Double = kind == .quotaPercent ? 1 : 0.01
        return min(normalized, max(0, firstThreshold - step))
    }

    mutating func update(
        kind: BalanceNotificationResourceKind,
        unit: String?,
        enabled: Bool? = nil,
        firstThreshold: Double? = nil,
        secondEnabled: Bool? = nil,
        secondThreshold: Double? = nil,
        recoveryEnabled: Bool? = nil,
        resetAlertState: Bool = false
    ) {
        self.kind = kind
        if let unit, !unit.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            self.unit = unit
        }
        if let enabled { self.enabled = enabled }
        if let firstThreshold {
            self.firstThreshold = Self.normalizedFirstThreshold(firstThreshold, kind: kind)
        }
        if let secondEnabled { self.secondEnabled = secondEnabled }
        if let secondThreshold {
            self.secondThreshold = Self.normalizedSecondThreshold(
                secondThreshold,
                firstThreshold: self.firstThreshold,
                kind: kind
            )
        }
        if let recoveryEnabled { self.recoveryEnabled = recoveryEnabled }
        self.secondThreshold = Self.normalizedSecondThreshold(
            self.secondThreshold,
            firstThreshold: self.firstThreshold,
            kind: kind
        )
        if resetAlertState {
            stage = .normal
            lastValue = nil
        }
    }
}

struct BalanceNotificationAlert: Equatable {
    let key: BalanceNotificationResourceKey
    let stage: BalanceNotificationAlertStage
    let value: Double
    let unit: String?
    let resourceTitle: String
    let providerName: String
    let threshold: Double?

    init(
        key: BalanceNotificationResourceKey,
        stage: BalanceNotificationAlertStage,
        value: Double,
        unit: String?,
        resourceTitle: String,
        providerName: String = "",
        threshold: Double? = nil
    ) {
        self.key = key
        self.stage = stage
        self.value = value
        self.unit = unit
        self.resourceTitle = resourceTitle
        self.providerName = providerName
        self.threshold = threshold
    }
}

struct BalanceNotificationResourceDescriptor: Equatable {
    let key: BalanceNotificationResourceKey
    let title: String
    let kind: BalanceNotificationResourceKind
    let value: Double?
    let unit: String?
}

struct BalanceNotificationEvaluation: Equatable {
    let rule: BalanceNotificationResourceRule
    let alert: BalanceNotificationAlert?
    let recovered: Bool
}

/// Stateless threshold crossing logic. The caller persists the returned rule
/// after every snapshot so a restart cannot replay an already delivered alert.
enum BalanceNotificationThresholdEvaluator {
    static func evaluate(
        rule input: BalanceNotificationResourceRule,
        value: Double,
        resourceTitle: String,
        providerName: String = ""
    ) -> BalanceNotificationEvaluation {
        var rule = input
        guard value.isFinite else {
            return BalanceNotificationEvaluation(rule: rule, alert: nil, recovered: false)
        }

        let wasAlerted = rule.stage != .normal
        let recoveryThreshold = Self.recoveryThreshold(for: rule)
        if wasAlerted, value >= recoveryThreshold {
            rule.stage = .normal
            rule.lastValue = value
            return BalanceNotificationEvaluation(rule: rule, alert: nil, recovered: true)
        }

        let previous = rule.lastValue
        rule.lastValue = value
        // A zero threshold is the shared UI's explicit "do not remind"
        // value. It must short-circuit before the crossing comparison so a
        // resource sitting exactly at zero does not emit an alert. First and
        // second are independent: either can be empty while the other still
        // fires once.
        let firstActive = rule.firstThreshold > 0
        let secondActive = rule.secondEnabled && rule.secondThreshold > 0
        guard rule.enabled, firstActive || secondActive else {
            return BalanceNotificationEvaluation(rule: rule, alert: nil, recovered: false)
        }

        switch rule.stage {
        case .normal:
            if firstActive,
               value <= rule.firstThreshold,
               previous.map({ $0 > rule.firstThreshold }) ?? true {
                rule.stage = .first
                return BalanceNotificationEvaluation(
                    rule: rule,
                    alert: BalanceNotificationAlert(
                        key: rule.key,
                        stage: .first,
                        value: value,
                        unit: rule.unit,
                        resourceTitle: resourceTitle,
                        providerName: providerName,
                        // One drop can pass both lines; name the lowest one.
                        threshold: secondActive && value <= rule.secondThreshold
                            ? min(rule.firstThreshold, rule.secondThreshold) : rule.firstThreshold
                    ),
                    recovered: false
                )
            }
            if secondActive,
               value <= rule.secondThreshold,
               previous.map({ $0 > rule.secondThreshold }) ?? true {
                rule.stage = .second
                return BalanceNotificationEvaluation(
                    rule: rule,
                    alert: BalanceNotificationAlert(
                        key: rule.key,
                        stage: .second,
                        value: value,
                        unit: rule.unit,
                        resourceTitle: resourceTitle,
                        providerName: providerName,
                        threshold: rule.secondThreshold
                    ),
                    recovered: false
                )
            }
            return BalanceNotificationEvaluation(rule: rule, alert: nil, recovered: false)
        case .first:
            guard rule.secondEnabled,
                  rule.secondThreshold > 0,
                  value <= rule.secondThreshold,
                  previous.map({ $0 > rule.secondThreshold }) ?? true else {
                return BalanceNotificationEvaluation(rule: rule, alert: nil, recovered: false)
            }
            rule.stage = .second
            return BalanceNotificationEvaluation(
                rule: rule,
                alert: BalanceNotificationAlert(
                    key: rule.key,
                    stage: .second,
                    value: value,
                    unit: rule.unit,
                    resourceTitle: resourceTitle,
                    providerName: providerName,
                    threshold: rule.secondThreshold
                ),
                recovered: false
            )
        case .second:
            return BalanceNotificationEvaluation(rule: rule, alert: nil, recovered: false)
        }
    }

    static func recoveryThreshold(for rule: BalanceNotificationResourceRule) -> Double {
        let base = rule.firstThreshold > 0
            ? rule.firstThreshold
            : (rule.secondEnabled && rule.secondThreshold > 0 ? rule.secondThreshold : 0)
        switch rule.kind {
        case .quotaPercent:
            return min(100, base + max(1, base * 0.05))
        case .balance:
            return base + max(0.01, base * 0.05)
        }
    }
}

/// What clicking a balance reminder opens. Official quota reminders have no
/// provider website and always open the Agent.
enum BalanceNotificationClickTarget: String, Codable {
    case agent
    case website
}

/// Money as the settings pages and the notifications both write it.
enum BalanceNotificationAmount {
    static func symbol(for unit: String?) -> String {
        switch unit?.uppercased() {
        case nil, "", "$", "USD": "$"
        case "CNY", "RMB", "¥": "¥"
        case "€", "£": unit ?? ""
        default: unit ?? ""
        }
    }

    static func text(_ value: Double, unit: String?, fixedDecimals: Bool = false) -> String {
        let amount = fixedDecimals || value.rounded() != value ? String(format: "%.2f", value) : String(format: "%.0f", value)
        let symbol = symbol(for: unit)
        return ["$", "¥", "€", "£"].contains(symbol) ? "\(symbol)\(amount)" : "\(amount) \(symbol)"
    }
}

struct BalanceNotificationProviderPreference: Codable, Equatable {
    let agent: BalanceNotificationAgent
    let providerID: String
    var enabled: Bool
}

enum BalanceNotificationPauseMode: String, Codable {
    case oneHour
    case today
}

enum BalanceNotificationPauseDeadline {
    static func todayEnd(after date: Date = Date(), timeZone: TimeZone) -> Date? {
        AppDisplayTime.nextDayStart(after: date, timeZone: timeZone)
    }

    static func isSameDay(_ deadline: Date, as now: Date, timeZone: TimeZone) -> Bool {
        AppDisplayTime.calendar(timeZone: timeZone).isDate(deadline, inSameDayAs: now)
    }

    static func displayText(for deadline: Date, now: Date = Date(), timeZone: TimeZone) -> String {
        let format = isSameDay(deadline, as: now, timeZone: timeZone) ? "HH:mm" : "M/d HH:mm"
        return AppDisplayTime.formatter(timeZone: timeZone, dateFormat: format).string(from: deadline)
    }
}

struct BalanceNotificationProgress: Codable, Equatable {
    let stage: BalanceNotificationAlertStage
    let lastValue: Double?
}

struct BalanceNotificationSettings: Codable, Equatable {
    private static let defaultAgentEnabled = Dictionary(
        uniqueKeysWithValues: BalanceNotificationAgent.allCases.map { ($0.rawValue, true) }
    )

    var globalEnabled = false
    /// Legacy aggregate defaults retained for settings migration. New UI uses
    /// the window-specific values below.
    var globalQuotaThreshold = 20.0
    var globalBalanceThreshold = 5.0
    /// Defaults used by every new rule until an Agent/resource is customized.
    var globalFiveHourFirstThreshold = 20.0
    var globalFiveHourSecondThreshold = 5.0
    var globalSevenDayFirstThreshold = 20.0
    var globalSevenDaySecondThreshold = 5.0
    var globalBalanceFirstThreshold = 5.0
    var globalBalanceSecondThreshold = 0.0
    var agentEnabled = Self.defaultAgentEnabled
    var providerPreferences: [BalanceNotificationProviderPreference] = []
    /// The notification preference for a provider without an explicit override.
    var unlistedProvidersEnabled = true
    var resourceRules: [BalanceNotificationResourceRule] = []
    var localOfficialAdoptedAgents: [String] = []
    /// Crossing progress of accounts that are not currently active, keyed by
    /// resource and account scope, restored when that account returns.
    var parkedProgress: [String: BalanceNotificationProgress] = [:]
    var pauseUntil: Date?
    /// Preserves whether the user chose a fixed duration or local-day pause.
    var pauseMode: BalanceNotificationPauseMode?
    /// Off by default: banners appear unasked, also while sharing the screen.
    var showsAccountEmail = false
    var balanceClickTarget = BalanceNotificationClickTarget.agent
    /// The Focus hint is shown until the user has dealt with it once.
    var focusHintDismissed = false

    private enum CodingKeys: String, CodingKey {
        case globalEnabled
        case globalQuotaThreshold
        case globalBalanceThreshold
        case globalFiveHourFirstThreshold
        case globalFiveHourSecondThreshold
        case globalSevenDayFirstThreshold
        case globalSevenDaySecondThreshold
        case globalBalanceFirstThreshold
        case globalBalanceSecondThreshold
        case agentEnabled
        case providerPreferences
        case unlistedProvidersEnabled
        case resourceRules
        case localOfficialAdoptedAgents
        case parkedProgress
        case pauseUntil
        case pauseMode
        case showsAccountEmail
        case balanceClickTarget
        case focusHintDismissed
    }

    init() {}

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        globalEnabled = try container.decodeIfPresent(Bool.self, forKey: .globalEnabled) ?? false
        globalQuotaThreshold = try container.decodeIfPresent(Double.self, forKey: .globalQuotaThreshold) ?? 20
        globalBalanceThreshold = try container.decodeIfPresent(Double.self, forKey: .globalBalanceThreshold) ?? 5
        globalFiveHourFirstThreshold = try container.decodeIfPresent(Double.self, forKey: .globalFiveHourFirstThreshold) ?? globalQuotaThreshold
        globalFiveHourSecondThreshold = try container.decodeIfPresent(Double.self, forKey: .globalFiveHourSecondThreshold) ?? 5
        globalSevenDayFirstThreshold = try container.decodeIfPresent(Double.self, forKey: .globalSevenDayFirstThreshold) ?? globalQuotaThreshold
        globalSevenDaySecondThreshold = try container.decodeIfPresent(Double.self, forKey: .globalSevenDaySecondThreshold) ?? 5
        globalBalanceFirstThreshold = try container.decodeIfPresent(Double.self, forKey: .globalBalanceFirstThreshold) ?? globalBalanceThreshold
        globalBalanceSecondThreshold = try container.decodeIfPresent(Double.self, forKey: .globalBalanceSecondThreshold) ?? 0
        let needsMigration = !container.contains(.unlistedProvidersEnabled)
        agentEnabled = try container.decodeIfPresent([String: Bool].self, forKey: .agentEnabled)
            ?? Self.defaultAgentEnabled
        providerPreferences = try container.decodeIfPresent([BalanceNotificationProviderPreference].self, forKey: .providerPreferences) ?? []
        unlistedProvidersEnabled = try container.decodeIfPresent(Bool.self, forKey: .unlistedProvidersEnabled) ?? true
        resourceRules = try container.decodeIfPresent([BalanceNotificationResourceRule].self, forKey: .resourceRules) ?? []
        localOfficialAdoptedAgents = try container.decodeIfPresent([String].self, forKey: .localOfficialAdoptedAgents) ?? []
        parkedProgress = try container.decodeIfPresent([String: BalanceNotificationProgress].self, forKey: .parkedProgress) ?? [:]
        pauseUntil = try container.decodeIfPresent(Date.self, forKey: .pauseUntil)
        showsAccountEmail = try container.decodeIfPresent(Bool.self, forKey: .showsAccountEmail) ?? false
        focusHintDismissed = try container.decodeIfPresent(Bool.self, forKey: .focusHintDismissed) ?? false
        balanceClickTarget = (try? container.decodeIfPresent(BalanceNotificationClickTarget.self, forKey: .balanceClickTarget)) ?? .agent
        if let rawMode = try? container.decode(String.self, forKey: .pauseMode) {
            pauseMode = BalanceNotificationPauseMode(rawValue: rawMode)
        }
        if needsMigration {
            migrateLegacySettings()
        }
    }

    private mutating func migrateLegacySettings() {
        if globalEnabled {
            unlistedProvidersEnabled = false
        } else {
            for agent in BalanceNotificationAgent.allCases {
                agentEnabled[agent.rawValue] = true
            }
            providerPreferences = []
            unlistedProvidersEnabled = true
        }

        for index in resourceRules.indices {
            if !resourceRules[index].enabled {
                // Preserve pending progress. Its next recovery check uses
                // the standard hysteresis with a zero threshold as the base.
                resourceRules[index].enabled = true
                resourceRules[index].firstThreshold = 0
                resourceRules[index].secondThreshold = 0
                resourceRules[index].usesGlobalDefaults = false
            } else if resourceRules[index].firstThreshold == 0,
                      resourceRules[index].secondEnabled,
                      resourceRules[index].secondThreshold > 0 {
                resourceRules[index].firstThreshold = resourceRules[index].secondThreshold
                resourceRules[index].secondThreshold = 0
            } else if !resourceRules[index].secondEnabled {
                resourceRules[index].secondThreshold = 0
            }
            resourceRules[index].secondEnabled = resourceRules[index].secondThreshold > 0
        }

        Self.migrateGlobalThresholds(first: &globalFiveHourFirstThreshold, second: &globalFiveHourSecondThreshold)
        Self.migrateGlobalThresholds(first: &globalSevenDayFirstThreshold, second: &globalSevenDaySecondThreshold)
        Self.migrateGlobalThresholds(first: &globalBalanceFirstThreshold, second: &globalBalanceSecondThreshold)
    }

    private static func migrateGlobalThresholds(first: inout Double, second: inout Double) {
        if first == 0, second > 0 {
            first = second
            second = 0
        }
    }

    func isAgentEnabled(_ agent: BalanceNotificationAgent) -> Bool {
        agentEnabled[agent.rawValue] ?? true
    }

    mutating func adoptLocalOfficialSettings(agent: BalanceNotificationAgent, from sourceID: String, to targetID: String) -> Bool {
        guard !localOfficialAdoptedAgents.contains(agent.rawValue) else { return false }
        let preference = providerPreferences.first { $0.agent == agent && $0.providerID == sourceID }
        let rules = resourceRules.filter { $0.key.agent == agent && $0.key.providerID == sourceID }
        guard preference != nil || !rules.isEmpty else { return false }
        localOfficialAdoptedAgents.append(agent.rawValue)
        guard !providerPreferences.contains(where: { $0.agent == agent && $0.providerID == targetID }),
              !resourceRules.contains(where: { $0.key.agent == agent && $0.key.providerID == targetID }) else { return false }
        if let preference { setProviderEnabled(preference.enabled, for: agent, providerID: targetID) }
        resourceRules += rules.map { rule in
            BalanceNotificationResourceRule(
                key: .init(agent: agent, providerID: targetID, resourceID: rule.key.resourceID),
                kind: rule.kind, unit: rule.unit, enabled: rule.enabled, firstThreshold: rule.firstThreshold,
                secondEnabled: rule.secondEnabled, secondThreshold: rule.secondThreshold,
                recoveryEnabled: rule.recoveryEnabled, usesGlobalDefaults: rule.usesGlobalDefaults)
        }
        return true
    }

    mutating func setAgentEnabled(_ enabled: Bool, for agent: BalanceNotificationAgent) {
        agentEnabled[agent.rawValue] = enabled
    }

    func isProviderEnabled(_ agent: BalanceNotificationAgent, providerID: String) -> Bool {
        providerPreferences.first {
            $0.agent == agent && $0.providerID == providerID
        }?.enabled ?? unlistedProvidersEnabled
    }

    mutating func setProviderEnabled(
        _ enabled: Bool,
        for agent: BalanceNotificationAgent,
        providerID: String
    ) {
        if let index = providerPreferences.firstIndex(where: {
            $0.agent == agent && $0.providerID == providerID
        }) {
            providerPreferences[index].enabled = enabled
        } else {
            providerPreferences.append(
                BalanceNotificationProviderPreference(
                    agent: agent,
                    providerID: providerID,
                    enabled: enabled
                )
            )
        }
    }

    func rule(for key: BalanceNotificationResourceKey) -> BalanceNotificationResourceRule? {
        resourceRules.first { $0.key == key }
    }

    func globalThresholds(
        for key: BalanceNotificationResourceKey,
        kind: BalanceNotificationResourceKind
    ) -> (first: Double, second: Double) {
        switch Self.defaultRuleID(for: key, kind: kind) {
        case "weekly": return (globalSevenDayFirstThreshold, globalSevenDaySecondThreshold)
        case "balance": return (globalBalanceFirstThreshold, globalBalanceSecondThreshold)
        default: return (globalFiveHourFirstThreshold, globalFiveHourSecondThreshold)
        }
    }

    /// Which Default Rule a resource inherits. Other quota windows, such as a 30-day one, have none
    /// of their own and follow the 5-hour rule. Reading, updating and editing all have to agree on it.
    static func defaultRuleID(for key: BalanceNotificationResourceKey, kind: BalanceNotificationResourceKind) -> String {
        switch key.resourceID {
        case "five-hour", "weekly": return key.resourceID
        default: return kind == .balance ? "balance" : "five-hour"
        }
    }

    /// Gives every inheriting rule the current default lines. A changed line starts a new cycle.
    mutating func applyDefaultThresholdsToInheritingRules(where includes: (BalanceNotificationResourceRule) -> Bool = { _ in true }) {
        for index in resourceRules.indices where resourceRules[index].usesGlobalDefaults && includes(resourceRules[index]) {
            var rule = resourceRules[index]
            let defaults = globalThresholds(for: rule.key, kind: rule.kind)
            let first = BalanceNotificationResourceRule.normalizedFirstThreshold(defaults.first, kind: rule.kind)
            let second = BalanceNotificationResourceRule.normalizedSecondThreshold(defaults.second, firstThreshold: first, kind: rule.kind)
            guard rule.firstThreshold != first || rule.secondEnabled != (second > 0)
                    || (rule.secondEnabled && rule.secondThreshold != second) else { continue }
            rule.firstThreshold = first
            rule.secondThreshold = second
            rule.secondEnabled = second > 0
            rule.stage = .normal
            rule.lastValue = nil
            clearParkedProgress(for: rule.key)
            resourceRules[index] = rule
        }
    }

    func defaultRule(
        for key: BalanceNotificationResourceKey,
        kind: BalanceNotificationResourceKind,
        unit: String?
    ) -> BalanceNotificationResourceRule {
        let thresholds = globalThresholds(for: key, kind: kind)
        return BalanceNotificationResourceRule(
            key: key,
            kind: kind,
            unit: unit,
            firstThreshold: thresholds.first,
            secondEnabled: thresholds.second > 0,
            secondThreshold: thresholds.second,
            usesGlobalDefaults: true
        )
    }

    mutating func setGlobalThresholds(
        for resourceID: String,
        first: Double,
        second: Double
    ) {
        switch resourceID {
        case "five-hour":
            globalFiveHourFirstThreshold = first
            globalFiveHourSecondThreshold = second
            globalQuotaThreshold = first
        case "weekly":
            globalSevenDayFirstThreshold = first
            globalSevenDaySecondThreshold = second
        case "balance":
            globalBalanceFirstThreshold = first
            globalBalanceSecondThreshold = second
            globalBalanceThreshold = first
        default:
            break
        }
    }

    mutating func rule(
        for key: BalanceNotificationResourceKey,
        kind: BalanceNotificationResourceKind,
        unit: String?
    ) -> BalanceNotificationResourceRule {
        if let existing = rule(for: key) {
            var copy = existing
            copy.update(kind: kind, unit: unit)
            return copy
        }
        return defaultRule(for: key, kind: kind, unit: unit)
    }

    func hasCustomRules(for agent: BalanceNotificationAgent) -> Bool {
        resourceRules.contains { $0.key.agent == agent && !$0.usesGlobalDefaults }
    }

    mutating func upsert(_ rule: BalanceNotificationResourceRule) {
        if let index = resourceRules.firstIndex(where: { $0.key == rule.key }) {
            resourceRules[index] = rule
        } else {
            resourceRules.append(rule)
        }
    }

    mutating func resetTransientState() {
        for index in resourceRules.indices {
            resourceRules[index].stage = .normal
            resourceRules[index].lastValue = nil
        }
        parkedProgress.removeAll()
    }

    private static func parkedKey(_ key: BalanceNotificationResourceKey, scope: String) -> String {
        [key.agent.rawValue, key.providerID, key.resourceID, scope].joined(separator: "\u{0}")
    }

    /// Makes `rule` hold the crossing progress of `scope`: the current account's
    /// progress is parked and the target account's own progress (or a fresh
    /// cycle) is loaded. Returns true when stored state changed.
    @discardableResult
    mutating func activateProgress(_ rule: inout BalanceNotificationResourceRule, scope: String?) -> Bool {
        guard let scope, rule.progressScope != scope else { return false }
        // Progress saved before accounts were tracked belongs to whichever
        // account reports first; adopting it avoids a repeat alert on upgrade.
        guard let current = rule.progressScope else {
            rule.progressScope = scope
            return true
        }
        if rule.stage != .normal || rule.lastValue != nil {
            parkedProgress[Self.parkedKey(rule.key, scope: current)] =
                BalanceNotificationProgress(stage: rule.stage, lastValue: rule.lastValue)
        }
        let restored = parkedProgress.removeValue(forKey: Self.parkedKey(rule.key, scope: scope))
        rule.stage = restored?.stage ?? .normal
        rule.lastValue = restored?.lastValue
        rule.progressScope = scope
        return true
    }

    /// A threshold/source change starts a fresh cycle for every account.
    mutating func clearParkedProgress(for key: BalanceNotificationResourceKey) {
        let prefix = [key.agent.rawValue, key.providerID, key.resourceID, ""].joined(separator: "\u{0}")
        parkedProgress = parkedProgress.filter { !$0.key.hasPrefix(prefix) }
    }
}

final class BalanceNotificationSettingsStore {
    static let storageKey = "balancebar.notificationSettings.v1"

    private let defaults: UserDefaults
    private(set) var settings: BalanceNotificationSettings

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        var needsMigrationPersistence = false
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode(BalanceNotificationSettings.self, from: data) {
            settings = decoded
            if let stored = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                needsMigrationPersistence = stored["unlistedProvidersEnabled"] == nil
            }
        } else {
            settings = BalanceNotificationSettings()
        }
        normalize()
        if needsMigrationPersistence { persist() }
    }

    func update(_ change: (inout BalanceNotificationSettings) -> Void) {
        var next = settings
        change(&next)
        settings = next
        persist()
    }

    func replace(_ value: BalanceNotificationSettings) {
        settings = value
        normalize()
        persist()
    }

    private func normalize() {
        for agent in BalanceNotificationAgent.allCases where settings.agentEnabled[agent.rawValue] == nil {
            settings.agentEnabled[agent.rawValue] = true
        }
        settings.globalQuotaThreshold = BalanceNotificationResourceRule.normalizedFirstThreshold(
            settings.globalQuotaThreshold,
            kind: .quotaPercent
        )
        settings.globalBalanceThreshold = BalanceNotificationResourceRule.normalizedFirstThreshold(
            settings.globalBalanceThreshold,
            kind: .balance
        )
        settings.globalFiveHourFirstThreshold = BalanceNotificationResourceRule.normalizedFirstThreshold(
            settings.globalFiveHourFirstThreshold,
            kind: .quotaPercent
        )
        settings.globalFiveHourSecondThreshold = BalanceNotificationResourceRule.normalizedSecondThreshold(
            settings.globalFiveHourSecondThreshold,
            firstThreshold: settings.globalFiveHourFirstThreshold,
            kind: .quotaPercent
        )
        settings.globalSevenDayFirstThreshold = BalanceNotificationResourceRule.normalizedFirstThreshold(
            settings.globalSevenDayFirstThreshold,
            kind: .quotaPercent
        )
        settings.globalSevenDaySecondThreshold = BalanceNotificationResourceRule.normalizedSecondThreshold(
            settings.globalSevenDaySecondThreshold,
            firstThreshold: settings.globalSevenDayFirstThreshold,
            kind: .quotaPercent
        )
        settings.globalBalanceFirstThreshold = BalanceNotificationResourceRule.normalizedFirstThreshold(
            settings.globalBalanceFirstThreshold,
            kind: .balance
        )
        settings.globalBalanceSecondThreshold = BalanceNotificationResourceRule.normalizedSecondThreshold(
            settings.globalBalanceSecondThreshold,
            firstThreshold: settings.globalBalanceFirstThreshold,
            kind: .balance
        )
        settings.resourceRules = settings.resourceRules.map { rule in
            var normalized = rule
            normalized.firstThreshold = BalanceNotificationResourceRule.normalizedFirstThreshold(
                rule.firstThreshold,
                kind: rule.kind
            )
            normalized.secondThreshold = BalanceNotificationResourceRule.normalizedSecondThreshold(
                rule.secondThreshold,
                firstThreshold: normalized.firstThreshold,
                kind: normalized.kind
            )
            return normalized
        }
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(settings) else { return }
        defaults.set(data, forKey: Self.storageKey)
    }
}
