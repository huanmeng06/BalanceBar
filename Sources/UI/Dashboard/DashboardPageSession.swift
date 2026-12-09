import AppKit
import os

enum DashboardPageInstrumentation {
    enum Phase: String {
        case sidebarSelectionDisplay = "sidebar-selection-display"
        case sidebarSelectionCallback = "sidebar-selection-callback"
        case prepareForPageReplacement = "prepare-for-page-replacement"
        case preferencePagesSuspend = "preference-pages-suspend"
        case preferencePagesTeardown = "preference-pages-teardown"
        case makeSectionPage = "make-section-page"
        case pageContainerReplace = "page-container-replace"
        case initialLayoutSettle = "initial-layout-settle"
        case displayIfNeeded = "display-if-needed"
        case didShowPage = "did-show-page"
        case recalculateKeyViewLoop = "recalculate-key-view-loop"
        case totalSelectionToReady = "selection-to-ready"
    }

    enum Boundary: Equatable {
        case begin
        case end
    }

    nonisolated(unsafe) static var eventRecorder: ((Phase, Boundary) -> Void)?

    private static let log = OSLog(
        subsystem: Bundle.main.bundleIdentifier ?? "BalanceBar",
        category: "DashboardNavigation"
    )

    @discardableResult
    static func measure<T>(_ phase: Phase, _ work: () -> T) -> T {
        eventRecorder?(phase, .begin)
        os_signpost(.begin, log: log, name: "DashboardNavigation", "%{public}s", phase.rawValue)
        defer {
            os_signpost(.end, log: log, name: "DashboardNavigation", "%{public}s", phase.rawValue)
            eventRecorder?(phase, .end)
        }
        return work()
    }
}

/// Page factories and close/resize callbacks used by composition and tests.
/// Window lifecycle does not own these closures.
struct DashboardWindowControllerActions {
    let makeSectionPage: (DashboardSection) -> NSViewController
    let makeProviderPage: (ProviderChoice) -> NSViewController
    let providerChoices: () -> [ProviderChoice]
    let prepareForPageReplacement: () -> Void
    let didShowPage: () -> Void
    let didClose: () -> Void
    let didResize: () -> Void
    var onManualRefresh: () -> Void = {}
    var suspendSectionPage: (DashboardSection) -> Void = { _ in }
    var activateSectionPage: (DashboardSection) -> Void = { _ in }
    var invalidateSectionPages: () -> Void = {}
}

/// Composition-owned page, source-list, toolbar, and accessory session.
/// `DashboardWindowController` only attaches the resulting split onto an `NSWindow`.
final class DashboardPageSession {
    let actions: DashboardWindowControllerActions
    let pageContainer = DashboardPageContainerViewController()
    let toolbarController = DashboardToolbarController()
    let navigationHistory = DashboardNavigationHistory()
    let accessoryHost = DashboardAccessoryHost()
    var platformCapabilities = DashboardPlatformCapabilities.current
    var sidebarScrollLayoutPolicy = DashboardSidebarScrollLayoutPolicy.current

    private(set) var section: DashboardSection = .general
    private(set) var mountedSection: DashboardSection = .general
    private(set) var selectedProviderID: String?
    private(set) var sourceListController: DashboardSourceListController?
    private(set) var sidebarSearchController: DashboardSidebarSearchController?
    private var navigationSidebar: NSView?
    private weak var sidebarSplit: DashboardSplitViewController?
    private var isShowingSearchResults = false
    private var pendingResultReveal: DispatchWorkItem?
    private weak var lastHighlightedSearchTarget: NSView?
    var shouldPreserveSectionSelection: ((DashboardSection) -> Bool)?
    var onPreservedSectionSelection: ((DashboardSection) -> Void)?
    /// Feature-owned destinations (such as future notification child pages)
    /// are rendered by the feature while the history cursor remains owned by
    /// this session.
    var onShowExtendedNavigationDestination: ((String) -> Bool)?
    var preparePageForDisplay: (() -> Void)?
    private var showsUpdateAvailableBadge = false
    private var isTornDown = false
    private weak var window: NSWindow?
    private var pendingSidebarSelection: DispatchWorkItem?
    private var cachedSectionPages: [DashboardSection: NSViewController] = [:]

    var contentHost: NSView { pageContainer.view }
    var scrollablePage: DashboardScrollablePageViewController? {
        pageContainer.currentPage as? DashboardScrollablePageViewController
    }
    var navigationDestination: DashboardNavigationDestination? {
        navigationHistory.currentDestination
    }

    init(actions: DashboardWindowControllerActions) {
        self.actions = actions
        toolbarController.onManualRefresh = actions.onManualRefresh
        toolbarController.onGoBack = { [weak self] in self?.goBack() }
        toolbarController.onGoForward = { [weak self] in self?.goForward() }
        updateNavigationToolbarState()
    }

    func installShell(on windowController: DashboardWindowController) {
        guard let window = windowController.window, !isTornDown else { return }
        cancelPendingSidebarSelection()
        self.window = window
        sourceListController?.teardown()
        let sourceList = DashboardSourceListController(
            layoutPolicy: sidebarScrollLayoutPolicy,
            capabilities: platformCapabilities
        )
        sourceList.setShowsUpdateAvailableBadge(showsUpdateAvailableBadge)
        sourceList.onSelectSection = { [weak self] section, isMouseSelection in
            if isMouseSelection {
                self?.deferSidebarSelection(section)
            } else {
                self?.selectSection(section)
            }
        }
        sourceListController = sourceList
        let navigationSidebar = sourceList.makeSidebar()
        self.navigationSidebar = navigationSidebar
        let results = sidebarSearchController ?? DashboardSidebarSearchController(
            layoutPolicy: sidebarScrollLayoutPolicy, capabilities: platformCapabilities,
            searchHeader: toolbarController.sidebarSearchView
        )
        sidebarSearchController = results
        results.onOpen = { [weak self] result in self?.openSearchResult(result) }
        toolbarController.onFocusSearchResults = { [weak results] in results?.focusFirst() == true }
        toolbarController.onOpenFirstSearchResult = { [weak results] in results?.openFirst() == true }
        let sidebar = isShowingSearchResults ? results.view : navigationSidebar
        sidebar.translatesAutoresizingMaskIntoConstraints = false
        accessoryHost.platformCapabilities = platformCapabilities
        let splitController: DashboardSplitViewController
        if let existing = window.contentViewController as? DashboardSplitViewController,
           existing.contentController === pageContainer {
            existing.onSidebarGeometryDidChange = nil
            existing.replaceSidebar(with: sidebar)
            splitController = existing
        } else {
            detachPageContainerFromParent()
            splitController = DashboardSplitViewController(
                sidebarView: sidebar,
                sidebarHeader: toolbarController.sidebarSearchView,
                content: pageContainer,
                capabilities: platformCapabilities
            )
        }
        sidebarSplit = splitController
        toolbarController.onRevealSearch = { [weak splitController] in
            guard let sidebarItem = splitController?.splitViewItems.first, sidebarItem.isCollapsed else { return }
            sidebarItem.isCollapsed = false
            splitController?.view.window?.layoutIfNeeded()
        }
        windowController.attachShell(splitController, toolbar: toolbarController, accessoryHost: accessoryHost)
    }

    func setExtendedNavigationTitle(_ title: String?) {
        window?.title = title ?? section.title
    }

    func showSidebarSearchResults(_ entries: [DashboardSettingsIndex.Entry]?, query: String) {
        guard let navigationSidebar, let sidebarSearchController, let sidebarSplit else { return }
        let showing = entries != nil
        if isShowingSearchResults != showing {
            isShowingSearchResults = showing
            cancelPendingSidebarSelection()
            let replacement = showing ? sidebarSearchController.view : navigationSidebar
            sidebarSplit.replaceSidebar(with: replacement)
            if !showing {
                sourceListController?.applySelection(selectedProviderID == nil ? section : nil)
            }
            DashboardKeyViewLoop.invalidate(window)
        }
        if let entries { sidebarSearchController.update(entries, query: query) }
        else { sidebarSearchController.clear() }
    }

    func openSearchResult(_ result: DashboardSettingsIndex.Entry) {
        clearSearchReveal()
        let query = toolbarController.searchQuery
        let destination = DashboardNavigationDestination.section(result.page)
        if navigationDestination != destination { navigate(to: destination) }
        let content = currentHostedPageContent()
        let work = DispatchWorkItem { [weak self, weak content] in
            guard let self, let content, self.navigationDestination == destination,
                  self.currentHostedPageContent() === content, content.window != nil else { return }
            self.pendingResultReveal = nil
            self.scrollablePage?.settleBeforeSearchReveal()
            if result.kind == .page {
                self.restoreCurrentPageScrollToTop()
            } else if let target = content.settingsSearchTarget(result.id) {
                if let card = target as? SettingsSectionView,
                   result.needsExpansion(query: query) {
                    card.setFootnoteDetailExpanded(true, animated: false, preservesVisiblePosition: false)
                    self.scrollablePage?.settleBeforeSearchReveal()
                }
                self.lastHighlightedSearchTarget = DashboardSettingsComponents.reveal(target, matching: query, kind: result.kind)
            } else if let group = result.groupID.flatMap({ content.settingsSearchTarget($0) }) {
                self.lastHighlightedSearchTarget = DashboardSettingsComponents.reveal(group, matching: query, kind: .group)
            } else {
                self.restoreCurrentPageScrollToTop()
            }
        }
        pendingResultReveal = work
        DispatchQueue.main.async(execute: work)
    }

    private func clearSearchReveal() {
        pendingResultReveal?.cancel()
        pendingResultReveal = nil
        DashboardSettingsComponents.removeRevealHighlight(from: lastHighlightedSearchTarget)
        lastHighlightedSearchTarget = nil
    }

    func rebuild(on windowController: DashboardWindowController) {
        guard let window = windowController.window, !isTornDown else { return }
        let searchWindow = window as? DashboardSearchWindow
        if toolbarController.isSearchActive
            || toolbarController.hostsSearchResponder(window.firstResponder) {
            searchWindow?.preservesSidebarSearchEditing = true
        }
        defer { searchWindow?.preservesSidebarSearchEditing = false }
        invalidateCachedSectionPages()
        DashboardSettingsComponents.disconnectPopUpButtonActions(in: contentHost)
        DashboardSettingsComponents.disconnectPopUpButtonActions(in: window.contentView)
        let selectedSection = section
        let selectedProviderID = selectedProviderID
        installShell(on: windowController)
        if let destination = navigationHistory.currentDestination,
           canPresent(destination),
           restoreCurrentNavigation() {
        } else if let selectedProviderID,
                  actions.providerChoices().contains(where: { $0.id == selectedProviderID }) {
            reconcileAndRestore(to: .provider(selectedProviderID))
        } else {
            reconcileAndRestore(to: .section(selectedSection))
        }
        window.displayIfNeeded()
        DashboardKeyViewLoop.invalidate(window)
        if AutomatedTestHost.isRunning {
            ApplicationWindowPresentation.presentInBackground(window)
        }
    }

    func showSection(_ section: DashboardSection) {
        navigate(to: .section(section))
    }

    private func showSectionMeasured(_ section: DashboardSection) {
        guard !isTornDown else { return }
        if section == .notifications {
            _ = onShowExtendedNavigationDestination?("notifications/root")
        }
        DashboardPageInstrumentation.measure(.sidebarSelectionCallback) {
            self.section = section
            self.selectedProviderID = nil
            self.window?.title = section.title
            self.sourceListController?.applySelection(section)
        }
        self.replacePage(activateSection: section) {
            if let cached = self.cachedSectionPages[section] {
                return cached
            }
            let page = DashboardPageInstrumentation.measure(.makeSectionPage) {
                self.actions.makeSectionPage(section)
            }
            self.cachedSectionPages[section] = page
            return page
        }
    }

    private func deferSidebarSelection(_ section: DashboardSection) {
        cancelPendingSidebarSelection()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.pendingSidebarSelection = nil
            self.selectSection(section)
        }
        pendingSidebarSelection = work
        DispatchQueue.main.async(execute: work)
    }

    private func cancelPendingSidebarSelection() {
        pendingSidebarSelection?.cancel()
        pendingSidebarSelection = nil
    }

    func selectSection(_ section: DashboardSection) {
        cancelPendingSidebarSelection()
        guard !isTornDown else { return }
        if shouldPreserveSectionSelection?(section) == true {
            self.section = section
            selectedProviderID = nil
            window?.title = section.title
            sourceListController?.applySelection(section)
            navigationHistory.push(.section(section))
            updateNavigationToolbarState()
            onPreservedSectionSelection?(section)
            return
        }
        showSection(section)
    }

    func showSearchResults(makeContent: () -> NSView, preservingCurrentPage: Bool = false) {
        guard !isTornDown else { return }
        selectedProviderID = nil
        replacePage(prepareForPageReplacement: !preservingCurrentPage) {
            DashboardScrollablePageViewController(wrapping: makeContent())
        }
    }

    func showHostedSettingsContent(_ content: NSView) {
        guard !isTornDown else { return }
        selectedProviderID = nil
        replacePage(prepareForPageReplacement: false) {
            DashboardScrollablePageViewController(wrapping: content)
        }
    }

    func showProvider(_ providerID: String) {
        navigate(to: .provider(providerID))
    }

    /// Re-displays the destination already owned by the history cursor.
    /// Rebuilds and search projections must never supply an unrelated page.
    @discardableResult
    func restoreCurrentNavigation() -> Bool {
        guard let destination = navigationHistory.currentDestination else { return false }
        return present(destination)
    }

    /// Reconciles an unavailable destination discovered during shell rebuild,
    /// then presents the same reconciled destination. This keeps the page and
    /// cursor authoritative together without adding a visit.
    @discardableResult
    private func reconcileAndRestore(to destination: DashboardNavigationDestination) -> Bool {
        navigationHistory.replaceCurrent(with: destination)
        updateNavigationToolbarState()
        return present(destination)
    }

    /// Entry point for future Dashboard feature pages. The session records the
    /// destination, updates toolbar state, and delegates route rendering to
    /// `onShowExtendedNavigationDestination` when the destination is a route.
    func navigate(to destination: DashboardNavigationDestination) {
        navigate(to: destination, recordingHistory: true)
    }

    private func goBack() {
        guard let destination = navigationHistory.goBack() else { return }
        cancelPendingSidebarSelection()
        guard canPresent(destination), present(destination) else {
            _ = navigationHistory.goForward()
            return
        }
        updateNavigationToolbarState()
    }

    private func goForward() {
        guard let destination = navigationHistory.goForward() else { return }
        cancelPendingSidebarSelection()
        guard canPresent(destination), present(destination) else {
            _ = navigationHistory.goBack()
            return
        }
        updateNavigationToolbarState()
    }

    private func navigate(
        to destination: DashboardNavigationDestination,
        recordingHistory: Bool
    ) {
        guard !isTornDown, canPresent(destination) else { return }
        cancelPendingSidebarSelection()
        guard present(destination) else { return }
        if recordingHistory {
            navigationHistory.push(destination)
        }
        updateNavigationToolbarState()
    }

    private func canPresent(_ destination: DashboardNavigationDestination) -> Bool {
        switch destination {
        case .section:
            return true
        case .provider(let providerID):
            return actions.providerChoices().contains { $0.id == providerID }
        case .route:
            return onShowExtendedNavigationDestination != nil
        }
    }

    @discardableResult
    private func present(_ destination: DashboardNavigationDestination) -> Bool {
        switch destination {
        case .section(let section):
            DashboardPageInstrumentation.measure(.totalSelectionToReady) {
                self.showSectionMeasured(section)
            }
            return true
        case .provider(let providerID):
            guard let choice = actions.providerChoices().first(where: { $0.id == providerID }) else {
                return false
            }
            selectedProviderID = providerID
            mountedSection = section
            window?.title = choice.name
            sourceListController?.applySelection(nil)
            replacePage {
                actions.makeProviderPage(choice)
            }
            return true
        case .route(let route):
            clearSearchReveal()
            return onShowExtendedNavigationDestination?(route) == true
        }
    }

    func setShowsUpdateAvailableBadge(_ visible: Bool) {
        showsUpdateAvailableBadge = visible
        sourceListController?.setShowsUpdateAvailableBadge(visible)
    }

    func pageScrollOffsetY() -> CGFloat {
        scrollablePage?.scrollOffset ?? 0
    }

    func sectionScrollOffsetY(_ section: DashboardSection) -> CGFloat {
        (cachedSectionPages[section] as? DashboardScrollablePageViewController)?.scrollOffset ?? 0
    }

    func restorePageScrollOffsetY(_ offset: CGFloat) {
        scrollablePage?.restoreScrollOffset(offset)
    }

    func schedulePageScrollRestoration(_ offset: CGFloat) {
        scrollablePage?.scheduleVisualOffsetRestoration(offset)
    }

    func cancelScheduledPageScrollRestoration() {
        scrollablePage?.cancelScheduledVisualOffsetRestoration()
    }

    func restoreCurrentPageScrollToTop() {
        scrollablePage?.restoreScrollOffset(0)
    }

    func currentHostedPageContent() -> NSView {
        if let scrollable = scrollablePage {
            return scrollable.hostedContent
        }
        return pageContainer.currentPage?.view ?? pageContainer.view
    }

    func teardown() {
        guard !isTornDown else { return }
        isTornDown = true
        cancelPendingSidebarSelection()
        clearSearchReveal()
        sidebarSearchController = nil
        navigationSidebar = nil
        invalidateCachedSectionPages()
        accessoryHost.detach()
        toolbarController.detach()
        sourceListController?.teardown()
        sourceListController = nil
        pageContainer.removeCurrentPage()
        (window?.contentViewController as? DashboardSplitViewController)?.removeContentScrollEdgeAccessory()
        window = nil
    }

    private func replacePage(
        prepareForPageReplacement: Bool = true,
        activateSection: DashboardSection? = nil,
        makePage: () -> NSViewController
    ) {
        clearSearchReveal()
        actions.suspendSectionPage(mountedSection)
        if prepareForPageReplacement {
            DashboardPageInstrumentation.measure(.prepareForPageReplacement) {
                DashboardKeyViewLoop.prepareForPageReplacement(window)
                actions.prepareForPageReplacement()
            }
        }
        let page = makePage()
        DashboardPageInstrumentation.measure(.pageContainerReplace) {
            pageContainer.replacePage(page)
        }
        accessoryHost.apply(page: page)
        if let activateSection {
            mountedSection = activateSection
            actions.activateSectionPage(activateSection)
        }
        // Complete the replacement synchronously so native accessibility
        // descendants are materialized before callers inspect the page
        // (notably on Xcode 16.4 CI).
        DashboardPageInstrumentation.measure(.initialLayoutSettle) {
            contentHost.layoutSubtreeIfNeeded()
            if let scrollablePage = page as? DashboardScrollablePageViewController {
                scrollablePage.settleInitialLayout()
            }
        }
        preparePageForDisplay?()
        DashboardPageInstrumentation.measure(.displayIfNeeded) {
            window?.displayIfNeeded()
        }
        DashboardPageInstrumentation.measure(.didShowPage) {
            actions.didShowPage()
        }
        DashboardPageInstrumentation.measure(.recalculateKeyViewLoop) {
            DashboardKeyViewLoop.invalidate(window)
        }
        if AutomatedTestHost.isRunning, let window {
            ApplicationWindowPresentation.presentInBackground(window)
        }
    }

    private func invalidateCachedSectionPages() {
        DashboardSettingsComponents.disconnectPopUpButtonActions(in: contentHost)
        for page in cachedSectionPages.values {
            DashboardSettingsComponents.disconnectPopUpButtonActions(in: page.view)
        }
        guard !cachedSectionPages.isEmpty else {
            actions.invalidateSectionPages()
            return
        }
        actions.invalidateSectionPages()
        cachedSectionPages.removeAll()
    }

    private func updateNavigationToolbarState() {
        toolbarController.setNavigationState(
            canGoBack: navigationHistory.canGoBack,
            canGoForward: navigationHistory.canGoForward
        )
    }

    private func detachPageContainerFromParent() {
        if pageContainer.parent != nil {
            pageContainer.removeFromParent()
        }
        pageContainer.view.removeFromSuperview()
    }
}
