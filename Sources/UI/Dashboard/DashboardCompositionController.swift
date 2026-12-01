import AppKit

/// Values read by Dashboard composition. The controller never reaches into
/// application state; the composition root supplies snapshots and callbacks.
struct DashboardCompositionState {
    let preferences: AppPreferences
    let devBundleIdentifier: String
    let providerPollInterval: TimeInterval
    let ccSwitchConnectionSummaries: () -> CCSwitchConnectionSummaries
    let currentProviderIsOfficial: () -> Bool
    let providerChoices: () -> [ProviderChoice]
    let snapshot: () -> Snapshot
    let snapshotProviderID: () -> String?
    let aggregationSnapshots: () -> [String: Snapshot]
    let isAggregationMode: () -> Bool
    let quickSwitchSummaries: () -> [String: String]
    let refreshDate: () -> Date?
    let menuBarSnapshot: (Snapshot) -> Snapshot
    let iconImage: () -> NSImage?
    let statusItemVisibility: () -> StatusItemVisibility
    let updateState: () -> UpdateCheckState
    let statusLinks: () -> [StatusLink]
    let defaultStatusLinks: () -> [StatusLink]
    let setStatusLinks: ([StatusLink]) -> Void
    let notificationConfiguration: DashboardNotificationPageConfiguration?
    let modSyncStatus: () -> ModSyncStatus?
    let modPanelState: () -> ModPanelState?
    let claudeSourceTimeline: () -> ClaudeSourceTimelineView.Content
    let claudeLoginStatus: () -> ClaudeLoginStatus
    let claudeTokenAutoRefresh: () -> ClaudeTokenRefreshPresentation?

    init(
        preferences: AppPreferences,
        devBundleIdentifier: String,
        providerPollInterval: TimeInterval,
        ccSwitchConnectionSummaries: @escaping () -> CCSwitchConnectionSummaries = { .unknown },
        currentProviderIsOfficial: @escaping () -> Bool,
        providerChoices: @escaping () -> [ProviderChoice],
        snapshot: @escaping () -> Snapshot,
        quickSwitchSummaries: @escaping () -> [String: String],
        refreshDate: @escaping () -> Date?,
        menuBarSnapshot: @escaping (Snapshot) -> Snapshot,
        iconImage: @escaping () -> NSImage?,
        statusItemVisibility: @escaping () -> StatusItemVisibility,
        updateState: @escaping () -> UpdateCheckState,
        statusLinks: @escaping () -> [StatusLink],
        defaultStatusLinks: @escaping () -> [StatusLink],
        setStatusLinks: @escaping ([StatusLink]) -> Void,
        notificationConfiguration: DashboardNotificationPageConfiguration? = nil,
        snapshotProviderID: @escaping () -> String? = { nil },
        aggregationSnapshots: @escaping () -> [String: Snapshot] = { [:] },
        isAggregationMode: @escaping () -> Bool = { false },
        modSyncStatus: @escaping () -> ModSyncStatus? = { nil },
        modPanelState: @escaping () -> ModPanelState? = { nil },
        claudeSourceTimeline: @escaping () -> ClaudeSourceTimelineView.Content = { .empty },
        claudeLoginStatus: @escaping () -> ClaudeLoginStatus = { .unknown },
        claudeTokenAutoRefresh: @escaping () -> ClaudeTokenRefreshPresentation? = { nil }
    ) {
        self.preferences = preferences
        self.devBundleIdentifier = devBundleIdentifier
        self.providerPollInterval = providerPollInterval
        self.ccSwitchConnectionSummaries = ccSwitchConnectionSummaries
        self.currentProviderIsOfficial = currentProviderIsOfficial
        self.providerChoices = providerChoices
        self.snapshot = snapshot
        self.snapshotProviderID = snapshotProviderID
        self.aggregationSnapshots = aggregationSnapshots
        self.isAggregationMode = isAggregationMode
        self.quickSwitchSummaries = quickSwitchSummaries
        self.refreshDate = refreshDate
        self.menuBarSnapshot = menuBarSnapshot
        self.iconImage = iconImage
        self.statusItemVisibility = statusItemVisibility
        self.updateState = updateState
        self.statusLinks = statusLinks
        self.defaultStatusLinks = defaultStatusLinks
        self.setStatusLinks = setStatusLinks
        self.notificationConfiguration = notificationConfiguration
        self.modSyncStatus = modSyncStatus
        self.modPanelState = modPanelState
        self.claudeSourceTimeline = claudeSourceTimeline
        self.claudeLoginStatus = claudeLoginStatus
        self.claudeTokenAutoRefresh = claudeTokenAutoRefresh
    }
}

/// Arranged result stacks preserve AppKit's visibility-priority collapse
/// semantics for filtered sections and whole-page groups.
private final class DashboardGlobalSearchResultsView: NSStackView {
    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        orientation = .vertical
        alignment = .leading
        spacing = DashboardSettingsComponents.settingsSectionSpacing
        distribution = .gravityAreas
        // Search projection groups must collapse with their arranged spacing;
        // keeping hidden groups attached leaves a fixed outer gap per stale
        // query result.
        detachesHiddenViews = true
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func addGroup(_ group: NSView, spacing _: CGFloat) {
        addArrangedSubview(group)
        group.translatesAutoresizingMaskIntoConstraints = false
        group.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }
}

private final class DashboardGlobalSearchGroupView: NSStackView {
    var settingsSection: DashboardSection = .general
    private var aboutHoverController: DashboardAboutHoverController?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        identifier = DashboardPageSearch.globalSearchGroupIdentifier
        orientation = .vertical
        alignment = .leading
        spacing = DashboardSettingsComponents.settingsSectionSpacing
        distribution = .gravityAreas
        // Hidden sections are removed from the layout contribution, including
        // the stack spacing between them.
        detachesHiddenViews = true
        translatesAutoresizingMaskIntoConstraints = false
        setContentHuggingPriority(.required, for: .vertical)
        setContentCompressionResistancePriority(.required, for: .vertical)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func installAboutHover() {
        let controller = DashboardAboutHoverController(host: self)
        aboutHoverController = controller
        controller.install()
        updateTrackingAreas()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        aboutHoverController?.connect(to: window)
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        aboutHoverController?.updateTrackingArea()
    }

    override func layout() {
        super.layout()
        aboutHoverController?.refreshAfterLayout()
    }

    func addPage(_ page: NSView) {
        addArrangedSubview(page)
        page.translatesAutoresizingMaskIntoConstraints = false
        page.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    func addSection(_ section: NSView, spacing _: CGFloat) {
        addArrangedSubview(section)
        section.translatesAutoresizingMaskIntoConstraints = false
        section.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }
}

/// One search match's cancellation flag. The work item closure retains this
/// token, and the controller retains the work item. The token must not retain
/// the work item, or every live query keeps its documents alive.
private final class DashboardSearchCancellationToken {
    private let lock = NSLock()
    private var cancelled = false

    func cancel() {
        lock.lock()
        cancelled = true
        lock.unlock()
    }

    var isCancelled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return cancelled
    }
}

private struct DashboardSearchRuntimeIdentity: Equatable {
    var languageKey: String
    var ccSwitchConnectionSummaries: CCSwitchConnectionSummaries
    var updateState: UpdateCheckState
    var balanceDisplayThreshold: Double
    var statusLinks: [StatusLink]
    var menuBarIconOffsetY: Double
    var menuBarAmountOffsetY: Double
    var menuBarWidthAdjustment: Double
    var animationMode: MenuBarAnimationMode
    var animationFrameRate: Int
    var previewPrimary: String
    var previewSecondary: String
    var timeZoneTitle: String
}

struct DashboardCompositionActions {
    let onManualRefresh: () -> Void
    let onSwitchProvider: (String) -> Void
    let onOpenProvider: (String) -> Void
    let onSelectProvider: (String) -> Void
    let isSortAlphabetically: () -> Bool
    let setSortAlphabetically: (Bool) -> Void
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
    let onManageModSync: (NSView) -> Void
    let onCheckForUpdates: () -> Void
    let onInstallUpdate: () -> Void
    let onOpenUpdateNotes: () -> Void
    let onClamp: () -> Void
    let onStatusLinksChanged: () -> Void
    let onDidShowPage: () -> Void
    let onDidClose: () -> Void
    let onDidResize: () -> Void
    var onInstallModSync: ((NSView) -> Void)? = nil
    var onModSyncVisibilityChanged: ((Bool) -> Void)? = nil
    var claudeEgressGuard = ClaudeEgressGuardPageActions()
    var onClaudeTokenAutoRefresh: (Bool) -> Void = { _ in }
}

/// Owns Dashboard shell, page composition, page lifecycle, and Status Links
/// editor coordination. It is deliberately independent of provider/network
/// refresh implementation and consumes only value/callback boundaries.
final class DashboardCompositionController {
    private let state: DashboardCompositionState
    private let actions: DashboardCompositionActions
    private let launchAtLoginController: LaunchAtLoginController
    private let launchWithChatGPTController: LaunchWithChatGPTController
    private var menuBarPreviewAnimationKind: MenuBarCompositorAnimationKind = .none
    private var menuBarPreviewAnimationIconImage: NSImage?
    private var menuBarPreviewAnimationSpriteImage: NSImage?
    private var menuBarAnimationFallbackActive = false
    private var isGlobalSettingsSearchActive = false
    private weak var globalSettingsSearchContent: NSView?
    private var globalSearchOriginSection: DashboardSection?
    private var globalSettingsSearchSections: Set<DashboardSection> = []
    private var globalSearchGroupsBySection: [DashboardSection: DashboardGlobalSearchGroupView] = [:]
    private var isBuildingGlobalSearchPage = false
    private var modSyncCardVisible = false
    private var modSyncApplicationHidden = false
    private var modSyncWindowMiniaturized = false
    private var modSyncVisibilityObservers: [NSObjectProtocol] = []
    private lazy var dashboardProviderPages = DashboardProviderPageCoordinator(
        actions: DashboardProviderPageActions(
            onRefresh: actions.onManualRefresh,
            onSwitchProvider: actions.onSwitchProvider,
            onOpenProvider: actions.onOpenProvider,
            onSelectProvider: actions.onSelectProvider,
            isSortAlphabetically: actions.isSortAlphabetically,
            setSortAlphabetically: actions.setSortAlphabetically
        )
    )
    private lazy var dashboardPreferencePages = DashboardPreferencePages(
        preferences: state.preferences,
        devBundleIdentifier: state.devBundleIdentifier,
        actions: DashboardPreferencePageActions(
            onToggle: actions.onToggle,
            onLaunchAtLogin: actions.onLaunchAtLogin,
            onLaunchWithChatGPT: actions.onLaunchWithChatGPT,
            onOpenLaunchWithChatGPTSettings: actions.onOpenLaunchWithChatGPTSettings,
            onInterval: actions.onInterval,
            onBalanceDisplayThresholdChanged: actions.onBalanceDisplayThresholdChanged,
            onQuotaProgressColorConfigurationChanged: actions.onQuotaProgressColorConfigurationChanged,
            onOffsetAdjust: actions.onOffsetAdjust,
            onOffsetValue: actions.onOffsetValue,
            onOffsetValueEnded: actions.onOffsetValueEnded,
            onOffsetReset: actions.onOffsetReset,
            onLanguage: actions.onLanguage,
            onMenuBarFontSizePreset: actions.onMenuBarFontSizePreset,
            onMenuBarIconSizePreset: actions.onMenuBarIconSizePreset,
            onMenuBarIconDisplayModeChanged: actions.onMenuBarIconDisplayModeChanged,
            onMenuBarIconDisplayDelayChanged: actions.onMenuBarIconDisplayDelayChanged,
            onMenuBarRightClickActionChanged: actions.onMenuBarRightClickActionChanged,
            onMenuBarAnimationModeChanged: actions.onMenuBarAnimationModeChanged,
            onMenuBarAnimationFrameRateChanged: actions.onMenuBarAnimationFrameRateChanged,
            onMenuBarQuotaWindowPreferenceChanged: actions.onMenuBarQuotaWindowPreferenceChanged,
            onMenuBarQuotaValueModeChanged: actions.onMenuBarQuotaValueModeChanged,
            onMenuBarQuotaResetDisplayModeChanged: actions.onMenuBarQuotaResetDisplayModeChanged,
            onMenuBarLunaReserveResetTimeModeChanged: actions.onMenuBarLunaReserveResetTimeModeChanged,
            onLunaReserveDisplayModeChanged: actions.onLunaReserveDisplayModeChanged,
            onBankedResetDisplayModeChanged: actions.onBankedResetDisplayModeChanged,
            onUpdateChannelChanged: actions.onUpdateChannelChanged,
            onOpenCCSwitch: actions.onOpenCCSwitch,
            onOpenSystemMenuBarSettings: actions.onOpenSystemMenuBarSettings,
            onManualRefresh: actions.onManualRefresh,
            onManageModSync: actions.onManageModSync,
            modSyncStatusProvider: state.modSyncStatus,
            onCheckForUpdates: actions.onCheckForUpdates,
            onInstallUpdate: actions.onInstallUpdate,
            onOpenUpdateNotes: actions.onOpenUpdateNotes,
            makeStatusLinksEditor: { [weak self] in
                self?.makeStatusLinksEditor()
                    ?? StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
            },
            onClamp: actions.onClamp,
            onInstallModSync: actions.onInstallModSync,
            modPanelStateProvider: state.modPanelState,
            claudeSourceTimelineProvider: state.claudeSourceTimeline,
            claudeLoginStatusProvider: state.claudeLoginStatus,
            onSearchableCopyChanged: { [weak self] in self?.invalidateSearchData() },
            claudeEgressGuard: actions.claudeEgressGuard,
            claudeTokenAutoRefreshProvider: state.claudeTokenAutoRefresh,
            onClaudeTokenAutoRefresh: actions.onClaudeTokenAutoRefresh
        ),
        launchAtLoginController: launchAtLoginController,
        launchWithChatGPTController: launchWithChatGPTController,
        notificationConfiguration: state.notificationConfiguration
    )
    private let pageSearchFilter = DashboardPageSearchFilter()
    private var pendingDashboardSearchWorkItem: DispatchWorkItem?
    private var pendingSearchCancellation: DashboardSearchCancellationToken?
    private var pendingSearchMatchWorkItem: DispatchWorkItem?
    private var cachedSearchRuntimeIdentity: DashboardSearchRuntimeIdentity?
    private var cachedSearchRuntimeTexts: [DashboardSection: [String]] = [:]
    private var dashboardSearchGeneration: UInt64 = 0
    private var searchDataRevision: UInt64 = 0
    private var lastAppliedSearchQuery: String?
    private var lastAppliedSearchRevision: UInt64 = 0
    private weak var lastAppliedSearchRoot: NSView?
    /// Query whose scroll offset was captured before a same-query data refresh.
    /// A new query must not reuse it.
    private var pendingSearchScrollPreserve: (query: String, offset: CGFloat)?
    /// Last query that finished projecting. Survives data invalidation so a
    /// repeat apply of that query does not reset scroll.
    private var lastSettledSearchQuery: String?
    private var synchronousSearchForTesting = false
    private var notificationNavigationConfigured = false
    private lazy var pageSession = DashboardPageSession(
        actions: DashboardWindowControllerActions(
            makeSectionPage: { [weak self] section in
                self?.makeSectionPageController(for: section)
                    ?? DashboardHostedPageViewController()
            },
            makeProviderPage: { [weak self] choice in
                self?.makeProviderPageController(for: choice)
                    ?? DashboardHostedPageViewController()
            },
            providerChoices: { [weak self] in self?.state.providerChoices() ?? [] },
            prepareForPageReplacement: { [weak self] in self?.prepareForPageReplacement() },
            didShowPage: { [weak self] in
                // Page replacement invokes this callback synchronously. The
                // toolbar's searchQuery is the live accepted editor value, so
                // the search page cannot be cleared by an older submission.
                if self?.isBuildingGlobalSearchPage != true {
                    self?.applyMountedPageSearch()
                }
                self?.updateModSyncCardVisibility()
                self?.actions.onDidShowPage()
            },
            didClose: { [weak self] in
                self?.setModSyncCardVisible(false)
                self?.actions.onDidClose()
            },
            didResize: { [weak self] in
                self?.actions.onDidResize()
            },
            onManualRefresh: actions.onManualRefresh,
            suspendSectionPage: { [weak self] section in
                DashboardPageInstrumentation.measure(.preferencePagesSuspend) {
                    self?.dashboardPreferencePages.suspend(section)
                }
            },
            activateSectionPage: { [weak self] section in
                self?.activateSectionPage(section)
            },
            invalidateSectionPages: { [weak self] in
                DashboardPageInstrumentation.measure(.preferencePagesTeardown) {
                    self?.dashboardPreferencePages.teardown()
                }
            }
        )
    )
    private lazy var windowController: DashboardWindowController = {
        let controller = DashboardWindowController()
        controller.didClose = { [weak self] in
            self?.setModSyncCardVisible(false)
            self?.actions.onDidClose()
        }
        controller.didResize = { [weak self] in self?.actions.onDidResize() }
        controller.onAppearanceDidChange = { [weak self] in self?.rebuild() }
        return controller
    }()

    init(
        state: DashboardCompositionState,
        actions: DashboardCompositionActions,
        launchAtLoginController: LaunchAtLoginController = LaunchAtLoginController(),
        launchWithChatGPTController: LaunchWithChatGPTController = LaunchWithChatGPTController()
    ) {
        self.state = state
        self.actions = actions
        self.launchAtLoginController = launchAtLoginController
        self.launchWithChatGPTController = launchWithChatGPTController
    }

    var window: NSWindow? { windowController.window }
    var isVisible: Bool { window?.isVisible == true }
    var contentHost: NSView { pageSession.contentHost }
    var section: DashboardSection { pageSession.section }
    var selectedProviderID: String? { pageSession.selectedProviderID }
    var pageContainerForTesting: DashboardPageContainerViewController {
        pageSession.pageContainer
    }
    var navigationHistoryForTesting: DashboardNavigationHistory {
        pageSession.navigationHistory
    }
    var searchMenuBarPageForTesting: DashboardMenuBarPage {
        dashboardPreferencePages.searchMenuBarPageForTesting
    }
    var isSearchProjectionActiveForTesting: Bool {
        dashboardPreferencePages.isSearchProjectionActiveForTesting
    }
    var scrollablePageForTesting: DashboardScrollablePageViewController? {
        pageSession.scrollablePage
    }

    func start() {
        installModSyncVisibilityObservers()
        configureNotificationNavigation()
        bindDashboardSearch()
        windowController.start()
        installMenuBarRestoreSnapshotProvider()
    }
    func open(
        initialSection: DashboardSection = .general,
        scrollOffsetY: CGFloat? = nil
    ) {
        installModSyncVisibilityObservers()
        configureNotificationNavigation()
        bindDashboardSearch()
        installMenuBarRestoreSnapshotProvider()
        let isNewWindow = windowController.window == nil
        windowController.open(initialSection: initialSection)
        modSyncWindowMiniaturized = windowController.window?.isMiniaturized ?? false
        modSyncApplicationHidden = NSApp.isHidden
        if isNewWindow {
            pageSession.installShell(on: windowController)
            pageSession.showSection(initialSection)
            if let scrollOffsetY {
                window?.makeFirstResponder(nil)
                restorePageScrollOffsetY(scrollOffsetY)
            }
        }
        windowController.present()
        modSyncWindowMiniaturized = windowController.window?.isMiniaturized ?? false
        modSyncApplicationHidden = NSApp.isHidden
        updateModSyncCardVisibility()
        refreshLaunchAtLogin()
        refreshLaunchWithChatGPT()
    }
    func rebuild() {
        invalidateSearchData()
        pageSession.rebuild(on: windowController)
    }
    func showSection(_ section: DashboardSection) {
        pageSession.selectSection(section)
        updateModSyncCardVisibility()
    }

    func revealClaudeEgressGuard() {
        pageSession.toolbarController.setQuery("")
        // Navigation mounts the page and settles its width-dependent layout synchronously.
        showSection(.advanced)
        dashboardPreferencePages.revealClaudeEgressGuard()
    }

    func showNotificationAgent(_ agent: BalanceNotificationAgent) {
        configureNotificationNavigation()
        if section != .notifications {
            pageSession.selectSection(.notifications)
        }
        pageSession.navigate(to: .route("notifications/agent/\(agent.rawValue)"))
    }

    private func configureNotificationNavigation() {
        guard !notificationNavigationConfigured else { return }
        notificationNavigationConfigured = true
        pageSession.onShowExtendedNavigationDestination = { [weak self] route in
            self?.dashboardPreferencePages.showNotificationRoute(route) ?? false
        }
        dashboardPreferencePages.setNotificationNavigationHandler { [weak self] route in
            self?.pageSession.navigate(to: .route(route))
        }
    }
    func showProvider(_ providerID: String) { pageSession.showProvider(providerID) }
    func teardown() {
        setModSyncCardVisible(false)
        removeModSyncVisibilityObservers()
        invalidateSearchData()
        isGlobalSettingsSearchActive = false
        dashboardPreferencePages.setSearchProjectionActive(false)
        globalSettingsSearchContent = nil
        globalSearchOriginSection = nil
        globalSettingsSearchSections.removeAll()
        globalSearchGroupsBySection.removeAll()
        dashboardProviderPages.teardown()
        dashboardPreferencePages.teardown()
        pageSession.teardown()
        windowController.teardown()
    }

    func refreshDisplayTimeZone(snapshot: Snapshot, refreshDate: Date?, revision: UInt64) {
        dashboardPreferencePages.refreshDisplayTimeZone()
        let input = makeProviderPageInput(
            snapshot: snapshot,
            refreshDate: refreshDate,
            useLastSuccessfulRefresh: false,
            revision: revision
        )
        dashboardProviderPages.refreshDisplayTimeZone(input: input)
        // Reformat the mounted menu-bar preview without rebuilding the whole dashboard.
        refreshMenuBarPage(snapshot: snapshot, invalidateSearchData: false, reapplySearch: false)
        // Timezone titles and offsets participate in global settings search.
        invalidateSearchData()
        if !pageSession.toolbarController.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyMountedPageSearch()
        }
    }

    func refreshMountedPage(snapshot: Snapshot, refreshDate: Date?, revision: UInt64) {
        invalidateSearchData()
        _ = dashboardProviderPages.refreshMountedPage(
            input: makeProviderPageInput(
                snapshot: snapshot,
                refreshDate: refreshDate,
                useLastSuccessfulRefresh: false,
                revision: revision
            )
        )
        refreshMenuBarPage(
            snapshot: snapshot,
            invalidateSearchData: false,
            reapplySearch: false
        )
        if !pageSession.toolbarController.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyMountedPageSearch()
        }
    }

    func refreshMenuBarPage(snapshot: Snapshot) {
        refreshMenuBarPage(
            snapshot: snapshot,
            invalidateSearchData: true,
            reapplySearch: true
        )
    }

    private func refreshMenuBarPage(
        snapshot: Snapshot,
        invalidateSearchData: Bool,
        reapplySearch: Bool
    ) {
        guard canUpdateSettingsPage(.menuBar) else { return }
        if invalidateSearchData {
            self.invalidateSearchData()
        }
        dashboardPreferencePages.refreshMenuBar(
            snapshot: snapshot,
            menuBarSnapshot: state.menuBarSnapshot,
            statusItemVisibility: state.statusItemVisibility(),
            iconImage: state.iconImage(),
            animationIconImage: idleSafeMenuBarPreviewAnimationIconImage,
            animationKind: menuBarPreviewAnimationKind,
            animationSpriteImage: menuBarPreviewAnimationSpriteImage,
            animationFallbackActive: menuBarAnimationFallbackActive
        )
        if reapplySearch,
           !pageSession.toolbarController.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyMountedPageSearch()
        }
    }

    func refreshMenuPage() {
        guard canUpdateSettingsPage(.menu) else { return }
        invalidateSearchData()
        dashboardPreferencePages.refreshMenu()
        if !pageSession.toolbarController.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyMountedPageSearch()
        } else {
            DashboardKeyViewLoop.invalidate(window)
        }
    }

    func refreshNotificationsPage() {
        guard canUpdateSettingsPage(.notifications) else { return }
        dashboardPreferencePages.refreshNotifications()
        if !pageSession.toolbarController.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            applyMountedPageSearch()
        } else {
            DashboardKeyViewLoop.invalidate(window)
        }
    }

    /// Mirrors an already-rendered menu bar frame into the visible preview.
    /// This must stay separate from refreshMenuBarPage so animation frames do
    /// not rebuild the Dashboard page or recalculate its layout.
    func updateMenuBarPreviewIcon(_ image: NSImage?) {
        if let image {
            menuBarPreviewAnimationIconImage = image
        }
        guard canUpdateSettingsPage(.menuBar) else { return }
        dashboardPreferencePages.updateMenuBarPreviewIcon(image)
    }

    /// Stores the native CA animation state even while the Dashboard is
    /// closed.  A later page creation receives the current state in its input;
    /// a visible page only performs a lightweight host/layer update here.
    func updateMenuBarPreviewAnimation(active: Bool, iconImage: NSImage?) {
        menuBarPreviewAnimationKind = active ? .codexRotation : .none
        if let iconImage {
            menuBarPreviewAnimationIconImage = iconImage
        }
        menuBarPreviewAnimationSpriteImage = nil
        guard canUpdateSettingsPage(.menuBar) else { return }
        dashboardPreferencePages.updateMenuBarPreviewAnimation(
            kind: menuBarPreviewAnimationKind,
            iconImage: iconImage ?? menuBarPreviewAnimationIconImage,
            spriteImage: nil
        )
    }

    func updateClaudeMenuBarPreviewAnimation(
        active: Bool,
        iconImage: NSImage?,
        spriteImage: NSImage?
    ) {
        updateSpriteMenuBarPreviewAnimation(
            kind: .claudeThinking,
            active: active,
            iconImage: iconImage,
            spriteImage: spriteImage
        )
    }

    func updateGrokMenuBarPreviewAnimation(
        active: Bool,
        iconImage: NSImage?,
        spriteImage: NSImage?
    ) {
        let kind: MenuBarCompositorAnimationKind
        switch state.preferences.menuBarAnimationMode {
        case .efficient:
            kind = .grokThinking
        case .synchronized:
            kind = .grokThinkingBitmap
        }
        updateSpriteMenuBarPreviewAnimation(
            kind: kind,
            active: active,
            iconImage: iconImage,
            spriteImage: spriteImage
        )
    }

    private func updateSpriteMenuBarPreviewAnimation(
        kind: MenuBarCompositorAnimationKind,
        active: Bool,
        iconImage: NSImage?,
        spriteImage: NSImage?
    ) {
        menuBarPreviewAnimationKind = active ? kind : .none
        if active {
            if let iconImage {
                menuBarPreviewAnimationIconImage = iconImage
            }
            if let spriteImage {
                menuBarPreviewAnimationSpriteImage = spriteImage
            }
        } else {
            menuBarPreviewAnimationSpriteImage = nil
        }
        guard canUpdateSettingsPage(.menuBar) else { return }
        dashboardPreferencePages.updateMenuBarPreviewAnimation(
            kind: menuBarPreviewAnimationKind,
            iconImage: iconImage ?? menuBarPreviewAnimationIconImage,
            spriteImage: active ? (spriteImage ?? menuBarPreviewAnimationSpriteImage) : nil
        )
    }

    /// Idle Dashboard rebuilds must not reuse a previous client's thinking
    /// bitmap as the static preview source (Issue #332).
    private var idleSafeMenuBarPreviewAnimationIconImage: NSImage? {
        menuBarPreviewAnimationKind.isActive ? menuBarPreviewAnimationIconImage : nil
    }

    func updateMenuBarAnimationFallback(active: Bool) {
        menuBarAnimationFallbackActive = active
        guard canUpdateSettingsPage(.menuBar) else { return }
        dashboardPreferencePages.updateMenuBarAnimationFallback(active: active)
    }

    func refreshMenuBarWidthAdjustment(
        _ widthAdjustment: Double,
        horizontalPadding: CGFloat
    ) {
        guard canUpdateSettingsPage(.menuBar) else { return }
        dashboardPreferencePages.refreshMenuBarWidthAdjustment(
            widthAdjustment,
            horizontalPadding: horizontalPadding
        )
    }

    func finishMenuBarWidthAdjustment(
        _ widthAdjustment: Double,
        horizontalPadding: CGFloat
    ) {
        dashboardPreferencePages.finishMenuBarWidthAdjustment(
            widthAdjustment,
            horizontalPadding: horizontalPadding
        )
    }

    func refreshUpdateState() {
        let updateState = state.updateState()
        dashboardPreferencePages.refreshUpdateState(updateState)
        dashboardPreferencePages.refreshAutomaticUpdatePreference(state.preferences)
        pageSession.setShowsUpdateAvailableBadge(
            DashboardUpdatePresentation.make(for: updateState).showsUpdateBadge
        )
    }

    /// Live CC Switch connection update from the file watcher. Section
    /// activation reads the same cache, so this only has to cover an
    /// already-visible General page.
    func refreshCCSwitchConnectionSummaries() {
        guard canUpdateSettingsPage(.general) else { return }
        dashboardPreferencePages.refreshConnectionSummaries(state.ccSwitchConnectionSummaries())
        invalidateSearchData()
    }

    /// Live Claude Mod realtime sync status from the coordinator's detection and the
    /// pipeline's snapshot evidence. Covers an already-visible General page and an
    /// active global search projection.
    func refreshModSync() {
        guard canUpdateSettingsPage(.general) else { return }
        dashboardPreferencePages.refreshModSync()
        invalidateSearchData()
    }

    /// Both Advanced page copies re-read the egress guard settings, and the General page's
    /// calibration row swaps between the login line and the "official requests are off" note;
    /// both are searchable, so search data is refreshed.
    func refreshClaudeTokenAutoRefresh(_ presentation: ClaudeTokenRefreshPresentation) {
        if dashboardPreferencePages.refreshClaudeTokenAutoRefresh(presentation) { invalidateSearchData() }
    }

    func refreshClaudeEgressGuard() {
        dashboardPreferencePages.refreshClaudeEgressGuard()
        invalidateSearchData()
    }

    /// The calibration interval bounds the official-validity choices on the Advanced page and is
    /// quoted in the Claude sources footnote on the General page; both are searchable, so the
    /// built search indexes are dropped.
    func refreshClaudeSourceValidity() {
        dashboardPreferencePages.refreshClaudeSourceValidity()
        invalidateSearchData()
    }

    /// New Claude source activity or status: redraws the Advanced page's timeline and the
    /// General page's login line. The chart carries no searchable text; the login line does,
    /// so search data is refreshed only when that line changed.
    func refreshClaudeSourceTimeline() {
        if dashboardPreferencePages.refreshClaudeSourceTimeline() {
            invalidateSearchData()
        }
    }

    func refreshLaunchAtLogin() {
        guard canUpdateSettingsPage(.general) else { return }
        dashboardPreferencePages.refreshLaunchAtLogin()
    }

    func refreshLaunchAtLogin(_ state: LaunchAtLoginState) {
        guard canUpdateSettingsPage(.general) else { return }
        dashboardPreferencePages.refreshLaunchAtLogin(state)
    }

    func refreshLaunchWithChatGPT() {
        guard canUpdateSettingsPage(.general) else { return }
        dashboardPreferencePages.refreshLaunchWithChatGPT()
    }

    func refreshLaunchWithChatGPT(_ state: LaunchWithChatGPTState) {
        guard canUpdateSettingsPage(.general) else { return }
        dashboardPreferencePages.refreshLaunchWithChatGPT(state)
    }

    func updateMenuStatusVisibility(_ visible: Bool, animated: Bool) {
        dashboardPreferencePages.updateMenuStatusVisibility(visible, animated: animated)
        DashboardKeyViewLoop.invalidate(window)
    }

    func restoreRequiredMenuBarToggle(identifier: String) {
        dashboardPreferencePages.restoreRequiredMenuBarToggle(identifier: identifier)
    }

    func clampScrollBounds() {
        // NSScrollView/NSClipView owns ordinary bounds clamping. This hook is
        // retained for the Advanced page's layout callback.
    }

    func addStatusLinkForTesting() { addStatusLink(at: state.statusLinks().count) }

    func makePageForTesting(_ section: DashboardSection) -> NSView {
        let pageView = makeSectionPage(for: section)
        switch section {
        case .about:
            return pageView
        default:
            return DashboardScrollablePageViewController.makePageView(hosting: pageView)
        }
    }

    func makeWindowForTesting(showing section: DashboardSection) -> NSWindow? {
        bindDashboardSearch()
        installMenuBarRestoreSnapshotProvider()
        open(initialSection: section)
        return windowController.window
    }

    func restorePageScrollOffsetY(_ offset: CGFloat) {
        window?.layoutIfNeeded()
        contentHost.layoutSubtreeIfNeeded()
        pageSession.restorePageScrollOffsetY(offset)
        window?.makeFirstResponder(nil)
    }

    func pageScrollOffsetY() -> CGFloat {
        pageSession.pageScrollOffsetY()
    }

    func setPersistRestoreTokenForTesting(
        _ persist: @escaping (DashboardRestoreToken) -> Void
    ) {
        dashboardPreferencePages.setPersistRestoreToken(persist)
    }

    func setRelaunchApplicationForTesting(_ relaunch: @escaping () -> Void) {
        dashboardPreferencePages.setRelaunchApplication(relaunch)
    }

    private func installMenuBarRestoreSnapshotProvider() {
        dashboardPreferencePages.setRestoreSnapshotProvider { [weak self] in
            guard let self else {
                return DashboardRestoreToken(section: .menuBar, scrollOffsetY: 0)
            }
            return DashboardRestoreToken(
                section: self.section,
                scrollOffsetY: Double(self.pageSession.pageScrollOffsetY())
            )
        }
        dashboardPreferencePages.setSearchRestoreSnapshotProvider { [weak self] in
            guard let self else {
                return DashboardRestoreToken(section: .menuBar, scrollOffsetY: 0)
            }
            return DashboardRestoreToken(
                section: .menuBar,
                scrollOffsetY: Double(self.pageSession.sectionScrollOffsetY(.menuBar))
            )
        }
    }

    func teardownForTesting() { teardown() }

    var searchQueryForTesting: String { pageSession.toolbarController.searchQuery }

    func applySearchQueryForTesting(_ query: String) {
        synchronousSearchForTesting = true
        defer { synchronousSearchForTesting = false }
        pageSession.toolbarController.setQuery(query)
        pendingDashboardSearchWorkItem?.cancel()
        dashboardSearchGeneration &+= 1
        handleDashboardSearch(query)
    }

    func currentHostedPageContentForTesting() -> NSView {
        pageSession.currentHostedPageContent()
    }

    func visibleSearchCopyForTesting(in view: NSView) -> [String] {
        pageSearchFilter.visibleCopyForTesting(in: view)
    }

    func searchRuntimeTextsForTesting() -> [DashboardSection: [String]] {
        settingsSearchRuntimeTexts()
    }

    private func bindDashboardSearch() {
        pageSession.shouldPreserveSectionSelection = { [weak self] target in
            guard let self else { return false }
            let query = self.pageSession.toolbarController.searchQuery
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return !query.isEmpty
                && target != .about
                && (self.isGlobalSettingsSearchActive
                    || self.pageSession.mountedSection == .about)
        }
        pageSession.onPreservedSectionSelection = { [weak self] target in
            guard let self,
                  self.pageSession.mountedSection == .about,
                  target != .about else { return }
            let query = self.pageSession.toolbarController.searchQuery
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return }
            // About remains mounted while the logical selection changes. Move
            // directly into the Settings search root so no unfiltered target
            // page is displayed between the two presentations.
            self.applyMountedPageSearch(queryOverride: query)
        }
        pageSession.preparePageForDisplay = { [weak self] in
            guard let self,
                  !self.isBuildingGlobalSearchPage,
                  self.pageSession.section == .about else { return }
            let query = self.pageSession.toolbarController.searchQuery
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !query.isEmpty else { return }
            // A Settings -> About navigation replaces the root. Apply the
            // visible-copy projection before display so the first frame is
            // already filtered.
            self.applyMountedPageSearch(queryOverride: query, synchronously: true)
        }
        pageSession.toolbarController.onSearchQueryChanged = { [weak self] query in
            self?.scheduleDashboardSearch(query)
        }
    }

    private func scheduleDashboardSearch(_ query: String) {
        pendingDashboardSearchWorkItem?.cancel()
        dashboardSearchGeneration &+= 1
        let generation = dashboardSearchGeneration
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            handleDashboardSearch(query)
            return
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, self.dashboardSearchGeneration == generation else { return }
            self.handleDashboardSearch(query)
        }
        pendingDashboardSearchWorkItem = work
        DispatchQueue.main.async(execute: work)
    }

    private func invalidateSearchData() {
        let activeQuery = pageSession.toolbarController.searchQuery
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if activeQuery.isEmpty {
            pendingSearchScrollPreserve = nil
        } else {
            // Capture before refresh mutates the mounted pages. The rematch
            // below must put this offset back instead of scrolling to the
            // first match.
            pendingSearchScrollPreserve = (
                query: activeQuery,
                offset: pageSession.pageScrollOffsetY()
            )
        }
        searchDataRevision &+= 1
        cancelPendingSearchMatch()
        pageSearchFilter.prepareForDataRefresh()
        lastAppliedSearchQuery = nil
        lastAppliedSearchRoot = nil
    }

    private func handleDashboardSearch(_ query: String) {
        defer { updateModSyncCardVisibility() }
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty {
            if isGlobalSettingsSearchActive {
                clearGlobalSettingsSearch()
                return
            }
            if pageSession.mountedSection != section {
                _ = pageSession.restoreCurrentNavigation()
                return
            }
            applyMountedPageSearch()
            return
        }
        if selectedProviderID != nil || section == .about {
            isGlobalSettingsSearchActive = false
            dashboardPreferencePages.setSearchProjectionActive(false)
            globalSettingsSearchContent = nil
            globalSearchOriginSection = nil
            globalSettingsSearchSections.removeAll()
            globalSearchGroupsBySection.removeAll()
            applyMountedPageSearch(queryOverride: query)
            return
        }
        if !isGlobalSettingsSearchActive {
            isGlobalSettingsSearchActive = true
            showGlobalSettingsSearchPage(initialQuery: needle)
            return
        }
        applyMountedPageSearch(queryOverride: query)
    }

    private func applyMountedPageSearch(
        queryOverride: String? = nil,
        synchronously: Bool = false
    ) {
        let query = queryOverride ?? pageSession.toolbarController.searchQuery
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if needle.isEmpty, isGlobalSettingsSearchActive {
            clearGlobalSettingsSearch()
            return
        }
        if selectedProviderID != nil || section == .about {
            isGlobalSettingsSearchActive = false
            dashboardPreferencePages.setSearchProjectionActive(false)
            globalSettingsSearchContent = nil
            globalSearchOriginSection = nil
            globalSettingsSearchSections.removeAll()
        } else if !needle.isEmpty, !isGlobalSettingsSearchActive {
            isGlobalSettingsSearchActive = true
            showGlobalSettingsSearchPage(initialQuery: query)
            return
        } else if !needle.isEmpty, isGlobalSettingsSearchActive,
                  pageSession.currentHostedPageContent() !== globalSettingsSearchContent {
            guard !isBuildingGlobalSearchPage else { return }
            showGlobalSettingsSearchPage(initialQuery: query)
            return
        }
        pageSearchFilter.statusLinks = state.statusLinks()
        if !needle.isEmpty, isGlobalSettingsSearchActive {
            addGlobalSettingsSearchPages(matching: needle)
        }
        let root = pageSession.currentHostedPageContent()
        if lastAppliedSearchQuery == query,
           lastAppliedSearchRevision == searchDataRevision,
           lastAppliedSearchRoot === root {
            return
        }
        submitSearch(
            query: query,
            root: root,
            pageTitle: currentSearchPageTitle(),
            mode: currentSearchMode(),
            synchronously: synchronously
        )
        DashboardKeyViewLoop.resignUnreachableFirstResponder(window)
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return }
    }

    private func cancelPendingSearchMatch() {
        pendingSearchCancellation?.cancel()
        pendingSearchCancellation = nil
        pendingSearchMatchWorkItem?.cancel()
        pendingSearchMatchWorkItem = nil
    }

    private func submitSearch(
        query: String,
        root: NSView,
        pageTitle: String,
        mode: DashboardPageSearchMode,
        synchronously: Bool = false
    ) {
        cancelPendingSearchMatch()
        if query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            pendingSearchScrollPreserve = nil
            lastSettledSearchQuery = nil
            _ = pageSearchFilter.apply(
                query: query,
                to: root,
                pageTitle: pageTitle,
                mode: mode
            )
            lastAppliedSearchQuery = query
            lastAppliedSearchRevision = searchDataRevision
            lastAppliedSearchRoot = root
            return
        }
        // Decide scroll before matching. `nil` means this apply must not move
        // the scroll view at all.
        let scrollTarget = searchScrollTarget(for: query)
        let documents = pageSearchFilter.searchDocuments(for: root, mode: mode)
        let queryRevision = searchDataRevision
        let queryGeneration = dashboardSearchGeneration
        let rootID = ObjectIdentifier(root)

        if synchronously || synchronousSearchForTesting || AutomatedTestHost.isRunning {
            let matches = DashboardPageSearch.matchDocuments(documents, query: query)
            _ = pageSearchFilter.apply(
                query: query,
                to: root,
                pageTitle: pageTitle,
                mode: mode,
                matchedDocumentIDs: Set(matches.map(\.documentID))
            )
            settleSearchScroll(to: scrollTarget)
            lastSettledSearchQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
            lastAppliedSearchQuery = query
            lastAppliedSearchRevision = queryRevision
            lastAppliedSearchRoot = root
            return
        }

        let cancellation = DashboardSearchCancellationToken()
        pendingSearchCancellation = cancellation
        let workItem = DispatchWorkItem { [weak self] in
            let matches = DashboardPageSearch.matchDocuments(
                documents,
                query: query,
                isCancelled: { cancellation.isCancelled }
            )
            guard !cancellation.isCancelled else { return }
            let matchedDocumentIDs = Set(matches.map(\.documentID))
            DispatchQueue.main.async { [weak self] in
                guard let self,
                      !cancellation.isCancelled,
                      self.dashboardSearchGeneration == queryGeneration,
                      self.searchDataRevision == queryRevision,
                      self.pageSession.toolbarController.searchQuery == query else {
                    return
                }
                let currentRoot = self.pageSession.currentHostedPageContent()
                guard ObjectIdentifier(currentRoot) == rootID else { return }
                _ = self.pageSearchFilter.apply(
                    query: query,
                    to: currentRoot,
                    pageTitle: pageTitle,
                    mode: mode,
                    matchedDocumentIDs: matchedDocumentIDs
                )
                self.settleSearchScroll(to: scrollTarget)
                self.lastSettledSearchQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
                self.lastAppliedSearchQuery = query
                self.lastAppliedSearchRevision = queryRevision
                self.lastAppliedSearchRoot = currentRoot
            }
        }
        pendingSearchMatchWorkItem = workItem
        DispatchQueue.global(qos: .userInitiated).async(execute: workItem)
    }

    /// Search filtering only hides and restores rows. Scroll policy lives here:
    /// the first query and a changed query start at offset 0;
    /// a same-query refresh returns the offset captured before that refresh.
    /// A repeat apply of the query already on screen returns nil.
    private func searchScrollTarget(for query: String) -> CGFloat? {
        let needle = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let preserve = pendingSearchScrollPreserve
        pendingSearchScrollPreserve = nil
        if let preserve, preserve.query == needle {
            return preserve.offset
        }
        if lastSettledSearchQuery == needle {
            return nil
        }
        return 0
    }

    private func settleSearchScroll(to target: CGFloat?) {
        guard let target else {
            pageSession.cancelScheduledPageScrollRestoration()
            return
        }
        // Compare before layout. A matching offset, including steady-state
        // typing that is already at the top, must not force a window layout.
        guard abs(pageSession.pageScrollOffsetY() - target) > 1 else {
            pageSession.cancelScheduledPageScrollRestoration()
            return
        }
        pageSession.schedulePageScrollRestoration(target)
    }

    private func showGlobalSettingsSearchPage(initialQuery: String? = nil) {
        guard !isBuildingGlobalSearchPage else { return }
        isBuildingGlobalSearchPage = true
        defer { isBuildingGlobalSearchPage = false }
        dashboardPreferencePages.setSearchProjectionActive(true)
        if pageSession.currentHostedPageContent() !== globalSettingsSearchContent,
           pageSession.mountedSection != .about {
            globalSearchOriginSection = section
        } else if pageSession.mountedSection == .about {
            // About content is not a settings origin page. If a non-empty
            // query crosses into Settings, clearing it must build the newly
            // selected logical section instead of restoring About.
            globalSearchOriginSection = nil
        }
        pageSearchFilter.resetSearchState()
        pendingSearchScrollPreserve = nil
        lastSettledSearchQuery = nil
        lastAppliedSearchQuery = nil
        lastAppliedSearchRoot = nil
        globalSettingsSearchContent = nil
        globalSettingsSearchSections.removeAll()
        globalSearchGroupsBySection.removeAll()
        pageSearchFilter.statusLinks = state.statusLinks()
        pageSession.showSearchResults(makeContent: { [weak self] in
            guard let self else {
                return DashboardSettingsComponents.makeSettingsPageContent([])
            }
            let content = self.makeGlobalSettingsSearchContent()
            self.globalSettingsSearchContent = content
            return content
        }, preservingCurrentPage: true)
        // The first committed query must build its complete candidate set in
        // the same turn. Otherwise a direct query can miss dynamic sections
        // until a later edit happens to broaden or change the query.
        let initialQuery = (initialQuery ?? pageSession.toolbarController.searchQuery)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !initialQuery.isEmpty {
            addGlobalSettingsSearchPages(matching: initialQuery)
            let root = pageSession.currentHostedPageContent()
            submitSearch(
                query: initialQuery,
                root: root,
                pageTitle: "",
                mode: .titles
            )
        }
    }

    private func clearGlobalSettingsSearch() {
        if let current = globalSettingsSearchContent {
            _ = pageSearchFilter.apply(
                query: "",
                to: current,
                pageTitle: "",
                mode: .titles
            )
        }
        isGlobalSettingsSearchActive = false
        dashboardPreferencePages.setSearchProjectionActive(false)
        globalSettingsSearchContent = nil
        globalSettingsSearchSections.removeAll()
        globalSearchGroupsBySection.removeAll()
        globalSearchOriginSection = nil
        pendingSearchScrollPreserve = nil
        lastSettledSearchQuery = nil
        lastAppliedSearchQuery = nil
        lastAppliedSearchRoot = nil
        _ = pageSession.restoreCurrentNavigation()
    }

    private func makeGlobalSettingsSearchContent() -> NSView {
        let content = DashboardGlobalSearchResultsView()
        content.translatesAutoresizingMaskIntoConstraints = false
        return content
    }

    /// The cached texts plus the live Claude login line (its time changes with every credential
    /// read, so it stays out of the cache identity).
    private func settingsSearchRuntimeTexts() -> [DashboardSection: [String]] {
        var texts = cachedOrBuiltSettingsSearchRuntimeTexts()
        texts[.general, default: []].append(DashboardGeneralPage.claudeLoginLine(
            state.claudeLoginStatus(), timeZone: state.preferences.effectiveDisplayTimeZone).text)
        return texts
    }

    private func cachedOrBuiltSettingsSearchRuntimeTexts() -> [DashboardSection: [String]] {
        let preferences = state.preferences
        let snapshot = state.snapshot()
        let presentation = DashboardMenuBarPage.presentation(
            for: snapshot,
            showAmount: preferences.showMenuBarAmount,
            showReset: preferences.showMenuBarReset,
            quotaValueMode: preferences.menuBarQuotaValueMode,
            quotaResetDisplayMode: preferences.menuBarQuotaResetDisplayMode,
            lunaReserveResetTimeMode: preferences.menuBarLunaReserveResetTimeMode,
            timeZone: preferences.effectiveDisplayTimeZone,
            resolving: state.menuBarSnapshot
        )
        // Connection summaries are an in-memory cache. This path must not
        // open SQLite.
        let identity = DashboardSearchRuntimeIdentity(
            languageKey: "\(AppLanguage.selected.rawValue)|\(AppLanguage.resolved.rawValue)",
            ccSwitchConnectionSummaries: state.ccSwitchConnectionSummaries(),
            updateState: state.updateState(),
            balanceDisplayThreshold: preferences.balanceDisplayThreshold,
            statusLinks: state.statusLinks(),
            menuBarIconOffsetY: preferences.menuBarIconOffsetY,
            menuBarAmountOffsetY: preferences.menuBarAmountOffsetY,
            menuBarWidthAdjustment: preferences.menuBarStatusItemWidthAdjustment,
            animationMode: preferences.menuBarAnimationMode,
            animationFrameRate: preferences.menuBarAnimationFrameRate,
            previewPrimary: presentation.primary,
            previewSecondary: presentation.secondary,
            timeZoneTitle: TimeZoneCityCatalog.displayTitle(for: state.preferences.displayTimeZoneSelection)
        )
        if identity == cachedSearchRuntimeIdentity {
            return cachedSearchRuntimeTexts
        }
        var texts = DashboardSettingsSearchRuntime.textsBySection(
            updateState: identity.updateState,
            balanceDisplayThreshold: identity.balanceDisplayThreshold,
            statusLinks: identity.statusLinks,
            menuBarIconOffsetY: identity.menuBarIconOffsetY,
            menuBarAmountOffsetY: identity.menuBarAmountOffsetY,
            menuBarWidthAdjustment: identity.menuBarWidthAdjustment,
            animationMode: identity.animationMode,
            animationFrameRate: identity.animationFrameRate,
            menuBarPreviewPrimary: identity.previewPrimary,
            menuBarPreviewSecondary: identity.previewSecondary,
            ccSwitchConnectionSummaries: identity.ccSwitchConnectionSummaries,
            timeZoneTitle: identity.timeZoneTitle
        )
        texts[.general, default: []].append(contentsOf: TimeZoneCityCatalog.all.flatMap { city in
            [city.title, TimeZoneCityCatalog.continentTitle(for: city.identifier)]
        })
        cachedSearchRuntimeIdentity = identity
        cachedSearchRuntimeTexts = texts
        return texts
    }

    private func addGlobalSettingsSearchPages(matching query: String) {
        guard let searchContent = globalSettingsSearchContent,
              let resultStack = searchContent as? DashboardGlobalSearchResultsView else { return }
        // Materialize only catalog/runtime candidates for this query. Every
        // candidate uses the same real-row projection so changing query
        // length never changes the representation of an existing result.
        let ranked = DashboardSettingsSearchCatalog.rankedSections(
            query: query,
            runtimeTexts: settingsSearchRuntimeTexts()
        )
        let orderedSettingsSections = DashboardSection.allCases
        var candidateSections = ranked.map(\.section)
        if !candidateSections.contains(section) {
            candidateSections.append(section)
        }
        let missingSections = candidateSections.filter {
            !globalSettingsSearchSections.contains($0)
        }
        guard !missingSections.isEmpty else { return }

        for settingsSection in missingSections {
            let group = DashboardGlobalSearchGroupView()
            group.settingsSection = settingsSection
            group.translatesAutoresizingMaskIntoConstraints = false
            populateGlobalSearchGroup(group, for: settingsSection)
            resultStack.addGroup(group, spacing: DashboardSettingsComponents.settingsSectionSpacing)
            globalSettingsSearchSections.insert(settingsSection)
            globalSearchGroupsBySection[settingsSection] = group
            DashboardPageSearchDiagnostics.globalSearchPagesMaterializedCount += 1
        }
        pageSearchFilter.markSearchStructureChanged()

        let empty = resultStack.arrangedSubviews.first {
            $0.identifier == DashboardPageSearch.emptyStateIdentifier
        }
        let orderedGroups = resultStack.arrangedSubviews
            .compactMap { $0 as? DashboardGlobalSearchGroupView }
            .sorted { lhs, rhs in
                let lhsIndex = orderedSettingsSections.firstIndex(of: lhs.settingsSection) ?? .max
                let rhsIndex = orderedSettingsSections.firstIndex(of: rhs.settingsSection) ?? .max
                return lhsIndex < rhsIndex
            }
        resultStack.setViews(orderedGroups, in: .top)
        if let empty {
            resultStack.addView(empty, in: .top)
        }
        resultStack.needsLayout = true
    }


    private func populateGlobalSearchGroup(
        _ group: DashboardGlobalSearchGroupView,
        for settingsSection: DashboardSection
    ) {
        let page = makeSectionPage(for: settingsSection, forSearch: true)
        let sourceStack: NSStackView? = {
            if let stack = page as? NSStackView { return stack }
            return page.subviews.compactMap { $0 as? NSStackView }.first
        }()
        for sourceSection in sourceStack?.arrangedSubviews ?? [] {
            sourceStack?.removeView(sourceSection)
            sourceSection.removeFromSuperview()
            group.addSection(sourceSection, spacing: DashboardSettingsComponents.settingsSectionSpacing)
        }
        if settingsSection == .about { group.installAboutHover() }
    }

    private func currentSearchPageTitle() -> String {
        if isGlobalSettingsSearchActive { return "" }
        if let selectedProviderID,
           let name = state.providerChoices().first(where: { $0.id == selectedProviderID })?.name {
            return name
        }
        return section.title
    }

    private func currentSearchMode() -> DashboardPageSearchMode {
        selectedProviderID != nil || section == .about ? .visibleCopy : .titles
    }

    private func canUpdateSettingsPage(_ target: DashboardSection) -> Bool {
        window?.isVisible == true && (section == target || isGlobalSettingsSearchActive)
    }

    private func updateModSyncCardVisibility() {
        let visible = window?.isVisible == true
            && !modSyncWindowMiniaturized
            && window?.isMiniaturized != true
            && !modSyncApplicationHidden
            && !NSApp.isHidden
            && (section == .general || isGlobalSettingsSearchActive)
        setModSyncCardVisible(visible)
    }

    private func setModSyncCardVisible(_ visible: Bool) {
        guard modSyncCardVisible != visible else { return }
        modSyncCardVisible = visible
        actions.onModSyncVisibilityChanged?(visible)
    }

    private func installModSyncVisibilityObservers() {
        guard modSyncVisibilityObservers.isEmpty else { return }
        let center = NotificationCenter.default
        modSyncApplicationHidden = NSApp.isHidden
        modSyncVisibilityObservers = [
            center.addObserver(forName: NSWindow.didMiniaturizeNotification, object: nil, queue: .main) { [weak self] notification in
                guard let self,
                      let eventWindow = notification.object as? NSWindow,
                      let dashboardWindow = self.window,
                      eventWindow === dashboardWindow else { return }
                self.modSyncWindowMiniaturized = true
                self.updateModSyncCardVisibility()
            },
            center.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: nil, queue: .main) { [weak self] notification in
                guard let self,
                      let eventWindow = notification.object as? NSWindow,
                      let dashboardWindow = self.window,
                      eventWindow === dashboardWindow else { return }
                self.modSyncWindowMiniaturized = false
                self.updateModSyncCardVisibility()
            },
            center.addObserver(forName: NSApplication.didHideNotification, object: NSApp, queue: .main) { [weak self] _ in
                self?.modSyncApplicationHidden = true
                self?.updateModSyncCardVisibility()
            },
            center.addObserver(forName: NSApplication.didUnhideNotification, object: NSApp, queue: .main) { [weak self] _ in
                self?.modSyncApplicationHidden = false
                self?.updateModSyncCardVisibility()
            },
        ]
    }

    private func removeModSyncVisibilityObservers() {
        modSyncVisibilityObservers.forEach(NotificationCenter.default.removeObserver)
        modSyncVisibilityObservers.removeAll()
    }

    private func prepareForPageReplacement() {
        dashboardProviderPages.unmount()
    }

    private func activateSectionPage(_ section: DashboardSection) {
        dashboardPreferencePages.activate(section)
        switch section {
        case .general:
            dashboardPreferencePages.refreshConnectionSummaries(state.ccSwitchConnectionSummaries())
            dashboardPreferencePages.refreshUpdateState(state.updateState())
            dashboardPreferencePages.refreshLaunchAtLogin()
            dashboardPreferencePages.refreshLaunchWithChatGPT()
            // The General page is cached. Apply Mod changes that arrived while another
            // page was mounted before showing its Mod row again.
            dashboardPreferencePages.refreshModSync()
        case .menuBar:
            dashboardPreferencePages.refreshMenuBar(
                snapshot: state.snapshot(),
                menuBarSnapshot: state.menuBarSnapshot,
                statusItemVisibility: state.statusItemVisibility(),
                iconImage: state.iconImage(),
                animationIconImage: idleSafeMenuBarPreviewAnimationIconImage,
                animationKind: menuBarPreviewAnimationKind,
                animationSpriteImage: menuBarPreviewAnimationSpriteImage,
                animationFallbackActive: menuBarAnimationFallbackActive
            )
        case .menu:
            dashboardPreferencePages.refreshMenu()
        case .advanced, .about, .notifications:
            break
        }
    }

    private func makeSectionPageController(for section: DashboardSection) -> NSViewController {
        DashboardScrollablePageViewController(wrapping: makeSectionPage(for: section))
    }

    private func makeProviderPageController(for choice: ProviderChoice) -> NSViewController {
        DashboardScrollablePageViewController(wrapping: makeProviderPage(for: choice))
    }

    private func makeSectionPage(for section: DashboardSection, forSearch: Bool = false) -> NSView {
        dashboardPreferencePages.makePage(
            for: section,
            connectionSummaries: state.ccSwitchConnectionSummaries(),
            providerPollInterval: state.providerPollInterval,
            snapshot: state.snapshot(),
            menuBarSnapshot: state.menuBarSnapshot,
            statusItemVisibility: state.statusItemVisibility(),
            iconImage: state.iconImage(),
            animationIconImage: idleSafeMenuBarPreviewAnimationIconImage,
            animationKind: menuBarPreviewAnimationKind,
            animationSpriteImage: menuBarPreviewAnimationSpriteImage,
            animationFallbackActive: menuBarAnimationFallbackActive,
            updateState: state.updateState(),
            forSearch: forSearch
        )
    }

    private func makeProviderPage(for choice: ProviderChoice) -> NSView {
        dashboardProviderPages.unmount()
        return dashboardProviderPages.makeDetailPage(
            choice: choice,
            input: makeProviderPageInput()
        )
    }

    private func makeProviderPageInput(
        snapshot: Snapshot? = nil,
        refreshDate: Date? = nil,
        useLastSuccessfulRefresh: Bool = true,
        revision: UInt64 = 0
    ) -> DashboardProviderPageInput {
        DashboardProviderPageInput(
            choices: state.providerChoices(),
            selectedProviderID: pageSession.selectedProviderID,
            snapshot: snapshot ?? state.snapshot(),
            quickSwitchSummaries: state.quickSwitchSummaries(),
            refreshDate: useLastSuccessfulRefresh ? state.refreshDate() : refreshDate,
            revision: revision,
            currentProviderIsOfficial: state.currentProviderIsOfficial(),
            quotaProgressColorConfiguration: state.preferences.quotaProgressColorConfiguration,
            showQuotaProgressBar: state.preferences.showQuotaProgressBar,
            displayTimeZone: state.preferences.effectiveDisplayTimeZone,
            snapshotProviderID: state.snapshotProviderID(),
            aggregatedSnapshots: state.aggregationSnapshots(),
            isAggregationMode: state.isAggregationMode()
        )
    }

    private func makeStatusLinksEditor() -> StatusLinksEditorHostingView {
        StatusLinksEditorHostingView(
            links: state.statusLinks(),
            onChange: { [weak self] index, field, value in
                self?.statusLinkChanged(index: index, field: field, value: value)
            },
            onAdd: { [weak self] index in self?.addStatusLink(at: index) },
            onRemove: { [weak self] index in self?.removeStatusLink(at: index) },
            onReset: { [weak self] in self?.resetStatusLinks() },
            onMove: { [weak self] from, to in self?.moveStatusLink(from: from, to: to) },
            onDuplicate: { [weak self] index in self?.duplicateStatusLink(at: index) }
        )
    }

    private func statusLinkChanged(index: Int, field: StatusLinkField, value: String) {
        var links = state.statusLinks()
        guard index >= 0, index < links.count else { return }
        switch field {
        case .title: links[index].title = value
        case .url: links[index].url = value
        }
        state.setStatusLinks(links)
        invalidateSearchData()
        SwitchLog.write(
            "status link edited; index=\(index); field=\(field == .title ? "title" : "url"); length=\(value.count)",
            category: "configuration"
        )
        actions.onStatusLinksChanged()
    }

    private func addStatusLink(at index: Int) {
        guard section == .menu || isGlobalSettingsSearchActive else { return }
        var links = state.statusLinks()
        guard links.indices.contains(index) || index == links.endIndex else { return }
        links.insert(StatusLink(title: "", url: ""), at: index)
        state.setStatusLinks(links)
        invalidateSearchData()
        SwitchLog.write("status link added; count=\(links.count)", category: "configuration")
        dashboardPreferencePages.updateMenuStatusLinks(
            links,
            mutation: .insert(index),
            selectLastRow: true,
            completion: { [weak self] in
                self?.actions.onStatusLinksChanged()
            }
        )
    }

    private func removeStatusLink(at index: Int) {
        guard section == .menu || isGlobalSettingsSearchActive else { return }
        var links = state.statusLinks()
        guard index >= 0, index < links.count else { return }
        links.remove(at: index)
        state.setStatusLinks(links)
        invalidateSearchData()
        SwitchLog.write("status link removed; index=\(index); count=\(links.count)", category: "configuration")
        actions.onStatusLinksChanged()
        dashboardPreferencePages.updateMenuStatusLinks(links, mutation: .remove(index))
    }

    private func moveStatusLink(from: Int, to: Int) {
        guard section == .menu || isGlobalSettingsSearchActive else { return }
        var links = state.statusLinks()
        guard links.indices.contains(from), links.indices.contains(to), from != to else { return }
        let movedLink = links.remove(at: from)
        links.insert(movedLink, at: to)
        state.setStatusLinks(links)
        invalidateSearchData()
        SwitchLog.write(
            "status link moved; from=\(from); to=\(to)",
            category: "configuration"
        )
        actions.onStatusLinksChanged()
        dashboardPreferencePages.updateMenuStatusLinks(
            links,
            mutation: .move(from: from, to: to)
        )
    }

    private func duplicateStatusLink(at index: Int) {
        guard section == .menu || isGlobalSettingsSearchActive else { return }
        var links = state.statusLinks()
        guard links.indices.contains(index) else { return }
        links.insert(links[index], at: index + 1)
        state.setStatusLinks(links)
        invalidateSearchData()
        SwitchLog.write(
            "status link duplicated; index=\(index); count=\(links.count)",
            category: "configuration"
        )
        actions.onStatusLinksChanged()
        dashboardPreferencePages.updateMenuStatusLinks(
            links,
            mutation: .insert(index + 1)
        )
    }

    private func resetStatusLinks() {
        guard section == .menu || isGlobalSettingsSearchActive else { return }
        let links = state.defaultStatusLinks()
        state.setStatusLinks(links)
        invalidateSearchData()
        SwitchLog.write("status links restored to defaults; count=\(links.count)", category: "configuration")
        actions.onStatusLinksChanged()
        dashboardPreferencePages.updateMenuStatusLinks(links)
    }
}
