import AppKit

struct DashboardNotificationPageConfiguration {
    let coordinator: BalanceNotificationCoordinator
    let providerChoices: (BalanceNotificationAgent) -> [ProviderChoice]
    var displayTimeZone: () -> TimeZone = { .autoupdatingCurrent }
    var openCCSwitch: () -> Void = {}
    /// Returns whether System Settings opened.
    var openFocusSettings: () -> Bool = { NSWorkspace.shared.open(Self.focusSettingsURL) }

    /// There is no public link to one Focus or to its allowed apps, only to the list of them.
    static let focusSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Focus-Settings.extension")!
}

final class DashboardNotificationPages: NSObject {
    var onNavigateRoute: ((String) -> Void)?
    var onAgentTitleChanged: ((String?) -> Void)?

    private let configuration: DashboardNotificationPageConfiguration
    private var coordinator: BalanceNotificationCoordinator { configuration.coordinator }
    private let container = NSView()
    private var applyScopeEnabled: ((Bool) -> Void)?
    private weak var providerBulkButton: NSButton?
    private weak var providerDisclosureButton: NSButton?
    private weak var permissionBanner: NotificationPermissionBanner?
    private var providerPresentation: [String: (descriptors: [BalanceNotificationResourceDescriptor], stale: Bool, custom: Bool)] = [:]
    private var currentPage: NSView?
    private var agent: BalanceNotificationAgent?
    private var expandedProviders: Set<String> = []
    private var visitedProviders: Set<String> = []
    private var agentRows: [BalanceNotificationAgent: NotificationAgentNavigationRow] = [:]
    private var providerRows: [String: NotificationProviderDisclosureRow] = [:]
    private var resourceRows: [BalanceNotificationResourceKey: ResourceRuleRow] = [:]
    private weak var restoreAllSection: SettingsSectionView?
    private weak var pauseRow: SettingsRowView?
    private weak var pauseMenu: NSPopUpButton?
    private weak var testNotificationButton: NSButton?
    private weak var focusBanner: NotificationFocusBanner?
    private weak var persistentRow: SettingsRowView?
    private var testNotificationPermissionEnabled = false
    private var pauseTimer: Timer?
    private var applyGlobalRulesAlert: NSAlert?

    var applyGlobalRulesAlertForTesting: NSAlert? { applyGlobalRulesAlert }

    func resourceRowForTesting(_ key: BalanceNotificationResourceKey) -> ResourceRuleRow? { resourceRows[key] }

    init(configuration: DashboardNotificationPageConfiguration) {
        self.configuration = configuration
        super.init()
        container.translatesAutoresizingMaskIntoConstraints = false
        coordinator.onResourceDescriptorsChanged = { [weak self] agent, providerID in
            self?.applyProviderDescriptorsIfVisible(agent: agent, providerID: providerID)
        }
    }

    deinit { pauseTimer?.invalidate() }

    func make() -> NSView {
        if currentPage == nil { rebuild() }
        return container
    }

    func showRoot() {
        agent = nil
        onAgentTitleChanged?(nil)
        rebuild()
        container.scrollToVisible(NSRect(x: 0, y: container.isFlipped ? 0 : container.bounds.maxY - 1, width: 1, height: 1))
    }

    func refreshDisplayTimeZone() { updatePausePresentation() }

    func refresh() {
        updatePausePresentation()
        guard let permissionBanner else { return }
        let coordinator = self.coordinator
        coordinator.performAsync { [weak self, weak permissionBanner] in
            let denied = coordinator.permissionState == .denied
            let canSendTest = coordinator.permissionState == .authorized
            let alertStyle = coordinator.alertStyle
            let showsFocusHint = coordinator.showsFocusHint
            DispatchQueue.main.async { [weak self, weak permissionBanner] in
                guard let self, let permissionBanner else { return }
                permissionBanner.isHidden = !denied
                self.focusBanner?.isHidden = !showsFocusHint
                self.showAlertStyle(alertStyle)
                self.testNotificationPermissionEnabled = canSendTest
                self.testNotificationButton?.isEnabled = canSendTest && coordinator.settings.globalEnabled
                DashboardKeyViewLoop.invalidate(permissionBanner.window)
            }
        }
    }

    func showAgent(_ agent: BalanceNotificationAgent) {
        self.agent = agent
        onAgentTitleChanged?(agent.title)
        rebuild()
        container.layoutSubtreeIfNeeded()
        container.scrollToVisible(NSRect(x: 0, y: container.isFlipped ? 0 : container.bounds.maxY - 1, width: 1, height: 1))
    }

    static func resourceRoute(for key: BalanceNotificationResourceKey) -> String {
        let segmentCharacters = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-._~"))
        let provider = key.providerID.addingPercentEncoding(withAllowedCharacters: segmentCharacters) ?? key.providerID
        let resource = key.resourceID.addingPercentEncoding(withAllowedCharacters: segmentCharacters) ?? key.resourceID
        return "notifications/agent/\(key.agent.rawValue)/\(provider)/\(resource)"
    }

    @discardableResult
    func showNavigationRoute(_ route: String) -> Bool {
        let parts = route.components(separatedBy: "/")
        guard parts.first == "notifications", parts.count >= 2 else { return false }
        if parts == ["notifications", "root"] {
            showRoot()
            return true
        }
        guard parts.count >= 3, let agent = BalanceNotificationAgent(rawValue: parts[2]) else { return false }
        let providerID: String?
        let resourceID: String?
        switch (parts[1], parts.count) {
        case ("agent", 3):
            (providerID, resourceID) = (nil, nil)
        case ("agent", 4):
            (providerID, resourceID) = (parts[3].removingPercentEncoding, nil)
        case ("provider", 4):
            let legacyID = parts[3]
            let isRawID = configuration.providerChoices(agent).contains { $0.id == legacyID }
            (providerID, resourceID) = (isRawID ? legacyID : legacyID.removingPercentEncoding, nil)
        case ("agent", 5):
            (providerID, resourceID) = (parts[3].removingPercentEncoding, parts[4].removingPercentEncoding)
        default:
            return false
        }
        showAgent(agent)
        guard let providerID, let provider = providerRows[providerID] else { return true }
        let resource = resourceID.flatMap {
            resourceRows[BalanceNotificationResourceKey(agent: agent, providerID: providerID, resourceID: $0)]
        }
        guard parts.count != 5 || resource != nil else { return true }
        setExpanded(true, agent: agent, providerID: providerID)
        provider.isExpanded = true
        updateDisclosureButton()
        let showTarget = { [weak provider, weak resource] in
            guard let provider else { return }
            // Show the name as well, unless both do not fit.
            provider.scrollToVisible(provider.bounds)
            if let resource { resource.scrollToVisible(resource.bounds) }
        }
        container.layoutSubtreeIfNeeded()
        showTarget()
        // The page host can lay out its scroll document after presenting a route.
        DispatchQueue.main.async { [weak provider, weak resource] in
            guard let provider else { return }
            provider.enclosingScrollView?.layoutSubtreeIfNeeded()
            showTarget()
            guard let resource else { return }
            DashboardSettingsComponents.flashRevealHighlight(
                on: provider, part: provider.revealArea(of: resource),
                startingAt: CACurrentMediaTime() + DashboardSettingsComponents.revealHighlightDelay)
        }
        return true
    }

    private func rebuild() {
        pauseTimer?.invalidate()
        pauseTimer = nil
        pauseRow = nil
        pauseMenu = nil
        testNotificationButton = nil
        focusBanner = nil
        persistentRow = nil
        applyScopeEnabled = nil
        providerBulkButton = nil
        providerDisclosureButton = nil
        permissionBanner = nil
        providerPresentation.removeAll()
        agentRows.removeAll()
        providerRows.removeAll()
        resourceRows.removeAll()
        restoreAllSection = nil

        let page = agent.map(makeAgentPage) ?? makeRootPage()
        currentPage?.removeFromSuperview()
        currentPage = page
        page.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(page)
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: container.topAnchor),
            page.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            page.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
        DashboardKeyViewLoop.invalidate(container.window)
    }

    private func makeRootPage() -> NSView {
        let settings = coordinator.settings
        let banner = NotificationPermissionBanner()
        banner.onAction = { [weak self] in self?.coordinator.openSystemSettings() }
        banner.isHidden = coordinator.permissionState != .denied
        permissionBanner = banner
        let focus = NotificationFocusBanner()
        // Stays while the user follows it in System Settings and is gone when they come back.
        focus.onAction = { [weak self] in self?.openFocusSettings() }
        focus.onClose = { [weak self, weak focus] in
            focus?.isHidden = true
            self?.dismissFocusHint()
        }
        focus.isHidden = !coordinator.showsFocusHint
        focusBanner = focus
        var sections: [NSView] = [banner, focus]
        let enabled = settings.globalEnabled
        let global = makeSwitch(title: tr(.notificationQuotaReminders), identifier: "notification-global",
                                isOn: enabled, action: #selector(globalToggle))
        let globalRow = SettingsRowView(
            searchID: .notificationQuotaReminders, title: tr(.notificationQuotaReminders),
            detail: tr(.notificationGlobalDescription), accessoryView: global
        )

        let menu = DashboardSettingsComponents.makePopUpButton(
            items: [.init(title: tr(.notificationPauseNone), representedObject: "none"),
                    .init(title: tr(.notificationPauseOneHour), representedObject: "oneHour"),
                    .init(title: tr(.notificationPauseToday), representedObject: "today")],
            selectedIndex: 0, target: self, action: #selector(pauseSelected(_:))
        )
        menu.setAccessibilityLabel(tr(.notificationPause))
        let pause = SettingsRowView(
            searchID: .notificationPause, title: tr(.notificationPause), detail: tr(.notificationPauseDuration),
            accessoryView: menu
        )
        pauseRow = pause
        pauseMenu = menu
        updatePausePresentation()
        startPauseTimer()

        let sendTest = NSButton(title: tr("notifications.send"), target: self, action: #selector(sendTestNotification))
        sendTest.bezelStyle = .rounded
        sendTest.setAccessibilityLabel(tr("notifications.send"))
        testNotificationPermissionEnabled = coordinator.permissionState == .authorized
        sendTest.isEnabled = testNotificationPermissionEnabled && enabled
        testNotificationButton = sendTest
        let testNotification = SettingsRowView(
            searchID: .notificationSendTest,
            title: tr(.notificationSendTest),
            detail: tr(.notificationSendTestDetail),
            accessoryView: sendTest
        )
        let changeStyle = NSButton(title: tr(.notificationOpenSystemSettings), target: self, action: #selector(openSystemSettings))
        changeStyle.bezelStyle = .rounded
        let persistent = SettingsRowView(
            searchID: .notificationPersistent, title: tr(.notificationPersistent),
            detail: tr(.notificationPersistentOn), accessoryView: changeStyle
        )
        persistentRow = persistent
        showAlertStyle(coordinator.alertStyle)

        let showEmail = makeSwitch(title: tr(.notificationShowAccountEmail), identifier: "notification-account-email",
                                   isOn: settings.showsAccountEmail, action: #selector(accountEmailToggle))
        let emailRow = SettingsRowView(
            searchID: .notificationShowAccountEmail, title: tr(.notificationShowAccountEmail),
            detail: tr(.notificationShowAccountEmailDetail), accessoryView: showEmail
        )
        let clickMenu = DashboardSettingsComponents.makePopUpButton(
            items: [.init(title: tr(.notificationBalanceClickAgent),
                          representedObject: BalanceNotificationClickTarget.agent.rawValue),
                    .init(title: tr(.notificationBalanceClickWebsite),
                          representedObject: BalanceNotificationClickTarget.website.rawValue)],
            selectedIndex: settings.balanceClickTarget == .website ? 1 : 0,
            target: self, action: #selector(balanceClickSelected(_:))
        )
        clickMenu.setAccessibilityLabel(tr(.notificationBalanceClick))
        let clickRow = SettingsRowView(
            searchID: .notificationBalanceClick, title: tr(.notificationBalanceClick),
            detail: tr(.notificationBalanceClickDetail), accessoryView: clickMenu
        )

        sections.append(SettingsSectionView(searchID: .notificationPageTitle, title: "",
                                            contentViews: [globalRow, pause]))
        // What a notification says and does, then whether and how long macOS shows it.
        sections.append(SettingsSectionView(title: "", contentViews: [emailRow, clickRow]))
        sections.append(SettingsSectionView(title: "", contentViews: [persistent, testNotification]))
        let ruleRows = [
            makeGlobalRule(resourceID: "five-hour", title: .notificationFiveHour, kind: .quotaPercent, settings: settings),
            makeGlobalRule(resourceID: "weekly", title: .notificationSevenDay, kind: .quotaPercent, settings: settings),
            makeGlobalRule(resourceID: "balance", title: .notificationBalance, kind: .balance, settings: settings)
        ]
        let rules = SettingsSectionView(
            searchID: .notificationReminderRules, title: tr(.notificationReminderRules), contentViews: ruleRows,
            footnoteLabel: notificationLabel(tr(.notificationGlobalRulesHint), wraps: true)
        )
        rules.footnoteLabel?.settingsSearchID = LocalizationKey.notificationGlobalRulesHint.rawValue
        sections.append(rules)

        let rows = BalanceNotificationAgent.dashboardCases.map { agent in
            let row = NotificationAgentNavigationRow(agent: agent, subtitle: "")
            row.settingsSearchID = "notifications.agent.\(agent.rawValue)"
            row.onOpen = { [weak self] in
                guard let self else { return }
                if let onNavigateRoute { onNavigateRoute("notifications/agent/\(agent.rawValue)") }
                else { showAgent(agent) }
            }
            agentRows[agent] = row
            updateAgentSubtitle(row, agent: agent, settings: settings)
            return row
        }
        let agents = SettingsSectionView(searchID: .notificationAgentSettings, title: tr(.notificationAgentSettings), contentViews: rows)
        sections.append(agents)
        applyScopeEnabled = { [weak self] enabled in
            [pause, emailRow, clickRow, persistent, testNotification].forEach { $0.setDependencyEnabled(enabled) }
            self?.updatePausePresentation()
            sendTest.isEnabled = enabled && self?.testNotificationPermissionEnabled == true
            rules.headingLabel.textColor = enabled ? .labelColor : .disabledControlTextColor
            rules.footnoteLabel?.textColor = enabled ? .secondaryLabelColor : .disabledControlTextColor
            agents.alphaValue = enabled ? 1 : 0.42
            ruleRows.forEach { $0.setProviderRowEnabled(enabled) }
            rows.forEach { $0.isEnabled = enabled }
        }
        applyScopeEnabled?(enabled)
        let page = DashboardSettingsComponents.makeSettingsPageContent(sections)
        page.detachesHiddenViews = true
        return page
    }

    private func makeGlobalRule(
        resourceID: String, title: LocalizationKey, kind: BalanceNotificationResourceKind, settings: BalanceNotificationSettings
    ) -> ResourceRuleRow {
        let key = BalanceNotificationResourceKey(agent: .gpt, providerID: "", resourceID: resourceID)
        let factory = BalanceNotificationSettings().globalThresholds(for: key, kind: kind)
        let current = settings.globalThresholds(for: key, kind: kind)
        let row = ResourceRuleRow(title: tr(title), searchID: title, kind: kind, unit: kind == .balance ? "$" : nil)
        let coordinator = self.coordinator
        row.onChange = { [weak row] first, second in
            row?.setRestoreAvailable(first != factory.first || second != factory.second)
            coordinator.performAsync {
                coordinator.updateGlobalRule(resourceID: resourceID, kind: kind, firstThreshold: first, secondThreshold: second)
            }
        }
        row.onRestore = { [weak row] in
            row?.apply(first: factory.first, second: factory.second, canRestore: false)
            coordinator.performAsync {
                coordinator.updateGlobalRule(resourceID: resourceID, kind: kind, firstThreshold: factory.first, secondThreshold: factory.second)
            }
        }
        row.apply(first: current.first, second: current.second, canRestore: current != factory)
        row.setProviderRowEnabled(settings.globalEnabled)
        return row
    }

    private func updateAgentSubtitle(_ row: NotificationAgentNavigationRow, agent: BalanceNotificationAgent, settings: BalanceNotificationSettings) {
        guard settings.isAgentEnabled(agent) else {
            row.setSubtitle(NSAttributedString(string: tr("notifications.scope_off")))
            return
        }
        let providers = configuration.providerChoices(agent)
        guard !providers.isEmpty else {
            row.setSubtitle(NSAttributedString(string: tr("notifications.agent_no_providers")))
            return
        }
        let custom = settings.resourceRules.filter { $0.key.agent == agent && !$0.usesGlobalDefaults }.count
        let status = custom == 0 ? tr("notifications.agent_follows_global") : countCopy("agent_custom_count", custom)
        let detail = NSMutableAttributedString(string: "\(countCopy("agent_provider_count", providers.count)) · \(status)")
        let failed = providers.filter { coordinator.isProviderStale(agent: agent, providerID: $0.id) }.count
        if failed > 0 {
            detail.append(NSAttributedString(string: " · \(countCopy("agent_failed_count", failed))",
                                            attributes: [.foregroundColor: NSColor.systemOrange]))
        }
        row.setSubtitle(detail)
    }

    private func countCopy(_ name: String, _ count: Int) -> String {
        tr("notifications.\(name)\(count == 1 ? "_one" : "")", arguments: [String(count)])
    }

    private func makeAgentPage(_ agent: BalanceNotificationAgent) -> NSView {
        let settings = coordinator.settings
        let enabled = settings.isAgentEnabled(agent)
        let title = tr("notifications.agent_toggle_title", arguments: [agent.title])
        let toggle = makeSwitch(title: title, identifier: "agent:\(agent.rawValue)", isOn: enabled, action: #selector(agentToggle))
        toggle.isEnabled = settings.globalEnabled
        let detail = tr(settings.globalEnabled ? "notifications.agent_page_description" : "notifications.agent_global_off")
        let icon = DashboardRefreshPage.agentIconStrip(agent.iconResourceName.map { [$0] } ?? [], pointSize: 32)
        // SettingsRowView reserves a 26 pt leading column. Center the larger icon in that column.
        let leading = NSView()
        leading.addSubview(icon)
        icon.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leading.heightAnchor.constraint(equalTo: icon.heightAnchor),
            icon.centerXAnchor.constraint(equalTo: leading.centerXAnchor),
            icon.centerYAnchor.constraint(equalTo: leading.centerYAnchor)
        ])
        let master = SettingsRowView(title: title, detail: detail, accessoryView: toggle, leadingAccessory: leading)
        master.setDependencyEnabled(settings.globalEnabled)
        var sections: [NSView] = [SettingsSectionView(title: "", contentViews: [master])]
        let providers = configuration.providerChoices(agent).sorted { left, right in
            if left.isCurrent != right.isCurrent { return left.isCurrent }
            return left.name.localizedStandardCompare(right.name) == .orderedAscending
        }
        let heading = tr("notifications.provider_rules")
        let empty = providers.isEmpty ? makeEmptyState(agent) : nil
        var headerButtons: [NSButton] = []
        if let empty {
            sections.append(SettingsSectionView(title: heading, contentViews: [empty]))
        } else {
            let disclosure = NSButton(title: "", target: self, action: #selector(toggleAllDisclosures))
            let button = NSButton(title: "", target: self, action: #selector(toggleAllProviders))
            headerButtons = [disclosure, button]
            headerButtons.forEach(DashboardMenuPage.configureQuotaColorResetButton)
            providerDisclosureButton = disclosure
            providerBulkButton = button
            let providerRowsForPage = providers.map { makeProviderRow(agent: agent, provider: $0, settings: settings) }
            let section = SettingsSectionView(title: heading, contentViews: providerRowsForPage,
                                              headerAccessory: NSStackView(views: headerButtons))
            section.usesIntrinsicHeight = false
            sections.append(section)
            updateBulkProviderButton(button, rows: providerRowsForPage)
            updateDisclosureButton()
        }

        let restore = NSButton(title: tr("notifications.restore_all_button"), target: self, action: #selector(restoreAll))
        restore.identifier = NSUserInterfaceItemIdentifier("restore-default-rules:\(agent.rawValue)")
        let restoreRow = SettingsRowView(title: tr("notifications.restore_default_rules_title"),
                                         detail: tr("notifications.restore_all_detail", arguments: [agent.title]), accessoryView: restore)
        let restoreSection = SettingsSectionView(title: "", contentViews: [restoreRow])
        restoreSection.isHidden = !settings.hasCustomRules(for: agent)
        restoreAllSection = restoreSection
        sections.append(restoreSection)
        applyScopeEnabled = { [weak self] enabled in
            let editable = enabled && settings.globalEnabled
            self?.providerRows.values.forEach { $0.isEnabled = editable }
            headerButtons.forEach { $0.isEnabled = editable }
            empty?.arrangedSubviews.compactMap { $0 as? NSTextField }.forEach { $0.alphaValue = editable ? 1 : 0.42 }
            empty?.arrangedSubviews.compactMap { $0 as? NSButton }.forEach { $0.isEnabled = editable }
            restoreRow.setDependencyEnabled(editable)
        }
        applyScopeEnabled?(enabled)
        let page = DashboardSettingsComponents.makeSettingsPageContent(sections)
        page.detachesHiddenViews = true
        return page
    }

    private func makeEmptyState(_ agent: BalanceNotificationAgent) -> NSStackView {
        let title = notificationLabel(tr("notifications.empty_title", arguments: [agent.title]), wraps: true)
        title.alignment = .center
        title.font = .systemFont(ofSize: 14, weight: .semibold)
        let detail = notificationLabel(tr("notifications.empty_detail"), wraps: true)
        detail.font = .systemFont(ofSize: 12)
        detail.alignment = .center
        detail.textColor = .secondaryLabelColor
        let open = NSButton(title: tr(.keyDashboardGeneralAndRefreshPagesOpenCcSwitch), target: self, action: #selector(openCCSwitch))
        let stack = NSStackView(views: [title, detail, open])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 7
        stack.setCustomSpacing(12, after: detail)
        stack.edgeInsets = NSEdgeInsets(top: 16, left: 14, bottom: 16, right: 14)
        detail.widthAnchor.constraint(lessThanOrEqualTo: stack.widthAnchor, constant: -28).isActive = true
        title.widthAnchor.constraint(lessThanOrEqualTo: detail.widthAnchor).isActive = true
        return stack
    }

    private func makeProviderRow(
        agent: BalanceNotificationAgent, provider: ProviderChoice, settings: BalanceNotificationSettings
    ) -> NotificationProviderDisclosureRow {
        let id = provider.id
        let row = NotificationProviderDisclosureRow(providerName: provider.name, note: provider.note,
                                                    tag: provider.isCurrent ? tr("notifications.component.currentUse") : nil)
        providerRows[id] = row
        let key = "\(agent.rawValue)/\(id)"
        if visitedProviders.insert(key).inserted, provider.isCurrent { expandedProviders.insert(key) }
        row.isExpanded = expandedProviders.contains(key)
        row.isOn = settings.isProviderEnabled(agent, providerID: id)
        row.isEnabled = settings.globalEnabled && settings.isAgentEnabled(agent)
        updateProviderPresentation(agent: agent, providerID: id, settings: settings)
        installResources(in: row, agent: agent, providerID: id, settings: settings)
        updateProviderSubtitle(row, agent: agent, providerID: id)
        row.onToggleExpanded = { [weak self, weak row] in
            guard let self, let row else { return }
            setExpanded(row.isExpanded, agent: agent, providerID: id)
            updateDisclosureButton()
            DashboardKeyViewLoop.invalidate(row.window)
        }
        row.onSwitchChanged = { [weak self, weak row] enabled in
            guard let self, let row else { return }
            updateProviderSubtitle(row, agent: agent, providerID: id)
            let coordinator = self.coordinator
            coordinator.performAsync { coordinator.setProviderEnabled(enabled, agent: agent, providerID: id) }
            updateBulkProviderButton(providerBulkButton, rows: Array(providerRows.values))
            DashboardKeyViewLoop.invalidate(row.window)
        }
        return row
    }

    @objc private func toggleAllProviders() {
        guard let agent, let button = providerBulkButton, button.isEnabled else { return }
        let rows = Array(providerRows.values)
        guard !rows.isEmpty else { return }
        let enable = !rows.contains { $0.isOn }
        for (id, row) in providerRows {
            row.isOn = enable
            updateProviderSubtitle(row, agent: agent, providerID: id)
        }
        updateBulkProviderButton(button, rows: rows)
        let coordinator = self.coordinator
        let providerIDs = Array(providerRows.keys)
        coordinator.performAsync {
            coordinator.setProvidersEnabled(enable, agent: agent, providerIDs: providerIDs)
        }
        DashboardKeyViewLoop.invalidate(button.window)
    }

    @objc private func toggleAllDisclosures() {
        guard let agent, let button = providerDisclosureButton, button.isEnabled else { return }
        let expand = !providerRows.values.contains { $0.isExpanded }
        NotificationProviderDisclosureRow.setExpanded(expand, rows: Array(providerRows.values))
        for id in providerRows.keys { setExpanded(expand, agent: agent, providerID: id) }
        updateDisclosureButton()
        DashboardKeyViewLoop.invalidate(button.window)
    }

    private func updateDisclosureButton() {
        let expanded = providerRows.values.contains { $0.isExpanded }
        providerDisclosureButton?.title = tr(expanded ? "notifications.providers_collapse_all" : "notifications.providers_expand_all")
    }

    private func updateBulkProviderButton(_ button: NSButton?, rows: [NotificationProviderDisclosureRow]) {
        guard let button else { return }
        let enabled = rows.contains { $0.isOn }
        button.title = tr(enabled ? "notifications.providers_all_off" : "notifications.providers_all_on")
        button.setAccessibilityLabel(button.title)
    }

    private func setExpanded(_ expanded: Bool, agent: BalanceNotificationAgent, providerID: String) {
        let key = "\(agent.rawValue)/\(providerID)"
        if expanded { expandedProviders.insert(key) } else { expandedProviders.remove(key) }
    }

    private func updateProviderPresentation(agent: BalanceNotificationAgent, providerID: String, settings: BalanceNotificationSettings) {
        providerPresentation[providerID] = (
            coordinator.resourceDescriptors(agent: agent, providerID: providerID),
            coordinator.isProviderStale(agent: agent, providerID: providerID),
            settings.resourceRules.contains { $0.key.agent == agent && $0.key.providerID == providerID && !$0.usesGlobalDefaults }
        )
    }

    private func readings(_ descriptors: [BalanceNotificationResourceDescriptor]) -> [String] {
        descriptors.map { descriptor in
            let name: String
            switch descriptor.key.resourceID {
            case "five-hour": name = tr("notifications.five_hour_short")
            case "weekly": name = tr("notifications.seven_day_short")
            default: name = resourceTitle(descriptor)
            }
            return "\(name) \(currentText(descriptor))"
        }
    }

    private func updateProviderSubtitle(_ row: NotificationProviderDisclosureRow, agent: BalanceNotificationAgent,
                                        providerID: String) {
        guard let (descriptors, stale, custom) = providerPresentation[providerID] else { return }
        row.subtitleUsesWarningColor = row.isOn && stale
        if !row.isOn {
            // Off only stops reminders: a reading that is already here stays visible.
            // The switch beside it already says that they are off.
            let known = readings(descriptors.filter { $0.value != nil })
            row.subtitle = known.isEmpty ? tr("notifications.provider_no_data") : known.joined(separator: " · ")
        } else if stale {
            let reason = providerFailureReason(agent: agent, providerID: providerID)
            let onlyQuota = descriptors.count == 1 && descriptors[0].kind == .quotaPercent ? resourceTitle(descriptors[0]) : nil
            row.subtitle = [onlyQuota, reason].compactMap { $0 }.joined(separator: " · ")
        } else if descriptors.isEmpty {
            row.subtitle = tr("notifications.provider_waiting")
        } else {
            let waiting = descriptors.allSatisfy { $0.value == nil }
            let summaries = waiting
                // Several resources are named below. A lone one is named only here.
                ? (descriptors.count == 1 ? [resourceTitle(descriptors[0])] : []) + [tr("notifications.provider_refreshing")]
                : readings(descriptors)
            let source = custom ? tr("notifications.provider_custom")
                : descriptors.count == 1 && borrowsFiveHourDefault(descriptors[0])
                ? tr("notifications.follows_default_named", arguments: [tr(.notificationFiveHour)]) : tr("notifications.follows_default")
            row.subtitle = (summaries + [source]).joined(separator: " · ")
            if custom { row.accentSubtitleSuffix(source) }
        }
    }

    private func installResources(
        in provider: NotificationProviderDisclosureRow, agent: BalanceNotificationAgent, providerID: String,
        settings: BalanceNotificationSettings
    ) {
        let descriptors = providerPresentation[providerID]?.descriptors ?? []
        resourceRows = resourceRows.filter { $0.key.providerID != providerID }
        let views: [ResourceRuleRow] = descriptors.map { descriptor in
            let key = descriptor.key
            let row = ResourceRuleRow(title: resourceTitle(descriptor), kind: descriptor.kind, unit: descriptor.unit)
            resourceRows[key] = row
            applyResource(descriptor, to: row, settings: settings)
            row.onChange = { [weak self, weak row] first, second in
                guard let self, let row else { return }
                let defaults = settings.globalThresholds(for: key, kind: descriptor.kind)
                row.setRestoreAvailable(first != defaults.first || second != defaults.second)
                row.pendingEdits += 1
                let coordinator = self.coordinator
                coordinator.performAsync {
                    let defaults = coordinator.settings.globalThresholds(for: key, kind: descriptor.kind)
                    if first == defaults.first && second == defaults.second {
                        coordinator.setRuleUsesGlobalDefaults(true, key: key, kind: descriptor.kind, unit: descriptor.unit)
                    } else {
                        coordinator.updateRule(key: key, kind: descriptor.kind, unit: descriptor.unit) { rule in
                            rule.firstThreshold = first
                            rule.secondThreshold = second
                            rule.secondEnabled = second > 0
                            rule.usesGlobalDefaults = false
                        }
                    }
                    DispatchQueue.main.async { [weak self, weak row] in
                        guard let row else { return }
                        row.pendingEdits -= 1
                        guard row.pendingEdits == 0 else { return }
                        self?.applyProviderDescriptorsIfVisible(agent: agent, providerID: providerID)
                    }
                }
            }
            row.onRestore = { [weak self, weak row] in
                guard let self, let row else { return }
                let defaults = settings.globalThresholds(for: key, kind: descriptor.kind)
                row.restoreValues(first: defaults.first, second: defaults.second)
                row.pendingEdits += 1
                let coordinator = self.coordinator
                coordinator.performAsync {
                    coordinator.setRuleUsesGlobalDefaults(true, key: key, kind: descriptor.kind, unit: descriptor.unit)
                    DispatchQueue.main.async { [weak self, weak row] in
                        guard let row else { return }
                        row.pendingEdits -= 1
                        guard row.pendingEdits == 0 else { return }
                        self?.applyProviderDescriptorsIfVisible(agent: agent, providerID: providerID)
                    }
                }
            }
            return row
        }
        // One resource is already named in the summary line. Repeat names only to tell several apart.
        let onlyRow = views.count == 1 ? views[0] : nil
        onlyRow?.removeHeading()
        provider.headerAccessory = onlyRow?.restoreButton
        let messages = NotificationProviderMessages(showsWaiting: views.isEmpty)
        let stack = NSStackView(views: [messages] + views)
        stack.spacing = NotificationProviderMessages.spacing
        stack.detachesHiddenViews = true
        stack.orientation = .vertical
        stack.alignment = .leading
        for view in stack.arrangedSubviews {
            view.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        }
        provider.contentView = stack
    }

    func applyProviderDescriptorsIfVisible(agent: BalanceNotificationAgent, providerID: String) {
        let settings = coordinator.settings
        if self.agent == nil, let row = agentRows[agent] {
            updateAgentSubtitle(row, agent: agent, settings: settings)
        }
        guard self.agent == agent, let provider = providerRows[providerID] else { return }
        let previous = providerPresentation[providerID]?.descriptors ?? []
        updateProviderPresentation(agent: agent, providerID: providerID, settings: settings)
        let descriptors = providerPresentation[providerID]?.descriptors ?? []
        let sameResources = previous.count == descriptors.count && zip(previous, descriptors).allSatisfy {
            $0.key == $1.key && $0.title == $1.title && $0.kind == $1.kind && $0.unit == $1.unit
        }
        if sameResources {
            for descriptor in descriptors {
                if let row = resourceRows[descriptor.key] { applyResource(descriptor, to: row, settings: settings) }
            }
        } else {
            installResources(in: provider, agent: agent, providerID: providerID, settings: settings)
        }
        updateProviderSubtitle(provider, agent: agent, providerID: providerID)
        let hideRestore = !settings.hasCustomRules(for: agent)
        if restoreAllSection?.isHidden != hideRestore {
            restoreAllSection?.isHidden = hideRestore
            DashboardKeyViewLoop.invalidate(container.window)
        }
    }

    private func providerFailureReason(agent: BalanceNotificationAgent, providerID: String) -> String {
        let reason = coordinator.refreshFailureReason(agent: agent, providerID: providerID)
        return reason.flatMap { $0.isEmpty ? nil : $0 } ?? tr("notifications.provider_stale")
    }

    private func applyResource(_ descriptor: BalanceNotificationResourceDescriptor, to row: ResourceRuleRow, settings: BalanceNotificationSettings) {
        let key = descriptor.key
        let defaults = settings.defaultRule(for: key, kind: descriptor.kind, unit: descriptor.unit)
        let stored = settings.rule(for: key) ?? defaults
        let rule = stored.usesGlobalDefaults ? defaults : stored
        // The provider summary above already shows every current value.
        let detail = stored.usesGlobalDefaults && borrowsFiveHourDefault(descriptor)
            ? tr("notifications.follows_default_named", arguments: [tr(.notificationFiveHour)]) : ""
        row.apply(first: rule.firstThreshold, second: rule.secondEnabled ? rule.secondThreshold : 0,
                  detail: detail, canRestore: !stored.usesGlobalDefaults)
    }

    /// Quotas without a default of their own use the 5-hour one, which the page has to say.
    private func borrowsFiveHourDefault(_ descriptor: BalanceNotificationResourceDescriptor) -> Bool {
        descriptor.kind == .quotaPercent && !["five-hour", "weekly"].contains(descriptor.key.resourceID)
    }

    private func resourceTitle(_ descriptor: BalanceNotificationResourceDescriptor) -> String {
        switch descriptor.key.resourceID {
        case "five-hour": tr(.notificationFiveHour)
        case "weekly": tr(.notificationSevenDay)
        case "balance": tr(.notificationBalance)
        default: descriptor.title
        }
    }

    private func currentText(_ descriptor: BalanceNotificationResourceDescriptor) -> String {
        guard let value = descriptor.value else { return "—" }
        return descriptor.kind == .quotaPercent ? ResourceRuleRow.percent(value)
            : ResourceRuleRow.balance(value, unit: descriptor.unit, fixedDecimals: true)
    }

    private func makeSwitch(title: String, identifier: String, isOn: Bool, action: Selector) -> NSSwitch {
        let control = DashboardSettingsComponents.makeSwitch(identifier: identifier, isOn: isOn, target: self, action: action)
        control.controlSize = .regular
        control.setAccessibilityLabel(title)
        return control
    }

    @objc private func globalToggle(_ sender: NSSwitch) {
        let enabled = sender.state == .on
        applyScopeEnabled?(enabled)
        DashboardKeyViewLoop.invalidate(sender.window)
        let coordinator = self.coordinator
        coordinator.performAsync { [weak self] in
            coordinator.setGlobalEnabled(enabled)
            let showsFocusHint = coordinator.showsFocusHint
            DispatchQueue.main.async { self?.focusBanner?.isHidden = !showsFocusHint }
        }
    }

    @objc private func agentToggle(_ sender: NSSwitch) {
        guard let agent else { return }
        let enabled = sender.state == .on
        applyScopeEnabled?(enabled)
        DashboardKeyViewLoop.invalidate(sender.window)
        let coordinator = self.coordinator
        coordinator.performAsync { coordinator.setAgentEnabled(enabled, agent: agent) }
    }

    @objc private func accountEmailToggle(_ sender: NSSwitch) {
        let shows = sender.state == .on
        let coordinator = self.coordinator
        coordinator.performAsync { coordinator.setShowsAccountEmail(shows) }
    }

    @objc private func balanceClickSelected(_ menu: NSPopUpButton) {
        guard let target = (menu.selectedItem?.representedObject as? String)
            .flatMap(BalanceNotificationClickTarget.init(rawValue:)) else { return }
        let coordinator = self.coordinator
        coordinator.performAsync { coordinator.setBalanceClickTarget(target) }
    }

    @objc private func openCCSwitch() { configuration.openCCSwitch() }

    @objc private func sendTestNotification() {
        let coordinator = self.coordinator
        coordinator.performAsync { coordinator.sendTestNotification() }
    }

    /// An app can read this choice but not make it, so the row reports it and leads to System Settings
    /// instead of pretending to be a switch.
    private func showAlertStyle(_ style: BalanceNotificationAlertStyle?) {
        guard let persistentRow else { return }
        persistentRow.isHidden = style == nil
        guard style == .banner || style == .off else {
            persistentRow.updateDetail(tr(.notificationPersistentOn))
            return
        }
        let wording = SystemSettingsWording.current
        persistentRow.updateDetail(tr(style == .banner ? .notificationPersistentBanner : .notificationPersistentNone,
                                      arguments: [wording.name(.alertStyle), wording.name(.persistentStyle)]))
    }

    @objc private func openSystemSettings() { coordinator.openSystemSettings() }

    private func openFocusSettings() {
        if configuration.openFocusSettings() { dismissFocusHint() } else { coordinator.openSystemSettings() }
    }

    private func dismissFocusHint() {
        let coordinator = self.coordinator
        coordinator.performAsync { coordinator.dismissFocusHint() }
        DashboardKeyViewLoop.invalidate(container.window)
    }

    @objc private func restoreAll() {
        if let agent { presentRestoreDefaultRulesConfirmation(for: agent) }
    }

    @objc private func pauseSelected(_ menu: NSPopUpButton) {
        let selection = menu.selectedItem?.representedObject as? String
        let timeZone = configuration.displayTimeZone()
        let coordinator = self.coordinator
        coordinator.performAsync { [weak self] in
            switch selection {
            case "none": coordinator.resume()
            case "oneHour": coordinator.pause(for: 3_600)
            case "today":
                if let end = BalanceNotificationPauseDeadline.todayEnd(timeZone: timeZone) {
                    coordinator.pause(until: end)
                }
            default: return
            }
            DispatchQueue.main.async { [weak self] in self?.updatePausePresentation() }
        }
    }

    @objc private func resumePause() {
        let coordinator = self.coordinator
        coordinator.performAsync { [weak self] in
            coordinator.resume()
            DispatchQueue.main.async { [weak self] in self?.updatePausePresentation() }
        }
    }

    private func startPauseTimer() {
        let timer = Timer(timeInterval: 30, repeats: true) { [weak self] _ in self?.updatePausePresentation() }
        pauseTimer = timer
        RunLoop.main.add(timer, forMode: .common)
    }

    private func updatePausePresentation() {
        guard let pauseRow else { return }
        let settings = coordinator.settings
        let deadline = settings.pauseUntil
        let now = Date()
        if let deadline, deadline > now {
            let timeZone = configuration.displayTimeZone()
            let endOfDay = BalanceNotificationPauseDeadline.todayEnd(after: now, timeZone: timeZone)
            let mode = settings.pauseMode ?? (deadline == endOfDay ? .today : .oneHour)
            pauseMenu?.selectItem(at: mode == .today ? 2 : 1)
            let time = BalanceNotificationPauseDeadline.displayText(for: deadline, now: now, timeZone: timeZone)
            let date = BalanceNotificationPauseDeadline.isSameDay(deadline, as: now, timeZone: timeZone)
                ? tr("notifications.pause_today_time", arguments: [time])
                : time
            let copy = NSMutableAttributedString(string: "")
            let icon = NSTextAttachment()
            icon.image = NSImage(systemSymbolName: "pause.fill", accessibilityDescription: nil)
            copy.append(NSAttributedString(attachment: icon))
            copy.append(NSAttributedString(string: " " + tr("notifications.pause_status",
                                                              arguments: [date])))
            copy.addAttribute(.foregroundColor, value: pauseRow.dependencyEnabled ? NSColor.systemOrange : .disabledControlTextColor,
                              range: NSRange(location: 0, length: copy.length))
            pauseRow.detailLabel.attributedStringValue = copy
        } else {
            if deadline != nil { resumePause() }
            pauseRow.detailLabel.stringValue = tr(.notificationPauseDuration)
            pauseRow.detailLabel.textColor = pauseRow.dependencyEnabled ? .secondaryLabelColor : .disabledControlTextColor
            pauseMenu?.selectItem(at: 0)
        }
        DashboardKeyViewLoop.invalidate(pauseRow.window)
    }

    private func presentRestoreDefaultRulesConfirmation(for agent: BalanceNotificationAgent) {
        if applyGlobalRulesAlert?.window.sheetParent != nil { return }
        guard let hostWindow = currentPage?.window ?? container.window else { return }

        let alert = NSAlert()
        alert.alertStyle = .informational
        alert.messageText = tr("notifications.restore_default_rules_message", arguments: [agent.title])
        alert.informativeText = tr("notifications.restore_default_rules_detail")
        alert.addButton(withTitle: tr("notifications.restore_default_rules_confirm"))
        alert.addButton(withTitle: tr("notifications.restore_default_rules_cancel"))
        alert.buttons[0].keyEquivalent = "\r"
        alert.buttons[1].keyEquivalent = "\u{1b}"
        alert.buttons[1].keyEquivalentModifierMask = []
        applyGlobalRulesAlert = alert
        alert.beginSheetModal(for: hostWindow) { [weak self] response in
            guard let self else { return }
            self.applyGlobalRulesAlert = nil
            guard response == .alertFirstButtonReturn else { return }
            self.configuration.coordinator.performAsync { [weak self] in
                guard let self else { return }
                self.configuration.coordinator.applyGlobalRules(to: agent)
                DispatchQueue.main.async { [weak self] in
                    self?.rebuild()
                }
            }
        }
    }
}
