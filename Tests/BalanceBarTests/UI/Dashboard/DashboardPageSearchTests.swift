import AppKit
import SQLite3
import XCTest
@testable import BalanceBar

extension DashboardPageSearchTests {
    func testOfficialModeConnectionCopyInEnglishAndSimplifiedChinese() {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        let summaries = CCSwitchConnectionSummaries(
            codex: .init(mode: .localOfficial, providerNames: []),
            claude: .init(mode: .localThirdParty, providerNames: []),
            grok: .init(mode: .requiresCCSwitch, providerNames: []))
        AppLanguage.selected = .english
        let english = DashboardSettingsFormattedCopy.ccSwitchConnectionPlainText(summaries)
        XCTAssertTrue(english.contains("Codex: Official · Signed in on this Mac"))
        XCTAssertTrue(english.contains("Claude Code: Third-party · Requires CC Switch"))
        XCTAssertTrue(english.contains("Grok: Requires CC Switch"))
        AppLanguage.selected = .simplifiedChinese
        let chinese = DashboardSettingsFormattedCopy.ccSwitchConnectionPlainText(summaries)
        XCTAssertTrue(chinese.contains("Codex：官方 · 本机登录"))
        XCTAssertTrue(chinese.contains("Claude Code：第三方 · 需要 CC Switch"))
        XCTAssertTrue(chinese.contains("Grok：需要 CC Switch"))
    }
}

@MainActor
final class DashboardPageSearchTests: XCTestCase {
    func testFixedSectionPagesReuseLifecycleAndInstrumentation() throws {
        var makeCounts: [DashboardSection: Int] = [:]
        var suspended: [DashboardSection] = []
        var activated: [DashboardSection] = []
        var invalidationCount = 0
        var phases: [(DashboardPageInstrumentation.Phase, DashboardPageInstrumentation.Boundary)] = []
        DashboardPageInstrumentation.eventRecorder = { phase, boundary in
            phases.append((phase, boundary))
        }
        defer { DashboardPageInstrumentation.eventRecorder = nil }

        let harness = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { section in
                    makeCounts[section, default: 0] += 1
                    return DashboardHostedPageViewController(wrapping: NSView())
                },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {},
                suspendSectionPage: { suspended.append($0) },
                activateSectionPage: { activated.append($0) },
                invalidateSectionPages: { invalidationCount += 1 }
            )
        )
        defer { harness.teardown() }

        harness.open(initialSection: .menu)
        harness.showSection(.menuBar)
        harness.showSection(.menu)
        harness.showSection(.menuBar)

        XCTAssertEqual(makeCounts[.menu], 1)
        XCTAssertEqual(makeCounts[.menuBar], 1)
        XCTAssertEqual(activated, [.menu, .menuBar, .menu, .menuBar])
        XCTAssertEqual(suspended, [.general, .menu, .menuBar, .menu])
        XCTAssertTrue(phases.contains { $0.0 == .makeSectionPage && $0.1 == .begin })
        XCTAssertTrue(phases.contains { $0.0 == .initialLayoutSettle && $0.1 == .end })
        XCTAssertTrue(phases.contains { $0.0 == .totalSelectionToReady && $0.1 == .end })

        harness.rebuild()
        XCTAssertEqual(invalidationCount, 1)
        harness.showSection(.menu)
        XCTAssertEqual(makeCounts[.menu], 2)
    }

    func testCachedSectionRetainsPopupActionsAndSearchRestoresItsHierarchy() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-474-cache-actions.db")
            )
        )
        let composition = appDelegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .menuBar))
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.layoutIfNeeded()

        let originalContent = composition.currentHostedPageContentForTesting()
        let popup = try XCTUnwrap(
            firstDescendant(of: originalContent) { view in
                (view as? NSPopUpButton)?.identifier?.rawValue
                    == DashboardMenuBarPage.rightClickActionIdentifier
            } as? NSPopUpButton
        )
        XCTAssertNotNil(popup.target)
        XCTAssertNotNil(popup.action)

        composition.showSection(.menu)
        composition.showSection(.menuBar)
        let returnedContent = composition.currentHostedPageContentForTesting()
        XCTAssertTrue(returnedContent === originalContent)
        let returnedPopup = try XCTUnwrap(
            firstDescendant(of: returnedContent) { view in
                (view as? NSPopUpButton)?.identifier?.rawValue
                    == DashboardMenuBarPage.rightClickActionIdentifier
            } as? NSPopUpButton
        )
        XCTAssertTrue(returnedPopup === popup)
        XCTAssertNotNil(returnedPopup.target)
        XCTAssertNotNil(returnedPopup.action)
        XCTAssertTrue(NSApp.sendAction(
            try XCTUnwrap(returnedPopup.action),
            to: try XCTUnwrap(returnedPopup.target),
            from: returnedPopup
        ))

        composition.applySearchQueryForTesting(
            tr(.keyDashboardGeneralAndRefreshPagesLanguage)
        )
        composition.applySearchQueryForTesting("")
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === originalContent)
        XCTAssertTrue(originalContent.superview != nil)
    }

    func testCommandRInvokesSessionManualRefreshActionOnceAndSurvivesRebuild() throws {
        var refreshCount = 0
        let harness = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardHostedPageViewController() },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {},
                onManualRefresh: { refreshCount += 1 }
            )
        )
        defer { harness.teardown() }
        harness.open()

        let window = try XCTUnwrap(harness.window)
        func refreshShortcut(modifiers: NSEvent.ModifierFlags) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(
                with: .keyDown,
                location: .zero,
                modifierFlags: modifiers,
                timestamp: 0,
                windowNumber: window.windowNumber,
                context: nil,
                characters: "r",
                charactersIgnoringModifiers: "r",
                isARepeat: false,
                keyCode: 15
            ))
        }
        _ = window.performKeyEquivalent(with: try refreshShortcut(modifiers: [.command, .shift]))
        XCTAssertEqual(refreshCount, 0)
        let shortcut = try refreshShortcut(modifiers: .command)
        XCTAssertTrue(window.performKeyEquivalent(with: shortcut))
        XCTAssertEqual(refreshCount, 1)

        harness.rebuild()
        XCTAssertTrue(window.performKeyEquivalent(with: shortcut))
        XCTAssertEqual(refreshCount, 2)
    }

    func testSidebarSearchLabelsUpdateWhenShellIsReused() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let appDelegate = AppDelegate(repository: CCSwitchRepository(
            databaseURL: URL(fileURLWithPath: "/nonexistent/issue-741-search-localization.db")
        ))
        let composition = appDelegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }

        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let owner = try XCTUnwrap(window.toolbar?.delegate as? DashboardToolbarController)
        let field = owner.searchField
        let parent = try XCTUnwrap(field.superview)
        let englishLabel = tr(.keyDashboardSearchPlaceholder, language: .english)
        XCTAssertEqual(field.placeholderString, englishLabel)
        XCTAssertEqual(field.accessibilityLabel(), englishLabel)

        AppLanguage.selected = .simplifiedChinese
        composition.rebuild()

        let chineseLabel = tr(.keyDashboardSearchPlaceholder, language: .simplifiedChinese)
        XCTAssertTrue(field.superview === parent)
        XCTAssertTrue(field.window === window)
        XCTAssertEqual(field.placeholderString, chineseLabel)
        XCTAssertEqual(field.accessibilityLabel(), chineseLabel)
    }

    func testSidebarSearchPublishesQueryAndClearExactlyOnce() async throws {
        let controller = DashboardToolbarController()
        let window = DashboardSearchWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        defer {
            controller.detach()
            window.close()
        }
        window.contentView = controller.sidebarSearchView
        ApplicationWindowPresentation.presentInBackground(window)
        controller.install(on: window)
        var queries: [String] = []
        controller.onSearchQueryChanged = { queries.append($0) }
        for width: CGFloat in [1200, 800] {
            window.setContentSize(NSSize(width: width, height: 600))
            window.layoutIfNeeded()
            window.displayIfNeeded()
            XCTAssertFalse(controller.isSearchActive)
            let field = controller.searchField
            XCTAssertEqual(field.placeholderString, tr(.keyDashboardSearchPlaceholder))
            controller.beginSearch()
            await drainMainQueue()
            controller.controlTextDidBeginEditing(
                Notification(name: NSControl.textDidBeginEditingNotification, object: field)
            )
            XCTAssertTrue(controller.isSearchActive)
            window.layoutIfNeeded()
            window.displayIfNeeded()
            XCTAssertFalse(field.sendsSearchStringImmediately)
            XCTAssertTrue(field.sendsWholeSearchString)
            field.stringValue = "Language"
            controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
            XCTAssertEqual(controller.draftQuery, "Language")
            XCTAssertEqual(controller.searchQuery, "Language")
            _ = NSApp.sendAction(
                try XCTUnwrap(field.action),
                to: field.target,
                from: field
            )
            XCTAssertEqual(controller.searchQuery, "Language")
            controller.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
            await drainMainQueue()
            XCTAssertTrue(controller.isSearchActive)
            XCTAssertEqual(controller.searchQuery, "Language")
            let cell = try XCTUnwrap(field.cell as? NSSearchFieldCell)
            XCTAssertNotNil(cell.cancelButtonCell)
            field.stringValue = ""
            controller.searchFieldDidEndSearching(field)
            controller.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
            await drainMainQueue()
            XCTAssertEqual(controller.searchQuery, "")
            XCTAssertFalse(controller.isSearchActive)
            XCTAssertEqual(window.toolbar?.items.map(\.itemIdentifier), DashboardToolbarController.defaultItemIdentifiers)
        }
        XCTAssertEqual(queries, ["Language", "", "Language", ""])
    }

    func testDeletingLastCharacterClearsCurrentQueryBeforeCancel() async throws {
        let controller = DashboardToolbarController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        defer {
            controller.detach()
            window.close()
        }
        controller.install(on: window)
        let field = controller.searchField
        controller.beginSearch()
        controller.controlTextDidBeginEditing(
            Notification(name: NSControl.textDidBeginEditingNotification, object: field)
        )
        controller.setQuery("a")
        field.stringValue = ""
        controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(controller.draftQuery, "")
        XCTAssertEqual(controller.searchQuery, "")
        XCTAssertTrue(controller.isSearchActive)
        controller.controlTextDidEndEditing(Notification(name: NSControl.textDidEndEditingNotification, object: field))
        await drainMainQueue()
        XCTAssertFalse(controller.isSearchActive)
        controller.cancelSearch()
        XCTAssertFalse(controller.isSearchActive)
    }

    func testReinstallPreservesToolbarAndActiveSearchField() throws {
        let controller = DashboardToolbarController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        defer {
            controller.detach()
            window.close()
        }
        controller.install(on: window)
        controller.setQuery("搜索")
        let toolbar = try XCTUnwrap(window.toolbar)
        let field = controller.searchField
        field.stringValue = "搜索pin"
        controller.install(on: window)
        XCTAssertTrue(window.toolbar === toolbar)
        XCTAssertTrue(controller.searchField === field)
        XCTAssertEqual(field.stringValue, "搜索pin")
        XCTAssertEqual(controller.searchQuery, "搜索")
        XCTAssertTrue(controller.isSearchActive)
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier), DashboardToolbarController.defaultItemIdentifiers)
    }

    func testEscapeDefersToMarkedTextAndOtherwiseEndsSearch() throws {
        let controller = DashboardToolbarController()
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        defer {
            controller.detach()
            window.close()
        }
        controller.install(on: window)
        controller.setQuery("搜索")
        let field = controller.searchField
        let editor = NSTextView()
        editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertFalse(controller.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(controller.searchQuery, "搜索")
        XCTAssertTrue(controller.isSearchActive)
        editor.unmarkText()
        XCTAssertTrue(controller.control(field, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(controller.searchQuery, "")
        XCTAssertFalse(controller.isSearchActive)
    }

    func testMarkedTextDoesNotPublishUntilCommitted() {
        final class ComposingField: NSSearchField {
            let editor = NSTextView()
            override func currentEditor() -> NSText? { editor }
        }
        let controller = DashboardToolbarController()
        let field = ComposingField()
        var queries: [String] = []
        controller.onSearchQueryChanged = { queries.append($0) }
        field.stringValue = "pin"
        field.editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertTrue(queries.isEmpty)
        XCTAssertEqual(controller.searchQuery, "")
        field.editor.unmarkText()
        field.stringValue = "拼"
        controller.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: field))
        XCTAssertEqual(queries, ["拼"])
        XCTAssertEqual(controller.searchQuery, "拼")
    }

    func testShellRebuildPreservesEditingAndCancelRestoresCurrentPage() throws {
        let appDelegate = AppDelegate(repository: CCSwitchRepository(
            databaseURL: URL(fileURLWithPath: "/nonexistent/issue-458-search.db")))
        let composition = appDelegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let owner = try XCTUnwrap(window.toolbar?.delegate as? DashboardToolbarController)
        owner.beginSearch()
        owner.setQuery(tr(.keyDashboardGeneralAndRefreshPagesLanguage))
        let toolbar = try XCTUnwrap(window.toolbar)
        let field = owner.searchField
        let parent = try XCTUnwrap(field.superview)
        if field.currentEditor() == nil {
            _ = window.makeFirstResponder(field)
        }
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.setMarkedText("pin", selectedRange: NSRange(location: 3, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
        XCTAssertTrue(editor.hasMarkedText())
        let query = owner.searchQuery
        composition.rebuild()
        XCTAssertTrue(window.toolbar === toolbar)
        XCTAssertTrue(owner.searchField === field)
        XCTAssertTrue(field.superview === parent)
        XCTAssertTrue(field.window === window)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertTrue(field.currentEditor() === editor)
        XCTAssertTrue(owner.isSearchActive)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertEqual(owner.searchQuery, query)
        editor.unmarkText()
        composition.showSection(.menuBar)
        XCTAssertTrue(owner.isSearchActive)
        owner.cancelSearch()
        XCTAssertEqual(composition.section, .menuBar)
        XCTAssertEqual(composition.searchQueryForTesting, "")
        XCTAssertTrue(composition.settingsSearchResultsForTesting.isEmpty)
        XCTAssertFalse(owner.isSearchActive)
    }

    func testTwoSessionsKeepIndependentSearchFieldsAndQueries() throws {
        let owners = [DashboardToolbarController(), DashboardToolbarController()]
        let windows = (0..<2).map { _ in
            NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
        }
        defer {
            zip(owners, windows).forEach { owner, window in
                owner.detach()
                window.close()
            }
        }
        for index in 0..<2 { owners[index].install(on: windows[index]) }
        XCTAssertNotEqual(windows[0].toolbar?.identifier, windows[1].toolbar?.identifier)
        owners[0].setQuery("Language")
        XCTAssertFalse(owners[0].searchField === owners[1].searchField)
        owners[1].beginSearch()
        owners[1].cancelSearch()
        XCTAssertEqual(owners[0].searchQuery, "Language")
        XCTAssertEqual(owners[0].searchField.stringValue, "Language")
        XCTAssertFalse(owners[1].isSearchActive)
        for window in windows {
            XCTAssertEqual(window.toolbar?.items.map(\.itemIdentifier), DashboardToolbarController.defaultItemIdentifiers)
        }
    }


    func testSemanticSubtitleSearchUsesSourceTextWithoutLayoutJoiners() {
        let text = "An inline value + 7.3 pt"
        let range = (text as NSString).range(of: "+ 7.3 pt")
        let subtitle = LocalizedSubtitle(text: text, semanticGroups: [range], atomicGroups: [range])
        let label = SettingsSemanticSubtitleLabel(
            frame: NSRect(x: 0, y: 0, width: 1_000, height: 40)
        )
        label.setLocalizedSubtitle(subtitle)
        label.layoutSubtreeIfNeeded()
        XCTAssertTrue(
            label.stringValue.contains("\u{2060}"),
            "layout still inserts word joiners into stringValue"
        )
        XCTAssertTrue(label.sourceAccessibilityText.localizedStandardContains("7.3"))
        XCTAssertFalse(label.sourceAccessibilityText.contains("\u{2060}"))

        let copy = DashboardPageSearchFilter().visibleCopyForTesting(in: label)
        XCTAssertTrue(
            copy.contains { $0.localizedStandardContains("7.3") },
            "search indexes the semantic source, so 7.3 remains a substring"
        )
        XCTAssertFalse(copy.contains { $0.contains("\u{2060}") })
        XCTAssertTrue(DashboardPageSearch.matches(label.sourceAccessibilityText, query: "7.3"))
        XCTAssertTrue(DashboardPageSearch.matches(label.stringValue, query: "7.3"))
        XCTAssertTrue(
            DashboardPageSearch.matches(
                subtitle.text,
                query: "+ 7.3 pt"
            )
        )
        XCTAssertTrue(DashboardPageSearch.matches(label.stringValue, query: "+ 7.3 pt"))
    }

    func testGlobalSearchTypingDoesNotReadProviderDatabase() throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("issue-457-search-io-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let databaseURL = directory.appendingPathComponent("cc-switch.db")
        try createProviderFixture(
            at: databaseURL,
            name: "MyPrivateProviderXYZ",
            appType: AssistantClient.codex.appType
        )
        let repository = CCSwitchRepository(databaseURL: databaseURL)
        let loadChoicesCount = LockedInt()
        let loadSourcesCount = LockedInt()
        repository.loadChoicesObserver = { loadChoicesCount.increment() }
        repository.loadSummarySourcesObserver = { _ in loadSourcesCount.increment() }
        let appDelegate = AppDelegate(repository: repository)
        let composition = appDelegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .menuBar))
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.layoutIfNeeded()

        loadChoicesCount.reset()
        loadSourcesCount.reset()
        var pageBuilds = 0
        DashboardPageInstrumentation.eventRecorder = { phase, boundary in
            if phase == .makeSectionPage && boundary == .begin { pageBuilds += 1 }
        }
        defer { DashboardPageInstrumentation.eventRecorder = nil }
        let content = composition.currentHostedPageContentForTesting()
        for query in ["s", "st", "sta", "stat", "status"] {
            composition.applySearchQueryForTesting(query)
        }
        XCTAssertEqual(
            loadChoicesCount.value,
            0,
            "matching uses the settings index"
        )
        XCTAssertEqual(pageBuilds, 0)
        XCTAssertEqual(loadSourcesCount.value, 0)
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === content)
    }

    func testMenuBarSearchableRowsUseDefaultStackVisibilityPriority() throws {
        let suiteName = "DashboardPageSearchTests.VisibilityPriority.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let page = DashboardMenuBarPage().make(.init(
            preferences: AppPreferences(defaults: defaults),
            snapshot: Snapshot.official("OpenAI", 72, "7-day", "2h", Date(timeIntervalSince1970: 1)),
            menuBarSnapshot: { $0 },
            iconImage: nil,
            relay: DashboardPreferencePageRelay()
        ))
        let rows = searchableRows(in: page)
        XCTAssertFalse(rows.isEmpty)
        var visibleRowCount = 0
        for row in rows {
            guard let stack = row.superview as? NSStackView,
                  stack.arrangedSubviews.contains(row) else {
                continue
            }
            if row.isHidden || DashboardSearchVisibility.isBusinessHidden(row) {
                continue
            }
            visibleRowCount += 1
            XCTAssertEqual(
                stack.visibilityPriority(for: row),
                .mustHold,
                "visible production searchable rows keep default stack visibility priority"
            )
        }
        XCTAssertGreaterThan(visibleRowCount, 0)
    }

    func testDashboardNavigationHistoryUsesCursorSemantics() {
        let history = DashboardNavigationHistory()
        XCTAssertFalse(history.canGoBack)
        XCTAssertFalse(history.canGoForward)

        XCTAssertTrue(history.push(.section(.general)))
        XCTAssertFalse(history.push(.section(.general)))
        XCTAssertTrue(history.push(.section(.menuBar)))
        XCTAssertTrue(history.push(.provider("provider-a")))
        XCTAssertEqual(history.goBack(), .section(.menuBar))
        XCTAssertTrue(history.canGoForward)

        XCTAssertTrue(history.push(.section(.about)))
        XCTAssertEqual(
            history.destinations,
            [.section(.general), .section(.menuBar), .section(.about)]
        )
        XCTAssertFalse(history.canGoForward)
        XCTAssertEqual(history.cursor, 2)
    }

    func testDashboardToolbarPlacesNativeNavigationItemsAndStartsDisabled() throws {
        let harness = makeNavigationHarness()
        defer { harness.teardown() }
        harness.open()

        let window = try XCTUnwrap(harness.window)
        let toolbar = try XCTUnwrap(window.toolbar)
        XCTAssertEqual(toolbar.items.map(\.itemIdentifier), DashboardToolbarController.defaultItemIdentifiers)

        let navigationItem = try navigationToolbarItem(in: toolbar)
        let navigationControl = try navigationControl(in: toolbar)
        XCTAssertFalse(navigationControl.isEnabled(forSegment: 0))
        XCTAssertFalse(navigationControl.isEnabled(forSegment: 1))
        XCTAssertTrue(navigationItem.isNavigational)
        XCTAssertFalse(navigationItem.autovalidates)
        XCTAssertEqual(navigationControl.segmentCount, 2)
        let expectedNavigationLabel = "\(tr(.keyDashboardNavigationBack)) / \(tr(.keyDashboardNavigationForward))"
        XCTAssertEqual(navigationItem.label, expectedNavigationLabel)
        XCTAssertEqual(navigationItem.paletteLabel, expectedNavigationLabel)
        XCTAssertEqual(navigationItem.toolTip, expectedNavigationLabel)
        XCTAssertEqual(navigationControl.label(forSegment: 0), "")
        XCTAssertEqual(navigationControl.label(forSegment: 1), "")
        XCTAssertEqual(
            navigationControl.toolTip(forSegment: 0),
            tr(.keyDashboardNavigationBack)
        )
        XCTAssertEqual(
            navigationControl.toolTip(forSegment: 1),
            tr(.keyDashboardNavigationForward)
        )
        XCTAssertEqual(
            toolbar.items.firstIndex { $0.itemIdentifier == DashboardToolbarController.navigationItemIdentifier },
            3
        )
    }

    func testNavigationSegmentStateRemainsManualAfterToolbarValidation() throws {
        let harness = makeNavigationHarness()
        defer { harness.teardown() }
        harness.open()
        harness.showSection(.menuBar)

        let toolbar = try XCTUnwrap(harness.window?.toolbar)
        let navigationItem = try navigationToolbarItem(in: toolbar)
        let navigationControl = try navigationControl(in: toolbar)

        XCTAssertFalse(navigationItem.autovalidates)
        XCTAssertTrue(navigationControl.isEnabled(forSegment: 0))
        XCTAssertFalse(navigationControl.isEnabled(forSegment: 1))

        toolbar.validateVisibleItems()

        XCTAssertTrue(navigationControl.isEnabled(forSegment: 0))
        XCTAssertFalse(navigationControl.isEnabled(forSegment: 1))
        XCTAssertEqual(harness.navigationDestination, .section(.menuBar))
    }

    func testMixedSectionProviderHistoryRestoresWithoutDuplicatePushes() throws {
        let choice = ProviderChoice(id: "provider-a", name: "Provider A", isCurrent: true)
        let harness = makeNavigationHarness(providerChoices: [choice])
        defer { harness.teardown() }
        harness.open()
        let window = try XCTUnwrap(harness.window)

        harness.showSection(.menuBar)
        harness.showProvider(choice.id)
        harness.showSection(.menu)
        harness.showSection(.menu)

        XCTAssertEqual(
            harness.navigationHistory.destinations,
            [.section(.general), .section(.menuBar), .provider(choice.id), .section(.menu)]
        )
        try performNavigationSegment(0, in: window)
        XCTAssertEqual(harness.navigationDestination, .provider(choice.id))
        XCTAssertEqual(harness.selectedProviderID, choice.id)

        try performNavigationSegment(0, in: window)
        XCTAssertEqual(harness.navigationDestination, .section(.menuBar))
        XCTAssertNil(harness.selectedProviderID)
        try performNavigationSegment(0, in: window)
        XCTAssertEqual(harness.navigationDestination, .section(.general))
        XCTAssertFalse(try navigationControl(in: try XCTUnwrap(window.toolbar)).isEnabled(forSegment: 0))
        try sendNavigationSubitemAction(index: 0, in: window)
        XCTAssertEqual(harness.navigationDestination, .section(.general))

        try performNavigationSegment(1, in: window)
        XCTAssertEqual(harness.navigationDestination, .section(.menuBar))
        try performNavigationSegment(1, in: window)
        XCTAssertEqual(harness.navigationDestination, .provider(choice.id))
        try performNavigationSegment(1, in: window)
        XCTAssertEqual(harness.navigationDestination, .section(.menu))
        XCTAssertFalse(try navigationControl(in: try XCTUnwrap(window.toolbar)).isEnabled(forSegment: 1))
        try sendNavigationSubitemAction(index: 1, in: window)
        XCTAssertEqual(harness.navigationDestination, .section(.menu))
    }

    func testNewNavigationAfterBackClearsForwardHistory() throws {
        let harness = makeNavigationHarness()
        defer { harness.teardown() }
        harness.open()
        let window = try XCTUnwrap(harness.window)
        harness.showSection(.menuBar)
        harness.showSection(.menu)
        try performNavigationSegment(0, in: window)
        XCTAssertTrue(try navigationControl(in: try XCTUnwrap(window.toolbar)).isEnabled(forSegment: 1))

        harness.showSection(.about)
        XCTAssertEqual(
            harness.navigationHistory.destinations,
            [.section(.general), .section(.menuBar), .section(.about)]
        )
        XCTAssertFalse(try navigationControl(in: try XCTUnwrap(window.toolbar)).isEnabled(forSegment: 1))
    }

    func testHistoryTraversalDoesNotMutateDestinationEntries() throws {
        let harness = makeNavigationHarness()
        defer { harness.teardown() }
        harness.open()
        let window = try XCTUnwrap(harness.window)
        harness.showSection(.menuBar)
        harness.showSection(.menu)

        let destinationsBeforeTraversal = harness.navigationHistory.destinations
        let countBeforeTraversal = destinationsBeforeTraversal.count

        try performNavigationSegment(0, in: window)
        try performNavigationSegment(0, in: window)
        try performNavigationSegment(1, in: window)
        try performNavigationSegment(1, in: window)

        XCTAssertEqual(harness.navigationHistory.destinations, destinationsBeforeTraversal)
        XCTAssertEqual(harness.navigationHistory.destinations.count, countBeforeTraversal)
        XCTAssertEqual(harness.navigationHistory.cursor, countBeforeTraversal - 1)
        XCTAssertEqual(harness.navigationDestination, .section(.menu))
    }

    func testFailedExtendedRouteDoesNotCommitHistory() throws {
        let harness = makeNavigationHarness()
        defer { harness.teardown() }
        harness.open()
        var attemptedRoutes: [String] = []
        harness.setExtendedNavigationHandler { route in
            attemptedRoutes.append(route)
            return false
        }

        harness.navigate(to: .route("failed-route"))

        XCTAssertEqual(attemptedRoutes, ["failed-route"])
        XCTAssertEqual(harness.navigationHistory.destinations, [.section(.general)])
        XCTAssertEqual(harness.navigationDestination, .section(.general))
    }

    func testSearchSidebarSelectionCommitsLogicalDestinationAfterClear() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-481-search-navigation.db")
            )
        )
        let composition = appDelegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))

        composition.applySearchQueryForTesting("language")
        composition.showSection(.menu)

        XCTAssertEqual(composition.navigationHistoryForTesting.destinations, [.section(.general), .section(.menu)])
        XCTAssertEqual(composition.navigationHistoryForTesting.currentDestination, .section(.menu))

        composition.applySearchQueryForTesting("")
        window.layoutIfNeeded()
        XCTAssertEqual(composition.section, .menu)
        XCTAssertEqual(composition.navigationHistoryForTesting.currentDestination, .section(.menu))
    }

    func testRebuildReconcilesUnavailableProviderHistoryWithCurrentSection() throws {
        let choice = ProviderChoice(id: "provider-a", name: "Provider A", isCurrent: true)
        var choices = [choice]
        let harness = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardHostedPageViewController() },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { choices },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
        defer { harness.teardown() }
        harness.open()
        harness.showProvider(choice.id)
        choices.removeAll()

        harness.rebuild()

        XCTAssertEqual(harness.section, .general)
        XCTAssertNil(harness.selectedProviderID)
        XCTAssertEqual(harness.navigationDestination, .section(.general))
        XCTAssertEqual(harness.navigationHistory.destinations, [.section(.general)])
    }

    func testRebuildRefreshAndSidebarSearchDoNotChangeNavigationCursor() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-481-history-isolation.db")
            )
        )
        let composition = appDelegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        composition.showSection(.menuBar)
        let history = composition.navigationHistoryForTesting
        let destinations = history.destinations
        let cursor = history.cursor

        composition.refreshMountedPage(snapshot: .placeholder, refreshDate: nil, revision: 1)
        composition.rebuild()
        composition.applySearchQueryForTesting("language")
        composition.applySearchQueryForTesting("")
        window.layoutIfNeeded()

        XCTAssertEqual(history.destinations, destinations)
        XCTAssertEqual(history.cursor, cursor)
        XCTAssertEqual(composition.navigationHistoryForTesting.currentDestination, .section(.menuBar))
    }

    func testNavigationStateUpdatesPreserveSearchEditorAndToolbarIdentity() throws {
        let controller = DashboardToolbarController()
        let window = DashboardSearchWindow(
            contentRect: NSRect(x: 0, y: 0, width: 880, height: 600),
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false
        )
        defer {
            controller.detach()
            window.close()
        }
        window.contentView = controller.sidebarSearchView
        controller.install(on: window)
        controller.beginSearch()
        let toolbar = try XCTUnwrap(window.toolbar)
        let field = controller.searchField
        if field.currentEditor() == nil {
            _ = window.makeFirstResponder(field)
        }
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.setMarkedText(
            "pin",
            selectedRange: NSRange(location: 3, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        XCTAssertTrue(editor.hasMarkedText())

        controller.setNavigationState(canGoBack: true, canGoForward: false)

        XCTAssertTrue(window.toolbar === toolbar)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertTrue(field.currentEditor() === editor)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertTrue(try navigationControl(in: toolbar).isEnabled(forSegment: 0))
        XCTAssertFalse(try navigationControl(in: toolbar).isEnabled(forSegment: 1))
    }

    func testNavigationHistoryAndToolbarAreScopedToEachSession() throws {
        let first = makeNavigationHarness()
        let second = makeNavigationHarness()
        defer {
            first.teardown()
            second.teardown()
        }
        first.open()
        first.showSection(.menuBar)
        second.open()

        XCTAssertEqual(first.navigationHistory.destinations, [.section(.general), .section(.menuBar)])
        XCTAssertEqual(second.navigationHistory.destinations, [.section(.general)])
        XCTAssertFalse(first.navigationHistory === second.navigationHistory)
        XCTAssertFalse(
            try navigationControl(in: try XCTUnwrap(second.window?.toolbar)).isEnabled(forSegment: 0)
        )
    }

    private func makeNavigationHarness(
        providerChoices: [ProviderChoice] = []
    ) -> DashboardShellTestHarness {
        DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardHostedPageViewController() },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { providerChoices },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
    }

    private func toolbarItem(
        _ identifier: NSToolbarItem.Identifier,
        in toolbar: NSToolbar
    ) throws -> NSToolbarItem {
        return try XCTUnwrap(toolbar.items.first { $0.itemIdentifier == identifier })
    }

    private func navigationToolbarItem(in toolbar: NSToolbar) throws -> NSToolbarItem {
        try toolbarItem(DashboardToolbarController.navigationItemIdentifier, in: toolbar)
    }

    private func navigationControl(in toolbar: NSToolbar) throws -> NSSegmentedControl {
        try XCTUnwrap(navigationToolbarItem(in: toolbar).view as? NSSegmentedControl)
    }

    private func performNavigationSegment(_ segment: Int, in window: NSWindow) throws {
        let control = try navigationControl(in: try XCTUnwrap(window.toolbar))
        XCTAssertTrue(control.isEnabled(forSegment: segment))
        let originalTrackingMode = control.trackingMode
        control.trackingMode = .selectOne
        defer { control.trackingMode = originalTrackingMode }
        control.selectedSegment = segment
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(control.action), to: control.target, from: control))
    }

    private func performToolbarAction(
        _ identifier: NSToolbarItem.Identifier,
        in window: NSWindow
    ) throws {
        let toolbar = try XCTUnwrap(window.toolbar)
        let item = try toolbarItem(identifier, in: toolbar)
        XCTAssertTrue(item.isEnabled)
        XCTAssertTrue(NSApp.sendAction(try XCTUnwrap(item.action), to: item.target, from: item))
    }

    private func sendNavigationSubitemAction(index: Int, in window: NSWindow) throws {
        let control = try navigationControl(in: try XCTUnwrap(window.toolbar))
        let originalTrackingMode = control.trackingMode
        control.trackingMode = .selectOne
        defer { control.trackingMode = originalTrackingMode }
        control.selectedSegment = index
        _ = NSApp.sendAction(try XCTUnwrap(control.action), to: control.target, from: control)
    }
}

@MainActor
private func drainMainQueue() async {
    await withCheckedContinuation { continuation in
        DispatchQueue.main.async {
            continuation.resume()
        }
    }
}


private func searchableRows(in root: NSView) -> [NSView] {
    var rows: [NSView] = []
    if DashboardPageSearch.isSearchableRow(root) {
        rows.append(root)
    }
    for child in root.subviews {
        rows.append(contentsOf: searchableRows(in: child))
    }
    return rows
}


private func createProviderFixture(at databaseURL: URL, name: String, appType: String) throws {
    var database: OpaquePointer?
    let openCode = sqlite3_open(databaseURL.path, &database)
    guard openCode == SQLITE_OK, let database else {
        throw NSError(domain: "BalanceBarTests", code: Int(openCode))
    }
    defer { sqlite3_close(database) }
    let sql = """
    CREATE TABLE providers (
        id TEXT PRIMARY KEY,
        name TEXT NOT NULL,
        settings_config TEXT NOT NULL DEFAULT '{}',
        meta TEXT NOT NULL DEFAULT '{}',
        category TEXT,
        website_url TEXT,
        app_type TEXT NOT NULL,
        is_current INTEGER NOT NULL,
        sort_index INTEGER,
        created_at INTEGER NOT NULL
    );
    INSERT INTO providers (id, name, app_type, is_current, sort_index, created_at)
    VALUES ('runtime-provider', '\(name)', '\(appType)', 1, 0, 0);
    """
    var errorMessage: UnsafeMutablePointer<CChar>?
    let execCode = sqlite3_exec(database, sql, nil, nil, &errorMessage)
    if execCode != SQLITE_OK {
        let message = errorMessage.map { String(cString: $0) } ?? "sqlite exec failed"
        sqlite3_free(errorMessage)
        throw NSError(
            domain: "BalanceBarTests",
            code: Int(execCode),
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}


private func firstDescendant(of root: NSView, matching predicate: (NSView) -> Bool) -> NSView? {
    if predicate(root) {
        return root
    }
    for child in root.subviews {
        if let found = firstDescendant(of: child, matching: predicate) {
            return found
        }
    }
    return nil
}

private extension SettingsRowView {
    var enclosingSection: SettingsSectionView? { SettingsSectionView.enclosing(self) }
}

private final class LockedInt: @unchecked Sendable {
    private let lock = NSLock()
    private var storage = 0

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }

    func increment() {
        lock.lock()
        storage += 1
        lock.unlock()
    }

    func reset() {
        lock.lock()
        storage = 0
        lock.unlock()
    }
}

extension DashboardPageSearchTests {
    func testDisplayTimeZoneRefreshKeepsMountedGeneralAndSearchControls() throws {
        let defaults = UserDefaults.standard
        let old = defaults.object(forKey: AppPreferences.displayTimeZoneKey)
        defer {
            if let old { defaults.set(old, forKey: AppPreferences.displayTimeZoneKey) }
            else { defaults.removeObject(forKey: AppPreferences.displayTimeZoneKey) }
        }
        let preferences = AppPreferences(defaults: defaults)
        preferences.displayTimeZoneSelection = .region(identifier: "Asia/Shanghai")
        let appDelegate = AppDelegate(repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-489-cities.db")))
        let composition = appDelegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let root = composition.currentHostedPageContentForTesting()
        let combo = try XCTUnwrap(firstDescendant(of: root) { $0 is DashboardTimeZoneComboBox } as? DashboardTimeZoneComboBox)
        preferences.displayTimeZoneSelection = .region(identifier: "America/New_York")
        composition.refreshDisplayTimeZone(snapshot: .placeholder, refreshDate: nil, revision: 1)
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === root)
        XCTAssertTrue(firstDescendant(of: root) { $0 is DashboardTimeZoneComboBox } === combo)
        XCTAssertEqual(combo.stringValue, TimeZoneCityCatalog.title(for: "America/New_York"))
        composition.applySearchQueryForTesting(tr(.keyTimeZoneTitle))
        let searchRoot = composition.currentHostedPageContentForTesting()
        let searchCombo = try XCTUnwrap(firstDescendant(of: searchRoot) { $0 is DashboardTimeZoneComboBox } as? DashboardTimeZoneComboBox)
        preferences.displayTimeZoneSelection = .system
        composition.refreshDisplayTimeZone(snapshot: .placeholder, refreshDate: nil, revision: 2)
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === searchRoot)
        XCTAssertTrue(firstDescendant(of: searchRoot) { $0 is DashboardTimeZoneComboBox } === searchCombo)
        XCTAssertFalse(searchCombo.isEnabled)
        XCTAssertEqual(searchCombo.stringValue, TimeZoneCityCatalog.displayTitle(for: .system))
    }
}

extension DashboardPageSearchTests {
    private final class ModCardRefreshState {
        var status: ModSyncStatus = .active(lastAcceptedAt: Date(timeIntervalSince1970: 1_792_870_000))
        var operation: ModPanelState = .intro(dismissChecked: false)
    }

    @MainActor
    func testIndexMatchesMountedRowsInSixPagesAndThreeLanguages() async throws {
        let previousLanguage = AppLanguage.selected
        let previousLunaOverride = LunaReserveUserFacing.testOverride
        defer {
            AppLanguage.selected = previousLanguage
            LunaReserveUserFacing.testOverride = previousLunaOverride
        }
        let suite = "SettingsIndexParity.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        let client = FakeBalanceNotificationClient(status: .denied, requestResult: false)
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: client)
        XCTAssertEqual(coordinator.permissionState, .denied)
        let notifications = DashboardNotificationPageConfiguration(coordinator: coordinator, providerChoices: { _ in [] })

        for language in [AppLanguage.english, .simplifiedChinese, .traditionalChineseTaiwan] {
            AppLanguage.selected = language
            for luna in [false, true] {
                LunaReserveUserFacing.testOverride = luna
                preferences.menuLunaReserveDisplayMode = luna ? .whenQuotaExhausted : .disabled
                let composition = modCardComposition(ModCardRefreshState(), defaults: defaults, notifications: notifications)
                defer { composition.teardownForTesting() }
                _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
                let entries = composition.settingsSearchEntriesForTesting
                XCTAssertEqual(Set(entries.map(\.id)).count, entries.count)
                for page in DashboardSection.navigationCases {
                    composition.showSection(page)
                    let root = composition.currentHostedPageContentForTesting()
                    let indexedEntries = entries.filter { $0.page == page && $0.isAvailable && $0.kind != .page }
                    let liveViews = [root] + allSearchDescendants(in: root)
                    let targetIDs = liveViews.compactMap(\.settingsSearchID)
                    XCTAssertEqual(Set(targetIDs).count, targetIDs.count)
                    for entry in indexedEntries {
                        guard let target = root.settingsSearchTarget(entry.id) else {
                            XCTFail("Missing \(language) \(page) search target \(entry.id)")
                            continue
                        }
                        if let row = target as? SettingsRowView {
                            XCTAssertEqual(row.titleLabel.stringValue, entry.title)
                        } else if let row = target as? DashboardAboutKeyValueRow {
                            XCTAssertEqual(row.nameLabel.stringValue, entry.title)
                        } else if let custom = target as? DashboardSearchTitledView {
                            XCTAssertEqual(custom.settingsSearchTitleLabel.stringValue, entry.title)
                        } else if entry.kind == .group, let card = target as? SettingsSectionView,
                                  !card.headingLabel.stringValue.isEmpty {
                            XCTAssertEqual(card.headingLabel.stringValue, entry.title)
                        }
                    }
                    let indexedIDs = Set(indexedEntries.map(\.id))
                    for view in liveViews where !view.isHiddenOrHasHiddenAncestor {
                        if let row = view as? SettingsRowView, !row.titleLabel.stringValue.isEmpty {
                            XCTAssertNotNil(row.settingsSearchID, "Unindexed \(page) row \(row.titleLabel.stringValue)")
                        }
                        let heading = (view as? SettingsSectionView)?.headingLabel
                            ?? (view as? DashboardSearchTitledView)?.settingsSearchTitleLabel
                        if let heading, !heading.isHiddenOrHasHiddenAncestor, !heading.stringValue.isEmpty {
                            XCTAssertNotNil(view.settingsSearchID, "Unindexed \(page) block \(heading.stringValue)")
                        }
                        if let id = view.settingsSearchID { XCTAssertTrue(indexedIDs.contains(id), id) }
                    }
                }
            }
        }
    }

    @MainActor
    func testTimelineTitleAndLegendFindTheCardInThreeLanguages() async throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let titleKey = LocalizationKey.keyClaudeTimelineTitle
        for language in [AppLanguage.english, .simplifiedChinese, .traditionalChineseTaiwan] {
            AppLanguage.selected = language
            let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
            defer { composition.teardownForTesting() }
            _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
            for query in [tr(titleKey), tr(titleKey, language: .english)] {
                composition.applySearchQueryForTesting(query)
                let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first { $0.id == titleKey.rawValue })
                XCTAssertEqual(result.title, tr(titleKey))
                XCTAssertEqual(result.path, "\(DashboardSection.advanced.title) › \(tr(.keyDashboardAdvancedPageSourceValidity))")
                XCTAssertEqual(result.kind, .card(expandFor: []))
            }
            let query = "OAuth API"
            composition.applySearchQueryForTesting(query)
            let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first { $0.id == titleKey.rawValue })
            let titleMatch = DashboardSettingsIndex.Entry(
                id: "fixture.oauth", page: .advanced, pageTitle: DashboardSection.advanced.title,
                group: nil, groupID: nil, title: query, keywords: [], descriptions: [], kind: .setting, isAvailable: true
            )
            let ranked = DashboardSettingsIndex(entries: [result, titleMatch]).results(for: query)
            XCTAssertEqual(ranked.map(\.id), [titleMatch.id, result.id])
            composition.openSettingsSearchResultForTesting(result)
            await drainMainQueue()
            XCTAssertEqual(composition.section, .advanced)
            let target = try XCTUnwrap(composition.currentHostedPageContentForTesting()
                .settingsSearchTarget(result.id) as? ClaudeSourceTimelineView)
            XCTAssertFalse(revealMarkers(at: target.titleLabel).isEmpty)
            XCTAssertNil(revealHighlight(on: target))
            let clip = try XCTUnwrap(target.enclosingScrollView?.contentView)
            XCTAssertTrue(clip.bounds.intersects(target.titleLabel.convert(target.titleLabel.bounds, to: clip)))
        }
    }

    func testLegacyCatalogCopyStillFindsItsSettingsPage() throws {
        let excludedKeys: Set<LocalizationKey> = [
            // Replaced controls, options, or headings from the legacy dashboard.
            .keyDashboardGeneralAndRefreshPages025Sec,
            .keyDashboardGeneralAndRefreshPages05Sec,
            .keyDashboardGeneralAndRefreshPages1Sec,
            .keyDashboardGeneralAndRefreshPagesCcSwitchFallbackPolling,
            .keyDashboardGeneralAndRefreshPagesCodexTaskStatusDetection,
            .keyDashboardGeneralAndRefreshPagesEvery1Sec,
            .keyDashboardGeneralAndRefreshPagesEvery1Sec2,
            .keyDashboardGeneralAndRefreshPagesEvery2Sec,
            .keyDashboardGeneralAndRefreshPagesFileMonitoringIsAlwaysActivePollingPreventsMissedSystemEvents,
            .keyDashboardGeneralAndRefreshPagesProviderChangesAreStillTriggeredImmediatelyByCcSwitchDatabaseEventsThisIntervalIsOnlyTheFallbackCheckFrequency,
            .keyDashboardGeneralAndRefreshPagesRefreshSettings,
            .keyDashboardGeneralAndRefreshPagesRequestsTheCurrentProviderSBalanceWhileAnAgentIsRunning,
            .keyDashboardMenuBarPageDisplayItems,
            .keyDashboardMenuBarPageFontSizePosition,
            .keyDashboardMenuBarPageSpacingAndWidth,
            .keyDashboardMenuPageShowTheBalancebarMainWindow,
            // Copy confined to a modal, transient validation message, or log detail.
            .keyDashboardGeneralAndRefreshPagesIgnoreThisVersion,
            .keyDashboardGeneralAndRefreshPagesReleaseNotesLater,
            .keyDashboardGeneralAndRefreshPagesReleaseNotesUnavailable,
            .keyDashboardGeneralAndRefreshPagesReleaseNotesViewGithub,
            .keyDashboardMenuBarPageAnimationModeRestartCancel,
            .keyDashboardMenuBarPageAnimationModeRestartConfirmation,
            .keyDashboardAdvancedPageEgressGuardInvalidIp,
            .keyDashboardLogsPageSelectEntry,
            .keyDashboardAboutPageCreditsCCSwitch,
            .keyDashboardAboutPageCreditsDependencies,
            .keyDashboardAboutPageCreditsGitHub,
            .keyDashboardAboutPageCreditsThanks,
            .keyDashboardAboutPageDone,
            // Runtime status, failure, progress, or status-only action.
            .keyClaudeTokenRefreshModDetecting,
            .keyClaudeTokenRefreshModUnknown,
            .keyClaudeTokenRefreshReasonCheckFailed,
            .keyClaudeTokenRefreshReasonClaudeNotFound,
            .keyClaudeTokenRefreshReasonLoginInvalid,
            .keyClaudeTokenRefreshReasonMismatch,
            .keyClaudeTokenRefreshReasonNoTargets,
            .keyClaudeTokenRefreshReasonRouteUnsupported,
            .keyClaudeTokenRefreshReasonTimedOut,
            .keyClaudeTokenRefreshReasonUnsupportedRegion,
            .keyClaudeTokenRefreshStatusArmed,
            .keyClaudeTokenRefreshStatusFailed,
            .keyClaudeTokenRefreshStatusInactive,
            .keyClaudeTokenRefreshStatusOff,
            .keyClaudeTokenRefreshStatusOn,
            .keyClaudeTokenRefreshStatusPaused,
            .keyClaudeTokenRefreshStatusRunning,
            .keyDashboardGeneralAndRefreshPagesAutomaticUpdateDownloadFailed,
            .keyDashboardGeneralAndRefreshPagesAutomaticUpdateDownloading,
            .keyDashboardGeneralAndRefreshPagesAutomaticUpdateInstallFailed,
            .keyDashboardGeneralAndRefreshPagesAutomaticUpdateManual,
            .keyDashboardGeneralAndRefreshPagesAutomaticUpdateVerificationFailed,
            .keyDashboardGeneralAndRefreshPagesChecking,
            .keyDashboardGeneralAndRefreshPagesCheckingForUpdates,
            .keyDashboardGeneralAndRefreshPagesConnectionModeLocalSignIn,
            .keyDashboardGeneralAndRefreshPagesConnectionModeMore,
            .keyDashboardGeneralAndRefreshPagesConnectionModeUnknown,
            .keyDashboardGeneralAndRefreshPagesDownloadVerificationFailedTheCurrentVersionWasNotChanged,
            .keyDashboardGeneralAndRefreshPagesDownloadingTheNewVersion,
            .keyDashboardGeneralAndRefreshPagesInstallationFailedTheCurrentVersionWasNotChanged,
            .keyDashboardGeneralAndRefreshPagesInstalledRestarting,
            .keyDashboardGeneralAndRefreshPagesInstallingTheNewVersion,
            .keyDashboardGeneralAndRefreshPagesLaunchAtLoginOperationFailed,
            .keyDashboardGeneralAndRefreshPagesLaunchAtLoginUnavailable,
            .keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTOperationFailed,
            .keyDashboardGeneralAndRefreshPagesLaunchWithChatGPTUnavailable,
            .keyDashboardGeneralAndRefreshPagesNoVerifiableInstallerIsAvailableTryAgain,
            .keyDashboardGeneralAndRefreshPagesRestarting,
            .keyDashboardGeneralAndRefreshPagesRetry,
            .keyDashboardGeneralAndRefreshPagesTheCurrentVersionCouldNotBeReadTryAgain,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailedTryAgain,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonInvalidReleaseVersion,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonInvalidResponse,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonNetwork,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureReasonRateLimited,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionHttp,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionHttpTooManyRequests,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionInvalidReleaseVersion,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionInvalidResponse,
            .keyDashboardGeneralAndRefreshPagesUpdateCheckFailureSuggestionNetwork,
            .keyDashboardGeneralAndRefreshPagesYouAreUpToDate,
            .modCardClaudeMissingTitle,
            .modCardDisabledTitle,
            .modCardInboxTitle,
            .modCardInstallFailedTitle,
            .modCardNotInstalledTitle,
            .modCardOtherScopeTitle,
            .modCardRejectedTitle,
            .modCardSilentTitle,
            .modCardUninstallFailedTitle,
            .modCardUnknownTitle,
            .modCardVersionTooOldTitle,
            .modCardWaitingTitle,
            .modSettingsStatusEnabledShort,
            .modSettingsStatusNotInstalled,
            .modSettingsStatusSilent,
            .modSettingsStatusWaiting,
            .modSyncStatusClaudeMissing,
            .modSyncStatusDetecting,
            .modSyncStatusDisabled,
            .modSyncStatusInboxNotReady,
            .modSyncStatusOtherScope,
            .modSyncStatusRejectedAccount,
            .modSyncStatusRejectedCycle,
            .keyTimeZoneLookupFailed,
            .keyTimeZoneLookupLoading,
            .keyDashboardMenuBarPageAnimationModeFallback,
            .keyDashboardMenuBarPageMenuBarSpaceIsFullSoBalancebarIsTemporarilyHiddenHideOrRemoveSomeMenuBarIconsAndTryAgain,
            .keyDashboardMenuBarPageOpenSettings,
            .keyDashboardMenuBarPageRuntimeOnlyWarning,
            .keyDashboardAdvancedPageEgressGuardAvailableNo,
            .keyDashboardAdvancedPageEgressGuardAvailableYes,
            .keyDashboardAdvancedPageEgressGuardCountryLoading,
            .keyDashboardAdvancedPageEgressGuardDetectFailed,
            .keyDashboardAdvancedPageEgressGuardDetecting,
            .keyDashboardLogsPageExportFailed,
            .keyDashboardLogsPageNoLogsYet,
            .keyDashboardLogsPageNoMatches,
            .keyDashboardLogsPageReadWarning,
            .keyDashboardLogsPageSearching,
            .keyDashboardAboutPageCopied,
        ]
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        for language in [AppLanguage.english, .simplifiedChinese, .traditionalChineseTaiwan] {
            AppLanguage.selected = language
            let interval: TimeInterval = 300
            let context = DashboardSettingsIndex.Context(
                language: language, statusLinks: [], calibrationInterval: interval,
                oauthValidityChoices: AppPreferences.claudeOAuthValidityOptions.filter { $0 >= interval },
                lunaEnabled: true, lunaMode: .whenQuotaExhausted, autoUpdatesAvailable: true,
                notificationsAvailable: true, notificationPermissionDenied: true, notificationFocusHintShown: true, timeZone: .system
            )
            let index = DashboardSettingsIndex.make(context: context, version: .init(shortVersion: "1.0", isDevBuild: false))
            for page in DashboardSection.allCases {
                let keys = Set(DashboardSettingsSearchCatalog.keys(for: page)
                    + DashboardSettingsSearchCatalog.localizedSettingsKeys(for: page)).subtracting(excludedKeys)
                for key in keys.sorted(by: { $0.rawValue < $1.rawValue }) {
                    let copy = DashboardPageSearch.semanticSearchText(tr(key))
                    // Unexpanded format templates never represented visible old copy.
                    guard !copy.isEmpty, !copy.hasPrefix("⟦") else { continue }
                    let match = index.results(for: copy).first { $0.page == page }
                    XCTAssertNotNil(match,
                                  "Missing legacy copy \(language) \(page) \(key): \(copy)")
                }
            }
            let footnote = DashboardGeneralPage.claudeSourcesFootnoteParts(calibrationInterval: interval, language: language)
            let advancedWarning = DashboardAdvancedPage.validityWarning(calibrationInterval: interval, language: language)
            let dynamicCopy: [(LocalizationKey, [String])] = [
                (.keyDashboardGeneralAndRefreshPagesLanguage, DashboardSettingsSearchCatalog.languageSearchTitles()
                    + DashboardSettingsFormattedCopy.languageMenuTitles()),
                (.keyTimeZoneTitle, Set(TimeZoneCityCatalog.all.map { TimeZoneCityCatalog.continentTitle(for: $0) }).sorted()),
                (.keyClaudeQuotaSourcesFootnote, [
                    DashboardGeneralPage.claudeSourcesFootnoteSummaryLine(footnote.summary, expanded: false).text,
                    DashboardGeneralPage.claudeSourcesFootnoteSummaryLine(footnote.summary, expanded: true).text,
                    footnote.detail
                ]),
                (.keyDashboardAdvancedPageSourceValidityMod, [advancedWarning]),
                (.keyDashboardAdvancedPageSourceValidityOauth, [DashboardAdvancedPage.officialValidityDetail]),
                (.keyDashboardOfficialQuotaRefreshFrequency, AppPreferences.officialUsageRefreshIntervals.map {
                    tr(.keyDashboardOfficialEverySeconds, arguments: [String(Int($0))])
                }),
                (.keyClaudeQuotaCalibration, AppPreferences.claudeCalibrationIntervals.map {
                    tr(.keyClaudeRefreshEveryMinutes, arguments: [String(Int($0 / 60))])
                })
            ]
            for (key, values) in dynamicCopy {
                for value in values {
                    XCTAssertTrue(index.results(for: value).contains { $0.id == key.rawValue },
                                  "Missing formatted legacy copy \(language) \(key): \(value)")
                }
            }
        }
    }

    func testLoginItemApprovalCopyIsSearchableInAllLanguages() {
        let ids = [LocalizationKey.keyDashboardGeneralAndRefreshPagesLaunchAtLogin, .keyDashboardGeneralAndRefreshPagesLaunchWithChatGPT].map(\.rawValue)
        for language in AppLanguage.allCases where language != .system {
            let context = DashboardSettingsIndex.Context(
                language: language, statusLinks: [], calibrationInterval: 300, oauthValidityChoices: [],
                lunaEnabled: true, lunaMode: .whenQuotaExhausted, autoUpdatesAvailable: true,
                notificationsAvailable: true, notificationPermissionDenied: true, notificationFocusHintShown: true, timeZone: .system
            )
            let index = DashboardSettingsIndex.make(context: context, version: .init(shortVersion: "1.0", isDevBuild: false))
            for entry in index.entries where ids.contains(entry.id) {
                for keyword in entry.keywords {
                    // Copy with missing arguments renders as ⟦key⟧.
                    XCTAssertFalse(keyword.contains("%") || keyword.contains("⟦"), "\(language) \(entry.id): \(keyword)")
                }
            }
            var queries = [SystemSettingsWording.current.name(.loginItems, language: language)]
            if language == .simplifiedChinese { queries.append("登录项") }
            for query in queries {
                XCTAssertTrue(Set(ids).isSubset(of: index.results(for: query).map(\.id)), "\(language): \(query)")
            }
        }
    }

    func testIndexMatchesTermsWithinOneEntryAndRanksTitleBeforeDescription() throws {
        let old = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = old }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let index = DashboardSettingsIndex(entries: composition.settingsSearchEntriesForTesting)
        let quota = LocalizationKey.keyDashboardMenuBarPageQuotaAndReset
        let resetMode = LocalizationKey.keyDashboardMenuBarPageQuotaResetDisplayMode
        let quotaTitle = tr(quota)
        XCTAssertEqual(index.results(for: quotaTitle).filter { $0.page == .menuBar }.map(\.id), [quota.rawValue])
        XCTAssertTrue(index.results(for: "reset quota").contains { $0.id == resetMode.rawValue })
        XCTAssertEqual(Set(index.results(for: "quota reset").map(\.id)), Set(index.results(for: "reset quota").map(\.id)))
        XCTAssertTrue(index.results(for: "launch acknowledgments").isEmpty)
        XCTAssertTrue(index.results(for: "Mod is not installed").isEmpty)
        XCTAssertEqual(index.results(for: tr(resetMode)).first?.id, resetMode.rawValue)
        XCTAssertTrue(index.results(for: "New York").contains { $0.id == LocalizationKey.keyTimeZoneTitle.rawValue })
        XCTAssertTrue(index.results(for: "日本語").contains {
            $0.id == LocalizationKey.keyDashboardGeneralAndRefreshPagesLanguage.rawValue
        })
        AppLanguage.selected = .simplifiedChinese
        composition.rebuild()
        composition.applySearchQueryForTesting("额度 重置")
        XCTAssertTrue(composition.settingsSearchResultsForTesting.contains { $0.id == resetMode.rawValue })
    }

    func testChineseRefreshGroupAndPageNameRankFirst() throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))

        composition.applySearchQueryForTesting("刷新")
        let refreshResults = composition.settingsSearchResultsForTesting
        XCTAssertEqual(refreshResults.first?.id, LocalizationKey.keyDashboardGeneralAndRefreshPagesRefresh.rawValue)
        XCTAssertTrue(refreshResults.dropFirst().contains {
            $0.id == LocalizationKey.keyDashboardMenuPageKeepOpenAfterRefresh.rawValue
        })

        composition.applySearchQueryForTesting("菜单")
        XCTAssertEqual(composition.settingsSearchResultsForTesting.first?.kind, .page)
        XCTAssertEqual(composition.settingsSearchResultsForTesting.first?.page, .menu)
    }

    func testSearchRanksMatchStrengthBeforeResultTypeAndIndexOrder() {
        let query = "quota reset"
        func entry(
            _ id: String, _ title: String, kind: DashboardSettingsIndex.Entry.Kind = .setting,
            keywords: [String] = [], descriptions: [String] = []
        ) -> DashboardSettingsIndex.Entry {
            .init(id: id, page: .general, pageTitle: kind == .page ? title : "General",
                  group: kind == .group ? title : nil, groupID: nil, title: title,
                  keywords: keywords, descriptions: descriptions, kind: kind, isAvailable: true)
        }
        let index = DashboardSettingsIndex(entries: [
            entry("description", "Options", descriptions: [query]),
            entry("expanded", "Details", kind: .card(expandFor: [query])),
            entry("keywords", "Display", keywords: [query]),
            entry("partial", "Quota", descriptions: ["Reset"]),
            entry("contains", "When to reset quota"),
            entry("prefix", "Quota reset options", kind: .group),
            entry("exactSecondSetting", "Quota Reset"),
            entry("exactCard", "Quota Reset", kind: .card(expandFor: [])),
            entry("exactGroup", "Quota Reset", kind: .group),
            entry("exactFirstSetting", "Quota Reset"),
            entry("exactPage", "Quota Reset", kind: .page)
        ])
        XCTAssertEqual(index.results(for: query).map(\.id), [
            "exactPage", "exactGroup", "exactSecondSetting", "exactFirstSetting", "exactCard",
            "prefix", "contains", "partial", "keywords", "description", "expanded"
        ])
    }

    @MainActor
    func testSidebarEmptyStateFitsNarrowViewportAndPreservesCurrentPage() throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .about))
        let owner = try XCTUnwrap(window.toolbar?.delegate as? DashboardToolbarController)
        window.setFrame(NSRect(origin: window.frame.origin, size: window.minSize), display: false)
        let split = try XCTUnwrap(window.contentViewController as? DashboardSplitViewController)
        split.splitView.setPosition(DashboardSplitViewController.minimumSidebarThickness, ofDividerAt: 0)
        let rightPage = composition.currentHostedPageContentForTesting()

        composition.applySearchQueryForTesting("ssss")
        window.layoutIfNeeded()
        let table = try XCTUnwrap(composition.settingsSearchTableForTesting)
        let viewport = try XCTUnwrap(table.enclosingScrollView?.superview)
        let empty = try XCTUnwrap(viewport.subviews.first { $0.identifier?.rawValue == "dashboard.search.empty" })
        let labels = empty.subviews.compactMap { $0 as? NSTextField }
        let title = try XCTUnwrap(labels.first)
        let detail = try XCTUnwrap(labels.last)
        let icon = try XCTUnwrap(empty.subviews.compactMap { $0 as? NSImageView }.first)
        XCTAssertFalse(empty.isHidden)
        XCTAssertEqual(table.numberOfRows, 0)
        XCTAssertEqual(title.stringValue, "No Results for “ssss”")
        XCTAssertEqual(title.accessibilityLabel(), title.stringValue)
        XCTAssertEqual(detail.stringValue, "Check the spelling or try a new search.")
        XCTAssertNotNil(icon.image)
        XCTAssertEqual(icon.frame.midX, empty.bounds.midX, accuracy: 1)
        XCTAssertGreaterThanOrEqual(icon.frame.minY, empty.convert(owner.sidebarSearchView.bounds, from: owner.sidebarSearchView).maxY)
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === rightPage)
        XCTAssertEqual(composition.section, .about)
        let searchEnd = max(empty.safeAreaInsets.top, empty.convert(owner.sidebarSearchView.bounds, from: owner.sidebarSearchView).maxY)
        let availableHeight = empty.bounds.height - searchEnd - empty.safeAreaInsets.bottom
        XCTAssertEqual(icon.frame.union(detail.frame).midY, searchEnd + availableHeight * 0.45, accuracy: 1)

        let longQuery = "unmatched" + String(repeating: "ABCDEFG", count: 60) + "ending"
        composition.applySearchQueryForTesting(longQuery)
        window.layoutIfNeeded()
        XCTAssertTrue(title.stringValue.contains("unmatched"))
        XCTAssertTrue(title.stringValue.contains("…"))
        XCTAssertTrue(title.stringValue.hasSuffix("ending”"))
        XCTAssertTrue(title.accessibilityLabel()?.contains(longQuery) == true)
        XCTAssertEqual(title.maximumNumberOfLines, 2)
        XCTAssertGreaterThanOrEqual(title.frame.minX, 16)
        XCTAssertLessThanOrEqual(title.frame.maxX, empty.bounds.maxX - 16)
        XCTAssertTrue(empty.bounds.contains(detail.frame))

        composition.applySearchQueryForTesting("Language")
        XCTAssertTrue(empty.isHidden)
        XCTAssertGreaterThan(table.numberOfRows, 0)
        XCTAssertEqual(table.accessibilityLabel(),
                       tr(.keyDashboardSearchResultCount, arguments: [String(table.numberOfRows)]))
        composition.applySearchQueryForTesting("yyyy")
        XCTAssertFalse(empty.isHidden)
        XCTAssertEqual(title.accessibilityLabel(), "No Results for “yyyy”")
        composition.applySearchQueryForTesting("")
        XCTAssertTrue(empty.isHidden)
        XCTAssertNil(empty.window)
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === rightPage)
    }

    @MainActor
    func testSidebarResultEmphasizesMatchesAndShowsOnlyRelevantDescriptionSnippets() throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let table = try XCTUnwrap(composition.settingsSearchTableForTesting)
        func resultRow(_ key: LocalizationKey) throws -> Int {
            try XCTUnwrap(composition.settingsSearchResultsForTesting.firstIndex { $0.id == key.rawValue })
        }
        func cell(at row: Int) throws -> NSTableCellView {
            table.scrollRowToVisible(row)
            window.layoutIfNeeded()
            return try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true) as? NSTableCellView)
        }
        func font(in label: NSTextField, at index: Int) -> NSFont? {
            label.attributedStringValue.attribute(.font, at: index, effectiveRange: nil) as? NSFont
        }

        composition.applySearchQueryForTesting("自动 令牌")
        let tokenRow = try resultRow(.keyClaudeTokenRefreshTitle)
        let titleCell = try cell(at: tokenRow)
        let labels = allSearchDescendants(in: titleCell).compactMap { $0 as? NSTextField }
        XCTAssertEqual(labels.count, 2)
        let title = try XCTUnwrap(labels.first)
        XCTAssertEqual(title.stringValue, "自动刷新令牌")
        XCTAssertEqual(font(in: title, at: 0), NSFont.systemFont(ofSize: 13, weight: .semibold))
        XCTAssertEqual(font(in: title, at: 2), NSFont.systemFont(ofSize: 13, weight: .medium))
        XCTAssertEqual(font(in: title, at: 4), NSFont.systemFont(ofSize: 13, weight: .semibold))
        titleCell.backgroundStyle = .emphasized
        XCTAssertEqual(title.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                       .alternateSelectedControlTextColor)
        XCTAssertEqual(font(in: title, at: 0), NSFont.systemFont(ofSize: 13, weight: .semibold))
        let standardHeight = table.rect(ofRow: tokenRow).height

        composition.applySearchQueryForTesting("登录过期")
        let footnoteRow = try resultRow(.keyClaudeQuotaSourcesFootnote)
        let snippetCell = try cell(at: footnoteRow)
        let snippetLabels = allSearchDescendants(in: snippetCell).compactMap { $0 as? NSTextField }
        XCTAssertEqual(snippetLabels.count, 3)
        let snippet = try XCTUnwrap(snippetLabels.last)
        let match = (snippet.stringValue as NSString).range(of: "登录过期")
        XCTAssertNotEqual(match.location, NSNotFound)
        if match.location != NSNotFound {
            XCTAssertEqual(font(in: snippet, at: match.location), NSFont.systemFont(ofSize: 11, weight: .semibold))
        }
        XCTAssertGreaterThan(table.rect(ofRow: footnoteRow).height, standardHeight)

        composition.applySearchQueryForTesting("token")
        let keywordCell = try cell(at: resultRow(.keyClaudeTokenRefreshTitle))
        XCTAssertEqual(allSearchDescendants(in: keywordCell).compactMap { $0 as? NSTextField }.map(\.stringValue),
                       ["自动刷新令牌", "通用 › 刷新"])
    }

    @MainActor
    func testSidebarResultLabelsFillTheColumnAndResizeWithTheSidebar() throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let index = DashboardSettingsIndex(entries: composition.settingsSearchEntriesForTesting)
        let controller = DashboardSidebarSearchController(
            layoutPolicy: .titlebarClearance, capabilities: .legacyCompatibility, searchHeader: NSView()
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 260, height: 380),
            styleMask: .titled, backing: .buffered, defer: false
        )
        defer { window.orderOut(nil) }
        window.contentView = controller.view
        let table = controller.table
        var columnInsets: CGFloat?

        func labels(for key: LocalizationKey) throws -> [NSTextField] {
            let row = try XCTUnwrap(controller.results.firstIndex { $0.id == key.rawValue })
            table.scrollRowToVisible(row)
            window.layoutIfNeeded()
            let cell = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: true))
            cell.layoutSubtreeIfNeeded()
            let labels = allSearchDescendants(in: cell).compactMap { $0 as? NSTextField }
            let expectedWidth = cell.bounds.width - 10 - DashboardSidebarIconRenderer.imageSize - 6
            let insets = table.bounds.width - table.tableColumns[0].width
            XCTAssertLessThan(insets, 40)
            if let columnInsets {
                XCTAssertEqual(insets, columnInsets, accuracy: 1)
            } else {
                columnInsets = insets
            }
            for label in labels {
                XCTAssertEqual(label.alignmentRect(forFrame: label.frame).width, expectedWidth, accuracy: 1)
                XCTAssertEqual(label.lineBreakMode, .byTruncatingTail)
            }
            return labels
        }

        controller.update(index.results(for: "刷新"), query: "刷新")
        let refresh = try labels(for: .keyDashboardMenuPageKeepOpenAfterRefresh)
        XCTAssertEqual(refresh.count, 2)
        let refreshTitle = try XCTUnwrap(refresh.first)
        XCTAssertEqual(refreshTitle.stringValue, "刷新后保持菜单打开")
        XCTAssertLessThan(refreshTitle.attributedStringValue.size().width, refreshTitle.bounds.width)

        controller.update(index.results(for: "查询"), query: "查询")
        let wide = try labels(for: .keyClaudeQuotaCalibration)
        XCTAssertEqual(wide.count, 3)
        let wideTitle = try XCTUnwrap(wide.first)
        let wideSnippet = try XCTUnwrap(wide.last)
        let wideWidth = wideTitle.bounds.width
        XCTAssertEqual(wideTitle.stringValue, "Claude 官方额度校准")
        XCTAssertLessThan(wideTitle.attributedStringValue.size().width, wideWidth)
        XCTAssertTrue(wideSnippet.stringValue.contains("查询作为兜底"))

        window.setContentSize(NSSize(width: 135, height: 380))
        let narrow = try labels(for: .keyClaudeQuotaCalibration)
        let narrowTitle = try XCTUnwrap(narrow.first)
        let narrowSnippet = try XCTUnwrap(narrow.last)
        XCTAssertLessThan(narrowTitle.bounds.width, wideWidth)
        XCTAssertGreaterThan(narrowTitle.attributedStringValue.size().width, narrowTitle.bounds.width)
        XCTAssertGreaterThan(narrowSnippet.attributedStringValue.size().width, narrowSnippet.bounds.width)
        XCTAssertTrue(narrowSnippet.stringValue.hasPrefix("…"))
        XCTAssertTrue(narrowSnippet.stringValue.contains("查询"))
        func assertTailTruncation(_ label: NSTextField) {
            let text = label.attributedStringValue
            text.enumerateAttribute(.paragraphStyle, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                XCTAssertEqual((value as? NSParagraphStyle)?.lineBreakMode, .byTruncatingTail)
            }
        }
        let row = try XCTUnwrap(controller.results.firstIndex { $0.id == LocalizationKey.keyClaudeQuotaCalibration.rawValue })
        let cell = try XCTUnwrap(table.view(atColumn: 0, row: row, makeIfNecessary: false) as? NSTableCellView)
        for style in [NSView.BackgroundStyle.normal, .emphasized, .normal] {
            cell.backgroundStyle = style
            assertTailTruncation(narrowTitle)
            assertTailTruncation(narrowSnippet)
        }

        window.setContentSize(NSSize(width: 360, height: 380))
        let expanded = try labels(for: .keyClaudeQuotaCalibration)
        let expandedTitle = try XCTUnwrap(expanded.first)
        let expandedSnippet = try XCTUnwrap(expanded.last)
        XCTAssertGreaterThan(expandedTitle.bounds.width, wideWidth)
        XCTAssertLessThan(expandedTitle.attributedStringValue.size().width, expandedTitle.bounds.width)
        XCTAssertLessThan(expandedSnippet.attributedStringValue.size().width, expandedSnippet.bounds.width)
        XCTAssertEqual(expandedSnippet.stringValue, tr(.keyClaudeQuotaCalibrationDetail))
    }

    @MainActor
    func testVersionResultPulsesTheCapsuleBackgroundAndRestoresItInBothAppearances() async throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        composition.applySearchQueryForTesting("版本")
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first {
            $0.id == LocalizationKey.keyDashboardAboutPageVersionValue.rawValue
        })
        composition.showSection(.about)
        let target = try XCTUnwrap(composition.currentHostedPageContentForTesting()
            .settingsSearchTarget(result.id) as? DashboardAboutCapsule)
        let label = try XCTUnwrap(target.subviews.compactMap { $0 as? NSTextField }.first)
        let layer = try XCTUnwrap(target.layer)
        let key = DashboardSettingsComponents.revealHighlightAnimationKey
        let normalRadius = layer.cornerRadius

        for appearance in [NSAppearance.Name.aqua, .darkAqua] {
            target.appearance = NSAppearance(named: appearance)
            window.layoutIfNeeded()
            let background = try XCTUnwrap(layer.backgroundColor)
            composition.openSettingsSearchResultForTesting(result)
            await drainMainQueue()
            XCTAssertEqual(composition.section, .about)
            XCTAssertEqual(composition.pageScrollOffsetY(), 0, accuracy: 1)
            XCTAssertNil(revealHighlight(on: target))
            XCTAssertTrue(revealMarkers(at: label).isEmpty)
            XCTAssertEqual(layer.cornerRadius, normalRadius)
            XCTAssertGreaterThan(layer.cornerRadius, 0)
            XCTAssertEqual(layer.backgroundColor, background)
            let animation = try XCTUnwrap(layer.animation(forKey: key) as? CAPropertyAnimation)
            XCTAssertEqual(animation.keyPath, "backgroundColor")
            if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                let values = try XCTUnwrap((animation as? CAKeyframeAnimation)?.values as? [CGColor])
                XCTAssertEqual(values.first, background)
                XCTAssertNotEqual(values[1], background)
                XCTAssertEqual(values.last, background)
            }
            try await Task.sleep(for: .seconds(DashboardSettingsComponents.revealHighlightDuration + 0.2))
            XCTAssertEqual(layer.backgroundColor, background)
            XCTAssertNil(layer.animation(forKey: key))
        }

        composition.openSettingsSearchResultForTesting(result)
        await drainMainQueue()
        XCTAssertNotNil(layer.animation(forKey: key))
        composition.applySearchQueryForTesting("软件更新")
        let update = try XCTUnwrap(composition.settingsSearchResultsForTesting.first {
            $0.id == LocalizationKey.keyDashboardAboutPageSoftwareUpdate.rawValue
        })
        composition.openSettingsSearchResultForTesting(update)
        await drainMainQueue()
        XCTAssertNil(layer.animation(forKey: key))
        let updateRow = try XCTUnwrap(composition.currentHostedPageContentForTesting().settingsSearchTarget(update.id))
        XCTAssertNotNil(revealHighlight(on: updateRow))
    }

    func testEnglishTitleKeywordsRankAfterLocalizedTitleMatches() throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let index = DashboardSettingsIndex(entries: composition.settingsSearchEntriesForTesting)
        let refreshResults = index.results(for: "refresh")
        XCTAssertTrue(refreshResults.contains { $0.id == LocalizationKey.keyDashboardGeneralAndRefreshPagesRefresh.rawValue })
        let token = try XCTUnwrap(refreshResults.first { $0.id == LocalizationKey.keyClaudeTokenRefreshTitle.rawValue })
        XCTAssertEqual(token.title, "自动刷新令牌")
        let visibleTitle = DashboardSettingsIndex.Entry(
            id: "visible", page: .general, pageTitle: "通用", group: nil, groupID: nil,
            title: "刷新 refresh", keywords: [], descriptions: [], kind: .setting, isAvailable: true
        )
        let mixed = DashboardSettingsIndex(entries: index.entries + [visibleTitle]).results(for: "refresh")
        XCTAssertEqual(mixed.first?.id, visibleTitle.id)
    }

    @MainActor
    func testSidebarSearchSupportsKeyboardSelectionAndEscape() async throws {
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .about))
        let owner = try XCTUnwrap(window.toolbar?.delegate as? DashboardToolbarController)
        let query = tr(.keyDashboardGeneralAndRefreshPagesLanguage)
        owner.beginSearch()
        owner.setQuery(query)
        let table = try XCTUnwrap(composition.settingsSearchTableForTesting)
        let editor = try XCTUnwrap(owner.searchField.currentEditor() as? NSTextView)
        XCTAssertEqual(table.selectedRow, -1)
        XCTAssertEqual(composition.section, .about)
        XCTAssertTrue(owner.control(owner.searchField, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        await drainMainQueue()
        XCTAssertEqual(table.selectedRow, 0)
        XCTAssertTrue(window.firstResponder === table)
        XCTAssertEqual(composition.section, .general)
        XCTAssertEqual(owner.searchQuery, query)
        owner.cancelSearch()
        XCTAssertNil(table.window)
        XCTAssertEqual(composition.selectedSidebarSectionForTesting, .general)
        XCTAssertEqual(composition.section, .general)
        XCTAssertTrue(owner.searchField.window === window)
    }

    @MainActor
    func testSameResultsFromAllPagesAndProviderAndQuerySurvivesNavigation() async throws {
        let provider = ProviderChoice(id: "settings-search-provider", name: "Settings Search Provider", isCurrent: true)
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard, providers: [provider])
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let query = tr(.keyDashboardGeneralAndRefreshPagesLanguage)
        composition.applySearchQueryForTesting(query)
        let results = composition.settingsSearchResultsForTesting
        let language = try XCTUnwrap(results.first {
            $0.id == LocalizationKey.keyDashboardGeneralAndRefreshPagesLanguage.rawValue
        })
        for page in DashboardSection.navigationCases {
            composition.showSection(page)
            XCTAssertEqual(composition.settingsSearchResultsForTesting, results)
            XCTAssertEqual(window.title, page.title)
        }
        composition.showProvider(provider.id)
        XCTAssertEqual(composition.settingsSearchResultsForTesting, results)
        XCTAssertEqual(window.title, provider.name)

        composition.openSettingsSearchResultForTesting(language)
        await drainMainQueue()
        XCTAssertEqual(composition.navigationHistoryForTesting.currentDestination, .section(.general))
        let root = composition.currentHostedPageContentForTesting()
        let row = try XCTUnwrap(root.settingsSearchTarget(language.id))
        XCTAssertNotNil(revealHighlight(on: row))
        let count = composition.navigationHistoryForTesting.destinations.count
        composition.openSettingsSearchResultForTesting(language)
        await drainMainQueue()
        XCTAssertEqual(composition.navigationHistoryForTesting.destinations.count, count)
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === root)
        XCTAssertNotNil(revealHighlight(on: row))
        try performNavigationSegment(0, in: window)
        XCTAssertEqual(composition.selectedProviderID, provider.id)
        XCTAssertEqual(composition.searchQueryForTesting, query)
        try performNavigationSegment(1, in: window)
        XCTAssertEqual(composition.section, .general)
        composition.applySearchQueryForTesting("")
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === root)
    }

    @MainActor
    func testCardMatchExpandsAndRapidSelectionsOnlyRevealTheLastTarget() async throws {
        let language = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = language }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .about))
        composition.applySearchQueryForTesting("只是")
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first {
            $0.id == LocalizationKey.keyClaudeQuotaSourcesFootnote.rawValue
        })
        composition.openSettingsSearchResultForTesting(result)
        await drainMainQueue()
        let root = composition.currentHostedPageContentForTesting()
        let card = try XCTUnwrap(root.settingsSearchTarget(result.id) as? SettingsSectionView)
        XCTAssertFalse(card.isFootnoteDetailExpanded)
        XCTAssertNil(revealHighlight(on: card.cardView))
        let summaryLabel = try XCTUnwrap(card.footnoteLabel)
        XCTAssertEqual(revealMarkers(at: summaryLabel).count, 1)
        composition.applySearchQueryForTesting("登录过期")
        let detail = try XCTUnwrap(composition.settingsSearchResultsForTesting.first { $0.id == result.id })
        composition.openSettingsSearchResultForTesting(detail)
        await drainMainQueue()
        XCTAssertTrue(card.isFootnoteDetailExpanded)
        let detailLabel = try XCTUnwrap(card.footnoteDetailLabel)
        XCTAssertNil(revealHighlight(on: card.cardView))
        XCTAssertTrue(revealMarkers(at: summaryLabel).isEmpty)
        XCTAssertEqual(revealMarkers(at: detailLabel).count, 1)
        let detailClip = try XCTUnwrap(detailLabel.enclosingScrollView?.contentView)
        let footnoteFrame = detailLabel.convert(detailLabel.bounds, to: detailClip)
        XCTAssertTrue(detailClip.bounds.contains(NSPoint(x: footnoteFrame.midX, y: footnoteFrame.midY)))

        let id = LocalizationKey.keyTimeZoneTitle.rawValue
        let timeZone = try XCTUnwrap(composition.settingsSearchEntriesForTesting.first { $0.id == id })
        composition.scrollablePageForTesting?.scheduleVisualOffsetRestoration(0)
        composition.openSettingsSearchResultForTesting(result)
        composition.openSettingsSearchResultForTesting(timeZone)
        await drainMainQueue()
        let row = try XCTUnwrap(root.settingsSearchTarget(id))
        XCTAssertNil(revealHighlight(on: card.cardView))
        XCTAssertTrue(revealMarkers(at: detailLabel).isEmpty)
        XCTAssertNotNil(revealHighlight(on: row))
        let clip = try XCTUnwrap(row.enclosingScrollView?.contentView)
        XCTAssertTrue(clip.bounds.intersects(row.convert(row.bounds, to: clip)))
    }

    @MainActor
    func testFootnoteKeepsItsViewportPositionAcrossRepeatedToggles() async throws {
        let oldLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = oldLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        composition.applySearchQueryForTesting("收起")
        let id = LocalizationKey.keyClaudeQuotaSourcesFootnote.rawValue
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first { $0.id == id })
        composition.openSettingsSearchResultForTesting(result)
        await drainMainQueue()
        let card = try XCTUnwrap(composition.currentHostedPageContentForTesting().settingsSearchTarget(id) as? SettingsSectionView)
        let summary = try XCTUnwrap(card.footnoteLabel)
        let page = try XCTUnwrap(composition.scrollablePageForTesting)
        let scroll = try XCTUnwrap(summary.enclosingScrollView)
        let clip = scroll.contentView
        func position() -> CGFloat {
            summary.convert(summary.bounds, to: clip).minY - clip.bounds.minY
        }
        XCTAssertTrue(card.isFootnoteDetailExpanded)
        XCTAssertLessThan(abs(position() - clip.bounds.height / 2), 60)
        for animated in [true, false] {
            let initialY = position()
            let initialOffset = DashboardPageScrollPosition.visualOffsetY(of: scroll)
            for _ in 0..<6 {
                card.setFootnoteDetailExpanded(!card.isFootnoteDetailExpanded, animated: animated)
                XCTAssertEqual(position(), initialY, accuracy: 1)
                for frame in 1...60 where card.isFootnoteDetailAnimatingForTesting {
                    card.stepFootnoteDetail(elapsed: Double(frame) / 60)
                    XCTAssertEqual(position(), initialY, accuracy: 1)
                }
            }
            XCTAssertEqual(DashboardPageScrollPosition.visualOffsetY(of: scroll), initialOffset, accuracy: 1)
        }
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            card.setFootnoteDetailExpanded(false, animated: true)
            card.stepFootnoteDetail(elapsed: 0.08)
            XCTAssertTrue(card.isFootnoteDetailAnimatingForTesting)
            NotificationCenter.default.post(name: NSScrollView.willStartLiveScrollNotification, object: scroll)
            let offset = DashboardPageScrollPosition.visualOffsetY(of: scroll)
            page.restoreScrollOffset(offset + 30)
            card.stepFootnoteDetail(elapsed: 1)
            XCTAssertFalse(card.isFootnoteDetailAnimatingForTesting)
            XCTAssertEqual(DashboardPageScrollPosition.visualOffsetY(of: scroll), offset + 30, accuracy: 1)
            card.setFootnoteDetailExpanded(true, animated: false)
        }
        page.restoreScrollOffset(DashboardScrollGeometry(scrollView: scroll).maximumOffset)
        card.setFootnoteDetailExpanded(false, animated: false)
        let geometry = DashboardScrollGeometry(scrollView: scroll)
        XCTAssertEqual(DashboardPageScrollPosition.visualOffsetY(of: scroll), geometry.maximumOffset, accuracy: 1)
    }

    @MainActor
    func testExpandedFootnoteSummaryMatchOpensAndMarksTheCollapseLink() async throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let content = composition.currentHostedPageContentForTesting()
        let cardID = LocalizationKey.keyClaudeQuotaSourcesFootnote.rawValue
        let card = try XCTUnwrap(content.settingsSearchTarget(cardID) as? SettingsSectionView)
        let summary = try XCTUnwrap(card.footnoteLabel)
        XCTAssertFalse(card.isFootnoteDetailExpanded)
        XCTAssertTrue(summary.stringValue.contains("了解区别"))

        composition.applySearchQueryForTesting("收起")
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first { $0.id == cardID })
        composition.openSettingsSearchResultForTesting(result)
        await drainMainQueue()

        XCTAssertTrue(card.isFootnoteDetailExpanded)
        XCTAssertTrue(summary.stringValue.contains("收起"))
        XCTAssertEqual(revealMarkers(at: summary).count, 1)
    }

    @MainActor
    func testSearchResultFinishesAnInFlightFootnoteExpansionBeforeHighlighting() async throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        composition.applySearchQueryForTesting("登录过期")
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first {
            $0.id == LocalizationKey.keyClaudeQuotaSourcesFootnote.rawValue
        })
        let card = try XCTUnwrap(composition.currentHostedPageContentForTesting()
            .settingsSearchTarget(result.id) as? SettingsSectionView)
        let detail = try XCTUnwrap(card.footnoteDetailLabel)
        XCTAssertFalse(card.isFootnoteDetailExpanded)

        card.setFootnoteDetailExpanded(true, animated: true, reduceMotion: false)
        XCTAssertTrue(card.isFootnoteDetailExpanded)
        XCTAssertTrue(card.isFootnoteDetailAnimatingForTesting)
        XCTAssertLessThan(detail.alphaValue, 1)
        composition.openSettingsSearchResultForTesting(result)
        await drainMainQueue()

        XCTAssertTrue(card.isFootnoteDetailExpanded)
        XCTAssertFalse(card.isFootnoteDetailAnimatingForTesting)
        XCTAssertEqual(detail.alphaValue, 1)
        XCTAssertTrue(detail.contentFilters.isEmpty)
        XCTAssertEqual(revealMarkers(at: detail).count, 1)
        XCTAssertNil(revealHighlight(on: card.cardView))
    }

    @MainActor
    func testStatusLinksGroupRevealsAndMarksTheViewStatusTitle() async throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .about))
        composition.applySearchQueryForTesting("状态链接")
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first {
            $0.id == LocalizationKey.keyDashboardMenuPageStatusLinks.rawValue
        })
        XCTAssertEqual(result.kind, .group)
        composition.openSettingsSearchResultForTesting(result)
        await drainMainQueue()

        XCTAssertEqual(composition.section, .menu)
        let content = composition.currentHostedPageContentForTesting()
        let row = try XCTUnwrap(content.settingsSearchTarget(LocalizationKey.keyDashboardMenuPageViewStatus.rawValue) as? SettingsRowView)
        let card = try XCTUnwrap(SettingsSectionView.enclosing(row))
        XCTAssertEqual(row.titleLabel.stringValue, "查看状态")
        XCTAssertEqual(revealMarkers(at: row.titleLabel).count, 1)
        XCTAssertNil(revealHighlight(on: row))
        XCTAssertNil(revealHighlight(on: card.cardView))
        let clip = try XCTUnwrap(row.enclosingScrollView?.contentView)
        XCTAssertTrue(clip.bounds.intersects(row.titleLabel.convert(row.titleLabel.bounds, to: clip)))
    }

    @MainActor
    func testAllowlistGroupAndSettingHighlightOnlyTheirOwnLabels() async throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        window.setContentSize(NSSize(width: 1200, height: 700))
        window.layoutIfNeeded()
        composition.applySearchQueryForTesting("白名单")
        let results = composition.settingsSearchResultsForTesting
        let group = try XCTUnwrap(results.first { $0.id == LocalizationKey.keyDashboardAdvancedPageEgressGuard.rawValue })
        let setting = try XCTUnwrap(results.first { $0.id == LocalizationKey.keyDashboardAdvancedPageEgressGuardEnabled.rawValue })
        composition.openSettingsSearchResultForTesting(group)
        await drainMainQueue()

        let root = composition.currentHostedPageContentForTesting()
        let section = try XCTUnwrap(root.settingsSearchTarget(group.id) as? SettingsSectionView)
        let row = try XCTUnwrap(root.settingsSearchTarget(setting.id) as? SettingsRowView)
        let tableTitle = try XCTUnwrap(section.contentViews.compactMap { $0 as? EgressIPListEditorView }.first?.titleLabel)
        XCTAssertNil(revealHighlight(on: section.cardView))
        XCTAssertNil(revealHighlight(on: row))
        XCTAssertEqual(revealMarkers(at: section.headingLabel).count, 1)
        XCTAssertTrue(revealMarkers(at: row.titleLabel).isEmpty)
        XCTAssertTrue(revealMarkers(at: row.detailLabel).isEmpty)
        XCTAssertTrue(revealMarkers(at: tableTitle).isEmpty)

        composition.openSettingsSearchResultForTesting(setting)
        await drainMainQueue()
        XCTAssertNil(revealHighlight(on: section.cardView))
        XCTAssertNotNil(revealHighlight(on: row))
        XCTAssertEqual(revealMarkers(at: row.titleLabel).count, 1)
        XCTAssertEqual(revealMarkers(at: row.detailLabel).count, 1)
        XCTAssertTrue(revealMarkers(at: section.headingLabel).isEmpty)
        XCTAssertTrue(revealMarkers(at: tableTitle).isEmpty)

        let page = try XCTUnwrap(composition.settingsSearchEntriesForTesting.first { $0.kind == .page && $0.page == .advanced })
        composition.openSettingsSearchResultForTesting(page)
        await drainMainQueue()
        XCTAssertEqual(composition.pageScrollOffsetY(), 0, accuracy: 1)
        XCTAssertNil(revealHighlight(on: row))
        XCTAssertTrue(revealMarkers(at: row.titleLabel).isEmpty)
        XCTAssertTrue(revealMarkers(at: row.detailLabel).isEmpty)
    }

    @MainActor
    func testGroupFallbackMarksWholeHeadingAndUntitledCardOnlyScrolls() throws {
        let row = SettingsRowView(title: "Unrelated setting")
        let titled = SettingsSectionView(title: "Access Rules", contentViews: [row], footnote: "An explanation")
        let (_, window) = mountRevealCard(titled, width: 530)
        defer { window.orderOut(nil) }
        DashboardSettingsComponents.reveal(titled, matching: "Access", kind: .group)
        let partial = try XCTUnwrap(revealMarkers(at: titled.headingLabel).first)
        DashboardSettingsComponents.reveal(titled, matching: "page keyword", kind: .group)
        let full = try XCTUnwrap(revealMarkers(at: titled.headingLabel).first)
        XCTAssertGreaterThan(full.frame.width, partial.frame.width)
        XCTAssertNil(revealHighlight(on: titled.cardView))

        let otherRow = SettingsRowView(title: "Hidden context")
        let untitled = SettingsSectionView(title: "", contentViews: [otherRow], footnote: "An explanation")
        let (_, otherWindow) = mountRevealCard(untitled, width: 530)
        defer { otherWindow.orderOut(nil) }
        DashboardSettingsComponents.reveal(untitled, matching: "Hidden", kind: .card(expandFor: []))
        XCTAssertNil(revealHighlight(on: untitled.cardView))
        XCTAssertTrue(revealMarkers(at: otherRow.titleLabel).isEmpty)
        XCTAssertTrue(revealMarkers(at: try XCTUnwrap(untitled.footnoteLabel)).isEmpty)
    }

    @MainActor
    func testRevealMarkersUseOnlyMatchingWordsAndExcludeControlsAndStatus() throws {
        let field = NSTextField(string: "Refresh")
        field.widthAnchor.constraint(equalToConstant: 80).isActive = true
        let row = SettingsRowView(
            title: "Quota Refresh Frequency",
            detail: "Update every six minutes for longer tasks.\nRefresh active at 12:40.",
            accessoryView: field
        )
        row.detailLabel.revealSearchablePrefixLength = ("Update every six minutes for longer tasks." as NSString).length
        let card = SettingsSectionView(title: "Refresh", contentViews: [row])
        let (_, window) = mountRevealCard(card, width: 720)
        defer { window.orderOut(nil) }
        let owner = try XCTUnwrap(DashboardSettingsComponents.reveal(row, matching: "refresh", reduceMotion: false))
        let marker = try XCTUnwrap(revealMarkers(at: row.titleLabel).first)
        let background = try XCTUnwrap(revealHighlight(on: row))
        let backgroundAnimation = try XCTUnwrap(background.animation(forKey: DashboardSettingsComponents.revealHighlightAnimationKey))
        let stroke = try XCTUnwrap(marker.animation(forKey: "strokeEnd") as? CABasicAnimation)
        let fade = try XCTUnwrap(marker.animation(forKey: "opacity") as? CAKeyframeAnimation)
        XCTAssertEqual(stroke.fromValue as? Int, 0)
        XCTAssertEqual(stroke.toValue as? Int, 1)
        XCTAssertEqual(stroke.duration, 0.5, accuracy: 0.001)
        XCTAssertEqual(stroke.fillMode, .backwards)
        XCTAssertEqual(marker.convertTime(stroke.beginTime, to: nil),
                       background.convertTime(backgroundAnimation.beginTime, to: nil), accuracy: 0.001)
        XCTAssertEqual(fade.beginTime, stroke.beginTime, accuracy: 0.001)
        XCTAssertEqual(revealMarkers(at: row.titleLabel).count, 1)
        let titleWidth = row.titleLabel.attributedStringValue.size().width
        XCTAssertLessThan(marker.frame.width, titleWidth * 0.6)
        XCTAssertTrue(revealMarkers(at: row.detailLabel).isEmpty)
        XCTAssertTrue(revealMarkers(at: field).isEmpty)
        XCTAssertNotNil(revealHighlight(on: row))
        let markerView = try XCTUnwrap(revealMarkerView(at: row.titleLabel))
        let parent = try XCTUnwrap(row.titleLabel.superview)
        XCTAssertEqual(marker.superlayer, markerView.layer)
        XCTAssertLessThan(try XCTUnwrap(parent.subviews.firstIndex(of: markerView)),
                          try XCTUnwrap(parent.subviews.firstIndex(of: row.titleLabel)))
        XCTAssertFalse((parent as? NSStackView)?.arrangedSubviews.contains(markerView) ?? false)
        XCTAssertNil(markerView.hitTest(.zero))

        DashboardSettingsComponents.reveal(row, matching: "six minutes")
        XCTAssertNil(markerView.superview)
        XCTAssertNil(marker.superlayer)
        XCTAssertNil(marker.animation(forKey: "strokeEnd"))
        let detailMarkers = revealMarkers(at: row.detailLabel)
        XCTAssertEqual(Set(detailMarkers).count, 2)
        XCTAssertTrue(revealMarkers(at: row.titleLabel).isEmpty)
        let detailFrame = try XCTUnwrap(revealMarkerView(at: row.detailLabel)).bounds
        XCTAssertTrue(detailMarkers.allSatisfy { detailFrame.insetBy(dx: -2, dy: -1).contains($0.frame) })

        DashboardSettingsComponents.reveal(row, matching: "dropdown alias")
        let fullTitle = try XCTUnwrap(revealMarkers(at: row.titleLabel).first)
        XCTAssertGreaterThan(fullTitle.frame.width, marker.frame.width * 1.5)
        XCTAssertTrue(revealMarkers(at: row.detailLabel).isEmpty)
        DashboardSettingsComponents.removeRevealHighlight(from: owner)
        XCTAssertNil(revealHighlight(on: row))
        XCTAssertTrue(revealMarkers(at: row.titleLabel).isEmpty)
    }

    @MainActor
    func testCardMarksOnlyCardCopyAndFallsBackToItsTitle() throws {
        let row = SettingsRowView(title: "Café ＣＡＦＥ")
        let card = SettingsSectionView(title: "Refresh", contentViews: [row], footnote: "Read about Café and ＣＡＦＥ.")
        let (_, window) = mountRevealCard(card, width: 500)
        defer { window.orderOut(nil) }
        let note = try XCTUnwrap(card.footnoteLabel)
        let owner = try XCTUnwrap(DashboardSettingsComponents.reveal(card, matching: "cafe", kind: .card(expandFor: [])))
        XCTAssertNil(revealHighlight(on: card.cardView))
        XCTAssertTrue(revealMarkers(at: row.titleLabel).isEmpty)
        XCTAssertEqual(revealMarkers(at: note).count, 2)
        DashboardSettingsComponents.removeRevealHighlight(from: owner)
        XCTAssertNil(revealHighlight(on: card.cardView))
        XCTAssertTrue(revealMarkers(at: row.titleLabel).isEmpty)
        XCTAssertTrue(revealMarkers(at: note).isEmpty)
        DashboardSettingsComponents.reveal(card, matching: "dropdown alias", kind: .card(expandFor: []))
        XCTAssertNil(revealHighlight(on: card.cardView))
        XCTAssertEqual(revealMarkers(at: card.headingLabel).count, 1)
        XCTAssertTrue(revealMarkers(at: row.titleLabel).isEmpty)
        XCTAssertTrue(revealMarkers(at: note).isEmpty)
    }

    @MainActor
    func testWrappedFootnoteMatchMarksEachLine() throws {
        let query = "官方校准更新额度需要等待网络恢复手机客户端也可以使用"
            + "使用桌面客户端发送消息之后可以立即看到最新额度"
        let card = SettingsSectionView(title: "刷新", contentViews: [SettingsRowView(title: "额度")], footnote: query)
        let (_, window) = mountRevealCard(card, width: 280)
        defer { window.orderOut(nil) }
        DashboardSettingsComponents.reveal(card, matching: query, kind: .card(expandFor: []))
        let note = try XCTUnwrap(card.footnoteLabel)
        let markers = revealMarkers(at: note)
        XCTAssertGreaterThan(markers.count, 1, "Footnote bounds \(note.bounds), markers \(markers.map(\.frame))")
        XCTAssertEqual(Set(markers.map { $0.frame.midY }).count, markers.count)
        XCTAssertNil(revealHighlight(on: card.cardView))
    }

    @MainActor
    func testRevealMarkersAlignWithAppKitTextPixels() throws {
        let chineseDetail = InlineRangeLinkTextField()
        let chinese = SettingsRowView(
            title: "自动刷新令牌",
            detailLabel: chineseDetail
        )
        let tokenDescription = tr(.keyClaudeTokenRefreshDetail, language: .simplifiedChinese)
        chinese.updateDetail(tokenDescription)
        chineseDetail.setContent(tokenDescription, linkPhrase: nil, onActivate: nil)
        let english = SettingsRowView(title: "Quota Refresh Frequency", detail: "Update every six minutes")
        let wrappedMatch = "官方校准更新额度需要等待网络恢复手机客户端也可以使用使用桌面客户端发送消息之后可以立即看到最新额度"
        let card = SettingsSectionView(title: "Settings", contentViews: [chinese, english], footnote: wrappedMatch)
        let (_, window) = mountRevealCard(card, width: 370)
        defer { window.orderOut(nil) }

        for (target, label, query) in [
            (chinese as NSView, chinese.detailLabel, "登录过期"),
            (english, english.titleLabel, "Refresh"),
            (english, english.detailLabel, "minutes"),
            (card, try XCTUnwrap(card.footnoteLabel), wrappedMatch),
        ] {
            let ink = try bitmapInk(in: label, matching: query)
            let kind: DashboardSettingsIndex.Entry.Kind = target === card ? .card(expandFor: []) : .setting
            let owner = try XCTUnwrap(DashboardSettingsComponents.reveal(target, matching: query, kind: kind))
            let markerView = try XCTUnwrap(revealMarkerView(at: label))
            let markers = revealMarkers(at: label)
            if target === card { XCTAssertGreaterThan(markers.count, 1) }
            else { XCTAssertEqual(markers.count, 1) }
            var coveredPixels = 0
            for marker in markers {
                let frame = marker.frame
                let flipped = markerView.layer?.isGeometryFlipped == true
                let top = flipped ? frame.minY : label.bounds.height - frame.maxY
                let bottom = top + frame.height
                let pixelsOnLine = ink.filter { $0.y >= top && $0.y < bottom }
                coveredPixels += pixelsOnLine.count
                let left = try XCTUnwrap(pixelsOnLine.map(\.x).min(), query)
                let right = try XCTUnwrap(pixelsOnLine.map(\.x).max(), query) + 0.5
                XCTAssertEqual(frame.minX + 2, left, accuracy: 1, query)
                XCTAssertEqual(frame.maxX - 2, right, accuracy: 1, query)
                XCTAssertEqual(marker.lineCap, .butt)
            }
            XCTAssertEqual(coveredPixels, ink.count, query)
            DashboardSettingsComponents.removeRevealHighlight(from: owner)
        }
    }

    @MainActor
    func testClaudeFootnoteMarksEachUpdateWithoutStrayBandsAtDifferentWidths() throws {
        let copy = DashboardGeneralPage.claudeSourcesFootnoteParts(calibrationInterval: 300, language: .simplifiedChinese)
        let card = SettingsSectionView(title: "刷新", contentViews: [SettingsRowView(title: "额度")],
                                       footnote: copy.summary, footnoteDetail: copy.detail)
        card.setFootnoteDetailExpanded(true, animated: false)
        let (page, window) = mountRevealCard(card, width: 520)
        defer { window.orderOut(nil) }
        let summary = try XCTUnwrap(card.footnoteLabel)
        let detail = try XCTUnwrap(card.footnoteDetailLabel)
        for width: CGFloat in [520, 453, 760] {
            window.setContentSize(NSSize(width: width, height: 400))
            window.layoutIfNeeded()
            page.settleInitialLayout()
            let summaryInk = try bitmapInk(in: summary, matching: "更新")
            let detailInk = try (0..<2).flatMap { occurrence in
                inkLines(try bitmapInk(in: detail, matching: "更新", occurrence: occurrence))
            }
            let owner = DashboardSettingsComponents.reveal(card, matching: "更新", kind: .card(expandFor: []))
            assertRevealBands(at: summary, matchInk: inkLines(summaryInk))
            assertRevealBands(at: detail, matchInk: detailInk)
            DashboardSettingsComponents.removeRevealHighlight(from: owner)
        }
    }

    @MainActor
    func testResizeEndsAllRevealHighlightsWithoutRedrawingBitmaps() async throws {
        let row = SettingsRowView(title: "Refresh settings", detail: "Refresh the quota values displayed in the menu bar.")
        let card = SettingsSectionView(title: "Settings", contentViews: [row])
        let (page, window) = mountRevealCard(card, width: 520)
        defer { window.orderOut(nil) }

        for reduceMotion in [false, true] {
            window.setContentSize(NSSize(width: 520, height: 400))
            window.layoutIfNeeded()
            page.settleInitialLayout()
            let beforeReveal = DashboardSettingsComponents.revealBitmapDrawCountForTesting
            DashboardSettingsComponents.reveal(row, matching: "Refresh", reduceMotion: reduceMotion)
            let drawCount = DashboardSettingsComponents.revealBitmapDrawCountForTesting
            XCTAssertGreaterThan(drawCount, beforeReveal)
            let title = try XCTUnwrap(revealMarkerView(at: row.titleLabel))
            let detail = try XCTUnwrap(revealMarkerView(at: row.detailLabel))
            let background = try XCTUnwrap(revealHighlight(on: row))
            let layers = [try XCTUnwrap(title.layer), try XCTUnwrap(detail.layer), background]
            let width = row.detailLabel.bounds.width
            window.setContentSize(NSSize(width: 370, height: 400))
            window.layoutIfNeeded()
            page.settleInitialLayout()
            for marker in [title, detail] { marker.layoutSubtreeIfNeeded() }
            XCTAssertNotEqual(row.detailLabel.bounds.width, width)
            let fades = layers.map { $0.animation(forKey: "settingsRevealResizeFade") }
            if reduceMotion {
                XCTAssertTrue(fades.allSatisfy { $0 == nil })
            } else {
                XCTAssertEqual(fades.compactMap { $0?.duration }, Array(repeating: 0.15, count: layers.count))
                try await Task.sleep(for: .seconds(0.25))
            }
            XCTAssertNil(title.superview)
            XCTAssertNil(detail.superview)
            XCTAssertNil(background.superlayer)
            XCTAssertEqual(DashboardSettingsComponents.revealBitmapDrawCountForTesting, drawCount)
        }
    }

    @MainActor
    func testCollapsingHighlightedClaudeFootnoteClearsEveryMarker() async throws {
        let oldLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = oldLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        composition.applySearchQueryForTesting("更新")
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first {
            $0.id == LocalizationKey.keyClaudeQuotaSourcesFootnote.rawValue
        })
        let card = try XCTUnwrap(composition.currentHostedPageContentForTesting().settingsSearchTarget(result.id) as? SettingsSectionView)
        let summary = try XCTUnwrap(card.footnoteLabel)
        let detail = try XCTUnwrap(card.footnoteDetailLabel)
        for animated in [false, true] {
            card.setFootnoteDetailExpanded(true, animated: false)
            composition.openSettingsSearchResultForTesting(result)
            await drainMainQueue()
            let summaryMarker = try XCTUnwrap(revealMarkerView(at: summary))
            let detailMarker = try XCTUnwrap(revealMarkerView(at: detail))
            XCTAssertTrue(summaryMarker.isValidatingForTesting)
            XCTAssertEqual(detail.alphaValue, 1)
            XCTAssertTrue(detail.contentFilters.isEmpty)
            let draws = DashboardSettingsComponents.revealBitmapDrawCountForTesting

            card.setFootnoteDetailExpanded(false, animated: animated)
            window.layoutIfNeeded()
            if animated {
                // Emulate the first fading frame even if the display link is idle.
                detail.alphaValue = 0.5
                try await Task.sleep(for: .milliseconds(65))
            } else {
                detailMarker.needsLayout = true
                detailMarker.layoutSubtreeIfNeeded()
            }
            XCTAssertNil(summaryMarker.superview)
            XCTAssertNil(detailMarker.superview)
            XCTAssertFalse(summaryMarker.isValidatingForTesting)
            card.setFootnoteDetailExpanded(true, animated: false)
            window.layoutIfNeeded()
            XCTAssertTrue(revealMarkers(at: summary).isEmpty)
            XCTAssertTrue(revealMarkers(at: detail).isEmpty)
            XCTAssertEqual(DashboardSettingsComponents.revealBitmapDrawCountForTesting, draws)
        }
    }

    @MainActor
    func testClickingClaudeFootnoteLinkRemovesMarkersBeforeTheTransition() async throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        composition.applySearchQueryForTesting("更新")
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first {
            $0.id == LocalizationKey.keyClaudeQuotaSourcesFootnote.rawValue
        })
        let card = try XCTUnwrap(composition.currentHostedPageContentForTesting()
            .settingsSearchTarget(result.id) as? SettingsSectionView)
        let summary = try XCTUnwrap(card.footnoteLabel as? InlineRangeLinkTextField)
        let detail = try XCTUnwrap(card.footnoteDetailLabel)

        for expanded in [true, false] {
            card.setFootnoteDetailExpanded(expanded, animated: false)
            composition.openSettingsSearchResultForTesting(result)
            await drainMainQueue()
            let summaryMarker = try XCTUnwrap(revealMarkerView(at: summary))
            let detailMarker = revealMarkerView(at: detail)
            XCTAssertEqual(detailMarker != nil, expanded)
            let draws = DashboardSettingsComponents.revealBitmapDrawCountForTesting

            try XCTUnwrap(summary.onActivate)()
            XCTAssertEqual(card.isFootnoteDetailExpanded, !expanded)
            XCTAssertNil(summaryMarker.superview)
            XCTAssertNil(detailMarker?.superview)
            XCTAssertFalse(summaryMarker.isValidatingForTesting)
            XCTAssertEqual(DashboardSettingsComponents.revealBitmapDrawCountForTesting, draws)
        }
    }

    @MainActor
    func testChangingHighlightedAttributedTextFadesTheGroupAtTheSameLabelSize() async throws {
        let row = SettingsRowView(title: "Refresh", detail: "Refresh the balance")
        let card = SettingsSectionView(title: "Settings", contentViews: [row])
        let (_, window) = mountRevealCard(card, width: 520)
        defer { window.orderOut(nil) }
        let owner = DashboardSettingsComponents.reveal(row, matching: "Refresh", reduceMotion: false)
        defer { DashboardSettingsComponents.removeRevealHighlight(from: owner) }
        let title = try XCTUnwrap(revealMarkerView(at: row.titleLabel))
        let detail = try XCTUnwrap(revealMarkerView(at: row.detailLabel))
        let background = try XCTUnwrap(revealHighlight(on: row))
        let size = row.detailLabel.bounds.size
        let draws = DashboardSettingsComponents.revealBitmapDrawCountForTesting
        let text = NSMutableAttributedString(attributedString: row.detailLabel.attributedStringValue)
        text.addAttribute(.foregroundColor, value: NSColor.systemRed, range: NSRange(location: 0, length: text.length))
        row.detailLabel.attributedStringValue = text
        try await Task.sleep(for: .milliseconds(50))

        XCTAssertEqual(row.detailLabel.bounds.size, size)
        for layer in [try XCTUnwrap(title.layer), try XCTUnwrap(detail.layer), background] {
            XCTAssertEqual(layer.animation(forKey: "settingsRevealResizeFade")?.duration, 0.15)
        }
        try await Task.sleep(for: .milliseconds(200))
        XCTAssertNil(title.superview)
        XCTAssertNil(detail.superview)
        XCTAssertNil(background.superlayer)
        XCTAssertFalse(title.isValidatingForTesting)
        XCTAssertEqual(DashboardSettingsComponents.revealBitmapDrawCountForTesting, draws)
    }

    @MainActor
    func testDetachingHighlightedLabelClearsTheGroupAndStopsValidation() async throws {
        let row = SettingsRowView(title: "Refresh", detail: "Refresh the balance")
        let card = SettingsSectionView(title: "Settings", contentViews: [row])
        let (_, window) = mountRevealCard(card, width: 520)
        defer { window.orderOut(nil) }
        let owner = DashboardSettingsComponents.reveal(row, matching: "Refresh", reduceMotion: false)
        defer { DashboardSettingsComponents.removeRevealHighlight(from: owner) }
        let title = try XCTUnwrap(revealMarkerView(at: row.titleLabel))
        let detail = try XCTUnwrap(revealMarkerView(at: row.detailLabel))
        let background = try XCTUnwrap(revealHighlight(on: row))
        let draws = DashboardSettingsComponents.revealBitmapDrawCountForTesting
        XCTAssertTrue(title.isValidatingForTesting)
        row.detailLabel.removeFromSuperview()
        try await Task.sleep(for: .milliseconds(65))
        XCTAssertNil(title.superview)
        XCTAssertNil(detail.superview)
        XCTAssertNil(background.superlayer)
        XCTAssertFalse(title.isValidatingForTesting)
        XCTAssertEqual(DashboardSettingsComponents.revealBitmapDrawCountForTesting, draws)
    }

    @MainActor
    func testRevealMarkerSurvivesRepeatedLayoutAndLabelTranslation() throws {
        let label = NSTextField(labelWithString: "Refresh")
        let container = NSView()
        container.addSubview(label)
        label.translatesAutoresizingMaskIntoConstraints = false
        let leading = label.leadingAnchor.constraint(equalTo: container.leadingAnchor, constant: 10)
        NSLayoutConstraint.activate([
            leading,
            label.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            container.heightAnchor.constraint(equalToConstant: 44)
        ])
        let card = SettingsSectionView(title: "Settings", contentViews: [container])
        let (_, window) = mountRevealCard(card, width: 520)
        defer { window.orderOut(nil) }
        let owner = DashboardSettingsComponents.reveal(label, matching: "Refresh", reduceMotion: true)
        defer { DashboardSettingsComponents.removeRevealHighlight(from: owner) }
        let view = try XCTUnwrap(revealMarkerView(at: label))
        let size = label.bounds.size
        let origin = label.frame.origin
        let drawCount = DashboardSettingsComponents.revealBitmapDrawCountForTesting
        for _ in 0..<2 {
            view.needsLayout = true
            view.layoutSubtreeIfNeeded()
            XCTAssertNotNil(view.superview)
        }
        leading.constant += 20
        window.layoutIfNeeded()
        view.needsLayout = true
        view.layoutSubtreeIfNeeded()
        XCTAssertNotEqual(label.frame.origin, origin)
        XCTAssertEqual(label.bounds.size, size)
        XCTAssertEqual(view.frame, label.frame)
        XCTAssertNotNil(view.superview)
        XCTAssertEqual(DashboardSettingsComponents.revealBitmapDrawCountForTesting, drawCount)
    }

    @MainActor
    func testRevealMarkerViewIsRemovedAtTheOriginalDeadline() async throws {
        let row = SettingsRowView(title: "Refresh")
        let card = SettingsSectionView(title: "Settings", contentViews: [row])
        let (_, window) = mountRevealCard(card, width: 520)
        defer { window.orderOut(nil) }
        DashboardSettingsComponents.reveal(row, matching: "Refresh")
        let view = try XCTUnwrap(revealMarkerView(at: row.titleLabel))
        try await Task.sleep(for: .seconds(0.8))
        window.setContentSize(NSSize(width: 520, height: 470))
        window.layoutIfNeeded()
        view.layoutSubtreeIfNeeded()
        XCTAssertNotNil(view.superview)
        try await Task.sleep(for: .seconds(DashboardSettingsComponents.revealHighlightDuration - 0.6))
        XCTAssertNil(view.superview)
        XCTAssertTrue(revealMarkers(at: row.titleLabel).isEmpty)
    }

    @MainActor
    func testRevealBandsKeepSeparateMatchesAtTheStartAndEndOfOneLine() throws {
        let card = SettingsSectionView(title: "刷新", contentViews: [SettingsRowView(title: "额度")],
                                       footnote: "更新后请等待处理完成再更新")
        let (_, window) = mountRevealCard(card, width: 520)
        defer { window.orderOut(nil) }
        let label = try XCTUnwrap(card.footnoteLabel)
        let ink = try (0..<2).map { try bitmapInk(in: label, matching: "更新", occurrence: $0) }
        let owner = DashboardSettingsComponents.reveal(card, matching: "更新", kind: .card(expandFor: []))
        assertRevealBands(at: label, matchInk: ink)
        DashboardSettingsComponents.removeRevealHighlight(from: owner)
    }

    private func inkLines(_ ink: [NSPoint]) -> [[NSPoint]] {
        let rows = Set(ink.map(\.y)).sorted()
        // Compare the glyphs for one occurrence independently. A wrap leaves
        // multiple empty rows between the two pieces of this Chinese word.
        let breaks = zip(rows, rows.dropFirst()).compactMap { before, after in
            after - before > 2 ? after : nil
        }
        let edges = [-CGFloat.infinity] + breaks + [CGFloat.infinity]
        return zip(edges, edges.dropFirst()).map { lower, upper in
            ink.filter { $0.y >= lower && $0.y < upper }
        }
    }

    private func assertRevealBands(at label: NSTextField, matchInk: [[NSPoint]], file: StaticString = #filePath, line: UInt = #line) {
        let flipped = revealMarkerView(at: label)?.layer?.isGeometryFlipped == true
        let bands = revealMarkers(at: label).map { marker in
            let rect = marker.frame
            let y = flipped ? rect.minY : label.bounds.height - rect.maxY
            return NSRect(x: rect.minX + 2, y: y, width: rect.width - 4, height: rect.height)
        }
        XCTAssertEqual(bands.count, matchInk.count, "Width \(label.bounds.width), bands \(bands)", file: file, line: line)
        for ink in matchInk {
            guard let left = ink.map(\.x).min(), let right = ink.map(\.x).max(),
                  let top = ink.map(\.y).min(), let bottom = ink.map(\.y).max() else { continue }
            XCTAssertTrue(bands.contains {
                abs($0.minX - left) <= 1 && abs($0.maxX - right - 0.5) <= 1
                    && $0.minY <= top + 1 && $0.maxY >= bottom - 1
            }, "Width \(label.bounds.width), expected ink \(left)...\(right) × \(top)...\(bottom), bands \(bands)", file: file, line: line)
        }
    }

    private func bitmapInk(in label: NSTextField, matching query: String, occurrence: Int = 0) throws -> [NSPoint] {
        func render() throws -> NSBitmapImageRep {
            let bitmap = try XCTUnwrap(NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(ceil(label.bounds.width * 2)),
                pixelsHigh: Int(ceil(label.bounds.height * 2)), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
            ))
            bitmap.size = NSSize(width: CGFloat(bitmap.pixelsWide) / 2, height: CGFloat(bitmap.pixelsHigh) / 2)
            label.cacheDisplay(in: label.bounds, to: bitmap)
            return bitmap
        }
        let full = try render()
        let originalCell = try XCTUnwrap(label.cell)
        let maskedCell = try XCTUnwrap(originalCell.copy() as? NSCell)
        let text = NSMutableAttributedString(attributedString: originalCell.attributedStringValue)
        var start = text.string.startIndex
        var range = NSRange(location: 0, length: 0)
        for _ in 0...occurrence {
            let match = try XCTUnwrap(text.string.range(of: query, range: start..<text.string.endIndex),
                                      "Missing \(query) in \(text.string)")
            range = NSRange(match, in: text.string)
            start = match.upperBound
        }
        text.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
        maskedCell.attributedStringValue = text
        label.cell = maskedCell
        defer { label.cell = originalCell }
        let masked = try render()
        var pixels: [NSPoint] = []
        for y in 0..<full.pixelsHigh {
            for x in 0..<full.pixelsWide where full.colorAt(x: x, y: y) != masked.colorAt(x: x, y: y) {
                pixels.append(NSPoint(x: CGFloat(x) / 2, y: CGFloat(y) / 2))
            }
        }
        XCTAssertFalse(pixels.isEmpty, query)
        return pixels
    }

    private func mountRevealCard(_ card: SettingsSectionView, width: CGFloat) -> (DashboardScrollablePageViewController, NSWindow) {
        let content = DashboardSettingsComponents.makeSettingsPageContent([card])
        let page = DashboardScrollablePageViewController(wrapping: content)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 400),
            styleMask: .titled, backing: .buffered, defer: false
        )
        window.contentViewController = page
        window.setContentSize(NSSize(width: width, height: 400))
        window.layoutIfNeeded()
        page.settleInitialLayout()
        return (page, window)
    }

    private func revealMarkers(at label: NSTextField) -> [CAShapeLayer] {
        (revealMarkerView(at: label)?.layer?.sublayers ?? []).compactMap { $0 as? CAShapeLayer }
    }

    private func revealMarkerView(at label: NSTextField) -> DashboardSettingsComponents.RevealMarkerView? {
        label.superview?.subviews.compactMap { $0 as? DashboardSettingsComponents.RevealMarkerView }
            .first { $0.label === label }
    }

    @MainActor
    func testResultWithDisappearedRowRevealsItsCardThenPageTop() async throws {
        let previous = LunaReserveUserFacing.testOverride
        LunaReserveUserFacing.testOverride = true
        defer { LunaReserveUserFacing.testOverride = previous }
        let suite = "SearchDisappearingRow.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.menuLunaReserveDisplayMode = .whenQuotaExhausted
        let composition = modCardComposition(ModCardRefreshState(), defaults: defaults)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .menu))
        let id = LocalizationKey.keyDashboardMenuPageHideExhaustedQuota.rawValue
        let result = try XCTUnwrap(composition.settingsSearchEntriesForTesting.first { $0.id == id })
        let root = composition.currentHostedPageContentForTesting()
        _ = try XCTUnwrap(root.settingsSearchTarget(id))
        composition.applySearchQueryForTesting(result.title)
        preferences.menuLunaReserveDisplayMode = .disabled
        composition.refreshMenuPage()
        XCTAssertNil(root.settingsSearchTarget(id))
        composition.openSettingsSearchResultForTesting(result)
        await drainMainQueue()
        let card = try XCTUnwrap(root.settingsSearchTarget(try XCTUnwrap(result.groupID)) as? SettingsSectionView)
        XCTAssertNil(revealHighlight(on: card.cardView))
        XCTAssertEqual(revealMarkers(at: card.headingLabel).count, 1)
        card.isHidden = true
        composition.openSettingsSearchResultForTesting(result)
        await drainMainQueue()
        XCTAssertEqual(composition.pageScrollOffsetY(), 0, accuracy: 1)
    }

    private func allSearchDescendants(in root: NSView) -> [NSView] {
        root.subviews.flatMap { [$0] + allSearchDescendants(in: $0) }
    }

    private func revealHighlight(on view: NSView) -> CALayer? {
        view.layer?.sublayers?.first { $0.name == DashboardSettingsComponents.revealHighlightAnimationKey }
    }

    @MainActor
    func testStatusLinkNameMatchingTheMenuPageRemainsSearchable() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let url = "https://example.com/status-link-fixture"
        let setting = LocalizationKey.keyDashboardMenuPageViewStatus.rawValue
        for language in [AppLanguage.simplifiedChinese, .english] {
            AppLanguage.selected = language
            let query = DashboardSection.menu.title
            var links = [StatusLink(title: query, url: url)]
            let composition = modCardComposition(ModCardRefreshState(), defaults: .standard, statusLinks: { links })
            defer { composition.teardownForTesting() }
            _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
            composition.applySearchQueryForTesting(query)
            let menuResults = composition.settingsSearchResultsForTesting.filter { $0.page == .menu }
            XCTAssertEqual(menuResults.map(\.id), ["page.\(DashboardSection.menu.rawValue)", setting])
            composition.applySearchQueryForTesting(url)
            XCTAssertTrue(composition.settingsSearchResultsForTesting.contains { $0.id == setting })
            links = []
            composition.refreshMenuPage()
            composition.applySearchQueryForTesting(query)
            XCTAssertEqual(composition.settingsSearchResultsForTesting.filter { $0.page == .menu }.map(\.kind), [.page])
        }
    }

    @MainActor
    func testRestoreDefaultsSearchFindsAndRevealsAllThreeThresholdRows() async throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        let suite = "ReminderSearch.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = BalanceNotificationCoordinator(
            defaults: defaults, client: FakeBalanceNotificationClient(status: .denied, requestResult: false)
        )
        let notifications = DashboardNotificationPageConfiguration(coordinator: coordinator, providerChoices: { _ in [] })
        let expected = [LocalizationKey.notificationFiveHour, .notificationSevenDay, .notificationBalance].map(\.rawValue)
        for (language, queries) in [(AppLanguage.simplifiedChinese, ["恢复默认"]),
                                    (.english, ["Restore Defaults"])] {
            AppLanguage.selected = language
            let composition = modCardComposition(ModCardRefreshState(), defaults: defaults, notifications: notifications)
            defer { composition.teardownForTesting() }
            _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
            for query in queries {
                composition.applySearchQueryForTesting(query)
                let results = composition.settingsSearchResultsForTesting.filter { $0.page == .notifications }
                let ruleResults = results.filter { expected.contains($0.id) }
                XCTAssertEqual(ruleResults.map(\.id), expected)
                for result in ruleResults {
                    composition.openSettingsSearchResultForTesting(result)
                    await drainMainQueue()
                    XCTAssertEqual(composition.section, .notifications)
                    let row = try XCTUnwrap(composition.currentHostedPageContentForTesting().settingsSearchTarget(result.id) as? SettingsRowView)
                    XCTAssertNotNil(revealHighlight(on: row))
                    let clip = try XCTUnwrap(row.enclosingScrollView?.contentView)
                    XCTAssertTrue(clip.bounds.intersects(row.convert(row.bounds, to: clip)))
                }
            }
        }
    }

    @MainActor
    func testColorEditingModeResultHighlightsItsEnclosingRowAndTitle() async throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .simplifiedChinese
        defer { AppLanguage.selected = previousLanguage }
        let composition = modCardComposition(ModCardRefreshState(), defaults: .standard)
        defer { composition.teardownForTesting() }
        _ = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let key = LocalizationKey.keyDashboardMenuPageProgressColorEditingMode
        composition.applySearchQueryForTesting(tr(key))
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first { $0.id == key.rawValue })
        composition.openSettingsSearchResultForTesting(result)
        await drainMainQueue()

        XCTAssertEqual(composition.section, .menu)
        let page = composition.currentHostedPageContentForTesting()
        let popup = try XCTUnwrap(page.settingsSearchTarget(result.id) as? NSPopUpButton)
        let row = try XCTUnwrap(page.settingsSearchTarget("menu.progressColorRanges") as? MenuDedicatedControlRow)
        XCTAssertTrue(popup.isDescendant(of: row))
        XCTAssertNotNil(revealHighlight(on: row))
        XCTAssertNil(revealHighlight(on: popup))
        XCTAssertEqual(row.titleLabel.stringValue, tr(.keyDashboardMenuPageProgressColorRanges))
        XCTAssertEqual(revealMarkers(at: row.titleLabel).count, 1)
        XCTAssertTrue(revealMarkers(at: row.detailLabel).isEmpty)
        let clip = try XCTUnwrap(row.enclosingScrollView?.contentView)
        XCTAssertTrue(clip.bounds.intersects(row.titleLabel.convert(row.titleLabel.bounds, to: clip)))
    }

    private func modCardComposition(
        _ value: ModCardRefreshState,
        defaults: UserDefaults,
        visibilityChanged: @escaping (Bool) -> Void = { _ in },
        notifications: DashboardNotificationPageConfiguration? = nil,
        providers: [ProviderChoice] = [],
        statusLinks: @escaping () -> [StatusLink] = { [] }
    ) -> DashboardCompositionController {
        DashboardCompositionController(state: DashboardCompositionState(
            preferences: AppPreferences(defaults: defaults), devBundleIdentifier: "com.huanmeng06.BalanceBar.dev",
            providerPollInterval: 3, currentProviderIsOfficial: { true }, providerChoices: { providers },
            snapshot: { .placeholder }, quickSwitchSummaries: { [:] }, refreshDate: { nil },
            menuBarSnapshot: { $0 }, iconImage: { nil }, statusItemVisibility: { .unknown },
            updateState: { .idle(current: AppSemanticVersion("1.7.39")!) }, statusLinks: statusLinks,
            defaultStatusLinks: { [] }, setStatusLinks: { _ in }, notificationConfiguration: notifications,
            modSyncStatus: { value.status }, modPanelState: { value.operation }),
            actions: DashboardCompositionActions(
                onManualRefresh: {}, onSwitchProvider: { _ in }, onOpenProvider: { _ in }, onSelectProvider: { _ in },
                isSortAlphabetically: { false }, setSortAlphabetically: { _ in }, onToggle: { _, _ in },
                onLaunchAtLogin: { _ in }, onLaunchWithChatGPT: { _ in }, onOpenLaunchWithChatGPTSettings: {},
                onInterval: { _, _ in }, onBalanceDisplayThresholdChanged: { _ in },
                onQuotaProgressColorConfigurationChanged: { _, _ in }, onOffsetAdjust: { _, _ in },
                onOffsetValue: { _, _ in }, onOffsetValueEnded: { _, _ in }, onOffsetReset: { _ in },
                onLanguage: { _ in }, onMenuBarFontSizePreset: { _ in }, onMenuBarIconSizePreset: { _ in },
                onMenuBarIconDisplayModeChanged: { _ in }, onMenuBarIconDisplayDelayChanged: { _ in },
                onMenuBarRightClickActionChanged: { _ in }, onMenuBarAnimationModeChanged: { _ in },
                onMenuBarAnimationFrameRateChanged: { _ in }, onMenuBarQuotaWindowPreferenceChanged: { _ in },
                onMenuBarQuotaValueModeChanged: { _ in },
                onMenuBarQuotaResetDisplayModeChanged: { _ in }, onMenuBarLunaReserveResetTimeModeChanged: { _ in },
                onLunaReserveDisplayModeChanged: { _ in }, onBankedResetDisplayModeChanged: { _ in },
                onUpdateChannelChanged: { _ in }, onOpenCCSwitch: {}, onOpenSystemMenuBarSettings: {},
                onManageModSync: { _ in }, onCheckForUpdates: {}, onInstallUpdate: {}, onOpenUpdateNotes: {},
                onClamp: {}, onStatusLinksChanged: {}, onDidShowPage: {}, onDidClose: {}, onDidResize: {},
                onModSyncVisibilityChanged: visibilityChanged))
    }

    func testSearchFollowsTheClaudeFootnoteAfterTheCalibrationIntervalChanges() throws {
        let language = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = language }
        let suite = "FootnoteIntervalSearch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AppPreferences(defaults: defaults)
        preferences.claudeCalibrationInterval = 900
        let composition = modCardComposition(ModCardRefreshState(), defaults: defaults)
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        window.setContentSize(NSSize(width: 1000, height: 700))
        window.layoutIfNeeded()
        // Use 15 and 6 so neither interval is a substring of the other.
        func intervalSentence(_ interval: TimeInterval) -> String {
            DashboardGeneralPage.claudeSourcesFootnoteParts(calibrationInterval: interval)
                .detail.components(separatedBy: "\n")[0]
        }
        func footnoteMatched(for query: String) -> Bool {
            composition.applySearchQueryForTesting(query)
            return composition.settingsSearchResultsForTesting.contains {
                $0.id == LocalizationKey.keyClaudeQuotaSourcesFootnote.rawValue
            }
        }
        XCTAssertNotEqual(intervalSentence(900), intervalSentence(360))
        XCTAssertTrue(footnoteMatched(for: intervalSentence(900)))

        preferences.claudeCalibrationInterval = 360
        composition.refreshClaudeSourceValidity()

        XCTAssertTrue(footnoteMatched(for: intervalSentence(360)), "the new footnote must be searchable")
        XCTAssertFalse(footnoteMatched(for: intervalSentence(900)), "the old footnote must no longer match")
    }

    private func modCardRow(_ composition: DashboardCompositionController) throws -> SettingsRowView {
        try XCTUnwrap(firstDescendant(of: composition.currentHostedPageContentForTesting()) { view in
            guard let row = view as? SettingsRowView else { return false }
            return row.titleLabel.stringValue.contains("BalanceBar Mod")
        } as? SettingsRowView)
    }

    /// The Mod row's subtitle is "description\n● status"; status assertions read the second line.
    private func modStatusLine(_ row: SettingsRowView) -> String {
        row.detailLabel.stringValue.components(separatedBy: "\n").last ?? ""
    }

    func testVisibleAdvancedModCardUpdatesAfterUninstallAndNewEvidence() throws {
        let language = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = language }
        let suite = "ModCardVisible.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let value = ModCardRefreshState()
        let composition = modCardComposition(value, defaults: defaults)
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        window.layoutIfNeeded()
        XCTAssertTrue(window.isVisible)
        let row = try modCardRow(composition)
        XCTAssertTrue(modStatusLine(row).hasPrefix("● Enabled"))
        value.status = .notInstalled(hasOtherScopeInstall: false)
        value.operation = .uninstallSucceeded
        composition.refreshModSync()
        window.layoutIfNeeded()
        XCTAssertEqual(row.titleLabel.stringValue, "BalanceBar Mod Real-Time Boost")
        XCTAssertEqual(modStatusLine(row), "● Not installed · Install to sync quota in real time",
                       "an uninstalled card should show its next action instead of stale accepted data")
        value.operation = .installing(current: .installPlugin)
        composition.refreshModSync()
        window.layoutIfNeeded()
        XCTAssertTrue(row.detailLabel.stringValue.contains("Install Mod"), "operation progress must refresh in Advanced")
        value.status = .active(lastAcceptedAt: Date(timeIntervalSince1970: 1_792_871_234))
        value.operation = .succeeded
        composition.refreshModSync()
        window.layoutIfNeeded()
        XCTAssertTrue(try modCardRow(composition) === row, "refresh keeps the mounted card")
        let updatedDetail = row.detailLabel.stringValue
        value.status = .active(lastAcceptedAt: Date(timeIntervalSince1970: 1_792_872_345))
        composition.refreshModSync()
        window.layoutIfNeeded()
        XCTAssertNotEqual(row.detailLabel.stringValue, updatedDetail, "new accepted evidence updates the visible timestamp")
    }

    func testCachedAdvancedModCardRefreshesWhenReturningFromAnotherPage() throws {
        let language = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = language }
        let suite = "ModCardCached.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let value = ModCardRefreshState()
        let composition = modCardComposition(value, defaults: defaults)
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        window.layoutIfNeeded()
        let row = try modCardRow(composition)
        composition.showSection(.menu)
        value.status = .notInstalled(hasOtherScopeInstall: false)
        value.operation = .uninstallSucceeded
        composition.refreshModSync()
        composition.showSection(.general)
        window.layoutIfNeeded()
        XCTAssertTrue(try modCardRow(composition) === row)
        XCTAssertTrue(modStatusLine(row).hasPrefix("● Not installed"), "cached General must pick up the latest status on activation")
        XCTAssertEqual(modStatusLine(row), "● Not installed · Install to sync quota in real time")
    }

    func testModCardVisibilityTracksMountedGeneralDuringSearch() throws {
        let suite = "ModCardVisibility.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var visibilityChanges: [Bool] = []
        let composition = modCardComposition(
            ModCardRefreshState(), defaults: defaults,
            visibilityChanged: { visibilityChanges.append($0) })
        defer { composition.teardownForTesting() }

        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        XCTAssertEqual(visibilityChanges, [true], "opening General makes the card visible")

        func postAndDrain(_ name: Notification.Name, object: Any?) {
            NotificationCenter.default.post(name: name, object: object)
            let drained = expectation(description: "visibility notification handled")
            DispatchQueue.main.async { drained.fulfill() }
            wait(for: [drained], timeout: 2)
        }

        postAndDrain(NSWindow.didMiniaturizeNotification, object: window)
        XCTAssertEqual(visibilityChanges.last, false, "minimizing the Dashboard stops visible polling")
        postAndDrain(NSWindow.didDeminiaturizeNotification, object: window)
        XCTAssertEqual(visibilityChanges.last, true, "restoring the Dashboard resumes polling")
        postAndDrain(NSApplication.didHideNotification, object: NSApp)
        XCTAssertEqual(visibilityChanges.last, false, "hiding the app stops visible polling")
        postAndDrain(NSApplication.didUnhideNotification, object: NSApp)
        XCTAssertEqual(visibilityChanges.last, true, "unhiding the app resumes polling")

        composition.showSection(.menu)
        XCTAssertEqual(visibilityChanges.last, false, "leaving General stops visible polling")

        composition.applySearchQueryForTesting("BalanceBar Mod")
        XCTAssertEqual(visibilityChanges.last, false, "showing a result does not mount General")
        composition.applySearchQueryForTesting("")
        XCTAssertEqual(visibilityChanges.last, false, "clearing search leaves the Menu page mounted")
    }
}
