import AppKit
import XCTest
@testable import BalanceBar

final class StatusItemControllerTests: XCTestCase {
    @MainActor
    func testNotificationReminderMenuReflectsEnabledAndPauseStates() throws {
        var oneHourCount = 0
        var todayCount = 0
        var resumeCount = 0
        var settingsCount = 0
        let controller = StatusItemController(
            actions: StatusItemController.Actions(
                manualRefresh: {}, openDashboard: {},
                openNotificationSettings: { settingsCount += 1 },
                pauseNotificationsForOneHour: { oneHourCount += 1 },
                pauseNotificationsUntilTodayEnds: { todayCount += 1 },
                resumeNotificationReminders: { resumeCount += 1 },
                openChatGPT: {}, openCCSwitch: {}, quit: {}, switchProvider: { _ in },
                openProviderWebsite: {}, openStatusLink: { _ in }, iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        func reminderItem() throws -> NSMenuItem {
            try XCTUnwrap(controller.menuItemsForTesting.first {
                $0.identifier?.rawValue == "notifications.parent"
            })
        }
        func itemTitles(_ item: NSMenuItem) -> [String] {
            item.submenu?.items.map { $0.isSeparatorItem ? "|" : $0.title } ?? []
        }
        func input(enabled: Bool, pauseTime: String? = nil,
                   mode: BalanceNotificationPauseMode? = nil) -> StatusItemController.MenuInput {
            makeMenuInput(notificationRemindersEnabled: enabled,
                          notificationPauseTime: pauseTime,
                          notificationPauseMode: mode)
        }

        controller.start(snapshot: .placeholder, refreshDate: nil,
                         menuInput: input(enabled: false), settings: makeSettings())
        let disabled = try reminderItem()
        XCTAssertEqual(disabled.title, tr(.keyStatusItemControllerQuotaReminders))
        XCTAssertEqual(itemTitles(disabled), [tr(.keyStatusItemControllerNotificationSettings)])

        controller.updateMenu(input: input(enabled: true))
        let active = try reminderItem()
        XCTAssertEqual(itemTitles(active), [
            tr(.keyStatusItemControllerPauseForOneHour),
            tr(.keyStatusItemControllerPauseUntilTodayEnds),
            "|",
            tr(.keyStatusItemControllerNotificationSettings)
        ])

        controller.updateMenu(input: input(enabled: true, pauseTime: "18:00", mode: .today))
        let paused = try reminderItem()
        XCTAssertEqual(paused.title, tr(.keyStatusItemControllerQuotaRemindersPaused, arguments: ["18:00"]))
        XCTAssertEqual(itemTitles(paused), [
            tr(.keyStatusItemControllerResumeNotificationReminders), "|",
            tr(.keyStatusItemControllerPauseForOneHour),
            tr(.keyStatusItemControllerPauseUntilTodayEnds), "|",
            tr(.keyStatusItemControllerNotificationSettings)
        ])
        XCTAssertEqual(paused.submenu?.items[3].state, .on)
        XCTAssertTrue(paused.submenu?.items.allSatisfy { $0.isSeparatorItem || $0.image == nil } == true)
        let resume = try XCTUnwrap(paused.submenu?.items.first)
        XCTAssertTrue(NSApp.sendAction(resume.action!, to: resume.target, from: resume))
        XCTAssertEqual(resumeCount, 1)

        controller.updateMenu(input: input(enabled: false, pauseTime: "18:00", mode: .today))
        let disabledWhilePaused = try reminderItem()
        XCTAssertEqual(disabledWhilePaused.title, tr(.keyStatusItemControllerQuotaReminders))
        XCTAssertEqual(itemTitles(disabledWhilePaused), [tr(.keyStatusItemControllerNotificationSettings)])

        let topLevel = controller.menuItemsForTesting
        let index = try XCTUnwrap(topLevel.firstIndex { $0.identifier?.rawValue == "notifications.parent" })
        XCTAssertTrue(topLevel[index - 1].isSeparatorItem)
        XCTAssertTrue(topLevel[index + 1].isSeparatorItem)
        XCTAssertEqual(oneHourCount, 0)
        XCTAssertEqual(todayCount, 0)
        XCTAssertEqual(settingsCount, 0)
    }

    @MainActor
    func testClaudeLoginPromptUpdatesItsDetailWhenAutoRefreshNeedsRelogin() throws {
        var copied: String?
        let controller = makeController(copyText: { copied = $0 })
        defer { controller.teardown() }
        func input(_ needsRelogin: Bool) -> StatusItemController.MenuInput {
            .init(choices: [], quickSwitchSummaries: [:], activeClient: .claude, openAIAccount: nil,
                  statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
                  showOpenCCSwitchMenu: false, showStatusMenu: false, claudeLoginPrompt: .staleData,
                  claudeLoginPromptNeedsRelogin: needsRelogin)
        }
        func row() throws -> ModPromptRowView {
            try XCTUnwrap(controller.menuItemsForTesting.compactMap { $0.view as? ModPromptRowView }
                .first { $0.identifier?.rawValue == "menu.claudeLoginPrompt" })
        }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input(false), settings: makeSettings())
        XCTAssertEqual(try row().whyText, tr(.keyClaudeLoginPromptAction))
        controller.updateMenu(input: input(true))
        let relogin = try row()
        XCTAssertEqual(relogin.mainText, tr(.keyClaudeLoginPromptTitle))
        XCTAssertEqual(relogin.whyText, tr(.keyClaudeLoginPromptActionRelogin))
        relogin.onClick()
        XCTAssertEqual(relogin.whyText, tr(.keyClaudeLoginPromptCopiedDetailRelogin))
        XCTAssertEqual(copied, "claude")
    }

    func testRechargeTooltipIncludesElapsedHoursAndMinutes() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .english
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-16T03:23:00Z"))
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let text = StatusItemController.balanceRechargeTooltipText(startDate: start,
            now: start.addingTimeInterval(6 * 3600 + 12 * 60), timeZone: zone, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(text.hasPrefix("10/16 03:23 · "))
        XCTAssertTrue(text.contains("6 hours"))
        XCTAssertTrue(text.contains("12 minutes"))
        XCTAssertTrue(text.hasSuffix(" ago"))
        let future = StatusItemController.balanceRechargeTooltipText(startDate: start,
            now: start.addingTimeInterval(-60), timeZone: zone, locale: Locale(identifier: "en_US"))
        XCTAssertFalse(future.contains("-"))
    }

    func testRechargeTooltipCollapsesElapsedDaysIntoDayUnits() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .english
        let start = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-10-16T03:23:00Z"))
        let zone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let text = StatusItemController.balanceRechargeTooltipText(startDate: start,
            now: start.addingTimeInterval(170 * 3600 + 3 * 60), timeZone: zone, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(text.hasPrefix("10/16 03:23 · "), text)
        XCTAssertTrue(text.contains("7 days"), text)
        XCTAssertFalse(text.contains("hour"), text)
        XCTAssertFalse(text.contains("minute"), text)
        XCTAssertTrue(text.hasSuffix(" ago"), text)
        let exactDay = StatusItemController.balanceRechargeTooltipText(startDate: start,
            now: start.addingTimeInterval(24 * 3600), timeZone: zone, locale: Locale(identifier: "en_US"))
        XCTAssertTrue(exactDay.contains("1 day"), exactDay)
        XCTAssertFalse(exactDay.contains("hour"), exactDay)
    }

    /// The status item button must carry an image at all times (see
    /// `StatusItemController.placeholderButtonImage`), and that image must
    /// stay empty so it renders no pixels and does not affect item layout.
    func testPlaceholderButtonImageIsEmptySoItRendersNoPixels() {
        let image = StatusItemController.placeholderButtonImage
        XCTAssertEqual(image.size, .zero)
        XCTAssertTrue(image.representations.isEmpty)
        XCTAssertNil(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
    }

    @MainActor
    func testHealthyClaudePaceMarkersDoNotEmitDiagnostics() throws {
        let controller = makeController()
        defer { controller.teardown() }
        var diagnostics: [String] = []
        controller.quotaPaceDiagnosticSinkForTesting = { diagnostics.append($0) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        controller.quotaPaceNowForTesting = now
        let fiveHour = OfficialQuotaWindow(kind: .fiveHour, remaining: 62, label: "5h", daysText: "5h",
            reset: nil, durationSeconds: 5 * 3600, resetAt: now.addingTimeInterval(37 * 60))
        let sevenDay = OfficialQuotaWindow(kind: .sevenDay, remaining: 45, label: "7d", daysText: "7d",
            reset: nil, durationSeconds: 7 * 24 * 3600, resetAt: now.addingTimeInterval(92 * 3600))
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .claude,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "claude-official")
        controller.start(snapshot: .official("Claude Official", 62, "5h", nil, now, windows: [fiveHour]),
            refreshDate: now, menuInput: input, settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        XCTAssertEqual(host.paceViews.count, 1)
        controller.update(snapshot: .official("Claude Official", 62, "5h", nil, now, windows: [fiveHour, sevenDay]),
            refreshDate: now, menuInput: input, settings: makeSettings())
        XCTAssertEqual(host.paceViews.count, 2)
        let newlyAdded = try XCTUnwrap(host.paceViews.first { $0.quotaWindow.kind == .sevenDay })
        XCTAssertTrue(newlyAdded.hasEmptyPaceMarkerFrame, "Regression setup requires verification before first layout")
        XCTAssertTrue(diagnostics.isEmpty, "Zero frame before first layout must not emit a diagnostic")
        host.layoutSubtreeIfNeeded()
        for window in [fiveHour, sevenDay] {
            let view = try XCTUnwrap(host.paceViews.first { $0.quotaWindow.kind == window.kind })
            let expected = try XCTUnwrap(OfficialQuotaUsagePace.make(for: window, now: now))
            XCTAssertEqual(view.pace, expected)
            XCTAssertFalse(view.isPaceMarkerMissing)
        }
        XCTAssertTrue(diagnostics.isEmpty, "\(diagnostics)")
    }

    @MainActor
    func testSuspendedNewPaceViewReportsEmptyFrameOnRefresh() throws {
        let controller = makeController()
        defer { controller.teardown() }
        var diagnostics: [String] = []
        controller.quotaPaceDiagnosticSinkForTesting = { diagnostics.append($0) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        controller.quotaPaceNowForTesting = now
        let fiveHour = OfficialQuotaWindow(kind: .fiveHour, remaining: 62, label: "5h", daysText: "5h",
            reset: nil, durationSeconds: 5 * 3600, resetAt: now.addingTimeInterval(37 * 60))
        let sevenDay = OfficialQuotaWindow(kind: .sevenDay, remaining: 45, label: "7d", daysText: "7d",
            reset: nil, durationSeconds: 7 * 24 * 3600, resetAt: now.addingTimeInterval(92 * 3600))
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .claude,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "claude-official")
        controller.start(snapshot: .official("Claude Official", 62, "5h", nil, now, windows: [fiveHour]),
            refreshDate: now, menuInput: input, settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        controller.update(snapshot: .official("Claude Official", 62, "5h", nil, now, windows: [fiveHour, sevenDay]),
            refreshDate: now, menuInput: input, settings: makeSettings())
        let newlyAdded = try XCTUnwrap(host.paceViews.first { $0.quotaWindow.kind == .sevenDay })
        XCTAssertTrue(newlyAdded.hasEmptyPaceMarkerFrame)
        newlyAdded.stopMenuInteractionPreservingVisuals()
        XCTAssertTrue(newlyAdded.isPaceMarkerSuspended)
        XCTAssertTrue(diagnostics.isEmpty)

        try XCTUnwrap(controller.quotaPaceTimerForTesting).fire()

        XCTAssertEqual(diagnostics.count, 1, "A suspended empty-frame view must report on refresh")
        let diagnostic = try XCTUnwrap(diagnostics.first)
        XCTAssertTrue(diagnostic.contains("pace=true; marker_hidden=false"))
        XCTAssertTrue(diagnostic.contains("suspended=true"))
        XCTAssertTrue(diagnostic.contains("marker_frame="))
    }

    func testQuotaPaceSnapshotAccountMatchesByNormalizedEmail() {
        let first = OpenAIAccountPresentation(email: "a@example.invalid")
        let firstWithPlan = OpenAIAccountPresentation(email: " A@example.invalid ", subscription: .claudePro)
        let second = OpenAIAccountPresentation(email: "b@example.invalid")
        let unavailable = OpenAIAccountPresentation(email: nil, unavailableReason: .claudeLoginRequired)
        let cases: [(key: String?, recorded: OpenAIAccountPresentation?, current: OpenAIAccountPresentation?,
                     expected: Bool)] = [
            (" A@example.invalid\n", unavailable, firstWithPlan, true),
            ("a@example.invalid", first, second, false),
            ("a@example.invalid", second, second, false),
            (nil, first, firstWithPlan, true),
            (nil, first, second, false),
            (nil, unavailable, first, false),
            (nil, first, unavailable, false),
            (nil, unavailable, .init(email: nil, unavailableReason: .claudeCredentialsUnreadable), true),
            (nil, nil, nil, true)
        ]

        for (index, testCase) in cases.enumerated() {
            XCTAssertEqual(StatusItemController.quotaPaceSnapshotBelongsToCurrentAccount(
                snapshotAccountKey: testCase.key, recordedAccount: testCase.recorded, currentAccount: testCase.current),
                testCase.expected, "Case \(index)")
        }
    }

    @MainActor
    func testClaudePaceMarkersSurviveAccountDetailsFillingInWithoutNewSnapshot() throws {
        let controller = makeController()
        defer { controller.teardown() }
        var diagnostics: [String] = []
        controller.quotaPaceDiagnosticSinkForTesting = { diagnostics.append($0) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        controller.quotaPaceNowForTesting = now
        let fiveHour = OfficialQuotaWindow(kind: .fiveHour, remaining: 62, label: "5h", daysText: "5h",
            reset: nil, durationSeconds: 5 * 3600, resetAt: now.addingTimeInterval(37 * 60))
        let sevenDay = OfficialQuotaWindow(kind: .sevenDay, remaining: 45, label: "7d", daysText: "7d",
            reset: nil, durationSeconds: 7 * 24 * 3600, resetAt: now.addingTimeInterval(92 * 3600))
        let snapshot = Snapshot.official("Claude Official", 62, "5h", nil, now, windows: [fiveHour, sevenDay],
            quotaPredictionAccountKey: "a@example.invalid")
        func input(_ account: OpenAIAccountPresentation) -> StatusItemController.MenuInput {
            .init(choices: [], quickSwitchSummaries: [:], activeClient: .claude, openAIAccount: account,
                statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
                showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "claude-official")
        }
        controller.start(snapshot: snapshot, refreshDate: now, menuInput: input(.init(email: nil)),
            settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        XCTAssertEqual(host.paceViews.count, 2)
        XCTAssertTrue(host.paceViews.allSatisfy { $0.pace != nil && !$0.isPaceMarkerHidden })

        controller.updateMenu(input: input(.init(email: "a@example.invalid", subscription: .claudePro)))

        XCTAssertEqual(host.paceViews.count, 2)
        for view in host.paceViews {
            XCTAssertNotNil(view.pace, "\(view.quotaWindow.kind)")
            XCTAssertFalse(view.isPaceMarkerHidden, "\(view.quotaWindow.kind)")
        }
        XCTAssertTrue(diagnostics.isEmpty, "\(diagnostics)")
    }

    @MainActor
    func testPaceAccountSwitchAndTeardownStopTimerAndInvalidateOldMarker() throws {
        let controller = makeController()
        defer { controller.teardown() }
        var diagnostics: [String] = []
        controller.quotaPaceDiagnosticSinkForTesting = { diagnostics.append($0) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        controller.quotaPaceNowForTesting = now
        let quota = OfficialQuotaWindow(kind: .fiveHour, remaining: 50, label: "5h", daysText: "5h",
            reset: nil, durationSeconds: 18_000, resetAt: now.addingTimeInterval(9_000))
        let snapshot = Snapshot.official("OpenAI Official", 50, "5h", nil, now, windows: [quota])
        func input(_ email: String) -> StatusItemController.MenuInput {
            StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
                openAIAccount: OpenAIAccountPresentation(email: email), statusLinks: [],
                showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false,
                showStatusMenu: false)
        }
        controller.start(snapshot: snapshot, refreshDate: now, menuInput: input("first@example.invalid"), settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        let pace = try XCTUnwrap(host.paceViews.first)
        let timer = try XCTUnwrap(controller.quotaPaceTimerForTesting)
        XCTAssertTrue(diagnostics.isEmpty, "\(diagnostics)")
        controller.updateMenu(input: input("second@example.invalid"))
        XCTAssertNil(pace.pace)
        XCTAssertFalse(pace.isTooltipVisible)
        XCTAssertNil(controller.quotaPaceTimerForTesting)
        XCTAssertFalse(timer.isValid)
        XCTAssertEqual(diagnostics.count, 1)
        let diagnostic = try XCTUnwrap(diagnostics.first)
        XCTAssertTrue(diagnostic.hasPrefix("quota pace marker missing;"))
        XCTAssertTrue(diagnostic.contains("branch=invalidate; reason=identity_mismatch"))
        XCTAssertTrue(diagnostic.contains("snapshot_account_eq=false"))
        XCTAssertTrue(diagnostic.contains("pace=false; marker_hidden=true"))
        XCTAssertFalse(diagnostic.contains("example.invalid"))
        controller.teardown()
        XCTAssertFalse(pace.isMenuTracking)
    }

    @MainActor
    func testPaceAccountSwitchInvalidatesMarkerWhenSnapshotHasAccountKey() throws {
        let controller = makeController()
        defer { controller.teardown() }
        var diagnostics: [String] = []
        controller.quotaPaceDiagnosticSinkForTesting = { diagnostics.append($0) }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        controller.quotaPaceNowForTesting = now
        let quota = OfficialQuotaWindow(kind: .fiveHour, remaining: 50, label: "5h", daysText: "5h",
            reset: nil, durationSeconds: 18_000, resetAt: now.addingTimeInterval(9_000))
        let snapshot = Snapshot.official("Claude Official", 50, "5h", nil, now, windows: [quota],
            quotaPredictionAccountKey: "a@example.invalid")
        func input(_ email: String, subscription: OpenAISubscriptionTier? = nil) -> StatusItemController.MenuInput {
            .init(choices: [], quickSwitchSummaries: [:], activeClient: .claude,
                openAIAccount: .init(email: email, subscription: subscription), statusLinks: [],
                showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false,
                showStatusMenu: false, directProviderID: "claude-official")
        }
        controller.start(snapshot: snapshot, refreshDate: now, menuInput: input("a@example.invalid"),
            settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        let view = try XCTUnwrap(host.paceViews.first)
        XCTAssertNotNil(view.pace)
        XCTAssertFalse(view.isPaceMarkerHidden)
        XCTAssertTrue(diagnostics.isEmpty)

        controller.updateMenu(input: input("b@example.invalid", subscription: .claudePro))

        XCTAssertNil(view.pace)
        XCTAssertTrue(view.isPaceMarkerHidden)
        XCTAssertNil(controller.quotaPaceTimerForTesting)
        XCTAssertEqual(diagnostics.count, 1)
        let diagnostic = try XCTUnwrap(diagnostics.first)
        XCTAssertTrue(diagnostic.contains("reason=identity_mismatch"))
        XCTAssertTrue(diagnostic.contains("snapshot_account_eq=false"))
        XCTAssertTrue(diagnostic.contains("snapshot_key_present=true; snapshot_key_eq_current=false"))
        XCTAssertTrue(diagnostic.contains("recorded_email_eq_current=false"))
        XCTAssertTrue(diagnostic.contains("recorded_subscription_eq_current=false"))
        XCTAssertTrue(diagnostic.contains("recorded_reason_eq_current=true"))
        XCTAssertFalse(diagnostic.contains("example.invalid"))
    }

    @MainActor
    func testClosedRebuildPreparesNewMenuWhileOutgoingWindowRemainsVisible() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: makeMenuInput(), settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil); host.finishMenuDismissal() }
        controller.update(snapshot: .official("OpenAI Official", 50, "5h", nil, Date()), refreshDate: nil,
            menuInput: makeMenuInput(), settings: makeSettings())
        let outgoingMenu = controller.statusMenuForTesting
        let outgoingItems = outgoingMenu.items.map(ObjectIdentifier.init)
        let rebuilds = controller.statusMenuRebuildCountForTesting
        controller.menuDidClose(outgoingMenu)
        let preparedMenu = controller.statusMenuForTesting
        XCTAssertFalse(preparedMenu === outgoingMenu)
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds + 1)
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting)
        XCTAssertEqual(outgoingMenu.items.map(ObjectIdentifier.init), outgoingItems,
            "preparing the next presentation leaves the outgoing menu structure untouched")
        func run(_ seconds: TimeInterval) {
            let deadline = Date().addingTimeInterval(seconds)
            while Date() < deadline { RunLoop.main.run(mode: .default, before: deadline) }
        }
        // The outgoing window remains visible, but the next menu is already
        // independently prepared and usable.
        run(2.5)
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds + 1)
        XCTAssertTrue(host.isMenuDismissing)
        window.orderOut(nil)
        controller.menuWillOpen(preparedMenu)
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting)
        controller.menuDidClose(preparedMenu)
    }

    @MainActor
    func testClosingMenuKeepsAllItemsUntilNextOpenAndDefersLateUpdates() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: makeMenuInput(), settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil); host.finishMenuDismissal() }
        // Identical updates are skipped, so use a real snapshot change.
        controller.update(snapshot: .official("OpenAI Official", 50, "5h", nil, Date()), refreshDate: nil,
            menuInput: makeMenuInput(), settings: makeSettings())
        XCTAssertTrue(controller.statusMenuNeedsRebuildForTesting)
        let items = controller.menuItemsForTesting.map(ObjectIdentifier.init)
        let rebuilds = controller.statusMenuRebuildCountForTesting
        let outgoingMenu = controller.statusMenuForTesting
        controller.menuDidClose(outgoingMenu)
        let nextMenu = controller.statusMenuForTesting
        XCTAssertFalse(nextMenu === outgoingMenu)
        let deadline = Date().addingTimeInterval(0.05)
        while Date() < deadline { RunLoop.main.run(mode: .default, before: deadline) }
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds + 1)
        XCTAssertEqual(outgoingMenu.items.map(ObjectIdentifier.init), items,
            "preparing the next menu must not remove outgoing native menu items")
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting)
        XCTAssertTrue(host.isMenuDismissing)
        controller.updateMenu(input: makeMenuInput())
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds + 1)
        XCTAssertEqual(outgoingMenu.items.map(ObjectIdentifier.init), items)
        controller.menuWillOpen(nextMenu)
        let nextHost = try XCTUnwrap(nextMenu.items.first?.view as? MenuHoverLinkHostView)
        XCTAssertFalse(nextHost.isMenuDismissing)
        XCTAssertTrue(host.isMenuDismissing, "the old tree remains frozen during its visual dismissal")
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting)
        controller.menuDidClose(nextMenu)
    }

    @MainActor
    func testWindowDetachesBeforeDelegateCloseSuspendsEveryCleanupPath() throws {
        var lines: [String] = []
        MenuDismissalTrace.sinkForTesting = { lines.append($0) }
        defer { MenuDismissalTrace.sinkForTesting = nil }
        let controller = makeController()
        defer { controller.teardown() }
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        controller.quotaPaceNowForTesting = now
        let windows = [OfficialQuotaWindow(kind: .fiveHour, remaining: 40, label: "5h", daysText: "5h",
                reset: nil, durationSeconds: 18_000, resetAt: now.addingTimeInterval(9_000)),
            OfficialQuotaWindow(kind: .sevenDay, remaining: 40, label: "7d", daysText: "7d",
                reset: nil, durationSeconds: 604_800, resetAt: now.addingTimeInterval(302_400))]
        controller.start(snapshot: .official("OpenAI Official", 40, "quota", nil, now, windows: windows),
            refreshDate: now, menuInput: makeMenuInput(), settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil); host.finishMenuDismissal() }
        host.layoutSubtreeIfNeeded()
        let pace = try XCTUnwrap(host.paceViews.first)
        pace.updateHover(at: NSPoint(x: pace.markerCenterX, y: 9))
        host.sectionFocus.pendingTimerForTesting?.fire() // Focus only; no real Popover is presented.
        let other = try XCTUnwrap(host.sectionFocus.sections[.sevenDay])
        other.focusReduceMotionForTesting = false
        other.focusReduceTransparencyForTesting = false
        other.setFocusState(.receded, animated: false)
        other.setFocusState(.normal, animated: true)
        let completion = try XCTUnwrap(other.focusRestoreCompletionForTesting)
        let items = controller.menuItemsForTesting.map(ObjectIdentifier.init)
        let start = lines.count
        window.contentView = nil // Actual AppKit parent/child callbacks, before menuDidClose.
        XCTAssertNil(host.window)
        XCTAssertTrue(window.isVisible)
        XCTAssertTrue(host.isMenuDismissing)
        XCTAssertTrue(host.outgoingMenuWindow === window)
        XCTAssertTrue(other.isFocusSuspended)
        XCTAssertFalse(other.contentFilters.isEmpty)
        let frozenAlpha = other.alphaValue
        XCTAssertNil(host.sectionFocus.pendingTimerForTesting)
        XCTAssertFalse(pace.isMenuTracking)
        completion()
        host.sectionFocus.reset()
        host.sectionFocus.refreshAccessibility()
        host.clearPaceHover()
        host.setPaceMenuTracking(false)
        host.setPaceMenuTracking(true)
        pace.clearInteraction()
        pace.setMenuTracking(false)
        pace.invalidatePresentation()
        pace.removeFromSuperview()
        other.removeFromSuperview()
        other.setFocusState(.normal, animated: false)
        XCTAssertEqual(other.alphaValue, frozenAlpha)
        XCTAssertFalse(other.contentFilters.isEmpty)
        controller.update(snapshot: .official("OpenAI Official", 40, "quota", nil, now, windows: windows),
            refreshDate: now, menuInput: makeMenuInput(), settings: makeSettings())
        controller.menuDidClose(controller.statusMenuForTesting)
        host.finishMenuDismissal()
        XCTAssertTrue(host.isMenuDismissing, "Host.window=nil must not imply the outgoing menu window is hidden")
        XCTAssertEqual(controller.menuItemsForTesting.map(ObjectIdentifier.init), items)
        let exitLines = Array(lines[start...])
        let beginRemoval = try XCTUnwrap(exitLines.firstIndex {
            $0.contains("event=view.removeFromSuperview;") || $0.contains("event=view.willMoveToWindow;")
        })
        let detached = try XCTUnwrap(exitLines.firstIndex { $0.contains("event=view.didMoveToWindow;") })
        let suspend = try XCTUnwrap(exitLines.firstIndex { $0.contains("event=focus.suspend;") })
        let closed = try XCTUnwrap(exitLines.firstIndex { $0.contains("event=menu.didClose;") })
        XCTAssertLessThan(beginRemoval, suspend)
        XCTAssertLessThan(suspend, detached)
        XCTAssertLessThan(detached, closed)
        XCTAssertFalse(exitLines.contains { $0.contains("event=focus.reset;") || $0.contains("event=filter.remove;") })
        window.orderOut(nil)
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: window)
        host.finishMenuDismissal()
        XCTAssertFalse(host.isMenuDismissing)
        XCTAssertFalse(other.isFocusSuspended)
        XCTAssertTrue(other.contentFilters.isEmpty)
        XCTAssertEqual(other.alphaValue, 1)
        XCTAssertEqual(pace.markerLayerForTesting.bodyLayer.bounds.size, PaceTickLayer.restSize)
        controller.menuWillOpen(controller.statusMenuForTesting)
        let reopened = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        XCTAssertEqual(reopened.paceViews.count, 2)
        XCTAssertTrue(reopened.paceViews.allSatisfy { $0.isMenuTracking })
        controller.menuDidClose(controller.statusMenuForTesting)
    }

    @MainActor
    func testRightClickOpenAgentOpensCurrentAgentWithoutOpeningCCSwitch() {
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openAgent)
        )
        XCTAssertEqual(controller.rightClickActionForTesting, .openAgent)
        controller.handleConfiguredRightClickForTesting()
        XCTAssertEqual(agentOpens, 1)
        XCTAssertEqual(ccSwitchOpens, 0)
    }

    @MainActor
    func testRightClickOpenCCSwitchOpensCCSwitchWithoutOpeningAgent() {
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openCCSwitch)
        )
        controller.handleConfiguredRightClickForTesting()
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 1)
    }

    @MainActor
    func testRightClickMatchLeftClickDoesNotOpenAgentOrCCSwitch() {
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .matchLeftClick)
        )
        controller.handleConfiguredRightClickForTesting()
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)
    }

    @MainActor
    func testRightClickOpenMainWindowOpensDashboardWithoutOpeningAgentOrCCSwitch() {
        var dashboardOpens = 0
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openDashboard: { dashboardOpens += 1 },
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openMainWindow)
        )
        controller.handleConfiguredRightClickForTesting()
        XCTAssertEqual(dashboardOpens, 1)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)
    }

    @MainActor
    func testRightClickOpenMainWindowHighlightsOnMouseDownAndOpensOnMouseUp() {
        var dashboardOpens = 0
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openDashboard: { dashboardOpens += 1 },
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openMainWindow)
        )
        controller.handleStatusItemRightMouseDownForTesting()
        XCTAssertTrue(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertEqual(dashboardOpens, 0)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)

        controller.handleStatusItemRightMouseUpForTesting()
        XCTAssertFalse(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(dashboardOpens, 1)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)
    }

    @MainActor
    func testRightClickOpenMainWindowDetachesStatusMenuUntilMouseUp() {
        var dashboardOpens = 0
        let controller = makeController(openDashboard: { dashboardOpens += 1 })
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openMainWindow)
        )
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)

        controller.handleStatusItemRightMouseDownForTesting()
        XCTAssertFalse(controller.isStatusMenuBoundForTesting)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertEqual(dashboardOpens, 0)

        controller.handleStatusItemRightMouseUpForTesting()
        XCTAssertEqual(dashboardOpens, 1)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)
    }

    @MainActor
    func testRapidRightClickOpenMainWindowDoesNotPresentTheStatusMenu() {
        var dashboardOpens = 0
        let controller = makeController(openDashboard: { dashboardOpens += 1 })
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openMainWindow)
        )
        for _ in 0..<3 {
            controller.handleStatusItemRightMouseDownForTesting()
            XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
            controller.handleStatusItemRightMouseUpForTesting()
        }
        XCTAssertEqual(dashboardOpens, 3)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)
    }

    @MainActor
    func testRightClickMatchLeftClickPresentsTheStatusItemMenuOnMouseDown() {
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .matchLeftClick)
        )
        controller.handleStatusItemRightMouseDownForTesting()
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 1)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)
    }

    @MainActor
    func testRightClickOpenAgentHighlightsOnMouseDownAndOpensOnMouseUp() {
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openAgent)
        )
        controller.handleStatusItemRightMouseDownForTesting()
        XCTAssertTrue(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)

        controller.handleStatusItemRightMouseUpForTesting()
        XCTAssertFalse(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(agentOpens, 1)
        XCTAssertEqual(ccSwitchOpens, 0)
    }

    @MainActor
    func testRightClickOpenCCSwitchHighlightsOnMouseDownAndOpensOnMouseUp() {
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openCCSwitch)
        )
        controller.handleStatusItemRightMouseDownForTesting()
        XCTAssertTrue(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)

        controller.handleStatusItemRightMouseUpForTesting()
        XCTAssertFalse(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 1)
    }

    @MainActor
    func testReversedClicksOpenConfiguredActionOnLeftAndMenuOnRight() {
        var dashboardOpens = 0
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openDashboard: { dashboardOpens += 1 },
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(
                rightClickAction: .openMainWindow,
                reverseMouseButtons: true
            )
        )
        XCTAssertTrue(controller.areMouseButtonsReversedForTesting)

        controller.handleStatusItemLeftMouseDownForTesting()
        XCTAssertTrue(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertEqual(dashboardOpens, 0)

        controller.handleStatusItemLeftMouseUpForTesting()
        XCTAssertFalse(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(dashboardOpens, 1)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)

        controller.handleStatusItemRightMouseDownForTesting()
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 1)
        XCTAssertEqual(dashboardOpens, 1)
        controller.handleStatusItemRightMouseUpForTesting()
        XCTAssertEqual(dashboardOpens, 1)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)
    }

    @MainActor
    func testReversedExternalActionsUseLeftClickForAgentAndCCSwitch() {
        for action in [MenuBarRightClickAction.openAgent, .openCCSwitch] {
            do {
                var agentOpens = 0
                var ccSwitchOpens = 0
                let controller = makeController(
                    openChatGPT: { agentOpens += 1 },
                    openCCSwitch: { ccSwitchOpens += 1 }
                )
                defer { controller.teardown() }

                controller.start(
                    snapshot: .placeholder,
                    refreshDate: nil,
                    menuInput: makeMenuInput(),
                    settings: makeSettings(rightClickAction: action, reverseMouseButtons: true)
                )
                controller.handleStatusItemLeftMouseDownForTesting()
                controller.handleStatusItemLeftMouseUpForTesting()

                XCTAssertEqual(agentOpens, action == .openAgent ? 1 : 0)
                XCTAssertEqual(ccSwitchOpens, action == .openCCSwitch ? 1 : 0)
            }
        }
    }

    @MainActor
    func testMenuCloseClearsRewrittenClickBeforeNextReversedAction() {
        var agentOpens = 0
        let controller = makeController(openChatGPT: { agentOpens += 1 })
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openAgent, reverseMouseButtons: true)
        )
        XCTAssertEqual(
            controller.handleStatusItemEventForTesting(makeMouseEvent(.rightMouseDown))?.type,
            .leftMouseDown
        )
        controller.menuDidClose(controller.statusMenuForTesting)

        XCTAssertNil(controller.handleStatusItemEventForTesting(makeMouseEvent(.leftMouseDown)))
        XCTAssertNil(controller.handleStatusItemEventForTesting(makeMouseEvent(.leftMouseUp)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(agentOpens, 1)
    }

    @MainActor
    func testChangingClickSettingsClearsPendingRewrittenClick() {
        var ccSwitchOpens = 0
        let controller = makeController(openCCSwitch: { ccSwitchOpens += 1 })
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openAgent, reverseMouseButtons: true)
        )
        XCTAssertEqual(
            controller.handleStatusItemEventForTesting(makeMouseEvent(.rightMouseDown))?.type,
            .leftMouseDown
        )

        controller.update(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openCCSwitch)
        )
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)
        XCTAssertNil(controller.handleStatusItemEventForTesting(makeMouseEvent(.rightMouseDown)))
        XCTAssertNil(controller.handleStatusItemEventForTesting(makeMouseEvent(.rightMouseUp)))
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertEqual(ccSwitchOpens, 1)
    }

    @MainActor
    func testChangingClickSettingsInvalidatesQueuedRightMouseDown() {
        let controller = makeController()
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openAgent)
        )
        XCTAssertNil(controller.handleStatusItemEventForTesting(makeMouseEvent(.rightMouseDown)))

        controller.update(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openCCSwitch)
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)
    }

    @MainActor
    func testChangingReversedClickSettingsInvalidatesQueuedLeftMouseDown() {
        let controller = makeController()
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openAgent, reverseMouseButtons: true)
        )
        XCTAssertNil(controller.handleStatusItemEventForTesting(makeMouseEvent(.leftMouseDown)))

        controller.update(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openCCSwitch, reverseMouseButtons: true)
        )
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)
    }

    @MainActor
    func testReverseIsIgnoredWhenRightClickMatchesLeftClick() {
        var dashboardOpens = 0
        let controller = makeController(
            openDashboard: { dashboardOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(
                rightClickAction: .matchLeftClick,
                reverseMouseButtons: true
            )
        )
        XCTAssertTrue(controller.reverseMouseButtonsForTesting)
        XCTAssertFalse(controller.areMouseButtonsReversedForTesting)

        controller.handleStatusItemLeftMouseDownForTesting()
        XCTAssertFalse(controller.statusItemButtonIsHighlightedForTesting)
        controller.handleStatusItemLeftMouseUpForTesting()
        XCTAssertEqual(dashboardOpens, 0)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)

        controller.handleStatusItemRightMouseDownForTesting()
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 1)
        XCTAssertEqual(dashboardOpens, 0)
    }

    @MainActor
    func testReversedRightClickIsRewrittenToANativeLeftClick() {
        let controller = makeController()
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(
                rightClickAction: .openMainWindow,
                reverseMouseButtons: true
            )
        )
        let down = makeMouseEvent(.rightMouseDown)
        let rewrittenDown = controller.rewriteReversedRightClickEventForTesting(down)
        XCTAssertEqual(rewrittenDown?.type, .leftMouseDown)

        let up = makeMouseEvent(.rightMouseUp)
        let rewrittenUp = controller.rewriteReversedRightClickEventForTesting(up)
        XCTAssertEqual(rewrittenUp?.type, .leftMouseUp)
    }

    @MainActor
    func testRightClickIsNotRewrittenWhenReverseIsOff() {
        let controller = makeController()
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openMainWindow)
        )
        XCTAssertNil(
            controller.rewriteReversedRightClickEventForTesting(
                makeMouseEvent(.rightMouseDown)
            )
        )
    }

    @MainActor
    func testControlClickOpenMainWindowHighlightsOnMouseDownAndOpensOnMouseUp() {
        var dashboardOpens = 0
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openDashboard: { dashboardOpens += 1 },
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openMainWindow)
        )
        controller.handleStatusItemControlClickMouseDownForTesting()
        XCTAssertTrue(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertEqual(dashboardOpens, 0)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)

        controller.handleStatusItemControlClickMouseUpForTesting()
        XCTAssertFalse(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(dashboardOpens, 1)
        XCTAssertEqual(agentOpens, 0)
        XCTAssertEqual(ccSwitchOpens, 0)
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)
    }

    @MainActor
    func testControlClickOpenMainWindowDetachesStatusMenuUntilMouseUp() {
        var dashboardOpens = 0
        let controller = makeController(openDashboard: { dashboardOpens += 1 })
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openMainWindow)
        )
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)

        controller.handleStatusItemControlClickMouseDownForTesting()
        XCTAssertFalse(controller.isStatusMenuBoundForTesting)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertEqual(dashboardOpens, 0)

        controller.handleStatusItemControlClickMouseUpForTesting()
        XCTAssertEqual(dashboardOpens, 1)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertTrue(controller.isStatusMenuBoundForTesting)
    }

    @MainActor
    func testControlClickOpenAgentHighlightsOnMouseDownAndOpensOnMouseUp() {
        var agentOpens = 0
        var ccSwitchOpens = 0
        let controller = makeController(
            openChatGPT: { agentOpens += 1 },
            openCCSwitch: { ccSwitchOpens += 1 }
        )
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openAgent)
        )
        controller.handleStatusItemControlClickMouseDownForTesting()
        XCTAssertTrue(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertEqual(agentOpens, 0)

        controller.handleStatusItemControlClickMouseUpForTesting()
        XCTAssertEqual(agentOpens, 1)
        XCTAssertEqual(ccSwitchOpens, 0)
    }

    @MainActor
    func testControlClickIsPassedThroughWhenRightClickMatchesLeftClick() {
        var dashboardOpens = 0
        let controller = makeController(openDashboard: { dashboardOpens += 1 })
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .matchLeftClick)
        )
        let down = makeMouseEvent(.leftMouseDown, modifiers: .control)
        XCTAssertTrue(controller.handleStatusItemEventForTesting(down) === down)
        controller.handleStatusItemControlClickMouseDownForTesting()
        XCTAssertFalse(controller.statusItemButtonIsHighlightedForTesting)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
        XCTAssertEqual(dashboardOpens, 0)
    }

    @MainActor
    func testControlClickIsPassedThroughWhenButtonsAreReversed() {
        var dashboardOpens = 0
        let controller = makeController(openDashboard: { dashboardOpens += 1 })
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(
                rightClickAction: .openMainWindow,
                reverseMouseButtons: true
            )
        )
        let down = makeMouseEvent(.leftMouseDown, modifiers: .control)
        XCTAssertTrue(controller.handleStatusItemEventForTesting(down) === down)
        controller.handleStatusItemControlClickMouseDownForTesting()
        XCTAssertEqual(dashboardOpens, 0)
        XCTAssertEqual(controller.rightClickMenuPresentationCountForTesting, 0)
    }

    @MainActor
    func testControlClickCustomActionSwallowsTheLeftClickEvent() {
        var dashboardOpens = 0
        let controller = makeController(openDashboard: { dashboardOpens += 1 })
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings(rightClickAction: .openMainWindow)
        )
        let down = makeMouseEvent(.leftMouseDown, modifiers: .control)
        XCTAssertNil(controller.handleStatusItemEventForTesting(down))
        XCTAssertFalse(controller.isStatusMenuBoundForTesting)
        XCTAssertEqual(dashboardOpens, 0)

        let plainLeft = makeMouseEvent(.leftMouseDown)
        XCTAssertTrue(controller.handleStatusItemEventForTesting(plainLeft) === plainLeft)

        let up = makeMouseEvent(.leftMouseUp, modifiers: .control)
        XCTAssertNil(controller.handleStatusItemEventForTesting(up))
    }

    @MainActor
    func testSetAnimationFrameRateClampsAndTakesEffectImmediately() {
        let controller = makeController()
        defer { controller.teardown() }

        XCTAssertEqual(controller.animationFrameRateForTesting, 24)
        controller.setAnimationFrameRate(10)
        XCTAssertEqual(controller.animationFrameRateForTesting, 10)
        controller.setAnimationFrameRate(61)
        XCTAssertEqual(controller.animationFrameRateForTesting, 30)
        controller.setAnimationFrameRate(31)
        XCTAssertEqual(controller.animationFrameRateForTesting, 30)
        controller.setAnimationFrameRate(5)
        XCTAssertEqual(controller.animationFrameRateForTesting, 6)
    }

    @MainActor
    func testClientSwitchLayoutsOnceAndAppliesDeferredRebuildWhileClosed() {
        let controller = makeController()
        defer { controller.teardown() }

        let grokSnapshot = Snapshot.balance(
            "Grok Provider",
            12.34,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        let claudeSnapshot = Snapshot.balance(
            "Claude Provider",
            56.78,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_100)
        )
        let grokInput = makeMenuInput(activeClient: .grok, showQuickSwitchMenu: false)
        let claudeInput = makeMenuInput(activeClient: .claude, showQuickSwitchMenu: true)
        let settings = makeSettings()
        let grokIcon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.15,
            green: 0.15,
            blue: 0.15
        )
        let claudeIcon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.85,
            green: 0.45,
            blue: 0.15
        )
        grokIcon.isTemplate = true
        claudeIcon.isTemplate = true

        controller.start(
            snapshot: grokSnapshot,
            refreshDate: grokSnapshot.date,
            menuInput: grokInput,
            settings: settings
        )
        controller.setGrokIconForTesting(grokIcon)
        controller.setClaudeAnimationAssetsForTesting(
            staticImage: claudeIcon,
            spriteImage: claudeIcon
        )
        controller.updateActivity(
            activeClient: .grok,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            grokTaskRunning: false,
            animationEnabled: true
        )

        XCTAssertEqual(controller.menuBarPrimaryTextForTesting, grokSnapshot.menuBarPrimary)
        let layoutBefore = controller.layoutStatusItemCallCountForTesting
        let rebuildBefore = controller.statusMenuRebuildCountForTesting
        let menuIdentities = controller.menuItemsForTesting.map { ObjectIdentifier($0) }
        XCTAssertFalse(
            controller.menuItemsForTesting.contains { $0.identifier?.rawValue == "quickSwitch.parent" },
            "the grok dropdown should not include quick switch before the deferred rebuild"
        )

        controller.updateActivity(
            activeClient: .claude,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            grokTaskRunning: false,
            animationEnabled: true,
            layout: false
        )
        XCTAssertEqual(
            controller.layoutStatusItemCallCountForTesting,
            layoutBefore,
            "icon swap before a cached snapshot render must not layout the status item"
        )
        XCTAssertEqual(
            controller.menuBarPrimaryTextForTesting,
            grokSnapshot.menuBarPrimary,
            "digits stay on the previous client until the cached snapshot renders"
        )
        XCTAssertTrue(
            controller.menuBarSourceImageForTesting === claudeIcon,
            "the Claude icon must still swap when layout is skipped"
        )

        controller.update(
            snapshot: claudeSnapshot,
            refreshDate: claudeSnapshot.date,
            menuInput: claudeInput,
            settings: settings,
            deferMenuRebuild: true
        )
        XCTAssertEqual(
            controller.layoutStatusItemCallCountForTesting,
            layoutBefore + 1,
            "one client switch must layout the status item once"
        )
        XCTAssertEqual(controller.menuBarPrimaryTextForTesting, claudeSnapshot.menuBarPrimary)
        XCTAssertNotEqual(controller.menuBarPrimaryTextForTesting, "…")
        XCTAssertNotEqual(controller.menuBarPrimaryTextForTesting, grokSnapshot.menuBarPrimary)
        XCTAssertEqual(
            controller.statusMenuRebuildCountForTesting,
            rebuildBefore,
            "clicking a Terminal tab must not rebuild the dropdown"
        )
        XCTAssertEqual(
            controller.menuItemsForTesting.map { ObjectIdentifier($0) },
            menuIdentities
        )
        XCTAssertTrue(controller.statusMenuNeedsRebuildForTesting)
        // The controller hops to the main queue and waits for AppKit to report
        // the outgoing menu window hidden; a fixed 20 ms wait is too strict
        // for the hosted runner.
        let rebuildDeadline = Date().addingTimeInterval(2)
        while controller.statusMenuRebuildCountForTesting < rebuildBefore + 1,
              Date() < rebuildDeadline {
            RunLoop.main.run(
                mode: .default,
                before: Date().addingTimeInterval(0.01)
            )
        }
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuildBefore + 1,
            "the deferred rebuild must complete while closed")
        controller.menuWillOpen(controller.statusMenuForTesting)
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuildBefore + 1,
            "opening must not rebuild mounted menu content")
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting)
        XCTAssertTrue(
            controller.menuItemsForTesting.contains { $0.identifier?.rawValue == "quickSwitch.parent" },
            "the deferred rebuild must present the new client's menu items"
        )

        controller.menuDidClose(controller.statusMenuForTesting)
    }

    @MainActor
    func testOpenMainWindowMenuItemHasCommandCommaAndKeepsUpdateBadge() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(showsAvailableUpdateBadge: true),
            settings: makeSettings()
        )

        let item = try XCTUnwrap(controller.menuItemsForTesting.first {
            $0.title == tr(.keyStatusItemControllerOpenMainWindow)
        })
        XCTAssertEqual(item.keyEquivalent, ",")
        XCTAssertEqual(item.keyEquivalentModifierMask, [.command])
        XCTAssertNotNil(item.badge)
    }

    @MainActor
    func testVersionMenuItemStaysAboveQuitWithAndWithoutOptionalItems() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .simplifiedChinese

        for (isDevBuild, title) in [(false, "版本 1.2.3"), (true, "版本 1.2.3 (Dev)")] {
            let controller = makeController(shortVersion: "1.2.3", isDevBuild: isDevBuild)
            defer { controller.teardown() }
            for showOptionalItems in [true, false] {
                controller.start(
                    snapshot: .placeholder,
                    refreshDate: nil,
                    menuInput: makeMenuInput(
                        showQuickSwitchMenu: showOptionalItems,
                        showOpenChatGPTMenu: showOptionalItems,
                        showOpenCCSwitchMenu: showOptionalItems,
                        showStatusMenu: showOptionalItems
                    ),
                    settings: makeSettings()
                )

                let items = controller.menuItemsForTesting
                let footer = Array(items.suffix(4))
                XCTAssertEqual(footer.count, 4)
                XCTAssertTrue(footer.first?.isSeparatorItem == true)
                let version = try XCTUnwrap(footer.dropFirst().first)
                XCTAssertEqual(version.title, title)
                XCTAssertTrue(version.isEnabled)
                XCTAssertEqual(version.keyEquivalent, "")
                XCTAssertNil(version.badge)
                XCTAssertFalse(version.isAlternate)
                let alternate = try XCTUnwrap(footer.dropFirst(2).first)
                XCTAssertTrue(alternate.isAlternate)
                XCTAssertEqual(alternate.keyEquivalent, version.keyEquivalent)
                XCTAssertEqual(alternate.keyEquivalentModifierMask, [.option])
                XCTAssertEqual(footer.last?.title, tr(.keyStatusItemControllerQuitBalancebar))
                XCTAssertFalse(zip(items, items.dropFirst()).contains { $0.0.isSeparatorItem && $0.1.isSeparatorItem })
            }
        }
    }

    @MainActor
    func testVersionMenuShowsOnlyValidatedDevMetadata() {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .simplifiedChinese
        let sha = "416559d347888094343958934b27f227aeb7c05b"
        let prURL = "https://github.com/huanmeng06/BalanceBar/pull/721"

        func check(_ isDev: Bool, _ pr: String?, _ revision: String?, _ title: String, url: String? = nil) {
            let menu = StatusItemController.VersionMenu(
                buildVersion: .init(shortVersion: "1.2.3", isDevBuild: isDev, buildPR: pr, buildSHA: revision)
            )
            XCTAssertEqual(menu.title, title)
            XCTAssertEqual(menu.pullRequestURL?.absoluteString, url)
        }

        check(false, "721", sha, "版本 1.2.3")
        check(false, nil, nil, "版本 1.2.3")
        check(true, "721", sha, "版本 1.2.3 (Dev #721)", url: prURL)
        check(true, nil, sha, "版本 1.2.3 (Dev 416559d)")
        check(true, nil, nil, "版本 1.2.3 (Dev)")
        for invalid in ["", "0", "abc", "-1", "+721", "721\n", String(repeating: "9", count: 30)] {
            check(true, invalid, sha, "版本 1.2.3 (Dev 416559d)")
        }
        for invalid in ["416559", "416559dg", "416559d\n"] {
            check(true, nil, invalid, "版本 1.2.3 (Dev)")
        }
        AppLanguage.selected = .english
        check(true, "721", sha, "Version 1.2.3 (Dev #721)", url: prURL)
    }

    @MainActor
    func testVersionMenuCopyTitlesAndPayloadsFollowBuildMetadata() {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .simplifiedChinese
        let sha = "416559d347888094343958934b27f227aeb7c05b"
        let repo = "https://github.com/huanmeng06/BalanceBar"

        func check(_ isDev: Bool, _ pr: String?, _ revision: String?, _ title: String, _ text: String) {
            let menu = StatusItemController.VersionMenu(
                buildVersion: .init(shortVersion: "1.2.3", isDevBuild: isDev, buildPR: pr, buildSHA: revision)
            )
            XCTAssertEqual(menu.copyItem?.title, title)
            XCTAssertEqual(menu.copyItem?.text, text)
        }

        check(false, "721", sha, "拷贝链接", "\(repo)/releases/tag/v1.2.3")
        check(true, "721", sha, "拷贝链接", "\(repo)/pull/721")
        check(true, "0", sha, "拷贝链接", "\(repo)/commit/\(sha)")
        check(true, nil, nil, "拷贝版本号", "BalanceBar 1.2.3 (Dev)")
        check(true, nil, String(sha.prefix(7)), "拷贝版本号", "BalanceBar 1.2.3 (Dev)")
        check(true, nil, String(sha.dropLast()) + "g", "拷贝版本号", "BalanceBar 1.2.3 (Dev)")
        XCTAssertNil(StatusItemController.VersionMenu(buildVersion: .init(shortVersion: nil, isDevBuild: false)).copyItem)
        XCTAssertNil(StatusItemController.VersionMenu(buildVersion: .init(shortVersion: "", isDevBuild: false)).copyItem)

        AppLanguage.selected = .english
        check(false, nil, nil, "Copy Link", "\(repo)/releases/tag/v1.2.3")
        check(true, "721", nil, "Copy Link", "\(repo)/pull/721")
        check(true, nil, sha, "Copy Link", "\(repo)/commit/\(sha)")
        check(true, nil, nil, "Copy Version Number", "BalanceBar 1.2.3 (Dev)")
    }

    @MainActor
    func testVersionMenuAlternateCopiesWithoutOpeningAnything() throws {
        var copied: [String] = []
        let controller = makeController(
            openStatusLink: { _ in XCTFail("Copy should not open a browser") },
            shortVersion: "1.2.3", isDevBuild: true, buildPR: "721",
            openAbout: { XCTFail("Copy should not open About") },
            copyText: { copied.append($0) }
        )
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: makeMenuInput(), settings: makeSettings())
        let item = try XCTUnwrap(controller.menuItemsForTesting.dropLast().last)
        XCTAssertTrue(item.isAlternate)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertEqual(copied, ["https://github.com/huanmeng06/BalanceBar/pull/721"])
    }

    @MainActor
    func testVersionMenuItemOpensPullRequestAsynchronouslyInsteadOfAbout() throws {
        var openedURLs: [URL] = []
        var aboutOpens = 0
        let controller = makeController(
            openStatusLink: { openedURLs.append($0) },
            shortVersion: "1.2.3", isDevBuild: true, buildPR: "721",
            openAbout: { aboutOpens += 1 }
        )
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: makeMenuInput(), settings: makeSettings())
        let item = try XCTUnwrap(controller.menuItemsForTesting.dropLast(2).last)
        XCTAssertTrue(item.title.hasSuffix(" (Dev #721)"))
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
        XCTAssertTrue(openedURLs.isEmpty)

        let drained = expectation(description: "queued PR action")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertEqual(openedURLs.map(\.absoluteString), ["https://github.com/huanmeng06/BalanceBar/pull/721"])
        XCTAssertEqual(aboutOpens, 0)
    }

    @MainActor
    func testVersionMenuItemOpensAboutAsynchronously() throws {
        var aboutOpens = 0
        let controller = makeController(openAbout: { aboutOpens += 1 })
        defer { controller.teardown() }
        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )
        let item = try XCTUnwrap(controller.menuItemsForTesting.dropLast().last)
        XCTAssertFalse(item.isAlternate, "A release without a bundle version has no copy alternate")
        let action = try XCTUnwrap(item.action)
        XCTAssertTrue(NSApp.sendAction(action, to: item.target, from: item))
        XCTAssertEqual(aboutOpens, 0)

        let drained = expectation(description: "queued About action")
        DispatchQueue.main.async { drained.fulfill() }
        wait(for: [drained], timeout: 1)
        XCTAssertEqual(aboutOpens, 1)
    }

    @MainActor
    func testOpenCurrentAgentMenuTitleFollowsActiveClient() {
        let controller = makeController()
        defer { controller.teardown() }
        let settings = makeSettings()

        let expected: [(AssistantClient, LocalizationKey)] = [
            (.codex, .keyStatusItemControllerOpenChatgpt),
            (.grok, .keyStatusItemControllerOpenGrok),
            (.claude, .keyStatusItemControllerOpenClaude)
        ]
        for (client, key) in expected {
            controller.start(
                snapshot: .placeholder,
                refreshDate: nil,
                menuInput: makeMenuInput(activeClient: client, showOpenChatGPTMenu: true),
                settings: settings
            )
            XCTAssertEqual(
                openCurrentAgentMenuItem(in: controller)?.title,
                tr(key),
                "menu title must follow \(client.rawValue)"
            )
            XCTAssertEqual(
                controller.menuItemsForTesting.first { $0.title == tr(.keyStatusItemControllerOpenMainWindow) }?.title,
                tr(.keyStatusItemControllerOpenMainWindow)
            )
        }
    }

    @MainActor
    func testOpenCurrentAgentMenuTitleUpdatesOnNextMenuOpenAfterClientSwitch() {
        let controller = makeController()
        defer { controller.teardown() }
        let settings = makeSettings()
        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(activeClient: .grok, showOpenChatGPTMenu: true),
            settings: settings
        )
        XCTAssertEqual(
            openCurrentAgentMenuItem(in: controller)?.title,
            tr(.keyStatusItemControllerOpenGrok)
        )

        controller.update(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(activeClient: .claude, showOpenChatGPTMenu: true),
            settings: settings,
            deferMenuRebuild: true
        )
        XCTAssertEqual(
            openCurrentAgentMenuItem(in: controller)?.title,
            tr(.keyStatusItemControllerOpenGrok),
            "deferred rebuild must keep the previous title until the menu opens"
        )

        controller.menuWillOpen(controller.statusMenuForTesting)
        XCTAssertEqual(
            openCurrentAgentMenuItem(in: controller)?.title,
            tr(.keyStatusItemControllerOpenClaude)
        )
        controller.menuDidClose(controller.statusMenuForTesting)
    }

    @MainActor
    func testOpenCurrentAgentMenuPreferenceHidesTheItemForEveryClient() {
        let controller = makeController()
        defer { controller.teardown() }
        let settings = makeSettings()
        for client in [AssistantClient.codex, .grok, .claude] {
            controller.start(
                snapshot: .placeholder,
                refreshDate: nil,
                menuInput: makeMenuInput(activeClient: client, showOpenChatGPTMenu: false),
                settings: settings
            )
            XCTAssertNil(openCurrentAgentMenuItem(in: controller))
            XCTAssertFalse(
                controller.menuItemsForTesting.contains {
                    $0.title == tr(.keyStatusItemControllerOpenChatgpt)
                        || $0.title == tr(.keyStatusItemControllerOpenGrok)
                        || $0.title == tr(.keyStatusItemControllerOpenClaude)
                }
            )
        }
    }

    @MainActor
    func testOpenCurrentAgentMenuItemInvokesTheSharedAction() throws {
        var openCount = 0
        let controller = StatusItemController(
            actions: StatusItemController.Actions(
                manualRefresh: {},
                openDashboard: {},
                openChatGPT: { openCount += 1 },
                openCCSwitch: {},
                quit: {},
                switchProvider: { _ in },
                openProviderWebsite: {},
                openStatusLink: { _ in },
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }
        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(activeClient: .grok, showOpenChatGPTMenu: true),
            settings: makeSettings()
        )
        let item = try XCTUnwrap(openCurrentAgentMenuItem(in: controller))
        XCTAssertEqual(item.action, NSSelectorFromString("openChatGPT"))
        XCTAssertTrue(item.target === controller)
        XCTAssertTrue(NSApp.sendAction(item.action!, to: item.target, from: item))
        XCTAssertEqual(openCount, 1)
    }

    @MainActor
    func testStatusItemContentIsAlwaysRenderedFromTheOffscreenBitmapTree() {
        let controller = makeController()
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )

        XCTAssertTrue(controller.menuBarContentIsOffscreenForTesting)
        XCTAssertNotNil(controller.menuBarButtonImageForTesting)
    }

    @MainActor
    func testIconSizePresetScalesSlotWithDrawingSizeAndLeavesNoEmptyMediumSlot() throws {
        let controller = makeController()
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )

        XCTAssertEqual(
            controller.menuBarIconSizeForTesting,
            MenuBarIconSizePreset.medium.pointSize,
            accuracy: 0.001
        )
        XCTAssertEqual(
            controller.grokIdleIconSizeForTesting?.width ?? .nan,
            MenuBarIconSizePreset.medium.pointSize,
            accuracy: 0.001
        )
        XCTAssertEqual(
            controller.grokIdleIconSizeForTesting?.height ?? .nan,
            MenuBarIconSizePreset.medium.pointSize,
            accuracy: 0.001
        )
        XCTAssertEqual(
            controller.menuBarIconSlotWidthForTesting ?? .nan,
            MenuBarIconSizePreset.medium.pointSize,
            accuracy: 0.001
        )
        let mediumLength = try XCTUnwrap(controller.statusItemLengthForTesting)

        controller.updateIconSize(MenuBarIconSizePreset.small.pointSize)
        XCTAssertEqual(
            controller.menuBarIconSlotWidthForTesting ?? .nan,
            MenuBarIconSizePreset.small.pointSize,
            accuracy: 0.001
        )
        XCTAssertEqual(
            controller.grokIdleIconSizeForTesting?.width ?? .nan,
            MenuBarIconSizePreset.small.pointSize,
            accuracy: 0.001
        )
        let smallLength = try XCTUnwrap(controller.statusItemLengthForTesting)
        XCTAssertEqual(
            mediumLength - smallLength,
            MenuBarIconSizePreset.medium.pointSize - MenuBarIconSizePreset.small.pointSize,
            accuracy: 0.5,
            "small must shrink the status item instead of leaving an 18 pt empty slot"
        )

        controller.updateIconSize(MenuBarIconSizePreset.large.pointSize)
        XCTAssertEqual(
            controller.menuBarIconSlotWidthForTesting ?? .nan,
            MenuBarIconSizePreset.large.pointSize,
            accuracy: 0.001
        )
        XCTAssertEqual(
            controller.grokIdleIconSizeForTesting?.width ?? .nan,
            MenuBarIconSizePreset.large.pointSize,
            accuracy: 0.001
        )
        XCTAssertLessThan(
            controller.menuBarIconSlotWidthForTesting ?? .nan,
            22
        )
        let largeLength = try XCTUnwrap(controller.statusItemLengthForTesting)
        XCTAssertEqual(
            largeLength - mediumLength,
            MenuBarIconSizePreset.large.pointSize - MenuBarIconSizePreset.medium.pointSize,
            accuracy: 0.5
        )
    }

    @MainActor
    func testIdleGrokIconLoadsVectorSVGInsteadOfOneXBitmap() throws {
        let idleURL = try XCTUnwrap(
            GrokIdleIcon.bundledSVGURL(),
            "idle Grok must ship as GrokIdle.svg"
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: idleURL.path))
        let idleMarkup = try String(contentsOf: idleURL, encoding: .utf8)
        XCTAssertTrue(idleMarkup.contains("m532.29,39.28"))
        let mediumSize = NSSize(
            width: MenuBarIconSizePreset.medium.pointSize,
            height: MenuBarIconSizePreset.medium.pointSize
        )

        GrokIdleIcon.resetCachesForTesting()
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )
        XCTAssertEqual(
            try XCTUnwrap(controller.grokIdleIconSizeForTesting),
            mediumSize
        )
        XCTAssertLessThanOrEqual(
            controller.grokIdleIconSizeForTesting?.width ?? .nan,
            MenuBarIconSizePreset.medium.pointSize
        )
        XCTAssertTrue(
            controller.grokIdleIsVectorSVGForTesting,
            "idle Frame 16 must stay _NSSVGImageRep"
        )
        let idle = try XCTUnwrap(controller.grokIdleIconImageForTesting)
        XCTAssertTrue(idle.isTemplate)
        XCTAssertTrue(
            idle.representations.compactMap { $0 as? NSBitmapImageRep }.isEmpty,
            "idle Grok must not bake an 18 px 1x bitmap"
        )
    }

    @MainActor
    func testUpdateIconSizeKeepsIdleGrokVectorSVGAcrossPresets() throws {
        XCTAssertNotNil(
            GrokIdleIcon.bundledSVGURL(),
            "idle Grok must ship as GrokIdle.svg"
        )

        GrokIdleIcon.resetCachesForTesting()
        ClaudeThinkingSprite.resetCachesForTesting()
        let controller = makeController()
        defer { controller.teardown() }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )
        XCTAssertEqual(
            try XCTUnwrap(controller.grokIdleIconSizeForTesting),
            NSSize(
                width: MenuBarIconSizePreset.medium.pointSize,
                height: MenuBarIconSizePreset.medium.pointSize
            )
        )
        XCTAssertTrue(
            controller.grokIdleIsVectorSVGForTesting,
            "idle Frame 16 must stay _NSSVGImageRep"
        )

        for preset in MenuBarIconSizePreset.allCases {
            controller.updateIconSize(preset.pointSize)
            XCTAssertEqual(
                try XCTUnwrap(controller.grokIdleIconSizeForTesting),
                NSSize(width: preset.pointSize, height: preset.pointSize)
            )
            XCTAssertTrue(
                controller.grokIdleIsVectorSVGForTesting,
                "updateIconSize(\(preset.rawValue)) idle must stay vector Frame 16"
            )
        }
        XCTAssertLessThanOrEqual(
            ClaudeThinkingSprite.sourceFrameBuildCountForTesting,
            1,
            "Claude SVG frames must be built once, not on every icon-size click"
        )
    }

    func testCodexAnimationCachePrecomposesFiniteFramesAndReusesSteadyStateLookups() {
        let sourceFrames = (0..<RotatingTemplateImageView.frameCount).map { _ in
            NSImage(size: NSSize(width: 16, height: 16))
        }
        let signature = makeVisualSignature(
            primaryText: "80%",
            sourceFrames: sourceFrames
        )
        var cache = MenuBarBitmapAnimationFrameCache()
        var compositionCount = 0

        XCTAssertTrue(
            cache.rebuildIfNeeded(
                signature: signature,
                sourceFrames: sourceFrames
            ) { _ in
                compositionCount += 1
                return NSImage(size: NSSize(width: 56, height: 22))
            }
        )
        XCTAssertEqual(cache.count, RotatingTemplateImageView.frameCount)
        XCTAssertEqual(cache.rebuildCount, 1)
        XCTAssertEqual(compositionCount, RotatingTemplateImageView.frameCount)

        let firstCompleteFrame = cache.image(forSourceFrame: sourceFrames[0])
        for sourceFrame in sourceFrames {
            XCTAssertNotNil(
                cache.image(forSourceFrame: sourceFrame),
                "every prepared source frame must resolve to a complete image"
            )
        }
        XCTAssertTrue(
            cache.rebuildIfNeeded(
                signature: signature,
                sourceFrames: sourceFrames
            ) { _ in
                XCTFail("a steady-state frame lookup must not compose")
                return nil
            }
        )
        XCTAssertEqual(cache.rebuildCount, 1)
        XCTAssertEqual(compositionCount, RotatingTemplateImageView.frameCount)
        XCTAssertTrue(cache.image(forSourceFrame: sourceFrames[0]) === firstCompleteFrame)
    }

    func testQuotaValueModeUpdatesSingleLineTextAndWidthWithoutSnapshotChange() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let input = makeMenuInput(activeClient: .codex)
        let snapshot = Snapshot.official("OpenAI", 0, "5-hour", nil, Date(timeIntervalSince1970: 1))
        func settings(_ mode: MenuBarQuotaValueMode) -> StatusItemController.MenuBarSettings {
            .init(
                showIcon: true,
                showAmount: true,
                showReset: false,
                horizontalPadding: 6,
                keepMenuOpenAfterRefresh: true,
                quotaValueMode: mode
            )
        }
        func expectedLength(_ text: String, adjustment: CGFloat = 0) -> CGFloat {
            MenuBarLayout.singleLineStatusItemLength(
                primaryText: text, showIcon: true, isBalance: false,
                horizontalPadding: 6, widthAdjustment: adjustment
            )
        }
        controller.start(snapshot: snapshot, refreshDate: nil, menuInput: input, settings: settings(.remaining))
        let remainingLength = try XCTUnwrap(controller.statusItemLengthForTesting)
        XCTAssertEqual(controller.menuBarPrimaryTextForTesting, "0%")
        XCTAssertEqual(remainingLength, expectedLength("0%"), accuracy: 0.01)

        controller.update(snapshot: snapshot, refreshDate: nil, menuInput: input, settings: settings(.used))
        let usedLength = try XCTUnwrap(controller.statusItemLengthForTesting)
        XCTAssertEqual(controller.menuBarPrimaryTextForTesting, "100%")
        XCTAssertEqual(usedLength, expectedLength("100%"), accuracy: 0.01)
        XCTAssertGreaterThan(usedLength, remainingLength)

        controller.updateWidthAdjustment(4)
        XCTAssertEqual(try XCTUnwrap(controller.statusItemLengthForTesting),
                       expectedLength("100%", adjustment: 4), accuracy: 0.01)
        controller.update(snapshot: snapshot, refreshDate: nil, menuInput: input, settings: settings(.remaining))
        XCTAssertEqual(controller.menuBarPrimaryTextForTesting, "0%")
        XCTAssertEqual(try XCTUnwrap(controller.statusItemLengthForTesting), remainingLength, accuracy: 0.01)
    }

    func testCodexAnimationCacheInvalidatesForVisualSignatureAndSourceChanges() {
        let sourceFrames = (0..<RotatingTemplateImageView.frameCount).map { _ in
            NSImage(size: NSSize(width: 16, height: 16))
        }
        var cache = MenuBarBitmapAnimationFrameCache()
        var compositionCount = 0
        let initialSignature = makeVisualSignature(
            primaryText: "80%",
            sourceFrames: sourceFrames
        )

        XCTAssertTrue(
            cache.rebuildIfNeeded(
                signature: initialSignature,
                sourceFrames: sourceFrames
            ) { _ in
                compositionCount += 1
                return NSImage(size: NSSize(width: 56, height: 22))
            }
        )

        let changedTextSignature = makeVisualSignature(
            primaryText: "79%",
            sourceFrames: sourceFrames
        )
        XCTAssertTrue(
            cache.rebuildIfNeeded(
                signature: changedTextSignature,
                sourceFrames: sourceFrames
            ) { _ in
                compositionCount += 1
                return NSImage(size: NSSize(width: 56, height: 22))
            }
        )
        XCTAssertEqual(cache.rebuildCount, 2)
        XCTAssertEqual(compositionCount, RotatingTemplateImageView.frameCount * 2)

        let replacementFrames = (0..<RotatingTemplateImageView.frameCount).map { _ in
            NSImage(size: NSSize(width: 16, height: 16))
        }
        // Keep the visible signature equal while changing source-frame
        // identity. The cache must still reject the old complete images.
        let replacementSignature = makeVisualSignature(
            primaryText: "79%",
            sourceFrames: replacementFrames
        )
        XCTAssertTrue(
            cache.rebuildIfNeeded(
                signature: replacementSignature,
                sourceFrames: replacementFrames
            ) { _ in
                compositionCount += 1
                return NSImage(size: NSSize(width: 56, height: 22))
            }
        )
        XCTAssertEqual(cache.rebuildCount, 3)
        XCTAssertEqual(compositionCount, RotatingTemplateImageView.frameCount * 3)
        XCTAssertNil(cache.image(forSourceFrame: sourceFrames[0]))
        XCTAssertNotNil(cache.image(forSourceFrame: replacementFrames[0]))
    }

    func testCodexAnimationCacheClearsAfterCompositionFailure() {
        let sourceFrames = (0..<RotatingTemplateImageView.frameCount).map { _ in
            NSImage(size: NSSize(width: 16, height: 16))
        }
        let signature = makeVisualSignature(sourceFrames: sourceFrames)
        var cache = MenuBarBitmapAnimationFrameCache()

        XCTAssertFalse(
            cache.rebuildIfNeeded(
                signature: signature,
                sourceFrames: sourceFrames
            ) { _ in nil }
        )
        XCTAssertEqual(cache.count, 0)
        XCTAssertNil(cache.signature)
        XCTAssertEqual(cache.rebuildCount, 0)
    }

    func testStableBitmapFrameBufferMutatesOneImageBackingAcrossManyTicks() throws {
        let sourceFrames = (0..<RotatingTemplateImageView.frameCount).map { _ in
            NSImage(size: NSSize(width: 16, height: 16))
        }
        let completeFrames = (0..<RotatingTemplateImageView.frameCount).map { index in
            makeSolidImage(
                size: NSSize(width: 56, height: 22),
                red: CGFloat(index + 1) / CGFloat(RotatingTemplateImageView.frameCount + 1),
                green: 0.25,
                blue: 0.75
            )
        }
        let signature = makeVisualSignature(sourceFrames: sourceFrames)
        var buffer = MenuBarStableBitmapAnimationFrameBuffer()

        XCTAssertTrue(
            buffer.rebuildIfNeeded(
                signature: signature,
                sourceFrames: sourceFrames,
                completeFrames: completeFrames
            )
        )
        let stableImage = try XCTUnwrap(buffer.image)
        let initialPixelData = try XCTUnwrap(buffer.backingPixelDataForTesting)
        XCTAssertEqual(buffer.count, RotatingTemplateImageView.frameCount)
        XCTAssertEqual(buffer.rebuildCount, 1)
        XCTAssertEqual(stableImage.cacheMode, .never)

        for tick in 0..<100 {
            XCTAssertTrue(buffer.apply(frameIndex: tick % completeFrames.count))
            XCTAssertTrue(buffer.image === stableImage)
        }

        XCTAssertEqual(buffer.rebuildCount, 1)
        XCTAssertEqual(buffer.pixelCopyCount, 100)
        XCTAssertNotEqual(buffer.backingPixelDataForTesting, initialPixelData)
        XCTAssertTrue(
            buffer.rebuildIfNeeded(
                signature: signature,
                sourceFrames: sourceFrames,
                completeFrames: completeFrames
            )
        )
        XCTAssertEqual(buffer.rebuildCount, 1)
    }

    func testBitmapVisualSignatureIncludesContentGeometryAppearanceAndRenderingInputs() {
        let sourceFrames = (0..<RotatingTemplateImageView.frameCount).map { _ in
            NSImage(size: NSSize(width: 16, height: 16))
        }
        let base = makeVisualSignature(sourceFrames: sourceFrames)
        let changedText = makeVisualSignature(
            primaryText: "changed",
            sourceFrames: sourceFrames
        )
        let changedGeometry = makeVisualSignature(
            sourceFrames: sourceFrames,
            contentFrame: NSRect(x: 1, y: 0, width: 56, height: 22)
        )
        let changedAppearance = makeVisualSignature(
            sourceFrames: sourceFrames,
            appearance: "darkAqua"
        )
        let changedProvider = makeVisualSignature(
            sourceFrames: sourceFrames,
            sourceProviderIdentity: "another-provider"
        )
        XCTAssertNotEqual(base, changedText)
        XCTAssertNotEqual(base, changedGeometry)
        XCTAssertNotEqual(base, changedAppearance)
        XCTAssertNotEqual(base, changedProvider)
        let replacementFrames = (0..<RotatingTemplateImageView.frameCount).map { _ in
            NSImage(size: NSSize(width: 16, height: 16))
        }
        var changedSourceFrames = base
        changedSourceFrames.sourceFrameIdentities = replacementFrames.map(ObjectIdentifier.init)
        XCTAssertTrue(
            base.matchesStaticContent(of: changedSourceFrames),
            "animation frame identities must not invalidate static menu-bar content"
        )
    }

    @MainActor
    func testBitmapControllerReusesCompleteCodexFramesAcrossTicksAndRestoresStaticImage() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Codex animation is disabled by the system reduce-motion setting"
        )
        let controller = makeController()
        defer { controller.teardown() }
        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        let input = makeMenuInput()
        let settings = makeSettings()

        controller.start(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: input,
            settings: settings
        )
        controller.setCodexIconForTesting(
            NSImage(size: NSSize(width: 16, height: 16))
        )
        let staticImage = try XCTUnwrap(controller.menuBarButtonImageForTesting)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: true,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        let buildCount = controller.codexAnimationCacheBuildCountForTesting
        let compositionCount = controller.codexAnimationFrameCompositionCountForTesting
        let stableImage = try XCTUnwrap(controller.stableCodexAnimationImageForTesting)
        let stableImageAssignments = controller.stableCodexAnimationImageAssignmentCountForTesting
        let stableRebuildCount = controller.stableCodexAnimationRebuildCountForTesting
        XCTAssertEqual(
            controller.codexAnimationCacheFrameCountForTesting,
            RotatingTemplateImageView.frameCount
        )
        XCTAssertEqual(
            controller.stableCodexAnimationFrameCountForTesting,
            RotatingTemplateImageView.frameCount
        )
        XCTAssertEqual(compositionCount, RotatingTemplateImageView.frameCount)
        XCTAssertEqual(stableRebuildCount, 1)
        XCTAssertTrue(controller.menuBarButtonImageForTesting === stableImage)
        XCTAssertGreaterThanOrEqual(buildCount, 1)

        controller.update(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: input,
            settings: settings
        )
        XCTAssertEqual(controller.codexAnimationCacheBuildCountForTesting, buildCount)
        XCTAssertEqual(
            controller.codexAnimationFrameCompositionCountForTesting,
            compositionCount
        )
        XCTAssertEqual(
            controller.stableCodexAnimationImageAssignmentCountForTesting,
            stableImageAssignments
        )
        XCTAssertTrue(controller.menuBarButtonImageForTesting === stableImage)

        for tick in 0..<100 {
            controller.advanceCodexAnimationFrameForTesting(
                tick % RotatingTemplateImageView.frameCount
            )
            XCTAssertTrue(controller.menuBarButtonImageForTesting === stableImage)
        }
        XCTAssertEqual(
            controller.codexAnimationFrameCompositionCountForTesting,
            compositionCount,
            "100 stable-image ticks must not compose complete bitmaps"
        )
        XCTAssertEqual(
            controller.stableCodexAnimationImageAssignmentCountForTesting,
            stableImageAssignments,
            "100 stable-image ticks must not assign button.image"
        )
        XCTAssertEqual(
            controller.stableCodexAnimationPixelCopyCountForTesting,
            101,
            "initial frame plus 100 steady-state ticks should copy pixels"
        )

        let changedSnapshot = Snapshot.balance(
            "Provider",
            79,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        controller.update(
            snapshot: changedSnapshot,
            refreshDate: changedSnapshot.date,
            menuInput: input,
            settings: settings
        )
        let changedBuildCount = controller.codexAnimationCacheBuildCountForTesting
        let changedCompositionCount = controller.codexAnimationFrameCompositionCountForTesting
        let changedStableImage = try XCTUnwrap(controller.stableCodexAnimationImageForTesting)
        XCTAssertEqual(changedBuildCount, buildCount + 1)
        XCTAssertEqual(
            changedCompositionCount,
            compositionCount + RotatingTemplateImageView.frameCount
        )
        XCTAssertTrue(controller.menuBarButtonImageForTesting === changedStableImage)
        XCTAssertFalse(changedStableImage === stableImage)
        XCTAssertEqual(
            controller.stableCodexAnimationImageAssignmentCountForTesting,
            stableImageAssignments + 1
        )

        RunLoop.main.run(
            until: Date().addingTimeInterval(
                RotatingTemplateImageView.rotationFrameInterval * 2
            )
        )
        XCTAssertEqual(
            controller.codexAnimationFrameCompositionCountForTesting,
            changedCompositionCount,
            "steady-state timer ticks must not compose complete bitmaps"
        )

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        let restoredStaticImage = try XCTUnwrap(controller.menuBarButtonImageForTesting)
        XCTAssertFalse(
            restoredStaticImage === staticImage,
            "changed content must restore a newly composed static image"
        )

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: true,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertEqual(
            controller.codexAnimationCacheBuildCountForTesting,
            changedBuildCount,
            "restart with unchanged content must reuse the finite frame set"
        )
        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
    }

    @MainActor
    func testRuntimeDisplayPolicyPublishesAndClearsItsWarningImmediately() {
        var visibilityTransitions: [StatusItemVisibility] = []
        let controller = StatusItemController(
            actions: StatusItemController.Actions(
                manualRefresh: {},
                openDashboard: {},
                openChatGPT: {},
                openCCSwitch: {},
                quit: {},
                switchProvider: { _ in },
                openProviderWebsite: {},
                openStatusLink: { _ in },
                iconChanged: { _ in },
                visibilityChanged: { visibilityTransitions.append($0) }
            )
        )
        defer { controller.teardown() }

        let input = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: nil,
            statusLinks: [],
            showQuickSwitchMenu: true,
            showOpenChatGPTMenu: true,
            showOpenCCSwitchMenu: true,
            showStatusMenu: true
        )
        func settings(for mode: MenuBarIconDisplayMode) -> StatusItemController.MenuBarSettings {
            StatusItemController.MenuBarSettings(
                showIcon: true,
                showAmount: true,
                showReset: true,
                horizontalPadding: 6,
                keepMenuOpenAfterRefresh: true,
                iconDisplayMode: mode,
                iconDisplayDelay: .zeroSeconds
            )
        }

        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: input,
            settings: settings(for: .onlyWhileRunning)
        )

        let sampleStart = Date()
        controller.observeCodexTaskSample(false, at: sampleStart)
        controller.observeCodexTaskSample(
            false,
            at: sampleStart.addingTimeInterval(
                MenuBarIconDisplayStateMachine.idleConfirmationInterval
            )
        )

        XCTAssertFalse(controller.isVisible)
        XCTAssertTrue(controller.statusItemVisibility.isHiddenByRuntimePolicy)
        XCTAssertFalse(controller.statusItemVisibility.isHiddenByMenuBarSpace)
        XCTAssertEqual(visibilityTransitions.last, .hiddenByRuntimePolicy)

        // Changing the preference is itself a policy transition; it must not
        // wait for another activity sample before restoring the item or
        // clearing the Dashboard-facing warning.
        controller.update(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: input,
            settings: settings(for: .alwaysVisible)
        )

        XCTAssertTrue(controller.isVisible)
        XCTAssertFalse(controller.statusItemVisibility.isHiddenByRuntimePolicy)
        XCTAssertEqual(visibilityTransitions.last, .unknown)
    }

    @MainActor
    func testNativeCoreAnimationCodexLifecycleUsesOneOwnedHostWithoutBitmapTicks() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Codex animation is disabled by the system reduce-motion setting"
        )
        let controller = makeController(
            codexAnimationBackend: .nativeCoreAnimation
        )
        defer { controller.teardown() }
        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        let input = makeMenuInput()
        let settings = makeSettings()

        controller.start(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: input,
            settings: settings
        )
        let icon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.2,
            green: 0.4,
            blue: 0.8
        )
        icon.isTemplate = true
        controller.setCodexIconForTesting(icon)
        let staticImage = try XCTUnwrap(controller.menuBarButtonImageForTesting)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: true,
            claudeTaskRunning: false,
            animationEnabled: true
        )

        let host = try XCTUnwrap(controller.nativeCodexAnimationHostForTesting)
        XCTAssertEqual(
            controller.codexAnimationBackendForTesting,
            .nativeCoreAnimation
        )
        XCTAssertTrue(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertTrue(host.superview != nil)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertEqual(host.iconLayer.anchorPoint, CGPoint(x: 0.5, y: 0.5))
        XCTAssertEqual(host.iconLayer.bounds.size, host.bounds.size)
        XCTAssertEqual(
            host.iconLayer.position,
            CGPoint(x: host.bounds.midX, y: host.bounds.midY)
        )
        XCTAssertNotNil(host.rotationAnimationForTesting)
        XCTAssertTrue(host.subviews.isEmpty)
        try assertSourceIconCutoutIfHostIsSibling(controller, host: host)
        XCTAssertTrue(
            controller.menuBarButtonImageForTesting === staticImage,
            "running CA presentation must keep the canonical static GPT+text bitmap"
        )
        XCTAssertTrue(
            controller.menuBarButtonImageForTesting
                === controller.cachedStaticMenuBarContentBitmapForTesting
        )
        XCTAssertTrue(
            controller.menuBarButtonImageForTesting
                !== controller.cachedMenuBarTextBitmapForTesting,
            "Performance/G must not replace the native image with the text-only bitmap"
        )

        let installCount = host.rotationAnimationInstallCount
        let rasterizationCount = host.contentsRasterizationCount
        controller.update(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: input,
            settings: settings
        )
        XCTAssertEqual(host.rotationAnimationInstallCount, installCount)
        XCTAssertEqual(host.contentsRasterizationCount, rasterizationCount)

        // This seam represents a legacy timer callback.  Native CA must leave
        // it unable to copy pixels or request a native redraw.
        let pixelCopies = controller.stableCodexAnimationPixelCopyCountForTesting
        let redraws = controller.stableCodexAnimationRedrawRequestCountForTesting
        controller.advanceCodexAnimationFrameForTesting(7)
        XCTAssertEqual(controller.stableCodexAnimationPixelCopyCountForTesting, pixelCopies)
        XCTAssertEqual(controller.stableCodexAnimationRedrawRequestCountForTesting, redraws)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertNil(host.superview)
        XCTAssertTrue(host.isHidden)
        XCTAssertNil(host.rotationAnimationForTesting)
        XCTAssertNil(controller.nativeCodexSourceIconMaskForTesting)
        XCTAssertTrue(controller.menuBarButtonImageForTesting === staticImage)
    }

    @MainActor
    func testNativeCoreAnimationKeepsCanonicalStaticImageAcrossHostLifecycle() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Codex animation is disabled by the system reduce-motion setting"
        )
        let controller = makeController(
            codexAnimationBackend: .nativeCoreAnimation
        )
        defer { controller.teardown() }
        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        let input = makeMenuInput()
        let settings = makeSettings()

        controller.start(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: input,
            settings: settings
        )
        let icon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.2,
            green: 0.4,
            blue: 0.8
        )
        icon.isTemplate = true
        controller.setCodexIconForTesting(icon)

        func assertCanonicalStaticNativeImage(
            _ message: String,
            file: StaticString = #filePath,
            line: UInt = #line
        ) throws {
            let buttonImage = try XCTUnwrap(
                controller.menuBarButtonImageForTesting,
                file: file,
                line: line
            )
            let staticImage = try XCTUnwrap(
                controller.cachedStaticMenuBarContentBitmapForTesting,
                file: file,
                line: line
            )
            let textBitmap = try XCTUnwrap(
                controller.cachedMenuBarTextBitmapForTesting,
                file: file,
                line: line
            )
            XCTAssertTrue(
                buttonImage === staticImage,
                message,
                file: file,
                line: line
            )
            XCTAssertTrue(
                buttonImage !== textBitmap,
                "native image must not be the text-only bitmap: \(message)",
                file: file,
                line: line
            )
        }

        try assertCanonicalStaticNativeImage("idle native image is the complete static bitmap")
        XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: true,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        try assertCanonicalStaticNativeImage(
            "running Performance/G must keep the complete static GPT+text bitmap"
        )
        let host = try XCTUnwrap(controller.nativeCodexAnimationHostForTesting)
        XCTAssertTrue(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertTrue(host.superview != nil)
        XCTAssertFalse(host.isHidden)
        XCTAssertNotNil(host.rotationAnimationForTesting)
        XCTAssertTrue(host.subviews.isEmpty)
        try assertSourceIconCutoutIfHostIsSibling(controller, host: host)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)

        let installCount = host.rotationAnimationInstallCount
        let rasterizationCount = host.contentsRasterizationCount
        let runningStaticImage = controller.cachedStaticMenuBarContentBitmapForTesting
        controller.update(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: input,
            settings: settings
        )
        try assertCanonicalStaticNativeImage(
            "snapshot updates must not replace the canonical static native image"
        )
        XCTAssertTrue(controller.menuBarButtonImageForTesting === runningStaticImage)
        XCTAssertEqual(host.rotationAnimationInstallCount, installCount)
        XCTAssertEqual(host.contentsRasterizationCount, rasterizationCount)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        try assertCanonicalStaticNativeImage("stopped Performance/G restores the static native image")
        XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertNil(host.superview)
        XCTAssertTrue(host.isHidden)
        XCTAssertNil(host.rotationAnimationForTesting)
        XCTAssertNil(controller.nativeCodexSourceIconMaskForTesting)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: true,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        try assertCanonicalStaticNativeImage(
            "restarting Performance/G must still keep the complete static native image"
        )
        XCTAssertTrue(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertTrue(controller.nativeCodexAnimationHostForTesting?.superview != nil)
        XCTAssertNotNil(
            controller.nativeCodexAnimationHostForTesting?.rotationAnimationForTesting
        )

        controller.setCodexAnimationBackend(.stableBitmap)
        XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertNil(controller.nativeCodexAnimationHostForTesting?.superview)
        XCTAssertTrue(controller.nativeCodexAnimationIsRotatingForTesting)

        controller.setCodexAnimationBackend(.nativeCoreAnimation)
        try assertCanonicalStaticNativeImage(
            "returning to Performance/G must restore the complete static native image"
        )
        XCTAssertTrue(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertTrue(controller.nativeCodexAnimationHostForTesting?.superview != nil)
        XCTAssertNotNil(
            controller.nativeCodexAnimationHostForTesting?.rotationAnimationForTesting
        )
    }

    @MainActor
    func testClaudeThinkingLifecycleUsesOneOwnedSpriteHostWithoutBitmapTicks() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Claude animation is disabled by the system reduce-motion setting"
        )
        var animationTransitions: [(Bool, NSImage?, NSImage?)] = []
        let controller = StatusItemController(
            actions: StatusItemController.Actions(
                manualRefresh: {},
                openDashboard: {},
                openChatGPT: {},
                openCCSwitch: {},
                quit: {},
                switchProvider: { _ in },
                openProviderWebsite: {},
                openStatusLink: { _ in },
                iconChanged: { _ in },
                claudeAnimationStateChanged: { active, iconImage, spriteImage in
                    animationTransitions.append((active, iconImage, spriteImage))
                }
            )
        )
        defer { controller.teardown() }

        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        controller.start(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )
        let staticIcon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.9,
            green: 0.5,
            blue: 0.2
        )
        staticIcon.isTemplate = true
        let sprite = makeSolidImage(
            size: NSSize(width: 16, height: 144),
            red: 0.9,
            green: 0.5,
            blue: 0.2
        )
        sprite.isTemplate = true
        controller.setClaudeAnimationAssetsForTesting(
            staticImage: staticIcon,
            spriteImage: sprite
        )
        let staticBitmap = try XCTUnwrap(controller.menuBarButtonImageForTesting)

        controller.updateActivity(
            activeClient: .claude,
            codexTaskRunning: false,
            claudeTaskRunning: true,
            animationEnabled: true
        )

        let host = try XCTUnwrap(controller.claudeThinkingAnimationHostForTesting)
        XCTAssertTrue(controller.claudeThinkingAnimationIsActiveForTesting)
        XCTAssertEqual(host.timing.frameCount, 9)
        XCTAssertEqual(MenuBarClaudeAnimatedIconHostView.thinkingFrameCount, 9)
        XCTAssertTrue(host.superview != nil)
        XCTAssertFalse(host.isHidden)
        XCTAssertNotNil(host.thinkingAnimationForTesting)
        XCTAssertTrue(controller.menuBarButtonImageForTesting !== staticBitmap)
        XCTAssertEqual(animationTransitions.count, 1)
        XCTAssertTrue(animationTransitions[0].0)
        XCTAssertTrue(animationTransitions[0].1 === staticIcon)
        XCTAssertTrue(animationTransitions[0].2 === sprite)

        let installCount = host.thinkingAnimationInstallCount
        let rasterizationCount = host.spriteRasterizationCount
        controller.update(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )
        XCTAssertEqual(host.thinkingAnimationInstallCount, installCount)
        XCTAssertEqual(host.spriteRasterizationCount, rasterizationCount)

        controller.updateActivity(
            activeClient: .claude,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertFalse(controller.claudeThinkingAnimationIsActiveForTesting)
        XCTAssertTrue(host.isHidden)
        XCTAssertNil(host.thinkingAnimationForTesting)
        XCTAssertEqual(animationTransitions.count, 2)
        XCTAssertFalse(animationTransitions[1].0)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertTrue(host.isHidden)
        XCTAssertNil(host.superview)
    }

    @MainActor
    func testCodexIdleReclaimsSourceAfterClaudeIdleAndRunningRoundTrips() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Claude animation is disabled by the system reduce-motion setting"
        )
        let controller = makeController(codexAnimationBackend: .stableBitmap)
        defer { controller.teardown() }

        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        controller.start(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )

        let codexIcon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.2,
            green: 0.4,
            blue: 0.8
        )
        codexIcon.isTemplate = true
        let claudeIcon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.9,
            green: 0.5,
            blue: 0.2
        )
        claudeIcon.isTemplate = true
        let claudeSprite = makeSolidImage(
            size: NSSize(width: 16, height: 144),
            red: 0.9,
            green: 0.5,
            blue: 0.2
        )
        claudeSprite.isTemplate = true
        controller.setCodexIconForTesting(codexIcon)
        controller.setClaudeAnimationAssetsForTesting(
            staticImage: claudeIcon,
            spriteImage: claudeSprite
        )

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertTrue(controller.menuBarSourceImageForTesting === codexIcon)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)

        controller.updateActivity(
            activeClient: .claude,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertTrue(controller.menuBarSourceImageForTesting === claudeIcon)
        XCTAssertFalse(controller.claudeThinkingAnimationIsActiveForTesting)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertTrue(
            controller.menuBarSourceImageForTesting === codexIcon,
            "idle Codex must reclaim source ownership after idle Claude"
        )
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)

        controller.updateActivity(
            activeClient: .claude,
            codexTaskRunning: false,
            claudeTaskRunning: true,
            animationEnabled: true
        )
        XCTAssertTrue(controller.menuBarSourceImageForTesting === claudeIcon)
        XCTAssertTrue(controller.claudeThinkingAnimationIsActiveForTesting)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: true,
            animationEnabled: true
        )
        XCTAssertTrue(
            controller.menuBarSourceImageForTesting === codexIcon,
            "idle Codex must reclaim source ownership after animated Claude"
        )
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertFalse(controller.claudeThinkingAnimationIsActiveForTesting)
        XCTAssertNil(controller.claudeThinkingAnimationHostForTesting?.superview)
    }

    @MainActor
    func testGrokIdleAndRunningKeepGrokSourceThroughClaudeAndCodexRoundTrips() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Grok sprite animation is disabled by the system reduce-motion setting"
        )
        let controller = makeController(codexAnimationBackend: .stableBitmap)
        defer { controller.teardown() }

        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        controller.start(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )

        let codexIcon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.2,
            green: 0.4,
            blue: 0.8
        )
        codexIcon.isTemplate = true
        let grokIcon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.1,
            green: 0.1,
            blue: 0.1
        )
        grokIcon.isTemplate = true
        let claudeIcon = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.9,
            green: 0.5,
            blue: 0.2
        )
        claudeIcon.isTemplate = true
        let claudeSprite = makeSolidImage(
            size: NSSize(width: 16, height: 144),
            red: 0.9,
            green: 0.5,
            blue: 0.2
        )
        claudeSprite.isTemplate = true
        let grokSprite = makeSolidImage(
            size: NSSize(
                width: 16,
                height: 16 * CGFloat(GrokThinkingAnimationTiming.frameCount)
            ),
            red: 0.95,
            green: 0.95,
            blue: 0.95
        )
        grokSprite.isTemplate = true
        controller.setCodexIconForTesting(codexIcon)
        controller.setGrokIconsForTesting(idle: grokIcon, thinking: grokSprite)
        controller.setClaudeAnimationAssetsForTesting(
            staticImage: claudeIcon,
            spriteImage: claudeSprite
        )

        controller.updateActivity(
            activeClient: .grok,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            grokTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertTrue(controller.menuBarSourceImageForTesting === grokIcon)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertFalse(controller.claudeThinkingAnimationIsActiveForTesting)

        controller.updateActivity(
            activeClient: .claude,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            grokTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertTrue(controller.menuBarSourceImageForTesting === claudeIcon)

        controller.updateActivity(
            activeClient: .grok,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            grokTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertTrue(
            controller.menuBarSourceImageForTesting === grokIcon,
            "idle Grok must reclaim source ownership after idle Claude"
        )

        controller.updateActivity(
            activeClient: .grok,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            grokTaskRunning: true,
            animationEnabled: true
        )
        XCTAssertTrue(
            controller.menuBarSourceImageForTesting === grokIcon,
            "running Grok must keep the spark as the semantic source"
        )
        XCTAssertTrue(controller.grokThinkingAnimationIsActiveForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertFalse(controller.claudeThinkingAnimationIsActiveForTesting)
        XCTAssertNil(controller.claudeThinkingAnimationHostForTesting?.superview)

        controller.updateActivity(
            activeClient: .claude,
            codexTaskRunning: false,
            claudeTaskRunning: true,
            grokTaskRunning: true,
            animationEnabled: true
        )
        XCTAssertTrue(controller.menuBarSourceImageForTesting === claudeIcon)
        XCTAssertTrue(controller.claudeThinkingAnimationIsActiveForTesting)
        XCTAssertEqual(
            controller.claudeThinkingAnimationHostForTesting?.timing.frameCount,
            9
        )
        XCTAssertFalse(controller.grokThinkingAnimationIsActiveForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)

        controller.updateActivity(
            activeClient: .grok,
            codexTaskRunning: false,
            claudeTaskRunning: true,
            grokTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertTrue(
            controller.menuBarSourceImageForTesting === grokIcon,
            "idle Grok must reclaim source ownership after Claude thinking"
        )
        XCTAssertFalse(controller.grokThinkingAnimationIsActiveForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertFalse(controller.claudeThinkingAnimationIsActiveForTesting)
        XCTAssertNil(controller.claudeThinkingAnimationHostForTesting?.superview)

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            grokTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertTrue(controller.menuBarSourceImageForTesting === codexIcon)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
    }

    @MainActor
    func testGrokIdleUsesSparkAndRunningUsesThinkingSprite() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Grok sprite animation is disabled by the system reduce-motion setting"
        )

        for backend in [MenuBarCodexAnimationBackend.stableBitmap, .nativeCoreAnimation] {
            let controller = makeController(codexAnimationBackend: backend)
            defer { controller.teardown() }

            let snapshot = Snapshot.balance(
                "Provider",
                80,
                "USD",
                nil,
                Date(timeIntervalSince1970: 1_700_000_000)
            )
            controller.start(
                snapshot: snapshot,
                refreshDate: snapshot.date,
                menuInput: makeMenuInput(),
                settings: makeSettings()
            )

            let spark = makeSolidImage(
                size: NSSize(width: 16, height: 16),
                red: 0.1,
                green: 0.1,
                blue: 0.1
            )
            spark.isTemplate = true
            let sprite = makeSolidImage(
                size: NSSize(
                    width: 16,
                    height: 16 * CGFloat(GrokThinkingAnimationTiming.frameCount)
                ),
                red: 0.95,
                green: 0.95,
                blue: 0.95
            )
            sprite.isTemplate = true
            controller.setGrokIconsForTesting(idle: spark, thinking: sprite)

            controller.updateActivity(
                activeClient: .grok,
                codexTaskRunning: false,
                claudeTaskRunning: false,
                grokTaskRunning: false,
                animationEnabled: true
            )
            XCTAssertTrue(
                controller.menuBarSourceImageForTesting === spark,
                "idle Grok must use the spark, backend=\(backend)"
            )
            XCTAssertFalse(
                controller.grokThinkingAnimationIsActiveForTesting,
                "idle Grok must not play the thinking sprite, backend=\(backend)"
            )
            XCTAssertFalse(
                controller.nativeCodexAnimationIsRotatingForTesting,
                "idle Grok must not spin the bitmap rotator, backend=\(backend)"
            )
            XCTAssertFalse(
                controller.nativeCodexAnimationIsActiveForTesting,
                "idle Grok must not install native rotation, backend=\(backend)"
            )

            controller.updateActivity(
                activeClient: .grok,
                codexTaskRunning: false,
                claudeTaskRunning: false,
                grokTaskRunning: true,
                animationEnabled: true
            )
            XCTAssertTrue(
                controller.menuBarSourceImageForTesting === spark,
                "running Grok must keep the spark source, backend=\(backend)"
            )
            XCTAssertTrue(
                controller.grokThinkingAnimationIsActiveForTesting,
                "running Grok must play the thinking sprite, backend=\(backend)"
            )
            XCTAssertFalse(
                controller.nativeCodexAnimationIsRotatingForTesting,
                "running Grok must not rotate the spark, backend=\(backend)"
            )
            XCTAssertFalse(
                controller.nativeCodexAnimationIsActiveForTesting,
                "running Grok must not install Codex rotation, backend=\(backend)"
            )
            let buttonImage = try XCTUnwrap(controller.menuBarButtonImageForTesting)
            XCTAssertTrue(
                buttonImage !== controller.cachedMenuBarTextBitmapForTesting,
                "Grok must not use a text-only replicant bitmap, backend=\(backend)"
            )
            switch backend {
            case .stableBitmap:
                XCTAssertNotNil(controller.grokThinkingStableImageForTesting)
                XCTAssertEqual(
                    controller.grokThinkingStableFrameCountForTesting,
                    GrokThinkingAnimationTiming.frameCount
                )
                XCTAssertNil(controller.grokThinkingAnimationHostForTesting?.superview)
            case .nativeCoreAnimation:
                XCTAssertTrue(
                    buttonImage === controller.cachedStaticMenuBarContentBitmapForTesting,
                    "Performance/G must keep the complete static Grok+text bitmap"
                )
                XCTAssertNotNil(controller.grokThinkingAnimationHostForTesting?.superview)
                XCTAssertEqual(
                    controller.grokThinkingAnimationHostForTesting?.timing.frameCount,
                    GrokThinkingAnimationTiming.frameCount
                )
                XCTAssertEqual(
                    controller.grokThinkingAnimationHostForTesting?.timing.restingFrameIndex,
                    GrokThinkingAnimationTiming.restingFrameIndex
                )
            }

            controller.updateActivity(
                activeClient: .grok,
                codexTaskRunning: false,
                claudeTaskRunning: false,
                grokTaskRunning: true,
                animationEnabled: false
            )
            XCTAssertTrue(
                controller.menuBarSourceImageForTesting === spark,
                "animation toggle must keep the static Grok icon, backend=\(backend)"
            )
            XCTAssertFalse(
                controller.grokThinkingAnimationIsActiveForTesting,
                "animation toggle must stop the thinking sprite, backend=\(backend)"
            )

            controller.updateActivity(
                activeClient: .grok,
                codexTaskRunning: false,
                claudeTaskRunning: false,
                grokTaskRunning: false,
                animationEnabled: true
            )
            XCTAssertTrue(
                controller.menuBarSourceImageForTesting === spark,
                "completed Grok must restore the spark, backend=\(backend)"
            )
            XCTAssertFalse(
                controller.grokThinkingAnimationIsActiveForTesting,
                "completed Grok must stop the sprite, backend=\(backend)"
            )
        }
    }

    @MainActor
    func testGrokAnimationModeSwitchFollowsMenuBarBackend() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Grok sprite animation is disabled by the system reduce-motion setting"
        )
        let controller = makeController(codexAnimationBackend: .nativeCoreAnimation)
        defer { controller.teardown() }
        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        controller.start(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )
        let spark = makeSolidImage(
            size: NSSize(width: 16, height: 16),
            red: 0.1,
            green: 0.1,
            blue: 0.1
        )
        spark.isTemplate = true
        let sprite = makeSolidImage(
            size: NSSize(
                width: 16,
                height: 16 * CGFloat(GrokThinkingAnimationTiming.frameCount)
            ),
            red: 0.95,
            green: 0.95,
            blue: 0.95
        )
        sprite.isTemplate = true
        controller.setGrokIconsForTesting(idle: spark, thinking: sprite)
        controller.updateActivity(
            activeClient: .grok,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            grokTaskRunning: true,
            animationEnabled: true
        )
        XCTAssertEqual(controller.effectiveCodexAnimationBackendForTesting, .nativeCoreAnimation)
        XCTAssertTrue(controller.grokThinkingAnimationIsActiveForTesting)
        XCTAssertNotNil(controller.grokThinkingAnimationHostForTesting?.superview)
        XCTAssertEqual(
            controller.grokThinkingAnimationHostForTesting?.timing.restingFrameIndex,
            15
        )
        XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        let buttonImage = try XCTUnwrap(controller.menuBarButtonImageForTesting)
        XCTAssertTrue(buttonImage === controller.cachedStaticMenuBarContentBitmapForTesting)
        XCTAssertTrue(buttonImage !== controller.cachedMenuBarTextBitmapForTesting)

        controller.setCodexAnimationBackend(.stableBitmap)
        XCTAssertEqual(controller.effectiveCodexAnimationBackendForTesting, .stableBitmap)
        XCTAssertTrue(controller.grokThinkingAnimationIsActiveForTesting)
        XCTAssertNil(controller.grokThinkingAnimationHostForTesting?.superview)
        XCTAssertNotNil(controller.grokThinkingStableImageForTesting)
        XCTAssertEqual(
            controller.grokThinkingStableFrameCountForTesting,
            GrokThinkingAnimationTiming.frameCount
        )
        XCTAssertTrue(
            controller.menuBarButtonImageForTesting
                !== controller.cachedMenuBarTextBitmapForTesting
        )
        XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)

        controller.setCodexAnimationBackend(.nativeCoreAnimation)
        XCTAssertEqual(controller.effectiveCodexAnimationBackendForTesting, .nativeCoreAnimation)
        XCTAssertTrue(controller.grokThinkingAnimationIsActiveForTesting)
        XCTAssertNotNil(controller.grokThinkingAnimationHostForTesting?.superview)
        XCTAssertTrue(
            controller.menuBarButtonImageForTesting
                === controller.cachedStaticMenuBarContentBitmapForTesting
        )
        XCTAssertTrue(
            controller.menuBarButtonImageForTesting
                !== controller.cachedMenuBarTextBitmapForTesting
        )
    }

    @MainActor
    func testCodexRunningThroughClaudeToCodexIdleRestoresSourceForBothBackends() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Codex animation is disabled by the system reduce-motion setting"
        )

        for backend in [MenuBarCodexAnimationBackend.stableBitmap, .nativeCoreAnimation] {
            let controller = makeController(codexAnimationBackend: backend)

            let snapshot = Snapshot.balance(
                "Provider",
                80,
                "USD",
                nil,
                Date(timeIntervalSince1970: 1_700_000_000)
            )
            controller.start(
                snapshot: snapshot,
                refreshDate: snapshot.date,
                menuInput: makeMenuInput(),
                settings: makeSettings()
            )

            let codexIcon = makeSolidImage(
                size: NSSize(width: 16, height: 16),
                red: 0.2,
                green: 0.4,
                blue: 0.8
            )
            codexIcon.isTemplate = true
            let claudeIcon = makeSolidImage(
                size: NSSize(width: 16, height: 16),
                red: 0.9,
                green: 0.5,
                blue: 0.2
            )
            claudeIcon.isTemplate = true
            let claudeSprite = makeSolidImage(
                size: NSSize(width: 16, height: 144),
                red: 0.9,
                green: 0.5,
                blue: 0.2
            )
            claudeSprite.isTemplate = true
            controller.setCodexIconForTesting(codexIcon)
            controller.setClaudeAnimationAssetsForTesting(
                staticImage: claudeIcon,
                spriteImage: claudeSprite
            )

            controller.updateActivity(
                activeClient: .codex,
                codexTaskRunning: true,
                claudeTaskRunning: false,
                animationEnabled: true
            )
            XCTAssertTrue(controller.menuBarSourceImageForTesting === codexIcon)
            switch backend {
            case .stableBitmap:
                XCTAssertTrue(controller.nativeCodexAnimationIsRotatingForTesting)
            case .nativeCoreAnimation:
                XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
                XCTAssertTrue(controller.nativeCodexAnimationIsActiveForTesting)
            }

            controller.updateActivity(
                activeClient: .claude,
                codexTaskRunning: true,
                claudeTaskRunning: false,
                animationEnabled: true
            )
            XCTAssertTrue(
                controller.menuBarSourceImageForTesting === claudeIcon,
                "Codex to Claude must immediately install Claude source"
            )
            XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
            XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)

            controller.updateActivity(
                activeClient: .codex,
                codexTaskRunning: false,
                claudeTaskRunning: false,
                animationEnabled: true
            )
            XCTAssertTrue(
                controller.menuBarSourceImageForTesting === codexIcon,
                "idle Codex must reclaim source ownership after running Codex"
            )
            XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
            XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
            XCTAssertFalse(controller.claudeThinkingAnimationIsActiveForTesting)

            controller.teardown()
        }
    }

    @MainActor
    func testCachedClientRoundTripReactivatesRunningCodexExactlyOnceForBothBackends() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Codex animation is disabled by the system reduce-motion setting"
        )

        for backend in [MenuBarCodexAnimationBackend.stableBitmap, .nativeCoreAnimation] {
            let controller = makeController(codexAnimationBackend: backend)
            let snapshot = Snapshot.balance(
                "Provider",
                80,
                "USD",
                nil,
                Date(timeIntervalSince1970: 1_700_000_000)
            )
            let settings = makeSettings()
            controller.start(
                snapshot: snapshot,
                refreshDate: snapshot.date,
                menuInput: makeMenuInput(activeClient: .codex),
                settings: settings
            )

            let codexIcon = makeSolidImage(
                size: NSSize(width: 16, height: 16),
                red: 0.2,
                green: 0.4,
                blue: 0.8
            )
            codexIcon.isTemplate = true
            let claudeIcon = makeSolidImage(
                size: NSSize(width: 16, height: 16),
                red: 0.9,
                green: 0.5,
                blue: 0.2
            )
            claudeIcon.isTemplate = true
            let claudeSprite = makeSolidImage(
                size: NSSize(width: 16, height: 144),
                red: 0.9,
                green: 0.5,
                blue: 0.2
            )
            claudeSprite.isTemplate = true
            controller.setCodexIconForTesting(codexIcon)
            controller.setClaudeAnimationAssetsForTesting(
                staticImage: claudeIcon,
                spriteImage: claudeSprite
            )

            controller.updateActivity(
                activeClient: .codex,
                codexTaskRunning: true,
                claudeTaskRunning: false,
                animationEnabled: true
            )
            let firstStableTimer = controller.stableCodexAnimationTimerForTesting
            let nativeHost = controller.nativeCodexAnimationHostForTesting
            XCTAssertEqual(
                controller.nativeCodexAnimationInstallCountForTesting,
                backend == .nativeCoreAnimation ? 1 : 0
            )

            controller.updateActivity(
                activeClient: .claude,
                codexTaskRunning: true,
                claudeTaskRunning: false,
                animationEnabled: true,
                layout: false
            )
            XCTAssertTrue(controller.menuBarSourceImageForTesting === claudeIcon)
            XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
            XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
            XCTAssertFalse(firstStableTimer?.isValid ?? false)
            controller.update(
                snapshot: snapshot,
                refreshDate: snapshot.date,
                menuInput: makeMenuInput(activeClient: .claude),
                settings: settings
            )

            controller.updateActivity(
                activeClient: .codex,
                codexTaskRunning: true,
                claudeTaskRunning: false,
                animationEnabled: true,
                layout: false
            )
            XCTAssertTrue(controller.menuBarSourceImageForTesting === codexIcon)
            XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
            XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
            controller.update(
                snapshot: snapshot,
                refreshDate: snapshot.date,
                menuInput: makeMenuInput(activeClient: .codex),
                settings: settings
            )

            switch backend {
            case .stableBitmap:
                let resumedTimer = try XCTUnwrap(controller.stableCodexAnimationTimerForTesting)
                XCTAssertTrue(resumedTimer.isValid)
                XCTAssertTrue(controller.nativeCodexAnimationIsRotatingForTesting)
                XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
                controller.update(
                    snapshot: snapshot,
                    refreshDate: snapshot.date,
                    menuInput: makeMenuInput(activeClient: .codex),
                    settings: settings
                )
                XCTAssertTrue(controller.stableCodexAnimationTimerForTesting === resumedTimer)
            case .nativeCoreAnimation:
                XCTAssertTrue(controller.nativeCodexAnimationHostForTesting === nativeHost)
                XCTAssertTrue(controller.nativeCodexAnimationIsActiveForTesting)
                XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
                XCTAssertEqual(controller.nativeCodexAnimationInstallCountForTesting, 2)
                controller.update(
                    snapshot: snapshot,
                    refreshDate: snapshot.date,
                    menuInput: makeMenuInput(activeClient: .codex),
                    settings: settings
                )
                XCTAssertEqual(controller.nativeCodexAnimationInstallCountForTesting, 2)
            }

            controller.updateActivity(
                activeClient: .codex,
                codexTaskRunning: false,
                claudeTaskRunning: false,
                animationEnabled: true
            )
            XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
            XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)

            controller.updateActivity(
                activeClient: .claude,
                codexTaskRunning: false,
                claudeTaskRunning: false,
                animationEnabled: true,
                layout: false
            )
            controller.update(
                snapshot: snapshot,
                refreshDate: snapshot.date,
                menuInput: makeMenuInput(activeClient: .claude),
                settings: settings
            )
            controller.updateActivity(
                activeClient: .codex,
                codexTaskRunning: false,
                claudeTaskRunning: false,
                animationEnabled: true,
                layout: false
            )
            controller.update(
                snapshot: snapshot,
                refreshDate: snapshot.date,
                menuInput: makeMenuInput(activeClient: .codex),
                settings: settings
            )
            XCTAssertTrue(controller.menuBarSourceImageForTesting === codexIcon)
            XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
            XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)

            controller.updateActivity(
                activeClient: .codex,
                codexTaskRunning: true,
                claudeTaskRunning: false,
                animationEnabled: true
            )
            switch backend {
            case .stableBitmap:
                let restartedTimer = try XCTUnwrap(controller.stableCodexAnimationTimerForTesting)
                XCTAssertTrue(restartedTimer.isValid)
                XCTAssertTrue(controller.nativeCodexAnimationIsRotatingForTesting)
            case .nativeCoreAnimation:
                XCTAssertTrue(controller.nativeCodexAnimationIsActiveForTesting)
                XCTAssertEqual(controller.nativeCodexAnimationInstallCountForTesting, 3)
            }

            controller.teardown()
        }
    }

    @MainActor
    func testCodexAnimationModeSwitchIsImmediateAndKeepsExactlyOneBackendActive() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Codex animation is disabled by the system reduce-motion setting"
        )
        let controller = makeController(codexAnimationBackend: .nativeCoreAnimation)
        defer { controller.teardown() }
        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        let settings = makeSettings()
        controller.start(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: makeMenuInput(),
            settings: settings
        )
        let icon = makeSolidImage(size: NSSize(width: 16, height: 16), red: 0.2, green: 0.4, blue: 0.8)
        icon.isTemplate = true
        controller.setCodexIconForTesting(icon)
        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: true,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        let host = try XCTUnwrap(controller.nativeCodexAnimationHostForTesting)
        XCTAssertEqual(controller.effectiveCodexAnimationBackendForTesting, .nativeCoreAnimation)
        XCTAssertTrue(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)

        controller.setCodexAnimationBackend(.stableBitmap)
        XCTAssertEqual(controller.preferredCodexAnimationBackendForTesting, .stableBitmap)
        XCTAssertEqual(controller.effectiveCodexAnimationBackendForTesting, .stableBitmap)
        XCTAssertFalse(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertNil(host.superview)
        XCTAssertNil(host.rotationAnimationForTesting)
        XCTAssertTrue(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertEqual(controller.stableCodexAnimationFrameCountForTesting, 36)

        controller.setCodexAnimationBackend(.nativeCoreAnimation)
        XCTAssertEqual(controller.preferredCodexAnimationBackendForTesting, .nativeCoreAnimation)
        XCTAssertEqual(controller.effectiveCodexAnimationBackendForTesting, .nativeCoreAnimation)
        XCTAssertTrue(controller.nativeCodexAnimationIsActiveForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertTrue(
            controller.nativeCodexAnimationHostForTesting?.rotationAnimationForTesting != nil
        )
        XCTAssertFalse(controller.codexAnimationFallbackActiveForTesting)
    }

    @MainActor
    func testEfficientModeFailureFallsBackTemporarilyWithoutChangingPreference() throws {
        try XCTSkipUnless(
            !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
            "Codex animation is disabled by the system reduce-motion setting"
        )
        var fallbackTransitions: [Bool] = []
        let controller = StatusItemController(
            actions: StatusItemController.Actions(
                manualRefresh: {},
                openDashboard: {},
                openChatGPT: {},
                openCCSwitch: {},
                quit: {},
                switchProvider: { _ in },
                openProviderWebsite: {},
                openStatusLink: { _ in },
                iconChanged: { _ in },
                animationFallbackChanged: { fallbackTransitions.append($0) }
            ),
            codexAnimationBackend: .nativeCoreAnimation,
            forceNativeCodexAnimationFailureForTesting: true
        )
        defer { controller.teardown() }
        let snapshot = Snapshot.balance(
            "Provider",
            80,
            "USD",
            nil,
            Date(timeIntervalSince1970: 1_700_000_000)
        )
        controller.start(
            snapshot: snapshot,
            refreshDate: snapshot.date,
            menuInput: makeMenuInput(),
            settings: makeSettings()
        )
        let icon = makeSolidImage(size: NSSize(width: 16, height: 16), red: 0.2, green: 0.4, blue: 0.8)
        icon.isTemplate = true
        controller.setCodexIconForTesting(icon)
        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: true,
            claudeTaskRunning: false,
            animationEnabled: true
        )

        XCTAssertEqual(controller.preferredCodexAnimationBackendForTesting, .nativeCoreAnimation)
        XCTAssertEqual(controller.effectiveCodexAnimationBackendForTesting, .stableBitmap)
        XCTAssertTrue(controller.codexAnimationFallbackActiveForTesting)
        XCTAssertTrue(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertEqual(fallbackTransitions, [true])

        controller.updateActivity(
            activeClient: .codex,
            codexTaskRunning: false,
            claudeTaskRunning: false,
            animationEnabled: true
        )
        XCTAssertEqual(controller.effectiveCodexAnimationBackendForTesting, .nativeCoreAnimation)
        XCTAssertFalse(controller.codexAnimationFallbackActiveForTesting)
        XCTAssertFalse(controller.nativeCodexAnimationIsRotatingForTesting)
        XCTAssertEqual(fallbackTransitions, [true, false])
    }

    private func assertSourceIconCutoutIfHostIsSibling(
        _ controller: StatusItemController,
        host: MenuBarNativeAnimatedIconHostView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        XCTAssertNotNil(host.superview, "running native host must be attached", file: file, line: line)
        if host.superview is NSStatusBarButton {
            XCTAssertNil(
                controller.nativeCodexSourceIconMaskForTesting,
                "a button-child host cannot use the source icon cutout",
                file: file,
                line: line
            )
            return
        }
        let mask = try XCTUnwrap(
            controller.nativeCodexSourceIconMaskForTesting,
            "a sibling host must clip the source static GPT",
            file: file,
            line: line
        )
        XCTAssertEqual(mask.fillRule, .evenOdd, file: file, line: line)
        XCTAssertNotNil(mask.path, file: file, line: line)
    }

    private func makeSolidImage(
        size: NSSize,
        red: CGFloat,
        green: CGFloat,
        blue: CGFloat
    ) -> NSImage {
        NSImage(size: size, flipped: true) { rect in
            NSColor(
                calibratedRed: red,
                green: green,
                blue: blue,
                alpha: 1
            ).setFill()
            rect.fill()
            return true
        }
    }

    private func makeController(
        codexAnimationBackend: MenuBarCodexAnimationBackend = .stableBitmap,
        forceNativeCodexAnimationFailureForTesting: Bool = false,
        openDashboard: @escaping () -> Void = {},
        openChatGPT: @escaping () -> Void = {},
        openCCSwitch: @escaping () -> Void = {},
        openStatusLink: @escaping (URL) -> Void = { _ in },
        shortVersion: String? = nil,
        isDevBuild: Bool = false,
        buildPR: String? = nil,
        openAbout: @escaping () -> Void = {},
        copyText: @escaping (String) -> Void = { _ in }
    ) -> StatusItemController {
        StatusItemController(
            actions: StatusItemController.Actions(
                manualRefresh: {},
                openDashboard: openDashboard,
                openChatGPT: openChatGPT,
                openCCSwitch: openCCSwitch,
                quit: {},
                switchProvider: { _ in },
                openProviderWebsite: {},
                openStatusLink: openStatusLink,
                iconChanged: { _ in },
                openAbout: openAbout,
                copyText: copyText
            ),
            versionMenu: .init(buildVersion: .init(shortVersion: shortVersion, isDevBuild: isDevBuild, buildPR: buildPR)),
            codexAnimationBackend: codexAnimationBackend,
            forceNativeCodexAnimationFailureForTesting: forceNativeCodexAnimationFailureForTesting
        )
    }

    private func providerTitle(in card: NSView) throws -> (view: NSView, label: NSTextField) {
        func findTitle(in view: NSView) -> NSView? {
            if view.identifier?.rawValue == "overview.providerTitle" { return view }
            return view.subviews.lazy.compactMap { findTitle(in: $0) }.first
        }
        let view = try XCTUnwrap(findTitle(in: card))
        let label = try XCTUnwrap((view as? AccountMarqueeView)?.accountLabel ?? view as? NSTextField)
        return (view, label)
    }

    private func makeMenuInput(
        activeClient: AssistantClient = .codex,
        showQuickSwitchMenu: Bool = false,
        showOpenChatGPTMenu: Bool = false,
        quickSwitchSummaries: [String: String]? = nil,
        showOpenCCSwitchMenu: Bool = false,
        showStatusMenu: Bool = false,
        isCCSwitchInstalled: Bool = true,
        quickSwitchAvailable: Bool = true,
        showsAvailableUpdateBadge: Bool = false,
        notificationRemindersEnabled: Bool = false,
        notificationPauseTime: String? = nil,
        notificationPauseMode: BalanceNotificationPauseMode? = nil
    ) -> StatusItemController.MenuInput {
        StatusItemController.MenuInput(
            choices: showQuickSwitchMenu
                ? [ProviderChoice(id: "provider", name: "Provider", isCurrent: true)]
                : [],
            quickSwitchSummaries: quickSwitchSummaries ?? (showQuickSwitchMenu ? ["provider": "$1.00"] : [:]),
            activeClient: activeClient,
            openAIAccount: nil,
            statusLinks: [],
            showQuickSwitchMenu: showQuickSwitchMenu,
            showOpenChatGPTMenu: showOpenChatGPTMenu,
            showOpenCCSwitchMenu: showOpenCCSwitchMenu,
            isCCSwitchInstalled: isCCSwitchInstalled,
            quickSwitchAvailable: quickSwitchAvailable,
            showStatusMenu: showStatusMenu,
            showsAvailableUpdateBadge: showsAvailableUpdateBadge,
            notificationRemindersEnabled: notificationRemindersEnabled,
            notificationPauseTime: notificationPauseTime,
            notificationPauseMode: notificationPauseMode
        )
    }

    @MainActor
    func testLocalOfficialMenuHidesQuickSwitchAndOffersDownload() {
        let controller = makeController()
        defer { controller.teardown() }
        let direct = makeMenuInput(showQuickSwitchMenu: true, showOpenCCSwitchMenu: true)
        let local = makeMenuInput(showQuickSwitchMenu: true, showOpenCCSwitchMenu: true,
                                  isCCSwitchInstalled: false, quickSwitchAvailable: false)
        XCTAssertNotEqual(direct, local)
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: direct, settings: makeSettings())
        controller.updateMenu(input: local)
        let titles = controller.menuItemsForTesting.map(\.title)
        XCTAssertTrue(titles.contains(tr(.keyStatusItemControllerDownloadCcSwitch)))
        XCTAssertFalse(titles.contains(tr(.keyStatusItemControllerQuickSwitch)))
    }

    private func openCurrentAgentMenuItem(
        in controller: StatusItemController
    ) -> NSMenuItem? {
        let titles: Set<String> = [
            tr(.keyStatusItemControllerOpenChatgpt),
            tr(.keyStatusItemControllerOpenGrok),
            tr(.keyStatusItemControllerOpenClaude)
        ]
        return controller.menuItemsForTesting.first { titles.contains($0.title) }
    }

    private func makeSettings(
        rightClickAction: MenuBarRightClickAction = .defaultValue,
        reverseMouseButtons: Bool = false
    ) -> StatusItemController.MenuBarSettings {
        StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true,
            rightClickAction: rightClickAction,
            reverseMouseButtons: reverseMouseButtons
        )
    }

    private func makeMouseEvent(
        _ type: NSEvent.EventType,
        modifiers: NSEvent.ModifierFlags = []
    ) -> NSEvent {
        NSEvent.mouseEvent(
            with: type,
            location: NSPoint(x: 1, y: 1),
            modifierFlags: modifiers,
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        )!
    }

    private func makeVisualSignature(
        primaryText: String = "…",
        sourceFrames: [NSImage],
        contentFrame: NSRect = NSRect(x: 0, y: 0, width: 56, height: 22),
        appearance: String = "aqua",
        sourceProviderIdentity: String = "provider"
    ) -> MenuBarBitmapAnimationVisualSignature {
        MenuBarBitmapAnimationVisualSignature(
            primaryText: primaryText,
            secondaryText: "reset",
            primaryFont: "Monospaced|13.0|1",
            secondaryFont: "Monospaced|10.4|1",
            contentFrame: contentFrame,
            iconSlotFrame: NSRect(x: 0, y: 3, width: 18, height: 18),
            iconFrame: NSRect(x: 0, y: 3, width: 18, height: 18),
            textFrame: NSRect(x: 24, y: 1, width: 32, height: 20),
            contentBounds: contentFrame,
            iconSlotBounds: NSRect(x: 0, y: 0, width: 18, height: 18),
            iconBounds: NSRect(x: 0, y: 0, width: 18, height: 18),
            textBounds: NSRect(x: 0, y: 0, width: 32, height: 20),
            bitmapBounds: NSRect(x: 0, y: 0, width: 56, height: 22),
            bitmapFrame: NSRect(x: 0, y: 0, width: 56, height: 22),
            buttonBounds: NSRect(x: 0, y: 0, width: 56, height: 22),
            placement: MenuBarBitmapImagePlacement(
                canonicalBounds: NSRect(x: 0, y: 0, width: 56, height: 22),
                imageDestinationRect: NSRect(x: 0, y: 0, width: 56, height: 22)
            ),
            backingScale: 2,
            iconVisible: true,
            textVisible: true,
            primaryVisible: true,
            secondaryVisible: true,
            sourceImageIdentity: sourceFrames.first.map(ObjectIdentifier.init),
            sourceImageSize: NSSize(width: 16, height: 16),
            sourceImageIsTemplate: true,
            sourceFrameIdentities: sourceFrames.map(ObjectIdentifier.init),
            sourceProviderIdentity: sourceProviderIdentity,
            activeClient: .codex,
            effectiveSnapshot: MenuBarBitmapAnimationSnapshotSignature(
                kind: "official",
                provider: sourceProviderIdentity,
                amount: 80,
                unit: "%",
                message: "reset",
                primaryText: primaryText,
                secondaryText: "reset"
            ),
            appearance: appearance,
            iconOffsetX: 0,
            iconOffsetY: 0,
            amountOffsetX: 0,
            amountOffsetY: 0,
            horizontalPadding: 6,
            widthAdjustment: 0,
            showReset: true,
            buttonImagePosition: 1,
            buttonImageScaling: 2
        )
    }
}


extension StatusItemControllerTests {
    @MainActor
    func testOfficial429ReformatsExistingErrorCardsAndStaleTooltipsWhenDisplayZoneChanges() throws {
        let until = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-01T12:34:00Z"))
        let fetchedAt = until.addingTimeInterval(-300)
        let utc = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let system = AppTimeZoneSelection.system.resolved(systemTimeZone: utc)
        let shanghai = AppTimeZoneSelection.region(identifier: "Asia/Shanghai").resolved(systemTimeZone: utc)
        let settings: (TimeZone) -> StatusItemController.MenuBarSettings = { zone in
            .init(showIcon: true, showAmount: true, showReset: true, horizontalPadding: 6,
                keepMenuOpenAfterRefresh: true, displayTimeZone: zone)
        }
        let reason = tr(.keyProviderRefreshCoordinatorOfficialRateLimited)
        func descendants(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(descendants) }
        for (client, aggregated) in [(AssistantClient.claude, false), (.codex, false), (.codex, true)] {
            for retainedQuota in [false, true] {
                let controller = makeController()
                defer { controller.teardown() }
                var snapshot = retainedQuota
                    ? Snapshot.official(client.displayName, 86, "5h", "1h", fetchedAt, windows: [
                        .init(kind: .fiveHour, remaining: 86, label: "5h", daysText: "5h", reset: "1h", durationSeconds: 18_000),
                    ])
                    : .providerError(client.displayName, reason: reason, cachedBalance: nil)
                snapshot.officialRetryAt = until
                if client == .claude { snapshot.quotaStatus = .error(at: retainedQuota ? fetchedAt : nil, source: .oauthAPI) }
                if client == .codex, !aggregated { snapshot.failureClient = .codex }
                if retainedQuota, !aggregated { snapshot.staleReason = reason }
                let input: StatusItemController.MenuInput
                if aggregated {
                    let entry = AggregatedProviderEntry(source: ProviderSummarySource(id: "official", name: "Codex",
                        isOfficial: true, query: nil, officialAccessToken: nil), role: .default)
                    let display = AggregatedProviderDisplay(entry: entry,
                        identity: .init(providerID: "official", accountScope: "fixture", configurationRevision: "fixture"),
                        snapshot: snapshot, account: nil, status: retainedQuota ? .stale : .error,
                        reason: reason, fetchedAt: retainedQuota ? fetchedAt : nil)
                    input = .init(choices: [], quickSwitchSummaries: [:], activeClient: .codex, openAIAccount: nil,
                        statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false,
                        showStatusMenu: false, aggregatedProviders: [display])
                } else {
                    input = makeMenuInput(activeClient: client)
                }
                let refreshDate = retainedQuota ? fetchedAt : nil
                controller.start(snapshot: snapshot, refreshDate: refreshDate, menuInput: input, settings: settings(system))
                let menu = controller.statusMenuForTesting
                if retainedQuota { controller.menuWillOpen(menu) }
                defer { if retainedQuota { controller.menuDidClose(menu) } }

                func renderedReason() throws -> String {
                    let root = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
                    let views = descendants((root as? NSScrollView)?.documentView ?? root)
                    if retainedQuota {
                        let refreshTime = try XCTUnwrap(views.first { $0.identifier?.rawValue == "overview.refreshTime" })
                        return try XCTUnwrap(refreshTime.toolTip)
                    }
                    if let failure = views.compactMap({ $0 as? FailureStateView }).first { return failure.reasonForTesting }
                    return try XCTUnwrap(views.compactMap { ($0 as? NSTextField)?.stringValue }.first { $0.contains("HTTP 429") })
                }
                XCTAssertTrue(try renderedReason().contains("12:34"))
                controller.update(snapshot: snapshot, refreshDate: refreshDate, menuInput: input, settings: settings(shanghai))
                let updated = try renderedReason()
                XCTAssertTrue(updated.contains("20:34"), "\(client), aggregated=\(aggregated), retained=\(retainedQuota): \(updated)")
                XCTAssertFalse(updated.contains("12:34"))
            }
        }
    }

    @MainActor
    func testMenuRefreshTimestampReformatsExistingSnapshotAfterZoneChange() throws {
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-01-01T23:30:00Z"))
        let snapshot = Snapshot.balance("Test", 10, "USD", nil, date)
        let controller = makeController()
        defer { controller.teardown() }
        let settings: (Int) -> StatusItemController.MenuBarSettings = { minutes in
            .init(showIcon: true, showAmount: true, showReset: true, horizontalPadding: 6, keepMenuOpenAfterRefresh: true, displayTimeZone: AppTimeZoneSelection.fixedOffset(minutes: minutes).resolved())
        }
        controller.start(snapshot: snapshot, refreshDate: date, menuInput: makeMenuInput(), settings: settings(0))
        func texts(_ view: NSView) -> [String] {
            (view as? NSTextField).map { [$0.stringValue] } ?? view.subviews.flatMap(texts)
        }
        let before = controller.menuItemsForTesting.compactMap(\.view).flatMap(texts)
        XCTAssertTrue(before.contains("23:30:00"))
        controller.update(snapshot: snapshot, refreshDate: date, menuInput: makeMenuInput(), settings: settings(345))
        let after = controller.menuItemsForTesting.compactMap(\.view).flatMap(texts)
        XCTAssertTrue(after.contains("05:15:00"))
        XCTAssertFalse(after.contains("23:30:00"))
    }
}

extension StatusItemControllerTests {
    private func aggregationInput(count: Int, amount: Double = 4.73, date: Date = Date(timeIntervalSince1970: 1_700_000_000), summaries: [String: String] = [:], choices: [ProviderChoice]? = nil, notes: [Int: String] = [:], showStatusMenu: Bool = false) -> StatusItemController.MenuInput {
        let displays = (0..<count).map { index -> AggregatedProviderDisplay in
            let id = "provider-\(index)"
            return AggregatedProviderDisplay(
                entry: AggregatedProviderEntry(source: ProviderSummarySource(id: id, name: "provider-\(index)",
                    isOfficial: false, query: nil, officialAccessToken: nil, notes: notes[index]), role: index == 0 ? .default : .member),
                identity: AggregationDisplayIdentity(providerID: id, accountScope: id, configurationRevision: "fixture"),
                snapshot: .balance("tokenshop", amount + Double(index), index == 1 ? "CNY" : "USD", nil, date, progressPercentage: nil),
                account: nil, status: .fresh, reason: nil, fetchedAt: date)
        }
        return StatusItemController.MenuInput(choices: choices ?? [ProviderChoice(id: "provider-0", name: "tokenshop", isCurrent: true)],
            quickSwitchSummaries: summaries, activeClient: .codex, openAIAccount: nil, statusLinks: [],
            showQuickSwitchMenu: true, showOpenChatGPTMenu: true, showOpenCCSwitchMenu: true, showStatusMenu: showStatusMenu,
            aggregatedProviders: displays, aggregationQuickSwitchBlocked: count > 0)
    }

    @MainActor
    func testAggregationUsesOneMenuViewWithSixDistinctBoundedCardsAndNativeFooter() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 6), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let scroll = try XCTUnwrap(menu.items.first?.view as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertEqual(document.subviews.count, 6)
        XCTAssertEqual(Set(document.subviews.compactMap { $0.identifier?.rawValue }).count, 6)
        XCTAssertLessThanOrEqual(scroll.frame.height, document.frame.height)
        XCTAssertLessThan(scroll.frame.height, NSScreen.main?.visibleFrame.height ?? 1000)
        XCTAssertTrue(menu.items.contains { $0.action != nil && $0.view == nil })
        let submenu = try XCTUnwrap(menu.items.first { $0.title == tr(.keyStatusItemControllerQuickSwitch) }?.submenu)
        XCTAssertTrue(submenu.items.filter { $0.representedObject is String }.allSatisfy { !$0.isEnabled && $0.state == .off })
        XCTAssertTrue(submenu.items.contains { $0.title == tr(.keyAggregationManageInCCSwitch) })
        for card in document.subviews {
            XCTAssertGreaterThan(card.frame.height, 60)
            XCTAssertEqual(card.frame.width, OpenCodexCardLayout.cardWidth)
            XCTAssertTrue(document.bounds.contains(card.frame))
        }
    }

    @MainActor
    func testAggregationValueRefreshKeepsViewsAndScrollWhileUpdatingEveryIdentity() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.overviewNumericReduceMotionForTesting = true
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 12), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        let scroll = try XCTUnwrap(menu.items.first?.view as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let wrappers = document.subviews
        let cards = wrappers.map { $0.subviews.first { $0 is MenuHoverLinkHostView }! }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 20))
        let origin = scroll.contentView.bounds.origin
        controller.updateMenu(input: aggregationInput(count: 12, amount: 14.73))
        XCTAssertTrue(menu.items.first?.view === scroll)
        XCTAssertTrue(zip(wrappers, document.subviews).allSatisfy { $0 === $1 })
        XCTAssertTrue(zip(cards, wrappers.map { $0.subviews.first { $0 is MenuHoverLinkHostView }! }).allSatisfy { $0 === $1 })
        XCTAssertEqual(scroll.contentView.bounds.origin.y, origin.y, accuracy: 0.5)
        func numerics(_ view: NSView) -> [OverviewNumericTextView] {
            (view as? OverviewNumericTextView).map { [$0] } ?? view.subviews.flatMap(numerics)
        }
        let values = cards.flatMap(numerics)
        XCTAssertEqual(values.count, 12)
        XCTAssertEqual(Set(values.compactMap { $0.sample?.identity }).count, 12)
        XCTAssertEqual(Set(values.map(\.currentValue)), Set((0..<12).map { 14.73 + Double($0) }))
        controller.updateMenu(input: aggregationInput(count: 4, amount: 14.73))
        XCTAssertEqual(document.subviews.count, 4)
        XCTAssertTrue(document.subviews.allSatisfy { document.bounds.contains($0.frame) })
    }
}

extension StatusItemControllerTests {
    @MainActor
    func testAggregationExitWhileMenuOpenImmediatelyRestoresSingleCardAndQuickSwitch() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 4), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let originalRoot = menu.items.first?.view
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        controller.updateMenu(input: aggregationInput(count: 0))
        let retained = menu.items.first?.view as? NSScrollView
        XCTAssertNotNil(retained)
        XCTAssertTrue(retained?.documentView is MenuHoverLinkHostView)
        let quick = try XCTUnwrap(menu.items.first { $0.title == tr(.keyStatusItemControllerQuickSwitch) }?.submenu)
        XCTAssertFalse(quick.items.contains { $0.identifier?.rawValue == "aggregation.quickSwitch.hint" })
        XCTAssertTrue(quick.items.filter { $0.representedObject is String }.allSatisfy(\.isEnabled))
        XCTAssertTrue(menu.items.first?.view === originalRoot)
        controller.updateMenu(input: aggregationInput(count: 4))
        XCTAssertTrue(menu.items.first?.view === originalRoot)
        XCTAssertEqual((originalRoot as? NSScrollView)?.documentView?.subviews.count, 4)
    }
}

extension StatusItemControllerTests {
    @MainActor
    func testAggregationRepeatedEqualInputsKeepClosedAndOpenMenusAndNumericUpdatesDoNotReflow() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.overviewNumericReduceMotionForTesting = true
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 12), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let viewport = try XCTUnwrap(menu.items.first?.view)
        let rebuilds = controller.statusMenuRebuildCountForTesting
        let placements = controller.aggregationPlacementCountForTesting
        for _ in 0..<20 { controller.updateMenu(input: aggregationInput(count: 12)) }
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds)
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements)
        XCTAssertTrue(menu.items.first?.view === viewport)
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        for _ in 0..<20 { controller.updateMenu(input: aggregationInput(count: 12)) }
        controller.updateMenu(input: aggregationInput(count: 12, amount: 14.73))
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds)
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements)
        XCTAssertTrue(menu.items.first?.view === viewport)
    }

    @MainActor
    func testAggregationCardsHaveNoBottomStatusSpaceAndStaleHintUsesExistingTimestamp() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let original = aggregationInput(count: 4)
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: original, settings: makeSettings())
        let scroll = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        for wrapper in document.subviews {
            let host = try XCTUnwrap(wrapper.subviews.first { $0 is MenuHoverLinkHostView })
            XCTAssertEqual(host.frame.minY, 0)
            XCTAssertEqual(wrapper.frame.height, host.frame.height, accuracy: 0.5)
            XCTAssertFalse(wrapper.subviews.compactMap { $0 as? NSTextField }.contains { $0.stringValue == "Last updated" })
        }
        var displays = original.aggregatedProviders
        displays[1].status = .stale
        displays[1].reason = "Fixture network failure"
        let staleInput = StatusItemController.MenuInput(choices: original.choices, quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: true, showOpenChatGPTMenu: true,
            showOpenCCSwitchMenu: true, showStatusMenu: false, aggregatedProviders: displays, aggregationQuickSwitchBlocked: true)
        controller.updateMenu(input: staleInput)
        let wrapper = try XCTUnwrap(document.subviews.first { $0.identifier?.rawValue == "aggregation.provider.provider-1" })
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        let time = try XCTUnwrap(fields(wrapper).first { $0.identifier?.rawValue == "overview.refreshTime" })
        XCTAssertTrue(time.stringValue.hasPrefix("⚠︎"))
        XCTAssertTrue(time.toolTip?.contains("Fixture network failure") == true)
        XCTAssertTrue(time.accessibilityLabel()?.contains("Fixture network failure") == true)
        XCTAssertEqual(wrapper.frame.height, wrapper.subviews.first { $0 is MenuHoverLinkHostView }?.frame.height)
    }

    @MainActor
    func testRateLimitedDirectQuotaShowsStaleTimeAndDisablesRefreshUntilWaitEnds() throws {
        var blockedUntil: Date? = Date().addingTimeInterval(120)
        let controller = StatusItemController(actions: .init(manualRefresh: {}, openDashboard: {}, openChatGPT: {},
            openCCSwitch: {}, quit: {}, switchProvider: { _ in }, openProviderWebsite: {}, openStatusLink: { _ in },
            iconChanged: { _ in }, manualRefreshBlockedUntil: { blockedUntil }))
        defer { controller.teardown() }
        let fetchedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let window = OfficialQuotaWindow(kind: .fiveHour, remaining: 86, label: "5h", daysText: "5 hours",
            reset: "1h5m", durationSeconds: 18_000, resetAt: fetchedAt.addingTimeInterval(3_900))
        var snapshot = Snapshot.official("Claude Official", 86, "5h", "1h5m", fetchedAt, windows: [window])
        snapshot.staleReason = "Too many requests (HTTP 429)"
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .claude,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "claude-official")
        controller.start(snapshot: snapshot, refreshDate: fetchedAt, menuInput: input, settings: makeSettings())

        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        let card = try XCTUnwrap(controller.statusMenuForTesting.items.compactMap(\.view).first {
            fields($0).contains { $0.identifier?.rawValue == "overview.refreshTime" }
        })
        let time = try XCTUnwrap(fields(card).first { $0.identifier?.rawValue == "overview.refreshTime" })
        XCTAssertTrue(time.stringValue.hasPrefix("⚠︎ "), "the card keeps the quota and flags the last refresh time")
        XCTAssertEqual(time.textColor, .systemOrange)
        XCTAssertEqual(time.toolTip, "Too many requests (HTTP 429)")
        XCTAssertFalse(fields(card).contains { $0.stringValue.contains("HTTP 429") }, "no error text replaces the quota")

        let refresh = try XCTUnwrap(controller.statusMenuForTesting.items.first { $0.title == tr(.keyStatusItemControllerRefreshNow) })
        XCTAssertFalse(controller.validateMenuItem(refresh), "refresh is greyed out during the rate-limit wait")
        blockedUntil = Date().addingTimeInterval(-1)
        XCTAssertTrue(controller.validateMenuItem(refresh), "available again as soon as the wait ends")
        blockedUntil = nil
        XCTAssertTrue(controller.validateMenuItem(refresh))
    }

    @MainActor
    func testClaudeCardShowsTheStatusSlotAndUpdatesItInPlaceThroughRefreshFailureAndRecovery() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let fetchedAt = Date().addingTimeInterval(-5 * 60 - 10)
        let window = OfficialQuotaWindow(kind: .fiveHour, remaining: 86, label: "5h", daysText: "5 hours",
            reset: "1h5m", durationSeconds: 18_000, resetAt: fetchedAt.addingTimeInterval(3_900))
        var official = Snapshot.official("Claude Official", 86, "5h", "1h5m", fetchedAt, windows: [window])
        official.quotaStatus = .official(at: fetchedAt, source: .mod)
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .claude,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "claude-official")
        let settings = makeSettings()
        controller.start(snapshot: official, refreshDate: fetchedAt, menuInput: input, settings: settings)
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        controller.menuWillOpen(controller.statusMenuForTesting)
        defer { controller.menuDidClose(controller.statusMenuForTesting) }
        func slot() throws -> StatusSlotView {
            XCTAssertTrue(controller.menuItemsForTesting.first?.view === host, "the open menu updates the card in place")
            func find(_ view: NSView) -> StatusSlotView? {
                (view as? StatusSlotView) ?? view.subviews.lazy.compactMap(find).first
            }
            return try XCTUnwrap(find(host))
        }
        // A stale reading reads "5 分钟前 · Mod": its age and source, not a clock time.
        let ageText = String(format: StatusSlotText.appLocalize(.agoMinutes), "5") + " · " + tr(.keyQuotaStatusSourceMod)
        XCTAssertEqual(try slot().textForTesting, ageText)
        XCTAssertEqual(try slot().fontForTesting, .monospacedDigitSystemFont(ofSize: 12, weight: .regular))
        XCTAssertEqual(try slot().identifier?.rawValue, "overview.refreshTime")
        XCTAssertEqual(try slot().frame.size, NSSize(width: StatusSlotView.fixedWidth, height: StatusSlotView.fixedHeight))

        var refreshing = official
        refreshing.quotaStatus = .refreshing
        controller.update(snapshot: refreshing, refreshDate: fetchedAt, menuInput: input, settings: settings)
        XCTAssertEqual(try slot().textForTesting, tr(.keyQuotaStatusRefreshing))

        var failed = official
        failed.quotaStatus = .error(at: fetchedAt, source: .mod)
        failed.staleReason = "Too many requests (HTTP 429)"
        controller.update(snapshot: failed, refreshDate: fetchedAt, menuInput: input, settings: settings)
        let failedAge = StatusSlotAppearance.relativeText(
            from: fetchedAt, now: Date(), localize: StatusSlotText.appLocalize) + " · " + tr(.keyQuotaStatusSourceMod)
        XCTAssertEqual(try slot().textForTesting, "⚠︎ " + failedAge, "a failed read keeps showing the age")
        XCTAssertEqual(try slot().textColorForTesting, .systemOrange)
        XCTAssertTrue(try slot().toolTip?.contains("HTTP 429") == true, "the failure reason joins the hover text")
        XCTAssertTrue(try slot().accessibilityLabel()?.contains("⚠︎") == true)
        XCTAssertNotNil(try slot().accessibilityHelp())

        controller.update(snapshot: official, refreshDate: fetchedAt.addingTimeInterval(60), menuInput: input, settings: settings)
        XCTAssertEqual(try slot().textForTesting, ageText)
        XCTAssertFalse(try slot().toolTip?.contains("HTTP 429") == true, "recovery clears the failure reason")
    }

    @MainActor
    func testAggregationLoadingAndColdErrorUseCompactNonOverlappingRowsWithoutFakeTime() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let source = ProviderSummarySource(id: "api", name: "Fixture API", isOfficial: false,
            query: nil, officialAccessToken: nil, notes: nil)
        let error = Snapshot.providerError(source.name, reason: "Offline", cachedBalance: nil)
        var display = AggregatedProviderDisplay(entry: .init(source: source, role: .default),
            identity: .init(providerID: source.id, accountScope: "fixture", configurationRevision: "fixture"),
            snapshot: error, account: nil, status: .loading, reason: nil, fetchedAt: nil)
        func input() -> StatusItemController.MenuInput {
            .init(choices: [], quickSwitchSummaries: [:], activeClient: .codex, openAIAccount: nil, statusLinks: [],
                showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false,
                showStatusMenu: false, aggregatedProviders: [display])
        }
        func card() throws -> NSView {
            let scroll = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView)
            return try XCTUnwrap(scroll.documentView?.subviews.first?.subviews.first)
        }
        func labels(in card: NSView) -> [NSTextField] { card.subviews.compactMap { $0 as? NSTextField } }

        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input(), settings: makeSettings())
        let loading = try card()
        let title = try XCTUnwrap(labels(in: loading).first { $0.stringValue == source.name })
        let status = try XCTUnwrap(labels(in: loading).first { $0.stringValue == tr(.keyAggregationLoading) })
        XCTAssertEqual(status.textColor, .secondaryLabelColor)
        XCTAssertFalse(labels(in: loading).contains { [tr(.keySnapshotLoadFailed), "—", "--:--:--"].contains($0.stringValue) })
        XCTAssertEqual(loading.frame.height, ErrorCardLayout.minimumCardHeight - 24, accuracy: 0.5)
        XCTAssertEqual(status.frame.minY, 7, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(title.frame.minY - status.frame.maxY, 8)

        display.status = .error
        display.reason = error.message
        controller.update(snapshot: .placeholder, refreshDate: nil, menuInput: input(), settings: makeSettings())
        let failed = try card()
        let detail = try XCTUnwrap(labels(in: failed).first { $0.stringValue == "Offline" })
        let failedStatus = try XCTUnwrap(labels(in: failed).first { $0.stringValue == tr(.keySnapshotLoadFailed) })
        let time = try XCTUnwrap(labels(in: failed).first { $0.identifier?.rawValue == "overview.refreshTime" })
        XCTAssertTrue(time.isHidden)
        XCTAssertTrue(time.stringValue.isEmpty)
        XCTAssertEqual(failed.frame.height, ErrorCardLayout.minimumCardHeight, accuracy: 0.5)
        XCTAssertEqual(detail.frame.minY, 7, accuracy: 0.5)
        XCTAssertGreaterThanOrEqual(failedStatus.frame.minY - detail.frame.maxY, 6)
    }

    @MainActor
    func testColdWalletShowsCredentialErrorWithoutButtonRegardlessOfMemberOrder() throws {
        let keyReason = ProviderRefreshCoordinator.balanceHTTPErrorReason(401, language: .selected)
        let serverReason = ProviderRefreshCoordinator.balanceHTTPErrorReason(503, language: .selected)
        func member(_ id: String, reason: String, configurationError: Bool) -> AggregatedProviderDisplay {
            let source = ProviderSummarySource(id: id, name: "Shared Wallet", isOfficial: false,
                query: nil, officialAccessToken: nil)
            var snapshot = Snapshot.providerError(source.name, reason: reason, cachedBalance: nil)
            snapshot.isBalanceConfigurationError = configurationError
            return .init(entry: .init(source: source, role: .member),
                identity: .init(providerID: id, accountScope: "fixture", configurationRevision: "fixture"),
                snapshot: snapshot, account: nil, status: .error, reason: reason, fetchedAt: nil)
        }
        let server = member("server", reason: serverReason, configurationError: false)
        let auth = member("auth", reason: keyReason, configurationError: true)
        for members in [[server, auth], [auth, server]] {
            let controller = makeController()
            defer { controller.teardown() }
            let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
                openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
                showOpenCCSwitchMenu: false, showStatusMenu: false, aggregatedProviders: members)
            controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input, settings: makeSettings())
            let scroll = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView)
            let document = try XCTUnwrap(scroll.documentView)
            XCTAssertEqual(document.subviews.count, 1, "same-name cold members share a wallet")
            let wallet = try XCTUnwrap(document.subviews.first?.subviews.first)
            let labels = wallet.subviews.compactMap { $0 as? NSTextField }
            XCTAssertTrue(labels.contains { $0.stringValue.replacingOccurrences(of: "\u{200B}", with: "") == keyReason },
                "credential error is required for member order \(members.map(\.entry.providerID))")
            XCTAssertFalse(wallet.subviews.contains { $0 is FailureStateView || $0 is NSButton })
            let time = try XCTUnwrap(wallet.subviews.compactMap { $0 as? NSTextField }.first {
                $0.identifier?.rawValue == "overview.refreshTime"
            })
            XCTAssertTrue(time.isHidden)
            XCTAssertTrue(time.stringValue.isEmpty)
        }
    }

    @MainActor
    func testCachedBalanceFailureKeepsBalanceCardWithReasonSubtitle() throws {
        let website = try XCTUnwrap(URL(string: "https://provider.example/"))
        var openedURLs: [URL] = []
        let controller = makeController(openStatusLink: { openedURLs.append($0) })
        defer { controller.teardown() }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let balance = Snapshot.balance("Fixture API", 42, "USD", website, date, progressPercentage: 100)
        let reason = "Fixture failure (HTTP 403)"
        let error = Snapshot.providerError(balance.provider, reason: reason, cachedBalance: balance)
        controller.start(snapshot: balance, refreshDate: date, menuInput: makeMenuInput(), settings: makeSettings())
        let fresh = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let freshHeight = fresh.frame.height
        let freshAmount = try XCTUnwrap(fresh.subviews.compactMap { $0 as? OverviewNumericTextView }.first)
        XCTAssertEqual(freshAmount.textColor, .labelColor)
        let freshSubtitle = try XCTUnwrap(balanceSubtitle(in: fresh))
        let freshBar = try XCTUnwrap(fresh.subviews.compactMap { $0 as? QuotaProgressView }.first)
        XCTAssertEqual(freshSubtitle.view.frame.minY - freshBar.frame.maxY, 9, accuracy: 0.5)
        controller.start(snapshot: error, refreshDate: date, menuInput: makeMenuInput(), settings: makeSettings())
        let cached = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let cachedAmount = try XCTUnwrap(cached.subviews.compactMap { $0 as? OverviewNumericTextView }.first)
        XCTAssertEqual(cachedAmount.textColor, .secondaryLabelColor)
        // Issue #710: the normal balance card plus a full-width red reason row.
        XCTAssertTrue(cached is MenuHoverLinkHostView, "a kept balance keeps its normal balance layout")
        XCTAssertGreaterThan(cached.frame.height, freshHeight)
        let labels = cached.subviews.compactMap { $0 as? NSTextField }
        let providerLink = try XCTUnwrap(providerTitle(in: cached).label as? HoverLinkTextField)
        providerLink.onActivate?()
        XCTAssertEqual(openedURLs, [website])
        let time = try XCTUnwrap(labels.first { $0.identifier?.rawValue == "overview.refreshTime" })
        XCTAssertTrue(time.stringValue.hasPrefix("⚠︎ "))
        XCTAssertEqual(time.textColor, .systemOrange)
        XCTAssertEqual(time.toolTip, reason)
        XCTAssertFalse(labels.contains { $0.stringValue == tr(.keySnapshotLoadFailed) })
        let subtitle = try XCTUnwrap(balanceSubtitle(in: cached))
        XCTAssertEqual(subtitle.label.stringValue, tr(.keyBalanceRechargeNotRecorded), "the subtitle keeps its usage text")
        let reasonRow = try XCTUnwrap(staleReasonRow(in: cached))
        XCTAssertEqual(reasonRow.stringValue.replacingOccurrences(of: "\u{200B}", with: ""), reason)
        XCTAssertEqual(reasonRow.textColor, .systemRed)
        XCTAssertEqual(reasonRow.frame.width, OpenCodexCardLayout.contentWidth, accuracy: 0.5)
        let directGap = subtitle.view.frame.minY - reasonRow.frame.maxY
        XCTAssertEqual(directGap, 9, accuracy: 0.5)
        let directBar = try XCTUnwrap(cached.subviews.compactMap { $0 as? QuotaProgressView }.first)
        XCTAssertEqual(directBar.percentage, 100)
        XCTAssertEqual(reasonRow.frame.minY - directBar.frame.maxY, 9, accuracy: 0.5)

        XCTAssertFalse(cached.subviews.contains { $0 is FailureStateView || $0 is NSButton })

        controller.update(snapshot: balance, refreshDate: date.addingTimeInterval(60), menuInput: makeMenuInput(), settings: makeSettings())
        let recoveredDirect = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let directAmount = try XCTUnwrap(recoveredDirect.subviews.compactMap { $0 as? OverviewNumericTextView }.first)
        XCTAssertEqual(directAmount.textColor, .labelColor)
        XCTAssertNil(staleReasonRow(in: recoveredDirect))

        let source = ProviderSummarySource(id: "api", name: balance.provider, isOfficial: false,
            query: nil, officialAccessToken: nil)
        let display = AggregatedProviderDisplay(entry: .init(source: source, role: .default),
            identity: .init(providerID: source.id, accountScope: "fixture", configurationRevision: "fixture"),
            snapshot: balance, account: nil, status: .stale, reason: reason, fetchedAt: date)
        let aggregateInput = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, aggregatedProviders: [display])
        let aggregated = makeController()
        defer { aggregated.teardown() }
        aggregated.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregateInput, settings: makeSettings())
        let scroll = try XCTUnwrap(aggregated.statusMenuForTesting.items.first?.view as? NSScrollView)
        let wallet = try XCTUnwrap(scroll.documentView?.subviews.first?.subviews.first)
        XCTAssertTrue(wallet is MenuHoverLinkHostView, "cached wallet keeps its normal balance layout")
        let walletAmount = try XCTUnwrap(wallet.subviews.compactMap { $0 as? OverviewNumericTextView }.first)
        XCTAssertEqual(walletAmount.textColor, .secondaryLabelColor)
        XCTAssertFalse(wallet.subviews.contains { $0 is FailureStateView || $0 is NSButton })
        let walletTime = wallet.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == "overview.refreshTime" }
        XCTAssertEqual(walletTime?.textColor, .systemOrange)
        XCTAssertTrue(walletTime?.toolTip?.contains(reason) == true)
        // Issue #710: the subtitle states the reason. Wallet grouping prefixes each failed member
        // with its name; for a single member that repeats the title and is dropped.
        let walletReason = try XCTUnwrap(staleReasonRow(in: wallet))
        XCTAssertEqual(walletReason.stringValue.replacingOccurrences(of: "\u{200B}", with: ""), reason)
        XCTAssertEqual(walletReason.textColor, .systemRed)
        let walletSubtitle = try XCTUnwrap(balanceSubtitle(in: wallet))
        let walletBar = try XCTUnwrap(wallet.subviews.compactMap { $0 as? QuotaProgressView }.first)
        XCTAssertEqual(walletBar.percentage, 100)
        XCTAssertEqual(walletSubtitle.view.frame.minY - walletReason.frame.maxY, directGap, accuracy: 0.5)
        XCTAssertEqual(walletReason.frame.minY - walletBar.frame.maxY, 9, accuracy: 0.5)

        var recovered = display
        recovered.status = .fresh
        recovered.reason = nil
        aggregated.update(snapshot: .placeholder, refreshDate: nil, menuInput: StatusItemController.MenuInput(choices: [],
            quickSwitchSummaries: [:], activeClient: .codex, openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false,
            aggregatedProviders: [recovered]), settings: makeSettings())
        let recoveredCard = try XCTUnwrap(scroll.documentView?.subviews.first?.subviews.first)
        let recoveredAmount = try XCTUnwrap(recoveredCard.subviews.compactMap { $0 as? OverviewNumericTextView }.first)
        XCTAssertTrue(recoveredAmount === walletAmount, "a reused amount view updates even when the amount is unchanged")
        XCTAssertEqual(recoveredAmount.textColor, .labelColor, "the balance amount returns to its normal color after refresh")
        XCTAssertNil(staleReasonRow(in: recoveredCard), "the reason row goes away after recovery")
        let recoveredSubtitle = try XCTUnwrap(balanceSubtitle(in: recoveredCard))
        XCTAssertEqual(recoveredSubtitle.label.stringValue, tr(.keyBalanceRechargeNotRecorded))
        let recoveredBar = try XCTUnwrap(recoveredCard.subviews.compactMap { $0 as? QuotaProgressView }.first)
        XCTAssertEqual(recoveredSubtitle.view.frame.minY - recoveredBar.frame.maxY, 9, accuracy: 0.5)
    }

    @MainActor
    func testOfficialFailureCardShowsReasonWithoutButtons() throws {
        let controller = StatusItemController(actions: .init(manualRefresh: {}, openDashboard: {}, openChatGPT: {},
            openCCSwitch: {}, quit: {}, switchProvider: { _ in }, openProviderWebsite: {}, openStatusLink: { _ in },
            iconChanged: { _ in }))
        defer { controller.teardown() }
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .claude,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "claude-official")
        func card(for snapshot: Snapshot) throws -> NSView {
            controller.start(snapshot: snapshot, refreshDate: nil, menuInput: input, settings: makeSettings())
            return try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        }
        func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            (view as? T) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
        }
        let plain = try card(for: .providerError("Claude Official", reason: "Network down", cachedBalance: nil))
        XCTAssertNil(find(FailureStateView.self, in: plain))

        // Issue #710: no recovery leaves a button (or its reserved height) inside the card.
        for recovery in [FailureRecovery.openUsagePage, .copySignInCommand, .openEgressGuardSettings, .none] {
            var failure = Snapshot.providerError("Claude Official", reason: "Network down", cachedBalance: nil)
            failure.quotaStatus = .error(at: nil)
            failure.failureRecovery = recovery
            let view = try card(for: failure)
            let state = try XCTUnwrap(find(FailureStateView.self, in: view))
            XCTAssertEqual(state.reasonForTesting.replacingOccurrences(of: "\u{200B}", with: ""), "Network down")
            XCTAssertEqual(state.action, .none, "\(recovery)")
            XCTAssertNil(find(NSButton.self, in: view), "\(recovery)")
            XCTAssertEqual(view.frame.height, plain.frame.height, accuracy: 0.5, "\(recovery)")
        }
    }

    @MainActor
    func testErrorCardWithoutAmountUsesFullContentWidth() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let reason = "未找到 CC Switch 当前的 Codex 服务商，请在 CC Switch 中选择一个服务商"
        controller.start(snapshot: .error(reason), refreshDate: nil, menuInput: makeMenuInput(), settings: makeSettings())
        let card = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let labels = card.subviews.compactMap { $0 as? NSTextField }
        let detail = try XCTUnwrap(labels.first { $0.stringValue.replacingOccurrences(of: "\u{200B}", with: "") == reason })
        XCTAssertEqual(detail.frame.width, ErrorCardLayout.contentWidth, accuracy: 0.5)
        XCTAssertFalse(labels.contains { $0.stringValue == "—" }, "no amount placeholder beside the reason")

        let cold = Snapshot.providerError("Fixture API", reason: "Fixture failure (HTTP 503)", cachedBalance: nil)
        controller.start(snapshot: cold, refreshDate: nil, menuInput: makeMenuInput(), settings: makeSettings())
        let coldCard = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let coldLabels = coldCard.subviews.compactMap { $0 as? NSTextField }
        XCTAssertFalse(coldLabels.contains { $0.stringValue == "—" })
        let status = try XCTUnwrap(coldLabels.first { $0.stringValue == tr(.keySnapshotLoadFailed) })
        XCTAssertEqual(status.frame.width, ErrorCardLayout.contentWidth, accuracy: 0.5)
    }

    @MainActor
    func testCodexLoginFailureShowsOrangeCommandRowInsteadOfCardButton() throws {
        var opened: [URL] = []
        let controller = StatusItemController(actions: .init(manualRefresh: {}, openDashboard: {}, openChatGPT: {},
            openCCSwitch: {}, quit: {}, switchProvider: { _ in }, openProviderWebsite: {}, openStatusLink: { opened.append($0) },
            iconChanged: { _ in }))
        defer { controller.teardown() }
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: OpenAIAccountPresentation(email: "a@example.com"), statusLinks: [], showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "codex-official")
        func find<T: NSView>(_ type: T.Type, in view: NSView) -> T? {
            (view as? T) ?? view.subviews.lazy.compactMap { find(type, in: $0) }.first
        }
        var expired = Snapshot.providerError("Codex Official", reason: tr(.keyCodexRefreshLoginExpired), cachedBalance: nil)
        expired.failureClient = .codex
        expired.failureRecovery = .copySignInCommand
        expired.accountUnavailableReason = .codexLoginExpired
        controller.start(snapshot: expired, refreshDate: nil, menuInput: input, settings: makeSettings())
        let card = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        // Issue #710: the orange row carries the reason, so the card keeps only title and account status.
        XCTAssertNil(find(FailureStateView.self, in: card))
        XCTAssertNil(find(NSButton.self, in: card))
        let cardTexts = card.subviews.compactMap { ($0 as? NSTextField)?.stringValue }
        XCTAssertFalse(cardTexts.contains(tr(.keySnapshotLoadFailed)))
        XCTAssertFalse(cardTexts.contains { $0.replacingOccurrences(of: "\u{200B}", with: "") == tr(.keyCodexRefreshLoginExpired) })
        XCTAssertLessThan(card.frame.height, ErrorCardLayout.minimumCardHeight)
        let rows = controller.menuItemsForTesting.compactMap { $0.view as? ModPromptRowView }
            .filter { $0.identifier?.rawValue == "menu.codexLoginPrompt" }
        XCTAssertEqual(rows.count, 1)
        let row = try XCTUnwrap(rows.first)
        XCTAssertEqual(row.mainText, tr(.keyCodexAccountLoginExpired))
        XCTAssertEqual(row.whyText, tr(.keyCodexLoginPromptAction))
        XCTAssertTrue(row.whyText.contains("codex login"))
        XCTAssertEqual(row.iconView.contentTintColor, .systemOrange)
        XCTAssertEqual(StatusItemController.directAccount(input.openAIAccount, snapshot: expired, activeClient: .codex)?.text(),
            tr(.keyCodexAccountLoginExpired), "the account row shows the short status, not the cached email")

        var network = Snapshot.providerError("Codex Official", reason: "Network down", cachedBalance: nil)
        network.failureClient = .codex
        controller.start(snapshot: network, refreshDate: nil, menuInput: input, settings: makeSettings())
        let networkCard = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        XCTAssertNotNil(find(FailureStateView.self, in: networkCard))
        XCTAssertNil(find(NSButton.self, in: networkCard), "Issue #710: error cards carry no buttons")
        XCTAssertTrue(opened.isEmpty)
        XCTAssertEqual(StatusItemController.directAccount(input.openAIAccount, snapshot: network, activeClient: .codex),
            input.openAIAccount, "a network failure keeps the account")
        XCTAssertEqual(StatusItemController.directAccount(input.openAIAccount, snapshot: expired, activeClient: .claude),
            input.openAIAccount, "another client's failure never rewrites the account row")
    }

    @MainActor
    func testCodexKeptDataAfterLoginFailureShowsWarningTimeAndReloginRow() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let fetchedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let window = OfficialQuotaWindow(kind: .fiveHour, remaining: 86, label: "5h", daysText: "5 hours",
            reset: "1h5m", durationSeconds: 18_000, resetAt: fetchedAt.addingTimeInterval(3_900))
        let fresh = Snapshot.official("Codex Official", 86, "5h", "1h5m", fetchedAt, windows: [window])
        var stale = fresh
        stale.staleReason = tr(.keyCodexRefreshLoginExpired)
        stale.failureClient = .codex
        stale.failureRecovery = .copySignInCommand
        stale.accountUnavailableReason = .codexLoginExpired
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: OpenAIAccountPresentation(email: "a@example.com"), statusLinks: [], showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "codex-official")
        func promptRow() -> NSView? {
            controller.statusMenuForTesting.items.lazy.compactMap(\.view)
                .first { $0.identifier?.rawValue == "menu.codexLoginPrompt" }
        }
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }

        controller.start(snapshot: fresh, refreshDate: fetchedAt, menuInput: input, settings: makeSettings())
        XCTAssertNil(promptRow(), "fresh data needs no re-login row")

        controller.update(snapshot: stale, refreshDate: fetchedAt, menuInput: input, settings: makeSettings())
        XCTAssertNotNil(promptRow(), "kept data after a login failure still shows the reason and the command")
        let card = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let time = try XCTUnwrap(fields(card).first { $0.identifier?.rawValue == "overview.refreshTime" })
        XCTAssertTrue(time.stringValue.hasPrefix("⚠︎ "))
        XCTAssertEqual(time.toolTip, tr(.keyCodexRefreshLoginExpired))

        var networkStale = stale
        networkStale.staleReason = "Network down"
        networkStale.failureRecovery = .openUsagePage
        networkStale.accountUnavailableReason = nil
        controller.update(snapshot: networkStale, refreshDate: fetchedAt, menuInput: input, settings: makeSettings())
        XCTAssertNil(promptRow(), "a network failure only marks the time")
    }

    @MainActor
    func testOpenMenuUpdatesStaleRefreshTimeInPlaceThroughRateLimitAndRecovery() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let fetchedAt = Date(timeIntervalSince1970: 1_700_000_000)
        let window = OfficialQuotaWindow(kind: .fiveHour, remaining: 86, label: "5h", daysText: "5 hours",
            reset: "1h5m", durationSeconds: 18_000, resetAt: fetchedAt.addingTimeInterval(3_900))
        let fresh = Snapshot.official("Claude Official", 86, "5h", "1h5m", fetchedAt, windows: [window])
        var stale = fresh
        stale.staleReason = "Too many requests (HTTP 429)"
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .claude,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "claude-official")
        controller.start(snapshot: fresh, refreshDate: fetchedAt, menuInput: input, settings: makeSettings())
        let host = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        controller.menuWillOpen(controller.statusMenuForTesting)
        defer { controller.menuDidClose(controller.statusMenuForTesting) }
        func fields(_ view: NSView) -> [NSTextField] { (view as? NSTextField).map { [$0] } ?? view.subviews.flatMap(fields) }
        func time() throws -> NSTextField {
            XCTAssertTrue(controller.menuItemsForTesting.first?.view === host, "the open menu updates the card in place")
            return try XCTUnwrap(fields(host).first { $0.identifier?.rawValue == "overview.refreshTime" })
        }
        let plain = try time().stringValue
        XCTAssertFalse(plain.contains("⚠︎"))

        controller.update(snapshot: stale, refreshDate: fetchedAt, menuInput: input, settings: makeSettings())
        XCTAssertEqual(try time().stringValue, "⚠︎ " + plain, "normal → 429 shows the warning")
        XCTAssertEqual(try time().textColor, .systemOrange)
        XCTAssertEqual(try time().toolTip, "Too many requests (HTTP 429)")
        XCTAssertTrue(try time().accessibilityLabel()?.contains("HTTP 429") == true)

        controller.update(snapshot: fresh, refreshDate: fetchedAt.addingTimeInterval(60), menuInput: input, settings: makeSettings())
        XCTAssertFalse(try time().stringValue.contains("⚠︎"), "recovery clears the warning")
        XCTAssertEqual(try time().textColor, .secondaryLabelColor)
        XCTAssertNil(try time().toolTip)
        XCTAssertFalse(try time().accessibilityLabel()?.contains("HTTP 429") == true)
    }

    @MainActor
    func testAggregationAndDirectBalanceTitlesOpenTheirOwnSafeWebsite() throws {
        var opened: [URL] = []
        var currentWebsiteOpens = 0
        let controller = StatusItemController(actions: .init(manualRefresh: {}, openDashboard: {}, openChatGPT: {},
            openCCSwitch: {}, quit: {}, switchProvider: { _ in }, openProviderWebsite: { currentWebsiteOpens += 1 },
            openStatusLink: { opened.append($0) }, iconChanged: { _ in }))
        defer { controller.teardown() }
        let urls = [URL(string: "https://grok.example/billing")!, URL(string: "https://deepseek.example/balance")!,
            URL(string: "custom-scheme://example/billing")!, URL(string: "https://fixture:fixture@example/billing")!]
        var displays = aggregationInput(count: 4).aggregatedProviders
        for index in displays.indices {
            let old = displays[index]
            let source = ProviderSummarySource(id: old.entry.providerID, name: old.entry.source.name,
                isOfficial: false, query: nil, officialAccessToken: nil, websiteURL: urls[index])
            displays[index] = AggregatedProviderDisplay(entry: .init(source: source, role: old.entry.role),
                identity: old.identity, snapshot: old.snapshot, account: nil, status: old.status, reason: nil, fetchedAt: old.fetchedAt)
            displays[index].snapshot = .balance("same-name", 4.73, "USD", urls[index], try XCTUnwrap(displays[index].fetchedAt), progressPercentage: nil)
        }
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, aggregatedProviders: displays, aggregationQuickSwitchBlocked: true)
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input, settings: makeSettings())
        func links(_ view: NSView) -> [HoverLinkTextField] { (view as? HoverLinkTextField).map { [$0] } ?? view.subviews.flatMap(links) }
        let scroll = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView)
        let cards = try XCTUnwrap(scroll.documentView).subviews
        for index in cards.indices {
            if index < 2 { try XCTUnwrap(links(cards[index]).first).onActivate?() }
            else { XCTAssertTrue(links(cards[index]).isEmpty) }
        }
        XCTAssertEqual(opened, Array(urls.prefix(2)))
        XCTAssertEqual(currentWebsiteOpens, 0)
        controller.update(snapshot: displays[0].snapshot, refreshDate: displays[0].fetchedAt,
            menuInput: makeMenuInput(), settings: makeSettings())
        try XCTUnwrap(links(controller.statusMenuForTesting.items.first!.view!).first).onActivate?()
        XCTAssertEqual(opened, Array(urls.prefix(2)) + [urls[0]])
        XCTAssertEqual(currentWebsiteOpens, 0)
        for url in urls.suffix(2) {
            let unsafe = Snapshot.balance("single", 4.73, "USD", url, Date(), progressPercentage: nil)
            controller.update(snapshot: unsafe, refreshDate: Date(), menuInput: makeMenuInput(), settings: makeSettings())
            XCTAssertTrue(links(try XCTUnwrap(controller.statusMenuForTesting.items.first?.view)).isEmpty)
        }
    }
}

extension StatusItemControllerTests {
    @MainActor
    func testClosedAggregationValuesArePreparedWithoutRebuildAndProgressLayoutRespondsToSettings() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.overviewNumericReduceMotionForTesting = true
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 2), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let scroll = try XCTUnwrap(menu.items.first?.view as? NSScrollView)
        let root = try XCTUnwrap(scroll.documentView)
        func values(_ view: NSView) -> [OverviewNumericTextView] {
            (view as? OverviewNumericTextView).map { [$0] } ?? view.subviews.flatMap(values)
        }
        controller.updateMenu(input: aggregationInput(count: 2, amount: 14.73))
        XCTAssertEqual(Set(values(root).map(\.currentValue)), Set([14.73, 15.73]))
        XCTAssertFalse(values(root).contains(where: \.isDigitRollingForTesting))
        XCTAssertTrue(menu.items.first?.view === scroll)
        var displays = aggregationInput(count: 2).aggregatedProviders
        for i in displays.indices {
            displays[i].snapshot = .balance(displays[i].snapshot.provider, 4.73, "USD", nil,
                try XCTUnwrap(displays[i].fetchedAt), progressPercentage: 50)
        }
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, aggregatedProviders: displays)
        controller.updateMenu(input: input)
        func progress(_ view: NSView) -> [QuotaProgressView] {
            (view as? QuotaProgressView).map { [$0] } ?? view.subviews.flatMap(progress)
        }
        let currentRoot = try XCTUnwrap((menu.items.first?.view as? NSScrollView)?.documentView)
        XCTAssertEqual(progress(currentRoot).count, 2)
        let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
            horizontalPadding: 6, keepMenuOpenAfterRefresh: true, showQuotaProgressBar: false)
        controller.update(snapshot: .placeholder, refreshDate: nil, menuInput: input, settings: settings)
        XCTAssertTrue(progress(currentRoot).isEmpty)
    }
}

extension StatusItemControllerTests {
    @MainActor
    func testAggregationWindowMountRepairsOutOfRangeViewportAndKeepsVisibleCardsAfterLifecycleUpdates() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 12), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let scroll = try XCTUnwrap(menu.items.first?.view as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: scroll.frame.width, height: scroll.frame.height),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { scroll.removeFromSuperview(); window.close() }
        func mountAndAssertVisible() {
            window.contentView?.addSubview(scroll)
            window.contentView?.layoutSubtreeIfNeeded()
            scroll.layoutSubtreeIfNeeded()
            XCTAssertTrue(scroll.window === window)
            XCTAssertGreaterThan(scroll.contentView.bounds.width, 0)
            XCTAssertGreaterThan(scroll.contentView.bounds.height, 0)
            let visible = scroll.contentView.documentVisibleRect
            XCTAssertTrue(document.subviews.contains {
                let card = $0.subviews.first { !($0 is NSTextField) } ?? $0
                return !$0.isHidden && !card.isHidden && !document.convert(card.bounds, from: card).intersection(visible).isEmpty
            },
                "mounted viewport must intersect a real card: \(visible)")
        }
        // Reattachment can expose an obsolete clip offset before AppKit lays out.
        scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: document.frame.height + 100))
        mountAndAssertVisible()
        controller.menuWillOpen(menu)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 20))
        controller.updateMenu(input: aggregationInput(count: 12, amount: 9.12))
        scroll.frame.size.height = 120
        scroll.tile()
        mountAndAssertVisible()
        controller.menuDidClose(menu)
        scroll.removeFromSuperview()
        scroll.contentView.setBoundsOrigin(NSPoint(x: 0, y: document.frame.height + 100))
        mountAndAssertVisible()
        controller.menuWillOpen(menu)
        controller.updateMenu(input: aggregationInput(count: 4))
        mountAndAssertVisible()
        controller.menuDidClose(menu)
    }
}


extension StatusItemControllerTests {
    @MainActor
    func testQuickSwitchSummaryOnlyUpdatesRetainMenuItemsAndMountedOverviewAcrossOpenClose() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 4), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let root = menu.items.first?.view
        let quick = try XCTUnwrap(menu.items.first { $0.title == tr(.keyStatusItemControllerQuickSwitch) }?.submenu)
        let row = try XCTUnwrap(quick.items.first { $0.representedObject as? String == "provider-0" })
        let rebuilds = controller.statusMenuRebuildCountForTesting
        let placements = controller.aggregationPlacementCountForTesting
        for index in 0..<20 {
            controller.updateMenu(input: aggregationInput(count: 4, summaries: ["provider-0": "$\(index).73"]))
        }
        XCTAssertTrue(row.attributedTitle?.string.contains("$19.73") == true)
        controller.menuWillOpen(menu)
        controller.updateMenu(input: aggregationInput(count: 4, summaries: ["provider-0": "$20.73"]))
        controller.menuDidClose(menu)
        controller.menuWillOpen(menu)
        XCTAssertTrue(menu.items.first?.view === root)
        XCTAssertTrue(quick.items.contains { $0 === row })
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds)
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements)
        controller.menuDidClose(menu)
    }

    @MainActor
    func testDeferredStructureRebuildSurvivesImmediateReopenAndRunsOnlyAfterClose() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 4), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let root = menu.items.first?.view
        let before = controller.statusMenuRebuildCountForTesting
        let choices = [ProviderChoice(id: "provider-0", name: "tokenshop", isCurrent: true), ProviderChoice(id: "new", name: "new", isCurrent: false)]
        controller.menuWillOpen(menu)
        controller.updateMenu(input: aggregationInput(count: 4, choices: choices, showStatusMenu: true))
        controller.menuDidClose(menu)
        controller.menuWillOpen(menu)
        XCTAssertFalse(menu.items.first?.view === root,
            "the first new presentation receives the updated menu structure")
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, before + 1)
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting)
        let quick = try XCTUnwrap(menu.items.first { $0.title == tr(.keyStatusItemControllerQuickSwitch) }?.submenu)
        XCTAssertTrue(quick.items.contains { $0.representedObject as? String == "new" })
        controller.menuDidClose(menu)
    }

    @MainActor
    func testDirectToAggregationTransitionAppliesOnFirstReopen() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: makeMenuInput(), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        controller.menuWillOpen(menu)
        let originalView = try XCTUnwrap(menu.items.first?.view)

        controller.updateMenu(input: aggregationInput(count: 2))
        XCTAssertTrue(controller.statusMenuNeedsRebuildForTesting)
        XCTAssertTrue(menu.items.first?.view === originalView,
            "the currently tracked menu remains intact")
        controller.menuDidClose(menu)

        controller.menuWillOpen(menu)
        let viewport = try XCTUnwrap(menu.items.first?.view as? AggregationOverviewScrollView)
        XCTAssertEqual(viewport.cardHosts().count, 2)
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting)
        controller.menuDidClose(menu)
    }

    @MainActor
    func testUpdateAfterCloseBuildsFreshMenuWithoutChangingOutgoingAggregationTree() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: aggregationInput(count: 12), settings: makeSettings())
        let outgoingMenu = controller.statusMenuForTesting
        controller.menuWillOpen(outgoingMenu)
        let (outgoingWindow, outgoingViewport) = try mountAggregation(controller)
        defer { outgoingWindow.orderOut(nil) }
        outgoingViewport.restoreViewport(distanceFromTop: 80)
        let outgoingCards = outgoingViewport.cardHosts()
        let outgoingItem = try XCTUnwrap(outgoingMenu.items.first)

        // Nothing is pending at close time. A provider update arrives later,
        // while the old native menu window is still visible.
        controller.menuDidClose(outgoingMenu)
        XCTAssertEqual(controller.retiringStatusMenuCountForTesting, 0)
        controller.updateMenu(input: aggregationInput(count: 13))

        let nextMenu = controller.statusMenuForTesting
        XCTAssertFalse(nextMenu === outgoingMenu)
        XCTAssertTrue(outgoingMenu.items.first === outgoingItem)
        XCTAssertTrue(outgoingItem.view === outgoingViewport)
        XCTAssertEqual(outgoingViewport.cardHosts().count, 12,
            "late updates must not mutate the visible outgoing card tree")
        XCTAssertTrue(outgoingCards.allSatisfy(\.isMenuDismissing))

        let nextViewport = try XCTUnwrap(nextMenu.items.first?.view as? AggregationOverviewScrollView)
        XCTAssertEqual(nextViewport.cardHosts().count, 13,
            "the newly prepared menu uses the latest provider set")
        XCTAssertEqual(controller.retiringStatusMenuCountForTesting, 1)
        outgoingWindow.orderOut(nil)
        let releaseDeadline = Date().addingTimeInterval(0.25)
        while Date() < releaseDeadline { RunLoop.main.run(mode: .default, before: releaseDeadline) }
        XCTAssertEqual(controller.retiringStatusMenuCountForTesting, 0,
            "hidden retiring menus release without another menu interaction")
    }

    @MainActor
    func testDismissalFlagIsRecheckedAfterOpenCleanup() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: makeMenuInput(), settings: makeSettings())
        let outgoingMenu = controller.statusMenuForTesting
        controller.menuWillOpen(outgoingMenu)
        controller.update(snapshot: .official("OpenAI Official", 50, "5h", nil, Date()),
            refreshDate: nil, menuInput: makeMenuInput(), settings: makeSettings())
        XCTAssertTrue(controller.statusMenuNeedsRebuildForTesting)
        let rebuilds = controller.statusMenuRebuildCountForTesting
        controller.menuDidClose(outgoingMenu)

        controller.menuWillOpen(outgoingMenu)
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds + 1,
            "the old dismissal state was cleared before deciding whether the new menu can rebuild")
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting)
        controller.menuDidClose(controller.statusMenuForTesting)
    }

    @MainActor
    func testQuickSwitchUpdateDuringDismissalUsesFreshMenu() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let initialChoices = [ProviderChoice(id: "provider-0", name: "old", isCurrent: true)]
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: aggregationInput(count: 2, summaries: ["provider-0": "old summary"], choices: initialChoices),
            settings: makeSettings())
        let outgoingMenu = controller.statusMenuForTesting
        controller.menuWillOpen(outgoingMenu)
        let host = try XCTUnwrap(outgoingMenu.items.first?.view as? NSView)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless,
            backing: .buffered, defer: false)
        window.contentView = host
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil) }
        let oldQuick = try XCTUnwrap(outgoingMenu.items.first { $0.title == tr(.keyStatusItemControllerQuickSwitch) }?.submenu)
        let oldSummary = oldQuick.items.first { $0.representedObject as? String == "provider-0" }?.title
        controller.menuDidClose(outgoingMenu)

        controller.updateMenu(input: aggregationInput(count: 2, summaries: ["provider-0": "new summary"], choices: initialChoices))
        let nextMenu = controller.statusMenuForTesting
        XCTAssertFalse(nextMenu === outgoingMenu)
        XCTAssertEqual(oldQuick.items.first { $0.representedObject as? String == "provider-0" }?.title, oldSummary,
            "the outgoing Quick Switch submenu remains unchanged")
        let nextQuick = try XCTUnwrap(nextMenu.items.first { $0.title == tr(.keyStatusItemControllerQuickSwitch) }?.submenu)
        XCTAssertNotEqual(nextQuick.items.first { $0.representedObject as? String == "provider-0" }?.title, oldSummary)
    }

    @MainActor
    func testQuickSwitchUpdateBeforeMenuDidCloseDoesNotMutateOutgoingSubmenu() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: aggregationInput(count: 2, date: date, summaries: ["provider-0": "old summary"]),
            settings: makeSettings())
        let menu = controller.statusMenuForTesting
        controller.menuWillOpen(menu)
        let (window, viewport) = try mountAggregation(controller)
        defer { window.orderOut(nil) }
        let quick = try XCTUnwrap(menu.items.first { $0.title == tr(.keyStatusItemControllerQuickSwitch) }?.submenu)
        let oldSummary = try XCTUnwrap(quick.items.first { $0.representedObject as? String == "provider-0" }).title
        viewport.cardHosts()[0].setMenuContentVisible(false)
        XCTAssertTrue(viewport.cardHosts()[0].isMenuDismissing)
        XCTAssertTrue(window.isVisible)

        controller.updateMenu(input: aggregationInput(count: 2, date: date, summaries: ["provider-0": "new summary"]))
        XCTAssertEqual(quick.items.first { $0.representedObject as? String == "provider-0" }?.title, oldSummary,
            "tracking-time dismissal must not mutate the outgoing Quick Switch submenu")
        XCTAssertTrue(controller.statusMenuNeedsRebuildForTesting)
    }

    @MainActor
    func testHiddenQuickSwitchSummaryUpdateKeepsDirectCardIdentity() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: makeMenuInput(showQuickSwitchMenu: true), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let original = try XCTUnwrap(menu.items.first?.view)
        let quick = try XCTUnwrap(menu.items.first { $0.identifier?.rawValue == "quickSwitch.parent" }?.submenu)
        let rebuilds = controller.statusMenuRebuildCountForTesting
        for index in 1...5 {
            let summary = "$\(index).00"
            controller.updateMenu(input: makeMenuInput(showQuickSwitchMenu: true,
                quickSwitchSummaries: ["provider": summary]))
            XCTAssertTrue(controller.statusMenuForTesting === menu)
            XCTAssertTrue(menu.items.first?.view === original)
            XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds)
            XCTAssertTrue(try XCTUnwrap(quick.items.first { $0.representedObject as? String == "provider" }).title.contains(summary))
        }
    }

    @MainActor
    func testReplacingMenuRespectsTemporaryCustomClickDetachment() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: makeMenuInput(), settings: makeSettings())
        let outgoingMenu = controller.statusMenuForTesting
        controller.menuWillOpen(outgoingMenu)
        let host = try XCTUnwrap(outgoingMenu.items.first?.view as? MenuHoverLinkHostView)
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless,
            backing: .buffered, defer: false)
        window.contentView = host
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil) }
        controller.menuDidClose(outgoingMenu)

        controller.detachStatusMenuForCustomClickForTesting()
        XCTAssertTrue(controller.isStatusMenuDetachedForCustomClickForTesting)
        XCTAssertFalse(controller.statusItemMenuIsBoundForTesting)

        controller.update(snapshot: .official("OpenAI Official", 50, "5h", nil, Date()),
            refreshDate: nil, menuInput: makeMenuInput(), settings: makeSettings())
        XCTAssertTrue(controller.isStatusMenuDetachedForCustomClickForTesting)
        XCTAssertFalse(controller.statusItemMenuIsBoundForTesting,
            "menu replacement must not undo custom-click detachment")

        controller.restoreStatusMenuAfterCustomClickForTesting()
        XCTAssertFalse(controller.isStatusMenuDetachedForCustomClickForTesting)
        XCTAssertTrue(controller.statusItemMenuIsBoundForTesting)
    }

    @MainActor
    func testUnavailableAggregationProviderKeepsNoteInTitle() throws {
        let controller = makeController()
        defer { controller.teardown() }
        func input(_ note: String?) -> StatusItemController.MenuInput {
            let base = aggregationInput(count: 1)
            let previous = base.aggregatedProviders[0]
            let source = ProviderSummarySource(id: "provider-0", name: "tokenshop", isOfficial: false,
                query: nil, officialAccessToken: nil, notes: note)
            let display = AggregatedProviderDisplay(entry: .init(source: source, role: .default), identity: previous.identity,
                snapshot: .providerError("tokenshop", reason: "Fixture unavailable", cachedBalance: nil),
                account: nil, status: .unavailable, reason: "Fixture unavailable", fetchedAt: nil)
            return .init(choices: [], quickSwitchSummaries: [:], activeClient: .codex, openAIAccount: nil, statusLinks: [],
                showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false,
                aggregatedProviders: [display])
        }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input("Grok"), settings: makeSettings())
        let document = try XCTUnwrap((controller.statusMenuForTesting.items.first?.view as? NSScrollView)?.documentView)
        let card = try XCTUnwrap(document.subviews.first?.subviews.first)
        let tag = try XCTUnwrap(card.subviews.compactMap { $0 as? AggregationNoteTagView }.first)
        XCTAssertEqual(try providerTitle(in: card).label.stringValue, "tokenshop")
        let original = tag.originalTitleFrame
        XCTAssertEqual(tag.textView.accountLabel.stringValue, "Grok")
        controller.updateMenu(input: input("GPT"))
        XCTAssertTrue(card.subviews.contains { $0 === tag })
        XCTAssertEqual(tag.textView.accountLabel.stringValue, "GPT")
        controller.updateMenu(input: input(nil))
        XCTAssertFalse(card.subviews.contains { $0 is AggregationNoteTagView })
        XCTAssertEqual(try providerTitle(in: card).view.frame, original)
    }

    @MainActor
    func testNoteTagMarqueePausesWhenMenuClosesOrCardIsHidden() throws {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 80),
            styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let host = MenuHoverLinkHostView(frame: NSRect(x: 0, y: 0, width: 200, height: 80))
        let tag = AggregationNoteTagView(text: String(repeating: "long note ", count: 30),
            frame: NSRect(x: 10, y: 30, width: 60, height: 17))
        host.addSubview(tag)
        window.contentView?.addSubview(host)
        host.layoutSubtreeIfNeeded()
        host.setMenuContentVisible(true)
        XCTAssertTrue(tag.textView.isScrollable)
        XCTAssertEqual(tag.textView.hasActiveScrollTimer, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion)
        host.setMenuContentVisible(false)
        XCTAssertFalse(tag.textView.hasActiveScrollTimer)
        host.setMenuContentVisible(true)
        host.isHidden = true
        host.refreshMarqueeVisibility()
        XCTAssertFalse(tag.textView.hasActiveScrollTimer)
        host.isHidden = false
        host.refreshMarqueeVisibility()
        tag.updateText("GPT")
        tag.layoutSubtreeIfNeeded()
        tag.textView.layoutSubtreeIfNeeded()
        XCTAssertFalse(tag.textView.isScrollable)
        XCTAssertEqual(tag.textView.accountLabel.alignment, .center)
        XCTAssertFalse(tag.textView.hasActiveScrollTimer)
        host.removeFromSuperview()
    }

    @MainActor
    func testAggregationNoteTagsReuseCardsAndCollapseSubtitleSpace() throws {
        // The compact layout under test keeps the subtitle beside the amount (Chinese copy fits).
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 4), settings: makeSettings())
        let scroll = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let wrapper = document.subviews[0]
        let card = try XCTUnwrap(wrapper.subviews.first as? MenuHoverLinkHostView)
        let layout = try XCTUnwrap(card.overviewLayout)
        XCTAssertNil(layout.linkPrefix)
        XCTAssertNil(layout.link)
        let placements = controller.aggregationPlacementCountForTesting
        let text = String(repeating: "Long fixture note ", count: 40)
        controller.updateMenu(input: aggregationInput(count: 4, notes: [0: text, 1: "Grok", 2: "GPT", 3: "   "]))
        XCTAssertTrue(wrapper.subviews.first === card)
        let tag = try XCTUnwrap(card.subviews.compactMap { $0 as? AggregationNoteTagView }.first)
        let title = try providerTitle(in: card)
        tag.layoutSubtreeIfNeeded()
        tag.textView.layoutSubtreeIfNeeded()
        XCTAssertEqual(tag.toolTip, text.trimmingCharacters(in: .whitespacesAndNewlines))
        XCTAssertEqual(tag.textView.accountLabel.font?.pointSize, 11)
        XCTAssertEqual(tag.frame.minX, title.view.frame.maxX + 8)
        XCTAssertEqual(tag.frame.height, 15)
        XCTAssertEqual(tag.frame.midY, StatusItemController.overviewBaselineY(for: title.label, in: card) + (title.label.font?.capHeight ?? 0) / 2, accuracy: 0.5)
        tag.appearance = NSAppearance(named: .aqua)
        tag.updateLayer()
        let light = tag.layer?.backgroundColor
        tag.appearance = NSAppearance(named: .darkAqua)
        tag.updateLayer()
        XCTAssertNotEqual(light, tag.layer?.backgroundColor)
        XCTAssertLessThanOrEqual(tag.frame.maxX, layout.refreshTime.minX - 6)
        XCTAssertTrue(tag.textView.isScrollable)
        XCTAssertEqual(tag.textView.accountLabel.alignment, .left)
        XCTAssertGreaterThan(tag.frame.width, (layout.refreshTime.minX - 6 - layout.title.minX) / 3)
        XCTAssertFalse(tag.textView.hasActiveScrollTimer)
        XCTAssertEqual(wrapper.frame.height, card.frame.height)
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements)
        let otherTags = document.subviews.dropFirst().map { $0.subviews.first!.subviews.compactMap { $0 as? AggregationNoteTagView } }
        XCTAssertEqual(otherTags[0].first?.textView.accountLabel.stringValue, "Grok")
        XCTAssertEqual(otherTags[1].first?.textView.accountLabel.stringValue, "GPT")
        for shortTag in otherTags.prefix(2).compactMap({ $0.first }) {
            shortTag.layoutSubtreeIfNeeded()
            shortTag.textView.layoutSubtreeIfNeeded()
            XCTAssertGreaterThanOrEqual(shortTag.frame.width, 36)
            XCTAssertEqual(shortTag.textView.accountLabel.alignment, .center)
            let textFrame = shortTag.convert(shortTag.textView.accountLabel.frame, from: shortTag.textView)
            XCTAssertEqual(textFrame.midX, shortTag.bounds.midX, accuracy: 0.5)
            XCTAssertEqual(textFrame.midY, shortTag.bounds.midY, accuracy: 0.5)
            XCTAssertFalse(shortTag.textView.isScrollable)
            XCTAssertFalse(shortTag.textView.showsEdgeFade)
        }
        XCTAssertGreaterThan(try XCTUnwrap(otherTags[0].first).frame.width, try XCTUnwrap(otherTags[1].first).frame.width)
        XCTAssertTrue(otherTags[2].isEmpty)
        controller.updateMenu(input: aggregationInput(count: 4, notes: [0: text, 1: "Grok", 2: "GPT", 3: "   "]))
        XCTAssertTrue(card.subviews.contains { $0 === tag })
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements)
        controller.updateMenu(input: aggregationInput(count: 4))
        XCTAssertFalse(card.subviews.contains { $0 is AggregationNoteTagView })
        XCTAssertEqual(try providerTitle(in: card).view.frame, layout.title)
        let ordinary = OpenCodexCardLayout.frames(for: .balance, includesQuotaProgress: layout.progress != nil)
        XCTAssertEqual(ordinary.cardSize.height, layout.cardSize.height)
        XCTAssertEqual(ordinary.cardSize.height - ordinary.refreshTime.maxY, layout.cardSize.height - layout.refreshTime.maxY)
    }

}


extension StatusItemControllerTests {
    @MainActor
    func testOfficialNoteTagDoesNotReplaceAccountSubtitle() throws {
        let controller = makeController()
        defer { controller.teardown() }
        func input(notes: String?, account: OpenAIAccountPresentation = OpenAIAccountPresentation(email: "fixture@example.test")) -> StatusItemController.MenuInput {
            var values = aggregationInput(count: 1).aggregatedProviders
            let source = ProviderSummarySource(id: "provider-0", name: "Official", isOfficial: true,
                query: nil, officialAccessToken: nil, notes: notes)
            values[0] = AggregatedProviderDisplay(entry: .init(source: source, role: .default), identity: values[0].identity,
                snapshot: .official("Official", 94, "5h", nil, Date(timeIntervalSince1970: 1_700_000_000)),
                account: account, status: .fresh, reason: nil, fetchedAt: values[0].fetchedAt)
            return .init(choices: [], quickSwitchSummaries: [:], activeClient: .codex, openAIAccount: nil, statusLinks: [],
                showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false,
                aggregatedProviders: values)
        }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input(notes: nil), settings: makeSettings())
        let root = try XCTUnwrap((controller.statusMenuForTesting.items.first?.view as? NSScrollView)?.documentView)
        let wrapper = try XCTUnwrap(root.subviews.first)
        let card = try XCTUnwrap(wrapper.subviews.first as? MenuHoverLinkHostView)
        let height = wrapper.frame.height
        controller.updateMenu(input: input(notes: "Fixture name"))
        XCTAssertTrue(wrapper.subviews.first === card)
        XCTAssertEqual(wrapper.subviews.count, 1)
        XCTAssertEqual(wrapper.frame.height, height)
        XCTAssertEqual(card.frame.origin, .zero)
        let header = try XCTUnwrap(card.subviews.first { $0 is OpenCodexAccountSectionView })
        let note = try XCTUnwrap(header.subviews.compactMap { $0 as? AggregationNoteTagView }.first)
        XCTAssertEqual(note.textView.accountLabel.stringValue, "Fixture name")
        XCTAssertTrue(header.subviews.contains { $0 is AccountEmailView })
        XCTAssertEqual(note.toolTip, "Fixture name")
        controller.updateMenu(input: input(notes: nil))
        XCTAssertTrue(header.subviews.contains { $0 is AccountEmailView })
        XCTAssertEqual(wrapper.frame.height, height)
        let unavailable = makeController()
        defer { unavailable.teardown() }
        unavailable.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: input(notes: "Removed alias", account: OpenAIAccountPresentation(email: nil)), settings: makeSettings())
        let unavailableRoot = try XCTUnwrap((unavailable.statusMenuForTesting.items.first?.view as? NSScrollView)?.documentView)
        let unavailableCard = try XCTUnwrap(unavailableRoot.subviews.first?.subviews.first as? MenuHoverLinkHostView)
        let unavailableHeader = try XCTUnwrap(unavailableCard.subviews.first { $0 is OpenCodexAccountSectionView })
        let unavailableSubtitle = try XCTUnwrap(unavailableHeader.subviews.compactMap { $0 as? AccountMarqueeView }.first)
        unavailable.updateMenu(input: input(notes: nil, account: OpenAIAccountPresentation(email: nil)))
        XCTAssertFalse(unavailableSubtitle.accountLabel.stringValue.contains("Removed alias"))
        XCTAssertNil(unavailableSubtitle.toolTip)
    }
}


extension StatusItemControllerTests {
    private func sharedWalletInput(keys: [String] = ["same", "same", "same"], notes: [String] = ["GPT", "Grok", "Other"],
                                   units: [String] = ["USD", "USD", "USD"], recharge: BalanceRecharge? = nil,
                                   defaultIndex: Int = 0, names: [String]? = nil, displayOrders: [Int]? = nil, progressContext: BalanceProgressContext? = nil) -> StatusItemController.MenuInput {
        let displays = keys.indices.map { index -> AggregatedProviderDisplay in
            let id = "member-\(index)"
            let query = BalanceQuery(url: "https://wallet.example/balance", websiteURL: URL(string: "https://wallet.example"),
                apiKey: keys[index], intervalMinutes: 5, timeoutSeconds: 10, isRightCode: false,
                subscriptionPrefix: "/codex", nativeBalanceProvider: nil, isNewAPI: false, additionalHeaders: [:])
            let source = ProviderSummarySource(id: id, name: names?[index] ?? "tokenshop", isOfficial: false, query: query,
                officialAccessToken: nil, notes: notes[index])
            return AggregatedProviderDisplay(entry: .init(source: source, role: index == defaultIndex ? .default : .member, displayOrder: displayOrders?[index]),
                identity: .init(providerID: id, accountScope: keys[index], configurationRevision: "fixture"),
                snapshot: .balance("tokenshop", progressContext.map { Double($0.lastCents) / 100 } ?? 3.73, units[index], query.websiteURL, Date(timeIntervalSince1970: 1_700_000_000),
                    progressPercentage: progressContext.map { $0.referenceCents > 0 ? Double($0.lastCents) / Double($0.referenceCents) * 100 : 1 } ?? 37.3, recharge: recharge, progressContext: progressContext), account: nil, status: .fresh, reason: nil,
                fetchedAt: Date(timeIntervalSince1970: 1_700_000_000))
        }
        return .init(choices: [], quickSwitchSummaries: [:], activeClient: .codex, openAIAccount: nil, statusLinks: [],
            showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false,
            aggregatedProviders: displays, aggregationQuickSwitchBlocked: true)
    }

    @MainActor
    func testSharedWalletMenuHasOneAmountTwoCenteredTagsAndOverflow() throws {
        let input = sharedWalletInput()
        let cards = AggregationWalletPresentation.cards(input.aggregatedProviders)
        XCTAssertEqual(cards.count, 1)
        XCTAssertEqual(cards[0].snapshot.amount, 3.73)
        XCTAssertEqual(cards[0].groupedProviderIDs, ["member-0", "member-1", "member-2"])
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input, settings: makeSettings())
        let scroll = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        XCTAssertEqual(document.subviews.count, 1)
        let card = try XCTUnwrap(document.subviews.first?.subviews.first as? MenuHoverLinkHostView)
        let tags = card.subviews.compactMap { $0 as? AggregationNoteTagView }.sorted { $0.frame.minX < $1.frame.minX }
        XCTAssertEqual(tags.map { $0.textView.accountLabel.stringValue }, ["GPT", "Grok", "+1"])
        XCTAssertTrue(tags.allSatisfy { $0.frame.maxX <= card.overviewLayout!.refreshTime.minX - 6 })
        XCTAssertTrue(tags.allSatisfy { $0.textView.accountLabel.alignment == .center })
        XCTAssertTrue(tags.last?.toolTip?.contains("Other") == true)
        let rebuilds = controller.statusMenuRebuildCountForTesting
        let placements = controller.aggregationPlacementCountForTesting
        controller.updateMenu(input: input)
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds)
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements)
        let removed = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false,
            aggregatedProviders: Array(input.aggregatedProviders.dropFirst()), aggregationQuickSwitchBlocked: true)
        controller.updateMenu(input: removed)
        let replacement = try XCTUnwrap(document.subviews.first?.subviews.first)
        XCTAssertFalse(replacement === card, "changed member set must not inherit the previous wallet's interaction state")
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements + 1)
        XCTAssertEqual(replacement.subviews.compactMap { $0 as? AggregationNoteTagView }.map { $0.textView.accountLabel.stringValue }.sorted(), ["Grok", "Other"])
    }

    /// Fitting subtitles are a text field; overflowing copy (e.g. English) is a marquee.
    @MainActor
    func testSwitchingFromDirectToAggregationShowsStaleMemberState() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let balance = Snapshot.balance("Fixture API", 3.34, "USD", nil, date)
        let reason = "Fixture failure (HTTP 401)"
        controller.start(snapshot: balance, refreshDate: date, menuInput: makeMenuInput(), settings: makeSettings())
        XCTAssertFalse(controller.statusMenuForTesting.items.first?.view is NSScrollView)
        let source = ProviderSummarySource(id: "api", name: balance.provider, isOfficial: false,
            query: nil, officialAccessToken: nil)
        let stale = AggregatedProviderDisplay(entry: .init(source: source, role: .default),
            identity: .init(providerID: source.id, accountScope: "fixture", configurationRevision: "fixture"),
            snapshot: balance, account: nil, status: .stale, reason: reason, fetchedAt: date)
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, aggregatedProviders: [stale])
        // Same snapshot and native items: only the aggregation input changes.
        controller.update(snapshot: balance, refreshDate: date, menuInput: input, settings: makeSettings())
        let scroll = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView,
                                   "switching to aggregation mounts the aggregation viewport")
        let card = try XCTUnwrap(scroll.documentView?.subviews.first?.subviews.first)
        let time = card.subviews.compactMap { $0 as? NSTextField }.first { $0.identifier?.rawValue == "overview.refreshTime" }
        XCTAssertEqual(time?.textColor, .systemOrange)
        XCTAssertNotNil(staleReasonRow(in: card))
    }

    /// Beside-amount subtitles keep the layout's detail row; below-amount ones (Issue #710)
    /// align the detail's baseline with the amount like a single-line balance card.
    private func assertQuotaDetailPlacement(_ detail: AccountMarqueeView, amount: OverviewNumericTextView,
                                            in card: MenuHoverLinkHostView, line: UInt = #line) {
        guard let layout = card.overviewLayout else { return XCTFail("missing layout", line: line) }
        if layout.balanceSubtitleIsBelowAmount {
            XCTAssertEqual(StatusItemController.overviewBaselineY(for: detail.accountLabel, in: card),
                           StatusItemController.overviewBaselineY(for: amount.textField, in: card), accuracy: 0.5, line: line)
        } else {
            XCTAssertEqual(detail.frame.minY, layout.quotaDetail.minY, line: line)
        }
    }

    private func staleReasonRow(in card: NSView) -> NSTextField? {
        card.subviews.first { $0.identifier?.rawValue == "balance.staleReason" } as? NSTextField
    }

    private func balanceSubtitle(in card: NSView) -> (view: NSView, label: NSTextField)? {
        guard let view = card.subviews.first(where: { $0.identifier?.rawValue == "balance.subtitle" }) else { return nil }
        if let marquee = view as? AccountMarqueeView { return (view, marquee.accountLabel) }
        return (view as? NSTextField).map { (view, $0) }
    }

    @MainActor
    func testSharedWalletSubtitleKeepsFixedRowWithoutReplacingCard() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        for language in [AppLanguage.simplifiedChinese, .english] {
            AppLanguage.selected = language
            try assertSharedWalletSubtitleKeepsFixedRow()
        }
    }

    @MainActor
    private func assertSharedWalletSubtitleKeepsFixedRow() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: sharedWalletInput(), settings: makeSettings())
        let scroll = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView)
        let document = try XCTUnwrap(scroll.documentView)
        let wrapper = try XCTUnwrap(document.subviews.first)
        let card = try XCTUnwrap(wrapper.subviews.first as? MenuHoverLinkHostView)
        let height = card.frame.height
        let recharge = BalanceRecharge(amountCents: 1000, observedAt: Date(timeIntervalSince1970: 1_700_000_000))
        controller.updateMenu(input: sharedWalletInput(recharge: recharge))
        XCTAssertTrue(wrapper.subviews.first === card)
        XCTAssertEqual(card.frame.height, height)
        let subtitle = try XCTUnwrap(balanceSubtitle(in: card))
        let label = subtitle.view
        XCTAssertTrue(subtitle.label.stringValue.contains("$10.00"))
        XCTAssertTrue(label.toolTip?.contains(tr(.keyBalanceRechargeObserved)) == true)
        let layout = try XCTUnwrap(card.overviewLayout)
        if layout.balanceSubtitleIsBelowAmount {
            // Issue #710: a subtitle too long for the column beside the amount gets the full width.
            XCTAssertEqual(label.frame.width, OpenCodexCardLayout.contentWidth, accuracy: 0.5)
            XCTAssertFalse(label is AccountMarqueeView)
            XCTAssertLessThanOrEqual(label.frame.maxY, layout.quotaDetail.minY)
        } else {
            XCTAssertEqual(label.frame.maxY + 2, layout.quotaDetail.minY)
            let amountGlyphWidth = AccountMarqueeView.textWidth(of: "$3.73", font: .monospacedDigitSystemFont(ofSize: 31, weight: .semibold))
            XCTAssertLessThanOrEqual(label.frame.maxX + 12, layout.amount.maxX - amountGlyphWidth + 0.5)
        }
        XCTAssertEqual(card.subviews.compactMap { $0 as? OverviewNumericTextView }.first?.frame, layout.amount)
        XCTAssertGreaterThan(label.frame.minY, try XCTUnwrap(layout.progress).maxY)
        let window = NSWindow(contentRect: scroll.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { scroll.removeFromSuperview(); window.close() }
        window.contentView?.addSubview(scroll)
        window.contentView?.layoutSubtreeIfNeeded()
        scroll.layoutSubtreeIfNeeded()
        XCTAssertFalse(wrapper.frame.intersection(scroll.contentView.documentVisibleRect).isEmpty)
        controller.updateMenu(input: sharedWalletInput())
        XCTAssertTrue(wrapper.subviews.first === card)
        XCTAssertEqual(card.frame.height, height)
        XCTAssertTrue(card.subviews.contains { $0.identifier?.rawValue == "balance.subtitle" })
    }

    @MainActor
    func testNameGroupingIgnoresCredentialsSeparatesCurrenciesAndKeepsInputOrder() {
        XCTAssertEqual(AggregationWalletPresentation.cards(sharedWalletInput(keys: ["same", "different", "same"]).aggregatedProviders).count, 1)
        XCTAssertEqual(AggregationWalletPresentation.cards(sharedWalletInput(units: ["USD", "CNY", "USD"]).aggregatedProviders).count, 2)
        let reordered = AggregationWalletPresentation.cards(sharedWalletInput(keys: ["other", "same", "same"], defaultIndex: 2, names: ["other", "tokenshop", "tokenshop"]).aggregatedProviders)
        XCTAssertEqual(reordered.first?.groupedProviderIDs, ["member-0"])
        XCTAssertEqual(reordered[1].groupedProviderIDs, ["member-1", "member-2"])
        XCTAssertEqual(reordered[1].entry.role, .default)
        let officialSource = ProviderSummarySource(id: "official", name: "OpenAI Official", isOfficial: true,
            query: nil, officialAccessToken: nil)
        let officialDisplay = AggregatedProviderDisplay(
            entry: .init(source: officialSource, role: .default),
            identity: .init(providerID: "official", accountScope: "official", configurationRevision: "fixture"),
            snapshot: .official("OpenAI Official", 98, "quota", nil, Date()), account: nil,
            status: .fresh, reason: nil, fetchedAt: Date())
        let officialFirst = AggregationWalletPresentation.cards(sharedWalletInput(defaultIndex: 2).aggregatedProviders + [officialDisplay])
        XCTAssertTrue(officialFirst.first?.entry.source.isOfficial == true)
        let deduplicated = AggregationWalletPresentation.cards(sharedWalletInput(notes: ["GPT", "GPT", " "]).aggregatedProviders)
        XCTAssertEqual(deduplicated.first?.groupedNotes, ["GPT"])
        var mixed = sharedWalletInput().aggregatedProviders
        mixed[0].snapshot = .providerError("tokenshop", reason: "Fixture failure", cachedBalance: nil)
        mixed[0].status = .error
        mixed[0].fetchedAt = nil
        var grouping = AggregationWalletGrouping()
        _ = grouping.cards(sharedWalletInput().aggregatedProviders)
        let partial = grouping.cards(mixed)
        XCTAssertEqual(partial.count, 1)
        XCTAssertEqual(partial[0].status, .stale)
        XCTAssertEqual(partial[0].snapshot.amount, 3.73)
        mixed[1].snapshot = .balance("tokenshop", 8, "CNY", nil, Date())
        XCTAssertEqual(AggregationWalletPresentation.cards(mixed).count, 3, "unknown currency cannot bridge USD and CNY")
    }
    @MainActor
    func testExactNameGroupingUsesCurrencyAndCentsWithoutRelyingOnHostOrKey() throws {
        func displays(_ names: [String]) -> [AggregatedProviderDisplay] {
            sharedWalletInput(keys: ["one", "two", "three"], names: names).aggregatedProviders
        }
        XCTAssertEqual(AggregationWalletPresentation.cards(displays(["same", "same", "same"])).count, 1)
        for names in [["same", "Same", "same "], ["", "", " "], ["one", "two", "three"]] {
            XCTAssertEqual(AggregationWalletPresentation.cards(displays(names)).count, 3)
        }
        var official = displays(["same", "same", "same"])
        let old = official[1]
        official[1] = .init(entry: .init(source: .init(id: old.entry.providerID, name: "same", isOfficial: true,
            query: nil, officialAccessToken: nil), role: .default), identity: old.identity,
            snapshot: .official("same", 90, "quota", nil, Date()), account: nil, status: .fresh, reason: nil, fetchedAt: Date())
        XCTAssertEqual(AggregationWalletPresentation.cards(official).count, 2, "official card remains independent")
        var mixed = displays(["same", "same", "same"])
        let firstSource = mixed[0].entry.source
        let query = BalanceQuery(url: "https://unrelated.example/new/path", websiteURL: URL(string: "https://unrelated.example"),
            apiKey: "different", intervalMinutes: 1, timeoutSeconds: 1, isRightCode: true,
            subscriptionPrefix: "/different", nativeBalanceProvider: nil, isNewAPI: true, additionalHeaders: ["Account": "other"])
        mixed[1] = .init(entry: .init(source: .init(id: "other", name: "same", isOfficial: false, query: query,
            officialAccessToken: nil, notes: "Grok"), role: .member), identity: mixed[1].identity,
            snapshot: .balance("same", 42, "USD", query.websiteURL, Date(timeIntervalSince1970: 1_700_000_010)),
            account: nil, status: .fresh, reason: nil, fetchedAt: Date(timeIntervalSince1970: 1_700_000_010))
        let result = AggregationWalletPresentation.cards(mixed)
        XCTAssertEqual(result.count, 2)
        let separate = try XCTUnwrap(result.first { $0.snapshot.amount == 42 })
        XCTAssertEqual(separate.snapshot.websiteURL, query.websiteURL)
        XCTAssertEqual(result.first?.snapshot.websiteURL, firstSource.query?.websiteURL)
        mixed.indices.forEach { mixed[$0].status = .stale; mixed[$0].reason = "offline" }
        let offline = AggregationWalletPresentation.cards(mixed)
        XCTAssertTrue(offline.allSatisfy { $0.status == .stale && $0.reason?.contains("offline") == true })

    }

}


extension StatusItemControllerTests {
    /// Exercises AppKit's real menu window; ordinary NSWindow attachment cannot
    /// detect a custom view stranded on a retired NSMenuItem.
    ///
    /// AppKit occasionally ends an unfocused test-runner menu session by itself
    /// before the first tracking-mode probe tick. Such a session produced no
    /// evidence either way, so it is reopened (bounded). A session the probe did
    /// observe is never retried: a missing mount there fails immediately.
    @MainActor
    private func assertAggregationPopupMounts(_ menu: NSMenu, viewport: AggregationOverviewScrollView,
                                              expectedDistance: CGFloat? = nil, onMounted: (() -> Void)? = nil, file: StaticString = #filePath, line: UInt = #line) {
        var attached = false
        var intersects = false
        var distance: CGFloat?
        var sessions: [String] = []
        for _ in 0..<3 {
            var attempts = 0
            var began = 0
            let probe = Timer(timeInterval: 0.02, repeats: true) { timer in
                attempts += 1
                if viewport.window != nil, let document = viewport.documentView {
                    onMounted?()
                    viewport.layoutSubtreeIfNeeded()
                    attached = true
                    let visible = viewport.contentView.documentVisibleRect
                    intersects = visible.width > 0 && visible.height > 0 && document.subviews.contains {
                        !$0.isHidden && !$0.frame.intersection(visible).isEmpty
                    }
                    distance = max(0, document.frame.height - viewport.contentView.bounds.maxY)
                }
                if attached || attempts >= 50 {
                    timer.invalidate()
                    menu.cancelTracking()
                }
            }
            let beginObserver = NotificationCenter.default.addObserver(forName: NSMenu.didBeginTrackingNotification,
                object: menu, queue: nil) { _ in began += 1 }
            RunLoop.main.add(probe, forMode: .eventTracking)
            let mountsBefore = viewport.mountCount
            let started = Date()
            menu.popUp(positioning: nil, at: .zero, in: nil)
            probe.invalidate()
            NotificationCenter.default.removeObserver(beginObserver)
            sessions.append("began=\(began); probes=\(attempts); popUp=\(String(format: "%.3f", Date().timeIntervalSince(started)))s; "
                + "item=\(menu.items.first?.view === viewport); appActive=\(NSApp.isActive); mounts=\(mountsBefore)->\(viewport.mountCount)")
            if attached || attempts > 0 { break }
        }
        let state = sessions.enumerated().map { "session \($0.offset + 1): \($0.element)" }.joined(separator: " | ")
        XCTAssertTrue(attached, "real NSMenu did not mount its custom viewport; \(state)", file: file, line: line)
        XCTAssertTrue(intersects, "mounted viewport has no visible card; \(state)", file: file, line: line)
        XCTAssertGreaterThan(viewport.mountCount, 0, file: file, line: line)
        if let expectedDistance {
            XCTAssertEqual(distance ?? -1, expectedDistance, accuracy: 2, "\(state)", file: file, line: line)
        }
    }

    @MainActor
    func testQuickSwitchReorderAddRenameAndRemoveKeepRealMenuHostMounted() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let choices = (0..<4).map { ProviderChoice(id: "p\($0)", name: "Provider \($0)", isCurrent: $0 == 0) }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: aggregationInput(count: 12, choices: choices), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let item = try XCTUnwrap(menu.items.first)
        let viewport = try XCTUnwrap(item.view as? AggregationOverviewScrollView)
        let quick = try XCTUnwrap(menu.items.first { $0.title == tr(.keyStatusItemControllerQuickSwitch) }?.submenu)
        let retained = try XCTUnwrap(quick.items.first { $0.representedObject as? String == "p0" })
        let rebuilds = controller.statusMenuRebuildCountForTesting
        let placements = controller.aggregationPlacementCountForTesting
        assertAggregationPopupMounts(menu, viewport: viewport)
        let changed = [ProviderChoice(id: "p3", name: "Renamed", isCurrent: false), choices[0],
                       ProviderChoice(id: "new", name: "New", isCurrent: true)]
        assertAggregationPopupMounts(menu, viewport: viewport, onMounted: {
            controller.updateMenu(input: self.aggregationInput(count: 12, choices: changed))
        })
        XCTAssertTrue(menu.items.first === item)
        XCTAssertTrue(item.view === viewport)
        XCTAssertEqual(quick.items.compactMap { $0.representedObject as? String }, ["p3", "p0", "new"])
        XCTAssertTrue(quick.items.contains { $0 === retained })
        XCTAssertTrue(quick.items.filter { $0.representedObject is String }.allSatisfy { !$0.isEnabled && $0.state == .off })
        assertAggregationPopupMounts(menu, viewport: viewport)
        controller.updateMenu(input: aggregationInput(count: 12, choices: []))
        XCTAssertTrue(quick.items.contains { $0.identifier?.rawValue == "quickSwitch.empty" })
        controller.updateMenu(input: aggregationInput(count: 12, choices: choices))
        XCTAssertFalse(quick.items.contains { $0.identifier?.rawValue == "quickSwitch.empty" })
        assertAggregationPopupMounts(menu, viewport: viewport)
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds)
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements)
    }

    @MainActor
    func testRealMenuRebuildCreatesFreshViewportRemountsCardsAndRestoresScroll() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: aggregationInput(count: 12), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let oldItem = try XCTUnwrap(menu.items.first)
        let oldViewport = try XCTUnwrap(oldItem.view as? AggregationOverviewScrollView)
        assertAggregationPopupMounts(menu, viewport: oldViewport)
        oldViewport.restoreViewport(distanceFromTop: 80)
        let oldCards = try XCTUnwrap(oldViewport.documentView).subviews.map { $0.subviews.first! }
        let rebuilds = controller.statusMenuRebuildCountForTesting
        controller.updateMenu(input: aggregationInput(count: 12, showStatusMenu: true))
        let newItem = try XCTUnwrap(menu.items.first)
        let viewport = try XCTUnwrap(newItem.view as? AggregationOverviewScrollView)
        XCTAssertFalse(newItem === oldItem)
        XCTAssertNil(oldItem.view, "retired item must relinquish its custom view")
        XCTAssertFalse(viewport === oldViewport, "never reassign the retired scroll view to a new menu item")
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds + 1)
        let cards = try XCTUnwrap(viewport.documentView).subviews.map { $0.subviews.first! }
        XCTAssertEqual(cards.count, oldCards.count)
        XCTAssertTrue(zip(cards, oldCards).allSatisfy { $0 === $1 }, "preserve cards and their inner scroll subtrees")
        // Pre-mount layout must not consume the saved offset: AppKit can
        // change the clip height when attaching the rebuilt custom menu view.
        viewport.frame.size.height -= 20
        viewport.needsLayout = true
        viewport.layoutSubtreeIfNeeded()
        viewport.frame.size.height += 20
        assertAggregationPopupMounts(menu, viewport: viewport, expectedDistance: 80)
        assertAggregationPopupMounts(menu, viewport: viewport, expectedDistance: 80)
        controller.updateMenu(input: aggregationInput(count: 12, amount: 9.12, showStatusMenu: true))
        XCTAssertTrue(menu.items.first?.view === viewport)
        assertAggregationPopupMounts(menu, viewport: viewport, expectedDistance: 80)
    }
}


extension StatusItemControllerTests {
    @MainActor
    func testNoteSortChangesOnNextOpenWithoutReplacingWalletOrReflowingCards() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: sharedWalletInput(displayOrders: [1, 0, 2]), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let item = try XCTUnwrap(menu.items.first)
        let viewport = try XCTUnwrap(item.view as? NSScrollView)
        let card = try XCTUnwrap(viewport.documentView?.subviews.first?.subviews.first)
        func tags() -> [String] {
            card.subviews.compactMap { $0 as? AggregationNoteTagView }.sorted { $0.frame.minX < $1.frame.minX }
                .map { $0.textView.accountLabel.stringValue }
        }
        XCTAssertEqual(tags(), ["Grok", "GPT", "+1"])
        let rebuilds = controller.statusMenuRebuildCountForTesting
        let placements = controller.aggregationPlacementCountForTesting
        controller.menuWillOpen(menu)
        controller.updateMenu(input: sharedWalletInput(displayOrders: [0, 1, 2]))
        controller.menuDidClose(menu)
        controller.menuWillOpen(menu)
        XCTAssertEqual(tags(), ["GPT", "Grok", "+1"])
        XCTAssertTrue(menu.items.first === item)
        XCTAssertTrue(item.view === viewport)
        XCTAssertTrue(viewport.documentView?.subviews.first?.subviews.first === card)
        XCTAssertEqual(controller.statusMenuRebuildCountForTesting, rebuilds)
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements)
        controller.menuDidClose(menu)
    }
}


extension StatusItemControllerTests {
    @MainActor
    func testBalanceFixedSubtitleAndFirstRechargeKeepCardAndViewport() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        // Fitting copy is a text field; longer copy (e.g. English) becomes a marquee.
        for language in [AppLanguage.simplifiedChinese, .english] {
            AppLanguage.selected = language
            try assertBalanceFixedSubtitleAndFirstRechargeKeepCardAndViewport()
        }
    }

    @MainActor
    private func assertBalanceFixedSubtitleAndFirstRechargeKeepCardAndViewport() throws {
        func input(recharge: BalanceRecharge? = nil) -> StatusItemController.MenuInput {
            var displays = sharedWalletInput(recharge: recharge).aggregatedProviders
            for i in displays.indices {
                displays[i].snapshot = .balance("tokenshop", 12, "USD", nil, Date(),
                    progressPercentage: recharge == nil ? nil : 12 / 13 * 100, recharge: recharge)
            }
            return .init(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
                openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false,
                showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false,
                aggregatedProviders: displays, aggregationQuickSwitchBlocked: true)
        }
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input(), settings: makeSettings())
        let viewport = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView)
        let wrapper = try XCTUnwrap(viewport.documentView?.subviews.first)
        let card = try XCTUnwrap(wrapper.subviews.first as? MenuHoverLinkHostView)
        XCTAssertNotNil(card.overviewLayout?.progress)
        let detail = try XCTUnwrap(card.subviews.compactMap { $0 as? AccountMarqueeView }.first { $0.identifier?.rawValue == "overview.quotaDetail" })
        let amount = try XCTUnwrap(card.subviews.compactMap { $0 as? OverviewNumericTextView }.first)
        let height = card.frame.height
        assertQuotaDetailPlacement(detail, amount: amount, in: card)
        let recharge = BalanceRecharge(amountCents: 1000, observedAt: Date())
        controller.updateMenu(input: input(recharge: recharge))
        XCTAssertTrue(controller.statusMenuForTesting.items.first?.view === viewport)
        XCTAssertTrue(wrapper.subviews.first === card)
        XCTAssertTrue(card.subviews.compactMap { $0 as? OverviewNumericTextView }.first === amount)
        XCTAssertNotNil(card.overviewLayout?.progress)
        assertQuotaDetailPlacement(detail, amount: amount, in: card)
        let subtitle = try XCTUnwrap(balanceSubtitle(in: card))
        let label = subtitle.label
        XCTAssertTrue(label.stringValue.contains("+$10.00"))
        XCTAssertFalse(label.stringValue.contains(":"))
        XCTAssertTrue(subtitle.view.toolTip?.contains(":") == true)
        XCTAssertTrue(label.usesSingleLineMode)
        if subtitle.view === label {
            let paragraph = try XCTUnwrap(label.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertEqual(paragraph.lineBreakMode, .byTruncatingTail)
            XCTAssertEqual(label.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .secondaryLabelColor)
        }
        controller.updateMenu(input: input())
        XCTAssertTrue(wrapper.subviews.first === card)
        XCTAssertEqual(card.frame.height, height)
        XCTAssertNotNil(card.overviewLayout?.progress)
        XCTAssertTrue(card.subviews.contains { $0 is QuotaProgressView })
        XCTAssertEqual(try XCTUnwrap(balanceSubtitle(in: card)).label.stringValue, tr(.keyBalanceRechargeNotRecorded))

    }
}


extension StatusItemControllerTests {
    @MainActor
    func testAllAggregationSubtitlesKeepHeightCardIdentityAndProgressPreference() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        for language in [AppLanguage.simplifiedChinese, .english] {
            AppLanguage.selected = language
            try assertAllAggregationSubtitlesKeepHeightAndIdentity()
        }
    }

    @MainActor
    private func assertAllAggregationSubtitlesKeepHeightAndIdentity() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let start = Date(timeIntervalSince1970: 1_700_000_000)
        func input(_ context: BalanceProgressContext?, recharge: BalanceRecharge? = nil) -> StatusItemController.MenuInput {
            sharedWalletInput(recharge: recharge, progressContext: context)
        }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input(nil), settings: makeSettings())
        let viewport = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? NSScrollView)
        let wrapper = try XCTUnwrap(viewport.documentView?.subviews.first)
        let card = try XCTUnwrap(wrapper.subviews.first as? MenuHoverLinkHostView)
        let frames = try XCTUnwrap(card.overviewLayout)
        let placements = controller.aggregationPlacementCountForTesting
        for date in [start, nil] {
            for last in [400, 334] {
                let context = BalanceProgressContext(baselineCents: 400, lastCents: last, peakCents: 400, baselineObservedAt: date)
                let next = input(context)
                XCTAssertEqual(AggregationWalletPresentation.cards(next.aggregatedProviders).first?.snapshot.balanceProgressContext, context)
                controller.updateMenu(input: next)
                XCTAssertTrue(wrapper.subviews.first === card)
                XCTAssertEqual(card.overviewLayout, frames)
                let label = try XCTUnwrap(balanceSubtitle(in: card)).label
                XCTAssertEqual(label.stringValue, next.aggregatedProviders[0].snapshot.balanceSubtitle(timeZone: makeSettings().displayTimeZone))
            }
        }
        controller.updateMenu(input: input(nil, recharge: .init(amountCents: 100, observedAt: start)))
        XCTAssertTrue(card.subviews.contains { $0.identifier?.rawValue == "balance.subtitle" })
        XCTAssertEqual(controller.aggregationPlacementCountForTesting, placements)
        let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
            horizontalPadding: 6, keepMenuOpenAfterRefresh: true, showQuotaProgressBar: false)
        controller.update(snapshot: .placeholder, refreshDate: nil, menuInput: input(nil), settings: settings)
        let updated = try XCTUnwrap(wrapper.subviews.first as? MenuHoverLinkHostView)
        XCTAssertNil(updated.overviewLayout?.progress)
        XCTAssertNotNil(updated.overviewLayout?.balanceRecharge)
        XCTAssertTrue(updated.subviews.contains { $0.identifier?.rawValue == "balance.subtitle" })
    }

    @MainActor
    func testBaselineHelperMatchesAppKitAnchorsThroughFlippedAndUnflippedParents() {
        final class Flipped: NSView { override var isFlipped: Bool { true } }
        for host in [NSView(frame: NSRect(x: 0, y: 0, width: 300, height: 100)), Flipped(frame: NSRect(x: 0, y: 0, width: 300, height: 100))] {
            let amount = NSTextField(labelWithString: "$3.34")
            amount.font = .monospacedDigitSystemFont(ofSize: 31, weight: .semibold)
            let detail = NSTextField(labelWithString: "Balance")
            detail.font = .systemFont(ofSize: 13)
            for label in [amount, detail] { label.translatesAutoresizingMaskIntoConstraints = false; host.addSubview(label) }
            NSLayoutConstraint.activate([
                amount.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                amount.topAnchor.constraint(equalTo: host.topAnchor, constant: 10),
                amount.widthAnchor.constraint(equalToConstant: 120), amount.heightAnchor.constraint(equalToConstant: 48),
                detail.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 130),
                detail.widthAnchor.constraint(equalToConstant: 120), detail.heightAnchor.constraint(equalToConstant: 18),
                detail.firstBaselineAnchor.constraint(equalTo: amount.firstBaselineAnchor)])
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(StatusItemController.overviewBaselineY(for: amount, in: host),
                StatusItemController.overviewBaselineY(for: detail, in: host), accuracy: 0.5)
        }
    }
}

extension StatusItemControllerTests {
    @MainActor
    func testDirectThirdPartyBalanceMatchesAggregationCard() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let context = BalanceProgressContext(baselineCents: 400, lastCents: 334, peakCents: 400, baselineObservedAt: date)
        let snapshot = Snapshot.balance("single", 3.34, "USD", URL(string: "https://fixture.example"), date,
            progressPercentage: 83.5, progressContext: context)
        controller.start(snapshot: snapshot, refreshDate: date, menuInput: makeMenuInput(), settings: makeSettings())
        let card = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? MenuHoverLinkHostView)
        XCTAssertNil(card.overviewLayout?.link)
        XCTAssertNotNil(card.overviewLayout?.balanceRecharge)
        XCTAssertNotNil(card.overviewLayout?.progress)
        XCTAssertTrue(card.subviews.contains { $0.identifier?.rawValue == "balance.subtitle" })
        let recharge = BalanceRecharge(amountCents: 100, observedAt: date)
        let charged = Snapshot.balance("single", 3.34, "USD", URL(string: "https://fixture.example"), date,
            progressPercentage: 83.5, recharge: recharge, progressContext: context)
        controller.update(snapshot: charged, refreshDate: date, menuInput: makeMenuInput(), settings: makeSettings())
        let updated = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? MenuHoverLinkHostView)
        XCTAssertNil(updated.overviewLayout?.link)
        XCTAssertNotNil(updated.overviewLayout?.balanceRecharge)
        XCTAssertNotNil(updated.overviewLayout?.progress)
    }

    @MainActor
    func testNonOfficialCodexResetCardsKeepBalanceBodyAndScrollBelowIt() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let now = Date()
        let resets = CodexBankedReset(cards: (0..<4).map { index in
            CodexBankedResetCard(id: "relay-\(index)", resetType: "codex_rate_limits",
                titleText: tr(.keyCodexBankedResetFullResetTitle),
                windowText: tr(.keyCodexBankedResetFullResetWindow),
                expiresAt: now.addingTimeInterval(Double(index + 1) * 86_400),
                expiresText: "later", remainingText: "1d", windowKeys: nil)
        })
        let snapshot = Snapshot.balance("tokenshop", 12.5, "USD", URL(string: "https://fixture.example"), now,
            progressPercentage: 62.5, bankedReset: resets)
        let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
            horizontalPadding: 6, keepMenuOpenAfterRefresh: true, showQuotaProgressBar: true,
            showBankedReset: true, showNonOfficialBankedReset: true)
        controller.start(snapshot: snapshot, refreshDate: now, menuInput: makeMenuInput(), settings: settings)

        let card = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? MenuHoverLinkHostView)
        let layout = try XCTUnwrap(card.overviewLayout)
        func descendants(_ view: NSView) -> [NSView] {
            view.subviews + view.subviews.flatMap(descendants)
        }
        let balanceAmount = try XCTUnwrap(descendants(card).compactMap { $0 as? OverviewNumericTextView }.first {
            if case .thirdPartyBalance = $0.sample?.identity { return true }
            return false
        })
        XCTAssertEqual(balanceAmount.currentValue, 12.5, accuracy: 0.001)
        XCTAssertEqual(try providerTitle(in: card).label.stringValue, snapshot.overviewProvider)
        XCTAssertNotNil(layout.progress, "the balance layout retains its progress slot")
        XCTAssertTrue(descendants(card).contains { $0 is QuotaProgressView },
            "the original balance progress bar remains visible")
        let resetSection = try XCTUnwrap(card.subviews.compactMap { $0 as? OpenCodexOverviewSectionView }
            .first { $0.sectionID == .bankedReset })
        let sectionLayout = try XCTUnwrap(layout.sectionLayouts.first { $0.id == .bankedReset })
        let progress = try XCTUnwrap(layout.progress)
        XCTAssertEqual(progress.minY - sectionLayout.frame.maxY, OpenCodexCardLayout.metrics.sectionSpacing)
        XCTAssertEqual(resetSection.frame, sectionLayout.frame)
        XCTAssertNotNil(descendants(card).compactMap { $0 as? BankedResetTicketScrollView }.first,
            "long reset-card lists keep their bounded, scrollable viewport on relay cards")
        XCTAssertNotNil((try providerTitle(in: card).label as? HoverLinkTextField)?.onActivate)
    }

    @MainActor
    func testResetCardTitleHoverNamesTheOwnerAndUpdatesWithoutReplacingTheMenu() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .simplifiedChinese
        let now = Date()
        for (client, name) in [(AssistantClient.codex, "ChatGPT"), (.claude, "Claude")] {
            let controller = makeController()
            defer { controller.teardown() }
            let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
                horizontalPadding: 6, keepMenuOpenAfterRefresh: true, showBankedReset: true, showNonOfficialBankedReset: true)
            let input = makeMenuInput(activeClient: client)
            func snapshot(_ email: String?) -> Snapshot {
                .balance("Relay", 1.15, "USD", nil, now, progressPercentage: 75, bankedReset: CodexBankedReset(cards: [], ownerEmail: email))
            }
            controller.start(snapshot: snapshot("owner@example.com"), refreshDate: now, menuInput: input, settings: settings)
            let menu = controller.statusMenuForTesting
            let host = try XCTUnwrap(menu.items.first?.view as? MenuHoverLinkHostView)
            let section = try XCTUnwrap(host.subviews.compactMap { $0 as? OpenCodexBankedResetSectionView }.first)
            let title = try XCTUnwrap((section.titleView as? AccountMarqueeView)?.accountLabel as? HoverLinkTextField)
            XCTAssertEqual(title.hoverHint, "\(name) 账户：owner@example.com")
            XCTAssertNil(title.onActivate)
            controller.menuWillOpen(menu)
            defer { controller.menuDidClose(menu) }
            let ink = title.visibleTextHitRect
            host.forwardHover(atHostPoint: host.convert(NSPoint(x: ink.midX, y: ink.midY), from: title))
            XCTAssertTrue(title.isHoverHintScheduled)
            let balanceSection = try XCTUnwrap(host.sectionFocus.sections[.legacyQuota])
            let identifiers = Set(balanceSection.subviews.compactMap { $0.identifier?.rawValue })
            XCTAssertTrue(["overview.providerTitle", "overview.refreshTime", "overview.quotaDetail", "balance.subtitle"]
                .allSatisfy { identifiers.contains($0) })
            XCTAssertTrue(balanceSection.subviews.contains { $0 is OverviewNumericTextView })
            XCTAssertTrue(balanceSection.subviews.contains { $0 is QuotaProgressView })
            balanceSection.focusReduceMotionForTesting = true
            balanceSection.focusReduceTransparencyForTesting = false
            host.sectionFocus.setHintFocus(.bankedReset, from: .bankedReset)
            XCTAssertEqual(balanceSection.focusState, .receded)
            XCTAssertEqual(balanceSection.alphaValue, 0.5)
            XCTAssertFalse(balanceSection.contentFilters.isEmpty)
            XCTAssertEqual(section.focusState, .focused)
            host.sectionFocus.setHintFocus(nil, from: .bankedReset)
            XCTAssertEqual(balanceSection.focusState, .normal)
            XCTAssertTrue(balanceSection.contentFilters.isEmpty)
            XCTAssertEqual(title.attributedStringValue.attribute(.underlineStyle, at: 0, effectiveRange: nil) as? Int,
                NSUnderlineStyle.single.rawValue)
            host.forwardHover(atHostPoint: NSPoint(x: -1, y: -1))
            XCTAssertNil(title.attributedStringValue.attribute(.underlineStyle, at: 0, effectiveRange: nil))
            controller.update(snapshot: snapshot("other@example.com"), refreshDate: now, menuInput: input, settings: settings)
            XCTAssertEqual(title.hoverHint, "\(name) 账户：other@example.com")
            controller.update(snapshot: snapshot(nil), refreshDate: now, menuInput: input, settings: settings)
            XCTAssertEqual(title.hoverHint, "")
            XCTAssertTrue(menu.items.first?.view === host)
        }
    }

    @MainActor
    func testRelayBalanceLabelAndCachedResetTicketStayCorrectAcrossLanguageChange() throws {
        let oldLanguage = AppLanguage.selected
        defer { AppLanguage.selected = oldLanguage }
        let now = Date()
        let expiration = ISO8601DateFormatter().string(from: now.addingTimeInterval(8 * 86_400 + 22.5 * 3_600))
        let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
            horizontalPadding: 6, keepMenuOpenAfterRefresh: true, showQuotaProgressBar: true,
            showBankedReset: true, showNonOfficialBankedReset: true)
        for client in [AssistantClient.codex, .claude] {
            AppLanguage.selected = .german
            let resets: CodexBankedReset
            if client == .codex {
                resets = try XCTUnwrap(OfficialQuotaResponseParser.parseBankedResetCredits(object: [
                    "credits": [["id": "ticket", "reset_type": "codex_rate_limits", "expires_at": expiration]],
                ], now: now))
            } else {
                resets = try XCTUnwrap(OfficialQuotaResponseParser.parseClaudeBankedReset(object: [
                    "cedar_ember": ["eligible": true, "grants": [["id": "ticket", "type": "full",
                        "resets_left": 1, "clears": ["five_hour", "seven_day"], "ends_at": expiration]]],
                ], now: now))
            }
            let snapshot = Snapshot.balance("Relay", 1.87, "USD", nil, now, progressPercentage: 85,
                progressContext: .init(baselineCents: 220, lastCents: 187, peakCents: 220, baselineObservedAt: now),
                bankedReset: resets)
            let controller = makeController()
            defer { controller.teardown() }
            controller.start(snapshot: snapshot, refreshDate: now, menuInput: makeMenuInput(activeClient: client), settings: settings)
            let menu = controller.statusMenuForTesting
            let host = try XCTUnwrap(menu.items.first?.view as? MenuHoverLinkHostView)
            let balanceSection = try XCTUnwrap(host.subviews.compactMap { $0 as? OpenCodexOverviewSectionView }
                .first { $0.sectionID == .legacyQuota })
            let detail = try XCTUnwrap(balanceSection.subviews.first { $0.identifier?.rawValue == "overview.quotaDetail" } as? AccountMarqueeView)
            let balance = try XCTUnwrap(balanceSection.subviews.compactMap { $0 as? OverviewNumericTextView }.first)
            let progress = try XCTUnwrap(host.overviewLayout?.progress)
            XCTAssertTrue(try XCTUnwrap(host.overviewLayout).balanceSubtitleIsBelowAmount)
            XCTAssertEqual(detail.accountLabel.stringValue, "Restguthaben")
            XCTAssertGreaterThan(detail.frame.minY, progress.maxY)
            XCTAssertEqual(StatusItemController.overviewBaselineY(for: detail.accountLabel, in: host),
                StatusItemController.overviewBaselineY(for: balance.textField, in: host), accuracy: 0.5)

            func ticketText(_ id: String, under view: NSView) -> String? {
                if let label = view as? NSTextField, label.identifier?.rawValue == "codex.bankedReset." + id {
                    return label.stringValue
                }
                return view.subviews.lazy.compactMap { ticketText(id, under: $0) }.first
            }
            XCTAssertEqual(ticketText("ticketTitle", under: host), "Vollständiger Reset")
            XCTAssertEqual(ticketText("ticketWindow", under: host), "5 Std. + 7 Tage")
            controller.menuWillOpen(menu)
            defer { controller.menuDidClose(menu) }
            AppLanguage.selected = .simplifiedChinese
            controller.updateMenu(input: makeMenuInput(activeClient: client))
            XCTAssertTrue(menu.items.first?.view === host)
            XCTAssertEqual(detail.accountLabel.stringValue, "剩余余额")
            XCTAssertEqual(ticketText("ticketTitle", under: host), "完全重置")
            XCTAssertEqual(ticketText("ticketWindow", under: host), "5 小时 + 7 日")
            XCTAssertEqual(ticketText("remaining", under: host), "8 天 22 小时")
        }
    }

    @MainActor
    func testNonOfficialClaudeResetCardsUseCachedCardsBelowBalanceAndRespectToggle() throws {
        let now = Date()
        let reset = CodexBankedReset(cards: [
            CodexBankedResetCard(id: "claude-relay", resetType: "full",
                titleText: tr(.keyCodexBankedResetFullResetTitle),
                windowText: tr(.keyCodexBankedResetFullResetWindow),
                expiresAt: now.addingTimeInterval(86_400), expiresText: "later", remainingText: "1d")
        ])
        let snapshot = Snapshot.balance("claude-relay", 8.5, "USD", URL(string: "https://fixture.example"), now,
            progressPercentage: 42.5, bankedReset: reset)
        func settings(showNonOfficial: Bool) -> StatusItemController.MenuBarSettings {
            StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
                horizontalPadding: 6, keepMenuOpenAfterRefresh: true, showQuotaProgressBar: true,
                showBankedReset: true, showNonOfficialBankedReset: showNonOfficial)
        }
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: snapshot, refreshDate: now,
            menuInput: makeMenuInput(activeClient: .claude), settings: settings(showNonOfficial: true))
        let card = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? MenuHoverLinkHostView)
        let layout = try XCTUnwrap(card.overviewLayout)
        XCTAssertNotNil(layout.progress)
        XCTAssertTrue(card.subviews.contains { $0 is OpenCodexBankedResetSectionView })
        let balanceSection = try XCTUnwrap(card.subviews.compactMap { $0 as? OpenCodexOverviewSectionView }
            .first { $0.sectionID == .legacyQuota })
        XCTAssertNotNil((try providerTitle(in: balanceSection).label as? HoverLinkTextField)?.onActivate)

        let hidden = makeController()
        defer { hidden.teardown() }
        hidden.start(snapshot: snapshot, refreshDate: now,
            menuInput: makeMenuInput(activeClient: .claude), settings: settings(showNonOfficial: false))
        let hiddenCard = try XCTUnwrap(hidden.statusMenuForTesting.items.first?.view as? MenuHoverLinkHostView)
        XCTAssertFalse(hiddenCard.subviews.contains { $0 is OpenCodexBankedResetSectionView })
    }
}

extension StatusItemControllerTests {
    @MainActor
    func testOfficialDirectAndAggregationUseIdenticalCardPresentation() throws {
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let snapshot = Snapshot.official("Official", 94, "5h", "1h", date, windows: [
            .init(kind: .fiveHour, remaining: 94, label: "5h", daysText: "5h", reset: "1h", durationSeconds: 18_000),
            .init(kind: .sevenDay, remaining: 68, label: "7d", daysText: "7d", reset: "2d", durationSeconds: 604_800)
        ], lunaReserve: .init(status: .available, remaining: 80, reset: "1h"),
        bankedReset: .init(cards: [.init(id: "ticket", resetType: "codex_rate_limits", titleText: "Full reset",
            expiresAt: date.addingTimeInterval(86_400), expiresText: "later")]), resetForecast: .demo(updatedAt: date))
        func fingerprint(_ view: NSView) -> [String] {
            let label = view as? NSTextField
            // AppKit may lazily add private backing views after layout. Compare
            // our controls, not those implementation details inside leaf controls.
            let children = view is NSTextField || view is NSImageView ? [] : view.subviews.flatMap(fingerprint)
            return ["\(type(of: view))|\(view.frame)|\(label?.stringValue ?? "")|\(label?.font?.fontName ?? "")|\(label?.font?.pointSize ?? 0)"] + children
        }
        for snapshot in [snapshot, Snapshot.providerError("Official", reason: "Fixture failure", cachedBalance: nil)] {
            for account in [OpenAIAccountPresentation(email: "fixture@example.test", subscription: .plus),
                            OpenAIAccountPresentation(email: nil)] {
                for note in ["Fixture alias", ""] {
                    let direct = makeController()
                    let aggregated = makeController()
                    defer { direct.teardown(); aggregated.teardown() }
                    let source = ProviderSummarySource(id: "official", name: "Official", isOfficial: true,
                        query: nil, officialAccessToken: nil, notes: note)
                    let display = AggregatedProviderDisplay(entry: .init(source: source, role: .default),
                        identity: .init(providerID: "official", accountScope: "fixture", configurationRevision: "fixture"),
                        snapshot: snapshot, account: account, status: .fresh, reason: nil, fetchedAt: date)
                    func input(aggregation: Bool) -> StatusItemController.MenuInput {
                        .init(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
                            openAIAccount: aggregation ? nil : account, statusLinks: [], showQuickSwitchMenu: false,
                            showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false,
                            directProviderNotes: [note], directProviderIsOfficial: true,
                            aggregatedProviders: aggregation ? [display] : [])
                    }
                    direct.start(snapshot: snapshot, refreshDate: date, menuInput: input(aggregation: false), settings: makeSettings())
                    aggregated.start(snapshot: .placeholder, refreshDate: nil, menuInput: input(aggregation: true), settings: makeSettings())
                    let directCard = try XCTUnwrap(direct.statusMenuForTesting.items.first?.view)
                    let aggregateCard = try XCTUnwrap((aggregated.statusMenuForTesting.items.first?.view as? NSScrollView)?.documentView?.subviews.first?.subviews.first)
                    // Pace bars lay out their track lazily; compare settled geometry.
                    directCard.layoutSubtreeIfNeeded()
                    aggregateCard.layoutSubtreeIfNeeded()
                    XCTAssertEqual(fingerprint(directCard), fingerprint(aggregateCard))
                    XCTAssertEqual((directCard as? MenuHoverLinkHostView)?.overviewLayout,
                                   (aggregateCard as? MenuHoverLinkHostView)?.overviewLayout)
                }
            }
        }
    }

    @MainActor
    func testRussianStatusSlotMakesLongProviderTitleScrollWhileTracking() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .russian
        let controller = makeController()
        defer { controller.teardown() }
        let date = Date()
        var snapshot = Snapshot.official("ChatGPT Official", 80, "5h", nil, date)
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .claude,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderID: "official")
        let settings = makeSettings()
        controller.start(snapshot: snapshot, refreshDate: date, menuInput: input, settings: settings)
        let menu = controller.statusMenuForTesting
        let card = try XCTUnwrap(menu.items.first?.view as? MenuHoverLinkHostView)
        let initial = try providerTitle(in: card)
        let header = try XCTUnwrap(initial.view.superview)
        XCTAssertTrue(initial.view is NSTextField)
        XCTAssertEqual(initial.view.frame, header.convert(try XCTUnwrap(card.overviewLayout).title, from: card))

        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        snapshot.quotaStatus = .error(at: date.addingTimeInterval(-59 * 60), source: .oauthAPI)
        controller.update(snapshot: snapshot, refreshDate: date, menuInput: input, settings: settings)
        XCTAssertTrue(menu.items.first?.view === card)
        let slot = try XCTUnwrap(header.subviews.compactMap { $0 as? StatusSlotView }.first)
        let title = try XCTUnwrap(providerTitle(in: card).view as? AccountMarqueeView)
        XCTAssertEqual(slot.textForTesting, "⚠︎ 59 мин назад · OAuth API")
        XCTAssertEqual(slot.frame.width, 166)
        let visibleContentMinX = header.convert(NSPoint(x: slot.visibleContentMinX, y: 0), from: slot).x
        XCTAssertEqual(title.frame.maxX + 6, visibleContentMinX, accuracy: 0.01)
        XCTAssertEqual(title.accountLabel.stringValue, "ChatGPT Official")
        XCTAssertEqual(title.accountLabel.lineBreakMode, .byClipping)
        XCTAssertGreaterThan(title.accountLabel.frame.width, title.frame.width)
        XCTAssertTrue(title.isScrollable)
        XCTAssertTrue(title.respectsReduceMotion)
        XCTAssertTrue(title.isAccessibilityElement())
        XCTAssertFalse(title.accountLabel.isAccessibilityElement())
        XCTAssertEqual(title.accessibilityLabel(), "ChatGPT Official")
        XCTAssertEqual(title.toolTip, "ChatGPT Official")
        XCTAssertEqual(title.accountLabel.identifier, title.identifier)

        let rebuilt = makeController()
        defer { rebuilt.teardown() }
        rebuilt.start(snapshot: snapshot, refreshDate: date, menuInput: input, settings: settings)
        let rebuiltCard = try XCTUnwrap(rebuilt.menuItemsForTesting.first?.view)
        XCTAssertEqual(try providerTitle(in: rebuiltCard).view.frame, title.frame)
        var shortSnapshot = Snapshot.official("Claude", 80, "5h", nil, date)
        shortSnapshot.quotaStatus = snapshot.quotaStatus
        controller.update(snapshot: shortSnapshot, refreshDate: date, menuInput: input, settings: settings)
        let short = try providerTitle(in: card)
        XCTAssertTrue(short.view is NSTextField)
        XCTAssertEqual(short.view.frame, title.frame)
        XCTAssertEqual(short.label.stringValue, "Claude")

        shortSnapshot.quotaStatus = nil
        controller.update(snapshot: shortSnapshot, refreshDate: date, menuInput: input, settings: settings)
        XCTAssertEqual(try providerTitle(in: card).view.frame, initial.view.frame)
        XCTAssertFalse(header.subviews.contains { $0 is StatusSlotView })
    }

    @MainActor
    func testClaudeTitleUsesVisibleStatusContentAndTracksWidthChangesInPlace() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        let date = Date()
        let liveSnapshot = Snapshot.official("Claude Official", 80, "5h", nil, date)
        let input = makeMenuInput()
        let settings = makeSettings()

        for language in [AppLanguage.english, .simplifiedChinese] {
            AppLanguage.selected = language
            let controller = makeController()
            defer { controller.teardown() }
            var snapshot = liveSnapshot
            snapshot.quotaStatus = .realtime(.mod, at: date)
            controller.start(snapshot: snapshot, refreshDate: date, menuInput: input, settings: settings)
            let card = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? MenuHoverLinkHostView)
            let title = try providerTitle(in: card)
            let header = try XCTUnwrap(title.view.superview)
            let slot = try XCTUnwrap(header.subviews.compactMap { $0 as? StatusSlotView }.first)
            let visibleContentMinX = header.convert(NSPoint(x: slot.visibleContentMinX, y: 0), from: slot).x

            XCTAssertTrue(title.view is NSTextField, "\(language)")
            XCTAssertLessThanOrEqual(title.view.frame.maxX + 6, visibleContentMinX + 0.01, "\(language)")
        }

        AppLanguage.selected = .russian
        let controller = makeController()
        defer { controller.teardown() }
        var snapshot = liveSnapshot
        snapshot.quotaStatus = .realtime(.mod, at: date)
        controller.start(snapshot: snapshot, refreshDate: date, menuInput: input, settings: settings)
        let menu = controller.statusMenuForTesting
        let card = try XCTUnwrap(menu.items.first?.view as? MenuHoverLinkHostView)
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }

        snapshot.quotaStatus = .error(at: date.addingTimeInterval(-59 * 60), source: .oauthAPI)
        controller.update(snapshot: snapshot, refreshDate: date, menuInput: input, settings: settings)
        XCTAssertTrue(menu.items.first?.view === card)
        XCTAssertTrue(try providerTitle(in: card).view is AccountMarqueeView)

        snapshot.quotaStatus = .realtime(.mod, at: date)
        controller.update(snapshot: snapshot, refreshDate: date, menuInput: input, settings: settings)
        XCTAssertTrue(menu.items.first?.view === card)
        XCTAssertTrue(try providerTitle(in: card).view is NSTextField)
    }

    @MainActor
    func testLongBalanceTitleKeepsHoverAndOpensWebsiteFromVisibleTextOnly() throws {
        let website = try XCTUnwrap(URL(string: "https://example.test/billing"))
        var opened: [URL] = []
        let controller = makeController(openStatusLink: { opened.append($0) })
        defer { controller.teardown() }
        let date = Date()
        let name = "A long billing provider name that needs room to scroll"
        let snapshot = Snapshot.balance(name, 42, "USD", website, date, progressPercentage: nil)
        controller.start(snapshot: snapshot, refreshDate: date, menuInput: makeMenuInput(), settings: makeSettings())
        let card = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? MenuHoverLinkHostView)
        let title = try providerTitle(in: card)
        let marquee = try XCTUnwrap(title.view as? AccountMarqueeView)
        let link = try XCTUnwrap(title.label as? HoverLinkTextField)
        XCTAssertEqual(link.stringValue, name)
        XCTAssertEqual(marquee.accessibilityRole(), .link)
        XCTAssertEqual(marquee.toolTip, name)

        func click(at point: NSPoint) throws {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
                timestamp: 0, windowNumber: 0, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            link.mouseDown(with: event)
        }
        let visible = NSPoint(x: link.visibleTextHitRect.minX + 8, y: link.visibleTextHitRect.midY)
        let clipped = NSPoint(x: marquee.bounds.maxX + 8, y: visible.y)
        XCTAssertTrue(link.visibleTextHitRect.contains(clipped))
        card.forwardHover(atHostPoint: card.convert(visible, from: link))
        XCTAssertNotNil(link.attributedStringValue.attribute(.underlineStyle, at: 0, effectiveRange: nil))
        XCTAssertEqual(link.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor, .linkColor)
        card.forwardHover(atHostPoint: card.convert(clipped, from: link))
        XCTAssertNil(link.attributedStringValue.attribute(.underlineStyle, at: 0, effectiveRange: nil))
        try click(at: clipped)
        XCTAssertTrue(opened.isEmpty)
        try click(at: visible)
        XCTAssertEqual(opened, [website])
        XCTAssertTrue(marquee.accessibilityPerformPress())
        XCTAssertEqual(opened, [website, website])
    }

    @MainActor
    func testRussianBalanceTitleRevealsItsFullEndingAfterRefreshAndHover() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .russian
        let controller = makeController()
        defer { controller.teardown() }
        let name = "ChatGPT Official Billing and Balance Demo"
        let website = try XCTUnwrap(URL(string: "https://example.com"))
        let date = Date()
        let settings = makeSettings()
        let input = makeMenuInput()
        func snapshot(at date: Date) -> Snapshot {
            .balance(name, 42, "USD", website, date, progressPercentage: nil)
        }
        controller.start(snapshot: snapshot(at: date), refreshDate: date, menuInput: input, settings: settings)
        let menu = controller.statusMenuForTesting
        let card = try XCTUnwrap(menu.items.first?.view as? MenuHoverLinkHostView)
        let title = try providerTitle(in: card)
        let marquee = try XCTUnwrap(title.view as? AccountMarqueeView)
        let link = try XCTUnwrap(title.label as? HoverLinkTextField)
        let font = try XCTUnwrap(link.font)
        let textWidth = AccountMarqueeView.textWidth(of: name, font: font)

        func assertFullTravel(_ phase: String, line: UInt = #line) {
            XCTAssertEqual(link.stringValue, name, phase, line: line)
            XCTAssertGreaterThanOrEqual(link.frame.width, textWidth, phase, line: line)
            XCTAssertEqual(marquee.scrollDistance, link.frame.width - marquee.bounds.width + marquee.edgeFadeInset,
                accuracy: 0.5, phase, line: line)
            XCTAssertLessThanOrEqual(link.frame.maxX - marquee.scrollDistance, marquee.bounds.maxX, phase, line: line)
            let paragraph = link.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
            XCTAssertEqual(paragraph?.lineBreakMode, .byClipping, phase, line: line)
        }

        assertFullTravel("initial")
        let window = NSWindow(contentRect: card.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = card
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil) }
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        let refreshedAt = date.addingTimeInterval(60)
        controller.update(snapshot: snapshot(at: refreshedAt), refreshDate: refreshedAt, menuInput: input, settings: settings)
        XCTAssertTrue(try providerTitle(in: card).view === marquee)
        assertFullTravel("refreshed")
        let point = NSPoint(x: link.visibleTextHitRect.minX + 8, y: link.visibleTextHitRect.midY)
        card.forwardHover(atHostPoint: card.convert(point, from: link))
        XCTAssertNotNil(link.attributedStringValue.attribute(.underlineStyle, at: 0, effectiveRange: nil))
        assertFullTravel("hovered")
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            let animation = try XCTUnwrap(link.layer?.animation(forKey: AccountMarqueeView.animationKey) as? CAKeyframeAnimation)
            let positions = try XCTUnwrap(animation.values as? [NSNumber])
            XCTAssertEqual(positions[2].doubleValue, -marquee.scrollDistance, accuracy: 0.01)
            XCTAssertEqual(positions[3], positions[2], "hold the ending before scrolling back")
            XCTAssertEqual(positions.last?.doubleValue, 0)
        }

        // Inspect the image Core Animation translates, since drawing a detached
        // text field at its full width can succeed even with a clipped menu.
        let layer = try XCTUnwrap(link.layer)
        link.needsDisplay = true
        layer.displayIfNeeded()
        let contents = try XCTUnwrap(layer.contents, "the scrolling layer must have a full-width backing image")
        XCTAssertEqual(CFGetTypeID(contents as CFTypeRef), CGImage.typeID)
        let image = NSBitmapImageRep(cgImage: contents as! CGImage)
        let textEnd = min(image.pixelsWide, Int(textWidth * CGFloat(image.pixelsWide) / link.bounds.width))
        let ending = (textEnd - 25)..<textEnd
        XCTAssertTrue(ending.contains { x in
            (0..<image.pixelsHigh).contains { y in (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.3 }
        }, "the layer must contain the final word when the viewport reaches it")
    }

    @MainActor
    func testNotesCanSwitchProviderTitleBetweenStaticAndScrollingInPlace() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let date = Date()
        var snapshot = Snapshot.official("Codex Demo", 80, "5h", nil, date)
        snapshot.quotaStatus = .error(at: date, source: .oauthAPI)
        func input(notes: [String]) -> StatusItemController.MenuInput {
            .init(choices: [], quickSwitchSummaries: [:], activeClient: .claude, openAIAccount: nil, statusLinks: [],
                showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false,
                directProviderNotes: notes)
        }
        controller.start(snapshot: snapshot, refreshDate: date, menuInput: input(notes: []), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let card = try XCTUnwrap(menu.items.first?.view)
        let initial = try providerTitle(in: card)
        let header = try XCTUnwrap(initial.view.superview)
        XCTAssertTrue(initial.view is NSTextField)
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        controller.updateMenu(input: input(notes: ["First long note", "Second long note"]))
        let title = try XCTUnwrap(providerTitle(in: card).view as? AccountMarqueeView)
        XCTAssertEqual(title.accountLabel.stringValue, "Codex Demo")
        XCTAssertLessThan(title.frame.width, initial.view.frame.width)
        let tags = header.subviews.compactMap { $0 as? AggregationNoteTagView }
        let slot = try XCTUnwrap(header.subviews.compactMap { $0 as? StatusSlotView }.first)
        let visibleContentMinX = header.convert(NSPoint(x: slot.visibleContentMinX, y: 0), from: slot).x
        XCTAssertEqual(tags.count, 2)
        XCTAssertTrue(tags.allSatisfy { $0.frame.minX >= title.frame.maxX + 8 && $0.frame.maxX <= visibleContentMinX - 6 })
        controller.updateMenu(input: input(notes: []))
        XCTAssertTrue(menu.items.first?.view === card)
        let restored = try providerTitle(in: card)
        XCTAssertTrue(restored.view is NSTextField)
        XCTAssertEqual(restored.view.frame.maxX + 6, visibleContentMinX, accuracy: 0.01)
    }

    @MainActor
    func testLongErrorAndLoadingProviderTitlesScroll() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let name = "A very long provider name when the first quota refresh is pending"
        let date = Date()
        let error = Snapshot.providerError(name, reason: "Fixture unavailable", cachedBalance: nil)
        controller.start(snapshot: error, refreshDate: date, menuInput: makeMenuInput(), settings: makeSettings())
        let errorCard = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        XCTAssertTrue(try providerTitle(in: errorCard).view is AccountMarqueeView)

        let source = ProviderSummarySource(id: "loading-title", name: name, isOfficial: false, query: nil, officialAccessToken: nil)
        let display = AggregatedProviderDisplay(entry: .init(source: source, role: .default),
            identity: .init(providerID: source.id, accountScope: "fixture", configurationRevision: "fixture"),
            snapshot: .loadingProvider(name), account: nil, status: .loading, reason: nil, fetchedAt: nil)
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false, aggregatedProviders: [display])
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input, settings: makeSettings())
        let document = try XCTUnwrap((controller.menuItemsForTesting.first?.view as? NSScrollView)?.documentView)
        let loading = try providerTitle(in: document)
        XCTAssertTrue(loading.view is AccountMarqueeView)
        XCTAssertEqual(loading.label.stringValue, name)
    }

    @MainActor
    func testDirectOfficialNoteUpdatesInPlaceWhileTracking() throws {
        let controller = makeController()
        defer { controller.teardown() }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let snapshot = Snapshot.official("Official", 94, "5h", nil, date)
        func input(_ note: String) -> StatusItemController.MenuInput {
            .init(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
                openAIAccount: .init(email: "fixture@example.test", subscription: .plus), statusLinks: [],
                showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false,
                showStatusMenu: false, directProviderNotes: note.isEmpty ? [] : [note], directProviderIsOfficial: true)
        }
        controller.start(snapshot: snapshot, refreshDate: date, menuInput: input("Old alias"), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let card = try XCTUnwrap(menu.items.first?.view)
        let header = try XCTUnwrap(card.subviews.first { $0 is OpenCodexAccountSectionView })
        let size = card.frame.size
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        controller.updateMenu(input: input("New alias"))
        XCTAssertTrue(menu.items.first?.view === card)
        XCTAssertEqual(header.subviews.compactMap { $0 as? AggregationNoteTagView }.first?.textView.accountLabel.stringValue, "New alias")
        XCTAssertTrue(header.subviews.contains { $0 is AccountEmailView })
        controller.updateMenu(input: input(""))
        XCTAssertFalse(header.subviews.contains { $0 is AggregationNoteTagView })
        XCTAssertEqual(card.frame.size, size)
    }
}

extension StatusItemControllerTests {
    @MainActor
    func testRechargeConsumptionHintUsesSameSubtitleInDirectAndAggregation() throws {
        let oldLanguage = AppLanguage.selected
        defer { AppLanguage.selected = oldLanguage }
        let parser = ISO8601DateFormatter()
        let date = try XCTUnwrap(parser.date(from: "2026-10-16T13:50:00Z"))
        let zone = try XCTUnwrap(TimeZone(identifier: "UTC"))
        let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
            horizontalPadding: 6, keepMenuOpenAfterRefresh: true, displayTimeZone: zone)
        let snapshot = Snapshot.balance("tokenshop", 0.68, "USD", URL(string: "https://fixture.example"), date,
            progressPercentage: 68.0 / 318 * 100, recharge: .init(amountCents: 100, observedAt: date),
            progressContext: .init(baselineCents: 318, lastCents: 68, peakCents: 318, baselineObservedAt: date))
        func fields(_ view: NSView) -> [HoverLinkTextField] {
            (view as? HoverLinkTextField).map { [$0] } ?? view.subviews.flatMap(fields)
        }
        for snapshot in [snapshot, Snapshot.balance("tokenshop", 0.68, "USD", snapshot.websiteURL, date,
            progressPercentage: snapshot.progressPercentage, progressContext: snapshot.balanceProgressContext)] {
            for language in AppLanguage.allCases where language != .system {
                AppLanguage.selected = language
                let rechargePhrase = tr(.keyBalanceLastRecharge, language: language)
                for aggregation in [false, true] {
                    func rechargePhraseLocation(in text: NSAttributedString) throws -> Int {
                        let range = (text.string as NSString).range(of: rechargePhrase)
                        let isValid = range.location != NSNotFound && range.length > 0
                            && NSMaxRange(range) <= text.length
                        return try XCTUnwrap(isValid ? range.location : nil,
                            "Missing recharge phrase '\(rechargePhrase)' in '\(text.string)' for \(language.rawValue), aggregation=\(aggregation)")
                    }

                    let controller = makeController()
                    defer { controller.teardown() }
                    let source = ProviderSummarySource(id: "fixture", name: "tokenshop", isOfficial: false,
                        query: nil, officialAccessToken: nil, websiteURL: snapshot.websiteURL, notes: "GPT")
                    let display = AggregatedProviderDisplay(entry: .init(source: source, role: .default),
                        identity: .init(providerID: "fixture", accountScope: "fixture", configurationRevision: "fixture"),
                        snapshot: snapshot, account: nil, status: .fresh, reason: nil, fetchedAt: date)
                    let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
                        openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
                        showOpenCCSwitchMenu: false, showStatusMenu: false, directProviderNotes: ["GPT"],
                        aggregatedProviders: aggregation ? [display] : [])
                    controller.start(snapshot: snapshot, refreshDate: date, menuInput: input, settings: settings)
                    let menu = controller.statusMenuForTesting
                    let root = try XCTUnwrap(menu.items.first?.view)
                    let card = try XCTUnwrap(aggregation ? (root as? NSScrollView)?.documentView?.subviews.first?.subviews.first : root)
                    let links = fields(card)
                    let hint = try XCTUnwrap(links.first { $0.textTooltipTitle != nil })
                    XCTAssertEqual(hint.stringValue, snapshot.balanceSubtitle(timeZone: zone))
                    XCTAssertTrue(hint.stringValue.contains("$2.50"))
                    XCTAssertEqual(hint.hoverPhrase, rechargePhrase)
                    XCTAssertEqual(hint.hoverHint, "10/16 13:50")
                    XCTAssertNil(hint.onActivate)
                    XCTAssertNotNil((try providerTitle(in: card).label as? HoverLinkTextField)?.onActivate)
                    if language == .german {
                        // Issue #710: the long German subtitle moves below the amount instead of scrolling.
                        XCTAssertEqual((card as? MenuHoverLinkHostView)?.overviewLayout?.balanceSubtitleIsBelowAmount, true)
                        XCTAssertFalse(hint.superview is AccountMarqueeView)
                    }
                    controller.menuWillOpen(menu)
                    let host = try XCTUnwrap(card as? MenuHoverLinkHostView)
                    host.forwardHover(atHostPoint: host.convert(NSPoint(x: hint.visibleTextHitRect.midX, y: hint.visibleTextHitRect.midY), from: hint))
                    XCTAssertTrue(hint.isHoverHintScheduled)
                    let hoveredText = hint.attributedStringValue
                    XCTAssertEqual(hoveredText.attribute(.underlineStyle, at: try rechargePhraseLocation(in: hoveredText), effectiveRange: nil) as? Int,
                                   NSUnderlineStyle.single.rawValue)
                    controller.menuDidClose(menu)
                    let closedText = hint.attributedStringValue
                    XCTAssertNil(closedText.attribute(.underlineStyle, at: try rechargePhraseLocation(in: closedText), effectiveRange: nil))
                    XCTAssertFalse(hint.isHoverHintScheduled)
                    XCTAssertFalse(hint.isHoverHintVisible)
                }
            }
        }
    }
}

extension StatusItemControllerTests {
    @MainActor
    func testReliableBalanceMismatchSplitsImmediatelyDespiteOtherLoadingOrFailingMembers() {
        let start = Date()
        var grouping = AggregationWalletGrouping()
        var peers = sharedWalletInput().aggregatedProviders
        func update(_ index: Int, _ amount: Double, _ offset: Double) {
            let date = start.addingTimeInterval(offset)
            peers[index].snapshot = .balance("tokenshop", amount, "USD", peers[index].entry.source.query?.websiteURL, date)
            peers[index].status = .fresh
            peers[index].fetchedAt = date
        }
        for i in peers.indices { update(i, 3, 0) }
        XCTAssertEqual(grouping.cards(peers, now: start).count, 1)
        update(1, 9, 1)
        peers[2].snapshot = .providerError("tokenshop", reason: "loading", cachedBalance: nil)
        peers[2].status = .loading
        peers[2].fetchedAt = nil
        let split = grouping.cards(peers, now: start.addingTimeInterval(1))
        XCTAssertFalse(split.contains { $0.groupedProviderIDs?.contains("member-0") == true && $0.groupedProviderIDs?.contains("member-1") == true })
        XCTAssertTrue(split.contains { $0.snapshot.amount == 3 })
        XCTAssertTrue(split.contains { $0.snapshot.amount == 9 })
        peers[2].status = .error
        peers[2].reason = "offline"
        let failed = grouping.cards(peers, now: start.addingTimeInterval(2))
        XCTAssertEqual(failed.map(\.identity), split.map(\.identity), "failure cannot undo known separation")
        XCTAssertTrue(failed.contains { $0.reason?.contains("offline") == true })
        for i in peers.indices { update(i, 4, 3) }
        XCTAssertGreaterThan(grouping.cards(peers, now: start.addingTimeInterval(3)).count, 1)
        XCTAssertGreaterThan(grouping.cards(peers, now: start.addingTimeInterval(3)).count, 1, "repaint cannot confirm merging")
        for i in peers.indices { update(i, 4, 4) }
        XCTAssertEqual(grouping.cards(peers, now: start.addingTimeInterval(4)).count, 1)
    }

    @MainActor
    func testBalancePartitionsSplitImmediatelyAndRequireTwoFreshRoundsToMerge() throws {
        let start = Date()
        var grouping = AggregationWalletGrouping()
        func sample(_ values: [Double], _ offset: Double) -> [AggregatedProviderDisplay] {
            var peers = sharedWalletInput().aggregatedProviders
            for i in peers.indices {
                let date = start.addingTimeInterval(offset)
                peers[i].snapshot = .balance("tokenshop", values[i], "USD", peers[i].entry.source.query?.websiteURL, date)
                peers[i].fetchedAt = date
            }
            return peers
        }
        let first = sample([3, 3, 9], 0)
        let initial = grouping.cards(first, now: start)
        XCTAssertEqual(initial.count, 2)
        XCTAssertEqual(grouping.cards(first, now: start).count, 2, "repaint preserves immediate separation")
        var partial = sample([3, 3, 9], 1)
        partial[2].status = .loading
        XCTAssertEqual(grouping.cards(partial, now: start.addingTimeInterval(1)).count, 2)
        let split = grouping.cards(sample([3, 3, 9], 2), now: start.addingTimeInterval(2))
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(split.map { $0.groupedProviderIDs?.count ?? 0 }, [2, 1])
        XCTAssertEqual(split.map(\.identity), initial.map(\.identity), "partition identity remains stable after the first mismatch")
        var failed = sample([3, 3, 9], 3)
        failed[1].status = .stale; failed[1].reason = "offline"
        let retained = grouping.cards(failed, now: start.addingTimeInterval(3))
        XCTAssertEqual(retained.map(\.identity), split.map(\.identity))
        XCTAssertEqual(retained[0].status, .stale)
        XCTAssertTrue(retained[0].reason?.contains("Grok") == true)
        XCTAssertEqual(grouping.cards(sample([4, 4, 4], 4), now: start.addingTimeInterval(4)).count, 2)
        let merged = grouping.cards(sample([4, 4, 4], 5), now: start.addingTimeInterval(5))
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged[0].snapshot.amount, 4, "never add duplicate balances")
        XCTAssertEqual(merged[0].groupedNotes, ["GPT", "Grok", "Other"])
        var cents = AggregationWalletGrouping()
        _ = cents.cards(sample([0.1 + 0.2, 0.3, 0.3], 0), now: start)
        XCTAssertEqual(cents.cards(sample([0.3, 0.3, 0.3], 1), now: start.addingTimeInterval(1)).count, 1)
    }

    @MainActor
    func testNewSameNameMemberInheritsMergedPartitionUntilReliableMismatch() {
        let start = Date()
        var grouping = AggregationWalletGrouping()
        func peers(_ amounts: [Double], offset: Double, fetched: [TimeInterval]? = nil, intervals: [Int]? = nil,
                   loading: IndexSet = []) -> [AggregatedProviderDisplay] {
            let fetched = fetched ?? Array(repeating: offset, count: amounts.count)
            return amounts.indices.map { index in
                let old = sharedWalletInput().aggregatedProviders[index]
                let interval = intervals?[index] ?? 5
                let query = BalanceQuery(
                    url: old.entry.source.query!.url, websiteURL: old.entry.source.query!.websiteURL,
                    apiKey: old.entry.source.query!.apiKey, intervalMinutes: interval, timeoutSeconds: 10,
                    isRightCode: false, subscriptionPrefix: "/codex", nativeBalanceProvider: nil, isNewAPI: false,
                    additionalHeaders: [:]
                )
                let source = ProviderSummarySource(
                    id: old.entry.providerID, name: old.entry.source.name, isOfficial: false, query: query,
                    officialAccessToken: nil, notes: old.entry.source.notes
                )
                let date = start.addingTimeInterval(fetched[index])
                if loading.contains(index) {
                    return AggregatedProviderDisplay(
                        entry: .init(source: source, role: old.entry.role, displayOrder: old.entry.displayOrder),
                        identity: old.identity, snapshot: .providerError("tokenshop", reason: "loading", cachedBalance: nil),
                        account: nil, status: .loading, reason: nil, fetchedAt: nil
                    )
                }
                return AggregatedProviderDisplay(
                    entry: .init(source: source, role: old.entry.role, displayOrder: old.entry.displayOrder),
                    identity: old.identity, snapshot: .balance("tokenshop", amounts[index], "USD", query.websiteURL, date),
                    account: nil, status: .fresh, reason: nil, fetchedAt: date
                )
            }
        }
        XCTAssertEqual(grouping.cards(peers([3, 3], offset: 0), now: start).count, 1)
        XCTAssertEqual(grouping.cards(peers([3, 3, 3], offset: 1, loading: [2]), now: start.addingTimeInterval(1)).count, 1)
        XCTAssertEqual(grouping.cards(peers([3, 3, 3], offset: 2), now: start.addingTimeInterval(2)).first?.groupedProviderIDs?.count, 3)
        XCTAssertEqual(grouping.cards(peers([3, 3, 9], offset: 3), now: start.addingTimeInterval(3)).count, 2)
        let split = grouping.cards(peers([3, 3, 9], offset: 4), now: start.addingTimeInterval(4))
        XCTAssertEqual(split.count, 2)
        XCTAssertEqual(Set(split.map { $0.groupedProviderIDs?.count ?? 0 }), [2, 1])
    }

    @MainActor
    func testSplitSameNameGroupsKeepSeparateIdentitiesWhenAThirdMemberJoins() {
        let start = Date()
        var grouping = AggregationWalletGrouping()
        func peers(_ amounts: [Double], offset: Double) -> [AggregatedProviderDisplay] {
            amounts.indices.map { index in
                let old = sharedWalletInput().aggregatedProviders[index]
                let date = start.addingTimeInterval(offset)
                return AggregatedProviderDisplay(
                    entry: old.entry, identity: old.identity,
                    snapshot: .balance("tokenshop", amounts[index], "USD", old.entry.source.query?.websiteURL, date),
                    account: nil, status: .fresh, reason: nil, fetchedAt: date
                )
            }
        }
        XCTAssertEqual(grouping.cards(peers([3, 9], offset: 0), now: start).count, 2)
        XCTAssertEqual(grouping.cards(peers([3, 9], offset: 1), now: start.addingTimeInterval(1)).count, 2)
        XCTAssertEqual(grouping.cards(peers([3, 9, 3], offset: 2), now: start.addingTimeInterval(2)).count, 3)
        XCTAssertEqual(grouping.cards(peers([3, 9, 3], offset: 3), now: start.addingTimeInterval(3)).count, 2)
    }

    @MainActor
    func testDifferentRefreshIntervalsSplitOnFirstReliableMismatchWithoutWaitingThirtyMinutes() {
        let start = Date()
        var grouping = AggregationWalletGrouping()
        func peers(_ amounts: [Double], fetched: [TimeInterval]) -> [AggregatedProviderDisplay] {
            amounts.indices.map { index in
                let old = sharedWalletInput().aggregatedProviders[index]
                let query = BalanceQuery(
                    url: old.entry.source.query!.url, websiteURL: old.entry.source.query!.websiteURL,
                    apiKey: old.entry.source.query!.apiKey, intervalMinutes: index == 0 ? 1 : 30, timeoutSeconds: 10,
                    isRightCode: false, subscriptionPrefix: "/codex", nativeBalanceProvider: nil, isNewAPI: false,
                    additionalHeaders: [:]
                )
                let source = ProviderSummarySource(
                    id: old.entry.providerID, name: old.entry.source.name, isOfficial: false, query: query,
                    officialAccessToken: nil, notes: old.entry.source.notes
                )
                let date = start.addingTimeInterval(fetched[index])
                return AggregatedProviderDisplay(
                    entry: .init(source: source, role: old.entry.role, displayOrder: old.entry.displayOrder),
                    identity: old.identity, snapshot: .balance("tokenshop", amounts[index], "USD", query.websiteURL, date),
                    account: nil, status: .fresh, reason: nil, fetchedAt: date
                )
            }
        }
        XCTAssertEqual(grouping.cards(peers([3, 9], fetched: [0, 0]), now: start).count, 2)
        let now = start.addingTimeInterval(1800)
        XCTAssertEqual(grouping.cards(peers([3, 9], fetched: [1740, 1800]), now: now).count, 2)
    }

    @MainActor
    func testDirectSameNameProviderIDsHaveDifferentNumericIdentity() throws {
        let controller = makeController()
        defer { controller.teardown() }
        func input(_ id: String) -> StatusItemController.MenuInput {
            .init(choices: [], quickSwitchSummaries: [:], activeClient: .codex, openAIAccount: nil, statusLinks: [],
                showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false,
                showStatusMenu: false, directProviderID: id)
        }
        controller.start(snapshot: .balance("same", 3, "USD", nil, Date()), refreshDate: nil, menuInput: input("a"), settings: makeSettings())
        let first = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? MenuHoverLinkHostView).providerIdentity
        controller.update(snapshot: .balance("same", 13, "USD", nil, Date()), refreshDate: nil, menuInput: input("b"), settings: makeSettings())
        let second = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? MenuHoverLinkHostView).providerIdentity
        XCTAssertNotEqual(first, second)
    }
}


extension StatusItemControllerTests {
    @MainActor
    func testQuickSwitchProtectionSurvivesNativeValidationRefreshAndSorting() throws {
        var switches = 0
        var opens = 0
        let controller = StatusItemController(actions: .init(manualRefresh: {}, openDashboard: {}, openChatGPT: {},
            openCCSwitch: { opens += 1 }, quit: {}, switchProvider: { _ in switches += 1 },
            openProviderWebsite: {}, openStatusLink: { _ in }, iconChanged: { _ in }))
        defer { controller.teardown() }
        let base = aggregationInput(count: 4)
        func input(_ safety: CCSwitchQuickSwitchSafety, reversed: Bool = false) -> StatusItemController.MenuInput {
            .init(choices: reversed ? Array(base.choices.reversed()) : base.choices,
                quickSwitchSummaries: base.quickSwitchSummaries, activeClient: .codex, openAIAccount: nil,
                statusLinks: [], showQuickSwitchMenu: true, showOpenChatGPTMenu: false,
                showOpenCCSwitchMenu: false, showStatusMenu: false,
                aggregatedProviders: base.aggregatedProviders, quickSwitchSafety: safety)
        }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: input(.blockedAggregation), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        let root = try XCTUnwrap(menu.items.first?.view)
        for (index, safety) in [CCSwitchQuickSwitchSafety.blockedAggregation, .blockedRouting, .blockedUntrusted, .allowedDirect, .blockedAggregation].enumerated() {
            controller.menuWillOpen(menu)
            controller.updateMenu(input: input(safety, reversed: index.isMultiple(of: 2)))
            let quick = try XCTUnwrap(menu.items.first { $0.identifier?.rawValue == "quickSwitch.parent" }?.submenu)
            quick.update() // AppKit used to override manually disabled items here.
            XCTAssertFalse(quick.autoenablesItems)
            let providers = quick.items.filter { $0.representedObject is String }
            XCTAssertFalse(providers.isEmpty)
            XCTAssertTrue(providers.allSatisfy { $0.isEnabled == !safety.isBlocked })
            XCTAssertTrue(providers.allSatisfy { ($0.action == nil) == safety.isBlocked })
            if safety.isBlocked {
                XCTAssertEqual(quick.items.first?.title, safety.hint)
                XCTAssertFalse(quick.items.first!.isEnabled)
                for provider in providers {
                    _ = NSApp.sendAction(NSSelectorFromString("switchProvider:"), to: controller, from: provider)
                }
                let manage = try XCTUnwrap(quick.items.firstIndex { $0.identifier?.rawValue == "quickSwitch.manage" })
                quick.performActionForItem(at: manage)
                XCTAssertGreaterThan(opens, 0)
            } else {
                XCTAssertFalse(quick.items.contains { $0.identifier?.rawValue == "quickSwitch.manage" })
            }
            XCTAssertEqual(switches, 0)
            XCTAssertTrue(menu.items.first?.view === root)
            controller.menuDidClose(menu)
        }
    }
}

extension StatusItemControllerTests {
    @MainActor
    func testFocusInOneAggregatedCardRecedesEveryOtherCard() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: aggregationInput(count: 3), settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        defer { controller.menuDidClose(controller.statusMenuForTesting) }
        let viewport = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? AggregationOverviewScrollView)
        func hosts(_ view: NSView) -> [MenuHoverLinkHostView] {
            (view as? MenuHoverLinkHostView).map { [$0] } ?? view.subviews.flatMap(hosts)
        }
        let cards = hosts(viewport)
        XCTAssertGreaterThanOrEqual(cards.count, 2)
        let source = try XCTUnwrap(cards.first)
        let peers = cards.dropFirst()

        source.sectionFocus.onFocusActiveChanged?(true)

        for peer in peers {
            XCTAssertTrue(peer.isPeerReceded)
            XCTAssertEqual(peer.alphaValue, 0.5, accuracy: 0.001)
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency {
                XCTAssertTrue(peer.contentFilters.contains { $0.name == "balancebarPeerFocusBlur" })
            }
        }
        XCTAssertFalse(source.isPeerReceded)
        XCTAssertEqual(source.alphaValue, 1)

        source.sectionFocus.onFocusActiveChanged?(false)

        for peer in peers {
            XCTAssertFalse(peer.isPeerReceded)
            XCTAssertEqual(peer.alphaValue, 1, accuracy: 0.001)
        }

        source.sectionFocus.onFocusActiveChanged?(true)
        controller.menuDidClose(controller.statusMenuForTesting)
        controller.menuWillOpen(controller.statusMenuForTesting)
        for peer in peers {
            XCTAssertFalse(peer.isPeerReceded, "a reopened menu starts clear")
            XCTAssertFalse(peer.contentFilters.contains { $0.name == "balancebarPeerFocusBlur" })
        }
    }

    @MainActor
    func testOverlappingFocusHandoffKeepsTheNewOwnersPeersReceded() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: aggregationInput(count: 3), settings: makeSettings())
        controller.menuWillOpen(controller.statusMenuForTesting)
        defer { controller.menuDidClose(controller.statusMenuForTesting) }
        let viewport = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? AggregationOverviewScrollView)
        let cards = viewport.cardHosts()
        XCTAssertEqual(cards.count, 3)
        let (a, b, c) = (cards[0], cards[1], cards[2])

        a.sectionFocus.onFocusActiveChanged?(true)
        b.sectionFocus.onFocusActiveChanged?(true)
        // A's exit lands after B already took focus.
        a.sectionFocus.onFocusActiveChanged?(false)

        XCTAssertTrue(viewport.focusOwner === b)
        XCTAssertFalse(b.isPeerReceded)
        XCTAssertTrue(a.isPeerReceded)
        XCTAssertTrue(c.isPeerReceded)

        b.sectionFocus.onFocusActiveChanged?(false)
        XCTAssertNil(viewport.focusOwner)
        XCTAssertTrue(cards.allSatisfy { !$0.isPeerReceded })
    }

    @MainActor
    func testRestoreInterruptedByDismissalLeavesNoBlurFilterAfterReopen() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: aggregationInput(count: 2), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        controller.menuWillOpen(menu)
        let viewport = try XCTUnwrap(menu.items.first?.view as? AggregationOverviewScrollView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 304, height: 400), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.contentView = viewport
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil) }
        let cards = viewport.cardHosts()
        let (source, peer) = (cards[0], cards[1])
        source.sectionFocus.onFocusActiveChanged?(true)
        let reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
        if !reduceTransparency {
            XCTAssertTrue(peer.contentFilters.contains { $0.name == "balancebarPeerFocusBlur" })
        }

        // The restore animation starts, then the menu closes before it ends.
        source.sectionFocus.onFocusActiveChanged?(false)
        controller.menuDidClose(menu)
        XCTAssertTrue(peer.isMenuDismissing)
        // The departing window hides; dismissal cleanup runs on the next open.
        window.orderOut(nil)
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }

        XCTAssertFalse(peer.isMenuDismissing)
        XCTAssertFalse(peer.isPeerReceded)
        XCTAssertFalse(peer.contentFilters.contains { $0.name == "balancebarPeerFocusBlur" })
        XCTAssertNil(peer.layer?.animation(forKey: "peerFocus.radius"))
        XCTAssertEqual(peer.alphaValue, 1, accuracy: 0.001)
    }
}

extension StatusItemControllerTests {
    /// Mounts the aggregated viewport in a visible window so closing the menu
    /// puts its cards into the real dismissal state.
    @MainActor
    private func mountAggregation(_ controller: StatusItemController) throws -> (NSWindow, AggregationOverviewScrollView) {
        let viewport = try XCTUnwrap(controller.statusMenuForTesting.items.first?.view as? AggregationOverviewScrollView)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 304, height: 600), styleMask: .borderless,
            backing: .buffered, defer: false)
        window.contentView = viewport
        ApplicationWindowPresentation.presentInBackground(window)
        return (window, viewport)
    }

    @MainActor
    func testAggregatedReopenBeforeClosedRebuildShowsProvidersChangedDuringDismissal() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 2), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        controller.menuWillOpen(menu)
        let (window, viewport) = try mountAggregation(controller)
        defer { window.orderOut(nil) }
        XCTAssertEqual(viewport.cardHosts().count, 2)
        controller.menuDidClose(menu)
        XCTAssertTrue(viewport.cardHosts().allSatisfy(\.isMenuDismissing))
        // A provider is added while the outgoing menu is still on screen.
        controller.updateMenu(input: aggregationInput(count: 3))
        XCTAssertEqual(viewport.cardHosts().count, 2, "the dismissing menu is left intact")
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting)
        // Reopen the independently prepared menu before the old window hides.
        let nextMenu = controller.statusMenuForTesting
        XCTAssertFalse(nextMenu === menu)
        controller.menuWillOpen(nextMenu)
        defer { controller.menuDidClose(nextMenu) }
        let shown = (controller.statusMenuForTesting.items.first?.view as? AggregationOverviewScrollView)?.cardHosts() ?? []
        XCTAssertEqual(shown.count, 3, "the reopened menu shows the current providers")
        XCTAssertTrue(shown.allSatisfy { $0.isMenuContentVisible && !$0.isMenuDismissing })
        XCTAssertFalse(controller.statusMenuNeedsRebuildForTesting,
            "a content-only aggregation sync consumes the pending rebuild")
    }

    @MainActor
    func testAggregationToDirectModeWaitsForDismissingMenu() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil,
            menuInput: aggregationInput(count: 2), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        let (window, viewport) = try mountAggregation(controller)
        defer { window.orderOut(nil) }
        let cards = viewport.cardHosts()
        XCTAssertEqual(cards.count, 2)

        cards[0].setMenuContentVisible(false)
        XCTAssertTrue(cards[0].isMenuDismissing)

        // Switching out of aggregation while the native menu is still
        // tracking must leave the outgoing viewport mounted until it is safe
        // to rebuild.
        controller.updateMenu(input: makeMenuInput())
        XCTAssertTrue(controller.statusMenuNeedsRebuildForTesting)
        XCTAssertTrue(controller.statusMenuForTesting.items.first?.view === viewport)
        XCTAssertEqual(viewport.cardHosts().count, 2)
        XCTAssertNotNil(cards[0].superview,
            "the dismissing aggregation card remains mounted")
    }

    @MainActor
    func testRemovingADismissingCardWaitsForTheClosedRebuild() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 3), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        let (window, viewport) = try mountAggregation(controller)
        defer { window.orderOut(nil) }
        let cards = viewport.cardHosts()
        XCTAssertEqual(cards.count, 3)
        // Only the last card is leaving; the new provider list drops it.
        cards[2].setMenuContentVisible(false)
        XCTAssertTrue(cards[2].isMenuDismissing)
        controller.updateMenu(input: aggregationInput(count: 2))
        XCTAssertNotNil(cards[2].window, "a dismissing card stays mounted until the menu is safe to rebuild")
        XCTAssertEqual(viewport.cardHosts().count, 3)
        XCTAssertTrue(controller.statusMenuNeedsRebuildForTesting)
        cards[2].finishMenuDismissal(beforeOpening: true)
    }

    @MainActor
    func testProviderSetChangesRecomputeAggregatedFocusRecession() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.start(snapshot: .placeholder, refreshDate: nil, menuInput: aggregationInput(count: 3), settings: makeSettings())
        let menu = controller.statusMenuForTesting
        controller.menuWillOpen(menu)
        defer { controller.menuDidClose(menu) }
        let viewport = try XCTUnwrap(menu.items.first?.view as? AggregationOverviewScrollView)
        let cards = viewport.cardHosts()

        // The focused card disappears: nobody stays receded behind it.
        cards[2].sectionFocus.onFocusActiveChanged?(true)
        XCTAssertTrue(cards[0].isPeerReceded)
        controller.updateMenu(input: aggregationInput(count: 2))
        XCTAssertEqual(viewport.cardHosts().count, 2)
        XCTAssertNil(viewport.focusOwner)
        XCTAssertTrue(viewport.cardHosts().allSatisfy { !$0.isPeerReceded })

        // A card that arrives while another holds focus recedes with the rest.
        cards[0].sectionFocus.onFocusActiveChanged?(true)
        controller.updateMenu(input: aggregationInput(count: 3))
        let grown = viewport.cardHosts()
        XCTAssertEqual(grown.count, 3)
        XCTAssertFalse(grown[0].isPeerReceded)
        XCTAssertTrue(grown[1].isPeerReceded)
        XCTAssertTrue(grown[2].isPeerReceded, "a newly added card follows the current focus owner")
    }
}
