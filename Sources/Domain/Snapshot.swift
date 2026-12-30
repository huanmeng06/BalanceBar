import Foundation

/// What a quota reminder needs beyond the displayed reading.
struct SnapshotNotificationContext: Equatable {
    /// The provider's website and API hosts. One relay often serves several API
    /// addresses, so sharing any of them, together with an equal balance, marks
    /// two API keys as drawing on the same wallet.
    var walletSites: Set<String> = []
    /// The website the user configured for the provider, never its API address.
    var websiteURL: URL?
    var accountEmail: String?
}

struct LunaReserveQuota: Equatable {
    enum Status: Equatable {
        case loading
        case available
        case unavailable

        var localizedText: String {
            switch self {
            case .loading:
                return tr(.keyLunaReserveStatusLoading)
            case .available:
                return tr(.keyLunaReserveStatusAvailable)
            case .unavailable:
                return tr(.keyLunaReserveStatusUnavailable)
            }
        }
    }

    /// `remaining` is the percentage derived from the official
    /// `used_percent` field. It remains optional so missing or malformed
    /// fields never become a fabricated zero.
    let status: Status
    let remaining: Double?
    let reset: String?
    let resetAt: Date?

    init(
        status: Status,
        remaining: Double?,
        reset: String?,
        resetAt: Date? = nil
    ) {
        self.status = status
        self.remaining = remaining
        self.reset = reset
        self.resetAt = resetAt
    }

    var remainingText: String {
        guard let remaining else {
            return tr(.keyLunaReserveRemainingUnavailable)
        }
        return tr(
            .keyLunaReserveRemainingValue,
            arguments: [String(describing: Int(remaining))]
        )
    }

    var resetText: String {
        guard let reset = resetDisplayText() else {
            return tr(.keyLunaReserveResetUnavailable)
        }
        return tr(.keyLunaReserveResetValue, arguments: [reset])
    }

    var menuTitleText: String {
        "🌙 \(tr(.keyLunaReserveTitle))"
    }

    var menuSubtitleText: String { menuSubtitle(timeZone: .autoupdatingCurrent) }

    func menuSubtitle(timeZone: TimeZone) -> String {
        switch status {
        case .loading:
            return tr(.keyLunaReserveStatusLoading)
        case .available:
            guard let reset = resetDisplayText(timeZone: timeZone) else {
                return tr(.keyLunaReserveResetUnavailable)
            }
            return tr(.keyLunaReserveMenuResetValue, arguments: [reset])
        case .unavailable:
            return tr(
                .keyLunaReserveMenuUnavailable,
                arguments: [tr(.keyLunaReserveTitle)]
            )
        }
    }

    func resetDisplayText(
        displayMode: OfficialQuotaResetDisplayMode = .both,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        guard let reset else { return nil }
        let exactDate = OfficialQuotaResetFormatter.string(
            for: resetAt,
            relativeTo: now,
            calendar: calendar,
            locale: locale,
            timeZone: timeZone
        )
        switch displayMode {
        case .remaining:
            return reset
        case .resetAt:
            return exactDate ?? reset
        case .both:
            guard let exactDate else { return reset }
            return tr(.keySnapshotValueValue, arguments: [reset, exactDate])
        }
    }

    var summaryText: String { summary(timeZone: .autoupdatingCurrent) }

    func summary(timeZone: TimeZone) -> String {
        tr(
            .keyLunaReserveSummaryValue,
            arguments: [
                tr(.keyLunaReserveTitle),
                status.localizedText,
                remainingText,
                resetDisplayText(timeZone: timeZone).map { tr(.keyLunaReserveResetValue, arguments: [$0]) } ?? tr(.keyLunaReserveResetUnavailable)
            ]
        )
    }
}

struct CodexBankedResetCard: Equatable {
    let id: String?
    let resetType: String
    let titleText: String
    let titleLocalizationKey: LocalizationKey?
    var localizedTitleText: String { titleLocalizationKey.map { tr($0) } ?? titleText }
    let windowText: String?
    let resetCount: Int
    let expiresAt: Date?
    let expiresText: String?
    let remainingText: String?
    let remainingIsWarning: Bool
    /// Raw reset-window keys, retained so a local cache can rebuild
    /// localized display text after a relaunch or language change.
    let windowKeys: [String]?

    init(
        id: String?,
        resetType: String,
        titleText: String,
        windowText: String? = nil,
        resetCount: Int = 1,
        expiresAt: Date?,
        expiresText: String?,
        remainingText: String? = nil,
        remainingIsWarning: Bool = false,
        windowKeys: [String]? = nil,
        titleLocalizationKey: LocalizationKey? = nil
    ) {
        self.id = id
        self.resetType = resetType
        self.titleText = titleText
        self.titleLocalizationKey = titleLocalizationKey
        self.windowText = windowText
        self.resetCount = max(1, resetCount)
        self.expiresAt = expiresAt
        self.expiresText = expiresText
        self.remainingText = remainingText
        self.remainingIsWarning = remainingIsWarning
        self.windowKeys = windowKeys
    }
}

struct CodexBankedReset: Equatable {
    let availableCount: Int
    let cards: [CodexBankedResetCard]
    var ownerEmail: String? = nil

    init(cards: [CodexBankedResetCard], ownerEmail: String? = nil) {
        self.cards = cards
        self.ownerEmail = ownerEmail
        self.availableCount = cards.reduce(0) { $0 + $1.resetCount }
    }
}

/// The persisted Claude `cedar_ember` payload. Keep API fields rather than
/// presentation strings so expired grants and localized labels can be rebuilt
/// whenever the cache is read.
struct ClaudeBankedResetGrant: Codable, Equatable {
    let id: String?
    let type: String?
    let resetsLeft: Int?
    let clears: [String]?
    let endsAt: String?

    private enum CodingKeys: String, CodingKey {
        case id
        case type
        case resetsLeft = "resets_left"
        case clears
        case endsAt = "ends_at"
    }
}

struct ClaudeBankedResetPayload: Codable, Equatable {
    let eligible: Bool
    let grants: [ClaudeBankedResetGrant]
}

struct OfficialQuotaWindow: Equatable {
    enum Kind: Int, Equatable, Hashable, Codable {
        case fiveHour
        case sevenDay
        case other

        var sortOrder: Int { rawValue }
    }

    let kind: Kind
    let remaining: Double
    let label: String
    let daysText: String
    let reset: String?
    let durationSeconds: Double?
    /// The original absolute reset timestamp, when the API supplied a valid
    /// future value. Relative reset text remains separate so it can continue
    /// to use the API's existing countdown semantics.
    let resetAt: Date?
    let sourceKey: String?

    init(
        kind: Kind,
        remaining: Double,
        label: String,
        daysText: String,
        reset: String?,
        durationSeconds: Double?,
        resetAt: Date? = nil,
        sourceKey: String? = nil
    ) {
        self.kind = kind
        self.remaining = remaining
        self.label = label
        self.daysText = daysText
        self.reset = reset
        self.durationSeconds = durationSeconds
        self.resetAt = resetAt
        self.sourceKey = sourceKey
    }

    /// An untouched window (100%) has no server reset yet: its clock starts at
    /// the first use. Project a rolling reset of `now + duration` for display
    /// only, so the card shows the earliest possible reset and the pace marker.
    func projectingIdleReset(now: Date) -> OfficialQuotaWindow {
        guard resetAt == nil, remaining >= 100 - 0.0001,
              kind == .fiveHour || kind == .sevenDay,
              let durationSeconds, durationSeconds.isFinite, durationSeconds > 0,
              now.timeIntervalSince1970.isFinite else { return self }
        let projected = now.addingTimeInterval(durationSeconds)
        return OfficialQuotaWindow(
            kind: kind, remaining: remaining, label: label, daysText: daysText,
            reset: ResponseParsingSupport.resetDescription(projected.timeIntervalSince1970, now: now) ?? reset,
            durationSeconds: durationSeconds, resetAt: projected, sourceKey: sourceKey)
    }

    /// Keep unrecognized/legacy windows on the existing relative-only path.
    /// Only the two Codex windows identified by Issue #202 may expose a
    /// precise timestamp in the quota card.
    func resetDisplayText(
        displayMode: OfficialQuotaResetDisplayMode = .both,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        guard let reset else { return nil }
        let exactDate: String? = {
            guard kind != .other else { return nil }
            return OfficialQuotaResetFormatter.string(
                for: resetAt,
                relativeTo: now,
                calendar: calendar,
                locale: locale,
                timeZone: timeZone
            )
        }()

        switch displayMode {
        case .remaining:
            return reset
        case .resetAt:
            return exactDate ?? reset
        case .both:
            guard let exactDate else {
                return reset
            }
            return tr(.keySnapshotValueValue, arguments: [reset, exactDate])
        }
    }
}

/// Average-use pace for one official rolling quota window. The reference is
/// the amount that would remain if the quota were consumed evenly from the
/// window start through its supplied reset time.
struct OfficialQuotaUsagePace: Equatable {
    enum Status: Equatable {
        case unused
        case fast
        case normal
        case slow
    }

    let actualRemaining: Double
    let expectedRemaining: Double
    let difference: Double
    let status: Status

    var roundedActual: Int { Int(actualRemaining.rounded()) }
    var roundedExpected: Int { Int(expectedRemaining.rounded()) }
    var roundedDifference: Int { roundedActual - roundedExpected }

    static func make(
        for window: OfficialQuotaWindow,
        now: Date = Date()
    ) -> Self? {
        guard now.timeIntervalSince1970.isFinite,
              window.kind == .fiveHour || window.kind == .sevenDay,
              let duration = window.durationSeconds,
              duration.isFinite,
              duration > 0,
              let resetAt = window.resetAt,
              resetAt.timeIntervalSince1970.isFinite,
              resetAt > now,
              window.remaining.isFinite,
              (0...100).contains(window.remaining) else {
            return nil
        }

        let elapsed = now.timeIntervalSince(resetAt) + duration
        guard elapsed >= 0, elapsed <= duration else { return nil }
        let expected = min(100, max(0, 100 * (resetAt.timeIntervalSince(now) / duration)))
        let difference = Double(Int(window.remaining.rounded()) - Int(expected.rounded()))
        let status: Status
        if window.remaining >= 100 - 0.0001 {
            status = .unused
        } else if difference < -5 {
            status = .fast
        } else if difference > 5 {
            status = .slow
        } else {
            status = .normal
        }
        return Self(
            actualRemaining: window.remaining,
            expectedRemaining: expected,
            difference: difference,
            status: status
        )
    }
}

/// A server window identity, independent of display labels or rounded quota.
struct QuotaPredictionCycle: Codable, Equatable {
    let kind: OfficialQuotaWindow.Kind
    let durationSeconds: TimeInterval
    let resetAt: Date

    init?(window: OfficialQuotaWindow) {
        guard let duration = window.durationSeconds,
              (window.kind == .fiveHour && duration == 18_000)
                || (window.kind == .sevenDay && duration == 604_800),
              let reset = window.resetAt, reset.timeIntervalSince1970.isFinite else { return nil }
        kind = window.kind
        durationSeconds = duration
        resetAt = reset
    }
}

struct QuotaPredictionContext: Equatable {
    let cycle: QuotaPredictionCycle
    /// Inferred from server resetAt − duration, never a local detection/request time.
    let inferredCycleStart: Date?
}

/// Average use since the supplied, eligible metadata-inferred cycle start.
/// This is a linear reference, never a recent activity rate or a verified reset instant.
enum OfficialQuotaUsagePrediction: Equatable {
    case runsOut(after: TimeInterval)
    case lastsUntilReset

    static func make(
        for window: OfficialQuotaWindow,
        cycleStart: Date?,
        now: Date = Date()
    ) -> Self? {
        guard QuotaPredictionCycle(window: window) != nil,
              OfficialQuotaUsagePace.make(for: window, now: now) != nil,
              let cycleStart, cycleStart.timeIntervalSince1970.isFinite,
              let duration = window.durationSeconds,
              let resetAt = window.resetAt,
              abs(resetAt.timeIntervalSince(cycleStart) - duration) < 0.001 else { return nil }
        let elapsed = now.timeIntervalSince(cycleStart)
        let used = 100 - window.remaining
        guard elapsed >= duration * 0.03, elapsed > 0, used >= 1 else { return nil }
        let averageUsePerSecond = used / elapsed
        let secondsRemaining = window.remaining / averageUsePerSecond
        guard secondsRemaining.isFinite, secondsRemaining >= 0 else { return nil }
        return secondsRemaining < resetAt.timeIntervalSince(now)
            ? .runsOut(after: secondsRemaining) : .lastsUntilReset
    }

    /// Metadata inference for the two standard Codex windows. Qualification and
    /// refill/reset invalidation belong to the account-scoped observation store.
    static func inferredCycleStart(for window: OfficialQuotaWindow) -> Date? {
        guard let cycle = QuotaPredictionCycle(window: window) else { return nil }
        return cycle.resetAt.addingTimeInterval(-cycle.durationSeconds)
    }
}

enum OfficialQuotaWindowResolution: Equatable {
    case selected(OfficialQuotaWindow)
    case legacy(OfficialQuotaWindow?)
}

enum OfficialQuotaWindowResolver {
    static func resolve(
        _ windows: [OfficialQuotaWindow],
        preference: OfficialQuotaWindowPreference
    ) -> OfficialQuotaWindowResolution {
        let recognized = windows.filter { $0.kind != .other }
        guard let fallback = recognized.first else {
            return .legacy(windows.first)
        }
        return .selected(recognized.first(where: { $0.kind == preference.kind }) ?? fallback)
    }
}

enum CodexResetProbability: Equatable {
    case percent(Int)
    case unavailable

    var displayText: String {
        switch self {
        case .percent(let value):
            return "\(value)%"
        case .unavailable:
            return "--%"
        }
    }
}

/// Documented `official_signal` object from the public forecast payload.
/// Presence of this value, not any nested score, switches the menu into
/// strong-signal mode. Probability and a future countdown instant are parsed
/// separately and may be missing.
struct CodexResetOfficialSignal: Equatable {
    /// Boundary semantics of `targetAt`. When set, the countdown target is an
    /// announced observation-window boundary, never a guaranteed reset instant.
    enum WindowKind: Equatable {
        /// `target_kind=deadline`: the window closes at `targetAt`.
        case deadline
        /// No explicit target: `targetAt` is the window's `end_at`.
        case range
    }
    /// Where `targetAt` came from. Only a structured website time outranks the AI deadline.
    enum TargetSource: Equatable {
        case structured
        case aiInterpreted
        case summaryPhrase
    }
    var probability: CodexResetProbability
    /// Absolute future instant from `official_signal.window` or an equivalent
    /// single-instant field. Nil when the payload has no countdown target.
    var targetAt: Date? = nil
    var windowKind: WindowKind? = nil
    /// Meaningful only while `targetAt` is set.
    var targetSource: TargetSource = .structured
    /// Tweet/publish instant from `official_signal.at`. Used only as the
    /// progress-bar right endpoint, never as the countdown amount.
    var publishedAt: Date? = nil
    /// Stable upstream identity for the current official-signal episode.
    /// When the upstream payload omits an identity, the coordinator treats
    /// the active signal as one in-process episode; it is never restored after restart.
    var episodeKey: String? = nil
    /// Upstream post id and text, used only to match an AI deadline to this exact post.
    var postID: String? = nil
    var postText: String? = nil

    /// False when the website already states a time, or when the post cannot be verified.
    var acceptsAIDeadline: Bool {
        (targetAt == nil || targetSource != .structured)
            && postID != nil && postText != nil && publishedAt != nil
    }

    static let probabilityUnavailable = CodexResetOfficialSignal(probability: .unavailable)
}

/// The local evidence state for one official-signal episode. This is kept in
/// the Domain layer so presentation code never reimplements reset detection.
enum CodexResetObservationState: String, Codable, Equatable {
    case notEligible
    case watching
    case observed
}

struct CodexResetQuotaSample: Codable, Equatable {
    let fiveHourRemaining: Double
    let sevenDayRemaining: Double
    let sevenDayResetAt: Date

    static func make(from windows: [OfficialQuotaWindow]) -> CodexResetQuotaSample? {
        guard let fiveHour = windows.first(where: { $0.kind == .fiveHour }),
              let sevenDay = windows.first(where: { $0.kind == .sevenDay }),
              fiveHour.remaining.isFinite,
              sevenDay.remaining.isFinite,
              let sevenDayResetAt = sevenDay.resetAt else {
            return nil
        }
        return CodexResetQuotaSample(
            fiveHourRemaining: max(0, min(100, fiveHour.remaining)),
            sevenDayRemaining: max(0, min(100, sevenDay.remaining)),
            sevenDayResetAt: sevenDayResetAt
        )
    }

    var hasConsumption: Bool {
        fiveHourRemaining < 99.999 || sevenDayRemaining < 99.999
    }

    var isComplete: Bool {
        fiveHourRemaining >= 99.999 && sevenDayRemaining >= 99.999
    }
}

/// Reduces consecutive, complete official quota snapshots into conservative
/// local evidence. A reset-cycle jump must be materially larger than the
/// natural countdown drift, and both windows must be full in that same sample.
struct CodexResetObservation: Codable, Equatable {
    static let minimumResetCycleJump: TimeInterval = 24 * 60 * 60

    private(set) var state: CodexResetObservationState = .notEligible
    private(set) var observedConsumption = false
    private(set) var previousSample: CodexResetQuotaSample?
    private(set) var detectedAt: Date?
    private(set) var previousSampleAt: Date?
    private(set) var resetTransitionStartedAt: Date?
    private(set) var confirmedDetectedAt: Date?

    mutating func observe(_ sample: CodexResetQuotaSample, now: Date) {
        if sample.hasConsumption {
            observedConsumption = true
        }

        if let previousSample {
            let resetCycleJump = sample.sevenDayResetAt.timeIntervalSince(
                previousSample.sevenDayResetAt
            ) >= Self.minimumResetCycleJump
            if observedConsumption && resetCycleJump && sample.isComplete {
                state = .observed
                if detectedAt == nil {
                    resetTransitionStartedAt = previousSample.hasConsumption ? previousSampleAt : nil
                }
                detectedAt = detectedAt ?? now
            }
        }

        if state != .observed {
            state = observedConsumption ? .watching : .notEligible
        }
        previousSample = sample
        previousSampleAt = now
    }

    /// The independent journal preserves an unassigned event while usage resumes,
    /// and records a later event without inheriting the first event's timestamp.
    mutating func observeLatestQuotaEvent(_ sample: CodexResetQuotaSample, now: Date) {
        if state == .observed, let previous = previousSample,
           previous.hasConsumption, sample.isComplete,
           sample.sevenDayResetAt.timeIntervalSince(previous.sevenDayResetAt) >= Self.minimumResetCycleJump {
            let baselineAt = previousSampleAt ?? now
            self = CodexResetObservation()
            observe(previous, now: baselineAt)
        }
        observe(sample, now: now)
    }

    /// Cached forecasts may display a provisional observation, but only a fresh
    /// forecast can bind that quota event to its currently returned episode.
    mutating func confirmDetectedEvent() {
        if state == .observed { confirmedDetectedAt = detectedAt }
    }

    mutating func reset() {
        self = CodexResetObservation()
    }
}

/// Compact remaining-time text for the strong-signal amount slot.
/// Minute precision matches quota remaining (`3h59m`, `12m`, `0m`).
enum CodexResetOfficialCountdownFormatting {
    static func displayText(seconds: Int) -> String {
        displayText(minutes: max(0, seconds) / 60)
    }

    static func displayText(minutes: Int) -> String {
        let clamped = max(0, minutes)
        let hours = clamped / 60
        let remainder = clamped % 60
        if hours > 0 {
            return "\(hours)h\(remainder)m"
        }
        return "\(remainder)m"
    }

    /// Absolute deadline shown under the countdown title, for example
    /// `10/23 15:00 (GMT+8)`. The offset is resolved at the target instant so
    /// DST, day boundaries and sub-hour zones match the displayed local time.
    /// The numeric pattern is locale-independent because the surrounding menu
    /// copy is already localized and this line must stay compact.
    static func targetInstantText(for targetAt: Date, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "M/d HH:mm"
        return "\(formatter.string(from: targetAt)) (\(gmtOffsetText(for: targetAt, timeZone: timeZone)))"
    }

    static func gmtOffsetText(for date: Date, timeZone: TimeZone) -> String {
        let totalMinutes = timeZone.secondsFromGMT(for: date) / 60
        let sign = totalMinutes < 0 ? "-" : "+"
        let absolute = abs(totalMinutes)
        let hours = absolute / 60
        let minutes = absolute % 60
        return minutes == 0
            ? "GMT\(sign)\(hours)"
            : String(format: "GMT%@%d:%02d", sign, hours, minutes)
    }
}

/// Mutually exclusive menu presentation for the reset-probability block.
enum CodexResetMenuProbabilityPresentation: Equatable {
    case ordinary(CodexResetProbability)
    case strongSignal(CodexResetProbability)

    var showsOrdinaryForecastMetrics: Bool {
        if case .ordinary = self {
            return true
        }
        return false
    }
}

enum CodexResetConfidence: Equatable {
    case low
    case medium
    case high
    case unknown(String)
    case unavailable

    func displayText(language: AppLanguage = .selected) -> String {
        switch self {
        case .low:
            return tr(.keyCodexBankedResetConfidenceLow, language: language)
        case .medium:
            return tr(.keyCodexBankedResetConfidenceMedium, language: language)
        case .high:
            return tr(.keyCodexBankedResetConfidenceHigh, language: language)
        case .unknown:
            return tr(.keyLocalizationUnknown, language: language)
        case .unavailable:
            return "--"
        }
    }
}

/// Which events the ordinary 24h / 48h probabilities count.
enum CodexResetForecastScope: Equatable {
    /// A global reset or newly issued reset cards, as on the site's home page.
    case globalOrNewCards
    /// Global resets only: the older fields, used when the joint outlook is missing.
    case globalOnly
}

struct CodexResetForecast: Equatable {
    var probability24h: CodexResetProbability
    var probability48h: CodexResetProbability
    var confidence: CodexResetConfidence
    var updatedAt: Date?
    var isCached: Bool
    var scope: CodexResetForecastScope = .globalOrNewCards
    /// Nil keeps ordinary 24h/48h forecast. Non-nil enters strong-signal mode
    /// even when nested probability fields cannot be read.
    var officialSignal: CodexResetOfficialSignal? = nil
    /// Local official-quota evidence for the current signal episode. It is
    /// deliberately separate from the upstream prediction fields.
    var officialResetObservation: CodexResetObservationState = .notEligible

    static let unavailable = CodexResetForecast(
        probability24h: .unavailable,
        probability48h: .unavailable,
        confidence: .unavailable,
        updatedAt: nil,
        isCached: false
    )

    var hasAnyValue: Bool {
        probability24h != .unavailable
            || probability48h != .unavailable
            || confidence != .unavailable
            || updatedAt != nil
            || officialSignal != nil
    }

    var menuProbabilityPresentation: CodexResetMenuProbabilityPresentation {
        if let officialSignal {
            return .strongSignal(officialSignal.probability)
        }
        return .ordinary(probability24h)
    }

    var showsOrdinaryForecastMetrics: Bool {
        menuProbabilityPresentation.showsOrdinaryForecastMetrics
    }

    var isOfficialResetConfirmed: Bool {
        officialSignal != nil && officialResetObservation == .observed
    }

    /// True while the official signal exposes a future window deadline that the
    /// menu presents as a countdown. A confirmed reset takes precedence, so the
    /// regular probability copy returns instead of a deadline.
    var isOfficialWindowDeadlineCountdown: Bool {
        !isOfficialResetConfirmed && officialSignal?.targetAt != nil
    }

    /// Progress is only meaningful when both endpoints of the publish → reset
    /// span are known. A target without `publishedAt` still shows the deadline
    /// and countdown, but must not invent a percentage.
    var showsOfficialWindowDeadlineProgress: Bool {
        isOfficialWindowDeadlineCountdown && officialCountdownProgressSpan() != nil
    }

    func officialWindowDeadlineText(timeZone: TimeZone) -> String? {
        guard isOfficialWindowDeadlineCountdown, let targetAt = officialSignal?.targetAt else {
            return nil
        }
        return CodexResetOfficialCountdownFormatting.targetInstantText(
            for: targetAt,
            timeZone: timeZone
        )
    }

    func remainingCountdownSeconds(now: Date = Date()) -> Int? {
        guard !isOfficialResetConfirmed else { return nil }
        guard let targetAt = officialSignal?.targetAt else { return nil }
        return max(0, Int(targetAt.timeIntervalSince(now).rounded(.down)))
    }

    func remainingCountdownMinutes(now: Date = Date()) -> Int? {
        remainingCountdownSeconds(now: now).map { $0 / 60 }
    }

    /// Publish → reset span for the strong-signal time bar. Requires a future
    /// `targetAt` later than `publishedAt`.
    func officialCountdownProgressSpan() -> (publishedAt: Date, targetAt: Date)? {
        guard let targetAt = officialSignal?.targetAt,
              let publishedAt = officialSignal?.publishedAt,
              targetAt > publishedAt else {
            return nil
        }
        return (publishedAt, targetAt)
    }

    /// Elapsed share of the publish → reset span. 0 at publish, 1 at reset.
    func officialCountdownElapsedFraction(now: Date = Date()) -> Double? {
        guard let span = officialCountdownProgressSpan() else { return nil }
        let duration = span.targetAt.timeIntervalSince(span.publishedAt)
        guard duration > 0 else { return nil }
        return min(1, max(0, now.timeIntervalSince(span.publishedAt) / duration))
    }

    /// Remaining fill attached to the left (reset) endpoint. 1 at publish, 0 at
    /// reset; elapsed time is the unfilled right side.
    func officialCountdownRemainingFraction(now: Date = Date()) -> Double? {
        guard let elapsed = officialCountdownElapsedFraction(now: now) else { return nil }
        return min(1, max(0, 1 - elapsed))
    }

    func officialHintText(language: AppLanguage = .selected) -> String? {
        guard officialSignal != nil else { return nil }
        if isOfficialResetConfirmed {
            return tr(.keyCodexBankedResetOfficialHintConfirmed, language: language)
        }
        if officialCountdownProgressSpan() != nil {
            return nil
        }
        if let signal = officialSignal {
            switch signal.windowKind {
            case .deadline:
                return tr(.keyCodexBankedResetOfficialHintDeadline, language: language)
            case .range:
                return tr(.keyCodexBankedResetOfficialHintWindow, language: language)
            case nil:
                break
            }
        }
        if officialSignal?.targetAt != nil {
            return tr(.keyCodexBankedResetOfficialHintTime, language: language)
        }
        return tr(.keyCodexBankedResetOfficialHintNoTime, language: language)
    }

    func menuPrimaryDisplayText(
        language: AppLanguage = .selected,
        now: Date = Date()
    ) -> String {
        if isOfficialResetConfirmed {
            return tr(.keyCodexBankedResetOfficialResetConfirmed, language: language)
        }
        switch menuProbabilityPresentation {
        case .ordinary(let probability):
            return probability.displayText
        case .strongSignal:
            if let seconds = remainingCountdownSeconds(now: now) {
                return CodexResetOfficialCountdownFormatting.displayText(seconds: seconds)
            }
            if case .percent(let value) = officialSignal?.probability {
                return CodexResetProbability.percent(value).displayText
            }
            return tr(.keyCodexBankedResetHighProbability, language: language)
        }
    }

    func markingCached() -> CodexResetForecast {
        var copy = self
        copy.isCached = true
        return copy
    }

    func applyingOfficialResetObservation(
        _ state: CodexResetObservationState
    ) -> CodexResetForecast {
        var copy = self
        copy.officialResetObservation = state
        return copy
    }

    func markingFresh() -> CodexResetForecast {
        var copy = self
        copy.isCached = false
        return copy
    }

    static func demo(updatedAt: Date) -> CodexResetForecast {
        CodexResetForecast(
            probability24h: .percent(24),
            probability48h: .percent(42),
            confidence: .low,
            updatedAt: updatedAt,
            isCached: false
        )
    }
}

struct OfficialQuotaMenuPresentation: Equatable {
    let windows: [OfficialQuotaWindow]
    let lunaReserve: LunaReserveQuota?
    /// Number of presented standard rows above Luna Reserve in the
    /// top-to-bottom menu order. The source index is resolved before any
    /// exhausted rows are hidden so a hidden quota can still anchor Reserve.
    let lunaReserveInsertionIndex: Int?
    /// Available unexpired Codex banked reset cards. Nil when count is 0
    /// or the official snapshot did not carry a usable list.
    let bankedReset: CodexBankedReset?
    /// Public 24h/48h reset forecast for the banked-reset summary.
    /// Ignored when `bankedReset` is nil.
    let resetForecast: CodexResetForecast

    init(
        windows: [OfficialQuotaWindow],
        lunaReserve: LunaReserveQuota?,
        lunaReserveInsertionIndex: Int?,
        bankedReset: CodexBankedReset?,
        resetForecast: CodexResetForecast = .unavailable
    ) {
        self.windows = windows
        self.lunaReserve = lunaReserve
        self.lunaReserveInsertionIndex = lunaReserveInsertionIndex
        self.bankedReset = bankedReset
        self.resetForecast = resetForecast
    }
}

enum OfficialQuotaResetFormatter {
    /// Format a valid future reset timestamp in the user's local calendar and
    /// time zone. The `j` template field delegates 12/24-hour preference to
    /// Foundation's locale data, while the date template is only used after a
    /// local-calendar day boundary.
    static func string(
        for resetAt: Date?,
        relativeTo now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        localizedString(
            for: resetAt,
            relativeTo: now,
            calendar: calendar,
            locale: locale,
            timeZone: timeZone,
            includeDate: nil
        )
    }

    /// Banked-reset expiry always includes the local calendar date so a
    /// compact `10/04 09:32`-style line fits the menu. Same-day quota windows
    /// keep the shorter `jm` template.
    static func bankedResetString(
        for resetAt: Date?,
        relativeTo now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent,
        includeExpired: Bool = false
    ) -> String? {
        localizedString(
            for: resetAt,
            relativeTo: now,
            calendar: calendar,
            locale: locale,
            timeZone: timeZone,
            includeDate: true,
            includeExpired: includeExpired
        )
    }

    private static func localizedString(
        for resetAt: Date?,
        relativeTo now: Date,
        calendar: Calendar,
        locale: Locale,
        timeZone: TimeZone,
        includeDate: Bool?,
        includeExpired: Bool = false
    ) -> String? {
        guard let resetAt, includeExpired || resetAt > now else { return nil }

        var localizedCalendar = calendar
        localizedCalendar.locale = locale
        localizedCalendar.timeZone = timeZone
        let shouldIncludeDate = includeDate ?? !localizedCalendar.isDate(resetAt, inSameDayAs: now)
        let template = shouldIncludeDate ? "Mdjm" : "jm"

        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = localizedCalendar
        formatter.timeZone = timeZone
        formatter.setLocalizedDateFormatFromTemplate(template)
        let text = formatter.string(from: resetAt)
        return text.isEmpty ? nil : text
    }
}

enum CodexBankedResetFormatting {
    static let warningRemainingSeconds: TimeInterval = 86_400

    static func expiryText(
        for expiresAt: Date?,
        relativeTo now: Date,
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        guard let formatted = OfficialQuotaResetFormatter.bankedResetString(
            for: expiresAt,
            relativeTo: now,
            calendar: calendar,
            locale: locale,
            timeZone: timeZone,
            includeExpired: true
        ) else {
            return nil
        }
        return tr(expiresAt.map { $0 <= now } == true ? .keyCodexBankedResetExpiredValue : .keyCodexBankedResetExpiresValue, arguments: [formatted])
    }

    /// Earliest future card expiry, as `最近到期：10/5 07:30`. The argument is
    /// the same date-time used on a ticket, without that ticket's "到期" suffix.
    static func nearestExpiryText(
        cards: [CodexBankedResetCard],
        relativeTo now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        let earliest = cards.compactMap(\.expiresAt).filter { $0 > now }.min()
        guard let formatted = OfficialQuotaResetFormatter.bankedResetString(
            for: earliest,
            relativeTo: now,
            calendar: calendar,
            locale: locale,
            timeZone: timeZone
        ) else {
            return nil
        }
        return tr(.keyCodexBankedResetNearestExpiry, arguments: [formatted])
    }

    /// Gray line under the reset-card title: the nearest expiry, or a plain
    /// "none available" line when no card is left, so a 0-card row keeps the same
    /// title + subtitle shape as the quota rows above it.
    static func summarySubtitleText(
        cards: [CodexBankedResetCard],
        relativeTo now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        if cards.isEmpty { return tr(.keyCodexBankedResetNoneAvailable) }
        return nearestExpiryText(cards: cards, relativeTo: now, calendar: calendar, locale: locale, timeZone: timeZone)
    }

    static func remaining(
        until expiresAt: Date?,
        now: Date
    ) -> (text: String, isWarning: Bool)? {
        guard let expiresAt else { return nil }
        let interval = expiresAt.timeIntervalSince(now)
        guard interval > 0 else { return nil }
        let seconds = Int(interval.rounded(.down))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3_600
        let minutes = (seconds % 3_600) / 60
        let isWarning = interval < warningRemainingSeconds
        let text: String
        if days > 0, hours > 0 {
            text = tr(
                days == 1 ? .keyCodexBankedResetRemainingDayHours : .keyCodexBankedResetRemainingDaysHours,
                arguments: ["\(days)", "\(hours)"]
            )
        } else if days > 0 {
            text = tr(days == 1 ? .keyCodexBankedResetRemainingDay : .keyCodexBankedResetRemainingDays, arguments: ["\(days)"])
        } else if hours > 0 {
            text = tr(.keyCodexBankedResetRemainingHours, arguments: ["\(hours)"])
        } else {
            text = tr(
                .keyCodexBankedResetRemainingMinutes,
                arguments: ["\(max(1, minutes))"]
            )
        }
        return (text, isWarning)
    }
}

/// Exact cents from one accepted ledger observation; presentation never infers a baseline.
struct BalanceProgressContext: Equatable {
    let baselineCents: Int
    let lastCents: Int
    let peakCents: Int?
    let baselineObservedAt: Date?

    var consumedCents: Int { max(0, baselineCents - lastCents) }
    var referenceCents: Int { peakCents ?? baselineCents }
}

/// A locally observed net balance increase, not a provider payment receipt.
struct BalanceRecharge: Codable, Equatable {
    let amountCents: Int
    let observedAt: Date

    func dateText(now: Date = Date(), timeZone: TimeZone, includesTime: Bool = false) -> String {
        Self.dateText(for: observedAt, now: now, timeZone: timeZone, includesTime: includesTime)
    }

    static func dateText(for date: Date, now: Date = Date(), timeZone: TimeZone, includesTime: Bool = false) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        if includesTime { formatter.dateFormat = "yyyy/MM/dd, HH:mm:ss zzz" }
        else if calendar.component(.year, from: date) == calendar.component(.year, from: now) { formatter.dateFormat = "MM/dd" }
        else { formatter.dateFormat = "yyyy/MM/dd" }
        return formatter.string(from: date)
    }

    static func clockText(for date: Date, timeZone: TimeZone) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: date)
    }
}

/// Recovery offered by a provider failure card.
enum FailureRecovery: Equatable {
    /// Default: open the official usage page.
    case openUsagePage
    /// Claude Code is signed out or its token was rejected: copy the `claude` command.
    case copySignInCommand
    /// Nothing the card can do (for example the keychain prompt must be allowed); no button.
    case none
    /// The Claude egress guard blocked or turned off official requests: open its settings.
    case openEgressGuardSettings
}

struct Snapshot: Equatable {
    enum Kind: Equatable { case placeholder, official, balance, error }
    let kind: Kind
    private(set) var provider: String
    let amount: Double?
    let unit: String?
    let date: Date?
    let message: String?
    let websiteURL: URL?
    let balanceProgressPercentage: Double?
    var balanceRecharge: BalanceRecharge? = nil
    var balanceProgressContext: BalanceProgressContext? = nil
    /// A cold aggregated wallet should show this error before a transient failure.
    var isBalanceConfigurationError = false
    /// Set when the last successful official data is kept on screen because
    /// the latest request failed (for example HTTP 429); the reason is shown
    /// on the refresh time instead of replacing the card with an error.
    var staleReason: String? = nil
    /// Absolute deadline for an official 429. Format it with the current display zone, not at fetch time.
    var officialRetryAt: Date? = nil
    /// Status-slot state for Claude official quota (refreshing, failed,
    /// reset pending, ...); nil for every other source, which keeps the
    /// plain refresh-time label.
    var quotaStatus: StatusSlotState? = nil
    /// Which recovery button a failure card offers.
    var failureRecovery: FailureRecovery = .openUsagePage
    /// The official client a failure belongs to (error card or kept stale data); selects the
    /// failure view's copied command and usage page. Claude error cards without it still
    /// show the failure view through `quotaStatus`.
    var failureClient: AssistantClient? = nil
    /// Short account-row status that replaces the cached email after an official login
    /// failure (Codex token expired or signed out, Issue #674).
    var accountUnavailableReason: OpenAIAccountPresentation.UnavailableReason? = nil
    /// Claude official requests are turned off by the egress guard (Issue #686): the card
    /// explains it, but the menu bar shows a neutral dash instead of the "!" failure mark.
    var officialSourceDisabled = false
    private var isOfficialQuotaError = false
    /// Opaque identity of the account this official quota belongs to, so
    /// notification progress and stored samples never cross accounts.
    var notificationAccountScope: String? = nil
    var notificationContext = SnapshotNotificationContext()
    let officialQuotaWindows: [OfficialQuotaWindow]
    let quotaPredictionContexts: [QuotaPredictionContext]
    let quotaPredictionAccountKey: String?
    let lunaReserve: LunaReserveQuota?
    var bankedReset: CodexBankedReset?
    var resetForecast: CodexResetForecast
    /// Plan reported by the Codex usage response; preferred over the token claim
    /// for the subscription badge because it reflects a lapsed subscription.
    var codexPlanType: String? = nil
    /// The window selected for the compact/menu-bar presentation. The full
    /// quota card keeps all source windows, so this marker prevents the
    /// selected row's exact reset timestamp from being replaced by the
    /// representative (weekly) window when shared snapshot properties render.
    let selectedOfficialQuotaWindowKind: OfficialQuotaWindow.Kind?
    /// True only for the derived compact presentation used while the official
    /// service reports a usable Luna Reserve quota. The source snapshot and
    /// the expanded Dashboard card remain unchanged.
    let menuBarUsesLunaReserve: Bool

    init(
        kind: Kind,
        provider: String,
        amount: Double?,
        unit: String?,
        date: Date?,
        message: String?,
        websiteURL: URL?,
        balanceProgressPercentage: Double?,
        officialQuotaWindows: [OfficialQuotaWindow],
        selectedOfficialQuotaWindowKind: OfficialQuotaWindow.Kind? = nil,
        lunaReserve: LunaReserveQuota? = nil,
        bankedReset: CodexBankedReset? = nil,
        resetForecast: CodexResetForecast = .unavailable,
        menuBarUsesLunaReserve: Bool = false,
        quotaPredictionContexts: [QuotaPredictionContext] = [],
        quotaPredictionAccountKey: String? = nil
    ) {
        self.kind = kind
        self.provider = provider
        self.amount = amount
        self.unit = unit
        self.date = date
        self.message = message
        self.websiteURL = websiteURL
        self.balanceProgressPercentage = balanceProgressPercentage
        self.officialQuotaWindows = officialQuotaWindows
        self.quotaPredictionContexts = quotaPredictionContexts
        self.quotaPredictionAccountKey = quotaPredictionAccountKey
        self.selectedOfficialQuotaWindowKind = selectedOfficialQuotaWindowKind
        self.lunaReserve = lunaReserve
        self.bankedReset = bankedReset
        self.resetForecast = resetForecast
        self.menuBarUsesLunaReserve = menuBarUsesLunaReserve
    }

    func namedProvider(_ name: String) -> Snapshot {
        var copy = self
        copy.provider = name
        return copy
    }

    static let placeholder = loadingProvider("")

    static func loadingProvider(_ provider: String) -> Snapshot {
        Snapshot(
            kind: .placeholder,
            provider: provider,
            amount: nil,
            unit: nil,
            date: nil,
            message: nil,
            websiteURL: nil,
            balanceProgressPercentage: nil,
            officialQuotaWindows: []
        )
    }

    static func official(
        _ provider: String,
        _ remaining: Double,
        _ lane: String,
        _ reset: String?,
        _ date: Date,
        windows: [OfficialQuotaWindow] = [],
        lunaReserve: LunaReserveQuota? = nil,
        bankedReset: CodexBankedReset? = nil,
        resetForecast: CodexResetForecast = .unavailable,
        quotaPredictionContexts: [QuotaPredictionContext] = [],
        quotaPredictionAccountKey: String? = nil,
        codexPlanType: String? = nil
    ) -> Snapshot {
        let fallbackWindows = windows.isEmpty
            ? [OfficialQuotaWindow(
                kind: .other,
                remaining: remaining,
                label: lane,
                daysText: lane,
                reset: reset,
                durationSeconds: nil
            )]
            : windows
        let resolvedWindows = fallbackWindows.sorted {
            if $0.kind.sortOrder != $1.kind.sortOrder {
                return $0.kind.sortOrder < $1.kind.sortOrder
            }
            return ($0.durationSeconds ?? 0) > ($1.durationSeconds ?? 0)
        }
        let representative = resolvedWindows.first(where: { $0.kind == .sevenDay })
            ?? resolvedWindows.first(where: { $0.kind == .fiveHour })
            ?? resolvedWindows[0]
        var snapshot = Snapshot(
            kind: .official,
            provider: provider,
            amount: representative.remaining,
            unit: representative.label,
            date: date,
            message: representative.reset,
            websiteURL: nil,
            balanceProgressPercentage: nil,
            officialQuotaWindows: resolvedWindows,
            lunaReserve: lunaReserve,
            bankedReset: bankedReset,
            resetForecast: resetForecast,
            quotaPredictionContexts: quotaPredictionContexts,
            quotaPredictionAccountKey: quotaPredictionAccountKey
        )
        snapshot.codexPlanType = codexPlanType
        return snapshot
    }

    static func balance(
        _ provider: String,
        _ amount: Double,
        _ unit: String,
        _ websiteURL: URL?,
        _ date: Date,
        progressPercentage: Double? = nil,
        recharge: BalanceRecharge? = nil,
        progressContext: BalanceProgressContext? = nil,
        bankedReset: CodexBankedReset? = nil,
        resetForecast: CodexResetForecast = .unavailable
    ) -> Snapshot {
        var snapshot = Snapshot(
            kind: .balance,
            provider: provider,
            amount: amount,
            unit: unit,
            date: date,
            message: nil,
            websiteURL: websiteURL,
            balanceProgressPercentage: progressPercentage,
            officialQuotaWindows: []
        )
        snapshot.balanceRecharge = recharge
        snapshot.balanceProgressContext = progressContext
        snapshot.bankedReset = bankedReset
        snapshot.resetForecast = resetForecast
        return snapshot
    }

    // The balance baseline is also the display start for “last top-up”.
    // Keep the actual observed recharge event separate in the ledger.
    var balanceConsumptionStartDate: Date? { balanceProgressContext?.baselineObservedAt }

    var balanceDisplayConsumedCents: Int? {
        guard balanceConsumptionStartDate != nil, let context = balanceProgressContext else { return nil }
        return max(0, context.referenceCents - context.lastCents)
    }

    func balanceSubtitle(now: Date = Date(), timeZone: TimeZone) -> String {
        if let used = balanceDisplayConsumedCents {
            return tr(.keyBalanceUsedSinceRecharge, arguments: [tr(.keyBalanceLastRecharge), balanceMoney(cents: used)])
        }
        if let recharge = balanceRecharge {
            return tr(.keyBalanceRechargeLabel) + " +" + balanceMoney(cents: recharge.amountCents)
                + " · " + recharge.dateText(now: now, timeZone: timeZone)
        }
        guard let context = balanceProgressContext else { return tr(.keyBalanceRechargeNotRecorded) }
        let used = balanceMoney(cents: context.consumedCents)
        return context.consumedCents > 0 ? tr(.keyBalanceUsed, arguments: [used]) : tr(.keyBalanceRechargeNotRecorded)
    }

    /// Every subtitle this balance card can show at its current amount scale. The card sizes its
    /// subtitle row for the widest, so it keeps its height as the subtitle changes (Issue #710).
    func balanceSubtitleLayoutSamples(now: Date = Date(), timeZone: TimeZone) -> [String] {
        let money = balanceMoney(cents: Int(((amount ?? 0) * 100).rounded()))
        let day = BalanceRecharge.dateText(for: date ?? now, now: now, timeZone: timeZone)
        return [
            balanceSubtitle(now: now, timeZone: timeZone),
            tr(.keyBalanceUsedSinceRecharge, arguments: [tr(.keyBalanceLastRecharge), money]),
            tr(.keyBalanceUsed, arguments: [money]),
            tr(.keyBalanceRechargeLabel) + " +" + money + " · " + day,
            tr(.keyBalanceRechargeNotRecorded),
        ]
    }

    func balanceProgressTooltip(now: Date = Date(), timeZone: TimeZone) -> String {
        guard let context = balanceProgressContext, context.referenceCents > 0,
              let percentage = balanceProgressPercentage, percentage.isFinite else {
            return tr(.keyBalanceReferenceUnavailable)
        }
        let amount = balanceMoney(cents: context.referenceCents)
        let percent = "\(Int(min(100, max(0, percentage)).rounded()))%"
        if let date = context.baselineObservedAt ?? balanceRecharge?.observedAt {
            return tr(.keyBalanceReferenceOn, arguments: [BalanceRecharge.dateText(for: date, now: now, timeZone: timeZone), amount, percent])
        }
        return tr(.keyBalanceReference, arguments: [amount, percent])
    }

    private func balanceMoney(cents: Int) -> String {
        Snapshot.balance("", Double(cents) / 100, unit ?? "", nil, date ?? .distantPast).overviewLargeAmount
    }

    static func error(_ message: String) -> Snapshot {
        Snapshot(
            kind: .error,
            provider: "",
            amount: nil,
            unit: nil,
            date: nil,
            message: message,
            websiteURL: nil,
            balanceProgressPercentage: nil,
            officialQuotaWindows: []
        )
    }

    static func providerError(_ provider: String, reason: String, cachedBalance: Snapshot?) -> Snapshot {
        let cached = cachedBalance?.kind == .balance ? cachedBalance : nil
        var snapshot = Snapshot(
            kind: .error,
            provider: provider,
            amount: cached?.amount,
            unit: cached?.unit,
            date: cached?.date,
            message: reason,
            websiteURL: cached?.websiteURL,
            balanceProgressPercentage: cached?.balanceProgressPercentage,
            officialQuotaWindows: []
        )
        snapshot.balanceRecharge = cached?.balanceRecharge
        snapshot.balanceProgressContext = cached?.balanceProgressContext
        snapshot.bankedReset = cached?.bankedReset
        snapshot.resetForecast = cached?.resetForecast ?? .unavailable
        return snapshot
    }

    static func officialQuotaError(_ provider: String, reason: String) -> Snapshot {
        var snapshot = providerError(provider, reason: reason, cachedBalance: nil)
        snapshot.isOfficialQuotaError = true
        return snapshot
    }

    /// Only recognized Codex windows participate in the expanded menu card.
    /// Unknown/legacy windows remain available through the normal single-row
    /// snapshot presentation instead of being mistaken for a 5-hour or 7-day
    /// quota.
    var officialQuotaWindowsForMenu: [OfficialQuotaWindow] {
        let recognized = officialQuotaWindows.filter { $0.kind != .other }
        return recognized.isEmpty ? Array(officialQuotaWindows.prefix(1)) : recognized
    }

    /// Resolve quota and reset-card rows shown in the status menu. This keeps
    /// menu-only visibility preferences out of the snapshot and never changes
    /// the source windows used by the Dashboard provider page.
    func officialQuotaMenuPresentation(
        lunaReserveDisplayMode: LunaReserveDisplayMode,
        hideExhaustedQuota: Bool,
        showsEmptyBankedReset: Bool = true
    ) -> OfficialQuotaMenuPresentation {
        guard kind == .official || kind == .balance else {
            return OfficialQuotaMenuPresentation(
                windows: [],
                lunaReserve: nil,
                lunaReserveInsertionIndex: nil,
                bankedReset: nil
            )
        }

        let isOfficial = kind == .official
        let windows = isOfficial ? officialQuotaWindowsForMenu : []
        let displayMode = isOfficial && LunaReserveUserFacing.isCurrentlyEnabled
            ? lunaReserveDisplayMode
            : .disabled
        let hideExhausted = isOfficial && LunaReserveUserFacing.isCurrentlyEnabled && hideExhaustedQuota
        let hasExhaustedQuota = windows.contains {
            $0.kind != .other && $0.remaining <= 0
        }
        let shouldShowLunaReserve: Bool
        switch displayMode {
        case .disabled:
            shouldShowLunaReserve = false
        case .whenQuotaExhausted:
            shouldShowLunaReserve = hasExhaustedQuota && lunaReserve != nil
        case .always:
            shouldShowLunaReserve = lunaReserve != nil
        }

        let sourceInsertionIndex: Int? = {
            guard shouldShowLunaReserve else { return nil }

            let defaultInsertionIndex = windows.firstIndex(where: { $0.kind == .fiveHour })
                .map { $0 + 1 }
                ?? 0
            switch displayMode {
            case .disabled:
                return nil
            case .whenQuotaExhausted:
                // Preserve the existing threshold-mode placement: after the
                // 5-hour row when present, otherwise above the first row.
                return defaultInsertionIndex
            case .always:
                // `windows` already follows the existing five-hour, seven-day
                // priority order. The first exhausted recognized row is the
                // deterministic tie-break when both windows are exhausted.
                return windows.firstIndex(where: {
                    $0.kind != .other && $0.remaining <= 0
                }).map { $0 + 1 } ?? defaultInsertionIndex
            }
        }()
        let shouldHideExhaustedQuota = shouldShowLunaReserve
            && hideExhausted
            && displayMode != .disabled
        let indexedWindows = Array(windows.enumerated())
        let presentedWindows = indexedWindows.compactMap { indexedWindow in
            shouldHideExhaustedQuota && indexedWindow.element.remaining <= 0
                ? nil
                : indexedWindow.element
        }
        let presentedInsertionIndex = sourceInsertionIndex.map { sourceIndex in
            indexedWindows.filter {
                $0.offset < sourceIndex
                    && (!shouldHideExhaustedQuota || $0.element.remaining > 0)
            }.count
        }
        let presentedBankedReset: CodexBankedReset? = {
            guard let bankedReset,
                  bankedReset.availableCount >= bankedReset.cards.count,
                  bankedReset.cards.allSatisfy({ $0.resetCount > 0 }),
                  showsEmptyBankedReset || bankedReset.availableCount > 0 else {
                return nil
            }
            return bankedReset
        }()
        return OfficialQuotaMenuPresentation(
            windows: presentedWindows,
            lunaReserve: shouldShowLunaReserve ? lunaReserve : nil,
            lunaReserveInsertionIndex: presentedInsertionIndex,
            bankedReset: presentedBankedReset,
            resetForecast: resetForecast
        )
    }

    /// Resolve only the compact/menu-bar presentation from the real quota
    /// windows carried by this snapshot. The expanded card continues to use
    /// `officialQuotaWindows` directly, so choosing a window never duplicates,
    /// rewrites, or hides the source data.
    func menuBarSnapshot(
        preferredQuotaWindow: OfficialQuotaWindowPreference,
        automaticallyUseLunaReserve: Bool = false
    ) -> Snapshot {
        guard kind == .official else { return self }

        let recognized = officialQuotaWindows.filter { $0.kind != .other }
        let selectedSnapshot: Snapshot
        switch OfficialQuotaWindowResolver.resolve(
            officialQuotaWindows,
            preference: preferredQuotaWindow
        ) {
        case .selected(let selected):
            selectedSnapshot = replacingOfficialWindow(selected)
        case .legacy:
            selectedSnapshot = self
        }
        // The setting only permits the automatic takeover. Codex enters
        // Reserve after an identified original quota is exhausted; it must
        // not be inferred merely from the setting or Reserve data being
        // present. Keep this check generic across 5-hour and 7-day windows so
        // plans that expose only one official window work without binding the
        // takeover to the currently selected primary window.
        let originalQuotaIsExhausted = recognized.contains { $0.remaining <= 0 }
        guard LunaReserveUserFacing.isCurrentlyEnabled,
              automaticallyUseLunaReserve,
              originalQuotaIsExhausted,
              let lunaReserve,
              lunaReserve.status == .available,
              lunaReserve.remaining != nil else {
            return selectedSnapshot
        }
        return selectedSnapshot.replacingMenuBarWithLunaReserve()
    }

    private func replacingOfficialWindow(_ window: OfficialQuotaWindow) -> Snapshot {
        Snapshot(
            kind: kind,
            provider: provider,
            amount: window.remaining,
            unit: window.label,
            date: date,
            message: window.reset,
            websiteURL: websiteURL,
            balanceProgressPercentage: balanceProgressPercentage,
            officialQuotaWindows: officialQuotaWindows,
            selectedOfficialQuotaWindowKind: window.kind,
            lunaReserve: lunaReserve,
            bankedReset: bankedReset,
            resetForecast: resetForecast,
            menuBarUsesLunaReserve: false,
            quotaPredictionContexts: quotaPredictionContexts,
            quotaPredictionAccountKey: quotaPredictionAccountKey
        )
    }

    private func replacingMenuBarWithLunaReserve() -> Snapshot {
        guard kind == .official,
              let lunaReserve,
              lunaReserve.status == .available,
              let remaining = lunaReserve.remaining else {
            return self
        }
        return Snapshot(
            kind: kind,
            provider: provider,
            amount: remaining,
            unit: tr(.keyLunaReserveTitle),
            date: date,
            message: lunaReserve.reset,
            websiteURL: websiteURL,
            balanceProgressPercentage: balanceProgressPercentage,
            officialQuotaWindows: officialQuotaWindows,
            selectedOfficialQuotaWindowKind: selectedOfficialQuotaWindowKind,
            lunaReserve: lunaReserve,
            bankedReset: bankedReset,
            resetForecast: resetForecast,
            menuBarUsesLunaReserve: true,
            quotaPredictionContexts: quotaPredictionContexts,
            quotaPredictionAccountKey: quotaPredictionAccountKey
        )
    }

    var menuBarTitle: String {
        switch kind {
        case .placeholder: return " …"
        case .official: return " \(Int(amount ?? 0))%\(menuBarUsesLunaReserve ? " 🌙" : "")"
        case .balance: return " \(format(amount ?? 0, unit ?? "USD"))"
        case .error: return officialSourceDisabled ? " –" : " !"
        }
    }

    var menuBarPrimary: String { menuBarPrimary(valueMode: .remaining) }

    func menuBarPrimary(valueMode: MenuBarQuotaValueMode) -> String {
        switch kind {
        case .placeholder: return "…"
        case .official:
            let percentage = Int(valueMode.displayPercentage(remaining: amount ?? 0))
            return "\(percentage)%\(menuBarUsesLunaReserve ? " 🌙" : "")"
        case .balance: return format(amount ?? 0, unit ?? "USD")
        case .error: return officialSourceDisabled ? "–" : "!"
        }
    }

    var menuBarSecondary: String {
        menuBarSecondary(displayMode: .defaultValue)
    }

    func menuBarSecondary(
        displayMode: OfficialQuotaResetDisplayMode,
        lunaReserveResetTimeMode: LunaReserveResetTimeMode = .defaultValue,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String {
        guard kind == .official else { return "" }
        let reset: String?
        if menuBarUsesLunaReserve && lunaReserveResetTimeMode == .lunaReserve {
            reset = lunaReserve?.resetDisplayText(
                displayMode: displayMode,
                now: now,
                calendar: calendar,
                locale: locale,
                timeZone: timeZone
            )
        } else {
            reset = officialResetDisplayValue(
                displayMode: displayMode,
                now: now,
                calendar: calendar,
                locale: locale,
                timeZone: timeZone
            )
        }
        return reset ?? "—"
    }

    var menuBarToolTip: String { menuBarToolTip(timeZone: .autoupdatingCurrent) }

    func menuBarToolTip(timeZone: TimeZone) -> String {
        if kind == .error {
            let reason = officialRetryReason(timeZone: timeZone) ?? detail(timeZone: timeZone)
            let failure = isOfficialQuotaError
                ? tr(.keySnapshotFailedToLoadQuotaReason, arguments: [reason])
                : reason
            return tr(.keySnapshotValueValue, arguments: [overviewProvider, failure])
        }
        guard kind == .official else { return title }
        let reset = String(describing: officialResetDisplayValue(timeZone: timeZone) ?? tr(.keyLocalizationUnknown))
        guard LunaReserveUserFacing.isCurrentlyEnabled, let lunaReserve else {
            return tr(.keySnapshotValueResetValue, arguments: [String(describing: title), reset])
        }
        return tr(
            .keySnapshotValueValue,
            arguments: [
                tr(.keySnapshotValueResetValue, arguments: [String(describing: title), reset]),
                lunaReserve.summary(timeZone: timeZone)
            ]
        )
    }

    var overviewProvider: String {
        switch kind {
        case .official, .balance: return provider
        case .placeholder, .error: return provider.isEmpty ? "CC Switch" : provider
        }
    }

    func officialRetryReason(timeZone: TimeZone, language: AppLanguage = .selected) -> String? {
        guard let officialRetryAt else { return nil }
        let time = AppDisplayTime.formatter(timeZone: timeZone, dateFormat: "HH:mm").string(from: officialRetryAt)
        return tr(.keyProviderRefreshCoordinatorOfficialRateLimitedUntil, arguments: [time], language: language)
    }

    func displayedStaleReason(timeZone: TimeZone) -> String? {
        guard let staleReason else { return nil }
        return officialRetryReason(timeZone: timeZone) ?? staleReason
    }

    func overviewReset(refreshDate: Date?, formatter: DateFormatter) -> String {
        switch kind {
        case .official:
            return tr(.keySnapshotResetValue, arguments: [String(describing: officialResetDisplayValue(timeZone: formatter.timeZone) ?? tr(.keyLocalizationUnknown))])
        case .balance:
            return tr(.keySnapshotLastRefreshedValue, arguments: [String(describing: formatter.string(from: refreshDate ?? date ?? Date()))])
        case .placeholder:
            return tr(.keySnapshotLoadingTheCurrentProvider)
        case .error:
            return officialRetryReason(timeZone: formatter.timeZone) ?? message ?? tr(.keySnapshotFailedToLoadBalance)
        }
    }

    var overviewQuotaTitle: String {
        switch kind {
        case .official: return tr(.keySnapshotAvailableQuota)
        case .balance: return tr(.keySnapshotAvailableBalance)
        case .placeholder, .error: return tr(.keySnapshotBalanceStatus)
        }
    }

    var overviewQuotaDetail: String {
        switch kind {
        case .official: return unit ?? tr(.keySnapshot7DayQuota)
        case .balance: return tr(.keySnapshotRemainingBalance)
        case .placeholder: return tr(.keySnapshotWaitingToRefresh)
        case .error: return tr(.keySnapshotLoadFailed)
        }
    }

    var overviewLargeAmount: String {
        switch kind {
        case .official: return "\(Int(amount ?? 0))%"
        case .balance: return format(amount ?? 0, unit ?? "USD")
        case .placeholder: return "—"
        case .error:
            guard let amount, let unit else { return "—" }
            return format(amount, unit)
        }
    }

    var hasCachedBalance: Bool {
        kind == .error && amount != nil && unit != nil && date != nil
    }

    /// Issue #710: a balance error that kept the last balance is shown as that balance card,
    /// with the failure as its stale reason (orange time, red subtitle). Official failures keep
    /// their own error card.
    var keptBalanceSnapshot: Snapshot? {
        guard hasCachedBalance, quotaStatus == nil, failureClient == nil,
              let amount, let unit, let date else { return nil }
        var kept = Snapshot.balance(provider, amount, unit, websiteURL, date,
            progressPercentage: balanceProgressPercentage, recharge: balanceRecharge,
            progressContext: balanceProgressContext, bankedReset: bankedReset,
            resetForecast: resetForecast)
        kept.staleReason = message
        return kept
    }

    var progressPercentage: Double? {
        switch kind {
        case .official: return amount
        case .balance: return balanceProgressPercentage
        case .placeholder, .error: return nil
        }
    }

    var title: String {
        switch kind {
        case .placeholder:
            return tr(.keySnapshotLoadingCcSwitch)
        case .official:
            return tr(.keySnapshotValueRemainingValueValue, arguments: [String(describing: provider), String(describing: Int(amount ?? 0)), String(describing: unit ?? tr(.keyLocalizationQuota))])
        case .balance:
            return tr(.keySnapshotValueRemainingValue, arguments: [String(describing: provider), String(describing: format(amount ?? 0, unit ?? "USD"))])
        case .error:
            return tr(.keySnapshotFailedToLoadBalance2)
        }
    }

    var compactQuotaTitle: String {
        switch kind {
        case .official:
            return tr(.keySnapshotValueRemainingValue2, arguments: [String(describing: unit ?? tr(.keyLocalizationQuota)), String(describing: Int(amount ?? 0))])
        default:
            return title
        }
    }

    var compactResetTitle: String {
        switch kind {
        case .official:
            return tr(.keySnapshotResetValue2, arguments: [String(describing: officialResetDisplayValue() ?? tr(.keyLocalizationWaitingForQuotaData))])
        default:
            return ""
        }
    }

    var detail: String { detail(timeZone: .autoupdatingCurrent) }

    func detail(timeZone: TimeZone) -> String {
        switch kind {
        case .balance:
            return tr(.keySnapshotUpdatedValueFollowsCcSwitchAutomatically, arguments: [String(describing: date.map { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: timeZone)) } ?? tr(.keyLocalizationJustNow))])
        case .official:
            let resetText = officialResetDisplayValue(timeZone: timeZone).map {
                tr(.keySnapshotResetValue3, arguments: [String(describing: $0)])
            } ?? ""
            return tr(.keySnapshotOfficialQuotaUpdatesEveryMinutevalue, arguments: [String(describing: resetText)])
        case .error: return message ?? tr(.keySnapshotUnknownError)
        case .placeholder: return tr(.keySnapshotWaitingForCcSwitchStatus)
        }
    }

    func officialResetDisplayValue(
        displayMode: OfficialQuotaResetDisplayMode = .both,
        now: Date = Date(),
        calendar: Calendar = .autoupdatingCurrent,
        locale: Locale = .autoupdatingCurrent,
        timeZone: TimeZone = .autoupdatingCurrent
    ) -> String? {
        guard kind == .official else { return nil }
        let representative = selectedOfficialQuotaWindowKind.flatMap { selectedKind in
            officialQuotaWindows.first(where: { $0.kind == selectedKind })
        }
            ?? officialQuotaWindows.first(where: { $0.kind == .sevenDay })
            ?? officialQuotaWindows.first(where: { $0.kind == .fiveHour })
            ?? officialQuotaWindows.first
        return representative?.resetDisplayText(
            displayMode: displayMode,
            now: now,
            calendar: calendar,
            locale: locale,
            timeZone: timeZone
        ) ?? message
    }

    private func format(_ amount: Double, _ unit: String) -> String {
        let number = amount.formatted(.number.precision(.fractionLength(2)))
        switch unit.uppercased() {
        case "USD":
            return "$\(number)"
        case "CNY", "CNH", "RMB":
            return "¥\(number)"
        default:
            return "\(number) \(unit)"
        }
    }
}
