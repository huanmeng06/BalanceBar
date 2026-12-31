import AppKit

/// Search hiding is tracked separately from business `isHidden`.
/// AppKit may echo `isHidden` while search is mutating layout; those writes
/// must not be stored as business visibility.
enum DashboardSearchVisibility {
    static var isMutatingSearchVisibility = false
    private static var businessKey: UInt8 = 0
    private static var searchKey: UInt8 = 0

    @discardableResult
    static func withSearchVisibilityMutation<T>(_ body: () throws -> T) rethrows -> T {
        let previous = isMutatingSearchVisibility
        isMutatingSearchVisibility = true
        defer { isMutatingSearchVisibility = previous }
        return try body()
    }

    static func writeHidden(_ view: NSView, _ hidden: Bool, superSetter: (Bool) -> Void) {
        if isMutatingSearchVisibility {
            superSetter(hidden)
            return
        }
        let wasBusinessHidden = isBusinessHidden(view)
        setBusinessHidden(view, hidden)
        superSetter(isEffectivelyHidden(view))
        if wasBusinessHidden != hidden {
            reconcileDerivedSeparators(around: view)
            DashboardKeyViewLoop.invalidate(view.window)
        }
        if wasBusinessHidden, !hidden, !isEffectivelyHidden(view) {
            revealSearchHiddenSectionAncestors(of: view)
            if view.identifier != DashboardPageSearch.emptyStateIdentifier {
                hideSearchEmptyState(from: view)
            }
            reconcileDerivedSeparators(around: view)
            DashboardKeyViewLoop.invalidate(view.window)
        }
    }

    static func setBusinessHidden(_ view: NSView, _ hidden: Bool) {
        objc_setAssociatedObject(view, &businessKey, hidden, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    static func setSearchHidden(_ view: NSView, _ hidden: Bool) {
        objc_setAssociatedObject(view, &searchKey, hidden, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    static func isSearchHidden(_ view: NSView) -> Bool {
        objc_getAssociatedObject(view, &searchKey) as? Bool ?? false
    }

    static func storedBusinessHidden(_ view: NSView) -> Bool? {
        objc_getAssociatedObject(view, &businessKey) as? Bool
    }

    static func isBusinessHidden(_ view: NSView) -> Bool {
        if view is NSBox {
            return false
        }
        if let stored = storedBusinessHidden(view) {
            return stored
        }
        return view.isHidden && !isSearchHidden(view)
    }

    static func isEffectivelyHidden(_ view: NSView) -> Bool {
        isBusinessHidden(view) || isSearchHidden(view)
    }

    static func restoreBusinessHidden(_ view: NSView) {
        let hidden = isBusinessHidden(view)
        withSearchVisibilityMutation {
            view.isHidden = hidden
        }
    }

    static func restoreCollapsedStackVisibility(_ view: NSView) {
        guard let stack = view.superview as? NSStackView,
              stack.arrangedSubviews.contains(view),
              stack.visibilityPriority(for: view) == .notVisible else {
            return
        }
        stack.setVisibilityPriority(.mustHold, for: view)
    }

    private static func revealSearchHiddenSectionAncestors(of view: NSView) {
        var current = view.superview
        while let ancestor = current {
            if isSearchableSection(ancestor), isSearchHidden(ancestor), !isBusinessHidden(ancestor) {
                setSearchHidden(ancestor, false)
                withSearchVisibilityMutation {
                    restoreCollapsedStackVisibility(ancestor)
                    ancestor.isHidden = false
                }
            }
            current = ancestor.superview
        }
    }

    private static func hideSearchEmptyState(from view: NSView) {
        var root: NSView = view
        while let parent = root.superview {
            root = parent
        }
        hideSearchEmptyState(in: root)
    }

    private static func hideSearchEmptyState(in view: NSView) {
        if view.identifier == DashboardPageSearch.emptyStateIdentifier {
            withSearchVisibilityMutation {
                view.isHidden = true
            }
            return
        }
        for child in view.subviews {
            hideSearchEmptyState(in: child)
        }
        if let stack = view as? NSStackView {
            for arranged in stack.arrangedSubviews {
                hideSearchEmptyState(in: arranged)
            }
        }
    }

    static func reconcileDerivedSeparators(around view: NSView) {
        if let section = SettingsSectionView.enclosing(view) {
            section.reconcileSeparators()
            return
        }
        guard let stack = view.superview as? NSStackView else { return }
        reconcileDerivedSeparators(in: stack)
    }

    static func reconcileDerivedSeparators(in stack: NSStackView) {
        if let section = SettingsSectionView.enclosing(stack) {
            section.reconcileSeparators()
            return
        }
        let contentViews = stack.arrangedSubviews.filter { !($0 is NSBox) }
        let separators = stack.arrangedSubviews.filter { $0 is NSBox }
        reconcileDerivedSeparators(contentViews: contentViews, separators: separators)
    }

    /// A hairline after row N is shown when that row is expanded and any later
    /// content row is also expanded. Hidden rows in between do not consume the
    /// line.
    static func reconcileDerivedSeparators(contentViews: [NSView], separators: [NSView]) {
        for (index, separator) in separators.enumerated() {
            let shouldShow: Bool
            if index < contentViews.count {
                let previousVisible = !isCollapsedForSearchLayout(contentViews[index])
                let hasVisibleAfter = index + 1 < contentViews.count
                    && contentViews[(index + 1)...].contains { !isCollapsedForSearchLayout($0) }
                shouldShow = previousVisible && hasVisibleAfter
            } else {
                shouldShow = false
            }
            applyDerivedSeparatorHidden(separator, hidden: !shouldShow)
        }
    }

    private static func applyDerivedSeparatorHidden(_ separator: NSView, hidden: Bool) {
        objc_setAssociatedObject(separator, &businessKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        setSearchHidden(separator, false)
        withSearchVisibilityMutation {
            if let stack = separator.superview as? NSStackView,
               stack.arrangedSubviews.contains(separator) {
                stack.setVisibilityPriority(.mustHold, for: separator)
            }
            separator.isHidden = hidden
        }
        DashboardSettingsComponents.invalidateHostedSettingsRowHeight(for: separator)
    }

    static func isCollapsedForSearchLayout(_ view: NSView) -> Bool {
        if isEffectivelyHidden(view) || view.isHidden {
            return true
        }
        if let stack = view.superview as? NSStackView,
           stack.arrangedSubviews.contains(view),
           stack.visibilityPriority(for: view) == .notVisible {
            return true
        }
        return false
    }

    private static func isSearchableSection(_ view: NSView) -> Bool {
        view is SettingsSectionView || view.identifier == DashboardPageSearch.sectionIdentifier
    }
}

/// Dashboard settings search: toolbar query interpretation, page filtering,
/// and cross-section jump catalog. Empty results reuse SettingsSectionView.
/// The catalog is a candidate list only; live pages re-check business visibility.
enum DashboardPageSearch {
    static let sectionIdentifier = NSUserInterfaceItemIdentifier("dashboard.settings.section")
    static let rowIdentifier = NSUserInterfaceItemIdentifier("dashboard.settings.row")
    static let emptyStateIdentifier = NSUserInterfaceItemIdentifier("dashboard.search.emptyState")
    static let aboutContentIdentifier = NSUserInterfaceItemIdentifier("dashboard.about.content")
    static let globalSearchGroupIdentifier = NSUserInterfaceItemIdentifier("dashboard.search.globalGroup")
    private static var searchableRowKey: UInt8 = 0
    private static let normalizedTextCache = NSCache<NSString, NSString>()

    enum MatchKind: Sendable {
        case contains
    }

    struct Match: Equatable, Comparable, Sendable {
        let kind: MatchKind
        let relevance: Double

        init(kind: MatchKind, relevance: Double = 0) {
            self.kind = kind
            self.relevance = relevance
        }

        static func < (lhs: Match, rhs: Match) -> Bool {
            return lhs.relevance < rhs.relevance
        }
    }

    static func matches(_ text: String, query: String) -> Bool {
        bestMatch(texts: [text], query: query) != nil
    }

    /// Localization source used by search. Layout-only tokens must not
    /// participate in matching: word joiners and non-breaking spaces are
    /// visual grouping, not part of the query.
    static func semanticSearchText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{2060}", with: "")
            .replacingOccurrences(of: "\u{00A0}", with: " ")
    }

    static func bestMatch(
        texts: [String],
        supportingTexts: [String] = [],
        query: String
    ) -> Match? {
        let needle = semanticSearchText(query)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        let values = (texts + supportingTexts).map(semanticSearchText)
        guard values.contains(where: { $0.localizedStandardContains(needle) }) else {
            return nil
        }
        return Match(kind: .contains, relevance: 1)
    }

    static func normalize(_ text: String) -> String {
        if let cached = normalizedTextCache.object(forKey: text as NSString) {
            return cached as String
        }
        let widthFolded = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        let folded = widthFolded.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: .current
        )
        let normalized = folded
            .split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
        normalizedTextCache.setObject(normalized as NSString, forKey: text as NSString)
        return normalized
    }

    /// Marks a row as searchable without requiring `identifier` to stay
    /// `rowIdentifier`. Production rows may overwrite the factory identifier.
    static func markSearchableRow(_ view: NSView) {
        objc_setAssociatedObject(view, &searchableRowKey, true, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    static func isSearchableRow(_ view: NSView) -> Bool {
        if view is SettingsRowView {
            return true
        }
        if objc_getAssociatedObject(view, &searchableRowKey) as? Bool == true {
            return true
        }
        return view.identifier == rowIdentifier
    }

    static func matchDocuments(
        _ documents: [DashboardSearchDocument],
        query: String,
        isCancelled: @Sendable () -> Bool = { false }
    ) -> [DashboardSearchMatchResult] {
        var matches: [DashboardSearchMatchResult] = []
        matches.reserveCapacity(documents.count / 4)
        for document in documents {
            if isCancelled() { return [] }
            guard document.businessVisible,
                  let match = bestMatch(
                    texts: document.texts,
                    supportingTexts: document.supportingTexts,
                    query: query
                  ) else {
                continue
            }
            matches.append(
                DashboardSearchMatchResult(documentID: document.id, match: match)
            )
        }
        return matches.sorted {
            if $0.match != $1.match { return $0.match > $1.match }
            return $0.documentID < $1.documentID
        }
    }
}

enum DashboardPageSearchMode: Sendable {
    /// Settings pages: section headings, row titles, subtitles and the
    /// current-language contents of row controls.
    case titles
    /// Provider detail and About: currently visible copy.
    case visibleCopy
}

/// Immutable search input prepared on the main thread and consumed by the
/// background matcher. It intentionally contains no AppKit objects.
struct DashboardSearchDocument: Sendable {
    let id: String
    let sectionID: String?
    let texts: [String]
    let supportingTexts: [String]
    let businessVisible: Bool
    let order: Int
}

struct DashboardSearchMatchResult: Sendable {
    let documentID: String
    let match: DashboardPageSearch.Match
}

enum DashboardSettingsSearchCatalog {
    private static let languageKey = LocalizationKey.keyDashboardGeneralAndRefreshPagesLanguage
    private static let keysRequiringArguments: Set<String> = [
        "dashboard.advanced.page.egress_guard_detected_listed",
        "dashboard.advanced.page.egress_guard_detected_unlisted",
        "dashboard.refresh.official_every_seconds",
        "dashboard.about.page.version_value",
        "dashboard.about.page.update_failed",
        "dashboard.about.page.update_recheck_failed",
        "dashboard.about.page.version_release_notes",
        "dashboard.about.page.dev_pull_request",
        "dashboard.about.page.github_actions_build",
        "dashboard.general.and.refresh.pages.current_provider_value",
        "dashboard.general.and.refresh.pages.connection_mode_line",
        "dashboard.general.and.refresh.pages.connection_mode_line_only",
        "dashboard.general.and.refresh.pages.downloading_value",
        "dashboard.general.and.refresh.pages.installing_value",
        "dashboard.general.and.refresh.pages.launch_at_login_requires_approval",
        "dashboard.general.and.refresh.pages.launch_at_login_operation_failed",
        "dashboard.general.and.refresh.pages.launch_with_chatgpt_requires_approval",
        "dashboard.general.and.refresh.pages.launch_with_chatgpt_operation_failed",
        "dashboard.general.and.refresh.pages.new_version_available_value_value",
        "dashboard.general.and.refresh.pages.update_check_failed_try_again_reason",
        "dashboard.general.and.refresh.pages.update_check_failure_reason_http_forbidden_value",
        "dashboard.general.and.refresh.pages.update_check_failure_reason_http_not_found_value",
        "dashboard.general.and.refresh.pages.update_check_failure_reason_http_server_error_value",
        "dashboard.general.and.refresh.pages.update_check_failure_reason_http_status_value",
        "dashboard.general.and.refresh.pages.update_check_failure_reason_http_too_many_requests_value",
        "dashboard.menu.bar.page.animation_frame_rate_cpu_estimate",
        "dashboard.menu.bar.page.animation_frame_rate_cpu_estimate_range",
        "dashboard.menu.bar.page.auto_switch_luna_reserve",
        "dashboard.menu.bar.page.auto_switch_luna_reserve_description",
        "dashboard.menu.bar.page.luna_reserve_reset_time",
        "dashboard.menu.bar.page.luna_reserve_reset_time_description",
        "dashboard.menu.bar.page.luna_reserve_reset_time_luna_reserve",
        "dashboard.menu.page.hide_exhausted_quota_description",
        "dashboard.menu.page.luna_reserve_display_mode",
        "dashboard.menu.page.luna_reserve_display_mode_description"
    ]
    private static var cachedCatalogLanguageKey: String?
    private static var cachedTitlesBySection: [DashboardSection: [String]] = [:]
    private static var cachedSupportingTitlesBySection: [DashboardSection: [String]] = [:]

    /// The language row is the one intentional cross-language entry point.
    /// Every other catalog value comes from the currently selected UI locale.
    static func languageSearchTitles() -> [String] {
        AppLanguage.allCases
            .filter { $0 != .system }
            .map { tr(languageKey, language: $0) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func titles(for section: DashboardSection) -> [String] {
        let languageKey = "\(AppLanguage.selected.rawValue)|\(AppLanguage.resolved.rawValue)"
        if cachedCatalogLanguageKey != languageKey {
            cachedCatalogLanguageKey = languageKey
            cachedTitlesBySection = Dictionary(uniqueKeysWithValues: DashboardSection.allCases.map {
                ($0, buildTitles(for: $0))
            })
            cachedSupportingTitlesBySection = Dictionary(uniqueKeysWithValues: DashboardSection.allCases.map {
                ($0, buildSupportingTitles(for: $0))
            })
        }
        return cachedTitlesBySection[section] ?? []
    }

    /// Explanatory prose that should still find its page, but rank below any page whose own
    /// settings carry the words: the Claude footnote's example mentions "5-hour quota", which
    /// belongs to the menu bar page first.
    static func supportingTitles(for section: DashboardSection) -> [String] {
        _ = titles(for: section) // refreshes both caches for the current language
        return cachedSupportingTitlesBySection[section] ?? []
    }

    private static func buildSupportingTitles(for section: DashboardSection) -> [String] {
        section == .general ? DashboardGeneralPage.claudeSourcesFootnoteSearchCopy() : []
    }

    private static func buildTitles(for section: DashboardSection) -> [String] {
        var values = [section.title]
        values.append(contentsOf: keys(for: section).map { tr($0) })
        values.append(contentsOf: extraTitles(for: section))
        values.append(contentsOf: localizedSettingsCopy(for: section))
        if section == .general {
            values.append(contentsOf: languageSearchTitles())
            values.append(contentsOf: AppPreferences.officialUsageRefreshIntervals.map {
                tr(.keyDashboardOfficialEverySeconds, arguments: [String(Int($0))])
            })
            values.append(contentsOf: AppPreferences.claudeCalibrationIntervals.map {
                tr(.keyClaudeRefreshEveryMinutes, arguments: [String(Int($0 / 60))])
            })
            values.append(contentsOf: DashboardGeneralPage.claudeLoginSearchKeys.map { tr($0) })
        }
        if section == .advanced {
            let minutes = AppPreferences.claudeOAuthValidityOptions + AppPreferences.claudeLocalValidityOptions
            values.append(contentsOf: Set(minutes).sorted().map {
                tr(.keyDashboardAdvancedPageValidityMinutes, arguments: [String(Int($0 / 60))])
            })
            values.append(tr(.keyClaudeTimelineTitle))
            values.append(contentsOf: AppPreferences.claudeCalibrationIntervals.map {
                DashboardAdvancedPage.validityWarning(calibrationInterval: $0)
            })
        }
        return values
    }

    private static func localizedSettingsCopy(for section: DashboardSection) -> [String] {
        localizedSettingsKeys(for: section).map { tr($0) }
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func localizedSettingsKeys(for section: DashboardSection) -> [LocalizationKey] {
        let prefixes: [String]
        switch section {
        case .general:
            prefixes = ["dashboard.general.and.refresh.pages.", "timezone."]
        case .menuBar:
            prefixes = ["dashboard.menu.bar.page."]
        case .menu:
            prefixes = ["dashboard.menu.page."]
        case .advanced:
            prefixes = ["dashboard.advanced.page.", "dashboard.logs.page."]
        case .about:
            prefixes = ["dashboard.about.page."]
        case .notifications:
            prefixes = ["notifications."]
        }
        return LocalizationKey.allCases
            .filter { key in
                prefixes.contains { prefix in key.rawValue.hasPrefix(prefix) }
                    && !keysRequiringArguments.contains(key.rawValue)
            }
    }

    static func matchingSections(
        query: String,
        runtimeTexts: [DashboardSection: [String]] = [:]
    ) -> [DashboardSection] {
        rankedSections(query: query, runtimeTexts: runtimeTexts).map(\.section)
    }

    static func rankedSections(
        query: String,
        runtimeTexts: [DashboardSection: [String]] = [:]
    ) -> [(section: DashboardSection, match: DashboardPageSearch.Match)] {
        var scored: [(section: DashboardSection, match: DashboardPageSearch.Match)] = []
        for section in DashboardSection.allCases {
            let match = DashboardPageSearch.bestMatch(
                texts: titles(for: section) + (runtimeTexts[section] ?? []),
                query: query
            ) ?? DashboardPageSearch.bestMatch(texts: supportingTitles(for: section), query: query).map {
                DashboardPageSearch.Match(kind: $0.kind, relevance: $0.relevance / 2)
            }
            if let match {
                scored.append((section: section, match: match))
            }
        }
        return scored
            .sorted { lhs, rhs in
                if lhs.match != rhs.match { return lhs.match > rhs.match }
                return lhs.section.rawValue < rhs.section.rawValue
            }
    }

    static func match(
        for section: DashboardSection,
        query: String
    ) -> DashboardPageSearch.Match? {
        return DashboardPageSearch.bestMatch(
            texts: titles(for: section),
            query: query
        ) ?? DashboardPageSearch.bestMatch(texts: supportingTitles(for: section), query: query).map {
            DashboardPageSearch.Match(kind: $0.kind, relevance: $0.relevance / 2)
        }
    }

    static func firstMatchingSection(query: String) -> DashboardSection? {
        matchingSections(query: query).first
    }

    static func keys(for section: DashboardSection) -> [LocalizationKey] {
        switch section {
        case .general:
            return [
                .keyDashboardGeneralDataSources,
                .keyDashboardGeneralAndRefreshPagesCcSwitch,
                .keyDashboardGeneralAndRefreshPagesLaunchAtLogin,
                .keyDashboardGeneralAndRefreshPagesSilentLaunch,
                .keyDashboardGeneralAndRefreshPagesLaunchWithChatGPT,
                .keyDashboardGeneralAndRefreshPagesStartup,
                .keyDashboardGeneralAndRefreshPagesRefresh,
                .keyClaudeQuotaCalibration,
                .keyClaudeSourceTagAllClients,
                .keyClaudeSourceTagDesktop,
                .keyClaudeQuotaCalibrationDetail,
                .keyClaudeQuotaCalibrationOffDetail,
                .keyClaudeQuotaCalibrationOffLink,
                .keyClaudeTokenRefreshTitle,
                .keyClaudeTokenRefreshDetail,
                .keyClaudeTokenRefreshOffDetail,
                .keyClaudeTokenRefreshModRequired,
                .keyClaudeTokenRefreshModDetecting,
                .keyClaudeTokenRefreshModUnknown,
                .keyClaudeTokenRefreshStatusOff,
                .keyClaudeTokenRefreshStatusOn,
                .keyClaudeTokenRefreshStatusArmed,
                .keyClaudeTokenRefreshStatusRunning,
                .keyClaudeTokenRefreshStatusPaused,
                .keyClaudeTokenRefreshStatusFailed,
                .keyClaudeTokenRefreshStatusInactive,
                .keyClaudeTokenRefreshReasonLoginInvalid,
                .keyClaudeTokenRefreshReasonNoTargets,
                .keyClaudeTokenRefreshReasonMismatch,
                .keyClaudeTokenRefreshReasonUnsupportedRegion,
                .keyClaudeTokenRefreshReasonCheckFailed,
                .keyClaudeTokenRefreshReasonRouteUnsupported,
                .keyClaudeTokenRefreshReasonClaudeNotFound,
                .keyClaudeTokenRefreshReasonTimedOut,
                .keyClaudeModSyncTitle,
                .keyClaudeModSyncManage,
                .modSyncStatusDetecting,
                .modSyncStatusClaudeMissing,
                .modSyncStatusInboxNotReady,
                .modSyncStatusOtherScope,
                .modSyncStatusDisabled,
                .modSyncStatusRejectedAccount,
                .modSyncStatusRejectedCycle,
                .modSettingsStatusNotInstalled,
                .modSettingsStatusWaiting,
                .modSettingsStatusSilent,
                .modSettingsTitle,
                .modSettingsViewNote,
                .modSettingsManage,
                .modSettingsViewError,
                .modSettingsActionInstall,
                .modSettingsStatusEnabledShort,
                .modCardNotInstalledTitle,
                .modCardOtherScopeTitle,
                .modCardWaitingTitle,
                .modCardSilentTitle,
                .modCardDisabledTitle,
                .modCardClaudeMissingTitle,
                .modCardVersionTooOldTitle,
                .modCardInboxTitle,
                .modCardRejectedTitle,
                .modCardUnknownTitle,
                .modCardInstallFailedTitle,
                .modCardUninstallFailedTitle,
                .modCardRowTitle,
                .modCardRowDescription,
                .modCardLearnMore,
                .keyDashboardOfficialQuotaRefreshFrequency,
                .keyDashboardRefreshOfficialScope,
                .keyDashboardRefreshAPIScope,
                .keyDashboardGeneralAndRefreshPagesBalanceUpdatesDuringTasks,
                .keyDashboardGeneralAndRefreshPagesRefreshNow,
                .keyDashboardGeneralAndRefreshPagesBalanceData,
                .keyDashboardGeneralAndRefreshPagesApplication,
                .keyDashboardGeneralAndRefreshPagesLanguage,
                .keyDashboardGeneralAndRefreshPagesUpdateChannel,
                .keyDashboardGeneralAndRefreshPagesCheckForUpdates3
            ]
        case .menuBar:
            return [
                .keyDashboardMenuBarPagePreview,
                .keyDashboardMenuBarPageCurrentLayout,
                .keyDashboardMenuBarPageIconDisplayMode,
                .keyDashboardMenuBarPageIconDisplayDelay,
                .keyDashboardMenuBarPageQuotaAndReset,
                .keyDashboardMenuBarPageQuotaDisplayPriority,
                .keyDashboardMenuBarPageQuotaValueMode,
                .keyDashboardMenuBarPageQuotaValueRemaining,
                .keyDashboardMenuBarPageQuotaValueUsed,
                .keyDashboardMenuBarPageBalanceAmount,
                .keyDashboardMenuBarPageResetCountdown,
                .keyDashboardMenuBarPageQuotaResetDisplayMode,
                .keyDashboardMenuBarPageIconAndTaskStatus,
                .keyDashboardMenuBarPageAgentIcon,
                .keyDashboardMenuBarPagePlayTheIconAnimationWhileATaskIsRunning,
                .keyDashboardMenuBarPageAnimation,
                .keyDashboardMenuBarPageAnimationFrameRate,
                .keyDashboardMenuBarPageBehavior,
                .keyDashboardMenuBarPageRightClick,
                .keyDashboardMenuBarPageReverseMouseButtons,
                .keyDashboardMenuBarPageLayout,
                .keyDashboardMenuBarPositionAdjustments,
                .keyDashboardMenuBarRequiredDisplay,
                .keyCommonRestoreDefaults,
                .keyDashboardMenuBarPageMenuBarFontSize,
                .keyDashboardMenuBarPageMenuBarIconSize,
                .keyDashboardMenuBarPageIconOffset,
                .keyDashboardMenuBarIconVerticalPositionDetail,
                .keyDashboardMenuBarPageAmountOffset,
                .keyDashboardMenuBarAmountVerticalPositionDetail,
                .keyDashboardMenuBarPageMenuBarWidth,
                .keyDashboardMenuBarItemSpacingDetail
            ]
        case .menu:
            return [
                .keyDashboardMenuPageBalanceDisplay,
                .keyDashboardMenuPageShowBankedReset,
                .keyDashboardMenuPageBankedResetDisplayMode,
                .keyCodexBankedResetTitle,
                .keyDashboardMenuPageShowQuotaProgressBar,
                .keyDashboardMenuPageProgressColorRanges,
                .keyDashboardMenuPageProgressColorEditingMode,
                .keyDashboardMenuBarPageQuotaValueRemaining,
                .keyDashboardMenuBarPageQuotaValueUsed,
                .keyDashboardMenuPageProgressColorRangesUsedDescription,
                .keyDashboardMenuPageDisplayedColors,
                .keyDashboardMenuPageLowBalanceDisplayThreshold,
                .keyDashboardMenuPageProgressBar,
                .keyDashboardMenuPageMenuBehavior,
                .keyDashboardMenuPageQuickSwitch,
                .keyDashboardMenuPageKeepOpenAfterRefresh,
                .keyDashboardMenuPageOpenProject,
                .keyDashboardMenuPageOpenMainWindow,
                .keyDashboardMenuPageOpenChatgpt,
                .keyDashboardMenuPageOpenCcSwitch,
                .keyDashboardMenuPageStatusLinks,
                .keyDashboardMenuPageViewStatus
            ]
        case .advanced:
            return [
                .keyDashboardAdvancedPageSourceValidity,
                .keyDashboardAdvancedPageSourceValidityOauth,
                .keyDashboardAdvancedOfficialValidityDependency,
                .keyClaudeQuotaCalibrationOffLink,
                .keyDashboardAdvancedPageSourceValidityMod,
                .keyDashboardAdvancedPageEgressGuard,
                .keyDashboardAdvancedPageEgressGuardEnabled,
                .keyDashboardAdvancedPageEgressGuardAllowed,
                .keyDashboardAdvancedPageEgressGuardDetect,
                .keyDashboardAdvancedPageDiagnostics,
                .keyDashboardAdvancedPageDebugLog
            ]
        case .about:
            return []
        case .notifications:
            return []
        }
    }

    private static func extraTitles(for section: DashboardSection) -> [String] {
        switch section {
        case .menuBar:
            return [
                DashboardMenuBarPage.requiredDisplayDetail(.keyDashboardMenuBarPageShowsAPercentageOrApiBalance),
                DashboardMenuBarPage.requiredDisplayDetail(.keyDashboardMenuBarPageShowsTheCurrentTaskStatus),
                tr(.keyDashboardMenuBarPageQuotaDisplayPriorityDescription),
                tr(.keyDashboardMenuBarPageFiveHourQuota),
                tr(.keyDashboardMenuBarPageSevenDayQuota)
            ] + DashboardSettingsFormattedCopy.sharedVisibleTexts(for: .menuBar)
        case .about:
            return ["BalanceBar", "CC Switch", "MIT License", "Beta", "Dev"]
        case .general, .menu, .advanced:
            var texts = DashboardSettingsFormattedCopy.sharedVisibleTexts(for: section)
            if section == .advanced { texts.append(DashboardAdvancedPage.officialValidityDetail) }
            if section == .general {
                let cardStates: [RealtimeBoostText] = [
                    .statusDetecting, .cardNotInstalledTitle, .cardOtherScopeTitle, .statusEnabledShort,
                    .cardWaitingTitle, .cardSilentTitle, .cardDisabledTitle, .cardClaudeMissingTitle,
                    .cardVersionTooOldTitle, .cardInboxTitle, .cardRejectedTitle, .cardUnknownTitle,
                    .cardInstallFailedTitle, .cardUninstallFailedTitle,
                ]
                texts += cardStates.map { realtimeBoostLocalize($0) }
                texts.append("BalanceBar Mod")
                texts.append(realtimeBoostLocalize(.cardRowTitle))
                texts.append(realtimeBoostLocalize(.cardRowDescription))
                texts.append(contentsOf: DashboardSettingsFormattedCopy.languageMenuTitles())
                texts.append(contentsOf: Set(TimeZoneCityCatalog.all.map {
                    TimeZoneCityCatalog.continentTitle(for: $0)
                }).sorted())
            }
            return texts
        case .notifications:
            return [
                DashboardSettingsFormattedCopy.restoreDefaultsTitle(),
                tr(.notificationPause),
                tr(.notificationReminderRules)
            ]
        }
    }
}

/// Formatted settings copy that `tr(key)` cannot produce without arguments.
/// Row builders and the candidate catalog both call these functions, so a
/// subtitle that needs arguments cannot enter the page without also entering
/// candidate selection.
enum DashboardSettingsFormattedCopy {
    static func currentProviderValue(_ name: String) -> String {
        tr(
            .keyDashboardGeneralAndRefreshPagesCurrentProviderValue,
            arguments: [name]
        )
    }

    static func ccSwitchConnectionModeName(_ mode: CCSwitchConnectionMode) -> String {
        switch mode {
        case .direct: return tr(.keyDashboardGeneralAndRefreshPagesConnectionModeDirect)
        case .aggregation: return tr(.keyDashboardGeneralAndRefreshPagesConnectionModeAggregation)
        case .proxy: return tr(.keyDashboardGeneralAndRefreshPagesConnectionModeProxy)
        case .unknown: return tr(.keyDashboardGeneralAndRefreshPagesConnectionModeUnknown)
        case .localOfficial: return tr(.keyDashboardGeneralAndRefreshPagesConnectionModeOfficial)
        case .localThirdParty: return tr(.keyDashboardGeneralAndRefreshPagesConnectionModeThirdParty)
        case .requiresCCSwitch: return tr(.keyDashboardGeneralAndRefreshPagesConnectionModeRequiresCcSwitch)
        }
    }

    /// CC Switch's own badge colors for the three modes; `.unknown` keeps the
    /// label's secondary color.
    static func ccSwitchConnectionModeColor(_ mode: CCSwitchConnectionMode) -> NSColor? {
        switch mode {
        case .direct: return NSColor(srgbRed: 0x16 / 255, green: 0x77 / 255, blue: 0xFF / 255, alpha: 1)
        case .aggregation: return NSColor(srgbRed: 0x7B / 255, green: 0x5C / 255, blue: 0xF5 / 255, alpha: 1)
        case .proxy: return NSColor(srgbRed: 0x0D / 255, green: 0x94 / 255, blue: 0x88 / 255, alpha: 1)
        case .localOfficial: return .systemGreen
        case .unknown, .localThirdParty, .requiresCCSwitch: return nil
        }
    }

    /// Object replacement character: one per inline agent mark, matching what
    /// NSTextAttachment contributes to an attributed label's `stringValue`.
    private static let attachmentCharacter = "\u{FFFC}"

    /// One agent line of the CC Switch row detail.
    private struct CCSwitchAgentLine {
        let markResource: String
        let appName: String
        let summary: CCSwitchConnectionSummary
    }

    private static func ccSwitchAgentLines(_ summaries: CCSwitchConnectionSummaries) -> [CCSwitchAgentLine] {
        [
            CCSwitchAgentLine(markResource: "CodexIcon", appName: AssistantClient.codex.displayName, summary: summaries.codex),
            CCSwitchAgentLine(markResource: "Claude", appName: AssistantClient.claude.displayName, summary: summaries.claude),
            CCSwitchAgentLine(markResource: "GrokIdle", appName: AssistantClient.grok.displayName, summary: summaries.grok)
        ].filter { $0.summary.isVisible }
    }

    /// Provider names beside the mode, capped at two plus a localized
    /// "and more" suffix. Aggregation shows the stack members (default route
    /// first); other modes show the current provider.
    static let ccSwitchMaximumProviderNames = 2

    private static func ccSwitchProviderList(_ names: [String]) -> String {
        guard !names.isEmpty else { return "" }
        let joiner: String
        switch AppLanguage.resolved {
        case .simplifiedChinese, .traditionalChineseTaiwan, .traditionalChineseHongKong, .japanese:
            joiner = "、"
        default:
            joiner = ", "
        }
        var list = names.prefix(ccSwitchMaximumProviderNames).joined(separator: joiner)
        if names.count > ccSwitchMaximumProviderNames {
            list += tr(.keyDashboardGeneralAndRefreshPagesConnectionModeMore)
        }
        return list
    }

    private static func ccSwitchLineText(appName: String, summary: CCSwitchConnectionSummary) -> String {
        let modeName = ccSwitchConnectionModeName(summary.mode)
        let providers: String
        switch summary.mode {
        case .localOfficial: providers = tr(.keyDashboardGeneralAndRefreshPagesConnectionModeLocalSignIn)
        case .localThirdParty: providers = tr(.keyDashboardGeneralAndRefreshPagesConnectionModeRequiresCcSwitch)
        default: providers = ccSwitchProviderList(summary.providerNames)
        }
        if providers.isEmpty {
            return tr(.keyDashboardGeneralAndRefreshPagesConnectionModeLineOnly, arguments: [appName, modeName])
        }
        return tr(.keyDashboardGeneralAndRefreshPagesConnectionModeLine, arguments: [appName, modeName, providers])
    }

    /// Plain text of the mounted CC Switch row detail, one line per agent.
    /// Each leading mark is an object-replacement character so search and the
    /// corpus tests see exactly the label's `stringValue`.
    static func ccSwitchConnectionPlainText(_ summaries: CCSwitchConnectionSummaries) -> String {
        ccSwitchAgentLines(summaries)
            .map { attachmentCharacter + " " + ccSwitchLineText(appName: $0.appName, summary: $0.summary) }
            .joined(separator: "\n")
    }

    /// The mounted CC Switch row detail: one line per agent, each led by its
    /// bundled mark, with the mode word bolded in CC Switch's badge color.
    /// Base runs leave the color to the field's dynamic textColor; only mode
    /// spans carry explicit colors.
    static func ccSwitchConnectionDetail(_ summaries: CCSwitchConnectionSummaries) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: 12)
        let result = NSMutableAttributedString()
        for (index, agent) in ccSwitchAgentLines(summaries).enumerated() {
            if index > 0 { result.append(NSAttributedString(string: "\n")) }
            let lineText = ccSwitchLineText(appName: agent.appName, summary: agent.summary)
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineBreakMode = DashboardSettingsComponents.settingsSubtitleLineBreakMode(for: lineText)
            let line = NSMutableAttributedString()
            if let image = AgentMark.image(named: agent.markResource, pointSize: font.pointSize + 1) {
                let attachment = NSTextAttachment()
                attachment.attachmentCell = AgentMarkAttachmentCell(
                    image: image,
                    tintsWithLabel: agent.markResource != "Claude",
                    // The cell ignores attachment.bounds for baseline layout;
                    // drop the mark so it centers on the text mass.
                    baselineOffset: -(image.size.height - font.capHeight) / 2 + 0.9
                )
                line.append(NSAttributedString(attachment: attachment))
            } else {
                line.append(NSAttributedString(string: attachmentCharacter))
            }
            line.append(NSAttributedString(string: " " + lineText, attributes: [.font: font, .paragraphStyle: paragraph]))
            let modeName = ccSwitchConnectionModeName(agent.summary.mode)
            let modeRange = (line.string as NSString).range(of: modeName)
            var emphasis: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: font.pointSize, weight: .bold)
            ]
            if let color = ccSwitchConnectionModeColor(agent.summary.mode) {
                emphasis[.foregroundColor] = color
            }
            if modeRange.location != NSNotFound {
                line.addAttributes(emphasis, range: modeRange)
            }
            result.append(line)
        }
        return result
    }

    static func autoSwitchLunaReserveTitle() -> String {
        tr(
            .keyDashboardMenuBarPageAutoSwitchLunaReserve,
            arguments: [tr(.keyLunaReserveTitle)]
        )
    }

    static func autoSwitchLunaReserveDescription() -> String {
        tr(
            .keyDashboardMenuBarPageAutoSwitchLunaReserveDescription,
            arguments: [tr(.keyLunaReserveTitle)]
        )
    }

    static func lunaReserveResetTimeTitle() -> String {
        tr(
            .keyDashboardMenuBarPageLunaReserveResetTime,
            arguments: [tr(.keyLunaReserveTitle)]
        )
    }

    static func lunaReserveResetTimeDescription() -> String {
        tr(
            .keyDashboardMenuBarPageLunaReserveResetTimeDescription,
            arguments: [tr(.keyLunaReserveTitle)]
        )
    }

    static func lunaReserveResetTimeModeTitle(_ mode: LunaReserveResetTimeMode) -> String {
        switch mode {
        case .lunaReserve:
            return tr(
                .keyDashboardMenuBarPageLunaReserveResetTimeLunaReserve,
                arguments: [tr(.keyLunaReserveTitle)]
            )
        case .originalQuota:
            return tr(.keyDashboardMenuBarPageLunaReserveResetTimeOriginalQuota)
        }
    }

    static func menuLunaReserveDisplayModeTitle() -> String {
        tr(
            .keyDashboardMenuPageLunaReserveDisplayMode,
            arguments: [tr(.keyLunaReserveTitle)]
        )
    }

    static func menuLunaReserveDisplayModeDescription() -> String {
        tr(
            .keyDashboardMenuPageLunaReserveDisplayModeDescription,
            arguments: [tr(.keyLunaReserveTitle)]
        )
    }

    static func hideExhaustedQuotaDescription() -> String {
        tr(
            .keyDashboardMenuPageHideExhaustedQuotaDescription,
            arguments: [tr(.keyLunaReserveTitle)]
        )
    }

    static func lunaReserveDisplayModeTitle(_ mode: LunaReserveDisplayMode) -> String {
        switch mode {
        case .disabled:
            return tr(.keyDashboardMenuPageLunaReserveDisplayModeDisabled)
        case .whenQuotaExhausted:
            return tr(.keyDashboardMenuPageLunaReserveDisplayModeWhenQuotaExhausted)
        case .always:
            return tr(.keyDashboardMenuPageLunaReserveDisplayModeAlways)
        }
    }

    static func restoreDefaultsTitle() -> String {
        tr(.keyCommonRestoreDefaults)
    }

    static func statusLinksRestoreDefaultsTitle() -> String {
        tr(.keyStatusLinksEditorRestoreDefaults)
    }

    /// Titles shown in the language popup. The row matcher searches these
    /// item titles, including Follow System, in addition to the translated
    /// word for Language.
    static func languageMenuTitles() -> [String] {
        AppLanguage.allCases.map(\.localizedTitle)
    }

    static func sharedVisibleTexts(for section: DashboardSection) -> [String] {
        switch section {
        case .menuBar:
            return [
                autoSwitchLunaReserveTitle(),
                autoSwitchLunaReserveDescription(),
                lunaReserveResetTimeTitle(),
                lunaReserveResetTimeDescription()
            ] + LunaReserveResetTimeMode.allCases.map { lunaReserveResetTimeModeTitle($0) }
        case .menu:
            return [
                menuLunaReserveDisplayModeTitle(),
                menuLunaReserveDisplayModeDescription(),
                hideExhaustedQuotaDescription(),
                restoreDefaultsTitle(),
                statusLinksRestoreDefaultsTitle()
            ] + LunaReserveDisplayMode.allCases.map { lunaReserveDisplayModeTitle($0) }
        case .general, .advanced, .about, .notifications:
            return []
        }
    }
}

/// Dynamic values the row matcher can see and the static catalog cannot
/// know ahead of time. Argument-bearing localized copy is not listed here;
/// `DashboardSettingsFormattedCopy` puts that copy in the static catalog.
enum DashboardSettingsSearchRuntime {
    static func textsBySection(
        updateState: UpdateCheckState,
        balanceDisplayThreshold: Double,
        statusLinks: [StatusLink],
        menuBarIconOffsetY: Double,
        menuBarAmountOffsetY: Double,
        menuBarWidthAdjustment: Double,
        animationMode: MenuBarAnimationMode,
        animationFrameRate: Int,
        menuBarPreviewPrimary: String,
        menuBarPreviewSecondary: String,
        ccSwitchConnectionSummaries: CCSwitchConnectionSummaries = .unknown,
        timeZoneTitle: String = TimeZoneCityCatalog.displayTitle(for: .system)
    ) -> [DashboardSection: [String]] {
        let update = DashboardUpdatePresentation.make(for: updateState)
        let frameRate = MenuBarAnimationTiming.clampedFrameRate(animationFrameRate)
        return [
            .general: nonempty([
                DashboardSettingsFormattedCopy.ccSwitchConnectionPlainText(ccSwitchConnectionSummaries),
                update.subtitle,
                update.buttonTitle,
                timeZoneTitle
            ]),
            .menuBar: nonempty(
                [
                    menuBarPreviewPrimary,
                    menuBarPreviewSecondary,
                    String(frameRate),
                    DashboardMenuBarPage.animationFrameRateSubtitle(
                        mode: animationMode,
                        fps: frameRate
                    ),
                    DashboardMenuBarLayoutSection.signedPointText(menuBarIconOffsetY),
                    DashboardMenuBarLayoutSection.signedPointText(menuBarAmountOffsetY),
                    DashboardMenuBarLayoutSection.signedPointText(menuBarWidthAdjustment)
                ]
            ),
            .menu: nonempty(
                [DashboardMenuPage.formattedBalanceDisplayThreshold(balanceDisplayThreshold)]
                    + statusLinks.flatMap { [$0.title, $0.url] }
            )
        ]
    }

    private static func nonempty(_ values: [String]) -> [String] {
        values.filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

}

/// Deterministic counters used by search regression tests. They describe
/// structural work, rather than timing, so CI can enforce the steady-state
/// query contract without relying on a machine-specific performance budget.
/// Search scroll correction must not call `layoutIfNeeded` itself. This
/// counter only moves for the first projection pass inside the filter.
enum DashboardPageSearchDiagnostics {
    static var searchIndexBuildCount = 0
    static var synchronousLayoutCount = 0
    static var globalSearchPagesMaterializedCount = 0

    static func reset() {
        searchIndexBuildCount = 0
        synchronousLayoutCount = 0
        globalSearchPagesMaterializedCount = 0
    }
}

final class DashboardPageSearchFilter {
    var statusLinks: [StatusLink] = []
    private final class SearchIndex {
        weak var root: NSView?
        let sections: [NSView]
        let rowsBySection: [ObjectIdentifier: [NSView]]
        let globalSearchGroups: [NSView]
        let documents: [DashboardSearchDocument]
        let documentIDByView: [ObjectIdentifier: String]
        let topLevelDocumentIDs: [String]
        let visibleCopyByView: [ObjectIdentifier: [String]]
        let topLevelVisibleCopy: [String]

        init(
            root: NSView,
            sections: [NSView],
            rowsBySection: [ObjectIdentifier: [NSView]],
            globalSearchGroups: [NSView],
            documents: [DashboardSearchDocument],
            documentIDByView: [ObjectIdentifier: String],
            topLevelDocumentIDs: [String],
            visibleCopyByView: [ObjectIdentifier: [String]],
            topLevelVisibleCopy: [String]
        ) {
            self.root = root
            self.sections = sections
            self.rowsBySection = rowsBySection
            self.globalSearchGroups = globalSearchGroups
            self.documents = documents
            self.documentIDByView = documentIDByView
            self.topLevelDocumentIDs = topLevelDocumentIDs
            self.visibleCopyByView = visibleCopyByView
            self.topLevelVisibleCopy = topLevelVisibleCopy
        }
    }

    private let searchIndexes = NSMapTable<NSView, SearchIndex>.strongToStrongObjects()
    private var activeSearchIndex: SearchIndex?
    private var activeDocumentMatches: Set<String>?
    private var needsInitialProjectionLayout = true
    private weak var highlightedAboutCopyButton: ModCopyButton?
    private let hiddenBySearch = NSHashTable<NSView>.weakObjects()
    private let originalStackVisibilityPriority = NSMapTable<NSView, NSNumber>.weakToStrongObjects()
    private let originalStackParent = NSMapTable<NSView, NSStackView>.strongToWeakObjects()
    private let originalStackIndex = NSMapTable<NSView, NSNumber>.weakToStrongObjects()
    private let originalStackWidthConstraint = NSMapTable<NSView, NSLayoutConstraint>.strongToStrongObjects()

    func invalidateSearchIndex() {
        searchIndexes.removeAllObjects()
        activeSearchIndex = nil
        activeDocumentMatches = nil
    }

    func resetSearchState() {
        highlightedAboutCopyButton?.searchHighlighted = false
        highlightedAboutCopyButton = nil
        restoreSearchHiddens()
        invalidateSearchIndex()
        activeDocumentMatches = nil
    }

    func requestVisibilityReset() {
        invalidateSearchIndex()
    }

    func prepareForDataRefresh() {
        // Refreshing the search data must not clear the visible projection.
        // The old match set remains on screen until the replacement match set
        // is ready; restoring every search-hidden view here creates a visible
        // unfiltered frame during dashboard refreshes.
        invalidateSearchIndex()
    }

    func markSearchStructureChanged() {
        // New global-search groups can be attached while an older query is
        // already projected. Keep that projection mounted while rebuilding
        // the index; query clearing and root teardown are the paths that
        // intentionally restore search-hidden views.
        invalidateSearchIndex()
        needsInitialProjectionLayout = true
    }

    func searchDocuments(
        for root: NSView,
        mode: DashboardPageSearchMode
    ) -> [DashboardSearchDocument] {
        let documents = index(for: root).documents
        guard case .visibleCopy = mode else { return documents }
        return documents
    }

    @discardableResult
    func apply(
        query: String,
        to root: NSView,
        pageTitle: String,
        mode: DashboardPageSearchMode,
        matchedDocumentIDs: Set<String>? = nil
    ) -> Bool {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let copy = needle.isEmpty ? nil : collectSections(in: root).lazy.compactMap {
            self.aboutCopyButton(in: $0)
        }.first { button in
            guard let label = button.accessibilityLabel() else { return false }
            return DashboardPageSearch.matches(label, query: needle)
        }
        if copy !== highlightedAboutCopyButton {
            highlightedAboutCopyButton?.searchHighlighted = false
            highlightedAboutCopyButton = copy
            copy?.searchHighlighted = true
        }
        let pageTitleMatches = !needle.isEmpty
            && DashboardPageSearch.matches(pageTitle, query: needle)
        if needle.isEmpty || pageTitleMatches {
            restoreSearchHiddens()
        }
        let searchIndex = index(for: root)
        activeSearchIndex = searchIndex
        activeDocumentMatches = matchedDocumentIDs
        defer {
            activeSearchIndex = nil
            activeDocumentMatches = nil
        }
        // Search-hidden rows remain in the index even when NSStackView has
        // detached them. Filtering can therefore restore or collapse only
        // the result-set delta instead of rebuilding the whole projection.
        if needle.isEmpty {
            setEmptyStateHidden(true, in: root)
            restoreAboutContent(in: root)
            refreshSearchSectionHeights(in: root)
            return true
        }
        if pageTitleMatches {
            setEmptyStateHidden(true, in: root)
            restoreAboutContent(in: root)
            refreshSearchSectionHeights(in: root)
            return true
        }

        let matched: Bool
        switch mode {
        case .titles:
            matched = applyTitleFilter(query: needle, to: root)
        case .visibleCopy:
            matched = applyVisibleCopyFilter(query: needle, to: root)
        }
        synchronizeGlobalSearchGroups(in: root)
        setEmptyStateHidden(matched, in: root)
        if !matched {
            hideAboutContentIfPresent(in: root)
        } else {
            restoreAboutContent(in: root)
        }
        root.needsLayout = true
        refreshSearchSectionHeights(in: root)
        return matched
    }

    private func synchronizeGlobalSearchGroups(in root: NSView) {
        for group in globalSearchGroups(in: root) {
            let hasVisibleSection = containsVisibleSearchSection(in: group)
            if hasVisibleSection {
                _ = restoreSearchHiddenView(group)
            } else {
                hideForSearch(group)
            }
        }
    }

    private func globalSearchGroups(in view: NSView) -> [NSView] {
        if let activeSearchIndex, activeSearchIndex.root === view {
            return activeSearchIndex.globalSearchGroups
        }
        var result: [NSView] = []
        var visited = Set<ObjectIdentifier>()
        func visit(_ candidate: NSView) {
            let identity = ObjectIdentifier(candidate)
            guard visited.insert(identity).inserted else { return }
            if candidate.identifier == DashboardPageSearch.globalSearchGroupIdentifier {
                result.append(candidate)
            }
            for child in candidate.subviews {
                visit(child)
            }
            if let stack = candidate as? NSStackView {
                for arranged in stack.arrangedSubviews {
                    visit(arranged)
                }
            }
        }
        visit(view)
        return result
    }

    private func containsVisibleSearchSection(in view: NSView) -> Bool {
        if let section = view as? SettingsSectionView {
            return !DashboardSearchVisibility.isEffectivelyHidden(section)
                && !DashboardSearchVisibility.isBusinessHidden(section)
        }
        var descendants = view.subviews
        if let stack = view as? NSStackView {
            descendants.append(contentsOf: stack.arrangedSubviews)
        }
        return descendants.contains { containsVisibleSearchSection(in: $0) }
    }

    private func refreshSearchSectionHeights(in root: NSView) {
        if globalSearchGroups(in: root).isEmpty {
            for section in collectSections(in: root) {
                (section as? SettingsSectionView)?
                    .updateSearchNaturalHeightConstraintForCurrentVisibility()
            }
        }
        root.needsLayout = true
        if needsInitialProjectionLayout {
            DashboardPageSearchDiagnostics.synchronousLayoutCount += 1
            root.layoutSubtreeIfNeeded()
            needsInitialProjectionLayout = false
        }
    }

    func pageContainsMatch(
        query: String,
        in root: NSView,
        pageTitle: String,
        mode: DashboardPageSearchMode
    ) -> Bool {
        pageMatch(query: query, in: root, pageTitle: pageTitle, mode: mode) != nil
    }

    func pageMatch(
        query: String,
        in root: NSView,
        pageTitle: String,
        mode: DashboardPageSearchMode
    ) -> DashboardPageSearch.Match? {
        let searchIndex = index(for: root)
        activeSearchIndex = searchIndex
        defer { activeSearchIndex = nil }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !needle.isEmpty else { return nil }
        var best = DashboardPageSearch.bestMatch(texts: [pageTitle], query: needle)
        func keepBest(_ candidate: DashboardPageSearch.Match?) {
            guard let candidate else { return }
            if best == nil || candidate > best! { best = candidate }
        }
        switch mode {
        case .titles:
            for section in collectSections(in: root) {
                keepBest(DashboardPageSearch.bestMatch(texts: sectionWideTexts(section), query: needle))
                for row in rows(in: section) {
                    keepBest(rowMatch(row, query: needle, includeVisibleCopy: false, sectionHeading: sectionHeading(section)))
                }
            }
        case .visibleCopy:
            let sections = collectSections(in: root)
            for section in sections {
                keepBest(DashboardPageSearch.bestMatch(texts: sectionWideTexts(section), query: needle))
                for row in rows(in: section) {
                    keepBest(rowMatch(row, query: needle, includeVisibleCopy: true, sectionHeading: sectionHeading(section)))
                }
            }
            for copy in visibleCopy(in: root, skipping: sections) {
                keepBest(DashboardPageSearch.bestMatch(texts: [copy], query: needle))
            }
        }
        return best
    }

    private func applyTitleFilter(query: String, to root: NSView) -> Bool {
        let sections = collectSections(in: root)
        guard !sections.isEmpty else {
            return applyVisibleCopyFilter(query: query, to: root)
        }
        var anyMatch = false
        for section in sections {
            let result = applySectionFilter(section, query: query, includeVisibleCopy: false)
            if result.countsAsHit {
                _ = restoreSearchHiddenView(section)
                anyMatch = true
            } else if result.hideSectionForSearch {
                hideForSearch(section)
            }
        }
        return anyMatch
    }

    private func applyVisibleCopyFilter(query: String, to root: NSView) -> Bool {
        let sections = collectSections(in: root)
        if sections.isEmpty {
            let matched: Bool
            if let activeDocumentMatches,
               let index = activeSearchIndex {
                matched = index.topLevelDocumentIDs.contains {
                    activeDocumentMatches.contains($0)
                }
            } else {
                matched = (activeSearchIndex?.topLevelVisibleCopy ?? visibleCopy(in: root)).contains {
                    DashboardPageSearch.matches($0, query: query)
                }
            }
            if !matched {
                hideAboutContentIfPresent(in: root)
            }
            return matched
        }
        var anyMatch = false
        for section in sections {
            let result = applySectionFilter(section, query: query, includeVisibleCopy: true)
            if result.countsAsHit {
                _ = restoreSearchHiddenView(section)
                anyMatch = true
            } else if result.hideSectionForSearch {
                hideForSearch(section)
            }
        }
        var topLevelCopy = activeSearchIndex?.topLevelVisibleCopy
            ?? visibleCopy(in: root, skipping: sections)
        if !statusLinks.isEmpty, containsStatusLinksEditor(in: root) {
            topLevelCopy.append(contentsOf: statusLinks.flatMap { [$0.title, $0.url] })
        }
        let unmatchedTopLevel: Bool
        if let activeDocumentMatches,
           let index = activeSearchIndex {
            unmatchedTopLevel = index.topLevelDocumentIDs.contains {
                activeDocumentMatches.contains($0)
            }
        } else {
            unmatchedTopLevel = topLevelCopy.contains {
                DashboardPageSearch.matches($0, query: query)
            }
        }
        return anyMatch || unmatchedTopLevel
    }

    private struct SectionFilterResult {
        var countsAsHit: Bool
        var hideSectionForSearch: Bool
    }

    private func applySectionFilter(
        _ section: NSView,
        query: String,
        includeVisibleCopy: Bool = false
    ) -> SectionFilterResult {
        let headingMatches: Bool
        if let activeDocumentMatches,
           let sectionID = activeSearchIndex?.documentIDByView[ObjectIdentifier(section)] {
            headingMatches = activeDocumentMatches.contains(sectionID)
        } else {
            headingMatches = sectionWideTexts(section)
                .contains { DashboardPageSearch.bestMatch(texts: [$0], query: query) != nil }
        }
        if headingMatches {
            _ = restoreSearchHiddenView(section)
            for row in rows(in: section) {
                _ = restoreSearchHiddenView(row)
            }
            reconcileSeparators(in: section)
            return SectionFilterResult(
                countsAsHit: !DashboardSearchVisibility.isBusinessHidden(section),
                hideSectionForSearch: false
            )
        }
        guard rowStack(in: section) != nil else {
            var searchableCopy = includeVisibleCopy ? visibleCopy(in: section) : []
            if includeVisibleCopy, containsStatusLinksEditor(in: section) {
                searchableCopy.append(contentsOf: statusLinks.flatMap { [$0.title, $0.url] })
            }
            let visibleCopyMatches = searchableCopy.contains {
                DashboardPageSearch.matches($0, query: query)
            }
            let countsAsHit = visibleCopyMatches && !DashboardSearchVisibility.isBusinessHidden(section)
            return SectionFilterResult(
                countsAsHit: countsAsHit,
                hideSectionForSearch: !countsAsHit
            )
        }
        var visibleRowCount = 0
        let heading = sectionHeading(section)
        for view in rows(in: section) where !(view is NSBox) {
            if rowContentMatches(
                view,
                query: query,
                includeVisibleCopy: includeVisibleCopy,
                sectionHeading: heading
            ) {
                _ = restoreSearchHiddenView(view)
                if !DashboardSearchVisibility.isBusinessHidden(view) {
                    visibleRowCount += 1
                }
            } else {
                hideForSearch(view)
            }
        }
        reconcileSeparators(in: section)
        return SectionFilterResult(
            countsAsHit: visibleRowCount > 0,
            hideSectionForSearch: visibleRowCount == 0
        )
    }

    private func sectionMatches(_ section: NSView, query: String) -> Bool {
        if sectionHeading(section).map({ DashboardPageSearch.bestMatch(texts: [$0], query: query) != nil }) == true {
            return true
        }
        return rows(in: section).contains {
            rowMatches(
                $0,
                query: query,
                includeVisibleCopy: true,
                sectionHeading: sectionHeading(section)
            )
        }
    }

    private func rowMatches(
        _ row: NSView,
        query: String,
        includeVisibleCopy: Bool,
        sectionHeading: String?
    ) -> Bool {
        rowMatch(
            row,
            query: query,
            includeVisibleCopy: includeVisibleCopy,
            sectionHeading: sectionHeading
        ) != nil
    }

    private func rowMatch(
        _ row: NSView,
        query: String,
        includeVisibleCopy: Bool,
        sectionHeading: String?
    ) -> DashboardPageSearch.Match? {
        guard !DashboardSearchVisibility.isBusinessHidden(row) else { return nil }
        return rowSearchMatch(
            row,
            query: query,
            includeVisibleCopy: includeVisibleCopy,
            sectionHeading: sectionHeading
        )
    }

    private func rowSearchMatch(
        _ row: NSView,
        query: String,
        includeVisibleCopy: Bool,
        sectionHeading: String?
    ) -> DashboardPageSearch.Match? {
        let title = rowTitle(of: row)
        var supportingValues: [String] = []
        if includeVisibleCopy {
            supportingValues.append(contentsOf: activeSearchIndex?.visibleCopyByView[ObjectIdentifier(row)]
                ?? visibleCopy(in: row))
        } else {
            // Settings search includes the row's current-language subtitle
            // and control contents, while avoiding any alternate-language
            // corpus except for the dedicated language row.
            supportingValues.append(contentsOf: visibleCopy(in: row))
        }
        if containsStatusLinksEditor(in: row) {
            supportingValues.append(contentsOf: statusLinks.flatMap { [$0.title, $0.url] })
        }
        if isLanguagePreferenceRow(row) {
            supportingValues.append(contentsOf: DashboardSettingsSearchCatalog.languageSearchTitles())
        }
        return DashboardPageSearch.bestMatch(
            texts: [title],
            supportingTexts: supportingValues,
            query: query
        )
    }

    private func containsStatusLinksEditor(in view: NSView) -> Bool {
        if view is StatusLinksEditorHostingView { return true }
        return view.subviews.contains { containsStatusLinksEditor(in: $0) }
    }

    private func isLanguagePreferenceRow(_ row: NSView) -> Bool {
        let preferenceIdentifier = NSUserInterfaceItemIdentifier(AppLanguage.preferenceKey)
        func containsPreferenceControl(_ view: NSView) -> Bool {
            if view.identifier == preferenceIdentifier { return true }
            return view.subviews.contains(where: containsPreferenceControl)
        }
        return containsPreferenceControl(row)
    }

    private func rowContentMatches(
        _ row: NSView,
        query: String,
        includeVisibleCopy: Bool,
        sectionHeading: String?
    ) -> Bool {
        if let activeDocumentMatches,
           let documentID = activeSearchIndex?.documentIDByView[ObjectIdentifier(row)] {
            return activeDocumentMatches.contains(documentID)
        }
        return rowSearchMatch(
            row,
            query: query,
            includeVisibleCopy: includeVisibleCopy,
            sectionHeading: sectionHeading
        ) != nil
    }

    private func collectSections(in view: NSView) -> [NSView] {
        if let activeSearchIndex, activeSearchIndex.root === view {
            return activeSearchIndex.sections
        }
        return collectSectionsUncached(in: view)
    }

    private func collectSectionsUncached(in view: NSView) -> [NSView] {
        if view.identifier == DashboardPageSearch.emptyStateIdentifier {
            return []
        }
        if view is SettingsSectionView || view.identifier == DashboardPageSearch.sectionIdentifier {
            return [view]
        }
        if DashboardSearchVisibility.isBusinessHidden(view) {
            return []
        }
        return view.subviews.flatMap { collectSectionsUncached(in: $0) }
    }

    private func index(for root: NSView) -> SearchIndex {
        if let existing = searchIndexes.object(forKey: root), existing.root === root {
            return existing
        }
        let sections = collectSectionsUncached(in: root)
        DashboardPageSearchDiagnostics.searchIndexBuildCount += 1
        var rowsBySection: [ObjectIdentifier: [NSView]] = [:]
        var documents: [DashboardSearchDocument] = []
        var documentIDByView: [ObjectIdentifier: String] = [:]
        var visibleCopyByView: [ObjectIdentifier: [String]] = [:]
        var documentOrder = 0
        for section in sections {
            let rows = rowsUncached(in: section)
            rowsBySection[ObjectIdentifier(section)] = rows
            let sectionID = searchDocumentID(for: section, prefix: "section")
            documentIDByView[ObjectIdentifier(section)] = sectionID
            // The footnote sits outside the rows but describes the whole section,
            // so it matches like the heading and keeps every row visible.
            // Untitled sections still get a document when they carry a footnote.
            let sectionTexts = sectionWideTexts(section)
            if !sectionTexts.isEmpty {
                documents.append(
                    DashboardSearchDocument(
                        id: sectionID,
                        sectionID: nil,
                        texts: sectionTexts,
                        supportingTexts: [],
                        businessVisible: !DashboardSearchVisibility.isBusinessHidden(section),
                        order: documentOrder
                    )
                )
                documentOrder += 1
            }
            for row in rows {
                let copy = visibleCopy(in: row)
                visibleCopyByView[ObjectIdentifier(row)] = copy
                let rowID = searchDocumentID(for: row, prefix: "row")
                documentIDByView[ObjectIdentifier(row)] = rowID
                let title = rowTitle(of: row)
                var supportingTexts = ([sectionHeading(section)].compactMap { $0 } + copy)
                if containsStatusLinksEditor(in: row) {
                    supportingTexts.append(contentsOf: statusLinks.flatMap { [$0.title, $0.url] })
                }
                if isLanguagePreferenceRow(row) {
                    supportingTexts.append(contentsOf: DashboardSettingsSearchCatalog.languageSearchTitles())
                }
                documents.append(
                    DashboardSearchDocument(
                        id: rowID,
                        sectionID: sectionID,
                        texts: [title],
                        supportingTexts: supportingTexts,
                        businessVisible: !DashboardSearchVisibility.isBusinessHidden(row),
                        order: documentOrder
                    )
                )
                documentOrder += 1
            }
        }
        let globalSearchGroups = globalSearchGroupsUncached(in: root)
        let topLevelVisibleCopy = visibleCopy(in: root, skipping: sections)
        var topLevelDocumentIDs: [String] = []
        for copy in topLevelVisibleCopy {
            let id = "copy-\(documentOrder)"
            topLevelDocumentIDs.append(id)
            documents.append(
                DashboardSearchDocument(
                    id: id,
                    sectionID: nil,
                    texts: [copy],
                    supportingTexts: [],
                    businessVisible: true,
                    order: documentOrder
                )
            )
            documentOrder += 1
        }
        let index = SearchIndex(
            root: root,
            sections: sections,
            rowsBySection: rowsBySection,
            globalSearchGroups: globalSearchGroups,
            documents: documents,
            documentIDByView: documentIDByView,
            topLevelDocumentIDs: topLevelDocumentIDs,
            visibleCopyByView: visibleCopyByView,
            topLevelVisibleCopy: topLevelVisibleCopy
        )
        searchIndexes.setObject(index, forKey: root)
        return index
    }

    /// Copy that describes the whole section — its heading and footnote. A match keeps every
    /// row visible. Untitled sections (the Claude sources card) still count their footnote.
    private func sectionWideTexts(_ section: NSView) -> [String] {
        let accessory = aboutCopyButton(in: section)
        return (sectionHeading(section).map { [$0] } ?? []) + sectionFootnote(section)
            + (accessory.map { visibleCopy(in: $0) } ?? [])
    }

    private func aboutCopyButton(in section: NSView) -> ModCopyButton? {
        guard let copy = (section as? SettingsSectionView)?.headerAccessory as? ModCopyButton,
              copy.identifier?.rawValue == "about.copyVersion" else { return nil }
        return copy
    }

    private func sectionFootnote(_ section: NSView) -> [String] {
        // The expandable detail belongs to the footnote too, so its words match even
        // while it is collapsed.
        guard let native = section as? SettingsSectionView else { return [] }
        return [native.footnoteLabel?.stringValue, native.footnoteDetailLabel?.stringValue]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
    }

    private func searchDocumentID(for view: NSView, prefix: String) -> String {
        "\(prefix)-\(ObjectIdentifier(view).hashValue)"
    }

    private func rows(in section: NSView) -> [NSView] {
        if let activeSearchIndex,
           let rows = activeSearchIndex.rowsBySection[ObjectIdentifier(section)] {
            return rows
        }
        return rowsUncached(in: section)
    }

    private func rowsUncached(in section: NSView) -> [NSView] {
        if let native = section as? SettingsSectionView {
            return native.contentViews
        }
        return rowStack(in: section)?.arrangedSubviews.filter { !($0 is NSBox) } ?? []
    }

    private func globalSearchGroupsUncached(in view: NSView) -> [NSView] {
        var result: [NSView] = []
        var visited = Set<ObjectIdentifier>()
        func visit(_ candidate: NSView) {
            let identity = ObjectIdentifier(candidate)
            guard visited.insert(identity).inserted else { return }
            if candidate.identifier == DashboardPageSearch.globalSearchGroupIdentifier {
                result.append(candidate)
            }
            for child in candidate.subviews {
                visit(child)
            }
            if let stack = candidate as? NSStackView {
                for arranged in stack.arrangedSubviews {
                    visit(arranged)
                }
            }
        }
        visit(view)
        return result
    }

    private func rowStack(in section: NSView) -> NSStackView? {
        if let native = section as? SettingsSectionView {
            return native.cardView
        }
        if let stack = section as? NSStackView {
            return stack.arrangedSubviews.compactMap { candidate -> NSStackView? in
                if let nested = candidate as? NSStackView, nested.arrangedSubviews.contains(where: {
                    DashboardPageSearch.isSearchableRow($0)
                }) {
                    return nested
                }
                return candidate.subviews.compactMap { $0 as? NSStackView }.first
            }.first
        }
        return section.subviews.compactMap { $0 as? NSStackView }.first
    }

    private func sectionHeading(_ section: NSView) -> String? {
        if let native = section as? SettingsSectionView {
            let title = native.headingLabel.stringValue
            return title.isEmpty ? nil : title
        }
        if let stack = section as? NSStackView,
           let heading = stack.arrangedSubviews.first as? NSTextField {
            let title = heading.stringValue
            return title.isEmpty ? nil : title
        }
        return (section.subviews.first as? NSTextField).flatMap {
            $0.stringValue.isEmpty ? nil : $0.stringValue
        }
    }

    private func rowTitle(of view: NSView) -> String {
        if let row = view as? SettingsRowView {
            return row.titleLabel.stringValue
        }
        if let row = view as? DashboardAboutKeyValueRow { return row.nameLabel.stringValue }
        return firstTitleField(in: view)?.stringValue ?? ""
    }

    private func firstTitleField(in view: NSView) -> NSTextField? {
        if let field = view as? NSTextField, abs((field.font?.pointSize ?? 0) - 14) < 0.1 {
            return field
        }
        for child in view.subviews {
            if let found = firstTitleField(in: child) {
                return found
            }
        }
        return nil
    }

    private func visibleCopy(in view: NSView, skipping skip: [NSView] = []) -> [String] {
        if skip.contains(where: { view === $0 || view.isDescendant(of: $0) }) {
            return []
        }
        if view.identifier == DashboardPageSearch.emptyStateIdentifier {
            return []
        }
        if DashboardSearchVisibility.isBusinessHidden(view) {
            return []
        }
        if isHiddenSubtree(view) {
            return []
        }
        var values: [String] = []
        if let field = view as? NSTextField {
            let text = DashboardPageSearch.semanticSearchText(searchableString(from: field))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty {
                values.append(text)
            }
        }
        if let button = view as? NSButton {
            let title = button.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !title.isEmpty {
                values.append(title)
            }
            if let label = button.accessibilityLabel(), !label.isEmpty {
                values.append(label)
            }
        }
        if let popup = view as? NSPopUpButton {
            values.append(contentsOf: popup.itemTitles)
        }
        for child in view.subviews {
            values.append(contentsOf: visibleCopy(in: child, skipping: skip))
        }
        return values
    }

    func visibleCopyForTesting(in view: NSView) -> [String] {
        visibleCopy(in: view)
    }

    private func searchableString(from field: NSTextField) -> String {
        if let semantic = field as? SettingsSemanticSubtitleLabel {
            return semantic.sourceAccessibilityText
        }
        return field.stringValue
    }

    private func isHiddenSubtree(_ view: NSView) -> Bool {
        view.isHidden && !DashboardSearchVisibility.isSearchHidden(view)
    }

    private func reconcileSeparators(in section: NSView) {
        if let native = section as? SettingsSectionView {
            native.reconcileSeparators()
            return
        }
        if let stack = rowStack(in: section) {
            DashboardSearchVisibility.reconcileDerivedSeparators(in: stack)
        }
    }

    private func hideForSearch(_ view: NSView) {
        guard !(view is NSBox) else { return }
        guard !DashboardSearchVisibility.isSearchHidden(view) else { return }
        DashboardSearchVisibility.setBusinessHidden(
            view,
            DashboardSearchVisibility.isBusinessHidden(view)
        )
        DashboardSearchVisibility.setSearchHidden(view, true)
        hiddenBySearch.add(view)
        guard !DashboardSearchVisibility.isBusinessHidden(view) else { return }
        collapseViewForSearch(view)
    }

    private func collapseViewForSearch(_ view: NSView) {
        var ownerStack: NSStackView?
        DashboardSearchVisibility.withSearchVisibilityMutation {
            if let stack = view.superview as? NSStackView, stack.arrangedSubviews.contains(view) {
                ownerStack = stack
                originalStackParent.setObject(stack, forKey: view)
                if let index = stack.arrangedSubviews.firstIndex(where: { $0 === view }) {
                    originalStackIndex.setObject(NSNumber(value: index), forKey: view)
                }
                if let widthConstraint = fullWidthConstraint(for: view, in: stack) {
                    originalStackWidthConstraint.setObject(widthConstraint, forKey: view)
                } else if shouldPreserveFullWidth(for: view, in: stack) {
                    let widthConstraint = view.widthAnchor.constraint(equalTo: stack.widthAnchor)
                    widthConstraint.isActive = true
                    originalStackWidthConstraint.setObject(widthConstraint, forKey: view)
                }
                if originalStackVisibilityPriority.object(forKey: view) == nil {
                    originalStackVisibilityPriority.setObject(
                        NSNumber(value: stack.visibilityPriority(for: view).rawValue),
                        forKey: view
                    )
                }
                stack.setVisibilityPriority(.notVisible, for: view)
            } else {
                view.isHidden = true
            }
        }
        DashboardSettingsComponents.invalidateHostedSettingsRowHeight(for: ownerStack ?? view)
    }

    @discardableResult
    private func restoreSearchHiddenView(_ view: NSView) -> NSStackView? {
        guard DashboardSearchVisibility.isSearchHidden(view) else { return nil }
        DashboardSearchVisibility.setSearchHidden(view, false)
        var restoredStack: NSStackView?
        DashboardSearchVisibility.withSearchVisibilityMutation {
            let stack: NSStackView? = {
                if let current = view.superview as? NSStackView,
                   current.arrangedSubviews.contains(view) {
                    return current
                }
                guard let original = originalStackParent.object(forKey: view) else { return nil }
                let index = originalStackIndex.object(forKey: view)?.intValue ?? original.arrangedSubviews.count
                original.insertArrangedSubview(view, at: min(index, original.arrangedSubviews.count))
                return original
            }()
            if let stack,
               let stored = originalStackVisibilityPriority.object(forKey: view) {
                originalStackWidthConstraint.object(forKey: view)?.isActive = true
                stack.setVisibilityPriority(
                    NSStackView.VisibilityPriority(rawValue: stored.floatValue),
                    for: view
                )
                restoredStack = stack
            }
        }
        originalStackVisibilityPriority.removeObject(forKey: view)
        originalStackParent.removeObject(forKey: view)
        originalStackIndex.removeObject(forKey: view)
        originalStackWidthConstraint.removeObject(forKey: view)
        hiddenBySearch.remove(view)
        DashboardSearchVisibility.restoreBusinessHidden(view)
        DashboardSettingsComponents.invalidateHostedSettingsRowHeight(for: restoredStack ?? view)
        return restoredStack
    }

    private func restoreSearchHiddens() {
        let sections = NSHashTable<NSView>.weakObjects()
        let stacks = NSHashTable<NSStackView>.weakObjects()
        for view in hiddenBySearch.allObjects {
            guard !(view is NSBox) else { continue }
            let restoredStack = restoreSearchHiddenView(view)
            if let section = view as? SettingsSectionView {
                sections.add(section)
            } else if let section = SettingsSectionView.enclosing(view) {
                sections.add(section)
            } else if let restoredStack {
                stacks.add(restoredStack)
            }
        }
        hiddenBySearch.removeAllObjects()
        originalStackVisibilityPriority.removeAllObjects()
        originalStackParent.removeAllObjects()
        originalStackIndex.removeAllObjects()
        originalStackWidthConstraint.removeAllObjects()
        for section in sections.allObjects {
            reconcileSeparators(in: section)
        }
        for stack in stacks.allObjects {
            DashboardSearchVisibility.reconcileDerivedSeparators(in: stack)
        }
    }

    private func fullWidthConstraint(for view: NSView, in stack: NSStackView) -> NSLayoutConstraint? {
        (view.constraints + stack.constraints).first { constraint in
            guard constraint.relation == .equal,
                  constraint.firstAttribute == .width,
                  constraint.secondAttribute == .width,
                  abs(constraint.multiplier - 1) < 0.001,
                  abs(constraint.constant) < 0.001 else {
                return false
            }
            let first = constraint.firstItem as AnyObject?
            let second = constraint.secondItem as AnyObject?
            return (first === view && second === stack)
                || (first === stack && second === view)
        }
    }

    private func shouldPreserveFullWidth(for view: NSView, in stack: NSStackView) -> Bool {
        view is SettingsSectionView
            || view.identifier == DashboardPageSearch.sectionIdentifier
            || view.identifier == DashboardPageSearch.globalSearchGroupIdentifier
            || stack.identifier == DashboardPageSearch.globalSearchGroupIdentifier
            || stack is SettingsSectionCardView
    }

    private func setEmptyStateHidden(_ hidden: Bool, in root: NSView) {
        if hidden {
            guard let empty = emptyStateView(in: root) else { return }
            setEmptyStateVisible(empty, false)
            return
        }
        let empty = emptyStateView(in: root) ?? installEmptyState(in: root)
        setEmptyStateVisible(empty, true)
    }

    /// Empty-state visibility is presentational. Writing it through the
    /// business `isHidden` path marks the card as business-hidden, and the
    /// next show then hides the card again via `hideSearchEmptyState`.
    private func setEmptyStateVisible(_ empty: NSView, _ visible: Bool) {
        DashboardSearchVisibility.setBusinessHidden(empty, false)
        DashboardSearchVisibility.setSearchHidden(empty, false)
        DashboardSearchVisibility.withSearchVisibilityMutation {
            empty.isHidden = !visible
        }
    }

    private func emptyStateView(in root: NSView) -> NSView? {
        if root.identifier == DashboardPageSearch.emptyStateIdentifier {
            return root
        }
        for child in root.subviews {
            if let found = emptyStateView(in: child) {
                return found
            }
        }
        if let stack = root as? NSStackView {
            return stack.arrangedSubviews.first {
                $0.identifier == DashboardPageSearch.emptyStateIdentifier
            }
        }
        return nil
    }

    private func installEmptyState(in root: NSView) -> NSView {
        let empty = SettingsSectionView(
            title: "",
            contentViews: [
                SettingsRowView(
                    title: tr(.keyDashboardSearchNoResults),
                    detail: tr(.keyDashboardSearchNoResultsDetail)
                )
            ]
        )
        empty.identifier = DashboardPageSearch.emptyStateIdentifier
        empty.reserveHeadingBand()
        if let stack = contentStack(in: root) {
            stack.addView(empty, in: .top)
            empty.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        } else {
            empty.translatesAutoresizingMaskIntoConstraints = false
            root.addSubview(empty)
            NSLayoutConstraint.activate([
                empty.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: 34),
                empty.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -34),
                empty.topAnchor.constraint(equalTo: root.topAnchor, constant: 52)
            ])
        }
        return empty
    }

    private func contentStack(in root: NSView) -> NSStackView? {
        if let stack = root as? NSStackView {
            return stack
        }
        return root.subviews.compactMap { $0 as? NSStackView }.first
    }

    private func hideAboutContentIfPresent(in root: NSView) {
        aboutExtras(in: root).forEach { hideForSearch($0) }
    }

    private func restoreAboutContent(in root: NSView) {
        aboutExtras(in: root).forEach { _ = restoreSearchHiddenView($0) }
    }

    private func aboutExtras(in view: NSView) -> [NSView] {
        if let stack = view as? NSStackView, stack.identifier == DashboardPageSearch.aboutContentIdentifier {
            return stack.arrangedSubviews.filter { !($0 is SettingsSectionView) }
        }
        return view.subviews.flatMap { aboutExtras(in: $0) }
    }

}
