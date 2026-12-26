import AppKit

struct DashboardPreferencePageActions {
    let onToggle: (String, Bool) -> Void
    let onLaunchAtLogin: (Bool) -> Void
    let onLaunchWithChatGPT: (Bool) -> Void
    let onOpenLaunchWithChatGPTSettings: () -> Void
    let onInterval: (String, TimeInterval) -> Void
    let onBalanceDisplayThresholdChanged: (Double) -> Void
    let onQuotaProgressColorConfigurationChanged: (MenuBarQuotaValueMode, QuotaProgressColorConfiguration) -> Void
    let onOffsetAdjust: (String, Int) -> Void
    let onOffsetValue: (String, Double) -> Void
    let onOffsetValueEnded: (String, Double) -> Void
    let onOffsetReset: (String) -> Void
    let onLanguage: (AppLanguage) -> Void
    let onMenuBarFontSizePreset: (MenuBarFontSizePreset) -> Void
    let onMenuBarIconSizePreset: (MenuBarIconSizePreset) -> Void
    let onMenuBarIconDisplayModeChanged: (MenuBarIconDisplayMode) -> Void
    let onMenuBarIconDisplayDelayChanged: (MenuBarIconDisplayDelay) -> Void
    let onMenuBarRightClickActionChanged: (MenuBarRightClickAction) -> Void
    let onMenuBarAnimationModeChanged: (MenuBarAnimationMode) -> Void
    let onMenuBarAnimationFrameRateChanged: (Int) -> Void
    let onMenuBarQuotaWindowPreferenceChanged: (OfficialQuotaWindowPreference) -> Void
    let onMenuBarQuotaValueModeChanged: (MenuBarQuotaValueMode) -> Void
    let onMenuBarQuotaResetDisplayModeChanged: (OfficialQuotaResetDisplayMode) -> Void
    let onMenuBarLunaReserveResetTimeModeChanged: (LunaReserveResetTimeMode) -> Void
    let onLunaReserveDisplayModeChanged: (LunaReserveDisplayMode) -> Void
    let onBankedResetDisplayModeChanged: (CodexBankedResetDisplayMode) -> Void
    let onUpdateChannelChanged: (UpdateChannel) -> Void
    let onOpenCCSwitch: () -> Void
    let onOpenSystemMenuBarSettings: () -> Void
    let onManualRefresh: () -> Void
    let onManageModSync: (NSView) -> Void
    let modSyncStatusProvider: () -> ModSyncStatus?
    let onCheckForUpdates: () -> Void
    let onInstallUpdate: () -> Void
    let onOpenUpdateNotes: () -> Void
    let makeStatusLinksEditor: () -> StatusLinksEditorHostingView
    let onClamp: () -> Void
    var onInstallModSync: ((NSView) -> Void)? = nil
    var modPanelStateProvider: () -> ModPanelState? = { nil }
    var claudeSourceTimelineProvider: () -> ClaudeSourceTimelineView.Content = { .empty }
    var claudeLoginStatusProvider: () -> ClaudeLoginStatus = { .unknown }
    /// The General page changed searchable copy on its own — the login line passed its expiry
    /// time, or the footnote link flipped between "How they differ" and "Hide".
    var onSearchableCopyChanged: () -> Void = {}
    var claudeEgressGuard = ClaudeEgressGuardPageActions()
    var claudeTokenAutoRefreshProvider: () -> ClaudeTokenRefreshPresentation? = { nil }
    var onClaudeTokenAutoRefresh: (Bool) -> Void = { _ in }
}

final class DashboardPreferencePages {
    private let preferences: AppPreferences
    private let devBundleIdentifier: String
    private let actions: DashboardPreferencePageActions
    private let launchAtLoginController: LaunchAtLoginController
    private let launchWithChatGPTController: LaunchWithChatGPTController
    private let relay = DashboardPreferencePageRelay()
    private let generalPage = DashboardGeneralPage()
    private let aboutPage = DashboardAboutPage()
    private let menuPage = DashboardMenuPage()
    private let menuBarPage = DashboardMenuBarPage()
    private let advancedPage = DashboardAdvancedPage()
    private let logsPage = DashboardLogsPage()
    private let notificationsPage: DashboardNotificationPages?
    // Global Search projects content into a detached tree. Keep its page
    // models separate from the cached production pages.
    private let searchGeneralPage = DashboardGeneralPage(expandsClaudeSourcesFootnote: true)
    private let searchAboutPage = DashboardAboutPage()
    private let searchMenuPage = DashboardMenuPage()
    private let searchMenuBarPage = DashboardMenuBarPage()
    private let searchAdvancedPage = DashboardAdvancedPage()
    private var isSearchProjectionActive = false

    init(
        preferences: AppPreferences,
        devBundleIdentifier: String,
        actions: DashboardPreferencePageActions,
        launchAtLoginController: LaunchAtLoginController = LaunchAtLoginController(),
        launchWithChatGPTController: LaunchWithChatGPTController = LaunchWithChatGPTController(),
        notificationConfiguration: DashboardNotificationPageConfiguration? = nil
    ) {
        self.preferences = preferences
        self.devBundleIdentifier = devBundleIdentifier
        self.actions = actions
        self.launchAtLoginController = launchAtLoginController
        self.launchWithChatGPTController = launchWithChatGPTController
        notificationsPage = notificationConfiguration.map(DashboardNotificationPages.init(configuration:))
        relay.onToggle = actions.onToggle
        relay.onLaunchAtLogin = actions.onLaunchAtLogin
        relay.onLaunchWithChatGPT = actions.onLaunchWithChatGPT
        relay.onOpenLaunchWithChatGPTSettings = actions.onOpenLaunchWithChatGPTSettings
        relay.onInterval = actions.onInterval
        relay.onOffsetAdjust = actions.onOffsetAdjust
        relay.onOffsetValue = actions.onOffsetValue
        relay.onOffsetValueEnded = actions.onOffsetValueEnded
        relay.onOffsetReset = actions.onOffsetReset
        relay.onLanguage = actions.onLanguage
        relay.manualTimeZoneSelectionProvider = { [weak preferences] in
            preferences?.lastManualDisplayTimeZoneSelection ?? AppTimeZoneSelection.manualSelection()
        }
        relay.onTimeZone = { [weak preferences] selection in
            preferences?.displayTimeZoneSelection = selection
        }
        relay.onMenuBarFontSizePreset = actions.onMenuBarFontSizePreset
        relay.onMenuBarIconSizePreset = actions.onMenuBarIconSizePreset
        relay.onMenuBarIconDisplayModeChanged = actions.onMenuBarIconDisplayModeChanged
        relay.onMenuBarIconDisplayDelayChanged = actions.onMenuBarIconDisplayDelayChanged
        relay.onMenuBarRightClickActionChanged = actions.onMenuBarRightClickActionChanged
        relay.onMenuBarAnimationModeChanged = actions.onMenuBarAnimationModeChanged
        relay.onMenuBarAnimationFrameRateChanged = actions.onMenuBarAnimationFrameRateChanged
        relay.onMenuBarQuotaWindowPreferenceChanged = actions.onMenuBarQuotaWindowPreferenceChanged
        relay.onMenuBarQuotaValueModeChanged = actions.onMenuBarQuotaValueModeChanged
        relay.onMenuBarQuotaResetDisplayModeChanged = actions.onMenuBarQuotaResetDisplayModeChanged
        relay.onMenuBarLunaReserveResetTimeModeChanged = actions.onMenuBarLunaReserveResetTimeModeChanged
        relay.onLunaReserveDisplayModeChanged = actions.onLunaReserveDisplayModeChanged
        relay.onBankedResetDisplayModeChanged = actions.onBankedResetDisplayModeChanged
        relay.onUpdateChannelChanged = actions.onUpdateChannelChanged
        relay.onOpenCCSwitch = actions.onOpenCCSwitch
        relay.onOpenEgressGuardSettings = actions.claudeEgressGuard.openSettings
        relay.onOpenSystemMenuBarSettings = actions.onOpenSystemMenuBarSettings
        relay.onManualRefresh = actions.onManualRefresh
        relay.onManageModSync = actions.onManageModSync
        relay.onInstallModSync = actions.onInstallModSync
        relay.onCheckForUpdates = actions.onCheckForUpdates
        relay.onInstallUpdate = actions.onInstallUpdate
        relay.onOpenUpdateNotes = actions.onOpenUpdateNotes
        logsPage.updateTimeZone(preferences.effectiveDisplayTimeZone)
        relay.onRevealLog = { [weak self] in self?.logsPage.reveal() }
        relay.onExportLog = { [weak self] in self?.logsPage.export() }
    }

    func makePage(
        for section: DashboardSection,
        connectionSummaries: CCSwitchConnectionSummaries = .unknown,
        providerPollInterval: TimeInterval,
        snapshot: Snapshot,
        menuBarSnapshot: @escaping (Snapshot) -> Snapshot,
        statusItemVisibility: StatusItemVisibility,
        iconImage: NSImage?,
        animationActive: Bool = false,
        animationIconImage: NSImage? = nil,
        animationKind: MenuBarCompositorAnimationKind? = nil,
        animationSpriteImage: NSImage? = nil,
        animationFallbackActive: Bool = false,
        updateState: UpdateCheckState,
        forSearch: Bool = false
    ) -> NSView {
        let generalPage = forSearch ? searchGeneralPage : self.generalPage
        generalPage.onSearchableCopyChanged = actions.onSearchableCopyChanged
        let menuBarPage = forSearch ? searchMenuBarPage : self.menuBarPage
        let menuPage = forSearch ? searchMenuPage : self.menuPage
        let advancedPage = forSearch ? searchAdvancedPage : self.advancedPage
        switch section {
        case .general:
            return generalPage.make(.init(
                preferences: preferences,
                connectionSummaries: connectionSummaries,
                relay: relay,
                updateState: updateState,
                launchAtLoginState: launchAtLoginController.currentState(),
                launchWithChatGPTState: launchWithChatGPTController.currentState(),
                modSyncStatus: actions.modSyncStatusProvider() ?? .detecting,
                modPanelState: actions.modPanelStateProvider() ?? .intro(dismissChecked: false),
                claudeLoginStatus: actions.claudeLoginStatusProvider(),
                claudeTokenAutoRefresh: actions.claudeTokenAutoRefreshProvider(),
                onClaudeTokenAutoRefresh: actions.onClaudeTokenAutoRefresh,
                cachedAllowlistCountry: actions.claudeEgressGuard.cachedCountry
            ))
        case .menuBar:
            return menuBarPage.make(.init(
                preferences: preferences,
                snapshot: snapshot,
                menuBarSnapshot: menuBarSnapshot,
                iconImage: iconImage,
                relay: relay,
                statusItemVisibility: statusItemVisibility,
                animationActive: animationActive,
                animationIconImage: animationIconImage,
                animationKind: animationKind,
                animationSpriteImage: animationSpriteImage,
                animationFallbackActive: animationFallbackActive
            ))
        case .menu:
            return menuPage.make(.init(
                preferences: preferences,
                relay: relay,
                makeStatusLinksEditor: actions.makeStatusLinksEditor,
                onBalanceDisplayThresholdChanged: actions.onBalanceDisplayThresholdChanged,
                onQuotaProgressColorConfigurationChanged: actions.onQuotaProgressColorConfigurationChanged
            ))
        case .advanced:
            return advancedPage.make(.init(
                relay: relay,
                logViewer: forSearch ? nil : logsPage.makeViewer(),
                includeLogViewer: !forSearch,
                preferences: preferences,
                sourceTimeline: actions.claudeSourceTimelineProvider,
                egressGuard: actions.claudeEgressGuard
            ))
        case .notifications:
            notificationsPage?.showRoot()
            return notificationsPage?.make() ?? DashboardSettingsComponents.makeSettingsPageContent([])
        case .about:
            return (forSearch ? searchAboutPage : aboutPage).make(
                devBundleIdentifier: devBundleIdentifier,
                relay: relay,
                updateState: updateState,
                forSearch: forSearch
            )
        }
    }

    func refreshMenuBar(
        snapshot: Snapshot,
        menuBarSnapshot: @escaping (Snapshot) -> Snapshot,
        statusItemVisibility: StatusItemVisibility,
        iconImage: NSImage?,
        animationActive: Bool = false,
        animationIconImage: NSImage? = nil,
        animationKind: MenuBarCompositorAnimationKind? = nil,
        animationSpriteImage: NSImage? = nil,
        animationFallbackActive: Bool = false
    ) {
        menuBarPage.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: menuBarSnapshot,
            iconImage: iconImage,
            statusItemVisibility: statusItemVisibility,
            animationActive: animationActive,
            animationIconImage: animationIconImage,
            animationKind: animationKind,
            animationSpriteImage: animationSpriteImage,
            animationFallbackActive: animationFallbackActive
        )
        if isSearchProjectionActive {
            searchMenuBarPage.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: menuBarSnapshot,
                iconImage: iconImage,
                statusItemVisibility: statusItemVisibility,
                animationActive: animationActive,
                animationIconImage: animationIconImage,
                animationKind: animationKind,
                animationSpriteImage: animationSpriteImage,
                animationFallbackActive: animationFallbackActive
            )
        }
    }

    func refreshMenu() {
        menuPage.refresh(preferences: preferences)
        if isSearchProjectionActive {
            searchMenuPage.refresh(preferences: preferences)
        }
    }

    func refreshClaudeSourceValidity() {
        advancedPage.refreshOAuthValidity(preferences: preferences)
        searchAdvancedPage.refreshOAuthValidity(preferences: preferences)
        generalPage.refreshClaudeSourcesFootnote(calibrationInterval: preferences.claudeCalibrationInterval)
        searchGeneralPage.refreshClaudeSourcesFootnote(calibrationInterval: preferences.claudeCalibrationInterval)
    }

    func revealClaudeEgressGuard() {
        advancedPage.revealEgressGuard()
    }

    @discardableResult
    func refreshClaudeTokenAutoRefresh(_ presentation: ClaudeTokenRefreshPresentation) -> Bool {
        let changed = generalPage.refreshClaudeTokenAutoRefresh(presentation)
        let searchChanged = searchGeneralPage.refreshClaudeTokenAutoRefresh(presentation)
        return changed || searchChanged
    }

    func refreshClaudeEgressGuard() {
        advancedPage.refreshEgressGuard(preferences: preferences)
        searchAdvancedPage.refreshEgressGuard(preferences: preferences)
        generalPage.refreshClaudeOfficialEnabled(preferences.claudeEgressGuardEnabled)
        searchGeneralPage.refreshClaudeOfficialEnabled(preferences.claudeEgressGuardEnabled)
    }

    /// Runs after each official request: the timeline and the login line (whose facts come
    /// from that request's credential read) both move on.
    /// Returns whether the login line's copy changed, which search has indexed.
    @discardableResult
    func refreshClaudeSourceTimeline() -> Bool {
        advancedPage.refreshSourceTimeline()
        searchAdvancedPage.refreshSourceTimeline()
        return refreshClaudeLogin()
    }

    @discardableResult
    func refreshClaudeLogin() -> Bool {
        let status = actions.claudeLoginStatusProvider()
        let timeZone = preferences.effectiveDisplayTimeZone
        let changed = generalPage.refreshClaudeLogin(status, timeZone: timeZone)
        let searchChanged = searchGeneralPage.refreshClaudeLogin(status, timeZone: timeZone)
        return changed || searchChanged
    }

    func refreshDisplayTimeZone() {
        let selection = preferences.displayTimeZoneSelection
        generalPage.refreshDisplayTimeZone(selection)
        searchGeneralPage.refreshDisplayTimeZone(selection)
        if let presentation = actions.claudeTokenAutoRefreshProvider(), refreshClaudeTokenAutoRefresh(presentation) {
            actions.onSearchableCopyChanged()
        }
        notificationsPage?.refreshDisplayTimeZone()
        logsPage.updateTimeZone(preferences.effectiveDisplayTimeZone)
        advancedPage.refreshDisplayTimeZone(preferences.effectiveDisplayTimeZone)
        searchAdvancedPage.refreshDisplayTimeZone(preferences.effectiveDisplayTimeZone)
        refreshClaudeLogin()
    }

    func refreshNotifications() {
        notificationsPage?.refresh()
    }

    func showNotificationAgent(_ agent: BalanceNotificationAgent) {
        notificationsPage?.showAgent(agent)
    }

    func setNotificationNavigationHandler(_ handler: @escaping (String) -> Void) {
        notificationsPage?.onNavigateRoute = handler
    }

    func setNotificationWindowTitleHandler(_ handler: @escaping (String?) -> Void) {
        notificationsPage?.onAgentTitleChanged = handler
    }

    @discardableResult
    func showNotificationRoute(_ route: String) -> Bool {
        notificationsPage?.showNavigationRoute(route) ?? false
    }

    func suspend(_ section: DashboardSection) {
        guard section == .menuBar else { return }
        menuBarPage.suspend()
    }

    func setSearchProjectionActive(_ active: Bool) {
        isSearchProjectionActive = active
        if active {
            searchMenuBarPage.activate()
        } else {
            searchMenuBarPage.suspend()
        }
    }

    var searchMenuBarPageForTesting: DashboardMenuBarPage {
        searchMenuBarPage
    }

    var isSearchProjectionActiveForTesting: Bool {
        isSearchProjectionActive
    }

    func activate(_ section: DashboardSection) {
        guard section == .menuBar else { return }
        menuBarPage.activate()
    }

    func updateMenuBarPreviewIcon(_ image: NSImage?) {
        menuBarPage.updatePreviewIcon(image)
        if isSearchProjectionActive {
            searchMenuBarPage.updatePreviewIcon(image)
        }
    }

    func updateMenuBarPreviewAnimation(active: Bool, iconImage: NSImage?) {
        menuBarPage.updatePreviewAnimation(
            kind: active ? .codexRotation : .none,
            iconImage: iconImage,
            spriteImage: nil
        )
        if isSearchProjectionActive {
            searchMenuBarPage.updatePreviewAnimation(
                kind: active ? .codexRotation : .none,
                iconImage: iconImage,
                spriteImage: nil
            )
        }
    }

    func updateMenuBarPreviewAnimation(
        kind: MenuBarCompositorAnimationKind,
        iconImage: NSImage?,
        spriteImage: NSImage?
    ) {
        menuBarPage.updatePreviewAnimation(
            kind: kind,
            iconImage: iconImage,
            spriteImage: spriteImage
        )
        if isSearchProjectionActive {
            searchMenuBarPage.updatePreviewAnimation(
                kind: kind,
                iconImage: iconImage,
                spriteImage: spriteImage
            )
        }
    }

    func updateMenuBarAnimationFallback(active: Bool) {
        menuBarPage.updateAnimationFallback(
            active: active,
            showTaskStatusIcon: preferences.showMenuBarIcon,
            displayMode: preferences.menuBarIconDisplayMode,
            animationEnabled: preferences.animateCodexActivity,
            animationMode: preferences.menuBarAnimationMode
        )
        if isSearchProjectionActive {
            searchMenuBarPage.updateAnimationFallback(
                active: active,
                showTaskStatusIcon: preferences.showMenuBarIcon,
                displayMode: preferences.menuBarIconDisplayMode,
                animationEnabled: preferences.animateCodexActivity,
                animationMode: preferences.menuBarAnimationMode
            )
        }
    }

    func refreshMenuBarWidthAdjustment(
        _ widthAdjustment: Double,
        horizontalPadding: CGFloat
    ) {
        menuBarPage.refreshWidthAdjustment(
            widthAdjustment,
            horizontalPadding: horizontalPadding
        )
        if isSearchProjectionActive {
            searchMenuBarPage.refreshWidthAdjustment(
                widthAdjustment,
                horizontalPadding: horizontalPadding
            )
        }
    }

    func finishMenuBarWidthAdjustment(
        _ widthAdjustment: Double,
        horizontalPadding: CGFloat
    ) {
        menuBarPage.finishWidthAdjustment(
            widthAdjustment,
            horizontalPadding: horizontalPadding
        )
        if isSearchProjectionActive {
            searchMenuBarPage.finishWidthAdjustment(
                widthAdjustment,
                horizontalPadding: horizontalPadding
            )
        }
    }

    func restoreRequiredMenuBarToggle(identifier: String) {
        menuBarPage.restoreRequiredToggle(identifier: identifier)
        if isSearchProjectionActive {
            searchMenuBarPage.restoreRequiredToggle(identifier: identifier)
        }
    }

    func refreshUpdateState(_ updateState: UpdateCheckState) {
        generalPage.refresh(updateState: updateState)
        aboutPage.refresh(updateState: updateState)
        if isSearchProjectionActive {
            searchGeneralPage.refresh(updateState: updateState)
            searchAboutPage.refresh(updateState: updateState)
        }
    }

    func refreshAutomaticUpdatePreference(_ preferences: AppPreferences) {
        generalPage.refreshAutomaticUpdatePreference(preferences)
        if isSearchProjectionActive {
            searchGeneralPage.refreshAutomaticUpdatePreference(preferences)
        }
    }

    func refreshConnectionSummaries(_ summaries: CCSwitchConnectionSummaries) {
        generalPage.refreshConnectionSummaries(summaries)
        if isSearchProjectionActive {
            searchGeneralPage.refreshConnectionSummaries(summaries)
        }
    }

    func refreshModSync() {
        let status = actions.modSyncStatusProvider()
        generalPage.refreshModSync(status, operation: actions.modPanelStateProvider())
        if isSearchProjectionActive {
            searchGeneralPage.refreshModSync(status, operation: actions.modPanelStateProvider())
        }
    }

    func refreshLaunchAtLogin() {
        generalPage.refreshLaunchAtLogin(launchAtLoginController.currentState())
        if isSearchProjectionActive {
            searchGeneralPage.refreshLaunchAtLogin(launchAtLoginController.currentState())
        }
    }

    func refreshLaunchAtLogin(_ state: LaunchAtLoginState) {
        generalPage.refreshLaunchAtLogin(state)
        if isSearchProjectionActive {
            searchGeneralPage.refreshLaunchAtLogin(state)
        }
    }

    func refreshLaunchWithChatGPT() {
        generalPage.refreshLaunchWithChatGPT(launchWithChatGPTController.currentState())
        if isSearchProjectionActive {
            searchGeneralPage.refreshLaunchWithChatGPT(launchWithChatGPTController.currentState())
        }
    }

    func refreshLaunchWithChatGPT(_ state: LaunchWithChatGPTState) {
        generalPage.refreshLaunchWithChatGPT(state)
        if isSearchProjectionActive {
            searchGeneralPage.refreshLaunchWithChatGPT(state)
        }
    }

    func updateMenuStatusVisibility(_ visible: Bool, animated: Bool) {
        menuPage.updateStatusVisibility(visible, animated: animated)
        if isSearchProjectionActive {
            searchMenuPage.updateStatusVisibility(visible, animated: animated)
        }
    }

    func updateMenuStatusLinks(
        _ links: [StatusLink],
        mutation: StatusLinksMutation = .reload,
        selectLastRow: Bool = false,
        completion: (() -> Void)? = nil
    ) {
        menuPage.updateStatusLinks(
            links,
            mutation: mutation,
            selectLastRow: selectLastRow,
            completion: nil
        )
        if isSearchProjectionActive {
            searchMenuPage.updateStatusLinks(
                links,
                mutation: mutation,
                selectLastRow: selectLastRow,
                completion: completion
            )
        } else {
            completion?()
        }
    }

    func setRestoreSnapshotProvider(_ provider: @escaping () -> DashboardRestoreToken) {
        menuBarPage.restoreSnapshotProvider = provider
    }

    func setSearchRestoreSnapshotProvider(_ provider: @escaping () -> DashboardRestoreToken) {
        searchMenuBarPage.restoreSnapshotProvider = provider
    }

    func setPersistRestoreToken(_ persist: @escaping (DashboardRestoreToken) -> Void) {
        menuBarPage.persistRestoreToken = persist
        searchMenuBarPage.persistRestoreToken = persist
    }

    func setRelaunchApplication(_ relaunch: @escaping () -> Void) {
        menuBarPage.relaunchApplication = relaunch
        searchMenuBarPage.relaunchApplication = relaunch
    }

    func teardown() {
        isSearchProjectionActive = false
        menuBarPage.teardown()
        menuPage.teardown()
        searchMenuBarPage.teardown()
        searchMenuPage.teardown()
    }
}
