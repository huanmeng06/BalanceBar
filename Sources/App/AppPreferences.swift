import Foundation

enum QuotaProgressColor: String, CaseIterable, Codable, Hashable {
    case red, orange, yellow, green
}

struct QuotaProgressColorConfiguration: Equatable {
    static let step = 5
    static let `default` = Self(enabledColors: Set(QuotaProgressColor.allCases), redUpperBound: 10, orangeUpperBound: 25, yellowUpperBound: 50)
    var enabledColors: Set<QuotaProgressColor>
    var redUpperBound: Int
    var orangeUpperBound: Int
    var yellowUpperBound: Int
    /// Reminder lines use the whole scale, and a line at 0 is off. Progress
    /// colors keep every enabled segment visible instead.
    var allowsEmptySegments = false

    init(enabledColors: Set<QuotaProgressColor>, redUpperBound: Int, orangeUpperBound: Int, yellowUpperBound: Int) {
        self.enabledColors = enabledColors
        self.redUpperBound = redUpperBound
        self.orangeUpperBound = orangeUpperBound
        self.yellowUpperBound = yellowUpperBound
    }

    var enabledColorsInOrder: [QuotaProgressColor] { QuotaProgressColor.allCases.filter(enabledColors.contains) }
    var thumbCount: Int { max(0, enabledColors.count - 1) }
    func boundary(after color: QuotaProgressColor) -> Int? {
        switch color { case .red: redUpperBound; case .orange: orangeUpperBound; case .yellow: yellowUpperBound; case .green: nil }
    }
    func normalized() -> Self {
        var copy = self
        copy.enabledColors = enabledColors.intersection(Set(QuotaProgressColor.allCases))
        if copy.enabledColors.count < 2 { copy.enabledColors = Set(QuotaProgressColor.allCases) }
        let snap: (Int) -> Int = { min(100, max(0, Int((Double($0) / 5).rounded()) * 5)) }
        copy.redUpperBound = snap(redUpperBound); copy.orangeUpperBound = snap(orangeUpperBound); copy.yellowUpperBound = snap(yellowUpperBound)
        let active = copy.enabledColorsInOrder
        var previous = 0
        for (index, color) in active.dropLast().enumerated() {
            let following = active.count - index - (allowsEmptySegments ? 2 : 1)
            let maximum = 100 - following * Self.step
            let minimum = allowsEmptySegments && previous == 0 ? 0 : previous + Self.step
            let legal = min(maximum, max(minimum, copy.boundary(after: color) ?? maximum))
            switch color { case .red: copy.redUpperBound = legal; case .orange: copy.orangeUpperBound = legal; case .yellow: copy.yellowUpperBound = legal; case .green: break }
            previous = legal
        }
        return copy
    }
    func settingEnabled(_ color: QuotaProgressColor, to enabled: Bool) -> Self {
        var copy = self
        if enabled { copy.enabledColors.insert(color) } else if copy.enabledColors.count > 2 { copy.enabledColors.remove(color) }
        return copy.normalized()
    }
    /// Values one boundary may take while its neighbors stay where they are.
    func allowedRange(after color: QuotaProgressColor) -> ClosedRange<Int>? {
        let active = enabledColorsInOrder
        guard let index = active.firstIndex(of: color), index < active.count - 1 else { return nil }
        let previous = index == 0 ? 0 : boundary(after: active[index - 1]) ?? 0
        let lower = allowsEmptySegments && previous == 0 ? 0 : previous + Self.step
        let upper = index == active.count - 2
            ? (allowsEmptySegments ? 100 : 100 - Self.step)
            : (boundary(after: active[index + 1]) ?? 100) - Self.step
        return lower...max(lower, upper)
    }
    func settingBoundary(after color: QuotaProgressColor, to value: Int) -> Self {
        var copy = normalized()
        guard let range = copy.allowedRange(after: color) else { return copy }
        let snapped = min(range.upperBound, max(range.lowerBound, Int((Double(value) / 5).rounded()) * 5))
        switch color { case .red: copy.redUpperBound = snapped; case .orange: copy.orangeUpperBound = snapped; case .yellow: copy.yellowUpperBound = snapped; case .green: break }
        return copy.normalized()
    }
}

enum MenuBarQuotaValueMode: String, CaseIterable, Equatable {
    case remaining
    case used

    static let defaultValue: Self = .remaining

    func displayPercentage(remaining: Double) -> Double {
        self == .used ? 100 - min(100, max(0, remaining.rounded(.towardZero))) : remaining
    }
}

enum OfficialQuotaResetDisplayMode: String, CaseIterable, Equatable {
    case remaining
    case resetAt
    case both

    static let defaultValue: Self = .both
}

enum CodexBankedResetDisplayMode: String, CaseIterable, Equatable {
    case compact
    case detailed

    static let defaultValue: Self = .detailed
}

enum OfficialQuotaWindowPreference: String, CaseIterable, Equatable {
    case fiveHour
    case sevenDay

    static let defaultValue: Self = .fiveHour

    var kind: OfficialQuotaWindow.Kind {
        switch self {
        case .fiveHour: return .fiveHour
        case .sevenDay: return .sevenDay
        }
    }
}

enum LunaReserveDisplayMode: String, CaseIterable, Equatable {
    case disabled
    case whenQuotaExhausted
    case always

    static let defaultValue: Self = .always
}

enum LunaReserveResetTimeMode: String, CaseIterable, Equatable {
    case originalQuota
    case lunaReserve

    static let defaultValue: Self = .originalQuota
}

/// Internal gate for the user-facing Luna Reserve surfaces. Shipping builds
/// keep this false. Restore the feature by flipping `isEnabled`, not via a
/// user setting, hidden debug switch, or old UserDefaults keys.
enum LunaReserveUserFacing {
    static let isEnabled = false

    static var isCurrentlyEnabled: Bool {
        testOverride ?? isEnabled
    }

    /// Tests may temporarily restore the previous user-facing behavior.
    static var testOverride: Bool?
}

enum MenuBarIconDisplayMode: String, CaseIterable, Equatable {
    case alwaysVisible
    case onlyWhileRunning

    static let defaultValue: Self = .alwaysVisible
}

enum MenuBarRightClickAction: String, CaseIterable, Equatable {
    case matchLeftClick
    case openMainWindow
    case openAgent
    case openCCSwitch

    static let defaultValue: Self = .matchLeftClick
}

enum MenuBarIconDisplayDelay: String, CaseIterable, Equatable {
    case zeroSeconds
    case tenSeconds
    case thirtySeconds
    case oneMinute
    case twoMinutes
    case threeMinutes

    static let defaultValue: Self = .tenSeconds

    var duration: TimeInterval {
        switch self {
        case .zeroSeconds: return 0
        case .tenSeconds: return 10
        case .thirtySeconds: return 30
        case .oneMinute: return 60
        case .twoMinutes: return 120
        case .threeMinutes: return 180
        }
    }
}

/// The user-facing choice for Codex task-icon animation.  This is deliberately
/// separate from the renderer/backend enum so implementation changes never
/// become part of the persisted preferences contract.
enum MenuBarAnimationMode: String, CaseIterable, Equatable {
    case efficient
    case synchronized

    static let defaultValue: Self = .efficient

    /// Dropdown order is explicit so it does not depend on enum declaration
    /// order. Internal `rawValue` values stay `efficient` / `synchronized`.
    static let displayOrder: [Self] = [.synchronized, .efficient]
}

enum MenuBarFontSizePreset: String, CaseIterable, Equatable {
    case large
    case medium
    case small

    var primarySize: Double {
        switch self {
        case .large: return 13.0
        case .medium: return 11.7
        case .small: return 10.4
        }
    }

    var secondarySize: Double {
        switch self {
        case .large: return 10.0
        case .medium: return 9.0
        case .small: return 8.0
        }
    }

    var segmentIndex: Int {
        switch self {
        case .large: return 0
        case .medium: return 1
        case .small: return 2
        }
    }

    init?(segmentIndex: Int) {
        switch segmentIndex {
        case 0: self = .large
        case 1: self = .medium
        case 2: self = .small
        default: return nil
        }
    }

    static func nearest(to primarySize: Double) -> Self {
        guard primarySize.isFinite else { return .large }
        return allCases.min {
            abs($0.primarySize - primarySize) < abs($1.primarySize - primarySize)
        } ?? .large
    }
}

/// Discrete menu-bar client-icon sizes. The values are independent of
/// `MenuBarFontSizePreset`; the control interaction is the same, but the
/// point table is not shared with typography.
enum MenuBarIconSizePreset: String, CaseIterable, Equatable {
    case large
    case medium
    case small

    /// Logical AppKit point size for both the icon slot and the redrawn mark.
    var pointSize: CGFloat {
        switch self {
        case .large: return 20
        case .medium: return 18
        case .small: return 16
        }
    }

    var segmentIndex: Int {
        switch self {
        case .large: return 0
        case .medium: return 1
        case .small: return 2
        }
    }

    init?(segmentIndex: Int) {
        switch segmentIndex {
        case 0: self = .large
        case 1: self = .medium
        case 2: self = .small
        default: return nil
        }
    }

    static func nearest(to pointSize: CGFloat) -> Self {
        guard pointSize.isFinite else { return .medium }
        return allCases.min {
            abs($0.pointSize - pointSize) < abs($1.pointSize - pointSize)
        } ?? .medium
    }
}

/// Persist the mode, not the region's current offset: Foundation resolves DST
/// using the date being displayed. Invalid persisted values never become zones.
enum AppTimeZoneSelection: Equatable, Codable {
    case system
    case region(identifier: String)
    case fixedOffset(minutes: Int)

    static let regionIdentifiers: [String] = {
        // Foundation's list can retain old aliases while TimeZone accepts
        // the current IANA name in the OS directory (e.g. Kolkata/Calcutta).
        var identifiers = Set(TimeZone.knownTimeZoneIdentifiers)
        if let raw = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8) {
            for line in raw.split(separator: "\n") where !line.hasPrefix("#") {
                let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
                guard columns.count >= 3 else { continue }
                let identifier = String(columns[2])
                if TimeZone(identifier: identifier) != nil { identifiers.insert(identifier) }
            }
        }
        return identifiers.sorted()
    }()
    static let fixedOffsets = Array(stride(from: -12 * 60, through: 14 * 60, by: 15))

    static func normalized(_ selection: Self) -> Self {
        guard case .region(let identifier) = selection else { return selection }
        return .region(identifier: TimeZoneCityCatalog.canonicalIdentifier(identifier))
    }

    /// Freeze a supported system region, or its exact supported GMT offset.
    /// Unrepresentable custom offsets fall back to UTC rather than silently
    /// returning to system mode or rounding to a different local time.
    static func manualSelection(systemTimeZone: TimeZone = .autoupdatingCurrent, now: Date = Date()) -> Self {
        let region = Self.normalized(.region(identifier: systemTimeZone.identifier))
        if region.isSupported { return region }
        let seconds = systemTimeZone.secondsFromGMT(for: now)
        let offset = Self.fixedOffset(minutes: seconds / 60)
        if seconds % 60 == 0, offset.isSupported { return offset }
        return .fixedOffset(minutes: 0)
    }

    var isSupported: Bool {
        switch self {
        case .system: return true
        case .region(let identifier): return Self.regionIdentifiers.contains(identifier)
        case .fixedOffset(let minutes): return Self.fixedOffsets.contains(minutes)
        }
    }

    func resolved(systemTimeZone: TimeZone = .autoupdatingCurrent) -> TimeZone {
        guard isSupported else { return systemTimeZone }
        switch self {
        case .system: return systemTimeZone
        case .region(let identifier): return TimeZone(identifier: identifier) ?? systemTimeZone
        case .fixedOffset(let minutes): return TimeZone(secondsFromGMT: minutes * 60) ?? systemTimeZone
        }
    }

    static func offsetTitle(minutes: Int) -> String {
        String(format: "UTC%@%02d:%02d", minutes < 0 ? "−" : "+", abs(minutes) / 60, abs(minutes) % 60)
    }

    func title(now: Date = Date(), systemTimeZone: TimeZone = .autoupdatingCurrent) -> String {
        switch self {
        case .system: return "\(tr(.keyTimeZoneSystem)) (\(systemTimeZone.identifier))"
        case .region(let identifier):
            return "\(identifier)  \(Self.offsetTitle(minutes: resolved().secondsFromGMT(for: now) / 60))"
        case .fixedOffset(let minutes): return Self.offsetTitle(minutes: minutes)
        }
    }
}

/// Display-only helpers. Callers pass the effective zone explicitly; API,
/// logging, scheduling and relative countdowns do not use this policy.
enum AppDisplayTime {
    static func calendar(timeZone: TimeZone, base: Calendar = .autoupdatingCurrent) -> Calendar {
        var calendar = base
        calendar.timeZone = timeZone
        return calendar
    }

    static func nextDayStart(after now: Date, timeZone: TimeZone) -> Date? {
        calendar(timeZone: timeZone).dateInterval(of: .day, for: now)?.end
    }

    static func formatter(timeZone: TimeZone, dateFormat: String = "HH:mm:ss") -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = .autoupdatingCurrent
        formatter.calendar = calendar(timeZone: timeZone)
        formatter.timeZone = timeZone
        formatter.dateFormat = dateFormat
        return formatter
    }
}

final class AppPreferences {
    static let displayTimeZoneKey = "displayTimeZone"
    static let lastManualDisplayTimeZoneKey = "lastManualDisplayTimeZone"
    static let displayTimeZoneDidChange = Notification.Name("BalanceBar.displayTimeZoneDidChange")
    private(set) var displayTimeZoneRevision: UInt64 = 0

    var lastManualDisplayTimeZoneSelection: AppTimeZoneSelection {
        guard let data = defaults.data(forKey: Self.lastManualDisplayTimeZoneKey),
              let decoded = try? JSONDecoder().decode(AppTimeZoneSelection.self, from: data) else {
            return AppTimeZoneSelection.manualSelection()
        }
        let selection = AppTimeZoneSelection.normalized(decoded)
        guard selection.isSupported, selection != .system else {
            return AppTimeZoneSelection.manualSelection()
        }
        return selection
    }

    var displayTimeZoneSelection: AppTimeZoneSelection {
        get {
            guard let data = defaults.data(forKey: Self.displayTimeZoneKey),
                  let decoded = try? JSONDecoder().decode(AppTimeZoneSelection.self, from: data) else { return .system }
            let selection = AppTimeZoneSelection.normalized(decoded)
            return selection.isSupported ? selection : .system
        }
        set {
            let normalized = AppTimeZoneSelection.normalized(newValue)
            let selection = normalized.isSupported ? normalized : .system
            guard selection != displayTimeZoneSelection,
                  let data = try? JSONEncoder().encode(selection) else { return }
            if selection == .system,
               let current = try? JSONEncoder().encode(displayTimeZoneSelection),
               displayTimeZoneSelection != .system {
                defaults.set(current, forKey: Self.lastManualDisplayTimeZoneKey)
            }
            defaults.set(data, forKey: Self.displayTimeZoneKey)
            if selection != .system, let manualData = try? JSONEncoder().encode(selection) {
                defaults.set(manualData, forKey: Self.lastManualDisplayTimeZoneKey)
            }
            displayTimeZoneRevision &+= 1
            NotificationCenter.default.post(name: Self.displayTimeZoneDidChange, object: self)
        }
    }

    var effectiveDisplayTimeZone: TimeZone { displayTimeZoneSelection.resolved() }

    static let quotaProgressEnabledColorsKey = "quotaProgressEnabledColors"
    static let quotaProgressRedUpperBoundKey = "quotaProgressRedUpperBound"
    static let quotaProgressOrangeUpperBoundKey = "quotaProgressOrangeUpperBound"
    static let quotaProgressYellowUpperBoundKey = "quotaProgressYellowUpperBound"
    static let quotaProgressUsedEnabledColorsKey = "quotaProgressUsedEnabledColors"
    static let quotaProgressUsedRedUpperBoundKey = "quotaProgressUsedRedUpperBound"
    static let quotaProgressUsedOrangeUpperBoundKey = "quotaProgressUsedOrangeUpperBound"
    static let quotaProgressUsedYellowUpperBoundKey = "quotaProgressUsedYellowUpperBound"
    static let showQuotaProgressBarKey = "showQuotaProgressBar"
    static let showQuotaProgressBarDefault = true
    static let showQuotaPaceIndicatorKey = "showQuotaPaceIndicator"
    static let showQuotaPaceIndicatorDefault = true
    static let updateChannelKey = "updateChannel"
    static let defaultUpdateChannel: UpdateChannel = .stable
    static let automaticDownloadKey = "automaticUpdateEnabledByChannel"
    static let automaticInstallKey = "automaticInstallEnabledByChannel"
    static let silentLaunchKey = "silentLaunch"
    static let silentLaunchDefault = false
    static let balanceDisplayThresholdKey = "balanceDisplayThreshold"
    static let menuBarQuotaWindowPreferenceKey = "menuBarQuotaWindowPreference"
    static let menuBarQuotaWindowPreferenceDefault: OfficialQuotaWindowPreference = .defaultValue
    static let menuBarQuotaValueModeKey = "menuBarQuotaValueMode"
    static let menuBarQuotaResetDisplayModeKey = "menuBarQuotaResetDisplayMode"
    static let menuBarQuotaResetDisplayModeDefault: OfficialQuotaResetDisplayMode = .defaultValue
    static let menuBarAutoSwitchLunaReserveKey = "menuBarAutoSwitchLunaReserve"
    static let menuBarAutoSwitchLunaReserveDefault = false
    static let menuBarLunaReserveResetTimeModeKey = "menuBarLunaReserveResetTimeMode"
    static let menuBarLunaReserveResetTimeModeDefault: LunaReserveResetTimeMode = .defaultValue
    static let menuLunaReserveDisplayModeKey = "menuLunaReserveDisplayMode"
    static let menuLunaReserveDisplayModeDefault: LunaReserveDisplayMode = .defaultValue
    static let menuBankedResetDisplayModeKey = "menuBankedResetDisplayMode"
    static let menuBankedResetDisplayModeDefault: CodexBankedResetDisplayMode = .defaultValue
    static let showBankedResetKey = "showBankedReset"
    static let showBankedResetDefault = true
    static let showNonOfficialBankedResetKey = "showNonOfficialBankedReset"
    static let showNonOfficialBankedResetDefault = true
    static let showNonOfficialResetProbabilityKey = "showNonOfficialResetProbability"
    static let showNonOfficialResetProbabilityDefault = false
    static let showEmptyBankedResetKey = "showEmptyBankedReset"
    static let showResetProbabilityKey = "showResetProbability"
    static let showResetProbabilityDefault = true
    static let showEmptyBankedResetDefault = true
    static let menuLunaReserveHideExhaustedQuotaKey = "menuLunaReserveHideExhaustedQuota"
    static let menuLunaReserveHideExhaustedQuotaDefault = false
    static let menuBarIconDisplayModeKey = "menuBarIconDisplayMode"
    static let menuBarIconDisplayModeDefault: MenuBarIconDisplayMode = .defaultValue
    static let menuBarIconDisplayDelayKey = "menuBarIconDisplayDelay"
    static let menuBarIconDisplayDelayDefault: MenuBarIconDisplayDelay = .defaultValue
    static let menuBarRightClickActionKey = "menuBarRightClickAction"
    static let menuBarRightClickActionDefault: MenuBarRightClickAction = .defaultValue
    static let menuBarReverseMouseButtonsKey = "menuBarReverseMouseButtons"
    static let menuBarReverseMouseButtonsDefault = false
    static let menuBarAnimationModeKey = "menuBarAnimationMode"
    static let menuBarAnimationModeDefault: MenuBarAnimationMode = .defaultValue
    static let menuBarAnimationFrameRateKey = "menuBarAnimationFrameRate"
    static let menuBarAnimationFrameRateDefault = MenuBarAnimationTiming.defaultFrameRate
    static let menuBarAnimationFrameRateRange = MenuBarAnimationTiming.validFrameRateRange
    static let notificationSettingsKey = BalanceNotificationSettingsStore.storageKey
    static let defaultBalanceDisplayThreshold = 0.10
    static let minimumBalanceDisplayThreshold = 0.01

    private let defaults: UserDefaults
    private let defaultStatusLinksProvider: () -> [StatusLink]

    init(
        defaults: UserDefaults = .standard,
        defaultStatusLinks: [StatusLink]? = nil,
        defaultStatusLinksProvider: (() -> [StatusLink])? = nil
    ) {
        self.defaults = defaults
        self.defaultStatusLinksProvider = defaultStatusLinksProvider ?? { [defaultStatusLinks] in
            defaultStatusLinks ?? Self.makeDefaultStatusLinks()
        }
    }

    static func makeDefaultStatusLinks() -> [StatusLink] {
        [
            StatusLink(title: tr(.keyAppPreferencesOpenaiStatus), url: "https://status.openai.com/"),
            StatusLink(title: tr(.keyAppPreferencesTiboSUpdates), url: "https://x.com/thsottiaux")
        ]
    }

    var defaultStatusLinks: [StatusLink] { defaultStatusLinksProvider() }

    var showMenuBarReset: Bool { get { bool("showMenuBarReset", default: true) } set { defaults.set(newValue, forKey: "showMenuBarReset") } }
    var showMenuBarIcon: Bool { get { bool("showMenuBarIcon", default: true) } set { defaults.set(newValue, forKey: "showMenuBarIcon") } }
    var showMenuBarAmount: Bool { get { bool("showMenuBarAmount", default: true) } set { defaults.set(newValue, forKey: "showMenuBarAmount") } }
    var showQuotaProgressBar: Bool {
        get { bool(Self.showQuotaProgressBarKey, default: Self.showQuotaProgressBarDefault) }
        set { defaults.set(newValue, forKey: Self.showQuotaProgressBarKey) }
    }
    var showQuotaPaceIndicator: Bool {
        get { bool(Self.showQuotaPaceIndicatorKey, default: Self.showQuotaPaceIndicatorDefault) }
        set { defaults.set(newValue, forKey: Self.showQuotaPaceIndicatorKey) }
    }
    var animateCodexActivity: Bool { get { bool("animateCodexActivity", default: true) } set { defaults.set(newValue, forKey: "animateCodexActivity") } }
    var activityPollInterval: TimeInterval { get { positiveDouble("activityPollInterval", default: 0.25) } set { defaults.set(newValue, forKey: "activityPollInterval") } }
    /// Selectable automatic refresh intervals, shared by the official-quota and API-balance selectors.
    static let refreshIntervalOptions: [TimeInterval] = [3, 5, 10, 15, 30, 60]
    static let officialUsageRefreshIntervals = refreshIntervalOptions
    var officialUsageRefreshInterval: TimeInterval {
        get {
            let value = defaults.double(forKey: "officialUsageRefreshInterval")
            return Self.officialUsageRefreshIntervals.contains(value) ? value : 60
        }
        set { defaults.set(Self.officialUsageRefreshIntervals.contains(newValue) ? newValue : 60, forKey: "officialUsageRefreshInterval") }
    }
    /// Claude official-quota calibration choices in seconds (5-15 min); the source never goes below 5 min.
    static let claudeCalibrationIntervals: [TimeInterval] = [300, 360, 480, 600, 720, 900]
    static let claudeCalibrationIntervalKey = "claudeCalibrationInterval"
    var claudeCalibrationInterval: TimeInterval {
        get {
            let value = defaults.double(forKey: Self.claudeCalibrationIntervalKey)
            return Self.claudeCalibrationIntervals.contains(value) ? value : 300
        }
        set {
            defaults.set(Self.claudeCalibrationIntervals.contains(newValue) ? newValue : 300, forKey: Self.claudeCalibrationIntervalKey)
        }
    }
    /// How long a reading from each Claude source counts as valid (live) for the status slot and for
    /// skipping official requests. Defaults reproduce the previous fixed thresholds.
    static let claudeOAuthValidityOptions: [TimeInterval] = [300, 600, 900, 1_800, 3_600]
    static let claudeLocalValidityOptions: [TimeInterval] = [60, 120, 300, 600]
    static let claudeOAuthValidityKey = "claudeOAuthValidity"
    static let claudeModValidityKey = "claudeModValidity"

    private func claudeValidity(_ key: String, options: [TimeInterval], fallback: TimeInterval) -> TimeInterval {
        let value = defaults.double(forKey: key)
        return options.contains(value) ? value : fallback
    }

    private func setClaudeValidity(_ value: TimeInterval, key: String, options: [TimeInterval], fallback: TimeInterval) {
        defaults.set(options.contains(value) ? value : fallback, forKey: key)
    }

    /// Official readings are re-fetched every calibration interval, so a validity shorter than that
    /// would turn the status orange between two healthy polls: only longer choices are offered.
    var claudeOAuthValidityChoices: [TimeInterval] {
        Self.claudeOAuthValidityOptions.filter { $0 >= claudeCalibrationInterval }
    }

    /// A local source should stay valid at least as long as the official calibration interval,
    /// otherwise its data can expire before the next official read.
    var claudeLocalValidityWarningThreshold: TimeInterval {
        claudeCalibrationInterval
    }

    func claudeLocalValidityMayGap(_ validity: TimeInterval) -> Bool {
        validity < claudeLocalValidityWarningThreshold
    }
    /// The saved choice, raised to the shortest allowed one when the calibration interval grew past it
    /// (the saved value is kept, so shortening the interval again restores the original choice).
    var claudeOAuthValidity: TimeInterval {
        get {
            let saved = claudeValidity(Self.claudeOAuthValidityKey, options: Self.claudeOAuthValidityOptions, fallback: ClaudeSourceValidity.defaults.oauth)
            let choices = claudeOAuthValidityChoices
            return choices.first { $0 >= saved } ?? choices.last ?? saved
        }
        set { setClaudeValidity(newValue, key: Self.claudeOAuthValidityKey, options: Self.claudeOAuthValidityOptions, fallback: ClaudeSourceValidity.defaults.oauth) }
    }
    var claudeModValidity: TimeInterval {
        get { claudeValidity(Self.claudeModValidityKey, options: Self.claudeLocalValidityOptions, fallback: ClaudeSourceValidity.defaults.mod) }
        set { setClaudeValidity(newValue, key: Self.claudeModValidityKey, options: Self.claudeLocalValidityOptions, fallback: ClaudeSourceValidity.defaults.mod) }
    }
    var claudeSourceValidity: ClaudeSourceValidity {
        ClaudeSourceValidity(oauth: claudeOAuthValidity, mod: claudeModValidity)
    }
    /// Claude official-request egress guard (Issue #686). Off means official requests are off.
    static let claudeEgressGuardEnabledKey = "claudeEgressGuardEnabled"
    static let claudeEgressGuardEnabledDefault = false
    static let claudeEgressGuardAllowedIPsKey = "claudeEgressGuardAllowedIPs"
    var claudeEgressGuardEnabled: Bool {
        get { bool(Self.claudeEgressGuardEnabledKey, default: Self.claudeEgressGuardEnabledDefault) }
        set { defaults.set(newValue, forKey: Self.claudeEgressGuardEnabledKey) }
    }
    static let claudeTokenAutoRefreshEnabledKey = "claudeTokenAutoRefreshEnabled"
    static let claudeTokenAutoRefreshPausedCredentialKey = "claudeTokenAutoRefreshPausedCredential"

    var claudeTokenAutoRefreshEnabled: Bool {
        get { bool(Self.claudeTokenAutoRefreshEnabledKey, default: false) }
        set {
            guard claudeTokenAutoRefreshEnabled != newValue else { return }
            defaults.set(newValue, forKey: Self.claudeTokenAutoRefreshEnabledKey)
            SwitchLog.write("preference changed; key=\(Self.claudeTokenAutoRefreshEnabledKey); value=\(newValue)", category: "configuration")
        }
    }

    var claudeTokenAutoRefreshPausedCredential: String? {
        get { defaults.string(forKey: Self.claudeTokenAutoRefreshPausedCredentialKey) }
        set { defaults.set(newValue, forKey: Self.claudeTokenAutoRefreshPausedCredentialKey) }
    }

    /// Valid, de-duplicated IP literals in the order they were added.
    var claudeEgressGuardAllowedIPs: [String] {
        get { EgressIPAddress.sanitizedList(defaults.stringArray(forKey: Self.claudeEgressGuardAllowedIPsKey) ?? []) }
        set { defaults.set(EgressIPAddress.sanitizedList(newValue), forKey: Self.claudeEgressGuardAllowedIPsKey) }
    }
    /// Country code per allowlisted IP (keyed by `EgressIPCountryCache.key(for:)`), for display only.
    static let claudeEgressGuardIPCountriesKey = "claudeEgressGuardIPCountries"
    var claudeEgressGuardIPCountries: [String: String] {
        get { (defaults.dictionary(forKey: Self.claudeEgressGuardIPCountriesKey) as? [String: String]) ?? [:] }
        set { defaults.set(newValue, forKey: Self.claudeEgressGuardIPCountriesKey) }
    }
    var claudeEgressGuardSettings: ClaudeEgressGuardSettings {
        ClaudeEgressGuardSettings(enabled: claudeEgressGuardEnabled, allowedIPs: claudeEgressGuardAllowedIPs)
    }
    /// Saved values below the shortest option (legacy 1 s / 2 s) read as 3 s, so scheduling matches the selector.
    var codexUsageRefreshInterval: TimeInterval { get { max(Self.refreshIntervalOptions[0], positiveDouble("codexUsageRefreshInterval", default: 3)) } set { defaults.set(newValue, forKey: "codexUsageRefreshInterval") } }
    var showQuickSwitchMenu: Bool { get { bool("showQuickSwitchMenu", default: true) } set { defaults.set(newValue, forKey: "showQuickSwitchMenu") } }
    var showOpenCCSwitchMenu: Bool { get { bool("showOpenCCSwitchMenu", default: true) } set { defaults.set(newValue, forKey: "showOpenCCSwitchMenu") } }
    var showOpenChatGPTMenu: Bool { get { bool("showOpenChatGPTMenu", default: true) } set { defaults.set(newValue, forKey: "showOpenChatGPTMenu") } }
    var showStatusMenu: Bool { get { bool("showStatusMenu", default: true) } set { defaults.set(newValue, forKey: "showStatusMenu") } }
    var keepMenuOpenAfterRefresh: Bool { get { bool("keepMenuOpenAfterRefresh", default: true) } set { defaults.set(newValue, forKey: "keepMenuOpenAfterRefresh") } }
    var menuBarQuotaWindowPreference: OfficialQuotaWindowPreference {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuBarQuotaWindowPreferenceKey),
                  let preference = OfficialQuotaWindowPreference(rawValue: rawValue) else {
                return Self.menuBarQuotaWindowPreferenceDefault
            }
            return preference
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarQuotaWindowPreferenceKey)
        }
    }
    var menuBarQuotaValueMode: MenuBarQuotaValueMode {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuBarQuotaValueModeKey),
                  let mode = MenuBarQuotaValueMode(rawValue: rawValue) else {
                return .defaultValue
            }
            return mode
        }
        set { defaults.set(newValue.rawValue, forKey: Self.menuBarQuotaValueModeKey) }
    }
    var menuBarQuotaResetDisplayMode: OfficialQuotaResetDisplayMode {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuBarQuotaResetDisplayModeKey),
                  let mode = OfficialQuotaResetDisplayMode(rawValue: rawValue) else {
                return Self.menuBarQuotaResetDisplayModeDefault
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarQuotaResetDisplayModeKey)
        }
    }
    var menuBarAutoSwitchLunaReserve: Bool {
        get {
            bool(
                Self.menuBarAutoSwitchLunaReserveKey,
                default: Self.menuBarAutoSwitchLunaReserveDefault
            )
        }
        set {
            defaults.set(newValue, forKey: Self.menuBarAutoSwitchLunaReserveKey)
        }
    }
    var menuBarLunaReserveResetTimeMode: LunaReserveResetTimeMode {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuBarLunaReserveResetTimeModeKey),
                  let mode = LunaReserveResetTimeMode(rawValue: rawValue) else {
                return Self.menuBarLunaReserveResetTimeModeDefault
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarLunaReserveResetTimeModeKey)
        }
    }
    var menuLunaReserveDisplayMode: LunaReserveDisplayMode {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuLunaReserveDisplayModeKey),
                  let mode = LunaReserveDisplayMode(rawValue: rawValue) else {
                return Self.menuLunaReserveDisplayModeDefault
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuLunaReserveDisplayModeKey)
        }
    }
    var menuBankedResetDisplayMode: CodexBankedResetDisplayMode {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuBankedResetDisplayModeKey),
                  let mode = CodexBankedResetDisplayMode(rawValue: rawValue) else {
                return Self.menuBankedResetDisplayModeDefault
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBankedResetDisplayModeKey)
        }
    }
    var showBankedReset: Bool {
        get { bool(Self.showBankedResetKey, default: Self.showBankedResetDefault) }
        set { defaults.set(newValue, forKey: Self.showBankedResetKey) }
    }
    var showNonOfficialBankedReset: Bool {
        get { bool(Self.showNonOfficialBankedResetKey, default: Self.showNonOfficialBankedResetDefault) }
        set { defaults.set(newValue, forKey: Self.showNonOfficialBankedResetKey) }
    }
    var showNonOfficialResetProbability: Bool {
        get { bool(Self.showNonOfficialResetProbabilityKey, default: Self.showNonOfficialResetProbabilityDefault) }
        set { defaults.set(newValue, forKey: Self.showNonOfficialResetProbabilityKey) }
    }
    var showResetProbability: Bool {
        get { bool(Self.showResetProbabilityKey, default: Self.showResetProbabilityDefault) }
        set { defaults.set(newValue, forKey: Self.showResetProbabilityKey) }
    }
    var showEmptyBankedReset: Bool {
        get { bool(Self.showEmptyBankedResetKey, default: Self.showEmptyBankedResetDefault) }
        set { defaults.set(newValue, forKey: Self.showEmptyBankedResetKey) }
    }
    var menuLunaReserveHideExhaustedQuota: Bool {
        get {
            bool(
                Self.menuLunaReserveHideExhaustedQuotaKey,
                default: Self.menuLunaReserveHideExhaustedQuotaDefault
            )
        }
        set {
            defaults.set(newValue, forKey: Self.menuLunaReserveHideExhaustedQuotaKey)
        }
    }
    var menuBarIconDisplayMode: MenuBarIconDisplayMode {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuBarIconDisplayModeKey),
                  let mode = MenuBarIconDisplayMode(rawValue: rawValue) else {
                return Self.menuBarIconDisplayModeDefault
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarIconDisplayModeKey)
        }
    }
    var menuBarIconDisplayDelay: MenuBarIconDisplayDelay {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuBarIconDisplayDelayKey),
                  let delay = MenuBarIconDisplayDelay(rawValue: rawValue) else {
                return Self.menuBarIconDisplayDelayDefault
            }
            return delay
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarIconDisplayDelayKey)
        }
    }
    var menuBarRightClickAction: MenuBarRightClickAction {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuBarRightClickActionKey),
                  let action = MenuBarRightClickAction(rawValue: rawValue) else {
                return Self.menuBarRightClickActionDefault
            }
            return action
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarRightClickActionKey)
        }
    }
    var menuBarReverseMouseButtons: Bool {
        get {
            bool(Self.menuBarReverseMouseButtonsKey, default: Self.menuBarReverseMouseButtonsDefault)
        }
        set {
            defaults.set(newValue, forKey: Self.menuBarReverseMouseButtonsKey)
        }
    }
    var menuBarAnimationMode: MenuBarAnimationMode {
        get {
            guard let rawValue = defaults.string(forKey: Self.menuBarAnimationModeKey),
                  let mode = MenuBarAnimationMode(rawValue: rawValue) else {
                return Self.menuBarAnimationModeDefault
            }
            return mode
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarAnimationModeKey)
        }
    }
    var menuBarAnimationFrameRate: Int {
        get {
            guard let value = storedMenuBarAnimationFrameRate() else {
                return Self.menuBarAnimationFrameRateDefault
            }
            return value
        }
        set {
            defaults.set(
                MenuBarAnimationTiming.clampedFrameRate(newValue),
                forKey: Self.menuBarAnimationFrameRateKey
            )
        }
    }
    var updateChannel: UpdateChannel {
        get {
            guard let rawValue = defaults.string(forKey: Self.updateChannelKey),
                  let channel = UpdateChannel(rawValue: rawValue) else {
                return Self.defaultUpdateChannel
            }
            return channel
        }
        set { defaults.set(newValue.rawValue, forKey: Self.updateChannelKey) }
    }
    func automaticDownloadEnabled(for channel: UpdateChannel) -> Bool {
        automaticUpdatePreference(Self.automaticDownloadKey, channel: channel)
    }
    func automaticInstallEnabled(for channel: UpdateChannel) -> Bool {
        automaticUpdatePreference(Self.automaticInstallKey, channel: channel)
    }
    func permitsAutomaticInstallation(for channel: UpdateChannel) -> Bool {
        automaticDownloadEnabled(for: channel) && automaticInstallEnabled(for: channel)
    }
    func setAutomaticDownloadEnabled(_ enabled: Bool, for channel: UpdateChannel) {
        setAutomaticUpdatePreference(Self.automaticDownloadKey, enabled: enabled, channel: channel)
    }
    func setAutomaticInstallEnabled(_ enabled: Bool, for channel: UpdateChannel) {
        setAutomaticUpdatePreference(Self.automaticInstallKey, enabled: enabled, channel: channel)
    }
    private func automaticUpdatePreference(_ key: String, channel: UpdateChannel) -> Bool {
        (defaults.dictionary(forKey: key)?[channel.rawValue] as? Bool) ?? false
    }
    private func setAutomaticUpdatePreference(_ key: String, enabled: Bool, channel: UpdateChannel) {
        var values = defaults.dictionary(forKey: key) ?? [:]
        values[channel.rawValue] = enabled
        defaults.set(values, forKey: key)
    }
    var silentLaunch: Bool {
        get { bool(Self.silentLaunchKey, default: Self.silentLaunchDefault) }
        set { defaults.set(newValue, forKey: Self.silentLaunchKey) }
    }
    var balanceDisplayThreshold: Double {
        get {
            Self.normalizedBalanceDisplayThreshold(
                (defaults.object(forKey: Self.balanceDisplayThresholdKey) as? NSNumber)?.doubleValue
                    ?? Self.defaultBalanceDisplayThreshold
            )
        }
        set {
            defaults.set(
                Self.normalizedBalanceDisplayThreshold(newValue),
                forKey: Self.balanceDisplayThresholdKey
            )
        }
    }
    var quotaProgressColorConfiguration: QuotaProgressColorConfiguration {
        get { quotaProgressColorConfiguration(for: .remaining) }
        set { setQuotaProgressColorConfiguration(newValue, for: .remaining) }
    }

    private struct QuotaProgressColorKeys {
        let enabledColors: String
        let red: String
        let orange: String
        let yellow: String
    }

    private static func quotaProgressColorKeys(for mode: MenuBarQuotaValueMode) -> QuotaProgressColorKeys {
        switch mode {
        case .remaining:
            QuotaProgressColorKeys(enabledColors: quotaProgressEnabledColorsKey, red: quotaProgressRedUpperBoundKey,
                                   orange: quotaProgressOrangeUpperBoundKey, yellow: quotaProgressYellowUpperBoundKey)
        case .used:
            QuotaProgressColorKeys(enabledColors: quotaProgressUsedEnabledColorsKey, red: quotaProgressUsedRedUpperBoundKey,
                                   orange: quotaProgressUsedOrangeUpperBoundKey, yellow: quotaProgressUsedYellowUpperBoundKey)
        }
    }

    func quotaProgressColorConfiguration(for mode: MenuBarQuotaValueMode) -> QuotaProgressColorConfiguration {
        let keys = Self.quotaProgressColorKeys(for: mode)
        let fallback = QuotaProgressColorConfiguration.default
        let colors = defaults.stringArray(forKey: keys.enabledColors)
            .map { Set($0.compactMap(QuotaProgressColor.init(rawValue:))) } ?? fallback.enabledColors
        func integer(_ key: String, fallback: Int) -> Int {
            (defaults.object(forKey: key) as? NSNumber)?.intValue ?? fallback
        }
        return QuotaProgressColorConfiguration(
            enabledColors: colors,
            redUpperBound: integer(keys.red, fallback: fallback.redUpperBound),
            orangeUpperBound: integer(keys.orange, fallback: fallback.orangeUpperBound),
            yellowUpperBound: integer(keys.yellow, fallback: fallback.yellowUpperBound)
        ).normalized()
    }

    func setQuotaProgressColorConfiguration(_ configuration: QuotaProgressColorConfiguration, for mode: MenuBarQuotaValueMode) {
        let keys = Self.quotaProgressColorKeys(for: mode)
        let normalized = configuration.normalized()
        defaults.set(normalized.enabledColorsInOrder.map(\.rawValue), forKey: keys.enabledColors)
        defaults.set(normalized.redUpperBound, forKey: keys.red)
        defaults.set(normalized.orangeUpperBound, forKey: keys.orange)
        defaults.set(normalized.yellowUpperBound, forKey: keys.yellow)
    }
    var sortProvidersAlphabetically: Bool { get { defaults.bool(forKey: "sortProvidersAlphabetically") } set { defaults.set(newValue, forKey: "sortProvidersAlphabetically") } }
    var menuBarHorizontalPadding: CGFloat { get { CGFloat(positiveDouble("menuBarHorizontalPadding", default: 10)) } set { defaults.set(Double(newValue), forKey: "menuBarHorizontalPadding") } }

    /// Fine-tune offsets are stored in points with 0.1pt resolution and are
    /// clamped to the safe range on both read and write.
    static let menuBarOffsetRange = -10.0...10.0
    static let menuBarOffsetStep: Double = 0.1
    static let menuBarIconOffsetXKey = "menuBarIconOffsetX"
    static let menuBarIconOffsetYKey = "menuBarIconOffsetY"
    static let menuBarAmountOffsetXKey = "menuBarAmountOffsetX"
    static let menuBarAmountOffsetYKey = "menuBarAmountOffsetY"
    static let menuBarStatusItemWidthAdjustmentKey = "menuBarStatusItemWidthAdjustment"
    /// The persisted menu-bar font-size preset. The numeric key below remains
    /// as a migration source for versions that exposed a continuous slider.
    static let menuBarFontSizePresetKey = "menuBarFontSizePreset"
    static let menuBarFontSizePresetDefault: MenuBarFontSizePreset = .large
    static let menuBarFontSizeKey = "menuBarFontSize"
    /// Legacy keys kept in the migration whitelist. They are read only as a
    /// fallback for installations that used the short-lived independent-row
    /// controls and are removed when the shared preference is written.
    static let menuBarPrimaryFontSizeKey = "menuBarPrimaryFontSize"
    static let menuBarSecondaryFontSizeKey = "menuBarSecondaryFontSize"
    /// These numeric bounds and step are retained only for legacy numeric
    /// preference migration and compatibility helpers. The current UI exposes
    /// the three presets above instead of a continuous slider.
    static let menuBarFontSizeRange = 10.4...16.0
    static let menuBarFontSizeStep: Double = 0.1
    static let menuBarFontSizeDefault: Double = menuBarFontSizePresetDefault.primarySize
    static let menuBarSecondaryToPrimaryFontRatio: Double = 10.0 / 13.0
    /// The persisted menu-bar icon-size preset. Missing or invalid values
    /// resolve to medium (18 pt). There is no legacy numeric key and no
    /// migration onto small (16 pt).
    static let menuBarIconSizePresetKey = "menuBarIconSizePreset"
    static let menuBarIconSizePresetDefault: MenuBarIconSizePreset = .medium
    /// The width slider is centered on the system-default footprint: negative
    /// values narrow the item and positive values widen it.
    static let menuBarStatusItemWidthAdjustmentRange = -10.0...10.0
    static let menuBarStatusItemWidthAdjustmentStep: Double = menuBarOffsetStep
    static let menuBarStatusItemWidthAdjustmentDefault: Double = 0.0
    /// Retained as the physical mapping hook used by the renderer and preview.
    /// The centered user-facing range maps directly to the status-item width.
    static let menuBarStatusItemWidthBaseline: Double = 0.0

    /// Point offsets for the menu bar Agent icon. Positive X moves right,
    /// positive Y moves up. Values are clamped to `menuBarOffsetRange`.
    var menuBarIconOffsetX: Double {
        get { clampedMenuBarOffset(Self.menuBarIconOffsetXKey) }
        set { defaults.set(roundedMenuBarOffset(newValue), forKey: Self.menuBarIconOffsetXKey) }
    }
    var menuBarIconOffsetY: Double {
        get { clampedMenuBarOffset(Self.menuBarIconOffsetYKey) }
        set { defaults.set(roundedMenuBarOffset(newValue), forKey: Self.menuBarIconOffsetYKey) }
    }

    /// Point offsets for the menu bar amount text block (symbol + digits).
    /// Positive X moves right, positive Y moves up.
    var menuBarAmountOffsetX: Double {
        get { clampedMenuBarOffset(Self.menuBarAmountOffsetXKey) }
        set { defaults.set(roundedMenuBarOffset(newValue), forKey: Self.menuBarAmountOffsetXKey) }
    }
    var menuBarAmountOffsetY: Double {
        get { clampedMenuBarOffset(Self.menuBarAmountOffsetYKey) }
        set { defaults.set(roundedMenuBarOffset(newValue), forKey: Self.menuBarAmountOffsetYKey) }
    }

    /// Additional points applied to the complete menu bar status item width.
    /// Positive values widen the status item; negative values narrow it
    /// without changing the icon/text spacing inside the item.
    var menuBarStatusItemWidthAdjustment: Double {
        get { clampedMenuBarStatusItemWidthAdjustment() }
        set {
            defaults.set(
                roundedMenuBarStatusItemWidthAdjustment(newValue),
                forKey: Self.menuBarStatusItemWidthAdjustmentKey
            )
        }
    }

    /// The selected menu-bar font-size preset drives both official rows and
    /// the single-line third-party balance path.
    var menuBarFontSizePreset: MenuBarFontSizePreset {
        get {
            if let rawValue = defaults.string(forKey: Self.menuBarFontSizePresetKey),
               let preset = MenuBarFontSizePreset(rawValue: rawValue) {
                return preset
            }
            if let stored = storedMenuBarFontSize(for: Self.menuBarFontSizeKey) {
                return MenuBarFontSizePreset.nearest(to: stored)
            }
            // An earlier build briefly exposed independent row controls. Use
            // its primary value as the migration source and restore the
            // nearest supported preset.
            if let legacy = storedMenuBarFontSize(for: Self.menuBarPrimaryFontSizeKey) {
                return MenuBarFontSizePreset.nearest(to: legacy)
            }
            return Self.menuBarFontSizePresetDefault
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarFontSizePresetKey)
            defaults.removeObject(forKey: Self.menuBarFontSizeKey)
            defaults.removeObject(forKey: Self.menuBarPrimaryFontSizeKey)
            defaults.removeObject(forKey: Self.menuBarSecondaryFontSizeKey)
        }
    }

    /// The selected primary-row size in logical AppKit points.
    var menuBarFontSize: Double {
        get { menuBarFontSizePreset.primarySize }
        set { menuBarFontSizePreset = MenuBarFontSizePreset.nearest(to: newValue) }
    }

    /// The actual primary row size used by the menu-bar renderer.
    var menuBarPrimaryFontSize: Double { menuBarFontSize }

    /// The actual secondary row size used by the official two-line renderer.
    /// It is derived, never independently persisted or adjustable.
    var menuBarSecondaryFontSize: Double {
        menuBarFontSizePreset.secondarySize
    }

    /// The selected menu-bar client-icon size. Slot width and drawing size
    /// both come from this preset.
    var menuBarIconSizePreset: MenuBarIconSizePreset {
        get {
            if let rawValue = defaults.string(forKey: Self.menuBarIconSizePresetKey),
               let preset = MenuBarIconSizePreset(rawValue: rawValue) {
                return preset
            }
            return Self.menuBarIconSizePresetDefault
        }
        set {
            defaults.set(newValue.rawValue, forKey: Self.menuBarIconSizePresetKey)
        }
    }

    /// Logical AppKit point size used by the menu-bar icon slot and redraw.
    var menuBarIconSize: CGFloat { menuBarIconSizePreset.pointSize }

    static func secondaryMenuBarFontSize(for primarySize: Double) -> Double {
        let normalizedPrimary = normalizedMenuBarFontSize(
            primarySize,
            range: menuBarFontSizeRange
        )
        return normalizedPrimary * menuBarSecondaryToPrimaryFontRatio
    }

    var statusLinks: [StatusLink] {
        get {
            guard let data = defaults.data(forKey: "statusLinks"), let links = try? JSONDecoder().decode([StatusLink].self, from: data) else { return defaultStatusLinksProvider() }
            let normalized = links.map { link -> StatusLink in
                var copy = link
                if copy.url == "https://" { copy.url = "" }
                return copy
            }
            if normalized != links, let data = try? JSONEncoder().encode(normalized) { defaults.set(data, forKey: "statusLinks") }
            return normalized
        }
        set { if let data = try? JSONEncoder().encode(newValue) { defaults.set(data, forKey: "statusLinks") } }
    }

    /// Persistent notification configuration is kept as one versioned blob so
    /// adding agents or resource fields remains backwards compatible. Alert
    /// stage and last-value state live in the same blob to prevent a restart
    /// from replaying an already delivered low-balance alert.
    var notificationSettings: BalanceNotificationSettings {
        get {
            BalanceNotificationSettingsStore(defaults: defaults).settings
        }
        set {
            BalanceNotificationSettingsStore(defaults: defaults).replace(newValue)
        }
    }

    static func normalizedBalanceDisplayThreshold(_ value: Double) -> Double {
        guard value.isFinite,
              value >= minimumBalanceDisplayThreshold,
              value <= Double(Int.max) / 100 else {
            return defaultBalanceDisplayThreshold
        }
        let cents = value * 100
        guard cents.isFinite, cents >= 1, cents <= Double(Int.max) else {
            return defaultBalanceDisplayThreshold
        }
        return cents.rounded() / 100
    }

    static func balanceDisplayThresholdCents(defaults: UserDefaults) -> Int {
        let storedValue = (defaults.object(forKey: balanceDisplayThresholdKey) as? NSNumber)?.doubleValue
            ?? defaultBalanceDisplayThreshold
        let normalized = normalizedBalanceDisplayThreshold(storedValue)
        return Int((normalized * 100).rounded())
    }

    private func bool(_ key: String, default fallback: Bool) -> Bool { defaults.object(forKey: key) as? Bool ?? fallback }
    private func positiveDouble(_ key: String, default fallback: Double) -> Double { let value = defaults.double(forKey: key); return value > 0 ? value : fallback }
    private func clampMenuBarOffset(_ value: Double) -> Double {
        min(max(value, Self.menuBarOffsetRange.lowerBound), Self.menuBarOffsetRange.upperBound)
    }
    private func roundedMenuBarOffset(_ value: Double) -> Double {
        (clampMenuBarOffset(value) * 10).rounded() / 10
    }
    private func clampedMenuBarOffset(_ key: String) -> Double {
        guard let number = defaults.object(forKey: key) as? NSNumber else { return 0 }
        return roundedMenuBarOffset(number.doubleValue)
    }

    private func roundedMenuBarStatusItemWidthAdjustment(_ value: Double) -> Double {
        Self.normalizedMenuBarStatusItemWidthAdjustment(value)
    }

    static func normalizedMenuBarStatusItemWidthAdjustment(_ value: Double) -> Double {
        let clamped = min(
            max(value, menuBarStatusItemWidthAdjustmentRange.lowerBound),
            menuBarStatusItemWidthAdjustmentRange.upperBound
        )
        let scale = 1 / menuBarStatusItemWidthAdjustmentStep
        return (clamped * scale).rounded() / scale
    }

    static func normalizedMenuBarFontSize(
        _ value: Double,
        range: ClosedRange<Double>
    ) -> Double {
        let finiteValue = value.isFinite ? value : range.lowerBound
        let clamped = min(max(finiteValue, range.lowerBound), range.upperBound)
        let scale = 1 / menuBarFontSizeStep
        return (clamped * scale).rounded() / scale
    }

    private func clampedMenuBarStatusItemWidthAdjustment() -> Double {
        guard let number = defaults.object(
            forKey: Self.menuBarStatusItemWidthAdjustmentKey
        ) as? NSNumber else { return Self.menuBarStatusItemWidthAdjustmentDefault }
        return roundedMenuBarStatusItemWidthAdjustment(number.doubleValue)
    }

    private func storedMenuBarFontSize(for key: String) -> Double? {
        guard let number = defaults.object(forKey: key) as? NSNumber else {
            return nil
        }
        return Self.normalizedMenuBarFontSize(number.doubleValue, range: Self.menuBarFontSizeRange)
    }

    /// Missing, non-integer, boolean, or out-of-range values are corrupt and
    /// fall back to the product default. The settings field clamps on commit.
    private func storedMenuBarAnimationFrameRate() -> Int? {
        guard let object = defaults.object(forKey: Self.menuBarAnimationFrameRateKey) else {
            return nil
        }
        if CFGetTypeID(object as CFTypeRef) == CFBooleanGetTypeID() {
            return nil
        }
        guard let number = object as? NSNumber else {
            return nil
        }
        let value = number.intValue
        guard number.doubleValue == Double(value),
              Self.menuBarAnimationFrameRateRange.contains(value) else {
            return nil
        }
        return value
    }
}

/// Holds the in-progress value of the width slider without treating every
/// mouse-tracking event as a persisted preference change.
struct MenuBarStatusItemWidthAdjustmentSession {
    private(set) var transientValue: Double?

    mutating func update(_ value: Double) -> Double {
        let normalized = AppPreferences.normalizedMenuBarStatusItemWidthAdjustment(value)
        transientValue = normalized
        return normalized
    }

    mutating func finish(_ value: Double, persist: (Double) -> Void) -> Double {
        let normalized = AppPreferences.normalizedMenuBarStatusItemWidthAdjustment(value)
        transientValue = nil
        persist(normalized)
        return normalized
    }

    mutating func cancel() {
        transientValue = nil
    }
}

enum AppPreferencesMigration {
    static let marker = "didMigrateToBalanceBarApp.v1"

    static func migrate(defaults: UserDefaults, bundleIdentifier: String, productionDomain: [String: Any], localDomain: [String: Any]) {
        let current = defaults.persistentDomain(forName: bundleIdentifier) ?? [:]
        guard current[marker] == nil else { return }
        for (key, value) in PreferencesMigrationPlan.selectedValues(target: current, production: productionDomain, local: localDomain) {
            defaults.set(value, forKey: key)
        }
        defaults.set(true, forKey: marker)
    }
}

struct TimeZoneCity: Equatable {
    let identifier: String
    let searchKey: String
    let countryTitle: String
    let cityTitle: String
    let countryCode: String?
    let localeIdentifier: String

    var title: String {
        guard let zone = TimeZone(identifier: identifier) else { return cityTitle }
        let minutes = zone.secondsFromGMT(for: Date()) / 60
        let sign = minutes < 0 ? "−" : "+"
        let absolute = abs(minutes)
        let hours = absolute / 60
        let remainder = absolute % 60
        let offset = remainder == 0
            ? "UTC\(sign)\(hours)"
            : String(format: "UTC%@%02d:%02d", sign, hours, remainder)
        return countryTitle.isEmpty ? "\(cityTitle) (\(offset))" : "\(countryTitle) - \(cityTitle) (\(offset))"
    }

    var sortKey: String { "\(countryTitle)\u{0000}\(cityTitle)" }
}

/// zone.tab lists geographic zones once, rather than Foundation's aliases.
/// Cache localized names, but resolve a region's UTC offset at query time.
enum TimeZoneCityCatalog {
    private static let zoneTab = try? String(contentsOfFile: "/usr/share/zoneinfo/zone.tab", encoding: .utf8)
    private static let lock = NSLock()
    private static var cache: [String: [TimeZoneCity]] = [:]
    private static var continentGroupsCache: [String: [(header: String, city: TimeZoneCity)]] = [:]

    private static let aliases: [String: String] = {
        var links = ["Asia/Calcutta": "Asia/Kolkata", "US/Pacific": "America/Los_Angeles", "US/Eastern": "America/New_York", "Europe/Kiev": "Europe/Kyiv"]
        // Apple's installed tzdb supplies the complete legacy link set. Keep
        // the common aliases above as a fallback when that file is absent.
        if let data = try? String(contentsOfFile: "/usr/share/zoneinfo/tzdata.zi", encoding: .utf8) {
            for line in data.split(separator: "\n") {
                let fields = line.split(whereSeparator: { $0.isWhitespace })
                if fields.count >= 3, fields[0] == "L" || fields[0] == "Link" {
                    links[String(fields[2])] = String(fields[1])
                }
            }
        }
        return links.mapValues { target in
            var canonical = target
            var visited = Set<String>()
            while let next = links[canonical], visited.insert(canonical).inserted { canonical = next }
            return canonical
        }
    }()

    static func canonicalIdentifier(_ identifier: String) -> String {
        aliases[identifier] ?? identifier
    }

    static var locale: Locale {
        if AppLanguage.selected == .system { return .autoupdatingCurrent }
        let identifiers: [AppLanguage: String] = [.simplifiedChinese: "zh_CN", .traditionalChineseTaiwan: "zh_TW", .traditionalChineseHongKong: "zh_HK", .english: "en_US", .japanese: "ja_JP", .korean: "ko_KR", .spanish: "es_ES", .portuguese: "pt_PT", .german: "de_DE", .french: "fr_FR", .russian: "ru_RU", .italian: "it_IT"]
        return Locale(identifier: identifiers[AppLanguage.resolved] ?? Locale.autoupdatingCurrent.identifier)
    }

    static var all: [TimeZoneCity] {
        let locale = locale
        lock.lock()
        defer { lock.unlock() }
        let key = locale.identifier
        if let cities = cache[key] { return cities }
        let cities = load(zoneTab: zoneTab, locale: locale)
        cache[key] = cities
        return cities
    }

    static func title(for identifier: String) -> String {
        let cities = all
        return cities.first { $0.identifier == identifier }?.title
            ?? aliases[identifier].flatMap { canonical in cities.first { $0.identifier == canonical }?.title }
            ?? identifier
    }

    static func displayTitle(for selection: AppTimeZoneSelection) -> String {
        if case .fixedOffset = selection { return selection.title() }
        return title(for: selection.resolved().identifier)
    }

    /// The country/region title used across the app, in `locale`'s language, with the app's
    /// naming for CN, HK, MO and TW.
    static func countryTitle(for code: String, locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier ?? "en"
        let localized = locale.localizedString(forRegionCode: code) ?? code
        guard ["CN", "HK", "MO", "TW"].contains(code) else { return localized }
        let china = ["zh": "中国", "ja": "中国", "ko": "중국", "ru": "Китай", "de": "China", "fr": "Chine", "es": "China", "pt": "China", "it": "Cina"][language] ?? "China"
        if language == "zh" {
            let traditional = locale.identifier == "zh_TW" || locale.identifier == "zh_HK" || locale.identifier.contains("Hant")
            switch code {
            case "CN": return traditional ? "中國大陸" : "中国大陆"
            case "HK": return traditional ? "中國香港" : "中国香港"
            case "MO": return traditional ? "中國澳門" : "中国澳门"
            case "TW": return traditional ? "中國台灣" : "中国台湾"
            default: break
            }
        }
        let qualifier: String
        switch code {
        case "CN": qualifier = language == "ja" ? "本土" : language == "ko" ? "본토" : language == "ru" ? "материковый Китай" : language == "de" ? "Festland" : language == "fr" ? "continentale" : language == "es" ? "continental" : language == "pt" ? "continental" : language == "it" ? "continentale" : "Mainland"
        default:
            qualifier = localized.components(separatedBy: " - ").last ?? localized
        }
        return code == "CN" ? "\(china) - \(qualifier)" : "\(china) - \(qualifier)"
    }

    static func load(zoneTab: String?, locale: Locale) -> [TimeZoneCity] {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateFormat = "VVV"
        let unknown = { () -> String in
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            return formatter.string(from: Date())
        }()
        var result: [TimeZoneCity] = []
        var seen = Set<String>()
        let makeCity: (String, String?) -> Void = { identifier, countryCode in
            guard AppTimeZoneSelection.regionIdentifiers.contains(identifier),
                  seen.insert(identifier).inserted,
                  let zone = TimeZone(identifier: identifier) else { return }
            formatter.timeZone = zone
            let english = identifier.split(separator: "/").last.map(String.init)?.replacingOccurrences(of: "_", with: " ") ?? identifier
            let localized = formatter.string(from: Date())
            let city = localized.isEmpty || localized == unknown ? english : localized
            let country = countryCode.map { TimeZoneCityCatalog.countryTitle(for: $0, locale: locale) }
            let countryTitle = country ?? ""
            let legacyNames = aliases.filter { $0.value == identifier }.map(\.key).joined(separator: " ")
            result.append(TimeZoneCity(identifier: identifier,
                searchKey: "\(countryTitle) \(city) \(english) \(identifier) \(legacyNames) \(identifier.replacingOccurrences(of: "_", with: " "))".lowercased(),
                countryTitle: countryTitle,
                cityTitle: city,
                countryCode: countryCode,
                localeIdentifier: locale.identifier))
        }
        for line in (zoneTab ?? "").split(separator: "\n") where !line.hasPrefix("#") {
            let columns = line.split(separator: "\t", omittingEmptySubsequences: false)
            guard columns.count >= 3 else { continue }
            makeCity(String(columns[2]), String(columns[0]))
        }
        if result.isEmpty {
            let geographicPrefixes = ["Africa/", "America/", "Antarctica/", "Arctic/", "Asia/", "Atlantic/", "Australia/", "Europe/", "Indian/", "Pacific/"]
            for identifier in AppTimeZoneSelection.regionIdentifiers where geographicPrefixes.contains(where: identifier.hasPrefix) && (aliases[identifier].map { !AppTimeZoneSelection.regionIdentifiers.contains($0) } ?? true) {
                makeCity(identifier, nil)
            }
        }
        return result.sorted { compare($0, $1, locale: locale) }
    }

    static func compare(_ lhs: TimeZoneCity, _ rhs: TimeZoneCity, locale: Locale = locale) -> Bool {
        let comparisonLocale = locale.language.languageCode?.identifier == "zh"
            ? Locale(identifier: "en_US_POSIX")
            : locale
        let country = collationKey(lhs.countryTitle, locale: locale)
            .compare(collationKey(rhs.countryTitle, locale: locale), options: [.numeric, .caseInsensitive], locale: comparisonLocale)
        if country != .orderedSame { return country == .orderedAscending }
        return collationKey(lhs.cityTitle, locale: locale)
            .compare(collationKey(rhs.cityTitle, locale: locale), options: [.numeric, .caseInsensitive], locale: comparisonLocale) == .orderedAscending
    }

    static func collationKey(_ value: String, locale: Locale = locale) -> String {
        guard locale.language.languageCode?.identifier == "zh" else { return value }
        return (value.applyingTransform(StringTransform("Han-Latin"), reverse: false) ?? value)
            .folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased()
    }

    static func continentTitle(for city: TimeZoneCity, locale: Locale = locale) -> String {
        guard city.identifier.hasPrefix("America/") else {
            return continentTitle(for: city.identifier, locale: locale)
        }
        let southAmericanCountries: Set<String> = ["AR", "BO", "BR", "CL", "CO", "EC", "FK", "GF", "GS", "GY", "PE", "PY", "SR", "UY", "VE"]
        let key = southAmericanCountries.contains(city.countryCode ?? "") ? "SouthAmerica" : "NorthAmerica"
        return localizedContinentName(key, locale: locale)
    }

    private static func localizedContinentName(_ continent: String, locale: Locale) -> String {
        let language = locale.language.languageCode?.identifier ?? "en"
        let names: [String: [String: String]] = [
            "NorthAmerica": ["zh": "北美洲", "en": "North America", "ja": "北アメリカ", "ko": "북아메리카", "es": "América del Norte", "pt": "América do Norte", "de": "Nordamerika", "fr": "Amérique du Nord", "ru": "Северная Америка", "it": "America settentrionale"],
            "SouthAmerica": ["zh": "南美洲", "en": "South America", "ja": "南アメリカ", "ko": "남아메리카", "es": "América del Sur", "pt": "América do Sul", "de": "Südamerika", "fr": "Amérique du Sud", "ru": "Южная Америка", "it": "Sud America"]
        ]
        return names[continent]?[language] ?? names[continent]?["en"] ?? continent
    }

    static func continentTitle(for identifier: String, locale: Locale = locale) -> String {
        let continent = identifier.split(separator: "/").first.map(String.init) ?? ""
        let language = locale.language.languageCode?.identifier ?? "en"
        let names: [String: [String: String]] = [
            "Africa": ["zh": "非洲", "en": "Africa", "ja": "アフリカ", "ko": "아프리카", "es": "África", "pt": "África", "de": "Afrika", "fr": "Afrique", "ru": "Африка", "it": "Africa"],
            "America": ["zh": "美洲", "en": "Americas", "ja": "アメリカ", "ko": "아메리카", "es": "América", "pt": "Américas", "de": "Amerika", "fr": "Amériques", "ru": "Америка", "it": "Americhe"],
            "Antarctica": ["zh": "南极洲", "en": "Antarctica", "ja": "南極", "ko": "남극", "es": "Antártida", "pt": "Antártida", "de": "Antarktis", "fr": "Antarctique", "ru": "Антарктика", "it": "Antartide"],
            "Arctic": ["zh": "北极地区", "en": "Arctic", "ja": "北極", "ko": "북극", "es": "Ártico", "pt": "Ártico", "de": "Arktis", "fr": "Arctique", "ru": "Арктика", "it": "Artico"],
            "Asia": ["zh": "亚洲", "en": "Asia", "ja": "アジア", "ko": "아시아", "es": "Asia", "pt": "Ásia", "de": "Asien", "fr": "Asie", "ru": "Азия", "it": "Asia"],
            "Atlantic": ["zh": "大西洋地区", "en": "Atlantic", "ja": "大西洋", "ko": "대서양", "es": "Atlántico", "pt": "Atlântico", "de": "Atlantik", "fr": "Atlantique", "ru": "Атлантика", "it": "Atlantico"],
            "Australia": ["zh": "大洋洲", "en": "Oceania", "ja": "オセアニア", "ko": "오세아니아", "es": "Oceanía", "pt": "Oceania", "de": "Ozeanien", "fr": "Océanie", "ru": "Океания", "it": "Oceania"],
            "Europe": ["zh": "欧洲", "en": "Europe", "ja": "ヨーロッパ", "ko": "유럽", "es": "Europa", "pt": "Europa", "de": "Europa", "fr": "Europe", "ru": "Европа", "it": "Europa"],
            "Indian": ["zh": "印度洋地区", "en": "Indian Ocean", "ja": "インド洋", "ko": "인도양", "es": "Océano Índico", "pt": "Oceano Índico", "de": "Indischer Ozean", "fr": "Océan Indien", "ru": "Индийский океан", "it": "Oceano Indiano"],
            "Pacific": ["zh": "太平洋地区", "en": "Pacific", "ja": "太平洋", "ko": "태평양", "es": "Pacífico", "pt": "Pacífico", "de": "Pazifik", "fr": "Pacifique", "ru": "Тихий океан", "it": "Pacifico"]
        ]
        return names[continent]?[language] ?? names[continent]?["en"] ?? continent
    }

    /// Every city ordered by continent heading, keeping `all`'s country/city order
    /// within a continent. Cached per locale: the time zone menu is rebuilt with each
    /// General page (including every Settings search entry), and sorting with
    /// `continentTitle`/`collationKey` inside the comparator dominated that build.
    static var allByContinent: [(header: String, city: TimeZoneCity)] {
        let locale = locale
        let cities = all
        let key = locale.identifier
        lock.lock()
        if let groups = continentGroupsCache[key] {
            lock.unlock()
            return groups
        }
        lock.unlock()
        let groups = cities.enumerated()
            .map { (header: continentTitle(for: $0.element, locale: locale), index: $0.offset, city: $0.element) }
            .sorted { lhs, rhs in
                if lhs.header != rhs.header {
                    return lhs.header.localizedStandardCompare(rhs.header) == .orderedAscending
                }
                return lhs.index < rhs.index
            }
            .map { (header: $0.header, city: $0.city) }
        lock.lock()
        continentGroupsCache[key] = groups
        lock.unlock()
        return groups
    }

    static func grouped(_ cities: [TimeZoneCity], locale: Locale = locale) -> [(header: String, city: TimeZoneCity)] {
        cities.map { (continentTitle(for: $0, locale: locale), $0) }
    }

    static func matches(_ city: TimeZoneCity, query: String, now: Date = Date()) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased().replacingOccurrences(of: "−", with: "-")
        if query.isEmpty || city.searchKey.contains(query) { return true }
        let offsetQuery = query.hasPrefix("utc") ? String(query.dropFirst(3)) : query
        guard offsetQuery.first == "+" || offsetQuery.first == "-",
              offsetQuery.dropFirst().allSatisfy({ $0.isNumber || $0 == ":" }),
              let zone = TimeZone(identifier: city.identifier) else { return false }
        let minutes = zone.secondsFromGMT(for: now) / 60
        let sign = minutes < 0 ? "-" : "+"
        let short = "\(sign)\(abs(minutes) / 60)"
        let full = String(format: "%@%02d:%02d", sign, abs(minutes) / 60, abs(minutes) % 60)
        return [short, full, "utc" + short, "utc" + full].contains { $0.hasPrefix(query) }
    }
}

/// Resolves the user's refresh-interval choices into the values actually used.
/// Per-source floors and trailing-refresh counts come from `QuotaConstants`.
enum RefreshPolicy {
    /// Shortest automatic official request interval a source allows.
    static func officialMinimumInterval(for client: AssistantClient) -> TimeInterval {
        client == .claude ? QuotaConstants.automaticRequestMinimumInterval : 0
    }

    /// The selected interval is a desired value; each source never goes below its floor.
    static func officialInterval(selected: TimeInterval, client: AssistantClient) -> TimeInterval {
        max(selected, officialMinimumInterval(for: client))
    }

    /// Fixed trailing window after a task ends: a set number of refreshes at the active interval.
    static func officialPostTaskDuration(selected: TimeInterval, client: AssistantClient) -> TimeInterval {
        TimeInterval(QuotaConstants.officialPostTaskRefreshCount) * officialInterval(selected: selected, client: client)
    }

    static func apiPostTaskDuration(interval: TimeInterval) -> TimeInterval {
        TimeInterval(QuotaConstants.apiPostTaskRefreshCount) * interval
    }
}

/// How long a reading from each Claude source stays valid, in seconds.
struct ClaudeSourceValidity: Equatable {
    var oauth: TimeInterval
    var mod: TimeInterval

    static let defaults = ClaudeSourceValidity(oauth: 600, mod: 120)

    func seconds(for source: StatusSlotLiveSource) -> TimeInterval {
        switch source {
        case .oauthAPI: return oauth
        case .mod: return mod
        }
    }
}
