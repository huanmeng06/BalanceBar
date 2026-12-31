import AppKit
import XCTest
@testable import BalanceBar

@MainActor
final class DashboardKeyboardNavigationTests: XCTestCase {
    func testNotificationNavigationAndDisclosureLeaveKeyboardLoopWhenDisabled() throws {
        let agent = NotificationAgentNavigationRow(agent: .claude, subtitle: "Claude providers")
        let provider = NotificationProviderDisclosureRow(providerName: "Anthropic")
        let disclosure = try XCTUnwrap(provider.subviews
            .compactMap { $0 as? NSStackView }.first?.arrangedSubviews.first as? NSStackView)
        let button = try XCTUnwrap(disclosure.arrangedSubviews.first as? NSButton)
        var opened = false
        agent.onOpen = { opened = true }
        let enter = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\r", charactersIgnoringModifiers: "\r",
            isARepeat: false, keyCode: 36
        ))
        XCTAssertTrue(agent.canBecomeKeyView)
        agent.keyDown(with: enter)
        XCTAssertTrue(opened)
        XCTAssertTrue(button.isEnabled)
        button.performClick(nil)
        XCTAssertTrue(provider.isExpanded)

        agent.isEnabled = false
        provider.isEnabled = false
        XCTAssertFalse(agent.canBecomeKeyView)
        XCTAssertFalse(agent.accessibilityPerformPress())
        XCTAssertFalse(button.isEnabled)
        XCTAssertEqual(button.accessibilityLabel(), tr("notifications.component.collapseProvider", arguments: ["Anthropic"]))
        button.performClick(nil)
        XCTAssertTrue(provider.isExpanded)
    }

    func testProductionWindowAutorecalculatesKeyViewLoop() throws {
        let window = DashboardWindowController.makeUnpresentedWindow(initialSection: .general)
        defer { window.close() }
        XCTAssertTrue(window.autorecalculatesKeyViewLoop)

        let repositoryRoot = try TestRepositoryRoot.locate(from: #filePath)
        let windowSource = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardWindowController.swift"
            ),
            encoding: .utf8
        )
        XCTAssertTrue(windowSource.contains("autorecalculatesKeyViewLoop = true"))
        XCTAssertFalse(windowSource.contains("nextKeyView ="))
        XCTAssertFalse(windowSource.contains("func replacePage("))
    }

    func testReplacingPageRemovesOldControlsFromWindow() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-445-page-replace.db")
            )
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let composition = appDelegate.dashboardCompositionForTesting
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        window.layoutIfNeeded()
        window.displayIfNeeded()
        XCTAssertTrue(window.autorecalculatesKeyViewLoop)

        let generalPage = try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view)
        let generalSwitch = try XCTUnwrap(descendant(in: generalPage, as: NSSwitch.self))
        XCTAssertNotNil(generalSwitch.superview)
        XCTAssertTrue(generalSwitch.window === window)

        composition.showSection(.about)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        XCTAssertNil(generalPage.superview)
        XCTAssertNil(generalSwitch.window)
        let aboutPage = try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view)
        let githubButton = try XCTUnwrap(
            descendant(in: aboutPage, as: DashboardAboutActionButton.self) { $0.identifier?.rawValue == "about.githubLink" }
        )
        XCTAssertTrue(githubButton.window === window)
        XCTAssertEqual(githubButton.accessibilityRole(), .link)
        XCTAssertFalse(githubButton.accessibilityLabel()?.isEmpty ?? true)

        composition.showSection(.general)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let restoredGeneral = try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view)
        XCTAssertNotNil(descendant(in: restoredGeneral, as: NSSwitch.self))
        XCTAssertNil(aboutPage.superview)
        XCTAssertNil(githubButton.window)
    }

    func testSidebarSearchKeepsMountedControlsVisible() throws {
        let delegate = AppDelegate(repository: CCSwitchRepository(
            databaseURL: URL(fileURLWithPath: "/nonexistent/sidebar-search-focus.db")
        ))
        let composition = delegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        let page = composition.currentHostedPageContentForTesting()
        let silentSwitch = try XCTUnwrap(descendant(in: page, as: NSSwitch.self) {
            $0.identifier?.rawValue == AppPreferences.silentLaunchKey
        })
        composition.applySearchQueryForTesting(tr(.keyDashboardGeneralAndRefreshPagesLanguage))
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === page)
        XCTAssertTrue(silentSwitch.window === window)
        XCTAssertFalse(silentSwitch.isHiddenOrHasHiddenAncestor)
        XCTAssertFalse(composition.settingsSearchResultsForTesting.isEmpty)
        composition.applySearchQueryForTesting("")
        XCTAssertTrue(composition.currentHostedPageContentForTesting() === page)
        XCTAssertTrue(silentSwitch.window === window)
    }

    func testOpeningSearchResultResignsEditedFieldOnPreviousPage() throws {
        let delegate = AppDelegate(repository: CCSwitchRepository(
            databaseURL: URL(fileURLWithPath: "/nonexistent/sidebar-search-resign.db")
        ))
        let composition = delegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .menu))
        let page = composition.currentHostedPageContentForTesting()
        let field = try XCTUnwrap(descendant(in: page, as: NSTextField.self) {
            $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey && $0.isEditable
        })
        _ = window.makeFirstResponder(field)
        composition.applySearchQueryForTesting(tr(.keyDashboardGeneralAndRefreshPagesLanguage))
        let result = try XCTUnwrap(composition.settingsSearchResultsForTesting.first {
            $0.id == LocalizationKey.keyDashboardGeneralAndRefreshPagesLanguage.rawValue
        })
        composition.openSettingsSearchResultForTesting(result)
        XCTAssertEqual(composition.section, .general)
        XCTAssertNil(field.window)
        XCTAssertNil(field.currentEditor())
        XCTAssertFalse(window.firstResponder === field)
    }

    func testSearchQueryDoesNotResignSidebarSearchField() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-445-search-field.db")
            )
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let composition = appDelegate.dashboardCompositionForTesting
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let owner = try XCTUnwrap(window.toolbar?.delegate as? DashboardToolbarController)
        owner.beginSearch()
        let searchField = owner.searchField
        if window.makeFirstResponder(searchField) {
            composition.applySearchQueryForTesting(tr(.keyDashboardGeneralAndRefreshPagesLanguage))
            window.layoutIfNeeded()
            let first = window.firstResponder
            XCTAssertTrue(
                first === searchField
                    || (first as? NSTextView)?.delegate as AnyObject? === searchField,
                "typing a query must not resign the sidebar search field"
            )
        }
    }

    func testCommandFRevealsCollapsedSidebarAndEscapeResignsSearch() async throws {
        let harness = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardHostedPageViewController() },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
        defer { harness.teardown() }
        harness.open()
        let window = try XCTUnwrap(harness.window)
        let split = try XCTUnwrap(window.contentViewController as? DashboardSplitViewController)
        let sidebar = try XCTUnwrap(split.splitViewItems.first)
        let controller = harness.pageSession.toolbarController
        sidebar.isCollapsed = true
        XCTAssertTrue(sidebar.isCollapsed)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: .command,
            timestamp: 0,
            windowNumber: window.windowNumber,
            context: nil,
            characters: "f",
            charactersIgnoringModifiers: "f",
            isARepeat: false,
            keyCode: 3
        ))
        XCTAssertTrue(window.performKeyEquivalent(with: event))
        await drainMainQueue()
        XCTAssertFalse(sidebar.isCollapsed)
        let field = controller.searchField
        XCTAssertTrue(
            controller.hostsSearchResponder(window.firstResponder),
            "Cmd+F must move keyboard focus to sidebar search"
        )
        XCTAssertNotNil(field.currentEditor())
        controller.setQuery("Language")
        let editor = try XCTUnwrap(field.currentEditor() as? NSTextView)
        editor.setSelectedRange(NSRange(location: 2, length: 0))
        XCTAssertTrue(window.performKeyEquivalent(with: event))
        XCTAssertEqual(editor.selectedRange(), NSRange(location: 0, length: 8))
        XCTAssertTrue(controller.isSearchActive)
        window.cancelOperation(nil)
        await drainMainQueue()
        XCTAssertEqual(controller.searchQuery, "")
        XCTAssertFalse(controller.isSearchActive)
        XCTAssertFalse(controller.hostsSearchResponder(window.firstResponder))
        XCTAssertEqual(field.stringValue, "")
    }

    func testCommandFLeavesFocusInTheLogSearchField() throws {
        let app = AppDelegate(repository: CCSwitchRepository(
            databaseURL: URL(fileURLWithPath: "/nonexistent/dashboard-log-search-shortcut.db")
        ))
        let composition = app.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .advanced))
        let controller = try XCTUnwrap(window.toolbar?.delegate as? DashboardToolbarController)
        let logSearch = try XCTUnwrap(descendant(in: composition.currentHostedPageContentForTesting(), as: NSSearchField.self) {
            $0.placeholderString == tr(.keyDashboardLogsPageSearch)
        })
        // The fixture has no log entries. Exercise the field's editable state.
        logSearch.isEnabled = true
        XCTAssertTrue(window.makeFirstResponder(logSearch))
        let editor = try XCTUnwrap(logSearch.currentEditor())
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "f",
            charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3
        ))
        _ = window.performKeyEquivalent(with: event)
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertFalse(controller.hostsSearchResponder(window.firstResponder))
    }

    func testCommandFFromAnEditingThresholdFieldFocusesSidebarSearch() throws {
        let app = AppDelegate(repository: CCSwitchRepository(
            databaseURL: URL(fileURLWithPath: "/nonexistent/dashboard-threshold-search-shortcut.db")
        ))
        let composition = app.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .menu))
        let controller = try XCTUnwrap(window.toolbar?.delegate as? DashboardToolbarController)
        let field = try XCTUnwrap(descendant(in: composition.currentHostedPageContentForTesting(), as: NSTextField.self) {
            $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey && $0.isEditable
        })
        XCTAssertTrue(window.makeFirstResponder(field))
        let editor = try XCTUnwrap(field.currentEditor())
        XCTAssertTrue(window.firstResponder === editor)
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
            windowNumber: window.windowNumber, context: nil, characters: "f",
            charactersIgnoringModifiers: "f", isARepeat: false, keyCode: 3
        ))
        XCTAssertTrue(window.performKeyEquivalent(with: event))
        XCTAssertTrue(controller.hostsSearchResponder(window.firstResponder))
        XCTAssertNil(field.currentEditor())
    }

    func testSidebarGroupRowsAreNotSelectableAndArrowsSkipThem() throws {
        var pageShows = 0
        let controller = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in
                    pageShows += 1
                    return DashboardHostedPageViewController()
                },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let sourceList = try XCTUnwrap(controller.sourceListForTesting)
        let outline = sourceList.outlineView
        let appearance = try XCTUnwrap(sourceList.roots.first { $0.group == .appearance })
        XCTAssertFalse(sourceList.outlineView(outline, shouldSelectItem: appearance))
        let system = try XCTUnwrap(sourceList.roots.first { $0.group == .system })
        XCTAssertFalse(sourceList.outlineView(outline, shouldSelectItem: system))
        let generalNode = try XCTUnwrap(sourceList.node(for: .general))
        XCTAssertTrue(sourceList.outlineView(outline, shouldSelectItem: generalNode))

        XCTAssertTrue(window.makeFirstResponder(outline))
        sourceList.applySelection(.general)
        let afterGeneral = pageShows

        outline.moveDown(nil)
        XCTAssertEqual(sourceList.selectedSection(), .menuBar)
        XCTAssertEqual(controller.section, .menuBar)

        outline.moveDown(nil)
        XCTAssertEqual(sourceList.selectedSection(), .menu)
        XCTAssertEqual(controller.section, .menu)
        XCTAssertEqual(pageShows, afterGeneral + 2)
    }

    func testRebuildDropsOldPageControlsAndRebindsNewTitleUIElement() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-445-rebuild-loop.db")
            )
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let composition = appDelegate.dashboardCompositionForTesting
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let originalPage = try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view)
        let originalSwitch = try XCTUnwrap(
            descendant(in: originalPage, as: NSSwitch.self) {
                $0.identifier?.rawValue == AppPreferences.silentLaunchKey
            }
        )
        let originalTitle = originalSwitch.accessibilityTitleUIElement() as AnyObject?

        composition.rebuild()
        window.layoutIfNeeded()
        window.displayIfNeeded()

        XCTAssertNil(originalPage.superview)
        XCTAssertNil(originalSwitch.window)
        let restoredPage = try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view)
        let restoredSwitch = try XCTUnwrap(
            descendant(in: restoredPage, as: NSSwitch.self) {
                $0.identifier?.rawValue == AppPreferences.silentLaunchKey
            }
        )
        XCTAssertTrue(restoredSwitch.window === window)
        XCTAssertIdentical(
            restoredSwitch.accessibilityTitleUIElement() as AnyObject?,
            SettingsRowView.enclosing(restoredSwitch)?.titleLabel
        )
        XCTAssertFalse(
            (restoredSwitch.accessibilityTitleUIElement() as AnyObject?) === originalTitle
        )
        XCTAssertTrue(window.autorecalculatesKeyViewLoop)
    }

    func testSearchResignChecksUnreachableBeforeEndingEditing() throws {
        let body = try functionBody(
            named: "static func resignUnreachableFirstResponder",
            in: "Sources/UI/Dashboard/DashboardWindowController.swift",
            until: "private static func isPreservedNavigationSurface"
        )
        let unreachable = try XCTUnwrap(body.range(of: "isUnreachable("))
        let endEditing = try XCTUnwrap(body.range(of: "endEditing("))
        XCTAssertLessThan(
            unreachable.lowerBound,
            endEditing.lowerBound,
            "Search refresh must not end editing until the first responder is unreachable"
        )
    }

    func testMenuBarSnapshotRefreshDoesNotUnconditionallyRecalculateKeyViewLoop() throws {
        let refreshBody = try functionBody(
            named: "func refreshMenuBarPage(snapshot: Snapshot)",
            in: "Sources/UI/Dashboard/DashboardCompositionController.swift",
            until: "func refreshMenuPage()"
        )
        XCTAssertTrue(refreshBody.contains("dashboardPreferencePages.refreshMenuBar("))
        XCTAssertFalse(refreshBody.contains("applyMountedPageSearch("))
        XCTAssertFalse(
            refreshBody.contains("DashboardKeyViewLoop.invalidate"),
            "Menu Bar snapshot refresh must not recalc the key-view loop on every preview update"
        )

        let warningBody = try functionBody(
            named: "func updateWarnings(",
            in: "Sources/UI/Dashboard/Pages/Preferences/DashboardMenuBarPreviewSection.swift",
            until: "func updatePreviewSeparators()"
        )
        XCTAssertTrue(warningBody.contains("DashboardKeyViewLoop.invalidate"))
    }

    func testReapplyingSearchKeepsEditingAVisibleNumericField() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-445-visible-field.db")
            )
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let composition = appDelegate.dashboardCompositionForTesting
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .menu))
        window.layoutIfNeeded()
        window.displayIfNeeded()

        composition.applySearchQueryForTesting(tr(.keyDashboardMenuPageLowBalanceDisplayThreshold))
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let searchPage = composition.currentHostedPageContentForTesting()
        let field = try XCTUnwrap(
            descendant(in: searchPage, as: NSTextField.self) {
                $0.identifier?.rawValue == AppPreferences.balanceDisplayThresholdKey && $0.isEditable
            }
        )
        let row = try XCTUnwrap(SettingsRowView.enclosing(field))
        XCTAssertFalse(DashboardSearchVisibility.isCollapsedForSearchLayout(row))
        XCTAssertTrue(field.window === window)

        if window.makeFirstResponder(field) {
            XCTAssertTrue(
                window.firstResponder === field
                    || (window.firstResponder as? NSTextView)?.delegate as AnyObject? === field
            )
            DashboardKeyViewLoop.resignUnreachableFirstResponder(window)
            XCTAssertTrue(
                window.firstResponder === field
                    || (window.firstResponder as? NSTextView)?.delegate as AnyObject? === field,
                "a still-visible field must keep editing across Search refresh"
            )
            composition.refreshMountedPage(snapshot: .placeholder, refreshDate: nil, revision: 1)
            window.layoutIfNeeded()
            XCTAssertFalse(DashboardSearchVisibility.isCollapsedForSearchLayout(row))
            XCTAssertTrue(
                window.firstResponder === field
                    || (window.firstResponder as? NSTextView)?.delegate as AnyObject? === field,
                "quota snapshot refresh must not end editing on a visible Search match"
            )
        } else {
            composition.refreshMountedPage(snapshot: .placeholder, refreshDate: nil, revision: 1)
            window.layoutIfNeeded()
            XCTAssertFalse(DashboardSearchVisibility.isCollapsedForSearchLayout(row))
            XCTAssertTrue(field.window === window)
        }
    }

    private func functionBody(
        named marker: String,
        in relativePath: String,
        until terminator: String
    ) throws -> String {
        let repositoryRoot = try TestRepositoryRoot.locate(from: #filePath)
        let source = try String(
            contentsOf: repositoryRoot.appendingPathComponent(relativePath),
            encoding: .utf8
        )
        let start = try XCTUnwrap(source.range(of: marker))
        let rest = start.lowerBound..<source.endIndex
        let end = source.range(of: terminator, range: rest)?.lowerBound ?? source.endIndex
        return String(source[start.lowerBound..<end])
    }

    private func descendant<T: NSView>(
        in view: NSView,
        as type: T.Type,
        where predicate: (T) -> Bool = { _ in true }
    ) -> T? {
        if let match = view as? T, predicate(match) {
            return match
        }
        for child in view.subviews {
            if let match = descendant(in: child, as: type, where: predicate) {
                return match
            }
        }
        return nil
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
