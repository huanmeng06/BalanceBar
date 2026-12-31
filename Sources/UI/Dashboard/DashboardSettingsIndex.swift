import AppKit

struct DashboardSettingsIndex {
    struct Entry: Equatable {
        enum Kind: Equatable {
            case page
            case group
            case setting
            case card(expandFor: [String])
        }

        let id: String
        let page: DashboardSection
        let pageTitle: String
        let group: String?
        let groupID: String?
        let title: String
        let keywords: [String]
        let descriptions: [String]
        let kind: Kind
        let isAvailable: Bool
        var customLinkKeywords: [String] = []

        var path: String {
            guard let group, group != pageTitle else { return pageTitle }
            return "\(pageTitle) › \(group)"
        }

        var expandedDescriptions: [String] {
            if case .card(let details) = kind { return details }
            return []
        }

        func needsExpansion(query: String) -> Bool {
            guard case .card(let details) = kind else { return false }
            let summary = [title, pageTitle] + keywords + descriptions
            return DashboardSettingsIndex.words(query).contains { word in
                !summary.contains { DashboardSettingsIndex.matchRange(in: DashboardPageSearch.semanticSearchText($0), for: word) != nil }
                    && details.contains { DashboardSettingsIndex.matchRange(in: DashboardPageSearch.semanticSearchText($0), for: word) != nil }
            }
        }
    }

    let entries: [Entry]

    struct Context: Equatable {
        let language: AppLanguage
        let statusLinks: [StatusLink]
        let calibrationInterval: TimeInterval
        let oauthValidityChoices: [TimeInterval]
        let lunaEnabled: Bool
        let lunaMode: LunaReserveDisplayMode
        let autoUpdatesAvailable: Bool
        let notificationsAvailable: Bool
        let notificationPermissionDenied: Bool
        let notificationFocusHintShown: Bool
        let timeZone: AppTimeZoneSelection
    }

    /// Ordered alongside DashboardSection.navigationCases and the real cards.
    static func make(context: Context, version: DashboardAboutPage.BuildVersion) -> Self {
        var entries: [Entry] = []
        var page = DashboardSection.general
        var group: LocalizationKey?
        func localized(_ key: LocalizationKey) -> String { tr(key, language: context.language) }
        func add(_ id: String, _ title: String, titleKey: LocalizationKey? = nil,
                 titleArguments: [String] = [], keywords: [String] = [],
                 descriptions: [String] = [], kind: Entry.Kind = .setting, available: Bool = true,
                 customLinkKeywords: [String] = []) {
            var keywords = keywords
            if context.language != .english, let titleKey {
                let english = tr(titleKey, arguments: titleArguments, language: .english)
                if english != title { keywords.append(english) }
            }
            let linkKeywords = customLinkKeywords.map(DashboardPageSearch.semanticSearchText).filter { !$0.isEmpty }
            entries.append(Entry(
                id: id, page: page, pageTitle: localized(page.titleKey),
                group: group.map(localized), groupID: group?.rawValue,
                title: title, keywords: keywords.map(DashboardPageSearch.semanticSearchText) + linkKeywords,
                descriptions: descriptions.map(DashboardPageSearch.semanticSearchText),
                kind: kind, isAvailable: available, customLinkKeywords: linkKeywords
            ))
        }
        func start(_ section: DashboardSection) {
            page = section
            group = nil
            add("page.\(section.rawValue)", localized(section.titleKey), titleKey: section.titleKey, kind: .page)
        }
        func heading(_ key: LocalizationKey, available: Bool = true) {
            group = key
            add(key.rawValue, localized(key), titleKey: key, kind: .group, available: available)
        }
        func row(_ key: LocalizationKey, _ detail: LocalizationKey? = nil,
                 keywords: [LocalizationKey] = [], extraKeywords: [String] = [],
                 available: Bool = true) {
            add(key.rawValue, localized(key), titleKey: key, keywords: keywords.map(localized) + extraKeywords,
                descriptions: detail.map { [localized($0)] } ?? [], available: available)
        }
        func durations(_ key: LocalizationKey, _ seconds: [TimeInterval], unit: Double = 1) -> [String] {
            seconds.map { tr(key, arguments: [String(Int($0 / unit))], language: context.language) }
        }

        func systemNames(_ terms: [SystemSettingsWording.Term]) -> [String] {
            terms.map { SystemSettingsWording.current.name($0, language: context.language) }
        }

        start(.general)
        heading(.keyDashboardGeneralDataSources)
        row(.keyDashboardGeneralAndRefreshPagesCcSwitch,
            keywords: [.keyDashboardGeneralAndRefreshPagesConnectionModeDirect,
                       .keyDashboardGeneralAndRefreshPagesConnectionModeAggregation,
                       .keyDashboardGeneralAndRefreshPagesConnectionModeProxy,
                       .keyDashboardGeneralAndRefreshPagesOpenCcSwitch,
                       .keyDashboardGeneralAndRefreshPagesDownloadCcSwitch,
                       .keyDashboardGeneralAndRefreshPagesConnectionModeRequiresCcSwitch])
        heading(.keyDashboardGeneralAndRefreshPagesRefresh)
        row(.keyDashboardOfficialQuotaRefreshFrequency, .keyDashboardRefreshOfficialScope,
            extraKeywords: durations(.keyDashboardOfficialEverySeconds, AppPreferences.officialUsageRefreshIntervals))
        row(.keyDashboardGeneralAndRefreshPagesBalanceUpdatesDuringTasks, .keyDashboardRefreshAPIScope,
            extraKeywords: durations(.keyDashboardOfficialEverySeconds, AppPreferences.refreshIntervalOptions))
        row(.keyClaudeQuotaCalibration, .keyClaudeQuotaCalibrationDetail,
            keywords: [.keyClaudeSourceTagAllClients, .keyClaudeQuotaCalibrationOffDetail,
                       .keyClaudeQuotaCalibrationOffLink],
            extraKeywords: durations(.keyClaudeRefreshEveryMinutes, AppPreferences.claudeCalibrationIntervals, unit: 60))
        row(.keyClaudeTokenRefreshTitle, .keyClaudeTokenRefreshDetail,
            keywords: [.keyClaudeTokenRefreshOffDetail, .keyClaudeTokenRefreshModRequired])
        row(.modCardRowTitle, .modCardRowDescription, keywords: [
            .keyClaudeSourceTagDesktop, .keyClaudeModSyncManage, .modSettingsTitle, .modSettingsManage,
            .modSettingsViewNote, .modSettingsViewError, .modCardLearnMore
        ], extraKeywords: ["BalanceBar Mod"])
        let claudeFootnote = DashboardGeneralPage.claudeSourcesFootnoteParts(
            calibrationInterval: context.calibrationInterval, language: context.language
        )
        add(LocalizationKey.keyClaudeQuotaSourcesFootnote.rawValue, localized(.keyDashboardGeneralAndRefreshPagesRefresh), titleKey: .keyDashboardGeneralAndRefreshPagesRefresh,
            descriptions: [
                DashboardGeneralPage.claudeSourcesFootnoteSummaryLine(
                    claudeFootnote.summary, expanded: false, language: context.language
                ).text
            ],
            kind: .card(expandFor: [
                DashboardGeneralPage.claudeSourcesFootnoteSummaryLine(
                    claudeFootnote.summary, expanded: true, language: context.language
                ).text,
                claudeFootnote.detail
            ]))
        row(.keyDashboardGeneralAndRefreshPagesBalanceData, .keyDashboardGeneralAndRefreshPagesReloadTheCurrentProviderNow,
            keywords: [.keyDashboardGeneralAndRefreshPagesRefreshNow])
        heading(.keyDashboardGeneralAndRefreshPagesStartup)
        row(.keyDashboardGeneralAndRefreshPagesLaunchAtLogin, .keyDashboardGeneralAndRefreshPagesLaunchAtLoginDescription,
            extraKeywords: [tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginRequiresApproval,
                               arguments: systemNames([.general, .loginItems]), language: context.language)])
        row(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPT, .keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTDescription,
            keywords: [.keyDashboardGeneralAndRefreshPagesLaunchAtLoginOpenSettings],
            extraKeywords: [tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTRequiresApproval,
                               arguments: systemNames([.general, .loginItems, .backgroundAppActivity]), language: context.language)])
        row(.keyDashboardGeneralAndRefreshPagesSilentLaunch, .keyDashboardGeneralAndRefreshPagesSilentLaunchDescription)
        heading(.keyDashboardGeneralAndRefreshPagesApplication)
        row(.keyDashboardGeneralAndRefreshPagesLanguage,
            .keyDashboardGeneralAndRefreshPagesChangesApplyToTheEntireInterfaceImmediately,
            extraKeywords: DashboardSettingsFormattedCopy.languageMenuTitles()
                + AppLanguage.allCases.filter { $0 != .system }.map {
                    tr(.keyDashboardGeneralAndRefreshPagesLanguage, language: $0)
                })
        row(.keyTimeZoneTitle, .keyTimeZoneDescription,
            keywords: [.keyTimeZoneSystem, .keyTimeZoneOffsets, .keyTimeZoneRegions, .keyTimeZoneSearch],
            extraKeywords: TimeZoneCityCatalog.all.flatMap { [$0.title, $0.identifier] }
                + Set(TimeZoneCityCatalog.all.map { TimeZoneCityCatalog.continentTitle(for: $0) }).sorted()
                + [TimeZoneCityCatalog.displayTitle(for: context.timeZone)])
        row(.keyDashboardGeneralAndRefreshPagesCheckForUpdates3, .keyDashboardGeneralAndRefreshPagesClickToCheckGithubReleases,
            keywords: [.keyDashboardGeneralAndRefreshPagesViewReleaseNotes, .keyDashboardGeneralAndRefreshPagesReleaseNotes,
                       .keyDashboardGeneralAndRefreshPagesDownloadAndInstall, .keyDashboardGeneralAndRefreshPagesInstallNow])
        row(.keyDashboardGeneralAndRefreshPagesUpdateChannel, .keyDashboardGeneralAndRefreshPagesUpdateChannelDescription,
            extraKeywords: UpdateChannel.allCases.map { $0.localizedTitle(using: context.language) })
        row(.keyDashboardGeneralAndRefreshPagesAutomaticDownload, .keyDashboardGeneralAndRefreshPagesAutomaticDownloadDescription,
            available: context.autoUpdatesAvailable)
        row(.keyDashboardGeneralAndRefreshPagesAutomaticInstall, .keyDashboardGeneralAndRefreshPagesAutomaticInstallDescription,
            available: context.autoUpdatesAvailable)

        start(.notifications)
        if context.notificationsAvailable {
            heading(.notificationPageTitle)
            row(.notificationQuotaReminders, .notificationGlobalDescription)
            row(.notificationPause, .notificationPauseDuration,
                keywords: [.notificationPauseNone, .notificationPauseOneHour, .notificationPauseToday, .notificationResume])
            row(.notificationShowAccountEmail, .notificationShowAccountEmailDetail)
            row(.notificationBalanceClick, .notificationBalanceClickDetail,
                keywords: [.notificationBalanceClickAgent, .notificationBalanceClickWebsite])
            row(.notificationPersistent, .notificationPersistentOn,
                keywords: [.notificationOpenSystemSettings, .notificationTermAlertStyle, .notificationTermPersistent],
                available: !context.notificationPermissionDenied)
            row(.notificationSendTest, .notificationSendTestDetail)
            row(.notificationFocusHint, keywords: [.notificationOpenFocusSettings, .notificationTermAllowedApps],
                extraKeywords: [tr(.notificationFocusHintDetail, arguments: [localized(.notificationTermAllowedApps)], language: context.language)],
                available: context.notificationFocusHintShown)
            row(.notificationPermission, .notificationPermissionDisabled,
                keywords: [.notificationOpenSystemSettings], available: context.notificationPermissionDenied)
            heading(.notificationReminderRules)
            for key in [LocalizationKey.notificationFiveHour, .notificationSevenDay, .notificationBalance] {
                row(key, keywords: [.notificationAlert, .notificationAlertAgain],
                    extraKeywords: [tr(.keyCommonRestoreDefaults, language: context.language)])
            }
            add(LocalizationKey.notificationGlobalRulesHint.rawValue, localized(.notificationReminderRules), titleKey: .notificationReminderRules,
                descriptions: [localized(.notificationGlobalRulesHint)], kind: .card(expandFor: []))
            heading(.notificationAgentSettings)
            for agent in BalanceNotificationAgent.dashboardCases {
                add("notifications.agent.\(agent.rawValue)", agent.title)
            }
        }

        start(.menuBar)
        heading(.keyDashboardMenuBarPagePreview)
        row(.keyDashboardMenuBarPageCurrentLayout, .keyDashboardMenuBarPageTheMenuBarUpdatesWithProviderDataInRealTime)
        row(.keyDashboardMenuBarPageIconDisplayMode, .keyDashboardMenuBarPageIconDisplayModeDescription,
            keywords: [.keyDashboardMenuBarPageIconDisplayModeAlwaysVisible, .keyDashboardMenuBarPageIconDisplayModeOnlyWhileRunning,
                       .keyDashboardMenuBarPageSetNow])
        row(.keyDashboardMenuBarPageIconDisplayDelay, .keyDashboardMenuBarPageIconDisplayDelayDescription,
            keywords: [.keyDashboardMenuBarPageIconDisplayDelayZeroSeconds, .keyDashboardMenuBarPageIconDisplayDelayTenSeconds,
                       .keyDashboardMenuBarPageIconDisplayDelayThirtySeconds, .keyDashboardMenuBarPageIconDisplayDelayOneMinute,
                       .keyDashboardMenuBarPageIconDisplayDelayTwoMinutes, .keyDashboardMenuBarPageIconDisplayDelayThreeMinutes])
        heading(.keyDashboardMenuBarPageQuotaAndReset)
        row(.keyDashboardMenuBarPageBalanceAmount, .keyDashboardMenuBarPageShowsAPercentageOrApiBalance,
            keywords: [.keyDashboardMenuBarRequiredDisplay])
        row(.keyDashboardMenuBarPageQuotaValueMode, .keyDashboardMenuBarPageQuotaValueModeDescription,
            keywords: [.keyDashboardMenuBarPageQuotaValueRemaining, .keyDashboardMenuBarPageQuotaValueUsed])
        row(.keyDashboardMenuBarPageQuotaDisplayPriority, .keyDashboardMenuBarPageQuotaDisplayPriorityDescription,
            keywords: [.keyDashboardMenuBarPageFiveHourQuota, .keyDashboardMenuBarPageSevenDayQuota])
        row(.keyDashboardMenuBarPageResetCountdown, .keyDashboardMenuBarPageOnlyShownWhenOfficialQuotaDataIsAvailable)
        row(.keyDashboardMenuBarPageQuotaResetDisplayMode, .keyDashboardMenuBarPageQuotaResetDisplayModeDescription,
            keywords: [.keyDashboardMenuBarPageQuotaResetDisplayRemaining, .keyDashboardMenuBarPageQuotaResetDisplayTarget,
                       .keyDashboardMenuBarPageQuotaResetDisplayBoth])
        add(LocalizationKey.keyDashboardMenuBarPageAutoSwitchLunaReserve.rawValue,
            DashboardSettingsFormattedCopy.autoSwitchLunaReserveTitle(),
            titleKey: .keyDashboardMenuBarPageAutoSwitchLunaReserve, titleArguments: [tr(.keyLunaReserveTitle, language: .english)],
            descriptions: [DashboardSettingsFormattedCopy.autoSwitchLunaReserveDescription()], available: context.lunaEnabled)
        add(LocalizationKey.keyDashboardMenuBarPageLunaReserveResetTime.rawValue,
            DashboardSettingsFormattedCopy.lunaReserveResetTimeTitle(),
            titleKey: .keyDashboardMenuBarPageLunaReserveResetTime, titleArguments: [tr(.keyLunaReserveTitle, language: .english)],
            keywords: LunaReserveResetTimeMode.allCases.map(DashboardSettingsFormattedCopy.lunaReserveResetTimeModeTitle),
            descriptions: [DashboardSettingsFormattedCopy.lunaReserveResetTimeDescription()], available: context.lunaEnabled)
        heading(.keyDashboardMenuBarPageIconAndTaskStatus)
        row(.keyDashboardMenuBarPageAgentIcon, .keyDashboardMenuBarPageShowsTheCurrentTaskStatus)
        row(.keyDashboardMenuBarPagePlayTheIconAnimationWhileATaskIsRunning,
            .keyDashboardMenuBarPagePlayTheIconAnimationWhileATaskIsRunningDescription)
        add(LocalizationKey.keyDashboardMenuBarPageAnimation.rawValue, localized(.keyDashboardMenuBarPageAnimation), titleKey: .keyDashboardMenuBarPageAnimation,
            keywords: [.keyDashboardMenuBarPageAnimationModeEfficient, .keyDashboardMenuBarPageAnimationModeSynchronized].map(localized),
            descriptions: [.keyDashboardMenuBarPageAnimationModeDescriptionEfficient,
                           .keyDashboardMenuBarPageAnimationModeDescriptionSynchronized].map(localized))
        row(.keyDashboardMenuBarPageAnimationFrameRate, .keyDashboardMenuBarPageAnimationFrameRateDescription,
            keywords: [.keyDashboardMenuBarPageAnimationFrameRateUnit])
        heading(.keyDashboardMenuBarPageBehavior)
        row(.keyDashboardMenuBarPageRightClick, .keyDashboardMenuBarPageRightClickDescription,
            keywords: [.keyDashboardMenuBarPageRightClickMatchLeftClick, .keyDashboardMenuBarPageRightClickOpenMainMenu,
                       .keyDashboardMenuBarPageRightClickOpenAgent, .keyDashboardMenuBarPageRightClickOpenCCSwitch])
        row(.keyDashboardMenuBarPageReverseMouseButtons, .keyDashboardMenuBarPageReverseMouseButtonsDescription)
        heading(.keyDashboardMenuBarPageLayout)
        let sizes: [LocalizationKey] = [.keyDashboardMenuBarPageLarge, .keyDashboardMenuBarPageMedium, .keyDashboardMenuBarPageSmall]
        row(.keyDashboardMenuBarPageMenuBarFontSize, .keyDashboardMenuBarPageAdjustsTheMenuBarFontSize,
            keywords: sizes + [.keyDashboardMenuBarPageLarge1310PtMedium1179PtSmall1048Pt])
        row(.keyDashboardMenuBarPageMenuBarIconSize, .keyDashboardMenuBarPageAdjustsTheMenuBarIconSize,
            keywords: sizes + [.keyDashboardMenuBarPageLarge20PtMedium18PtSmall16Pt])
        heading(.keyDashboardMenuBarPositionAdjustments)
        row(.keyDashboardMenuBarPageIconOffset, .keyDashboardMenuBarIconVerticalPositionDetail,
            keywords: [.keyDashboardMenuBarPageAdjustsVerticalPositionFrom100PtDownTo100PtUpDefault0Pt])
        row(.keyDashboardMenuBarPageAmountOffset, .keyDashboardMenuBarAmountVerticalPositionDetail,
            keywords: [.keyDashboardMenuBarPageAdjustsVerticalPositionFrom100PtDownTo100PtUpDefault0Pt2])
        row(.keyDashboardMenuBarPageMenuBarWidth, .keyDashboardMenuBarItemSpacingDetail,
            keywords: [.keyDashboardMenuBarPageAdjustsMenuBarWidthFrom100PtNarrowTo100PtWideDefault0Pt,
                       .keyDashboardMenuBarPageNarrow, .keyDashboardMenuBarPageWide])
        row(.keyCommonRestoreDefaults)

        start(.menu)
        heading(.keyDashboardMenuPageBalanceDisplay, available: context.lunaEnabled)
        add(LocalizationKey.keyDashboardMenuPageLunaReserveDisplayMode.rawValue,
            DashboardSettingsFormattedCopy.menuLunaReserveDisplayModeTitle(),
            titleKey: .keyDashboardMenuPageLunaReserveDisplayMode, titleArguments: [tr(.keyLunaReserveTitle, language: .english)],
            keywords: LunaReserveDisplayMode.allCases.map(DashboardSettingsFormattedCopy.lunaReserveDisplayModeTitle),
            descriptions: [DashboardSettingsFormattedCopy.menuLunaReserveDisplayModeDescription()], available: context.lunaEnabled)
        add(LocalizationKey.keyDashboardMenuPageHideExhaustedQuota.rawValue, localized(.keyDashboardMenuPageHideExhaustedQuota), titleKey: .keyDashboardMenuPageHideExhaustedQuota,
            descriptions: [DashboardSettingsFormattedCopy.hideExhaustedQuotaDescription()],
            available: context.lunaEnabled && context.lunaMode != .disabled)
        heading(.keyDashboardMenuPageProgressBar)
        row(.keyDashboardMenuPageShowQuotaProgressBar, .keyDashboardMenuPageShowQuotaProgressBarDescription)
        row(.keyDashboardMenuPageShowQuotaPaceIndicator, .keyDashboardMenuPageShowQuotaPaceIndicatorDescription)
        heading(.keyDashboardMenuPageProgressColorRanges)
        add("menu.progressColorRanges", localized(.keyDashboardMenuPageProgressColorRanges), titleKey: .keyDashboardMenuPageProgressColorRanges,
            descriptions: [.keyDashboardMenuPageProgressColorRangesDescription,
                           .keyDashboardMenuPageProgressColorRangesUsedDescription].map(localized))
        row(.keyDashboardMenuPageProgressColorEditingMode,
            keywords: [.keyDashboardMenuBarPageQuotaValueRemaining, .keyDashboardMenuBarPageQuotaValueUsed])
        add("menu.progressColorRestoreDefaults", localized(.keyCommonRestoreDefaults), titleKey: .keyCommonRestoreDefaults)
        row(.keyDashboardMenuPageDisplayedColors, .keyDashboardMenuPageDisplayedColorsDescription,
            keywords: [.keyDashboardMenuPageColorRed, .keyDashboardMenuPageColorOrange,
                       .keyDashboardMenuPageColorYellow, .keyDashboardMenuPageColorGreen])
        row(.keyDashboardMenuPageLowBalanceDisplayThreshold, .keyDashboardMenuPageAfterARechargeKeepTheProgressBarRedWhileTheBalanceRemainsBelowThisAmount,
            keywords: [.keyDashboardMenuPageEnterAnAmountOfAtLeast001WithUpToTwoDecimalPlaces])
        heading(.keyCodexBankedResetTitle)
        row(.keyDashboardMenuPageShowBankedReset, .keyDashboardMenuPageShowBankedResetDescription)
        row(.keyDashboardMenuPageBankedResetDisplayMode, .keyDashboardMenuPageBankedResetDisplayModeDescription,
            keywords: [.keyDashboardMenuPageBankedResetDisplayModeCompact, .keyDashboardMenuPageBankedResetDisplayModeDetailed])
        row(.keyDashboardMenuPageShowEmptyBankedReset, .keyDashboardMenuPageShowEmptyBankedResetDescription)
        row(.keyDashboardMenuPageShowNonOfficialBankedReset, .keyDashboardMenuPageShowNonOfficialBankedResetDescription)
        heading(.keyCodexBankedResetProbabilityPrefix)
        row(.keyDashboardMenuPageShowResetProbability, .keyDashboardMenuPageShowResetProbabilityDescription)
        row(.keyDashboardMenuPageShowNonOfficialResetProbability, .keyDashboardMenuPageShowNonOfficialResetProbabilityDescription)
        heading(.keyDashboardMenuPageMenuBehavior)
        row(.keyDashboardMenuPageQuickSwitch, .keyDashboardMenuPageShowTheCcSwitchProviderSubmenu)
        row(.keyDashboardMenuPageKeepOpenAfterRefresh, .keyDashboardMenuPageReopenTheMenuAfterRefreshNow)
        heading(.keyDashboardMenuPageOpenProject)
        row(.keyDashboardMenuPageOpenMainWindow, .keyDashboardMenuPageTheOpenMainWindowItemIsAlwaysShown)
        row(.keyDashboardMenuPageOpenChatgpt, .keyDashboardMenuPageShowChatgpt)
        row(.keyDashboardMenuPageOpenCcSwitch, .keyDashboardMenuPageShowTheCcSwitchMainWindow)
        let viewStatusKey = LocalizationKey.keyDashboardMenuPageViewStatus
        add(viewStatusKey.rawValue, localized(viewStatusKey), titleKey: viewStatusKey,
            keywords: [.keyDashboardMenuPageShowStatusLinksInTheMenuBar, .keyDashboardMenuPageShowStatusLinksInTheMenuBar2].map(localized),
            descriptions: [localized(.keyDashboardMenuPageShowCustomizableServiceStatusLinks)],
            customLinkKeywords: context.statusLinks.flatMap { [$0.title, $0.url] })
        heading(.keyDashboardMenuPageStatusLinks)
        row(.keyStatusLinksEditorRestoreDefaults)

        start(.advanced)
        heading(.keyDashboardAdvancedPageEgressGuard)
        row(.keyDashboardAdvancedPageEgressGuardEnabled, .keyDashboardAdvancedPageEgressGuardEnabledDetail)
        add(LocalizationKey.keyDashboardAdvancedPageEgressGuardAllowed.rawValue,
            localized(.keyDashboardAdvancedPageEgressGuardAllowed), titleKey: .keyDashboardAdvancedPageEgressGuardAllowed,
            keywords: [.keyDashboardAdvancedPageEgressGuardAddTitle, .keyDashboardAdvancedPageEgressGuardAddPlaceholder,
                       .keyDashboardAdvancedPageEgressGuardColumnAvailable, .keyDashboardAdvancedPageEgressGuardColumnIp,
                       .keyDashboardAdvancedPageEgressGuardRemove].map(localized),
            descriptions: [localized(.keyDashboardAdvancedPageEgressGuardAllowedEmpty)], kind: .card(expandFor: []))
        row(.keyDashboardAdvancedPageEgressGuardDetect)
        add(LocalizationKey.keyDashboardAdvancedPageEgressGuardFootnote.rawValue, localized(.keyDashboardAdvancedPageEgressGuard), titleKey: .keyDashboardAdvancedPageEgressGuard,
            descriptions: [localized(.keyDashboardAdvancedPageEgressGuardFootnote)], kind: .card(expandFor: []))
        heading(.keyDashboardAdvancedPageSourceValidity)
        row(.keyDashboardAdvancedPageSourceValidityOauth,
            .keyDashboardAdvancedOfficialValidityDependency,
            keywords: [.keyClaudeQuotaCalibrationOffLink],
            extraKeywords: durations(.keyDashboardAdvancedPageValidityMinutes, context.oauthValidityChoices, unit: 60))
        add(LocalizationKey.keyDashboardAdvancedPageSourceValidityMod.rawValue,
            localized(.keyDashboardAdvancedPageSourceValidityMod), titleKey: .keyDashboardAdvancedPageSourceValidityMod,
            keywords: durations(.keyDashboardAdvancedPageValidityMinutes, AppPreferences.claudeLocalValidityOptions, unit: 60),
            descriptions: [DashboardAdvancedPage.validityWarning(calibrationInterval: context.calibrationInterval, language: context.language)])
        add(LocalizationKey.keyClaudeTimelineTitle.rawValue, localized(.keyClaudeTimelineTitle), titleKey: .keyClaudeTimelineTitle,
            keywords: [.sourceMod, .sourceOAuthAPI].map { StatusSlotText.appLocalize(text: $0, language: context.language) },
            kind: .card(expandFor: []))
        heading(.keyDashboardAdvancedPageDiagnostics)
        row(.keyDashboardAdvancedPageDebugLog, .keyDashboardAdvancedPageRecordsRuntimeStatusAndErrors,
            keywords: [.keyDashboardAdvancedPageShowInFinder, .keyDashboardLogsPageExport, .keyDashboardLogsPageSearch,
                       .keyDashboardLogsPageFilterAll, .keyDashboardLogsPageFilterAccessibility,
                       .keyDashboardLogsPageFilterInfo, .keyDashboardLogsPageFilterWarning, .keyDashboardLogsPageFilterError,
                       .keyDashboardLogsPageClearFilters, .keyDashboardLogsPageCopyLine, .keyDashboardLogsPageCopyMessage,
                       .keyDashboardLogsPageFilterCategory, .keyDashboardLogsPageLocalTime, .keyDashboardLogsPageSession,
                       .keyDashboardLogsPageLevelInfo, .keyDashboardLogsPageLevelWarning, .keyDashboardLogsPageLevelDebug])

        start(.about)
        add(LocalizationKey.keyDashboardAboutPageVersionValue.rawValue, version.title, titleKey: .keyDashboardAboutPageVersionValue,
            titleArguments: [version.value], keywords: [version.number, "BalanceBar", "Dev", "Beta"]
                + [.keyDashboardAboutPageCopyVersionHelp, .keyDashboardAboutPageCopyVersion, .keyDashboardAboutPageFormal].map(localized),
            descriptions: [localized(.keyDashboardAboutPageACcSwitchBasedMenuBarBalanceViewer)])
        heading(.keyDashboardAboutPageVersionAndUpdate)
        row(.keyDashboardAboutPageSoftwareUpdate, keywords: [.keyDashboardGeneralAndRefreshPagesViewReleaseNotes])
        row(.keyDashboardAboutPageBuild, extraKeywords: [
            version.buildDescription, version.buildDestination?.absoluteString ?? "", localized(.keyDashboardAboutPageLocalBuild)
        ] + [.keyDashboardAboutPageDevBuild, .keyDashboardAboutPageReleaseBuild, .keyDashboardAboutPageGithubActionsBuildHelp].map(localized))
        row(.keyDashboardAboutPageSystem)
        heading(.keyDashboardAboutPageLinks)
        add("about.link.github", localized(.keyDashboardAboutPageGithubRepository), titleKey: .keyDashboardAboutPageGithubRepository,
            keywords: [DashboardAboutPage.githubRepositoryURL.absoluteString],
            descriptions: [localized(.keyDashboardAboutPageGithubDetail)])
        add("about.link.releases", localized(.keyDashboardAboutPageReleaseNotes), titleKey: .keyDashboardAboutPageReleaseNotes,
            keywords: [version.releaseNotesURL.absoluteString],
            descriptions: [localized(.keyDashboardAboutPageAllReleaseNotes)])
        add("about.link.feedback", localized(.keyDashboardAboutPageFeedback), titleKey: .keyDashboardAboutPageFeedback,
            keywords: [DashboardAboutPage.githubRepositoryURL.appendingPathComponent("issues/new/choose").absoluteString],
            descriptions: [localized(.keyDashboardAboutPageFeedbackDetail)])
        add("about.link.ccSwitch", "CC Switch", keywords: [DashboardAboutPage.ccSwitchRepositoryURL.absoluteString],
            descriptions: [localized(.keyDashboardAboutPageCCSwitchDetail)])
        group = nil
        row(.keyDashboardAboutPageLicense, extraKeywords: ["MIT", "MIT License"])
        row(.keyDashboardAboutPageAcknowledgments)
        return Self(entries: entries)
    }

    static func words(_ query: String) -> [String] {
        DashboardPageSearch.semanticSearchText(query).split(whereSeparator: \.isWhitespace).map(String.init)
    }

    static func matchRange(in text: String, for word: String) -> Range<String.Index>? {
        let standard = text.localizedStandardRange(of: word)
        let widthInsensitive = text.range(of: word, options: matchOptions, locale: .current)
        if let standard, let widthInsensitive {
            return standard.lowerBound <= widthInsensitive.lowerBound ? standard : widthInsensitive
        }
        return standard ?? widthInsensitive
    }

    static func matchRanges(in text: String, words: [String], prefixLength: Int? = nil) -> [NSRange] {
        let source = text as NSString
        let length = min(source.length, prefixLength ?? source.length)
        guard length > 0 else { return [] }
        var offsets: [Int] = []
        var units: [UInt16] = []
        for index in 0..<length {
            let character = source.character(at: index)
            guard character != 0x2060 else { continue }
            offsets.append(index)
            units.append(character == 0x00A0 ? 0x20 : character)
        }
        let normalized = String(decoding: units, as: UTF16.self) as NSString
        var ranges: [NSRange] = []
        for word in Set(words) {
            var start = 0
            while start < normalized.length {
                let remaining = normalized.substring(from: start)
                guard let hit = matchRange(in: remaining, for: word) else { break }
                let relative = NSRange(hit, in: remaining)
                guard relative.length > 0 else { break }
                let first = offsets[start + relative.location]
                start += NSMaxRange(relative)
                ranges.append(NSRange(location: first, length: offsets[start - 1] - first + 1))
            }
        }
        var merged: [NSRange] = []
        for range in ranges.sorted(by: { $0.location < $1.location }) {
            if let last = merged.last, range.location < NSMaxRange(last) {
                merged[merged.count - 1] = NSUnionRange(last, range)
            } else {
                merged.append(range)
            }
        }
        return merged
    }

    private static let matchOptions: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive, .widthInsensitive]

    func results(for query: String) -> [Entry] {
        let words = Self.words(query)
        guard !words.isEmpty else { return [] }
        let fullQuery = words.joined(separator: " ")
        func contains(_ texts: [String], _ word: String) -> Bool {
            texts.contains { Self.matchRange(in: $0, for: word) != nil }
        }
        return entries.enumerated().compactMap { order, entry -> (entry: Entry, rank: (match: Int, kind: Int, order: Int))? in
            guard entry.isAvailable else { return nil }
            let titles = [entry.title]
            let context = [entry.pageTitle] + [entry.group].compactMap { $0 }
            let direct = titles + entry.keywords + entry.descriptions
            let matchesCustomLink = !entry.customLinkKeywords.isEmpty
                && words.allSatisfy { contains(entry.customLinkKeywords, $0) }
            let kindRank: Int
            switch entry.kind {
            case .page:
                guard words.allSatisfy({ contains(titles + entry.keywords, $0) }) else { return nil }
                kindRank = 0
            case .group:
                guard words.allSatisfy({ contains(context + entry.keywords, $0) }),
                      words.contains(where: { !contains([entry.pageTitle], $0) }),
                      words.contains(where: { contains(titles + entry.keywords, $0) }) else { return nil }
                kindRank = 1
            case .setting, .card:
                let corpus = direct + context + entry.expandedDescriptions
                guard words.allSatisfy({ contains(corpus, $0) }) else { return nil }
                if !matchesCustomLink, words.allSatisfy({ contains(context, $0) }) {
                    // Keep the heading result while allowing distinct setting titles
                    // that directly contain a term from a partial heading query.
                    guard case .setting = entry.kind,
                          !context.contains(where: { $0.compare(fullQuery, options: Self.matchOptions, locale: .current) == .orderedSame }),
                          !context.contains(entry.title),
                          words.contains(where: { contains(titles, $0) }) else { return nil }
                }
                kindRank = entry.kind == .setting ? 2 : 3
            }

            let title = DashboardPageSearch.semanticSearchText(entry.title)
            let score: Int
            if title.compare(fullQuery, options: Self.matchOptions, locale: .current) == .orderedSame {
                score = 0
            } else if title.range(of: fullQuery, options: Self.matchOptions.union(.anchored), locale: .current) != nil {
                score = 1
            } else if words.allSatisfy({ contains([title], $0) }) {
                score = 2
            } else if words.contains(where: { contains([title], $0) }) {
                score = 3
            } else if matchesCustomLink || words.contains(where: { contains(entry.keywords, $0) && !contains(context, $0) }) {
                score = 4
            } else {
                score = 5
            }
            return (entry, (score, kindRank, order))
        }.sorted { $0.rank < $1.rank }.map(\.entry)
    }
}

protocol DashboardSearchTitledView: AnyObject {
    var settingsSearchTitleLabel: NSTextField { get }
}

private var searchIDAssociation: UInt8 = 0
private var revealSearchablePrefixKey: UInt8 = 0

extension NSTextField {
    /// Mixed labels keep their static description searchable when status changes.
    /// Zero excludes a label whose entire value is live.
    var revealSearchablePrefixLength: Int? {
        get { objc_getAssociatedObject(self, &revealSearchablePrefixKey) as? Int }
        set { objc_setAssociatedObject(self, &revealSearchablePrefixKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }
}

extension NSView {
    var settingsSearchID: String? {
        get { objc_getAssociatedObject(self, &searchIDAssociation) as? String }
        set { objc_setAssociatedObject(self, &searchIDAssociation, newValue, .OBJC_ASSOCIATION_COPY_NONATOMIC) }
    }

    @discardableResult
    func searchable(as id: String) -> Self {
        settingsSearchID = id
        return self
    }

    @discardableResult
    func searchable(as key: LocalizationKey) -> Self {
        searchable(as: key.rawValue)
    }

    func settingsSearchTarget(_ id: String) -> NSView? {
        guard !isHiddenOrHasHiddenAncestor else { return nil }
        if settingsSearchID == id { return self }
        for child in subviews {
            if let match = child.settingsSearchTarget(id) { return match }
        }
        return nil
    }
}
