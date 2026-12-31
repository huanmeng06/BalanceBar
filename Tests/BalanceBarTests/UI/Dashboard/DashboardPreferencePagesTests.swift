import AppKit
import XCTest
@testable import BalanceBar

private final class NumericTextFieldTestTarget: NSObject {
    @objc func commit(_ sender: Any?) {}
}

final class DashboardNotificationTestClient: BalanceNotificationClient {
    var onResponse: (([AnyHashable: Any], String) -> Void)?
    let status: BalanceNotificationPermissionState
    var style = BalanceNotificationAlertStyle.persistent
    private(set) var openedSettings = 0

    init(status: BalanceNotificationPermissionState = .authorized) {
        self.status = status
    }

    func authorizationStatus(completion: @escaping (BalanceNotificationPermissionState) -> Void) {
        completion(status)
    }

    func alertStyle(completion: @escaping (BalanceNotificationAlertStyle?) -> Void) {
        completion(status == .authorized ? style : nil)
    }

    func requestAuthorization(completion: @escaping (Bool) -> Void) {
        completion(status == .authorized)
    }

    func deliver(title _: String, body _: String, identifier _: String, threadIdentifier _: String,
                 categoryIdentifier _: String?, userInfo _: [AnyHashable: Any]) {}
    func openSettings() { openedSettings += 1 }
}

@MainActor
final class DashboardPreferencePagesTests: XCTestCase {
    func testAutomaticUpdateRowsFollowChannelAndDownloadDependency() throws {
        let suite = "DashboardPreferencePagesTests.Updates.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let version = try XCTUnwrap(AppSemanticVersion("1.0.0"))
        let controller = DashboardGeneralPage()
        func makePage(hasKeys: Bool) -> NSView {
            controller.make(.init(
                preferences: preferences, relay: DashboardPreferencePageRelay(),
                updateState: .idle(current: version), showsAutomaticUpdateSettings: hasKeys
            ))
        }
        func updateSwitches(_ page: NSView) -> [NSSwitch] {
            descendants(of: page).compactMap { $0 as? NSSwitch }.filter {
                $0.identifier?.rawValue == AppPreferences.automaticDownloadKey
                    || $0.identifier?.rawValue == AppPreferences.automaticInstallKey
            }
        }
        XCTAssertTrue(updateSwitches(makePage(hasKeys: false)).isEmpty)
        let page = makePage(hasKeys: true)
        let switches = updateSwitches(page)
        XCTAssertEqual(switches.map { $0.identifier?.rawValue }, [AppPreferences.automaticDownloadKey, AppPreferences.automaticInstallKey])
        let download = try XCTUnwrap(switches.first)
        let install = try XCTUnwrap(switches.last)
        XCTAssertEqual(download.state, .off)
        XCTAssertFalse(install.isEnabled)
        preferences.setAutomaticDownloadEnabled(true, for: .stable)
        preferences.setAutomaticInstallEnabled(true, for: .stable)
        controller.refreshAutomaticUpdatePreference(preferences)
        XCTAssertEqual(download.state, .on)
        XCTAssertEqual(install.state, .on)
        XCTAssertTrue(install.isEnabled)
        preferences.updateChannel = .beta
        controller.refreshAutomaticUpdatePreference(preferences)
        XCTAssertEqual(download.state, .off)
        XCTAssertEqual(install.state, .off)
        XCTAssertFalse(install.isEnabled)
        preferences.updateChannel = .stable
        preferences.setAutomaticDownloadEnabled(false, for: .stable)
        controller.refreshAutomaticUpdatePreference(preferences)
        XCTAssertEqual(install.state, .on)
        XCTAssertFalse(install.isEnabled)
    }

    func testNotificationSlidersReceiveWindowHitTestingAndCopyIsNotSelectable() throws {
        let (coordinator, pages) = try notificationPages(
            permission: .denied,
            providers: [ProviderChoice(id: "cloud", name: "Cloud", isCurrent: true)]
        )
        coordinator.process(snapshot: notificationSnapshot(remaining: 55), agent: .claude, providerID: "cloud")
        let page = pages.make()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 780, height: 850),
                              styleMask: .borderless, backing: .buffered, defer: false)
        let content = try XCTUnwrap(window.contentView)
        content.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            page.topAnchor.constraint(equalTo: content.topAnchor)
        ])
        for agent in [nil, BalanceNotificationAgent.claude] {
            if let agent { pages.showAgent(agent) }
            window.layoutIfNeeded()
            SettingsRowView.flushPendingWrappingHeightCommits(in: content)
            content.layoutSubtreeIfNeeded()
            let tracks = descendants(of: page).compactMap { $0 as? QuotaThresholdSliders }
            XCTAssertEqual(tracks.count, agent == nil ? 2 : 1)
            for thumb in tracks.flatMap({ [$0.firstSlider, $0.secondSlider] }) {
                let cell = try XCTUnwrap(thumb.cell as? NSSliderCell)
                let knob = cell.knobRect(flipped: thumb.isFlipped)
                let center = thumb.convert(NSPoint(x: knob.midX, y: knob.midY), to: content.superview)
                XCTAssertEqual(content.hitTest(center)?.isDescendant(of: thumb), true)
            }
            XCTAssertFalse(descendants(of: page).compactMap { $0 as? NSTextField }.contains {
                !$0.isEditable && $0.isSelectable
            })
        }
    }

    func testBalanceThresholdEditorsStayCompactAtRightEdgeAcrossLocalesAndWidths() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        for language in [AppLanguage.simplifiedChinese, .german] {
            AppLanguage.selected = language
            for width: CGFloat in [800, 1000] {
                let fields = BalanceThresholdFields(unit: "USD")
                fields.translatesAutoresizingMaskIntoConstraints = false
                let window = NSWindow(
                    contentRect: NSRect(x: 0, y: 0, width: width, height: 240),
                    styleMask: .borderless, backing: .buffered, defer: false
                )
                let content = try XCTUnwrap(window.contentView)
                content.addSubview(fields)
                NSLayoutConstraint.activate([
                    fields.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 20),
                    fields.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -20),
                    fields.topAnchor.constraint(equalTo: content.topAnchor, constant: 20)
                ])
                window.layoutIfNeeded()
                fields.layoutSubtreeIfNeeded()
                defer { window.orderOut(nil) }

                let rows = descendants(of: fields).compactMap { $0 as? BalanceAmountRow }
                XCTAssertEqual(rows.count, 2)
                for row in rows {
                    XCTAssertEqual(row.bounds.width, fields.bounds.width, accuracy: 1)
                    let digits = row.field.convert(row.field.alignmentRect(forFrame: row.field.bounds), to: row)
                    XCTAssertEqual(digits.maxX, row.bounds.maxX, accuracy: 1)
                }
                window.orderOut(nil)
            }
        }
    }

    func testNotificationRootShowsOneMasterSwitchAndDisablesControlsWithoutHidingThem() throws {
        let (coordinator, pages) = try notificationPages(permission: .denied)
        let page = pages.make()
        let master = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSSwitch }.first)
        XCTAssertEqual(master.identifier?.rawValue, "notification-global")
        XCTAssertEqual(descendants(of: page).compactMap { $0 as? NotificationPermissionBanner }.count, 1)
        let agents = descendants(of: page).compactMap { $0 as? NotificationAgentNavigationRow }
        XCTAssertEqual(agents.count, 3)
        XCTAssertTrue(agents.allSatisfy(\.isEnabled))
        let rules = descendants(of: page).compactMap { $0 as? ResourceRuleRow }
        XCTAssertEqual(rules.count, 3)
        XCTAssertEqual(rules.compactMap(\.quotaSliders).count, 2)
        XCTAssertTrue(rules.allSatisfy { $0.restoreButton.isHidden && !$0.restoreButton.isEnabled })
        let pause = try XCTUnwrap(page.settingsSearchTarget(LocalizationKey.notificationPause.rawValue))
        XCTAssertFalse(pause.isHiddenOrHasHiddenAncestor)
        let testNotification = try XCTUnwrap(
            page.settingsSearchTarget(LocalizationKey.notificationSendTest.rawValue) as? SettingsRowView
        )
        XCTAssertEqual(testNotification.titleLabel.stringValue, tr(.notificationSendTest))
        XCTAssertEqual(testNotification.detailLabel.stringValue, tr("notifications.send_test_detail"))
        let sendTest = try XCTUnwrap(descendants(of: testNotification).compactMap { $0 as? NSButton }.first)
        XCTAssertFalse(sendTest.isEnabled, "system notification permission is denied")

        master.state = .off
        XCTAssertTrue(master.sendAction(master.action, to: master.target))
        waitForNotificationUpdates(coordinator)
        XCTAssertFalse(coordinator.settings.globalEnabled)
        XCTAssertTrue(descendants(of: page).compactMap { $0 as? NSTextField }.contains {
            $0.stringValue == tr(.notificationGlobalDescription)
        })
        XCTAssertTrue(descendants(of: page).compactMap { $0 as? NSSwitch }.first === master)
        let disabledAgents = descendants(of: page).compactMap { $0 as? NotificationAgentNavigationRow }
        XCTAssertEqual(disabledAgents.count, 3)
        XCTAssertTrue(disabledAgents.allSatisfy { !$0.isEnabled && !$0.isHiddenOrHasHiddenAncestor })
        XCTAssertFalse(sendTest.isEnabled)
        let disabledRules = descendants(of: page).compactMap { $0 as? ResourceRuleRow }
        XCTAssertEqual(disabledRules.count, 3)
        XCTAssertTrue(disabledRules.compactMap(\.quotaSliders).allSatisfy { !$0.firstSlider.isEnabled && !$0.isHiddenOrHasHiddenAncestor })
    }

    func testPersistentRowReportsTheSystemStyleAndLeadsToSystemSettings() throws {
        let client = DashboardNotificationTestClient()
        client.style = .banner
        let (coordinator, pages) = try notificationPages(client: client)
        let page = pages.make()
        let row = try XCTUnwrap(page.settingsSearchTarget(LocalizationKey.notificationPersistent.rawValue) as? SettingsRowView)
        XCTAssertFalse(row.isHidden)
        let names = [SystemSettingsWording.current.name(.alertStyle), SystemSettingsWording.current.name(.persistentStyle)]
        XCTAssertEqual(row.detailLabel.stringValue, tr(.notificationPersistentBanner, arguments: names))
        let button = try XCTUnwrap(descendants(of: row).compactMap { $0 as? NSButton }.first)
        XCTAssertTrue(button.sendAction(button.action, to: button.target))
        XCTAssertEqual(client.openedSettings, 1)

        for (style, key) in [(BalanceNotificationAlertStyle.persistent, LocalizationKey.notificationPersistentOn), (.off, .notificationPersistentNone)] {
            client.style = style
            coordinator.refreshPermission()
            pages.refresh()
            waitForNotificationUpdates(coordinator)
            XCTAssertEqual(row.detailLabel.stringValue, tr(key, arguments: style == .off ? names : []))
        }
        let (_, denied) = try notificationPages(permission: .denied)
        let hidden = denied.make().settingsSearchTarget(LocalizationKey.notificationPersistent.rawValue)
        XCTAssertTrue(hidden?.isHidden ?? true, "the permission banner already covers this")
    }

    func testFocusHintShowsOnTopUntilItIsClosedOrFollowed() throws {
        func banner(_ page: NSView) throws -> NotificationFocusBanner {
            try XCTUnwrap(descendants(of: page).compactMap { $0 as? NotificationFocusBanner }.first)
        }
        var opened = 0
        for follows in [false, true] {
            let (coordinator, pages) = try notificationPages(openFocusSettings: { opened += 1; return true })
            let page = pages.make()
            let hint = try banner(page)
            XCTAssertFalse(hint.isHidden)
            let master = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSSwitch }.first)
            for on in [false, true] {
                master.state = on ? .on : .off
                XCTAssertTrue(master.sendAction(master.action, to: master.target))
                waitForNotificationUpdates(coordinator)
                XCTAssertEqual(hint.isHidden, !on, "nothing to hide while reminders are off")
            }
            // Sending a test must not change the page.
            let test = try XCTUnwrap(page.settingsSearchTarget(LocalizationKey.notificationSendTest.rawValue))
            let send = try XCTUnwrap(descendants(of: test).compactMap { $0 as? NSButton }.first)
            let visible = descendants(of: page).filter { !$0.isHiddenOrHasHiddenAncestor }.count
            XCTAssertTrue(send.sendAction(send.action, to: send.target))
            waitForNotificationUpdates(coordinator)
            XCTAssertEqual(descendants(of: page).filter { !$0.isHiddenOrHasHiddenAncestor }.count, visible)

            let button = try XCTUnwrap(follows ? hint.actionButton : hint.closeButton)
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
            waitForNotificationUpdates(coordinator)
            XCTAssertEqual(hint.isHidden, !follows, "its instructions stay readable while System Settings is open")
            pages.refresh()
            waitForNotificationUpdates(coordinator)
            XCTAssertTrue(hint.isHidden)
            XCTAssertTrue(coordinator.settings.focusHintDismissed)
            pages.showRoot()
            XCTAssertTrue(try banner(page).isHidden, "it is shown only once")
        }
        XCTAssertEqual(opened, 1)

        // Two banners never stack.
        let (_, denied) = try notificationPages(permission: .denied)
        let page = denied.make()
        XCTAssertTrue(try banner(page).isHidden)
        XCTAssertEqual(descendants(of: page).compactMap { $0 as? NotificationPermissionBanner }.map(\.isHidden), [false])

        // It stays put when System Settings cannot open.
        let (failing, pages) = try notificationPages(openFocusSettings: { false })
        let hint = try banner(pages.make())
        XCTAssertTrue(hint.actionButton.sendAction(hint.actionButton.action, to: hint.actionButton.target))
        waitForNotificationUpdates(failing)
        XCTAssertFalse(failing.settings.focusHintDismissed)
    }

    func testPauseSubtitleStaysDimmedWhileRemindersAreOff() throws {
        let (coordinator, pages) = try notificationPages()
        let page = pages.make()
        let master = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSSwitch }.first)
        let pause = try XCTUnwrap(
            page.settingsSearchTarget(LocalizationKey.notificationPause.rawValue) as? SettingsRowView)
        XCTAssertEqual(pause.detailLabel.textColor, .secondaryLabelColor)

        master.state = .off
        XCTAssertTrue(master.sendAction(master.action, to: master.target))
        waitForNotificationUpdates(coordinator)
        pages.refresh()
        XCTAssertEqual(pause.detailLabel.textColor, .disabledControlTextColor)

        master.state = .on
        XCTAssertTrue(master.sendAction(master.action, to: master.target))
        waitForNotificationUpdates(coordinator)
        XCTAssertEqual(pause.detailLabel.textColor, .secondaryLabelColor)
    }

    func testReminderContentSettingsPersistAndFollowTheMasterSwitch() throws {
        let (coordinator, pages) = try notificationPages()
        let page = pages.make()
        let switches = descendants(of: page).compactMap { $0 as? NSSwitch }
        let email = try XCTUnwrap(switches.first { $0.identifier?.rawValue == "notification-account-email" })
        let click = try XCTUnwrap(
            page.settingsSearchTarget(LocalizationKey.notificationBalanceClick.rawValue) as? SettingsRowView)
        let menu = try XCTUnwrap(descendants(of: click).compactMap { $0 as? NSPopUpButton }.first)
        XCTAssertEqual(email.state, .off)
        XCTAssertEqual(menu.indexOfSelectedItem, 0)

        email.state = .on
        XCTAssertTrue(email.sendAction(email.action, to: email.target))
        menu.selectItem(at: 1)
        XCTAssertTrue(menu.sendAction(menu.action, to: menu.target))
        waitForNotificationUpdates(coordinator)
        XCTAssertTrue(coordinator.settings.showsAccountEmail)
        XCTAssertEqual(coordinator.settings.balanceClickTarget, .website)

        switches[0].state = .off
        XCTAssertTrue(switches[0].sendAction(switches[0].action, to: switches[0].target))
        XCTAssertFalse(email.isEnabled)
        XCTAssertFalse(menu.isEnabled)
    }

    func testProviderWithRemindersOffStillShowsItsLastBalance() throws {
        let (coordinator, pages) = try notificationPages(providers: [
            ProviderChoice(id: "known", name: "Known", isCurrent: true),
            ProviderChoice(id: "unknown", name: "Unknown", isCurrent: false)
        ])
        coordinator.setProvidersEnabled(false, agent: .claude, providerIDs: ["known", "unknown"])
        coordinator.process(snapshot: .balance("Known", 3.2, "USD", nil, Date()), agent: .claude, providerID: "known")
        let page = pages.make()
        pages.showAgent(.claude)
        let subtitles = descendants(of: page).compactMap { $0 as? NotificationProviderDisclosureRow }.map(\.subtitle)
        XCTAssertEqual(subtitles, ["\(tr(.notificationBalance)) $3.20", tr("notifications.provider_no_data")])
    }

    func testNotificationAgentRowHeightFollowsSubtitleWrapping() throws {
        let (_, pages) = try notificationPages()
        let page = pages.make()
        let rows = descendants(of: page).compactMap { $0 as? NotificationAgentNavigationRow }
        let row = try XCTUnwrap(rows.first)
        let neighbor = try XCTUnwrap(rows.last)
        let subtitle = NSMutableAttributedString(string: "12 个服务商 · 使用默认规则")
        subtitle.append(NSAttributedString(string: " · 1 个刷新失败", attributes: [.foregroundColor: NSColor.systemOrange]))
        row.setSubtitle(subtitle)

        let host = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 1200))
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        page.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(page)
        let width = page.widthAnchor.constraint(equalToConstant: 300)
        NSLayoutConstraint.activate([
            width,
            page.topAnchor.constraint(equalTo: host.topAnchor),
            page.leadingAnchor.constraint(equalTo: host.leadingAnchor)
        ])
        func height(at value: CGFloat) -> CGFloat {
            width.constant = value
            for _ in 0..<3 {
                host.layoutSubtreeIfNeeded()
                RunLoop.current.run(until: Date().addingTimeInterval(0.01))
            }
            return row.frame.height
        }
        let title = try XCTUnwrap(descendants(of: row).compactMap { $0 as? NSTextField }.first)

        // First laid out narrow, then widened: no blank line may stay behind.
        _ = height(at: 300)
        let singleLine = height(at: 580)
        XCTAssertEqual(singleLine, neighbor.frame.height, accuracy: 0.5)
        let titleHeight = title.frame.height
        for wide in [CGFloat(480), 580, 760] {
            XCTAssertGreaterThan(height(at: 300), singleLine + 8, "a narrow row makes room for the wrapped subtitle")
            XCTAssertEqual(title.frame.height, titleHeight, accuracy: 0.5, "the wrapped subtitle must not squash the title")
            XCTAssertEqual(height(at: wide), singleLine, accuracy: 0.5, "width \(wide)")
        }

        // The failure count comes and goes while the page keeps its width.
        let wrapped = height(at: 300)
        row.setSubtitle(NSAttributedString(string: "12 个服务商"))
        XCTAssertEqual(height(at: 300), singleLine, accuracy: 0.5)
        row.setSubtitle(subtitle)
        XCTAssertEqual(height(at: 300), wrapped, accuracy: 0.5)
    }

    func testNotificationSwitchesKeepTheirInstancesAndUpdateEditingImmediately() throws {
        let (coordinator, pages) = try notificationPages(providers: [.init(id: "cloud", name: "Cloud", isCurrent: true)])
        coordinator.process(snapshot: notificationSnapshot(remaining: 42), agent: .claude, providerID: "cloud")
        let page = pages.make()
        pages.showAgent(.claude)
        let provider = try XCTUnwrap(notificationProviderRows(in: page).first)
        let agentSwitch = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSSwitch }.first { $0.identifier?.rawValue == "agent:claude" })
        let providerSwitch = try XCTUnwrap(descendants(of: provider).compactMap { $0 as? NSSwitch }.first)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "cloud", resourceID: "five-hour")
        let slider = try XCTUnwrap(pages.resourceRowForTesting(key)?.quotaSliders?.firstSlider)

        agentSwitch.state = .off
        XCTAssertTrue(agentSwitch.sendAction(agentSwitch.action, to: agentSwitch.target))
        XCTAssertFalse(providerSwitch.isEnabled)
        XCTAssertFalse(slider.isEnabled)
        waitForNotificationUpdates(coordinator)
        XCTAssertTrue(descendants(of: page).contains { $0 === agentSwitch })
        agentSwitch.state = .on
        XCTAssertTrue(agentSwitch.sendAction(agentSwitch.action, to: agentSwitch.target))
        XCTAssertTrue(providerSwitch.isEnabled)
        XCTAssertTrue(slider.isEnabled)
        providerSwitch.state = .off
        XCTAssertTrue(providerSwitch.sendAction(providerSwitch.action, to: providerSwitch.target))
        XCTAssertFalse(slider.isEnabled)
        waitForNotificationUpdates(coordinator)
        XCTAssertTrue(descendants(of: page).contains { $0 === providerSwitch })
        XCTAssertFalse(coordinator.settings.isProviderEnabled(.claude, providerID: "cloud"))
    }

    func testNotificationResourcesRemainEditableWhenFirstRefreshAfterRestartFails() throws {
        let suite = "DashboardPreferencePagesTests.NotificationRestart.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func makeCoordinator() -> BalanceNotificationCoordinator {
            BalanceNotificationCoordinator(defaults: defaults, client: DashboardNotificationTestClient())
        }
        let original = makeCoordinator()
        original.setGlobalEnabled(true)
        original.process(snapshot: notificationSnapshot(remaining: 42), agent: .claude, providerID: "cloud")
        let restarted = makeCoordinator()
        XCTAssertEqual(restarted.resourceDescriptors(agent: .claude, providerID: "cloud").count, 1)
        XCTAssertNil(restarted.resourceDescriptors(agent: .claude, providerID: "cloud").first?.value)
        let pages = DashboardNotificationPages(configuration: .init(
            coordinator: restarted,
            providerChoices: { _ in [.init(id: "cloud", name: "Cloud", isCurrent: true)] }
        ))
        pages.showAgent(.claude)
        let provider = try XCTUnwrap(notificationProviderRows(in: pages.make()).first)
        XCTAssertEqual(provider.subtitle, [tr(.notificationFiveHour), tr("notifications.provider_refreshing"),
                                           tr("notifications.follows_default")].joined(separator: " · "))
        restarted.invalidateCurrentSamples(agent: .claude, providerIDs: ["cloud"])
        waitForNotificationUpdates(restarted)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "cloud", resourceID: "five-hour")
        let slider = try XCTUnwrap(pages.resourceRowForTesting(key)?.quotaSliders?.firstSlider)
        XCTAssertTrue(slider.isEnabled)
        slider.doubleValue = 30
        XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        waitForNotificationUpdates(restarted)
        XCTAssertEqual(makeCoordinator().settings.rule(for: key)?.firstThreshold, 30)

        restarted.process(snapshot: .balance("Cloud", 2.81, "USD", nil, Date()), agent: .claude, providerID: "cloud")
        XCTAssertEqual(makeCoordinator().resourceDescriptors(agent: .claude, providerID: "cloud").map(\.kind), [.balance])
    }

    func testNotificationAgentSortsProvidersAndRemembersKeyboardDisclosure() throws {
        let providers = [
            ProviderChoice(id: "z", name: "Zeta", isCurrent: true),
            ProviderChoice(id: "b", name: "Beta", isCurrent: false),
            ProviderChoice(id: "a", name: "Alpha", isCurrent: false)
        ]
        let (coordinator, pages) = try notificationPages(providers: providers)
        coordinator.process(snapshot: notificationSnapshot(remaining: 42), agent: .claude, providerID: "a")
        let page = pages.make()
        pages.showAgent(.claude)
        let rows = notificationProviderRows(in: page)
        let section = try XCTUnwrap(rows.first.flatMap(SettingsSectionView.enclosing))
        XCTAssertEqual(section.contentViews.count, 3)
        XCTAssertTrue(rows.allSatisfy { SettingsSectionView.enclosing($0) === section })
        XCTAssertEqual(rows.map(\.isExpanded), [true, false, false])
        XCTAssertEqual(rows[1].subtitle, "\(tr("notifications.five_hour_short")) 42% · \(tr("notifications.follows_default"))")
        let disclosure = try XCTUnwrap(descendants(of: rows[1]).compactMap { $0 as? NSButton }.first)
        XCTAssertEqual(disclosure.accessibilityLabel(), tr("notifications.component.expandProvider", arguments: ["Alpha"]))
        XCTAssertTrue(disclosure.sendAction(disclosure.action, to: disclosure.target))
        XCTAssertTrue(rows[1].isExpanded)
        XCTAssertEqual(rows[1].subtitle, "\(tr("notifications.five_hour_short")) 42% · \(tr("notifications.follows_default"))",
                       "the summary stays put while expanded")
        pages.showRoot()
        pages.showAgent(.claude)
        XCTAssertEqual(notificationProviderRows(in: page).map(\.isExpanded), [true, true, false])
    }

    func testNotificationDisclosureKeepsHeaderFixedAsCardAndDocumentChangeHeight() throws {
        let choices = (1...9).map { ProviderChoice(id: "cloud-\($0)", name: "Cloud \($0)", isCurrent: false) }
        let (coordinator, pages) = try notificationPages(providers: choices)
        coordinator.process(snapshot: notificationSnapshot(remaining: 42), agent: .claude, providerID: "cloud-1")
        pages.showAgent(.claude)
        let page = pages.make()
        let scroll = DashboardScrollablePageViewController(wrapping: page)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 420),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.contentViewController = scroll
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil) }
        scroll.settleInitialLayout()
        let row = try XCTUnwrap(notificationProviderRows(in: page).first)
        let disclosure = try XCTUnwrap(descendants(of: row).compactMap { $0 as? NSButton }.first)
        let chevron = try XCTUnwrap(descendants(of: disclosure).compactMap { $0 as? NSImageView }.first)
        let toggle = try XCTUnwrap(descendants(of: row).compactMap { $0 as? NSSwitch }.first)
        let document = try XCTUnwrap(row.enclosingScrollView?.documentView)
        func headerPosition() -> CGFloat {
            let frame = toggle.convert(toggle.bounds, to: row)
            return row.isFlipped ? frame.minY : row.bounds.maxY - frame.maxY
        }
        let header = headerPosition()
        let summary = row.subtitle
        let collapsedHeight = row.bounds.height
        let collapsedDocumentHeight = document.bounds.height
        XCTAssertEqual(chevron.frameCenterRotation, 0, accuracy: 0.1)
        let animated = !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion && window.isVisible
        for expanded in [true, false] {
            let previousHeight = row.bounds.height
            XCTAssertTrue(disclosure.sendAction(disclosure.action, to: disclosure.target))
            var heights = [previousHeight]
            var documentHeights = [document.bounds.height]
            for _ in 0..<14 {
                RunLoop.main.run(until: Date().addingTimeInterval(0.03))
                window.layoutIfNeeded()
                heights.append(row.bounds.height)
                documentHeights.append(document.bounds.height)
                XCTAssertEqual(headerPosition(), header, accuracy: 1)
            }
            XCTAssertEqual(row.isExpanded, expanded)
            XCTAssertEqual(chevron.frameCenterRotation, expanded ? 90 : 0, accuracy: 0.1)
            XCTAssertEqual(row.subtitle, summary)
            let end = try XCTUnwrap(heights.last)
            if animated {
                XCTAssertTrue(heights.contains { $0 > min(previousHeight, end) + 2 && $0 < max(previousHeight, end) - 2 })
            }
            for series in [heights, documentHeights] {
                XCTAssertTrue(zip(series, series.dropFirst()).allSatisfy { expanded ? $0 <= $1 + 1 : $0 >= $1 - 1 },
                              "Height changed non-monotonically: \(series)")
            }
            if expanded {
                XCTAssertGreaterThan(end, collapsedHeight + 20)
                XCTAssertGreaterThan(document.bounds.height, collapsedDocumentHeight + 20)
            } else {
                XCTAssertEqual(end, collapsedHeight, accuracy: 1)
                XCTAssertEqual(document.bounds.height, collapsedDocumentHeight, accuracy: 1)
            }
        }
    }

    func testNotificationSliderPersistsBothThresholdsAndRestoresInheritance() throws {
        let (coordinator, pages) = try notificationPages(providers: [ProviderChoice(id: "cloud", name: "Cloud", isCurrent: true)])
        coordinator.process(snapshot: notificationSnapshot(remaining: 42), agent: .claude, providerID: "cloud")
        pages.showAgent(.claude)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "cloud", resourceID: "five-hour")
        let row = try XCTUnwrap(pages.resourceRowForTesting(key))
        let track = try XCTUnwrap(row.quotaSliders)
        let sliders = [track.firstSlider, track.secondSlider]
        func drag(_ index: Int, to value: Double) {
            sliders[index].doubleValue = value
            XCTAssertTrue(sliders[index].sendAction(sliders[index].action, to: sliders[index].target))
        }
        XCTAssertEqual((row.heading.titleAccessory as? NSTextField)?.stringValue, "")
        XCTAssertTrue(row.restoreButton.isHidden)
        drag(0, to: 30)
        drag(1, to: 10)
        row.apply(first: 20, second: 5, canRestore: false)
        XCTAssertEqual(sliders.map(\.integerValue), [30, 10])
        waitForNotificationUpdates(coordinator)
        let edited = try XCTUnwrap(coordinator.settings.rule(for: key))
        XCTAssertEqual(edited.firstThreshold, 30)
        XCTAssertEqual(edited.secondThreshold, 10)
        XCTAssertFalse(edited.usesGlobalDefaults)
        drag(1, to: 5)
        drag(0, to: 20)
        XCTAssertTrue(row.restoreButton.isHidden)
        waitForNotificationUpdates(coordinator)
        XCTAssertEqual(coordinator.settings.rule(for: key)?.usesGlobalDefaults, true)
        XCTAssertFalse(row.restoreButton.isEnabled)
        drag(0, to: 30)
        XCTAssertFalse(row.restoreButton.isHidden)
        waitForNotificationUpdates(coordinator)
        XCTAssertTrue(row.restoreButton.isEnabled)
        XCTAssertTrue(row.restoreButton.sendAction(row.restoreButton.action, to: row.restoreButton.target))
        waitForNotificationUpdates(coordinator)
        XCTAssertEqual(coordinator.settings.rule(for: key)?.usesGlobalDefaults, true)
        XCTAssertEqual(sliders.map(\.integerValue), [20, 5])
        XCTAssertTrue(row.restoreButton.isHidden)
        XCTAssertFalse(row.restoreButton.isEnabled)
    }

    func testNotificationEmptyStateOpensCCSwitchAndWaitingProviderUpdatesInPlace() throws {
        var opened = false
        let (coordinator, pages) = try notificationPages(
            providers: [ProviderChoice(id: "cloud", name: "Cloud", isCurrent: true)],
            openCCSwitch: { opened = true }
        )
        let page = pages.make()
        pages.showAgent(.grok)
        let open = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSButton }.first {
            $0.title == tr(.keyDashboardGeneralAndRefreshPagesOpenCcSwitch)
        })
        XCTAssertTrue(open.sendAction(open.action, to: open.target))
        XCTAssertTrue(opened)
        pages.showAgent(.claude)
        let provider = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NotificationProviderDisclosureRow }.first)
        let disclosure = try XCTUnwrap(descendants(of: provider).compactMap { $0 as? NSButton }.first)
        func toggleDisclosure() {
            XCTAssertTrue(disclosure.sendAction(disclosure.action, to: disclosure.target))
        }
        func visibleLabel(_ text: String) -> NSTextField? {
            descendants(of: provider).compactMap { $0 as? NSTextField }.first {
                $0.stringValue == text && !$0.isHiddenOrHasHiddenAncestor
            }
        }
        let waitingText = tr("notifications.no_resource_data")
        let failedText = "Network unavailable"
        let staleText = "\(tr(.notificationFiveHour)) · \(tr("notifications.provider_stale"))"
        XCTAssertEqual(provider.subtitle, tr("notifications.provider_waiting"))
        XCTAssertNotNil(visibleLabel(waitingText))
        toggleDisclosure()
        XCTAssertEqual(provider.subtitle, tr("notifications.provider_waiting"))
        XCTAssertFalse(provider.subtitleIsHiddenForTesting)
        XCTAssertNil(visibleLabel(waitingText))

        let snapshot = notificationSnapshot(remaining: 42)
        coordinator.invalidateCurrentSamples(agent: .claude, providerIDs: ["cloud"], reason: "Network unavailable")
        waitForNotificationUpdates(coordinator)
        XCTAssertEqual(provider.subtitle, failedText)
        XCTAssertTrue(provider.subtitleUsesWarningColor)
        toggleDisclosure()
        XCTAssertFalse(provider.subtitleIsHiddenForTesting)
        XCTAssertEqual(provider.subtitle, failedText)
        XCTAssertNotNil(visibleLabel(waitingText))
        XCTAssertEqual(visibleLabel(failedText)?.textColor, .systemOrange)

        coordinator.process(snapshot: snapshot, agent: .claude, providerID: "cloud")
        waitForNotificationUpdates(coordinator)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: "cloud", resourceID: "five-hour")
        let row = try XCTUnwrap(pages.resourceRowForTesting(key))
        XCTAssertEqual((row.heading.titleAccessory as? NSTextField)?.stringValue, "")
        coordinator.invalidateCurrentSamples(agent: .claude, providerIDs: ["cloud"])
        waitForNotificationUpdates(coordinator)
        XCTAssertFalse(provider.subtitleIsHiddenForTesting)
        XCTAssertEqual(provider.subtitle, staleText)
        XCTAssertEqual(visibleLabel(staleText)?.textColor, .systemOrange)
        XCTAssertNil(visibleLabel(waitingText))
        toggleDisclosure()
        XCTAssertEqual(provider.subtitle, staleText)
        XCTAssertTrue(provider.subtitleUsesWarningColor)
        toggleDisclosure()
        XCTAssertEqual(row.quotaSliders?.firstSlider.isEnabled, true)

        coordinator.process(snapshot: snapshot, agent: .claude, providerID: "cloud")
        waitForNotificationUpdates(coordinator)
        XCTAssertTrue(pages.resourceRowForTesting(key) === row)
        XCTAssertEqual((row.heading.titleAccessory as? NSTextField)?.stringValue, "")
        XCTAssertEqual(provider.subtitle, "\(tr("notifications.five_hour_short")) 42% · \(tr("notifications.follows_default"))")
    }

    func testNotificationLegacyAndEncodedResourceRoutesExpandAgentProvider() throws {
        let providerID = "cloud / 百%"
        let (coordinator, pages) = try notificationPages(providers: [ProviderChoice(id: providerID, name: "Cloud", isCurrent: false)])
        coordinator.process(snapshot: notificationSnapshot(remaining: 42), agent: .claude, providerID: providerID)
        let page = pages.make()
        XCTAssertTrue(pages.showNavigationRoute("notifications/agent/claude/cloud%20%2F%20%E7%99%BE%25/missing"))
        XCTAssertEqual(descendants(of: page).compactMap { $0 as? NotificationProviderDisclosureRow }.first?.isExpanded, false)
        XCTAssertTrue(pages.showNavigationRoute("notifications/agent/claude/cloud%20%2F%20%E7%99%BE%25"))
        XCTAssertEqual(descendants(of: page).compactMap { $0 as? NotificationProviderDisclosureRow }.first?.isExpanded, true)
        XCTAssertTrue(pages.showNavigationRoute("notifications/provider/claude/cloud%20%2F%20%E7%99%BE%25"))
        XCTAssertEqual(descendants(of: page).compactMap { $0 as? NotificationProviderDisclosureRow }.first?.isExpanded, true)
        let key = BalanceNotificationResourceKey(agent: .claude, providerID: providerID, resourceID: "five-hour")
        let route = DashboardNotificationPages.resourceRoute(for: key)
        XCTAssertEqual(route, "notifications/agent/claude/cloud%20%2F%20%E7%99%BE%25/five-hour")
        XCTAssertTrue(pages.showNavigationRoute(route))
        XCTAssertEqual(descendants(of: page).compactMap { $0 as? NotificationProviderDisclosureRow }.first?.isExpanded, true)
    }

    func testReminderSettingsRouteMarksItsTargetAcrossTheWholeCard() throws {
        let (coordinator, pages) = try notificationPages(providers: [
            ProviderChoice(id: "one", name: "ModCon", isCurrent: true), ProviderChoice(id: "two", name: "Claude", isCurrent: false)
        ])
        coordinator.process(snapshot: .balance("ModCon", 0.39, "USD", nil, Date()), agent: .claude, providerID: "one")
        coordinator.process(snapshot: .official("Claude", 42, "5h", nil, Date(), windows: [
            .init(kind: .fiveHour, remaining: 42, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil),
            .init(kind: .sevenDay, remaining: 80, label: "7d", daysText: "7d", reset: nil, durationSeconds: nil)
        ]), agent: .claude, providerID: "two")
        let page = DashboardScrollablePageViewController(wrapping: pages.make())
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 620, height: 700), styleMask: .titled, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = page
        window.setContentSize(NSSize(width: 620, height: 700))
        defer { window.close() }
        page.settleInitialLayout()
        for (providerID, resourceID) in [("one", "balance"), ("two", "five-hour"), ("two", "weekly")] {
            let key = BalanceNotificationResourceKey(agent: .claude, providerID: providerID, resourceID: resourceID)
            XCTAssertTrue(pages.showNavigationRoute(DashboardNotificationPages.resourceRoute(for: key)))
            let shown = expectation(description: "highlight")
            DispatchQueue.main.async { shown.fulfill() }
            wait(for: [shown], timeout: 2)
            let resource = try XCTUnwrap(pages.resourceRowForTesting(key))
            let provider = try XCTUnwrap(sequence(first: resource as NSView, next: \.superview).first { $0 is NotificationProviderDisclosureRow })
            let marks = provider.layer?.sublayers?.filter { $0.name == DashboardSettingsComponents.revealHighlightAnimationKey } ?? []
            let mark = try XCTUnwrap(marks.first).frame
            XCTAssertEqual(marks.count, 1)
            let card = try XCTUnwrap(provider.superview)
            XCTAssertEqual(provider.frame.width, card.bounds.width, accuracy: 0.5)
            XCTAssertEqual(mark.minX, SettingsSectionView.borderWidth, accuracy: 0.5, resourceID)
            XCTAssertEqual(mark.maxX, provider.bounds.width - SettingsSectionView.borderWidth, accuracy: 0.5, resourceID)
            let part = resource.convert(resource.bounds, to: provider)
            // The last resource reaches the card's lower edge, and only card corners are round.
            let isLast = resourceID != "five-hour"
            XCTAssertEqual(mark.minY, isLast ? provider.bounds.minY : part.minY, accuracy: 1, resourceID)
            XCTAssertEqual(mark.maxY, providerID == "one" ? provider.bounds.maxY : part.maxY - 5, accuracy: 1, resourceID)
            let corners: [String: CACornerMask] = [
                "balance": [.layerMinXMaxYCorner, .layerMaxXMaxYCorner], "weekly": [.layerMinXMinYCorner, .layerMaxXMinYCorner]
            ]
            XCTAssertEqual(marks[0].cornerRadius > 0 ? marks[0].maskedCorners : [], corners[resourceID] ?? [], resourceID)
        }
    }

    func testNotificationAgentPageSettlesWithEveryProviderStateExpanded() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        for language in [AppLanguage.simplifiedChinese, .french] {
            AppLanguage.selected = language
            let (coordinator, pages) = try notificationPages(providers: [
                ProviderChoice(id: "balance", name: "API Wallet", isCurrent: true),
                ProviderChoice(id: "failed", name: "Failed", isCurrent: false),
                ProviderChoice(id: "quota", name: "Quota", isCurrent: false),
                ProviderChoice(id: "waiting", name: "Waiting", isCurrent: false)
            ])
            coordinator.process(snapshot: .balance("API Wallet", 1.49, "USD", nil, Date()), agent: .claude, providerID: "balance")
            coordinator.process(snapshot: notificationSnapshot(remaining: 88), agent: .claude, providerID: "quota")
            coordinator.invalidateCurrentSamples(agent: .claude, providerIDs: ["failed"], reason: "HTTP 401")
            waitForNotificationUpdates(coordinator)
            let page = pages.make()
            let scroll = DashboardScrollablePageViewController(wrapping: page)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 700), styleMask: .titled, backing: .buffered, defer: false)
            window.contentViewController = scroll
            window.setContentSize(NSSize(width: 580, height: 700))
            ApplicationWindowPresentation.presentInBackground(window)
            defer { window.orderOut(nil) }
            scroll.settleInitialLayout()
            pages.showAgent(.claude)
            let rows = notificationProviderRows(in: page)
            rows.forEach { $0.isExpanded = true }
            // An unstable row raises from the window's constraint pass here.
            RunLoop.main.run(until: Date().addingTimeInterval(0.2))

            let balance = try XCTUnwrap(rows.first)
            let fields = try XCTUnwrap(descendants(of: balance).compactMap { $0 as? BalanceThresholdFields }.first)
            let name = try XCTUnwrap(descendants(of: balance).compactMap { $0 as? NSTextField }.first { $0.stringValue == "API Wallet" })
            XCTAssertLessThan(name.frame.height, 24, "the hidden restore button must not squeeze the name")
            fields.enterForTesting("7.5", second: false)
            fields.enterForTesting("9", second: true)
            waitForNotificationUpdates(coordinator)
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            window.layoutIfNeeded()
            let message = try XCTUnwrap(descendants(of: fields).compactMap { $0 as? NSTextField }
                .first { $0.stringValue == fields.messageForTesting(second: true) })
            let needed = try XCTUnwrap(message.cell).cellSize(forBounds: NSRect(x: 0, y: 0, width: message.bounds.width, height: 1000))
            XCTAssertGreaterThanOrEqual(message.bounds.height + 1, needed.height, "\(language): the reason is cut off")
            let button = try XCTUnwrap(balance.headerAccessory)
            XCTAssertFalse(button.isHiddenOrHasHiddenAncestor)
            XCTAssertLessThanOrEqual(name.convert(name.bounds, to: nil).maxX, button.convert(button.bounds, to: nil).minX)
        }
    }

    func testNotificationExpandAllTogglesEveryProviderAndRemembersIt() throws {
        let providers = ["a", "b", "c"].map { ProviderChoice(id: $0, name: $0.uppercased(), isCurrent: $0 == "a") }
        let (coordinator, pages) = try notificationPages(providers: providers)
        for id in ["a", "b", "c"] { coordinator.process(snapshot: notificationSnapshot(remaining: 42), agent: .claude, providerID: id) }
        let page = pages.make()
        let scroll = DashboardScrollablePageViewController(wrapping: page)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 580, height: 420), styleMask: .titled, backing: .buffered, defer: false)
        window.contentViewController = scroll
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil) }
        scroll.settleInitialLayout()
        pages.showAgent(.claude)
        func button() throws -> NSButton {
            let titles = [tr("notifications.providers_expand_all"), tr("notifications.providers_collapse_all")]
            return try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSButton }.first { titles.contains($0.title) })
        }
        func press() throws {
            let button = try button()
            XCTAssertTrue(button.sendAction(button.action, to: button.target))
            RunLoop.main.run(until: Date().addingTimeInterval(0.45))
            window.layoutIfNeeded()
        }
        let rows = notificationProviderRows(in: page)
        XCTAssertEqual(rows.map(\.isExpanded), [true, false, false])
        XCTAssertEqual(try button().title, tr("notifications.providers_collapse_all"))
        try press()
        XCTAssertEqual(rows.map(\.isExpanded), [false, false, false])
        XCTAssertEqual(try button().title, tr("notifications.providers_expand_all"))
        let restore = try XCTUnwrap(rows.first?.headerAccessory)
        XCTAssertGreaterThan(try button().fittingSize.height, restore.fittingSize.height, "one item never outweighs the whole list")
        let closed = rows.map(\.frame.height)
        try press()
        XCTAssertEqual(rows.map(\.isExpanded), [true, true, true])
        XCTAssertEqual(try button().title, tr("notifications.providers_collapse_all"))
        for (row, height) in zip(rows, closed) { XCTAssertGreaterThan(row.frame.height, height + 20) }
        pages.showRoot()
        pages.showAgent(.claude)
        XCTAssertEqual(notificationProviderRows(in: page).map(\.isExpanded), [true, true, true])
    }

    func testNotificationLoneQuotaIsNamedOnceAndShowsItsLimitsInTheSummary() throws {
        let (coordinator, pages) = try notificationPages(providers: [ProviderChoice(id: "cloud", name: "Cloud", isCurrent: true)])
        coordinator.process(snapshot: .official("Cloud", 100, "Weekly", nil, Date(), windows: [
            OfficialQuotaWindow(kind: .other, remaining: 100, label: "30d", daysText: "30d", reset: nil, durationSeconds: 2_592_000)
        ]), agent: .claude, providerID: "cloud")
        let page = pages.make()
        pages.showAgent(.claude)
        let provider = try XCTUnwrap(notificationProviderRows(in: page).first)
        let row = try XCTUnwrap(descendants(of: provider).compactMap { $0 as? ResourceRuleRow }.first)
        let name = row.heading.titleLabel.stringValue
        XCTAssertNil(row.heading.superview)
        XCTAssertEqual(provider.subtitle, "\(name) 100% · \(tr("notifications.follows_default_named", arguments: [tr(.notificationFiveHour)]))")
        XCTAssertEqual(descendants(of: provider).compactMap { $0 as? NSTextField }.filter { $0.stringValue.contains(name) }.count, 1)
        XCTAssertTrue(provider.headerAccessory === row.restoreButton)
        let slider = try XCTUnwrap(row.quotaSliders?.firstSlider)
        slider.doubleValue = 0
        XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        XCTAssertEqual(slider.doubleValue, 10, "the reminder line stops above the second one")
        coordinator.invalidateCurrentSamples(agent: .claude, providerIDs: ["cloud"], reason: "Offline")
        waitForNotificationUpdates(coordinator)
        XCTAssertEqual(provider.subtitle, "\(name) · Offline")
    }

    private func notificationProviderRows(in page: NSView) -> [NotificationProviderDisclosureRow] {
        let sections = (page.subviews.first as? NSStackView)?.views(in: .top) ?? []
        return sections.compactMap { $0 as? SettingsSectionView }.flatMap { $0.contentViews.compactMap { $0 as? NotificationProviderDisclosureRow } }
    }

    private func notificationPages(
        permission: BalanceNotificationPermissionState = .authorized,
        client: DashboardNotificationTestClient? = nil,
        providers: [ProviderChoice] = [],
        openCCSwitch: @escaping () -> Void = {},
        openFocusSettings: @escaping () -> Bool = { true }
    ) throws -> (BalanceNotificationCoordinator, DashboardNotificationPages) {
        let suite = "DashboardPreferencePagesTests.Notification.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client ?? DashboardNotificationTestClient(status: permission))
        coordinator.setGlobalEnabled(true)
        let pages = DashboardNotificationPages(configuration: .init(
            coordinator: coordinator,
            providerChoices: { $0 == .claude ? providers : [] },
            openCCSwitch: openCCSwitch,
            openFocusSettings: openFocusSettings
        ))
        return (coordinator, pages)
    }

    private func notificationSnapshot(remaining: Double) -> Snapshot {
        .official("Provider", remaining, "Weekly", nil, Date(), windows: [
            OfficialQuotaWindow(kind: .fiveHour, remaining: remaining, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil)
        ])
    }

    private func waitForNotificationUpdates(_ coordinator: BalanceNotificationCoordinator) {
        let done = expectation(description: "Notification UI update")
        coordinator.performAsync { DispatchQueue.main.async { done.fulfill() } }
        wait(for: [done], timeout: 3)
    }

    func testRestoreDefaultRulesAppearsForOverrideAndShowsConfirmation() throws {
        let suiteName = "DashboardPreferencePagesTests.RestoreDefaults.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: DashboardNotificationTestClient())
        coordinator.process(
            snapshot: Snapshot.official(
                "Provider", 10, "Weekly", nil, Date(),
                windows: [
                    OfficialQuotaWindow(kind: .fiveHour, remaining: 60, label: "5h", daysText: "5h", reset: nil, durationSeconds: nil)
                ]
            ),
            agent: .gpt,
            providerID: "openai"
        )
        coordinator.setGlobalEnabled(true)
        coordinator.setAgentEnabled(true, agent: .gpt)
        coordinator.updateRule(
            key: BalanceNotificationResourceKey(agent: .gpt, providerID: "openai", resourceID: "five-hour"),
            kind: .quotaPercent,
            unit: "%"
        ) { $0.firstThreshold = 10 }
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        let pages = DashboardNotificationPages(configuration: .init(
            coordinator: coordinator,
            providerChoices: { agent in
                agent == .gpt ? [ProviderChoice(id: "openai", name: "OpenAI Official", isCurrent: true)] : []
            }
        ))
        let page = pages.make()
        XCTAssertTrue(pages.showNavigationRoute("notifications/agent/gpt"))
        let restore = try XCTUnwrap(
            descendants(of: page).compactMap { $0 as? NSButton }
                .first { $0.identifier?.rawValue == "restore-default-rules:gpt" }
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        defer { window.orderOut(nil) }
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(restore.action), to: restore.target, from: restore))
        XCTAssertEqual(
            pages.applyGlobalRulesAlertForTesting?.messageText,
            tr("notifications.restore_default_rules_message", arguments: ["ChatGPT"])
        )
        let alert = try XCTUnwrap(pages.applyGlobalRulesAlertForTesting)
        // A presented sheet can transfer Return from the key equivalent to its default button cell.
        XCTAssertTrue(alert.window.defaultButtonCell === alert.buttons[0].cell || alert.buttons[0].keyEquivalent == "\r")
        XCTAssertEqual(alert.buttons[1].keyEquivalent, "\u{1b}")
        XCTAssertEqual(alert.buttons[0].title, tr("notifications.restore_default_rules_confirm"))
        XCTAssertEqual(alert.buttons[1].title, tr("notifications.restore_default_rules_cancel"))
        window.endSheet(alert.window, returnCode: .alertSecondButtonReturn)
    }

    func testNotificationRootRefreshesPauseWithoutRebuilding() throws {
        let (coordinator, pages) = try notificationPages()
        let page = pages.make()
        let menu = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSPopUpButton }.first)
        let row = try XCTUnwrap(descendants(of: page).compactMap { $0 as? SettingsRowView }.first {
            $0.titleLabel.stringValue == tr(.notificationPause)
        })
        XCTAssertEqual(menu.indexOfSelectedItem, 0)

        coordinator.pause(for: 3_600)
        pages.refresh()
        XCTAssertEqual(menu.indexOfSelectedItem, 1)

        let timeZone = TimeZone.autoupdatingCurrent
        let midnight = try XCTUnwrap(BalanceNotificationPauseDeadline.todayEnd(timeZone: timeZone))
        coordinator.pause(until: midnight)
        pages.refresh()
        XCTAssertEqual(menu.indexOfSelectedItem, 2)
        let date = AppDisplayTime.formatter(timeZone: timeZone, dateFormat: "M/d HH:mm").string(from: midnight)
        XCTAssertTrue(row.detailLabel.stringValue.hasSuffix(tr("notifications.pause_status", arguments: [date])))

        coordinator.resume()
        pages.refresh()
        XCTAssertEqual(menu.indexOfSelectedItem, 0)
        XCTAssertEqual(row.detailLabel.stringValue, tr(.notificationPauseDuration))
    }

    func testMountedNotificationRootDoesNotRetainItsController() throws {
        var pages: DashboardNotificationPages? = try notificationPages().1
        weak var weakPages = pages
        let page = try XCTUnwrap(pages?.make())
        pages = nil
        withExtendedLifetime(page) {
            XCTAssertNil(weakPages)
        }
    }

    func testNotificationPauseMenuPersistsAndResumesWithoutASeparateButton() throws {
        let (coordinator, pages) = try notificationPages()
        let page = pages.make()
        for index in [1, 1, 2, 0] {
            let menu = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSPopUpButton }.first)
            XCTAssertFalse(menu.isHiddenOrHasHiddenAncestor)
            XCTAssertFalse(descendants(of: page).compactMap { $0 as? NSButton }.contains { $0.title == tr("notifications.resume") })
            menu.selectItem(at: index)
            XCTAssertTrue(menu.sendAction(menu.action, to: menu.target))
            waitForNotificationUpdates(coordinator)
            pages.showRoot()
            let rebuilt = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSPopUpButton }.first)
            XCTAssertEqual(rebuilt.indexOfSelectedItem, index)
            XCTAssertEqual(coordinator.settings.pauseUntil == nil, index == 0)
        }
    }

    func testSharedNumericTextFieldUsesNativeCompactConfiguration() {
        let target = NumericTextFieldTestTarget()
        let compactFont = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.systemFontSize(for: .regular),
            weight: .regular
        )
        let accessory = DashboardSettingsComponents.makeNumericTextField(
            identifier: "numericField",
            value: "0.10",
            placeholder: "0.01",
            capacityTemplate: DashboardSettingsComponents.amountCapacityTemplate,
            target: target,
            action: #selector(NumericTextFieldTestTarget.commit(_:)),
            toolTip: "Numeric value"
        )
        let field = accessory.field
        let compactWidth = DashboardSettingsComponents.compactNumericWidth(
            for: field,
            capacityTemplate: DashboardSettingsComponents.amountCapacityTemplate
        )
        let tenThousandWidth = DashboardSettingsComponents.compactNumericWidth(
            for: field,
            capacityTemplate: "10000.00"
        )
        let defaultValueWidth = DashboardSettingsComponents.compactNumericWidth(
            for: field,
            capacityTemplate: "0.10"
        )

        XCTAssertTrue(accessory.arrangedSubviews.contains(field))
        XCTAssertEqual(accessory.capacityTemplate, DashboardSettingsComponents.amountCapacityTemplate)
        XCTAssertEqual(field.identifier?.rawValue, "numericField")
        XCTAssertEqual(field.stringValue, "0.10")
        XCTAssertEqual(field.placeholderString, "0.01")
        XCTAssertEqual(field.alignment, .right)
        XCTAssertEqual(field.controlSize, .regular)
        XCTAssertEqual(field.cell?.controlSize, .regular)
        XCTAssertTrue(field.isBezeled)
        XCTAssertEqual(field.bezelStyle, .roundedBezel)
        XCTAssertEqual(field.focusRingType, .default)
        XCTAssertTrue(field.isEditable)
        XCTAssertTrue(field.isSelectable)
        XCTAssertTrue(field.usesSingleLineMode)
        XCTAssertEqual(field.maximumNumberOfLines, 1)
        XCTAssertEqual(field.cell?.wraps, false)
        XCTAssertEqual(field.cell?.isScrollable, true)
        XCTAssertFalse(
            field.cell?.responds(to: NSSelectorFromString("completes")) ?? true,
            "NSTextFieldCell has no completes in the current SDK; NSComboBoxCell does"
        )
        XCTAssertFalse(field.isAutomaticTextCompletionEnabled)
        XCTAssertFalse(field.allowsCharacterPickerTouchBarItem)
        XCTAssertEqual(field.font, compactFont)
        XCTAssertEqual(field.font?.pointSize ?? 0, NSFont.systemFontSize(for: .regular), accuracy: 0.01)
        XCTAssertIdentical(field.target as AnyObject?, target)
        XCTAssertNotNil(field.action)
        XCTAssertEqual(field.toolTip, "Numeric value")
        XCTAssertEqual(field.intrinsicContentSize.height, field.cell?.cellSize.height ?? 0, accuracy: 0.5)
        XCTAssertEqual(field.contentHuggingPriority(for: .vertical), .required)
        XCTAssertEqual(field.contentHuggingPriority(for: .horizontal), .required)
        XCTAssertFalse(
            field.constraints.contains { constraint in
                constraint.firstAttribute == .height || constraint.secondAttribute == .height
            },
            "the primitive must use intrinsic height instead of a fixed height constraint"
        )
        XCTAssertEqual(
            field.constraints.first(where: { $0.firstAttribute == .width })?.constant,
            compactWidth
        )
        XCTAssertGreaterThanOrEqual(compactWidth, tenThousandWidth)
        XCTAssertGreaterThan(
            compactWidth,
            defaultValueWidth,
            "width must come from the amount template, not the initial 0.10 value"
        )

        let row = SettingsRowView(
            title: "Threshold",
            detail: "Keep the compact cell after SettingsRowView adjusts accessory hugging.",
            accessoryView: accessory
        )
        XCTAssertTrue(row.accessoryView === accessory)
        XCTAssertEqual(field.contentHuggingPriority(for: .vertical), .required)
        XCTAssertEqual(accessory.contentHuggingPriority(for: .vertical), .defaultHigh)
    }

    func testMenuAndMenuBarNumericFieldsShareCompactVisualContract() throws {
        let suiteName = "DashboardPreferencePagesTests.NumericFields.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        let compactFont = NSFont.monospacedDigitSystemFont(
            ofSize: NSFont.systemFontSize(for: .regular),
            weight: .regular
        )

        let menuPage = DashboardMenuPage()
        let menuView = menuPage.make(.init(
            preferences: preferences,
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        defer { menuPage.teardown() }

        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let menuBarPage = DashboardMenuBarPage()
        let menuBarView = menuBarPage.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        defer { menuBarPage.teardown() }

        let menuField = try XCTUnwrap(
            descendants(of: menuView)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey }
        )
        let menuBarField = try XCTUnwrap(
            descendants(of: menuBarView)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationFrameRateIdentifier }
        )
        let iconOffsetSummary = try XCTUnwrap(
            descendants(of: menuBarView)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconOffsetSummaryIdentifier }
        )

        let amountWidth = DashboardSettingsComponents.compactNumericWidth(
            for: menuField,
            capacityTemplate: DashboardSettingsComponents.amountCapacityTemplate
        )
        let frameRateWidth = DashboardSettingsComponents.compactNumericWidth(
            for: menuBarField,
            capacityTemplate: DashboardSettingsComponents.frameRateCapacityTemplate
        )
        let tenThousandWidth = DashboardSettingsComponents.compactNumericWidth(
            for: menuField,
            capacityTemplate: "10000.00"
        )
        XCTAssertEqual(menuField.controlSize, .regular)
        XCTAssertEqual(menuField.cell?.controlSize, .regular)
        XCTAssertEqual(menuField.controlSize, menuBarField.controlSize)
        XCTAssertEqual(menuBarField.cell?.controlSize, .regular)
        XCTAssertEqual(menuField.placeholderString, "0.10")
        XCTAssertEqual(
            menuBarField.placeholderString,
            String(MenuBarAnimationTiming.defaultFrameRate)
        )
        XCTAssertEqual(menuField.isBezeled, menuBarField.isBezeled)
        XCTAssertEqual(menuField.bezelStyle, menuBarField.bezelStyle)
        XCTAssertEqual(menuField.focusRingType, menuBarField.focusRingType)
        XCTAssertEqual(menuField.alignment, menuBarField.alignment)
        XCTAssertEqual(menuField.font, compactFont)
        XCTAssertEqual(menuField.font, menuBarField.font)
        XCTAssertEqual(menuField.intrinsicContentSize.height, menuBarField.intrinsicContentSize.height, accuracy: 0.5)
        XCTAssertEqual(menuField.cell?.wraps, false)
        XCTAssertEqual(menuField.cell?.isScrollable, true)
        XCTAssertEqual(menuBarField.cell?.wraps, false)
        XCTAssertEqual(menuBarField.cell?.isScrollable, true)
        XCTAssertTrue(menuField.superview is DashboardSettingsComponents.CompactNumericFieldAccessory)
        XCTAssertTrue(menuBarField.superview is DashboardSettingsComponents.CompactNumericFieldAccessory)
        let frameRateUnit = try XCTUnwrap(
            (menuBarField.superview as? NSStackView)?.arrangedSubviews
                .compactMap { $0 as? NSTextField }
                .first { $0 !== menuBarField }
        )
        XCTAssertEqual(
            frameRateUnit.font?.pointSize ?? 0,
            NSFont.systemFontSize(for: .regular),
            accuracy: 0.01
        )
        XCTAssertEqual(
            menuField.constraints.first(where: { $0.firstAttribute == .width })?.constant,
            amountWidth
        )
        XCTAssertEqual(
            menuBarField.constraints.first(where: { $0.firstAttribute == .width })?.constant,
            frameRateWidth
        )
        XCTAssertGreaterThanOrEqual(amountWidth, tenThousandWidth)
        XCTAssertEqual(menuField.contentHuggingPriority(for: .vertical), .required)
        XCTAssertEqual(menuBarField.contentHuggingPriority(for: .vertical), .required)

        let menuWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 1400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let menuBarWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 1400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        defer {
            menuWindow.orderOut(nil)
            menuBarWindow.orderOut(nil)
        }
        pinMenuPage(menuView, in: menuWindow, width: 720)
        pinMenuPage(menuBarView, in: menuBarWindow, width: 720)
        XCTAssertEqual(menuField.stringValue, "0.10")
        XCTAssertEqual(menuField.bounds.width, amountWidth, accuracy: 1)
        XCTAssertGreaterThanOrEqual(
            menuField.bounds.width,
            tenThousandWidth,
            "default 0.10 must not lock a width that clips 10000.00"
        )
        XCTAssertEqual(
            menuField.bounds.height,
            menuField.cell?.cellSize.height ?? 0,
            accuracy: 1,
            "threshold field must keep the regular rounded cell height, not the 62pt row"
        )
        XCTAssertLessThan(menuField.bounds.height, 62)
        XCTAssertEqual(menuBarField.bounds.width, frameRateWidth, accuracy: 1)
        XCTAssertEqual(
            menuBarField.bounds.height,
            menuBarField.cell?.cellSize.height ?? 0,
            accuracy: 1,
            "FPS field must keep the regular rounded cell height, not the 62pt row"
        )
        XCTAssertLessThan(menuBarField.bounds.height, 62)

        let widthBeforeTyping = menuField.bounds.width
        menuField.stringValue = "10000.00"
        pinMenuPage(menuView, in: menuWindow, width: 720)
        XCTAssertEqual(menuField.bounds.width, widthBeforeTyping, accuracy: 1)
        XCTAssertGreaterThanOrEqual(
            menuField.bounds.width,
            DashboardSettingsComponents.compactNumericWidth(
                for: menuField,
                capacityTemplate: "10000.00"
            )
        )
        XCTAssertEqual(menuField.cell?.isScrollable, true)
        XCTAssertEqual(menuField.cell?.wraps, false)
        menuPage.controlTextDidEndEditing(
            Notification(name: NSControl.textDidEndEditingNotification, object: menuField)
        )
        XCTAssertEqual(menuField.stringValue, "10000.00")
        pinMenuPage(menuView, in: menuWindow, width: 720)
        XCTAssertEqual(menuField.bounds.width, widthBeforeTyping, accuracy: 1)
        XCTAssertGreaterThanOrEqual(
            menuField.bounds.width,
            DashboardSettingsComponents.compactNumericWidth(
                for: menuField,
                capacityTemplate: menuField.stringValue
            ),
            "committed 10000.00 must remain fully visible and editable"
        )
        XCTAssertEqual(
            menuField.bounds.height,
            menuField.cell?.cellSize.height ?? 0,
            accuracy: 1
        )

        XCTAssertFalse(iconOffsetSummary.isBezeled)
        XCTAssertFalse(iconOffsetSummary.isEditable)
        XCTAssertFalse(iconOffsetSummary.drawsBackground)
    }

    func testNumericFieldsRejectCompletionAndCommitPartialThresholdOnEndEditing() throws {
        let suiteName = "DashboardPreferencePagesTests.NumericCompletion.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        var committedThresholds: [Double] = []

        let accessory = DashboardSettingsComponents.makeNumericTextField(
            identifier: "numericCompletion",
            value: "0.10",
            capacityTemplate: DashboardSettingsComponents.amountCapacityTemplate
        )
        let field = accessory.field
        XCTAssertFalse(
            field.cell?.responds(to: NSSelectorFromString("completes")) ?? true
        )
        XCTAssertFalse(field.isAutomaticTextCompletionEnabled)
        assertNumericFieldRejectsCompletion(field)

        let editor = NSTextView()
        editor.isAutomaticTextCompletionEnabled = true
        editor.isAutomaticQuoteSubstitutionEnabled = true
        editor.isAutomaticSpellingCorrectionEnabled = true
        editor.inlinePredictionType = .yes
        XCTAssertEqual(field.delegate?.control?(field, textShouldBeginEditing: editor), true)
        XCTAssertFalse(editor.isAutomaticTextCompletionEnabled)
        XCTAssertFalse(editor.isAutomaticQuoteSubstitutionEnabled)
        XCTAssertFalse(editor.isAutomaticSpellingCorrectionEnabled)
        XCTAssertEqual(editor.inlinePredictionType, .no)
        XCTAssertEqual(field.delegate?.control?(field, textShouldEndEditing: editor), true)
        XCTAssertTrue(editor.isAutomaticTextCompletionEnabled)
        XCTAssertTrue(editor.isAutomaticQuoteSubstitutionEnabled)
        XCTAssertTrue(editor.isAutomaticSpellingCorrectionEnabled)
        XCTAssertEqual(editor.inlinePredictionType, .yes)

        let menuPage = DashboardMenuPage()
        let menuView = menuPage.make(.init(
            preferences: preferences,
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { committedThresholds.append($0) }
        ))
        defer { menuPage.teardown() }

        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let menuBarPage = DashboardMenuBarPage()
        let menuBarView = menuBarPage.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        defer { menuBarPage.teardown() }

        let menuField = try XCTUnwrap(
            descendants(of: menuView)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey }
        )
        let menuBarField = try XCTUnwrap(
            descendants(of: menuBarView)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationFrameRateIdentifier }
        )

        XCTAssertEqual(menuField.controlSize, .regular)
        XCTAssertEqual(menuBarField.controlSize, .regular)
        XCTAssertFalse(menuField.isAutomaticTextCompletionEnabled)
        XCTAssertFalse(menuBarField.isAutomaticTextCompletionEnabled)
        assertNumericFieldRejectsCompletion(menuField)
        assertNumericFieldRejectsCompletion(menuBarField)

        menuField.stringValue = "10000.00"
        menuPage.controlTextDidEndEditing(
            Notification(name: NSControl.textDidEndEditingNotification, object: menuField)
        )
        XCTAssertEqual(menuField.stringValue, "10000.00")
        XCTAssertEqual(committedThresholds, [10000])

        menuField.stringValue = "0.1"
        menuField.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: menuField)
        )
        XCTAssertEqual(
            menuField.stringValue,
            "0.10",
            "Tab/end-editing must format the current value, not a previous record"
        )
        XCTAssertEqual(committedThresholds, [10000, 0.1])

        menuField.stringValue = "0.1"
        menuPage.controlTextDidEndEditing(
            Notification(name: NSControl.textDidEndEditingNotification, object: menuField)
        )
        XCTAssertEqual(menuField.stringValue, "0.10")
        XCTAssertEqual(committedThresholds, [10000, 0.1])

        XCTAssertTrue(
            menuBarField.delegate?.control?(
                menuBarField,
                textView: NSTextView(),
                doCommandBy: #selector(NSResponder.moveUp(_:))
            ) ?? false
        )
        XCTAssertEqual(menuBarField.integerValue, 25)
    }

    func testNumericFieldsCommitPlaceholderWhenClearedBeforeEndEditing() throws {
        let suiteName = "DashboardPreferencePagesTests.NumericPlaceholder.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        var committedThresholds: [Double] = []

        let menuPage = DashboardMenuPage()
        let menuView = menuPage.make(.init(
            preferences: preferences,
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { committedThresholds.append($0) }
        ))
        defer { menuPage.teardown() }

        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let menuBarPage = DashboardMenuBarPage()
        let menuBarView = menuBarPage.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        defer { menuBarPage.teardown() }

        let menuField = try XCTUnwrap(
            descendants(of: menuView)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey }
        )
        let menuBarField = try XCTUnwrap(
            descendants(of: menuBarView)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationFrameRateIdentifier }
        )

        XCTAssertEqual(menuField.placeholderString, "0.10")
        XCTAssertEqual(menuBarField.placeholderString, "24")
        XCTAssertFalse(menuField.isAutomaticTextCompletionEnabled)
        XCTAssertEqual(menuField.controlSize, .regular)

        menuField.stringValue = "123"
        menuField.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: menuField)
        )
        XCTAssertEqual(menuField.stringValue, "123.00")
        XCTAssertEqual(committedThresholds, [123])

        menuField.stringValue = "abc"
        menuField.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: menuField)
        )
        XCTAssertEqual(
            menuField.stringValue,
            "123.00",
            "invalid non-empty input must roll back to the last committed value, not the placeholder"
        )
        XCTAssertEqual(committedThresholds, [123])

        menuField.stringValue = ""
        menuField.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: menuField)
        )
        XCTAssertEqual(
            menuField.stringValue,
            "0.10",
            "clearing the field must accept the gray placeholder, not restore 123.00"
        )
        XCTAssertEqual(committedThresholds, [123, 0.10])

        menuBarField.stringValue = "15"
        menuBarField.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: menuBarField)
        )
        XCTAssertEqual(menuBarField.integerValue, 15)

        menuBarField.stringValue = ""
        menuBarField.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: menuBarField)
        )
        XCTAssertEqual(menuBarField.stringValue, "24")
        XCTAssertEqual(menuBarField.integerValue, 24)
    }

    func testRelayRoutesEachPreferenceActionOnce() {
        let relay = DashboardPreferencePageRelay()
        var calls: [(String, Bool)] = []
        relay.onToggle = { calls.append(($0, $1)) }

        let control = NSSwitch()
        control.identifier = NSUserInterfaceItemIdentifier("showMenuBarAmount")
        control.state = .off
        relay.toggle(control)

        XCTAssertEqual(calls.count, 1)
        XCTAssertEqual(calls.first?.0, "showMenuBarAmount")
        XCTAssertEqual(calls.first?.1, false)
    }

    func testRelayActionCanPersistThroughAppPreferences() {
        let suiteName = "DashboardPreferencePagesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        let relay = DashboardPreferencePageRelay()
        relay.onToggle = { identifier, enabled in
            if identifier == "showQuickSwitchMenu" {
                preferences.showQuickSwitchMenu = enabled
            }
        }
        relay.onInterval = { identifier, value in
            if identifier == "codexUsageRefreshInterval" {
                preferences.codexUsageRefreshInterval = value
            }
        }
        relay.onUpdateChannelChanged = { channel in
            preferences.updateChannel = channel
        }

        let toggle = NSSwitch()
        toggle.identifier = NSUserInterfaceItemIdentifier("showQuickSwitchMenu")
        toggle.state = .off
        relay.toggle(toggle)
        let interval = NSPopUpButton()
        interval.identifier = NSUserInterfaceItemIdentifier("codexUsageRefreshInterval")
        interval.addItem(withTitle: "5")
        interval.item(at: 0)?.representedObject = NSNumber(value: 5)
        interval.selectItem(at: 0)
        relay.interval(interval)

        let channel = NSPopUpButton()
        channel.identifier = NSUserInterfaceItemIdentifier(AppPreferences.updateChannelKey)
        channel.addItem(withTitle: "Stable")
        channel.item(at: 0)?.representedObject = UpdateChannel.stable.rawValue
        channel.addItem(withTitle: "Beta Test")
        channel.item(at: 1)?.representedObject = UpdateChannel.beta.rawValue
        channel.selectItem(at: 1)
        relay.updateChannel(channel)

        XCTAssertFalse(preferences.showQuickSwitchMenu)
        XCTAssertEqual(preferences.codexUsageRefreshInterval, 5)
        XCTAssertEqual(preferences.updateChannel, .beta)
    }

    func testLanguageChangeGateIgnoresNoOpAndStaleValuesDuringRebuild() {
        let gate = DashboardLanguageChangeGate()
        var persisted: [AppLanguage] = []

        XCTAssertTrue(
            DashboardLanguageChange.apply(
                .simplifiedChinese,
                currentlySelected: .spanish,
                gate: gate
            ) { persisted.append($0) }
        )
        XCTAssertEqual(persisted, [.simplifiedChinese])
        XCTAssertTrue(gate.isIgnoringCallbacks)

        XCTAssertFalse(
            DashboardLanguageChange.apply(
                .spanish,
                currentlySelected: .simplifiedChinese,
                gate: gate
            ) { persisted.append($0) }
        )
        XCTAssertFalse(
            DashboardLanguageChange.apply(
                .simplifiedChinese,
                currentlySelected: .simplifiedChinese,
                gate: gate
            ) { persisted.append($0) }
        )
        XCTAssertEqual(persisted, [.simplifiedChinese])

        gate.endIgnoringCallbacks()
        XCTAssertFalse(
            DashboardLanguageChange.apply(
                .simplifiedChinese,
                currentlySelected: .simplifiedChinese,
                gate: gate
            ) { persisted.append($0) }
        )
        XCTAssertTrue(
            DashboardLanguageChange.apply(
                .spanish,
                currentlySelected: .simplifiedChinese,
                gate: gate
            ) { persisted.append($0) }
        )
        XCTAssertEqual(persisted, [.simplifiedChinese, .spanish])
    }

    func testStaleLanguagePopupActionAfterSimplifiedChineseDoesNotPersistSpanish() {
        let previousLanguage = AppLanguage.selected
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 80))
        let window = NSWindow(
            contentRect: host.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = host
        let gate = DashboardLanguageChangeGate()
        var persisted: [AppLanguage] = []
        let relay = DashboardPreferencePageRelay()
        defer {
            DashboardSettingsComponents.disconnectPopUpButtonActions(in: host)
            relay.onLanguage = nil
            window.orderOut(nil)
            AppLanguage.selected = previousLanguage
        }
        AppLanguage.selected = .spanish
        relay.onLanguage = { language in
            let applied = DashboardLanguageChange.apply(
                language,
                currentlySelected: AppLanguage.selected,
                gate: gate
            ) { selected in
                AppLanguage.selected = selected
                persisted.append(selected)
            }
            if applied {
                gate.endIgnoringCallbacksAfterCurrentRunLoopTurns()
            }
        }

        let livePopup = languagePopUpButton(selected: .simplifiedChinese, relay: relay)
        host.addSubview(livePopup)
        relay.language(livePopup)
        XCTAssertEqual(AppLanguage.selected, .simplifiedChinese)
        XCTAssertEqual(persisted, [.simplifiedChinese])
        XCTAssertTrue(gate.isIgnoringCallbacks)

        let detachedStalePopup = languagePopUpButton(selected: .spanish, relay: relay)
        DashboardSettingsComponents.disconnectPopUpButtonActions(in: detachedStalePopup)
        relay.language(detachedStalePopup)
        XCTAssertEqual(AppLanguage.selected, .simplifiedChinese)
        XCTAssertEqual(persisted, [.simplifiedChinese])

        let attachedStalePopup = languagePopUpButton(selected: .spanish, relay: relay)
        host.addSubview(attachedStalePopup)
        relay.language(attachedStalePopup)
        XCTAssertEqual(AppLanguage.selected, .simplifiedChinese)
        XCTAssertEqual(persisted, [.simplifiedChinese])

        gate.endIgnoringCallbacks()
        XCTAssertFalse(gate.isIgnoringCallbacks)

        let explicitSpanish = languagePopUpButton(selected: .spanish, relay: relay)
        host.addSubview(explicitSpanish)
        relay.language(explicitSpanish)
        XCTAssertEqual(AppLanguage.selected, .spanish)
        XCTAssertEqual(persisted, [.simplifiedChinese, .spanish])
    }

    func testLanguageChangeGateEndsIgnoringAfterRunLoopTurns() {
        let gate = DashboardLanguageChangeGate()
        gate.beginIgnoringCallbacks()
        gate.endIgnoringCallbacksAfterCurrentRunLoopTurns()
        XCTAssertTrue(gate.isIgnoringCallbacks)

        let settled = expectation(description: "language rebuild gate settles")
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                XCTAssertFalse(gate.isIgnoringCallbacks)
                settled.fulfill()
            }
        }
        wait(for: [settled], timeout: 1)
    }

    func testLanguagePopupConstructionDoesNotFirePreviousLanguageAction() {
        final class ActionTarget: NSObject {
            var languages: [AppLanguage] = []

            @objc func languageChanged(_ sender: NSPopUpButton) {
                guard let rawValue = sender.selectedItem?.representedObject as? String,
                      let language = AppLanguage(rawValue: rawValue) else { return }
                languages.append(language)
            }
        }

        let target = ActionTarget()
        let popup = DashboardSettingsComponents.makePopUpButton(
            identifier: AppLanguage.preferenceKey,
            items: AppLanguage.allCases.map {
                DashboardSettingsComponents.PopUpItem(
                    title: $0.rawValue,
                    representedObject: $0.rawValue
                )
            },
            selectedIndex: AppLanguage.allCases.firstIndex(of: .simplifiedChinese),
            target: target,
            action: #selector(ActionTarget.languageChanged(_:))
        )
        defer {
            popup.target = nil
            popup.action = nil
        }

        XCTAssertEqual(popup.indexOfSelectedItem, AppLanguage.allCases.firstIndex(of: .simplifiedChinese))
        XCTAssertEqual(popup.selectedItem?.representedObject as? String, AppLanguage.simplifiedChinese.rawValue)
        XCTAssertTrue(target.languages.isEmpty)
        XCTAssertTrue(popup.target === target)
        XCTAssertEqual(popup.action, #selector(ActionTarget.languageChanged(_:)))
    }

    func testDetachedLanguagePopupCannotWriteSelectedLanguage() {
        var applied: [AppLanguage] = []
        let relay = DashboardPreferencePageRelay()
        relay.onLanguage = { applied.append($0) }

        let popup = languagePopUpButton(selected: .spanish, relay: relay)
        XCTAssertNil(popup.window)
        relay.language(popup)
        XCTAssertTrue(applied.isEmpty)
    }

    func testGeneralPageLanguagePopupIgnoresScrollWheel() throws {
        let previousLanguage = AppLanguage.selected
        let suiteName = "DashboardPreferencePagesTests.LanguageScroll.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        let relay = DashboardPreferencePageRelay()
        var applied: [AppLanguage] = []
        relay.onLanguage = { applied.append($0) }
        defer {
            relay.onLanguage = nil
            defaults.removePersistentDomain(forName: suiteName)
            AppLanguage.selected = previousLanguage
        }
        AppLanguage.selected = .simplifiedChinese
        let page = DashboardGeneralPage().make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: relay,
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))
        ))
        defer { DashboardSettingsComponents.disconnectPopUpButtonActions(in: page) }
        let popup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == AppLanguage.preferenceKey }
        )
        let languagePopup = try XCTUnwrap(popup as? DashboardSettingsPopUpButton)
        XCTAssertTrue(languagePopup.ignoresScrollWheel)
        XCTAssertEqual(languagePopup.indexOfSelectedItem, AppLanguage.allCases.firstIndex(of: .simplifiedChinese))

        languagePopup.scrollWheel(with: try makeScrollWheelEvent())
        XCTAssertEqual(languagePopup.indexOfSelectedItem, AppLanguage.allCases.firstIndex(of: .simplifiedChinese))
        XCTAssertTrue(applied.isEmpty)
    }

    func testGeneralPageConnectionRowGrowsWhenSummariesLengthen() throws {
        let suiteName = "DashboardPreferencePagesTests.ConnectionRowHeight.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let controller = DashboardGeneralPage()
        let page = controller.make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))
        ))
        let row = try XCTUnwrap(
            descendants(of: page).compactMap { $0 as? SettingsRowView }
                .first { $0.titleLabel.stringValue == tr(.keyDashboardGeneralAndRefreshPagesCcSwitch) }
        )
        row.frame = NSRect(x: 0, y: 0, width: 360, height: 200)
        row.layoutSubtreeIfNeeded()
        row.flushPendingWrappingHeightCommit()
        let shortHeight = row.hostedCardHeight()

        let longSummaries = CCSwitchConnectionSummaries(
            codex: CCSwitchConnectionSummary(
                mode: .aggregation,
                providerNames: ["OpenAI Official Long Provider Name", "Another Very Long Provider Name", "Third Long Provider"]
            ),
            claude: CCSwitchConnectionSummary(mode: .direct, providerNames: ["Claude Official Long Provider Name"]),
            grok: CCSwitchConnectionSummary(mode: .direct, providerNames: ["A Fairly Long Grok Provider Name"])
        )
        controller.refreshConnectionSummaries(longSummaries)
        row.layoutSubtreeIfNeeded()
        row.flushPendingWrappingHeightCommit()
        let tallHeight = row.hostedCardHeight()

        XCTAssertGreaterThan(tallHeight, shortHeight, "wrapping rows must grow after the detail text lengthens")
    }

    func testGeneralPageShowsAndRefreshesCCSwitchConnectionLines() throws {
        let suiteName = "DashboardPreferencePagesTests.ConnectionLines.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let mounted = CCSwitchConnectionSummaries(
            codex: CCSwitchConnectionSummary(mode: .aggregation, providerNames: ["OpenAI Official", "tokenshop", "DeepSeek", "Extra"]),
            claude: CCSwitchConnectionSummary(mode: .direct, providerNames: ["Claude Official"]),
            grok: CCSwitchConnectionSummary(mode: .direct, providerNames: ["tokenshop"])
        )
        let controller = DashboardGeneralPage()
        let page = controller.make(.init(
            preferences: AppPreferences(defaults: defaults),
            connectionSummaries: mounted,
            relay: DashboardPreferencePageRelay(),
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))
        ))
        let detailTexts = { self.descendants(of: page).compactMap { $0 as? NSTextField }.map(\.stringValue) }
        let mountedPlain = DashboardSettingsFormattedCopy.ccSwitchConnectionPlainText(mounted)
        XCTAssertTrue(detailTexts().contains(mountedPlain))
        XCTAssertTrue(mountedPlain.contains(DashboardSettingsFormattedCopy.ccSwitchConnectionModeName(.aggregation)))
        // Three agent lines, one per app, each led by an icon placeholder.
        XCTAssertEqual(mountedPlain.components(separatedBy: "\n").count, 3)
        XCTAssertTrue(mountedPlain.contains("OpenAI Official"))
        XCTAssertTrue(mountedPlain.contains("tokenshop"))
        XCTAssertFalse(mountedPlain.contains("DeepSeek"), "aggregation shows at most two provider names")
        XCTAssertFalse(mountedPlain.contains("Extra"), "aggregation shows at most two provider names")

        let attributed = DashboardSettingsFormattedCopy.ccSwitchConnectionDetail(mounted)
        XCTAssertEqual(attributed.string, mountedPlain)

        let refreshed = CCSwitchConnectionSummaries(
            codex: CCSwitchConnectionSummary(mode: .proxy, providerNames: ["tokenshop"]),
            claude: CCSwitchConnectionSummary(mode: .unknown, providerNames: []),
            grok: CCSwitchConnectionSummary(mode: .direct, providerNames: ["tokenshop"])
        )
        controller.refreshConnectionSummaries(refreshed)
        XCTAssertTrue(detailTexts().contains(DashboardSettingsFormattedCopy.ccSwitchConnectionPlainText(refreshed)))
        XCTAssertFalse(detailTexts().contains { $0 == mountedPlain })
    }

    func testLaunchAtLoginGeneralRowReflectsStatesAndRoutesToggle() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.LaunchAtLogin.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let relay = DashboardPreferencePageRelay()
        var launchAtLoginRequests: [Bool] = []
        relay.onLaunchAtLogin = { launchAtLoginRequests.append($0) }
        let controller = DashboardGeneralPage()
        let page = controller.make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: relay,
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6"))),
            launchAtLoginState: LaunchAtLoginState(status: .notRegistered)
        ))

        let launchSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == LaunchAtLoginController.toggleIdentifier }
        )
        let launchAtLoginRow = try XCTUnwrap(SettingsRowView.enclosing(launchSwitch))
        let launchAtLoginButtons = {
            self.descendants(of: launchAtLoginRow).compactMap { $0 as? NSButton }
        }
        let labels = descendants(of: page).compactMap { $0 as? NSTextField }
        XCTAssertEqual(launchSwitch.state, .off)
        XCTAssertTrue(launchSwitch.isEnabled)
        XCTAssertTrue(launchAtLoginButtons().isEmpty)
        XCTAssertTrue(labels.contains { $0.stringValue == "Open at Login" })
        XCTAssertTrue(labels.contains {
            $0.stringValue == "Automatically start BalanceBar after you log in to your Mac"
        })

        launchSwitch.state = .on
        relay.launchAtLogin(launchSwitch)
        XCTAssertEqual(launchAtLoginRequests, [true])

        controller.refreshLaunchAtLogin(LaunchAtLoginState(status: .requiresApproval))
        XCTAssertEqual(launchSwitch.state, .on)
        XCTAssertTrue(launchSwitch.isEnabled)
        XCTAssertTrue(launchAtLoginButtons().isEmpty)
        // The system running the tests decides these names.
        let systemPath = "System Settings > \(SystemSettingsWording.current.name(.general)) > \(SystemSettingsWording.current.name(.loginItems))"
        XCTAssertTrue(labels.contains {
            $0.stringValue == "Allow BalanceBar in \(systemPath)"
        })

        controller.refreshLaunchAtLogin(
            LaunchAtLoginState(status: .notRegistered, notice: .operationFailed)
        )
        XCTAssertEqual(launchSwitch.state, .off)
        XCTAssertTrue(launchSwitch.isEnabled)
        XCTAssertTrue(launchAtLoginButtons().isEmpty)
        XCTAssertTrue(labels.contains {
            $0.stringValue == "Couldn't update Open at Login. Check \(systemPath) and try again."
        })

        controller.refreshLaunchAtLogin(LaunchAtLoginState(status: .unknown))
        XCTAssertEqual(launchSwitch.state, .off)
        XCTAssertTrue(launchSwitch.isEnabled)
        XCTAssertTrue(launchAtLoginButtons().isEmpty)
        XCTAssertTrue(labels.contains {
            $0.stringValue == "Can't read the login item status"
        })

        controller.refreshLaunchAtLogin(LaunchAtLoginState(status: .notFound))
        XCTAssertEqual(launchSwitch.state, .off)
        XCTAssertTrue(launchSwitch.isEnabled)
        XCTAssertTrue(launchAtLoginButtons().isEmpty)
        XCTAssertTrue(labels.contains {
            $0.stringValue == "Automatically start BalanceBar after you log in to your Mac"
        })
        controller.refreshLaunchAtLogin(LaunchAtLoginState(status: .enabled))
        XCTAssertEqual(launchSwitch.state, .on)
        XCTAssertTrue(launchSwitch.isEnabled)
        XCTAssertTrue(launchAtLoginButtons().isEmpty)
        XCTAssertTrue(labels.contains {
            $0.stringValue == "Automatically start BalanceBar after you log in to your Mac"
        })
        launchSwitch.state = .on
        relay.launchAtLogin(launchSwitch)
        XCTAssertEqual(launchAtLoginRequests, [true, true])
    }

    func testStartupSectionKeepsLaunchRowsIndependentAndRoutesSilentLaunchPreference() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.StartupRows.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        for mask in 0..<8 {
            let loginEnabled = mask & 1 != 0
            let silentEnabled = mask & 2 != 0
            let chatGPTEnabled = mask & 4 != 0
            preferences.silentLaunch = silentEnabled

            let page = DashboardGeneralPage().make(.init(
                preferences: preferences,
                relay: DashboardPreferencePageRelay(),
                updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6"))),
                launchAtLoginState: LaunchAtLoginState(
                    status: loginEnabled ? .enabled : .notRegistered
                ),
                launchWithChatGPTState: LaunchWithChatGPTState(
                    status: chatGPTEnabled ? .enabled : .notRegistered
                )
            ))
            let switches = descendants(of: page).compactMap { $0 as? NSSwitch }
            for identifier in [
                LaunchAtLoginController.toggleIdentifier,
                AppPreferences.silentLaunchKey,
                LaunchWithChatGPTController.toggleIdentifier
            ] {
                let matchingSwitches = switches.filter {
                    $0.identifier?.rawValue == identifier
                }
                XCTAssertEqual(matchingSwitches.count, 1)
                guard let matchingSwitch = matchingSwitches.first else { continue }
                XCTAssertFalse(matchingSwitch.isHidden)
                XCTAssertTrue(matchingSwitch.isEnabled)
            }
        }
        preferences.silentLaunch = false
        let relay = DashboardPreferencePageRelay()
        var genericToggleRequests: [(String, Bool)] = []
        var chatGPTRequests: [Bool] = []
        relay.onToggle = { genericToggleRequests.append(($0, $1)) }
        relay.onLaunchWithChatGPT = { chatGPTRequests.append($0) }
        let page = DashboardGeneralPage().make(.init(
            preferences: preferences,
            relay: relay,
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6"))),
            launchAtLoginState: LaunchAtLoginState(status: .enabled),
            launchWithChatGPTState: LaunchWithChatGPTState(status: .requiresApproval)
        ))

        let switches = descendants(of: page).compactMap { $0 as? NSSwitch }
        let launchAtLoginSwitch = try XCTUnwrap(
            switches.first { $0.identifier?.rawValue == LaunchAtLoginController.toggleIdentifier }
        )
        let silentLaunchSwitch = try XCTUnwrap(
            switches.first { $0.identifier?.rawValue == AppPreferences.silentLaunchKey }
        )
        XCTAssertNotNil(SettingsRowView.enclosing(silentLaunchSwitch))
        let launchWithChatGPTSwitch = try XCTUnwrap(
            switches.first { $0.identifier?.rawValue == LaunchWithChatGPTController.toggleIdentifier }
        )
        let launchAtLoginRow = try XCTUnwrap(SettingsRowView.enclosing(launchAtLoginSwitch))
        XCTAssertTrue(
            descendants(of: launchAtLoginRow).compactMap { $0 as? NSButton }.isEmpty
        )
        let launchWithChatGPTControls = try XCTUnwrap(launchWithChatGPTSwitch.superview)
        let launchWithChatGPTRow = try XCTUnwrap(SettingsRowView.enclosing(launchWithChatGPTControls))
        let launchWithChatGPTOpenSettingsButton = try XCTUnwrap(
            descendants(of: launchWithChatGPTRow)
                .compactMap { $0 as? NSButton }
                .first { $0.title == tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginOpenSettings) }
        )
        XCTAssertEqual(launchAtLoginSwitch.state, .on)
        XCTAssertEqual(silentLaunchSwitch.state, .off)
        XCTAssertEqual(launchWithChatGPTSwitch.state, .on)
        XCTAssertTrue(launchAtLoginSwitch.isEnabled)
        XCTAssertTrue(silentLaunchSwitch.isEnabled)
        XCTAssertTrue(launchWithChatGPTSwitch.isEnabled)
        XCTAssertFalse(launchWithChatGPTOpenSettingsButton.isHidden)

        let labels = descendants(of: page).compactMap { $0 as? NSTextField }.map(\.stringValue)
        let sectionTitles = [
            tr(.keyDashboardGeneralDataSources),
            tr(.keyDashboardGeneralAndRefreshPagesRefresh),
            tr(.keyDashboardGeneralAndRefreshPagesStartup),
            tr(.keyDashboardGeneralAndRefreshPagesApplication)
        ]
        let sectionIndexes = try sectionTitles.map { title in
            try XCTUnwrap(labels.firstIndex(of: title), "Missing settings section title: \(title)")
        }
        XCTAssertEqual(sectionIndexes, sectionIndexes.sorted())
        XCTAssertTrue(labels.contains(tr(.keyDashboardGeneralAndRefreshPagesSilentLaunch)))
        XCTAssertTrue(labels.contains(tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPT)))
        XCTAssertTrue(labels.contains(tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTRequiresApproval, arguments: [
            SystemSettingsWording.current.name(.general), SystemSettingsWording.current.name(.loginItems),
            SystemSettingsWording.current.name(.backgroundAppActivity)
        ])))

        silentLaunchSwitch.state = .on
        relay.toggle(silentLaunchSwitch)
        XCTAssertEqual(genericToggleRequests.count, 1)
        XCTAssertEqual(genericToggleRequests.first?.0, AppPreferences.silentLaunchKey)
        XCTAssertEqual(genericToggleRequests.first?.1, true)
        preferences.silentLaunch = genericToggleRequests[0].1
        XCTAssertTrue(preferences.silentLaunch)

        launchWithChatGPTSwitch.state = .off
        relay.launchWithChatGPT(launchWithChatGPTSwitch)
        XCTAssertEqual(chatGPTRequests, [false])
    }

    func testLaunchAtLoginRowKeepsLongLocalizedTextAndControlSeparatedAcrossWidths() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        for language in TestMatrix.representativeLanguages {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.LaunchAtLoginLayout.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let controller = DashboardGeneralPage()
            let page = controller.make(.init(
                preferences: AppPreferences(defaults: defaults),
                relay: DashboardPreferencePageRelay(),
                updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6"))),
                launchAtLoginState: LaunchAtLoginState(status: .notRegistered)
            ))
            let launchSwitch = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSSwitch }
                    .first { $0.identifier?.rawValue == LaunchAtLoginController.toggleIdentifier }
            )
            let row = try XCTUnwrap(SettingsRowView.enclosing(launchSwitch))
            let labels = row.labelsStack
            let subtitle = row.detailLabel
            XCTAssertEqual(
                subtitle.stringValue,
                tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginDescription)
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 880, height: 760),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 880, height: 760))
            window.contentView = host
            host.addSubview(page)
            defer {
                window.contentView = nil
                window.orderOut(nil)
            }

            for width in [880.0, 320.0] {
                host.setFrameSize(NSSize(width: width, height: 760))
                page.setFrameSize(host.bounds.size)
                window.layoutIfNeeded()
                page.layoutSubtreeIfNeeded()

                let labelsFrame = labels.convert(labels.bounds, to: row)
                let controlFrame = launchSwitch.convert(launchSwitch.bounds, to: row)
                XCTAssertTrue(
                    row.bounds.insetBy(dx: 0, dy: -0.5).contains(labelsFrame),
                    "localized labels stay inside the row for \(language) at \(width)"
                )
                XCTAssertTrue(
                    row.bounds.insetBy(dx: 0, dy: -0.5).contains(controlFrame),
                    "launch switch stays inside the row for \(language) at \(width)"
                )
                XCTAssertFalse(
                    labelsFrame.intersects(controlFrame),
                    "localized labels do not overlap launch switch for \(language) at \(width)"
                )
                XCTAssertGreaterThanOrEqual(
                    row.frame.height,
                    DashboardSettingsComponents.standardRowHeight,
                    "launch row preserves its minimum height for \(language) at \(width)"
                )

                controller.refreshLaunchAtLogin(LaunchAtLoginState(status: .requiresApproval))
                window.layoutIfNeeded()
                page.layoutSubtreeIfNeeded()
                let refreshedLabelsFrame = labels.convert(labels.bounds, to: row)
                let switchFrame = launchSwitch.convert(launchSwitch.bounds, to: row)
                XCTAssertTrue(
                    row.bounds.insetBy(dx: 0, dy: -0.5).contains(switchFrame),
                    "approval switch stays inside the row for \(language) at \(width)"
                )
                XCTAssertFalse(
                    refreshedLabelsFrame.intersects(switchFrame),
                    "approval switch does not overlap labels for \(language) at \(width)"
                )
                XCTAssertEqual(
                    switchFrame.maxX,
                    row.bounds.maxX - 20,
                    accuracy: 0.5,
                    "launch switch remains trailing-aligned for \(language) at \(width)"
                )
            }
        }
    }

    func testClaudeSourcesFootnoteSummaryLineJoinsLinkPerScript() {
        let chinese = DashboardGeneralPage.claudeSourcesFootnoteSummaryLine("只是更新时机不同。", expanded: false)
        XCTAssertFalse(chinese.text.contains("。 "), "a CJK full stop needs no extra space")
        XCTAssertTrue(chinese.text.hasSuffix(chinese.link))
        let latin = DashboardGeneralPage.claudeSourcesFootnoteSummaryLine("They differ.", expanded: true)
        XCTAssertEqual(latin.text, "They differ. \(latin.link)")
    }

    /// Copy is compared against the localized helpers, not literals: this suite's shared
    /// language state is not stable across tests.
    func testClaudeSourcesFootnoteShowsSummaryAndTogglesIntervalAwareDetail() throws {
        let suite = "SourcesFootnote.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.claudeCalibrationInterval = 300
        let generalPage = DashboardGeneralPage()
        _ = generalPage.make(.init(preferences: preferences, relay: DashboardPreferencePageRelay(),
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))))
        let section = try XCTUnwrap(generalPage.claudeSourcesSection)
        let summary = try XCTUnwrap(section.footnoteLabel)
        let detail = try XCTUnwrap(section.footnoteDetailLabel)

        func expected(_ interval: TimeInterval, expanded: Bool) -> (summary: String, detail: String) {
            let parts = DashboardGeneralPage.claudeSourcesFootnoteParts(calibrationInterval: interval)
            return (DashboardGeneralPage.claudeSourcesFootnoteSummaryLine(parts.summary, expanded: expanded).text,
                    parts.detail)
        }

        XCTAssertEqual(summary.stringValue, expected(300, expanded: false).summary)
        XCTAssertEqual(detail.stringValue, expected(300, expanded: false).detail)
        XCTAssertTrue(detail.isHidden, "the comparison starts collapsed")
        XCTAssertFalse(detail.stringValue.contains("\n\n"), "paragraphs use spacing, not blank lines")
        XCTAssertEqual(detail.stringValue.components(separatedBy: "\n").count, 2)

        generalPage.toggleClaudeSourcesFootnoteForTesting()
        XCTAssertTrue(section.isFootnoteDetailExpanded)
        XCTAssertFalse(detail.isHidden)
        XCTAssertEqual(summary.stringValue, expected(300, expanded: true).summary)

        generalPage.refreshClaudeSourcesFootnote(calibrationInterval: 900)
        XCTAssertEqual(detail.stringValue, expected(900, expanded: true).detail)
        XCTAssertEqual(detail.stringValue.components(separatedBy: "15").count - 1, 2)
        XCTAssertEqual(summary.stringValue, expected(900, expanded: true).summary,
                       "an interval change keeps the open state")

        generalPage.toggleClaudeSourcesFootnoteForTesting()
        XCTAssertFalse(section.isFootnoteDetailExpanded)
        XCTAssertEqual(summary.stringValue, expected(900, expanded: false).summary)
    }

    /// The pointing hand and the click belong to the trailing link words, not to the whole
    /// summary label or the blank space beside it.
    func testClaudeSourcesFootnoteLinkHitAreaCoversOnlyTheLinkWords() throws {
        // Narrow widths wrap the summary onto two or more lines; the hit area must still
        // hug the link words instead of spanning whole lines.
        for width: CGFloat in [1000, 600, 550, 480, 380] {
            let suite = "SourcesFootnoteHit.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let generalPage = DashboardGeneralPage()
            let page = generalPage.make(.init(preferences: AppPreferences(defaults: defaults),
                relay: DashboardPreferencePageRelay(),
                updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 3000),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            defer { window.orderOut(nil) }
            page.translatesAutoresizingMaskIntoConstraints = false
            let host = NSView()
            window.contentView = host
            host.addSubview(page)
            NSLayoutConstraint.activate([
                page.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                page.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                page.topAnchor.constraint(equalTo: host.topAnchor)
            ])
            window.layoutIfNeeded()
            let label = try XCTUnwrap(generalPage.claudeSourcesSection?.footnoteLabel)
            let link = try XCTUnwrap(generalPage.claudeSourcesFootnoteLinkForTesting)
            XCTAssertEqual(link.accessibilityRole(), .link)
            let rects = link.linkHitRects
            let context = "width \(width), label \(label.bounds)"

            XCTAssertFalse(rects.isEmpty, context)
            let lineHeight = try XCTUnwrap(label.font).boundingRectForFont.height
            for rect in rects {
                XCTAssertLessThanOrEqual(rect.height, lineHeight + 8, "one box per line, \(context)")
            }
            let linkArea = rects.reduce(0) { $0 + $1.width * $1.height }
            XCTAssertLessThan(linkArea, label.bounds.width * label.bounds.height * 0.3,
                              "only the link words, not the sentence, \(context)")
            // The summary sentence opens the label, so its first words are never the link.
            let firstLineY = label.isFlipped ? label.bounds.minY + lineHeight / 2 : label.bounds.maxY - lineHeight / 2
            let sentenceStart = NSPoint(x: label.bounds.minX + 6, y: firstLineY)
            XCTAssertFalse(rects.contains { $0.contains(sentenceStart) }, context)
        }
    }

    func testClaudeSourcesFootnoteSpringsOpenAndShutAndLandsOnTheInstantLayout() throws {
        let suite = "SourcesFootnoteSpring.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let generalPage = DashboardGeneralPage()
        let page = generalPage.make(.init(preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 3000),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        defer { window.orderOut(nil) }
        page.translatesAutoresizingMaskIntoConstraints = false
        let host = NSView()
        window.contentView = host
        host.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            page.topAnchor.constraint(equalTo: host.topAnchor)
        ])
        window.orderFront(nil)
        window.layoutIfNeeded()
        let section = try XCTUnwrap(generalPage.claudeSourcesSection)
        let detail = try XCTUnwrap(section.footnoteDetailLabel)
        let collapsed = section.frame.height
        section.setFootnoteDetailExpanded(true, animated: false)
        window.layoutIfNeeded()
        let expanded = section.frame.height
        section.setFootnoteDetailExpanded(false, animated: false)
        window.layoutIfNeeded()
        XCTAssertEqual(section.frame.height, collapsed, accuracy: 0.5)
        XCTAssertGreaterThan(expanded, collapsed + 20)

        func settle() {
            let deadline = Date().addingTimeInterval(2)
            while section.isFootnoteDetailAnimatingForTesting, Date() < deadline {
                RunLoop.current.run(until: Date().addingTimeInterval(0.02))
            }
        }
        section.setFootnoteDetailExpanded(true, animated: true, reduceMotion: false)
        XCTAssertTrue(section.isFootnoteDetailAnimatingForTesting)
        XCTAssertFalse(detail.isHidden, "the text shows while the space opens")
        RunLoop.current.run(until: Date().addingTimeInterval(0.08))
        if section.isFootnoteDetailAnimatingForTesting {
            XCTAssertLessThan(section.frame.height, expanded + 8, "only a slight overshoot")
        }
        settle()
        XCTAssertFalse(section.isFootnoteDetailAnimatingForTesting)
        XCTAssertEqual(section.frame.height, expanded, accuracy: 0.5)
        XCTAssertEqual(detail.alphaValue, 1)
        XCTAssertTrue(detail.contentFilters.isEmpty, "no blur left once open")

        section.setFootnoteDetailExpanded(false, animated: true, reduceMotion: false)
        // Reversing mid-flight is fine and still lands where it should.
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        section.setFootnoteDetailExpanded(true, animated: true, reduceMotion: false)
        section.setFootnoteDetailExpanded(false, animated: true, reduceMotion: false)
        settle()
        XCTAssertEqual(section.frame.height, collapsed, accuracy: 0.5)
        XCTAssertTrue(detail.isHidden)
        XCTAssertEqual(detail.alphaValue, 1)
    }

    func testClaudeSourcesFootnoteStartsExpandedInSearchProjection() throws {
        let suite = "SourcesFootnoteSearch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let generalPage = DashboardGeneralPage(expandsClaudeSourcesFootnote: true)
        _ = generalPage.make(.init(preferences: AppPreferences(defaults: defaults), relay: DashboardPreferencePageRelay(),
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))))
        let section = try XCTUnwrap(generalPage.claudeSourcesSection)
        XCTAssertTrue(section.isFootnoteDetailExpanded)
        XCTAssertEqual(section.footnoteDetailLabel?.isHidden, false)
    }

    func testCalibrationRowDimsAndLinksToAllowlistWhileOfficialRequestsAreOff() throws {
        let suite = "CalibrationOff.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let relay = DashboardPreferencePageRelay()
        var opened = 0
        relay.onOpenEgressGuardSettings = { opened += 1 }
        let generalPage = DashboardGeneralPage()
        _ = generalPage.make(.init(preferences: preferences, relay: relay,
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))))
        let row = try XCTUnwrap(generalPage.claudeCalibrationRow)
        let popup = try XCTUnwrap(generalPage.claudeCalibrationPopup)

        XCTAssertFalse(popup.isEnabled)
        XCTAssertEqual(row.titleLabel.textColor, .disabledControlTextColor)
        let link = try XCTUnwrap(generalPage.claudeCalibrationLinkForTesting)
        XCTAssertTrue(link.hasLink)
        XCTAssertEqual(link.accessibilityRole(), .link)
        XCTAssertTrue(link.isAccessibilityElement())
        XCTAssertTrue(link.accessibilityPerformPress())
        XCTAssertEqual(opened, 1, "the link opens the IP allowlist settings")

        preferences.claudeEgressGuardEnabled = true
        generalPage.refreshClaudeOfficialEnabled(true)
        XCTAssertTrue(popup.isEnabled)
        XCTAssertEqual(row.titleLabel.textColor, .labelColor)
        XCTAssertEqual(row.detailLabel.stringValue, tr(.keyClaudeQuotaCalibrationDetail) + "\n"
            + RealtimeBoostSettingsRows.dotPrefix + DashboardGeneralPage.claudeLoginLine(.unknown).text)
        XCTAssertFalse(link.hasLink)
        XCTAssertEqual(link.accessibilityRole(), .staticText)
        XCTAssertFalse(link.accessibilityPerformPress())
    }

    func testClaudeTokenRefreshRowDimmingAndStatusCopy() throws {
        let suite = "TokenRefreshRow.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let relay = DashboardPreferencePageRelay()
        var opened = 0
        relay.onOpenEgressGuardSettings = { opened += 1 }
        let page = DashboardGeneralPage()
        _ = page.make(.init(preferences: preferences, relay: relay,
                            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))))
        let row = try XCTUnwrap(page.claudeTokenRefreshRow)
        let toggle = try XCTUnwrap(page.claudeTokenRefreshSwitch)
        let label = try XCTUnwrap(row.detailLabel as? InlineRangeLinkTextField)
        XCTAssertTrue(row.titleAccessory is AgentIconStripView, "the icon has no audience tag")
        XCTAssertEqual(row.titleAccessory?.intrinsicContentSize.height, 14)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let next = now.addingTimeInterval(1800)
        func time(_ date: Date) -> String {
            OfficialQuotaResetFormatter.bankedResetString(for: date, relativeTo: now,
                timeZone: .autoupdatingCurrent, includeExpired: true) ?? ""
        }
        let on = tr(.keyClaudeTokenRefreshStatusOn)
        let matrix: [(Bool, ClaudeTokenRefreshModAvailability, Bool, Bool, ClaudeTokenRefreshState, [String], NSColor?)] = [
            (false, .available, true, true, .paused, [], nil),
            (true, .detecting, true, true, .paused, [tr(.keyClaudeTokenRefreshModDetecting)], .tertiaryLabelColor),
            (true, .unavailable, true, true, .paused, [tr(.keyClaudeTokenRefreshModRequired)], .tertiaryLabelColor),
            (true, .unknown, true, true, .paused, [tr(.keyClaudeTokenRefreshModUnknown)], .tertiaryLabelColor),
            (true, .available, false, true, .idle, [tr(.keyClaudeTokenRefreshStatusOff)], .tertiaryLabelColor),
            (true, .available, true, false, .idle, [tr(.keyClaudeTokenRefreshStatusInactive), tr(.keyClaudeTokenRefreshReasonNoTargets)], .systemOrange),
            (true, .available, true, true, .idle, [on, tr(.keyClaudeTokenRefreshStatusArmed)], .systemGreen),
            (true, .available, true, true, .running, [on, tr(.keyClaudeTokenRefreshStatusRunning)], .tertiaryLabelColor),
            (true, .available, true, true, .succeeded(at: now), [on, tr(.keyClaudeTokenRefreshStatusSucceeded, arguments: [time(now)])], .systemGreen),
            (true, .available, true, true, .failed(.egress(.mismatch), nextTryAt: next),
             [tr(.keyClaudeTokenRefreshStatusFailed), tr(.keyClaudeTokenRefreshReasonMismatch),
              tr(.keyClaudeTokenRefreshStatusNextTry, arguments: [time(next)])], .systemOrange),
            (true, .available, true, true, .paused, [tr(.keyClaudeTokenRefreshStatusPaused), tr(.keyClaudeTokenRefreshReasonLoginInvalid)], .systemOrange),
        ]
        for (guardOn, mod, enabled, hasIPs, state, parts, color) in matrix {
            page.refreshClaudeTokenAutoRefresh(DashboardGeneralPage.claudeTokenRefreshPresentation(
                enabled: enabled, guardEnabled: guardOn, allowedIPs: hasIPs ? ["203.0.113.20"] : [], mod: mod, state: state, now: now))
            XCTAssertEqual(toggle.isEnabled, guardOn && mod == .available)
            XCTAssertEqual(toggle.state, enabled ? .on : .off)
            XCTAssertEqual(label.hasLink, !guardOn)
            let dot = (label.stringValue as NSString).range(of: "●")
            if let color {
                XCTAssertEqual(label.stringValue, tr(.keyClaudeTokenRefreshDetail) + "\n"
                    + RealtimeBoostSettingsRows.dotPrefix + parts.joined(separator: " · "))
                XCTAssertNotEqual(dot.location, NSNotFound)
                if dot.location != NSNotFound {
                    XCTAssertEqual(label.attributedStringValue.attribute(.foregroundColor, at: dot.location, effectiveRange: nil) as? NSColor, color)
                }
            } else {
                XCTAssertTrue(label.stringValue.hasPrefix(tr(.keyClaudeTokenRefreshOffDetail)))
                XCTAssertEqual(dot.location, NSNotFound)
                XCTAssertTrue(label.accessibilityPerformPress())
            }
        }
        XCTAssertEqual(opened, 1)
    }

    func testClaudeTokenRefreshShowsCurrentConflictWithoutStaleErrorsOrDisabledReads() {
        let variable = "CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"
        let on = tr(.keyClaudeTokenRefreshStatusOn)
        let armed = "\(on) · \(tr(.keyClaudeTokenRefreshStatusArmed))"
        let conflict = "\(on) · \(tr(.keyClaudeTokenRefreshReasonSettingsEnv, arguments: [variable]))"
        let now = Date()
        let ips = ["203.0.113.20"]
        let paused = [tr(.keyClaudeTokenRefreshStatusPaused), tr(.keyClaudeTokenRefreshReasonLoginInvalid)].joined(separator: " · ")
        let running = "\(on) · \(tr(.keyClaudeTokenRefreshStatusRunning))"
        let cases: [(ClaudeTokenRefreshState, String?, DashboardGeneralPage.ClaudeLoginLine.Tone, String)] = [
            (.idle, variable, .warning, conflict),
            (.succeeded(at: now), variable, .warning, conflict),
            (.failed(.egress(.mismatch), nextTryAt: nil), variable, .warning, conflict),
            (.failed(.settingsEnv(variable: variable), nextTryAt: nil), nil, .good, armed),
            (.paused, variable, .warning, paused),
            (.running, variable, .neutral, running),
        ]
        for (state, settingsConflict, tone, text) in cases {
            let row = DashboardGeneralPage.claudeTokenRefreshPresentation(enabled: true, guardEnabled: true,
                allowedIPs: ips, mod: .available, state: state, settingsConflict: settingsConflict)
            XCTAssertEqual(row.statusLine, .init(tone: tone, text: text))
        }
        func unexpectedRead() -> String? {
            XCTFail("Do not read settings without all dependencies")
            return variable
        }
        for (enabled, guardEnabled, allowedIPs, mod) in [(false, true, ips, ClaudeTokenRefreshModAvailability.available),
            (true, false, ips, .available), (true, true, [], .available), (true, true, ips, .unavailable)] {
            let row = DashboardGeneralPage.claudeTokenRefreshPresentation(enabled: enabled, guardEnabled: guardEnabled,
                allowedIPs: allowedIPs, mod: mod, state: .idle, settingsConflict: unexpectedRead())
            if !enabled { XCTAssertEqual(row.statusLine, .init(tone: .neutral, text: tr(.keyClaudeTokenRefreshStatusOff))) }
        }
    }

    func testClaudeTokenRefreshProxyWarningPriorityAndRecovery() {
        let on = tr(.keyClaudeTokenRefreshStatusOn)
        let variable = "CLAUDE_CONFIG_DIR"
        let cases: [(ClaudeTokenRefreshState, String?, Bool, DashboardGeneralPage.ClaudeLoginLine.Tone, [String])] = [
            (.idle, nil, true, .warning, [on, tr(.keyClaudeTokenRefreshReasonRouteUnsupported)]),
            (.failed(.routeUnsupported, nextTryAt: nil), nil, false, .good, [on, tr(.keyClaudeTokenRefreshStatusArmed)]),
            (.paused, nil, true, .warning, [tr(.keyClaudeTokenRefreshStatusPaused), tr(.keyClaudeTokenRefreshReasonLoginInvalid)]),
            (.running, nil, true, .neutral, [on, tr(.keyClaudeTokenRefreshStatusRunning)]),
            (.idle, variable, true, .warning, [on, tr(.keyClaudeTokenRefreshReasonSettingsEnv, arguments: [variable])]),
        ]
        for (state, conflict, proxyWarning, tone, parts) in cases {
            let row = DashboardGeneralPage.claudeTokenRefreshPresentation(enabled: true, guardEnabled: true,
                allowedIPs: ["203.0.113.21"], mod: .available, state: state, settingsConflict: conflict,
                routeUnsupported: proxyWarning)
            XCTAssertEqual(row.statusLine, .init(tone: tone, text: parts.joined(separator: " · ")))
        }
        func unexpectedRead() -> Bool { XCTFail("Proxy settings should not be read"); return true }
        for (enabled, allowlist, ips, mod) in [(false, true, ["203.0.113.21"], ClaudeTokenRefreshModAvailability.available),
            (true, false, ["203.0.113.21"], .available), (true, true, [], .available), (true, true, ["203.0.113.21"], .unavailable)] {
            _ = DashboardGeneralPage.claudeTokenRefreshPresentation(enabled: enabled, guardEnabled: allowlist,
                allowedIPs: ips, mod: mod, state: .idle, routeUnsupported: unexpectedRead())
        }
    }

    func testClaudeTokenRefreshToggleRequiresAllowlistAndExplicitConfirmation() throws {
        let suite = "TokenRefreshConfirm.\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.claudeEgressGuardEnabled = true
        let page = DashboardGeneralPage()
        let relay = DashboardPreferencePageRelay()
        var opens = 0
        relay.onOpenEgressGuardSettings = { opens += 1 }
        var saved: [Bool] = []
        var canSave = true
        var shown: [NSAlert] = []
        var pending: [() -> Void] = []
        var respond: ((NSApplication.ModalResponse) -> Void)?
        page.scheduleTokenRefreshConfirmation = { delay, work in
            XCTAssertEqual(delay, DashboardSettingsComponents.switchAnimationDuration)
            pending.append(work)
        }
        page.presentTokenRefreshAlert = { alert, _, completion in shown.append(alert); respond = completion }
        func display(_ enabled: Bool, mod: ClaudeTokenRefreshModAvailability = .available) -> ClaudeTokenRefreshPresentation {
            DashboardGeneralPage.claudeTokenRefreshPresentation(enabled: enabled, guardEnabled: true,
                allowedIPs: preferences.claudeEgressGuardAllowedIPs, mod: mod, state: .idle)
        }
        let root = page.make(.init(preferences: preferences, relay: relay,
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6"))),
            claudeTokenAutoRefresh: display(false), onClaudeTokenAutoRefresh: { [weak page] enabled in
                guard canSave else { return }
                saved.append(enabled)
                page?.refreshClaudeTokenAutoRefresh(display(enabled))
            }, cachedAllowlistCountry: { $0 == "203.0.113.21" ? "US" : nil }))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = root
        let toggle = try XCTUnwrap(page.claudeTokenRefreshSwitch)
        func toggleOn() {
            let count = shown.count
            toggle.state = .on
            relay.claudeTokenAutoRefresh(toggle)
            XCTAssertEqual(toggle.state, .on, "leave the native slide alone")
            XCTAssertEqual(shown.count, count, "no sheet before the native slide finishes")
        }
        toggleOn()
        pending.removeFirst()()
        XCTAssertEqual(toggle.state, .off)
        XCTAssertEqual(shown.last?.messageText, tr(.keyClaudeTokenRefreshEmptyTitle))
        XCTAssertEqual(shown.last?.buttons.first?.title, tr(.keyClaudeTokenRefreshEmptyOpenSettings))
        XCTAssertNil(shown.last?.accessoryView)
        respond?(.alertFirstButtonReturn)
        XCTAssertEqual(opens, 1)
        XCTAssertTrue(saved.isEmpty)

        preferences.claudeEgressGuardAllowedIPs = ["203.0.113.21", "2001:db8::2"]
        toggleOn()
        pending.removeFirst()()
        let alert = try XCTUnwrap(shown.last)
        let command = "claude plugin marketplace update balancebar-mods"
        XCTAssertFalse(alert.informativeText.contains(command))
        let stack = try XCTUnwrap(alert.accessoryView as? NSStackView)
        XCTAssertEqual(stack.arrangedSubviews.count, 2, "the logo is not part of the accessory")
        let code = try XCTUnwrap(stack.arrangedSubviews.first as? CopyableCommandBlockView)
        XCTAssertEqual(code.codeLabel.stringValue, command)
        XCTAssertGreaterThanOrEqual(stack.frame.width, CopyableCommandBlockView.singleLineWidth(for: command))
        let listed = try XCTUnwrap(tokenRefreshAllowlistLabel(in: stack)).stringValue
        XCTAssertTrue(listed.contains("• 203.0.113.21 \(IPCountryCode.displayTitle("US"))\n• 2001:db8::2"))
        // A presented sheet can transfer Return from the key equivalent to its default button cell.
        XCTAssertTrue(alert.window.defaultButtonCell === alert.buttons[0].cell || alert.buttons[0].keyEquivalent == "\r")
        XCTAssertEqual(alert.buttons[1].keyEquivalent, "\u{1b}")
        respond?(.alertSecondButtonReturn)
        XCTAssertEqual(toggle.state, .off)
        XCTAssertTrue(saved.isEmpty)

        toggleOn()
        page.refreshClaudeTokenAutoRefresh(display(false, mod: .unavailable))
        pending.removeFirst()()
        XCTAssertEqual(shown.count, 2, "a dependency change invalidates the pending confirmation")
        XCTAssertEqual(toggle.state, .off)
        XCTAssertTrue(saved.isEmpty)
        page.refreshClaudeTokenAutoRefresh(display(false))

        toggleOn()
        pending.removeFirst()()
        preferences.claudeEgressGuardAllowedIPs = ["203.0.113.22"]
        respond?(.alertFirstButtonReturn)
        XCTAssertEqual(toggle.state, .off, "an outdated allowlist cannot be confirmed")
        XCTAssertTrue(saved.isEmpty)

        canSave = false
        toggleOn()
        pending.removeFirst()()
        respond?(.alertFirstButtonReturn)
        XCTAssertEqual(toggle.state, .off, "a refused save restores the displayed state")
        XCTAssertTrue(saved.isEmpty)
        canSave = true

        toggleOn()
        pending.removeFirst()()
        respond?(.alertFirstButtonReturn)
        XCTAssertEqual(saved, [true])
        XCTAssertEqual(toggle.state, .on)
        toggle.state = .off
        relay.claudeTokenAutoRefresh(toggle)
        XCTAssertEqual(saved, [true, false])
        XCTAssertTrue(pending.isEmpty)
        XCTAssertEqual(shown.count, 5)
        withExtendedLifetime(window) {}
    }

    func testBothClaudeTokenRefreshSheetsPlaceTheirLogoAboveTheTitle() throws {
        for ips: [String] in [["203.0.113.21"], []] {
            let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                styleMask: .titled, backing: .buffered, defer: false)
            let alert = DashboardGeneralPage.claudeTokenRefreshAlert(ips: ips)
            let icon = try XCTUnwrap(alert.icon)
            alert.beginSheetModal(for: host)
            let sheet = try XCTUnwrap(host.attachedSheet)
            defer { host.endSheet(sheet, returnCode: .cancel) }
            let content = try XCTUnwrap(sheet.contentView)
            content.layoutSubtreeIfNeeded()

            func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
            let visible = descendants(content).filter { !$0.isHiddenOrHasHiddenAncestor }
            let logo = try XCTUnwrap(visible.compactMap { $0 as? NSImageView }.first { $0.image === icon })
            let title = try XCTUnwrap(visible.compactMap { $0 as? NSTextField }.first { $0.stringValue == alert.messageText })
            let logoFrame = logo.convert(logo.bounds, to: content)
            let titleFrame = title.convert(title.bounds, to: content)
            if content.isFlipped {
                XCTAssertLessThanOrEqual(logoFrame.maxY, titleFrame.minY)
            } else {
                XCTAssertGreaterThanOrEqual(logoFrame.minY, titleFrame.maxY)
            }
        }
    }

    func testClaudeTokenRefreshSheetsKeepOnlyTheCommandCopyButton() throws {
        let page = DashboardGeneralPage()
        for ips: [String] in [["203.0.113.21"], []] {
            let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                styleMask: .titled, backing: .buffered, defer: false)
            let alert = DashboardGeneralPage.claudeTokenRefreshAlert(ips: ips)
            page.presentTokenRefreshAlert(alert, host) { _ in }
            let sheet = try XCTUnwrap(host.attachedSheet)
            defer { host.endSheet(sheet, returnCode: .cancel) }
            let content = try XCTUnwrap(sheet.contentView)
            content.layoutSubtreeIfNeeded()
            func labels(in view: NSView) -> [NSTextField] {
                ([view as? NSTextField].compactMap { $0 }) + view.subviews.flatMap(labels(in:))
            }
            for text in [alert.messageText, alert.informativeText] {
                let label = try XCTUnwrap(labels(in: content).first { $0.stringValue == text })
                XCTAssertFalse(label.isSelectable, "The sheet’s title and explanation are static labels")
            }
            if !ips.isEmpty {
                let accessory = try XCTUnwrap(alert.accessoryView as? NSStackView)
                let command = try XCTUnwrap(accessory.arrangedSubviews.first as? CopyableCommandBlockView)
                let allowlist = try XCTUnwrap(tokenRefreshAllowlistLabel(in: accessory))
                XCTAssertFalse(command.codeLabel.isSelectable)
                XCTAssertFalse(allowlist.isSelectable)
                XCTAssertTrue(command.copyButton.isEnabled)
                XCTAssertNotNil(command.copyButton.action)
            }
        }
    }

    private func tokenRefreshAllowlistLabel(in accessory: NSStackView) -> NSTextField? {
        guard let list = accessory.arrangedSubviews.last else { return nil }
        return descendants(of: list).compactMap { $0 as? NSTextField }.first
    }

    func testClaudeTokenRefreshAllowlistAlignsWithTheBodyAndUsesItsTextColor() throws {
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            let host = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 800, height: 600),
                                styleMask: .titled, backing: .buffered, defer: false)
            host.appearance = NSAppearance(named: appearance)
            let page = DashboardGeneralPage()
            let alert = DashboardGeneralPage.claudeTokenRefreshAlert(ips: ["203.0.113.21"])
            page.presentTokenRefreshAlert(alert, host) { _ in }
            let sheet = try XCTUnwrap(host.attachedSheet)
            defer { host.endSheet(sheet, returnCode: .cancel) }
            sheet.appearance = host.appearance
            let content = try XCTUnwrap(sheet.contentView)
            content.layoutSubtreeIfNeeded()
            let body = try XCTUnwrap(descendants(of: content).compactMap { $0 as? NSTextField }.first { $0.stringValue == alert.informativeText })
            let accessory = try XCTUnwrap(alert.accessoryView as? NSStackView)
            let allowlist = try XCTUnwrap(tokenRefreshAllowlistLabel(in: accessory))
            func textStart(_ label: NSTextField) -> CGFloat {
                let rect = label.cell?.drawingRect(forBounds: label.bounds) ?? label.bounds
                return label.convert(rect, to: content).minX
            }
            XCTAssertEqual(textStart(allowlist), textStart(body), accuracy: 0.5)
            content.effectiveAppearance.performAsCurrentDrawingAppearance {
                let bodyColor = body.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor
                    ?? body.textColor
                XCTAssertEqual(allowlist.textColor?.usingColorSpace(.deviceRGB), bodyColor?.usingColorSpace(.deviceRGB))
            }
        }
    }

    func testClaudeTokenRefreshConfirmShowsLocalizedCountryForCachedIPsOnly() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        let languages = AppLanguage.allCases.filter { $0 != .system }
        XCTAssertEqual(languages.count, 12)
        for language in languages {
            AppLanguage.selected = language
            let alert = DashboardGeneralPage.claudeTokenRefreshAlert(ips: ["203.0.113.21", "2001:db8::2"],
                cachedCountry: { $0 == "203.0.113.21" ? "US" : nil })
            let stack = try XCTUnwrap(alert.accessoryView as? NSStackView)
            let label = try XCTUnwrap(tokenRefreshAllowlistLabel(in: stack))
            let name = try XCTUnwrap(TimeZoneCityCatalog.locale.localizedString(forRegionCode: "US"))
            XCTAssertEqual(label.stringValue, tr(.keyClaudeTokenRefreshConfirmAllowlist,
                arguments: ["• 203.0.113.21 🇺🇸 \(name)\n• 2001:db8::2"]))
            if language == .simplifiedChinese { XCTAssertEqual(name, "美国") }
            if language == .english { XCTAssertEqual(name, "United States") }
        }
    }

    func testClaudeLoginLineWordsEachStateLikeTheModStatusLine() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let utc = TimeZone(identifier: "UTC")!
        func line(_ status: ClaudeLoginStatus) -> DashboardGeneralPage.ClaudeLoginLine {
            DashboardGeneralPage.claudeLoginLine(status, now: now, timeZone: utc)
        }
        func time(_ date: Date) -> String {
            tr(.keyClaudeLoginExpiresAt, arguments: [OfficialQuotaResetFormatter.bankedResetString(
                for: date, relativeTo: now, timeZone: utc, includeExpired: true) ?? ""])
        }
        let later = now.addingTimeInterval(3_600)
        let earlier = now.addingTimeInterval(-3_600)

        XCTAssertEqual(line(.signedIn(expiresAt: later)),
                       .init(tone: .good, text: tr(.keyClaudeLoginStatusSignedIn) + " · " + time(later)))
        XCTAssertEqual(line(.signedIn(expiresAt: nil)), .init(tone: .good, text: tr(.keyClaudeLoginStatusSignedIn)))
        let expiredByTime = DashboardGeneralPage.ClaudeLoginLine(tone: .warning, text: [
            tr(.keyClaudeLoginStatusExpired), time(earlier), tr(.keyClaudeLoginActionRenew)].joined(separator: " · "))
        XCTAssertEqual(line(.signedIn(expiresAt: earlier)), expiredByTime, "past its time even before any 401")
        XCTAssertEqual(line(.rejected(expiresAt: earlier)), expiredByTime)
        XCTAssertEqual(line(.rejected(expiresAt: later)), .init(tone: .warning, text: [
            tr(.keyClaudeLoginStatusExpired), tr(.keyClaudeLoginReasonRejected),
            tr(.keyClaudeLoginActionRelogin)].joined(separator: " · ")), "refused before expiry: sign in again")
        XCTAssertEqual(line(.signedOut).tone, .neutral)
        XCTAssertEqual(line(.unreadable).tone, .warning)
        XCTAssertEqual(line(.unknown).text, tr(.keyClaudeLoginStatusDetecting))
    }

    func testCalibrationRowShowsLoginLineAndFollowsUpdatesUntilRequestsAreOff() throws {
        let suite = "CalibrationLogin.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.claudeEgressGuardEnabled = true
        let expiry = Date().addingTimeInterval(7_200)
        let generalPage = DashboardGeneralPage()
        _ = generalPage.make(.init(preferences: preferences, relay: DashboardPreferencePageRelay(),
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6"))),
            claudeLoginStatus: .signedIn(expiresAt: expiry)))
        let row = try XCTUnwrap(generalPage.claudeCalibrationRow)
        let zone = preferences.effectiveDisplayTimeZone
        func expectedDetail(_ status: ClaudeLoginStatus) -> String {
            tr(.keyClaudeQuotaCalibrationDetail) + "\n" + RealtimeBoostSettingsRows.dotPrefix
                + DashboardGeneralPage.claudeLoginLine(status, timeZone: zone).text
        }
        XCTAssertEqual(row.detailLabel.stringValue, expectedDetail(.signedIn(expiresAt: expiry)))

        generalPage.refreshClaudeLogin(.rejected(expiresAt: expiry), timeZone: zone)
        XCTAssertEqual(row.detailLabel.stringValue, expectedDetail(.rejected(expiresAt: expiry)))

        generalPage.refreshClaudeOfficialEnabled(false)
        XCTAssertFalse(row.detailLabel.stringValue.contains(RealtimeBoostSettingsRows.dotPrefix),
                       "with official requests off the row explains that instead")
        generalPage.refreshClaudeLogin(.signedOut, timeZone: zone)
        XCTAssertFalse(row.detailLabel.stringValue.contains(RealtimeBoostSettingsRows.dotPrefix))
        generalPage.refreshClaudeOfficialEnabled(true)
        XCTAssertEqual(row.detailLabel.stringValue, expectedDetail(.signedOut))
    }

    func testRefreshCardHasOneSelectorPerSourceAndRefreshNowLivesInItsOwnCard() throws {
        let suite = "RefreshSplit.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let relay = DashboardPreferencePageRelay()
        relay.onInterval = { identifier, value in
            if identifier == "officialUsageRefreshInterval" { preferences.officialUsageRefreshInterval = value }
        }
        let page = DashboardGeneralPage().make(.init(preferences: preferences,
            relay: relay,
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))))
        let popups = descendants(of: page).compactMap { $0 as? NSPopUpButton }
        let official = try XCTUnwrap(popups.first { $0.identifier?.rawValue == "officialUsageRefreshInterval" })
        let api = try XCTUnwrap(popups.first { $0.identifier?.rawValue == "codexUsageRefreshInterval" })
        XCTAssertNil(popups.first { $0.identifier?.rawValue == "postCodexRefreshDuration" })
        XCTAssertNil(popups.first { $0.identifier?.rawValue == "officialPostTaskRefreshDuration" })
        XCTAssertEqual(official.numberOfItems, 6)
        XCTAssertEqual(api.numberOfItems, 6)
        let officialRow = try XCTUnwrap(SettingsRowView.enclosing(official))
        let apiRow = try XCTUnwrap(SettingsRowView.enclosing(api))
        // The selector rows share one structure; the official selector now covers Codex only.
        XCTAssertEqual(officialRow.titleLabel.stringValue, tr(.keyDashboardOfficialQuotaRefreshFrequency))
        XCTAssertEqual(officialRow.detailLabel.stringValue, tr(.keyDashboardRefreshOfficialScope))
        XCTAssertEqual(apiRow.titleLabel.stringValue, tr(.keyDashboardGeneralAndRefreshPagesBalanceUpdatesDuringTasks))
        XCTAssertEqual(apiRow.detailLabel.stringValue, tr(.keyDashboardRefreshAPIScope))
        let section = try XCTUnwrap(SettingsSectionView.enclosing(officialRow))
        XCTAssertNil(section.footnoteLabel)
        // One "Refresh" heading, two cards: the shared Codex/Grok and API selectors,
        // then the Claude rows (calibration, BalanceBar Mod status).
        XCTAssertEqual(section.contentViews.count, 2)
        XCTAssertTrue(section.contentViews[0] === officialRow)
        XCTAssertTrue(section.contentViews[1] === apiRow)
        let claudeSection = try XCTUnwrap(SettingsSectionView.enclosing(
            try XCTUnwrap(descendants(of: page).compactMap { $0 as? SettingsRowView }
                .first { $0.titleLabel.stringValue == tr(.keyClaudeQuotaCalibration) })))
        XCTAssertFalse(claudeSection === section)
        XCTAssertTrue(claudeSection.headingLabel.isHidden, "the second card has no heading of its own")
        XCTAssertEqual(claudeSection.contentViews.count, 3)
        let calibrationRow = try XCTUnwrap(claudeSection.contentViews[0] as? SettingsRowView)
        XCTAssertEqual(calibrationRow.titleLabel.stringValue, tr(.keyClaudeQuotaCalibration))
        // The IP allowlist is off by default, so official requests are off: the row is dimmed and
        // links to the allowlist settings.
        XCTAssertEqual(calibrationRow.detailLabel.stringValue,
                       "\(tr(.keyClaudeQuotaCalibrationOffDetail))\n\(tr(.keyClaudeQuotaCalibrationOffLink))")
        let calibrationPopup = try XCTUnwrap(descendants(of: calibrationRow).compactMap { $0 as? NSPopUpButton }
            .first { $0.identifier?.rawValue == AppPreferences.claudeCalibrationIntervalKey })
        XCTAssertFalse(calibrationPopup.isEnabled)
        XCTAssertEqual(calibrationPopup.itemTitles.count, AppPreferences.claudeCalibrationIntervals.count)
        XCTAssertEqual(calibrationPopup.titleOfSelectedItem, tr(.keyClaudeRefreshEveryMinutes, arguments: ["5"]))
        XCTAssertEqual((claudeSection.contentViews[1] as? SettingsRowView)?.titleLabel.stringValue, tr(.keyClaudeTokenRefreshTitle))
        let modRow = try XCTUnwrap(claudeSection.contentViews[2] as? SettingsRowView)
        XCTAssertEqual(modRow.titleLabel.stringValue, tr(.modCardRowTitle))
        let tags = [calibrationRow, modRow].map { ($0.titleAccessory as? AgentIconTagAccessoryView)?.tagView.text }
        XCTAssertEqual(tags, [tr(.keyClaudeSourceTagAllClients), tr(.keyClaudeSourceTagDesktop)],
                       "each Claude source names who it is for next to the Claude mark")
        XCTAssertTrue(modRow.detailLabel.stringValue.hasPrefix(tr(.modCardRowDescription) + "\n● "),
                      "the Mod row explains itself above the status line")
        let refreshNowButton = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSButton }
            .first { $0.title == tr(.keyDashboardGeneralAndRefreshPagesRefreshNow) })
        let refreshNowRow = try XCTUnwrap(SettingsRowView.enclosing(refreshNowButton))
        XCTAssertFalse(SettingsSectionView.enclosing(refreshNowRow) === section)
        XCTAssertFalse(SettingsSectionView.enclosing(refreshNowRow) === claudeSection)
        official.selectItem(at: 3)
        _ = official.sendAction(official.action!, to: official.target)
        XCTAssertEqual(preferences.officialUsageRefreshInterval, 15)
        XCTAssertEqual(preferences.codexUsageRefreshInterval, 3)
    }

    @MainActor
    func testAdvancedPageOffersAValiditySelectorPerClaudeSource() throws {
        let suite = "BalanceBarTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let relay = DashboardPreferencePageRelay()
        var changes: [(String, TimeInterval)] = []
        relay.onInterval = { changes.append(($0, $1)) }
        let controller = DashboardAdvancedPage()
        let page = controller.make(.init(
            relay: relay, logViewer: nil, includeLogViewer: false, preferences: preferences))

        func popup(_ key: String) throws -> NSPopUpButton {
            try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSPopUpButton }.first { $0.identifier?.rawValue == key })
        }
        let oauth = try popup(AppPreferences.claudeOAuthValidityKey)
        let mod = try popup(AppPreferences.claudeModValidityKey)
        XCTAssertEqual(oauth.itemTitles.count, AppPreferences.claudeOAuthValidityOptions.count)
        XCTAssertEqual(mod.itemTitles.count, AppPreferences.claudeLocalValidityOptions.count)
        XCTAssertEqual(oauth.titleOfSelectedItem, tr(.keyDashboardAdvancedPageValidityMinutes, arguments: ["10"]))
        XCTAssertEqual(mod.titleOfSelectedItem, tr(.keyDashboardAdvancedPageValidityMinutes, arguments: ["2"]))

        let section = try XCTUnwrap(SettingsSectionView.enclosing(oauth))
        XCTAssertEqual(section.headingLabel.stringValue, tr(.keyDashboardAdvancedPageSourceValidity))
        XCTAssertEqual(section.contentViews.count, 2)
        XCTAssertEqual(
            (section.contentViews[0] as? SettingsRowView)?.titleLabel.stringValue,
            tr(.keyDashboardAdvancedPageSourceValidityOauth))
        for view in section.contentViews {
            XCTAssertNotNil((view as? SettingsRowView)?.titleAccessory, "every row carries the Claude icon")
        }
        // The live source timeline replaces the old rules footnote (Issue #619).
        XCTAssertNil(section.footnoteLabel)
        let timeline = try XCTUnwrap(section.footerView as? ClaudeSourceTimelineView)
        XCTAssertTrue(timeline.isDescendant(of: section))
        XCTAssertFalse(timeline.isDescendant(of: section.cardView), "the chart sits under the card, where the footnote was")
        XCTAssertTrue(timeline.isDescendant(of: section.footerCardView), "on its own board in the same section")
        XCTAssertEqual(timeline.titleLabel.stringValue, tr(.keyClaudeTimelineTitle))
        for view in section.contentViews {
            let row = try XCTUnwrap(view as? SettingsRowView)
            if row.titleLabel.stringValue == tr(.keyDashboardAdvancedPageSourceValidityOauth) {
                XCTAssertEqual(row.detailLabel.stringValue, DashboardAdvancedPage.officialValidityDetail)
                XCTAssertEqual(row.titleLabel.textColor, .disabledControlTextColor)
                XCTAssertEqual(row.titleAccessory?.alphaValue, 0.45)
                XCTAssertTrue((row.detailLabel as? InlineRangeLinkTextField)?.hasLink == true)
            } else {
                XCTAssertEqual(
                    row.detailLabel.stringValue,
                    tr(.keyDashboardAdvancedPageSourceValidityWarning, arguments: ["5", "5"]))
                XCTAssertEqual(row.detailLabel.textColor, .systemOrange)
            }
        }

        XCTAssertFalse(oauth.isEnabled)
        preferences.claudeEgressGuardEnabled = true
        controller.refreshEgressGuard(preferences: preferences)
        XCTAssertTrue(oauth.isEnabled)
        XCTAssertEqual(SettingsRowView.enclosing(oauth)?.detailLabel.stringValue, DashboardAdvancedPage.officialValidityDetail)
        mod.selectItem(at: 0)
        _ = mod.sendAction(mod.action!, to: mod.target)
        XCTAssertEqual(changes.count, 1)
        XCTAssertEqual(changes.first?.0, AppPreferences.claudeModValidityKey)
        XCTAssertEqual(changes.first?.1, 60)
    }

    func testValidityWarningRecommendsOnlyMenuOptionsOrAdmitsThereIsNone() {
        let offered = Set(AppPreferences.claudeLocalValidityOptions.map { Int($0 / 60) })
        // (calibration minutes, recommended minutes; nil = no option covers the gap)
        let cases: [(Int, Int?)] = [(5, 5), (6, 10), (8, 10), (10, 10), (12, nil), (15, nil)]
        for (minutes, recommended) in cases {
            let text = DashboardAdvancedPage.validityWarning(calibrationInterval: TimeInterval(minutes * 60))
            if let recommended {
                XCTAssertTrue(offered.contains(recommended))
                XCTAssertEqual(text, tr(.keyDashboardAdvancedPageSourceValidityWarning,
                                        arguments: ["\(minutes)", "\(recommended)"]), "\(minutes) min")
            } else {
                XCTAssertEqual(text, tr(.keyDashboardAdvancedPageSourceValidityNoOption,
                                        arguments: ["\(minutes)"]), "\(minutes) min")
            }
        }
    }

    @MainActor
    func testAdvancedPageClearsAccessibilityHelpWhenTheValidityWarningDisappears() throws {
        let suite = "BalanceBarTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.claudeCalibrationInterval = 300
        preferences.claudeModValidity = 120
        let advanced = DashboardAdvancedPage()
        let page = advanced.make(.init(
            relay: DashboardPreferencePageRelay(), logViewer: nil, includeLogViewer: false, preferences: preferences))
        let native = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSPopUpButton }
            .first { $0.identifier?.rawValue == AppPreferences.claudeModValidityKey })
        XCTAssertEqual(
            native.accessibilityHelp(),
            DashboardAdvancedPage.validityWarning(calibrationInterval: 300))

        preferences.claudeModValidity = 600
        advanced.refreshSourceValidityWarnings(preferences: preferences)
        let help = native.accessibilityHelp() ?? ""
        XCTAssertTrue(help.isEmpty, "stale warning help must not outlive the warning")
    }

    func testAdvancedPageOnlyOffersOAuthValiditiesAtLeastTheCalibrationInterval() throws {
        let suite = "BalanceBarTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.claudeCalibrationInterval = 900
        let advanced = DashboardAdvancedPage()
        let page = advanced.make(.init(
            relay: DashboardPreferencePageRelay(), logViewer: nil, includeLogViewer: false, preferences: preferences))
        let oauth = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSPopUpButton }
            .first { $0.identifier?.rawValue == AppPreferences.claudeOAuthValidityKey })
        XCTAssertEqual(oauth.itemTitles, [900, 1_800, 3_600].map {
            tr(.keyDashboardAdvancedPageValidityMinutes, arguments: [String(Int($0 / 60))])
        })
        XCTAssertEqual(oauth.titleOfSelectedItem, tr(.keyDashboardAdvancedPageValidityMinutes, arguments: ["15"]))

        // The page stays mounted while the calibration interval changes on the Refresh page.
        preferences.claudeCalibrationInterval = 300
        advanced.refreshOAuthValidity(preferences: preferences)
        XCTAssertEqual(oauth.itemTitles.count, AppPreferences.claudeOAuthValidityOptions.count)
        XCTAssertEqual(oauth.itemTitles.first, tr(.keyDashboardAdvancedPageValidityMinutes, arguments: ["5"]))

        let section = try XCTUnwrap(SettingsSectionView.enclosing(oauth))
        let native = try XCTUnwrap(section.contentViews[1] as? SettingsRowView)
        XCTAssertEqual(
            native.detailLabel.stringValue,
            tr(.keyDashboardAdvancedPageSourceValidityWarning, arguments: ["5", "5"]))
    }

    func testSettingsSwitchFactoryKeepsTheStockNativeSwitch() {
        let control = DashboardSettingsComponents.makeSwitch(
            identifier: "nativeSwitch",
            isOn: true,
            target: nil,
            action: nil
        )
        XCTAssertEqual(
            ObjectIdentifier(type(of: control)),
            ObjectIdentifier(NSSwitch.self),
            "settings must use Apple's NSSwitch rendering and animation, never a custom-drawn subclass"
        )
    }

    func testRefreshIntervalPopupsExpandForLongSpanishAndFrenchTitles() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let cases: [(AppLanguage, [String])] = [
            (
                .spanish,
                ["Cada 3 s", "Cada 5 s", "Cada 10 s", "Cada 15 s", "Cada 30 s", "Cada 60 s"]
            ),
            (
                .french,
                ["Toutes les 3 s", "Toutes les 5 s", "Toutes les 10 s", "Toutes les 15 s", "Toutes les 30 s", "Toutes les 60 s"]
            )
        ]

        for (language, expectedRunningTitles) in cases {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.RefreshIntervalPopup.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let page = DashboardGeneralPage().make(.init(
                preferences: AppPreferences(defaults: defaults),
                relay: DashboardPreferencePageRelay(),
                updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))
            ))

            let popupControls = descendants(of: page).compactMap { $0 as? NSPopUpButton }
            let runningPopup = try XCTUnwrap(popupControls.first {
                $0.identifier?.rawValue == "codexUsageRefreshInterval"
            })
            let officialPopup = try XCTUnwrap(popupControls.first {
                $0.identifier?.rawValue == "officialUsageRefreshInterval"
            })
            let popups = [runningPopup, officialPopup]
            XCTAssertEqual(popups[0].itemTitles, expectedRunningTitles)

            var localizedWidths: [CGFloat] = []
            for popup in popups {
                let width = try XCTUnwrap(
                    popup.constraints
                        .filter { $0.firstAttribute == .width && $0.relation == .equal }
                        .max { $0.constant < $1.constant }
                )
                localizedWidths.append(width.constant)
                XCTAssertGreaterThanOrEqual(
                    width.constant,
                    ceil(popup.fittingSize.width),
                    "\(language) interval popup must fit every localized item title"
                )
            }
            XCTAssertEqual(
                localizedWidths[0],
                localizedWidths[1],
                accuracy: 0.001,
                "\(language) both refresh selectors must share one width"
            )
            XCTAssertGreaterThan(
                localizedWidths.max() ?? 0,
                108,
                "\(language) interval popups must grow when at least one localized item needs more room"
            )
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    func testRefreshSelectorsStayAlignedAcrossLanguagesAndWidths() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        for language in [AppLanguage.simplifiedChinese, .english, .german, .japanese] {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.RefreshAlignment.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let preferences = AppPreferences(defaults: defaults)
            let relay = DashboardPreferencePageRelay()
            relay.onInterval = { identifier, value in
                if identifier == "codexUsageRefreshInterval" { preferences.codexUsageRefreshInterval = value }
            }
            let page = DashboardScrollablePageViewController.makePageView(
                hosting: DashboardGeneralPage().make(.init(
                    preferences: preferences,
                    relay: relay,
                    updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6")))
                ))
            )
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 720, height: 520),
                styleMask: [.borderless], backing: .buffered, defer: false
            )
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 520))
            window.contentView = host
            page.autoresizingMask = []
            host.addSubview(page)
            defer { window.contentView = nil; window.orderOut(nil) }

            let popups = descendants(of: page).compactMap { $0 as? NSPopUpButton }
            let official = try XCTUnwrap(popups.first { $0.identifier?.rawValue == "officialUsageRefreshInterval" })
            let api = try XCTUnwrap(popups.first { $0.identifier?.rawValue == "codexUsageRefreshInterval" })
            let officialRow = try XCTUnwrap(SettingsRowView.enclosing(official))
            let apiRow = try XCTUnwrap(SettingsRowView.enclosing(api))

            for width: CGFloat in [720, 516, 320] {
                window.setContentSize(NSSize(width: width, height: 520))
                host.setFrameSize(NSSize(width: width, height: 520))
                page.setFrameSize(host.bounds.size)
                for _ in 0..<2 {
                    window.layoutIfNeeded()
                    page.layoutSubtreeIfNeeded()
                    SettingsRowView.flushPendingWrappingHeightCommits(in: page)
                }
                let officialFrame = official.convert(official.bounds, to: page)
                let apiFrame = api.convert(api.bounds, to: page)
                let context = "\(language) at \(width)"
                XCTAssertEqual(officialFrame.width, apiFrame.width, accuracy: 0.5, "selector width \(context)")
                XCTAssertEqual(officialFrame.maxX, apiFrame.maxX, accuracy: 0.5, "selector trailing edge \(context)")
                for row in [officialRow, apiRow] {
                    let controls = try XCTUnwrap(row.accessoryView)
                    XCTAssertTrue(row.bounds.insetBy(dx: 0, dy: -0.5).contains(controls.convert(controls.bounds, to: row)),
                        "controls stay inside the row \(context)")
                }
            }

            api.selectItem(at: 4)
            relay.interval(api)
            XCTAssertEqual(preferences.codexUsageRefreshInterval, 30)
            XCTAssertEqual(defaults.double(forKey: "codexUsageRefreshInterval"), 30)
        }
    }

    func testMenuBarIconDisplayModeIsLocalizedFitsAndPersistsAcrossRefresh() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let cases: [(AppLanguage, String, String, [String])] = [
            (
                .simplifiedChinese,
                "菜单栏显示",
                "选择始终显示图标，或仅在任务运行时显示",
                ["始终显示", "仅在运行时显示"]
            ),
            (
                .traditionalChineseTaiwan,
                "選單列顯示",
                "選擇始終顯示圖示，或僅在任務執行時顯示",
                ["始終顯示", "僅在執行時顯示"]
            ),
            (
                .traditionalChineseHongKong,
                "選單列顯示",
                "選擇始終顯示圖示，或僅在任務執行時顯示",
                ["始終顯示", "僅在執行時顯示"]
            ),
            (
                .english,
                "Menu bar display",
                "Choose to always show the icon, or only while a task is running",
                ["Always Visible", "Only While Running"]
            ),
            (
                .japanese,
                "メニューバーの表示",
                "アイコンを常に表示するか、タスク実行中のみ表示するかを選択",
                ["常に表示", "実行中のみ表示"]
            ),
            (
                .korean,
                "메뉴 막대 표시",
                "아이콘을 항상 표시하거나 작업 실행 중에만 표시하도록 선택",
                ["항상 표시", "실행 중에만 표시"]
            ),
            (
                .spanish,
                "Visualización de la barra de menús",
                "Elige mostrar siempre el icono o solo mientras se ejecuta una tarea",
                ["Siempre visible", "Solo durante la ejecución"]
            ),
            (
                .german,
                "Anzeige der Menüleiste",
                "Wählen Sie, ob das Symbol immer oder nur während einer laufenden Aufgabe angezeigt wird",
                ["Immer sichtbar", "Nur während der Ausführung"]
            ),
            (
                .french,
                "Affichage de la barre des menus",
                "Choisissez d’afficher l’icône toujours ou uniquement pendant l’exécution d’une tâche",
                ["Toujours visible", "Uniquement pendant l’exécution"]
            )
        ]

        for (language, title, subtitle, optionTitles) in cases {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.MenuBarIconDisplayMode.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let preferences = AppPreferences(defaults: defaults)
            let relay = DashboardPreferencePageRelay()
            relay.onMenuBarIconDisplayModeChanged = { mode in
                preferences.menuBarIconDisplayMode = mode
            }
            let page = DashboardMenuBarPage().make(.init(
                preferences: preferences,
                snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: relay,
                statusItemVisibility: .unknown
            ))

            let popup = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconDisplayModeIdentifier }
            )
            XCTAssertEqual(popup.itemTitles, optionTitles, "option titles for \(language)")
            XCTAssertEqual(popup.indexOfSelectedItem, 0)
            XCTAssertEqual(
                popup.itemArray.compactMap { $0.representedObject as? String },
                MenuBarIconDisplayMode.allCases.map(\.rawValue)
            )
            XCTAssertGreaterThanOrEqual(popup.fittingSize.width, 108)
            XCTAssertGreaterThanOrEqual(
                popup.constraints.first {
                    $0.firstAttribute == .width && $0.relation == .greaterThanOrEqual
                }?.constant ?? 0,
                ceil(popup.fittingSize.width)
            )

            let labels = descendants(of: page).compactMap { $0 as? NSTextField }
            XCTAssertTrue(labels.contains { $0.stringValue == title }, "title for \(language)")
            XCTAssertTrue(labels.contains { $0.stringValue == subtitle }, "subtitle for \(language)")

            popup.selectItem(at: 1)
            relay.menuBarIconDisplayMode(popup)
            XCTAssertEqual(preferences.menuBarIconDisplayMode, .onlyWhileRunning)
            XCTAssertEqual(
                defaults.string(forKey: AppPreferences.menuBarIconDisplayModeKey),
                MenuBarIconDisplayMode.onlyWhileRunning.rawValue
            )

            let rebuiltPage = DashboardMenuBarPage().make(.init(
                preferences: AppPreferences(defaults: defaults),
                snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: DashboardPreferencePageRelay(),
                statusItemVisibility: .unknown
            ))
            let rebuiltPopup = try XCTUnwrap(
                descendants(of: rebuiltPage)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconDisplayModeIdentifier }
            )
            XCTAssertEqual(rebuiltPopup.indexOfSelectedItem, 1, "reloaded selection for \(language)")
        }
    }

    func testMenuBarRightClickActionIsLocalizedFitsAndPersistsAcrossRefresh() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let cases: [(AppLanguage, String, String, String, String, [String])] = [
            (
                .simplifiedChinese,
                "行为",
                "布局",
                "右键点击",
                "选择右键点击菜单栏图标时执行的操作",
                ["同左键", "打开主窗口", "打开 Agent", "打开 CC Switch"]
            ),
            (
                .english,
                "Behavior",
                "Layout",
                "Right-click",
                "Choose what happens when you right-click the menu bar icon",
                ["Same as Left-Click", "Open Main Window", "Open Agent", "Open CC Switch"]
            ),
            (
                .japanese,
                "動作",
                "レイアウト",
                "右クリック",
                "メニューバーのアイコンを右クリックしたときの動作を選択",
                ["左クリックと同じ", "メインウインドウを開く", "Agent を開く", "CC Switch を開く"]
            )
        ]

        for (language, sectionTitle, layoutTitle, title, subtitle, optionTitles) in cases {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.MenuBarRightClick.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let preferences = AppPreferences(defaults: defaults)
            let relay = DashboardPreferencePageRelay()
            relay.onMenuBarRightClickActionChanged = { action in
                preferences.menuBarRightClickAction = action
            }
            let page = DashboardMenuBarPage().make(.init(
                preferences: preferences,
                snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: relay,
                statusItemVisibility: .unknown
            ))

            let popup = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.rightClickActionIdentifier }
            )
            XCTAssertEqual(popup.itemTitles, optionTitles, "option titles for \(language)")
            XCTAssertEqual(popup.indexOfSelectedItem, 0)
            XCTAssertEqual(
                popup.itemArray.compactMap { $0.representedObject as? String },
                MenuBarRightClickAction.allCases.map(\.rawValue)
            )
            XCTAssertGreaterThanOrEqual(popup.fittingSize.width, 108)

            let labels = descendants(of: page).compactMap { $0 as? NSTextField }
            XCTAssertTrue(labels.contains { $0.stringValue == sectionTitle }, "section title for \(language)")
            XCTAssertTrue(labels.contains { $0.stringValue == title }, "title for \(language)")
            XCTAssertTrue(labels.contains { $0.stringValue == subtitle }, "subtitle for \(language)")
            let labelTexts = labels.map(\.stringValue)
            let behaviorIndex = try XCTUnwrap(
                labelTexts.firstIndex(of: sectionTitle),
                "behavior section index for \(language)"
            )
            let layoutIndex = try XCTUnwrap(
                labelTexts.firstIndex(of: layoutTitle),
                "layout section index for \(language)"
            )
            XCTAssertLessThan(behaviorIndex, layoutIndex, "behavior precedes layout for \(language)")

            popup.selectItem(at: 2)
            relay.menuBarRightClickAction(popup)
            XCTAssertEqual(preferences.menuBarRightClickAction, .openAgent)
            XCTAssertEqual(
                defaults.string(forKey: AppPreferences.menuBarRightClickActionKey),
                MenuBarRightClickAction.openAgent.rawValue
            )

            let rebuiltPage = DashboardMenuBarPage().make(.init(
                preferences: AppPreferences(defaults: defaults),
                snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: DashboardPreferencePageRelay(),
                statusItemVisibility: .unknown
            ))
            let rebuiltPopup = try XCTUnwrap(
                descendants(of: rebuiltPage)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.rightClickActionIdentifier }
            )
            XCTAssertEqual(rebuiltPopup.indexOfSelectedItem, 2, "reloaded selection for \(language)")
        }
    }

    func testMenuBarReverseMouseButtonsSwitchIsDisabledUnlessRightClickDiffersFromLeftClick() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.ReverseMouseButtons.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let controller = DashboardMenuBarPage()
        let relay = DashboardPreferencePageRelay()
        relay.onMenuBarRightClickActionChanged = { action in
            preferences.menuBarRightClickAction = action
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        relay.onToggle = { identifier, enabled in
            XCTAssertEqual(identifier, DashboardMenuBarPage.reverseMouseButtonsIdentifier)
            preferences.menuBarReverseMouseButtons = enabled
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay,
            statusItemVisibility: .unknown
        ))

        let reverseSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.reverseMouseButtonsIdentifier }
        )
        let reverseRow = try XCTUnwrap(SettingsRowView.enclosing(reverseSwitch))
        XCTAssertFalse(reverseRow.isHidden)
        XCTAssertFalse(reverseSwitch.isEnabled)
        XCTAssertEqual(reverseRow.detailLabel.textColor, .disabledControlTextColor)
        XCTAssertEqual(reverseSwitch.state, .off)

        let labels = descendants(of: page).compactMap { $0 as? NSTextField }
        XCTAssertTrue(labels.contains { $0.stringValue == "反转左右按键" })
        XCTAssertTrue(labels.contains { $0.stringValue == "开启后，左键执行所选操作，右键打开菜单" })

        let popup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.rightClickActionIdentifier }
        )
        popup.selectItem(at: 1)
        relay.menuBarRightClickAction(popup)
        XCTAssertEqual(preferences.menuBarRightClickAction, .openMainWindow)
        XCTAssertFalse(reverseRow.isHidden)
        XCTAssertTrue(reverseSwitch.isEnabled)

        reverseSwitch.state = .on
        relay.toggle(reverseSwitch)
        XCTAssertTrue(preferences.menuBarReverseMouseButtons)

        popup.selectItem(at: 0)
        relay.menuBarRightClickAction(popup)
        XCTAssertEqual(preferences.menuBarRightClickAction, .matchLeftClick)
        XCTAssertFalse(reverseRow.isHidden)
        XCTAssertFalse(reverseSwitch.isEnabled)
        XCTAssertTrue(preferences.menuBarReverseMouseButtons)

        preferences.menuBarRightClickAction = .openAgent
        preferences.menuBarReverseMouseButtons = true
        let rebuiltPage = DashboardMenuBarPage().make(.init(
            preferences: AppPreferences(defaults: defaults),
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay(),
            statusItemVisibility: .unknown
        ))
        let rebuiltSwitch = try XCTUnwrap(
            descendants(of: rebuiltPage)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.reverseMouseButtonsIdentifier }
        )
        XCTAssertFalse(try XCTUnwrap(SettingsRowView.enclosing(rebuiltSwitch)).isHidden)
        XCTAssertEqual(rebuiltSwitch.state, .on)
    }

    func testMenuBarIconDisplayDelaySelectorIsConditionalLocalizedFitsAndPersists() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let languages = TestMatrix.representativeLanguages

        for language in languages {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.MenuBarIconDisplayDelay.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let preferences = AppPreferences(defaults: defaults)
            let snapshot = Snapshot.official(
                "OpenAI",
                72,
                "7-day",
                "2h",
                Date(timeIntervalSince1970: 1)
            )
            let controller = DashboardMenuBarPage()
            let relay = DashboardPreferencePageRelay()
            relay.onMenuBarIconDisplayModeChanged = { mode in
                preferences.menuBarIconDisplayMode = mode
                controller.refresh(
                    snapshot: snapshot,
                    preferences: preferences,
                    menuBarSnapshot: { $0 },
                    iconImage: nil
                )
            }
            relay.onMenuBarIconDisplayDelayChanged = { delay in
                preferences.menuBarIconDisplayDelay = delay
            }
            let page = controller.make(.init(
                preferences: preferences,
                snapshot: snapshot,
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: relay,
                statusItemVisibility: .unknown
            ))
            page.frame = NSRect(x: 0, y: 0, width: 516, height: 900)
            let window = NSWindow(
                contentRect: page.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentView = page
            window.layoutIfNeeded()

            let delayPopup = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconDisplayDelayIdentifier }
            )
            let delayRow = try XCTUnwrap(SettingsRowView.enclosing(delayPopup))
            let modePopup = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconDisplayModeIdentifier }
            )
            let modeRow = try XCTUnwrap(SettingsRowView.enclosing(modePopup))
            let taskStatusSwitch = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSSwitch }
                    .first { $0.identifier?.rawValue == "showMenuBarIcon" }
            )
            let taskStatusRow = try XCTUnwrap(SettingsRowView.enclosing(taskStatusSwitch))
            let animationSwitch = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSSwitch }
                    .first { $0.identifier?.rawValue == "animateCodexActivity" }
            )
            let animationRow = try XCTUnwrap(SettingsRowView.enclosing(animationSwitch))
            let animationModePopup = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeIdentifier }
            )
            let animationModeRow = try XCTUnwrap(SettingsRowView.enclosing(animationModePopup))
            XCTAssertFalse(delayRow.isHidden)
            XCTAssertFalse(delayPopup.isEnabled)
            let iconTaskStatusSection = try XCTUnwrap(SettingsSectionView.enclosing(taskStatusRow))
            let iconRows = iconTaskStatusSection.contentViews
            let animationFrameRateRow = try XCTUnwrap(
                descendant(
                    withIdentifier: DashboardMenuBarPage.animationFrameRateRowIdentifier,
                    in: page
                ) as? SettingsRowView
            )
            let renderingSection = try XCTUnwrap(SettingsSectionView.enclosing(animationModeRow))
            XCTAssertFalse(renderingSection === iconTaskStatusSection)
            XCTAssertEqual(iconRows.count, 2)
            XCTAssertTrue(
                zip(
                    iconRows + renderingSection.contentViews,
                    [taskStatusRow, animationRow, animationModeRow, animationFrameRateRow]
                )
                    .allSatisfy { $0.0 === $0.1 },
                "icon/task rows follow task status, animation, mode, frame rate order in (language)"
            )
            XCTAssertFalse(
                iconRows.contains { $0 === modeRow },
                "menu bar display moved out of icon/task in (language)"
            )
            XCTAssertFalse(
                iconRows.contains { $0 === delayRow },
                "hide delay moved out of icon/task in (language)"
            )
            let previewSection = try XCTUnwrap(SettingsSectionView.enclosing(modeRow))
            let previewRows = previewSection.contentViews
            let previewSeparators = previewSection.separators
            XCTAssertEqual(previewRows.count, 2)
            XCTAssertTrue(
                previewRows[0] === modeRow,
                "menu bar display heads the second preview card in \(language)"
            )
            XCTAssertTrue(
                previewRows[1] === delayRow,
                "hide delay sits directly under menu bar display in (language)"
            )
            let iconTaskStatusSeparators = iconTaskStatusSection.separators
            XCTAssertEqual(iconTaskStatusSeparators.map(\.isHidden), [false])
            XCTAssertEqual(previewSeparators.map(\.isHidden), [false])
            XCTAssertFalse(taskStatusRow.isHidden)
            XCTAssertFalse(animationRow.isHidden)
            XCTAssertFalse(modeRow.isHidden)
            XCTAssertFalse(animationModeRow.isHidden)
            if language == .simplifiedChinese {
                XCTAssertEqual(
                    modeRow.frame.height,
                    DashboardSettingsComponents.standardRowHeight,
                    accuracy: 1,
                    "Always Visible keeps the display-mode row at one-row height"
                )
            }
            XCTAssertEqual(
                delayPopup.itemTitles,
                [
                    tr(.keyDashboardMenuBarPageIconDisplayDelayZeroSeconds, language: language),
                    tr(.keyDashboardMenuBarPageIconDisplayDelayTenSeconds, language: language),
                    tr(.keyDashboardMenuBarPageIconDisplayDelayThirtySeconds, language: language),
                    tr(.keyDashboardMenuBarPageIconDisplayDelayOneMinute, language: language),
                    tr(.keyDashboardMenuBarPageIconDisplayDelayTwoMinutes, language: language),
                    tr(.keyDashboardMenuBarPageIconDisplayDelayThreeMinutes, language: language)
                ],
                "delay option titles for (language)"
            )
            XCTAssertEqual(
                delayPopup.itemArray.compactMap { $0.representedObject as? String },
                MenuBarIconDisplayDelay.allCases.map(\.rawValue)
            )
            XCTAssertGreaterThanOrEqual(delayPopup.fittingSize.width, 108)
            XCTAssertGreaterThanOrEqual(
                delayPopup.constraints.first {
                    $0.firstAttribute == .width && $0.relation == .greaterThanOrEqual
                }?.constant ?? 0,
                ceil(delayPopup.fittingSize.width)
            )
            let labels = descendants(of: delayRow).compactMap { $0 as? NSTextField }
            XCTAssertTrue(
                labels.contains {
                    $0.stringValue == tr(
                        .keyDashboardMenuBarPageIconDisplayDelay,
                        language: language
                    )
                },
                "delay title for (language)"
            )
            XCTAssertTrue(
                labels.contains {
                    $0.stringValue == tr(
                        .keyDashboardMenuBarPageIconDisplayDelayDescription,
                        language: language
                    )
                },
                "delay subtitle for (language)"
            )
            XCTAssertFalse(delayPopup.itemTitles.contains { $0.hasPrefix("⟦") })

            modePopup.selectItem(at: 1)
            relay.menuBarIconDisplayMode(modePopup)
            window.layoutIfNeeded()
            XCTAssertEqual(preferences.menuBarIconDisplayMode, .onlyWhileRunning)
            XCTAssertFalse(
                delayRow.isHidden,
                "changing to Only While Running reveals the delay selector immediately in (language)"
            )
            XCTAssertTrue(delayPopup.isEnabled)
            XCTAssertEqual(previewSeparators.map(\.isHidden), [false])

            delayPopup.selectItem(at: 0)
            relay.menuBarIconDisplayDelay(delayPopup)
            XCTAssertEqual(preferences.menuBarIconDisplayDelay, .zeroSeconds)
            XCTAssertEqual(
                defaults.string(forKey: AppPreferences.menuBarIconDisplayDelayKey),
                MenuBarIconDisplayDelay.zeroSeconds.rawValue
            )

            delayPopup.selectItem(at: MenuBarIconDisplayDelay.allCases.count - 1)
            relay.menuBarIconDisplayDelay(delayPopup)
            XCTAssertEqual(preferences.menuBarIconDisplayDelay, .threeMinutes)
            XCTAssertEqual(
                defaults.string(forKey: AppPreferences.menuBarIconDisplayDelayKey),
                MenuBarIconDisplayDelay.threeMinutes.rawValue
            )

            preferences.menuBarIconDisplayMode = .alwaysVisible
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
            window.layoutIfNeeded()
            XCTAssertFalse(delayRow.isHidden)
            XCTAssertFalse(delayPopup.isEnabled)

            relay.onToggle = { identifier, enabled in
                guard identifier == "showMenuBarIcon" else { return }
                preferences.showMenuBarIcon = enabled
                controller.refresh(
                    snapshot: snapshot,
                    preferences: preferences,
                    menuBarSnapshot: { $0 },
                    iconImage: nil
                )
            }
            taskStatusSwitch.state = .off
            relay.toggle(taskStatusSwitch)
            window.layoutIfNeeded()
            XCTAssertFalse(taskStatusRow.isHidden)
            XCTAssertFalse(animationRow.isHidden)
            XCTAssertFalse(animationSwitch.isEnabled)
            XCTAssertFalse(modeRow.isHidden)
            XCTAssertFalse(delayPopup.isEnabled)
            XCTAssertEqual(iconTaskStatusSeparators.map(\.isHidden), [false])

            taskStatusSwitch.state = .on
            relay.toggle(taskStatusSwitch)
            window.layoutIfNeeded()
            XCTAssertFalse(animationRow.isHidden)
            XCTAssertFalse(modeRow.isHidden)
            XCTAssertTrue(animationSwitch.isEnabled)
            XCTAssertFalse(delayPopup.isEnabled)

            let rebuiltPage = DashboardMenuBarPage().make(.init(
                preferences: AppPreferences(defaults: defaults),
                snapshot: snapshot,
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: DashboardPreferencePageRelay(),
                statusItemVisibility: .unknown
            ))
            let rebuiltDelayPopup = try XCTUnwrap(
                descendants(of: rebuiltPage)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconDisplayDelayIdentifier }
            )
            XCTAssertEqual(rebuiltDelayPopup.indexOfSelectedItem, 5)
            window.contentView = nil
        }
    }

    func testMenuBarDisplayAndHideDelayStayIndependentOfTaskStatusIcon() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.MenuBarDisplayIndependent.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.showMenuBarIcon = true
        preferences.menuBarIconDisplayMode = .onlyWhileRunning
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let controller = DashboardMenuBarPage()
        let relay = DashboardPreferencePageRelay()
        relay.onToggle = { identifier, enabled in
            guard identifier == "showMenuBarIcon" else { return }
            preferences.showMenuBarIcon = enabled
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil,
                statusItemVisibility: .hiddenByMenuBarSpace
            )
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay,
            statusItemVisibility: .hiddenByMenuBarSpace
        ))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        defer {
            window.contentView = nil
            window.orderOut(nil)
        }
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()
        SettingsRowView.flushPendingWrappingHeightCommits(in: page)
        window.layoutIfNeeded()
        SettingsRowView.flushPendingWrappingHeightCommits(in: page)
        window.layoutIfNeeded()

        let modePopup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconDisplayModeIdentifier }
        )
        let modeRow = try XCTUnwrap(SettingsRowView.enclosing(modePopup))
        let delayPopup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconDisplayDelayIdentifier }
        )
        let delayRow = try XCTUnwrap(SettingsRowView.enclosing(delayPopup))
        let taskStatusSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == "showMenuBarIcon" }
        )
        let animationSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == "animateCodexActivity" }
        )
        let animationRow = try XCTUnwrap(SettingsRowView.enclosing(animationSwitch))
        let overflowRow = try XCTUnwrap(
            descendant(withIdentifier: DashboardMenuBarPage.overflowWarningRowIdentifier, in: page)
        )
        let runtimeRow = try XCTUnwrap(
            descendant(withIdentifier: DashboardMenuBarPage.runtimeOnlyWarningRowIdentifier, in: page)
        )
        let previewSection = try XCTUnwrap(SettingsSectionView.enclosing(modeRow))
        let previewRows = previewSection.contentViews
        XCTAssertEqual(previewRows.count, 2)
        XCTAssertTrue(previewRows[0] === modeRow)
        XCTAssertTrue(previewRows[1] === delayRow)
        XCTAssertFalse(SettingsSectionView.enclosing(overflowRow) === previewSection)
        XCTAssertFalse(modeRow.isHidden)
        XCTAssertFalse(overflowRow.isHidden)
        XCTAssertTrue(runtimeRow.isHidden)
        XCTAssertFalse(delayRow.isHidden)

        let iconTaskStatusSection = try XCTUnwrap(SettingsSectionView.enclosing(animationRow))
        XCTAssertFalse(
            iconTaskStatusSection.contentViews.contains { $0 === delayRow },
            "hide delay left Icon & Animation"
        )
        XCTAssertTrue(
            previewRows.contains { $0 === delayRow },
            "hide delay sits in the preview card under menu bar display"
        )

        taskStatusSwitch.state = .off
        relay.toggle(taskStatusSwitch)
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()

        XCTAssertFalse(preferences.showMenuBarIcon)
        XCTAssertFalse(modeRow.isHidden)
        XCTAssertTrue(previewRows[0] === modeRow)
        XCTAssertTrue(previewRows[1] === delayRow)
        XCTAssertFalse(overflowRow.isHidden)
        XCTAssertFalse(delayRow.isHidden)
        XCTAssertFalse(animationRow.isHidden)
        XCTAssertFalse(animationSwitch.isEnabled)
        XCTAssertTrue(delayPopup.isEnabled)
        XCTAssertEqual(iconTaskStatusSection.separators.map(\.isHidden), [false])

        controller.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            statusItemVisibility: .unknown
        )
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()
        XCTAssertFalse(modeRow.isHidden)
        XCTAssertTrue(previewRows[0] === modeRow)
        XCTAssertTrue(previewRows[1] === delayRow)
        XCTAssertTrue(overflowRow.isHidden)
        XCTAssertTrue(runtimeRow.isHidden)
        XCTAssertFalse(delayRow.isHidden)
        XCTAssertEqual(
            previewSection.separators.map(\.isHidden),
            [false]
        )
    }

    func testMenuPageUsesNativeSettingsPrimitivesAndSkipsLegacyCardHeightLoop() throws {
        LunaReserveUserFacing.testOverride = true
        defer { LunaReserveUserFacing.testOverride = nil }
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuNativePrimitives.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        DashboardSettingsLayoutMetrics.reset()
        let controller = DashboardMenuPage()
        let page = controller.make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        defer { controller.teardown() }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 516, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let identifiers = [
            AppPreferences.showQuotaProgressBarKey,
            AppPreferences.showBankedResetKey,
            "showQuickSwitchMenu",
            "showOpenDashboardMenu",
            "showStatusMenu",
            DashboardMenuPage.lunaReserveHideExhaustedQuotaIdentifier
        ]
        for identifier in identifiers {
            let control = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSSwitch }
                    .first { $0.identifier?.rawValue == identifier },
                "missing switch \(identifier)"
            )
            XCTAssertNotNil(
                SettingsRowView.enclosing(control),
                "ordinary Menu row \(identifier) must use SettingsRowView"
            )
            XCTAssertNotNil(
                SettingsSectionView.enclosing(control),
                "Menu section for \(identifier) must use SettingsSectionView"
            )
        }

        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.textLineMeasurements, 0)

        let pageStack = try XCTUnwrap(
            page as? NSStackView,
            "Menu page must return makeSettingsPageContent's section stack"
        )
        XCTAssertFalse(pageStack.arrangedSubviews.isEmpty)
        for sectionView in pageStack.arrangedSubviews {
            let section = try XCTUnwrap(
                sectionView as? SettingsSectionView,
                "SettingsSectionView must be an arranged subview of the page stack, not wrapped in a height host"
            )
            XCTAssertTrue(section.superview === pageStack)
        }
    }

    func testMenuPageOrdinaryNativeRowResizesWithoutParentHeightMeasurement() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuNativeResize.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        DashboardSettingsLayoutMetrics.reset()
        let controller = DashboardMenuPage()
        let page = controller.make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        defer { controller.teardown() }

        let keepOpen = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == "keepMenuOpenAfterRefresh" }
        )
        let row = try XCTUnwrap(SettingsRowView.enclosing(keepOpen))
        let section = try XCTUnwrap(SettingsSectionView.enclosing(keepOpen))
        let card = section.cardView
        XCTAssertTrue(row.superview === card)

        let longDetail = "This Menu settings description must wrap onto additional lines when the dashboard content column is narrow so the native row and card heights follow Auto Layout instead of a parent-measured section height."
        row.detailLabel.stringValue = longDetail
        row.detailLabel.isHidden = false
        if row.detailLabel.superview == nil {
            row.labelsStack.addArrangedSubview(row.detailLabel)
        }
        row.detailLabel.invalidateIntrinsicContentSize()
        row.needsLayout = true

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 1200),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }

        func layout(at width: CGFloat) -> (rowHeight: CGFloat, cardHeight: CGFloat) {
            pinMenuPage(page, in: window, width: width)
            XCTAssertEqual(
                card.frame.height,
                visibleArrangedHeight(in: card),
                accuracy: 1.0
            )
            XCTAssertGreaterThanOrEqual(row.frame.height, SettingsRowView.minimumHeight)
            XCTAssertLessThanOrEqual(row.frame.maxY, card.bounds.maxY + 0.5)
            return (row.frame.height, card.frame.height)
        }

        let wide = layout(at: 880)
        let narrow = layout(at: 516)
        XCTAssertGreaterThan(narrow.rowHeight, wide.rowHeight - 0.5)
        XCTAssertGreaterThanOrEqual(narrow.cardHeight, wide.cardHeight - 0.5)
        XCTAssertGreaterThan(row.detailLabel.preferredMaxLayoutWidth, 1)
        let wideAgain = layout(at: 880)
        XCTAssertEqual(wideAgain.rowHeight, wide.rowHeight, accuracy: 0.5)
        XCTAssertEqual(wideAgain.cardHeight, wide.cardHeight, accuracy: 1.0)
        let narrowAgain = layout(at: 516)
        XCTAssertEqual(narrowAgain.rowHeight, narrow.rowHeight, accuracy: 0.5)
        XCTAssertEqual(narrowAgain.cardHeight, narrow.cardHeight, accuracy: 1.0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
    }

    func testMenuDisplayedColorsAdaptiveAccessoryKeepsReadableLabelsAcrossResize() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuDisplayedColorsAdaptive.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        DashboardSettingsLayoutMetrics.reset()
        let preferences = AppPreferences(defaults: defaults)
        preferences.showQuotaProgressBar = true
        let controller = DashboardMenuPage()
        let page = controller.make(.init(
            preferences: preferences,
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        defer { controller.teardown() }

        let colorButton = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .first { $0.identifier?.rawValue.hasPrefix("quotaProgressColor.") == true }
        )
        let row = try XCTUnwrap(SettingsRowView.enclosing(colorButton))
        let colorControls = try XCTUnwrap(row.accessoryView as? NSStackView)
        let adaptive = try XCTUnwrap(row.accessoryView as? SettingsRowAccessoryLayout)
        let thresholdField = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey }
        )

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 720, height: 1400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        // Measure the document at an exact width without letting AppKit widen
        // the window's root content view to accommodate another settings row.
        let viewport = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 1400))
        window.contentView?.addSubview(viewport)
        viewport.addSubview(page)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: viewport.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: viewport.trailingAnchor),
            page.topAnchor.constraint(equalTo: viewport.topAnchor)
        ])

        func leftoverLabelWidth() -> CGFloat {
            let available = max(0, row.bounds.width - SettingsRowView.horizontalPadding * 2)
            return available - max(1, adaptive.naturalAccessoryWidth) - SettingsRowView.contentSpacing
        }

        func layout(at width: CGFloat) {
            viewport.setFrameSize(NSSize(width: width, height: 1400))
            for _ in 0..<3 { settleNativeSettingsLayout(page, window: window) }
            XCTAssertEqual(row.bounds.width, width, accuracy: 1)
        }

        func assertLabelsStayReadable(at width: CGFloat) {
            let titleFrame = row.titleLabel.convert(row.titleLabel.bounds, to: row)
            XCTAssertGreaterThan(titleFrame.width, 40, "Displayed Colors title must not collapse at \(width)")
            XCTAssertGreaterThan(titleFrame.height, 1, "Displayed Colors title height at \(width)")
            XCTAssertTrue(
                row.bounds.insetBy(dx: 0, dy: -0.5).contains(titleFrame),
                "Displayed Colors title stays inside the row at \(width)"
            )
            XCTAssertGreaterThan(row.titleLabel.preferredMaxLayoutWidth, 40)
            XCTAssertLessThan(
                titleFrame.height,
                90,
                "Displayed Colors title must wrap as readable lines, not a tall per-glyph column at \(width)"
            )
            if !row.detailLabel.isHidden {
                let detailFrame = row.detailLabel.convert(row.detailLabel.bounds, to: row)
                XCTAssertGreaterThan(detailFrame.width, 40, "Displayed Colors subtitle must not collapse at \(width)")
                XCTAssertTrue(
                    row.bounds.insetBy(dx: 0, dy: -0.5).contains(detailFrame),
                    "Displayed Colors subtitle stays inside the row at \(width)"
                )
            }
            let labelsFrame = row.labelsStack.convert(row.labelsStack.bounds, to: row)
            let controlsFrame = colorControls.convert(colorControls.bounds, to: row)
            XCTAssertFalse(
                labelsFrame.intersects(controlsFrame),
                "Displayed Colors labels must not overlap swatches at \(width)"
            )
        }

        layout(at: 720)
        let wideHeight = row.frame.height
        XCTAssertEqual(colorControls.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        XCTAssertGreaterThanOrEqual(leftoverLabelWidth() + 0.5, SettingsRowView.minimumInlineLabelWidth)
        XCTAssertGreaterThanOrEqual(
            row.labelsStack.bounds.width + 0.5,
            SettingsRowView.minimumInlineLabelWidth
        )
        XCTAssertEqual(
            colorControls.bounds.width,
            adaptive.naturalAccessoryWidth,
            accuracy: 2,
            "wide Displayed Colors swatches stay packed at their natural width"
        )
        XCTAssertEqual(
            thresholdField.bounds.width,
            DashboardSettingsComponents.compactNumericWidth(
                for: thresholdField,
                capacityTemplate: DashboardSettingsComponents.amountCapacityTemplate
            ),
            accuracy: 1
        )
        XCTAssertEqual(
            thresholdField.bounds.height,
            thresholdField.cell?.cellSize.height ?? 0,
            accuracy: 1
        )
        assertLabelsStayReadable(at: 720)

        layout(at: 320)
        XCTAssertEqual(
            row.contentStack.orientation,
            .vertical,
            "narrow Displayed Colors must move the color group below the labels; row=\(row.bounds.width), page=\(page.bounds.width), accessory=\(adaptive.naturalAccessoryWidth), label space=\(leftoverLabelWidth())"
        )
        XCTAssertGreaterThanOrEqual(
            row.labelsStack.bounds.width + 0.5,
            SettingsRowView.minimumInlineLabelWidth
        )
        let availableAtNarrow = max(0, row.bounds.width - SettingsRowView.horizontalPadding * 2)
        if availableAtNarrow + 0.5 >= adaptive.naturalAccessoryWidth {
            XCTAssertEqual(
                colorControls.orientation,
                .horizontal,
                "internal color stacking is independent of dedicated-row placement"
            )
        }
        let labelsFrame = row.labelsStack.convert(row.labelsStack.bounds, to: row)
        let controlsFrame = colorControls.convert(colorControls.bounds, to: row)
        XCTAssertLessThanOrEqual(controlsFrame.maxY, labelsFrame.minY + 0.5)
        XCTAssertGreaterThan(row.frame.height, wideHeight - 0.5)
        XCTAssertEqual(
            thresholdField.bounds.width,
            DashboardSettingsComponents.compactNumericWidth(
                for: thresholdField,
                capacityTemplate: DashboardSettingsComponents.amountCapacityTemplate
            ),
            accuracy: 1
        )
        assertLabelsStayReadable(at: 320)

        layout(at: 720)
        XCTAssertEqual(colorControls.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        XCTAssertEqual(row.frame.height, wideHeight, accuracy: 1.0)
        XCTAssertEqual(
            thresholdField.bounds.width,
            DashboardSettingsComponents.compactNumericWidth(
                for: thresholdField,
                capacityTemplate: DashboardSettingsComponents.amountCapacityTemplate
            ),
            accuracy: 1
        )
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        assertLabelsStayReadable(at: 720)
    }

    func testMenuPageDependentRowsKeepTheirHeightWithoutParentHeightMeasurement() throws {
        LunaReserveUserFacing.testOverride = true
        defer { LunaReserveUserFacing.testOverride = nil }
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuNativeCollapse.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        DashboardSettingsLayoutMetrics.reset()
        let preferences = AppPreferences(defaults: defaults)
        preferences.showQuotaProgressBar = true
        preferences.showBankedReset = true
        preferences.showStatusMenu = true
        preferences.menuLunaReserveDisplayMode = .always
        let controller = DashboardMenuPage()
        let page = controller.make(.init(
            preferences: preferences,
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [
                        StatusLink(title: "Status", url: "https://status.example"),
                        StatusLink(title: "Docs", url: "https://docs.example"),
                        StatusLink(title: "API", url: "https://api.example")
                    ],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        defer { controller.teardown() }

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 516, height: 1400),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        pinMenuPage(page, in: window, width: 516)

        func assertCardFollowsVisibleContent(_ card: SettingsSectionCardView, file: StaticString = #filePath, line: UInt = #line) {
            pinMenuPage(page, in: window, width: 516)
            XCTAssertEqual(
                card.frame.height,
                visibleArrangedHeight(in: card),
                accuracy: 1.0,
                file: file,
                line: line
            )
            for view in card.arrangedSubviews where !view.isHidden && view.superview === card {
                XCTAssertGreaterThan(view.frame.height, 0, file: file, line: line)
                XCTAssertLessThanOrEqual(view.frame.maxY, card.bounds.maxY + 0.5, file: file, line: line)
            }
        }

        let progressToggle = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == AppPreferences.showQuotaProgressBarKey }
        )
        let progressSection = try XCTUnwrap(SettingsSectionView.enclosing(progressToggle))
        let progressCard = progressSection.cardView
        XCTAssertEqual(progressSection.contentViews.filter { !$0.isHidden }.count, 2)
        assertCardFollowsVisibleContent(progressCard)
        let progressExpanded = progressCard.frame.height

        preferences.showQuotaProgressBar = false
        controller.refresh(preferences: preferences)
        assertCardFollowsVisibleContent(progressCard)
        XCTAssertEqual(progressSection.contentViews.filter { !$0.isHidden }.count, 2)
        XCTAssertEqual(progressCard.frame.height, progressExpanded, accuracy: 0.5)

        preferences.showQuotaProgressBar = true
        controller.refresh(preferences: preferences)
        assertCardFollowsVisibleContent(progressCard)
        XCTAssertEqual(progressSection.contentViews.filter { !$0.isHidden }.count, 2)
        XCTAssertGreaterThan(progressCard.frame.height, SettingsRowView.minimumHeight + 8)

        let bankedToggle = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == AppPreferences.showBankedResetKey }
        )
        let bankedSection = try XCTUnwrap(SettingsSectionView.enclosing(bankedToggle))
        let bankedCard = bankedSection.cardView
        XCTAssertEqual(bankedSection.contentViews.filter { !$0.isHidden }.count, 4)
        assertCardFollowsVisibleContent(bankedCard)
        let bankedExpanded = bankedCard.frame.height

        preferences.showBankedReset = false
        controller.refresh(preferences: preferences)
        assertCardFollowsVisibleContent(bankedCard)
        XCTAssertEqual(bankedSection.contentViews.filter { !$0.isHidden }.count, 4)
        XCTAssertEqual(bankedCard.frame.height, bankedExpanded, accuracy: 0.5)

        preferences.showBankedReset = true
        controller.refresh(preferences: preferences)
        assertCardFollowsVisibleContent(bankedCard)
        XCTAssertEqual(bankedSection.contentViews.filter { !$0.isHidden }.count, 4)

        let statusToggle = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == "showStatusMenu" }
        )
        let statusSection = try XCTUnwrap(SettingsSectionView.enclosing(statusToggle))
        let statusCard = statusSection.cardView
        let editor = try XCTUnwrap(
            descendants(of: page).compactMap { $0 as? StatusLinksEditorHostingView }.first
        )
        XCTAssertGreaterThan(editor.currentHeight, 1)
        assertCardFollowsVisibleContent(statusCard)
        let statusExpanded = statusCard.frame.height

        controller.updateStatusVisibility(false, animated: false)
        assertCardFollowsVisibleContent(statusCard)
        XCTAssertEqual(editor.currentHeight, editor.layoutHeight, accuracy: 0.5)
        XCTAssertEqual(statusCard.frame.height, statusExpanded, accuracy: 0.5)

        controller.updateStatusVisibility(true, animated: false)
        assertCardFollowsVisibleContent(statusCard)
        XCTAssertEqual(editor.currentHeight, editor.layoutHeight, accuracy: 0.5)
        XCTAssertEqual(statusCard.frame.height, statusExpanded, accuracy: 1.0)

        let lunaHide = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == DashboardMenuPage.lunaReserveHideExhaustedQuotaIdentifier }
        )
        let lunaSection = try XCTUnwrap(SettingsSectionView.enclosing(lunaHide))
        let lunaCard = lunaSection.cardView
        let lunaHideRow = try XCTUnwrap(SettingsRowView.enclosing(lunaHide))
        XCTAssertFalse(lunaHideRow.isHidden)
        assertCardFollowsVisibleContent(lunaCard)
        let lunaExpanded = lunaCard.frame.height

        preferences.menuLunaReserveDisplayMode = .disabled
        controller.refresh(preferences: preferences)
        assertCardFollowsVisibleContent(lunaCard)
        XCTAssertTrue(lunaHideRow.isHidden)
        XCTAssertLessThan(lunaCard.frame.height + 8, lunaExpanded)

        preferences.menuLunaReserveDisplayMode = .always
        controller.refresh(preferences: preferences)
        assertCardFollowsVisibleContent(lunaCard)
        XCTAssertFalse(lunaHideRow.isHidden)

        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
    }

    func testBalanceDisplayThresholdRowUsesSelectedCopyAndPersistsValue() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.BalanceDisplayThreshold.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        var changedValues: [Double] = []
        let pageController = DashboardMenuPage()
        let page = pageController.make(.init(
            preferences: preferences,
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
            },
            onBalanceDisplayThresholdChanged: { value in
                changedValues.append(value)
                preferences.balanceDisplayThreshold = value
            }
        ))

        let labels = descendants(of: page).compactMap { $0 as? NSTextField }
        XCTAssertNil(labels.first { $0.stringValue == "余额显示" })
        XCTAssertEqual(labels.first { $0.stringValue == "进度条" }?.stringValue, "进度条")
        XCTAssertEqual(labels.first { $0.stringValue == "低余额警示阈值" }?.stringValue, "低余额警示阈值")
        XCTAssertEqual(
            labels.first { $0.stringValue == "充值后若余额仍低于此金额，进度条继续显示为红色" }?.stringValue,
            "充值后若余额仍低于此金额，进度条继续显示为红色"
        )

        XCTAssertNil(settingsSection(withTitle: tr(.keyDashboardMenuPageBalanceDisplay), in: page))
        let progressBarSection = try XCTUnwrap(
            settingsSection(withTitle: tr(.keyDashboardMenuPageProgressBar), in: page)
        )
        let progressBarRows = settingsRows(in: progressBarSection)
        XCTAssertEqual(progressBarRows.count, 2)
        let sectionTitles = labels.map(\.stringValue)
        let progressBarIndex = try XCTUnwrap(
            sectionTitles.firstIndex(of: tr(.keyDashboardMenuPageProgressBar))
        )
        let menuBehaviorIndex = try XCTUnwrap(
            sectionTitles.firstIndex(of: tr(.keyDashboardMenuPageMenuBehavior))
        )
        XCTAssertLessThan(progressBarIndex, menuBehaviorIndex)

        guard let field = descendants(of: page)
            .compactMap({ $0 as? NSTextField })
            .first(where: { $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey }) else {
            return XCTFail("Expected balance display threshold field")
        }
        XCTAssertEqual(field.stringValue, "0.10")

        guard let thresholdRow = nativeSettingsRow(enclosing: field),
        let quickSwitch = descendants(of: page)
            .compactMap({ $0 as? NSSwitch })
            .first(where: { $0.identifier?.rawValue == "showQuickSwitchMenu" }),
        let quickSwitchRow = nativeSettingsRow(enclosing: quickSwitch) else {
            return XCTFail("Expected both balance display and dropdown-menu rows")
        }
        let colors = try XCTUnwrap(SettingsSectionView.enclosing(thresholdRow))
        XCTAssertTrue(colors.headingLabel.isHidden)
        XCTAssertEqual(colors.contentViews.count, 3)
        XCTAssertTrue(colors.contentViews.last === thresholdRow)
        XCTAssertEqual(thresholdRow.contentHuggingPriority(for: .vertical), .required)
        XCTAssertEqual(quickSwitchRow.contentHuggingPriority(for: .vertical), .required)
        XCTAssertEqual(
            thresholdRow.constraints.first {
                $0.firstAttribute == .height && $0.relation == .greaterThanOrEqual
            }?.constant,
            quickSwitchRow.constraints.first {
                $0.firstAttribute == .height && $0.relation == .greaterThanOrEqual
            }?.constant,
            "Balance display row must use the same height floor as the dropdown-menu rows"
        )

        field.stringValue = "0.25"
        pageController.controlTextDidEndEditing(
            Notification(name: NSNotification.Name("BalanceBarTests.textDidEndEditing"), object: field)
        )
        XCTAssertEqual(changedValues, [0.25])
        XCTAssertEqual(preferences.balanceDisplayThreshold, 0.25, accuracy: 0.000001)
        XCTAssertEqual(field.stringValue, "0.25")

        field.stringValue = "0"
        pageController.controlTextDidEndEditing(
            Notification(name: NSNotification.Name("BalanceBarTests.textDidEndEditing"), object: field)
        )
        XCTAssertEqual(changedValues, [0.25])
        XCTAssertEqual(field.stringValue, "0.25")
    }

    func testBankedResetDisplayModeSectionSitsBetweenProgressBarAndMenuBehavior() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.BankedResetDisplayMode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuPage()
        let relay = DashboardPreferencePageRelay()
        var changedModes: [CodexBankedResetDisplayMode] = []
        relay.onBankedResetDisplayModeChanged = { mode in
            changedModes.append(mode)
            preferences.menuBankedResetDisplayMode = mode
            controller.refresh(preferences: preferences)
        }

        let page = controller.make(.init(
            preferences: preferences,
            relay: relay,
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        defer { controller.teardown() }

        let labels = descendants(of: page).compactMap { $0 as? NSTextField }.map(\.stringValue)
        let progressBarIndex = try XCTUnwrap(labels.firstIndex(of: "进度条"))
        let bankedResetIndex = try XCTUnwrap(labels.firstIndex(of: "重置卡"))
        let menuBehaviorIndex = try XCTUnwrap(labels.firstIndex(of: "菜单行为"))
        XCTAssertLessThan(progressBarIndex, bankedResetIndex)
        XCTAssertLessThan(bankedResetIndex, menuBehaviorIndex)
        XCTAssertTrue(labels.contains("显示重置卡"))
        XCTAssertTrue(labels.contains("在下拉菜单里显示 Codex 和 Claude 的重置卡"))
        XCTAssertTrue(labels.contains("用第三方 API 时也显示"))
        XCTAssertTrue(labels.contains("显示重置概率"))
        XCTAssertTrue(labels.contains("显示样式"))
        XCTAssertTrue(labels.contains("简洁只显示张数，详细列出每张卡"))

        let popup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuPage.bankedResetDisplayModeIdentifier }
        )
        XCTAssertEqual(popup.itemTitles, ["简洁", "详细"])
        XCTAssertEqual(popup.indexOfSelectedItem, CodexBankedResetDisplayMode.allCases.firstIndex(of: .detailed))
        XCTAssertEqual(
            popup.item(at: 0)?.representedObject as? String,
            CodexBankedResetDisplayMode.compact.rawValue
        )

        popup.selectItem(at: 0)
        _ = NSApp.sendAction(
            try XCTUnwrap(popup.action),
            to: popup.target,
            from: popup
        )
        XCTAssertEqual(changedModes, [.compact])
        XCTAssertEqual(preferences.menuBankedResetDisplayMode, .compact)
        XCTAssertEqual(popup.indexOfSelectedItem, 0)
    }

    func testBankedResetMasterSwitchDisablesDisplayStyleWithoutResettingMode() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.ShowBankedReset.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        XCTAssertTrue(preferences.showBankedReset)
        let controller = DashboardMenuPage()
        let relay = DashboardPreferencePageRelay()
        relay.onToggle = { identifier, enabled in
            if identifier == AppPreferences.showBankedResetKey {
                preferences.showBankedReset = enabled
                controller.refresh(preferences: preferences)
            }
        }
        relay.onBankedResetDisplayModeChanged = { mode in
            preferences.menuBankedResetDisplayMode = mode
            controller.refresh(preferences: preferences)
        }
        let page = controller.make(.init(
            preferences: preferences,
            relay: relay,
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        page.frame = NSRect(x: 0, y: 0, width: 516, height: 900)
        let window = NSWindow(
            contentRect: page.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        window.layoutIfNeeded()
        defer {
            window.contentView = nil
            controller.teardown()
        }

        let bankedResetSection = try XCTUnwrap(
            settingsSection(withTitle: tr(.keyCodexBankedResetTitle), in: page)
        )
        let bankedResetRows = settingsRows(in: bankedResetSection)
        XCTAssertEqual(bankedResetRows.count, 4)
        let rowsStack = try XCTUnwrap(bankedResetRows[0].superview as? NSStackView)
        let separators = rowsStack.arrangedSubviews.compactMap { $0 as? NSBox }
        let toggle = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == AppPreferences.showBankedResetKey }
        )
        XCTAssertTrue(bankedResetRows[0] === nativeSettingsRow(enclosing: toggle))
        XCTAssertTrue(bankedResetRows.allSatisfy { !$0.isHidden })
        XCTAssertTrue(separators.allSatisfy { !$0.isHidden })
        settleNativeSettingsLayout(page, window: window)
        XCTAssertEqual(
            cardHeight(of: rowsStack),
            visibleArrangedHeight(in: rowsStack),
            accuracy: 1.0
        )
        let expandedHeight = cardHeight(of: rowsStack)

        let popup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuPage.bankedResetDisplayModeIdentifier }
        )
        popup.selectItem(at: 0)
        _ = NSApp.sendAction(
            try XCTUnwrap(popup.action),
            to: popup.target,
            from: popup
        )
        XCTAssertEqual(preferences.menuBankedResetDisplayMode, .compact)

        toggle.state = .off
        relay.toggle(toggle)
        settleNativeSettingsLayout(page, window: window)
        XCTAssertFalse(preferences.showBankedReset)
        XCTAssertFalse(bankedResetRows[0].isHidden)
        XCTAssertTrue(bankedResetRows.allSatisfy { !$0.isHidden })
        XCTAssertTrue(separators.allSatisfy { !$0.isHidden })
        XCTAssertFalse(popup.isEnabled)
        let emptySwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == AppPreferences.showEmptyBankedResetKey }
        )
        XCTAssertFalse(emptySwitch.isEnabled)
        XCTAssertEqual(
            cardHeight(of: rowsStack),
            visibleArrangedHeight(in: rowsStack),
            accuracy: 1.0
        )
        XCTAssertEqual(cardHeight(of: rowsStack), expandedHeight, accuracy: 0.5)
        XCTAssertEqual(preferences.menuBankedResetDisplayMode, .compact)
        XCTAssertEqual(popup.indexOfSelectedItem, 0)

        toggle.state = .on
        relay.toggle(toggle)
        settleNativeSettingsLayout(page, window: window)
        XCTAssertTrue(preferences.showBankedReset)
        XCTAssertTrue(bankedResetRows.allSatisfy { !$0.isHidden })
        XCTAssertTrue(separators.allSatisfy { !$0.isHidden })
        XCTAssertEqual(preferences.menuBankedResetDisplayMode, .compact)
        XCTAssertEqual(popup.indexOfSelectedItem, 0)
    }

    func testBankedResetShowToggleLocalizesAcrossSupportedLanguages() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let expectedTitles: [AppLanguage: String] = [
            .simplifiedChinese: "显示重置卡",
            .traditionalChineseTaiwan: "顯示重置卡",
            .traditionalChineseHongKong: "顯示重置卡",
            .english: "Show reset cards"
        ]
        let expectedSubtitles: [AppLanguage: String] = [
            .simplifiedChinese: "在下拉菜单里显示 Codex 和 Claude 的重置卡",
            .traditionalChineseTaiwan: "在下拉選單裡顯示 Codex 和 Claude 的重置卡",
            .traditionalChineseHongKong: "在下拉選單裡顯示 Codex 和 Claude 的重置卡",
            .english: "Show Codex and Claude reset cards in the dropdown menu"
        ]

        // Copy checks cover every language; mounting the page (the costly part) uses the
        // layout samples plus every language with pinned expected copy.
        let mountedLanguages = Set(TestMatrix.representativeLanguages).union(expectedTitles.keys)
        for language in AppLanguage.allCases where language != .system {
            AppLanguage.selected = language
            XCTAssertFalse(
                tr(.keyDashboardMenuPageShowBankedReset, language: language).hasPrefix("⟦"),
                "localized show-reset-card title exists for \(language)"
            )
            XCTAssertFalse(
                tr(.keyDashboardMenuPageShowBankedResetDescription, language: language).hasPrefix("⟦"),
                "localized show-reset-card subtitle exists for \(language)"
            )
            if let expectedTitle = expectedTitles[language] {
                XCTAssertEqual(
                    tr(.keyDashboardMenuPageShowBankedReset, language: language),
                    expectedTitle
                )
            }
            if let expectedSubtitle = expectedSubtitles[language] {
                XCTAssertEqual(
                    tr(.keyDashboardMenuPageShowBankedResetDescription, language: language),
                    expectedSubtitle
                )
            }
            guard mountedLanguages.contains(language) else { continue }

            let suiteName = "DashboardPreferencePagesTests.ShowBankedResetCopy.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let controller = DashboardMenuPage()
            let page = controller.make(.init(
                preferences: AppPreferences(defaults: defaults),
                relay: DashboardPreferencePageRelay(),
                makeStatusLinksEditor: {
                    StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
                },
                onBalanceDisplayThresholdChanged: { _ in }
            ))
            defer {
                controller.teardown()
                defaults.removePersistentDomain(forName: suiteName)
            }

            let section = try XCTUnwrap(
                settingsSection(withTitle: tr(.keyCodexBankedResetTitle, language: language), in: page)
            )
            let rows = settingsRows(in: section)
            XCTAssertEqual(rows.count, 4, "reset-card row count for \(language)")
            let firstRowText = nonEmptyTextFields(in: rows[0])
            XCTAssertTrue(
                firstRowText.contains(tr(.keyDashboardMenuPageShowBankedReset, language: language)),
                "first reset-card row title for \(language)"
            )
            XCTAssertTrue(
                firstRowText.contains(tr(.keyDashboardMenuPageShowBankedResetDescription, language: language)),
                "first reset-card row subtitle for \(language)"
            )
            let secondRowText = nonEmptyTextFields(in: rows[1])
            XCTAssertTrue(
                secondRowText.contains(tr(.keyDashboardMenuPageBankedResetDisplayMode, language: language)),
                "second reset-card row keeps display-style copy for \(language)"
            )
            let dependentTitles: [LocalizationKey] = [
                .keyDashboardMenuPageShowEmptyBankedReset,
                .keyDashboardMenuPageShowNonOfficialBankedReset
            ]
            for (offset, key) in dependentTitles.enumerated() {
                XCTAssertTrue(
                    nonEmptyTextFields(in: rows[offset + 2]).contains(tr(key, language: language)),
                    "reset-card row \(offset + 2) title for \(language)"
                )
            }
            let probabilitySection = try XCTUnwrap(
                settingsSection(withTitle: tr(.keyCodexBankedResetProbabilityPrefix, language: language), in: page),
                "reset-probability section for \(language)"
            )
            let probabilityRows = settingsRows(in: probabilitySection)
            XCTAssertEqual(probabilityRows.count, 2, "reset-probability row count for \(language)")
            XCTAssertTrue(nonEmptyTextFields(in: probabilityRows[0])
                .contains(tr(.keyDashboardMenuPageShowResetProbability, language: language)))
            XCTAssertTrue(nonEmptyTextFields(in: probabilityRows[1])
                .contains(tr(.keyDashboardMenuPageShowNonOfficialResetProbability, language: language)))
        }
    }

    func testNonOfficialResetSettingsHaveLocalizedCopy() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let expected: [AppLanguage: (String, String)] = [
            .simplifiedChinese: ("用第三方 API 时也显示", "用第三方 API 时也显示"),
            .traditionalChineseTaiwan: ("使用第三方 API 時也顯示", "使用第三方 API 時也顯示"),
            .traditionalChineseHongKong: ("使用第三方 API 時也顯示", "使用第三方 API 時也顯示"),
            .english: ("Also show with third-party APIs", "Also show with third-party APIs")
        ]

        for language in AppLanguage.allCases where language != .system {
            let cardTitle = tr(.keyDashboardMenuPageShowNonOfficialBankedReset, language: language)
            let cardDescription = tr(.keyDashboardMenuPageShowNonOfficialBankedResetDescription, language: language)
            let probabilityTitle = tr(.keyDashboardMenuPageShowNonOfficialResetProbability, language: language)
            let probabilityDescription = tr(.keyDashboardMenuPageShowNonOfficialResetProbabilityDescription, language: language)
            XCTAssertFalse(cardTitle.hasPrefix("⟦"), "reset-card title exists for \(language)")
            XCTAssertFalse(cardDescription.hasPrefix("⟦"), "reset-card description exists for \(language)")
            XCTAssertFalse(probabilityTitle.hasPrefix("⟦"), "probability title exists for \(language)")
            XCTAssertFalse(probabilityDescription.hasPrefix("⟦"), "probability description exists for \(language)")
            XCTAssertFalse(tr(.keyDashboardMenuPageShowResetProbability, language: language).hasPrefix("⟦"),
                "reset-probability title exists for \(language)")
            XCTAssertFalse(tr(.keyDashboardMenuPageShowResetProbabilityDescription, language: language).hasPrefix("⟦"),
                "reset-probability description exists for \(language)")
            XCTAssertFalse(tr(.keyDashboardMenuPageShowEmptyBankedReset, language: language).hasPrefix("⟦"),
                "empty reset-card title exists for \(language)")
            XCTAssertFalse(tr(.keyDashboardMenuPageShowEmptyBankedResetDescription, language: language).hasPrefix("⟦"),
                "empty reset-card description exists for \(language)")
            if let copy = expected[language] {
                XCTAssertEqual(cardTitle, copy.0)
                XCTAssertEqual(probabilityTitle, copy.1)
            }
        }
    }

    func testProgressBarSectionLocalizesRowsAndPersistsControlsAcrossSupportedLanguages() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let expectedSectionTitles: [AppLanguage: String] = [
            .simplifiedChinese: "进度条",
            .traditionalChineseTaiwan: "進度條",
            .traditionalChineseHongKong: "進度條",
            .english: "Progress Bar",
            .japanese: "進捗バー",
            .korean: "진행률 막대",
            .spanish: "Barra de progreso",
            .german: "Fortschrittsbalken",
            .french: "Barre de progression",
            .portuguese: "Barra de progresso",
            .russian: "Индикатор выполнения",
            .italian: "Barra di avanzamento"
        ]

        for language in TestMatrix.representativeLanguages {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.ProgressBarSection.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let preferences = AppPreferences(defaults: defaults)
            var thresholdChanges: [Double] = []
            var colorChanges: [QuotaProgressColorConfiguration] = []
            let pageController = DashboardMenuPage()
            let page = pageController.make(.init(
                preferences: preferences,
                relay: DashboardPreferencePageRelay(),
                makeStatusLinksEditor: {
                    StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
                },
                onBalanceDisplayThresholdChanged: { value in
                    thresholdChanges.append(value)
                    preferences.balanceDisplayThreshold = value
                },
                onQuotaProgressColorConfigurationChanged: { mode, configuration in
                    colorChanges.append(configuration)
                    preferences.setQuotaProgressColorConfiguration(configuration, for: mode)
                }
            ))
            defer {
                pageController.teardown()
                defaults.removePersistentDomain(forName: suiteName)
            }

            let labels = descendants(of: page).compactMap { $0 as? NSTextField }
            let labelStrings = labels.map(\.stringValue)
            XCTAssertTrue(
                labelStrings.contains(expectedSectionTitles[language]!),
                "localized progress-bar section title for \(language)"
            )
            for key in [
                LocalizationKey.keyDashboardMenuPageProgressBar,
                .keyDashboardMenuPageShowQuotaProgressBar,
                .keyDashboardMenuPageShowQuotaProgressBarDescription,
                .keyDashboardMenuPageLowBalanceDisplayThreshold,
                .keyDashboardMenuPageAfterARechargeKeepTheProgressBarRedWhileTheBalanceRemainsBelowThisAmount,
                .keyDashboardMenuPageProgressColorRanges,
                .keyDashboardMenuPageProgressColorRangesDescription,
                .keyDashboardMenuPageDisplayedColors,
                .keyDashboardMenuPageDisplayedColorsDescription
            ] {
                XCTAssertFalse(
                    tr(key, language: language).hasPrefix("⟦"),
                    "localized progress-bar copy exists for \(language): \(key.rawValue)"
                )
            }

            XCTAssertNil(
                settingsSection(
                    withTitle: tr(.keyDashboardMenuPageBalanceDisplay, language: language),
                    in: page
                ),
                "shipping builds omit the Reserve-only Balance Display section for \(language)"
            )
            let progressBarSection = try XCTUnwrap(
                settingsSection(withTitle: tr(.keyDashboardMenuPageProgressBar, language: language), in: page)
            )
            let progressBarCard = try XCTUnwrap(SettingsSectionView.enclosing(progressBarSection))
            let colorCard = try XCTUnwrap((page as? NSStackView)?.arrangedSubviews.drop(while: { $0 !== progressBarCard }).dropFirst().first as? SettingsSectionView)
            XCTAssertTrue(colorCard.headingLabel.isHidden)
            let progressBarRows = progressBarCard.contentViews + colorCard.contentViews
            XCTAssertEqual(progressBarRows.count, 5, "Progress Bar row count for \(language)")

            let expectedRows = [
                (
                    tr(.keyDashboardMenuPageShowQuotaProgressBar, language: language),
                    tr(.keyDashboardMenuPageShowQuotaProgressBarDescription, language: language)
                ),
                (
                    tr(.keyDashboardMenuPageShowQuotaPaceIndicator, language: language),
                    tr(.keyDashboardMenuPageShowQuotaPaceIndicatorDescription, language: language)
                ),
                (
                    tr(.keyDashboardMenuPageProgressColorRanges, language: language),
                    tr(.keyDashboardMenuPageProgressColorRangesDescription, language: language)
                ),
                (
                    tr(.keyDashboardMenuPageDisplayedColors, language: language),
                    tr(.keyDashboardMenuPageDisplayedColorsDescription, language: language)
                ),
                (
                    tr(.keyDashboardMenuPageLowBalanceDisplayThreshold, language: language),
                    tr(.keyDashboardMenuPageAfterARechargeKeepTheProgressBarRedWhileTheBalanceRemainsBelowThisAmount, language: language)
                )
            ]
            for (row, expected) in zip(progressBarRows, expectedRows) {
                let rowText = nonEmptyTextFields(in: row)
                XCTAssertTrue(rowText.contains(expected.0), "progress-bar row title for \(language)")
                XCTAssertTrue(rowText.contains(expected.1), "progress-bar row subtitle for \(language)")
            }

            let sectionTitles = labelStrings
            let progressBarIndex = try XCTUnwrap(
                sectionTitles.firstIndex(of: tr(.keyDashboardMenuPageProgressBar, language: language))
            )
            let menuBehaviorIndex = try XCTUnwrap(
                sectionTitles.firstIndex(of: tr(.keyDashboardMenuPageMenuBehavior, language: language))
            )
            XCTAssertLessThan(progressBarIndex, menuBehaviorIndex, "section order for \(language)")

            let thresholdField = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSTextField }
                    .first { $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey }
            )
            let thresholdRow = try XCTUnwrap(
                progressBarRows.first { isDescendant(thresholdField, of: $0) }
            )
            let slider = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? QuotaColorThresholdSlider }
                    .first
            )
            let sliderRow = try XCTUnwrap(
                progressBarRows.first { isDescendant(slider, of: $0) }
            )
            let colorButtons = descendants(of: page)
                .compactMap { $0 as? NSButton }
                .filter { $0.identifier?.rawValue.hasPrefix("quotaProgressColor.") == true }
            XCTAssertEqual(
                Set(colorButtons.compactMap { $0.identifier?.rawValue }),
                Set(QuotaProgressColor.allCases.map { "quotaProgressColor.\($0.rawValue)" })
            )
            XCTAssertTrue(colorButtons.allSatisfy { $0.target === pageController })
            let colorRow = try XCTUnwrap(
                progressBarRows.first { row in colorButtons.contains { isDescendant($0, of: row) } }
            )
            let paceSwitch = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSSwitch }
                    .first { $0.identifier?.rawValue == AppPreferences.showQuotaPaceIndicatorKey }
            )
            let paceRow = try XCTUnwrap(
                progressBarRows.first { isDescendant(paceSwitch, of: $0) }
            )
            XCTAssertEqual(
                progressBarRows.map(ObjectIdentifier.init),
                [progressBarRows[0], paceRow, sliderRow, colorRow, thresholdRow].map(ObjectIdentifier.init)
            )
            XCTAssertTrue(progressBarRows[2] === sliderRow)
            XCTAssertEqual(thresholdField.stringValue, "0.10")
            XCTAssertEqual(slider.configuration, preferences.quotaProgressColorConfiguration)

            thresholdField.stringValue = "0.25"
            pageController.controlTextDidEndEditing(
                Notification(name: NSNotification.Name("BalanceBarTests.progressBarThresholdDidEndEditing"), object: thresholdField)
            )
            XCTAssertEqual(thresholdChanges, [0.25])
            XCTAssertEqual(preferences.balanceDisplayThreshold, 0.25, accuracy: 0.000001)
            XCTAssertEqual(defaults.double(forKey: AppPreferences.balanceDisplayThresholdKey), 0.25, accuracy: 0.000001)

            slider.applyRawThumbValueForTesting(32.6, after: .orange)
            let changedConfiguration = try XCTUnwrap(colorChanges.last)
            XCTAssertEqual(changedConfiguration.orangeUpperBound, 35)
            XCTAssertEqual(preferences.quotaProgressColorConfiguration.orangeUpperBound, 35)
            XCTAssertEqual(defaults.double(forKey: AppPreferences.quotaProgressOrangeUpperBoundKey), 35, accuracy: 0.000001)

            let greenButton = try XCTUnwrap(
                colorButtons.first { $0.identifier?.rawValue == "quotaProgressColor.green" }
            )
            greenButton.state = .off
            _ = NSApp.sendAction(
                try XCTUnwrap(greenButton.action),
                to: greenButton.target,
                from: greenButton
            )
            XCTAssertEqual(colorChanges.count, 2)
            XCTAssertFalse(preferences.quotaProgressColorConfiguration.enabledColors.contains(.green))
            XCTAssertFalse(
                defaults.stringArray(forKey: AppPreferences.quotaProgressEnabledColorsKey)?.contains("green") == true
            )

            pageController.refresh(preferences: AppPreferences(defaults: defaults))
            XCTAssertEqual(thresholdField.stringValue, "0.25")
            XCTAssertEqual(slider.configuration.orangeUpperBound, 35)
            XCTAssertEqual(greenButton.state, .off)
        }
    }

    func testQuotaColorPickerEditsOnlySelectedPaletteWithoutChangingDisplayMode() throws {
        let suite = "DashboardPreferencePagesTests.QuotaColorPicker.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.menuBarQuotaValueMode = .used
        let remaining = QuotaProgressColorConfiguration.default.settingBoundary(after: .red, to: 15)
        preferences.quotaProgressColorConfiguration = remaining
        let controller = DashboardMenuPage()
        defer { controller.teardown() }
        var editedModes: [MenuBarQuotaValueMode] = []
        let page = controller.make(.init(
            preferences: preferences, relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
            },
            onBalanceDisplayThresholdChanged: { _ in },
            onQuotaProgressColorConfigurationChanged: { mode, configuration in
                editedModes.append(mode)
                preferences.setQuotaProgressColorConfiguration(configuration, for: mode)
            }
        ))
        let views = descendants(of: page)
        let picker = try XCTUnwrap(views.compactMap { $0 as? NSPopUpButton }.first {
            $0.identifier?.rawValue == "quotaProgressColorEditingMode"
        })
        let slider = try XCTUnwrap(views.compactMap { $0 as? QuotaColorThresholdSlider }.first)
        let button = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.title == tr(.keyCommonRestoreDefaults) })
        let green = try XCTUnwrap(views.compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == "quotaProgressColor.green" })
        func select(_ index: Int) throws {
            picker.selectItem(at: index)
            XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(picker.action), to: picker.target, from: picker))
        }
        XCTAssertEqual(picker.indexOfSelectedItem, 1)
        XCTAssertEqual(slider.axis, .used)
        try select(0)
        controller.refresh(preferences: preferences)
        XCTAssertEqual(picker.indexOfSelectedItem, 0)
        XCTAssertEqual(slider.axis, .remaining)
        XCTAssertEqual(slider.configuration, remaining)
        XCTAssertEqual(preferences.menuBarQuotaValueMode, .used)
        XCTAssertTrue(editedModes.isEmpty)
        try select(1)
        slider.applyRawThumbValueForTesting(80, after: .red)
        XCTAssertEqual(preferences.quotaProgressColorConfiguration(for: .used).redUpperBound, 20)
        green.state = .off
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(green.action), to: green.target, from: green))
        XCTAssertFalse(preferences.quotaProgressColorConfiguration(for: .used).enabledColors.contains(.green))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(button.action), to: button.target, from: button))
        XCTAssertEqual(preferences.quotaProgressColorConfiguration(for: .used), .default)
        XCTAssertEqual(preferences.quotaProgressColorConfiguration, remaining)
        XCTAssertEqual(editedModes, [.used, .used, .used])
    }

    func testQuotaColorEditControlsMoveBelowTheTextInNarrowGermanAndRussianLayouts() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let suite = "DashboardPreferencePagesTests.QuotaColorWidth.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.menuBarQuotaValueMode = .used
        for language in [AppLanguage.german, .russian] {
            AppLanguage.selected = language
            let controller = DashboardMenuPage()
            defer { controller.teardown() }
            let page = controller.make(.init(
                preferences: preferences, relay: DashboardPreferencePageRelay(),
                makeStatusLinksEditor: {
                    StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
                },
                onBalanceDisplayThresholdChanged: { _ in }
            ))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 516, height: 900),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            defer { window.contentView = nil }
            pinMenuPage(page, in: window, width: 516, height: 900)
            let picker = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSPopUpButton }.first {
                $0.identifier?.rawValue == "quotaProgressColorEditingMode"
            })
            let controls = try XCTUnwrap(picker.superview as? NSStackView)
            let reset = try XCTUnwrap(controls.arrangedSubviews.last as? NSButton)
            let row = try XCTUnwrap(controls.superview)
            let detail = try XCTUnwrap(descendants(of: row).compactMap { $0 as? NSTextField }.first {
                $0.stringValue == tr(.keyDashboardMenuPageProgressColorRangesUsedDescription)
            })
            let slider = try XCTUnwrap(descendants(of: row).compactMap { $0 as? QuotaColorThresholdSlider }.first)
            let initialControlsWidth = controls.bounds.width
            func assertLayout() {
                let detailFrame = detail.convert(detail.bounds, to: row)
                let pickerFrame = picker.convert(picker.bounds, to: row)
                let resetFrame = reset.convert(reset.bounds, to: row)
                let sliderFrame = slider.convert(slider.bounds, to: row)
                if window.frame.width == 516 {
                    XCTAssertGreaterThan(detailFrame.minY, pickerFrame.maxY)
                    XCTAssertGreaterThan(detailFrame.width, 400)
                } else {
                    XCTAssertLessThan(detailFrame.maxX, pickerFrame.minX)
                }
                XCTAssertGreaterThan(pickerFrame.minY, sliderFrame.maxY)
                XCTAssertEqual(resetFrame.minX - pickerFrame.maxX, 8, accuracy: 1)
                XCTAssertEqual(resetFrame.maxX, row.bounds.maxX - SettingsRowView.horizontalPadding, accuracy: 1)
                XCTAssertEqual(controls.bounds.width, initialControlsWidth, accuracy: 1)
                XCTAssertGreaterThan(detailFrame.height, 0)
            }
            for width: CGFloat in [516, 960, 516] {
                window.setContentSize(NSSize(width: width, height: 900))
                window.layoutIfNeeded()
                page.layoutSubtreeIfNeeded()
                assertLayout()
                let detailFrame = detail.convert(detail.bounds, to: row)
                slider.applyRawThumbValueForTesting(80, after: .red)
                slider.applyRawThumbValueForTesting(90, after: .red)
                window.layoutIfNeeded()
                page.layoutSubtreeIfNeeded()
                XCTAssertEqual(detail.convert(detail.bounds, to: row), detailFrame)
                assertLayout()
            }
        }
    }

    private func makeQuotaColorPage(
        _ controller: DashboardMenuPage, preferences: AppPreferences
    ) -> NSView {
        controller.make(.init(
            preferences: preferences, relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
            },
            onBalanceDisplayThresholdChanged: { _ in },
            onQuotaProgressColorConfigurationChanged: { mode, configuration in
                preferences.setQuotaProgressColorConfiguration(configuration, for: mode)
            }
        ))
    }

    func testQuotaColorRangesRowNeverSqueezesItsTitleInAnyLanguage() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let suite = "DashboardPreferencePagesTests.QuotaColorRow.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        for language in AppLanguage.allCases where language != .system {
            AppLanguage.selected = language
            let controller = DashboardMenuPage()
            defer { controller.teardown() }
            let page = makeQuotaColorPage(controller, preferences: preferences)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 516, height: 1400),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            defer { window.contentView = nil }
            let row = try XCTUnwrap(descendants(of: page).compactMap { $0 as? MenuDedicatedControlRow }.first)
            let ranges = try XCTUnwrap(descendants(of: row).compactMap { $0 as? QuotaColorRangesControl }.first)
            let picker = try XCTUnwrap(descendants(of: row).compactMap { $0 as? NSPopUpButton }.first)
            let controls = try XCTUnwrap(picker.superview)
            let lineHeight = try XCTUnwrap(row.titleLabel.cell).cellSize(forBounds: .infinite).height
            var heights: [CGFloat: CGFloat] = [:]
            for width: CGFloat in [516, 574, 1100, 516, 574] {
                pinMenuPage(page, in: window, width: width)
                let message = "\(language) at \(width)"
                func frame(_ view: NSView) -> NSRect { view.convert(view.bounds, to: row) }
                let title = frame(row.titleLabel), detail = frame(row.detailLabel)
                XCTAssertEqual(title.height, lineHeight, accuracy: 1, "\(message): the title wraps")
                if row.stacksTrailingControl {
                    XCTAssertGreaterThanOrEqual(detail.minY, frame(controls).maxY, message)
                } else {
                    XCTAssertLessThanOrEqual(max(title.maxX, detail.maxX), frame(controls).minX, message)
                }
                XCTAssertGreaterThanOrEqual(frame(controls).minY, frame(ranges).maxY, message)
                XCTAssertEqual(frame(controls).maxX, row.bounds.maxX - SettingsRowView.horizontalPadding, accuracy: 1, message)
                XCTAssertGreaterThanOrEqual(frame(ranges).minY, 0, message)
                XCTAssertLessThanOrEqual(title.maxY, row.bounds.maxY, message)
                XCTAssertEqual(row.bounds.height, heights[width] ?? row.bounds.height, accuracy: 0.5, "\(message): resizing back")
                heights[width] = row.bounds.height
                if width == 1100 { XCTAssertFalse(row.stacksTrailingControl, message) }
                if language == .simplifiedChinese { XCTAssertFalse(row.stacksTrailingControl, message) }
                if language == .russian || language == .german, width < 1000 { XCTAssertTrue(row.stacksTrailingControl, message) }
                let stacked = row.stacksTrailingControl
                for index in [1, 0] {
                    picker.selectItem(at: index)
                    XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(picker.action), to: picker.target, from: picker))
                    window.layoutIfNeeded()
                    XCTAssertEqual(row.stacksTrailingControl, stacked, "\(message): the display mode moves the controls")
                }
            }
        }
    }

    func testQuotaColorPercentagesStayAboveTheirKnobsWithoutTouching() throws {
        let suite = "DashboardPreferencePagesTests.QuotaColorCaptions.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = DashboardMenuPage()
        defer { controller.teardown() }
        let page = makeQuotaColorPage(controller, preferences: AppPreferences(defaults: defaults))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 516, height: 1400),
                              styleMask: .borderless, backing: .buffered, defer: false)
        defer { window.contentView = nil }
        let ranges = try XCTUnwrap(descendants(of: page).compactMap { $0 as? QuotaColorRangesControl }.first)
        ranges.captions.animatesForTesting = false
        let all = Set(QuotaProgressColor.allCases)
        let configurations = [all, all.subtracting([.red]), all.subtracting([.orange]), [.red, .green], [.yellow, .green]].flatMap { colors in
            [(5, 10, 15), (10, 25, 50), (45, 50, 55), (85, 90, 95)].map {
                QuotaProgressColorConfiguration(enabledColors: colors, redUpperBound: $0.0, orangeUpperBound: $0.1, yellowUpperBound: $0.2)
            }
        }
        for width: CGFloat in [516, 960] {
            pinMenuPage(page, in: window, width: width)
            for axis in MenuBarQuotaValueMode.allCases {
                ranges.slider.axis = axis
                for configuration in configurations.map({ $0.normalized() }) {
                    ranges.slider.configuration = configuration
                    window.layoutIfNeeded()
                    let message = "\(width) \(axis) \(configuration)"
                    let colors = configuration.enabledColorsInOrder.dropLast()
                    var frames: [NSRect] = []
                    for color in axis == .used ? colors.reversed() : Array(colors) {
                        let value = try XCTUnwrap(configuration.boundary(after: color))
                        XCTAssertEqual(ranges.captions.text(for: color), "\(axis == .used ? 100 - value : value)%", message)
                        frames.append(try XCTUnwrap(ranges.captions.captionFrame(for: color), message))
                        XCTAssertGreaterThanOrEqual(ranges.captions.visibleFrame(for: color).width, frames[frames.count - 1].width, message)
                    }
                    for (left, right) in zip(frames, frames.dropFirst()) {
                        XCTAssertGreaterThanOrEqual(right.minX - left.maxX, 11, message)
                    }
                    XCTAssertGreaterThanOrEqual(try XCTUnwrap(frames.first).minX, 0, message)
                    XCTAssertLessThanOrEqual(try XCTUnwrap(frames.last).maxX, ranges.captions.bounds.maxX, message)
                    for color in QuotaProgressColor.allCases where !colors.contains(color) {
                        XCTAssertNil(ranges.captions.captionFrame(for: color), message)
                    }
                }
            }
        }
    }

    func testSqueezingAColorOutUnchecksItLikeItsCheckbox() throws {
        let suite = "DashboardPreferencePagesTests.QuotaColorRemoval.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for mode in MenuBarQuotaValueMode.allCases {
            let preferences = AppPreferences(defaults: defaults)
            preferences.menuBarQuotaValueMode = mode
            let controller = DashboardMenuPage()
            defer { controller.teardown() }
            let page = makeQuotaColorPage(controller, preferences: preferences)
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 574, height: 1400),
                                  styleMask: .borderless, backing: .buffered, defer: false)
            defer { window.contentView = nil }
            pinMenuPage(page, in: window, width: 574)
            let slider = try XCTUnwrap(descendants(of: page).compactMap { $0 as? QuotaColorThresholdSlider }.first)
            func checkbox(_ color: QuotaProgressColor) throws -> NSButton {
                try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSButton }
                    .first { $0.identifier?.rawValue == "quotaProgressColor.\(color.rawValue)" })
            }
            func toggle(_ color: QuotaProgressColor) throws {
                let button = try checkbox(color)
                button.state = button.state == .on ? .off : .on
                XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(button.action), to: button.target, from: button))
            }
            func saved() -> QuotaProgressColorConfiguration { AppPreferences(defaults: defaults).quotaProgressColorConfiguration(for: mode) }
            func assertRemoved(_ message: String) throws {
                XCTAssertEqual(try checkbox(.red).state, .off, message)
                XCTAssertEqual(slider.nativeSliderBoundaryColors, [.orange, .yellow], message)
                XCTAssertEqual(saved(), slider.configuration, message)
                XCTAssertFalse(saved().enabledColors.contains(.red), message)
            }
            let end: Double = mode == .used ? 100 : 0

            slider.beginTrackingForTesting(.red)
            slider.applyRawThumbValueForTesting(end, after: .red)
            XCTAssertEqual(try checkbox(.red).state, .on)
            slider.finishTrackingForTesting(.red)
            RunLoop.main.run(until: Date().addingTimeInterval(QuotaColorThresholdSlider.landingTime + 0.1))
            try assertRemoved("\(mode) drag")
            try toggle(.red)
            XCTAssertEqual(saved().redUpperBound, 5)

            // The arrow key pointing to red's end of the track.
            let knob = try XCTUnwrap(slider.nativeThumbSliders.first)
            XCTAssertTrue(window.makeFirstResponder(knob))
            let arrow = mode == .used ? "\u{F703}" : "\u{F702}"
            func press(_ knob: NSSlider, _ arrow: String, isRepeat: Bool = false) throws {
                knob.keyDown(with: try XCTUnwrap(NSEvent.keyEvent(
                    with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    characters: arrow, charactersIgnoringModifiers: arrow, isARepeat: isRepeat, keyCode: arrow == "\u{F703}" ? 124 : 123)))
            }
            try press(knob, arrow, isRepeat: true)
            XCTAssertEqual(try checkbox(.red).state, .on, "\(mode): a held key stops before it removes a color")
            try press(knob, arrow)
            try assertRemoved("\(mode) keyboard")
            XCTAssertTrue(window.firstResponder === (try checkbox(.red)))

            // Orange's knob takes yellow's place, so it keeps the focus.
            try toggle(.red)
            slider.configuration = slider.configuration.settingBoundary(after: .orange, to: 45)
            let orange = slider.nativeThumbSliders[1]
            XCTAssertTrue(window.makeFirstResponder(orange))
            try press(orange, mode == .used ? "\u{F702}" : "\u{F703}")
            XCTAssertEqual(try checkbox(.yellow).state, .off, "\(mode)")
            XCTAssertEqual(saved().orangeUpperBound, 50, "\(mode)")
            XCTAssertTrue(window.firstResponder === orange, "\(mode)")
            try toggle(.yellow)

            try toggle(.orange)
            try toggle(.yellow)
            slider.beginTrackingForTesting(.red)
            slider.applyRawThumbValueForTesting(end, after: .red)
            slider.finishTrackingForTesting(.red)
            RunLoop.main.run(until: Date().addingTimeInterval(QuotaColorThresholdSlider.landingTime + 0.1))
            XCTAssertEqual(saved().enabledColors, [.red, .green], "\(mode): two colors always stay")
            XCTAssertEqual(saved().redUpperBound, 5)
        }
    }

    func testProgressBarMasterSwitchDisablesDependentRowsWithoutResettingConfiguration() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.ShowQuotaProgressBar.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        XCTAssertTrue(preferences.showQuotaProgressBar)
        let controller = DashboardMenuPage()
        let relay = DashboardPreferencePageRelay()
        relay.onToggle = { identifier, enabled in
            if identifier == AppPreferences.showQuotaProgressBarKey {
                preferences.showQuotaProgressBar = enabled
                controller.refresh(preferences: preferences)
            }
        }
        var colorChanges: [QuotaProgressColorConfiguration] = []
        let page = controller.make(.init(
            preferences: preferences,
            relay: relay,
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
            },
            onBalanceDisplayThresholdChanged: { _ in },
            onQuotaProgressColorConfigurationChanged: { mode, configuration in
                colorChanges.append(configuration)
                preferences.setQuotaProgressColorConfiguration(configuration, for: mode)
            }
        ))
        page.frame = NSRect(x: 0, y: 0, width: 516, height: 900)
        let window = NSWindow(
            contentRect: page.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        window.layoutIfNeeded()
        defer {
            window.contentView = nil
            controller.teardown()
        }

        let progressBarSection = try XCTUnwrap(
            settingsSection(withTitle: tr(.keyDashboardMenuPageProgressBar), in: page)
        )
        let progressBarRows = settingsRows(in: progressBarSection)
        XCTAssertEqual(progressBarRows.count, 2)
        let rowsStack = try XCTUnwrap(progressBarRows[0].superview as? NSStackView)
        let separators = rowsStack.arrangedSubviews.compactMap { $0 as? NSBox }
        let toggle = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == AppPreferences.showQuotaProgressBarKey }
        )
        XCTAssertTrue(progressBarRows[0] === nativeSettingsRow(enclosing: toggle))
        XCTAssertTrue(progressBarRows.allSatisfy { !$0.isHidden })
        XCTAssertTrue(separators.allSatisfy { !$0.isHidden })
        let expandedHeight = cardHeight(of: rowsStack)

        let slider = try XCTUnwrap(descendants(of: page).compactMap { $0 as? QuotaColorThresholdSlider }.first)
        slider.applyRawThumbValueForTesting(32.6, after: .orange)
        let storedConfiguration = preferences.quotaProgressColorConfiguration
        XCTAssertEqual(storedConfiguration.orangeUpperBound, 35)

        toggle.state = .off
        relay.toggle(toggle)
        window.layoutIfNeeded()
        XCTAssertFalse(preferences.showQuotaProgressBar)
        XCTAssertFalse(progressBarRows[0].isHidden)
        XCTAssertTrue(progressBarRows.allSatisfy { !$0.isHidden })
        XCTAssertTrue(separators.allSatisfy { !$0.isHidden })
        XCTAssertEqual(cardHeight(of: rowsStack), expandedHeight, accuracy: 0.5)
        XCTAssertFalse(slider.isEnabled)
        XCTAssertFalse(try XCTUnwrap(progressBarRows[1] as? SettingsRowView).accessoryView.flatMap { $0 as? NSSwitch }?.isEnabled ?? true)
        XCTAssertEqual(preferences.quotaProgressColorConfiguration, storedConfiguration)

        toggle.state = .on
        relay.toggle(toggle)
        window.layoutIfNeeded()
        XCTAssertTrue(preferences.showQuotaProgressBar)
        XCTAssertTrue(slider.isEnabled)
        XCTAssertTrue(progressBarRows.allSatisfy { !$0.isHidden })
        XCTAssertTrue(separators.allSatisfy { !$0.isHidden })
        XCTAssertEqual(preferences.quotaProgressColorConfiguration, storedConfiguration)
        XCTAssertEqual(slider.configuration, storedConfiguration)
        XCTAssertEqual(colorChanges.last?.orangeUpperBound, 35)
    }

    func testQuotaColorResetButtonIsRegularAndVerticallyCenteredWithTitleAndSubtitle() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.QuotaColorResetAlignment.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let controller = DashboardMenuPage()
        let page = controller.make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        page.frame = NSRect(x: 0, y: 0, width: 516, height: 900)
        let window = NSWindow(
            contentRect: page.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()
        defer {
            window.contentView = nil
            controller.teardown()
        }

        let resetButton = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .first { $0.title == tr(.keyCommonRestoreDefaults) }
        )
        XCTAssertEqual(resetButton.controlSize, .regular)
        XCTAssertEqual(resetButton.bezelStyle, .rounded)
        let row = try XCTUnwrap(resetButton.superview?.superview)
        let title = try XCTUnwrap(
            descendants(of: row)
                .compactMap { $0 as? NSTextField }
                .first { $0.stringValue == tr(.keyDashboardMenuPageProgressColorRanges) }
        )
        let subtitle = try XCTUnwrap(
            descendants(of: row)
                .compactMap { $0 as? NSTextField }
                .first { $0.stringValue == tr(.keyDashboardMenuPageProgressColorRangesDescription) }
        )
        let titleFrame = title.convert(title.bounds, to: row)
        let subtitleFrame = subtitle.convert(subtitle.bounds, to: row)
        let buttonFrame = resetButton.convert(resetButton.bounds, to: row)
        let labelsMidY = (min(titleFrame.minY, subtitleFrame.minY) + max(titleFrame.maxY, subtitleFrame.maxY)) / 2
        XCTAssertEqual(buttonFrame.midY, labelsMidY, accuracy: 0.5)
        XCTAssertGreaterThan(buttonFrame.minX, max(titleFrame.maxX, subtitleFrame.maxX))
        let slider = try XCTUnwrap(descendants(of: row).compactMap { $0 as? QuotaColorThresholdSlider }.first)
        let sliderFrame = slider.convert(slider.bounds, to: row)
        let labelsMinY = min(titleFrame.minY, subtitleFrame.minY)
        let labelsMaxY = max(titleFrame.maxY, subtitleFrame.maxY)
        if row.isFlipped {
            XCTAssertLessThan(labelsMaxY, sliderFrame.minY)
        } else {
            XCTAssertLessThan(sliderFrame.maxY, labelsMinY)
        }
    }

    func testMenuDedicatedControlRowUsesStandardCenteredHeaderBand() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.DedicatedHeaderBand.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let standardController = DashboardMenuBarPage()
        let standardPage = standardController.make(.init(
            preferences: AppPreferences(defaults: defaults),
            snapshot: Snapshot.official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        let dedicatedController = DashboardMenuPage()
        let dedicatedPage = dedicatedController.make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        defer {
            standardController.teardown()
            dedicatedController.teardown()
        }

        let standardWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 516, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let dedicatedWindow = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 516, height: 900),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        defer {
            standardWindow.orderOut(nil)
            dedicatedWindow.orderOut(nil)
        }
        pinMenuPage(standardPage, in: standardWindow, width: 516, height: 900)
        pinMenuPage(dedicatedPage, in: dedicatedWindow, width: 516, height: 900)

        let standardTitle = try XCTUnwrap(
            descendants(of: standardPage)
                .compactMap { $0 as? NSTextField }
                .first { $0.stringValue == tr(.keyDashboardMenuBarPageIconDisplayMode) }
        )
        let standardRow = try XCTUnwrap(SettingsRowView.enclosing(standardTitle))
        let standardDetail = standardRow.detailLabel
        let standardControl = try XCTUnwrap(standardRow.accessoryView)

        let resetButton = try XCTUnwrap(
            descendants(of: dedicatedPage)
                .compactMap { $0 as? NSButton }
                .first { $0.title == tr(.keyCommonRestoreDefaults) }
        )
        let dedicatedRow = try XCTUnwrap(resetButton.superview?.superview)
        let dedicatedTitle = try XCTUnwrap(
            descendants(of: dedicatedRow)
                .compactMap { $0 as? NSTextField }
                .first { $0.stringValue == tr(.keyDashboardMenuPageProgressColorRanges) }
        )
        let dedicatedDetail = try XCTUnwrap(
            descendants(of: dedicatedRow)
                .compactMap { $0 as? NSTextField }
                .first { $0.stringValue == tr(.keyDashboardMenuPageProgressColorRangesDescription) }
        )
        let slider = try XCTUnwrap(
            descendants(of: dedicatedRow).compactMap { $0 as? QuotaColorThresholdSlider }.first
        )

        func headerFrame(title: NSTextField, detail: NSTextField, in row: NSView) -> NSRect {
            let titleFrame = title.convert(title.bounds, to: row)
            let detailFrame = detail.convert(detail.bounds, to: row)
            return NSRect(
                x: min(titleFrame.minX, detailFrame.minX),
                y: min(titleFrame.minY, detailFrame.minY),
                width: max(titleFrame.maxX, detailFrame.maxX) - min(titleFrame.minX, detailFrame.minX),
                height: max(titleFrame.maxY, detailFrame.maxY) - min(titleFrame.minY, detailFrame.minY)
            )
        }

        func visualTopOffset(of point: CGFloat, in row: NSView) -> CGFloat {
            row.isFlipped ? point - row.bounds.minY : row.bounds.maxY - point
        }

        let standardHeader = headerFrame(title: standardTitle, detail: standardDetail, in: standardRow)
        let dedicatedHeader = headerFrame(title: dedicatedTitle, detail: dedicatedDetail, in: dedicatedRow)
        let standardControlFrame = standardControl.convert(standardControl.bounds, to: standardRow)
        let resetFrame = resetButton.convert(resetButton.bounds, to: dedicatedRow)
        XCTAssertEqual(
            visualTopOffset(of: standardHeader.midY, in: standardRow),
            visualTopOffset(of: dedicatedHeader.midY, in: dedicatedRow),
            accuracy: 1,
            "dedicated header must use the same top-relative center as a standard SettingsRowView"
        )
        XCTAssertEqual(
            visualTopOffset(of: standardControlFrame.midY, in: standardRow),
            visualTopOffset(of: resetFrame.midY, in: dedicatedRow),
            accuracy: 1,
            "dedicated trailing action must share the standard header center"
        )
        if dedicatedRow.isFlipped {
            XCTAssertLessThan(dedicatedHeader.maxY, slider.convert(slider.bounds, to: dedicatedRow).minY)
        } else {
            XCTAssertGreaterThan(dedicatedHeader.minY, slider.convert(slider.bounds, to: dedicatedRow).maxY)
        }
    }

    func testLunaReserveMenuDisplaySettingsLocalizePersistAndRevealExhaustedQuotaSwitch() throws {
        LunaReserveUserFacing.testOverride = true
        defer { LunaReserveUserFacing.testOverride = nil }
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.LunaReserveDisplayMode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuPage()
        let relay = DashboardPreferencePageRelay()
        var changedModes: [LunaReserveDisplayMode] = []
        relay.onLunaReserveDisplayModeChanged = { mode in
            changedModes.append(mode)
            preferences.menuLunaReserveDisplayMode = mode
            controller.refresh(preferences: preferences)
        }
        relay.onToggle = { identifier, enabled in
            if identifier == AppPreferences.menuLunaReserveHideExhaustedQuotaKey {
                preferences.menuLunaReserveHideExhaustedQuota = enabled
            }
        }

        let page = controller.make(.init(
            preferences: preferences,
            relay: relay,
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        page.frame = NSRect(x: 0, y: 0, width: 516, height: 900)
        let window = NSWindow(
            contentRect: page.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        window.layoutIfNeeded()
        defer {
            window.contentView = nil
            controller.teardown()
        }

        let displayModeControl = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuPage.lunaReserveDisplayModeIdentifier }
        )
        XCTAssertEqual(
            displayModeControl.itemTitles,
            ["不显示", "额度用完后显示", "始终显示"]
        )
        XCTAssertEqual(displayModeControl.indexOfSelectedItem, 2)
        XCTAssertEqual(
            displayModeControl.action,
            #selector(DashboardPreferencePageRelay.lunaReserveDisplayMode(_:))
        )

        let displayModeRow = try XCTUnwrap(nativeSettingsRow(enclosing: displayModeControl))
        let hideSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == DashboardMenuPage.lunaReserveHideExhaustedQuotaIdentifier }
        )
        let hideRow = try XCTUnwrap(nativeSettingsRow(enclosing: hideSwitch))
        XCTAssertTrue(
            descendants(of: displayModeRow).compactMap { $0 as? NSTextField }.contains {
                $0.stringValue == "Luna 储备额度 显示方式"
            }
        )
        XCTAssertTrue(
            descendants(of: displayModeRow).compactMap { $0 as? NSTextField }.contains {
                $0.stringValue == "选择 Luna 储备额度 在菜单中的显示时机"
            }
        )
        let thresholdField = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey }
        )
        let thresholdRow = try XCTUnwrap(nativeSettingsRow(enclosing: thresholdField))
        let rowsStack = try XCTUnwrap(displayModeRow.superview as? NSStackView)
        let balanceDisplayRows = rowsStack.arrangedSubviews.filter { !($0 is NSBox) }
        let balanceDisplaySeparators = rowsStack.arrangedSubviews.compactMap { $0 as? NSBox }
        XCTAssertEqual(
            balanceDisplayRows.map(ObjectIdentifier.init),
            [displayModeRow, hideRow].map(ObjectIdentifier.init)
        )
        XCTAssertEqual(balanceDisplaySeparators.count, 1)
        XCTAssertFalse(balanceDisplaySeparators[0].isHidden)
        let progressBarSection = try XCTUnwrap(
            settingsSection(withTitle: tr(.keyDashboardMenuPageProgressBar), in: page)
        )
        let colorSection = try XCTUnwrap(SettingsSectionView.enclosing(thresholdRow))
        XCTAssertFalse(colorSection === SettingsSectionView.enclosing(progressBarSection))
        XCTAssertTrue(colorSection.headingLabel.isHidden)
        XCTAssertTrue(colorSection.contentViews.last === thresholdRow)
        XCTAssertFalse(balanceDisplayRows.contains { $0 === thresholdRow })
        XCTAssertEqual(colorSection.contentViews.count, 3)
        XCTAssertFalse(hideRow.isHidden)
        XCTAssertTrue(hideSwitch.isEnabled)
        settleNativeSettingsLayout(page, window: window)
        XCTAssertEqual(
            cardHeight(of: rowsStack),
            visibleArrangedHeight(in: rowsStack),
            accuracy: 1.0
        )

        displayModeControl.selectItem(at: 1)
        relay.lunaReserveDisplayMode(displayModeControl)
        XCTAssertEqual(changedModes, [.whenQuotaExhausted])
        XCTAssertEqual(preferences.menuLunaReserveDisplayMode, .whenQuotaExhausted)
        XCTAssertFalse(hideRow.isHidden)
        XCTAssertTrue(hideSwitch.isEnabled)
        XCTAssertEqual(hideSwitch.state, .off)

        hideSwitch.state = .on
        relay.toggle(hideSwitch)
        XCTAssertTrue(preferences.menuLunaReserveHideExhaustedQuota)

        displayModeControl.selectItem(at: 2)
        relay.lunaReserveDisplayMode(displayModeControl)
        XCTAssertEqual(changedModes, [.whenQuotaExhausted, .always])
        XCTAssertEqual(preferences.menuLunaReserveDisplayMode, .always)
        XCTAssertFalse(hideRow.isHidden)
        XCTAssertTrue(hideSwitch.isEnabled)
        XCTAssertEqual(hideSwitch.state, .on)

        displayModeControl.selectItem(at: 0)
        relay.lunaReserveDisplayMode(displayModeControl)
        settleNativeSettingsLayout(page, window: window)
        XCTAssertEqual(changedModes, [.whenQuotaExhausted, .always, .disabled])
        XCTAssertTrue(hideRow.isHidden)
        XCTAssertFalse(hideSwitch.isEnabled)
        XCTAssertTrue(balanceDisplaySeparators[0].isHidden)
        XCTAssertEqual(
            cardHeight(of: rowsStack),
            visibleArrangedHeight(in: rowsStack),
            accuracy: 1.0
        )
        XCTAssertEqual(
            AppPreferences(defaults: defaults).menuLunaReserveDisplayMode,
            .disabled
        )
        XCTAssertTrue(AppPreferences(defaults: defaults).menuLunaReserveHideExhaustedQuota)

        displayModeControl.selectItem(at: 2)
        relay.lunaReserveDisplayMode(displayModeControl)
        settleNativeSettingsLayout(page, window: window)
        XCTAssertFalse(hideRow.isHidden)
        XCTAssertTrue(hideSwitch.isEnabled)
        XCTAssertFalse(balanceDisplaySeparators[0].isHidden)
        XCTAssertEqual(
            cardHeight(of: rowsStack),
            visibleArrangedHeight(in: rowsStack),
            accuracy: 1.0
        )
        XCTAssertEqual(hideSwitch.state, .on)

        hideSwitch.state = .off
        relay.toggle(hideSwitch)
        XCTAssertFalse(preferences.menuLunaReserveHideExhaustedQuota)
    }

    func testShippingBuildsOmitLunaReserveSettingsAndIgnoreStoredKeys() throws {
        XCTAssertFalse(LunaReserveUserFacing.isEnabled)
        XCTAssertNil(LunaReserveUserFacing.testOverride)

        let suiteName = "DashboardPreferencePagesTests.LunaReserveHidden.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set("always", forKey: AppPreferences.menuLunaReserveDisplayModeKey)
        defaults.set(true, forKey: AppPreferences.menuLunaReserveHideExhaustedQuotaKey)
        defaults.set(true, forKey: AppPreferences.menuBarAutoSwitchLunaReserveKey)
        defaults.set(
            LunaReserveResetTimeMode.lunaReserve.rawValue,
            forKey: AppPreferences.menuBarLunaReserveResetTimeModeKey
        )
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.menuLunaReserveDisplayMode, .always)
        XCTAssertTrue(preferences.menuLunaReserveHideExhaustedQuota)
        XCTAssertTrue(preferences.menuBarAutoSwitchLunaReserve)
        XCTAssertEqual(preferences.menuBarLunaReserveResetTimeMode, .lunaReserve)

        let menuPage = DashboardMenuPage()
        let menuView = menuPage.make(.init(
            preferences: preferences,
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        defer { menuPage.teardown() }

        XCTAssertNil(
            descendants(of: menuView)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuPage.lunaReserveDisplayModeIdentifier }
        )
        XCTAssertNil(
            descendants(of: menuView)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == DashboardMenuPage.lunaReserveHideExhaustedQuotaIdentifier }
        )
        XCTAssertNil(
            settingsSection(withTitle: tr(.keyDashboardMenuPageBalanceDisplay), in: menuView)
        )
        XCTAssertFalse(
            descendants(of: menuView)
                .compactMap { $0 as? NSTextField }
                .contains { $0.stringValue.contains("🌙") }
        )

        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let menuBarPage = DashboardMenuBarPage()
        let menuBarView = menuBarPage.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        XCTAssertNil(
            descendants(of: menuBarView)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.autoSwitchLunaReserveIdentifier }
        )
        XCTAssertNil(
            descendants(of: menuBarView)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.lunaReserveResetTimeModeIdentifier }
        )
        XCTAssertFalse(
            descendants(of: menuBarView)
                .compactMap { $0 as? NSTextField }
                .contains { $0.stringValue.contains("🌙") }
        )
    }

    func testMenuEntryRowsLocalizeSubtitlesAndPreserveControlsAcrossLanguages() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let cases: [(AppLanguage, [String], [String])] = [
            (
                .simplifiedChinese,
                ["打开主窗口", "打开当前 Agent", "打开 CC Switch"],
                ["“打开主窗口”始终显示", "菜单项随当前图标变化，点击打开对应应用或终端", "显示 CC Switch 主窗口"]
            ),
            (
                .traditionalChineseTaiwan,
                ["開啟主視窗", "開啟目前的 Agent", "開啟 CC Switch"],
                ["「開啟主視窗」一律顯示", "選單項目會隨目前圖示變化，點一下即可開啟對應的應用程式或終端機", "顯示 CC Switch 主視窗"]
            ),
            (
                .traditionalChineseHongKong,
                ["開啟主視窗", "開啟目前的 Agent", "開啟 CC Switch"],
                ["「開啟主視窗」一律顯示", "選單項目會隨目前圖示變化，點一下即可開啟對應的應用程式或終端機", "顯示 CC Switch 主視窗"]
            ),
            (
                .japanese,
                ["メインウインドウを開く", "現在の Agent を開く", "CC Switch を開く"],
                ["「メインウインドウを開く」項目は常に表示されます", "メニュー項目は現在のアイコンに合わせて変化し、対応するアプリまたはターミナルを開きます", "CC Switch のメインウインドウを表示"]
            ),
            (
                .english,
                ["Open Main Window", "Open Current Agent", "Open CC Switch"],
                ["The Open Main Window item is always shown", "The menu item follows the current icon and opens the matching app or terminal", "Show the CC Switch main window"]
            )
        ]

        for (language, expectedTitles, expectedSubtitles) in cases {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.MenuEntryRows.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let preferences = AppPreferences(defaults: defaults)
            preferences.showOpenChatGPTMenu = false
            preferences.showOpenCCSwitchMenu = true
            let relay = DashboardPreferencePageRelay()
            let page = DashboardMenuPage().make(.init(
                preferences: preferences,
                relay: relay,
                makeStatusLinksEditor: {
                    StatusLinksEditorHostingView(links: [], onChange: { _, _, _ in }, onAdd: { _ in }, onRemove: { _ in }, onReset: {})
                },
                onBalanceDisplayThresholdChanged: { _ in }
            ))

            let labels = descendants(of: page).compactMap { $0 as? NSTextField }
            let labelStrings = labels.map(\.stringValue)
            for title in expectedTitles {
                XCTAssertTrue(labelStrings.contains(title), "localized title \(title) for \(language)")
            }
            for (title, subtitle) in zip(expectedTitles, expectedSubtitles) {
                guard let subtitleLabel = labels.first(where: { $0.stringValue == subtitle }) else {
                    return XCTFail("Expected localized subtitle \(subtitle) for \(language)")
                }
                XCTAssertFalse(subtitleLabel.isHidden)
                guard let row = nativeSettingsRow(enclosing: subtitleLabel) else {
                    return XCTFail("Expected native row for localized subtitle \(subtitle) for \(language)")
                }
                XCTAssertEqual(nonEmptyTextFields(in: row), [title, subtitle])
                XCTAssertEqual(
                    row.constraints.first {
                        $0.firstAttribute == .height && $0.relation == .greaterThanOrEqual
                    }?.constant,
                    SettingsRowView.minimumHeight
                )
            }

            let legacySubtitles = [
                "balance bar", "顯示CC switch 主面板",
                "显示ChatGPT", "显示CC switch 主面板",
                "CC Switch のメインパネルを表示",
                "显示 ChatGPT 启动项", "Show the ChatGPT launch item", "顯示 ChatGPT 啟動項目", "ChatGPT 起動項目を表示",
                "显示 CC Switch 启动项", "Show the CC Switch launch item", "顯示 CC Switch 啟動項目", "CC Switch 起動項目を表示",
                "显示 OpenCodex 启动项", "Show the OpenCodex launch item", "顯示 OpenCodex 啟動項目", "OpenCodex 起動項目を表示"
            ]
            XCTAssertTrue(
                legacySubtitles.allSatisfy { !labelStrings.contains($0) },
                "legacy menu-entry copy for \(language)"
            )

            let expectedControls: [(String, NSSwitch.StateValue, Bool)] = [
                ("showOpenDashboardMenu", .on, false),
                ("showOpenChatGPTMenu", .off, true),
                ("showOpenCCSwitchMenu", .on, true)
            ]
            XCTAssertFalse(
                labelStrings.contains { $0.localizedCaseInsensitiveContains("OpenCodex") },
                "OpenCodex menu copy must be absent for \(language)"
            )
            XCTAssertTrue(
                descendants(of: page)
                    .compactMap { $0 as? NSSwitch }
                    .filter { $0.identifier?.rawValue == "showOpenCodexMenu" }
                    .isEmpty,
                "OpenCodex switch must be absent for \(language)"
            )
            let switches = descendants(of: page).compactMap { $0 as? NSSwitch }
            for (identifier, state, isEnabled) in expectedControls {
                guard let control = switches.first(where: { $0.identifier?.rawValue == identifier }) else {
                    return XCTFail("Expected menu-entry switch \(identifier) for \(language)")
                }
                XCTAssertEqual(control.state, state, "state for \(identifier) in \(language)")
                XCTAssertEqual(control.isEnabled, isEnabled, "enabled state for \(identifier) in \(language)")
                XCTAssertTrue(control.target === relay, "relay target for \(identifier) in \(language)")
                XCTAssertEqual(control.action, #selector(DashboardPreferencePageRelay.toggle(_:)))
            }
        }
    }

    func testMenuPageStatusLinksCardRemeasuresItsRowAndEditorAcrossVisibilityChanges() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.StatusLinksCard.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.showStatusMenu = true
        let controller = DashboardMenuPage()
        let page = controller.make(.init(
            preferences: preferences,
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                StatusLinksEditorHostingView(
                    links: [StatusLink(title: "Status", url: "https://status.example")],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 516, height: 820),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        defer { window.orderOut(nil) }
        pinMenuPage(page, in: window, width: 516, height: 820)

        let subtitle = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.stringValue == tr(.keyDashboardMenuPageShowCustomizableServiceStatusLinks) }
        )
        let statusRow = try XCTUnwrap(nativeSettingsRow(enclosing: subtitle))
        let rowsStack = try XCTUnwrap(statusRow.superview as? NSStackView)
        let card = try XCTUnwrap(
            SettingsSectionView.enclosing(statusRow)?.cardView ?? rowsStack.superview
        )
        let editor = try XCTUnwrap(descendants(of: page).compactMap { $0 as? StatusLinksEditorHostingView }.first)
        let statusSwitch = try XCTUnwrap(
            descendants(of: statusRow)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == "showStatusMenu" }
        )
        let separators = rowsStack.arrangedSubviews.compactMap { $0 as? NSBox }
        XCTAssertEqual(separators.count, 1)
        XCTAssertFalse(separators[0].isHidden)
        XCTAssertFalse(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .contains { $0.stringValue == tr(.keyDashboardMenuPageStatusLinks) }
        )
        let quickLinkSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == "showOpenDashboardMenu" }
        )
        let quickLinkRow = try XCTUnwrap(nativeSettingsRow(enclosing: quickLinkSwitch))
        let quickLinkRowsStack = try XCTUnwrap(quickLinkRow.superview as? NSStackView)
        XCTAssertFalse(quickLinkRowsStack === rowsStack)
        let statusLabels = statusRow.labelsStack

        func layout(at width: CGFloat) -> (statusRowHeight: CGFloat, cardHeight: CGFloat) {
            pinMenuPage(page, in: window, width: width, height: 820)
            XCTAssertEqual(
                card.frame.height,
                visibleArrangedHeight(in: rowsStack),
                accuracy: 4
            )
            let statusLabelsFrame = statusLabels.convert(statusLabels.bounds, to: statusRow)
            let statusSwitchFrame = statusSwitch.convert(statusSwitch.bounds, to: statusRow)
            if statusSwitchFrame.maxY <= statusLabelsFrame.minY + 0.5 {
                XCTAssertGreaterThan(statusRow.frame.height, DashboardSettingsComponents.standardRowHeight)
            } else {
                XCTAssertEqual(statusSwitchFrame.midY, statusRow.bounds.midY, accuracy: 0.5)
            }
            XCTAssertEqual(editor.frame.height, editor.currentHeight, accuracy: 0.5)
            return (statusRow.frame.height, card.frame.height)
        }

        let longSubtitle = "This status-link summary is intentionally long so the Status Links row must reflow its switch without truncating the complete text after every width and content transition."
        func applySubtitle(_ text: String) {
            subtitle.stringValue = text
            subtitle.preferredMaxLayoutWidth = 0
            subtitle.invalidateIntrinsicContentSize()
            statusRow.invalidateIntrinsicContentSize()
            statusRow.needsLayout = true
            SettingsSectionView.enclosing(statusRow)?.cardView.invalidateHostedSettingsRowHeight()
        }
        applySubtitle(longSubtitle)
        let narrow = layout(at: 516)
        XCTAssertFalse(subtitle.usesSingleLineMode)
        XCTAssertEqual(subtitle.lineBreakMode, .byWordWrapping)
        XCTAssertEqual(
            subtitle.maximumNumberOfLines,
            DashboardSettingsComponents.settingsSubtitleMaximumNumberOfLines,
            "status subtitle remains uncapped so the complete text is measurable"
        )
        XCTAssertTrue(subtitle.cell?.wraps == true)
        XCTAssertGreaterThan(narrow.statusRowHeight, 62)
        let wide = layout(at: 740)
        XCTAssertLessThan(wide.statusRowHeight, narrow.statusRowHeight)
        XCTAssertLessThan(wide.cardHeight, narrow.cardHeight)
        let narrowAgain = layout(at: 516)
        XCTAssertEqual(narrowAgain.statusRowHeight, narrow.statusRowHeight, accuracy: 0.5)
        XCTAssertEqual(narrowAgain.cardHeight, narrow.cardHeight, accuracy: 0.5)

        applySubtitle("Short status summary")
        let short = layout(at: 516)
        XCTAssertLessThan(short.statusRowHeight, narrow.statusRowHeight)
        applySubtitle(longSubtitle)
        let restored = layout(at: 516)
        XCTAssertEqual(restored.statusRowHeight, narrow.statusRowHeight, accuracy: 0.5)
        XCTAssertEqual(restored.cardHeight, narrow.cardHeight, accuracy: 0.5)

        for visible in [false, true, false, true, false, true] {
            controller.updateStatusVisibility(visible, animated: false)
            XCTAssertFalse(separators[0].isHidden)
            XCTAssertEqual(editor.isEditingEnabled, visible)
            XCTAssertEqual(editor.resetButtonForTesting.isEnabled, visible)
            XCTAssertEqual(layout(at: 516).cardHeight, restored.cardHeight, accuracy: 0.5)
        }
        XCTAssertEqual(editor.currentHeight, editor.layoutHeight, accuracy: 0.5)
        XCTAssertEqual(
            card.frame.height,
            visibleArrangedHeight(in: rowsStack),
            accuracy: 4
        )
    }

    func testMenuPageCreatesOneStatusLinksEditorEvenWhenDisabled() {
        let suiteName = "DashboardPreferencePagesTests.StatusLinksLazy.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.showStatusMenu = false
        var editorCreationCount = 0
        let controller = DashboardMenuPage()
        _ = controller.make(.init(
            preferences: preferences,
            relay: DashboardPreferencePageRelay(),
            makeStatusLinksEditor: {
                editorCreationCount += 1
                return StatusLinksEditorHostingView(
                    links: [],
                    onChange: { _, _, _ in },
                    onAdd: { _ in },
                    onRemove: { _ in },
                    onReset: {}
                )
            },
            onBalanceDisplayThresholdChanged: { _ in }
        ))
        XCTAssertEqual(editorCreationCount, 1)

        controller.updateStatusVisibility(true, animated: false)
        XCTAssertEqual(editorCreationCount, 1)
        controller.updateStatusVisibility(false, animated: false)
        controller.updateStatusVisibility(true, animated: false)
        XCTAssertEqual(editorCreationCount, 1)
        controller.teardown()
    }

    func testMenuBarPreviewPresentationUsesSharedSnapshotValues() {
        let snapshot = Snapshot.official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1))
        let presentation = DashboardMenuBarPage.presentation(
            for: snapshot,
            showAmount: true,
            showReset: true,
            resolving: { $0 }
        )

        XCTAssertEqual(presentation.primary, snapshot.menuBarPrimary)
        XCTAssertEqual(presentation.secondary, snapshot.menuBarSecondary)
        XCTAssertTrue(presentation.hasSecondary)
        XCTAssertFalse(presentation.isBalance)
    }

    func testMenuBarOverflowWarningUsesInjectedVisibilityAndAllSupportedLocalizations() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let cases: [(AppLanguage, String, String)] = [
            (.simplifiedChinese, "菜单栏空间不足，BalanceBar 暂时不可见；请关闭或移除部分菜单栏图标后重试。", "打开设置"),
            (.english, "Menu bar space is full, so BalanceBar is temporarily hidden; hide or remove some menu bar icons and try again.", "Open Settings"),
            (.traditionalChineseTaiwan, "選單列空間不足，BalanceBar 暫時不可見；請關閉或移除部分選單列圖示後重試。", "開啟設定"),
            (.traditionalChineseHongKong, "選單列空間不足，BalanceBar 暫時不可見；請關閉或移除部分選單列圖示後再試。", "開啟設定"),
            (.japanese, "メニューバーの空き容量が不足しているためBalanceBarは一時的に非表示です。ほかのメニューバーアイコンを隠すか削除してから再試行してください。", "設定を開く"),
            (.korean, "메뉴 막대 공간이 부족하여 BalanceBar가 일시적으로 숨겨졌습니다; 일부 메뉴 막대 아이콘을 숨기거나 제거한 후 다시 시도하세요.", "설정 열기"),
            (.spanish, "No queda espacio en la barra de menús, por lo que BalanceBar está oculto temporalmente; oculta o elimina algunos iconos de la barra de menús y vuelve a intentarlo.", "Abrir ajustes"),
            (.german, "Der Platz in der Menüleiste ist voll, daher ist BalanceBar vorübergehend ausgeblendet; weitere Menüleistensymbole ausblenden oder entfernen und erneut versuchen.", "Einstellungen öffnen")
        ]
        XCTAssertEqual(
            DashboardMenuBarPage.systemMenuBarSettingsURL.absoluteString,
            "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension"
        )

        for (language, expectedText, expectedButtonTitle) in cases {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.MenuBarOverflowWarning.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let controller = DashboardMenuBarPage()
            let relay = DashboardPreferencePageRelay()
            var openCount = 0
            relay.onOpenSystemMenuBarSettings = { openCount += 1 }
            let page = controller.make(.init(
                preferences: AppPreferences(defaults: defaults),
                snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: relay,
                statusItemVisibility: .hiddenByMenuBarSpace
            ))
            let warningLabel = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSTextField }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.overflowWarningIdentifier }
            )
            let warningRow = try XCTUnwrap(
                descendants(of: page)
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.overflowWarningRowIdentifier }
            )

            XCTAssertEqual(warningLabel.stringValue, expectedText)
            XCTAssertFalse(warningLabel.isHidden)
            XCTAssertFalse(warningRow.isHidden)
            XCTAssertFalse(warningLabel.usesSingleLineMode)
            XCTAssertEqual(warningLabel.maximumNumberOfLines, 0)
            XCTAssertEqual(warningLabel.lineBreakMode, .byWordWrapping)
            XCTAssertEqual(warningLabel.font?.pointSize ?? .nan, 12, accuracy: 0.001)
            let warningRowHeight = try XCTUnwrap(
                warningRow.constraints.first {
                    $0.firstAttribute == .height && $0.relation == .equal
                }?.constant
            )
            XCTAssertEqual(warningRowHeight, DashboardSettingsComponents.standardRowHeight)

            let settingsButton = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSButton }
                    .first {
                        $0.identifier?.rawValue == DashboardMenuBarPage.overflowWarningSettingsButtonIdentifier
                    }
            )
            XCTAssertEqual(settingsButton.title, expectedButtonTitle)
            XCTAssertEqual(settingsButton.bezelStyle, .rounded)
            XCTAssertEqual(settingsButton.controlSize, .regular)
            XCTAssertEqual(
                settingsButton.action,
                #selector(DashboardPreferencePageRelay.openSystemMenuBarSettings(_:))
            )
            XCTAssertTrue(settingsButton.target === relay)
            XCTAssertFalse(warningRow.isHidden)
            settingsButton.performClick(nil)
            XCTAssertEqual(openCount, 1)

            let snapshot = Snapshot.official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1))
            controller.refresh(
                snapshot: snapshot,
                preferences: AppPreferences(defaults: defaults),
                menuBarSnapshot: { $0 },
                iconImage: nil,
                statusItemVisibility: .visible
            )
            XCTAssertTrue(warningLabel.isHidden)
            XCTAssertTrue(warningRow.isHidden)
            XCTAssertTrue(warningRow.isHidden)

            controller.refresh(
                snapshot: snapshot,
                preferences: AppPreferences(defaults: defaults),
                menuBarSnapshot: { $0 },
                iconImage: nil,
                statusItemVisibility: .unknown
            )
            XCTAssertTrue(warningLabel.isHidden)
            XCTAssertTrue(warningRow.isHidden)
            XCTAssertTrue(warningRow.isHidden)
        }
    }

    func testMenuBarPreviewShowsIndependentWarningsAndDynamicSeparators() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuBarPreviewWarnings.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let controller = DashboardMenuBarPage()
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay(),
            statusItemVisibility: .unknown
        ))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 520),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        defer {
            window.contentView = nil
            window.orderOut(nil)
        }
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()
        SettingsRowView.flushPendingWrappingHeightCommits(in: page)
        window.layoutIfNeeded()

        let overflowRow = try XCTUnwrap(
            descendant(withIdentifier: DashboardMenuBarPage.overflowWarningRowIdentifier, in: page)
        )
        let runtimeRow = try XCTUnwrap(
            descendant(withIdentifier: DashboardMenuBarPage.runtimeOnlyWarningRowIdentifier, in: page)
        )
        let previewSection = try XCTUnwrap(SettingsSectionView.enclosing(overflowRow))
        let previewCard = previewSection.cardView
        let separators = previewSection.separators
        XCTAssertEqual(separators.count, 2)
        let previewRows = previewSection.contentViews
        let iconDisplayModeControl = try XCTUnwrap(
            descendant(withIdentifier: AppPreferences.menuBarIconDisplayModeKey, in: page)
        )
        let iconDisplayModeRow = try XCTUnwrap(SettingsRowView.enclosing(iconDisplayModeControl))
        let iconDisplayDelayControl = try XCTUnwrap(
            descendant(withIdentifier: AppPreferences.menuBarIconDisplayDelayKey, in: page)
        )
        let iconDisplayDelayRow = try XCTUnwrap(SettingsRowView.enclosing(iconDisplayDelayControl))
        XCTAssertEqual(previewRows.count, 3)
        XCTAssertFalse(SettingsSectionView.enclosing(iconDisplayModeRow) === previewSection)
        XCTAssertTrue(SettingsSectionView.enclosing(iconDisplayModeRow) === SettingsSectionView.enclosing(iconDisplayDelayRow))
        XCTAssertTrue(previewRows[1] === overflowRow)
        XCTAssertTrue(previewRows[2] === runtimeRow)
        XCTAssertFalse(iconDisplayDelayRow.isHidden)

        let cases: [(StatusItemVisibility, Bool, Bool, [Bool])] = [
            (.unknown, false, false, [true, true]),
            (.hiddenByMenuBarSpace, true, false, [false, true]),
            (.hiddenByRuntimePolicy, false, true, [false, true]),
            (.hiddenByMenuBarSpaceAndRuntimePolicy, true, true, [false, false])
        ]
        var collapsedCardHeight: CGFloat = 0
        var expandedCardHeight: CGFloat = 0
        for (visibility, showsOverflow, showsRuntime, separatorHidden) in cases {
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil,
                statusItemVisibility: visibility
            )
            window.layoutIfNeeded()
            page.layoutSubtreeIfNeeded()
            SettingsRowView.flushPendingWrappingHeightCommits(in: page)
            window.layoutIfNeeded()

            XCTAssertEqual(overflowRow.isHidden, !showsOverflow)
            XCTAssertEqual(runtimeRow.isHidden, !showsRuntime)
            XCTAssertEqual(separators.map(\.isHidden), separatorHidden)
            assertNativeSectionCardLayout(previewSection)
            if visibility == .unknown {
                collapsedCardHeight = previewCard.frame.height
            }
            if visibility == .hiddenByMenuBarSpaceAndRuntimePolicy {
                expandedCardHeight = previewCard.frame.height
            }
        }
        XCTAssertGreaterThan(expandedCardHeight, collapsedCardHeight + 8)
        controller.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            statusItemVisibility: .unknown
        )
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()
        SettingsRowView.flushPendingWrappingHeightCommits(in: page)
        window.layoutIfNeeded()
        XCTAssertEqual(previewCard.frame.height, collapsedCardHeight, accuracy: 0.5)
        assertNativeSectionCardLayout(previewSection)
    }

    func testRuntimeOnlyWarningIsLocalizedForEveryConcreteSupportedLanguage() {
        let cases: [(AppLanguage, String, String)] = [
            (
                .simplifiedChinese,
                "当前已启用“仅在运行时显示”，任务结束后的隐藏延迟已到期，因此菜单栏图标暂时隐藏。",
                "立即设置"
            ),
            (
                .english,
                "Only While Running is enabled and the post-task hide delay has elapsed, so the menu bar icon is temporarily hidden.",
                "Set Now"
            ),
            (
                .traditionalChineseTaiwan,
                "目前已啟用「僅在執行時顯示」，任務結束後的隱藏延遲已到期，因此選單列圖示暫時隱藏。",
                "立即設定"
            ),
            (
                .traditionalChineseHongKong,
                "目前已啟用「僅在執行時顯示」，任務結束後的隱藏延遲已到期，因此選單列圖示暫時隱藏。",
                "立即設定"
            ),
            (
                .japanese,
                "「実行中のみ表示」が有効で、タスク終了後の非表示までの時間が経過したため、メニューバーアイコンは一時的に非表示です。",
                "今すぐ設定"
            ),
            (
                .korean,
                "실행 중에만 표시가 활성화되어 작업 종료 후 숨김 지연 시간이 지나 메뉴 막대 아이콘이 일시적으로 숨겨졌습니다.",
                "지금 설정"
            ),
            (
                .spanish,
                "Solo durante la ejecución está activado y el retraso para ocultar tras la tarea ha terminado, por lo que el icono de la barra de menús está oculto temporalmente.",
                "Configurar ahora"
            ),
            (
                .german,
                "Nur während der Ausführung ist aktiviert und die Ausblendverzögerung nach der Aufgabe ist abgelaufen. Das Menüleistensymbol ist daher vorübergehend ausgeblendet.",
                "Jetzt festlegen"
            ),
            (
                .french,
                "« Uniquement pendant l’exécution » est activé et le délai de masquage après la tâche est écoulé ; l’icône de la barre des menus est donc temporairement masquée.",
                "Configurer maintenant"
            ),
            (
                .portuguese,
                "Somente durante a execução está ativado e o atraso para ocultar após a tarefa terminou; o ícone da barra de menus está temporariamente oculto.",
                "Configurar agora"
            ),
            (
                .russian,
                "Включён режим «Только во время работы», и задержка скрытия после задачи истекла, поэтому значок в строке меню временно скрыт.",
                "Настроить сейчас"
            ),
            (
                .italian,
                "È attiva l’opzione «Solo durante l’esecuzione» e il ritardo di occultamento dopo l’attività è terminato, quindi l’icona nella barra dei menu è temporaneamente nascosta.",
                "Configura ora"
            )
        ]
        for (language, expectedText, expectedButtonTitle) in cases {
            XCTAssertEqual(
                DashboardMenuBarPage.runtimeOnlyWarningText(for: language),
                expectedText,
                "missing runtime warning localization for \(language.rawValue)"
            )
            XCTAssertEqual(
                DashboardMenuBarPage.runtimeOnlyWarningSettingsButtonText(for: language),
                expectedButtonTitle,
                "missing runtime warning action localization for \(language.rawValue)"
            )
        }
    }

    func testRuntimeOnlyWarningScrollsCurrentPageWithoutOpeningSystemSettings() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuBarRuntimeWarningScroll.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.showMenuBarIcon = true
        preferences.menuBarIconDisplayMode = .onlyWhileRunning
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let controller = DashboardMenuBarPage()
        let relay = DashboardPreferencePageRelay()
        var systemSettingsOpenCount = 0
        relay.onOpenSystemMenuBarSettings = { systemSettingsOpenCount += 1 }
        let content = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay,
            statusItemVisibility: .hiddenByRuntimePolicy
        ))
        let page = DashboardScrollablePageViewController.makePageView(hosting: content)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 520),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        defer {
            window.contentView = nil
            window.orderOut(nil)
        }
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()

        let runtimeButton = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .first {
                    $0.identifier?.rawValue == DashboardMenuBarPage.runtimeOnlyWarningSettingsButtonIdentifier
                }
        )
        let iconDisplayModeControl = try XCTUnwrap(
            descendant(withIdentifier: AppPreferences.menuBarIconDisplayModeKey, in: page)
        )
        let iconDisplayModeRow = try XCTUnwrap(SettingsRowView.enclosing(iconDisplayModeControl))
        let scrollView = try XCTUnwrap(
            descendants(of: page).compactMap { $0 as? NSScrollView }.first
        )
        XCTAssertNotEqual(
            runtimeButton.action,
            #selector(DashboardPreferencePageRelay.openSystemMenuBarSettings(_:))
        )
        XCTAssertFalse(runtimeButton.isHidden)
        XCTAssertEqual(systemSettingsOpenCount, 0)

        runtimeButton.performClick(nil)
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()

        let targetFrame = iconDisplayModeRow.convert(
            iconDisplayModeRow.bounds,
            to: scrollView.contentView
        )
        XCTAssertTrue(
            targetFrame.intersects(scrollView.contentView.bounds),
            "the runtime warning action must reveal the icon display mode row in the current page"
        )
        XCTAssertGreaterThan(
            targetFrame.minY,
            scrollView.contentView.bounds.minY + 20,
            "the runtime warning action should leave space above the target row"
        )
        XCTAssertLessThan(
            targetFrame.maxY,
            scrollView.contentView.bounds.maxY - 20,
            "the runtime warning action should leave space below the target row"
        )
        try assertOrdinaryRevealHighlight(on: iconDisplayModeRow)
        XCTAssertEqual(systemSettingsOpenCount, 0)
    }

    func testMenuBarPendingVisibilityDoesNotRebuildDashboardHierarchy() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuBarPendingVisibility.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let content = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay(),
            statusItemVisibility: .hiddenByMenuBarSpace
        ))
        let pageController = DashboardScrollablePageViewController(wrapping: content)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 740, height: 520),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = pageController
        let page = pageController.view
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()
        SettingsRowView.flushPendingWrappingHeightCommits(in: page)
        window.layoutIfNeeded()

        let warningRow = try XCTUnwrap(
            descendant(
                withIdentifier: DashboardMenuBarPage.overflowWarningRowIdentifier,
                in: page
            )
        )
        let previewSection = try XCTUnwrap(SettingsSectionView.enclosing(warningRow))
        let previewCard = previewSection.cardView
        let separator = try XCTUnwrap(
            previewSection.separators.first
        )
        let scrollView = try XCTUnwrap(
            page.subviews
                .flatMap { descendants(of: $0) }
                .compactMap { $0 as? NSScrollView }
                .first
        )
        let documentView = try XCTUnwrap(scrollView.documentView)
        let initialCardHeight = previewCard.frame.height
        let initialDocumentFrame = documentView.frame
        let initialDocumentBounds = documentView.bounds
        let initialScrollBounds = scrollView.contentView.bounds

        XCTAssertGreaterThan(initialCardHeight, 0)
        XCTAssertGreaterThan(initialDocumentFrame.height, 0)
        XCTAssertFalse(warningRow.isHidden)
        XCTAssertFalse(separator.isHidden)

        // Repeated committed-hidden refreshes model the Dashboard input while
        // the visibility state machine is confirming changing geometry. They
        // must update in place rather than rebuild the warning/card/document
        // hierarchy or move the scroll viewport.
        for _ in 0..<8 {
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil,
                statusItemVisibility: .hiddenByMenuBarSpace
            )
            window.layoutIfNeeded()
            SettingsRowView.flushPendingWrappingHeightCommits(in: page)
            window.layoutIfNeeded()
            XCTAssertEqual(ObjectIdentifier(warningRow), ObjectIdentifier(
                try XCTUnwrap(
                    descendant(
                        withIdentifier: DashboardMenuBarPage.overflowWarningRowIdentifier,
                        in: page
                    )
                )
            ))
            XCTAssertEqual(ObjectIdentifier(previewCard), ObjectIdentifier(
                try XCTUnwrap(SettingsSectionView.enclosing(warningRow)?.cardView)
            ))
            XCTAssertEqual(ObjectIdentifier(scrollView), ObjectIdentifier(
                try XCTUnwrap(
                    page.subviews
                        .flatMap { descendants(of: $0) }
                        .compactMap { $0 as? NSScrollView }
                        .first
                )
            ))
            XCTAssertTrue(scrollView.documentView === documentView)
            XCTAssertFalse(warningRow.isHidden)
            XCTAssertFalse(separator.isHidden)
            XCTAssertEqual(previewCard.frame.height, initialCardHeight, accuracy: 0.5)
            XCTAssertEqual(documentView.frame, initialDocumentFrame)
            XCTAssertEqual(documentView.bounds, initialDocumentBounds)
            XCTAssertEqual(scrollView.contentView.bounds, initialScrollBounds)
        }

        controller.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            statusItemVisibility: .visible
        )
        window.layoutIfNeeded()
        XCTAssertTrue(warningRow.isHidden)
        XCTAssertTrue(separator.isHidden, "Only the preview row remains in this card")

        controller.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            statusItemVisibility: .hiddenByMenuBarSpace
        )
        window.layoutIfNeeded()
        XCTAssertFalse(warningRow.isHidden)
        XCTAssertFalse(separator.isHidden)
        XCTAssertTrue(scrollView.documentView === documentView)
    }

    func testCodexActivityAnimationBelongsToMenuBarWithLocalizedTaskOrientedSectionOrder() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        // Every language: the headings and rows located by title below must translate to
        // distinct strings. This needs no page, so it stays exhaustive.
        for language in AppLanguage.allCases where language != .system {
            let titles = [
                LocalizationKey.keyDashboardMenuBarPagePreview, .keyDashboardMenuBarPageQuotaAndReset,
                .keyDashboardMenuBarPageIconAndTaskStatus, .keyDashboardMenuBarPageLayout,
                .keyDashboardMenuBarPageBalanceAmount, .keyDashboardMenuBarPageResetCountdown,
                .keyDashboardMenuBarPageQuotaDisplayPriority, .keyDashboardMenuBarPageQuotaResetDisplayMode,
                .keyDashboardMenuBarPageCurrentLayout, .keyDashboardMenuBarPageIconDisplayMode,
                .keyDashboardMenuBarPageIconDisplayDelay, .keyDashboardMenuBarPageAgentIcon,
                .keyDashboardMenuBarPagePlayTheIconAnimationWhileATaskIsRunning, .keyDashboardMenuBarPageAnimation
            ].map { tr($0, language: language) }
            XCTAssertEqual(Set(titles).count, titles.count, "menu bar titles collide in \(language)")
        }

        // Section placement does not depend on the language; mount the page for samples only.
        for language in TestMatrix.representativeLanguages {
            AppLanguage.selected = language
            let animationRowTitle = tr(
                .keyDashboardMenuBarPagePlayTheIconAnimationWhileATaskIsRunning,
                language: language
            )
            let animationRowSubtitle = tr(
                .keyDashboardMenuBarPagePlayTheIconAnimationWhileATaskIsRunningDescription,
                language: language
            )
            let suiteName = "DashboardPreferencePagesTests.CodexActivityAnimation.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let preferences = AppPreferences(defaults: defaults)
            let menuBarPage = DashboardMenuBarPage().make(.init(
                preferences: preferences,
                snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: DashboardPreferencePageRelay()
            ))

            let labels = descendants(of: menuBarPage).compactMap { $0 as? NSTextField }
            let labelStrings = labels.map(\.stringValue)
            guard let previewIndex = labelStrings.firstIndex(of: tr(.keyDashboardMenuBarPagePreview, language: language)),
                  let quotaAndResetIndex = labelStrings.firstIndex(of: tr(.keyDashboardMenuBarPageQuotaAndReset, language: language)),
                  let iconAndTaskStatusIndex = labelStrings.firstIndex(of: tr(.keyDashboardMenuBarPageIconAndTaskStatus, language: language)),
                  let layoutIndex = labelStrings.firstIndex(of: tr(.keyDashboardMenuBarPageLayout, language: language)) else {
                defaults.removePersistentDomain(forName: suiteName)
                return XCTFail("Expected menu bar section headings for \(language)")
            }
            let sectionIndices = [
                previewIndex,
                quotaAndResetIndex,
                iconAndTaskStatusIndex,
                layoutIndex
            ]
            XCTAssertEqual(sectionIndices, sectionIndices.sorted())
            XCTAssertEqual(Set(sectionIndices).count, sectionIndices.count)
            let quotaRowTitles = [
                tr(.keyDashboardMenuBarPageBalanceAmount, language: language),
                tr(.keyDashboardMenuBarPageQuotaDisplayPriority, language: language),
                tr(.keyDashboardMenuBarPageResetCountdown, language: language),
                tr(.keyDashboardMenuBarPageQuotaResetDisplayMode, language: language)
            ]
            let quotaRowIndices = quotaRowTitles.compactMap { labelStrings.firstIndex(of: $0) }
            XCTAssertEqual(quotaRowIndices.count, quotaRowTitles.count)
            XCTAssertEqual(quotaRowIndices, quotaRowIndices.sorted())
            let previewRowTitles = [
                tr(.keyDashboardMenuBarPageCurrentLayout, language: language),
                tr(.keyDashboardMenuBarPageIconDisplayMode, language: language),
                tr(.keyDashboardMenuBarPageIconDisplayDelay, language: language)
            ]
            let previewRowIndices = previewRowTitles.compactMap { labelStrings.firstIndex(of: $0) }
            XCTAssertEqual(previewRowIndices.count, previewRowTitles.count)
            XCTAssertEqual(previewRowIndices, previewRowIndices.sorted())
            XCTAssertLessThan(previewIndex, previewRowIndices[0])
            XCTAssertLessThan(previewRowIndices[2], quotaAndResetIndex)
            let iconRowTitles = [
                tr(.keyDashboardMenuBarPageAgentIcon, language: language),
                animationRowTitle,
                tr(.keyDashboardMenuBarPageAnimation, language: language)
            ]
            let iconRowIndices = iconRowTitles.compactMap { labelStrings.firstIndex(of: $0) }
            XCTAssertEqual(iconRowIndices.count, iconRowTitles.count)
            XCTAssertEqual(iconRowIndices, iconRowIndices.sorted())
            XCTAssertFalse(
                labelStrings.contains(tr(.keyDashboardMenuBarPageDisplayItems, language: language)),
                "the legacy mixed display-content heading is no longer shown in \(language)"
            )
            XCTAssertEqual(labelStrings.filter { $0 == animationRowTitle }.count, 1)
            XCTAssertEqual(labelStrings.filter { $0 == animationRowSubtitle }.count, 1)

            let animationSwitches = descendants(of: menuBarPage)
                .compactMap { $0 as? NSSwitch }
                .filter { $0.identifier?.rawValue == "animateCodexActivity" }
            XCTAssertEqual(animationSwitches.count, 1)
            let animationRow = try XCTUnwrap(animationSwitches.first.flatMap(SettingsRowView.enclosing))
            let iconTaskStatusSection = try XCTUnwrap(SettingsSectionView.enclosing(animationRow))
            XCTAssertTrue(
                iconTaskStatusSection.contentViews.contains { $0 === animationRow },
                "animation belongs to Icon & Task Status in \(language)"
            )

            let advancedPage = DashboardAdvancedPage().make(.init(
                relay: DashboardPreferencePageRelay(),
                logViewer: NSView()
            ))
            let advancedLabels = descendants(of: advancedPage).compactMap { $0 as? NSTextField }
            XCTAssertFalse(advancedLabels.contains {
                $0.stringValue == tr(.keyDashboardGeneralAndRefreshPagesCodexTaskStatusDetection, language: language)
            })
            XCTAssertTrue(
                descendants(of: advancedPage)
                    .compactMap { $0 as? NSSwitch }
                    .filter { $0.identifier?.rawValue == "animateCodexActivity" }
                    .isEmpty
            )
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    func testAnimationModeVisibilityFollowsTaskAnimationToggle() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.AnimationVisibility.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let controller = DashboardMenuBarPage()
        let relay = DashboardPreferencePageRelay()
        func refreshPage() {
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        relay.onToggle = { identifier, enabled in
            guard identifier == "animateCodexActivity" else { return }
            preferences.animateCodexActivity = enabled
            refreshPage()
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))

        let animationSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == "animateCodexActivity" }
        )
        let animationModeControl = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeIdentifier }
        )
        let animationModeRow = try XCTUnwrap(SettingsRowView.enclosing(animationModeControl))
        let animationFrameRateRow = try XCTUnwrap(
            descendant(
                withIdentifier: DashboardMenuBarPage.animationFrameRateRowIdentifier,
                in: page
            ) as? SettingsRowView
        )
        let frameRateField = try XCTUnwrap(descendant(
            withIdentifier: DashboardMenuBarPage.animationFrameRateIdentifier, in: animationFrameRateRow
        ) as? NSTextField)
        let frameRateUnit = try XCTUnwrap(descendants(of: animationFrameRateRow).compactMap { $0 as? NSTextField }
            .first { $0.stringValue == tr(.keyDashboardMenuBarPageAnimationFrameRateUnit) })
        let originalUnitColor = frameRateUnit.textColor
        XCTAssertFalse(animationModeRow.isHidden)
        XCTAssertTrue(animationModeControl.isEnabled)
        XCTAssertFalse(animationFrameRateRow.isHidden)

        animationSwitch.state = .off
        relay.toggle(animationSwitch)
        XCTAssertFalse(preferences.animateCodexActivity)
        XCTAssertFalse(animationModeRow.isHidden)
        XCTAssertFalse(animationModeControl.isEnabled)
        XCTAssertFalse(animationFrameRateRow.isHidden)
        XCTAssertEqual(animationModeRow.detailLabel.textColor, .disabledControlTextColor)
        XCTAssertEqual(animationFrameRateRow.titleLabel.textColor, .disabledControlTextColor)
        XCTAssertFalse(frameRateField.isEnabled)
        XCTAssertEqual(frameRateUnit.textColor, .disabledControlTextColor)

        animationSwitch.state = .on
        relay.toggle(animationSwitch)
        XCTAssertTrue(preferences.animateCodexActivity)
        XCTAssertFalse(animationModeRow.isHidden)
        XCTAssertTrue(animationModeControl.isEnabled)
        XCTAssertFalse(animationFrameRateRow.isHidden)
        XCTAssertTrue(frameRateField.isEnabled)
        XCTAssertEqual(frameRateUnit.textColor, originalUnitColor)
    }

    func testMenuBarQuotaRowsFollowVisibilityDependenciesAndRequestedOrder() throws {
        LunaReserveUserFacing.testOverride = true
        defer { LunaReserveUserFacing.testOverride = nil }
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.MenuBarQuotaVisibility.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        let relay = DashboardPreferencePageRelay()
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        func refreshPage() {
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        relay.onToggle = { identifier, enabled in
            switch identifier {
            case "showMenuBarAmount":
                preferences.showMenuBarAmount = enabled
            case "showMenuBarReset":
                preferences.showMenuBarReset = enabled
            case AppPreferences.menuBarAutoSwitchLunaReserveKey:
                preferences.menuBarAutoSwitchLunaReserve = enabled
            default:
                return
            }
            refreshPage()
        }
        relay.onMenuBarLunaReserveResetTimeModeChanged = { mode in
            preferences.menuBarLunaReserveResetTimeMode = mode
            refreshPage()
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))
        page.frame = NSRect(x: 0, y: 0, width: 516, height: 900)
        let window = NSWindow(
            contentRect: page.frame,
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        defer {
            window.contentView = nil
            window.orderOut(nil)
        }

        let amountSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == "showMenuBarAmount" }
        )
        let resetSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == "showMenuBarReset" }
        )
        let autoSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.autoSwitchLunaReserveIdentifier }
        )
        let quotaWindowPopup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.quotaWindowPreferenceIdentifier }
        )
        let quotaResetPopup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.quotaResetDisplayModeIdentifier }
        )
        let lunaReserveResetTimePopup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.lunaReserveResetTimeModeIdentifier }
        )
        let amountRow = try XCTUnwrap(SettingsRowView.enclosing(amountSwitch))
        let resetRow = try XCTUnwrap(SettingsRowView.enclosing(resetSwitch))
        let autoSwitchRow = try XCTUnwrap(SettingsRowView.enclosing(autoSwitch))
        let quotaWindowRow = try XCTUnwrap(SettingsRowView.enclosing(quotaWindowPopup))
        let lunaReserveResetTimeRow = try XCTUnwrap(SettingsRowView.enclosing(lunaReserveResetTimePopup))
        let quotaValuePopup = try XCTUnwrap(
            descendants(of: page).compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.quotaValueModeIdentifier }
        )
        let quotaValueRow = try XCTUnwrap(SettingsRowView.enclosing(quotaValuePopup))
        let quotaResetRow = try XCTUnwrap(SettingsRowView.enclosing(quotaResetPopup))
        let quotaSection = try XCTUnwrap(SettingsSectionView.enclosing(amountRow))
        let resetSection = try XCTUnwrap(SettingsSectionView.enclosing(resetRow))
        XCTAssertEqual(quotaSection.contentViews, [amountRow, quotaValueRow, quotaWindowRow])
        XCTAssertEqual(resetSection.contentViews, [resetRow, quotaResetRow, autoSwitchRow, lunaReserveResetTimeRow])
        let card = resetSection.cardView

        func assertCardLayout() {
            window.layoutIfNeeded()
            SettingsRowView.flushPendingWrappingHeightCommits(in: page)
            window.layoutIfNeeded()
            assertNativeSectionCardLayout(quotaSection)
            assertNativeSectionCardLayout(resetSection)
        }

        XCTAssertTrue((quotaSection.contentViews + resetSection.contentViews).allSatisfy { !$0.isHidden })
        XCTAssertFalse(lunaReserveResetTimePopup.isEnabled)
        assertCardLayout()
        let expandedCardHeight = card.frame.height

        autoSwitch.state = .on
        relay.toggle(autoSwitch)
        XCTAssertTrue(preferences.menuBarAutoSwitchLunaReserve)
        XCTAssertTrue(lunaReserveResetTimePopup.isEnabled)
        XCTAssertEqual(
            lunaReserveResetTimePopup.itemTitles,
            [
                tr(.keyDashboardMenuBarPageLunaReserveResetTimeOriginalQuota),
                tr(
                    .keyDashboardMenuBarPageLunaReserveResetTimeLunaReserve,
                    arguments: [tr(.keyLunaReserveTitle)]
                )
            ]
        )
        lunaReserveResetTimePopup.selectItem(at: 0)
        relay.menuBarLunaReserveResetTimeMode(lunaReserveResetTimePopup)
        XCTAssertEqual(preferences.menuBarLunaReserveResetTimeMode, .originalQuota)
        autoSwitch.state = .off
        relay.toggle(autoSwitch)
        XCTAssertFalse(lunaReserveResetTimePopup.isEnabled)

        amountSwitch.state = .off
        relay.toggle(amountSwitch)
        XCTAssertFalse(resetSwitch.isEnabled)
        XCTAssertTrue(quotaValuePopup.isEnabled)
        XCTAssertTrue(quotaWindowPopup.isEnabled)
        XCTAssertFalse(autoSwitch.isEnabled)
        XCTAssertFalse(quotaResetPopup.isEnabled)
        XCTAssertTrue(resetSection.separators.allSatisfy { !$0.isHidden })
        assertCardLayout()
        XCTAssertEqual(card.frame.height, expandedCardHeight, accuracy: 0.5)

        amountSwitch.state = .on
        relay.toggle(amountSwitch)
        XCTAssertTrue(resetSwitch.isEnabled)
        XCTAssertTrue(autoSwitch.isEnabled)
        XCTAssertTrue(quotaResetPopup.isEnabled)

        resetSwitch.state = .off
        relay.toggle(resetSwitch)
        XCTAssertTrue(quotaWindowPopup.isEnabled)
        XCTAssertFalse(quotaResetPopup.isEnabled)
        XCTAssertEqual(quotaResetRow.titleLabel.textColor, .disabledControlTextColor)
        assertCardLayout()

        resetSwitch.state = .on
        relay.toggle(resetSwitch)
        XCTAssertTrue(quotaResetPopup.isEnabled)
        XCTAssertFalse(lunaReserveResetTimePopup.isEnabled)
        assertCardLayout()
        XCTAssertEqual(card.frame.height, expandedCardHeight, accuracy: 0.5)
    }

    func testQuotaWindowPreferenceSelectorUsesLocalizedOptionsPersistsAndKeepsLayoutStable() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let languages = TestMatrix.representativeLanguages
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: "5-hour",
                daysText: "5 hours",
                reset: "1h0m",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: "7-day",
                daysText: "7 days",
                reset: "1h30m",
                durationSeconds: 604_800
            )
        ]
        let snapshot = Snapshot.official(
            "OpenAI",
            45,
            "7-day",
            "1h30m",
            date,
            windows: windows
        )

        for language in languages {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.QuotaWindowPreference.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let preferences = AppPreferences(defaults: defaults)
            let relay = DashboardPreferencePageRelay()
            var changedPreferences: [OfficialQuotaWindowPreference] = []
            relay.onMenuBarQuotaWindowPreferenceChanged = { preference in
                changedPreferences.append(preference)
                preferences.menuBarQuotaWindowPreference = preference
            }
            let controller = DashboardMenuBarPage()
            let page = DashboardScrollablePageViewController.makePageView(
                hosting: controller.make(.init(
                    preferences: preferences,
                    snapshot: snapshot,
                    menuBarSnapshot: { current in
                        current.menuBarSnapshot(
                            preferredQuotaWindow: preferences.menuBarQuotaWindowPreference
                        )
                    },
                    iconImage: nil,
                    relay: relay
                ))
            )
            page.frame = NSRect(x: 0, y: 0, width: 516, height: 900)
            let window = NSWindow(
                contentRect: page.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentView = page
            window.layoutIfNeeded()

            let popup = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.quotaWindowPreferenceIdentifier }
            )
            XCTAssertEqual(
                popup.itemTitles,
                [
                    tr(.keyDashboardMenuBarPageFiveHourQuota, language: language),
                    tr(.keyDashboardMenuBarPageSevenDayQuota, language: language)
                ]
            )
            if language == .simplifiedChinese {
                XCTAssertEqual(
                    tr(.keyDashboardMenuBarPageQuotaDisplayPriority, language: language),
                    "优先显示额度"
                )
                XCTAssertEqual(
                    tr(.keyDashboardMenuBarPageQuotaDisplayPriorityDescription, language: language),
                    "选择菜单栏和“快速切换”菜单中优先显示 5 小时额度还是 7 日额度"
                )
            }
            XCTAssertFalse(popup.itemTitles.contains { $0.hasPrefix("⟦") })
            XCTAssertEqual(popup.indexOfSelectedItem, 0)
            XCTAssertEqual(
                popup.item(at: 0)?.representedObject as? String,
                OfficialQuotaWindowPreference.fiveHour.rawValue
            )
            XCTAssertEqual(
                popup.item(at: 1)?.representedObject as? String,
                OfficialQuotaWindowPreference.sevenDay.rawValue
            )
            XCTAssertGreaterThanOrEqual(
                popup.constraints
                    .filter { $0.firstAttribute == .width && $0.relation == .greaterThanOrEqual }
                    .map(\.constant)
                    .max() ?? 0,
                ceil(popup.fittingSize.width)
            )

            let selectorRow = try XCTUnwrap(SettingsRowView.enclosing(popup))
            XCTAssertNil(
                descendants(of: page)
                    .compactMap { $0 as? NSSwitch }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.autoSwitchLunaReserveIdentifier }
            )
            XCTAssertNil(
                descendants(of: page)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.lunaReserveResetTimeModeIdentifier }
            )
            let quotaAndResetHeading = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSTextField }
                    .first {
                        $0.stringValue == tr(.keyDashboardMenuBarPageQuotaAndReset, language: language)
                    }
            )
            let quotaSection = try XCTUnwrap(SettingsSectionView.enclosing(selectorRow))
            let quotaRows = quotaSection.contentViews
            XCTAssertEqual(quotaRows.count, 3)
            XCTAssertTrue(
                zip(
                    quotaRows,
                    [
                        try XCTUnwrap(
                            descendants(of: page)
                                .compactMap { $0 as? NSSwitch }
                                .first { $0.identifier?.rawValue == "showMenuBarAmount" }
                                .flatMap(SettingsRowView.enclosing)
                        ),
                        try XCTUnwrap(
                            descendants(of: page)
                                .compactMap { $0 as? NSPopUpButton }
                                .first { $0.identifier?.rawValue == DashboardMenuBarPage.quotaValueModeIdentifier }
                                .flatMap(SettingsRowView.enclosing)
                        ),
                        selectorRow
                    ]
                ).allSatisfy { $0.0 === $0.1 },
                "the first quota card orders usage, percentage, then priority"
            )
            XCTAssertTrue(
                descendants(of: selectorRow)
                    .compactMap { $0 as? NSTextField }
                    .contains {
                        $0.stringValue == tr(.keyDashboardMenuBarPageQuotaDisplayPriority, language: language)
                    }
            )
            XCTAssertTrue(
                descendants(of: selectorRow)
                    .compactMap { $0 as? NSTextField }
                    .contains {
                        $0.stringValue == tr(.keyDashboardMenuBarPageQuotaDisplayPriorityDescription, language: language)
                    }
            )
            XCTAssertTrue(
                quotaAndResetHeading.convert(quotaAndResetHeading.bounds, to: page).minY
                    < selectorRow.convert(selectorRow.bounds, to: page).minY
            )

            let previewPrimary = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSTextField }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.previewPrimaryIdentifier }
            )
            XCTAssertEqual(previewPrimary.stringValue, "80%")
            let narrowRowHeight = selectorRow.frame.height

            popup.selectItem(at: 1)
            relay.menuBarQuotaWindowPreference(popup)
            XCTAssertEqual(changedPreferences, [.sevenDay])
            XCTAssertEqual(preferences.menuBarQuotaWindowPreference, .sevenDay)
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { current in
                    current.menuBarSnapshot(
                        preferredQuotaWindow: preferences.menuBarQuotaWindowPreference
                    )
                },
                iconImage: nil
            )
            window.layoutIfNeeded()
            XCTAssertEqual(popup.indexOfSelectedItem, 1)
            XCTAssertEqual(previewPrimary.stringValue, "45%")

            window.setContentSize(NSSize(width: 740, height: 900))
            window.layoutIfNeeded()
            XCTAssertGreaterThan(selectorRow.frame.height, 0)
            XCTAssertLessThanOrEqual(selectorRow.frame.height, narrowRowHeight + 0.5)
            for label in descendants(of: selectorRow).compactMap({ $0 as? NSTextField }) {
                XCTAssertGreaterThanOrEqual(label.frame.minY, -1)
                XCTAssertLessThanOrEqual(label.frame.maxY, selectorRow.bounds.height + 1)
            }

            let reloadedPage = DashboardMenuBarPage().make(.init(
                preferences: AppPreferences(defaults: defaults),
                snapshot: snapshot,
                menuBarSnapshot: { current in
                    current.menuBarSnapshot(
                        preferredQuotaWindow: AppPreferences(defaults: defaults).menuBarQuotaWindowPreference
                    )
                },
                iconImage: nil,
                relay: DashboardPreferencePageRelay()
            ))
            XCTAssertEqual(
                try XCTUnwrap(
                    descendants(of: reloadedPage)
                        .compactMap { $0 as? NSPopUpButton }
                        .first { $0.identifier?.rawValue == DashboardMenuBarPage.quotaWindowPreferenceIdentifier }
                ).indexOfSelectedItem,
                1
            )
            window.contentView = nil
        }
    }

    func testQuotaValueModeSelectorRefreshesPreviewAndRemainsEnabledWhenAmountIsOff() throws {
        let suite = "DashboardPreferencePagesTests.QuotaValueMode.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let snapshot = Snapshot.official("Claude", 72.6, "5-hour", "1h", Date())
        let controller = DashboardMenuBarPage()
        let relay = DashboardPreferencePageRelay()
        relay.onMenuBarQuotaValueModeChanged = { mode in
            preferences.menuBarQuotaValueMode = mode
            controller.refresh(snapshot: snapshot, preferences: preferences, menuBarSnapshot: { $0 }, iconImage: nil)
        }
        let page = controller.make(.init(
            preferences: preferences, snapshot: snapshot, menuBarSnapshot: { $0 }, iconImage: nil, relay: relay
        ))
        let popup = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSPopUpButton }.first {
            $0.identifier?.rawValue == DashboardMenuBarPage.quotaValueModeIdentifier
        })
        let primary = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSTextField }.first {
            $0.identifier?.rawValue == DashboardMenuBarPage.previewPrimaryIdentifier
        })
        let row = try XCTUnwrap(SettingsRowView.enclosing(popup))
        XCTAssertEqual(row.titleLabel.stringValue, tr(.keyDashboardMenuBarPageQuotaValueMode))
        XCTAssertEqual(row.detailLabel.stringValue, tr(.keyDashboardMenuBarPageQuotaValueModeDescription))
        XCTAssertEqual(popup.itemTitles, [tr(.keyDashboardMenuBarPageQuotaValueRemaining), tr(.keyDashboardMenuBarPageQuotaValueUsed)])
        XCTAssertEqual(primary.stringValue, "72%")
        XCTAssertFalse(row.isHidden)

        popup.selectItem(at: 1)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(popup.action), to: popup.target, from: popup))
        XCTAssertEqual(preferences.menuBarQuotaValueMode, .used)
        XCTAssertEqual(primary.stringValue, "28%")

        preferences.showMenuBarAmount = false
        preferences.menuBarQuotaValueMode = .remaining
        controller.refresh(snapshot: snapshot, preferences: preferences, menuBarSnapshot: { $0 }, iconImage: nil)
        XCTAssertFalse(row.isHidden)
        XCTAssertTrue(popup.isEnabled)
        XCTAssertEqual(popup.selectedItem?.representedObject as? String, "remaining")
    }

    func testQuotaResetDisplayModeSelectorUsesLocalizedOptionsPersistsAndRefreshesPreview() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let languages = TestMatrix.representativeLanguages
        let now = Date()
        let snapshot = Snapshot.official(
            "OpenAI",
            80,
            "5-hour",
            "1h",
            now,
            windows: [OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: "5-hour",
                daysText: "5 hours",
                reset: "1h",
                durationSeconds: 18_000,
                resetAt: now.addingTimeInterval(3_600)
            )]
        )

        for language in languages {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.QuotaResetDisplayMode.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }
            let preferences = AppPreferences(defaults: defaults)
            let relay = DashboardPreferencePageRelay()
            var changedModes: [OfficialQuotaResetDisplayMode] = []
            let controller = DashboardMenuBarPage()
            relay.onMenuBarQuotaResetDisplayModeChanged = { mode in
                changedModes.append(mode)
                preferences.menuBarQuotaResetDisplayMode = mode
                controller.refresh(
                    snapshot: snapshot,
                    preferences: preferences,
                    menuBarSnapshot: { $0 },
                    iconImage: nil
                )
            }
            let page = controller.make(.init(
                preferences: preferences,
                snapshot: snapshot,
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: relay
            ))
            page.frame = NSRect(x: 0, y: 0, width: 516, height: 900)
            let window = NSWindow(
                contentRect: page.frame,
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentView = page
            window.layoutIfNeeded()

            let popup = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.quotaResetDisplayModeIdentifier }
            )
            XCTAssertEqual(
                popup.itemTitles,
                [
                    tr(.keyDashboardMenuBarPageQuotaResetDisplayRemaining, language: language),
                    tr(.keyDashboardMenuBarPageQuotaResetDisplayTarget, language: language),
                    tr(.keyDashboardMenuBarPageQuotaResetDisplayBoth, language: language)
                ]
            )
            XCTAssertFalse(popup.itemTitles.contains { $0.hasPrefix("⟦") })
            XCTAssertEqual(
                popup.indexOfSelectedItem,
                try XCTUnwrap(OfficialQuotaResetDisplayMode.allCases.firstIndex(of: .both))
            )
            XCTAssertEqual(
                popup.action,
                #selector(DashboardPreferencePageRelay.menuBarQuotaResetDisplayMode(_:))
            )
            XCTAssertGreaterThanOrEqual(
                popup.constraints
                    .filter { $0.firstAttribute == .width && $0.relation == .greaterThanOrEqual }
                    .map(\.constant)
                    .max() ?? 0,
                ceil(popup.fittingSize.width)
            )

            let previewSecondary = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSTextField }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.previewSecondaryIdentifier }
            )
            XCTAssertFalse(previewSecondary.stringValue.isEmpty)
            XCTAssertNotEqual(previewSecondary.stringValue, "1h")

            let modeRow = try XCTUnwrap(SettingsRowView.enclosing(popup))
            let narrowRowHeight = modeRow.frame.height
            popup.selectItem(
                at: try XCTUnwrap(OfficialQuotaResetDisplayMode.allCases.firstIndex(of: .remaining))
            )
            relay.menuBarQuotaResetDisplayMode(popup)
            XCTAssertEqual(changedModes, [.remaining])
            XCTAssertEqual(preferences.menuBarQuotaResetDisplayMode, .remaining)
            XCTAssertEqual(previewSecondary.stringValue, "1h")

            window.setContentSize(NSSize(width: 740, height: 900))
            window.layoutIfNeeded()
            XCTAssertGreaterThan(modeRow.frame.height, 0)
            XCTAssertLessThanOrEqual(modeRow.frame.height, narrowRowHeight + 0.5)
            for label in descendants(of: modeRow).compactMap({ $0 as? NSTextField }) {
                XCTAssertGreaterThanOrEqual(label.frame.minY, -1)
                XCTAssertLessThanOrEqual(label.frame.maxY, modeRow.bounds.height + 1)
            }

            let reloadedPage = DashboardMenuBarPage().make(.init(
                preferences: AppPreferences(defaults: defaults),
                snapshot: snapshot,
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: DashboardPreferencePageRelay()
            ))
            XCTAssertEqual(
                try XCTUnwrap(
                    descendants(of: reloadedPage)
                        .compactMap { $0 as? NSPopUpButton }
                        .first { $0.identifier?.rawValue == DashboardMenuBarPage.quotaResetDisplayModeIdentifier }
                ).indexOfSelectedItem,
                try XCTUnwrap(OfficialQuotaResetDisplayMode.allCases.firstIndex(of: .remaining))
            )
            window.contentView = nil
        }
    }

    func testCodexActivityAnimationRelayPersistsTheExistingPreference() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.CodexActivityAnimation.Persistence.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        XCTAssertTrue(preferences.animateCodexActivity)
        let relay = DashboardPreferencePageRelay()
        relay.onToggle = { identifier, enabled in
            guard identifier == "animateCodexActivity" else { return }
            preferences.animateCodexActivity = enabled
        }
        let page = DashboardMenuBarPage().make(.init(
            preferences: preferences,
            snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))
        let animationSwitches = descendants(of: page)
            .compactMap { $0 as? NSSwitch }
            .filter { $0.identifier?.rawValue == "animateCodexActivity" }
        XCTAssertEqual(animationSwitches.count, 1)
        let animationSwitch = try XCTUnwrap(animationSwitches.first)
        XCTAssertEqual(animationSwitch.state, .on)

        animationSwitch.state = .off
        relay.toggle(animationSwitch)
        XCTAssertFalse(preferences.animateCodexActivity)
        XCTAssertFalse(AppPreferences(defaults: defaults).animateCodexActivity)

        let reloadedPage = DashboardMenuBarPage().make(.init(
            preferences: AppPreferences(defaults: defaults),
            snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        XCTAssertEqual(
            try XCTUnwrap(
                descendants(of: reloadedPage)
                    .compactMap { $0 as? NSSwitch }
                    .first { $0.identifier?.rawValue == "animateCodexActivity" }
            ).state,
            .off
        )
    }

    func testAnimationModeSelectorDefaultsToEfficientAndControlsFallbackWarning() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.AnimationMode.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let relay = DashboardPreferencePageRelay()
        let controller = DashboardMenuBarPage()
        func refreshPage() {
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        relay.onMenuBarAnimationModeChanged = { mode in
            preferences.menuBarAnimationMode = mode
            refreshPage()
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))

        let modeControl = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeIdentifier }
        )
        XCTAssertEqual(modeControl.indexOfSelectedItem, 1)
        XCTAssertEqual(
            modeControl.itemArray.compactMap { $0.representedObject as? String },
            MenuBarAnimationMode.displayOrder.map(\.rawValue)
        )
        XCTAssertEqual(
            modeControl.itemTitles,
            [
                tr(.keyDashboardMenuBarPageAnimationModeSynchronized),
                tr(.keyDashboardMenuBarPageAnimationModeEfficient)
            ]
        )
        XCTAssertEqual(tr(.keyDashboardMenuBarPageAnimationModeEfficient), "性能（Beta）")
        let synchronizedSubtitle = "同步：所有显示器上的动画保持同步，但资源占用显著更高"
        let efficientSubtitle = "性能：显著降低资源占用；多显示器使用时，非当前显示器上的动画将暂停并亮起\nBeta：由于 macOS 系统限制，部分时候副屏图标会消失，重新启动 BalanceBar 可能解决问题"
        XCTAssertEqual(
            DashboardMenuBarPage.animationModeDescription(
                mode: .synchronized,
                language: .simplifiedChinese
            ),
            synchronizedSubtitle
        )
        XCTAssertEqual(
            DashboardMenuBarPage.animationModeDescription(
                mode: .efficient,
                language: .simplifiedChinese
            ),
            efficientSubtitle
        )
        XCTAssertEqual(
            DashboardMenuBarPage.animationModeDescription(
                mode: .synchronized,
                language: .english
            ),
            "Synchronized: Keeps animation in sync across all displays, but uses significantly more resources"
        )
        XCTAssertEqual(
            DashboardMenuBarPage.animationModeDescription(
                mode: .efficient,
                language: .english
            ),
            "Performance: Significantly reduces resource use; when using multiple displays, animation pauses and lights up on displays that aren't active\nBeta: Because of macOS system limits, the secondary-display icon can sometimes disappear; restart BalanceBar to fix it"
        )
        func subtitleText() -> String? {
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeSubtitleIdentifier }?
                .stringValue
        }
        XCTAssertEqual(subtitleText(), efficientSubtitle)
        XCTAssertEqual(modeControl.toolTip, efficientSubtitle)
        XCTAssertFalse(try XCTUnwrap(subtitleText()).contains("同步："))
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("Beta"))

        modeControl.selectItem(at: 0)
        relay.menuBarAnimationMode(modeControl)
        XCTAssertEqual(preferences.menuBarAnimationMode, .synchronized)
        XCTAssertEqual(subtitleText(), synchronizedSubtitle)
        XCTAssertEqual(modeControl.toolTip, synchronizedSubtitle)
        XCTAssertFalse(try XCTUnwrap(subtitleText()).contains("性能："))
        XCTAssertFalse(try XCTUnwrap(subtitleText()).contains("Beta"))

        modeControl.selectItem(at: 1)
        relay.menuBarAnimationMode(modeControl)
        XCTAssertEqual(preferences.menuBarAnimationMode, .efficient)
        XCTAssertEqual(subtitleText(), efficientSubtitle)
        XCTAssertEqual(modeControl.toolTip, efficientSubtitle)
        XCTAssertFalse(try XCTUnwrap(subtitleText()).contains("同步："))
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("Beta"))

        let warningRow = try XCTUnwrap(
            descendant(
                withIdentifier: DashboardMenuBarPage.animationFallbackWarningIdentifier + "Row",
                in: page
            )
        )
        controller.updateAnimationFallback(
            active: true,
            showTaskStatusIcon: true,
            displayMode: .alwaysVisible,
            animationEnabled: true,
            animationMode: .efficient
        )
        XCTAssertFalse(warningRow.isHidden)
        XCTAssertTrue(
            descendants(of: warningRow)
                .compactMap { $0 as? NSTextField }
                .contains { $0.stringValue == tr(.keyDashboardMenuBarPageAnimationModeFallback) }
        )

        controller.updateAnimationFallback(
            active: false,
            showTaskStatusIcon: true,
            displayMode: .alwaysVisible,
            animationEnabled: true,
            animationMode: .efficient
        )
        XCTAssertTrue(warningRow.isHidden)
        XCTAssertEqual(subtitleText(), efficientSubtitle)

        modeControl.selectItem(at: 0)
        relay.menuBarAnimationMode(modeControl)
        XCTAssertEqual(preferences.menuBarAnimationMode, .synchronized)
        XCTAssertEqual(subtitleText(), synchronizedSubtitle)
        XCTAssertEqual(modeControl.toolTip, synchronizedSubtitle)
        XCTAssertFalse(try XCTUnwrap(subtitleText()).contains("Beta"))
        XCTAssertTrue(warningRow.isHidden)
    }

    func testAnimationModeTitleStaysVisibleAfterInPlaceModeSwitchInEveryLanguage() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let languages = TestMatrix.representativeLanguages

        for language in languages {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.AnimationTitle.\(language.rawValue).\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            defer { defaults.removePersistentDomain(forName: suiteName) }

            let preferences = AppPreferences(defaults: defaults)
            preferences.showMenuBarIcon = true
            preferences.animateCodexActivity = true
            let snapshot = Snapshot.official(
                "OpenAI",
                72,
                "7-day",
                "2h",
                Date(timeIntervalSince1970: 1)
            )
            let relay = DashboardPreferencePageRelay()
            let controller = DashboardMenuBarPage()
            defer { controller.teardown() }
            func refreshPage() {
                controller.refresh(
                    snapshot: snapshot,
                    preferences: preferences,
                    menuBarSnapshot: { $0 },
                    iconImage: nil
                )
            }
            relay.onMenuBarAnimationModeChanged = { mode in
                preferences.menuBarAnimationMode = mode
                refreshPage()
            }
            let page = controller.make(.init(
                preferences: preferences,
                snapshot: snapshot,
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: relay
            ))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 516, height: 860),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            window.contentView = page
            defer { window.orderOut(nil) }
            window.layoutIfNeeded()
            SettingsRowView.flushPendingWrappingHeightCommits(in: page)
            window.layoutIfNeeded()

            let title = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSTextField }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeTitleIdentifier }
            )
            let subtitle = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSTextField }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeSubtitleIdentifier }
            )
            let modeControl = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSPopUpButton }
                    .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeIdentifier }
            )
            let animationModeRow = try XCTUnwrap(SettingsRowView.enclosing(modeControl))

            func assertMode(_ mode: MenuBarAnimationMode) {
                let expectedTitle = DashboardMenuBarPage.animationModeTitle(language: language)
                let expectedSubtitle = DashboardMenuBarPage.animationModeDescription(
                    mode: mode,
                    language: language
                )
                XCTAssertEqual(
                    title.stringValue,
                    expectedTitle,
                    "title string for \(mode.rawValue) in \(language.rawValue)"
                )
                XCTAssertGreaterThan(
                    title.frame.height,
                    1,
                    "title height for \(mode.rawValue) in \(language.rawValue)"
                )
                XCTAssertEqual(
                    subtitle.stringValue,
                    expectedSubtitle,
                    "subtitle string for \(mode.rawValue) in \(language.rawValue)"
                )
                XCTAssertNotEqual(
                    title.stringValue,
                    subtitle.stringValue,
                    "title must not become the subtitle in \(language.rawValue)"
                )
                XCTAssertGreaterThan(
                    animationModeRow.frame.height,
                    58,
                    "row must grow with wrapping subtitle in \(language.rawValue) \(mode.rawValue)"
                )
            }

            XCTAssertEqual(modeControl.indexOfSelectedItem, 1)
            assertMode(.efficient)

            modeControl.selectItem(at: 0)
            relay.menuBarAnimationMode(modeControl)
            window.layoutIfNeeded()
            XCTAssertEqual(preferences.menuBarAnimationMode, .synchronized)
            assertMode(.synchronized)

            modeControl.selectItem(at: 1)
            relay.menuBarAnimationMode(modeControl)
            window.layoutIfNeeded()
            XCTAssertEqual(preferences.menuBarAnimationMode, .efficient)
            assertMode(.efficient)
        }
    }

    func testPerformanceSubtitleRestartLinkPresentsNativeAlertWithoutRelaunching() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.AnimationRestartLink.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.showMenuBarIcon = true
        preferences.animateCodexActivity = true
        preferences.menuBarAnimationMode = .synchronized
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let relay = DashboardPreferencePageRelay()
        let controller = DashboardMenuBarPage()
        var relaunchCount = 0
        var recordedTokens: [DashboardRestoreToken] = []
        controller.relaunchApplication = { relaunchCount += 1 }
        controller.restoreSnapshotProvider = {
            DashboardRestoreToken(section: .menuBar, scrollOffsetY: 96)
        }
        controller.persistRestoreToken = { recordedTokens.append($0) }
        defer { controller.teardown() }
        func refreshPage() {
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        relay.onMenuBarAnimationModeChanged = { mode in
            preferences.menuBarAnimationMode = mode
            refreshPage()
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 516, height: 860),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentView = page
        window.makeKeyAndOrderFront(nil)
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()

        let subtitle = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? InlineRangeLinkTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeSubtitleIdentifier }
        )
        let modeControl = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeIdentifier }
        )

        XCTAssertEqual(subtitle.stringValue, DashboardMenuBarPage.animationModeDescription(mode: .synchronized))
        XCTAssertFalse(subtitle.hasLink)
        XCTAssertTrue(subtitle.linkHitRect.isEmpty)

        modeControl.selectItem(at: 1)
        relay.menuBarAnimationMode(modeControl)
        window.layoutIfNeeded()
        subtitle.layout()

        let phrase = DashboardMenuBarPage.animationModeRestartLinkPhrase()
        XCTAssertEqual(phrase, "重新启动 BalanceBar")
        XCTAssertTrue(subtitle.stringValue.contains(phrase))
        XCTAssertEqual(
            subtitle.linkRange,
            (subtitle.stringValue as NSString).range(of: phrase)
        )
        XCTAssertTrue(subtitle.hasLink)
        XCTAssertFalse(subtitle.linkHitRect.isEmpty)
        XCTAssertFalse(subtitle.linkHitRects.isEmpty)
        XCTAssertLessThan(
            subtitle.linkHitRect.width,
            subtitle.bounds.width,
            "the restart phrase must not occupy the whole subtitle field"
        )

        let linkTrackingRects = subtitle.trackingAreas
            .filter { ($0.owner as AnyObject?) === subtitle && !$0.rect.isEmpty }
            .map(\.rect)
        XCTAssertEqual(
            linkTrackingRects.count,
            subtitle.linkHitRects.filter { !$0.isEmpty }.count
        )
        for rect in subtitle.linkHitRects where !rect.isEmpty {
            XCTAssertTrue(
                linkTrackingRects.contains { NSEqualRects($0, rect) },
                "tracking areas must match glyph fragments, not the full subtitle"
            )
        }

        let sameLineBeforePhrase = NSPoint(
            x: subtitle.linkHitRect.minX - 16,
            y: subtitle.linkHitRect.midY
        )
        XCTAssertFalse(
            subtitle.linkHitRects.contains { $0.contains(sameLineBeforePhrase) },
            "gray text such as 时候 on the same line must stay outside the blue phrase"
        )
        subtitle.mouseDown(with: makeMouseEvent(
            type: .leftMouseDown,
            location: subtitle.convert(sameLineBeforePhrase, to: nil)
        ))
        XCTAssertNil(window.attachedSheet)
        XCTAssertNil(controller.restartConfirmationAlertForTesting)
        XCTAssertEqual(relaunchCount, 0)

        let outsideCandidates = [
            NSPoint(x: subtitle.bounds.minX + 2, y: subtitle.bounds.minY + 2),
            NSPoint(x: subtitle.bounds.maxX - 2, y: subtitle.bounds.minY + 2),
            NSPoint(x: subtitle.bounds.minX + 2, y: subtitle.bounds.maxY - 2),
            NSPoint(x: subtitle.bounds.maxX - 2, y: subtitle.bounds.maxY - 2)
        ]
        let outsideLink = try XCTUnwrap(
            outsideCandidates.first { point in
                !subtitle.linkHitRects.contains { $0.contains(point) }
            },
            "the link must leave an interactive area outside the restart phrase"
        )
        subtitle.mouseDown(with: makeMouseEvent(
            type: .leftMouseDown,
            location: subtitle.convert(outsideLink, to: nil)
        ))
        XCTAssertNil(window.attachedSheet)
        XCTAssertNil(controller.restartConfirmationAlertForTesting)
        XCTAssertEqual(relaunchCount, 0)

        subtitle.mouseDown(with: makeMouseEvent(
            type: .leftMouseDown,
            location: subtitle.convert(linkActivationPoint(in: subtitle), to: nil)
        ))
        let alert = try XCTUnwrap(controller.restartConfirmationAlertForTesting)
        XCTAssertEqual(NSStringFromClass(type(of: alert)), "NSAlert")
        XCTAssertEqual(window.attachedSheet, alert.window)
        XCTAssertEqual(alert.alertStyle, .informational)
        XCTAssertNil(alert.accessoryView)
        XCTAssertEqual(alert.messageText, "是否立即重新启动 BalanceBar？")
        XCTAssertEqual(alert.buttons.map(\.title), ["重新启动", "取消"])
        XCTAssertEqual(alert.window.defaultButtonCell, alert.buttons[0].cell)
        XCTAssertEqual(alert.buttons[1].keyEquivalent, "\u{1b}")

        let escapeEvent = try XCTUnwrap(
            NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: [],
                timestamp: 0,
                windowNumber: alert.window.windowNumber,
                context: nil,
                characters: "\u{1b}",
                charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false,
                keyCode: 53
            )
        )
        XCTAssertTrue(alert.window.performKeyEquivalent(with: escapeEvent))
        XCTAssertNil(window.attachedSheet)
        XCTAssertNil(controller.restartConfirmationAlertForTesting)
        XCTAssertEqual(relaunchCount, 0)
        XCTAssertTrue(recordedTokens.isEmpty)

        subtitle.mouseDown(with: makeMouseEvent(
            type: .leftMouseDown,
            location: subtitle.convert(linkActivationPoint(in: subtitle), to: nil)
        ))
        let restartAlert = try XCTUnwrap(controller.restartConfirmationAlertForTesting)
        XCTAssertEqual(window.attachedSheet, restartAlert.window)
        XCTAssertEqual(restartAlert.messageText, "是否立即重新启动 BalanceBar？")
        XCTAssertEqual(restartAlert.buttons[1].title, "取消")
        restartAlert.buttons[1].performClick(nil)
        XCTAssertNil(window.attachedSheet)
        XCTAssertEqual(relaunchCount, 0)
        XCTAssertTrue(recordedTokens.isEmpty, "cancel must not persist a restore token")

        subtitle.mouseDown(with: makeMouseEvent(
            type: .leftMouseDown,
            location: subtitle.convert(linkActivationPoint(in: subtitle), to: nil)
        ))
        let confirmAlert = try XCTUnwrap(controller.restartConfirmationAlertForTesting)
        XCTAssertEqual(window.attachedSheet, confirmAlert.window)
        XCTAssertEqual(confirmAlert.buttons[0].title, "重新启动")
        confirmAlert.buttons[0].performClick(nil)
        XCTAssertEqual(relaunchCount, 1)
        XCTAssertEqual(
            recordedTokens,
            [DashboardRestoreToken(section: .menuBar, scrollOffsetY: 96)]
        )
        XCTAssertNil(window.attachedSheet)
        XCTAssertNil(controller.restartConfirmationAlertForTesting)
    }

    func testConfirmingRestartRecordsLiveMenuBarSectionAndScrollOffset() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let defaults = UserDefaults.standard
        let previousMode = defaults.object(forKey: AppPreferences.menuBarAnimationModeKey)
        let previousIcon = defaults.object(forKey: "showMenuBarIcon")
        let previousAnimate = defaults.object(forKey: "animateCodexActivity")
        defaults.set(
            MenuBarAnimationMode.efficient.rawValue,
            forKey: AppPreferences.menuBarAnimationModeKey
        )
        defaults.set(true, forKey: "showMenuBarIcon")
        defaults.set(true, forKey: "animateCodexActivity")
        defer {
            if let previousMode {
                defaults.set(previousMode, forKey: AppPreferences.menuBarAnimationModeKey)
            } else {
                defaults.removeObject(forKey: AppPreferences.menuBarAnimationModeKey)
            }
            if let previousIcon {
                defaults.set(previousIcon, forKey: "showMenuBarIcon")
            } else {
                defaults.removeObject(forKey: "showMenuBarIcon")
            }
            if let previousAnimate {
                defaults.set(previousAnimate, forKey: "animateCodexActivity")
            } else {
                defaults.removeObject(forKey: "animateCodexActivity")
            }
        }

        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-357-restore-scroll.db")
            )
        )
        let composition = appDelegate.dashboardCompositionForTesting
        defer {
            composition.teardownForTesting()
            for _ in 0..<8 {
                RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
            }
        }
        composition.start()
        var recordedTokens: [DashboardRestoreToken] = []
        var relaunchCount = 0
        composition.setPersistRestoreTokenForTesting { recordedTokens.append($0) }
        composition.setRelaunchApplicationForTesting { relaunchCount += 1 }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .menuBar))
        window.setContentSize(NSSize(width: 880, height: 620))
        window.layoutIfNeeded()
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))

        composition.restorePageScrollOffsetY(140)
        window.layoutIfNeeded()
        let capturedOffset = composition.pageScrollOffsetY()
        XCTAssertEqual(composition.section, .menuBar)
        XCTAssertGreaterThan(
            capturedOffset,
            20,
            "menu bar page must be tall enough to keep a restored scroll offset"
        )

        let subtitle = try XCTUnwrap(
            descendants(of: composition.contentHost)
                .compactMap { $0 as? InlineRangeLinkTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeSubtitleIdentifier }
        )
        subtitle.layout()
        XCTAssertTrue(subtitle.hasLink)

        subtitle.mouseDown(with: makeMouseEvent(
            type: .leftMouseDown,
            location: subtitle.convert(linkActivationPoint(in: subtitle), to: nil)
        ))
        let cancelSheet = try XCTUnwrap(window.attachedSheet)
        cancelSheet.sheetParent?.endSheet(cancelSheet, returnCode: .alertSecondButtonReturn)
        XCTAssertTrue(recordedTokens.isEmpty)
        XCTAssertEqual(relaunchCount, 0, "cancel must not relaunch the test host")

        subtitle.mouseDown(with: makeMouseEvent(
            type: .leftMouseDown,
            location: subtitle.convert(linkActivationPoint(in: subtitle), to: nil)
        ))
        let confirmSheet = try XCTUnwrap(window.attachedSheet)
        confirmSheet.sheetParent?.endSheet(confirmSheet, returnCode: .alertFirstButtonReturn)
        XCTAssertEqual(recordedTokens.count, 1)
        XCTAssertEqual(recordedTokens[0].section, .menuBar)
        XCTAssertEqual(recordedTokens[0].scrollOffsetY, Double(capturedOffset), accuracy: 1)
        XCTAssertEqual(relaunchCount, 1, "confirm must request relaunch without terminating the test host")
    }


    func testAnimationFrameRateRowCommitsValuesAndUpdatesCPUEstimate() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.AnimationFrameRate.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let relay = DashboardPreferencePageRelay()
        let controller = DashboardMenuBarPage()
        func refreshPage() {
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        relay.onMenuBarAnimationModeChanged = { mode in
            preferences.menuBarAnimationMode = mode
            refreshPage()
        }
        relay.onMenuBarAnimationFrameRateChanged = { fps in
            preferences.menuBarAnimationFrameRate = fps
            refreshPage()
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))

        let field = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationFrameRateIdentifier }
        )
        let animationFrameRateRow = try XCTUnwrap(
            descendant(
                withIdentifier: DashboardMenuBarPage.animationFrameRateRowIdentifier,
                in: page
            ) as? SettingsRowView
        )
        let warningRow = try XCTUnwrap(
            descendant(
                withIdentifier: DashboardMenuBarPage.animationFallbackWarningIdentifier + "Row",
                in: page
            )
        )
        let iconTaskStatusSection = try XCTUnwrap(SettingsSectionView.enclosing(animationFrameRateRow))
        let rows = iconTaskStatusSection.contentViews
        XCTAssertEqual(
            rows.firstIndex { $0 === animationFrameRateRow }.map { $0 + 1 },
            rows.firstIndex { $0 === warningRow }
        )
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 24)
        XCTAssertEqual(field.integerValue, 24)
        XCTAssertEqual(preferences.menuBarAnimationMode, .efficient)
        XCTAssertTrue(
            descendants(of: animationFrameRateRow)
                .compactMap { $0 as? NSTextField }
                .contains { $0.stringValue == "帧/秒" }
        )
        XCTAssertTrue(
            descendants(of: animationFrameRateRow)
                .compactMap { $0 as? NSStepper }
                .isEmpty
        )
        let subtitleIdentifier = DashboardMenuBarPage.animationFrameRateIdentifier + "Subtitle"
        func subtitleText() -> String? {
            descendants(of: animationFrameRateRow)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == subtitleIdentifier }?
                .stringValue
        }
        XCTAssertEqual(
            subtitleText(),
            DashboardMenuBarPage.animationFrameRateSubtitle(mode: .efficient, fps: 24)
        )
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("4%"))
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("仅供参考"))
        XCTAssertFalse(try XCTUnwrap(subtitleText()).contains("–"))
        let subtitleField = try XCTUnwrap(
            descendants(of: animationFrameRateRow)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == subtitleIdentifier }
        )
        let percentRange = (subtitleField.attributedStringValue.string as NSString).range(of: "4%")
        XCTAssertNotEqual(percentRange.location, NSNotFound)
        let percentFont = try XCTUnwrap(
            subtitleField.attributedStringValue.attribute(
                .font,
                at: percentRange.location,
                effectiveRange: nil
            ) as? NSFont
        )
        XCTAssertTrue(
            percentFont.fontDescriptor.symbolicTraits.contains(.bold),
            "CPU percent must be bold"
        )

        let modeControl = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationModeIdentifier }
        )
        XCTAssertEqual(modeControl.indexOfSelectedItem, 1)
        modeControl.selectItem(at: 0)
        relay.menuBarAnimationMode(modeControl)
        XCTAssertEqual(preferences.menuBarAnimationMode, .synchronized)
        XCTAssertEqual(
            subtitleText(),
            DashboardMenuBarPage.animationFrameRateSubtitle(mode: .synchronized, fps: 24)
        )
        XCTAssertTrue(
            try XCTUnwrap(subtitleText()).contains("12%–17%")
        )
        XCTAssertFalse(try XCTUnwrap(subtitleText()).contains("单核 8%。"))

        field.stringValue = "15"
        field.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: field)
        )
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 15)
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("8%–13%"))

        field.stringValue = "20"
        field.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: field)
        )
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 20)
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("10%–15%"))

        field.stringValue = "30"
        field.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: field)
        )
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 30)
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("16%–20%"))

        field.stringValue = "10"
        field.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: field)
        )
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 10)
        XCTAssertEqual(field.integerValue, 10)
        XCTAssertEqual(
            subtitleText(),
            DashboardMenuBarPage.animationFrameRateSubtitle(mode: .synchronized, fps: 10)
        )
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("6%–11%"))

        field.stringValue = "abc"
        field.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: field)
        )
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 24)
        XCTAssertEqual(field.integerValue, 24)

        field.stringValue = "31"
        field.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: field)
        )
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 30)
        XCTAssertEqual(field.integerValue, 30)

        field.stringValue = "5"
        field.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: field)
        )
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 6)
        XCTAssertEqual(field.integerValue, 6)

        modeControl.selectItem(at: 1)
        relay.menuBarAnimationMode(modeControl)
        XCTAssertEqual(preferences.menuBarAnimationMode, .efficient)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 6)
        XCTAssertEqual(
            subtitleText(),
            DashboardMenuBarPage.animationFrameRateSubtitle(mode: .efficient, fps: 6)
        )
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("2%"))
        XCTAssertFalse(try XCTUnwrap(subtitleText()).contains("–"))
        XCTAssertFalse(animationFrameRateRow.isHidden)

        field.stringValue = "24"
        field.delegate?.controlTextDidEndEditing?(
            Notification(name: NSControl.textDidEndEditingNotification, object: field)
        )
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 24)
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("4%"))
        XCTAssertFalse(try XCTUnwrap(subtitleText()).contains("–"))

        AppLanguage.selected = .english
        refreshPage()
        XCTAssertTrue(
            descendants(of: animationFrameRateRow)
                .compactMap { $0 as? NSTextField }
                .contains { $0.stringValue == "FPS" }
        )
    }

    func testAnimationFrameRateFieldLiveClampsValuesAboveMaximumWithoutWaitingForBlur() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.AnimationFrameRateLiveClamp.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.menuBarAnimationMode = .synchronized
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let relay = DashboardPreferencePageRelay()
        let controller = DashboardMenuBarPage()
        func refreshPage() {
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        relay.onMenuBarAnimationFrameRateChanged = { fps in
            preferences.menuBarAnimationFrameRate = fps
            refreshPage()
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))
        let field = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationFrameRateIdentifier }
        )
        let animationFrameRateRow = try XCTUnwrap(
            descendant(
                withIdentifier: DashboardMenuBarPage.animationFrameRateRowIdentifier,
                in: page
            )
        )
        let subtitleIdentifier = DashboardMenuBarPage.animationFrameRateIdentifier + "Subtitle"
        func subtitleText() -> String? {
            descendants(of: animationFrameRateRow)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == subtitleIdentifier }?
                .stringValue
        }

        XCTAssertEqual(field.integerValue, 24)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 24)

        field.stringValue = "152"
        field.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
        XCTAssertEqual(field.stringValue, "30")
        XCTAssertEqual(field.integerValue, 30)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 30)
        XCTAssertTrue(try XCTUnwrap(subtitleText()).contains("16%–20%"))

        field.stringValue = "31"
        field.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
        XCTAssertEqual(field.stringValue, "30")
        XCTAssertEqual(field.integerValue, 30)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 30)

        field.stringValue = "1"
        field.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
        XCTAssertEqual(field.stringValue, "1")
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 30)

        field.stringValue = "15"
        field.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
        XCTAssertEqual(field.stringValue, "15")
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 30)

        field.stringValue = "5"
        field.delegate?.controlTextDidChange?(
            Notification(name: NSControl.textDidChangeNotification, object: field)
        )
        XCTAssertEqual(field.stringValue, "5")
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 30)
    }

    func testAnimationFrameRateFieldStepsWithArrowKeysWithoutStepper() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.AnimationFrameRateArrows.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )
        let relay = DashboardPreferencePageRelay()
        let controller = DashboardMenuBarPage()
        func refreshPage() {
            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        relay.onMenuBarAnimationFrameRateChanged = { fps in
            preferences.menuBarAnimationFrameRate = fps
            refreshPage()
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))
        let field = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.animationFrameRateIdentifier }
        )
        let animationFrameRateRow = try XCTUnwrap(
            descendant(
                withIdentifier: DashboardMenuBarPage.animationFrameRateRowIdentifier,
                in: page
            )
        )
        XCTAssertTrue(
            descendants(of: animationFrameRateRow)
                .compactMap { $0 as? NSStepper }
                .isEmpty
        )
        let subtitleIdentifier = DashboardMenuBarPage.animationFrameRateIdentifier + "Subtitle"
        func subtitleText() -> String? {
            descendants(of: animationFrameRateRow)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == subtitleIdentifier }?
                .stringValue
        }
        func sendCommand(_ selector: Selector) -> Bool {
            field.delegate?.control?(
                field,
                textView: NSTextView(),
                doCommandBy: selector
            ) ?? false
        }

        XCTAssertEqual(field.integerValue, 24)
        XCTAssertEqual(preferences.menuBarAnimationMode, .efficient)
        XCTAssertTrue(sendCommand(#selector(NSResponder.moveUp(_:))))
        XCTAssertEqual(field.integerValue, 25)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 25)
        XCTAssertEqual(
            subtitleText(),
            DashboardMenuBarPage.animationFrameRateSubtitle(mode: .efficient, fps: 25)
        )

        XCTAssertTrue(sendCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(field.integerValue, 24)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 24)

        field.integerValue = 30
        XCTAssertTrue(sendCommand(#selector(NSResponder.moveUp(_:))))
        XCTAssertEqual(field.integerValue, 30)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 30)

        field.integerValue = 6
        XCTAssertTrue(sendCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(field.integerValue, 6)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 6)

        field.stringValue = ""
        XCTAssertTrue(sendCommand(#selector(NSResponder.moveUp(_:))))
        XCTAssertEqual(field.integerValue, 25)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 25)

        field.stringValue = "abc"
        XCTAssertTrue(sendCommand(#selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(field.integerValue, 23)
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 23)

        XCTAssertFalse(sendCommand(#selector(NSResponder.moveLeft(_:))))
        XCTAssertEqual(preferences.menuBarAnimationFrameRate, 23)
    }

    func testRelayRoutesOffsetAdjustAndResetOnce() {
        let relay = DashboardPreferencePageRelay()
        var adjustments: [(String, Int)] = []
        var values: [(String, Double)] = []
        var endedValues: [(String, Double)] = []
        var resets: [String] = []
        relay.onOffsetAdjust = { identifier, delta in adjustments.append((identifier, delta)) }
        relay.onOffsetValue = { identifier, value in values.append((identifier, value)) }
        relay.onOffsetValueEnded = { identifier, value in endedValues.append((identifier, value)) }
        relay.onOffsetReset = { identifier in resets.append(identifier) }

        let up = NSButton(
            title: "Up",
            target: relay,
            action: #selector(DashboardPreferencePageRelay.adjustOffset(_:))
        )
        up.identifier = NSUserInterfaceItemIdentifier(AppPreferences.menuBarIconOffsetYKey)
        up.tag = 1
        relay.adjustOffset(up)

        let left = NSButton(
            title: "Left",
            target: relay,
            action: #selector(DashboardPreferencePageRelay.adjustOffset(_:))
        )
        left.identifier = NSUserInterfaceItemIdentifier(AppPreferences.menuBarAmountOffsetXKey)
        left.tag = -1
        relay.adjustOffset(left)

        let widthSlider = NSSlider()
        widthSlider.identifier = NSUserInterfaceItemIdentifier(
            AppPreferences.menuBarStatusItemWidthAdjustmentKey
        )
        widthSlider.minValue = AppPreferences.menuBarStatusItemWidthAdjustmentRange.lowerBound
        widthSlider.maxValue = AppPreferences.menuBarStatusItemWidthAdjustmentRange.upperBound
        widthSlider.doubleValue = 7.3
        relay.adjustOffsetValue(widthSlider)
        relay.finishOffsetValue(widthSlider)

        let reset = NSButton(
            title: "Reset",
            target: relay,
            action: #selector(DashboardPreferencePageRelay.resetOffset(_:))
        )
        reset.identifier = NSUserInterfaceItemIdentifier(DashboardMenuBarPage.iconOffsetsResetIdentifier)
        relay.resetOffset(reset)

        XCTAssertEqual(adjustments.count, 2)
        XCTAssertEqual(adjustments[0].0, AppPreferences.menuBarIconOffsetYKey)
        XCTAssertEqual(adjustments[0].1, 1)
        XCTAssertEqual(adjustments[1].0, AppPreferences.menuBarAmountOffsetXKey)
        XCTAssertEqual(adjustments[1].1, -1)
        XCTAssertEqual(values.count, 1)
        XCTAssertEqual(values.first?.0, AppPreferences.menuBarStatusItemWidthAdjustmentKey)
        XCTAssertEqual(values.first?.1 ?? .nan, 7.3, accuracy: 0.001)
        XCTAssertEqual(endedValues.count, 1)
        XCTAssertEqual(endedValues.first?.0, AppPreferences.menuBarStatusItemWidthAdjustmentKey)
        XCTAssertEqual(endedValues.first?.1 ?? .nan, 7.3, accuracy: 0.001)
        XCTAssertEqual(resets, [DashboardMenuBarPage.iconOffsetsResetIdentifier])
    }

    func testMenuBarWidthSliderIdentifiesIntegerBoundariesInBothDirections() {
        XCTAssertEqual(
            MenuBarWidthSlider.integerValuesCrossed(
                from: 0.2,
                to: 3.4,
                minimum: -10,
                maximum: 10
            ),
            [1, 2, 3]
        )
        XCTAssertEqual(
            MenuBarWidthSlider.integerValuesCrossed(
                from: 3.4,
                to: 0.2,
                minimum: -10,
                maximum: 10
            ),
            [3, 2, 1]
        )
        XCTAssertEqual(
            MenuBarWidthSlider.integerValuesCrossed(
                from: 1.0,
                to: 1.8,
                minimum: -10,
                maximum: 10
            ),
            []
        )
        XCTAssertEqual(
            MenuBarWidthSlider.integerValuesCrossed(
                from: 0.8,
                to: 1.0,
                minimum: -10,
                maximum: 10
            ),
            [1]
        )
        XCTAssertEqual(
            MenuBarWidthSlider.integerValuesCrossed(
                from: -0.2,
                to: 0.1,
                minimum: -10,
                maximum: 10
            ),
            [0]
        )
        XCTAssertEqual(
            MenuBarWidthSlider.integerValuesCrossed(
                from: -9.4,
                to: -10.0,
                minimum: -10,
                maximum: 10
            ),
            [-10]
        )
    }

    func testMenuBarTypographyAndPositionSectionRendersControlsAndPreviewOffsets() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.MenuBarFineTune.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.menuBarIconOffsetX = 0.2
        preferences.menuBarIconOffsetY = -0.3
        preferences.menuBarAmountOffsetX = -0.4
        preferences.menuBarAmountOffsetY = 0.5
        preferences.menuBarStatusItemWidthAdjustment = 0.6
        let relay = DashboardPreferencePageRelay()
        relay.onOffsetAdjust = { identifier, delta in
            let pointDelta = Double(delta) * AppPreferences.menuBarOffsetStep
            switch identifier {
            case AppPreferences.menuBarIconOffsetXKey:
                preferences.menuBarIconOffsetX += pointDelta
            case AppPreferences.menuBarIconOffsetYKey:
                preferences.menuBarIconOffsetY += pointDelta
            case AppPreferences.menuBarAmountOffsetXKey:
                preferences.menuBarAmountOffsetX += pointDelta
            case AppPreferences.menuBarAmountOffsetYKey:
                preferences.menuBarAmountOffsetY += pointDelta
            case AppPreferences.menuBarStatusItemWidthAdjustmentKey:
                preferences.menuBarStatusItemWidthAdjustment += pointDelta
            default:
                break
            }
        }
        relay.onOffsetValue = { identifier, value in
            switch identifier {
            case AppPreferences.menuBarIconOffsetYKey:
                preferences.menuBarIconOffsetY = value
            case AppPreferences.menuBarAmountOffsetYKey:
                preferences.menuBarAmountOffsetY = value
            case AppPreferences.menuBarStatusItemWidthAdjustmentKey:
                preferences.menuBarStatusItemWidthAdjustment = value
            default:
                break
            }
        }
        let controller = DashboardMenuBarPage()
        let snapshot = Snapshot.balance("Provider", 12.34, "USD", nil, Date(timeIntervalSince1970: 1))
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))

        let buttons = descendants(of: page).compactMap { $0 as? NSButton }
        let iconXButtons = buttons.filter { $0.identifier?.rawValue == AppPreferences.menuBarIconOffsetXKey }
        let amountXButtons = buttons.filter { $0.identifier?.rawValue == AppPreferences.menuBarAmountOffsetXKey }
        XCTAssertTrue(iconXButtons.isEmpty)
        let sliders = descendants(of: page).compactMap { $0 as? NSSlider }
        guard let widthSlider = sliders.first(where: {
            $0.identifier?.rawValue == AppPreferences.menuBarStatusItemWidthAdjustmentKey
        }) else {
            return XCTFail("Expected a status item width slider")
        }
        guard let iconOffsetSlider = sliders.first(where: {
            $0.identifier?.rawValue == AppPreferences.menuBarIconOffsetYKey
        }), let amountOffsetSlider = sliders.first(where: {
            $0.identifier?.rawValue == AppPreferences.menuBarAmountOffsetYKey
        }) else {
            return XCTFail("Expected icon and amount offset sliders")
        }
        XCTAssertTrue(amountXButtons.isEmpty)
        XCTAssertTrue(iconOffsetSlider is MenuBarWidthSlider)
        XCTAssertTrue(amountOffsetSlider is MenuBarWidthSlider)
        for offsetSlider in [iconOffsetSlider, amountOffsetSlider, widthSlider] {
            XCTAssertEqual(offsetSlider.alignmentRectInsets.top, 0)
            XCTAssertEqual(offsetSlider.alignmentRectInsets.left, 0)
            XCTAssertEqual(offsetSlider.alignmentRectInsets.bottom, 0)
            XCTAssertEqual(offsetSlider.alignmentRectInsets.right, 0)
            guard let host = SettingsRowView.enclosing(offsetSlider)?.accessoryView else {
                XCTFail("Expected a native-row accessory host around the slider")
                continue
            }
            XCTAssertEqual(host.alignmentRectInsets.top, 0)
            XCTAssertEqual(host.alignmentRectInsets.bottom, 0)
            XCTAssertEqual(host.alignmentRect(forFrame: host.bounds), host.bounds)
        }
        for offsetSlider in [iconOffsetSlider, amountOffsetSlider] {
            XCTAssertEqual(
                offsetSlider.minValue,
                AppPreferences.menuBarOffsetRange.lowerBound,
                accuracy: 0.001
            )
            XCTAssertEqual(
                offsetSlider.maxValue,
                AppPreferences.menuBarOffsetRange.upperBound,
                accuracy: 0.001
            )
            XCTAssertTrue(offsetSlider.isContinuous)
            XCTAssertFalse(offsetSlider.allowsTickMarkValuesOnly)
            XCTAssertEqual(offsetSlider.numberOfTickMarks, 21)
            if #available(macOS 26.0, *) {
                XCTAssertEqual(offsetSlider.neutralValue, 0, accuracy: 0.001)
            }
        }
        XCTAssertEqual(iconOffsetSlider.doubleValue, -0.3, accuracy: 0.001)
        XCTAssertEqual(amountOffsetSlider.doubleValue, 0.5, accuracy: 0.001)
        XCTAssertEqual(
            widthSlider.minValue,
            AppPreferences.menuBarStatusItemWidthAdjustmentRange.lowerBound,
            accuracy: 0.001
        )
        XCTAssertEqual(
            widthSlider.maxValue,
            AppPreferences.menuBarStatusItemWidthAdjustmentRange.upperBound,
            accuracy: 0.001
        )
        XCTAssertEqual(widthSlider.doubleValue, 0.6, accuracy: 0.001)
        XCTAssertTrue(widthSlider is MenuBarWidthSlider)
        XCTAssertTrue(widthSlider.isContinuous)
        XCTAssertFalse(widthSlider.allowsTickMarkValuesOnly)
        XCTAssertEqual(widthSlider.numberOfTickMarks, 21)
        if #available(macOS 26.0, *) {
            XCTAssertEqual(
                widthSlider.neutralValue,
                0,
                accuracy: 0.001
            )
        }
        XCTAssertEqual(
            widthSlider.constraints.first(where: { $0.firstAttribute == .width })?.constant ?? .nan,
            DashboardMenuBarPage.widthAdjustmentSliderWidth,
            accuracy: 0.001
        )
        let widthMinimumLabel = descendants(of: page)
            .compactMap { $0 as? NSTextField }
            .first { $0.identifier?.rawValue == DashboardMenuBarPage.widthAdjustmentSliderMinimumIdentifier }
        let widthMaximumLabel = descendants(of: page)
            .compactMap { $0 as? NSTextField }
            .first { $0.identifier?.rawValue == DashboardMenuBarPage.widthAdjustmentSliderMaximumIdentifier }
        XCTAssertEqual(widthMinimumLabel?.stringValue, "窄")
        XCTAssertEqual(widthMaximumLabel?.stringValue, "宽")
        XCTAssertFalse(buttons.contains {
            $0.identifier?.rawValue == "menuBarStatusItemWidthAdjustmentReset"
        })
        XCTAssertEqual(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconOffsetSliderMinimumIdentifier }?.stringValue,
            "下"
        )
        XCTAssertEqual(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.iconOffsetSliderMaximumIdentifier }?.stringValue,
            "上"
        )
        XCTAssertEqual(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.amountOffsetSliderMinimumIdentifier }?.stringValue,
            "下"
        )
        XCTAssertEqual(
            descendants(of: page)
                .compactMap { $0 as? NSTextField }
                .first { $0.identifier?.rawValue == DashboardMenuBarPage.amountOffsetSliderMaximumIdentifier }?.stringValue,
            "上"
        )

        let labels = descendants(of: page).compactMap { $0 as? NSTextField }
        let iconSummary = labels.first { $0.identifier?.rawValue == DashboardMenuBarPage.iconOffsetSummaryIdentifier }
        let amountSummary = labels.first { $0.identifier?.rawValue == DashboardMenuBarPage.amountOffsetSummaryIdentifier }
        XCTAssertTrue(
            settingsText(
                iconSummary?.stringValue,
                equals: "−0.3 pt"
            ),
            "icon offset summary"
        )
        XCTAssertTrue(
            settingsText(
                amountSummary?.stringValue,
                equals: "+0.5 pt"
            ),
            "amount offset summary"
        )
        XCTAssertTrue(
            settingsText(
                labels.first { $0.identifier?.rawValue == DashboardMenuBarPage.widthAdjustmentSummaryIdentifier }?.stringValue,
                equals: "+0.6 pt"
            ),
            "width adjustment summary"
        )
        let labelStrings = labels.map(\.stringValue)
        XCTAssertTrue(labelStrings.contains("布局"))
        XCTAssertFalse(labelStrings.contains("字号"))
        XCTAssertFalse(labelStrings.contains("细节微调"))
        XCTAssertTrue(labelStrings.contains("调整菜单栏文字大小"))
        let rowTitles = ["菜单栏字号", "图标上下位置", "数值上下位置", "与其他菜单栏图标的间距"]
        let rowIndices = rowTitles.compactMap { labelStrings.firstIndex(of: $0) }
        XCTAssertEqual(rowIndices.count, rowTitles.count)
        XCTAssertEqual(rowIndices, rowIndices.sorted())
        XCTAssertFalse(labelStrings.contains("10.4 / 8.0 pt"))

        let previewIcon = descendants(of: page).first { $0.identifier?.rawValue == "menuBarPreviewIcon" }
        let previewText = descendants(of: page).first { $0.identifier?.rawValue == "menuBarPreviewText" }
        page.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        page.layoutSubtreeIfNeeded()
        controller.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil
        )
        page.layoutSubtreeIfNeeded()
        let previewIconX = previewIcon?.layer?.affineTransform().tx ?? CGFloat.nan
        let previewTextX = previewText?.layer?.affineTransform().tx ?? CGFloat.nan
        XCTAssertEqual(previewIconX - previewTextX, 0.6, accuracy: 0.001)
        // The same automatic centering compensation is applied to both
        // components; it must not consume their explicit relative offsets.
        XCTAssertEqual(previewIconX - 0.2, previewTextX - (-0.4), accuracy: 0.001)
        XCTAssertEqual(
            previewIcon?.layer?.affineTransform().ty ?? CGFloat.nan,
            -0.3 + MenuBarLayout.singleLineIconYOffset,
            accuracy: 0.001
        )
        let previewPrimary = try! XCTUnwrap(
            descendants(of: page).first {
                $0.identifier?.rawValue == DashboardMenuBarPage.previewPrimaryIdentifier
            } as? NSTextField
        )
        let previewBackground = try! XCTUnwrap(previewBackgroundAncestor(of: previewPrimary))
        let primaryInk = try! XCTUnwrap(
            MenuBarLayout.appKitRenderedTextBounds(
                for: previewPrimary,
                frameSize: previewPrimary.bounds.size
            )
        )
        let renderedPrimaryInk = primaryInk
            .offsetBy(
                dx: previewPrimary.convert(primaryInk, to: previewBackground).minX - primaryInk.minX
                    + (previewText?.layer?.affineTransform().tx ?? 0),
                dy: previewPrimary.convert(primaryInk, to: previewBackground).minY - primaryInk.minY
                    + (previewText?.layer?.affineTransform().ty ?? 0)
            )
        XCTAssertEqual(
            renderedPrimaryInk.midY,
            previewBackground.bounds.midY
                + preferences.menuBarAmountOffsetY
                + MenuBarLayout.singleLinePrimaryAutomaticYOffset(
                    fontSize: CGFloat(preferences.menuBarFontSizePreset.primarySize)
                ),
            accuracy: 0.5
        )

        widthSlider.doubleValue = 0.7
        relay.adjustOffsetValue(widthSlider)
        XCTAssertEqual(preferences.menuBarStatusItemWidthAdjustment, 0.7, accuracy: 0.001)
        iconOffsetSlider.doubleValue = 0.7
        relay.adjustOffsetValue(iconOffsetSlider)
        amountOffsetSlider.doubleValue = -0.8
        relay.adjustOffsetValue(amountOffsetSlider)
        XCTAssertEqual(preferences.menuBarIconOffsetY, 0.7, accuracy: 0.001)
        XCTAssertEqual(preferences.menuBarAmountOffsetY, -0.8, accuracy: 0.001)
        preferences.showMenuBarIcon = false
        controller.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil
        )
        let refreshedButtons = descendants(of: page).compactMap { $0 as? NSButton }
        let refreshedSliders = descendants(of: page).compactMap { $0 as? NSSlider }
        XCTAssertTrue(refreshedButtons
            .filter { $0.identifier?.rawValue == AppPreferences.menuBarIconOffsetXKey }
            .isEmpty)
        XCTAssertTrue(refreshedSliders
            .filter { $0.identifier?.rawValue == AppPreferences.menuBarIconOffsetYKey }
            .allSatisfy { !$0.isEnabled })
        XCTAssertTrue(refreshedButtons
            .filter { $0.identifier?.rawValue == AppPreferences.menuBarAmountOffsetXKey }
            .isEmpty)
        XCTAssertTrue(refreshedSliders
            .filter { $0.identifier?.rawValue == AppPreferences.menuBarAmountOffsetYKey }
            .allSatisfy { $0.isEnabled })
        XCTAssertTrue(refreshedSliders
            .filter { $0.identifier?.rawValue == AppPreferences.menuBarStatusItemWidthAdjustmentKey }
            .allSatisfy { $0.isEnabled })

        preferences.menuBarIconOffsetY = 0.7
        preferences.menuBarAmountOffsetY = -0.8
        controller.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil
        )
        let refreshedLabels = descendants(of: page).compactMap { $0 as? NSTextField }
        XCTAssertEqual(
            refreshedLabels.first { $0.identifier?.rawValue == DashboardMenuBarPage.iconOffsetSummaryIdentifier }
                .map { normalizeSettingsText($0.stringValue) },
            "+0.7 pt"
        )
        XCTAssertEqual(
            refreshedLabels.first { $0.identifier?.rawValue == DashboardMenuBarPage.amountOffsetSummaryIdentifier }
                .map { normalizeSettingsText($0.stringValue) },
            "−0.8 pt"
        )
        XCTAssertEqual(
            refreshedSliders.first { $0.identifier?.rawValue == AppPreferences.menuBarIconOffsetYKey }?.doubleValue ?? .nan,
            0.7,
            accuracy: 0.001
        )
        XCTAssertEqual(
            refreshedSliders.first { $0.identifier?.rawValue == AppPreferences.menuBarAmountOffsetYKey }?.doubleValue ?? .nan,
            -0.8,
            accuracy: 0.001
        )
    }

    func testMenuBarPreviewRowsAdaptForJapaneseAndEnglishWindowWidths() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let suiteName = "DashboardPreferencePagesTests.MenuBarAdaptiveRows.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let snapshot = Snapshot.official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1))
        let subtitleByLanguage: [AppLanguage: String] = [
            .japanese: "サービスプロバイダーのデータをメニューバーにリアルタイム表示",
            .english: "The menu bar updates with provider data in real time",
            .simplifiedChinese: "菜单栏会随服务商数据实时更新"
        ]
        for language in [AppLanguage.japanese, .english, .simplifiedChinese] {
            AppLanguage.selected = language
            let page = DashboardMenuBarPage().make(.init(
                preferences: AppPreferences(defaults: defaults),
                snapshot: snapshot,
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: DashboardPreferencePageRelay()
            ))
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 516, height: 520),
                styleMask: [.borderless],
                backing: .buffered,
                defer: false
            )
            defer { window.orderOut(nil) }
            pinMenuPage(page, in: window, width: 516, height: 520)

            let subtitleText = try XCTUnwrap(subtitleByLanguage[language])
            let subtitle = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSTextField }
                    .first { $0.stringValue == subtitleText }
            )
            let row = try XCTUnwrap(SettingsRowView.enclosing(subtitle))
            let section = try XCTUnwrap(SettingsSectionView.enclosing(row))
            let card = section.cardView
            let control = try XCTUnwrap(row.accessoryView)
            let narrowHeight = row.frame.height
            let labelsFrame = row.labelsStack.convert(row.labelsStack.bounds, to: row)
            let previewFrame = control.convert(control.bounds, to: row)
            XCTAssertEqual(
                row.contentStack.orientation,
                .horizontal,
                "\(language.rawValue) preview must stay beside the labels instead of wrapping below"
            )
            XCTAssertLessThan(
                labelsFrame.maxX,
                previewFrame.minX - 0.5,
                "\(language.rawValue) preview must stay to the right of the labels"
            )
            XCTAssertFalse(
                labelsFrame.intersects(previewFrame),
                "\(language.rawValue) preview must not sit on a dedicated row below the labels"
            )
            let subtitleFrame = subtitle.convert(subtitle.bounds, to: row)
            XCTAssertGreaterThan(subtitle.bounds.width, 40, "\(language.rawValue) preview subtitle must remain readable beside the preview")
            XCTAssertGreaterThan(subtitle.bounds.height, 1, "\(language.rawValue) preview subtitle must remain visible")
            XCTAssertTrue(
                row.bounds.insetBy(dx: 0, dy: -0.5).contains(subtitleFrame),
                "\(language.rawValue) preview subtitle must stay inside the row"
            )
            assertTextFieldIsNotClipped(
                subtitle,
                "\(language.rawValue) preview subtitle must not be clipped"
            )
            XCTAssertGreaterThanOrEqual(control.frame.minY, row.bounds.minY - 0.5, "\(language.rawValue) preview control must stay inside the row")
            XCTAssertLessThanOrEqual(control.frame.maxY, row.bounds.maxY + 0.5, "\(language.rawValue) preview control must stay inside the row")
            assertNativeSectionCardLayout(section)

            pinMenuPage(page, in: window, width: 740, height: 520)
            XCTAssertEqual(
                row.contentStack.orientation,
                .horizontal,
                "\(language.rawValue) preview must stay beside the labels at a wide width"
            )
            XCTAssertEqual(
                row.frame.height,
                DashboardSettingsComponents.standardRowHeight,
                accuracy: 0.5,
                "\(language.rawValue) preview row must match the standard settings-row height at a wide width"
            )

            pinMenuPage(page, in: window, width: 516, height: 520)
            XCTAssertEqual(
                row.frame.height,
                narrowHeight,
                accuracy: 0.5,
                "\(language.rawValue) preview row should recover at narrow width"
            )
            XCTAssertEqual(
                row.contentStack.orientation,
                .horizontal,
                "\(language.rawValue) preview must stay beside the labels after returning to 516"
            )
        }
    }

    func testPositionAdjustmentsKeepAlignedReadoutsAndFullDescriptionsAcrossLanguagesAndWidths() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let valueIdentifiers = [DashboardMenuBarPage.iconOffsetSummaryIdentifier,
                                DashboardMenuBarPage.amountOffsetSummaryIdentifier,
                                DashboardMenuBarPage.widthAdjustmentSummaryIdentifier]
        let descriptionKeys: [LocalizationKey] = [.keyDashboardMenuBarIconVerticalPositionDetail,
                                                 .keyDashboardMenuBarAmountVerticalPositionDetail,
                                                 .keyDashboardMenuBarItemSpacingDetail]
        for language in AppLanguage.allCases where language != .system {
            AppLanguage.selected = language
            let suite = "MenuBarPositionLayout.\(UUID().uuidString)"
            let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
            defer { defaults.removePersistentDomain(forName: suite) }
            let preferences = AppPreferences(defaults: defaults)
            preferences.menuBarIconOffsetY = -10
            preferences.menuBarAmountOffsetY = 2.5
            let controller = DashboardMenuBarPage()
            let page = controller.make(.init(
                preferences: preferences, snapshot: .official("OpenAI", 72, "7-day", "2h", Date()), menuBarSnapshot: { $0 },
                iconImage: nil, relay: DashboardPreferencePageRelay()
            ))
            let labels = try valueIdentifiers.map { try XCTUnwrap(descendant(withIdentifier: $0, in: page) as? NSTextField) }
            let rows = try labels.map { try XCTUnwrap(SettingsRowView.enclosing($0)) }
            let sliders = try rows.map { try XCTUnwrap(descendants(of: $0).compactMap { $0 as? NSSlider }.first) }
            let section = try XCTUnwrap(SettingsSectionView.enclosing(rows[0]))
            let reset = try XCTUnwrap(descendant(withIdentifier: DashboardMenuBarPage.positionResetIdentifier, in: page) as? NSButton)
            XCTAssertEqual(section.contentViews, rows)
            XCTAssertFalse(reset.isDescendant(of: section.cardView))
            XCTAssertEqual(labels.map(\.stringValue), ["−10.0 pt", "+2.5 pt", "0.0 pt"])
            XCTAssertEqual(rows.map { $0.detailLabel.stringValue }, descriptionKeys.map { tr($0) })
            XCTAssertTrue(sliders.allSatisfy { $0.numberOfTickMarks == 21 })
            XCTAssertTrue(labels.allSatisfy { $0.alignment == .right })

            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 740, height: 700),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            defer { window.orderOut(nil) }
            for width: CGFloat in [740, 516, 360, 740] {
                pinMenuPage(page, in: window, width: width, height: 700)
                let resetFrame = reset.convert(reset.bounds, to: section)
                let headingFrame = section.headingLabel.convert(section.headingLabel.bounds, to: section)
                XCTAssertEqual(resetFrame.maxX, section.cardView.frame.maxX, accuracy: 1)
                XCTAssertEqual(resetFrame.midY, headingFrame.midY, accuracy: 1)
                XCTAssertGreaterThanOrEqual(resetFrame.minX, headingFrame.maxX)
                let firstSlider = sliders[0].convert(sliders[0].bounds, to: section)
                let firstValue = labels[0].convert(labels[0].bounds, to: section)
                for (index, row) in rows.enumerated() {
                    let slider = sliders[index]
                    let value = labels[index]
                    let track = slider.convert(slider.bounds, to: section)
                    let readout = value.convert(value.bounds, to: section)
                    XCTAssertEqual(track.midX, firstSlider.midX, accuracy: 1)
                    XCTAssertEqual(track.width, firstSlider.width, accuracy: 1)
                    if width >= 516 { XCTAssertEqual(track.width, 220, accuracy: 1) }
                    XCTAssertEqual(readout.maxX, firstValue.maxX, accuracy: 1)
                    XCTAssertEqual(readout.width, firstValue.width, accuracy: 1)
                    XCTAssertEqual(readout.midY, track.midY, accuracy: 1)
                    XCTAssertGreaterThan(readout.minX, track.maxX)
                    XCTAssertGreaterThanOrEqual(row.labelsStack.bounds.width, SettingsRowView.minimumInlineLabelWidth - 1)
                    assertTextFieldIsNotClipped(row.titleLabel, "title at \(width) for \(language)")
                    assertTextFieldIsNotClipped(row.detailLabel, "description at \(width) for \(language)")
                    XCTAssertGreaterThanOrEqual(value.bounds.width + 0.5, value.intrinsicContentSize.width)
                }
            }
        }
    }

    func testPositionResetThroughDashboardButtonPreservesSavedHorizontalOffsets() throws {
        let defaults = UserDefaults.standard
        let values: [(String, Double)] = [
            (AppPreferences.menuBarIconOffsetXKey, 1.4),
            (AppPreferences.menuBarAmountOffsetXKey, -2.1),
            (AppPreferences.menuBarIconOffsetYKey, 3.2),
            (AppPreferences.menuBarAmountOffsetYKey, -4.3),
            (AppPreferences.menuBarStatusItemWidthAdjustmentKey, 5.4)
        ]
        let previous = values.map { ($0.0, defaults.object(forKey: $0.0)) }
        defer { for (key, value) in previous { defaults.set(value, forKey: key) } }
        for (key, value) in values { defaults.set(value, forKey: key) }

        let delegate = AppDelegate(repository: CCSwitchRepository(
            databaseURL: URL(fileURLWithPath: "/nonexistent/issue-714-position-reset.db")
        ))
        let composition = delegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let page = composition.makePageForTesting(.menuBar)
        let button = try XCTUnwrap(descendant(withIdentifier: DashboardMenuBarPage.positionResetIdentifier, in: page) as? NSButton)
        XCTAssertTrue(button.isEnabled)
        button.performClick(nil)
        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.menuBarIconOffsetX, 1.4)
        XCTAssertEqual(preferences.menuBarAmountOffsetX, -2.1)
        XCTAssertEqual(preferences.menuBarIconOffsetY, 0)
        XCTAssertEqual(preferences.menuBarAmountOffsetY, 0)
        XCTAssertEqual(preferences.menuBarStatusItemWidthAdjustment, 0)
    }

    func testPositionResetRespondsToEachOffsetAndTransientWidthAndRestoresReadouts() throws {
        let suite = "MenuBarPositionReset.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        let relay = DashboardPreferencePageRelay()
        let snapshot = Snapshot.official("OpenAI", 72, "7-day", "2h", Date())
        func refresh() {
            controller.refresh(snapshot: snapshot, preferences: preferences, menuBarSnapshot: { $0 }, iconImage: nil)
        }
        var resets = 0
        relay.onOffsetReset = { identifier in
            XCTAssertEqual(identifier, DashboardMenuBarPage.positionResetIdentifier)
            resets += 1
            preferences.menuBarIconOffsetY = 0
            preferences.menuBarAmountOffsetY = 0
            preferences.menuBarStatusItemWidthAdjustment = 0
            controller.finishWidthAdjustment(0, horizontalPadding: 10)
            refresh()
        }
        let page = controller.make(.init(preferences: preferences, snapshot: snapshot,
                                         menuBarSnapshot: { $0 }, iconImage: nil, relay: relay))
        let reset = try XCTUnwrap(descendant(withIdentifier: DashboardMenuBarPage.positionResetIdentifier, in: page) as? NSButton)
        let readouts = try [DashboardMenuBarPage.iconOffsetSummaryIdentifier,
                            DashboardMenuBarPage.amountOffsetSummaryIdentifier,
                            DashboardMenuBarPage.widthAdjustmentSummaryIdentifier].map {
            try XCTUnwrap(descendant(withIdentifier: $0, in: page) as? NSTextField)
        }
        let sliders = try readouts.map { value in
            try XCTUnwrap(value.superview?.subviews.compactMap { $0 as? NSSlider }.first)
        }
        let amountEndpoints = try [DashboardMenuBarPage.amountOffsetSliderMinimumIdentifier,
                                   DashboardMenuBarPage.amountOffsetSliderMaximumIdentifier].map {
            try XCTUnwrap(descendant(withIdentifier: $0, in: page) as? NSTextField)
        }
        XCTAssertFalse(reset.isEnabled)
        preferences.menuBarIconOffsetY = -1.1
        refresh()
        XCTAssertTrue(reset.isEnabled)
        XCTAssertEqual(readouts[0].stringValue, "−1.1 pt")
        preferences.menuBarIconOffsetY = 0
        preferences.menuBarAmountOffsetY = 2.5
        refresh()
        XCTAssertTrue(reset.isEnabled)
        XCTAssertEqual(readouts[1].stringValue, "+2.5 pt")
        preferences.menuBarAmountOffsetY = 0
        refresh()
        XCTAssertFalse(reset.isEnabled)
        controller.refreshWidthAdjustment(-10, horizontalPadding: 10)
        XCTAssertTrue(reset.isEnabled)
        XCTAssertEqual(readouts[2].stringValue, "−10.0 pt")
        XCTAssertEqual(sliders[2].doubleValue, 0, "Do not fight the slider during tracking")
        preferences.menuBarIconOffsetY = 2
        preferences.menuBarAmountOffsetY = 3
        preferences.showMenuBarAmount = false
        refresh()
        XCTAssertFalse(sliders[1].isEnabled)
        XCTAssertEqual(readouts[1].textColor, .disabledControlTextColor)
        XCTAssertTrue(amountEndpoints.allSatisfy { $0.textColor == .disabledControlTextColor })
        XCTAssertEqual(readouts[2].textColor, .secondaryLabelColor)
        XCTAssertTrue(reset.isEnabled)
        reset.performClick(nil)
        XCTAssertEqual(resets, 1)
        XCTAssertEqual(readouts.map(\.stringValue), ["0.0 pt", "0.0 pt", "0.0 pt"])
        XCTAssertEqual(sliders.map(\.doubleValue), [0, 0, 0])
        XCTAssertFalse(reset.isEnabled)
        preferences.showMenuBarAmount = true
        refresh()
        XCTAssertTrue(sliders[1].isEnabled)
        XCTAssertEqual(readouts[1].textColor, .secondaryLabelColor)
        XCTAssertTrue(amountEndpoints.allSatisfy { $0.textColor == .secondaryLabelColor })
    }

    func testMenuBarFontSizePresetControlKeepsDefaultRatioAndRefreshesPreview() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuBarFontSize.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.menuBarFontSizePreset = .medium
        let controller = DashboardMenuBarPage()
        let relay = DashboardPreferencePageRelay()
        relay.onMenuBarFontSizePreset = { preset in
            preferences.menuBarFontSizePreset = preset
            controller.refresh(
                snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))

        let popupControls = descendants(of: page).compactMap { $0 as? NSPopUpButton }
        let fontPresetControls = popupControls.filter {
            $0.identifier?.rawValue == AppPreferences.menuBarFontSizePresetKey
        }
        XCTAssertEqual(fontPresetControls.count, 1)
        let fontPresetControl = try XCTUnwrap(fontPresetControls.first)
        let fontPresetWidthConstraint = try XCTUnwrap(fontPresetControl.constraints.first {
            $0.firstAttribute == .width && $0.relation == .equal
        })
        XCTAssertEqual(fontPresetWidthConstraint.constant, DashboardMenuBarPage.fontSizePresetWidth, accuracy: 0.001)
        XCTAssertEqual(
            fontPresetControl.selectedItem?.representedObject as? String,
            MenuBarFontSizePreset.medium.rawValue
        )
        XCTAssertEqual(
            fontPresetControl.numberOfItems,
            MenuBarFontSizePreset.allCases.count
        )
        XCTAssertEqual(fontPresetControl.itemTitle(at: 0), "Large")
        XCTAssertEqual(fontPresetControl.itemTitle(at: 1), "Medium")
        XCTAssertEqual(fontPresetControl.itemTitle(at: 2), "Small")
        XCTAssertEqual(fontPresetControl.item(at: MenuBarFontSizePreset.large.segmentIndex)?.state, .off)
        XCTAssertEqual(fontPresetControl.item(at: MenuBarFontSizePreset.medium.segmentIndex)?.state, .on)
        XCTAssertEqual(fontPresetControl.item(at: MenuBarFontSizePreset.small.segmentIndex)?.state, .off)
        XCTAssertTrue(popupControls.allSatisfy {
            $0.identifier?.rawValue != AppPreferences.menuBarPrimaryFontSizeKey
                && $0.identifier?.rawValue != AppPreferences.menuBarSecondaryFontSizeKey
        })
        XCTAssertEqual(
            fontPresetControl.action,
            #selector(DashboardPreferencePageRelay.menuBarFontSizePreset(_:))
        )
        XCTAssertTrue(fontPresetControl.toolTip?.contains("11.7/9") == true)

        let labels = descendants(of: page).compactMap { $0 as? NSTextField }
        XCTAssertTrue(labels.contains { $0.stringValue == "Layout" })
        XCTAssertTrue(labels.contains { $0.stringValue == "Menu bar font size" })
        XCTAssertTrue(labels.contains { $0.stringValue == "Adjust menu bar text size" })
        XCTAssertFalse(labels.contains { $0.stringValue == "11.7 / 9.0 pt" })

        let previewPrimary = try XCTUnwrap(
            descendants(of: page).first {
                $0.identifier?.rawValue == DashboardMenuBarPage.previewPrimaryIdentifier
            } as? NSTextField
        )
        let previewSecondary = try XCTUnwrap(
            descendants(of: page).first {
                $0.identifier?.rawValue == DashboardMenuBarPage.previewSecondaryIdentifier
            } as? NSTextField
        )
        XCTAssertEqual(previewPrimary.font?.pointSize ?? .nan, 11.7, accuracy: 0.001)
        XCTAssertEqual(
            previewSecondary.font?.pointSize ?? .nan,
            9.0,
            accuracy: 0.001
        )
        XCTAssertEqual(previewPrimary.frame.minX, previewSecondary.frame.minX, accuracy: 0.001)
        XCTAssertEqual(previewPrimary.frame.width, previewSecondary.frame.width, accuracy: 0.001)

        for preset in MenuBarFontSizePreset.allCases {
            fontPresetControl.selectItem(at: preset.segmentIndex)
            relay.menuBarFontSizePreset(fontPresetControl)

            XCTAssertEqual(preferences.menuBarFontSizePreset, preset)
            XCTAssertEqual(preferences.menuBarFontSize, preset.primarySize, accuracy: 0.001)
            XCTAssertEqual(
                preferences.menuBarSecondaryFontSize,
                preset.secondarySize,
                accuracy: 0.001
            )
            XCTAssertEqual(fontPresetControl.indexOfSelectedItem, preset.segmentIndex)
            XCTAssertEqual(fontPresetControl.title, fontPresetControl.itemTitle(at: preset.segmentIndex))
            for (index, item) in fontPresetControl.itemArray.enumerated() {
                XCTAssertEqual(item.state, index == preset.segmentIndex ? .on : .off)
            }
            XCTAssertEqual(previewPrimary.font?.pointSize ?? .nan, preset.primarySize, accuracy: 0.001)
            XCTAssertEqual(previewSecondary.font?.pointSize ?? .nan, preset.secondarySize, accuracy: 0.001)
        }

        preferences.menuBarFontSizePreset = .small
        fontPresetControl.selectItem(at: MenuBarFontSizePreset.medium.segmentIndex)
        for (index, item) in fontPresetControl.itemArray.enumerated() {
            item.state = index == MenuBarFontSizePreset.medium.segmentIndex ? .on : .off
        }
        XCTAssertEqual(fontPresetControl.indexOfSelectedItem, MenuBarFontSizePreset.medium.segmentIndex)
        NotificationCenter.default.post(
            name: NSMenu.didEndTrackingNotification,
            object: fontPresetControl.menu
        )
        XCTAssertEqual(fontPresetControl.indexOfSelectedItem, MenuBarFontSizePreset.small.segmentIndex)
        XCTAssertEqual(fontPresetControl.title, "Small")
        for (index, item) in fontPresetControl.itemArray.enumerated() {
            XCTAssertEqual(item.state, index == MenuBarFontSizePreset.small.segmentIndex ? .on : .off)
        }

        let restoredPreferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(restoredPreferences.menuBarFontSizePreset, .small)
        let rebuiltController = DashboardMenuBarPage()
        let rebuiltPage = rebuiltController.make(.init(
            preferences: restoredPreferences,
            snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        let rebuiltFontPresetControl = try XCTUnwrap(
            descendants(of: rebuiltPage)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == AppPreferences.menuBarFontSizePresetKey }
        )
        XCTAssertEqual(rebuiltFontPresetControl.indexOfSelectedItem, MenuBarFontSizePreset.small.segmentIndex)
        XCTAssertEqual(rebuiltFontPresetControl.title, "Small")

        XCTAssertFalse(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .contains { $0.title == "Default" },
            "The font-size section should only expose the native preset popup"
        )

        controller.refresh(
            snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil
        )
        XCTAssertEqual(fontPresetControl.indexOfSelectedItem, MenuBarFontSizePreset.small.segmentIndex)
        XCTAssertEqual(fontPresetControl.title, "Small")

        preferences.showMenuBarAmount = false
        controller.refresh(
            snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil
        )
        let refreshedFontPresetControl = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == AppPreferences.menuBarFontSizePresetKey }
        )
        XCTAssertFalse(refreshedFontPresetControl.isEnabled)
    }

    func testMenuBarIconSizePresetControlRefreshesPreviewAndPersists() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuBarIconSize.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(preferences.menuBarIconSizePreset, .medium)
        let controller = DashboardMenuBarPage()
        let relay = DashboardPreferencePageRelay()
        relay.onMenuBarIconSizePreset = { preset in
            preferences.menuBarIconSizePreset = preset
            controller.refresh(
                snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: nil
            )
        }
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))

        let popupControls = descendants(of: page).compactMap { $0 as? NSPopUpButton }
        let iconPresetControls = popupControls.filter {
            $0.identifier?.rawValue == AppPreferences.menuBarIconSizePresetKey
        }
        XCTAssertEqual(iconPresetControls.count, 1)
        let iconPresetControl = try XCTUnwrap(iconPresetControls.first)
        let iconPresetWidthConstraint = try XCTUnwrap(iconPresetControl.constraints.first {
            $0.firstAttribute == .width && $0.relation == .equal
        })
        XCTAssertEqual(
            iconPresetWidthConstraint.constant,
            DashboardMenuBarPage.iconSizePresetWidth,
            accuracy: 0.001
        )
        XCTAssertEqual(
            iconPresetControl.selectedItem?.representedObject as? String,
            MenuBarIconSizePreset.medium.rawValue
        )
        XCTAssertEqual(iconPresetControl.numberOfItems, MenuBarIconSizePreset.allCases.count)
        XCTAssertEqual(iconPresetControl.itemTitle(at: 0), "Large")
        XCTAssertEqual(iconPresetControl.itemTitle(at: 1), "Medium")
        XCTAssertEqual(iconPresetControl.itemTitle(at: 2), "Small")
        XCTAssertEqual(iconPresetControl.item(at: MenuBarIconSizePreset.large.segmentIndex)?.state, .off)
        XCTAssertEqual(iconPresetControl.item(at: MenuBarIconSizePreset.medium.segmentIndex)?.state, .on)
        XCTAssertEqual(iconPresetControl.item(at: MenuBarIconSizePreset.small.segmentIndex)?.state, .off)
        XCTAssertEqual(
            iconPresetControl.action,
            #selector(DashboardPreferencePageRelay.menuBarIconSizePreset(_:))
        )
        XCTAssertTrue(iconPresetControl.toolTip?.contains("20") == true)

        let labels = descendants(of: page).compactMap { $0 as? NSTextField }
        XCTAssertTrue(labels.contains { $0.stringValue == "Layout" })
        XCTAssertTrue(labels.contains { $0.stringValue == "Menu bar icon size" })
        XCTAssertTrue(labels.contains { $0.stringValue == "Adjust menu bar icon size" })

        let previewIcon = try XCTUnwrap(
            descendants(of: page).first {
                $0.identifier?.rawValue == "menuBarPreviewIcon"
            }
        )
        func previewIconSize() throws -> CGFloat {
            let width = try XCTUnwrap(previewIcon.constraints.first {
                $0.firstAttribute == .width && $0.relation == .equal
            })
            return width.constant
        }
        XCTAssertEqual(try previewIconSize(), MenuBarIconSizePreset.medium.pointSize, accuracy: 0.001)

        for preset in MenuBarIconSizePreset.allCases {
            iconPresetControl.selectItem(at: preset.segmentIndex)
            relay.menuBarIconSizePreset(iconPresetControl)

            XCTAssertEqual(preferences.menuBarIconSizePreset, preset)
            XCTAssertEqual(preferences.menuBarIconSize, preset.pointSize, accuracy: 0.001)
            XCTAssertEqual(iconPresetControl.indexOfSelectedItem, preset.segmentIndex)
            XCTAssertEqual(iconPresetControl.title, iconPresetControl.itemTitle(at: preset.segmentIndex))
            for (index, item) in iconPresetControl.itemArray.enumerated() {
                XCTAssertEqual(item.state, index == preset.segmentIndex ? .on : .off)
            }
            XCTAssertEqual(try previewIconSize(), preset.pointSize, accuracy: 0.001)
        }

        preferences.menuBarIconSizePreset = .small
        iconPresetControl.selectItem(at: MenuBarIconSizePreset.medium.segmentIndex)
        for (index, item) in iconPresetControl.itemArray.enumerated() {
            item.state = index == MenuBarIconSizePreset.medium.segmentIndex ? .on : .off
        }
        NotificationCenter.default.post(
            name: NSMenu.didEndTrackingNotification,
            object: iconPresetControl.menu
        )
        XCTAssertEqual(iconPresetControl.indexOfSelectedItem, MenuBarIconSizePreset.small.segmentIndex)
        XCTAssertEqual(iconPresetControl.title, "Small")

        let restoredPreferences = AppPreferences(defaults: defaults)
        XCTAssertEqual(restoredPreferences.menuBarIconSizePreset, .small)
        let rebuiltController = DashboardMenuBarPage()
        let rebuiltPage = rebuiltController.make(.init(
            preferences: restoredPreferences,
            snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        let rebuiltIconPresetControl = try XCTUnwrap(
            descendants(of: rebuiltPage)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == AppPreferences.menuBarIconSizePresetKey }
        )
        XCTAssertEqual(rebuiltIconPresetControl.indexOfSelectedItem, MenuBarIconSizePreset.small.segmentIndex)
        XCTAssertEqual(rebuiltIconPresetControl.title, "Small")

        preferences.showMenuBarIcon = false
        controller.refresh(
            snapshot: .official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil
        )
        XCTAssertFalse(iconPresetControl.isEnabled)
        XCTAssertEqual(preferences.menuBarFontSizePreset, .large)
    }

    func testMenuBarWidthOnlyRefreshUpdatesSummaryWithoutFightingSlider() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.MenuBarWidthOnlyRefresh.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: .balance("Provider", 12.34, "USD", nil, Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))

        controller.refreshWidthAdjustment(7.4, horizontalPadding: 10)

        let slider = descendants(of: page)
            .compactMap { $0 as? NSSlider }
            .first { $0.identifier?.rawValue == AppPreferences.menuBarStatusItemWidthAdjustmentKey }
        let summary = descendants(of: page)
            .compactMap { $0 as? NSTextField }
            .first { $0.identifier?.rawValue == DashboardMenuBarPage.widthAdjustmentSummaryIdentifier }
        XCTAssertEqual(
            slider?.doubleValue ?? .nan,
            AppPreferences.menuBarStatusItemWidthAdjustmentDefault,
            accuracy: 0.001
        )
        XCTAssertTrue(
            settingsText(
                summary?.stringValue,
                equals: "+7.4 pt"
            ),
            "width-only refresh summary"
        )

        controller.finishWidthAdjustment(7.4, horizontalPadding: 10)
        XCTAssertEqual(slider?.doubleValue ?? .nan, 7.4, accuracy: 0.001)
    }

    func testMenuBarWidthTransientRefreshDoesNotFightSliderTracking() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.MenuBarWidthTransientRefresh.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: .balance("Provider", 12.34, "USD", nil, Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        guard let slider = descendants(of: page)
            .compactMap({ $0 as? NSSlider })
            .first(where: { $0.identifier?.rawValue == AppPreferences.menuBarStatusItemWidthAdjustmentKey })
        else {
            return XCTFail("Expected width slider")
        }

        slider.doubleValue = 4.2
        controller.refreshWidthAdjustment(7.4, horizontalPadding: 10)
        XCTAssertEqual(
            slider.doubleValue,
            4.2,
            accuracy: 0.001,
            "live preview must not write back into the slider during AppKit tracking"
        )

        controller.finishWidthAdjustment(7.4, horizontalPadding: 10)
        XCTAssertEqual(slider.doubleValue, 7.4, accuracy: 0.001)
    }

    func testMenuBarRefreshSkipsEquivalentVisibleInputsBeforeAppKitMeasurement() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "DashboardPreferencePagesTests.MenuBarRefreshSignature.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        defer { controller.teardown() }
        let initial = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1)
        )
        let iconImage = NSImage(size: NSSize(width: 16, height: 16))
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: initial,
            menuBarSnapshot: { $0 },
            iconImage: iconImage,
            relay: DashboardPreferencePageRelay(),
            statusItemVisibility: .visible
        ))
        page.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        page.layoutSubtreeIfNeeded()
        controller.refresh(
            snapshot: initial,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: iconImage,
            statusItemVisibility: .visible
        )

        let applied = controller.refreshApplyCountForTesting
        let warningRefreshes = controller.warningRefreshCountForTesting
        let settingsRefreshes = controller.settingsRefreshCountForTesting
        let previewRefreshes = controller.previewRefreshCountForTesting
        let previewLayouts = controller.previewCardLayoutCountForTesting
        let quotaLayouts = controller.quotaCardLayoutCountForTesting
        let iconTaskLayouts = controller.iconTaskCardLayoutCountForTesting
        for offset in 0..<100 {
            controller.refresh(
                snapshot: Snapshot.balance(
                    "Provider",
                    80,
                    "USD",
                    nil,
                    Date(timeIntervalSince1970: TimeInterval(offset + 2))
                ),
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: iconImage,
                statusItemVisibility: .visible
            )
        }

        XCTAssertEqual(controller.refreshApplyCountForTesting, applied)
        XCTAssertEqual(controller.refreshSkipCountForTesting, 100)
        XCTAssertEqual(controller.warningRefreshCountForTesting, warningRefreshes)
        XCTAssertEqual(controller.settingsRefreshCountForTesting, settingsRefreshes)
        XCTAssertEqual(controller.previewRefreshCountForTesting, previewRefreshes)
        XCTAssertEqual(controller.previewCardLayoutCountForTesting, previewLayouts)
        XCTAssertEqual(controller.quotaCardLayoutCountForTesting, quotaLayouts)
        XCTAssertEqual(controller.iconTaskCardLayoutCountForTesting, iconTaskLayouts)

        controller.refresh(
            snapshot: Snapshot.balance(
                "Provider",
                79,
                "USD",
                nil,
                Date(timeIntervalSince1970: 200)
            ),
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: iconImage,
            statusItemVisibility: .visible
        )
        XCTAssertEqual(controller.refreshApplyCountForTesting, applied + 1)
        XCTAssertEqual(controller.settingsRefreshCountForTesting, settingsRefreshes)
        XCTAssertEqual(controller.previewRefreshCountForTesting, previewRefreshes + 1)
        XCTAssertEqual(controller.previewCardLayoutCountForTesting, previewLayouts)
        XCTAssertEqual(controller.quotaCardLayoutCountForTesting, quotaLayouts)
        XCTAssertEqual(controller.iconTaskCardLayoutCountForTesting, iconTaskLayouts)
    }

    func testMenuBarPreviewNativeAnimationUsesSeparateVisibleCAHost() throws {
        let suiteName = "DashboardPreferencePagesTests.MenuBarPreviewCA.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        defer { controller.teardown() }
        let icon = NSImage(size: NSSize(width: 16, height: 16))
        icon.isTemplate = true
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: .balance(
                "Provider",
                80,
                "USD",
                nil,
                Date(timeIntervalSince1970: 1)
            ),
            menuBarSnapshot: { $0 },
            iconImage: icon,
            relay: DashboardPreferencePageRelay(),
            statusItemVisibility: .visible
        ))
        page.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        page.layoutSubtreeIfNeeded()

        controller.updatePreviewAnimation(active: true, iconImage: icon)
        let host = controller.previewAnimationHostForTesting
        XCTAssertTrue(host.superview != nil)
        XCTAssertFalse(host.isHidden)
        XCTAssertNotNil(host.rotationAnimationForTesting)
        XCTAssertEqual(host.iconLayer.anchorPoint, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(host.iconLayer.bounds.size, host.bounds.size)
        XCTAssertEqual(
            host.iconLayer.position,
            CGPoint(x: host.bounds.midX, y: host.bounds.midY)
        )

        controller.updatePreviewAnimation(active: false, iconImage: icon)
        XCTAssertTrue(host.isHidden)
        XCTAssertNil(host.rotationAnimationForTesting)
    }

    func testMenuBarPreviewSuspensionBlocksBackgroundAnimationRestartUntilActivation() throws {
        let suiteName = "DashboardPreferencePagesTests.MenuBarPreviewSuspend.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        defer { controller.teardown() }
        let icon = NSImage(size: NSSize(width: 16, height: 16))
        icon.isTemplate = true
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: .balance("Provider", 80, "USD", nil, Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: icon,
            relay: DashboardPreferencePageRelay(),
            statusItemVisibility: .visible
        ))
        page.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        page.layoutSubtreeIfNeeded()

        controller.updatePreviewAnimation(active: true, iconImage: icon)
        let host = controller.previewAnimationHostForTesting
        let installCount = host.rotationAnimationInstallCount
        XCTAssertNotNil(host.rotationAnimationForTesting)

        controller.suspend()
        controller.updatePreviewAnimation(active: true, iconImage: icon)
        XCTAssertEqual(host.rotationAnimationInstallCount, installCount)
        XCTAssertNil(host.rotationAnimationForTesting)

        controller.activate()
        controller.updatePreviewAnimation(active: true, iconImage: icon)
        XCTAssertEqual(host.rotationAnimationInstallCount, installCount + 1)
        XCTAssertNotNil(host.rotationAnimationForTesting)
    }

    func testMenuBarPreviewClaudeAnimationUsesSeparateSpriteCAHost() throws {
        let suiteName = "DashboardPreferencePagesTests.MenuBarPreviewClaudeCA.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        defer { controller.teardown() }
        let icon = NSImage(size: NSSize(width: 16, height: 16))
        icon.isTemplate = true
        let sprite = NSImage(size: NSSize(width: 16, height: 144))
        sprite.isTemplate = true
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: .balance(
                "Provider",
                80,
                "USD",
                nil,
                Date(timeIntervalSince1970: 1)
            ),
            menuBarSnapshot: { $0 },
            iconImage: icon,
            relay: DashboardPreferencePageRelay(),
            statusItemVisibility: .visible
        ))
        page.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        page.layoutSubtreeIfNeeded()

        controller.updatePreviewAnimation(
            kind: .claudeThinking,
            iconImage: icon,
            spriteImage: sprite
        )
        let host = controller.previewClaudeAnimationHostForTesting
        XCTAssertTrue(host.superview != nil)
        XCTAssertFalse(host.isHidden)
        XCTAssertNotNil(host.thinkingAnimationForTesting)
        XCTAssertEqual(host.spriteLayer.bounds.size.height, host.bounds.height * 9, accuracy: 0.001)

        controller.updatePreviewAnimation(
            kind: .none,
            iconImage: icon,
            spriteImage: nil
        )
        XCTAssertTrue(host.isHidden)
        XCTAssertNil(host.thinkingAnimationForTesting)
    }

    func testMenuBarPreviewIdleRefreshUsesLiveIconInsteadOfStaleAnimationCache() throws {
        try withMenuBarPreviewPage { controller, page, snapshot, preferences in
            let grok = makeDistinctPreviewIcon(size: 16)
            let codex = makeDistinctPreviewIcon(size: 18)

            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: codex,
                statusItemVisibility: .visible,
                animationIconImage: grok,
                animationKind: .none
            )

            let previewIcon = try XCTUnwrap(menuBarPreviewIcon(in: page))
            XCTAssertTrue(previewIcon.image === codex)
            XCTAssertFalse(previewIcon.image === grok)
            XCTAssertTrue(controller.previewClaudeAnimationHostForTesting.isHidden)
            XCTAssertNil(controller.previewClaudeAnimationHostForTesting.thinkingAnimationForTesting)
            XCTAssertTrue(controller.previewAnimationHostForTesting.isHidden)
            XCTAssertNil(controller.previewAnimationHostForTesting.rotationAnimationForTesting)
        }
    }

    func testMenuBarPreviewRefreshAfterGrokThinkingShowsLiveIdleIcon() throws {
        try withMenuBarPreviewPage { controller, page, snapshot, preferences in
            let grok = makeDistinctPreviewIcon(size: 16)
            let codex = makeDistinctPreviewIcon(size: 18)
            let sprite = makeDistinctPreviewIcon(size: 16, height: 144)

            controller.updatePreviewAnimation(
                kind: .grokThinking,
                iconImage: grok,
                spriteImage: sprite
            )
            XCTAssertFalse(controller.previewClaudeAnimationHostForTesting.isHidden)
            XCTAssertNotNil(controller.previewClaudeAnimationHostForTesting.thinkingAnimationForTesting)

            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: codex,
                statusItemVisibility: .visible,
                animationIconImage: grok,
                animationKind: .none
            )

            let previewIcon = try XCTUnwrap(menuBarPreviewIcon(in: page))
            XCTAssertTrue(previewIcon.image === codex)
            XCTAssertFalse(previewIcon.image === grok)
            XCTAssertTrue(controller.previewClaudeAnimationHostForTesting.isHidden)
            XCTAssertNil(controller.previewClaudeAnimationHostForTesting.thinkingAnimationForTesting)
            XCTAssertTrue(controller.previewAnimationHostForTesting.isHidden)
        }
    }

    func testMenuBarPreviewKeepsCodexRotationHostWhileAnimationIsActive() throws {
        try withMenuBarPreviewPage { controller, page, snapshot, preferences in
            let grok = makeDistinctPreviewIcon(size: 16)
            let codex = makeDistinctPreviewIcon(size: 18)

            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: grok,
                statusItemVisibility: .visible,
                animationIconImage: codex,
                animationKind: .codexRotation
            )

            let previewIcon = try XCTUnwrap(menuBarPreviewIcon(in: page))
            XCTAssertNil(previewIcon.image)
            XCTAssertFalse(controller.previewAnimationHostForTesting.isHidden)
            XCTAssertNotNil(controller.previewAnimationHostForTesting.rotationAnimationForTesting)
            XCTAssertTrue(controller.previewClaudeAnimationHostForTesting.isHidden)
            XCTAssertNil(controller.previewClaudeAnimationHostForTesting.thinkingAnimationForTesting)
        }
    }

    func testMenuBarPreviewRefreshAfterClaudeThinkingShowsLiveIdleIcon() throws {
        try withMenuBarPreviewPage { controller, page, snapshot, preferences in
            let claude = makeDistinctPreviewIcon(size: 16)
            let codex = makeDistinctPreviewIcon(size: 18)
            let sprite = makeDistinctPreviewIcon(size: 16, height: 144)

            controller.updatePreviewAnimation(
                kind: .claudeThinking,
                iconImage: claude,
                spriteImage: sprite
            )
            XCTAssertFalse(controller.previewClaudeAnimationHostForTesting.isHidden)
            XCTAssertNotNil(controller.previewClaudeAnimationHostForTesting.thinkingAnimationForTesting)

            controller.refresh(
                snapshot: snapshot,
                preferences: preferences,
                menuBarSnapshot: { $0 },
                iconImage: codex,
                statusItemVisibility: .visible,
                animationIconImage: claude,
                animationKind: .none
            )

            let previewIcon = try XCTUnwrap(menuBarPreviewIcon(in: page))
            XCTAssertTrue(previewIcon.image === codex)
            XCTAssertFalse(previewIcon.image === claude)
            XCTAssertTrue(controller.previewClaudeAnimationHostForTesting.isHidden)
            XCTAssertNil(controller.previewClaudeAnimationHostForTesting.thinkingAnimationForTesting)
            XCTAssertTrue(controller.previewAnimationHostForTesting.isHidden)
        }
    }

    func testMenuBarTypographyAndPositionLabelsLocalizeAcrossSupportedLanguages() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let cases: [(AppLanguage, [String], [String], String)] = [
            (
                .simplifiedChinese,
                ["布局", "菜单栏字号", "图标上下位置", "数值上下位置", "与其他菜单栏图标的间距"],
                [
                    "调整菜单栏文字大小",
                    "微调图标的上下位置",
                    "微调数值的上下位置",
                    "调整 BalanceBar 与其他菜单栏图标的间距"
                ],
                "调整与其他菜单栏图标的间距：-10.0 pt 更窄，+10.0 pt 更宽；默认 0 pt"
            ),
            (
                .traditionalChineseTaiwan,
                ["版面", "選單列字號", "圖示上下位置", "數值上下位置", "與其他選單列圖示的間距"],
                [
                    "調整選單列文字大小",
                    "微調圖示的上下位置",
                    "微調數值的上下位置",
                    "調整 BalanceBar 與其他選單列圖示的間距"
                ],
                "調整與其他選單列圖示的間距：-10.0 pt 更窄，+10.0 pt 更寬；預設 0 pt"
            ),
            (
                .traditionalChineseHongKong,
                ["版面", "選單列字型大小", "圖示上下位置", "數值上下位置", "與其他選單列圖示的間距"],
                [
                    "調整選單列文字大小",
                    "微調圖示的上下位置",
                    "微調數值的上下位置",
                    "調整 BalanceBar 與其他選單列圖示的間距"
                ],
                "調整與其他選單列圖示的間距：-10.0 pt 更窄，+10.0 pt 更寬；預設 0 pt"
            ),
            (
                .japanese,
                ["レイアウト", "メニューバーのフォントサイズ", "アイコンの上下位置", "数値の上下位置", "他のメニューバーアイコンとの間隔"],
                [
                    "メニューバーの文字サイズを調整",
                    "アイコンの上下位置を微調整",
                    "数値の上下位置を微調整",
                    "BalanceBar と他のメニューバーアイコンとの間隔を調整"
                ],
                "他のメニューバーアイコンとの間隔を調整：-10.0 pt（狭く）～+10.0 pt（広く）、デフォルト 0 pt"
            ),
            (
                .english,
                ["Layout", "Menu bar font size", "Icon vertical position", "Amount vertical position", "Spacing from other menu bar icons"],
                [
                    "Adjust menu bar text size",
                    "Fine-tune the icon's vertical position",
                    "Fine-tune the amount's vertical position",
                    "Adjust the gap between BalanceBar and other menu bar icons"
                ],
                "Adjust spacing from other menu bar icons: -10.0 pt narrower to +10.0 pt wider; default 0 pt"
            ),
            (
                .korean,
                ["레이아웃", "메뉴 막대 글꼴 크기", "아이콘 세로 위치", "수치 세로 위치", "다른 메뉴 막대 아이콘과의 간격"],
                [
                    "메뉴 막대 글자 크기 조정",
                    "아이콘 세로 위치 미세 조정",
                    "수치 세로 위치 미세 조정",
                    "BalanceBar와 다른 메뉴 막대 아이콘 사이의 간격 조정"
                ],
                "다른 메뉴 막대 아이콘과의 간격 조정: -10.0pt(더 좁게)에서 +10.0pt(더 넓게); 기본값 0pt"
            ),
            (
                .spanish,
                ["Diseño", "Tamaño de fuente de la barra de menús", "Posición vertical del icono", "Posición vertical del valor", "Espacio respecto a los demás iconos de la barra de menús"],
                [
                    "Ajusta el tamaño del texto de la barra de menús",
                    "Ajusta con precisión la posición vertical del icono",
                    "Ajusta con precisión la posición vertical del valor",
                    "Ajusta el espacio entre BalanceBar y los demás iconos de la barra de menús"
                ],
                "Ajusta el espacio respecto a los demás iconos: de -10,0 pt (más estrecho) a +10,0 pt (más ancho); valor predeterminado: 0 pt"
            ),
            (
                .german,
                ["Layout", "Schriftgröße der Menüleiste", "Vertikale Symbolposition", "Vertikale Position des Werts", "Abstand zu anderen Menüleistensymbolen"],
                [
                    "Passt die Textgröße der Menüleiste an",
                    "Vertikale Symbolposition fein einstellen",
                    "Vertikale Position des Werts fein einstellen",
                    "Abstand zwischen BalanceBar und anderen Menüleistensymbolen anpassen"
                ],
                "Abstand zu anderen Menüleistensymbolen anpassen: -10,0 pt schmaler bis +10,0 pt breiter; Standard: 0 pt"
            ),
            (
                .french,
                ["Disposition", "Taille de la police de la barre des menus", "Position verticale de l’icône", "Position verticale de la valeur", "Espacement avec les autres icônes de la barre des menus"],
                [
                    "Ajuste la taille du texte de la barre des menus",
                    "Ajuste précisément la position verticale de l’icône",
                    "Ajuste précisément la position verticale de la valeur",
                    "Ajuste l’espacement entre BalanceBar et les autres icônes de la barre des menus"
                ],
                "Ajuste l’espacement avec les autres icônes : de -10,0 pt (plus étroit) à +10,0 pt (plus large) ; valeur par défaut : 0 pt"
            )
        ]

        for (language, expectedTitles, expectedSubtitles, expectedToolTip) in cases {
            AppLanguage.selected = language
            let suiteName = "DashboardPreferencePagesTests.MenuBarWidthLocalization.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suiteName)!
            defaults.removePersistentDomain(forName: suiteName)
            let preferences = AppPreferences(defaults: defaults)
            let page = DashboardMenuBarPage().make(.init(
                preferences: preferences,
                snapshot: .balance("Provider", 12.34, "USD", nil, Date(timeIntervalSince1970: 1)),
                menuBarSnapshot: { $0 },
                iconImage: nil,
                relay: DashboardPreferencePageRelay()
            ))

            let labels = descendants(of: page).compactMap { $0 as? NSTextField }
            let labelStrings = labels.map(\.stringValue)
            let expectedEndpointLabels: (minimum: String, maximum: String)
            switch language {
            case .simplifiedChinese:
                expectedEndpointLabels = ("窄", "宽")
            case .traditionalChineseTaiwan, .traditionalChineseHongKong:
                expectedEndpointLabels = ("窄", "寬")
            case .japanese:
                expectedEndpointLabels = ("狭い", "広い")
            case .english:
                expectedEndpointLabels = ("Narrow", "Wide")
            case .korean:
                expectedEndpointLabels = ("좁게", "넓게")
            case .spanish:
                expectedEndpointLabels = ("Estrecho", "Ancho")
            case .german:
                expectedEndpointLabels = ("Schmal", "Breit")
            case .french:
                expectedEndpointLabels = ("Étroit", "Large")
            case .portuguese:
                expectedEndpointLabels = ("Estreito", "Largo")
            case .russian:
                expectedEndpointLabels = ("Узкий", "Широкий")
            case .italian:
                expectedEndpointLabels = ("Stretto", "Largo")
            case .system:
                expectedEndpointLabels = ("窄", "宽")
            }
            let expectedOffsetEndpointLabels: (minimum: String, maximum: String)
            switch language {
            case .simplifiedChinese, .traditionalChineseTaiwan, .traditionalChineseHongKong, .japanese, .system:
                expectedOffsetEndpointLabels = ("下", "上")
            case .korean:
                expectedOffsetEndpointLabels = ("아래", "위")
            case .spanish:
                expectedOffsetEndpointLabels = ("Abajo", "Arriba")
            case .german:
                expectedOffsetEndpointLabels = ("Unten", "Oben")
            case .french:
                expectedOffsetEndpointLabels = ("Bas", "Haut")
            case .english:
                expectedOffsetEndpointLabels = ("Down", "Up")
            case .portuguese:
                expectedOffsetEndpointLabels = ("Para baixo", "Para cima")
            case .russian:
                expectedOffsetEndpointLabels = ("Вниз", "Вверх")
            case .italian:
                expectedOffsetEndpointLabels = ("Giù", "Su")
            }
            XCTAssertEqual(
                labels.first { $0.identifier?.rawValue == DashboardMenuBarPage.widthAdjustmentSliderMinimumIdentifier }?.stringValue,
                expectedEndpointLabels.minimum,
                "minimum width endpoint for \(language)"
            )
            XCTAssertEqual(
                labels.first { $0.identifier?.rawValue == DashboardMenuBarPage.widthAdjustmentSliderMaximumIdentifier }?.stringValue,
                expectedEndpointLabels.maximum,
                "maximum width endpoint for \(language)"
            )
            XCTAssertEqual(
                labels.first { $0.identifier?.rawValue == DashboardMenuBarPage.iconOffsetSliderMinimumIdentifier }?.stringValue,
                expectedOffsetEndpointLabels.minimum,
                "minimum icon offset endpoint for \(language)"
            )
            XCTAssertEqual(
                labels.first { $0.identifier?.rawValue == DashboardMenuBarPage.iconOffsetSliderMaximumIdentifier }?.stringValue,
                expectedOffsetEndpointLabels.maximum,
                "maximum icon offset endpoint for \(language)"
            )
            XCTAssertEqual(
                labels.first { $0.identifier?.rawValue == DashboardMenuBarPage.amountOffsetSliderMinimumIdentifier }?.stringValue,
                expectedOffsetEndpointLabels.minimum,
                "minimum amount offset endpoint for \(language)"
            )
            XCTAssertEqual(
                labels.first { $0.identifier?.rawValue == DashboardMenuBarPage.amountOffsetSliderMaximumIdentifier }?.stringValue,
                expectedOffsetEndpointLabels.maximum,
                "maximum amount offset endpoint for \(language)"
            )
            for expectedTitle in expectedTitles {
                XCTAssertTrue(
                    labelStrings.contains(expectedTitle),
                    "localized title \(expectedTitle) for \(language)"
                )
            }
            for expectedSubtitle in expectedSubtitles {
                XCTAssertTrue(
                    labelStrings.contains { settingsText($0, contains: expectedSubtitle) },
                    "localized subtitle \(expectedSubtitle) for \(language)"
                )
            }
            let rowIndices = expectedTitles.dropFirst().compactMap { labelStrings.firstIndex(of: $0) }
            XCTAssertEqual(rowIndices.count, expectedTitles.count - 1)
            XCTAssertEqual(rowIndices, rowIndices.sorted(), "row order for \(language)")
            XCTAssertFalse(
                descendants(of: page).contains {
                    $0.identifier?.rawValue == "menuBarStatusItemWidthAdjustmentReset"
                },
                "width reset control must be absent for \(language)"
            )
            let slider = descendants(of: page)
                .compactMap { $0 as? NSSlider }
                .first { $0.identifier?.rawValue == AppPreferences.menuBarStatusItemWidthAdjustmentKey }
            XCTAssertEqual(
                slider?.doubleValue ?? .nan,
                AppPreferences.menuBarStatusItemWidthAdjustmentDefault,
                accuracy: 0.001,
                "width slider default for \(language)"
            )
            XCTAssertEqual(slider?.toolTip, expectedToolTip, "width slider tooltip for \(language)")
            if language == .english {
                page.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
                page.layoutSubtreeIfNeeded()
                let labelsByIdentifier: [String: NSTextField] = Dictionary(
                    uniqueKeysWithValues: labels.compactMap { label in
                        guard let identifier = label.identifier?.rawValue else { return nil }
                        return (identifier, label)
                    }
                )
                guard
                    let iconMinimum = labelsByIdentifier[DashboardMenuBarPage.iconOffsetSliderMinimumIdentifier],
                    let amountMinimum = labelsByIdentifier[DashboardMenuBarPage.amountOffsetSliderMinimumIdentifier],
                    let widthMinimum = labelsByIdentifier[DashboardMenuBarPage.widthAdjustmentSliderMinimumIdentifier],
                    let iconMaximum = labelsByIdentifier[DashboardMenuBarPage.iconOffsetSliderMaximumIdentifier],
                    let amountMaximum = labelsByIdentifier[DashboardMenuBarPage.amountOffsetSliderMaximumIdentifier],
                    let widthMaximum = labelsByIdentifier[DashboardMenuBarPage.widthAdjustmentSliderMaximumIdentifier]
                else {
                    XCTFail("Expected all English slider endpoint labels")
                    defaults.removePersistentDomain(forName: suiteName)
                    continue
                }
                let minimumFrames = [iconMinimum, amountMinimum, widthMinimum].map {
                    $0.convert($0.bounds, to: page)
                }
                let maximumFrames = [iconMaximum, amountMaximum, widthMaximum].map {
                    $0.convert($0.bounds, to: page)
                }
                XCTAssertEqual(minimumFrames[0].minX, minimumFrames[1].minX, accuracy: 0.01)
                XCTAssertEqual(minimumFrames[1].minX, minimumFrames[2].minX, accuracy: 0.01)
                XCTAssertEqual(maximumFrames[0].maxX, maximumFrames[1].maxX, accuracy: 0.01)
                XCTAssertEqual(maximumFrames[1].maxX, maximumFrames[2].maxX, accuracy: 0.01)
            }
            defaults.removePersistentDomain(forName: suiteName)
        }
    }

    func testMenuBarOfficialPreviewAppliesDefaultTextBaseline() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "DashboardPreferencePagesTests.MenuBarOfficialBaseline.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        let relay = DashboardPreferencePageRelay()
        let controller = DashboardMenuBarPage()
        let snapshot = Snapshot.official(
            "OpenAI",
            72,
            "7-day",
            "2h",
            Date(timeIntervalSince1970: 1)
        )

        preferences.showMenuBarReset = false
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))
        let previewText = descendants(of: page).first {
            $0.identifier?.rawValue == "menuBarPreviewText"
        }
        // Percentage-only official text is now aligned by measured primary
        // ink; its old baseline transform is intentionally not asserted.
        XCTAssertNotNil(previewText)

        preferences.showMenuBarReset = true
        controller.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil
        )
        let previewIcon = try! XCTUnwrap(
            descendants(of: page).first { $0.identifier?.rawValue == "menuBarPreviewIcon" }
        )
        let previewTextView = try! XCTUnwrap(
            descendants(of: page).first { $0.identifier?.rawValue == "menuBarPreviewText" }
        )
        let previewPrimary = try! XCTUnwrap(
            descendants(of: page).first {
                $0.identifier?.rawValue == DashboardMenuBarPage.previewPrimaryIdentifier
            } as? NSTextField
        )
        let previewSecondary = try! XCTUnwrap(
            descendants(of: page).first {
                $0.identifier?.rawValue == DashboardMenuBarPage.previewSecondaryIdentifier
            } as? NSTextField
        )
        let previewGeometry = MenuBarLayout.geometry(
            primarySize: previewPrimary.intrinsicContentSize,
            secondarySize: previewSecondary.intrinsicContentSize,
            showIcon: true,
            showAmount: true,
            hasSecondary: true,
            isBalance: false
        )
        let previewBackgroundBounds = NSRect(x: 0, y: 0, width: 190, height: 42)
        let previewFrames = MenuBarLayout.frames(
            buttonSize: previewBackgroundBounds.size,
            geometry: previewGeometry,
            iconViewYOffset: 0
        )
        let previewCompensation = MenuBarLayout.horizontalCenteringCompensation(
            backgroundBounds: previewBackgroundBounds,
            geometry: previewGeometry,
            iconOffsetX: 0,
            textOffsetX: 0,
            centerVisibleUnionOnBackground: true
        )
        let centeredPreviewFrames = MenuBarLayoutFrames(
            content: previewFrames.content.offsetBy(dx: previewCompensation, dy: 0),
            iconSlot: previewFrames.iconSlot,
            icon: previewFrames.icon,
            text: previewFrames.text
        )
        let centeredPreviewVisibleBounds = try! XCTUnwrap(
            MenuBarLayout.visibleContentBounds(
                for: centeredPreviewFrames,
                in: previewBackgroundBounds
            )
        )
        XCTAssertEqual(
            centeredPreviewVisibleBounds.midX,
            previewBackgroundBounds.midX + MenuBarLayout.menuBarOpticalCenterNudgeX,
            accuracy: 0.001
        )
        XCTAssertEqual(
            previewTextView.layer?.affineTransform().tx ?? .nan,
            previewCompensation,
            accuracy: 0.001
        )
        XCTAssertEqual(
            previewIcon.layer?.affineTransform().tx ?? .nan,
            previewCompensation,
            accuracy: 0.001
        )
        // With reset time shown the text block defaults to 0.1pt lower.
        XCTAssertEqual(
            previewText?.layer?.affineTransform().ty ?? CGFloat.nan,
            DashboardMenuBarPage.previewAmountDefaultYOffset
                - MenuBarLayout.officialSecondaryTextYOffset,
            accuracy: 0.001
        )

        // User fine-tune offsets stack on top of the official default baseline.
        preferences.menuBarAmountOffsetY = 1
        controller.refresh(
            snapshot: snapshot,
            preferences: preferences,
            menuBarSnapshot: { $0 },
            iconImage: nil
        )
        XCTAssertEqual(
            previewText?.layer?.affineTransform().ty ?? CGFloat.nan,
            1 - MenuBarLayout.officialSecondaryTextYOffset
                + DashboardMenuBarPage.previewAmountDefaultYOffset,
            accuracy: 0.001
        )
    }

    func testMenuBarSingleLinePreviewAnchorsPrimaryInkForOfficialAndThirdParty() throws {
        let suiteName = "DashboardPreferencePagesTests.MenuBarSingleLineAnchor.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let preferences = AppPreferences(defaults: defaults)
        preferences.showMenuBarReset = false
        preferences.showMenuBarAmount = true
        preferences.showMenuBarIcon = true
        let relay = DashboardPreferencePageRelay()
        let controller = DashboardMenuBarPage()
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: .official("OpenAI", 48, "7-day", nil, Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: relay
        ))
        page.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        page.layoutSubtreeIfNeeded()

        let primary = try XCTUnwrap(
            descendants(of: page).first {
                $0.identifier?.rawValue == DashboardMenuBarPage.previewPrimaryIdentifier
            } as? NSTextField
        )
        let icon = try XCTUnwrap(
            descendants(of: page).first {
                $0.identifier?.rawValue == "menuBarPreviewIcon"
            } as? NSImageView
        )
        let previewTextView = try XCTUnwrap(
            descendants(of: page).first {
                $0.identifier?.rawValue == "menuBarPreviewText"
            }
        )
        let background = try XCTUnwrap(previewBackgroundAncestor(of: primary))

        let scenarios: [(Snapshot, Bool)] = [
            (.official("OpenAI", 48, "7-day", nil, Date(timeIntervalSince1970: 1)), false),
            (.balance("Provider", 123456.78, "USD", nil, Date(timeIntervalSince1970: 1)), true),
            (.balance("Provider", 0.10, "USD", nil, Date(timeIntervalSince1970: 1)), true)
        ]
        for (snapshot, isBalance) in scenarios {
            for showIcon in [false, true] {
                preferences.showMenuBarIcon = showIcon
                var centers: [CGFloat] = []
                for preset in MenuBarFontSizePreset.allCases {
                    preferences.menuBarFontSizePreset = preset
                    controller.refresh(
                        snapshot: snapshot,
                        preferences: preferences,
                        menuBarSnapshot: { $0 },
                        iconImage: nil
                    )
                    page.layoutSubtreeIfNeeded()
                    background.layoutSubtreeIfNeeded()

                    let ink = try XCTUnwrap(
                        MenuBarLayout.appKitRenderedTextBounds(
                            for: primary,
                            frameSize: primary.bounds.size
                        )
                    )
                    let renderedInk = primary
                        .convert(ink, to: background)
                        .offsetBy(
                            dx: previewTextView.layer?.affineTransform().tx ?? 0,
                            dy: previewTextView.layer?.affineTransform().ty ?? 0
                        )
                    let targetX = MenuBarLayout.singleLinePrimaryAnchorX(
                        backgroundBounds: background.bounds,
                        primaryText: primary.stringValue,
                        showIcon: showIcon,
                        isBalance: isBalance
                    )
                    centers.append(renderedInk.midX)
                    XCTAssertEqual(
                        renderedInk.midX,
                        targetX,
                        accuracy: 0.5,
                        "preview primary X drifted"
                    )
                    XCTAssertEqual(
                        renderedInk.midY,
                        background.bounds.midY
                            + MenuBarLayout.singleLinePrimaryAutomaticYOffset(
                                fontSize: CGFloat(preset.primarySize)
                            ),
                        accuracy: 0.5,
                        "preview primary Y drifted"
                    )
                    if showIcon {
                        let iconFrame = icon
                            .convert(icon.bounds, to: background)
                            .offsetBy(
                                dx: icon.layer?.affineTransform().tx ?? 0,
                                dy: icon.layer?.affineTransform().ty ?? 0
                            )
                        XCTAssertEqual(
                            iconFrame.midY,
                            background.bounds.midY,
                            accuracy: 0.5,
                            "preview icon must stay on the card center while primary ink is calibrated independently"
                        )
                    }
                }
                XCTAssertLessThanOrEqual(
                    (centers.max() ?? 0) - (centers.min() ?? 0),
                    0.5,
                    "preview primary X must stay fixed across font presets"
                )
            }
        }
    }

    func testMenuBarOffsetRepeatPolicyDelaysAndAccelerates() {
        let policy = MenuBarOffsetRepeatPolicy.standard
        XCTAssertEqual(policy.initialDelay, 0.35, accuracy: 0.001)
        XCTAssertEqual(policy.interval(afterStep: 0), 0.35, accuracy: 0.001)
        XCTAssertEqual(policy.interval(afterStep: 1), 0.1, accuracy: 0.001)
        XCTAssertEqual(policy.interval(afterStep: 2), 0.09, accuracy: 0.001)
        XCTAssertEqual(policy.interval(afterStep: 3), 0.081, accuracy: 0.001)
        XCTAssertEqual(policy.interval(afterStep: 50), 0.03, accuracy: 0.001)
        XCTAssertEqual(policy.interval(afterStep: 200), 0.03, accuracy: 0.001)
    }

    func testMenuBarOffsetRepeatDriverStepsAndStops() {
        let policy = MenuBarOffsetRepeatPolicy(
            initialDelay: 0.05,
            initialInterval: 0.02,
            accelerationFactor: 0.9,
            minimumInterval: 0.01
        )
        var steps = 0
        let driver = MenuBarOffsetRepeatDriver(policy: policy) { steps += 1 }
        driver.start()

        let ran = expectation(description: "repeat driver ran")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            driver.stop()
            ran.fulfill()
        }
        wait(for: [ran], timeout: 2)
        XCTAssertGreaterThanOrEqual(steps, 8)
        let countAfterStop = steps

        let settled = expectation(description: "repeat driver stopped")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            settled.fulfill()
        }
        wait(for: [settled], timeout: 1)
        XCTAssertEqual(steps, countAfterStop)
    }

    func testAboutUsesSharedSettingsCards() throws {
        let page = makeAbout()
        let content = try XCTUnwrap(descendant(withIdentifier: DashboardPageSearch.aboutContentIdentifier.rawValue, in: page) as? NSStackView)
        XCTAssertEqual(content.arrangedSubviews.compactMap { $0 as? SettingsSectionView }.count, 2)
    }

    func testAboutVersionPreservesBundleFallback() {
        XCTAssertEqual(DashboardAboutPage.BuildVersion(shortVersion: nil, isDevBuild: false).value, "0.11.14")
        XCTAssertEqual(DashboardAboutPage.BuildVersion(shortVersion: nil, isDevBuild: true).value, "0.11.14 (Dev)")
    }

    func testAboutAppIconRotatesAroundItsCenter() throws {
        let page = makeAbout()
        let button = try XCTUnwrap(descendant(withIdentifier: "about.appIcon", in: page) as? NSButton)
        let icon = try XCTUnwrap(button.superview as? DashboardAboutIconView)
        page.frame = NSRect(x: 0, y: 0, width: 560, height: 680)
        page.layoutSubtreeIfNeeded()
        XCTAssertNotNil(icon.spinLayer.contents)
        XCTAssertEqual(icon.bounds.size, NSSize(width: 140, height: 140))
        XCTAssertEqual(icon.spinLayer.anchorPoint, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(icon.spinLayer.position, CGPoint(x: icon.bounds.midX, y: icon.bounds.midY))
        let frame = icon.spinLayer.frame
        icon.spin(reduceMotion: true)
        XCTAssertNil(icon.spinLayer.animation(forKey: "spin"))
        icon.spin(reduceMotion: false)
        XCTAssertNotNil(icon.spinLayer.animation(forKey: "spin"))
        icon.spin(reduceMotion: false)
        XCTAssertEqual(icon.spinLayer.animationKeys(), ["spin"])
        XCTAssertEqual(icon.spinLayer.frame, frame)
        XCTAssertEqual(button.accessibilityLabel(), "BalanceBar")
    }


    private final class IconHapticRecorder: NSObject, NSHapticFeedbackPerformer {
        var patterns: [NSHapticFeedbackManager.FeedbackPattern] = []

        func perform(_ pattern: NSHapticFeedbackManager.FeedbackPattern,
                     performanceTime: NSHapticFeedbackManager.PerformanceTime) {
            patterns.append(pattern)
        }
    }

    func testAboutAppIconPressTracksDragAndOnlyClicksInside() throws {
        let haptics = IconHapticRecorder()
        let icon = DashboardAboutIconView(hapticPerformer: haptics, reduceMotion: { false })
        icon.frame.size = NSSize(width: 140, height: 140)
        icon.layoutSubtreeIfNeeded()
        let button = try XCTUnwrap(icon.subviews.first as? DashboardAboutIconButton)
        let cell = try XCTUnwrap(button.cell as? NSButtonCell)
        XCTAssertFalse(type(of: cell) == NSButtonCell.self)
        func assertScale(_ expected: Double, duration: Double) throws {
            XCTAssertEqual(try XCTUnwrap(icon.spinLayer.value(forKeyPath: "transform.scale") as? Double), expected, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(icon.spinLayer.animation(forKey: "press")).duration, duration, accuracy: 0.001)
        }
        button.applyHover(true)
        button.beginMouseTracking()
        try assertScale(0.94, duration: 0.12)
        XCTAssertEqual(icon.pressShade.opacity, 0.08, accuracy: 0.001)
        XCTAssertNotNil(icon.pressShade.mask?.contents)
        XCTAssertEqual(haptics.patterns, [.generic])
        cell.highlight(false, withFrame: button.bounds, in: button)
        try assertScale(1.04, duration: 0.15)
        XCTAssertEqual(icon.pressShade.opacity, 0)
        cell.highlight(true, withFrame: button.bounds, in: button)
        try assertScale(0.94, duration: 0.12)
        XCTAssertEqual(haptics.patterns, [.generic])
        cell.highlight(false, withFrame: button.bounds, in: button)
        button.endMouseTracking()
        XCTAssertNil(icon.spinLayer.animation(forKey: "spin"))
        XCTAssertEqual(icon.pressShade.opacity, 0)

        button.beginMouseTracking()
        button.activate()
        button.endMouseTracking()
        let spring = try XCTUnwrap(icon.spinLayer.animation(forKey: "press") as? CASpringAnimation)
        XCTAssertEqual(spring.toValue as? Double, 1.04)
        XCTAssertEqual(icon.pressShade.opacity, 0)
        XCTAssertNotNil(icon.spinLayer.animation(forKey: "spin"))
        XCTAssertEqual(haptics.patterns, [.generic, .generic])

        XCTAssertLessThanOrEqual(spring.settlingDuration, 0.45)
        XCTAssertEqual(spring.duration, spring.settlingDuration, accuracy: 0.001)
        let decay = spring.damping / (2 * spring.mass)
        let frequency = sqrt(spring.stiffness / spring.mass - decay * decay)
        let samples = (0...Int(ceil(spring.duration * 120))).map { frame -> Double in
            let time = Double(frame) / 120
            return 1.04 - 0.10 * exp(-decay * time) *
                (cos(frequency * time) + decay / frequency * sin(frequency * time))
        }
        let visiblePeaks = (1..<(samples.count - 1)).map { samples[$0] }.enumerated().filter { i, value in
            value > 1.045 && value >= samples[i] && value > samples[i + 2]
        }.map(\.element)
        XCTAssertEqual(visiblePeaks.count, 1)
        XCTAssertTrue((1.055...1.065).contains(try XCTUnwrap(visiblePeaks.first)))
    }

    func testAboutAppIconOnlyNewestCompletedSpinSendsLandingFeedback() throws {
        let haptics = IconHapticRecorder()
        let icon = DashboardAboutIconView(hapticPerformer: haptics, reduceMotion: { false })
        let window = IconHapticTestWindow(contentRect: NSRect(x: 0, y: 0, width: 140, height: 140),
                                         styleMask: [.titled], backing: .buffered, defer: false)
        window.contentView = icon
        defer { withExtendedLifetime(window) {} }
        var spins: [CAAnimation] = []
        for _ in 0..<3 {
            icon.spin(landingFeedback: true)
            spins.append(try XCTUnwrap(icon.spinLayer.animation(forKey: "spin")))
        }
        for spin in spins.prefix(2) { spin.delegate?.animationDidStop?(spin, finished: true) }
        XCTAssertTrue(haptics.patterns.isEmpty)
        let latest = try XCTUnwrap(spins.last)
        latest.delegate?.animationDidStop?(latest, finished: true)
        latest.delegate?.animationDidStop?(latest, finished: true)
        XCTAssertEqual(haptics.patterns, [.alignment])

        icon.spin(landingFeedback: true)
        let cancelled = try XCTUnwrap(icon.spinLayer.animation(forKey: "spin"))
        cancelled.delegate?.animationDidStop?(cancelled, finished: false)
        window.contentView = NSView()
        cancelled.delegate?.animationDidStop?(cancelled, finished: true)
        XCTAssertEqual(haptics.patterns, [.alignment])
    }

    private final class IconHapticTestWindow: NSWindow {
        override var isVisible: Bool { true }
    }

    func testAboutAppIconKeyboardAndAccessibilityActivateWithoutHaptics() throws {
        let haptics = IconHapticRecorder()
        let icon = DashboardAboutIconView(hapticPerformer: haptics, reduceMotion: { false })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 140, height: 140),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = icon
        defer { window.close() }
        ApplicationWindowPresentation.present(window)
        let button = try XCTUnwrap(icon.subviews.first as? DashboardAboutIconButton)
        let enter = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: 0, context: nil, characters: "\r",
            charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        button.keyDown(with: enter)
        XCTAssertEqual(icon.spinLayer.animation(forKey: "press")?.duration, 0.08)
        let released = expectation(description: "keyboard release starts spin")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            XCTAssertNotNil(icon.spinLayer.animation(forKey: "spin"))
            released.fulfill()
        }
        wait(for: [released], timeout: 1)
        XCTAssertTrue(haptics.patterns.isEmpty)
        icon.spinLayer.removeAllAnimations()
        XCTAssertTrue(button.accessibilityPerformPress())
        XCTAssertNotNil(icon.spinLayer.animation(forKey: "spin"))
        XCTAssertNil(icon.spinLayer.animation(forKey: "press"))
        XCTAssertTrue(haptics.patterns.isEmpty)
    }

    func testAboutAppIconReducedMotionKeyboardShowsInstantShadeWithoutHaptics() throws {
        for (key, keyCode) in [("\r", UInt16(36)), (" ", UInt16(49))] {
            let haptics = IconHapticRecorder()
            let icon = DashboardAboutIconView(hapticPerformer: haptics, reduceMotion: { true })
            let button = try XCTUnwrap(icon.subviews.first as? DashboardAboutIconButton)
            let event = try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: 0, context: nil, characters: key,
                charactersIgnoringModifiers: key, isARepeat: false, keyCode: keyCode
            ))

            button.keyDown(with: event)
            XCTAssertEqual(icon.pressShade.opacity, 0.08, accuracy: 0.001, "key code \(keyCode)")
            XCTAssertEqual(icon.spinLayer.value(forKeyPath: "transform.scale") as? Double, 1)
            XCTAssertTrue(icon.spinLayer.animationKeys()?.isEmpty ?? true)
            XCTAssertTrue(icon.pressShade.animationKeys()?.isEmpty ?? true)
            XCTAssertTrue(haptics.patterns.isEmpty)

            let released = expectation(description: "keyboard shade clears for key code \(keyCode)")
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                XCTAssertEqual(icon.pressShade.opacity, 0)
                XCTAssertEqual(icon.spinLayer.value(forKeyPath: "transform.scale") as? Double, 1)
                XCTAssertTrue(icon.spinLayer.animationKeys()?.isEmpty ?? true)
                XCTAssertTrue(icon.pressShade.animationKeys()?.isEmpty ?? true)
                XCTAssertTrue(haptics.patterns.isEmpty)
                released.fulfill()
            }
            wait(for: [released], timeout: 1)
        }
    }

    func testAboutAppIconReducedMotionKeepsInstantShadeAndPressFeedback() throws {
        let haptics = IconHapticRecorder()
        var reduced = false
        let icon = DashboardAboutIconView(hapticPerformer: haptics, reduceMotion: { reduced })
        let button = try XCTUnwrap(icon.subviews.first as? DashboardAboutIconButton)
        icon.spin()
        button.beginMouseTracking()
        reduced = true
        icon.updateMotionPreference()
        XCTAssertNil(icon.spinLayer.animation(forKey: "spin"))
        XCTAssertNil(icon.spinLayer.animation(forKey: "press"))
        XCTAssertEqual(icon.spinLayer.value(forKeyPath: "transform.scale") as? Double, 1)
        XCTAssertEqual(icon.pressShade.opacity, 0.08, accuracy: 0.001)
        XCTAssertNil(icon.pressShade.animation(forKey: "press"))
        button.activate()
        button.endMouseTracking()
        XCTAssertEqual(icon.pressShade.opacity, 0)
        XCTAssertNil(icon.spinLayer.animation(forKey: "press"))
        XCTAssertNil(icon.spinLayer.animation(forKey: "spin"))

        button.beginMouseTracking()
        XCTAssertEqual(icon.pressShade.opacity, 0.08, accuracy: 0.001)
        XCTAssertEqual(icon.spinLayer.value(forKeyPath: "transform.scale") as? Double, 1)
        XCTAssertEqual(haptics.patterns, [.generic, .generic])
        button.endMouseTracking()
    }

    func testAboutCardsFollowTheirEffectiveAppearance() throws {
        let page = makeAbout()
        let cards = descendants(of: page).compactMap { $0 as? SettingsSectionCardView }
        XCTAssertEqual(cards.count, 2)
        for appearanceName in [NSAppearance.Name.aqua, .darkAqua, .aqua] {
            page.appearance = try XCTUnwrap(NSAppearance(named: appearanceName))
            let expected = appearanceName == .darkAqua ? 0.065 : 0.94
            for card in cards {
                XCTAssertEqual(try XCTUnwrap(card.layer?.backgroundColor).alpha, expected, accuracy: 0.01)
            }
        }
    }

    func testAboutChannelsBuildRowsAndReleaseLinks() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .english
        let cases: [(String, Bool, String?, String?, String?, String?, String?, String?, String)] = [
            ("1.8.0", false, nil, nil, "12345", "Stable", "GitHub Actions #12345", "actions/runs/12345", "releases/tag/v1.8.0"),
            ("1.8.10", false, nil, nil, "abc", "Beta", nil, nil, "releases/tag/v1.8.10"),
            ("1.8.10", false, nil, nil, nil, "Beta", nil, nil, "releases/tag/v1.8.10"),
            ("1.8.10", true, "738", "76ce0a75", "12345", "Dev #738 ↗", "PR #738 · 76ce0a7", "pull/738", "releases"),
            ("1.8.10", true, nil, "76ce0a75", nil, "Dev", "76ce0a7", "commit/76ce0a75", "releases"),
            ("1.8.10", true, nil, nil, nil, "Dev", nil, nil, "releases"),
            ("invalid", true, nil, nil, nil, nil, nil, nil, "releases")
        ]
        for (number, dev, pr, sha, run, channel, build, buildPath, releasePath) in cases {
            var opened: [URL] = []
            try withAboutBundle(version: number, dev: dev, pr: pr, sha: sha, run: run) { bundle in
                let page = makeAbout(bundle: bundle, openURL: { opened.append($0); return true })
                let capsule = descendant(withIdentifier: "about.channel", in: page)
                let capsuleLink = capsule?.subviews.first as? DashboardAboutActionButton
                let capsuleTitle = capsuleLink?.title ?? (capsule?.subviews.first as? NSTextField)?.stringValue
                XCTAssertEqual(capsuleTitle, channel)
                XCTAssertEqual(capsuleLink != nil, pr != nil)
                if let pr, let capsuleLink {
                    XCTAssertEqual(capsuleLink.accessibilityRole(), .link)
                    let capsule = try XCTUnwrap(capsule)
                    page.frame = NSRect(x: 0, y: 0, width: 560, height: 800)
                    page.layoutSubtreeIfNeeded()
                    XCTAssertEqual(capsuleLink.frame, capsule.bounds)
                    for point in [
                        NSPoint(x: 2, y: 2), NSPoint(x: capsule.bounds.maxX - 2, y: 2),
                        NSPoint(x: 2, y: capsule.bounds.maxY - 2),
                        NSPoint(x: capsule.bounds.maxX - 2, y: capsule.bounds.maxY - 2),
                        NSPoint(x: capsule.bounds.midX, y: 1),
                        NSPoint(x: capsule.bounds.midX, y: capsule.bounds.maxY - 1)
                    ] {
                        let button = try XCTUnwrap(capsule.hitTest(capsule.convert(point, to: capsule.superview)) as? NSButton)
                        XCTAssertTrue(button === capsuleLink)
                        button.performClick(nil)
                    }
                    XCTAssertEqual(opened.count, 6)
                    XCTAssertEqual(opened.removeLast(), DashboardAboutPage.githubRepositoryURL.appendingPathComponent("pull/\(pr)"))
                    XCTAssertTrue(opened.allSatisfy { $0 == DashboardAboutPage.githubRepositoryURL.appendingPathComponent("pull/\(pr)") })
                    opened.removeAll()
                }
                let link = descendant(withIdentifier: "about.githubActionsRun", in: page) as? DashboardAboutActionButton
                XCTAssertEqual(link?.title, build.map { $0 + " ↗" })
                XCTAssertNotNil(descendant(withIdentifier: "about.build", in: page))
                let local = descendant(withIdentifier: "about.localBuild", in: page) as? NSTextField
                XCTAssertEqual(local?.stringValue, build == nil ? "Local build" : nil)
                if let link, let buildPath {
                    XCTAssertEqual(link.toolTip, tr(.keyDashboardAboutPageGithubActionsBuildHelp))
                    link.activate()
                    XCTAssertEqual(opened.removeLast(), DashboardAboutPage.githubRepositoryURL.appendingPathComponent(buildPath))
                }
                let releases = try XCTUnwrap(descendant(withIdentifier: "about.releasesLink", in: page) as? DashboardAboutActionButton)
                releases.activate()
                XCTAssertEqual(opened, [DashboardAboutPage.githubRepositoryURL.appendingPathComponent(releasePath)])
                XCTAssertNil(descendant(withIdentifier: "about.version", in: page))
            }
        }
    }

    func testAboutCopyVersionUsesEnglishAndResetsConfirmation() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .simplifiedChinese
        let version = DashboardAboutPage.BuildVersion(shortVersion: "1.8.10", isDevBuild: true,
                                                      buildPR: "738", buildSHA: "76ce0a75")
        XCTAssertEqual(version.clipboardText(osVersion: "26.2", osBuild: "25C56",
                                            architecture: "Apple Silicon", language: "zh-Hans"), """
        BalanceBar 1.8.10 (dev)
        Build: Dev PR #738 · 76ce0a7
        macOS 26.2 (25C56) · Apple Silicon
        Language: zh-Hans
        """)
        let release = DashboardAboutPage.BuildVersion(shortVersion: "1.8.10", isDevBuild: false, releaseRunID: "12345")
        XCTAssertEqual(release.clipboardText(osVersion: "26.2", osBuild: "25C56",
                                            architecture: "Apple Silicon", language: "zh-Hans"), """
        BalanceBar 1.8.10 (beta)
        Build: GitHub Actions #12345
        macOS 26.2 (25C56) · Apple Silicon
        Language: zh-Hans
        """)
        XCTAssertTrue(DashboardAboutPage.BuildVersion(shortVersion: "1.8.0", isDevBuild: false).clipboardText.contains("Build: local"))
        var clipboard: [String] = []
        try withAboutBundle(version: "1.8.10", dev: true, pr: "738", sha: "76ce0a75") { bundle in
            let page = makeAbout(bundle: bundle, writeClipboard: { clipboard.append($0) })
            let copy = try XCTUnwrap(descendant(withIdentifier: "about.copyVersion", in: page) as? ModCopyButton)
            let section = try XCTUnwrap(SettingsSectionView.enclosing(copy))
            XCTAssertTrue(section.headerAccessory === copy)
            let plainSection = try XCTUnwrap((page as? NSStackView)?.arrangedSubviews
                .compactMap { $0 as? SettingsSectionView }.first { $0.headerAccessory == nil })
            page.frame = NSRect(x: 0, y: 0, width: 700, height: 900)
            page.layoutSubtreeIfNeeded()
            let header = try XCTUnwrap(copy.superview)
            let headerFrame = header.frame
            let buttonFrame = copy.convert(copy.bounds, to: page)
            let headingFrame = section.headingLabel.convert(section.headingLabel.bounds, to: page)
            let cardFrame = section.cardView.convert(section.cardView.bounds, to: page)
            XCTAssertEqual(copy.bounds.size, NSSize(width: 22, height: 22))
            XCTAssertEqual(buttonFrame.midY, headingFrame.midY, accuracy: 0.5)
            XCTAssertEqual(buttonFrame.maxX, cardFrame.maxX, accuracy: 0.5)
            XCTAssertEqual(headerFrame.height, plainSection.headingLabel.frame.height, accuracy: 0.5)
            XCTAssertFalse(copy.isShowingFeedback)
            AppLanguage.selected = .simplifiedChinese
            let expectedClipboard = version.clipboardText
            copy.performClick(nil)
            page.layoutSubtreeIfNeeded()
            XCTAssertEqual(header.frame, headerFrame)
            XCTAssertEqual(copy.convert(copy.bounds, to: page), buttonFrame)
            XCTAssertEqual(clipboard, [expectedClipboard])
            let environment = try XCTUnwrap(descendant(withIdentifier: "about.environment", in: page) as? NSTextField)
            XCTAssertFalse(environment.isSelectable)
            XCTAssertEqual(clipboard.first?.split(separator: "\n").dropFirst(2).first.map(String.init), environment.stringValue)
            let description = try XCTUnwrap(descendant(withIdentifier: "about.description", in: page) as? NSTextField)
            XCTAssertEqual(description.stringValue, tr(.keyDashboardAboutPageACcSwitchBasedMenuBarBalanceViewer, language: .simplifiedChinese))
            XCTAssertFalse(description.isSelectable)
            XCTAssertNil(descendant(withIdentifier: "about.copyConfirmation", in: page))
            XCTAssertTrue(copy.isShowingFeedback)
            let restored = expectation(description: "copy confirmation expires")
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.3) {
                XCTAssertFalse(copy.isShowingFeedback)
                XCTAssertEqual(header.frame, headerFrame)
                XCTAssertEqual(copy.convert(copy.bounds, to: page), buttonFrame)
                restored.fulfill()
            }
            wait(for: [restored], timeout: 3)
        }
    }

    func testAboutLicenseLoadsResourceAndHandlesMissingResource() throws {
        let resourceBundle = Bundle(for: DashboardAboutPage.self)
        let license = DashboardAboutPage.licenseContent(in: resourceBundle)
        XCTAssertTrue(license.text.hasPrefix("MIT License"))
        XCTAssertTrue(license.text.contains("Permission is hereby granted"))
        XCTAssertNil(license.referenceURL)
        try withAboutBundle(version: "1.8.0", dev: false) { bundle in
            let fallback = DashboardAboutPage.licenseContent(in: bundle)
            XCTAssertEqual(fallback.text, "MIT License · \(DashboardAboutPage.copyright)")
            XCTAssertEqual(fallback.referenceURL, DashboardAboutPage.githubRepositoryURL.appendingPathComponent("blob/main/LICENSE"))
        }
    }

    func testAboutKeyValueColumnsAlignAndUpdateControlsWrap() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        for language in [AppLanguage.english, .simplifiedChinese] {
            AppLanguage.selected = language
            let current = AppSemanticVersion("1.8.0")!
            let latest = AppSemanticVersion("1.9.0")!
            let page = DashboardAboutPage().make(devBundleIdentifier: "dev", relay: DashboardPreferencePageRelay(),
                                                updateState: .available(current: current, latest: latest))
            let rows = descendants(of: page).compactMap { $0 as? DashboardAboutKeyValueRow }
            XCTAssertEqual(rows.count, 3)
            let first = try XCTUnwrap(rows.first)
            let update = try XCTUnwrap(descendant(withIdentifier: "about.update", in: page) as? NSButton)
            for width: CGFloat in [680, 310, 680] {
                page.frame = NSRect(x: 0, y: 0, width: width, height: 900)
                page.layoutSubtreeIfNeeded()
                page.layoutSubtreeIfNeeded()
                let card = try XCTUnwrap(first.superview)
                let firstValue = first.valueView.convert(first.valueView.bounds, to: card)
                for row in rows {
                    XCTAssertEqual(row.valueView.convert(row.valueView.bounds, to: card).minX, firstValue.minX, accuracy: 0.5)
                    XCTAssertFalse(row.nameLabel.isSelectable)
                }
                let updateFrame = update.convert(update.bounds, to: card)
                if width == 310 {
                    XCTAssertLessThanOrEqual(updateFrame.maxY, firstValue.minY)
                } else {
                    XCTAssertEqual(updateFrame.midY, firstValue.midY, accuracy: 1)
                }
                XCTAssertEqual(update.superview!.convert(update.superview!.bounds, to: card).maxX, card.bounds.maxX - 16, accuracy: 0.5)
            }
        }
    }

    func testAboutUpdateMatchesGeneralAcrossEveryStateAndUsesSharedActions() throws {
        let current = AppSemanticVersion("1.8.0")!
        let latest = AppSemanticVersion("1.9.0")!
        let relay = DashboardPreferencePageRelay()
        var actions: [String] = []
        relay.onCheckForUpdates = { actions.append("check") }
        relay.onInstallUpdate = { actions.append("install") }
        relay.onOpenUpdateNotes = { actions.append("notes") }
        let general = DashboardGeneralPage()
        let generalView = general.make(.init(preferences: AppPreferences(), relay: relay, updateState: .idle(current: current)))
        let generalButton = try XCTUnwrap(descendant(withIdentifier: "checkForUpdatesButton", in: generalView) as? NSButton)
        let generalNotes = try XCTUnwrap(descendant(withIdentifier: "viewUpdateNotesButton", in: generalView) as? NSButton)
        let generalSubtitle = try XCTUnwrap(descendant(withIdentifier: "checkForUpdatesSubtitle", in: generalView) as? NSTextField)
        let generalSection = try XCTUnwrap(SettingsSectionView.enclosing(generalSubtitle))
        XCTAssertNil(generalSection.headerAccessory)
        XCTAssertNotNil(SettingsRowView.enclosing(generalSubtitle)?.titleAccessory)
        for forSearch in [false, true] {
            let about = DashboardAboutPage()
            let view = about.make(devBundleIdentifier: "dev", relay: relay, updateState: .idle(current: current), forSearch: forSearch)
            let button = try XCTUnwrap(descendant(withIdentifier: "about.update", in: view) as? NSButton)
            let notes = try XCTUnwrap(descendant(withIdentifier: "about.updateNotes", in: view) as? NSButton)
            let subtitle = try XCTUnwrap(descendant(withIdentifier: "about.updateSubtitle", in: view) as? NSTextField)
            XCTAssertNil(descendant(withIdentifier: "about.updateBadge", in: view))
            let indicator = try XCTUnwrap(descendants(of: view).compactMap { $0 as? DashboardAboutStatusIndicator }.first)
            let row = try XCTUnwrap(descendants(of: view).compactMap { $0 as? DashboardAboutKeyValueRow }.first)
            button.performClick(nil)
            let states: [UpdateCheckState] = [
                .idle(current: current), .checking(current: current), .latest(current: current),
                .available(current: current, latest: latest),
                .revalidating(current: current, latest: latest),
                .recheckFailed(current: current, latest: latest, failure: .network),
                .downloading(current: current, latest: latest, progress: 42),
                .automaticDownloading(current: current, latest: latest, progress: 42),
                .automaticReady(current: current, latest: latest),
                .automaticDownloadReady(current: current, latest: latest),
                .automaticIdleUpdated(current: current),
                .automaticInstallationFailed(current: current, latest: latest),
                .automaticDownloadFailed(current: current, latest: latest, failure: .network),
                .automaticNeedsManual(current: current, latest: latest),
                .installing(current: current, latest: latest, progress: 42),
                .restarting(current: current, latest: latest),
                .failed(.rateLimited(retryAfter: nil))
            ]
            let kinds: [DashboardUpdatePresentation.StatusKind] = [
                .idle, .busy, .upToDate, .updateAvailable, .busy, .updateAvailable, .busy, .busy,
                .updateAvailable, .updateAvailable, .upToDate, .failed, .failed, .updateAvailable, .busy, .busy, .failed
            ]
            XCTAssertEqual(states.count, kinds.count)
            for (state, kind) in zip(states, kinds) {
                general.refresh(updateState: state)
                about.refresh(updateState: state)
                XCTAssertEqual(row.toolTip, generalSubtitle.stringValue)
                XCTAssertEqual(subtitle.accessibilityHelp(), generalSubtitle.stringValue)
                XCTAssertEqual(indicator.kind, kind)
                XCTAssertEqual(button.title, generalButton.title)
                XCTAssertEqual(button.isEnabled, generalButton.isEnabled)
                XCTAssertEqual(button.tag, generalButton.tag)
                XCTAssertEqual(notes.isHidden, generalNotes.isHidden)
                XCTAssertEqual(notes.isEnabled, generalNotes.isEnabled)

            }
            XCTAssertEqual(subtitle.maximumNumberOfLines, 1)
            XCTAssertEqual(subtitle.stringValue, tr(.keyDashboardAboutPageUpdateFailed, arguments: [
                tr(.keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonRateLimited)
            ]))
            about.refresh(updateState: .available(current: current, latest: latest))
            notes.performClick(nil)
            button.performClick(nil)
        }
        XCTAssertEqual(actions, ["check", "notes", "install", "check", "notes", "install"])
    }

    private func makeAbout(
        bundle: Bundle = .main,
        openURL: @escaping (URL) -> Bool = { _ in false },
        writeClipboard: @escaping (String) -> Void = { _ in }
    ) -> NSView {
        DashboardAboutPage().make(bundle: bundle, devBundleIdentifier: "com.huanmeng06.BalanceBar.dev",
                                  relay: DashboardPreferencePageRelay(),
                                  updateState: .idle(current: AppSemanticVersion("1.8.0")!),
                                  openURL: openURL, writeClipboard: writeClipboard)
    }

    private func withAboutBundle(
        version: String, dev: Bool, pr: String? = nil, sha: String? = nil, run: String? = nil,
        _ use: (Bundle) throws -> Void
    ) throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID()).bundle")
        defer { try? FileManager.default.removeItem(at: url) }
        let contents = url.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        var info = ["CFBundleIdentifier": "com.huanmeng06.BalanceBar." + (dev ? "dev" : "app"),
                    "CFBundleShortVersionString": version]
        info["BalanceBarBuildPR"] = pr
        info["BalanceBarBuildSHA"] = sha
        info["BalanceBarReleaseRunID"] = run
        let data = try PropertyListSerialization.data(fromPropertyList: info, format: .xml, options: 0)
        try data.write(to: contents.appendingPathComponent("Info.plist"))
        try use(XCTUnwrap(Bundle(url: url)))
    }

    func testAdvancedPageContainsOnlyActiveSettingsSections() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        for language in AppLanguage.allCases where language != .system {
            AppLanguage.selected = language
            let page = DashboardAdvancedPage().make(.init(
                relay: DashboardPreferencePageRelay(),
                logViewer: NSView()
            ))

            let labels = descendants(of: page).compactMap { $0 as? NSTextField }
            let labelStrings = labels.map(\.stringValue)
            XCTAssertEqual(
                labelStrings.filter {
                    $0 == tr(.keyDashboardAdvancedPageDiagnostics, language: language)
                }.count,
                1
            )
            XCTAssertFalse(
                labelStrings.contains { $0.localizedCaseInsensitiveContains("OpenCodex") },
                "Advanced must not show an OpenCodex section in \(language)"
            )
            XCTAssertTrue(
                descendants(of: page)
                    .compactMap { $0 as? NSSwitch }
                    .filter { $0.identifier?.rawValue == "openCodexAutomaticDetection" }
                    .isEmpty
            )
            XCTAssertNil(view(withIdentifier: "openCodexAutomaticDetectionRow", in: page))
            XCTAssertNil(view(withIdentifier: "openCodexManualPortRow", in: page))
            XCTAssertNil(view(withIdentifier: "openCodexDashboardRow", in: page))

            let revealButton = try XCTUnwrap(
                descendants(of: page)
                    .compactMap { $0 as? NSButton }
                    .first { $0.title == tr(.keyDashboardAdvancedPageShowInFinder, language: language) }
            )
            let row = try XCTUnwrap(SettingsRowView.enclosing(revealButton))
            let controls = try XCTUnwrap(row.accessoryView as? NSStackView)
            XCTAssertEqual(controls.arrangedSubviews.compactMap { ($0 as? NSButton)?.action }, [
                #selector(DashboardPreferencePageRelay.revealLog(_:)),
                #selector(DashboardPreferencePageRelay.exportLog(_:))
            ])
            XCTAssertNotNil(SettingsSectionView.enclosing(revealButton))
        }
    }

    func testAllowlistRevealMountsAdvancedAfterSearchAndHighlightsOnlyTheToggle() throws {
        let delegate = AppDelegate(repository: CCSwitchRepository(
            databaseURL: URL(fileURLWithPath: "/nonexistent/issue-714-reveal.db")
        ))
        let composition = delegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        composition.applySearchQueryForTesting(tr(.keyClaudeQuotaCalibration))

        composition.revealClaudeEgressGuard()
        XCTAssertEqual(composition.section, .advanced)
        XCTAssertEqual(composition.searchQueryForTesting, "")
        let page = composition.currentHostedPageContentForTesting()
        let toggle = try XCTUnwrap(descendant(withIdentifier: AppPreferences.claudeEgressGuardEnabledKey, in: page))
        let row = try XCTUnwrap(SettingsRowView.enclosing(toggle))
        let clip = try XCTUnwrap(row.enclosingScrollView?.contentView)
        let key = DashboardSettingsComponents.revealHighlightAnimationKey
        try assertOrdinaryRevealHighlight(on: row)
        XCTAssertNil(SettingsSectionView.enclosing(row)?.layer?.animation(forKey: key))
        XCTAssertTrue(clip.bounds.intersects(row.convert(row.bounds, to: clip)))

        DashboardSettingsComponents.removeRevealHighlight(from: row)
        composition.revealClaudeEgressGuard()
        window.layoutIfNeeded()
        try assertOrdinaryRevealHighlight(on: row)
    }

    private func assertOrdinaryRevealHighlight(on row: NSView) throws {
        let key = DashboardSettingsComponents.revealHighlightAnimationKey
        let highlight = try XCTUnwrap(row.layer?.sublayers?.first { $0.name == key })
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            XCTAssertNil(highlight.animation(forKey: key))
            let color = try XCTUnwrap(highlight.backgroundColor)
            XCTAssertEqual(color.alpha, 0.24, accuracy: 0.001)
        } else {
            let animation = try XCTUnwrap(highlight.animation(forKey: key) as? CAKeyframeAnimation)
            XCTAssertEqual(animation.values?.count, 3)
            XCTAssertEqual(animation.keyTimes, [0, 0.25, 1])
            XCTAssertEqual(animation.beginTime, 0)
            XCTAssertEqual(animation.duration, 0.72, accuracy: 0.001)
        }
    }

    private func trailingMaxX(of view: NSView, in space: NSView) -> CGFloat {
        view.convert(view.bounds, to: space).maxX
    }

    private func leadingMinX(of view: NSView, in space: NSView) -> CGFloat {
        view.convert(view.bounds, to: space).minX
    }

    private func assertLeadingMinX(
        of view: NSView,
        matches other: NSView,
        in space: NSView,
        accuracy: CGFloat = 1.5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            leadingMinX(of: view, in: space),
            leadingMinX(of: other, in: space),
            accuracy: accuracy,
            "Secondary copy should share the section title leading edge",
            file: file,
            line: line
        )
    }

    private func assertTrailingMaxX(
        of view: NSView,
        matches other: NSView,
        in space: NSView,
        accuracy: CGFloat = 1.5,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(
            trailingMaxX(of: view, in: space),
            trailingMaxX(of: other, in: space),
            accuracy: accuracy,
            "Trailing controls should share the settings accessory column",
            file: file,
            line: line
        )
    }

    private func isEffectivelyHidden(_ view: NSView) -> Bool {
        var current: NSView? = view
        while let node = current {
            if node.isHidden { return true }
            current = node.superview
        }
        return false
    }

    private func unitLabels(beside field: NSTextField) -> [String] {
        guard let stack = field.superview as? NSStackView else { return [] }
        return stack.arrangedSubviews.compactMap { view in
            guard let label = view as? NSTextField, label !== field, !label.isHidden else { return nil }
            let value = label.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }

    private func assertNumericFieldRejectsCompletion(
        _ field: NSTextField,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var selectedIndex = 0
        let completions = field.delegate?.control?(
            field,
            textView: NSTextView(),
            completions: ["10000.00", "0.10", "30"],
            forPartialWordRange: NSRange(location: 0, length: 1),
            indexOfSelectedItem: &selectedIndex
        )
        XCTAssertEqual(completions ?? ["missing-delegate"], [], file: file, line: line)
        XCTAssertEqual(selectedIndex, -1, file: file, line: line)
        XCTAssertEqual(
            field.delegate?.control?(
                field,
                textView: NSTextView(),
                doCommandBy: #selector(NSResponder.complete(_:))
            ),
            true,
            "complete: must be swallowed so Tab cannot accept a prediction",
            file: file,
            line: line
        )
        XCTAssertEqual(
            field.delegate?.control?(
                field,
                textView: NSTextView(),
                doCommandBy: #selector(NSResponder.insertTab(_:))
            ),
            false,
            "insertTab must end editing and keep the current value",
            file: file,
            line: line
        )
        XCTAssertEqual(
            field.delegate?.control?(
                field,
                textView: NSTextView(),
                doCommandBy: #selector(NSResponder.insertBacktab(_:))
            ),
            false,
            file: file,
            line: line
        )
    }

    private func pinMenuPage(_ page: NSView, in window: NSWindow, width: CGFloat, height: CGFloat = 1400) {
        let host: NSView
        if window.contentView == nil || window.contentView === page {
            host = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
            window.contentView = host
            host.addSubview(page)
        } else {
            host = window.contentView!
            if page.superview !== host {
                host.addSubview(page)
            }
        }
        window.setContentSize(NSSize(width: width, height: height))
        host.setFrameSize(NSSize(width: width, height: height))
        page.translatesAutoresizingMaskIntoConstraints = false
        host.removeConstraints(host.constraints)
        NSLayoutConstraint.activate([
            page.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            page.topAnchor.constraint(equalTo: host.topAnchor)
        ])
        var previousHeight: CGFloat = -1
        for _ in 0..<6 {
            settleNativeSettingsLayout(page, window: window)
            let height = page.fittingSize.height
            if abs(height - previousHeight) < 0.5 {
                break
            }
            previousHeight = height
        }
    }

    private func settleNativeSettingsLayout(_ root: NSView, window: NSWindow? = nil) {
        window?.layoutIfNeeded()
        root.layoutSubtreeIfNeeded()
        SettingsRowView.flushPendingWrappingHeightCommits(in: root)
        window?.layoutIfNeeded()
        root.layoutSubtreeIfNeeded()
    }

    private func visibleArrangedHeight(in stack: NSStackView) -> CGFloat {
        let visible = stack.arrangedSubviews.filter { !$0.isHidden && $0.superview === stack }
        guard let minY = visible.map(\.frame.minY).min(),
              let maxY = visible.map(\.frame.maxY).max() else {
            return 0
        }
        return maxY - minY
    }

    private func assertNativeSectionCardLayout(
        _ section: SettingsSectionView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let card = section.cardView
        let visible = card.arrangedSubviews.filter { !$0.isHidden && $0.superview === card }
        XCTAssertFalse(
            visible.isEmpty,
            "native card must keep visible arranged content",
            file: file,
            line: line
        )
        for view in visible {
            XCTAssertGreaterThanOrEqual(
                view.frame.minY,
                card.bounds.minY - 0.5,
                "visible arranged subview must stay inside the card",
                file: file,
                line: line
            )
            XCTAssertLessThanOrEqual(
                view.frame.maxY,
                card.bounds.maxY + 0.5,
                "visible arranged subview must stay inside the card",
                file: file,
                line: line
            )
            XCTAssertGreaterThanOrEqual(
                view.frame.minX,
                card.bounds.minX - 0.5,
                file: file,
                line: line
            )
            XCTAssertLessThanOrEqual(
                view.frame.maxX,
                card.bounds.maxX + 0.5,
                file: file,
                line: line
            )
        }
        XCTAssertEqual(
            card.frame.height,
            visibleArrangedHeight(in: card),
            accuracy: 0.5,
            "card height must follow visible arranged content instead of a leftover measured height",
            file: file,
            line: line
        )
        if let minY = visible.map(\.frame.minY).min() {
            XCTAssertEqual(
                minY,
                card.bounds.minY,
                accuracy: 0.5,
                "last visible arranged subview must meet the card bottom",
                file: file,
                line: line
            )
        }
        if let maxY = visible.map(\.frame.maxY).max() {
            XCTAssertEqual(
                maxY,
                card.bounds.maxY,
                accuracy: 0.5,
                "first visible arranged subview must meet the card top",
                file: file,
                line: line
            )
        }
    }

    private func assertTextFieldIsNotClipped(
        _ field: NSTextField,
        _ message: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let cell = field.cell else {
            XCTFail(message, file: file, line: line)
            return
        }
        let needed = cell.cellSize(
            forBounds: NSRect(
                x: 0,
                y: 0,
                width: max(1, field.bounds.width),
                height: .greatestFiniteMagnitude
            )
        ).height
        XCTAssertLessThanOrEqual(
            needed,
            field.bounds.height + 0.5,
            message,
            file: file,
            line: line
        )
    }

    private func languagePopUpButton(
        selected: AppLanguage,
        relay: DashboardPreferencePageRelay
    ) -> NSPopUpButton {
        DashboardSettingsComponents.makePopUpButton(
            identifier: AppLanguage.preferenceKey,
            items: AppLanguage.allCases.map {
                DashboardSettingsComponents.PopUpItem(
                    title: $0.rawValue,
                    representedObject: $0.rawValue
                )
            },
            selectedIndex: AppLanguage.allCases.firstIndex(of: selected),
            target: relay,
            action: #selector(DashboardPreferencePageRelay.language(_:)),
            ignoresScrollWheel: true
        )
    }

    private func makeScrollWheelEvent() throws -> NSEvent {
        let cgEvent = try XCTUnwrap(
            CGEvent(
                scrollWheelEvent2Source: nil,
                units: .pixel,
                wheelCount: 1,
                wheel1: 30,
                wheel2: 0,
                wheel3: 0
            )
        )
        return try XCTUnwrap(NSEvent(cgEvent: cgEvent))
    }

    private func linkActivationPoint(in field: InlineRangeLinkTextField) -> NSPoint {
        let rect = field.linkHitRects.first { !$0.isEmpty } ?? field.linkHitRect
        return NSPoint(x: rect.midX, y: rect.midY)
    }

    private func makeMouseEvent(
        type: NSEvent.EventType,
        location: NSPoint
    ) -> NSEvent {
        guard let event = NSEvent.mouseEvent(
            with: type,
            location: location,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 0,
            clickCount: type == .leftMouseDown ? 1 : 0,
            pressure: type == .leftMouseDown ? 1 : 0
        ) else {
            fatalError("Expected to create a mouse event")
        }
        return event
    }

    private func makeDistinctPreviewIcon(size: CGFloat, height: CGFloat? = nil) -> NSImage {
        let image = NSImage(size: NSSize(width: size, height: height ?? size))
        image.isTemplate = true
        return image
    }

    private func withMenuBarPreviewPage(
        _ body: (DashboardMenuBarPage, NSView, Snapshot, AppPreferences) throws -> Void
    ) rethrows {
        let suiteName = "DashboardPreferencePagesTests.MenuBarPreviewIdleCache.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let preferences = AppPreferences(defaults: defaults)
        let controller = DashboardMenuBarPage()
        defer { controller.teardown() }
        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1)
        )
        let page = controller.make(.init(
            preferences: preferences,
            snapshot: snapshot,
            menuBarSnapshot: { $0 },
            iconImage: makeDistinctPreviewIcon(size: 16),
            relay: DashboardPreferencePageRelay(),
            statusItemVisibility: .visible
        ))
        page.frame = NSRect(x: 0, y: 0, width: 720, height: 520)
        page.layoutSubtreeIfNeeded()
        try body(controller, page, snapshot, preferences)
    }

    private func menuBarPreviewIcon(in page: NSView) -> NSImageView? {
        descendants(of: page).first { $0.identifier?.rawValue == "menuBarPreviewIcon" } as? NSImageView
    }

    private func settingsSection(withTitle title: String, in page: NSView) -> NSStackView? {
        if let native = descendants(of: page)
            .compactMap({ $0 as? SettingsSectionView })
            .first(where: { $0.headingLabel.stringValue == title }) {
            return native.contentStack
        }
        return descendants(of: page)
            .compactMap { $0 as? NSStackView }
            .first { section in
                guard section.arrangedSubviews.count == 2,
                      let heading = section.arrangedSubviews.first as? NSTextField else {
                    return false
                }
                return heading.stringValue == title
            }
    }

    private func settingsRows(in section: NSStackView) -> [NSView] {
        guard let card = section.arrangedSubviews.last else { return [] }
        if let nativeCard = card as? SettingsSectionCardView {
            return nativeCard.arrangedSubviews.filter { !($0 is NSBox) }
        }
        guard let rowsStack = card.subviews.first(where: { $0 is NSStackView }) as? NSStackView else {
            return []
        }
        return rowsStack.arrangedSubviews.filter { !($0 is NSBox) }
    }

    private func nativeSettingsRow(enclosing view: NSView) -> SettingsRowView? {
        SettingsRowView.enclosing(view)
    }

    private func cardHeight(of rowsStack: NSStackView) -> CGFloat {
        if let section = SettingsSectionView.enclosing(rowsStack) {
            return section.cardView.frame.height
        }
        return rowsStack.superview?.frame.height ?? 0
    }

    private func isDescendant(_ view: NSView, of ancestor: NSView) -> Bool {
        var current: NSView? = view
        while let candidate = current {
            if candidate === ancestor { return true }
            current = candidate.superview
        }
        return false
    }

    private func view(withIdentifier identifier: String, in view: NSView) -> NSView? {
        descendants(of: view).first { $0.identifier?.rawValue == identifier }
    }

    private func nonEmptyTextFields(in view: NSView?) -> [String] {
        guard let view else { return [] }
        return descendants(of: view)
            .compactMap { $0 as? NSTextField }
            .map(\.stringValue)
            .filter { !$0.isEmpty }
    }

    private func equalHeightConstraint(in view: NSView?) -> CGFloat? {
        view?.constraints.first {
            $0.firstAttribute == .height && $0.relation == .equal
        }?.constant
    }

    private func verticalLabelPadding(in row: NSView?) -> CGFloat? {
        guard let row,
              let labels = row.subviews.first(where: { $0 is NSStackView }) else {
            return nil
        }
        let top = row.constraints.first {
            ($0.firstItem as? NSView) === labels && $0.firstAttribute == .top
        }?.constant
        let bottom = row.constraints.first {
            ($0.firstItem as? NSView) === labels && $0.firstAttribute == .bottom
        }?.constant
        guard let top, let bottom, abs(top + bottom) < 0.001 else { return nil }
        return top
    }

    func testAboutLinkRowsAreAccessibleAndOpenTheirDestinations() throws {
        var openedURLs: [URL] = []
        let page = makeAbout(openURL: { openedURLs.append($0); return true })
        page.frame = NSRect(x: 0, y: 0, width: 560, height: 800)
        page.layoutSubtreeIfNeeded()
        let links = [
            ("github", DashboardAboutPage.githubRepositoryURL),
            ("feedback", DashboardAboutPage.githubRepositoryURL.appendingPathComponent("issues/new/choose")),
            ("ccSwitch", DashboardAboutPage.ccSwitchRepositoryURL)
        ]
        for (identifier, _) in links {
            let row = try XCTUnwrap(descendant(withIdentifier: "about.\(identifier)Row", in: page) as? SettingsRowView)
            let link = try XCTUnwrap(descendant(withIdentifier: "about.\(identifier)Link", in: row) as? DashboardAboutActionButton)
            XCTAssertTrue(link.acceptsFirstResponder)
            XCTAssertEqual(link.focusRingType, .default)
            XCTAssertEqual(link.accessibilityRole(), .link)
            XCTAssertEqual(link.accessibilityLabel(), row.titleLabel.stringValue)
            XCTAssertFalse(link.accessibilityHelp()?.isEmpty ?? true)
            link.activate()
        }
        XCTAssertEqual(openedURLs, links.map(\.1))
    }

    func testAboutFooterHoverKeepsFontAndSpacing() throws {
        let page = makeAbout()
        page.frame = NSRect(x: 0, y: 0, width: 560, height: 850)
        page.layoutSubtreeIfNeeded()
        let license = try XCTUnwrap(descendant(withIdentifier: "about.license", in: page) as? NSButton)
        let footer = try XCTUnwrap(license.superview as? NSStackView)
        let views = footer.arrangedSubviews
        XCTAssertEqual(views.count, 5)
        let (window, controller) = try mountAboutHover(page)
        defer { withExtendedLifetime(window) {} }
        let frames = views.map(\.frame)
        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertEqual(right.minX - left.maxX, 6, accuracy: 0.5)
        }
        for view in views {
            if let label = view as? NSTextField {
                XCTAssertEqual(label.font?.pointSize, 11.5)
                XCTAssertEqual(label.textColor, .tertiaryLabelColor)
            } else {
                let button = try XCTUnwrap(view as? NSButton)
                let normal = button.attributedTitle
                let size = button.intrinsicContentSize
                XCTAssertEqual((normal.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 11.5)
                XCTAssertEqual(normal.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .tertiaryLabelColor)
                pointAboutHover(at: button, controller: controller)
                page.layoutSubtreeIfNeeded()
                let hover = button.attributedTitle
                XCTAssertEqual(normal.string, hover.string)
                XCTAssertEqual(normal.attribute(.font, at: 0, effectiveRange: nil) as? NSFont,
                               hover.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)
                XCTAssertEqual(hover.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .secondaryLabelColor)
                XCTAssertEqual(hover.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, NSUnderlineStyle.single.rawValue)
                XCTAssertEqual(button.intrinsicContentSize, size)
                XCTAssertEqual(views.map(\.frame), frames)
                pointAboutHover(at: nil, controller: controller)
            }
        }
    }

    func testAboutLinkIconsUseSpecifiedGeometryAndColors() throws {
        let page = makeAbout()
        page.frame = NSRect(x: 0, y: 0, width: 560, height: 850)
        let rows = [("github", [58, 61, 66]), ("releases", [10, 132, 255]),
                    ("feedback", [249, 123, 28]), ("ccSwitch", [53, 173, 179])]
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            page.appearance = try XCTUnwrap(NSAppearance(named: appearance))
            page.layoutSubtreeIfNeeded()
            for (identifier, light) in rows {
                let row = try XCTUnwrap(descendant(withIdentifier: "about.\(identifier)Row", in: page))
                let icon = try XCTUnwrap(row.subviews.compactMap { $0 as? DashboardAboutLinkIconView }.first)
                let face = try XCTUnwrap(icon.layer?.sublayers?.first)
                XCTAssertEqual(icon.bounds.size, NSSize(width: 26, height: 26))
                XCTAssertEqual(face.cornerRadius, 7)
                XCTAssertEqual(face.cornerCurve, .continuous)
                let color = try XCTUnwrap(face.backgroundColor.flatMap(NSColor.init(cgColor:))?.usingColorSpace(.sRGB))
                let rgb = identifier == "github" && appearance == .darkAqua ? [90, 94, 102] : light
                for (actual, expected) in zip([color.redComponent, color.greenComponent, color.blueComponent], rgb) {
                    XCTAssertEqual(actual, CGFloat(expected) / 255, accuracy: 0.001)
                }
            }
        }
    }

    func testAboutDescriptionWrapsAfterCommaOnlyAtNarrowWidth() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .simplifiedChinese
        let page = makeAbout()
        let description = try XCTUnwrap(descendant(withIdentifier: "about.description", in: page) as? NSTextField)
        for width: CGFloat in [600, 300, 600] {
            page.frame = NSRect(x: 0, y: 0, width: width, height: 900)
            page.layoutSubtreeIfNeeded()
            let lines = description.stringValue.split(separator: "\n")
            XCTAssertEqual(lines.count, width == 300 ? 2 : 1)
            if width == 300 { XCTAssertTrue(lines.first?.hasSuffix("，") == true) }
            XCTAssertFalse(description.isSelectable)
        }
    }

    func testAboutDevCapsuleRendersWhiteText() throws {
        try withAboutBundle(version: "1.8.10", dev: true, pr: "749") { bundle in
            let page = makeAbout(bundle: bundle)
            page.frame = NSRect(x: 0, y: 0, width: 600, height: 900)
            page.layoutSubtreeIfNeeded()
            let capsule = try XCTUnwrap(descendant(withIdentifier: "about.channel", in: page))
            let bitmap = try XCTUnwrap(capsule.bitmapImageRepForCachingDisplay(in: capsule.bounds))
            capsule.cacheDisplay(in: capsule.bounds, to: bitmap)
            var whitePixels = 0
            for y in (bitmap.pixelsHigh / 4)..<(bitmap.pixelsHigh * 3 / 4) {
                for x in (bitmap.pixelsWide / 4)..<(bitmap.pixelsWide * 3 / 4) {
                    if let color = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                       color.redComponent >= 0.9, color.greenComponent >= 0.9, color.blueComponent >= 0.9,
                       color.alphaComponent >= 0.9 {
                        whitePixels += 1
                    }
                }
            }
            XCTAssertGreaterThan(whitePixels, 2)
        }
    }

    private final class AboutHoverTestWindow: NSWindow {
        var reportsKey = true
        var testPointer: NSPoint?
        override var isKeyWindow: Bool { reportsKey }
        override var mouseLocationOutsideOfEventStream: NSPoint {
            testPointer ?? super.mouseLocationOutsideOfEventStream
        }
    }

    func testModCopyButtonRecomputesHoverWhenTrackingAreasRebuild() throws {
        let page = makeAbout()
        let (window, controller) = try mountAboutHover(page)
        let button = try XCTUnwrap(descendant(withIdentifier: "about.copyVersion", in: page) as? ModCopyButton)
        let inside = button.convert(NSPoint(x: 11, y: 11), to: nil)
        window.testPointer = inside
        button.updateTrackingAreas()
        XCTAssertTrue(button.isHovering)
        XCTAssertEqual(button.trackingAreas.filter { $0.owner === button }.count, 1)
        controller.pointerLocationForTesting = inside
        controller.refresh()
        XCTAssertNil(controller.hoveredTarget)

        window.testPointer = NSPoint(x: -1, y: -1)
        button.updateTrackingAreas()
        XCTAssertFalse(button.isHovering)
        window.testPointer = inside
        button.updateTrackingAreas()
        XCTAssertTrue(button.isHovering)
        window.reportsKey = false
        button.updateTrackingAreas()
        XCTAssertFalse(button.isHovering)
    }

    private func mountAboutHover(
        _ page: NSView, scroll: Bool = false
    ) throws -> (AboutHoverTestWindow, DashboardAboutHoverController) {
        let frame = NSRect(x: 0, y: 0, width: 700, height: 920)
        let window = AboutHoverTestWindow(contentRect: frame, styleMask: [.titled], backing: .buffered, defer: false)
        page.frame = frame
        if scroll {
            let scrollView = NSScrollView(frame: frame)
            scrollView.documentView = page
            window.contentView = scrollView
        } else {
            // Mount under contentView as production does.
            let content = NSView(frame: frame)
            content.addSubview(page)
            window.contentView = content
        }
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()
        let host = try XCTUnwrap(page as? DashboardAboutHoverHost)
        let controller = try XCTUnwrap(host.hoverController)
        controller.appIsActiveForTesting = true
        pointAboutHover(at: nil, controller: controller)
        return (window, controller)
    }

    private func pointAboutHover(at view: NSView?, controller: DashboardAboutHoverController) {
        controller.pointerLocationForTesting = view.map {
            $0.convert(NSPoint(x: $0.bounds.midX, y: $0.bounds.midY), to: nil)
        } ?? NSPoint(x: -1, y: -1)
        controller.refresh()
    }

    func testAboutHoverRecomputesAfterTrackingRebuild() throws {
        var opened: [URL] = []
        let page = makeAbout(openURL: { opened.append($0); return true })
        let (window, controller) = try mountAboutHover(page)
        let license = try XCTUnwrap(descendant(withIdentifier: "about.license", in: page) as? DashboardAboutActionButton)
        let credits = try XCTUnwrap(descendant(withIdentifier: "about.acknowledgments", in: page) as? DashboardAboutActionButton)
        let feedback = try XCTUnwrap(descendant(withIdentifier: "about.feedbackLink", in: page) as? DashboardAboutActionButton)
        let releases = try XCTUnwrap(descendant(withIdentifier: "about.releasesLink", in: page) as? DashboardAboutActionButton)
        pointAboutHover(at: license, controller: controller)
        XCTAssertTrue(controller.hoveredTarget === license)
        controller.pointerLocationForTesting = NSPoint(x: -1, y: -1)
        for view in [page] + descendants(of: page) { view.updateTrackingAreas() }
        for button in [license, credits] {
            XCTAssertEqual(button.attributedTitle.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int, 0)
            XCTAssertEqual(button.attributedTitle.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .tertiaryLabelColor)
        }
        pointAboutHover(at: feedback, controller: controller)
        XCTAssertNotNil(feedback.layer?.backgroundColor)
        controller.pointerLocationForTesting = releases.convert(
            NSPoint(x: releases.bounds.midX, y: releases.bounds.midY), to: nil
        )
        for view in [page] + descendants(of: page) { view.updateTrackingAreas() }
        XCTAssertNil(feedback.layer?.backgroundColor)
        XCTAssertNotNil(releases.layer?.backgroundColor)
        releases.performClick(nil)
        XCTAssertEqual(opened.count, 1)
        XCTAssertTrue(controller.hoveredTarget === releases)
        window.reportsKey = false
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertNil(controller.hoveredTarget)
        XCTAssertNil(releases.layer?.backgroundColor)
        for button in descendants(of: page).compactMap({ $0 as? DashboardAboutActionButton }) {
            XCTAssertTrue(button.trackingAreas.filter { $0.owner === button }.isEmpty,
                          "\(button.identifier?.rawValue ?? button.title): \(button.trackingAreas.map(\.options))")
        }
        XCTAssertEqual(page.trackingAreas.filter { $0.owner === page }.count, 1)
    }

    func testAboutHoverClearsAndRecoversAcrossWindowAndScrollChanges() throws {
        let page = makeAbout()
        let (window, controller) = try mountAboutHover(page, scroll: true)
        let scroll = try XCTUnwrap(window.contentView as? NSScrollView)
        let link = try XCTUnwrap(descendant(withIdentifier: "about.releasesLink", in: page) as? DashboardAboutActionButton)
        pointAboutHover(at: link, controller: controller)
        XCTAssertTrue(controller.hoveredTarget === link)
        let center = NotificationCenter.default
        controller.appIsActiveForTesting = false
        center.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertNil(controller.hoveredTarget)
        controller.appIsActiveForTesting = true
        center.post(name: NSApplication.didBecomeActiveNotification, object: NSApp)
        XCTAssertTrue(controller.hoveredTarget === link)

        for (start, end) in [(NSWindow.willBeginSheetNotification, NSWindow.didEndSheetNotification),
                             (NSWindow.willStartLiveResizeNotification, NSWindow.didEndLiveResizeNotification)] {
            center.post(name: start, object: window)
            XCTAssertNil(controller.hoveredTarget)
            XCTAssertNil(link.layer?.backgroundColor)
            center.post(name: end, object: window)
            XCTAssertTrue(controller.hoveredTarget === link)
        }

        window.reportsKey = false
        center.post(name: NSWindow.didResignKeyNotification, object: window)
        XCTAssertNil(controller.hoveredTarget)
        window.reportsKey = true
        center.post(name: NSWindow.didBecomeKeyNotification, object: window)
        XCTAssertTrue(controller.hoveredTarget === link)
        center.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
        XCTAssertNil(controller.hoveredTarget)
        pointAboutHover(at: link, controller: controller)
        XCTAssertNil(controller.hoveredTarget)
        center.post(name: NSScrollView.didEndLiveScrollNotification, object: scroll)
        XCTAssertNil(controller.hoveredTarget)
        let settled = expectation(description: "scroll settles")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertTrue(controller.hoveredTarget === link)
            settled.fulfill()
        }
        wait(for: [settled], timeout: 2)
        var origin = scroll.contentView.bounds.origin
        origin.y += 4
        scroll.contentView.setBoundsOrigin(origin)
        XCTAssertNil(controller.hoveredTarget)
        pointAboutHover(at: link, controller: controller)
        let wheelSettled = expectation(description: "clip movement settles")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
            XCTAssertTrue(controller.hoveredTarget === link)
            wheelSettled.fulfill()
        }
        wait(for: [wheelSettled], timeout: 2)
        scroll.documentView = nil
        XCTAssertNil(controller.hoveredTarget)
        XCTAssertNil(link.layer?.backgroundColor)
    }

    func testAboutHoverOnlyDrawsTargetUnderPointerAndKeepsItsGeometry() throws {
        let page = makeAbout()
        let (window, controller) = try mountAboutHover(page)
        defer { withExtendedLifetime(window) {} }
        let buttons = descendants(of: page).compactMap { $0 as? DashboardAboutActionButton }.filter(\.isHoverEnabled)
        for button in buttons {
            let frame = button.frame
            let size = button.intrinsicContentSize
            pointAboutHover(at: button, controller: controller)
            for _ in 0..<10 { page.layoutSubtreeIfNeeded() }
            XCTAssertTrue(controller.hoveredTarget === button, button.identifier?.rawValue ?? button.title)
            XCTAssertEqual(button.frame, frame)
            XCTAssertEqual(button.intrinsicContentSize, size)
        }
        let scan = page.convert(page.bounds, to: nil)
        for y in stride(from: scan.minY + 2, to: scan.maxY, by: 4) {
            for x in stride(from: scan.minX + 2, to: scan.maxX, by: 4) {
                let point = NSPoint(x: x, y: y)
                controller.pointerLocationForTesting = point
                controller.refresh()
                let matching = buttons.filter {
                    !$0.isHiddenOrHasHiddenAncestor &&
                        $0.hoverRect.intersection($0.visibleRect).contains($0.convert(point, from: nil))
                }
                XCTAssertTrue(controller.hoveredTarget === matching.first, "\(point)")
                let painted = buttons.filter { button in
                    if button.highlightsRow { return button.layer?.backgroundColor != nil }
                    let title = button.attributedTitle
                    return title.length > 0 && title.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int == 1
                }
                XCTAssertLessThanOrEqual(painted.count, 1)
                if let paint = painted.first { XCTAssertTrue(controller.hoveredTarget === paint) }
            }
        }
    }

    func testAboutLinkHoverFillsRowAndUsesCardCorners() throws {
        let page = makeAbout()
        page.frame = NSRect(x: 0, y: 0, width: 560, height: 800)
        let (window, controller) = try mountAboutHover(page)
        defer { withExtendedLifetime(window) {} }
        let identifiers = ["github", "releases", "feedback", "ccSwitch"]
        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            page.appearance = try XCTUnwrap(NSAppearance(named: appearance))
            page.layoutSubtreeIfNeeded()
            for (index, identifier) in identifiers.enumerated() {
                let row = try XCTUnwrap(descendant(withIdentifier: "about.\(identifier)Row", in: page) as? SettingsRowView)
                let button = try XCTUnwrap(descendant(withIdentifier: "about.\(identifier)Link", in: row) as? NSButton)
                let arrow = try XCTUnwrap(row.accessoryView as? NSImageView)
                XCTAssertEqual(button.frame, row.bounds)
                pointAboutHover(at: button, controller: controller)
                let layer = try XCTUnwrap(button.layer)
                XCTAssertEqual(try XCTUnwrap(layer.backgroundColor).alpha, appearance == .darkAqua ? 0.07 : 0.05, accuracy: 0.001)
                let isEnd = index == 0 || index == identifiers.count - 1
                XCTAssertEqual(layer.cornerRadius, isEnd ? SettingsSectionView.cornerRadius : 0)
                XCTAssertEqual(layer.maskedCorners.rawValue.nonzeroBitCount, isEnd ? 2 : 0)
                XCTAssertEqual(arrow.contentTintColor, .secondaryLabelColor)
                pointAboutHover(at: nil, controller: controller)
                XCTAssertNil(layer.backgroundColor)
                XCTAssertEqual(arrow.contentTintColor, .tertiaryLabelColor)
            }
        }
    }

    private func descendant(withIdentifier identifier: String, in view: NSView) -> NSView? {
        if view.identifier?.rawValue == identifier { return view }
        for child in view.subviews {
            if let match = descendant(withIdentifier: identifier, in: child) { return match }
        }
        return nil
    }

    private func previewBackgroundAncestor(of view: NSView) -> NSView? {
        var current = view.superview
        while let candidate = current {
            if candidate.bounds.height >= 40,
               candidate.bounds.height <= 44,
               candidate.bounds.width >= 180 {
                return candidate
            }
            current = candidate.superview
        }
        return nil
    }

    private func normalizeSettingsText(_ text: String) -> String {
        text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{2060}", with: "")
            .replacingOccurrences(of: "\n", with: " ")
    }

    /// Semantic subtitles keep source copy for accessibility, then insert a
    /// layout line break at a whitespace or zero-width CJK boundary. Compare
    /// both the source form and the laid-out form.
    private func settingsTextVariants(_ text: String) -> Set<String> {
        let canonical = text
            .replacingOccurrences(of: "\u{00A0}", with: " ")
            .replacingOccurrences(of: "\u{2060}", with: "")
        return [
            canonical,
            canonical.replacingOccurrences(of: "\n", with: " "),
            canonical.replacingOccurrences(of: "\n", with: "")
        ]
    }

    private func settingsText(_ actual: String?, equals expected: String) -> Bool {
        guard let actual else { return false }
        return !settingsTextVariants(actual).isDisjoint(with: settingsTextVariants(expected))
    }

    private func settingsText(_ actual: String, contains expected: String) -> Bool {
        let expectedVariants = settingsTextVariants(expected)
        return settingsTextVariants(actual).contains { actualForm in
            expectedVariants.contains { actualForm.contains($0) }
        }
    }


}

extension DashboardPreferencePagesTests {
    func testTimeZoneMenuOrderMatchesContinentThenCatalogOrder() {
        // The menu order is cached per locale; it must equal sorting by the localized
        // continent heading and then the catalog's country/city comparison.
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        for language in [AppLanguage.english, .simplifiedChinese, .traditionalChineseTaiwan, .german, .japanese] {
            AppLanguage.selected = language
            let expected = TimeZoneCityCatalog.all.sorted {
                let left = TimeZoneCityCatalog.continentTitle(for: $0)
                let right = TimeZoneCityCatalog.continentTitle(for: $1)
                if left != right { return left.localizedStandardCompare(right) == .orderedAscending }
                return TimeZoneCityCatalog.compare($0, $1)
            }
            let grouped = TimeZoneCityCatalog.allByContinent
            XCTAssertEqual(grouped.map(\.city.identifier), expected.map(\.identifier), "\(language)")
            XCTAssertEqual(grouped.map(\.header), expected.map { TimeZoneCityCatalog.continentTitle(for: $0) }, "\(language)")
            XCTAssertEqual(TimeZoneCityCatalog.allByContinent.map(\.city.identifier), grouped.map(\.city.identifier))
        }
    }

    func testCityCatalogDeduplicatesLocalizesAndFallsBack() throws {
        let raw = "US\t+404251-0740023\tAmerica/New_York\nUS\t+404251-0740023\tAmerica/New_York\nIN\t+2232+08822\tAsia/Kolkata\n# comment\ninvalid"
        let cities = TimeZoneCityCatalog.load(zoneTab: raw, locale: Locale(identifier: "zh_CN"))
        XCTAssertEqual(cities.count, 2)
        let ny = try XCTUnwrap(cities.first { $0.identifier == "America/New_York" })
        XCTAssertTrue(ny.title.hasPrefix("美国 - 纽约"))
        XCTAssertTrue(ny.title.contains("(UTC"))
        XCTAssertEqual(ny.countryTitle, "美国")
        XCTAssertEqual(ny.cityTitle, "纽约")
        let ordered = TimeZoneCityCatalog.load(zoneTab: "CN\t+404251-0740023\tAsia/Shanghai\nUS\t+404251-0740023\tAmerica/New_York\nUZ\t+404251-0740023\tAsia/Tashkent", locale: Locale(identifier: "zh_CN"))
        XCTAssertEqual(ordered.map(\.countryTitle), ["美国", "乌兹别克斯坦", "中国大陆"])
        let special = TimeZoneCityCatalog.load(zoneTab: "HK\t+2217+11410\tAsia/Hong_Kong\nMO\t+2210+11333\tAsia/Macau\nTW\t+2503+12130\tAsia/Taipei", locale: Locale(identifier: "zh_CN"))
        XCTAssertEqual(Set(special.map(\.countryTitle)), ["中国香港", "中国澳门", "中国台湾"])
        let allChina = TimeZoneCityCatalog.load(zoneTab: "CN\t+404251-0740023\tAsia/Shanghai\nHK\t+2217+11410\tAsia/Hong_Kong\nMO\t+2210+11333\tAsia/Macau\nTW\t+2503+12130\tAsia/Taipei", locale: Locale(identifier: "en_US"))
        XCTAssertEqual(Set(allChina.map(\.countryTitle)), ["China - Mainland", "China - Hong Kong", "China - Macao", "China - Taiwan"])
        XCTAssertEqual(TimeZoneCityCatalog.continentTitle(for: "America/New_York", locale: Locale(identifier: "ko_KR")), "아메리카")
        let americanZones = [
            ("CO", "America/Bogota"), ("VE", "America/Caracas"), ("EC", "America/Guayaquil"),
            ("GY", "America/Guyana"), ("BR", "America/Belem"), ("BR", "America/Araguaina"),
            ("MX", "America/Bahia_Banderas"), ("PE", "America/Lima"), ("US", "America/Anchorage")
        ]
        for (country, identifier) in americanZones {
            let city = try XCTUnwrap(TimeZoneCityCatalog.load(zoneTab: "\(country)\t+0000+00000\t\(identifier)", locale: Locale(identifier: "zh_CN")).first)
            let expected = country == "MX" || country == "US" ? "北美洲" : "南美洲"
            XCTAssertEqual(TimeZoneCityCatalog.continentTitle(for: city, locale: Locale(identifier: "zh_CN")), expected, identifier)
        }
        let lima = try XCTUnwrap(TimeZoneCityCatalog.load(zoneTab: "PE\t+1203-07703\tAmerica/Lima", locale: Locale(identifier: "zh_CN")).first)
        XCTAssertEqual(TimeZoneCityCatalog.grouped([lima], locale: Locale(identifier: "zh_CN")).first?.header, "南美洲")
        XCTAssertTrue(TimeZoneCityCatalog.matches(ny, query: "New York"))
        XCTAssertTrue(TimeZoneCityCatalog.matches(ny, query: "纽约"))
        XCTAssertTrue(TimeZoneCityCatalog.matches(ny, query: "America/New_York"))
        let parser = ISO8601DateFormatter()
        let summer = try XCTUnwrap(parser.date(from: "2026-07-15T12:00:00Z"))
        let winter = try XCTUnwrap(parser.date(from: "2026-01-15T12:00:00Z"))
        XCTAssertTrue(TimeZoneCityCatalog.matches(ny, query: "UTC-04:00", now: summer))
        XCTAssertFalse(TimeZoneCityCatalog.matches(ny, query: "UTC-04:00", now: winter))
        XCTAssertTrue(TimeZoneCityCatalog.matches(ny, query: "−05:00", now: winter))
        let fallback = TimeZoneCityCatalog.load(zoneTab: nil, locale: Locale(identifier: "en_US"))
        XCTAssertFalse(fallback.isEmpty)
        XCTAssertFalse(fallback.contains { $0.identifier.hasPrefix("Etc/") || $0.identifier.hasPrefix("US/") })
        XCTAssertEqual(Set(TimeZoneCityCatalog.all.map(\.identifier)).count, TimeZoneCityCatalog.all.count)
        XCTAssertTrue(TimeZoneCityCatalog.all.contains { $0.identifier == "America/New_York" })
    }


    func testFollowingSystemRestoresPreviousManualTimeZone() throws {
        let suite = "BalanceBarTests.TimeZoneRestoreManual.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.displayTimeZoneSelection = .region(identifier: "Asia/Shanghai")
        preferences.displayTimeZoneSelection = .system
        XCTAssertEqual(preferences.lastManualDisplayTimeZoneSelection, .region(identifier: "Asia/Shanghai"))
        preferences.displayTimeZoneSelection = preferences.lastManualDisplayTimeZoneSelection
        XCTAssertEqual(preferences.displayTimeZoneSelection, .region(identifier: "Asia/Shanghai"))
    }
    func testGeneralTimeZoneRefreshKeepsExistingComboAndSwitch() throws {
        let suite = "BalanceBarTests.TimeZoneUI.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let relay = DashboardPreferencePageRelay()
        relay.onTimeZone = { preferences.displayTimeZoneSelection = $0 }
        let general = DashboardGeneralPage()
        let page = general.make(.init(preferences: preferences, relay: relay, updateState: .latest(current: try XCTUnwrap(AppSemanticVersion("1.6.4")))))
        let combo = try XCTUnwrap(descendants(of: page).compactMap { $0 as? DashboardTimeZoneComboBox }.first)
        let toggle = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSButton }.first { $0.identifier?.rawValue == AppPreferences.displayTimeZoneKey + ".system" })
        page.frame = NSRect(x: 0, y: 0, width: 720, height: 1500)
        page.layoutSubtreeIfNeeded()
        let comboFrame = combo.convert(combo.bounds, to: nil)
        let toggleFrame = toggle.convert(toggle.bounds, to: nil)
        XCTAssertGreaterThanOrEqual(toggleFrame.minY, comboFrame.maxY, "the checkbox sits on its own line above the pop-up")
        XCTAssertEqual(toggleFrame.maxX, comboFrame.maxX, accuracy: 3)
        XCTAssertFalse(combo.isEnabled)
        XCTAssertFalse(combo.completes)
        XCTAssertEqual(toggle.state, .on)
        XCTAssertEqual(combo.stringValue, TimeZoneCityCatalog.displayTitle(for: .system))
        if TimeZoneCityCatalog.all.contains(where: { $0.identifier == TimeZone.autoupdatingCurrent.identifier }) {
            XCTAssertNotNil(combo.selectedItem)
        } else {
            XCTAssertNil(combo.selectedItem)
        }
        let cityMenuCount = combo.menu?.items.count ?? 0
        combo.apply(.fixedOffset(minutes: 0))
        XCTAssertNil(combo.selectedItem)
        XCTAssertEqual(combo.title, TimeZoneCityCatalog.displayTitle(for: .fixedOffset(minutes: 0)))
        XCTAssertTrue(combo.isEnabled)
        XCTAssertEqual(combo.menu?.items.count, cityMenuCount)
        XCTAssertFalse(combo.menu?.items.contains { ($0.representedObject as? String)?.hasPrefix("UTC") == true } ?? true)
        XCTAssertTrue(combo.isEnabled)
        combo.apply(.region(identifier: "America/New_York"))
        XCTAssertTrue(combo.isEnabled)
        XCTAssertEqual(combo.title, TimeZoneCityCatalog.title(for: "America/New_York"))
        combo.apply(preferences.displayTimeZoneSelection)
        XCTAssertEqual(combo.menu?.items.count, cityMenuCount)
        toggle.state = .off
        XCTAssertTrue(toggle.sendAction(toggle.action, to: toggle.target))
        XCTAssertNotEqual(preferences.displayTimeZoneSelection, .system)
        XCTAssertTrue(preferences.displayTimeZoneSelection.isSupported)
        XCTAssertEqual(preferences.effectiveDisplayTimeZone.secondsFromGMT(), TimeZone.autoupdatingCurrent.secondsFromGMT())
        general.refreshDisplayTimeZone(preferences.displayTimeZoneSelection)
        XCTAssertTrue(combo.isEnabled)
        preferences.displayTimeZoneSelection = .region(identifier: "America/New_York")
        general.refreshDisplayTimeZone(preferences.displayTimeZoneSelection)
        XCTAssertEqual(combo.title, TimeZoneCityCatalog.title(for: "America/New_York"))
        XCTAssertTrue(descendants(of: page).compactMap { $0 as? DashboardTimeZoneComboBox }.first === combo)
        toggle.state = .on
        XCTAssertTrue(toggle.sendAction(toggle.action, to: toggle.target))
        general.refreshDisplayTimeZone(preferences.displayTimeZoneSelection)
        XCTAssertFalse(combo.isEnabled)
        let section = try XCTUnwrap(descendants(of: page).compactMap { $0 as? SettingsSectionView }.first { $0.headingLabel.stringValue == tr(.keyDashboardGeneralAndRefreshPagesApplication) })
        let rows = section.contentViews.compactMap { $0 as? SettingsRowView }
        XCTAssertEqual(rows[0].titleLabel.stringValue, tr(.keyDashboardGeneralAndRefreshPagesLanguage))
        XCTAssertEqual(rows[1].titleLabel.stringValue, tr(.keyTimeZoneTitle))
    }

    func testPauseTodayUsesDisplayZoneAndKeepsAbsoluteDeadlineOnZoneChange() throws {
        let suite = "BalanceBarTests.PauseTimeZone.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: DashboardNotificationTestClient())
        let preferences = AppPreferences(defaults: defaults)
        preferences.displayTimeZoneSelection = .fixedOffset(minutes: 345)
        let pages = DashboardNotificationPages(configuration: .init(coordinator: coordinator, providerChoices: { _ in [] }, displayTimeZone: { preferences.effectiveDisplayTimeZone }))
        let page = pages.make()
        let menu = try XCTUnwrap(descendants(of: page).compactMap { $0 as? NSPopUpButton }.first { popup in popup.itemArray.contains { ($0.representedObject as? String) == "today" } })
        XCTAssertEqual(menu.itemArray.compactMap { $0.representedObject as? String }, ["none", "oneHour", "today"])
        menu.select(try XCTUnwrap(menu.itemArray.first { ($0.representedObject as? String) == "today" }))
        let expected = try XCTUnwrap(AppDisplayTime.nextDayStart(after: Date(), timeZone: preferences.effectiveDisplayTimeZone))
        XCTAssertTrue(menu.sendAction(menu.action, to: menu.target))
        let done = expectation(description: "pause applied")
        coordinator.performAsync { DispatchQueue.main.async { done.fulfill() } }
        wait(for: [done], timeout: 3)
        XCTAssertEqual(try XCTUnwrap(coordinator.settings.pauseUntil).timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001)
        preferences.displayTimeZoneSelection = .fixedOffset(minutes: -300)
        XCTAssertEqual(coordinator.settings.pauseUntil, expected)
    }


}

extension DashboardPreferencePagesTests {


}

extension DashboardPreferencePagesTests {
}

extension DashboardPreferencePagesTests {

}



extension DashboardPreferencePagesTests {
}

extension DashboardPreferencePagesTests {



    func testCityComboFitsNarrowSettingsRow() throws {
        let suite = "BalanceBarTests.CityWidth.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.displayTimeZoneSelection = .region(identifier: "America/New_York")
        let relay = DashboardPreferencePageRelay()
        let combo = DashboardTimeZoneComboBox(preferences: preferences, relay: relay)
        let row = SettingsRowView(title: "Time Zone", accessoryView: combo)
        row.translatesAutoresizingMaskIntoConstraints = false
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 230, height: 200))
        host.addSubview(row)
        NSLayoutConstraint.activate([
            row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            row.topAnchor.constraint(equalTo: host.topAnchor),
            row.widthAnchor.constraint(equalToConstant: 230)
        ])
        host.layoutSubtreeIfNeeded()
        row.layoutSubtreeIfNeeded()
        XCTAssertEqual(row.bounds.width, 230, accuracy: 0.5)
        XCTAssertGreaterThan(combo.bounds.width, 0)
        XCTAssertLessThan(combo.bounds.width, 280)
        let frame = combo.convert(combo.bounds, to: row)
        XCTAssertGreaterThanOrEqual(frame.minX, 0)
        XCTAssertLessThanOrEqual(frame.maxX, row.bounds.width + 0.5)
    }

}

extension DashboardPreferencePagesTests {





}

extension DashboardPreferencePagesTests {




}

extension DashboardPreferencePagesTests {

}

extension DashboardPreferencePagesTests {
}

extension DashboardPreferencePagesTests {

}

extension DashboardPreferencePagesTests {
    func testTimeZoneListUsesCustomNonSelectableContinentViewsAndUTCFormat() throws {
        let suite = "BalanceBarTests.ContinentHeaders.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.displayTimeZoneSelection = .region(identifier: "Asia/Shanghai")
        let relay = DashboardPreferencePageRelay()
        let popup = DashboardTimeZoneComboBox(preferences: preferences, relay: relay)
        let menu = try XCTUnwrap(popup.menu)
        let header = try XCTUnwrap(menu.items.first(where: { $0.view != nil }))
        XCTAssertFalse(header.isEnabled)
        XCTAssertNotNil(header.view?.subviews.compactMap { $0 as? NSTextField }.first)
        XCTAssertFalse(menu.items.contains { $0.isSeparatorItem })
        XCTAssertTrue(menu.items.compactMap { $0.title }.contains { $0.contains("(UTC") })
        XCTAssertTrue(menu.items.compactMap { $0.title }.contains { $0.contains(" - ") })
    }
}

extension DashboardPreferencePagesTests {
    func testDiagnosticLogReaderMergesArchivesAndPreservesUTF8() throws {
        try requireIsolatedDiagnosticDirectory()
        let directory = SwitchLog.directoryURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let archive = directory.appendingPathComponent("debug-2026-10-12T00-00-00Z-test.log")
        try Data("归档中文 😀\n".utf8).write(to: archive)
        try Data("当前日志组合字符 é\n".utf8).write(to: SwitchLog.fileURL)
        defer { try? FileManager.default.removeItem(at: archive); try? FileManager.default.removeItem(at: SwitchLog.fileURL) }

        switch SwitchLog.readRecentEntries() {
        case .data(let text, _, _):
            XCTAssertTrue(text.contains("归档中文 😀"))
            XCTAssertTrue(text.contains("当前日志组合字符 é"))
        default:
            XCTFail("expected merged diagnostic log data")
        }
    }

    func testDiagnosticLogWriterRotatesAtFiveMiB() throws {
        try requireIsolatedDiagnosticDirectory()
        let directory = SwitchLog.directoryURL
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let payload = String(repeating: "中文😀日志\n", count: 400_000)
        SwitchLog.write(payload, category: "test")
        _ = SwitchLog.readRecentEntries()
        SwitchLog.write("rotation marker", category: "test")
        _ = SwitchLog.readRecentEntries()
        defer { for url in SwitchLog.archiveURLs { try? FileManager.default.removeItem(at: url) }; try? FileManager.default.removeItem(at: SwitchLog.fileURL) }

        let archives = SwitchLog.archiveURLs
        XCTAssertGreaterThanOrEqual(archives.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: SwitchLog.fileURL.path))
        XCTAssertTrue(archives.contains { url in
            (try? String(decoding: Data(contentsOf: url), as: UTF8.self).contains("中文😀日志")) == true
        })
        XCTAssertLessThanOrEqual(try Data(contentsOf: SwitchLog.fileURL).count, 5 * 1_024 * 1_024)
    }

    func testDiagnosticLogExportIncludesFullRetainedLogs() throws {
        try requireIsolatedDiagnosticDirectory()
        SwitchLog.write("export marker", category: "test")
        _ = SwitchLog.readRecentEntries()
        let destination = SwitchLog.directoryURL.appendingPathComponent("export.log")
        defer { try? FileManager.default.removeItem(at: destination) }
        try SwitchLog.exportAll(to: destination)
        let exported = try String(contentsOf: destination, encoding: .utf8)
        XCTAssertTrue(exported.contains("export marker"))
        XCTAssertTrue(exported.contains("BalanceBar diagnostic export"))
    }

    func testDiagnosticLogPreviewKeepsLongSingleRecordReadable() throws {
        try requireIsolatedDiagnosticDirectory()
        try FileManager.default.createDirectory(at: SwitchLog.directoryURL, withIntermediateDirectories: true)
        let marker = String(repeating: "长日志😀", count: 40_000)
        try Data(marker.utf8).write(to: SwitchLog.fileURL)
        guard case .data(let text, _, let warnings) = SwitchLog.readRecentEntries() else {
            return XCTFail("expected preview data")
        }
        XCTAssertFalse(text.isEmpty)
        XCTAssertTrue(warnings.contains { $0.contains("超过预览限制") } || text.contains("长日志😀"))
    }

    func testDiagnosticLogRedactsAuthorizationBeforeWritingAndExporting() throws {
        try requireIsolatedDiagnosticDirectory()
        try FileManager.default.createDirectory(at: SwitchLog.directoryURL, withIntermediateDirectories: true)
        SwitchLog.write("Authorization: Bearer abc123SECRET", category: "security")
        _ = SwitchLog.readRecentEntries()
        let raw = try String(contentsOf: SwitchLog.fileURL, encoding: .utf8)
        XCTAssertFalse(raw.contains("abc123SECRET"))
        let destination = SwitchLog.directoryURL.appendingPathComponent("safe-export.log")
        defer { try? FileManager.default.removeItem(at: destination) }
        try SwitchLog.exportAll(to: destination)
        XCTAssertFalse(try String(contentsOf: destination, encoding: .utf8).contains("abc123SECRET"))
    }

    func testDiagnosticLogRedactsBasicCookieJSONAndURLCredentials() throws {
        try requireIsolatedDiagnosticDirectory()
        try FileManager.default.createDirectory(at: SwitchLog.directoryURL, withIntermediateDirectories: true)
        let basic = "basic-secret-987654"
        let cookie = "cookie-secret-987654"
        let json = "json-secret-987654"
        let query = "query-secret-987654"
        let apiKey = "opaqueAPIValue999"
        let negotiate = "opaqueAuthValue999"
        let pathSecret = "opaquePathValue999"
        let bareToken = "sk-ant-api03-verySensitiveString123"
        SwitchLog.write("Authorization: Basic \(basic); status=401", category: "security")
        SwitchLog.write("Cookie: session=\(cookie); csrf=\(cookie)", category: "security")
        SwitchLog.write("{\"credentials\":{\"x-secret-header\":\"\(json)\"},\"tokens\":[\"\(json)\"]}", category: "security")
        SwitchLog.write("https://user:password-secret@example.test/path?signature=\(query)&status=401", category: "security")
        SwitchLog.write("Authorization: ApiKey \(apiKey); status=401", category: "security")
        SwitchLog.write("Authorization: Negotiate \(negotiate); status=401", category: "security")
        SwitchLog.write("https://example.test/\(pathSecret)/v1/status", category: "security")
        SwitchLog.write(bareToken, category: "security")
        _ = SwitchLog.readRecentEntries()
        let raw = try String(contentsOf: SwitchLog.fileURL, encoding: .utf8)
        XCTAssertFalse(raw.contains(basic))
        XCTAssertFalse(raw.contains(cookie))
        XCTAssertFalse(raw.contains(json))
        XCTAssertFalse(raw.contains(query))
        XCTAssertFalse(raw.contains("password-secret"))
        XCTAssertFalse(raw.contains(apiKey))
        XCTAssertFalse(raw.contains(negotiate))
        XCTAssertFalse(raw.contains(pathSecret))
        XCTAssertFalse(raw.contains(bareToken))
        XCTAssertTrue(raw.contains("status=401"))
    }


    func testDiagnosticJSONStringsAndHeadersAreSanitized() throws {
        try requireIsolatedDiagnosticDirectory()
        SwitchLog.write(#"{"error":"Authorization: Bearer abcDEF123456","status":401}"#, category: "security")
        SwitchLog.write(#"{"headers":{"X-Private-Session":"opaqueSECRET001"},"status":200}"#, category: "security")
        _ = SwitchLog.readRecentEntries()
        let raw = try String(contentsOf: SwitchLog.fileURL, encoding: .utf8)
        XCTAssertFalse(raw.contains("abcDEF123456"))
        XCTAssertFalse(raw.contains("opaqueSECRET001"))
        XCTAssertTrue(raw.contains("401"))
        XCTAssertTrue(raw.contains("200"))
        let destination = SwitchLog.directoryURL.appendingPathComponent("export.log")
        try SwitchLog.exportAll(to: destination)
        let exported = try String(contentsOf: destination, encoding: .utf8)
        XCTAssertFalse(exported.contains("abcDEF123456"))
        XCTAssertFalse(exported.contains("opaqueSECRET001"))
    }

    func testDiagnosticExportOmitsSensitiveMultilineRecordOnly() throws {
        try requireIsolatedDiagnosticDirectory()
        try FileManager.default.createDirectory(at: SwitchLog.directoryURL, withIntermediateDirectories: true)
        let legacyFormat = """
        [2026-10-12T12:01:00Z] [INFO] [general] {
          "credentials": {
            "thirdPartyKey": "sensitive_opaque_value_XYZ01234"
          },
          "status": 401
        }
        [2026-10-12T12:02:00Z] [INFO] [general] safe-marker status=200
        """
        try Data(legacyFormat.utf8).write(to: SwitchLog.fileURL)
        let destination = SwitchLog.directoryURL.appendingPathComponent("export.log")
        try SwitchLog.exportAll(to: destination)
        let exported = try String(contentsOf: destination, encoding: .utf8)
        XCTAssertFalse(exported.contains("sensitive_opaque_value_XYZ01234"))
        XCTAssertTrue(exported.contains("[structured-details-omitted]"))
        XCTAssertTrue(exported.contains("safe-marker status=200"))
        XCTAssertEqual(try String(contentsOf: SwitchLog.fileURL, encoding: .utf8), legacyFormat)
    }

    func testLegacyNestedTokenAndPasswordContainersAreOmitted() throws {
        try requireIsolatedDiagnosticDirectory()
        try FileManager.default.createDirectory(at: SwitchLog.directoryURL, withIntermediateDirectories: true)
        for key in ["access_token", "password"] {
            let source = """
            [2026-10-12T12:01:00Z] [INFO] [general] {
              "\(key)": {
                "nested": {"a": "secretABC123"},
                "b": "secretDEF456"
              },
              "status": 401
            }
            [2026-10-12T12:02:00Z] [INFO] [general] safe-marker status=200
            """
            try Data(source.utf8).write(to: SwitchLog.fileURL)
            let destination = SwitchLog.directoryURL.appendingPathComponent("export.log")
            try SwitchLog.exportAll(to: destination)
            let exported = try String(contentsOf: destination, encoding: .utf8)
            XCTAssertFalse(exported.contains("secretABC123"), key)
            XCTAssertFalse(exported.contains("secretDEF456"), key)
            XCTAssertTrue(exported.contains("[structured-details-omitted]"), key)
            XCTAssertTrue(exported.contains("safe-marker status=200"), key)
            XCTAssertEqual(try String(contentsOf: SwitchLog.fileURL, encoding: .utf8), source)
        }
    }

    private func requireIsolatedDiagnosticDirectory() throws {
        let directory = URL(fileURLWithPath: "/tmp/BalanceBarDiagnosticTests-\(UUID().uuidString)", isDirectory: true)
        SwitchLog.setTestingDirectory(directory)
        addTeardownBlock {
            SwitchLog.setTestingDirectory(nil)
            try? FileManager.default.removeItem(at: directory)
        }
    }
}
