import Foundation

/// Supplies deterministic quota data only to the explicitly named
/// demo bundles. Normal development and production bundles return nil and
/// continue to use the live official quota response.
enum DevelopmentLunaReserveDemo {
    enum Mode: String {
        case zero
        case unavailable
        case fiveHourExhausted = "five-hour-exhausted"
        case sevenDayExhausted = "seven-day-exhausted"
        case bothExhausted = "both-exhausted"
    }

    private static let infoPlistKey = "BalanceBarLunaReserveDemo"

    static func snapshot(
        providerName: String,
        date: Date = Date()
    ) -> Snapshot? {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier,
              bundleIdentifier.contains(".demo."),
              let rawMode = Bundle.main.object(forInfoDictionaryKey: infoPlistKey) as? String,
              let mode = Mode(rawValue: rawMode)
        else {
            return nil
        }
        return snapshot(mode: mode, providerName: providerName, date: date)
    }

    static func snapshot(
        mode: Mode,
        providerName: String,
        date: Date = Date()
    ) -> Snapshot {
        let fiveHourRemaining: Double
        let sevenDayRemaining: Double
        switch mode {
        case .fiveHourExhausted:
            fiveHourRemaining = 0
            sevenDayRemaining = 60
        case .sevenDayExhausted:
            fiveHourRemaining = 75
            sevenDayRemaining = 0
        case .bothExhausted:
            fiveHourRemaining = 0
            sevenDayRemaining = 0
        case .zero, .unavailable:
            fiveHourRemaining = 75
            sevenDayRemaining = 60
        }
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: fiveHourRemaining,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2h0m",
                durationSeconds: 5 * 3_600
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: sevenDayRemaining,
                label: tr(.keyResponseParsers7DayQuota),
                daysText: tr(.keyResponseParsers7Days),
                reset: "5d3h",
                durationSeconds: 7 * 86_400
            )
        ]
        let reserve: LunaReserveQuota
        switch mode {
        case .zero:
            reserve = LunaReserveQuota(
                status: .available,
                remaining: 0,
                reset: "1h30m"
            )
        case .unavailable:
            reserve = LunaReserveQuota(
                status: .unavailable,
                remaining: nil,
                reset: nil
            )
        case .fiveHourExhausted, .sevenDayExhausted, .bothExhausted:
            reserve = LunaReserveQuota(
                status: .available,
                remaining: 45,
                reset: "1h30m"
            )
        }
        return .official(
            providerName,
            windows[1].remaining,
            windows[1].label,
            windows[1].reset,
            date,
            windows: windows,
            lunaReserve: reserve
        )
    }
}

/// Supplies a deterministic banked-reset list only to the explicitly named
/// demo bundle. Normal development and production bundles return nil.
enum DevelopmentBankedResetDemo {
    enum Mode: String {
        case tenCards = "banked-reset-10"
        case zeroCards = "banked-reset-0"
        case confirmed = "banked-reset-confirmed"
        case countdown = "banked-reset-countdown"
    }

    static let cardCount = 10
    private static let infoPlistKey = "BalanceBarBankedResetDemo"
    private static let remainingOffsets: [TimeInterval] = [
        30 * 60,
        6 * 3_600,
        18 * 3_600,
        30 * 3_600,
        2 * 86_400,
        3 * 86_400,
        (4 * 86_400) + (12 * 3_600),
        6 * 86_400,
        8 * 86_400,
        10 * 86_400
    ]

    static func snapshot(
        providerName: String,
        date: Date = Date()
    ) -> Snapshot? {
        guard let bundleIdentifier = Bundle.main.bundleIdentifier,
              bundleIdentifier.contains(".demo."),
              let rawMode = Bundle.main.object(forInfoDictionaryKey: infoPlistKey) as? String,
              let mode = Mode(rawValue: rawMode)
        else {
            return nil
        }
        return snapshot(mode: mode, providerName: providerName, date: date)
    }

    static func snapshot(
        mode: Mode,
        providerName: String,
        date: Date = Date()
    ) -> Snapshot {
        SwitchLog.write(
            "banked-reset demo snapshot requested; mode=\(mode.rawValue); provider=\(providerName)",
            level: .debug,
            category: "configuration"
        )
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2h0m",
                durationSeconds: 5 * 3_600
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota),
                daysText: tr(.keyResponseParsers7Days),
                reset: "5d3h",
                durationSeconds: 7 * 86_400
            )
        ]
        let cardList: [CodexBankedResetCard]
        switch mode {
        case .tenCards:
            cardList = cards(now: date)
        case .zeroCards:
            cardList = []
        case .confirmed, .countdown:
            cardList = Array(cards(now: date).prefix(2))
        }
        var forecast = CodexResetForecast.demo(updatedAt: date)
        if mode == .confirmed {
            forecast.officialSignal = CodexResetOfficialSignal(
                probability: .percent(80),
                targetAt: date.addingTimeInterval(3 * 3_600),
                publishedAt: date.addingTimeInterval(-3_600),
                episodeKey: "demo-confirmed"
            )
            forecast.officialResetObservation = .observed
        } else if mode == .countdown {
            // Keep a valid publish → deadline span at any launch time so the
            // demo always exercises the full-width countdown progress row.
            forecast.officialSignal = CodexResetOfficialSignal(
                probability: .percent(80),
                targetAt: nextLocalEightPM(after: date),
                publishedAt: date.addingTimeInterval(-3_600),
                episodeKey: "demo-countdown"
            )
        }
        let displayedProviderName = mode == .countdown
            ? "\(providerName) · DEMO 20:00"
            : providerName
        return .official(
            displayedProviderName,
            windows[1].remaining,
            windows[1].label,
            windows[1].reset,
            date,
            windows: windows,
            bankedReset: CodexBankedReset(cards: cardList),
            resetForecast: forecast
        )
    }

    /// Next 20:00 in the current local zone. Using the local calendar keeps the
    /// demo aligned with the user's wall clock; the menu still formats the
    /// instant in the configured display time zone.
    static func nextLocalEightPM(
        after date: Date,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        var components = calendar.dateComponents([.year, .month, .day], from: date)
        components.hour = 20
        components.minute = 0
        components.second = 0
        guard let today = calendar.date(from: components) else {
            return date.addingTimeInterval(3 * 3_600)
        }
        if today > date { return today }
        return calendar.date(byAdding: .day, value: 1, to: today)
            ?? date.addingTimeInterval(23 * 3_600)
    }

    static func cards(now: Date) -> [CodexBankedResetCard] {
        remainingOffsets.enumerated().map { index, offset in
            let expiresAt = now.addingTimeInterval(offset)
            let remaining = CodexBankedResetFormatting.remaining(until: expiresAt, now: now)
            return CodexBankedResetCard(
                id: "demo-\(index + 1)",
                resetType: "codex_rate_limits",
                titleText: tr(.keyCodexBankedResetFullResetTitle),
                windowText: tr(.keyCodexBankedResetFullResetWindow),
                expiresAt: expiresAt,
                expiresText: CodexBankedResetFormatting.expiryText(
                    for: expiresAt,
                    relativeTo: now
                ),
                remainingText: remaining?.text,
                remainingIsWarning: remaining?.isWarning ?? false,
                windowKeys: OfficialQuotaResponseParser.fullCodexResetWindowKeys,
                titleLocalizationKey: .keyCodexBankedResetFullResetTitle
            )
        }
    }
}

/// A direct Codex official login failure: the card reason, its recovery button and the
/// short account-row status (Issue #674).
struct CodexOfficialFailure: Equatable {
    let reason: String
    let action: FailureRecovery
    let accountReason: OpenAIAccountPresentation.UnavailableReason
}

struct ProviderRefreshActions {
    let currentProvider: (AssistantClient) -> CCSwitchProvider?
    let isActiveClient: (AssistantClient) -> Bool
    let render: (Snapshot) -> Void
    let storeClientSnapshot: (AssistantClient, String, Snapshot) -> Void
    var storeClientSnapshotWithRevision: ((AssistantClient, String, String, Snapshot) -> Void)? = nil
    let quickSwitchSummaryChanged: (String) -> Void
    var notificationSnapshot: ((AssistantClient, String, Snapshot) -> Void)? = nil
    /// The latest request for these providers failed; their last notification
    /// samples are no longer current until a real refresh succeeds.
    var notificationSamplesInvalidated: ((AssistantClient, Set<String>, String?) -> Void)? = nil
    /// The signed-in account (opaque identity) behind this client's official
    /// quota, reported on every observation so notifications never rely on
    /// this coordinator's resettable provider indices.
    var notificationAccountScopeChanged: ((AssistantClient, String?) -> Void)? = nil
    var quickSwitchSafetyChanged: ((CCSwitchQuickSwitchSafety) -> Void)? = nil
    var aggregationChanged: (([AggregatedProviderDisplay], Bool) -> Void)? = nil
    var ownedRender: ((String, Snapshot) -> Void)? = nil
}

/// Persists only the local observation state needed to survive menu rebuilds
/// and app restarts. The key is scoped by provider and account identity so a
/// different Codex account can never consume another account's evidence.
final class CodexResetObservationStore {
    private struct Entry: Codable {
        let episodeKey: String
        let observation: CodexResetObservation
    }

    private let defaults: UserDefaults
    private let keyPrefix = "BalanceBar.codexResetObservation."

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load(providerID: String, accountKey: String) -> (episodeKey: String, observation: CodexResetObservation)? {
        guard let data = defaults.data(forKey: key(providerID: providerID, accountKey: accountKey)),
              let entry = try? PropertyListDecoder().decode(Entry.self, from: data) else {
            return nil
        }
        return (entry.episodeKey, entry.observation)
    }

    func save(
        providerID: String,
        accountKey: String,
        episodeKey: String,
        observation: CodexResetObservation
    ) {
        guard let data = try? PropertyListEncoder().encode(
            Entry(episodeKey: episodeKey, observation: observation)
        ) else { return }
        defaults.set(data, forKey: key(providerID: providerID, accountKey: accountKey))
    }

    func remove(providerID: String, accountKey: String) {
        defaults.removeObject(forKey: key(providerID: providerID, accountKey: accountKey))
    }

    func loadQuotaEvidence(providerID: String, accountKey: String) -> CodexResetObservation? {
        guard let data = defaults.data(forKey: key(providerID: providerID, accountKey: accountKey) + ".quotaEvidence") else { return nil }
        return try? PropertyListDecoder().decode(CodexResetObservation.self, from: data)
    }

    func saveQuotaEvidence(providerID: String, accountKey: String, evidence: CodexResetObservation) {
        guard let data = try? PropertyListEncoder().encode(evidence) else { return }
        defaults.set(data, forKey: key(providerID: providerID, accountKey: accountKey) + ".quotaEvidence")
    }

    // Separate payload/key: never migrate, overwrite or reinterpret reset-event records.
    private struct PredictionWindow: Codable {
        let cycle: QuotaPredictionCycle
        var lastRemaining: Double
        var suppressed: Bool
    }
    private struct PredictionEntry: Codable {
        var windows: [PredictionWindow] = []
        var lastProcessedResetEventID: Date?
        var lastSampleAt: Date?
    }

    /// Called at the accepted quota-response boundary on the coordinator's serial queue.
    /// Missing/invalid individual windows retain prior state and yield no context;
    /// the other valid window remains independent.
    func updatePredictionContexts(providerID: String, accountKey: String,
                                  windows: [OfficialQuotaWindow], now: Date) -> [QuotaPredictionContext] {
        guard !accountKey.isEmpty, now.timeIntervalSince1970.isFinite else { return [] }
        let storageKey = key(providerID: providerID, accountKey: accountKey) + ".predictionCycles"
        var entry = defaults.data(forKey: storageKey).flatMap {
            try? PropertyListDecoder().decode(PredictionEntry.self, from: $0)
        } ?? PredictionEntry()
        if let last = entry.lastSampleAt, now < last { return [] }
        // The independent quota journal already applies the complete-snapshot reset rule.
        // Announcement state/request success is deliberately not a prerequisite here.
        if let evidence = loadQuotaEvidence(providerID: providerID, accountKey: accountKey),
           evidence.state == .observed, let event = evidence.detectedAt,
           event.timeIntervalSince1970.isFinite, event <= now,
           entry.lastProcessedResetEventID.map({ event > $0 }) ?? true {
            for index in entry.windows.indices { entry.windows[index].suppressed = true }
            entry.lastProcessedResetEventID = event
        }
        var contexts: [QuotaPredictionContext] = []
        for kind in [OfficialQuotaWindow.Kind.fiveHour, .sevenDay] {
            let matches = windows.filter { $0.kind == kind }
            guard matches.count == 1, let window = matches.first,
                  OfficialQuotaUsagePace.make(for: window, now: now) != nil,
                  let cycle = QuotaPredictionCycle(window: window) else { continue }
            let index: Int
            if let existing = entry.windows.firstIndex(where: { $0.cycle.kind == kind }) {
                index = existing
                if entry.windows[index].cycle != cycle {
                    // Old/out-of-order cycle metadata cannot resurrect an earlier basis.
                    guard cycle.resetAt > entry.windows[index].cycle.resetAt else { continue }
                    entry.windows[index] = PredictionWindow(cycle: cycle, lastRemaining: window.remaining, suppressed: false)
                } else {
                    if window.remaining > entry.windows[index].lastRemaining {
                        entry.windows[index].suppressed = true
                    }
                    entry.windows[index].lastRemaining = window.remaining
                }
            } else {
                index = entry.windows.count
                entry.windows.append(PredictionWindow(cycle: cycle, lastRemaining: window.remaining, suppressed: false))
            }
            contexts.append(QuotaPredictionContext(cycle: cycle,
                inferredCycleStart: entry.windows[index].suppressed ? nil : OfficialQuotaUsagePrediction.inferredCycleStart(for: window)))
        }
        entry.lastSampleAt = now
        if let data = try? PropertyListEncoder().encode(entry) { defaults.set(data, forKey: storageKey) }
        return contexts
    }

    private func key(providerID: String, accountKey: String) -> String {
        keyPrefix + providerID + "." + accountKey
    }
}

/// Owns standard Provider balance/quota requests, request cadence, quick
/// switch summaries, and Provider-balance fallback snapshots. It has no AppKit
/// page/window ownership; results leave through explicit value callbacks.
final class ProviderRefreshCoordinator {
    private enum QuickSwitchSummaryPayload: Equatable {
        case formatted(String)
        case officialWindows([OfficialQuotaWindow])
    }

    private let repository: CCSwitchRepository
    private let resolver: CurrentProviderResolver
    private let officialQuotaClient: OfficialQuotaClient
    private let balanceAPIClient: BalanceAPIClient
    private let balanceProgressStore: ProviderBalanceProgressStore
    private let queue: DispatchQueue
    private let queueKey = DispatchSpecificKey<Void>()
    private let now: () -> Date
    private let refreshPreferences: AppPreferences?
    private var officialRefreshInterval: TimeInterval { refreshPreferences?.officialUsageRefreshInterval ?? 60 }
    private var lastOfficialSummaryFetch: [SummaryIdentity: Date] = [:]
    private var knownOfficialSummaryIDs: Set<SummaryIdentity> = []
    private var knownAPISummaryIDs: Set<SummaryIdentity> = []
    private var lastAPISummaryFetch: [SummaryIdentity: Date] = [:]
    private var loadedSummaryClients: Set<AssistantClient> = []
    /// Claude official quota path (identity → scheduler → merge engine →
    /// status and notifications). Every Claude official Provider shows the
    /// same account-wide data, so one pipeline serves them all.
    private let claudeQuota: ClaudeQuotaPipeline?
    /// The current standard Claude official Provider that receives pipeline updates.
    private var claudeStandardTarget: (providerID: String, providerName: String, revision: String)?
    private var claudeObservedEpoch: AccountEpoch?
    private var claudeOfficialSummaryNames: [String: String] = [:]
    /// The newest reading handed to notifications and the Providers that received it.
    private var lastClaudeNotification: (snapshot: Snapshot, providerIDs: Set<String>)?
    /// Last standard snapshot published for Claude, so identical state is not rendered twice.
    private var lastClaudePublication: (providerID: String, revision: String, snapshot: Snapshot)?
    private let actions: ProviderRefreshActions
    private let codexResetObservationStore: CodexResetObservationStore
    private let codexResetCardCache: CodexResetCardCacheStore
    private let codexResetAIDeadlineStore: CodexResetAIDeadlineStore
    // Cadence timestamps are owned by `queue`; public entry points never read
    // or write them until their work reaches that serial boundary.
    private var lastBalanceFetch: Date?
    private var lastOfficialFetch: Date?
    private var lastLocalCodexFetch: Date?
    private var quickSwitchSourceRevisions: [AssistantClient: [String: String]] = [:]
    private var lastStandardSourceKey: String?
    private var quickSwitchSummaryLock = NSLock()
    private struct SummaryIdentity: Hashable { let client: AssistantClient; let providerID: String }
    private var quickSwitchSummaryPayloads: [SummaryIdentity: QuickSwitchSummaryPayload] = [:]
    private var aggregationRetry: DispatchWorkItem?
    private var providerBalanceSnapshots = ProviderBalanceSnapshotCache()
    private struct ResetCardFetchState {
        let revision: String
        let accountScope: String?
        let cardsFetchedAt: Date?
        let cards: CodexBankedReset?
        let forecast: CodexResetForecast
    }
    private struct ProviderSnapshotKey: Hashable {
        let clientID: String
        let providerID: String
        let revision: String
    }
    private var nonOfficialResetCards: [String: ResetCardFetchState] = [:]
    private var latestProviderSnapshots: [ProviderSnapshotKey: Snapshot] = [:]
    private var nonOfficialResetRequests: [String: UUID] = [:]
    private var nonOfficialResetRequestContexts: [String: OfficialQuotaRequestContext] = [:]
    static let nonOfficialResetCardRefreshInterval: TimeInterval = 5 * 60
    private var aggregationEntries: [AggregatedProviderEntry] = []
    private var aggregationDisplays: [AggregationDisplayIdentity: AggregatedProviderDisplay] = [:]
    private let aggregationReadFailures = CCSwitchReadFailureTracker()
    private var aggregationShowsDatabaseFailure = false
    private var aggregationAttempts: [AggregationDisplayIdentity: Date] = [:]
    private var aggregationRequests: [AggregationDisplayIdentity: UUID] = [:]
    private var aggregationPending: [AggregationDisplayIdentity] = []
    private var aggregationReader: CCSwitchAggregationRepository?
    private var aggregationBlocked = true
    private var quickSwitchSafety: CCSwitchQuickSwitchSafety = .blockedUntrusted
    private var lastQuickSwitchSafety: CCSwitchQuickSwitchSafety?
    private var standardOfficialRequests: [AssistantClient: OfficialQuotaRequestContext] = [:]
    /// Last successful direct Codex official snapshot per Provider. A later failed refresh of
    /// the same Provider revision and account keeps it on screen as stale data (Issue #674).
    private var lastCodexOfficialSuccess: [String: (revision: String, accountKey: String?, snapshot: Snapshot)] = [:]
    private var aggregationOfficialRequests: [AggregationDisplayIdentity: OfficialQuotaRequestContext] = [:]
    private var lastAggregationPublication: (displays: [AggregatedProviderDisplay], blocked: Bool)?
    private let lifetime = OfficialResponseGeneration()
    private var standardPublicationEpoch = OfficialResponseGeneration()
    private struct CachedCodexResetForecast {
        let forecast: CodexResetForecast
        let fetchedAt: Date
    }
    // The public forecast is published with max-age=60. Avoid retaining an
    // obsolete announced deadline after upstream replaces or retracts it.
    static let codexResetForecastTTL: TimeInterval = 60
    // Failed/unavailable requests retry on the ordinary quota refresh cadence;
    // only successful forecasts receive the longer cache lifetime.
    static let codexResetForecastRetryInterval: TimeInterval = 60
    private var cachedCodexResetForecast: CachedCodexResetForecast?
    private var inFlightForecastCompletions: [(CodexResetForecast) -> Void] = []
    private var forecastRequestInFlight = false
    private var lastForecastAttempt: Date?
    /// The adopted AI deadline, read from disk on first use and rechecked against the
    /// current official post before every use.
    private lazy var codexResetAIDeadline: CodexResetAIDeadline? = codexResetAIDeadlineStore.load()
    private var aiDeadlineRequestInFlight = false
    private var aiDeadlineCompletions: [(CodexResetForecast) -> Void] = []
    // Response ownership is independent of quota values. The token is also read
    // on the main queue, so validity is synchronized instead of reading the map.
    private final class OfficialResponseGeneration {
        private let lock = NSLock()
        private var valid = true
        func invalidate() { lock.lock(); valid = false; lock.unlock() }
        func isCurrent() -> Bool { lock.lock(); defer { lock.unlock() }; return valid }
    }
    private var officialResponseGenerations: [String: OfficialResponseGeneration] = [:]
    private var codexQuotaEvidence: [String: CodexResetObservation] = [:]
    private var codexResetObservations: [String: (episodeKey: String, observation: CodexResetObservation)] = [:]

    init(
        repository: CCSwitchRepository,
        resolver: CurrentProviderResolver? = nil,
        officialQuotaClient: OfficialQuotaClient,
        balanceAPIClient: BalanceAPIClient = BalanceAPIClient(),
        balanceProgressStore: ProviderBalanceProgressStore = ProviderBalanceProgressStore(),
        codexResetObservationStore: CodexResetObservationStore = CodexResetObservationStore(),
        codexResetCardCache: CodexResetCardCacheStore = CodexResetCardCacheStore(),
        codexResetAIDeadlineStore: CodexResetAIDeadlineStore = CodexResetAIDeadlineStore(),
        queue: DispatchQueue = DispatchQueue(label: "local.balancebar.provider-refresh"),
        actions: ProviderRefreshActions,
        refreshPreferences: AppPreferences? = nil,
        claudeQuota: ClaudeQuotaPipeline? = nil,
        now: @escaping () -> Date = { Date() }
    ) {
        self.claudeQuota = claudeQuota
        self.repository = repository
        self.resolver = resolver ?? CurrentProviderResolver(repository: repository)
        self.officialQuotaClient = officialQuotaClient
        self.balanceAPIClient = balanceAPIClient
        self.balanceProgressStore = balanceProgressStore
        self.codexResetObservationStore = codexResetObservationStore
        self.codexResetCardCache = codexResetCardCache
        self.codexResetAIDeadlineStore = codexResetAIDeadlineStore
        self.queue = queue
        self.now = now
        self.refreshPreferences = refreshPreferences
        self.actions = actions
        queue.setSpecific(key: queueKey, value: ())
        claudeQuota?.onUpdate = { [weak self] state in
            self?.performOnQueue { self?.applyClaudeState(state) }
        }
        claudeQuota?.onNotification = { [weak self] snapshot in
            self?.performOnQueue { self?.forwardClaudeNotification(snapshot) }
        }
    }

    func quickSwitchSummariesSnapshot(
        preferredQuotaWindow: OfficialQuotaWindowPreference,
        client: AssistantClient = .codex
    ) -> [String: String] {
        quickSwitchSummaryLock.lock()
        let payloads = quickSwitchSummaryPayloads
        quickSwitchSummaryLock.unlock()

        var summaries: [String: String] = [:]
        for (identity, payload) in payloads where identity.client == client {
            let providerID = identity.providerID
            switch payload {
            case .formatted(let text):
                summaries[providerID] = text
            case .officialWindows(let windows):
                switch OfficialQuotaWindowResolver.resolve(
                    windows,
                    preference: preferredQuotaWindow
                ) {
                case .selected(let window), .legacy(let window?):
                    summaries[providerID] = Self.formatOfficialQuotaSummary(window)
                case .legacy(nil):
                    break
                }
            }
        }
        return summaries
    }

    /// Called on the refresh owner queue before the ordinary single-provider path.
    @discardableResult
    func refreshAggregation(reader: CCSwitchAggregationRepository, force: Bool, forceAPIBalance: Bool? = nil) -> Bool {
        guard lifetime.isCurrent() else { return false }
        SwitchLog.write("aggregation refresh triggered; force=\(force)", level: .debug,
            category: "refresh.aggregation", throttleKey: "aggregation-trigger-\(force)", minimumInterval: 1)
        aggregationReader = reader
        let state = reader.load()
        quickSwitchSafety = reader.quickSwitchSafety()
        aggregationBlocked = quickSwitchSafety.isBlocked
        let entries: [AggregatedProviderEntry]
        switch state {
        case .untrusted:
            aggregationBlocked = quickSwitchSafety.isBlocked
            if let code = reader.lastDatabaseFailureCode,
               let failure = Snapshot.ccSwitchUnavailable(
                for: aggregationReadFailures.recordFailure(sqliteCode: code)),
               !aggregationEntries.isEmpty {
                // The Provider database itself is unreadable: say why instead of
                // keeping the old balances "retrying" forever.
                for identity in aggregationDisplays.keys {
                    aggregationDisplays[identity]?.snapshot = failure
                    aggregationDisplays[identity]?.status = .error
                    aggregationDisplays[identity]?.reason = failure.message
                }
                aggregationShowsDatabaseFailure = true
                publishAggregation()
                scheduleAggregationRetry(reader)
                return true
            }
            // A never-observed missing state file remains compatible with
            // legacy direct mode; only known/indicated aggregation retries.
            guard aggregationBlocked || !aggregationEntries.isEmpty else {
                publishAggregation()
                return false
            }
            for identity in aggregationDisplays.keys {
                aggregationDisplays[identity]?.reason = tr(.keyAggregationStale)
                aggregationDisplays[identity]?.snapshot.officialRetryAt = nil
                if aggregationDisplays[identity]?.fetchedAt != nil { aggregationDisplays[identity]?.status = .stale }
            }
            publishAggregation()
            scheduleAggregationRetry(reader)
            return !aggregationEntries.isEmpty
        case .inactive: entries = []
        case .active(let active): entries = active
        }
        aggregationReadFailures.recordSuccess()
        if aggregationShowsDatabaseFailure {
            // Recovered: drop the failure cards so every Provider is fetched again.
            aggregationShowsDatabaseFailure = false
            for (identity, display) in aggregationDisplays {
                cancelAggregationTransport(display)
                aggregationRequests.removeValue(forKey: identity)
                aggregationAttempts.removeValue(forKey: identity)
            }
            aggregationDisplays.removeAll()
        }
        aggregationRetry?.cancel()
        aggregationRetry = nil
        aggregationBlocked = quickSwitchSafety.isBlocked
        let progressIdentities = entries.compactMap { entry in
            entry.source.query.map { ProviderBalanceProgressIdentity(client: .codex, providerID: entry.providerID,
                query: $0, providerName: entry.source.name) }
        }
        if progressIdentities.contains(where: balanceProgressStore.needsNameMigration),
           let sources = try? repository.loadSummarySourcesChecked(appType: "codex") {
            balanceProgressStore.prepareMigration(identities: sources.filter { !$0.isOfficial }.compactMap { source in
                source.query.map { ProviderBalanceProgressIdentity(client: .codex, providerID: source.id,
                    query: $0, providerName: source.name) }
            })
        }
        let identities = Set(entries.map(aggregationIdentity))
        if !entries.isEmpty {
            if let context = standardOfficialRequests.removeValue(forKey: .codex) { officialQuotaClient.cancelQuota(context: context) }
            standardPublicationEpoch.invalidate()
            standardPublicationEpoch = OfficialResponseGeneration()
        }
        let obsolete = aggregationDisplays.keys.filter { !identities.contains($0) }
        for identity in obsolete {
            aggregationRequests.removeValue(forKey: identity)
            if let display = aggregationDisplays.removeValue(forKey: identity) {
                cancelAggregationTransport(display)
            }
            aggregationAttempts.removeValue(forKey: identity)
        }
        aggregationPending.removeAll { !identities.contains($0) }
        aggregationEntries = entries
        for entry in entries {
            let identity = aggregationIdentity(entry)
            if var display = aggregationDisplays[identity] {
                display = AggregatedProviderDisplay(entry: entry, identity: identity, snapshot: display.snapshot,
                    account: display.account, status: display.status, reason: display.reason, fetchedAt: display.fetchedAt)
                aggregationDisplays[identity] = display
            } else {
                aggregationDisplays[identity] = AggregatedProviderDisplay(entry: entry, identity: identity,
                    snapshot: .loadingProvider(entry.source.name),
                    account: aggregationAccount(for: entry.source),
                    status: .loading, reason: nil, fetchedAt: nil)
            }
            let interval = entry.source.isOfficial ? officialInterval(for: .codex)
                : TimeInterval(max(60, (entry.source.query?.intervalMinutes ?? 1) * 60))
            let due = aggregationAttempts[identity].map { now().timeIntervalSince($0) >= interval } ?? true
            let forceEntry = entry.source.isOfficial
                ? (force && refreshPreferences == nil) : (forceAPIBalance ?? force)
            if (forceEntry || due), aggregationRequests[identity] == nil, !aggregationPending.contains(identity) {
                aggregationPending.append(identity)
            } else {
                SwitchLog.write("aggregation refresh skipped; ttl=\(!due && !force); coalesced=\(aggregationRequests[identity] != nil || aggregationPending.contains(identity))",
                    level: .debug, category: "refresh.aggregation", throttleKey: "aggregation-skip", minimumInterval: 1)
            }
        }
        publishAggregation()
        drainAggregationRequests()
        return !entries.isEmpty
    }

    /// Seeds the launch menu with the trusted aggregation membership before
    /// the first presentation. Network requests remain asynchronous; the
    /// returned displays intentionally carry their loading/stale state.
    func prepareAggregationForStartup(
        reader: CCSwitchAggregationRepository
    ) -> (displays: [AggregatedProviderDisplay], quickSwitchSafety: CCSwitchQuickSwitchSafety)? {
        let prepare: () -> (displays: [AggregatedProviderDisplay], quickSwitchSafety: CCSwitchQuickSwitchSafety)? = {
            guard self.lifetime.isCurrent() else { return nil }
            _ = self.refreshAggregation(reader: reader, force: true, forceAPIBalance: true)
            let displays = self.aggregationEntries.compactMap {
                self.aggregationDisplays[self.aggregationIdentity($0)]
            }
            guard !displays.isEmpty else { return nil }
            return (displays: displays, quickSwitchSafety: self.quickSwitchSafety)
        }
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            return prepare()
        }
        return queue.sync(execute: prepare)
    }

    func stopAggregation(publish: Bool = false) {
        performOnQueue { [weak self] in
            guard let self else { return }
            let displays = Array(self.aggregationDisplays.values)
            self.aggregationRequests.removeAll()
            self.aggregationPending.removeAll()
            self.aggregationEntries.removeAll()
            self.aggregationDisplays.removeAll()
            self.aggregationAttempts.removeAll()
            displays.forEach(self.cancelAggregationTransport)
            self.aggregationReader = nil
            self.aggregationRetry?.cancel()
            self.aggregationRetry = nil
            if publish {
                self.aggregationBlocked = false
                self.quickSwitchSafety = .blockedUntrusted
                self.aggregationReadFailures.recordSuccess()
                self.aggregationShowsDatabaseFailure = false
                self.publishAggregation()
            }
        }
    }

    private func aggregationIdentity(_ entry: AggregatedProviderEntry) -> AggregationDisplayIdentity {
        let scope: String
        if entry.source.isOfficial {
            scope = entry.source.officialAccessToken.map {
                CodexRequestCredentials(accessToken: $0, accountKey: entry.source.officialAccount?.email?.lowercased()).requestScope
            } ?? officialQuotaClient.codexRequestCredentials().requestScope
        } else { scope = entry.source.configurationRevision }
        return AggregationDisplayIdentity(providerID: entry.providerID, accountScope: scope,
            configurationRevision: entry.source.configurationRevision)
    }

    private func aggregationAccount(for source: ProviderSummarySource, quotaPlanType: String? = nil) -> OpenAIAccountPresentation? {
        guard source.isOfficial else { return nil }
        let profile = source.officialAccessToken != nil ? source.officialAccount : officialQuotaClient.codexAccountProfile()
        return OpenAIAccountPresentation(email: profile?.email,
            subscription: OpenAISubscriptionTier(planType: quotaPlanType ?? profile?.planType))
    }

    private func cancelAggregationTransport(_ display: AggregatedProviderDisplay) {
        if let query = display.entry.source.query {
            balanceAPIClient.cancelBalance(query: query, client: .codex, providerID: display.identity.providerID)
        }
        if let context = aggregationOfficialRequests.removeValue(forKey: display.identity) {
            officialQuotaClient.cancelQuota(context: context)
        }
    }

    private func publishAggregation() {
        if lastQuickSwitchSafety != quickSwitchSafety {
            lastQuickSwitchSafety = quickSwitchSafety
            actions.quickSwitchSafetyChanged?(quickSwitchSafety)
        }
        let displays = aggregationEntries.compactMap { aggregationDisplays[aggregationIdentity($0)] }
        guard lastAggregationPublication?.displays != displays
            || lastAggregationPublication?.blocked != aggregationBlocked else { return }
        lastAggregationPublication = (displays, aggregationBlocked)
        SwitchLog.write("aggregation presentation published; providers=\(displays.count)", level: .debug,
            category: "refresh.aggregation", throttleKey: "aggregation-publication", minimumInterval: 1)
        actions.aggregationChanged?(displays, aggregationBlocked)
    }

    private func scheduleAggregationRetry(_ reader: CCSwitchAggregationRepository) {
        guard aggregationRetry == nil else { return }
        let retry = DispatchWorkItem { [weak self, weak reader] in
            guard let self, self.lifetime.isCurrent(), let reader, self.aggregationReader === reader else { return }
            self.aggregationRetry = nil
            _ = self.refreshAggregation(reader: reader, force: true)
        }
        aggregationRetry = retry
        queue.asyncAfter(deadline: .now() + 1, execute: retry)
    }

    private func aggregationRequestIsCurrent(_ identity: AggregationDisplayIdentity, request: UUID) -> Bool {
        guard aggregationRequests[identity] == request, let reader = aggregationReader else { return false }
        switch reader.load() {
        case .active(let entries) where entries.contains(where: { aggregationIdentity($0) == identity }): return true
        case .untrusted:
            // Keep trusted membership; release this attempt and retry after a
            // consistent read instead of publishing an unverified response.
            aggregationRequests.removeValue(forKey: identity)
            aggregationAttempts.removeValue(forKey: identity)
            if let display = aggregationDisplays[identity] { cancelAggregationTransport(display) }
            _ = refreshAggregation(reader: reader, force: false)
            return false
        default:
            aggregationRequests.removeValue(forKey: identity)
            _ = refreshAggregation(reader: reader, force: false)
            return false
        }
    }

    private func drainAggregationRequests() {
        while aggregationRequests.count < 2, !aggregationPending.isEmpty {
            let identity = aggregationPending.removeFirst()
            guard var display = aggregationDisplays[identity] else { continue }
            let request = UUID()
            aggregationRequests[identity] = request
            aggregationAttempts[identity] = now()
            SwitchLog.write("aggregation request dispatched; in_flight=\(aggregationRequests.count); pending=\(aggregationPending.count)",
                level: .debug, category: "refresh.aggregation")
            display.status = .loading
            let source = display.entry.source
            if source.isOfficial {
                let credentials = source.officialAccessToken.map {
                    CodexRequestCredentials(accessToken: $0, accountKey: source.officialAccount?.email?.lowercased())
                } ?? officialQuotaClient.codexRequestCredentials()
                aggregationOfficialRequests[identity] = OfficialQuotaRequestContext(client: .codex,
                    providerID: source.id, storedAccessToken: source.officialAccessToken, credentials: credentials)
            }
            aggregationDisplays[identity] = display
            publishAggregation()
            let isValid = { [weak self] in self?.aggregationRequestIsCurrent(identity, request: request) == true }
            let finish: (Snapshot) -> Void = { [weak self] snapshot in
                guard let self else { return }
                self.performOnQueue {
                    guard isValid(), var current = self.aggregationDisplays[identity] else { return }
                    self.aggregationRequests.removeValue(forKey: identity)
                    self.aggregationOfficialRequests.removeValue(forKey: identity)
                    if snapshot.kind == .error {
                        current.reason = snapshot.message
                        current.status = current.fetchedAt == nil ? .error : .stale
                        if current.fetchedAt == nil { current.snapshot = snapshot }
                        else { current.snapshot.officialRetryAt = snapshot.officialRetryAt }
                    } else {
                        current.snapshot = snapshot
                        current.account = self.aggregationAccount(for: current.entry.source, quotaPlanType: snapshot.codexPlanType)
                        current.status = .fresh
                        current.reason = nil
                        current.fetchedAt = snapshot.date ?? self.now()
                        self.actions.notificationSnapshot?(.codex, identity.providerID, snapshot)
                    }
                    self.aggregationDisplays[identity] = current
                    self.publishAggregation()
                    self.drainAggregationRequests()
                }
            }
            if source.isOfficial {
                fetchOfficialQuota(providerID: source.id, providerName: source.name, client: .codex,
                    source: source, requestContext: aggregationOfficialRequests[identity],
                    configurationRevision: source.configurationRevision, isValid: isValid, completion: finish)
            } else if let query = source.query {
                fetchBalance(providerID: source.id, providerName: source.name, query: query, client: .codex,
                    isValid: isValid, onDiscard: { [weak self] in
                        guard let self, self.aggregationRequests[identity] == request else { return }
                        self.aggregationRequests.removeValue(forKey: identity)
                        self.drainAggregationRequests()
                    }, completion: finish)
            } else {
                aggregationRequests.removeValue(forKey: identity)
                display.snapshot = .providerError(source.name, reason: tr(.keyAggregationNotConfigured), cachedBalance: nil)
                display.snapshot.isBalanceConfigurationError = true
                display.status = .unavailable
                display.reason = tr(.keyAggregationNotConfigured)
                aggregationDisplays[identity] = display
                publishAggregation()
            }
        }
    }

    func resetCadence() {
        performOnQueue { [weak self] in
            guard let self else { return }
            self.lastStandardSourceKey = nil
            self.lastBalanceFetch = nil
            self.lastOfficialFetch = nil
            self.lastAPISummaryFetch = [:]
            self.lastClaudePublication = nil
            self.knownOfficialSummaryIDs.removeAll()
            self.claudeOfficialSummaryNames.removeAll()
            self.knownAPISummaryIDs.removeAll()
            self.loadedSummaryClients.removeAll()
            self.lastOfficialSummaryFetch = [:]
            self.quickSwitchSourceRevisions = [:]
        }
    }

    /// Re-evaluates the optional reset-card requests after their display settings change.
    func resetCardsPreferenceChanged() {
        performOnQueue { [weak self] in
            guard let self, self.lifetime.isCurrent() else { return }
            let claudeProvider = self.resolver.currentProvider(.claude)
            if let claudeProvider, !claudeProvider.isOfficial {
                self.claudeQuota?.setDemand(false)
                self.claudeQuota?.setResetCardDemand(self.refreshPreferences?.showBankedReset == true)
                self.claudeQuota?.start()
                if let state = self.claudeQuota?.latestState { self.applyClaudeState(state) }
            } else {
                self.claudeQuota?.setResetCardDemand(
                    claudeProvider?.isOfficial == true && self.refreshPreferences?.showBankedReset == true)
            }
            let showCards = self.refreshPreferences?.showBankedReset == true
                && self.refreshPreferences?.showNonOfficialBankedReset == true
            if !showCards {
                let inFlightContexts = Array(self.nonOfficialResetRequestContexts.values)
                self.nonOfficialResetRequests.removeAll()
                self.nonOfficialResetRequestContexts.removeAll()
                inFlightContexts.forEach(self.officialQuotaClient.cancelQuota(context:))
            }
            let current: CCSwitchProvider?
            do {
                current = try self.resolver.resolveChecked(.codex).provider
            } catch {
                return
            }
            guard let current, !current.isOfficial else { return }
            let revision = current.configurationRevision
            self.refreshNonOfficialResetCardsIfNeeded(
                providerID: current.id,
                providerName: current.name,
                configurationRevision: revision,
                isValid: { [weak self] in
                    self?.standardRequestIsCurrent(client: .codex, providerID: current.id, revision: revision) == true
                })
        }
    }

    /// Ends this owner's lifetime before an injected transport or repository is
    /// destroyed. Work already running finishes; queued/late work cannot launch
    /// requests or publish after this synchronous serial boundary returns.
    /// The transport owner remains responsible for cancelling/invalidation.
    func stop() {
        let finish = {
            self.lifetime.invalidate()
            self.aggregationRetry?.cancel()
            self.aggregationRetry = nil
            self.aggregationPending = []
            self.standardPublicationEpoch.invalidate()
            self.officialResponseGenerations.values.forEach { $0.invalidate() }
            self.claudeQuota?.onUpdate = nil
            self.claudeQuota?.onNotification = nil
        }
        if DispatchQueue.getSpecific(key: queueKey) != nil { finish() }
        else { queue.sync(execute: finish) }
    }

    func performAsync(_ work: @escaping () -> Void) {
        queue.async { [weak self] in
            guard let self, self.lifetime.isCurrent() else { return }
            work()
        }
    }

    func refreshStandardProvider(
        current: CCSwitchProvider,
        client: AssistantClient,
        forceBalance: Bool,
        switched: Bool,
        userInitiated: Bool = false
    ) {
        performOnQueue { [weak self] in
            self?.refreshStandardProviderOnQueue(
                current: current,
                client: client,
                forceBalance: forceBalance,
                switched: switched,
                userInitiated: userInitiated
            )
        }
    }

    private func refreshStandardProviderOnQueue(
        current: CCSwitchProvider,
        client: AssistantClient,
        forceBalance: Bool,
        switched: Bool,
        userInitiated: Bool = false
    ) {
        let sourceKey = "\(client.appType)|\(current.id)|\(current.configurationRevision)"
        let sourceChanged = lastStandardSourceKey != sourceKey
        if client == .claude, !current.isOfficial {
            claudeStandardTarget = nil
            lastClaudePublication = nil
            claudeQuota?.setDemand(false)
            claudeQuota?.setResetCardDemand(refreshPreferences?.showBankedReset == true)
            claudeQuota?.start()
        }
        if client == .codex, !current.isOfficial {
            let revision = current.configurationRevision
            refreshNonOfficialResetCardsIfNeeded(
                providerID: current.id,
                providerName: current.name,
                configurationRevision: revision,
                isValid: { [weak self] in
                    self?.standardRequestIsCurrent(client: .codex, providerID: current.id, revision: revision) == true
                })
        }
        guard let query = current.query else {
            guard current.isOfficial, client == .codex || client == .claude else {
                if current.isOfficial {
                    return
                }
                let failure = current.queryFailure ?? .unknown
                let reason = failure.userVisibleReason(
                    language: AppLanguage.resolved
                )
                renderBalanceError(
                    providerID: current.id,
                    providerName: current.name,
                    reason: reason,
                    client: client,
                    configurationRevision: current.configurationRevision
                )
                return
            }
            if client == .claude {
                refreshClaudeStandard(current: current, sourceKey: sourceKey, sourceChanged: sourceChanged,
                    userInitiated: userInitiated)
                return
            }
            if current.id == LocalOfficialProvider.id(for: .codex) {
                lastStandardSourceKey = sourceKey
                refreshLocalCodexQuota(current)
                return
            }
            let currentDate = now()
            let due = lastOfficialFetch.map { currentDate.timeIntervalSince($0) >= officialInterval(for: client) } ?? true
            let shouldRefresh = refreshPreferences != nil ? (sourceChanged || due)
                : (forceBalance || switched || sourceChanged || due)
            guard shouldRefresh else { return }
            if standardIdentityChanged(from: lastStandardSourceKey, client: client, provider: current) != nil,
               let previous = standardOfficialRequests[client] {
                officialQuotaClient.cancelQuota(context: previous)
            }
            lastStandardSourceKey = sourceKey
            let revision = current.configurationRevision
            fetchOfficialQuota(
                providerID: current.id,
                providerName: current.name,
                client: client,
                configurationRevision: revision,
                isValid: { [weak self] in self?.standardRequestIsCurrent(client: client, providerID: current.id, revision: revision) == true }
            )
            lastOfficialFetch = currentDate
            return
        }

        let interval = TimeInterval(max(query.intervalMinutes, 1) * 60)
        let currentDate = now()
        let due = lastBalanceFetch.map { currentDate.timeIntervalSince($0) >= interval } ?? true
        guard forceBalance || switched || sourceChanged || due else { return }
        if let previousID = standardIdentityChanged(from: lastStandardSourceKey, client: client, provider: current) {
            balanceAPIClient.cancelBalance(client: client, providerID: previousID)
        }
        lastStandardSourceKey = sourceKey
        lastBalanceFetch = currentDate
        let revision = current.configurationRevision
        let includeCachedResetState = client == .claude
            || (client == .codex && nonOfficialResetCards[current.id] != nil)
        fetchBalance(
            providerID: current.id,
            providerName: current.name,
            query: query,
            client: client,
            configurationRevision: revision,
            includeNonOfficialResetState: includeCachedResetState,
            isValid: { [weak self] in self?.standardRequestIsCurrent(client: client, providerID: current.id, revision: revision) == true }
        )
    }

    func prefetchCurrentBalance(for client: AssistantClient) {
        queue.async { [weak self] in
            guard let self, self.lifetime.isCurrent(), let current = self.resolver.currentProvider(client) else { return }
            if client == .claude, !current.isOfficial {
                self.claudeStandardTarget = nil
                self.lastClaudePublication = nil
                self.claudeQuota?.setDemand(false)
                self.claudeQuota?.setResetCardDemand(self.refreshPreferences?.showBankedReset == true)
                self.claudeQuota?.start()
            }
            let revision = current.configurationRevision
            let isValid = { [weak self] in self?.standardRequestIsCurrent(client: client, providerID: current.id, revision: revision) == true }
            if let query = current.query {
                self.fetchBalance(providerID: current.id, providerName: current.name, query: query, client: client,
                    configurationRevision: revision,
                    includeNonOfficialResetState: client == .claude
                        || (client == .codex && self.nonOfficialResetCards[current.id] != nil),
                    isValid: isValid)
            } else if current.isOfficial, client == .claude {
                self.claudeStandardTarget = (current.id, current.name, revision)
                self.claudeQuota?.start()
                self.claudeQuota?.setResetCardDemand(self.refreshPreferences?.showBankedReset == true)
                self.claudeQuota?.setDemand(true)
                self.claudeQuota?.requestFetch(reason: .initial)
                if let state = self.claudeQuota?.latestState { self.applyClaudeState(state) }
            } else if current.isOfficial, client == .codex {
                self.fetchOfficialQuota(providerID: current.id, providerName: current.name, client: client,
                    configurationRevision: revision, isValid: isValid)
            }
        }
    }

    /// A nil provider filter covers all sources for the client, including the
    /// local official Codex source when it is the resolved provider.
    func refreshQuickSwitchSummaries(
        force: Bool,
        for requestedClient: AssistantClient? = nil,
        providerIDs: Set<String>? = nil,
        configurationChanged: Bool = false
    ) {
        let client = requestedClient ?? .codex
        queue.async { [weak self] in
            guard let self, self.lifetime.isCurrent() else { return }
            let localCodexID = LocalOfficialProvider.id(for: .codex)
            if client == .codex, (providerIDs == nil || providerIDs?.contains(localCodexID) == true),
               case .localOfficial(let provider) = self.resolver.resolve(.codex) {
                if !self.resolver.isDatabasePresent { self.stopAggregation(publish: true) }
                self.refreshLocalCodexQuota(provider)
                if providerIDs == [localCodexID] { return }
            }
            guard self.resolver.isDatabasePresent else { return }
            let currentDate = self.now()
            let initialLoad = !self.loadedSummaryClients.contains(client)
            // Aggregation members follow refreshAggregation's own cadence, so
            // they must not make every timer poll reload provider configurations.
            let aggregatedIDs: Set<String> = client == .codex ? Set(self.aggregationEntries.map(\.providerID)) : []
            let apiDue = initialLoad || self.knownAPISummaryIDs.contains { identity in
                guard identity.client == client else { return false }
                if let providerIDs, !providerIDs.contains(identity.providerID) { return false }
                guard !aggregatedIDs.contains(identity.providerID) else { return false }
                return self.lastAPISummaryFetch[identity].map { currentDate.timeIntervalSince($0) >= 60 } ?? true
            }
            SwitchLog.write("quick-switch refresh triggered; force=\(force); api_ttl_due=\(apiDue); configuration_event=\(configurationChanged)", level: .debug,
                category: "refresh.summary", throttleKey: "summary-trigger-\(force)", minimumInterval: 1)
            let knownOfficialDue = client == .claude ? false : self.knownOfficialSummaryIDs.contains { identity in
                guard identity.client == client else { return false }
                if let providerIDs, !providerIDs.contains(identity.providerID) { return false }
                guard !aggregatedIDs.contains(identity.providerID) else { return false }
                return self.lastOfficialSummaryFetch[identity].map {
                    currentDate.timeIntervalSince($0) >= self.officialInterval(for: client)
                } ?? true
            }
            guard force || configurationChanged || initialLoad || apiDue || knownOfficialDue else { return }
            guard let sources = try? self.repository.loadSummarySourcesChecked(appType: client.appType) else { return }
            self.loadedSummaryClients.insert(client)
            if client == .claude {
                self.claudeOfficialSummaryNames = Dictionary(
                    uniqueKeysWithValues: sources.filter(\.isOfficial).map { ($0.id, $0.name) }
                )
            }
            let currentOfficialIDs = Set(sources.filter(\.isOfficial).map { SummaryIdentity(client: client, providerID: $0.id) })
            let currentAPIIDs = Set(sources.filter { !$0.isOfficial }.map { SummaryIdentity(client: client, providerID: $0.id) })
            self.knownOfficialSummaryIDs = self.knownOfficialSummaryIDs.filter { $0.client != client }
                .union(currentOfficialIDs)
            self.knownAPISummaryIDs = self.knownAPISummaryIDs.filter { $0.client != client }
                .union(currentAPIIDs)
            self.lastOfficialSummaryFetch = self.lastOfficialSummaryFetch.filter { $0.key.client != client || currentOfficialIDs.contains($0.key) }
            self.lastAPISummaryFetch = self.lastAPISummaryFetch.filter { $0.key.client != client || currentAPIIDs.contains($0.key) }
            let previousRevisions = self.quickSwitchSourceRevisions[client] ?? [:]
            self.quickSwitchSourceRevisions[client] = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.configurationRevision) })
            self.invalidateStaleQuickSwitchSummaries(client: client, sources: sources, previousRevisions: previousRevisions)
            var claudeFetchReason: FetchRequestReason?
            let aggregationIDs: Set<String>
            if client == .codex, let reader = self.aggregationReader, case .active(let entries) = reader.load() {
                _ = self.refreshAggregation(reader: reader, force: force && self.refreshPreferences == nil)
                aggregationIDs = Set(entries.map(\.providerID))
            } else { aggregationIDs = [] }
            self.balanceProgressStore.prepareMigration(identities: sources.compactMap { source in
                source.query.map { ProviderBalanceProgressIdentity(client: client, providerID: source.id, query: $0, providerName: source.name) }
            })
            for source in sources {
                if aggregationIDs.contains(source.id) { continue }
                if let providerIDs, !providerIDs.contains(source.id) { continue }
                if source.isOfficial, client == .claude {
                    // One account-wide read serves every Claude official Provider; the
                    // scheduler decides whether it is sent. Results fan out in applyClaudeState.
                    guard force || initialLoad || configurationChanged || previousRevisions[source.id] != source.configurationRevision else { continue }
                    claudeFetchReason = force ? .manual : .initial
                    continue
                }
                if source.isOfficial {
                    guard client == .codex else { continue }
                    let identity = SummaryIdentity(client: client, providerID: source.id)
                    let officialDue = self.lastOfficialSummaryFetch[identity].map {
                        currentDate.timeIntervalSince($0) >= self.officialInterval(for: client)
                    } ?? true
                    guard force || officialDue || configurationChanged || previousRevisions[source.id] != source.configurationRevision else { continue }
                    // Manual refresh rereads configuration and API balances, but
                    // official quota requests always honor the selected interval.
                    if self.refreshPreferences != nil,
                       previousRevisions[source.id] == source.configurationRevision,
                       let previous = self.lastOfficialSummaryFetch[identity],
                       currentDate.timeIntervalSince(previous) < self.officialInterval(for: client) { continue }
                    let credentials: CodexRequestCredentials? = source.officialAccessToken.map {
                        CodexRequestCredentials(accessToken: $0, accountKey: nil)
                    } ?? self.officialQuotaClient.codexRequestCredentials()
                    let context = OfficialQuotaRequestContext(client: client, providerID: source.id,
                        storedAccessToken: source.officialAccessToken, credentials: credentials)
                    self.officialQuotaClient.fetchQuota(context: context) { [weak self] result in
                        guard let self else { return }
                        self.performOnQueue {
                            // Each provider's configuration revision is checked and the
                            // account is verified against the credential store.
                            guard let currentSource = self.currentQuickSwitchSource(
                                client: client, providerID: source.id, revision: source.configurationRevision
                            ), currentSource.isOfficial,
                                  currentSource.officialAccessToken == source.officialAccessToken,
                                  self.officialCredentialsAreCurrent(client: client, storedAccessToken: context.storedAccessToken,
                                      credentials: credentials) else { return }
                            guard case .success(let response) = result else {
                                if case .failure(let error) = result {
                                    self.officialSampleUnavailable(client: client, providerID: source.id,
                                                                   reason: Self.officialFailureReason(error, client: client))
                                }
                                if previousRevisions[source.id] != source.configurationRevision {
                                    self.removeQuickSwitchSummary(providerID: source.id, client: client)
                                }
                                return
                            }
                            let predictionAccountKey = credentials?.accountKey
                            let predictionContexts = predictionAccountKey.map {
                                self.recordCodexQuotaEvidence(providerID: source.id, accountKey: $0,
                                    windows: response.output.windows, timestamp: self.now())
                            } ?? []
                            self.updateQuickSwitchSummary(
                                providerID: source.id,
                                client: client,
                                payload: .officialWindows(response.output.windows)
                            )
                            var sample = Snapshot.official(
                                source.name,
                                response.output.remaining,
                                response.output.label,
                                response.output.reset,
                                response.fetchedAt,
                                windows: response.output.windows,
                                lunaReserve: response.output.lunaReserve,
                                quotaPredictionContexts: predictionContexts,
                                quotaPredictionAccountKey: predictionAccountKey
                            )
                            self.actions.notificationSnapshot?(client, source.id, sample)
                        }
                    }
                    self.lastOfficialSummaryFetch[identity] = currentDate
                    continue
                }
                let apiIdentity = SummaryIdentity(client: client, providerID: source.id)
                let apiProviderDue = self.lastAPISummaryFetch[apiIdentity].map {
                    currentDate.timeIntervalSince($0) >= 60
                } ?? true
                guard force || apiProviderDue || previousRevisions[source.id] != source.configurationRevision else { continue }
                guard let query = source.query else {
                    self.lastAPISummaryFetch[apiIdentity] = currentDate
                    continue
                }
                let sampleSequence = self.balanceProgressStore.beginSample()
                self.balanceAPIClient.fetchBalance(
                    query: query,
                    client: client,
                    providerID: source.id
                ) { [weak self] result in
                    guard let self else { return }
                    self.performOnQueue {
                        guard self.currentQuickSwitchSource(
                            client: client, providerID: source.id, revision: source.configurationRevision
                        ) != nil else { return }
                        guard case .success(let response) = result else {
                            if case .failure(let error) = result {
                                self.officialSampleUnavailable(client: client, providerID: source.id,
                                                               reason: Self.balanceFailurePresentation(error).reason)
                            }
                            if previousRevisions[source.id] != source.configurationRevision {
                                self.removeQuickSwitchSummary(providerID: source.id, client: client)
                            }
                            return
                        }
                        let identity = ProviderBalanceProgressIdentity(
                            client: client,
                            providerID: source.id,
                            query: query, providerName: source.name
                        )
                        guard case .success(let observation) = self.balanceProgressStore.observe(
                            amount: response.output.amount, unit: response.output.unit,
                            identity: identity, sampleSequence: sampleSequence, observedAt: self.now()
                        ), observation.accepted else { return }
                        var sample = Snapshot.balance(
                            source.name,
                            observation.amount,
                            observation.unit,
                            query.websiteURL,
                            observation.observedAt,
                            progressPercentage: observation.displayProgress, recharge: observation.recharge,
                            progressContext: observation.progressContext
                        )
                        sample.notificationContext = query.notificationContext
                        self.actions.notificationSnapshot?(client, source.id, sample)
                        self.updateQuickSwitchSummary(
                            providerID: source.id,
                            client: client,
                            payload: .formatted(Self.formatBalanceSummary(observation.amount, unit: observation.unit))
                        )
                    }
                }
                self.lastAPISummaryFetch[apiIdentity] = currentDate
            }
            if client == .claude, let claudeQuota = self.claudeQuota {
                claudeQuota.start()
                claudeQuota.setDemand(true)
                if let reason = claudeFetchReason { claudeQuota.requestFetch(reason: reason) }
                // A Provider added or edited since the last read shows the account's
                // current data at once instead of waiting for the next request.
                if let state = claudeQuota.latestState { self.applyClaudeSummaries(state) }
            }
        }
    }

    /// Shares the direct Codex request and its cadence with notification-only
    /// polls, without depending on whichever agent owns the menu bar.
    private func refreshLocalCodexQuota(_ provider: CCSwitchProvider) {
        guard aggregationEntries.isEmpty else { return }
        let date = now()
        if let lastLocalCodexFetch, date.timeIntervalSince(lastLocalCodexFetch) < officialInterval(for: .codex) { return }
        lastLocalCodexFetch = date
        let revision = provider.configurationRevision
        fetchOfficialQuota(providerID: provider.id, providerName: provider.name, client: .codex,
            configurationRevision: revision,
            isValid: { [weak self] in
                self?.standardRequestIsCurrent(client: .codex, providerID: provider.id, revision: revision) == true
            })
    }

    private func performOnQueue(_ work: @escaping () -> Void) {
        // Refresh can be requested from another coordinator's queue. Avoid a
        // second hop when already on the owner queue so FIFO behavior stays
        // identical for the existing composition-root refresh path.
        if DispatchQueue.getSpecific(key: queueKey) != nil {
            if lifetime.isCurrent() { work() }
        } else {
            queue.async { [weak self] in
                guard let self, self.lifetime.isCurrent() else { return }
                work()
            }
        }
    }

    private func invalidateStaleQuickSwitchSummaries(
        client: AssistantClient,
        sources: [ProviderSummarySource],
        previousRevisions: [String: String]
    ) {
        let current = Dictionary(uniqueKeysWithValues: sources.map { ($0.id, $0.configurationRevision) })
        let deleted = Set(previousRevisions.keys.filter { current[$0] == nil })
        quickSwitchSummaryLock.lock()
        let missing = quickSwitchSummaryPayloads.keys.compactMap {
            $0.client == client && current[$0.providerID] == nil ? $0.providerID : nil
        }
        quickSwitchSummaryLock.unlock()
        deleted.union(missing).forEach { removeQuickSwitchSummary(providerID: $0, client: client) }
        for source in sources where previousRevisions[source.id].map({ $0 != source.configurationRevision }) == true {
            removeQuickSwitchSummary(providerID: source.id, client: client)
        }
    }

    private func removeQuickSwitchSummary(providerID: String, client: AssistantClient, notify: Bool = true) {
        let identity = SummaryIdentity(client: client, providerID: providerID)
        quickSwitchSummaryLock.lock()
        let existed = quickSwitchSummaryPayloads.removeValue(forKey: identity) != nil
        quickSwitchSummaryLock.unlock()
        if existed, notify { actions.quickSwitchSummaryChanged(providerID) }
    }

    private func standardRequestIsCurrent(client: AssistantClient, providerID: String, revision: String) -> Bool {
        guard let current = resolver.currentProvider(client) else { return false }
        return current.id == providerID && current.configurationRevision == revision
    }

    private func configurationIsCurrent(client: AssistantClient, providerID: String, revision: String) -> Bool {
        resolver.configurationRevision(client, providerID: providerID) == revision
    }

    /// Re-reads only this provider's row: many summary responses can complete
    /// together, and each must not reparse the whole provider list.
    private func currentQuickSwitchSource(client: AssistantClient, providerID: String, revision: String) -> ProviderSummarySource? {
        guard quickSwitchSourceRevisions[client]?[providerID] == revision,
              let source = try? repository.loadSummarySourcesChecked(appType: client.appType, providerIDs: [providerID])
                .first(where: { $0.id == providerID }),
              source.configurationRevision == revision else { return nil }
        return source
    }

    /// Returns the previous Provider ID when client/id/revision actually changed.
    /// `resetCadence()` clears the last source key; that is not an identity change.
    @discardableResult
    private func standardIdentityChanged(
        from previousKey: String?,
        client: AssistantClient,
        provider: CCSwitchProvider
    ) -> String? {
        guard let previousKey else { return nil }
        let parts = previousKey.split(separator: "|", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let previousID = String(parts[1])
        let previousRevision = String(parts[2])
        guard parts[0] != client.appType
                || previousID != provider.id
                || previousRevision != provider.configurationRevision else {
            return nil
        }
        return previousID
    }

    private func updateQuickSwitchSummary(
        providerID: String,
        client: AssistantClient,
        payload: QuickSwitchSummaryPayload
    ) {
        let identity = SummaryIdentity(client: client, providerID: providerID)
        quickSwitchSummaryLock.lock()
        let previous = quickSwitchSummaryPayloads[identity]
        guard previous != payload else {
            quickSwitchSummaryLock.unlock()
            return
        }
        quickSwitchSummaryPayloads[identity] = payload
        quickSwitchSummaryLock.unlock()
        actions.quickSwitchSummaryChanged(providerID)
    }

    private func fetchBalance(
        providerID: String,
        providerName: String,
        query: BalanceQuery,
        client: AssistantClient,
        configurationRevision: String = "",
        includeNonOfficialResetState: Bool = false,
        isValid: @escaping () -> Bool = { true },
        onDiscard: (() -> Void)? = nil,
        completion: ((Snapshot) -> Void)? = nil
    ) {
        func fail(_ reason: String, configurationError: Bool = false) {
            officialSampleUnavailable(client: client, providerID: providerID, reason: reason)
            if let completion {
                var snapshot = Snapshot.providerError(providerName, reason: reason, cachedBalance: nil)
                snapshot.isBalanceConfigurationError = configurationError
                completion(snapshot)
            } else {
                renderBalanceError(
                    providerID: providerID,
                    providerName: providerName,
                    reason: reason,
                    client: client,
                    configurationRevision: configurationRevision
                )
            }
        }
        let identity = ProviderBalanceProgressIdentity(client: client, providerID: providerID, query: query, providerName: providerName)
        if balanceProgressStore.needsNameMigration(identity) {
            // Include every same-name peer before deciding whether old query
            // records agree. A partial list could adopt a conflicting baseline.
            if let sources = try? repository.loadSummarySourcesChecked(appType: client.appType) {
                balanceProgressStore.prepareMigration(identities: sources.filter { !$0.isOfficial }.compactMap { source in
                    source.query.map { ProviderBalanceProgressIdentity(client: client, providerID: source.id,
                        query: $0, providerName: source.name) }
                })
            }
        } else if client != .codex { balanceProgressStore.prepareMigration(identities: [identity]) }
        let sampleSequence = balanceProgressStore.beginSample()
        guard balanceAPIClient.fetchBalance(
            query: query,
            client: client,
            providerID: providerID,
            completion: { [weak self] result in
            guard let self else { return }
            self.performOnQueue {
                let requestIsCurrent = isValid()
                let configurationIsCurrent = requestIsCurrent || self.configurationIsCurrent(
                    client: client, providerID: providerID, revision: configurationRevision
                )
                let selectedMovedAway: Bool
                if !configurationRevision.isEmpty,
                   configurationIsCurrent,
                   let selected = self.resolver.currentProvider(client) {
                    selectedMovedAway = selected.id != providerID
                } else {
                    selectedMovedAway = false
                }
                guard requestIsCurrent || selectedMovedAway else { return }
                switch result {
                case .success(let response):
                    let progressResult = self.balanceProgressStore.observe(
                        amount: response.output.amount, unit: response.output.unit,
                        identity: identity, sampleSequence: sampleSequence, observedAt: self.now())
                    guard case .success(let observation) = progressResult else {
                        if requestIsCurrent, case .failure(let error) = progressResult {
                            fail(error.userVisibleReason(language: AppLanguage.resolved))
                        }
                        return
                    }
                    guard observation.accepted else { onDiscard?(); return }
                    guard configurationIsCurrent else { return }
                    self.updateQuickSwitchSummary(
                        providerID: providerID,
                        client: client,
                        payload: .formatted(Self.formatBalanceSummary(observation.amount, unit: observation.unit))
                    )
                    var balanceSnapshot = Snapshot.balance(
                        providerName,
                        observation.amount,
                        observation.unit,
                        query.websiteURL,
                        observation.observedAt,
                        progressPercentage: observation.displayProgress,
                        recharge: observation.recharge,
                        progressContext: observation.progressContext
                    )
                    balanceSnapshot.notificationContext = query.notificationContext
                    if client == .codex, includeNonOfficialResetState {
                        balanceSnapshot = self.snapshotWithNonOfficialResetState(balanceSnapshot,
                            providerID: providerID, configurationRevision: configurationRevision)
                    } else if client == .claude, includeNonOfficialResetState {
                        balanceSnapshot = self.snapshotWithClaudeResetState(balanceSnapshot)
                    }
                    guard requestIsCurrent else { return }
                    if let completion { completion(balanceSnapshot) }
                    else {
                        self.renderForCurrentProvider(
                            balanceSnapshot,
                            providerID: providerID,
                            client: client,
                            configurationRevision: configurationRevision
                        )
                        if client == .codex {
                            self.refreshNonOfficialResetCardsIfNeeded(
                                providerID: providerID,
                                providerName: providerName,
                                configurationRevision: configurationRevision,
                                base: balanceSnapshot,
                                isValid: isValid
                            )
                        }
                    }
                case .failure(let error):
                    if requestIsCurrent {
                        let presentation = Self.balanceFailurePresentation(error)
                        fail(presentation.reason, configurationError: presentation.configurationError)
                    }
                }
            }
            }
        ) else {
            return
        }
    }

    private static func balanceFailurePresentation(_ error: BalanceAPIClientError) -> (reason: String, configurationError: Bool) {
        switch error {
        case .nonHTTPS:
            return (tr(.keyProviderRefreshCoordinatorTheBalanceEndpointIsNotHttps), true)
        case .transport(let error):
            return (localizedBalanceNetworkErrorReason(error, language: AppLanguage.resolved), false)
        case .httpStatus(let code):
            return (balanceHTTPErrorReason(code, language: AppLanguage.resolved), code == 401 || code == 403)
        case .unsupportedFormat:
            return (tr(.keyProviderRefreshCoordinatorUnrecognizedBalanceFormat), true)
        case .invalidJSON:
            return (tr(.keyProviderRefreshCoordinatorTheBalanceResponseCouldNotBeParsed), false)
        }
    }

    private func refreshNonOfficialResetCardsIfNeeded(
        providerID: String,
        providerName: String,
        configurationRevision: String,
        base: Snapshot? = nil,
        isValid: @escaping () -> Bool
    ) {
        guard aggregationEntries.isEmpty else { return }
        let showCards = refreshPreferences?.showBankedReset == true
            && refreshPreferences?.showNonOfficialBankedReset == true
        let fetchCards = showCards
        let fetchForecast = refreshPreferences?.showResetProbability == true
            && refreshPreferences?.showNonOfficialResetProbability == true
        guard showCards || fetchForecast || nonOfficialResetCards[providerID] != nil else { return }
        let credentials = officialQuotaClient.codexRequestCredentials()
        let token = credentials.accessToken.flatMap { $0.isEmpty ? nil : $0 }
        let accountScope = token == nil ? nil : credentials.requestScope
        let cached = nonOfficialResetCards[providerID].flatMap { state in
            state.revision == configurationRevision && state.accountScope == accountScope ? state : nil
        }
        let now = now()
        let cardFetchDue = fetchCards && token != nil && (cached?.cardsFetchedAt.map {
            now.timeIntervalSince($0) >= Self.nonOfficialResetCardRefreshInterval
        } ?? true)
        let isCurrent: () -> Bool = { [weak self] in
            guard let self, isValid() else { return false }
            guard fetchCards else { return true }
            return self.officialQuotaClient.codexRequestCredentials().requestScope == credentials.requestScope
        }

        let publish: (CodexBankedReset?, Date?, CodexResetForecast) -> Void = { [weak self] cards, fetchedAt, forecast in
            guard let self else { return }
            self.performOnQueue {
                guard isCurrent() else { return }
                self.nonOfficialResetCards[providerID] = ResetCardFetchState(
                    revision: configurationRevision,
                    accountScope: fetchCards ? accountScope : (cached?.accountScope ?? accountScope),
                    cardsFetchedAt: fetchCards ? fetchedAt : cached?.cardsFetchedAt,
                    cards: fetchCards ? cards : cached?.cards,
                    forecast: fetchForecast ? forecast : (cached?.forecast ?? .unavailable)
                )
                self.enqueueStandardPublication(
                    providerID: providerID, client: .codex, configurationRevision: configurationRevision,
                    notifies: false, isCurrentRequest: isCurrent
                ) {
                    // Resolve the base at publication time, after any already queued balance
                    // success or failure. Reset metadata must not restore an older amount/date.
                    let key = ProviderSnapshotKey(clientID: AssistantClient.codex.rawValue,
                        providerID: providerID, revision: configurationRevision)
                    var next: Snapshot
                    if let latest = self.latestProviderSnapshots[key]
                        ?? self.providerBalanceSnapshots.snapshot(clientID: AssistantClient.codex.rawValue,
                            providerID: providerID, configurationRevision: configurationRevision) ?? base {
                        next = latest
                    } else {
                        guard let current = self.actions.currentProvider(.codex), current.id == providerID,
                              current.configurationRevision == configurationRevision, current.query == nil,
                              let message = current.queryFailure?.userVisibleReason(language: AppLanguage.resolved) else { return nil }
                        next = Snapshot.providerError(providerName, reason: message, cachedBalance: nil)
                    }
                    next.bankedReset = showCards ? (fetchCards ? cards : cached?.cards) : nil
                    next.resetForecast = fetchForecast ? forecast : .unavailable
                    return next
                }
            }
        }

        let finish: (CodexBankedReset?, Date?) -> Void = { cards, fetchedAt in
            guard isCurrent() else { return }
            if fetchForecast {
                self.provideCodexResetForecast(includingCached: false) { forecast in
                    publish(cards, fetchedAt, forecast)
                }
            } else {
                publish(cards, fetchedAt, .unavailable)
            }
        }

        if fetchCards && token == nil {
            let stored = codexResetCardCache.load(now: now)
            finish(stored?.reset, stored?.fetchedAt)
            return
        }
        guard cardFetchDue else {
            finish(cached?.cards, cached?.cardsFetchedAt)
            return
        }
        guard nonOfficialResetRequests[providerID] == nil, let token else { return }
        let requestID = UUID()
        let requestContext = OfficialQuotaRequestContext(
            client: .codex,
            providerID: providerID,
            storedAccessToken: token,
            credentials: credentials
        )
        nonOfficialResetRequests[providerID] = requestID
        nonOfficialResetRequestContexts[providerID] = requestContext
        officialQuotaClient.fetchRateLimitResetCredits(storedAccessToken: token, context: requestContext, now: now) { [weak self] result in
            guard let self else { return }
            self.performOnQueue {
                guard self.nonOfficialResetRequests[providerID] == requestID else { return }
                self.nonOfficialResetRequests.removeValue(forKey: providerID)
                self.nonOfficialResetRequestContexts.removeValue(forKey: providerID)
                guard isCurrent() else { return }
                switch result {
                case .success(var cards):
                    cards?.ownerEmail = credentials.accountKey
                    let fetchedAt = self.now()
                    if let cards {
                        self.codexResetCardCache.save(cards, accountKey: credentials.accountKey, fetchedAt: fetchedAt)
                    }
                    finish(cards, fetchedAt)
                case .failure:
                    // Keep the five-minute throttle, not stale Codex reset credits.
                    finish(nil, self.now())
                }
            }
        }
    }

    private func snapshotWithNonOfficialResetState(
        _ snapshot: Snapshot,
        providerID: String,
        configurationRevision: String
    ) -> Snapshot {
        guard snapshot.kind == .balance || snapshot.kind == .error,
              let preferences = refreshPreferences else { return snapshot }
        let showCards = preferences.showBankedReset && preferences.showNonOfficialBankedReset
        let showForecast = preferences.showResetProbability && preferences.showNonOfficialResetProbability
        guard showCards || showForecast,
              let state = nonOfficialResetCards[providerID], state.revision == configurationRevision else {
            return snapshot
        }
        let credentials = officialQuotaClient.codexRequestCredentials()
        let accountScope = credentials.accessToken?.isEmpty == false ? credentials.requestScope : nil
        let scopeMatches = state.accountScope == accountScope
        guard !showCards || scopeMatches else { return snapshot }
        var next = snapshot
        next.bankedReset = showCards ? state.cards : nil
        next.resetForecast = showForecast ? state.forecast : .unavailable
        return next
    }

    private func snapshotWithClaudeResetState(
        _ snapshot: Snapshot
    ) -> Snapshot {
        guard snapshot.kind == .balance || snapshot.kind == .error,
              refreshPreferences?.showBankedReset == true,
              refreshPreferences?.showNonOfficialBankedReset == true,
              let state = claudeQuota?.latestState else { return snapshot }
        var next = snapshot
        next.bankedReset = state.bankedReset
        next.resetForecast = .unavailable
        return next
    }

    /// Interval between automatic official reads. The user's setting is a desired
    /// interval; each source never goes below its own floor.
    private func officialInterval(for client: AssistantClient) -> TimeInterval {
        RefreshPolicy.officialInterval(selected: officialRefreshInterval, client: client)
    }

    /// Standard-provider entry for Claude official: asks the scheduler for a read
    /// when one is due and publishes whatever the merge engine already knows.
    private func refreshClaudeStandard(current: CCSwitchProvider, sourceKey: String, sourceChanged: Bool, userInitiated: Bool) {
        guard let claudeQuota else { return }
        claudeQuota.setResetCardDemand(refreshPreferences?.showBankedReset ?? false)
        lastStandardSourceKey = sourceKey
        claudeStandardTarget = (current.id, current.name, current.configurationRevision)
        if sourceChanged { lastClaudePublication = nil }
        claudeQuota.start()
        claudeQuota.setDemand(true)
        claudeQuota.tick()
        if userInitiated {
            claudeQuota.requestFetch(reason: .manual)
        } else if sourceChanged {
            claudeQuota.requestFetch(reason: .initial)
        }
        if sourceChanged, let state = claudeQuota.latestState { applyClaudeState(state) }
    }

    /// Claude official Providers that currently show the account's quota. The standard
    /// target counts only while it is still the current, unchanged Provider.
    private var claudeOfficialProviderIDs: Set<String> {
        Set(claudeOfficialProviderNames.keys)
    }

    private var claudeOfficialProviderNames: [String: String] {
        var names = claudeOfficialSummaryNames
        if let target = claudeStandardTarget,
           standardRequestIsCurrent(client: .claude, providerID: target.providerID, revision: target.revision) {
            names[target.providerID] = target.providerName
        }
        return names
    }

    /// Publishes pipeline state to the standard card, the quick-switch summaries and notifications.
    private func applyClaudeState(_ state: ClaudeQuotaState) {
        actions.notificationAccountScopeChanged?(.claude, state.accountScope)
        let accountChanged = claudeObservedEpoch.map { $0 != state.accountEpoch } ?? false
        claudeObservedEpoch = state.accountEpoch
        if accountChanged {
            SwitchLog.write("claude official account changed; visible quota cleared; scope_omitted=true",
                level: .info, category: "refresh.summary")
            invalidateClaudeAccountData()
        }
        if let failure = state.failure {
            actions.notificationSamplesInvalidated?(.claude, claudeOfficialProviderIDs, Self.claudeFailureReason(failure))
        }
        applyClaudeSummaries(state)
        guard let target = claudeStandardTarget else {
            guard let current = resolver.currentProvider(.claude),
                  !current.isOfficial,
                  let balance = providerBalanceSnapshots.snapshot(
                    clientID: AssistantClient.claude.rawValue,
                    providerID: current.id,
                    configurationRevision: current.configurationRevision) else { return }
            var snapshot = balance
            let showCards = refreshPreferences?.showBankedReset == true
                && refreshPreferences?.showNonOfficialBankedReset == true
            snapshot.bankedReset = showCards ? state.bankedReset : nil
            snapshot.resetForecast = .unavailable
            renderForCurrentProvider(snapshot, providerID: current.id, client: .claude,
                configurationRevision: current.configurationRevision, notifies: false)
            return
        }
        let failureReason = state.failure.map { Self.claudeFailureReason($0) }
        let retryAt: Date?
        switch state.failure {
        case .rateLimited?, .http(429)?: retryAt = claudeQuota?.manualRefreshBlockedUntil()
        default: retryAt = nil
        }
        let snapshot: Snapshot
        if !state.windows.isEmpty {
            let representative = state.windows.first(where: { $0.kind == .sevenDay })
                ?? state.windows.first(where: { $0.kind == .fiveHour }) ?? state.windows[0]
            // Claude windows share the Codex prediction-cycle journal: identical
            // qualification, refill/reset invalidation and account scoping. The
            // journal is account-wide (not per Provider), like the read itself;
            // its key is the pipeline's stable account ID (account + organization
            // UUID), so same-email Claude accounts never share a journal, and the
            // ID's "claude:" namespace cannot collide with a Codex email journal.
            let predictionContexts = state.predictionEvidenceKey.map {
                codexResetObservationStore.updatePredictionContexts(
                    providerID: "claude-official", accountKey: $0,
                    windows: state.windows, now: now())
            } ?? []
            var official = Snapshot.official(target.providerName, representative.remaining, representative.label,
                representative.reset, state.updatedAt ?? now(), windows: state.windows,
                bankedReset: state.bankedReset,
                quotaPredictionContexts: predictionContexts,
                quotaPredictionAccountKey: state.predictionAccountKey)
            official.notificationAccountScope = state.accountScope
            official.quotaStatus = state.status
            // Keep the account's last data visible; the reason rides on the refresh time.
            official.staleReason = state.officialDisabled ? nil : failureReason
            official.officialRetryAt = state.officialDisabled ? nil : retryAt
            snapshot = official
        } else if state.officialDisabled {
            // Official requests are turned off (Issue #686): say so with a way to the settings,
            // without the failure mark in the menu bar.
            var off = Snapshot.providerError(
                target.providerName, reason: tr(.keyClaudeRefreshEgressGuardDisabled), cachedBalance: nil)
            off.quotaStatus = state.status
            off.failureRecovery = .openEgressGuardSettings
            off.officialSourceDisabled = true
            snapshot = off
        } else if let failure = state.failure, let failureReason {
            var error = Snapshot.officialQuotaError(target.providerName, reason: failureReason)
            error.bankedReset = state.bankedReset
            error.officialRetryAt = retryAt
            error.quotaStatus = state.status
            error.failureRecovery = Self.claudeFailureRecovery(failure)
            snapshot = error
        } else {
            return
        }
        if let last = lastClaudePublication, last.providerID == target.providerID,
           last.revision == target.revision, last.snapshot == snapshot { return }
        lastClaudePublication = (target.providerID, target.revision, snapshot)
        renderForCurrentProvider(snapshot, providerID: target.providerID, client: .claude,
            configurationRevision: target.revision, notifies: false)
    }

    /// Every Claude official Provider shows the same account-wide windows.
    private func applyClaudeSummaries(_ state: ClaudeQuotaState) {
        guard !state.windows.isEmpty else { return }
        for id in claudeOfficialProviderIDs {
            updateQuickSwitchSummary(providerID: id, client: .claude, payload: .officialWindows(state.windows))
        }
        catchUpClaudeNotifications(state)
    }

    /// Official snapshots that passed the adapter reach the existing notification rules
    /// for every Claude official Provider, matching the per-Provider samples used before.
    private func forwardClaudeNotification(_ snapshot: Snapshot) {
        let providers = claudeOfficialProviderNames
        lastClaudeNotification = (snapshot, Set(providers.keys))
        for (id, name) in providers {
            actions.notificationSnapshot?(.claude, id, snapshot.namedProvider(name))
        }
    }

    /// Readings can arrive before a Claude Provider is known, for example while Codex is active at
    /// launch. Hands the newest one to Providers that missed it, unless it belongs to another
    /// account or is no longer what the account shows.
    private func catchUpClaudeNotifications(_ state: ClaudeQuotaState) {
        guard let (snapshot, delivered) = lastClaudeNotification, state.failure == nil,
              snapshot.notificationAccountScope == state.accountScope,
              // Per-model windows all share the kind `.other`, so they cannot be matched one to one.
              snapshot.officialQuotaWindows.filter({ $0.kind != .other }).allSatisfy({ window in
                  state.windows.contains { $0.kind == window.kind && abs($0.remaining - window.remaining) < 0.01 }
              }) else { return }
        let missed = claudeOfficialProviderNames.filter { !delivered.contains($0.key) }
        lastClaudeNotification = (snapshot, delivered.union(missed.keys))
        for (id, name) in missed {
            actions.notificationSnapshot?(.claude, id, snapshot.namedProvider(name))
        }
    }

    /// Drops everything derived from the previous Claude account: summary
    /// payloads, both official cadences, and the standard display. The next
    /// refresh requests the new account immediately.
    private func invalidateClaudeAccountData() {
        lastOfficialSummaryFetch = lastOfficialSummaryFetch.filter { $0.key.client != .claude }
        quickSwitchSummaryLock.lock()
        let summaryIDs = quickSwitchSummaryPayloads.compactMap { identity, payload -> String? in
            guard identity.client == .claude, case .officialWindows = payload else { return nil }
            return identity.providerID
        }
        quickSwitchSummaryLock.unlock()
        summaryIDs.forEach { removeQuickSwitchSummary(providerID: $0, client: .claude) }
        guard let target = claudeStandardTarget else { return }
        lastOfficialFetch = nil
        lastClaudePublication = nil
        clearStandardDisplay(client: .claude, providerID: target.providerID, revision: target.revision)
    }

    static func claudeFailureRecovery(_ failure: ClaudeQuotaFailure) -> FailureRecovery {
        switch failure {
        // Signed out, token rejected, or never signed in: running claude fixes all three
        // (an API key setup is told in the reason text that there is no subscription quota).
        case .missingCredentials, .unauthorized, .noAccount: return .copySignInCommand
        case .credentialsUnreadable: return .none
        case .egressGuard: return .openEgressGuardSettings
        case .rateLimited, .transport, .http, .invalidResponse: return .openUsagePage
        }
    }

    static func claudeFailureReason(_ failure: ClaudeQuotaFailure, language: AppLanguage = .resolved) -> String {
        let name = String(describing: AssistantClient.claude.displayName)
        switch failure {
        case .missingCredentials:
            // A recorded account with an empty token: the CLI is signed out; say how to recover.
            return tr(.keyClaudeRefreshLoginExpired, language: language)
        case .credentialsUnreadable:
            return tr(.keyClaudeRefreshCredentialsUnreadable,
                      arguments: [SystemSettingsWording.current.name(.alwaysAllow, language: language)], language: language)
        case .noAccount:
            return tr(.keyClaudeRefreshNoSubscriptionAccount, language: language)
        case let .transport(error):
            return officialTransportReason(error, name: name, language: language)
        case .unauthorized:
            return tr(.keyClaudeRefreshLoginExpired, language: language) + " (HTTP 401)"
        case .rateLimited:
            return officialHTTPReason(429, name: name, language: language)
        case .http(let status):
            return officialHTTPReason(status, name: name, language: language)
        case .invalidResponse:
            return tr(.keyProviderRefreshCoordinatorOfficialInvalidResponse, language: language)
        case .egressGuard(.mismatch):
            return tr(.keyClaudeRefreshEgressGuardMismatch, language: language)
        case .egressGuard(.checkFailed):
            return tr(.keyClaudeRefreshEgressGuardCheckFailed, language: language)
        case .egressGuard(.noTargets):
            return tr(.keyClaudeRefreshEgressGuardNoTargets, language: language)
        case .egressGuard(.unsupportedRegion):
            return tr(.keyClaudeRefreshEgressGuardUnsupportedRegion, language: language)
        case .egressGuard(.disabled):
            return tr(.keyClaudeRefreshEgressGuardDisabled, language: language)
        }
    }

    /// One shared rule for every official quota and API balance failure
    /// (standard and quick-switch, any status): the stored notification sample is no longer
    /// current and must not be re-evaluated until a real refresh succeeds.
    private func officialSampleUnavailable(client: AssistantClient, providerID: String, reason: String? = nil) {
        actions.notificationSamplesInvalidated?(client, [providerID], reason)
    }

    /// Replaces the visible and per-client cached snapshot with a placeholder.
    private func clearStandardDisplay(client: AssistantClient, providerID: String, revision: String) {
        DispatchQueue.main.async { [weak self] in
            guard let self, self.lifetime.isCurrent(),
                  let current = self.actions.currentProvider(client),
                  current.isOfficial, current.id == providerID,
                  current.configurationRevision == revision else { return }
            if let storeWithRevision = self.actions.storeClientSnapshotWithRevision {
                storeWithRevision(client, providerID, revision, .placeholder)
            } else {
                self.actions.storeClientSnapshot(client, providerID, .placeholder)
            }
            guard self.actions.isActiveClient(client) else { return }
            if let ownedRender = self.actions.ownedRender { ownedRender(providerID, .placeholder) }
            else { self.actions.render(.placeholder) }
        }
    }

    /// Requests made before this check must belong to the account still signed in.
    /// Claude's account identity is tracked by `ClaudeQuotaPipeline` instead.
    private func officialCredentialsAreCurrent(client: AssistantClient, storedAccessToken: String?,
                                               credentials: CodexRequestCredentials?) -> Bool {
        switch client {
        case .codex: return storedAccessToken != nil || officialQuotaClient.codexRequestCredentials() == credentials
        case .claude, .grok: return true
        }
    }

    @discardableResult
    private func fetchOfficialQuota(providerID: String, providerName: String, client: AssistantClient,
                                    source: ProviderSummarySource? = nil,
                                    requestContext: OfficialQuotaRequestContext? = nil,
                                    configurationRevision: String = "",
                                    isValid: @escaping () -> Bool = { true },
                                    completion: ((Snapshot) -> Void)? = nil) -> OfficialQuotaRequestContext? {
        func publish(_ snapshot: Snapshot, providerID: String, client: AssistantClient,
                     isCurrentRequest: @escaping () -> Bool = { true }) {
            guard isValid(), isCurrentRequest() else { return }
            if let completion { completion(snapshot) }
            else {
                renderForCurrentProvider(
                    snapshot,
                    providerID: providerID,
                    client: client,
                    configurationRevision: configurationRevision,
                    isCurrentRequest: isCurrentRequest
                )
            }
        }
        func fail(providerID: String, providerName: String, reason: String, client: AssistantClient,
                  directCodex: Bool = false, recovery: CodexOfficialFailure? = nil, retryAt: Date? = nil,
                  isCurrentRequest: @escaping () -> Bool) {
            if isValid(), isCurrentRequest() { officialSampleUnavailable(client: client, providerID: providerID, reason: reason) }
            var error = Snapshot.officialQuotaError(providerName, reason: reason)
            error.officialRetryAt = retryAt
            // Every direct Codex error names its client, so a network or server error card
            // opens the Codex usage page instead of falling back to Claude's.
            if directCodex {
                error.failureClient = .codex
                error.failureRecovery = recovery?.action ?? .openUsagePage
                error.accountUnavailableReason = recovery?.accountReason
            }
            publish(error, providerID: providerID, client: client, isCurrentRequest: isCurrentRequest)
        }
        // Demo bundles bypass real transport for both the direct provider and
        // aggregated provider rows, so the fixture stays visible regardless of
        // the user's aggregation setting.
        if client == .codex, let demoSnapshot = DevelopmentLunaReserveDemo.snapshot(providerName: providerName)
            ?? DevelopmentBankedResetDemo.snapshot(providerName: providerName) {
            publish(
                demoSnapshot,
                providerID: providerID,
                client: client
            )
            return nil
        }
        // Freeze the account before transport starts. Never assign a late
        // response to the auth profile that happens to be current on arrival.
        let credentials: CodexRequestCredentials?
        switch client {
        case _ where requestContext != nil: credentials = requestContext?.credentials
        case .codex: credentials = source?.officialAccessToken.map {
            CodexRequestCredentials(accessToken: $0, accountKey: source?.officialAccount?.email?.lowercased())
        } ?? officialQuotaClient.codexRequestCredentials()
        case .claude, .grok: credentials = nil
        }
        let context = requestContext ?? OfficialQuotaRequestContext(client: client, providerID: providerID,
            storedAccessToken: source?.officialAccessToken, credentials: credentials)
        let credentialsMatch = { [weak self] (_: Bool) -> Bool in
            guard let self, isValid() else { return false }
            return self.officialCredentialsAreCurrent(client: client, storedAccessToken: source?.officialAccessToken,
                credentials: credentials)
        }
        let accountKey = credentials?.accountKey
        if source == nil {
            if let previous = standardOfficialRequests[client],
               previous.providerID != context.providerID || previous.credentials != context.credentials {
                officialQuotaClient.cancelQuota(context: previous)
            }
            standardOfficialRequests[client] = context
        }
        officialQuotaClient.fetchQuota(context: context) { [weak self] result in
            guard let self else { return }
            self.performOnQueue {
                guard credentialsMatch(true) else { return }
                // Every completed quota response owns a new generation, including
                // errors. Pending credit/forecast callbacks from older successes
                // must not replace a newer failure or mutate its observation state.
                let responseKey = client.rawValue + "|" + providerID + "|" + (credentials?.requestScope ?? "")
                self.officialResponseGenerations[responseKey]?.invalidate()
                let generation = OfficialResponseGeneration()
                self.officialResponseGenerations[responseKey] = generation
                let isCurrentQuota = { generation.isCurrent() }
                switch result {
                case .success(let response):
                    let quotaNow = self.now()
                    let predictionContexts: [QuotaPredictionContext]
                    if client == .codex, let accountKey {
                        predictionContexts = self.recordCodexQuotaEvidence(providerID: providerID, accountKey: accountKey,
                            windows: response.output.windows, timestamp: quotaNow)
                    } else { predictionContexts = [] }
                    self.updateQuickSwitchSummary(
                        providerID: providerID,
                        client: client,
                        payload: .officialWindows(response.output.windows)
                    )
                    let renderOfficial: (CodexBankedReset?, CodexResetForecast) -> Void = { bankedReset, forecast in
                        guard credentialsMatch(false),
                              isCurrentQuota() else { return }
                        let resolvedForecast = client == .codex ? self.resolveCodexResetObservation(
                            providerID: providerID,
                            windows: response.output.windows,
                            forecast: forecast,
                            accountKey: accountKey,
                            client: client
                        ) : .unavailable
                        var ownedReset = bankedReset
                        ownedReset?.ownerEmail = accountKey
                        var snapshot = Snapshot.official(
                            providerName,
                            response.output.remaining,
                            response.output.label,
                            response.output.reset,
                            response.fetchedAt,
                            windows: response.output.windows,
                            lunaReserve: response.output.lunaReserve,
                            bankedReset: client == .codex ? ownedReset : nil,
                            resetForecast: resolvedForecast,
                            quotaPredictionContexts: predictionContexts,
                            quotaPredictionAccountKey: client == .codex ? accountKey : nil,
                            codexPlanType: client == .codex ? response.output.planType : nil
                        )
                        publish(
                            snapshot,
                            providerID: providerID,
                            client: client,
                            isCurrentRequest: { isCurrentQuota() && credentialsMatch(false) }
                        )
                    }
                    // Observation consumes successful quota data immediately,
                    // independently of credit-list transport. Keep the existing
                    // forecast eligibility; no-card quota refreshes use a cached
                    // signal without initiating extra forecast polling.
                    let cachedForecast: CodexResetForecast = client == .codex
                        ? (self.cachedCodexResetForecast?.forecast.markingCached() ?? .unavailable) : .unavailable
                    _ = self.resolveCodexResetObservation(
                        providerID: providerID, windows: response.output.windows,
                        forecast: cachedForecast, accountKey: accountKey, client: client
                    )
                    let finishOfficial: (CodexBankedReset?) -> Void = { bankedReset in
                        self.performOnQueue {
                            guard credentialsMatch(false),
                                  isCurrentQuota() else { return }
                            // Only the local Codex login backs the direct-mode fallback.
                            if client == .codex, context.storedAccessToken == nil, let bankedReset {
                                self.codexResetCardCache.save(bankedReset, accountKey: accountKey, fetchedAt: self.now())
                            }
                            guard client == .codex, bankedReset != nil || self.cachedCodexResetForecast != nil else {
                                renderOfficial(bankedReset, cachedForecast)
                                return
                            }
                            self.provideCodexResetForecast(includingCached: source == nil) { forecast in
                                renderOfficial(bankedReset, forecast)
                            }
                        }
                    }
                    if client == .codex && response.output.bankedResetNeedsCreditList {
                        self.officialQuotaClient.fetchRateLimitResetCredits(storedAccessToken: credentials?.accessToken, context: context, now: self.now()) { creditsResult in
                            switch creditsResult {
                            case .success(let bankedReset):
                                finishOfficial(bankedReset)
                            case .failure:
                                finishOfficial(nil)
                            }
                        }
                    } else {
                        finishOfficial(response.output.bankedReset)
                    }
                case .failure(let error):
                    let isCurrentRequest = { isCurrentQuota() && credentialsMatch(false) }
                    // Only the direct Codex card (no aggregation/quick-switch source) gets the
                    // login guidance, the recovery button and the kept data (Issue #674).
                    let direct = client == .codex && source == nil
                    let recovery = direct ? Self.codexOfficialFailure(error) : nil
                    let reason = recovery?.reason ?? Self.officialFailureReason(error, client: client)
                    let retryAt: Date?
                    if case .httpStatus(429, _, let deadline) = error { retryAt = deadline }
                    else { retryAt = nil }
                    if direct, let kept = self.keptCodexOfficialSnapshot(providerID: providerID,
                        revision: configurationRevision, accountKey: accountKey, error: error) {
                        if isValid(), isCurrentRequest() { self.officialSampleUnavailable(client: client, providerID: providerID, reason: reason) }
                        var stale = Self.staleOfficialSnapshot(kept, reason: reason, now: self.now())
                        stale.officialRetryAt = retryAt
                        stale.failureClient = .codex
                        stale.failureRecovery = recovery?.action ?? .openUsagePage
                        stale.accountUnavailableReason = recovery?.accountReason
                        publish(stale, providerID: providerID, client: client, isCurrentRequest: isCurrentRequest)
                    } else {
                        fail(providerID: providerID, providerName: providerName, reason: reason, client: client,
                            directCodex: direct, recovery: recovery, retryAt: retryAt, isCurrentRequest: isCurrentRequest)
                    }
                }
            }
        }
        return context
    }

    /// The failure text every official quota client shares (Codex direct login failures
    /// replace it with `codexOfficialFailure`).
    static func officialFailureReason(_ error: OfficialQuotaClientError, client: AssistantClient,
                                      language: AppLanguage = .resolved) -> String {
        let name = String(describing: client.displayName)
        switch error {
        case .missingCredentials:
            return tr(.keyProviderRefreshCoordinatorOfficialValueLocalSignInCredentialsWereNotFound, arguments: [name], language: language)
        case .transport(let transport):
            return officialTransportReason(transport, name: name, language: language)
        case .httpStatus(let status, _, _):
            return officialHTTPReason(status, name: name, language: language)
        case .invalidJSON, .unsupportedFormat:
            return tr(.keyProviderRefreshCoordinatorOfficialInvalidResponse, language: language)
        default:
            return tr(.keyProviderRefreshCoordinatorOfficialValueTheQuotaEndpointReturnedAnError, arguments: [name], language: language)
        }
    }

    private static func officialTransportReason(_ error: OfficialQuotaTransportError, name: String, language: AppLanguage) -> String {
        let reason: String
        switch error {
        case .urlError(let code):
            reason = localizedBalanceNetworkErrorReason(URLError(code), language: language)
        case .possibleProxy(let code):
            let networkReason = localizedBalanceNetworkErrorReason(URLError(code), language: language)
            reason = tr(.keyProviderRefreshCoordinatorOfficialPossibleProxy, arguments: [networkReason], language: language)
        case .unknown:
            reason = localizedBalanceNetworkErrorReason(error, language: language)
        }
        return tr(.keyProviderRefreshCoordinatorOfficialValueValue, arguments: [name, reason], language: language)
    }

    private static func officialHTTPReason(_ status: Int, name: String, language: AppLanguage) -> String {
        switch status {
        case 429:
            return tr(.keyProviderRefreshCoordinatorOfficialRateLimited, language: language)
        case 500..<600:
            return tr(.keyProviderRefreshCoordinatorOfficialServerError, arguments: [String(status)], language: language)
        default:
            return tr(.keyProviderRefreshCoordinatorOfficialHTTPError, arguments: [name, String(status)], language: language)
        }
    }

    /// How a direct Codex official failure is explained and recovered from. Login failures
    /// (signed out, token rejected) point at `codex login`; everything else keeps the shared
    /// reason with the Codex usage page.
    static func codexOfficialFailure(_ error: OfficialQuotaClientError) -> CodexOfficialFailure? {
        switch error {
        case .missingCredentials:
            return CodexOfficialFailure(reason: tr(.keyCodexRefreshSignedOut), action: .copySignInCommand,
                accountReason: .codexSignedOut)
        case .httpStatus(let status, _, _) where status == 401 || status == 403:
            return CodexOfficialFailure(reason: tr(.keyCodexRefreshLoginExpired) + " (HTTP \(status))", action: .copySignInCommand,
                accountReason: .codexLoginExpired)
        default:
            return nil
        }
    }

    /// The last successful direct Codex snapshot that a failure of this request may keep: same
    /// Provider revision and same account. A signed-out request has no account to compare, so
    /// the last account's data stays with the sign-in prompt, as Claude does.
    private func keptCodexOfficialSnapshot(providerID: String, revision: String, accountKey: String?,
                                           error: OfficialQuotaClientError) -> Snapshot? {
        guard let last = lastCodexOfficialSuccess[providerID], last.revision == revision else { return nil }
        if last.accountKey == accountKey { return last.snapshot }
        if case .missingCredentials = error, accountKey == nil { return last.snapshot }
        return nil
    }

    /// Recomputes countdowns from each window's absolute reset time so a kept
    /// snapshot does not show the countdown from when it was fetched.
    static func staleOfficialSnapshot(_ snapshot: Snapshot, reason: String, now: Date) -> Snapshot {
        let windows = snapshot.officialQuotaWindows.map { window -> OfficialQuotaWindow in
            guard let resetAt = window.resetAt else { return window }
            return OfficialQuotaWindow(kind: window.kind, remaining: window.remaining, label: window.label,
                daysText: window.daysText,
                reset: ResponseParsingSupport.resetDescription(resetAt.timeIntervalSince1970, now: now),
                durationSeconds: window.durationSeconds, resetAt: resetAt)
        }
        let representative = windows.first(where: { $0.kind == .sevenDay }) ?? windows.first(where: { $0.kind == .fiveHour }) ?? windows.first
        var stale = Snapshot.official(snapshot.provider, snapshot.amount ?? representative?.remaining ?? 0,
            snapshot.unit ?? representative?.label ?? "", representative?.reset, snapshot.date ?? now,
            windows: windows, lunaReserve: snapshot.lunaReserve, bankedReset: snapshot.bankedReset,
            resetForecast: snapshot.resetForecast, quotaPredictionContexts: snapshot.quotaPredictionContexts,
            quotaPredictionAccountKey: snapshot.quotaPredictionAccountKey, codexPlanType: snapshot.codexPlanType)
        stale.staleReason = reason
        stale.notificationAccountScope = snapshot.notificationAccountScope
        return stale
    }

    /// Official quota evidence is captured before any forecast/credit transport.
    /// The journal is account-local and never by itself publishes a reset status.
    private func recordCodexQuotaEvidence(providerID: String, accountKey: String,
                                          windows: [OfficialQuotaWindow], timestamp: Date) -> [QuotaPredictionContext] {
        guard timestamp.timeIntervalSince1970.isFinite else { return [] }
        if let sample = CodexResetQuotaSample.make(from: windows) {
            let key = observationCacheKey(providerID: providerID, accountKey: accountKey)
            var evidence = codexQuotaEvidence[key]
                ?? codexResetObservationStore.loadQuotaEvidence(providerID: providerID, accountKey: accountKey)
                ?? CodexResetObservation()
            if let previous = evidence.previousSample, previous.sevenDayResetAt <= timestamp {
                // Preserve the actual rollover comparison. Drop an expired baseline
                // only when this sample cannot establish a complete cycle transition.
                let completesTransition = evidence.observedConsumption && sample.isComplete
                    && sample.sevenDayResetAt.timeIntervalSince(previous.sevenDayResetAt) >= CodexResetObservation.minimumResetCycleJump
                    && sample.sevenDayResetAt > timestamp
                if !completesTransition { evidence = CodexResetObservation() }
            }
            evidence.observeLatestQuotaEvent(sample, now: timestamp)
            codexQuotaEvidence[key] = evidence
            codexResetObservationStore.saveQuotaEvidence(providerID: providerID, accountKey: accountKey, evidence: evidence)
        }
        return codexResetObservationStore.updatePredictionContexts(
            providerID: providerID, accountKey: accountKey, windows: windows, now: timestamp)
    }

    private func resetCodexQuotaEvidenceBaseline(providerID: String, accountKey: String, windows: [OfficialQuotaWindow], clearOnMissingSample: Bool = false) {
        let sample = CodexResetQuotaSample.make(from: windows)
        guard sample != nil || clearOnMissingSample else { return }
        var baseline = CodexResetObservation()
        if let sample {
            baseline.observe(sample, now: now())
        }
        codexQuotaEvidence[observationCacheKey(providerID: providerID, accountKey: accountKey)] = baseline
        codexResetObservationStore.saveQuotaEvidence(providerID: providerID, accountKey: accountKey, evidence: baseline)
    }

    private func resolveCodexResetObservation(
        providerID: String,
        windows: [OfficialQuotaWindow],
        forecast: CodexResetForecast,
        accountKey: String?,
        client: AssistantClient
    ) -> CodexResetForecast {
        guard client == .codex else { return forecast }
        guard forecast.hasAnyValue else { return forecast }
        guard let accountKey else {
            return forecast.applyingOfficialResetObservation(.notEligible)
        }
        guard let signal = forecast.officialSignal else {
            codexResetObservations.removeValue(forKey: observationCacheKey(providerID: providerID, accountKey: accountKey))
            codexResetObservationStore.remove(providerID: providerID, accountKey: accountKey)
            if !forecast.isCached {
                resetCodexQuotaEvidenceBaseline(providerID: providerID, accountKey: accountKey, windows: windows, clearOnMissingSample: true)
            }
            return forecast.applyingOfficialResetObservation(.notEligible)
        }

        let episodeKey = signal.episodeKey ?? "active"
        let cacheKey = observationCacheKey(providerID: providerID, accountKey: accountKey)
        // Anonymous episodes can be tracked during this process only. Never
        // resurrect an "active" state after an unobserved signal boundary.
        let durable = signal.episodeKey != nil
        let priorEntry = codexResetObservations[cacheKey]
            ?? (durable ? codexResetObservationStore.load(providerID: providerID, accountKey: accountKey) : nil)
        var seed = CodexResetObservation()
        if durable, priorEntry?.episodeKey != episodeKey,
           let publishedAt = signal.publishedAt,
           let pending = codexQuotaEvidence[cacheKey],
           let baselineAt = pending.state == .observed ? pending.resetTransitionStartedAt : pending.previousSampleAt,
           baselineAt >= publishedAt, baselineAt <= now() {
            // Both ends of an unassigned transition must belong to this signal's
            // time window. Undated legacy evidence never confirms a new episode,
            // and an event already assigned to another episode cannot be reused.
            if pending.state != .observed, pending.previousSample?.hasConsumption == true {
                seed = pending
            } else if let detectedAt = pending.detectedAt,
                      detectedAt >= baselineAt, detectedAt <= now(),
                      priorEntry?.observation.confirmedDetectedAt != detectedAt {
                seed = pending
            }
        }
        var entry = priorEntry ?? (episodeKey: episodeKey, observation: seed)
        if entry.episodeKey != episodeKey {
            entry = (episodeKey: episodeKey, observation: seed)
        }
        if let sample = CodexResetQuotaSample.make(from: windows) {
            var observation = entry.observation
            observation.observe(sample, now: now())
            if !forecast.isCached { observation.confirmDetectedEvent() }
            entry = (episodeKey: episodeKey, observation: observation)
            codexResetObservations[cacheKey] = entry
            if durable {
                codexResetObservationStore.save(
                    providerID: providerID,
                    accountKey: accountKey,
                    episodeKey: episodeKey,
                    observation: observation
                )
            } else {
                codexResetObservationStore.remove(providerID: providerID, accountKey: accountKey)
            }
        } else {
            codexResetObservations[cacheKey] = entry
        }
        if !forecast.isCached {
            resetCodexQuotaEvidenceBaseline(providerID: providerID, accountKey: accountKey, windows: windows)
        }
        return forecast.applyingOfficialResetObservation(entry.observation.state)
    }

    private func observationCacheKey(providerID: String, accountKey: String) -> String {
        providerID + "|" + accountKey
    }

    private func provideCodexResetForecast(
        includingCached: Bool = true,
        completion: @escaping (CodexResetForecast) -> Void
    ) {
        performOnQueue { [weak self] in
            guard let self else { return }
            let now = self.now()
            if let cached = self.cachedCodexResetForecast,
               now.timeIntervalSince(cached.fetchedAt) < Self.codexResetForecastTTL {
                completion(cached.forecast.markingCached())
                if self.aiDeadlineRequestInFlight { self.aiDeadlineCompletions.append(completion) }
                return
            }

            let fallback = self.cachedCodexResetForecast?.forecast.markingCached() ?? .unavailable
            if !self.forecastRequestInFlight,
               let attempted = self.lastForecastAttempt,
               now.timeIntervalSince(attempted) < Self.codexResetForecastRetryInterval {
                completion(fallback)
                return
            }
            if includingCached { completion(fallback) }
            self.inFlightForecastCompletions.append(completion)
            guard !self.forecastRequestInFlight else { return }
            self.forecastRequestInFlight = true
            self.lastForecastAttempt = now
            self.officialQuotaClient.fetchCodexResetForecast { [weak self] forecast in
                guard let self else { return }
                self.performOnQueue {
                    let forecast = self.applyingSavedAIDeadline(to: forecast)
                    if forecast.hasAnyValue {
                        self.cachedCodexResetForecast = CachedCodexResetForecast(
                            forecast: forecast.markingFresh(),
                            fetchedAt: self.now()
                        )
                    }
                    let resolved: CodexResetForecast
                    if forecast.hasAnyValue {
                        resolved = forecast.markingFresh()
                    } else if let cached = self.cachedCodexResetForecast {
                        resolved = cached.forecast.markingCached()
                    } else {
                        resolved = .unavailable
                    }
                    let completions = self.inFlightForecastCompletions
                    self.inFlightForecastCompletions = []
                    self.forecastRequestInFlight = false
                    for pending in completions {
                        pending(resolved)
                    }
                    if forecast.officialSignal?.acceptsAIDeadline == true {
                        self.refreshCodexResetAIDeadline(completions: completions)
                    }
                }
            }
        }
    }

    /// Reuses the saved AI deadline while the official post is unchanged and drops it once the
    /// post is withdrawn, replaced or edited. A failed forecast request proves none of these.
    private func applyingSavedAIDeadline(to forecast: CodexResetForecast) -> CodexResetForecast {
        guard forecast.hasAnyValue, let saved = codexResetAIDeadline else { return forecast }
        guard let signal = forecast.officialSignal, saved.matches(signal) else {
            codexResetAIDeadline = nil
            codexResetAIDeadlineStore.clear()
            return forecast
        }
        return forecast.applyingAIDeadline(saved)
    }

    /// Runs after the forecast has been delivered, so a slow or failing service never delays
    /// it. Callers hear back a second time only when the deadline changes what they show.
    private func refreshCodexResetAIDeadline(completions: [(CodexResetForecast) -> Void]) {
        aiDeadlineCompletions.append(contentsOf: completions)
        guard !aiDeadlineRequestInFlight else { return }
        aiDeadlineRequestInFlight = true
        officialQuotaClient.fetchCodexResetAIDeadline { [weak self] deadline in
            guard let self else { return }
            self.performOnQueue {
                let completions = self.aiDeadlineCompletions
                self.aiDeadlineCompletions = []
                self.aiDeadlineRequestInFlight = false
                guard let deadline, let cached = self.cachedCodexResetForecast,
                      let signal = cached.forecast.officialSignal, deadline.matches(signal) else { return }
                if self.codexResetAIDeadline != deadline {
                    self.codexResetAIDeadline = deadline
                    self.codexResetAIDeadlineStore.save(deadline)
                }
                let updated = cached.forecast.applyingAIDeadline(deadline)
                guard updated != cached.forecast else { return }
                self.cachedCodexResetForecast = CachedCodexResetForecast(forecast: updated, fetchedAt: cached.fetchedAt)
                // Marked cached: the first delivery already applied this forecast to the
                // reset-confirmation evidence.
                for pending in completions { pending(updated.markingCached()) }
                self.applyAIDeadlineToAggregation(deadline)
            }
        }
    }

    /// An aggregation row finishes its request on the first forecast delivery, so its
    /// snapshot takes the late deadline directly instead of waiting for the next refresh.
    private func applyAIDeadlineToAggregation(_ deadline: CodexResetAIDeadline) {
        var changed = false
        for (identity, display) in aggregationDisplays {
            let updated = display.snapshot.resetForecast.applyingAIDeadline(deadline)
            guard updated != display.snapshot.resetForecast else { continue }
            aggregationDisplays[identity]?.snapshot.resetForecast = updated
            changed = true
        }
        if changed { publishAggregation() }
    }

    private func renderForCurrentProvider(
        _ next: Snapshot,
        providerID: String,
        client: AssistantClient,
        configurationRevision: String = "",
        notifies: Bool = true,
        isCurrentRequest: @escaping () -> Bool = { true }
    ) {
        enqueueStandardPublication(providerID: providerID, client: client, configurationRevision: configurationRevision,
            notifies: notifies, isCurrentRequest: isCurrentRequest) { next }
    }

    private func enqueueStandardPublication(
        providerID: String,
        client: AssistantClient,
        configurationRevision: String,
        notifies: Bool,
        isCurrentRequest: @escaping () -> Bool,
        snapshot: @escaping () -> Snapshot?
    ) {
        queue.async { [weak self] in
            guard let self, self.lifetime.isCurrent(), isCurrentRequest(),
                  self.standardRequestIsCurrent(client: client, providerID: providerID, revision: configurationRevision),
                  client != .codex || self.aggregationEntries.isEmpty,
                  let next = snapshot() else { return }
            let epoch = self.standardPublicationEpoch
            if client == .codex, next.kind == .official, next.staleReason == nil {
                self.lastCodexOfficialSuccess[providerID] = (configurationRevision, next.quotaPredictionAccountKey, next)
            }
            if next.kind == .balance {
                self.providerBalanceSnapshots.store(
                    next,
                    clientID: client.rawValue,
                    providerID: providerID,
                    configurationRevision: configurationRevision
                )
            }
            self.latestProviderSnapshots[ProviderSnapshotKey(clientID: client.rawValue,
                providerID: providerID, revision: configurationRevision)] = next
            // A kept (stale) snapshot still reaches notifications so they can mark
            // the stored sample as not current; it is never evaluated as a sample.
            if notifies, next.kind == .official || next.kind == .balance {
                self.actions.notificationSnapshot?(client, providerID, next)
            }
            DispatchQueue.main.async {
                guard self.lifetime.isCurrent(), isCurrentRequest(), client != .codex || epoch.isCurrent() else { return }
                guard let current = self.actions.currentProvider(client),
                      current.id == providerID,
                      current.configurationRevision == configurationRevision else { return }
                if next.kind == .official || next.kind == .balance {
                    if let storeWithRevision = self.actions.storeClientSnapshotWithRevision {
                        storeWithRevision(client, providerID, configurationRevision, next)
                    } else {
                        self.actions.storeClientSnapshot(client, providerID, next)
                    }
                }
                guard self.actions.isActiveClient(client) else { return }
                if let ownedRender = self.actions.ownedRender { ownedRender(providerID, next) }
                else { self.actions.render(next) }
            }
        }
    }

    private func renderBalanceError(
        providerID: String,
        providerName: String,
        reason: String,
        client: AssistantClient,
        configurationRevision: String
    ) {
        queue.async { [weak self] in
            guard let self, self.lifetime.isCurrent(),
                  self.standardRequestIsCurrent(client: client, providerID: providerID, revision: configurationRevision),
                  client != .codex || self.aggregationEntries.isEmpty else { return }
            let epoch = self.standardPublicationEpoch
            var snapshot = self.providerBalanceSnapshots.errorSnapshot(
                clientID: client.rawValue,
                providerID: providerID,
                providerName: providerName,
                reason: reason,
                configurationRevision: configurationRevision
            )
            if client == .codex {
                snapshot = self.snapshotWithNonOfficialResetState(
                    snapshot, providerID: providerID, configurationRevision: configurationRevision)
            } else if client == .claude {
                snapshot = self.snapshotWithClaudeResetState(snapshot)
            }
            self.latestProviderSnapshots[ProviderSnapshotKey(clientID: client.rawValue,
                providerID: providerID, revision: configurationRevision)] = snapshot
            DispatchQueue.main.async {
                guard self.lifetime.isCurrent(), (client != .codex || epoch.isCurrent()),
                      self.actions.isActiveClient(client),
                      let current = self.actions.currentProvider(client),
                      current.id == providerID,
                      current.configurationRevision == configurationRevision else { return }
                if let ownedRender = self.actions.ownedRender { ownedRender(providerID, snapshot) }
                else { self.actions.render(snapshot) }
            }
        }
    }

    static func balanceHTTPErrorReason(_ status: Int, language: AppLanguage) -> String {
        let key: LocalizationKey = status == 401 || status == 403
            ? .keyProviderRefreshCoordinatorBalanceAPIKeyInvalid
            : .keyProviderRefreshCoordinatorTheBalanceEndpointReturnedAnError
        return tr(key, language: language) + " (HTTP \(status))"
    }

    private static func formatBalanceSummary(_ amount: Double, unit: String) -> String {
        let number = amount.formatted(.number.precision(.fractionLength(2)))
        switch unit.uppercased() {
        case "USD": return "$\(number)"
        case "CNY", "CNH", "RMB": return "¥\(number)"
        default: return "\(number) \(unit)"
        }
    }

    private static func formatOfficialQuotaSummary(_ window: OfficialQuotaWindow) -> String {
        "\(Int(window.remaining))% / \(window.daysText)"
    }

    private static func localizedNetworkErrorReason(_ error: Error) -> String {
        localizedBalanceNetworkErrorReason(error, language: AppLanguage.resolved)
    }

    static func localizedBalanceNetworkErrorReason(_ error: Error, language: AppLanguage) -> String {
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else {
            return tr(.keyProviderRefreshCoordinatorNetworkRequestFailed, language: language)
        }
        switch URLError.Code(rawValue: nsError.code) {
        case .timedOut:
            return tr(.keyProviderRefreshCoordinatorNetworkRequestTimedOut, language: language)
        case .notConnectedToInternet:
            return tr(.keyProviderRefreshCoordinatorNoInternetConnection, language: language)
        case .networkConnectionLost:
            return tr(.keyProviderRefreshCoordinatorNetworkConnectionWasLost, language: language)
        case .cannotFindHost:
            return tr(.keyProviderRefreshCoordinatorHostCouldNotBeFound, language: language)
        case .cannotConnectToHost:
            return tr(.keyProviderRefreshCoordinatorCouldNotConnectToHost, language: language)
        case .secureConnectionFailed:
            return tr(.keyProviderRefreshCoordinatorSecureConnectionFailed, language: language)
        default:
            return tr(.keyProviderRefreshCoordinatorNetworkRequestFailed2, language: language)
        }
    }
}
