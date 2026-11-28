import AppKit
import XCTest
@testable import BalanceBar

@MainActor
final class DashboardWindowControllerTests: XCTestCase {
    func testSidebarChromeSourceDoesNotInstallCustomGlassPanel() throws {
        let repositoryRoot = try TestRepositoryRoot.locate(from: #filePath)
        let windowSource = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardWindowController.swift"
            ),
            encoding: .utf8
        )
        let sourceListSource = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardSourceListController.swift"
            ),
            encoding: .utf8
        )
        let sessionSource = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardPageSession.swift"
            ),
            encoding: .utf8
        )
        let start = try XCTUnwrap(sourceListSource.range(of: "func makeSidebar(in window: NSWindow)"))
        let end = try XCTUnwrap(sourceListSource.range(of: "func applyViewportTopInset(in window: NSWindow)"))
        let makeSidebarSource = String(sourceListSource[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(
            makeSidebarSource.contains("layoutPolicy.viewportTopInset(titlebarHeight:")
        )
        XCTAssertFalse(makeSidebarSource.contains("NSGlassEffectView"))
        XCTAssertFalse(makeSidebarSource.contains("NSClassFromString"))
        XCTAssertFalse(makeSidebarSource.contains("makeDashboardGlassEffectView"))
        XCTAssertFalse(makeSidebarSource.contains("panelShadow"))
        XCTAssertFalse(makeSidebarSource.contains("NSVisualEffectView"))
        XCTAssertFalse(makeSidebarSource.contains("cornerRadius"))
        XCTAssertFalse(makeSidebarSource.contains("shadowOpacity"))
        XCTAssertFalse(makeSidebarSource.contains("material = .sidebar"))
        XCTAssertTrue(sessionSource.contains("DashboardSourceListController(layoutPolicy: sidebarScrollLayoutPolicy)"))
        XCTAssertTrue(sessionSource.contains("sourceList.makeSidebar(in: window)"))
        XCTAssertTrue(sessionSource.contains("var sidebarScrollLayoutPolicy = DashboardSidebarScrollLayoutPolicy.current"))
        XCTAssertTrue(sessionSource.contains("var platformCapabilities = DashboardPlatformCapabilities.current"))
        XCTAssertTrue(sessionSource.contains("accessoryHost.platformCapabilities = platformCapabilities"))
        XCTAssertTrue(sessionSource.contains("capabilities: platformCapabilities"))
        XCTAssertTrue(sessionSource.contains("accessoryHost.apply"))
        XCTAssertTrue(windowSource.contains("accessoryHost.attach"))
        XCTAssertTrue(windowSource.contains("attachedAccessoryHost?.detach"))
        XCTAssertTrue(windowSource.contains("usesNativeWindowSurface"))
        XCTAssertTrue(windowSource.contains("forCapabilities(platformCapabilities)"))
        XCTAssertFalse(windowSource.contains("if #available(macOS 26.0, *)"))
        XCTAssertFalse(windowSource.contains("majorVersion"))
        XCTAssertFalse(windowSource.contains("func makeSidebar("))
        XCTAssertFalse(windowSource.contains("func showSection("))
        XCTAssertFalse(windowSource.contains("func replacePage("))
        XCTAssertFalse(windowSource.contains("NSGlassEffectView"))
        XCTAssertFalse(windowSource.contains("DashboardSidebarChromeBaseline"))
        XCTAssertFalse(windowSource.contains("sourceListTopConstraint"))
        XCTAssertFalse(windowSource.contains("titlebarHeight + 14"))
        XCTAssertFalse(windowSource.contains("sidebarInteractiveViews"))
        XCTAssertFalse(windowSource.contains("windowDidEnterFullScreen"))
        XCTAssertFalse(windowSource.contains("windowWillExitFullScreen"))
        XCTAssertFalse(windowSource.contains("NSTitlebarAccessoryViewController"))
        XCTAssertFalse(windowSource.contains("NSSplitViewItemAccessoryViewController"))
        XCTAssertFalse(windowSource.contains("titlebarAccessoryViewControllers"))
        XCTAssertFalse(windowSource.contains("topAlignedAccessoryViewControllers"))
    }

    func testToolbarControllerUsesPublicSystemSidebarItems() throws {
        let repositoryRoot = try TestRepositoryRoot.locate(from: #filePath)
        let source = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardToolbarController.swift"
            ),
            encoding: .utf8
        )
        XCTAssertTrue(source.contains(".flexibleSpace"))
        XCTAssertTrue(source.contains(".toggleSidebar"))
        XCTAssertTrue(source.contains(".sidebarTrackingSeparator"))
        XCTAssertTrue(source.contains("NSSearchToolbarItem"))
        XCTAssertTrue(source.contains("beginSearchInteraction"))
        XCTAssertTrue(source.contains("endSearchInteraction"))
        XCTAssertTrue(source.contains("preferredWidthForSearchField"))
        XCTAssertTrue(source.contains("controlTextDidBeginEditing"))
        XCTAssertTrue(source.contains("isSearchEditing"))
        XCTAssertTrue(source.contains("cancelSearch"))
        XCTAssertFalse(source.contains("endSearchInteraction()\n        isSearchEditing = false"))
        XCTAssertFalse(source.contains("widthAnchor.constraint"))
        XCTAssertFalse(source.contains("collapsedSearchFieldWidth"))
        XCTAssertFalse(source.contains("isSearchExpanded"))
        XCTAssertFalse(source.contains("installSearchFieldWidthPreferences"))
        XCTAssertFalse(source.contains("searchFieldMaxWidthConstraint"))
        XCTAssertFalse(source.contains("collapseAfterEditing"))
        XCTAssertFalse(source.contains("handleCollapsedSearchClick"))
        XCTAssertFalse(source.contains("sendEvent"))
        XCTAssertFalse(source.contains("makeFirstResponder(searchItem.searchField)"))
        XCTAssertFalse(source.contains("accessibilityDisplayShouldReduceMotion"))
        XCTAssertFalse(source.contains("shouldFlushSearchLayout"))
        XCTAssertFalse(source.contains("NSAnimationContext"))
        XCTAssertFalse(source.contains("CAMediaTimingFunction"))
        XCTAssertTrue(source.contains("allowsUserCustomization = false"))
        XCTAssertTrue(source.contains("autosavesConfiguration = false"))
        XCTAssertFalse(source.contains("toolbarNavigationalItemIdentifiers"))
        XCTAssertTrue(source.contains("isNavigational = true"))
        XCTAssertFalse(source.contains("item.isHidden"))
        XCTAssertFalse(source.contains("sidebarCollapseObservation"))
        XCTAssertFalse(source.contains("toolbarWillAddItem"))
        XCTAssertFalse(source.contains("bezelStyle = .circular"))
        XCTAssertFalse(source.contains("DashboardSearchSlotView"))
        XCTAssertFalse(source.contains("setValue("))
        XCTAssertFalse(source.contains("forKey:"))
        XCTAssertFalse(source.contains("NSClassFromString"))
        XCTAssertFalse(source.contains("NSGlassEffectView"))
        XCTAssertFalse(source.contains("NSView("))
        XCTAssertFalse(source.contains("NSTitlebarAccessoryViewController"))
        XCTAssertFalse(source.contains("NSSplitViewItemAccessoryViewController"))
        XCTAssertFalse(source.contains("NSScrollPocket"))
    }

    func testWindowEnablesNativeZoomAndStaysResizable() throws {
        let controller = DashboardShellTestHarness(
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
        defer { controller.teardown() }

        controller.open()
        let window = try XCTUnwrap(controller.window)
        XCTAssertTrue(window.standardWindowButton(.zoomButton)?.isEnabled ?? false)
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertFalse(window.styleMask.contains(.fullScreen))
    }

    func testGeneralNavigationShowsAndHidesUpdateBadgeWithUpdateState() throws {
        let controller = DashboardShellTestHarness(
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
        defer { controller.teardown() }

        _ = NSApplication.shared
        controller.setShowsUpdateAvailableBadge(true)
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let sourceList = try XCTUnwrap(controller.sourceListForTesting)
        let generalRow = try XCTUnwrap(sourceList.row(for: .general))
        let cell = try XCTUnwrap(
            sourceList.outlineView.view(atColumn: 0, row: generalRow, makeIfNecessary: true)
                as? DashboardSourceListCellView
        )
        cell.layoutSubtreeIfNeeded()
        XCTAssertFalse(cell.updateBadgeView.isHidden)
        let titleLabel = try XCTUnwrap(cell.textField)
        XCTAssertGreaterThan(cell.updateBadgeView.frame.minX, titleLabel.frame.maxX)
        XCTAssertLessThanOrEqual(cell.updateBadgeView.frame.maxX, cell.bounds.maxX)

        controller.setShowsUpdateAvailableBadge(false)
        XCTAssertTrue(cell.updateBadgeView.isHidden)

        controller.setShowsUpdateAvailableBadge(true)
        controller.rebuild()
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let rebuilt = try XCTUnwrap(controller.sourceListForTesting)
        let rebuiltRow = try XCTUnwrap(rebuilt.row(for: .general))
        let rebuiltCell = try XCTUnwrap(
            rebuilt.outlineView.view(atColumn: 0, row: rebuiltRow, makeIfNecessary: true)
                as? DashboardSourceListCellView
        )
        XCTAssertFalse(rebuiltCell.updateBadgeView.isHidden)
        XCTAssertTrue(rebuilt.outlineView !== sourceList.outlineView)
    }

    func testMenuBarSettingsFittingWidthFollowsLocalization() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        var fittingWidths: [AppLanguage: CGFloat] = [:]
        for language in [
            AppLanguage.simplifiedChinese,
            .english,
            .traditionalChineseTaiwan,
            .traditionalChineseHongKong,
            .japanese
        ] {
            AppLanguage.selected = language
            let appDelegate = AppDelegate(
                repository: CCSwitchRepository(
                    databaseURL: URL(fileURLWithPath: "/nonexistent/issue-165-\(language.rawValue).db")
                )
            )
            defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }

            let window = try XCTUnwrap(
                appDelegate.dashboardCompositionForTesting.makeWindowForTesting(showing: .menuBar)
            )
            window.setContentSize(NSSize(width: 800, height: 540))
            window.layoutIfNeeded()
            window.displayIfNeeded()
            let page = try XCTUnwrap(
                appDelegate.dashboardCompositionForTesting.pageContainerForTesting.currentPage?.view
            )
            XCTAssertTrue(
                page === appDelegate.dashboardCompositionForTesting.contentHost.subviews.first
            )
            fittingWidths[language] = page.fittingSize.width
        }

        let simplifiedChineseFittingWidth = try XCTUnwrap(fittingWidths[.simplifiedChinese])
        let englishFittingWidth = try XCTUnwrap(fittingWidths[.english])
        let japaneseFittingWidth = try XCTUnwrap(fittingWidths[.japanese])
        XCTAssertGreaterThan(
            englishFittingWidth,
            simplifiedChineseFittingWidth + 1,
            "English should retain enough fitting width for its localized copy"
        )
        XCTAssertGreaterThan(
            japaneseFittingWidth,
            simplifiedChineseFittingWidth + 1,
            "Japanese should retain enough fitting width for its localized copy"
        )
    }

    func testOpenRestoresInitialSectionAndScrollThenAFreshOpenStaysOnGeneral() throws {
        func textFields(in view: NSView) -> [NSTextField] {
            view.subviews.flatMap { child -> [NSTextField] in
                ([child].compactMap { $0 as? NSTextField }) + textFields(in: child)
            }
        }
        func makeTallPage() -> NSView {
            let filler = NSView()
            filler.translatesAutoresizingMaskIntoConstraints = false
            filler.heightAnchor.constraint(equalToConstant: 1800).isActive = true
            let fpsField = NSTextField()
            fpsField.translatesAutoresizingMaskIntoConstraints = false
            fpsField.identifier = NSUserInterfaceItemIdentifier(
                DashboardMenuBarPage.animationFrameRateIdentifier
            )
            fpsField.isEditable = true
            fpsField.isSelectable = true
            fpsField.stringValue = "30"
            fpsField.widthAnchor.constraint(equalToConstant: 44).isActive = true
            return DashboardSettingsComponents.makeSettingsPageContent([
                DashboardSettingsComponents.makeSettingsSection("Tall", rows: [filler, fpsField])
            ])
        }

        let restoring = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardScrollablePageViewController(wrapping: makeTallPage()) },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
        defer {
            restoring.teardown()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        restoring.open(initialSection: .menuBar, scrollOffsetY: 160)
        let window = try XCTUnwrap(restoring.window)
        window.setContentSize(NSSize(width: 880, height: 620))
        window.layoutIfNeeded()
        window.contentView?.layoutSubtreeIfNeeded()
        restoring.contentHost.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        restoring.restorePageScrollOffsetY(160)

        XCTAssertEqual(restoring.section, .menuBar)
        XCTAssertEqual(restoring.pageScrollOffsetY(), 160, accuracy: 2)
        let fpsField = try XCTUnwrap(
            textFields(in: restoring.contentHost).first {
                $0.identifier?.rawValue == DashboardMenuBarPage.animationFrameRateIdentifier
            }
        )
        XCTAssertTrue(fpsField.isEditable)
        XCTAssertNil(
            fpsField.currentEditor(),
            "restore-open must not leave the FPS field selected"
        )
        XCTAssertFalse(
            window.firstResponder === fpsField,
            "restore-open must not make the FPS field first responder"
        )
        if window.makeFirstResponder(fpsField) {
            restoring.restorePageScrollOffsetY(160)
            XCTAssertNil(fpsField.currentEditor())
            XCTAssertFalse(window.firstResponder === fpsField)
        }
        XCTAssertTrue(fpsField.isEditable)

        let fresh = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardScrollablePageViewController(wrapping: makeTallPage()) },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
        defer {
            fresh.teardown()
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        fresh.open()
        XCTAssertEqual(fresh.section, .general)
    }

    func testRepeatedStartAndOpenKeepOneObserverMonitorAndWindow() {
        var shownPageCount = 0
        let choices = [
            ProviderChoice(id: "current", name: "Current", isCurrent: true),
            ProviderChoice(id: "other", name: "Other", isCurrent: false)
        ]
        let controller = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardHostedPageViewController() },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { choices },
                prepareForPageReplacement: {},
                didShowPage: { shownPageCount += 1 },
                didClose: {},
                didResize: {}
            )
        )

        controller.start()
        controller.start()
        controller.open()
        let firstWindow = controller.window
        controller.open()
        firstWindow?.close()
        controller.open()

        XCTAssertNotNil(firstWindow)
        XCTAssertTrue(controller.window === firstWindow)
        XCTAssertEqual(controller.windowCreationCount, 1)
        XCTAssertEqual(controller.appearanceObserverInstallCount, 1)
        XCTAssertEqual(controller.mouseMonitorInstallCount, 1)
        XCTAssertEqual(shownPageCount, 1)

        controller.teardown()
        controller.teardown()
    }

    func testNavigationAndProviderSelectionSurviveShellRebuild() {
        let choices = [
            ProviderChoice(id: "current", name: "Current", isCurrent: true),
            ProviderChoice(id: "other", name: "Other", isCurrent: false)
        ]
        var preparedPageCount = 0
        let controller = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardHostedPageViewController() },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { choices },
                prepareForPageReplacement: { preparedPageCount += 1 },
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )

        controller.open()
        controller.showSection(.menu)
        XCTAssertEqual(controller.section, .menu)
        XCTAssertNil(controller.selectedProviderID)

        controller.showProvider("other")
        XCTAssertEqual(controller.selectedProviderID, "other")
        controller.rebuild()

        XCTAssertEqual(controller.selectedProviderID, "other")
        XCTAssertEqual(controller.section, .menu)
        XCTAssertNil(controller.sourceListForTesting?.selectedSection())
        XCTAssertEqual(controller.sourceListForTesting?.outlineView.selectedRow, -1)
        XCTAssertGreaterThanOrEqual(preparedPageCount, 3)
        XCTAssertEqual(controller.windowCreationCount, 1)
        XCTAssertEqual(controller.mouseMonitorInstallCount, 1)

        controller.teardown()
    }

    func testTeardownIsIdempotentAndStopsWindowDelegateOwnership() {
        var closeCount = 0
        let controller = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardHostedPageViewController() },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: { closeCount += 1 },
                didResize: {}
            )
        )

        controller.open()
        controller.teardown()
        controller.teardown()

        XCTAssertNil(controller.window)
        XCTAssertEqual(closeCount, 0)
    }

    func testReplacePageSourceUsesChildControllerContainment() throws {
        let repositoryRoot = try TestRepositoryRoot.locate(from: #filePath)
        let source = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardPageSession.swift"
            ),
            encoding: .utf8
        )
        let start = try XCTUnwrap(
            source.range(of: "private func replacePage(")
        )
        let end = try XCTUnwrap(source.range(of: "private func detachPageContainerFromParent()"))
        let replacePageSource = String(source[start.lowerBound..<end.lowerBound])
        XCTAssertTrue(replacePageSource.contains("pageContainer.replacePage"))
        XCTAssertFalse(replacePageSource.contains("contentHost.subviews.forEach"))
        XCTAssertFalse(replacePageSource.contains("removeFromSuperview()"))
        XCTAssertFalse(replacePageSource.contains("addSubview"))
    }

    func testSectionAndProviderNavigationOwnsOneChildController() throws {
        let choices = [
            ProviderChoice(id: "current", name: "Current", isCurrent: true)
        ]
        let controller = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { section in
                    let page = DashboardHostedPageViewController()
                    page.view.identifier = NSUserInterfaceItemIdentifier("section-\(section.rawValue)")
                    return page
                },
                makeProviderPage: { choice in
                    let page = DashboardHostedPageViewController()
                    page.view.identifier = NSUserInterfaceItemIdentifier("provider-\(choice.id)")
                    return page
                },
                providerChoices: { choices },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
        defer { controller.teardown() }

        controller.open()
        let window = try XCTUnwrap(controller.window)
        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController
        )
        let container = controller.pageContainerForTesting
        XCTAssertTrue(splitController.contentController === container)

        let generalPage = try XCTUnwrap(container.currentPage)
        XCTAssertTrue(generalPage.parent === container)
        XCTAssertEqual(container.children.count, 1)
        XCTAssertTrue(container.children.first === generalPage)
        XCTAssertTrue(generalPage.view === container.view.subviews.first)
        XCTAssertEqual(generalPage.view.identifier?.rawValue, "section-\(DashboardSection.general.rawValue)")

        controller.showSection(.menu)
        let menuPage = try XCTUnwrap(container.currentPage)
        XCTAssertFalse(menuPage === generalPage)
        XCTAssertNil(generalPage.parent)
        XCTAssertNil(generalPage.view.superview)
        XCTAssertTrue(menuPage.parent === container)
        XCTAssertEqual(container.children.count, 1)
        XCTAssertTrue(container.children.first === menuPage)
        XCTAssertEqual(menuPage.view.identifier?.rawValue, "section-\(DashboardSection.menu.rawValue)")

        controller.showProvider("current")
        let providerPage = try XCTUnwrap(container.currentPage)
        XCTAssertNil(menuPage.parent)
        XCTAssertNil(menuPage.view.superview)
        XCTAssertTrue(providerPage.parent === container)
        XCTAssertEqual(container.children.count, 1)
        XCTAssertEqual(providerPage.view.identifier?.rawValue, "provider-current")

        controller.teardown()
        XCTAssertNil(container.currentPage)
        XCTAssertTrue(container.children.isEmpty)
        XCTAssertNil(providerPage.parent)
        XCTAssertNil(providerPage.view.superview)
    }
}

@MainActor
final class DashboardNativeUIBaselineTests: XCTestCase {
    func testProductionWindowSurfaceBeforeTestHostParking() {
        let window = DashboardWindowController.makeUnpresentedWindow(initialSection: .general)
        defer { window.close() }

        XCTAssertFalse(window.isVisible)
        XCTAssertTrue(window.hasShadow)
        assertWindowSurface(window, matches: .current)
    }

    func testInjectedLegacyCapabilitiesSelectCompatibilityWindowSurface() {
        let window = DashboardWindowController.makeUnpresentedWindow(
            initialSection: .general,
            capabilities: .legacyCompatibility
        )
        defer { window.close() }
        assertWindowSurface(window, matches: .legacyCompatibility)
    }

    func testInjectedNativeCapabilitiesSelectSystemWindowSurface() {
        let window = DashboardWindowController.makeUnpresentedWindow(
            initialSection: .general,
            capabilities: .nativeAppKitOwnership
        )
        defer { window.close() }
        assertWindowSurface(window, matches: .nativeAppKitOwnership)
    }

    func testInjectedLegacyCapabilitiesInstallCompatibilityFillWithoutClaimingOldRuntimeGeometry() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.applyPlatformCapabilities(.legacyCompatibility)
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()

        // Opacity and shadow are rewritten by the XCTest host after parking.
        // Production surface is locked on `makeUnpresentedWindow`.
        XCTAssertTrue(window.titlebarAppearsTransparent)
        XCTAssertEqual(window.backgroundColor, .clear)
        XCTAssertEqual(
            window.titlebarSeparatorStyle,
            DashboardPageScrollLayoutPolicy.titlebarClearance.windowTitlebarSeparatorStyle
        )
        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController
        )
        XCTAssertEqual(splitController.platformCapabilities, .legacyCompatibility)
        let legacyBackdrop = try XCTUnwrap(splitController.legacyBackdrop)
        let surface = try XCTUnwrap(splitController.legacyContentSurface)
        XCTAssertEqual(legacyBackdrop.material, .underWindowBackground)
        XCTAssertEqual(legacyBackdrop.blendingMode, .behindWindow)
        XCTAssertFalse(surface.isHidden)
        if #available(macOS 26.0, *) {
            XCTAssertFalse(
                splitController.contentSplitViewItem?.automaticallyAdjustsSafeAreaInsets ?? true
            )
        }
    }

    func testInjectedNativeCapabilitiesOmitLegacyFill() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.applyPlatformCapabilities(.nativeAppKitOwnership)
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()

        // Opacity and shadow are rewritten by the XCTest host after parking.
        // Production surface is locked on `makeUnpresentedWindow`.
        XCTAssertFalse(window.titlebarAppearsTransparent)
        XCTAssertEqual(window.backgroundColor, .windowBackgroundColor)
        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController
        )
        XCTAssertNil(splitController.legacyBackdrop)
        XCTAssertNil(splitController.legacyContentSurface)
        XCTAssertEqual(
            window.titlebarSeparatorStyle,
            DashboardPageScrollLayoutPolicy.systemScrollEdge.windowTitlebarSeparatorStyle
        )
    }

    func testWindowChromeMatchesCurrentNativeBaseline() throws {
        let controller = makeController()
        defer { controller.teardown() }

        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()

        let contentView = try XCTUnwrap(window.contentView)
        XCTAssertEqual(contentView.bounds.width, 880, accuracy: 1)
        XCTAssertEqual(contentView.bounds.height, 620, accuracy: 1)
        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController
        )
        XCTAssertTrue(window.contentViewController is NSSplitViewController)
        XCTAssertEqual(splitController.splitViewItems.count, 2)
        let sidebarItem = splitController.splitViewItems[0]
        let contentItem = splitController.splitViewItems[1]
        XCTAssertTrue(sidebarItem.viewController === splitController.sidebarController)
        XCTAssertTrue(contentItem.viewController === splitController.contentController)
        XCTAssertTrue(splitController.contentController is DashboardPageContainerViewController)
        XCTAssertTrue(splitController.contentController === controller.pageContainerForTesting)
        if #available(macOS 26.0, *) {
            XCTAssertTrue(contentItem.automaticallyAdjustsSafeAreaInsets)
            XCTAssertFalse(sidebarItem.automaticallyAdjustsSafeAreaInsets)
        }
        XCTAssertEqual(sidebarItem.behavior, .sidebar)
        XCTAssertNotEqual(contentItem.behavior, .sidebar)
        XCTAssertTrue(splitController.splitView.isVertical)
        XCTAssertEqual(splitController.splitView.dividerStyle, .thin)
        XCTAssertTrue(sidebarItem.canCollapse)
        XCTAssertFalse(sidebarItem.canCollapseFromWindowResize)
        XCTAssertTrue(sidebarItem.allowsFullHeightLayout)
        XCTAssertGreaterThanOrEqual(
            sidebarItem.minimumThickness,
            DashboardSplitViewController.minimumSidebarThickness
        )
        XCTAssertLessThan(
            sidebarItem.minimumThickness,
            DashboardSplitViewController.preferredSidebarThickness
        )
        XCTAssertEqual(
            sidebarItem.maximumThickness,
            DashboardSplitViewController.maximumSidebarThickness,
            accuracy: 0.001
        )
        XCTAssertGreaterThan(
            sidebarItem.maximumThickness,
            DashboardSplitViewController.preferredSidebarThickness
        )
        XCTAssertFalse(
            abs(sidebarItem.minimumThickness - 216) < 0.001
                && abs(sidebarItem.maximumThickness - 216) < 0.001,
            "Sidebar thickness must not remain locked at min=max=216"
        )
        XCTAssertGreaterThan(sidebarItem.holdingPriority.rawValue, contentItem.holdingPriority.rawValue)
        XCTAssertLessThan(sidebarItem.holdingPriority.rawValue, 900)
        XCTAssertEqual(contentItem.holdingPriority, .defaultLow)
        XCTAssertEqual(sidebarItem.viewController.view.frame.width, 216, accuracy: 1)
        XCTAssertGreaterThan(contentItem.viewController.view.frame.width, 0)
        XCTAssertTrue(sidebarItem.viewController.view.isDescendant(of: splitController.splitView))
        XCTAssertTrue(contentItem.viewController.view.isDescendant(of: splitController.splitView))
        XCTAssertGreaterThan(
            splitController.splitView.dividerThickness,
            0,
            "A 0pt divider makes AppKit propose a window-wide hit rect; use native split-view geometry"
        )
        XCTAssertTrue(
            splitController.splitView(
                splitController.splitView,
                additionalEffectiveRectOfDividerAt: 0
            ).isEmpty,
            "Do not add a custom extra divider hit rect"
        )

        let backdrop = try XCTUnwrap(splitController.view as? DashboardContentRootView)
        XCTAssertTrue(contentView === backdrop)
        XCTAssertFalse(backdrop is NSVisualEffectView)
        XCTAssertEqual(backdrop.layer?.cornerRadius ?? 0, 0)
        XCTAssertFalse(backdrop.layer?.masksToBounds ?? false)
        if #available(macOS 26.0, *) {
            XCTAssertNil(splitController.legacyBackdrop)
            XCTAssertNil(splitController.legacyContentSurface)
            XCTAssertNil(backdrop.layer?.backgroundColor)
            XCTAssertEqual(contentView.subviews, [splitController.splitView])
        } else {
            let legacyBackdrop = try XCTUnwrap(splitController.legacyBackdrop)
            let surface = try XCTUnwrap(splitController.legacyContentSurface)
            XCTAssertEqual(legacyBackdrop.material, .underWindowBackground)
            XCTAssertEqual(legacyBackdrop.blendingMode, .behindWindow)
            XCTAssertEqual(legacyBackdrop.state, .active)
            XCTAssertFalse(surface.isHidden)
            XCTAssertEqual(contentView.subviews, [legacyBackdrop, surface, splitController.splitView])
            XCTAssertEqual(
                surface.layer?.backgroundColor?.alpha ?? -1,
                dashboardUsesDarkAppearance ? 0.20 : 0.82,
                accuracy: 0.01
            )
        }
        XCTAssertTrue(splitController.view.subviews.contains(splitController.splitView))
        XCTAssertFalse(
            sidebarItem.viewController.view.constraints.contains {
                $0.firstAttribute == .width && $0.constant == 216
            },
            "Sidebar width must come from NSSplitViewItem thickness, not a leftover widthAnchor"
        )
        XCTAssertEqual(window.minSize.width, 800, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(window.minSize.height, 540)
        XCTAssertEqual(
            window.minSize.height,
            560,
            accuracy: 1,
            "Unified toolbar currently raises the coded 540pt frame minimum to 560pt"
        )
        XCTAssertTrue(window.styleMask.contains(.titled))
        XCTAssertTrue(window.styleMask.contains(.closable))
        XCTAssertTrue(window.styleMask.contains(.miniaturizable))
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
        XCTAssertFalse(window.styleMask.contains(.fullScreen))
        XCTAssertEqual(window.titleVisibility, .hidden)
        if #available(macOS 26.0, *) {
            XCTAssertFalse(
                window.titlebarAppearsTransparent,
                "Tahoe scroll-edge composition needs an opaque titlebar"
            )
        } else {
            XCTAssertTrue(window.titlebarAppearsTransparent)
        }
        let policy = DashboardPageScrollLayoutPolicy.current
        XCTAssertEqual(window.titlebarSeparatorStyle, policy.windowTitlebarSeparatorStyle)
        XCTAssertEqual(sidebarItem.titlebarSeparatorStyle, policy.sidebarTitlebarSeparatorStyle)
        XCTAssertEqual(
            try XCTUnwrap(splitController.contentSplitViewItem).titlebarSeparatorStyle,
            policy.contentTitlebarSeparatorStyle
        )
        XCTAssertEqual(window.toolbarStyle, .unified)
        try assertNativeDashboardToolbar(window)
        XCTAssertNil(window.appearance)
        XCTAssertFalse(window.isMovableByWindowBackground)

        let closeButton = try XCTUnwrap(window.standardWindowButton(.closeButton))
        let miniaturizeButton = try XCTUnwrap(window.standardWindowButton(.miniaturizeButton))
        let zoomButton = try XCTUnwrap(window.standardWindowButton(.zoomButton))
        XCTAssertFalse(closeButton.isHidden)
        XCTAssertFalse(miniaturizeButton.isHidden)
        XCTAssertFalse(zoomButton.isHidden)
        XCTAssertTrue(closeButton.isEnabled)
        XCTAssertTrue(miniaturizeButton.isEnabled)
        XCTAssertTrue(zoomButton.isEnabled)
        XCTAssertLessThan(closeButton.frame.minX, miniaturizeButton.frame.minX)
        XCTAssertLessThan(miniaturizeButton.frame.minX, zoomButton.frame.minX)

        XCTAssertEqual(try XCTUnwrap(sidebarWidth(in: window)), 216, accuracy: 1)
        XCTAssertTrue(contentView is DashboardContentRootView)
        XCTAssertFalse(contentView.mouseDownCanMoveWindow)
        assertSidebarHostsSourceListWithoutCustomMaterialWrapper(in: window)
    }

    func testSidebarUsesSplitItemChromeInsteadOfCustomGlassOrVisualEffectWrapper() throws {
        let controller = makeController()
        defer { controller.teardown() }

        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        assertSidebarHostsSourceListWithoutCustomMaterialWrapper(in: window)
        let sourceList = try XCTUnwrap(controller.sourceListForTesting)
        XCTAssertEqual(sourceList.outlineView.style, .sourceList)
        XCTAssertEqual(sourceList.selectedSection(), .general)
        XCTAssertEqual(sourceList.outlineView.backgroundColor, .clear)
        XCTAssertFalse(sourceList.scrollView.drawsBackground)
    }

    func testLegacyContentSurfaceTintFollowsBaselineAppearances() throws {
        let previousAppearance = NSApp.appearance
        defer { NSApp.appearance = previousAppearance }

        let controller = makeController()
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)

        let cases: [NSAppearance.Name] = [.aqua, .darkAqua]
        for name in cases {
            let appearance = NSAppearance(named: name)
            NSApp.appearance = appearance
            window.appearance = appearance
            controller.rebuild()
            window.layoutIfNeeded()

            let splitController = try XCTUnwrap(
                window.contentViewController as? DashboardSplitViewController
            )
            let backdrop = try XCTUnwrap(splitController.view as? DashboardContentRootView)
            XCTAssertFalse(backdrop is NSVisualEffectView)
            XCTAssertEqual(backdrop.layer?.cornerRadius ?? 0, 0)
            if #available(macOS 26.0, *) {
                XCTAssertNil(splitController.legacyBackdrop)
                XCTAssertNil(splitController.legacyContentSurface)
                XCTAssertEqual(splitController.view.subviews, [splitController.splitView])
            } else {
                let expectedAlpha: CGFloat = name == .darkAqua ? 0.20 : 0.82
                let legacyBackdrop = try XCTUnwrap(splitController.legacyBackdrop)
                let surface = try XCTUnwrap(splitController.legacyContentSurface)
                XCTAssertEqual(legacyBackdrop.material, .underWindowBackground)
                XCTAssertEqual(legacyBackdrop.blendingMode, .behindWindow)
                XCTAssertFalse(surface.isHidden)
                XCTAssertEqual(
                    surface.layer?.backgroundColor?.alpha ?? -1,
                    expectedAlpha,
                    accuracy: 0.01,
                    "Legacy content surface alpha mismatch for \(name.rawValue)"
                )
            }
            XCTAssertEqual(try XCTUnwrap(sidebarWidth(in: window)), 216, accuracy: 1)
            XCTAssertTrue(splitController.splitViewItems[0].canCollapse)
            XCTAssertEqual(
                try XCTUnwrap(sidebarWidth(in: window)),
                DashboardSplitViewController.preferredSidebarThickness,
                accuracy: 1
            )
        }
    }

    func testSidebarSplitItemUsesNativeSizingInsteadOfLockedThickness() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()

        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController
        )
        let sidebarItem = splitController.splitViewItems[0]
        let contentItem = splitController.splitViewItems[1]
        XCTAssertEqual(sidebarItem.behavior, .sidebar)
        XCTAssertNotEqual(contentItem.behavior, .sidebar)
        XCTAssertTrue(splitController.splitView.isVertical)
        XCTAssertEqual(splitController.splitView.dividerStyle, .thin)
        XCTAssertFalse(contentItem.canCollapse)
        XCTAssertFalse(
            hasFixedWidthConstraint(in: sidebarItem.viewController.view, constant: 216),
            "Sidebar width must come from NSSplitViewItem thickness, not a leftover widthAnchor"
        )
        XCTAssertGreaterThan(
            sidebarItem.holdingPriority.rawValue,
            contentItem.holdingPriority.rawValue
        )
        XCTAssertEqual(contentItem.holdingPriority, .defaultLow)

        let originalWidth = try XCTUnwrap(sidebarWidth(in: window))
        let requestedThickness = originalWidth + 24
        splitController.splitView.setPosition(requestedThickness, ofDividerAt: 0)
        window.layoutIfNeeded()
        let resizedWidth = try XCTUnwrap(sidebarWidth(in: window))
        XCTAssertGreaterThan(
            abs(resizedWidth - originalWidth),
            1,
            "Native divider positioning must be able to change sidebar thickness (was \(originalWidth), requested \(requestedThickness), got \(resizedWidth))"
        )
        XCTAssertGreaterThanOrEqual(resizedWidth, sidebarItem.minimumThickness - 1)
        XCTAssertLessThanOrEqual(resizedWidth, sidebarItem.maximumThickness + 1)
        assertSplitPanesDoNotOverlap(in: window)

        let splitView = splitController.splitView
        let sidebarInSplit = sidebarItem.viewController.view.convert(
            sidebarItem.viewController.view.bounds,
            to: splitView
        )
        let additional = splitController.splitView(splitView, additionalEffectiveRectOfDividerAt: 0)
        XCTAssertTrue(additional.isEmpty)
        XCTAssertGreaterThan(splitView.dividerThickness, 0)
        XCTAssertLessThan(
            sidebarInSplit.maxX + 20,
            splitView.bounds.maxX - 40,
            "Divider geometry must stay at the sidebar/content boundary, not the window trailing edge"
        )

        let originalContentSize = window.contentRect(forFrameRect: window.frame).size
        window.setContentSize(NSSize(width: 1100, height: originalContentSize.height))
        window.layoutIfNeeded()
        XCTAssertEqual(
            try XCTUnwrap(sidebarWidth(in: window)),
            resizedWidth,
            accuracy: 2,
            "Window resize should keep the user-adjusted sidebar width"
        )
        XCTAssertGreaterThan(contentItem.viewController.view.frame.width, 0)
        assertSplitPanesDoNotOverlap(in: window)
    }

    func testSidebarAndContentFramesStayValidAcrossWindowSizes() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)
        let originalHeight = window.contentRect(forFrameRect: window.frame).height

        for width in [800, 880, 1100, 800, 1100, 880] as [CGFloat] {
            window.setContentSize(NSSize(width: width, height: originalHeight))
            window.layoutIfNeeded()
            window.displayIfNeeded()
            XCTAssertEqual(window.contentView?.bounds.width ?? -1, width, accuracy: 1)
            XCTAssertEqual(
                try XCTUnwrap(sidebarWidth(in: window)),
                DashboardSplitViewController.preferredSidebarThickness,
                accuracy: 2,
                "Default sidebar width should hold near 216pt at content width \(width)"
            )
            assertSplitPanesDoNotOverlap(in: window)
        }
    }

    func testSidebarNativeCollapsePreservesNavigationAndSelection() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()

        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController
        )
        let sidebarItem = splitController.splitViewItems[0]
        XCTAssertTrue(splitController.splitView.isVertical)
        XCTAssertTrue(sidebarItem.canCollapse)
        XCTAssertFalse(sidebarItem.isCollapsed)

        controller.showSection(.menuBar)
        window.layoutIfNeeded()
        let sourceList = try XCTUnwrap(controller.sourceListForTesting)
        let outline = sourceList.outlineView
        XCTAssertEqual(sourceList.selectedSection(), .menuBar)

        sidebarItem.isCollapsed = true
        window.layoutIfNeeded()
        XCTAssertTrue(sidebarItem.isCollapsed)
        XCTAssertEqual(controller.section, .menuBar)
        XCTAssertTrue(
            controller.sourceListForTesting === sourceList,
            "Collapse must not rebuild sidebar navigation controls"
        )
        XCTAssertTrue(controller.sourceListForTesting?.outlineView === outline)
        XCTAssertEqual(sourceList.selectedSection(), .menuBar)

        splitController.toggleSidebar(nil)
        window.layoutIfNeeded()
        XCTAssertFalse(
            sidebarItem.isCollapsed,
            "NSSplitViewController.toggleSidebar(_:) must expand a collapsed sidebar"
        )
        XCTAssertEqual(controller.section, .menuBar)
        XCTAssertTrue(controller.sourceListForTesting === sourceList)
        XCTAssertEqual(sourceList.selectedSection(), .menuBar)

        sidebarItem.isCollapsed = true
        window.layoutIfNeeded()
        sidebarItem.isCollapsed = false
        window.layoutIfNeeded()
        XCTAssertFalse(sidebarItem.isCollapsed)
        XCTAssertEqual(controller.section, .menuBar)
        XCTAssertTrue(controller.sourceListForTesting === sourceList)
        XCTAssertEqual(sourceList.selectedSection(), .menuBar)
        assertSidebarSelection(in: window, selected: .menuBar)
        XCTAssertGreaterThanOrEqual(
            try XCTUnwrap(sidebarWidth(in: window)),
            sidebarItem.minimumThickness - 1
        )
        assertSplitPanesDoNotOverlap(in: window)
    }

    func testSidebarSourceListUsesPolicyOwnedScrollEdgeLayout() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: 880, height: 620))
        try assertSidebarScrollLayoutFollowsPolicy(in: controller, policy: .current)

        window.setContentSize(NSSize(width: 800, height: 560))
        try assertSidebarScrollLayoutFollowsPolicy(in: controller, policy: .current)

        window.setContentSize(NSSize(width: 1100, height: 760))
        try assertSidebarScrollLayoutFollowsPolicy(in: controller, policy: .current)

        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController
        )
        let sidebarItem = splitController.splitViewItems[0]
        splitController.splitView.setPosition(sidebarItem.minimumThickness, ofDividerAt: 0)
        try assertSidebarScrollLayoutFollowsPolicy(in: controller, policy: .current)
        splitController.splitView.setPosition(sidebarItem.maximumThickness, ofDividerAt: 0)
        try assertSidebarScrollLayoutFollowsPolicy(in: controller, policy: .current)

        sidebarItem.isCollapsed = true
        try assertSidebarScrollLayoutFollowsPolicy(in: controller, policy: .current)
        splitController.toggleSidebar(nil)
        try assertSidebarScrollLayoutFollowsPolicy(in: controller, policy: .current)
        XCTAssertFalse(sidebarItem.isCollapsed)

        controller.rebuild()
        try assertSidebarScrollLayoutFollowsPolicy(in: controller, policy: .current)
        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
    }

    func testSidebarSourceListTitlebarClearanceKeepsFirstRowOutOfTitlebar() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.sidebarScrollLayoutPolicy = .titlebarClearance
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.setContentSize(NSSize(width: 880, height: 620))
        try assertSidebarScrollLayoutFollowsPolicy(
            in: controller,
            policy: .titlebarClearance
        )
        XCTAssertEqual(
            controller.sourceListForTesting?.layoutPolicy,
            .titlebarClearance
        )
    }

    func testNativeToolbarUsesSystemSidebarItemsWithoutCustomFillers() throws {
        let controller = makeController()
        defer { controller.teardown() }

        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try assertNativeDashboardToolbar(window)

        controller.showSection(.menuBar)
        window.layoutIfNeeded()
        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController
        )
        let sidebarItem = splitController.splitViewItems[0]
        XCTAssertFalse(sidebarItem.isCollapsed)
        XCTAssertEqual(controller.sourceListForTesting?.selectedSection(), .menuBar)

        XCTAssertNotNil(
            window.toolbar?.items.first { $0.itemIdentifier == .toggleSidebar }
        )

        splitController.toggleSidebar(nil)
        window.layoutIfNeeded()
        XCTAssertTrue(sidebarItem.isCollapsed)
        XCTAssertEqual(controller.section, .menuBar)
        XCTAssertEqual(controller.sourceListForTesting?.selectedSection(), .menuBar)

        splitController.toggleSidebar(nil)
        window.layoutIfNeeded()
        XCTAssertFalse(sidebarItem.isCollapsed)
        XCTAssertEqual(controller.sourceListForTesting?.selectedSection(), .menuBar)
        try assertNativeDashboardToolbar(window)

        controller.rebuild()
        window.layoutIfNeeded()
        window.displayIfNeeded()
        try assertNativeDashboardToolbar(window)
        XCTAssertTrue(window.contentViewController is DashboardSplitViewController)
        XCTAssertTrue(
            window.toolbar?.delegate is DashboardToolbarController,
            "rebuild must keep DashboardToolbarController as the single toolbar owner"
        )
    }

    func testSidebarSelectionAndProviderClearingMatchCurrentNativeBaseline() throws {
        let choices = [
            ProviderChoice(id: "current", name: "Current", isCurrent: true),
            ProviderChoice(id: "other", name: "Other", isCurrent: false)
        ]
        let controller = makeController(providerChoices: choices)
        defer { controller.teardown() }

        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()

        XCTAssertEqual(controller.section, .general)
        XCTAssertNil(controller.selectedProviderID)
        assertSidebarSelection(in: window, selected: .general)

        for section in DashboardSection.allCases {
            controller.showSection(section)
            XCTAssertEqual(controller.section, section)
            XCTAssertNil(controller.selectedProviderID)
            XCTAssertEqual(window.title, section.title)
            assertSidebarSelection(in: window, selected: section)
        }

        controller.showProvider("other")
        XCTAssertEqual(controller.selectedProviderID, "other")
        XCTAssertEqual(window.title, "Other")
        assertSidebarSelection(in: window, selected: nil)
    }

    func testRefreshIsAGeneralCardRatherThanASidebarDestination() throws {
        XCTAssertEqual(
            DashboardSection.allCases,
            [.general, .menuBar, .menu, .advanced, .about]
        )
        XCTAssertNil(DashboardSection(rawValue: 5))

        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-383-refresh-card.db")
            )
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let window = try XCTUnwrap(
            appDelegate.dashboardCompositionForTesting.makeWindowForTesting(showing: .general)
        )
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let labels = textFields(in: try XCTUnwrap(window.contentView)).map(\.stringValue)
        XCTAssertTrue(labels.contains(tr(.keyDashboardGeneralAndRefreshPagesRefresh)))
        XCTAssertFalse(labels.contains(tr(.keyDashboardGeneralAndRefreshPagesRefreshSettings)))
        let outline = try XCTUnwrap(sourceListOutline(in: window))
        let sections = sidebarSections(in: outline)
        XCTAssertEqual(sections, DashboardSection.allCases)
        XCTAssertFalse(sections.contains { $0.rawValue == 5 })
        XCTAssertFalse(
            (0..<outline.numberOfRows).contains { row in
                guard let node = outline.item(atRow: row) as? DashboardSidebarNode else { return false }
                return node.title == tr(.keyDashboardGeneralAndRefreshPagesRefresh)
                    || node.title == tr(.keyDashboardGeneralAndRefreshPagesRefreshSettings)
            }
        )
    }

    func testAboutContentDoesNotLimitWindowResizing() throws {
        let app = AppDelegate(repository: CCSwitchRepository(
            databaseURL: URL(fileURLWithPath: "/nonexistent/issue-743-resize.db")
        ))
        let composition = app.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .about))
        let content = try XCTUnwrap(window.contentView)
        let dragWidth = content.widthAnchor.constraint(equalToConstant: 1600)
        dragWidth.priority = .dragThatCanResizeWindow
        dragWidth.isActive = true
        window.layoutIfNeeded()
        XCTAssertEqual(content.bounds.width, 1600, accuracy: 1)
        dragWidth.isActive = false
        for width: CGFloat in [800, 1100, 1500] {
            window.setContentSize(NSSize(width: width, height: 640))
            func cardFrame(for section: DashboardSection) throws -> NSRect {
                composition.showSection(section)
                window.layoutIfNeeded()
                let page = composition.currentHostedPageContentForTesting()
                let card = try XCTUnwrap(firstDescendant(of: page, as: SettingsSectionCardView.self))
                XCTAssertEqual(content.bounds.width, width, accuracy: 0.5)
                return card.convert(card.bounds, to: nil)
            }
            let general = try cardFrame(for: .general)
            let about = try cardFrame(for: .about)
            XCTAssertEqual(about.minX, general.minX, accuracy: 0.5)
            XCTAssertEqual(about.maxX, general.maxX, accuracy: 0.5)
        }
    }

    func testRepresentativePagesKeepCurrentScrollHostsAndAboutFocusContract() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-383-pages.db")
            )
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let window = try XCTUnwrap(
            appDelegate.dashboardCompositionForTesting.makeWindowForTesting(showing: .general)
        )

        for section in [DashboardSection.general, .menuBar, .menu, .advanced] {
            appDelegate.dashboardCompositionForTesting.showSection(section)
            window.layoutIfNeeded()
            window.displayIfNeeded()
            let page = try XCTUnwrap(
                appDelegate.dashboardCompositionForTesting.pageContainerForTesting.currentPage?.view
            )
            XCTAssertTrue(
                page === appDelegate.dashboardCompositionForTesting.contentHost.subviews.first
            )
            let scrollView = try XCTUnwrap(
                firstDescendant(of: page, as: NSScrollView.self),
                "Missing settings scroll view for \(section)"
            )
            XCTAssertTrue(scrollView.hasVerticalScroller)
            XCTAssertFalse(scrollView.hasHorizontalScroller)
            XCTAssertEqual(scrollView.verticalScrollElasticity, .none)
            let policy = DashboardPageScrollLayoutPolicy.current
            XCTAssertEqual(
                scrollView.automaticallyAdjustsContentInsets,
                policy.automaticallyAdjustsContentInsets
            )
            let viewportFrameInPage = scrollView.convert(scrollView.bounds, to: page)
            XCTAssertEqual(
                viewportFrameInPage.minY - page.bounds.minY,
                policy.viewportTopInset,
                accuracy: 1
            )
            let titlebarHeight = window.frame.height - window.contentLayoutRect.height
            if policy.automaticallyAdjustsContentInsets {
                XCTAssertEqual(scrollView.contentInsets.top, titlebarHeight, accuracy: 1)
            } else {
                XCTAssertEqual(scrollView.contentInsets.top, 0, accuracy: 0.001)
            }
        }

        appDelegate.dashboardCompositionForTesting.showSection(.about)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let aboutPage = try XCTUnwrap(
            appDelegate.dashboardCompositionForTesting.pageContainerForTesting.currentPage?.view
        )
        XCTAssertNotNil(firstDescendant(of: aboutPage, as: NSScrollView.self))
        let githubButton = try XCTUnwrap(
            descendants(of: aboutPage, as: DashboardAboutActionButton.self).first { $0.identifier?.rawValue == "about.githubLink" }
        )
        XCTAssertEqual(githubButton.focusRingType, .default)
        XCTAssertEqual(githubButton.accessibilityRole(), .link)

        let choices = [
            ProviderChoice(id: "current", name: "Current", isCurrent: true)
        ]
        let providerController = makeController(providerChoices: choices)
        defer { providerController.teardown() }
        providerController.open()
        providerController.showProvider("current")
        let providerWindow = try XCTUnwrap(providerController.window)
        providerWindow.layoutIfNeeded()
        let providerPage = try XCTUnwrap(providerController.pageContainerForTesting.currentPage?.view)
        XCTAssertNotNil(firstDescendant(of: providerPage, as: NSScrollView.self))
        XCTAssertEqual(providerWindow.title, "Current")
        assertSidebarSelection(in: providerWindow, selected: nil)
    }

    func testReplacedPagesKeepAccessibilityDescendants() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-388-page-containment.db")
            )
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let composition = appDelegate.dashboardCompositionForTesting
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .general))
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let generalPage = try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view)
        XCTAssertTrue(generalPage.superview === composition.pageContainerForTesting.view)
        let generalSwitch = try XCTUnwrap(firstDescendant(of: generalPage, as: NSSwitch.self))
        XCTAssertNotNil(generalSwitch.accessibilityRole())

        composition.showSection(.about)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let aboutPage = try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view)
        XCTAssertFalse(aboutPage === generalPage)
        XCTAssertNil(generalPage.superview)
        let githubButton = try XCTUnwrap(
            descendants(of: aboutPage, as: DashboardAboutActionButton.self).first { $0.identifier?.rawValue == "about.githubLink" }
        )
        XCTAssertEqual(githubButton.accessibilityRole(), .link)

        composition.showSection(.general)
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let restoredGeneral = try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view)
        XCTAssertNotNil(firstDescendant(of: restoredGeneral, as: NSSwitch.self))
        XCTAssertEqual(
            composition.pageContainerForTesting.children.count,
            1
        )
        XCTAssertTrue(
            composition.pageContainerForTesting.currentPage?.parent
                === composition.pageContainerForTesting
        )
    }

    private func makeController(
        providerChoices: [ProviderChoice] = []
    ) -> DashboardShellTestHarness {
        DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardHostedPageViewController() },
                makeProviderPage: { _ in
                    DashboardScrollablePageViewController(
                        wrapping: DashboardSettingsComponents.makeSettingsPageContent([
                            DashboardSettingsComponents.makeSettingsSection(
                                "Usage",
                                rows: [DashboardSettingsComponents.makeSettingsRow("Remaining")]
                            )
                        ])
                    )
                },
                providerChoices: { providerChoices },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
    }

    private func assertWindowSurface(
        _ window: NSWindow,
        matches capabilities: DashboardPlatformCapabilities,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertTrue(window.hasShadow, file: file, line: line)
        if capabilities.usesNativeWindowSurface {
            XCTAssertTrue(window.isOpaque, file: file, line: line)
            XCTAssertEqual(window.backgroundColor, .windowBackgroundColor, file: file, line: line)
            XCTAssertFalse(window.titlebarAppearsTransparent, file: file, line: line)
        } else {
            XCTAssertFalse(window.isOpaque, file: file, line: line)
            XCTAssertEqual(window.backgroundColor, .clear, file: file, line: line)
            XCTAssertTrue(window.titlebarAppearsTransparent, file: file, line: line)
        }
    }

    private func assertNativeDashboardToolbar(
        _ window: NSWindow,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let toolbar = try XCTUnwrap(window.toolbar, file: file, line: line)
        XCTAssertFalse(toolbar.items.isEmpty, "Dashboard toolbar must not be an empty unified placeholder", file: file, line: line)
        XCTAssertEqual(toolbar.identifier, (toolbar.delegate as? DashboardToolbarController)?.sessionIdentifier, file: file, line: line)
        XCTAssertTrue(
            "\(toolbar.identifier)".hasPrefix("\(DashboardToolbarController.identifier)"),
            file: file,
            line: line
        )
        XCTAssertEqual(toolbar.displayMode, .iconOnly, file: file, line: line)
        XCTAssertFalse(toolbar.allowsUserCustomization, file: file, line: line)
        XCTAssertFalse(toolbar.autosavesConfiguration, file: file, line: line)
        XCTAssertTrue(toolbar.delegate is DashboardToolbarController, file: file, line: line)
        XCTAssertEqual(
            DashboardToolbarController.defaultItemIdentifiers,
            [
                .flexibleSpace,
                .toggleSidebar,
                .sidebarTrackingSeparator,
                DashboardToolbarController.navigationItemIdentifier,
                .flexibleSpace,
                DashboardToolbarController.refreshItemIdentifier,
                DashboardToolbarController.searchItemIdentifier
            ],
            file: file,
            line: line
        )
        XCTAssertEqual(
            DashboardToolbarController.defaultItemIdentifiers,
            toolbar.items.map(\.itemIdentifier),
            file: file,
            line: line
        )

        let identifiers = toolbar.items.map(\.itemIdentifier)
        XCTAssertEqual(
            identifiers,
            [
                .flexibleSpace,
                .toggleSidebar,
                .sidebarTrackingSeparator,
                DashboardToolbarController.navigationItemIdentifier,
                .flexibleSpace,
                DashboardToolbarController.refreshItemIdentifier,
                DashboardToolbarController.searchItemIdentifier
            ],
            "System flexible spaces should preserve the sidebar layout and push content-pane search to the trailing edge",
            file: file,
            line: line
        )
        let customIdentifiers = identifiers.filter {
            $0 != .flexibleSpace
                && $0 != .toggleSidebar
                && $0 != .sidebarTrackingSeparator
                && $0 != DashboardToolbarController.navigationItemIdentifier
                && $0 != DashboardToolbarController.refreshItemIdentifier
                && $0 != DashboardToolbarController.searchItemIdentifier
        }
        XCTAssertTrue(
            customIdentifiers.isEmpty,
            "Do not add unrelated or spacer toolbar items: \(customIdentifiers)",
            file: file,
            line: line
        )
        let navigationItem = try XCTUnwrap(
            toolbar.items.first { $0.itemIdentifier == DashboardToolbarController.navigationItemIdentifier },
            file: file,
            line: line
        )
        let navigationControl = try XCTUnwrap(navigationItem.view as? NSSegmentedControl, file: file, line: line)
        XCTAssertTrue(navigationItem.isNavigational, file: file, line: line)
        XCTAssertFalse(navigationItem.autovalidates, file: file, line: line)
        XCTAssertEqual(navigationControl.segmentCount, 2, file: file, line: line)
        XCTAssertNotNil(navigationControl.image(forSegment: 0), file: file, line: line)
        XCTAssertNotNil(navigationControl.image(forSegment: 1), file: file, line: line)
        XCTAssertTrue(
            toolbar.items.contains { $0.itemIdentifier == .sidebarTrackingSeparator && $0 is NSTrackingSeparatorToolbarItem },
            "Tracking separator must be NSTrackingSeparatorToolbarItem, not a fake NSView spacer",
            file: file,
            line: line
        )
        XCTAssertNotNil(
            toolbar.items.first { $0.itemIdentifier == .toggleSidebar },
            file: file,
            line: line
        )
        let refreshItems = toolbar.items.filter {
            $0.itemIdentifier == DashboardToolbarController.refreshItemIdentifier
        }
        XCTAssertEqual(refreshItems.count, 1, file: file, line: line)
        let refreshItem = try XCTUnwrap(refreshItems.first, file: file, line: line)
        let refreshLabel = tr(.keyDashboardGeneralAndRefreshPagesRefreshNow)
        XCTAssertEqual(refreshItem.label, refreshLabel, file: file, line: line)
        XCTAssertEqual(refreshItem.toolTip, refreshLabel, file: file, line: line)
        XCTAssertEqual(refreshItem.image?.accessibilityDescription, refreshLabel, file: file, line: line)
        XCTAssertEqual(refreshItem.action, #selector(DashboardToolbarController.manualRefresh(_:)), file: file, line: line)
        let searchItem = try XCTUnwrap(
            toolbar.items.last as? NSSearchToolbarItem,
            file: file,
            line: line
        )
        XCTAssertEqual(
            searchItem.itemIdentifier,
            DashboardToolbarController.searchItemIdentifier,
            file: file,
            line: line
        )
        let owner = try XCTUnwrap(toolbar.delegate as? DashboardToolbarController)
        window.layoutIfNeeded()
        XCTAssertEqual(
            searchItem.preferredWidthForSearchField,
            DashboardToolbarController.expandedSearchFieldWidth,
            file: file,
            line: line
        )
        XCTAssertEqual(searchItem.toolTip, tr(.keyDashboardSearchPlaceholder), file: file, line: line)
        if owner.isSearchActive {
            XCTAssertFalse(searchItem.searchField.isHidden, file: file, line: line)
        }
    }

    private func sidebarWidth(in window: NSWindow) -> CGFloat? {
        guard let splitController = window.contentViewController as? DashboardSplitViewController,
              let sidebarItem = splitController.splitViewItems.first
        else { return nil }
        return sidebarItem.viewController.view.frame.width
    }

    private func hasFixedWidthConstraint(in view: NSView, constant: CGFloat) -> Bool {
        if view is NSScrollView || view is NSOutlineView {
            return false
        }
        if view.constraints.contains(where: { constraint in
            constraint.firstAttribute == .width
                && constraint.secondItem == nil
                && constraint.relation == .equal
                && abs(constraint.constant - constant) < 0.001
                && constraint.priority == .required
        }) {
            return true
        }
        return view.subviews.contains { hasFixedWidthConstraint(in: $0, constant: constant) }
    }

    private func assertSplitPanesDoNotOverlap(
        in window: NSWindow,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let splitController = window.contentViewController as? DashboardSplitViewController,
              splitController.splitViewItems.count == 2
        else {
            XCTFail("Missing split view panes", file: file, line: line)
            return
        }
        let sidebar = splitController.splitViewItems[0].viewController.view
        let content = splitController.splitViewItems[1].viewController.view
        XCTAssertGreaterThan(content.frame.width, 0, file: file, line: line)
        if splitController.splitViewItems[0].isCollapsed {
            return
        }
        XCTAssertGreaterThan(sidebar.frame.width, 0, file: file, line: line)
        let sidebarInSplit = sidebar.convert(sidebar.bounds, to: splitController.splitView)
        let contentInSplit = content.convert(content.bounds, to: splitController.splitView)
        let framesOverlap = sidebarInSplit.insetBy(dx: 0.5, dy: 0.5)
            .intersects(contentInSplit.insetBy(dx: 0.5, dy: 0.5))
        if framesOverlap {
            if #available(macOS 26.0, *),
               splitController.splitViewItems[1].automaticallyAdjustsSafeAreaInsets {
                let safeFrameInSplit = content.convert(
                    content.safeAreaRect,
                    to: splitController.splitView
                )
                XCTAssertFalse(
                    sidebarInSplit.insetBy(dx: 0.5, dy: 0.5)
                        .intersects(safeFrameInSplit.insetBy(dx: 0.5, dy: 0.5)),
                    "Content safe area overlaps the floating sidebar: \(sidebarInSplit) vs \(safeFrameInSplit)",
                    file: file,
                    line: line
                )
                return
            }
            XCTFail(
                "Sidebar and content frames overlap: \(sidebarInSplit) vs \(contentInSplit)",
                file: file,
                line: line
            )
            return
        }
    }

    private func sourceListOutline(in window: NSWindow) -> NSOutlineView? {
        guard let contentView = window.contentView else { return nil }
        return firstDescendant(of: contentView, as: NSOutlineView.self)
    }

    private func sidebarSections(in outline: NSOutlineView) -> [DashboardSection] {
        (0..<outline.numberOfRows).compactMap { row in
            (outline.item(atRow: row) as? DashboardSidebarNode)?.section
        }
    }

    private func assertSidebarSelection(
        in window: NSWindow,
        selected: DashboardSection?,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let outline = sourceListOutline(in: window) else {
            XCTFail("Dashboard sidebar is missing NSOutlineView", file: file, line: line)
            return
        }
        XCTAssertEqual(outline.style, .sourceList, file: file, line: line)
        XCTAssertEqual(sidebarSections(in: outline), DashboardSection.allCases, file: file, line: line)

        var foundSelected: DashboardSection?
        for row in 0..<outline.numberOfRows {
            guard let node = outline.item(atRow: row) as? DashboardSidebarNode else {
                XCTFail("Unexpected outline item at row \(row)", file: file, line: line)
                return
            }
            if node.isGroup {
                XCTAssertFalse(
                    outline.isRowSelected(row),
                    "Group \(node.title) must not be selected",
                    file: file,
                    line: line
                )
                continue
            }
            guard let section = node.section else { continue }
            let shouldSelect = section == selected
            XCTAssertEqual(
                outline.isRowSelected(row),
                shouldSelect,
                "Sidebar \(section) selection mismatch",
                file: file,
                line: line
            )
            if shouldSelect {
                foundSelected = section
            }
        }
        XCTAssertEqual(foundSelected, selected, file: file, line: line)
        if selected == nil {
            XCTAssertEqual(outline.selectedRow, -1, file: file, line: line)
            XCTAssertTrue(outline.selectedRowIndexes.isEmpty, file: file, line: line)
        }
    }

    private func textFields(in view: NSView) -> [NSTextField] {
        var matches: [NSTextField] = []
        if let field = view as? NSTextField {
            matches.append(field)
        }
        for child in view.subviews {
            matches.append(contentsOf: textFields(in: child))
        }
        return matches
    }

    private func firstDescendant<T: NSView>(of view: NSView, as type: T.Type) -> T? {
        for child in view.subviews {
            if let match = child as? T {
                return match
            }
            if let match = firstDescendant(of: child, as: type) {
                return match
            }
        }
        return nil
    }

    private func firstDescendant(of view: NSView, kindOf classType: AnyClass) -> NSView? {
        for child in view.subviews {
            if child.isKind(of: classType) {
                return child
            }
            if let match = firstDescendant(of: child, kindOf: classType) {
                return match
            }
        }
        return nil
    }

    private func descendants<T: NSView>(of view: NSView, as type: T.Type) -> [T] {
        var matches: [T] = []
        for child in view.subviews {
            if let match = child as? T {
                matches.append(match)
            }
            matches.append(contentsOf: descendants(of: child, as: type))
        }
        return matches
    }

    private func hasCustomRoundedPanelShadow(_ view: NSView) -> Bool {
        if let layer = view.layer,
           abs(layer.cornerRadius - 22) < 0.001,
           layer.shadowOpacity > 0 {
            return true
        }
        return view.subviews.contains { hasCustomRoundedPanelShadow($0) }
    }

    private func assertSidebarHostsSourceListWithoutCustomMaterialWrapper(
        in window: NSWindow,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard let splitController = window.contentViewController as? DashboardSplitViewController,
              let sidebarItem = splitController.splitViewItems.first
        else {
            XCTFail("Missing sidebar split item", file: file, line: line)
            return
        }
        XCTAssertEqual(sidebarItem.behavior, .sidebar, file: file, line: line)
        XCTAssertTrue(sidebarItem.allowsFullHeightLayout, file: file, line: line)

        let sidebarView = sidebarItem.viewController.view
        XCTAssertFalse(
            sidebarView is NSVisualEffectView,
            "Sidebar root must not be an app-drawn visual-effect wrapper",
            file: file,
            line: line
        )
        if let glassViewClass = NSClassFromString("NSGlassEffectView") {
            XCTAssertFalse(
                sidebarView.isKind(of: glassViewClass),
                "Sidebar root must not be NSGlassEffectView",
                file: file,
                line: line
            )
            XCTAssertNil(
                firstDescendant(of: sidebarView, kindOf: glassViewClass),
                "Sidebar path must not host NSGlassEffectView",
                file: file,
                line: line
            )
        }
        XCTAssertTrue(
            descendants(of: sidebarView, as: NSVisualEffectView.self)
                .filter { $0.material == .sidebar }
                .isEmpty,
            "Do not replace the deleted glass panel with NSVisualEffectView(.sidebar)",
            file: file,
            line: line
        )
        XCTAssertFalse(
            hasCustomRoundedPanelShadow(sidebarView),
            "Sidebar chrome must not keep a rounded panelShadow wrapper",
            file: file,
            line: line
        )
        let outline = firstDescendant(of: sidebarView, as: DashboardSourceListOutlineView.self)
        XCTAssertNotNil(outline, "Sidebar must still host the #386 source-list", file: file, line: line)
        XCTAssertEqual(outline?.style, .sourceList, file: file, line: line)
    }

    private func assertSidebarScrollLayoutFollowsPolicy(
        in controller: DashboardShellTestHarness,
        policy: DashboardSidebarScrollLayoutPolicy,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let window = try XCTUnwrap(controller.window, file: file, line: line)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController,
            file: file,
            line: line
        )
        let sidebarItem = splitController.splitViewItems[0]
        XCTAssertEqual(sidebarItem.behavior, .sidebar, file: file, line: line)
        XCTAssertTrue(sidebarItem.allowsFullHeightLayout, file: file, line: line)
        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView), file: file, line: line)

        let sourceList = try XCTUnwrap(controller.sourceListForTesting, file: file, line: line)
        XCTAssertEqual(sourceList.layoutPolicy, policy, file: file, line: line)
        XCTAssertEqual(sourceList.outlineView.style, .sourceList, file: file, line: line)
        let scrollView = sourceList.scrollView
        XCTAssertEqual(
            scrollView.automaticallyAdjustsContentInsets,
            policy.automaticallyAdjustsContentInsets,
            file: file,
            line: line
        )

        if controller.platformCapabilities.usesNativeWindowSurface {
            XCTAssertFalse(window.titlebarAppearsTransparent, file: file, line: line)
        } else {
            XCTAssertTrue(window.titlebarAppearsTransparent, file: file, line: line)
        }
        if controller.platformCapabilities.adjustsAdjacentContentSafeArea {
            if #available(macOS 26.0, *) {
                XCTAssertFalse(sidebarItem.automaticallyAdjustsSafeAreaInsets, file: file, line: line)
                XCTAssertTrue(
                    try XCTUnwrap(splitController.contentSplitViewItem).automaticallyAdjustsSafeAreaInsets,
                    file: file,
                    line: line
                )
            }
        }

        let sidebar = sidebarItem.viewController.view
        guard sidebar.frame.width > 1, sidebar.frame.height > 1, !sidebarItem.isCollapsed else { return }

        let viewportInSidebar = scrollView.convert(scrollView.bounds, to: sidebar)
        let viewportGap = sidebar.bounds.maxY - viewportInSidebar.maxY
        let titlebarHeight = window.frame.height - window.contentLayoutRect.height
        let titlebarClearance = titlebarHeight
            + DashboardSidebarScrollLayoutPolicy.preTahoeExtraClearance

        if policy.automaticallyAdjustsContentInsets {
            XCTAssertEqual(viewportGap, 0, accuracy: 1, file: file, line: line)
            XCTAssertGreaterThan(scrollView.contentInsets.top, 0, file: file, line: line)
            XCTAssertNotEqual(
                viewportGap,
                titlebarClearance,
                accuracy: 1,
                file: file,
                line: line
            )
        } else {
            XCTAssertFalse(scrollView.automaticallyAdjustsContentInsets, file: file, line: line)
            XCTAssertEqual(scrollView.contentInsets.top, 0, accuracy: 0.001, file: file, line: line)
            XCTAssertEqual(scrollView.scrollerInsets.top, 0, accuracy: 0.001, file: file, line: line)
            XCTAssertEqual(viewportGap, titlebarClearance, accuracy: 1, file: file, line: line)
        }
        let outline = sourceList.outlineView
        XCTAssertGreaterThan(outline.numberOfRows, 0, file: file, line: line)
        let firstRow = outline.convert(outline.rect(ofRow: 0), to: nil)
        XCTAssertGreaterThan(firstRow.height, 0, file: file, line: line)
        if let closeButton = window.standardWindowButton(.closeButton) {
            let closeFrame = closeButton.convert(closeButton.bounds, to: nil)
            XCTAssertFalse(
                firstRow.intersects(closeFrame),
                "First source-list row must not sit under the traffic lights",
                file: file,
                line: line
            )
        }
        if !policy.automaticallyAdjustsContentInsets {
            XCTAssertLessThanOrEqual(
                firstRow.maxY,
                window.contentLayoutRect.maxY + 1,
                "Old-OS first source-list row must stay out of the transparent titlebar",
                file: file,
                line: line
            )
        }
    }
}

@MainActor
final class DashboardSourceListContractTests: XCTestCase {
    func testNativeSourceListOwnsSelectionAndOmitsParallelButtonState() throws {
        var pageShows = 0
        let controller = makeController(didShowPage: { pageShows += 1 })
        defer { controller.teardown() }

        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let sourceList = try XCTUnwrap(controller.sourceListForTesting)
        let outline = sourceList.outlineView
        XCTAssertTrue(outline.isDescendant(of: try XCTUnwrap(window.contentView)))
        XCTAssertEqual(outline.style, .sourceList)
        XCTAssertTrue(outline.acceptsFirstResponder)
        XCTAssertTrue(outline.canBecomeKeyView)
        XCTAssertEqual(sourceList.selectedSection(), .general)
        XCTAssertEqual(controller.section, .general)

        let sidebar = try XCTUnwrap(
            (window.contentViewController as? DashboardSplitViewController)?
                .splitViewItems.first?.viewController.view
        )
        XCTAssertTrue(
            buttons(in: sidebar).filter { DashboardSection(rawValue: $0.tag) != nil }.isEmpty
        )

        let afterOpen = pageShows
        for section in DashboardSection.allCases {
            let row = try XCTUnwrap(sourceList.row(for: section))
            outline.selectRowIndexes(IndexSet(integer: row), byExtendingSelection: false)
            XCTAssertEqual(controller.section, section)
            XCTAssertEqual(window.title, section.title)
            XCTAssertEqual(sourceList.selectedSection(), section)
            XCTAssertNil(controller.selectedProviderID)
        }
        XCTAssertEqual(pageShows, afterOpen + DashboardSection.allCases.count - 1)

        controller.showSection(.about)
        XCTAssertEqual(sourceList.selectedSection(), .about)
        XCTAssertEqual(pageShows, afterOpen + DashboardSection.allCases.count)
    }

    func testProviderPageClearsNativeSelectionWithoutAddingProviderRows() throws {
        let choices = [
            ProviderChoice(id: "current", name: "Current", isCurrent: true),
            ProviderChoice(id: "other", name: "Other", isCurrent: false)
        ]
        let controller = makeController(providerChoices: choices)
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()

        let sourceList = try XCTUnwrap(controller.sourceListForTesting)
        XCTAssertEqual(
            (0..<sourceList.outlineView.numberOfRows).compactMap { row in
                (sourceList.outlineView.item(atRow: row) as? DashboardSidebarNode)?.section
            },
            DashboardSection.allCases
        )
        controller.showProvider("other")
        XCTAssertNil(sourceList.selectedSection())
        XCTAssertEqual(sourceList.outlineView.selectedRow, -1)
        XCTAssertEqual(window.title, "Other")
        XCTAssertFalse(
            (0..<sourceList.outlineView.numberOfRows).contains { row in
                (sourceList.outlineView.item(atRow: row) as? DashboardSidebarNode)?.title == "Other"
            }
        )
    }

    func testMouseClickOnGroupHeaderDoesNotChangeSelectionOrNavigate() throws {
        var pageShows = 0
        let controller = makeController(didShowPage: { pageShows += 1 })
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let sourceList = try XCTUnwrap(controller.sourceListForTesting)
        let outline = sourceList.outlineView
        let appearance = try XCTUnwrap(sourceList.roots.first { $0.group == .appearance })
        let system = try XCTUnwrap(sourceList.roots.first { $0.group == .system })
        XCTAssertTrue(sourceList.outlineView(outline, isGroupItem: appearance))
        XCTAssertFalse(sourceList.outlineView(outline, shouldSelectItem: appearance))
        XCTAssertFalse(sourceList.outlineView(outline, shouldSelectItem: system))
        XCTAssertTrue(
            sourceList.outlineView(outline, shouldSelectItem: try XCTUnwrap(sourceList.node(for: .general)))
        )

        let appearanceRow = outline.row(forItem: appearance)
        let systemRow = outline.row(forItem: system)
        let generalRow = try XCTUnwrap(sourceList.row(for: .general))
        XCTAssertGreaterThanOrEqual(appearanceRow, 0)
        XCTAssertGreaterThan(try XCTUnwrap(sourceList.row(for: .menuBar)), appearanceRow)
        XCTAssertGreaterThan(outline.rect(ofRow: appearanceRow).width, 0)
        XCTAssertGreaterThan(outline.rect(ofRow: appearanceRow).height, 0)
        XCTAssertGreaterThan(outline.rect(ofRow: systemRow).width, 0)

        sourceList.applySelection(.general)
        let afterGeneral = pageShows
        XCTAssertEqual(
            sourceList.outlineView(outline, selectionIndexesForProposedSelection: IndexSet(integer: appearanceRow)),
            IndexSet(integer: generalRow)
        )
        XCTAssertEqual(
            sourceList.outlineView(outline, selectionIndexesForProposedSelection: IndexSet(integer: systemRow)),
            IndexSet(integer: generalRow)
        )
        XCTAssertEqual(
            sourceList.outlineView(outline, selectionIndexesForProposedSelection: IndexSet()),
            IndexSet(integer: generalRow)
        )

        clickTrailingBlank(of: appearanceRow, in: outline)
        XCTAssertEqual(sourceList.selectedSection(), .general)
        XCTAssertEqual(controller.section, .general)
        XCTAssertFalse(outline.isRowSelected(appearanceRow))
        XCTAssertEqual(pageShows, afterGeneral)

        controller.showSection(.menu)
        let afterMenu = pageShows
        let menuRow = try XCTUnwrap(sourceList.row(for: .menu))
        XCTAssertEqual(sourceList.selectedSection(), .menu)
        XCTAssertEqual(
            sourceList.outlineView(outline, selectionIndexesForProposedSelection: IndexSet(integer: systemRow)),
            IndexSet(integer: menuRow)
        )
        clickTrailingBlank(of: systemRow, in: outline)
        XCTAssertEqual(sourceList.selectedSection(), .menu)
        XCTAssertEqual(controller.section, .menu)
        XCTAssertFalse(outline.isRowSelected(systemRow))
        XCTAssertEqual(pageShows, afterMenu)
    }

    func testKeyboardArrowsSkipGroupHeaders() throws {
        var pageShows = 0
        let controller = makeController(didShowPage: { pageShows += 1 })
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let sourceList = try XCTUnwrap(controller.sourceListForTesting)
        let outline = sourceList.outlineView
        XCTAssertTrue(window.makeFirstResponder(outline))
        sourceList.applySelection(.general)
        let afterGeneral = pageShows

        outline.moveDown(nil)
        XCTAssertEqual(sourceList.selectedSection(), .menuBar)
        XCTAssertEqual(controller.section, .menuBar)

        outline.moveDown(nil)
        XCTAssertEqual(sourceList.selectedSection(), .menu)
        XCTAssertEqual(controller.section, .menu)

        outline.moveDown(nil)
        XCTAssertEqual(sourceList.selectedSection(), .advanced)
        XCTAssertEqual(controller.section, .advanced)

        outline.moveDown(nil)
        XCTAssertEqual(sourceList.selectedSection(), .about)
        XCTAssertEqual(controller.section, .about)

        outline.moveDown(nil)
        XCTAssertEqual(sourceList.selectedSection(), .about)
        XCTAssertEqual(controller.section, .about)

        outline.moveUp(nil)
        XCTAssertEqual(sourceList.selectedSection(), .advanced)
        outline.moveUp(nil)
        XCTAssertEqual(sourceList.selectedSection(), .menu)
        outline.moveUp(nil)
        XCTAssertEqual(sourceList.selectedSection(), .menuBar)
        outline.moveUp(nil)
        XCTAssertEqual(sourceList.selectedSection(), .general)
        outline.moveUp(nil)
        XCTAssertEqual(sourceList.selectedSection(), .general)
        XCTAssertEqual(controller.section, .general)
        XCTAssertEqual(pageShows, afterGeneral + 8)
    }

    func testSourceListAccessibilityUsesNativeLabelsWithoutDuplicateIcons() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.open()
        let window = try XCTUnwrap(controller.window)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let sourceList = try XCTUnwrap(controller.sourceListForTesting)
        let outline = sourceList.outlineView
        for section in DashboardSection.allCases {
            let row = try XCTUnwrap(sourceList.row(for: section))
            let cell = try XCTUnwrap(
                outline.view(atColumn: 0, row: row, makeIfNecessary: true) as? DashboardSourceListCellView
            )
            XCTAssertEqual(cell.textField?.stringValue, section.title)
            XCTAssertEqual(cell.accessibilityLabel(), section.title)
            XCTAssertEqual(cell.imageView?.isAccessibilityElement(), false)
            XCTAssertNotNil(cell.imageView?.image)
        }

        let appearance = try XCTUnwrap(sourceList.roots.first { $0.group == .appearance })
        let groupRow = outline.row(forItem: appearance)
        let groupCell = try XCTUnwrap(
            outline.view(atColumn: 0, row: groupRow, makeIfNecessary: true) as? DashboardSourceListGroupCellView
        )
        XCTAssertEqual(groupCell.textField?.stringValue, appearance.title)
        XCTAssertEqual(groupCell.accessibilityLabel(), appearance.title)
    }

    func testRebuildAndTeardownDropOldSourceListOwnership() throws {
        let controller = makeController()
        defer { controller.teardown() }
        controller.open()
        let first = try XCTUnwrap(controller.sourceListForTesting)
        let firstOutline = first.outlineView
        XCTAssertTrue(firstOutline.dataSource === first)
        XCTAssertTrue(firstOutline.delegate === first)

        controller.showSection(.menu)
        controller.rebuild()
        XCTAssertNil(firstOutline.dataSource)
        XCTAssertNil(firstOutline.delegate)
        XCTAssertNil(first.onSelectSection)

        let second = try XCTUnwrap(controller.sourceListForTesting)
        XCTAssertFalse(second === first)
        XCTAssertTrue(second.outlineView !== firstOutline)
        XCTAssertEqual(second.selectedSection(), .menu)
        XCTAssertTrue(second.outlineView.dataSource === second)

        let survivingOutline = second.outlineView
        controller.teardown()
        XCTAssertNil(survivingOutline.dataSource)
        XCTAssertNil(survivingOutline.delegate)
        XCTAssertNil(controller.sourceListForTesting)
    }

    func testSourceListAppliesSidebarScrollLayoutPolicyInsteadOfHardcodedInsets() throws {
        let repositoryRoot = try TestRepositoryRoot.locate(from: #filePath)
        let source = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardSourceListController.swift"
            ),
            encoding: .utf8
        )
        XCTAssertTrue(source.contains("init(layoutPolicy: DashboardSidebarScrollLayoutPolicy = .current)"))
        XCTAssertTrue(source.contains("layoutPolicy.apply(to: scrollView)"))
        XCTAssertFalse(source.contains("DashboardSidebarScrollLayoutPolicy.current.apply(to: scrollView)"))
        XCTAssertFalse(source.contains("automaticallyAdjustsContentInsets = false"))
        XCTAssertFalse(source.contains("automaticallyAdjustsContentInsets = true"))
        XCTAssertFalse(source.contains("titlebarHeight + 14"))
        XCTAssertFalse(source.contains("NSScrollPocket"))
        XCTAssertFalse(source.contains("preferredScrollEdgeEffectStyle"))
    }

    private func makeController(
        providerChoices: [ProviderChoice] = [],
        didShowPage: @escaping () -> Void = {}
    ) -> DashboardShellTestHarness {
        DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in DashboardHostedPageViewController() },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { providerChoices },
                prepareForPageReplacement: {},
                didShowPage: didShowPage,
                didClose: {},
                didResize: {}
            )
        )
    }

    private func buttons(in view: NSView) -> [NSButton] {
        var matches: [NSButton] = []
        if let button = view as? NSButton {
            matches.append(button)
        }
        for child in view.subviews {
            matches.append(contentsOf: buttons(in: child))
        }
        return matches
    }

    private func clickTrailingBlank(of row: Int, in outline: NSOutlineView) {
        let rowRect = outline.rect(ofRow: row)
        let local = NSPoint(x: max(rowRect.maxX - 8, rowRect.midX), y: rowRect.midY)
        let locationInWindow = outline.convert(local, to: nil)
        let windowNumber = outline.window?.windowNumber ?? 0
        let down = NSEvent.mouseEvent(
            with: .leftMouseDown,
            location: locationInWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: 1
        )
        if let down {
            outline.mouseDown(with: down)
        }
        let up = NSEvent.mouseEvent(
            with: .leftMouseUp,
            location: locationInWindow,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: windowNumber,
            context: nil,
            eventNumber: 2,
            clickCount: 1,
            pressure: 1
        )
        if let up {
            outline.mouseUp(with: up)
        }
    }
}

@MainActor
final class DashboardProductionPathRegressionTests: XCTestCase {
    func testMenuPageDisablesStatusLinksEditorWhenMenuDisplayIsDisabled() {
        let defaults = UserDefaults.standard
        let previousValue = defaults.object(forKey: "showStatusMenu")
        let previousLinks = defaults.object(forKey: "statusLinks")
        defer {
            if let previousValue {
                defaults.set(previousValue, forKey: "showStatusMenu")
            } else {
                defaults.removeObject(forKey: "showStatusMenu")
            }
            if let previousLinks {
                defaults.set(previousLinks, forKey: "statusLinks")
            } else {
                defaults.removeObject(forKey: "statusLinks")
            }
        }
        defaults.set(false, forKey: "showStatusMenu")
        defaults.removeObject(forKey: "statusLinks")

        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-26.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let page = appDelegate.dashboardCompositionForTesting.makePageForTesting(.menu)

        let editor = findStatusLinksEditor(in: page)
        XCTAssertTrue(editor?.isVisible == true)
        XCTAssertFalse(editor?.isEditingEnabled ?? true)

        appDelegate.dashboardCompositionForTesting.updateMenuStatusVisibility(true, animated: false)
        let materializedEditor = findStatusLinksEditor(in: page)
        XCTAssertNotNil(materializedEditor)
        XCTAssertFalse(materializedEditor?.isHidden ?? true)
        XCTAssertTrue(materializedEditor?.isEditingEnabled == true)

        appDelegate.dashboardCompositionForTesting.updateMenuStatusVisibility(false, animated: false)
        appDelegate.dashboardCompositionForTesting.updateMenuStatusVisibility(true, animated: false)
        XCTAssertTrue(findStatusLinksEditor(in: page) === materializedEditor)
    }

    func testMenuPageLaysOutReachableStatusLinksEditorWhenMenuDisplayIsEnabled() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousValue = defaults.object(forKey: "showStatusMenu")
        let previousLinks = defaults.object(forKey: "statusLinks")
        defer {
            if let previousValue {
                defaults.set(previousValue, forKey: "showStatusMenu")
            } else {
                defaults.removeObject(forKey: "showStatusMenu")
            }
            if let previousLinks {
                defaults.set(previousLinks, forKey: "statusLinks")
            } else {
                defaults.removeObject(forKey: "statusLinks")
            }
        }

        defaults.set(true, forKey: "showStatusMenu")
        defaults.removeObject(forKey: "statusLinks")
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-26-layout.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let window = try XCTUnwrap(appDelegate.dashboardCompositionForTesting.makeWindowForTesting(showing: .menu))
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let page = try XCTUnwrap(menuPage(in: window))
        layoutDescendants(of: window.contentView!)

        let scrollView = try XCTUnwrap(firstDescendant(of: page, as: NSScrollView.self))
        let documentView = try XCTUnwrap(scrollView.documentView)
        let editor = try XCTUnwrap(findStatusLinksEditor(in: page))
        let card = try XCTUnwrap(
            ancestors(of: editor).first { $0.layer?.cornerRadius == 18 }
        )

        XCTAssertFalse(editor.isHidden)
        XCTAssertGreaterThan(editor.frame.width, 0)
        XCTAssertEqual(editor.frame.height, editor.layoutHeight, accuracy: 1)
        XCTAssertTrue(editor.clipsToBounds)
        XCTAssertTrue(editor.scrollViewForTesting.documentView === editor.tableViewForTesting)
        XCTAssertNotNil(editor.tableViewForTesting.headerView)
        XCTAssertEqual(editor.tableViewForTesting.tableColumns.count, 2)
        XCTAssertGreaterThan(editor.scrollViewForTesting.frame.width, 0)
        XCTAssertGreaterThan(editor.scrollViewForTesting.frame.height, 0)

        let editorRectInCard = editor.convert(editor.bounds, to: card)
        XCTAssertTrue(
            card.bounds.insetBy(dx: -1, dy: -1).contains(editorRectInCard),
            "Status Links editor is clipped by its card: editor=\(editorRectInCard), card=\(card.bounds)"
        )

        let editorRectInDocument = editor.convert(editor.bounds, to: documentView)
        XCTAssertTrue(
            documentView.bounds.insetBy(dx: -1, dy: -1).contains(editorRectInDocument),
            "Status Links editor is outside the scroll document: editor=\(editorRectInDocument), document=\(documentView.bounds)"
        )
        XCTAssertGreaterThan(
            documentView.bounds.height,
            scrollView.contentView.bounds.height,
            "Status Links editor must be reachable by scrolling"
        )

        let scrollFrame = editor.scrollViewForTesting.frame
        XCTAssertTrue(
            editor.bounds.insetBy(dx: -1, dy: -1).contains(scrollFrame),
            "Native Status Links table viewport must stay inside its clipped editor bounds"
        )
    }

    func testProductionMenuAddKeepsStatusLinksCardHeightFixedAndUsesTableScrolling() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousValue = defaults.object(forKey: "showStatusMenu")
        let previousLinks = defaults.object(forKey: "statusLinks")
        defer {
            if let previousValue {
                defaults.set(previousValue, forKey: "showStatusMenu")
            } else {
                defaults.removeObject(forKey: "showStatusMenu")
            }
            if let previousLinks {
                defaults.set(previousLinks, forKey: "statusLinks")
            } else {
                defaults.removeObject(forKey: "statusLinks")
            }
        }

        defaults.set(true, forKey: "showStatusMenu")
        let configuredLinks = (0..<6).map {
            StatusLink(title: "Link \($0)", url: "https://\($0).example")
        }
        defaults.set(try JSONEncoder().encode(configuredLinks), forKey: "statusLinks")
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-26-add-anchor.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let window = try XCTUnwrap(appDelegate.dashboardCompositionForTesting.makeWindowForTesting(showing: .menu))
        window.setContentSize(NSSize(width: 800, height: 540))
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let page = try XCTUnwrap(menuPage(in: window))
        layoutDescendants(of: page)
        SettingsRowView.flushPendingWrappingHeightCommits(in: page)
        window.layoutIfNeeded()
        layoutDescendants(of: page)
        let scrollView = try XCTUnwrap(firstDescendant(of: page, as: NSScrollView.self))
        let documentView = try XCTUnwrap(scrollView.documentView)
        let editor = try XCTUnwrap(findStatusLinksEditor(in: page))
        let card = try XCTUnwrap(ancestors(of: editor).first { $0.layer?.cornerRadius == 18 })

        let initialEditorHeight = editor.frame.height
        let initialCardHeight = card.frame.height
        let initialDocumentHeight = documentView.bounds.height

        appDelegate.dashboardCompositionForTesting.addStatusLinkForTesting()

        RunLoop.current.run(until: Date().addingTimeInterval(0.1))
        SettingsRowView.flushPendingWrappingHeightCommits(in: page)
        window.layoutIfNeeded()
        window.displayIfNeeded()

        XCTAssertEqual(editor.rowCount, 7)
        XCTAssertEqual(editor.layoutHeight, StatusLinksEditorHostingView.maximumHeight, accuracy: 0.001)
        XCTAssertEqual(editor.frame.height, initialEditorHeight, accuracy: 1)
        XCTAssertEqual(card.frame.height, initialCardHeight, accuracy: 1)
        XCTAssertEqual(documentView.bounds.height, initialDocumentHeight, accuracy: 1)
        let clipView = editor.scrollViewForTesting.contentView
        XCTAssertGreaterThan(
            editor.tableViewForTesting.frame.height,
            clipView.bounds.height - clipView.contentInsets.top,
            "Additional rows should be handled by the native table viewport"
        )
    }

    func testStatusMenuToggleUpdatesDashboardImmediatelyAndPreservesConfiguredLinks() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousValue = defaults.object(forKey: "showStatusMenu")
        let previousLinks = defaults.object(forKey: "statusLinks")
        defer {
            if let previousValue {
                defaults.set(previousValue, forKey: "showStatusMenu")
            } else {
                defaults.removeObject(forKey: "showStatusMenu")
            }
            if let previousLinks {
                defaults.set(previousLinks, forKey: "statusLinks")
            } else {
                defaults.removeObject(forKey: "statusLinks")
            }
        }

        let customLinks = [
            StatusLink(title: "Status A", url: "https://status-a.example"),
            StatusLink(title: "Status B", url: "https://status-b.example")
        ]
        defaults.set(true, forKey: "showStatusMenu")
        defaults.set(try JSONEncoder().encode(customLinks), forKey: "statusLinks")

        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-26-toggle.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let window = try XCTUnwrap(appDelegate.dashboardCompositionForTesting.makeWindowForTesting(showing: .menu))
        window.layoutIfNeeded()
        window.displayIfNeeded()
        layoutDescendants(of: window.contentView!)

        let visibleEditor = try XCTUnwrap(findStatusLinksEditor(in: try XCTUnwrap(menuPage(in: window))))
        XCTAssertEqual(visibleEditor.rowCount, customLinks.count)
        XCTAssertFalse(visibleEditor.isHidden)

        let toggleOff = try XCTUnwrap(
            firstControl(of: window.contentView!, as: NSSwitch.self) {
                $0.identifier?.rawValue == "showStatusMenu"
            }
        )
        toggleOff.state = .off
        _ = NSApp.sendAction(toggleOff.action!, to: toggleOff.target, from: toggleOff)
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        let hiddenPage = try XCTUnwrap(menuPage(in: window))
        layoutDescendants(of: window.contentView!)
        XCTAssertEqual(findStatusLinksEditors(in: hiddenPage).count, 1)
        let hiddenEditor = try XCTUnwrap(findStatusLinksEditor(in: hiddenPage))
        XCTAssertTrue(hiddenEditor.isVisible)
        XCTAssertFalse(hiddenEditor.isEditingEnabled)
        XCTAssertTrue(hiddenEditor === visibleEditor, "Toggle must not recreate the native editor")
        XCTAssertTrue(hiddenEditor.scrollViewForTesting.documentView === hiddenEditor.tableViewForTesting)
        XCTAssertFalse(defaults.bool(forKey: "showStatusMenu"))
        let persistedAfterHide = try JSONDecoder().decode(
            [StatusLink].self,
            from: try XCTUnwrap(defaults.data(forKey: "statusLinks"))
        )
        XCTAssertEqual(persistedAfterHide, customLinks)

        let toggleOn = try XCTUnwrap(
            firstControl(of: window.contentView!, as: NSSwitch.self) {
                $0.identifier?.rawValue == "showStatusMenu"
            }
        )
        toggleOn.state = .on
        _ = NSApp.sendAction(toggleOn.action!, to: toggleOn.target, from: toggleOn)
        RunLoop.current.run(until: Date().addingTimeInterval(0.35))
        let restoredPage = try XCTUnwrap(menuPage(in: window))
        layoutDescendants(of: window.contentView!)
        XCTAssertEqual(findStatusLinksEditors(in: restoredPage).count, 1)
        let restoredEditor = try XCTUnwrap(findStatusLinksEditor(in: restoredPage))
        XCTAssertTrue(restoredEditor.isVisible)
        XCTAssertTrue(restoredEditor === visibleEditor, "Toggle must not recreate the native editor")
        XCTAssertTrue(restoredEditor.scrollViewForTesting.documentView === restoredEditor.tableViewForTesting)
        XCTAssertEqual(restoredEditor.rowCount, customLinks.count)
        XCTAssertEqual(restoredEditor.frame.height, restoredEditor.layoutHeight, accuracy: 1)
        let persistedAfterRestore = try JSONDecoder().decode(
            [StatusLink].self,
            from: try XCTUnwrap(defaults.data(forKey: "statusLinks"))
        )
        XCTAssertEqual(persistedAfterRestore, customLinks)
    }

    func testRapidStatusMenuTogglesKeepSingleNativeEditorAndStableFinalFrames() throws {
        _ = NSApplication.shared
        let defaults = UserDefaults.standard
        let previousValue = defaults.object(forKey: "showStatusMenu")
        let previousLinks = defaults.object(forKey: "statusLinks")
        defer {
            if let previousValue {
                defaults.set(previousValue, forKey: "showStatusMenu")
            } else {
                defaults.removeObject(forKey: "showStatusMenu")
            }
            if let previousLinks {
                defaults.set(previousLinks, forKey: "statusLinks")
            } else {
                defaults.removeObject(forKey: "statusLinks")
            }
        }

        let customLinks = [
            StatusLink(title: "Status A", url: "https://status-a.example"),
            StatusLink(title: "Status B", url: "https://status-b.example")
        ]
        defaults.set(true, forKey: "showStatusMenu")
        defaults.set(try JSONEncoder().encode(customLinks), forKey: "statusLinks")

        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-26-rapid.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let window = try XCTUnwrap(appDelegate.dashboardCompositionForTesting.makeWindowForTesting(showing: .menu))
        window.layoutIfNeeded()
        window.displayIfNeeded()
        layoutDescendants(of: window.contentView!)

        let editor = try XCTUnwrap(findStatusLinksEditor(in: try XCTUnwrap(menuPage(in: window))))
        for index in 0..<6 {
            let shouldShow = index % 2 == 0
            let toggle = try XCTUnwrap(
                firstControl(of: window.contentView!, as: NSSwitch.self) {
                    $0.identifier?.rawValue == "showStatusMenu"
                }
            )
            toggle.state = shouldShow ? .on : .off
            _ = NSApp.sendAction(toggle.action!, to: toggle.target, from: toggle)
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))

            let page = try XCTUnwrap(menuPage(in: window))
            let editors = findStatusLinksEditors(in: page)
            XCTAssertEqual(editors.count, 1, "Rapid toggles must keep exactly one editor")
            XCTAssertTrue(editors.first === editor, "Rapid toggles must not recreate the native editor")
            XCTAssertTrue(editors.first?.scrollViewForTesting.documentView === editors.first?.tableViewForTesting)
            XCTAssertTrue(editors.first?.isVisible == true)
            XCTAssertEqual(editors.first?.isEditingEnabled, shouldShow)
        }

        let finalToggle = try XCTUnwrap(
            firstControl(of: window.contentView!, as: NSSwitch.self) {
                $0.identifier?.rawValue == "showStatusMenu"
            }
        )
        finalToggle.state = .on
        _ = NSApp.sendAction(finalToggle.action!, to: finalToggle.target, from: finalToggle)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        layoutDescendants(of: window.contentView!)
        let visibleEditor = try XCTUnwrap(findStatusLinksEditor(in: try XCTUnwrap(menuPage(in: window))))
        XCTAssertTrue(visibleEditor.isVisible)
        XCTAssertEqual(visibleEditor.alphaValue, 1, accuracy: 0.01)
        XCTAssertEqual(visibleEditor.frame.height, visibleEditor.layoutHeight, accuracy: 1)
        XCTAssertEqual(visibleEditor.rowCount, customLinks.count)
        XCTAssertTrue(visibleEditor.scrollViewForTesting.documentView === visibleEditor.tableViewForTesting)

        finalToggle.state = .off
        _ = NSApp.sendAction(finalToggle.action!, to: finalToggle.target, from: finalToggle)
        RunLoop.current.run(until: Date().addingTimeInterval(0.3))
        layoutDescendants(of: window.contentView!)
        let hiddenEditor = try XCTUnwrap(findStatusLinksEditor(in: try XCTUnwrap(menuPage(in: window))))
        XCTAssertTrue(hiddenEditor.isVisible)
        XCTAssertFalse(hiddenEditor.isEditingEnabled)
        XCTAssertEqual(hiddenEditor.frame.height, hiddenEditor.layoutHeight, accuracy: 1)
        XCTAssertLessThan(hiddenEditor.alphaValue, 1)
        XCTAssertEqual(hiddenEditor.rowCount, customLinks.count)

        finalToggle.state = .on
        let statusRow = try XCTUnwrap(SettingsRowView.enclosing(finalToggle))
        let editorCard = try XCTUnwrap(
            ancestors(of: hiddenEditor).first { $0.layer?.cornerRadius == 18 }
        )
        _ = NSApp.sendAction(finalToggle.action!, to: finalToggle.target, from: finalToggle)
        for _ in 0..<6 {
            RunLoop.current.run(until: Date().addingTimeInterval(0.03))
            layoutDescendants(of: window.contentView!)
            let editorRect = hiddenEditor.convert(hiddenEditor.bounds, to: editorCard)
            let statusRowRect = statusRow.convert(statusRow.bounds, to: editorCard)
            XCTAssertFalse(
                editorRect.intersects(statusRowRect),
                "The editor must never animate through the View Status sibling row"
            )
            XCTAssertTrue(hiddenEditor.clipsToBounds)
        }
    }

    func testMenuPageDoesNotExposeOpenCodexSwitchAndKeepsCCSwitchIndependent() throws {
        let defaults = UserDefaults.standard
        let previousCCSwitchValue = defaults.object(forKey: "showOpenCCSwitchMenu")
        defer {
            if let previousCCSwitchValue {
                defaults.set(previousCCSwitchValue, forKey: "showOpenCCSwitchMenu")
            } else {
                defaults.removeObject(forKey: "showOpenCCSwitchMenu")
            }
        }

        defaults.set(true, forKey: "showOpenCCSwitchMenu")
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-109-menu.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }

        let page = appDelegate.dashboardCompositionForTesting.makePageForTesting(.menu)
        layoutDescendants(of: page)
        XCTAssertTrue(
            allControls(of: page, as: NSSwitch.self)
                .filter { $0.identifier?.rawValue == "showOpenCodexMenu" }
                .isEmpty
        )
        XCTAssertFalse(
            allControls(of: page, as: NSTextField.self)
                .contains { $0.stringValue.localizedCaseInsensitiveContains("OpenCodex") }
        )
        let ccSwitchSwitches = allControls(of: page, as: NSSwitch.self).filter {
            $0.identifier?.rawValue == "showOpenCCSwitchMenu"
        }
        XCTAssertEqual(ccSwitchSwitches.count, 1)
        XCTAssertEqual(ccSwitchSwitches.first?.state, .on)
        XCTAssertTrue(AppPreferences(defaults: defaults).showOpenCCSwitchMenu)
    }

    func testProductionSettingsPagesPreserveSectionRowGeometryAndNativeActions() throws {
        let defaults = UserDefaults.standard
        let previousStatusMenu = defaults.object(forKey: "showStatusMenu")
        defaults.set(true, forKey: "showStatusMenu")
        defer {
            if let previousStatusMenu {
                defaults.set(previousStatusMenu, forKey: "showStatusMenu")
            } else {
                defaults.removeObject(forKey: "showStatusMenu")
            }
        }
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-27-pages.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }

        for section in [DashboardSection.general, .menuBar, .menu, .advanced] {
            let page = appDelegate.dashboardCompositionForTesting.makePageForTesting(section)
            layoutDescendants(of: page)

            let scrollView = try XCTUnwrap(
                firstDescendant(of: page, as: NSScrollView.self),
                "Missing production settings scroll view for \(section)"
            )
            XCTAssertTrue(scrollView.hasVerticalScroller)
            XCTAssertFalse(scrollView.hasHorizontalScroller)
            let documentView = try XCTUnwrap(scrollView.documentView)
            let pageStack = try XCTUnwrap(
                firstDescendant(of: documentView, as: NSStackView.self),
                "Missing settings page stack for \(section)"
            )
            XCTAssertFalse(pageStack.arrangedSubviews.isEmpty)

            for sectionView in pageStack.arrangedSubviews {
                let heading: NSTextField
                let card: NSView
                let rowsStack: NSStackView
                if let native = sectionView as? SettingsSectionView
                    ?? sectionView.subviews.first as? SettingsSectionView {
                    heading = native.headingLabel
                    card = native.cardView
                    rowsStack = native.rowsStack
                } else {
                    let sectionStack = try XCTUnwrap(sectionView as? NSStackView)
                    XCTAssertEqual(sectionStack.arrangedSubviews.count, 2)
                    heading = try XCTUnwrap(sectionStack.arrangedSubviews.first as? NSTextField)
                    card = sectionStack.arrangedSubviews[1]
                    rowsStack = try XCTUnwrap(
                        firstDescendant(of: card, as: NSStackView.self)
                    )
                }
                XCTAssertEqual(heading.font?.pointSize ?? -1, 17, accuracy: 0.01)
                XCTAssertEqual(card.layer?.cornerRadius ?? -1, 18, accuracy: 0.01)
                XCTAssertFalse(rowsStack.arrangedSubviews.isEmpty)
                for row in rowsStack.arrangedSubviews where !(row is NSBox) && !row.isHidden {
                    XCTAssertGreaterThanOrEqual(row.frame.height, 62)
                }
            }

            for control in allControls(of: page, as: NSSwitch.self) {
                XCTAssertNotNil(control.target, "Switch lost its target on \(section)")
                XCTAssertNotNil(control.action, "Switch lost its action on \(section)")
            }
            for control in allControls(of: page, as: NSPopUpButton.self) {
                XCTAssertNotNil(control.target, "Popup lost its target on \(section)")
                XCTAssertNotNil(control.action, "Popup lost its action on \(section)")
            }
        }
    }

    func testMenuBarAndAdvancedFirstMountStartAtNativeTopWithoutBlankRegion() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-30-top-blank.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }

        for section in [DashboardSection.general, .menuBar, .advanced] {
            let page = appDelegate.dashboardCompositionForTesting.makePageForTesting(section)
            let window = NSWindow(
                contentRect: NSRect(x: 0, y: 0, width: 480, height: 560),
                styleMask: [.titled],
                backing: .buffered,
                defer: false
            )
            window.contentView = page
            window.layoutIfNeeded()
            layoutDescendants(of: page)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))
            defer { window.orderOut(nil) }

            let scrollView = try XCTUnwrap(
                firstDescendant(of: page, as: NSScrollView.self),
                "Missing settings scroll view for \(section)"
            )
            let documentView = try XCTUnwrap(scrollView.documentView)
            let pageStack = try XCTUnwrap(
                firstDescendant(of: documentView, as: NSStackView.self)
            )
            let firstSection = try XCTUnwrap(pageStack.arrangedSubviews.first)
            let firstHeading = try XCTUnwrap(
                firstDescendant(of: firstSection, as: NSTextField.self)
            )
            let visibleRect = scrollView.contentView.convert(
                scrollView.contentView.bounds,
                to: documentView
            )
            let firstHeadingRect = firstHeading.convert(
                firstHeading.bounds,
                to: documentView
            )
            let viewportFrameInPage = scrollView.convert(scrollView.bounds, to: page)

            XCTAssertTrue(documentView.isFlipped)
            XCTAssertEqual(
                viewportFrameInPage.minY - page.bounds.minY,
                DashboardPageScrollLayoutPolicy.current.viewportTopInset,
                accuracy: 1
            )
            XCTAssertEqual(visibleRect.minY, documentView.bounds.minY, accuracy: 1)
            XCTAssertEqual(
                pageStack.frame.minY,
                documentView.bounds.minY,
                accuracy: 1
            )
            XCTAssertLessThanOrEqual(
                visibleRect.maxY,
                documentView.bounds.maxY + 1
            )
            XCTAssertTrue(
                visibleRect.intersects(firstHeadingRect),
                "First heading is not visible on initial mount for \(section): visible=\(visibleRect), heading=\(firstHeadingRect)"
            )
            let headingInPage = firstHeading.convert(firstHeading.bounds, to: page)
            XCTAssertGreaterThanOrEqual(headingInPage.minY, viewportFrameInPage.minY - 1)
            XCTAssertLessThanOrEqual(headingInPage.maxY, viewportFrameInPage.maxY + 1)
        }
    }

    func testGeneralMenuBarAndAdvancedPageReplacementResetsNativeTop() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-30-page-replacement.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let window = try XCTUnwrap(
            appDelegate.dashboardCompositionForTesting.makeWindowForTesting(showing: .general)
        )

        for section in [DashboardSection.general, .menuBar, .advanced] {
            appDelegate.dashboardCompositionForTesting.showSection(section)
            window.displayIfNeeded()
            layoutDescendants(of: window.contentView!)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))

            let scrollView = try XCTUnwrap(
                firstDescendant(of: window.contentView!, as: NSScrollView.self),
                "Missing replaced settings scroll view for \(section)"
            )
            let document = try XCTUnwrap(scrollView.documentView)
            let visible = scrollView.contentView.convert(
                scrollView.contentView.bounds,
                to: document
            )
            let stack = try XCTUnwrap(firstDescendant(of: document, as: NSStackView.self))
            let firstSection = try XCTUnwrap(stack.arrangedSubviews.first)
            let firstHeading = try XCTUnwrap(
                firstDescendant(of: firstSection, as: NSTextField.self)
            )
            let firstHeadingRect = firstHeading.convert(firstHeading.bounds, to: document)
            let page = try XCTUnwrap(
                appDelegate.dashboardCompositionForTesting.pageContainerForTesting.currentPage?.view
            )
            let viewportFrameInPage = scrollView.convert(scrollView.bounds, to: page)
            XCTAssertTrue(document.isFlipped)
            XCTAssertEqual(
                viewportFrameInPage.minY - page.bounds.minY,
                DashboardPageScrollLayoutPolicy.current.viewportTopInset,
                accuracy: 1,
                "Settings scroll viewport must follow the current OS layout policy for \(section)"
            )
            XCTAssertEqual(
                visible.minY,
                document.bounds.minY - scrollView.contentInsets.top,
                accuracy: 1,
                "Initial visible origin mismatch for \(section): visible=\(visible), document=\(document.bounds), clipBounds=\(scrollView.contentView.bounds), contentInsets=\(scrollView.contentInsets)"
            )
            XCTAssertEqual(stack.frame.minY, document.bounds.minY, accuracy: 1)
            XCTAssertTrue(
                visible.intersects(firstHeadingRect),
                "Replaced \(section) first heading is not visible: visible=\(visible), heading=\(firstHeadingRect)"
            )
            let headingInPage = firstHeading.convert(firstHeading.bounds, to: page)
            XCTAssertGreaterThanOrEqual(headingInPage.minY, viewportFrameInPage.minY - 1)
            XCTAssertLessThanOrEqual(headingInPage.maxY, viewportFrameInPage.maxY + 1)
        }
    }

    func testProductionSettingsScrollHostsKeepNativeElasticityAndLegalEndpointFrames() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(databaseURL: URL(fileURLWithPath: "/nonexistent/issue-30-endpoint.db"))
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let window = try XCTUnwrap(
            appDelegate.dashboardCompositionForTesting.makeWindowForTesting(showing: .general)
        )

        for section in [DashboardSection.general, .menuBar, .advanced] {
            appDelegate.dashboardCompositionForTesting.showSection(section)
            window.displayIfNeeded()
            layoutDescendants(of: window.contentView!)
            RunLoop.main.run(until: Date().addingTimeInterval(0.02))

            let scrollView = try XCTUnwrap(
                firstDescendant(of: window.contentView!, as: NSScrollView.self),
                "Missing settings scroll view for \(section)"
            )
            let contentView = scrollView.contentView
            let document = try XCTUnwrap(scrollView.documentView)
            let page = try XCTUnwrap(
                appDelegate.dashboardCompositionForTesting.pageContainerForTesting.currentPage?.view
            )
            let viewportFrameInPage = scrollView.convert(scrollView.bounds, to: page)
            let stack = try XCTUnwrap(firstDescendant(of: document, as: NSStackView.self))
            let firstHeading = try XCTUnwrap(
                firstDescendant(of: stack.arrangedSubviews.first!, as: NSTextField.self)
            )
            let geometry = DashboardScrollGeometry(scrollView: scrollView)

            let policy = DashboardPageScrollLayoutPolicy.current
            XCTAssertEqual(
                scrollView.automaticallyAdjustsContentInsets,
                policy.automaticallyAdjustsContentInsets
            )
            if policy.automaticallyAdjustsContentInsets {
                XCTAssertEqual(
                    scrollView.contentInsets.top,
                    window.frame.height - window.contentLayoutRect.height,
                    accuracy: 1
                )
            } else {
                XCTAssertEqual(scrollView.contentInsets.top, 0, accuracy: 0.001)
            }
            XCTAssertEqual(scrollView.contentInsets.bottom, 0, accuracy: 0.001)
            XCTAssertEqual(scrollView.verticalScrollElasticity, .none)
            XCTAssertEqual(scrollView.horizontalScrollElasticity, .none)
            XCTAssertTrue(document.isFlipped)
            XCTAssertEqual(
                viewportFrameInPage.minY - page.bounds.minY,
                policy.viewportTopInset,
                accuracy: 1
            )
            XCTAssertEqual(viewportFrameInPage.maxY, page.bounds.maxY, accuracy: 1)

            let proposals = geometry.maximumOffset > 1
                ? [CGFloat(0), geometry.maximumOffset, geometry.maximumOffset * 0.72, geometry.maximumOffset, CGFloat(0)]
                : [CGFloat(0)]
            var bottomVisible: NSRect?
            for proposal in proposals {
                let targetRect = geometry.visibleDocumentRect(forVisualOffset: proposal)
                let targetDocumentY = geometry.contentOriginDocumentY(
                    for: targetRect,
                    contentViewIsFlipped: contentView.isFlipped
                )
                let targetContentY = document.convert(
                    NSPoint(x: document.bounds.minX, y: targetDocumentY),
                    to: contentView
                ).y
                contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: targetContentY))
                scrollView.reflectScrolledClipView(contentView)

                let visible = contentView.convert(contentView.bounds, to: document)
                let actual = geometry.visualOffset(for: visible)
                XCTAssertEqual(actual, proposal, accuracy: 1, "Native endpoint replay moved \(section) unexpectedly")
                XCTAssertGreaterThanOrEqual(
                    visible.minY,
                    document.bounds.minY - scrollView.contentInsets.top - 1
                )
                XCTAssertLessThanOrEqual(visible.maxY, document.bounds.maxY + 1)
                if abs(proposal - geometry.maximumOffset) < 0.001 {
                    bottomVisible = visible
                }
            }

            let visibleAtTop = contentView.convert(contentView.bounds, to: document)
            let firstHeadingRect = firstHeading.convert(firstHeading.bounds, to: document)
            let visibleAtBottom = try XCTUnwrap(bottomVisible)
            XCTAssertEqual(visibleAtBottom.maxY, document.bounds.maxY, accuracy: 1)
            XCTAssertEqual(geometry.clampedVisualOffset(for: visibleAtTop), 0, accuracy: 1)
            XCTAssertTrue(visibleAtTop.intersects(firstHeadingRect))
            XCTAssertEqual(stack.frame.minY, document.bounds.minY, accuracy: 1)
        }
    }

    func testDashboardSettingsFactoryPreservesNativeControlValuesAndActions() throws {
        final class ActionTarget: NSObject {
            var switchActionCount = 0
            var popupActionCount = 0

            @objc func switchChanged(_ sender: NSSwitch) {
                switchActionCount += 1
            }

            @objc func popupChanged(_ sender: NSPopUpButton) {
                popupActionCount += 1
            }
        }

        let target = ActionTarget()
        let control = DashboardSettingsComponents.makeSwitch(
            identifier: "factory.switch",
            isOn: true,
            target: target,
            action: #selector(ActionTarget.switchChanged(_:))
        )
        XCTAssertEqual(control.identifier?.rawValue, "factory.switch")
        XCTAssertEqual(control.state, .on)
        _ = target.perform(control.action, with: control)
        XCTAssertEqual(target.switchActionCount, 1)

        let popup = DashboardSettingsComponents.makePopUpButton(
            identifier: "factory.popup",
            items: [
                .init(title: "First", representedObject: "first"),
                .init(title: "Second", representedObject: "second")
            ],
            selectedIndex: 1,
            target: target,
            action: #selector(ActionTarget.popupChanged(_:))
        )
        XCTAssertEqual(popup.identifier?.rawValue, "factory.popup")
        XCTAssertEqual(popup.indexOfSelectedItem, 1)
        XCTAssertEqual(popup.item(at: 1)?.representedObject as? String, "second")
        XCTAssertEqual(target.popupActionCount, 0)
        _ = target.perform(popup.action, with: popup)
        XCTAssertEqual(target.popupActionCount, 1)
    }

    func testRebuildDisconnectsExistingPopUpButtonActions() {
        final class ActionTarget: NSObject {
            var popupActionCount = 0

            @objc func popupChanged(_ sender: NSPopUpButton) {
                popupActionCount += 1
            }
        }

        let target = ActionTarget()
        let popup = DashboardSettingsComponents.makePopUpButton(
            items: [
                .init(title: "Spanish", representedObject: AppLanguage.spanish.rawValue),
                .init(title: "Chinese", representedObject: AppLanguage.simplifiedChinese.rawValue)
            ],
            selectedIndex: 0,
            target: target,
            action: #selector(ActionTarget.popupChanged(_:))
        )
        let controller = DashboardShellTestHarness(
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
        controller.open()
        defer { controller.teardown() }
        controller.contentHost.addSubview(popup)
        XCTAssertTrue(popup.target === target)
        XCTAssertEqual(popup.action, #selector(ActionTarget.popupChanged(_:)))

        controller.rebuild()
        XCTAssertNil(popup.target)
        XCTAssertNil(popup.action)
        XCTAssertEqual(target.popupActionCount, 0)
    }

    func testStatusMenuEntryFollowsShowStatusMenuPreferenceInMainMenu() {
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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true
        )
        let baseInput = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: nil,
            statusLinks: [
                StatusLink(title: "Status", url: "https://status.example")
            ],
            showQuickSwitchMenu: true,
            showOpenChatGPTMenu: true,
            showOpenCCSwitchMenu: true,
            showStatusMenu: false
        )
        controller.start(
            snapshot: .placeholder,
            refreshDate: nil,
            menuInput: baseInput,
            settings: settings
        )
        XCTAssertNil(
            controller.menuItemsForTesting.first {
                $0.title == tr(.keyStatusItemControllerViewStatus)
            }
        )

        let visibleInput = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: nil,
            statusLinks: [
                StatusLink(title: "Status", url: "https://status.example")
            ],
            showQuickSwitchMenu: true,
            showOpenChatGPTMenu: true,
            showOpenCCSwitchMenu: true,
            showStatusMenu: true
        )
        controller.updateMenu(input: visibleInput)
        let statusItem = try? XCTUnwrap(
            controller.menuItemsForTesting.first {
                $0.title == tr(.keyStatusItemControllerViewStatus)
            }
        )
        XCTAssertEqual(statusItem?.submenu?.items.map(\.title), ["Status"])

        controller.updateMenu(input: baseInput)
        XCTAssertNil(
            controller.menuItemsForTesting.first {
                $0.title == tr(.keyStatusItemControllerViewStatus)
            }
        )
    }

    func testOpenAIAccountSubtitleUsesStaticMiddleTruncationAndHidesOutsideOfficialCodex() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true
        )
        func input(account: OpenAIAccountPresentation?) -> StatusItemController.MenuInput {
            StatusItemController.MenuInput(
                choices: [],
                quickSwitchSummaries: [:],
                activeClient: .codex,
                openAIAccount: account,
                statusLinks: [],
                showQuickSwitchMenu: false,
                showOpenChatGPTMenu: false,
                showOpenCCSwitchMenu: false,
                showStatusMenu: false
            )
        }

        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let longEmail = "account-alpha-20260827-singapore-long-identifier-beta-usage-quota-gamma-openai-official-delta-window-resize-epsilon-manual-check@gmail.com"
        controller.start(
            snapshot: .official("OpenAI Official", 83, "7-Day Quota", "2 hours", date),
            refreshDate: date,
            menuInput: input(account: OpenAIAccountPresentation(email: longEmail, subscription: .proFiveX)),
            settings: settings
        )

        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let accountView = try XCTUnwrap(
            allControls(of: overview, as: AccountEmailView.self).first
        )
        let accountLabel = accountView.emailLabel
        XCTAssertEqual(accountLabel.font?.pointSize, 13)
        XCTAssertEqual(accountLabel.textColor, .secondaryLabelColor)
        XCTAssertEqual(accountLabel.lineBreakMode, .byClipping)
        XCTAssertEqual(AccountEmailTextField.tooltipDelay, 0.15, accuracy: 0.001)
        XCTAssertFalse(accountLabel.isTooltipScheduled)
        XCTAssertFalse(accountLabel.isTooltipVisible)
        let tooltipEmail = "huanmeng2048609305@163.com"
        let tooltipFont = NSFont.toolTipsFont(ofSize: NSFont.smallSystemFontSize)
        let tooltipLayout = AccountEmailTooltipLayout.make(
            for: tooltipEmail,
            font: tooltipFont
        )
        XCTAssertGreaterThanOrEqual(
            tooltipLayout.textWidth,
            AccountMarqueeView.textWidth(of: tooltipEmail, font: tooltipFont)
                + AccountEmailTooltipLayout.textMeasurementSlack
        )
        let wrappedTooltipEmail = "huanmeng2048609305137151358071145141919810@gmail.com"
        let wrappedTooltipLayout = AccountEmailTooltipLayout.make(
            for: wrappedTooltipEmail,
            font: tooltipFont
        )
        let minimumSingleLineHeight = ceil(tooltipFont.ascender - tooltipFont.descender + 2)
        XCTAssertGreaterThan(wrappedTooltipLayout.textHeight, minimumSingleLineHeight)
        XCTAssertLessThanOrEqual(
            wrappedTooltipLayout.textWidth,
            AccountEmailTooltipLayout.maximumTextWidth
        )
        XCTAssertEqual(
            wrappedTooltipLayout.contentSize.height,
            wrappedTooltipLayout.textHeight + AccountEmailTooltipLayout.verticalInset * 2
        )
        let threeLineTooltipEmail = String(repeating: "x", count: 110) + "@gmail.com"
        let threeLineTooltipLayout = AccountEmailTooltipLayout.make(
            for: threeLineTooltipEmail,
            font: tooltipFont
        )
        XCTAssertGreaterThan(threeLineTooltipLayout.textHeight, wrappedTooltipLayout.textHeight)
        XCTAssertGreaterThan(
            threeLineTooltipLayout.textHeight,
            minimumSingleLineHeight * 2
        )
        XCTAssertGreaterThan(tooltipLayout.textHeight, 0)
        XCTAssertFalse(accountView.isMarqueeEnabled)
        XCTAssertEqual(accountView.fullEmail, longEmail)
        XCTAssertTrue(accountView.textLayout.isTruncated)
        XCTAssertTrue(accountView.displayedEmail.contains(AccountEmailTextLayout.ellipsis))
        XCTAssertTrue(accountView.displayedEmail.hasPrefix(accountView.textLayout.prefix))
        XCTAssertTrue(accountView.displayedEmail.hasSuffix("@gmail.com"))
        XCTAssertGreaterThan(accountView.textLayout.prefix.count, 0)
        XCTAssertLessThanOrEqual(
            accountView.textLayout.measuredTextWidth,
            accountView.bounds.width + 0.001
        )
        XCTAssertEqual(accountView.emailLabel.frame, accountView.bounds)
        XCTAssertEqual(accountView.emailLabel.toolTip, longEmail)
        XCTAssertEqual(accountView.emailLabel.accessibilityLabel(), longEmail)
        XCTAssertEqual(accountView.emailLabel.accessibilityValue() as? String, longEmail)
        XCTAssertFalse(accountLabel.isEmailHovered)
        XCTAssertFalse(accountLabel.isUnderlined)
        accountLabel.setHoveringForTesting(true)
        XCTAssertTrue(accountLabel.isEmailHovered)
        XCTAssertTrue(accountLabel.isUnderlined)
        XCTAssertEqual(accountLabel.toolTip, longEmail)
        accountLabel.setHoveringForTesting(false)
        XCTAssertFalse(accountLabel.isEmailHovered)
        XCTAssertFalse(accountLabel.isUnderlined)
        XCTAssertEqual(
            accountView.tooltipText(at: NSPoint(x: 1, y: accountView.bounds.midY)),
            longEmail
        )
        XCTAssertNil(accountView.tooltipText(at: NSPoint(x: -1, y: accountView.bounds.midY)))
        XCTAssertNil(accountView.emailLabel.target)
        XCTAssertNil(accountView.emailLabel.action)
        XCTAssertNil(accountView.layer?.animation(forKey: AccountMarqueeView.animationKey))
        XCTAssertNil(accountView.emailLabel.layer?.animation(forKey: AccountMarqueeView.animationKey))
        XCTAssertLessThanOrEqual(accountView.frame.maxX, overview.bounds.maxX)
        let subscriptionLabel = try XCTUnwrap(
            allControls(of: overview, as: NSTextField.self).first {
                $0.stringValue == "Pro · 5x"
            }
        )
        XCTAssertEqual(subscriptionLabel.font?.pointSize, 13)
        XCTAssertEqual(subscriptionLabel.textColor, .secondaryLabelColor)
        XCTAssertEqual(subscriptionLabel.alignment, .right)
        XCTAssertEqual(subscriptionLabel.lineBreakMode, .byTruncatingTail)
        let subscriptionTextWidth = AccountMarqueeView.textWidth(
            of: subscriptionLabel.stringValue,
            font: try XCTUnwrap(subscriptionLabel.font)
        )
        let expectedAccountFrame = try XCTUnwrap(
            OpenCodexCardLayout.frames(
                for: .quota,
                includesAccount: true,
                includesSubscription: true,
                subscriptionTextWidth: subscriptionTextWidth,
                officialQuotaWindows: Snapshot.official("OpenAI Official", 83, "7-Day Quota", "2 hours", date).officialQuotaWindowsForMenu
            ).account
        )
        XCTAssertEqual(overview.convert(accountView.bounds, from: accountView), expectedAccountFrame)
        let subscriptionFrame = try XCTUnwrap(
            OpenCodexCardLayout.frames(
                for: .quota,
                includesAccount: true,
                includesSubscription: true,
                officialQuotaWindows: Snapshot.official("OpenAI Official", 83, "7-Day Quota", "2 hours", date).officialQuotaWindowsForMenu
            ).subscription
        )
        XCTAssertEqual(overview.convert(subscriptionLabel.bounds, from: subscriptionLabel), subscriptionFrame)
        XCTAssertTrue(subscriptionLabel.superview is OpenCodexAccountSectionView)
        XCTAssertEqual(accountView.frame.minY, subscriptionLabel.frame.minY)
        XCTAssertEqual(accountView.frame.height, subscriptionLabel.frame.height)
        XCTAssertEqual(
            accountView.frame.maxX,
            subscriptionLabel.frame.maxX
                - subscriptionTextWidth
                - OpenCodexCardLayout.subscriptionTextSafetyGap,
            accuracy: 0.001
        )
        XCTAssertGreaterThanOrEqual(
            subscriptionLabel.frame.maxX - subscriptionTextWidth - accountView.frame.maxX,
            OpenCodexCardLayout.subscriptionTextSafetyGap - 0.001
        )
        XCTAssertGreaterThanOrEqual(
            OpenCodexCardLayout.subscriptionTextSafetyGap,
            8
        )
        XCTAssertGreaterThan(accountView.frame.maxX, subscriptionLabel.frame.minX)
        XCTAssertEqual(
            subscriptionLabel.frame.maxX,
            overview.bounds.width - OpenCodexCardLayout.horizontalInset
        )
        XCTAssertNotNil(
            allControls(of: overview, as: NSTextField.self).first {
                $0.stringValue == "83%"
            }
        )

        controller.updateMenu(
            input: input(account: OpenAIAccountPresentation(email: "person@example.com", subscription: .proTwentyX))
        )
        let switchedOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let switchedAccountView = try XCTUnwrap(
            allControls(of: switchedOverview, as: AccountEmailView.self).first
        )
        let switchedSubscriptionLabel = try XCTUnwrap(
            allControls(of: switchedOverview, as: NSTextField.self).first {
                $0.stringValue == "Pro · 20x"
            }
        )
        let switchedSubscriptionTextWidth = AccountMarqueeView.textWidth(
            of: switchedSubscriptionLabel.stringValue,
            font: try XCTUnwrap(switchedSubscriptionLabel.font)
        )
        XCTAssertFalse(switchedAccountView.textLayout.isTruncated)
        XCTAssertFalse(switchedAccountView.isMarqueeEnabled)
        XCTAssertEqual(switchedAccountView.emailLabel.frame.width, switchedAccountView.bounds.width)
        XCTAssertEqual(switchedAccountView.displayedEmail, "person@example.com")
        XCTAssertEqual(switchedAccountView.emailLabel.toolTip, "person@example.com")
        XCTAssertEqual(
            switchedAccountView.emailLabel.accessibilityValue() as? String,
            "person@example.com"
        )
        XCTAssertEqual(
            switchedAccountView.frame.maxX,
            switchedSubscriptionLabel.frame.maxX
                - switchedSubscriptionTextWidth
                - OpenCodexCardLayout.subscriptionTextSafetyGap,
            accuracy: 0.001
        )
        XCTAssertGreaterThan(switchedAccountView.frame.maxX, switchedSubscriptionLabel.frame.minX)
        XCTAssertNil(
            allControls(of: switchedOverview, as: NSTextField.self).first {
                $0.stringValue.contains(longEmail)
            }
        )
        XCTAssertNil(
            allControls(of: switchedOverview, as: NSTextField.self).first {
                $0.stringValue == "Pro · 5x"
            }
        )

        controller.updateMenu(
            input: input(account: OpenAIAccountPresentation(email: nil))
        )
        let unavailableOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        XCTAssertNotNil(
            allControls(of: unavailableOverview, as: NSTextField.self).first {
                $0.stringValue == "Account unavailable"
            }
        )

        controller.update(
            snapshot: .balance(
                "Relay",
                12.34,
                "USD",
                URL(string: "https://relay.example"),
                date
            ),
            refreshDate: date,
            menuInput: input(account: nil),
            settings: settings
        )
        let nonOfficialOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        XCTAssertFalse(
            allControls(of: nonOfficialOverview, as: NSTextField.self).contains {
                $0.stringValue.contains("Account") || $0.stringValue.contains("account-")
            }
        )
        XCTAssertTrue(
            allControls(of: nonOfficialOverview, as: AccountEmailView.self).isEmpty
        )
    }

    func testAccountEmailTextLayoutPreservesDomainsAndUnicodeWithoutOverflow() {
        let font = NSFont.systemFont(ofSize: 13)
        let short = "person@example.com"
        let shortLayout = AccountEmailTextLayout.make(
            for: short,
            font: font,
            availableWidth: AccountMarqueeView.textWidth(of: short, font: font) + 1
        )
        XCTAssertFalse(shortLayout.isTruncated)
        XCTAssertEqual(shortLayout.displayText, short)

        let long = "前缀用户-非常长的标识-東京と한글@gmail.com"
        let longLayout = AccountEmailTextLayout.make(
            for: long,
            font: font,
            availableWidth: 150
        )
        XCTAssertTrue(longLayout.isTruncated)
        XCTAssertTrue(longLayout.displayText.contains(AccountEmailTextLayout.ellipsis))
        XCTAssertTrue(longLayout.displayText.hasSuffix("@gmail.com"))
        XCTAssertTrue(longLayout.prefix.hasPrefix("前"))
        XCTAssertLessThanOrEqual(longLayout.measuredTextWidth, 150.001)

        let longDomain = "local-part-with-unicode-👩‍💻-and-graphemes@subdomain-with-a-very-long-name.example"
        let longDomainLayout = AccountEmailTextLayout.make(
            for: longDomain,
            font: font,
            availableWidth: 118
        )
        XCTAssertTrue(longDomainLayout.isTruncated)
        XCTAssertTrue(longDomainLayout.displayText.contains(AccountEmailTextLayout.ellipsis))
        XCTAssertTrue(longDomainLayout.displayText.hasSuffix("example"))
        if longDomainLayout.displayText.contains("👩") {
            XCTAssertTrue(longDomainLayout.displayText.contains("👩‍💻"))
        }
        XCTAssertLessThanOrEqual(longDomainLayout.measuredTextWidth, 118.001)

        let languages = [
            "account-with-a-long-name@example.com",
            "账号-非常长@example.cn",
            "帳號-非常長@example.tw",
            "帳號-非常長@example.hk",
            "アカウント-とても長い@example.jp",
            "계정-매우긴이름@example.kr",
            "cuenta-muy-larga@example.es",
            "konto-sehr-lang@example.de",
            "compte-très-long@example.fr"
        ]
        for email in languages {
            let layout = AccountEmailTextLayout.make(
                for: email,
                font: font,
                availableWidth: 100
            )
            XCTAssertLessThanOrEqual(
                layout.measuredTextWidth,
                100.001,
                "display overflowed for \(email)"
            )
            XCTAssertTrue(layout.displayText.contains(AccountEmailTextLayout.ellipsis))
        }
    }

    func testAccountEmailUnchangedRefreshPreservesActiveTooltipFallbackState() {
        let email = "account@example.com"
        let view = AccountEmailView(email: email, font: .systemFont(ofSize: 13),
            textColor: .secondaryLabelColor, frame: NSRect(x: 0, y: 0, width: 240, height: 18))
        // The active native popover suppresses the system tooltip fallback.
        view.emailLabel.toolTip = nil
        view.emailLabel.setHoveringForTesting(true)
        for _ in 0..<3 {
            view.updateText(email)
            view.layoutSubtreeIfNeeded()
            XCTAssertNil(view.emailLabel.toolTip, "unchanged refresh must not reset an active tooltip")
            XCTAssertTrue(view.emailLabel.isUnderlined)
        }
        view.updateText("other@example.com")
        XCTAssertEqual(view.emailLabel.toolTip, "other@example.com")
    }

    func testAccountEmailViewRecomputesStaticDisplayForDynamicTextAndResize() throws {
        let email = "resize-sensitive-account@example.com"
        let view = AccountEmailView(
            email: email,
            font: .systemFont(ofSize: 13),
            textColor: .secondaryLabelColor,
            frame: NSRect(x: 14, y: 75, width: 110, height: 18)
        )
        let initialFrame = view.frame
        XCTAssertTrue(view.textLayout.isTruncated)
        XCTAssertEqual(view.emailLabel.toolTip, email)
        XCTAssertNil(view.emailLabel.layer?.animation(forKey: AccountMarqueeView.animationKey))

        view.setFrameSize(NSSize(width: 260, height: 18))
        view.layoutSubtreeIfNeeded()
        XCTAssertFalse(view.textLayout.isTruncated)
        XCTAssertEqual(view.displayedEmail, email)
        XCTAssertEqual(view.emailLabel.frame, view.bounds)

        let updatedEmail = "动态更新-長い-アカウント@example.example"
        view.updateText(updatedEmail)
        XCTAssertEqual(view.fullEmail, updatedEmail)
        XCTAssertEqual(view.emailLabel.toolTip, updatedEmail)
        XCTAssertEqual(view.emailLabel.accessibilityValue() as? String, updatedEmail)
        XCTAssertEqual(
            view.tooltipText(at: NSPoint(x: view.bounds.midX, y: view.bounds.midY)),
            updatedEmail
        )

        view.emailLabel.setHoveringForTesting(true)
        XCTAssertTrue(view.emailLabel.isUnderlined)

        view.setFrameSize(NSSize(width: 92, height: 18))
        view.layoutSubtreeIfNeeded()
        XCTAssertTrue(view.textLayout.isTruncated)
        XCTAssertTrue(view.emailLabel.isUnderlined)
        XCTAssertLessThanOrEqual(
            view.textLayout.measuredTextWidth,
            view.bounds.width + 0.001
        )
        XCTAssertEqual(view.frame.minX, initialFrame.minX)
        XCTAssertEqual(view.frame.minY, initialFrame.minY)
        XCTAssertEqual(view.frame.height, initialFrame.height)
        view.emailLabel.setHoveringForTesting(false)
        XCTAssertFalse(view.emailLabel.isUnderlined)
        XCTAssertNil(view.emailLabel.layer?.animation(forKey: AccountMarqueeView.animationKey))
    }

    func testAccountMarqueeLayoutUsesViewportInsetAndActualOverflowAcrossLanguages() {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

        let viewport = NSRect(x: 14, y: 75, width: 128, height: 18)
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let short = AccountMarqueeLayout(
            measuredTextWidth: 32,
            clipBounds: viewport
        )

        XCTAssertFalse(short.isScrollable)
        XCTAssertEqual(short.edgeFadeWidth, 0, accuracy: 0.001)
        XCTAssertEqual(short.scrollDistance, 0, accuracy: 0.001)
        XCTAssertEqual(short.maskLocations, [])
        XCTAssertEqual(short.contentFrame, viewport)

        for language in [
            AppLanguage.english,
            .simplifiedChinese,
            .traditionalChineseTaiwan,
            .traditionalChineseHongKong,
            .japanese,
            .korean,
            .spanish,
            .german,
            .french
        ] {
            AppLanguage.selected = language
            let localizedText = String(
                repeating: tr(.keyResponseParsers7DayQuota2) + " ",
                count: 6
            )
            let textWidth = AccountMarqueeView.textWidth(of: localizedText, font: font)
            let layout = AccountMarqueeLayout(
                measuredTextWidth: textWidth,
                clipBounds: viewport
            )

            XCTAssertTrue(layout.isScrollable, "expected overflow for \(language)")
            XCTAssertEqual(layout.contentFrame.minX, viewport.minX)
            XCTAssertEqual(layout.contentFrame.minY, viewport.minY)
            XCTAssertEqual(layout.contentFrame.width, textWidth, accuracy: 0.001)
            XCTAssertEqual(layout.textOverflow, textWidth - viewport.width, accuracy: 0.001)
            XCTAssertEqual(layout.trailingFadeBuffer, layout.edgeFadeWidth, accuracy: 0.001)
            XCTAssertEqual(
                layout.scrollDistance,
                layout.textOverflow + layout.trailingFadeBuffer,
                accuracy: 0.001
            )
            XCTAssertEqual(
                layout.endpointContentFrame.maxX,
                layout.trailingOpaqueMaxX,
                accuracy: 0.001
            )
            XCTAssertLessThanOrEqual(
                layout.endpointContentFrame.maxX,
                viewport.maxX - layout.edgeFadeWidth + 0.001
            )
            XCTAssertEqual(layout.clipBounds, viewport)
            XCTAssertEqual(layout.maskLocations.count, 4)
            XCTAssertEqual(layout.maskLocations.first ?? -1, 0, accuracy: 0.001)
            XCTAssertEqual(layout.maskLocations.last ?? -1, 1, accuracy: 0.001)
            XCTAssertGreaterThan(layout.maskLocations[1], 0)
            XCTAssertLessThan(layout.maskLocations[2], 1)
        }
    }

    func testAccountMarqueeRecomputesForDynamicTextAndNarrowWideNarrowResize() throws {
        let shortText = "Quota"
        let longText = String(repeating: "A very long localized quota title ", count: 8)
        let font = NSFont.systemFont(ofSize: 13, weight: .medium)
        let view = AccountMarqueeView(
            text: shortText,
            font: font,
            textColor: .labelColor,
            frame: NSRect(x: 14, y: 75, width: 128, height: 18)
        )

        XCTAssertFalse(view.isScrollable)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)

        view.updateText(longText)
        view.layout()
        XCTAssertTrue(view.isScrollable)
        XCTAssertFalse(view.isScrolling)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)
        XCTAssertEqual(view.frame.minX, 14, accuracy: 0.001)
        XCTAssertEqual(view.accountLabel.frame.minX, view.bounds.minX, accuracy: 0.001)
        XCTAssertEqual(
            view.scrollOverflow,
            view.measuredTextWidth - view.bounds.width,
            accuracy: 0.001
        )
        XCTAssertEqual(
            view.scrollDistance,
            view.scrollOverflow + view.edgeFadeInset,
            accuracy: 0.001
        )
        XCTAssertEqual(view.layer?.mask != nil, view.isScrollable)
        view.applyScrollOffsetForTesting(-1)
        XCTAssertTrue(view.isScrolling)
        XCTAssertTrue(view.showsEdgeFade)
        let narrowMask = try XCTUnwrap(view.layer?.mask as? CAGradientLayer)
        XCTAssertEqual(narrowMask.frame, view.layer?.bounds ?? view.bounds)
        XCTAssertEqual(narrowMask.startPoint, CGPoint(x: 0, y: 0.5))
        XCTAssertEqual(narrowMask.endPoint, CGPoint(x: 1, y: 0.5))

        let animation = AccountMarqueeView.scrollAnimation(
            forOverflow: view.scrollOverflow,
            trailingFadeBuffer: view.edgeFadeInset
        )
        let endpoint = try XCTUnwrap(animation.values?[2] as? NSNumber)
        XCTAssertEqual(endpoint.doubleValue, -Double(view.scrollDistance), accuracy: 0.001)

        for appearanceName in [NSAppearance.Name.aqua, .darkAqua] {
            view.appearance = NSAppearance(named: appearanceName)
            view.layout()
            let mask = try XCTUnwrap(view.layer?.mask as? CAGradientLayer)
            XCTAssertEqual(mask.frame, view.layer?.bounds ?? view.bounds)
            XCTAssertEqual(mask.startPoint, CGPoint(x: 0, y: 0.5))
            XCTAssertEqual(mask.endPoint, CGPoint(x: 1, y: 0.5))
            XCTAssertEqual(mask.locations?.count, 4)
        }

        let wideWidth = view.measuredTextWidth + 32
        view.setFrameSize(NSSize(width: wideWidth, height: 18))
        view.layout()
        XCTAssertFalse(view.isScrollable)
        XCTAssertFalse(view.isScrolling)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)
        XCTAssertEqual(view.layer?.mask != nil, view.isScrollable)
        XCTAssertEqual(view.accountLabel.frame.minX, view.bounds.minX, accuracy: 0.001)
        XCTAssertEqual(view.accountLabel.frame.width, view.bounds.width, accuracy: 0.001)

        view.setFrameSize(NSSize(width: 64, height: 18))
        view.layout()
        XCTAssertTrue(view.isScrollable)
        XCTAssertFalse(view.isScrolling)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)
        XCTAssertEqual(view.accountLabel.frame.minX, view.bounds.minX, accuracy: 0.001)
        XCTAssertEqual(
            view.scrollOverflow,
            view.measuredTextWidth - view.bounds.width,
            accuracy: 0.001
        )
        XCTAssertEqual(
            view.scrollDistance,
            view.scrollOverflow + view.edgeFadeInset,
            accuracy: 0.001
        )
        XCTAssertEqual(view.layer?.mask != nil, view.isScrollable)
        view.applyScrollOffsetForTesting(-1)
        XCTAssertTrue(view.isScrolling)
        XCTAssertTrue(view.showsEdgeFade)
        let restoredMask = try XCTUnwrap(view.layer?.mask as? CAGradientLayer)
        XCTAssertEqual(restoredMask.frame, view.layer?.bounds ?? view.bounds)
        XCTAssertEqual(restoredMask.startPoint, CGPoint(x: 0, y: 0.5))
        XCTAssertEqual(restoredMask.endPoint, CGPoint(x: 1, y: 0.5))

        view.updateText(shortText)
        view.layout()
        XCTAssertFalse(view.isScrollable)
        XCTAssertFalse(view.isScrolling)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)
        XCTAssertEqual(view.scrollOverflow, 0, accuracy: 0.001)
        XCTAssertEqual(view.layer?.mask != nil, view.isScrollable)
        XCTAssertEqual(view.accountLabel.frame.minX, view.bounds.minX, accuracy: 0.001)
        XCTAssertEqual(view.accountLabel.frame.width, view.bounds.width, accuracy: 0.001)

        view.updateText(longText)
        view.layout()
        XCTAssertTrue(view.isScrollable)
        XCTAssertFalse(view.isScrolling)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)
        XCTAssertGreaterThan(view.scrollOverflow, 0)
    }

    func testAccountMarqueeStartsAnimationAndShowsTrailingFadeBeforeMovement() throws {
        let container = MenuHoverLinkHostView(frame: NSRect(x: 0, y: 0, width: 128, height: 18))
        let testWindow = NSWindow(contentRect: container.frame, styleMask: .borderless, backing: .buffered, defer: false)
        testWindow.contentView = container
        container.setMenuContentVisible(true)
        let view = AccountMarqueeView(
            text: String(repeating: "long-account-name-", count: 8),
            font: .systemFont(ofSize: 13),
            textColor: .secondaryLabelColor,
            frame: container.bounds
        )
        defer { view.removeFromSuperview() }

        container.addSubview(view)

        XCTAssertTrue(view.isScrollable)
        XCTAssertNotNil(view.accountLabel.layer?.animation(forKey: AccountMarqueeView.animationKey))
        XCTAssertEqual(view.scrollOffset, 0, accuracy: 0.001)
        XCTAssertFalse(view.isScrolling)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)
        XCTAssertEqual(view.layer?.mask != nil, view.isScrollable)
        XCTAssertFalse(
            AccountMarqueeScrollState(
                offset: 0,
                overflow: view.scrollOverflow
            ).isActive
        )
        XCTAssertFalse(
            AccountMarqueeScrollState(
                offset: -0.25,
                overflow: view.scrollOverflow
            ).isActive
        )

        view.applyScrollOffsetForTesting(-1)
        XCTAssertTrue(view.isScrolling)
        XCTAssertEqual(view.scrollOffset, -1, accuracy: 0.001)
        XCTAssertTrue(view.showsEdgeFade)
        XCTAssertNotNil(view.layer?.mask as? CAGradientLayer)

        view.applyScrollOffsetForTesting(0)
        XCTAssertFalse(view.isScrolling)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)
        XCTAssertEqual(view.layer?.mask != nil, view.isScrollable)
    }

    func testAccountMarqueeSamplesPresentationOffsetDuringRealAnimation() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 128, height: 18),
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        let view = AccountMarqueeView(
            text: "account-alpha-20260827-singapore-long-identifier-beta-usage-quota-gamma-openai-official-delta-window-resize-epsilon-manual-check@example-super-long-domain.test",
            font: .systemFont(ofSize: 13),
            textColor: .secondaryLabelColor,
            frame: NSRect(x: 0, y: 0, width: 128, height: 18)
        )
        defer {
            view.removeFromSuperview()
            window.orderOut(nil)
        }

        let host = MenuHoverLinkHostView(frame: view.frame)
        window.contentView = host
        host.addSubview(view)
        host.setMenuContentVisible(true)
        ApplicationWindowPresentation.presentInBackground(window)

        XCTAssertTrue(view.isScrollable)
        XCTAssertEqual(view.scrollOffset, 0, accuracy: 0.001)
        XCTAssertFalse(view.isScrolling)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)

        let animation = try XCTUnwrap(
            view.accountLabel.layer?.animation(
                forKey: AccountMarqueeView.animationKey
            ) as? CAKeyframeAnimation
        )
        let endpoint = try XCTUnwrap(animation.values?[2] as? NSNumber)
        XCTAssertEqual(endpoint.doubleValue, -Double(view.scrollDistance), accuracy: 0.001)

        RunLoop.main.run(until: Date().addingTimeInterval(1.2))
        XCTAssertLessThan(
            view.scrollOffset,
            -AccountMarqueeScrollState.activationThreshold
        )
        XCTAssertTrue(view.isScrolling)
        XCTAssertTrue(view.showsEdgeFade)
        XCTAssertNotNil(view.layer?.mask as? CAGradientLayer)

        let activeOffset = view.scrollOffset
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
        XCTAssertNotEqual(view.scrollOffset, activeOffset, accuracy: 0.001)
    }

    func testAccountMarqueeFadeChangesContinuouslyAcrossActivityThresholdAndReturn() throws {
        let view = AccountMarqueeView(
            text: String(repeating: "Official reset hint ", count: 8),
            font: .systemFont(ofSize: 13), textColor: .secondaryLabelColor,
            frame: NSRect(x: 0, y: 0, width: 128, height: 18)
        )
        let width = view.edgeFadeInset
        XCTAssertGreaterThan(width, 0)
        var outbound: [CGFloat] = []
        for offset in [CGFloat(0), -0.25, -0.49, -0.5, -0.51, -1, -width / 2, -width] {
            view.applyScrollOffsetForTesting(offset)
            outbound.append(view.leadingEdgeFadeStrength)
            if offset < 0 {
                let mask = try XCTUnwrap(view.layer?.mask as? CAGradientLayer)
                let colors = try XCTUnwrap(mask.colors as? [CGColor])
                XCTAssertEqual(colors[0].alpha, 1 - view.leadingEdgeFadeStrength, accuracy: 0.001)
                XCTAssertEqual(colors[3].alpha, 1 - view.trailingEdgeFadeStrength, accuracy: 0.001)
                XCTAssertEqual(colors[1].alpha, 1, accuracy: 0.001)
                XCTAssertEqual(colors[2].alpha, 1, accuracy: 0.001)
            }
        }
        XCTAssertEqual(outbound.first, 0)
        XCTAssertEqual(outbound.last, 1)
        XCTAssertEqual(outbound[outbound.count - 2], 0.5, accuracy: 0.001)
        XCTAssertLessThan(outbound[4] - outbound[2], 0.001)
        XCTAssertEqual(outbound, outbound.sorted())
        for offset in [-width, -width / 2, -1, -0.51, -0.5, -0.49, -0.25, CGFloat(0)] {
            view.applyScrollOffsetForTesting(offset)
            XCTAssertEqual(view.leadingEdgeFadeStrength, AccountMarqueeScrollState(offset: offset, overflow: view.scrollOverflow).fadeStrength(fadeWidth: width))
        }
        XCTAssertEqual(view.layer?.mask != nil, view.isScrollable)
        XCTAssertEqual(view.leadingEdgeFadeStrength, 0)
        XCTAssertEqual(view.showsEdgeFade, view.isScrollable)
        XCTAssertEqual(AccountMarqueeScrollState(offset: -4, overflow: 0).fadeStrength(fadeWidth: 8), 0)
    }

    func testAccountMarqueeCellWidthAndIndependentFadesPreserveLocalizedTails() throws {
        for text in ["Indication officielle · Pas d'heure", "Wöchentlich + 5-Stunden-Kontingent", "Cuota semanal + 5 horas", "每周 + 5 小时额度"] {
            let view = AccountMarqueeView(text: text, font: .systemFont(ofSize: 13), textColor: .secondaryLabelColor,
                                          frame: NSRect(x: 0, y: 0, width: 96, height: 18))
            let cellWidth = ceil(try XCTUnwrap(view.accountLabel.cell).cellSize.width)
            XCTAssertEqual(view.accountLabel.frame.width, cellWidth)
            XCTAssertEqual(view.scrollOverflow, cellWidth - view.bounds.width)
            XCTAssertFalse(view.isScrolling)
            XCTAssertEqual(view.leadingEdgeFadeStrength, 0)
            XCTAssertGreaterThan(view.trailingEdgeFadeStrength, 0)
            let mask = try XCTUnwrap(view.layer?.mask as? CAGradientLayer)
            let startColors = try XCTUnwrap(mask.colors as? [CGColor])
            XCTAssertEqual(startColors[0].alpha, 1)
            XCTAssertLessThan(startColors[3].alpha, 1)
            let distance = view.scrollDistance
            view.applyScrollOffsetForTesting(-distance)
            XCTAssertEqual(view.trailingEdgeFadeStrength, 0)
            XCTAssertEqual(view.leadingEdgeFadeStrength, 1)
            XCTAssertLessThanOrEqual(view.accountLabel.frame.maxX - distance, view.bounds.maxX - view.edgeFadeInset + 0.001)
            let endColors = try XCTUnwrap(mask.colors as? [CGColor])
            XCTAssertEqual(endColors[3].alpha, 1)
            // Sample both directions through the last fade-width of hidden tail.
            for hidden in [CGFloat(0), 0.25, view.edgeFadeInset / 2, view.edgeFadeInset] {
                view.applyScrollOffsetForTesting(-view.scrollOverflow + hidden)
                let expected = AccountMarqueeScrollState(offset: -view.scrollOverflow + hidden, overflow: view.scrollOverflow).trailingFadeStrength(fadeWidth: view.edgeFadeInset)
                XCTAssertEqual(view.trailingEdgeFadeStrength, expected)
            }
            view.applyScrollOffsetForTesting(0)
            XCTAssertEqual(view.leadingEdgeFadeStrength, 0)
            XCTAssertGreaterThan(view.trailingEdgeFadeStrength, 0)
            view.updateText("OK")
            XCTAssertFalse(view.showsEdgeFade)
            XCTAssertNil(view.layer?.mask)
        }
    }

    func testAccountMarqueeOpticalViewportAlignsToTitleInkWithoutDoubleInset() throws {
        for (titleText, hintText) in [
            ("Reset-Wahrscheinlichkeit", "Offizieller Hinweis · Kein Zeitpunkt"),
            ("Reset Probability", "Official reset hint · No specific time"),
            ("Probabilité de réinitialisation", "Indication officielle · Pas d'heure"),
            ("重置概率", "官方信号 · 未指定时间")
        ] {
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 304, height: 80))
            let title = AccountMarqueeView(text: titleText, font: .systemFont(ofSize: 12, weight: .medium),
                                          textColor: .labelColor, frame: NSRect(x: 16, y: 40, width: 260, height: 18))
            let anchor = AccountMarqueeView.leadingInkInset(of: title.accountLabel)
            let hint = AccountMarqueeView(text: hintText, font: .systemFont(ofSize: 13),
                                         textColor: .secondaryLabelColor, frame: NSRect(x: 16, y: 20, width: 96, height: 18),
                                         leadingInkAnchor: anchor)
            host.addSubview(title)
            host.addSubview(hint)
            defer { hint.removeFromSuperview(); title.removeFromSuperview() }
            let ownInset = AccountMarqueeView.leadingInkInset(of: hint.accountLabel)
            let titleInkX = title.accountLabel.convert(NSPoint(x: anchor, y: 0), to: host).x
            XCTAssertEqual(hint.convert(hint.textClipFrame.origin, to: host).x, titleInkX, accuracy: 0.001)
            XCTAssertEqual(hint.accountLabel.convert(NSPoint(x: ownInset, y: 0), to: host).x, titleInkX, accuracy: 0.001)
            XCTAssertEqual(hint.textClipFrame.maxX, hint.bounds.maxX, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(hint.accountLabel.frame.width, ceil(try XCTUnwrap(hint.accountLabel.cell).cellSize.width))
            let clip = try XCTUnwrap(hint.accountLabel.superview)
            XCTAssertTrue(clip.layer?.masksToBounds == true)
            XCTAssertEqual(hint.scrollOverflow, hint.accountLabel.frame.maxX - clip.bounds.maxX, accuracy: 0.001)
            XCTAssertLessThanOrEqual(hint.accountLabel.frame.maxX - hint.scrollDistance, clip.bounds.maxX - hint.edgeFadeInset + 0.001)
            for offset in [CGFloat(0), -1, -hint.scrollDistance, 0] {
                hint.applyScrollOffsetForTesting(offset)
                XCTAssertEqual(hint.convert(hint.textClipFrame.origin, to: host).x, titleInkX, accuracy: 0.001)
                XCTAssertEqual(try XCTUnwrap(clip.layer?.mask).frame, clip.bounds)
            }
        }
    }

    func testAccountMarqueePreservesOffsetAndAnimationOnlyForSameGeometryUpdates() throws {
        let host = MenuHoverLinkHostView(frame: NSRect(x: 0, y: 0, width: 96, height: 18))
        let testWindow = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        testWindow.contentView = host
        host.setMenuContentVisible(true)
        let view = AccountMarqueeView(text: "Within 48h 34% extra long description", font: .monospacedDigitSystemFont(ofSize: 13, weight: .regular),
                                     textColor: .secondaryLabelColor, frame: host.bounds)
        host.addSubview(view)
        defer { view.removeFromSuperview() }
        view.applyScrollOffsetForTesting(-5)
        let animation = try XCTUnwrap(view.accountLabel.layer?.animation(forKey: AccountMarqueeView.animationKey)?.copy() as? CAKeyframeAnimation)
        animation.beginTime = view.accountLabel.layer!.convertTime(CACurrentMediaTime(), from: nil) - 1
        view.accountLabel.layer?.add(animation, forKey: AccountMarqueeView.animationKey)
        view.updateText("Within 48h 35% extra long description", preserveScrollPosition: true)
        XCTAssertEqual(view.scrollOffset, -5)
        XCTAssertEqual(view.accountLabel.layer?.animation(forKey: AccountMarqueeView.animationKey)?.beginTime, animation.beginTime)
        view.updateText("Within 48h 100% extra long description", preserveScrollPosition: true)
        XCTAssertEqual(view.scrollOffset, 0)
        XCTAssertGreaterThan(view.scrollOverflow, 0)
        view.applyScrollOffsetForTesting(-5)
        view.updateText("Within 48h 101% extra long description")
        XCTAssertEqual(view.scrollOffset, 0)
        view.updateText("OK", preserveScrollPosition: true)
        XCTAssertFalse(view.isScrollable)
        XCTAssertNil(view.layer?.mask)
    }

    func testAccountMarqueeSpeedsUpForLongerOverflowWithConcaveCurve() {
        let shortSpeed = AccountMarqueeView.scrollSpeed(forOverflow: 120)
        let mediumSpeed = AccountMarqueeView.scrollSpeed(forOverflow: 480)
        let longSpeed = AccountMarqueeView.scrollSpeed(forOverflow: 1_200)
        let extremeSpeed = AccountMarqueeView.scrollSpeed(forOverflow: 12_000)

        XCTAssertGreaterThan(mediumSpeed, shortSpeed)
        XCTAssertGreaterThan(longSpeed, mediumSpeed)
        XCTAssertLessThan(
            longSpeed - mediumSpeed,
            mediumSpeed - shortSpeed
        )
        XCTAssertGreaterThan(extremeSpeed, longSpeed)
        XCTAssertLessThanOrEqual(extremeSpeed, 180)

        let shortAnimation = AccountMarqueeView.scrollAnimation(forOverflow: 120)
        let longAnimation = AccountMarqueeView.scrollAnimation(forOverflow: 1_200)
        XCTAssertGreaterThan(longAnimation.duration, shortAnimation.duration)
        XCTAssertEqual(longAnimation.repeatCount, .infinity)
    }

    func testLocalizedOverviewQuotaAndResetReuseAccountMarqueeLayout() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .german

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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true
        )
        let input = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: OpenAIAccountPresentation(
                email: "person@example.com",
                subscription: .proFiveX
            ),
            statusLinks: [],
            showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false,
            showStatusMenu: false
        )
        let shortQuota = "7-Tage-Kontingent"
        let shortResetValue = "6d14"
        let shortReset = shortResetValue
        let longQuota = String(repeating: "7-Tage-Kontingent ", count: 4)
        let longReset = String(repeating: "6d14 ", count: 12)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        let baselineFrames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true
        )
        controller.start(
            snapshot: .official("OpenAI Official", 77, shortQuota, shortResetValue, date),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )

        let shortOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let shortMarquees = allControls(of: shortOverview, as: AccountMarqueeView.self)
        let shortQuotaView = try XCTUnwrap(
            shortMarquees.first { $0.accountLabel.stringValue == shortQuota }
        )
        let shortResetView = try XCTUnwrap(
            shortMarquees.first { $0.accountLabel.stringValue.contains(shortReset) }
        )
        XCTAssertFalse(shortQuotaView.isScrollable)
        XCTAssertFalse(shortQuotaView.showsEdgeFade)
        XCTAssertFalse(shortResetView.isScrollable)
        XCTAssertFalse(shortResetView.showsEdgeFade)
        XCTAssertGreaterThan(shortQuotaView.bounds.width, baselineFrames.quotaDetail.width)
        XCTAssertGreaterThan(shortResetView.bounds.width, try XCTUnwrap(baselineFrames.reset).width)
        XCTAssertEqual(shortQuotaView.accountLabel.frame.width, shortQuotaView.bounds.width)
        XCTAssertEqual(shortResetView.accountLabel.frame.width, shortResetView.bounds.width)

        controller.update(
            snapshot: .official("OpenAI Official", 78, longQuota, longReset, date),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )

        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let marquees = allControls(of: overview, as: AccountMarqueeView.self)
        let quota = try XCTUnwrap(
            marquees.first { $0.accountLabel.stringValue == longQuota }
        )
        let reset = try XCTUnwrap(
            marquees.first { $0.accountLabel.stringValue.contains(longReset) }
        )
        XCTAssertTrue(quota.isScrollable)
        XCTAssertTrue(reset.isScrollable)
        XCTAssertGreaterThan(quota.accountLabel.frame.width, quota.bounds.width)
        XCTAssertGreaterThan(reset.accountLabel.frame.width, reset.bounds.width)

        let amount = try XCTUnwrap(
            allControls(of: overview, as: NSTextField.self).first { $0.stringValue == "78%" }
        )
        let frames = baselineFrames
        let amountTextWidth = AccountMarqueeView.textWidth(
            of: amount.stringValue,
            font: try XCTUnwrap(amount.font)
        )
        let amountCardFrame = overview.convert(amount.bounds, from: amount)
        let safeAmountMinX = max(amountCardFrame.minX, amountCardFrame.maxX - amountTextWidth)
        let expectedRightEdge = safeAmountMinX
        XCTAssertEqual(quota.frame.minX, frames.quotaDetail.minX)
        XCTAssertEqual(overview.convert(quota.bounds, from: quota).minY, frames.quotaDetail.minY)
        XCTAssertEqual(quota.frame.height, frames.quotaDetail.height)
        XCTAssertGreaterThan(quota.frame.width, frames.quotaDetail.width)
        XCTAssertEqual(quota.frame.maxX, expectedRightEdge, accuracy: 0.5)
        let resetFrame = try XCTUnwrap(frames.reset)
        XCTAssertEqual(reset.frame.minX, resetFrame.minX)
        XCTAssertEqual(overview.convert(reset.bounds, from: reset).minY, resetFrame.minY)
        XCTAssertEqual(reset.frame.height, resetFrame.height)
        XCTAssertGreaterThan(reset.frame.width, resetFrame.width)
        XCTAssertEqual(reset.frame.maxX, expectedRightEdge, accuracy: 0.5)
    }

    func testOfficialCodexMenuCardRendersIndependentFiveHourAndSevenDayRows() throws {
        LunaReserveUserFacing.testOverride = true
        defer { LunaReserveUserFacing.testOverride = nil }
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        func makeInput(
            lunaReserveDisplayMode: LunaReserveDisplayMode = .always,
            lunaReserveHideExhaustedQuota: Bool = false
        ) -> StatusItemController.MenuInput {
            StatusItemController.MenuInput(
                choices: [],
                quickSwitchSummaries: [:],
                activeClient: .codex,
                openAIAccount: OpenAIAccountPresentation(email: "person@example.com", subscription: .proFiveX),
                statusLinks: [],
                showQuickSwitchMenu: false,
                showOpenChatGPTMenu: false,
                showOpenCCSwitchMenu: false,
                showStatusMenu: false,
                lunaReserveDisplayMode: lunaReserveDisplayMode,
                lunaReserveHideExhaustedQuota: lunaReserveHideExhaustedQuota
            )
        }
        let input = makeInput()
        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true
        )
        let date = Date()
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000,
                resetAt: date.addingTimeInterval(2 * 86_400)
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800,
                resetAt: date.addingTimeInterval(7 * 86_400)
            )
        ]

        controller.start(
            snapshot: .official(
                "OpenAI Official",
                45,
                tr(.keyResponseParsers7DayQuota2),
                "1h30m",
                date,
                windows: windows
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )

        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let expectedResetTexts = windows.map { $0.resetDisplayText()! }
        let frames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows
        )
        XCTAssertEqual(overview.bounds.size, frames.cardSize)

        overview.layoutSubtreeIfNeeded()
        let progressViews = allControls(of: overview, as: QuotaProgressView.self)
        XCTAssertEqual(progressViews.map(\.percentage), [80, 45])
        XCTAssertEqual(
            progressViews.map { $0.convert($0.bounds, to: overview) },
            frames.quotaRows.map(\.progress)
        )
        let percentageLabels = allControls(of: overview, as: NSTextField.self)
            .filter { $0.stringValue == "80%" || $0.stringValue == "45%" }
        XCTAssertEqual(percentageLabels.count, 2)
        let expectedAmountTraits = NSFont.monospacedDigitSystemFont(
            ofSize: OpenCodexCardLayout.quotaAmountPointSize,
            weight: .semibold
        ).fontDescriptor.symbolicTraits.rawValue
        XCTAssertTrue(
            percentageLabels.allSatisfy {
                ($0.font?.pointSize ?? 0) == OpenCodexCardLayout.quotaAmountPointSize
                    && ($0.font?.fontDescriptor.symbolicTraits.rawValue ?? 0) == expectedAmountTraits
                    && $0.frame.height == OpenCodexCardLayout.bankedResetTextBandAmountHeight
            }
        )

        let quotaViews = allControls(of: overview, as: AccountMarqueeView.self)
            .filter {
                let value = $0.accountLabel.stringValue
                return value == tr(.keyResponseParsers5HourQuota)
                    || value == tr(.keyResponseParsers7DayQuota2)
                    || expectedResetTexts.contains(value)
            }
        XCTAssertEqual(
            quotaViews.map { $0.accountLabel.stringValue },
            [
                tr(.keyResponseParsers5HourQuota),
                expectedResetTexts[0],
                tr(.keyResponseParsers7DayQuota2),
                expectedResetTexts[1]
            ]
        )
        XCTAssertTrue(expectedResetTexts.allSatisfy { $0.contains(" · ") })
        XCTAssertNotEqual(expectedResetTexts[0], expectedResetTexts[1])
        let expectedBaseFrames = [
            frames.quotaRows[0].quotaDetail,
            frames.quotaRows[0].reset,
            frames.quotaRows[1].quotaDetail,
            frames.quotaRows[1].reset
        ]
        for (index, (view, expected)) in zip(quotaViews, expectedBaseFrames).enumerated() {
            let isReset = index == 1 || index == 3
            XCTAssertEqual(view.frame.minX, expected.minX)
            XCTAssertEqual(overview.convert(view.bounds, from: view).minY, expected.minY)
            XCTAssertEqual(view.frame.height, expected.height)
            XCTAssertGreaterThanOrEqual(view.frame.width, expected.width)
            XCTAssertEqual(
                view.accountLabel.font?.pointSize ?? 0,
                isReset
                    ? OpenCodexCardLayout.quotaResetPointSize
                    : OpenCodexCardLayout.quotaDetailPointSize
            )
        }
        XCTAssertTrue(quotaViews.allSatisfy { $0.accountLabel.lineBreakMode == .byClipping })
        let expectedDetailTraits = NSFont.systemFont(
            ofSize: OpenCodexCardLayout.quotaDetailPointSize,
            weight: .medium
        ).fontDescriptor.symbolicTraits.rawValue
        let expectedResetTraits = NSFont.systemFont(
            ofSize: OpenCodexCardLayout.quotaResetPointSize,
            weight: .regular
        ).fontDescriptor.symbolicTraits.rawValue
        for (index, view) in quotaViews.enumerated() {
            let expectedTraits = index == 1 || index == 3
                ? expectedResetTraits
                : expectedDetailTraits
            XCTAssertEqual(
                view.accountLabel.font?.fontDescriptor.symbolicTraits.rawValue ?? 0,
                expectedTraits
            )
        }
        XCTAssertEqual(
            allControls(of: overview, as: NSTextField.self)
                .filter { $0.stringValue == "80%" || $0.stringValue == "45%" }
                .map(\.stringValue),
            ["80%", "45%"]
        )
        XCTAssertLessThanOrEqual(
            frames.quotaRows[0].quotaDetail.maxX,
            overview.bounds.maxX - OpenCodexCardLayout.horizontalInset
        )
        XCTAssertLessThanOrEqual(
            frames.quotaRows[1].quotaDetail.maxX,
            overview.bounds.maxX - OpenCodexCardLayout.horizontalInset
        )
        XCTAssertTrue(quotaViews.allSatisfy { $0.frame.maxX <= overview.bounds.maxX })

        let longWindows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: String(repeating: windows[0].label + " ", count: 8),
                daysText: windows[0].daysText,
                reset: String(repeating: "2d0h ", count: 8),
                durationSeconds: windows[0].durationSeconds
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: String(repeating: windows[1].label + " ", count: 8),
                daysText: windows[1].daysText,
                reset: String(repeating: "7d0h ", count: 8),
                durationSeconds: windows[1].durationSeconds
            )
        ]
        controller.update(
            snapshot: .official(
                "OpenAI Official",
                45,
                windows[1].label,
                windows[1].reset,
                date,
                windows: longWindows
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )
        let longOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let longQuotaViews = allControls(of: longOverview, as: AccountMarqueeView.self)
            .filter { view in
                let value = view.accountLabel.stringValue
                return value == longWindows[0].label
                    || value == longWindows[1].label
                    || value.contains("2d0h")
                    || value.contains("7d0h")
            }
        XCTAssertEqual(longQuotaViews.count, 4)
        XCTAssertTrue(longQuotaViews.allSatisfy { $0.isScrollable })
        XCTAssertTrue(longQuotaViews.allSatisfy { $0.frame.maxX <= longOverview.bounds.maxX })

        let reserve = LunaReserveQuota(status: .available, remaining: 45, reset: "1h30m")
        XCTAssertEqual(reserve.menuTitleText, "🌙 Luna Reserve")
        XCTAssertEqual(reserve.menuSubtitleText, "1h30m")
        controller.update(
            snapshot: .official(
                "OpenAI Official",
                45,
                windows[1].label,
                windows[1].reset,
                date,
                windows: windows,
                lunaReserve: reserve
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )
        let reserveOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let reserveFrames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesLunaReserve: true
        )
        XCTAssertEqual(reserveOverview.bounds.size, reserveFrames.cardSize)
        XCTAssertEqual(
            allControls(of: reserveOverview, as: QuotaProgressView.self).map(\.percentage),
            [80, 45, 45]
        )
        XCTAssertNotNil(
            allControls(of: reserveOverview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == reserve.menuTitleText
            }
        )
        XCTAssertNotNil(
            allControls(of: reserveOverview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == reserve.menuSubtitleText
            }
        )

        let unavailableReserve = LunaReserveQuota(status: .unavailable, remaining: nil, reset: nil)
        XCTAssertEqual(unavailableReserve.menuTitleText, "🌙 Luna Reserve")
        XCTAssertEqual(unavailableReserve.menuSubtitleText, "Luna Reserve temporarily unavailable")
        controller.update(
            snapshot: .official(
                "OpenAI Official",
                45,
                windows[1].label,
                windows[1].reset,
                date,
                windows: windows,
                lunaReserve: unavailableReserve
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )
        let unavailableOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let unavailableFrames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesLunaReserve: true,
            includesLunaReserveProgress: false
        )
        XCTAssertEqual(unavailableOverview.bounds.size, unavailableFrames.cardSize)
        XCTAssertEqual(
            allControls(of: unavailableOverview, as: QuotaProgressView.self).map(\.percentage),
            [80, 45]
        )
        XCTAssertNotNil(
            allControls(of: unavailableOverview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == unavailableReserve.menuTitleText
            }
        )
        XCTAssertNotNil(
            allControls(of: unavailableOverview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == unavailableReserve.menuSubtitleText
            }
        )

        let exhaustedWindows = [
            OfficialQuotaWindow(
                kind: windows[0].kind,
                remaining: 0,
                label: windows[0].label,
                daysText: windows[0].daysText,
                reset: windows[0].reset,
                durationSeconds: windows[0].durationSeconds,
                resetAt: windows[0].resetAt
            ),
            windows[1]
        ]
        let exhaustedSnapshot = Snapshot.official(
            "OpenAI Official",
            45,
            exhaustedWindows[1].label,
            exhaustedWindows[1].reset,
            date,
            windows: exhaustedWindows,
            lunaReserve: reserve
        )
        controller.update(
            snapshot: exhaustedSnapshot,
            refreshDate: date,
            menuInput: makeInput(lunaReserveDisplayMode: .whenQuotaExhausted),
            settings: settings
        )
        let thresholdOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        XCTAssertEqual(
            allControls(of: thresholdOverview, as: QuotaProgressView.self).map(\.percentage),
            [0, 45, 45]
        )
        XCTAssertNotNil(
            allControls(of: thresholdOverview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == reserve.menuTitleText
            }
        )

        controller.update(
            snapshot: exhaustedSnapshot,
            refreshDate: date,
            menuInput: makeInput(
                lunaReserveDisplayMode: .whenQuotaExhausted,
                lunaReserveHideExhaustedQuota: true
            ),
            settings: settings
        )
        let hiddenExhaustedOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        XCTAssertEqual(
            allControls(of: hiddenExhaustedOverview, as: QuotaProgressView.self).map(\.percentage),
            [45, 45]
        )
        XCTAssertFalse(
            allControls(of: hiddenExhaustedOverview, as: NSTextField.self)
                .contains { $0.stringValue == "0%" }
        )
        XCTAssertNotNil(
            allControls(of: hiddenExhaustedOverview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == reserve.menuTitleText
            }
        )

        controller.update(
            snapshot: exhaustedSnapshot,
            refreshDate: date,
            menuInput: makeInput(
                lunaReserveDisplayMode: .disabled,
                lunaReserveHideExhaustedQuota: true
            ),
            settings: settings
        )
        let disabledOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        XCTAssertEqual(
            allControls(of: disabledOverview, as: QuotaProgressView.self).map(\.percentage),
            [0, 45]
        )
        XCTAssertFalse(
            allControls(of: disabledOverview, as: AccountMarqueeView.self).contains {
                $0.accountLabel.stringValue == reserve.menuTitleText
            }
        )
    }

    func testOfficialCodexMenuCardOmitsQuotaProgressViewsWhenProgressBarIsHidden() throws {
        LunaReserveUserFacing.testOverride = true
        defer { LunaReserveUserFacing.testOverride = nil }
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        let input = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: OpenAIAccountPresentation(email: "person@example.com", subscription: .proFiveX),
            statusLinks: [],
            showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false,
            showStatusMenu: false,
            lunaReserveDisplayMode: .always,
            lunaReserveHideExhaustedQuota: false
        )
        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true,
            showQuotaProgressBar: false
        )
        let date = Date()
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000,
                resetAt: date.addingTimeInterval(2 * 86_400)
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800,
                resetAt: date.addingTimeInterval(7 * 86_400)
            )
        ]
        controller.start(
            snapshot: .official(
                "OpenAI Official",
                45,
                tr(.keyResponseParsers7DayQuota2),
                "1h30m",
                date,
                windows: windows
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )

        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let frames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesQuotaProgress: false
        )
        XCTAssertEqual(overview.bounds.size, frames.cardSize)
        XCTAssertTrue(allControls(of: overview, as: QuotaProgressView.self).isEmpty)
        let withProgressHeight = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesQuotaProgress: true
        ).cardSize.height
        XCTAssertEqual(
            frames.cardSize.height + 2 * (
                OpenCodexCardLayout.quotaProgressRowHeight - OpenCodexCardLayout.lunaReserveNoProgressRowHeight
            ),
            withProgressHeight
        )
        let percentageLabels = allControls(of: overview, as: NSTextField.self)
            .filter { $0.stringValue == "80%" || $0.stringValue == "45%" }
        XCTAssertEqual(percentageLabels.count, 2)
        XCTAssertTrue(
            percentageLabels.allSatisfy {
                $0.frame.height == OpenCodexCardLayout.bankedResetTextBandAmountHeight
            }
        )
    }

    func testOfficialCodexMenuCardRendersBankedResetSummaryAndDetailRowsWithoutReserve() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        let input = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: OpenAIAccountPresentation(email: "person@example.com", subscription: .proFiveX),
            statusLinks: [],
            showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false,
            showStatusMenu: false,
            lunaReserveDisplayMode: .always
        )
        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true
        )
        let date = Date()
        controller.bankedResetCountdownNowForTesting = date
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        let earlier = date.addingTimeInterval(6 * 3_600)
        let later = date.addingTimeInterval((1 * 86_400) + (4 * 3_600))
        let earlierRemaining = try XCTUnwrap(
            CodexBankedResetFormatting.remaining(until: earlier, now: date)
        )
        let laterRemaining = try XCTUnwrap(
            CodexBankedResetFormatting.remaining(until: later, now: date)
        )
        XCTAssertTrue(earlierRemaining.isWarning)
        XCTAssertFalse(laterRemaining.isWarning)
        let bankedReset = CodexBankedReset(cards: [
                CodexBankedResetCard(
                    id: "earlier",
                    resetType: "codex_rate_limits",
                    titleText: tr(.keyCodexBankedResetFullResetTitle),
                    windowText: tr(.keyCodexBankedResetFullResetWindow),
                    expiresAt: earlier,
                    expiresText: CodexBankedResetFormatting.expiryText(
                        for: earlier,
                        relativeTo: date
                    ),
                    remainingText: earlierRemaining.text,
                    remainingIsWarning: earlierRemaining.isWarning
                ),
                CodexBankedResetCard(
                    id: "later",
                    resetType: "codex_rate_limits",
                    titleText: tr(.keyCodexBankedResetFullResetTitle),
                    windowText: tr(.keyCodexBankedResetFullResetWindow),
                    expiresAt: later,
                    expiresText: CodexBankedResetFormatting.expiryText(
                        for: later,
                        relativeTo: date
                    ),
                    remainingText: laterRemaining.text,
                    remainingIsWarning: laterRemaining.isWarning
                )
            ])
        let ticketMetrics = bankedReset.cards.map {
            OpenCodexTicketTextMetrics(
                titleWidth: ceil(($0.titleText as NSString).size(withAttributes: [
                    .font: NSFont.systemFont(ofSize: OpenCodexCardLayout.quotaDetailPointSize, weight: .medium)
                ]).width) + 4,
                windowWidth: ceil((($0.windowText ?? "") as NSString).size(withAttributes: [
                    .font: NSFont.systemFont(ofSize: OpenCodexCardLayout.quotaResetPointSize, weight: .regular)
                ]).width) + 4,
                resetWidth: ceil((($0.expiresText ?? "") as NSString).size(withAttributes: [
                    .font: NSFont.systemFont(ofSize: OpenCodexCardLayout.quotaResetPointSize, weight: .regular)
                ]).width) + 4,
                amountWidth: ceil((($0.remainingText ?? "") as NSString).size(withAttributes: [
                    .font: NSFont.monospacedDigitSystemFont(ofSize: OpenCodexCardLayout.quotaDetailPointSize, weight: .medium)
                ]).width) + 4
            )
        }

        controller.start(
            snapshot: .official(
                "OpenAI Official",
                45,
                windows[1].label,
                windows[1].reset,
                date,
                windows: windows,
                lunaReserve: LunaReserveQuota(status: .available, remaining: 61, reset: "2h"),
                bankedReset: bankedReset,
                resetForecast: .demo(updatedAt: date)
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )

        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let frames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesBankedReset: true,
            bankedResetCardCount: 2,
            bankedResetTicketMetrics: ticketMetrics
        )
        XCTAssertEqual(overview.bounds.size, frames.cardSize)
        XCTAssertEqual(
            allControls(of: overview, as: QuotaProgressView.self).map(\.percentage),
            [80, 45]
        )
        let labels = allControls(of: overview, as: NSTextField.self).map(\.stringValue)
        XCTAssertTrue(labels.contains("80%"))
        XCTAssertTrue(labels.contains("45%"))
        XCTAssertFalse(labels.contains("2%"))
        XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetTitle)))
        XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetProbabilityPrefix)))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetProbabilitySource)))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetProbability24h)))
        XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetProbability48hFormat, arguments: ["42%"])))
        XCTAssertTrue(labels.contains("24%"))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetConfidencePrefix)))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetConfidenceLow)))
        XCTAssertFalse(
            allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.confidence" }
        )
        XCTAssertFalse(
            allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.confidencePrefix" }
        )
        XCTAssertFalse(labels.contains("--%"))
        XCTAssertFalse(allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.probabilitySeparator" })
        XCTAssertFalse(labels.contains { $0.contains("…") || $0.hasSuffix("...") })
        let largeAmounts = allControls(of: overview, as: NSTextField.self).filter {
            $0.font?.pointSize == OpenCodexCardLayout.quotaAmountPointSize
        }
        XCTAssertTrue(largeAmounts.contains { $0.stringValue == "2" })
        XCTAssertFalse(
            allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.badge" }
        )
        let countField = try XCTUnwrap(
            allControls(of: overview, as: NSTextField.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.count"
            }
        )
        XCTAssertEqual(countField.stringValue, "2")
        XCTAssertEqual(
            countField.font?.pointSize,
            OpenCodexCardLayout.quotaAmountPointSize
        )
        XCTAssertEqual(countField.alignment, .right)
        XCTAssertEqual(
            countField.frame.height,
            OpenCodexCardLayout.bankedResetTextBandAmountHeight,
            accuracy: 0.001
        )
        let chromes = allControls(of: overview, as: NSView.self).filter {
            $0.identifier?.rawValue == "codex.bankedReset.chrome"
        }
        XCTAssertEqual(chromes.count, 2)
        XCTAssertEqual(chromes[0].frame.width, chromes[1].frame.width, accuracy: 0.001)
        XCTAssertEqual(chromes[0].frame.width, frames.bankedResetDetailRows[0].chrome.width)
        XCTAssertEqual(chromes.map(\.frame), frames.bankedResetDetailRows.map(\.chrome))
        XCTAssertEqual(
            labels.filter { $0 == tr(.keyCodexBankedResetFullResetTitle) }.count,
            2
        )
        XCTAssertFalse(labels.contains { $0.contains("完全重置（") || $0.contains("Full Reset (weekly") })
        XCTAssertEqual(
            labels.filter { $0 == tr(.keyCodexBankedResetFullResetWindow) }.count,
            2
        )
        XCTAssertTrue(labels.contains(bankedReset.cards[0].expiresText ?? ""))
        XCTAssertTrue(labels.contains(bankedReset.cards[1].expiresText ?? ""))
        XCTAssertTrue(labels.contains(earlierRemaining.text))
        XCTAssertTrue(labels.contains(laterRemaining.text))
        XCTAssertFalse(labels.contains { $0.contains("GMT") })
        let remainingFields = allControls(of: overview, as: NSTextField.self).filter {
            $0.identifier?.rawValue == "codex.bankedReset.remaining"
        }
        XCTAssertEqual(remainingFields.map(\.stringValue), [
            earlierRemaining.text,
            laterRemaining.text
        ])
        XCTAssertFalse(remainingFields.contains { $0.stringValue.contains("剩余") })
        XCTAssertFalse(remainingFields.contains { $0.stringValue.contains("剩餘") })
        XCTAssertFalse(remainingFields.contains { $0.stringValue.contains("Remaining") })
        XCTAssertEqual(remainingFields[0].textColor, NSColor.systemOrange)
        XCTAssertEqual(remainingFields[1].textColor, NSColor.labelColor)
        XCTAssertEqual(
            remainingFields[0].frame.midY,
            frames.bankedResetDetailRows[0].amount.midY,
            accuracy: 1
        )
        XCTAssertEqual(
            remainingFields[1].frame.midY,
            frames.bankedResetDetailRows[1].amount.midY,
            accuracy: 1
        )
        XCTAssertEqual(
            allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).count,
            1
        )
        let prefix48 = try XCTUnwrap(
            allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.forecastSubtitle"
            }
        )
        let large24 = try XCTUnwrap(
            allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.probability24hAmount"
            }
        )
        XCTAssertEqual(large24.stringValue, "24%")
        XCTAssertEqual(large24.font?.pointSize, OpenCodexCardLayout.quotaAmountPointSize)
        let styled24 = large24.attributedStringValue
        XCTAssertEqual((styled24.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize,
                       OpenCodexCardLayout.quotaAmountPointSize)
        XCTAssertEqual((styled24.attribute(.font, at: styled24.length - 1, effectiveRange: nil) as? NSFont)?.pointSize,
                       OverviewNumericTextView.currencySymbolFont(for: try XCTUnwrap(large24.font)).pointSize)
        XCTAssertEqual(large24.alignment, .right)
        XCTAssertEqual(
            large24.frame.height,
            OpenCodexCardLayout.bankedResetTextBandAmountHeight,
            accuracy: 0.001
        )
        XCTAssertEqual(
            frames.quotaRows[0].amount.height,
            OpenCodexCardLayout.bankedResetTextBandAmountHeight,
            accuracy: 0.001
        )
        XCTAssertFalse(
            allControls(of: overview, as: NSTextField.self).contains {
                $0.identifier?.rawValue == "codex.bankedReset.officialHint"
            }
        )
        XCTAssertFalse(
            allControls(of: overview, as: QuotaProgressView.self).contains {
                $0.identifier?.rawValue == "codex.bankedReset.officialCountdownProgress"
            }
        )
        XCTAssertFalse(
            allControls(of: overview, as: NSTextField.self).map(\.stringValue).contains(
                tr(.keyCodexBankedResetOfficialHintNoTime)
            )
        )
        XCTAssertFalse(
            allControls(of: overview, as: NSTextField.self).map(\.stringValue).contains(
                tr(.keyCodexBankedResetOfficialHintTime)
            )
        )
        XCTAssertFalse(
            allControls(of: overview, as: NSView.self).contains { view in
                view is QuotaProgressView
                    && overview.convert(view.bounds, from: view).intersects(overview.convert(large24.bounds, from: large24))
                    && abs(overview.convert(view.bounds, from: view).minY - overview.convert(large24.bounds, from: large24).minY) < 1
            }
        )
        assertBankedResetForecastSubtitleFullyVisible(
            prefix48.accountLabel,
            expected: tr(.keyCodexBankedResetProbability48hFormat, arguments: ["42%"])
        )
        let firstChrome = try XCTUnwrap(chromes.first)
        let resetTitle = try XCTUnwrap(
            allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == tr(.keyCodexBankedResetTitle)
            }
        )
        let probabilityTitle = try XCTUnwrap(
            allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == tr(.keyCodexBankedResetProbabilityPrefix)
            }
        )
        XCTAssertGreaterThan(resetTitle.frame.minY, firstChrome.frame.maxY)
        let nearestExpiry = try XCTUnwrap(
            allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.nearestExpiry"
            }
        )
        let expectedNearest = try XCTUnwrap(
            CodexBankedResetFormatting.nearestExpiryText(cards: bankedReset.cards)
        )
        XCTAssertEqual(nearestExpiry.accountLabel.stringValue, expectedNearest)
        XCTAssertNotEqual(expectedNearest, bankedReset.cards[0].expiresText)
        XCTAssertFalse(expectedNearest.hasSuffix("到期"))
        XCTAssertEqual(nearestExpiry.accountLabel.textColor, NSColor.secondaryLabelColor)
        XCTAssertLessThan(nearestExpiry.frame.maxY, resetTitle.frame.minY)
        XCTAssertGreaterThan(nearestExpiry.frame.minY, firstChrome.frame.maxY)
        let probabilityMetrics = try XCTUnwrap(frames.bankedResetForecastMetrics)
        let cardSummary = try XCTUnwrap(frames.bankedResetSummaryRow)
        XCTAssertEqual(
            probabilityMetrics.minY - cardSummary.quotaDetail.maxY,
            OpenCodexCardLayout.metrics.subsectionSpacing,
            accuracy: 0.001
        )
        XCTAssertNil(frames.bankedResetForecastConfidence)
        XCTAssertEqual(frames.bankedResetProbabilityRow?.progress, .zero)
        assertBankedResetProbabilityLeadingAligned(in: overview, title: probabilityTitle, subtitle: prefix48)
        let tickets = allControls(of: overview, as: NSView.self).filter {
            $0.identifier?.rawValue == "codex.bankedReset.ticket"
        }
        XCTAssertEqual(tickets.count, 2)
        let firstTicket = try XCTUnwrap(tickets.first)
        let firstTitle = try XCTUnwrap(
            allControls(of: overview, as: NSTextField.self).first {
                $0.stringValue == tr(.keyCodexBankedResetFullResetTitle)
                    && abs($0.frame.minY - frames.bankedResetDetailRows[0].quotaDetail.minY) < 0.5
            }
        )
        let firstWindow = try XCTUnwrap(
            allControls(of: overview, as: NSTextField.self).first {
                $0.stringValue == tr(.keyCodexBankedResetFullResetWindow)
                    && abs($0.frame.minY - frames.bankedResetDetailRows[0].window.minY) < 0.5
            }
        )
        let firstExpiry = try XCTUnwrap(
            allControls(of: overview, as: NSTextField.self).first {
                $0.stringValue == (bankedReset.cards[0].expiresText ?? "")
            }
        )
        let firstAmount = try XCTUnwrap(
            remainingFields.first { $0.stringValue == earlierRemaining.text }
        )
        XCTAssertEqual(
            firstTicket.frame.midY,
            (
                min(firstTitle.frame.minY, firstWindow.frame.minY, firstExpiry.frame.minY, firstAmount.frame.minY)
                    + max(firstTitle.frame.maxY, firstWindow.frame.maxY, firstExpiry.frame.maxY, firstAmount.frame.maxY)
            ) / 2,
            accuracy: 1
        )
        if firstChrome.frame.height == OpenCodexCardLayout.bankedResetDetailRowHeight {
            XCTAssertEqual(
                firstAmount.frame.maxY - firstAmount.firstBaselineOffsetFromTop,
                firstWindow.frame.maxY - firstWindow.firstBaselineOffsetFromTop,
                accuracy: 0.001
            )
        } else {
            XCTAssertLessThanOrEqual(firstAmount.frame.maxY, firstExpiry.frame.minY)
        }
        XCTAssertEqual(
            firstAmount.frame.maxX,
            firstChrome.frame.maxX - OpenCodexCardLayout.bankedResetChromeInset,
            accuracy: 0.001
        )
        XCTAssertFalse(labels.contains { $0.contains("🌙") })
        XCTAssertFalse(labels.contains(tr(.keyLunaReserveTitle)))
        XCTAssertEqual(controller.menuBarPrimaryTextForTesting, "80%")

        controller.update(
            snapshot: .official(
                "OpenAI Official",
                45,
                windows[1].label,
                windows[1].reset,
                date,
                windows: windows
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )
        let emptyOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let emptyFrames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows
        )
        XCTAssertEqual(emptyOverview.bounds.size, emptyFrames.cardSize)
        XCTAssertFalse(
            allControls(of: emptyOverview, as: NSTextField.self)
                .contains { $0.stringValue == tr(.keyCodexBankedResetTitle) }
        )
        XCTAssertEqual(
            allControls(of: emptyOverview, as: QuotaProgressView.self).map(\.percentage),
            [80, 45]
        )
    }

    func testOfficialCodexMenuCardCompactBankedResetShowsCountWithoutDetailCards() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        let input = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: OpenAIAccountPresentation(email: "person@example.com", subscription: .proFiveX),
            statusLinks: [],
            showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false,
            showStatusMenu: false,
            bankedResetDisplayMode: .compact
        )
        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true
        )
        let date = Date()
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        let earlier = date.addingTimeInterval(6 * 3_600)
        let bankedReset = CodexBankedReset(cards: [
                CodexBankedResetCard(
                    id: "earlier",
                    resetType: "codex_rate_limits",
                    titleText: tr(.keyCodexBankedResetFullResetTitle),
                    windowText: tr(.keyCodexBankedResetFullResetWindow),
                    expiresAt: earlier,
                    expiresText: CodexBankedResetFormatting.expiryText(
                        for: earlier,
                        relativeTo: date
                    ),
                    remainingText: "6h",
                    remainingIsWarning: true
                ),
                CodexBankedResetCard(
                    id: "later",
                    resetType: "codex_rate_limits",
                    titleText: tr(.keyCodexBankedResetFullResetTitle),
                    windowText: tr(.keyCodexBankedResetFullResetWindow),
                    expiresAt: earlier.addingTimeInterval(86_400),
                    expiresText: CodexBankedResetFormatting.expiryText(
                        for: earlier.addingTimeInterval(86_400),
                        relativeTo: date
                    ),
                    remainingText: "1d",
                    remainingIsWarning: false
                )
            ])

        controller.start(
            snapshot: .official(
                "OpenAI Official",
                45,
                windows[1].label,
                windows[1].reset,
                date,
                windows: windows,
                bankedReset: bankedReset,
                resetForecast: .demo(updatedAt: date)
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )

        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let frames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesBankedReset: true,
            bankedResetCardCount: 2,
            bankedResetDisplayMode: .compact
        )
        XCTAssertEqual(overview.bounds.size, frames.cardSize)
        XCTAssertTrue(frames.bankedResetDetailRows.isEmpty)
        let labels = allControls(of: overview, as: NSTextField.self).map(\.stringValue)
        XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetTitle)))
        XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetProbabilityPrefix)))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetProbabilitySource)))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetProbability24h)))
        XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetProbability48hFormat, arguments: ["42%"])))
        XCTAssertTrue(labels.contains("24%"))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetConfidencePrefix)))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetConfidenceLow)))
        XCTAssertTrue(labels.contains("2"))
        XCTAssertFalse(allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.probabilitySeparator" })
        XCTAssertFalse(labels.contains { $0.contains("…") || $0.hasSuffix("...") })
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetFullResetTitle)))
        XCTAssertFalse(allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.badge" })
        XCTAssertFalse(allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.ticket" })
        XCTAssertFalse(allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.chrome" })
        let countField = try XCTUnwrap(
            allControls(of: overview, as: NSTextField.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.count"
            }
        )
        XCTAssertEqual(countField.stringValue, "2")
        XCTAssertEqual(
            countField.font?.pointSize,
            OpenCodexCardLayout.quotaAmountPointSize
        )
        XCTAssertEqual(
            allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).count,
            1
        )
        let prefix48 = try XCTUnwrap(
            allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.forecastSubtitle"
            }
        )
        let large24 = try XCTUnwrap(
            allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.probability24hAmount"
            }
        )
        XCTAssertEqual(large24.stringValue, "24%")
        assertBankedResetForecastSubtitleFullyVisible(
            prefix48.accountLabel,
            expected: tr(.keyCodexBankedResetProbability48hFormat, arguments: ["42%"])
        )
        let probabilityTitle = try XCTUnwrap(
            allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == tr(.keyCodexBankedResetProbabilityPrefix)
            }
        )
        let resetTitle = try XCTUnwrap(
            allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == tr(.keyCodexBankedResetTitle)
            }
        )
        let nearestExpiry = try XCTUnwrap(
            allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.nearestExpiry"
            }
        )
        let expectedNearest = try XCTUnwrap(
            CodexBankedResetFormatting.nearestExpiryText(cards: bankedReset.cards)
        )
        XCTAssertEqual(nearestExpiry.accountLabel.stringValue, expectedNearest)
        XCTAssertEqual(
            expectedNearest,
            tr(
                .keyCodexBankedResetNearestExpiry,
                arguments: [
                    OfficialQuotaResetFormatter.bankedResetString(
                        for: earlier,
                        relativeTo: date
                    ) ?? ""
                ]
            )
        )
        XCTAssertNotEqual(expectedNearest, bankedReset.cards[0].expiresText)
        XCTAssertLessThan(nearestExpiry.frame.maxY, resetTitle.frame.minY)
        assertBankedResetProbabilityLeadingAligned(in: overview, title: probabilityTitle, subtitle: prefix48)
    }

    func testOfficialCodexMenuBankedResetForecastCopyFitsEveryBundledLanguage() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }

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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        let input = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: OpenAIAccountPresentation(email: "person@example.com", subscription: .proFiveX),
            statusLinks: [],
            showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false,
            showStatusMenu: false,
            lunaReserveDisplayMode: .always
        )
        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true
        )
        let date = Date()
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: "5h",
                daysText: "5h",
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: "7d",
                daysText: "7d",
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        let bankedReset = CodexBankedReset(cards: [
            CodexBankedResetCard(
                id: "card",
                resetType: "codex_rate_limits",
                titleText: "Reset",
                windowText: "Window",
                expiresAt: date.addingTimeInterval(3_600),
                expiresText: "later",
                remainingText: "1h",
                remainingIsWarning: false
            )
        ])
        let subtitleFont = OpenCodexCardLayout.bankedResetForecastSubtitleFont
        let numericFont = OpenCodexCardLayout.bankedResetForecastNumericFont
        for language in AppLanguage.allCases where language != .system {
            AppLanguage.selected = language
            controller.start(
                snapshot: .official(
                    "OpenAI Official",
                    45,
                    windows[1].label,
                    windows[1].reset,
                    date,
                    windows: windows,
                    bankedReset: bankedReset,
                    resetForecast: .demo(updatedAt: date)
                ),
                refreshDate: date,
                menuInput: input,
                settings: settings
            )
            let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
            let title = try XCTUnwrap(allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.accountLabel.stringValue == tr(.keyCodexBankedResetProbabilityPrefix)
            })
            let primary = try XCTUnwrap(allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).first)
            XCTAssertEqual(primary.stringValue, "24%", language.rawValue)
            XCTAssertEqual(primary.alignment, .right)
            let expectedText = tr(.keyCodexBankedResetProbability48hFormat, arguments: ["42%"])
            let marquee = try XCTUnwrap(allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.forecastSubtitle"
            })
            XCTAssertEqual(marquee.accountLabel.stringValue, expectedText)
            XCTAssertEqual(allControls(of: overview, as: AccountMarqueeView.self).filter {
                $0.identifier?.rawValue == "codex.bankedReset.forecastSubtitle"
            }.count, 1)
            XCTAssertFalse(allControls(of: overview, as: NSView.self).contains {
                ["codex.bankedReset.probability48hPrefix", "codex.bankedReset.probability48h"].contains($0.identifier?.rawValue ?? "")
            })
            XCTAssertLessThanOrEqual(marquee.frame.maxX, primary.frame.maxX)
            assertBankedResetProbabilityLeadingAligned(in: overview, title: title, subtitle: marquee)
            controller.menuWillOpen(controller.statusMenuForTesting)
            for probability in [CodexResetProbability.percent(35), .percent(0), .percent(100), .unavailable] {
                var forecast = CodexResetForecast.demo(updatedAt: date)
                forecast.probability48h = probability
                controller.update(snapshot: .official("OpenAI Official", 45, windows[1].label, windows[1].reset,
                    date, windows: windows, bankedReset: bankedReset, resetForecast: forecast),
                    refreshDate: date, menuInput: input, settings: settings)
                XCTAssertTrue(controller.menuItemsForTesting.first?.view === overview)
                XCTAssertTrue(allControls(of: overview, as: AccountMarqueeView.self).first {
                    $0.identifier?.rawValue == "codex.bankedReset.forecastSubtitle"
                } === marquee)
                XCTAssertEqual(marquee.accountLabel.stringValue, tr(.keyCodexBankedResetProbability48hFormat, arguments: [probability.displayText]))
            }
            controller.menuDidClose(controller.statusMenuForTesting)
            XCTAssertFalse(allControls(of: overview, as: NSTextField.self).contains {
                $0.identifier?.rawValue == "codex.bankedReset.probability24hPrefix"
                    || $0.identifier?.rawValue == "codex.bankedReset.probability24h"
            })
            let titleLink = try XCTUnwrap(bankedResetTitleLink(in: overview))
            XCTAssertEqual(titleLink.stringValue, tr(.keyCodexBankedResetProbabilityPrefix))
            XCTAssertTrue(titleLink.hoverHint.contains("codex-reset.com"))
            XCTAssertNotNil(titleLink.onActivate)
            XCTAssertEqual(primary.hoverHint, "")
            XCTAssertNil(primary.onActivate)
        }
    }

    func testOfficialCodexMenuProbabilityBlockKeepsPlaceholdersWhenForecastIsMissingOrPartial() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        let date = Date()
        let bankedReset = CodexBankedReset(cards: [
            CodexBankedResetCard(
                id: "card",
                resetType: "codex_rate_limits",
                titleText: tr(.keyCodexBankedResetFullResetTitle),
                windowText: tr(.keyCodexBankedResetFullResetWindow),
                expiresAt: date.addingTimeInterval(3_600),
                expiresText: "later",
                remainingText: "1h",
                remainingIsWarning: false
            )
        ])
        let cases: [(String, CodexResetForecast, String, Bool, String, Bool)] = [
            ("unavailable", .unavailable, "--%", false, "--%", false),
            (
                "missing-24h",
                CodexResetForecast(
                    probability24h: .unavailable,
                    probability48h: .percent(35),
                    confidence: .high,
                    updatedAt: date,
                    isCached: false
                ),
                "--%",
                false,
                "35%",
                true
            ),
            (
                "missing-48h",
                CodexResetForecast(
                    probability24h: .percent(20),
                    probability48h: .unavailable,
                    confidence: .medium,
                    updatedAt: date,
                    isCached: false
                ),
                "20%",
                true,
                "--%",
                false
            )
        ]

        for (name, forecast, largeText, largeAnimates, text48, _) in cases {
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
                    iconChanged: { _ in }
                )
            )
            defer { controller.teardown() }
            controller.start(
                snapshot: .official(
                    "OpenAI Official",
                    45,
                    windows[1].label,
                    windows[1].reset,
                    date,
                    windows: windows,
                    bankedReset: bankedReset,
                    resetForecast: forecast
                ),
                refreshDate: date,
                menuInput: StatusItemController.MenuInput(
                    choices: [],
                    quickSwitchSummaries: [:],
                    activeClient: .codex,
                    openAIAccount: nil,
                    statusLinks: [],
                    showQuickSwitchMenu: false,
                    showOpenChatGPTMenu: false,
                    showOpenCCSwitchMenu: false,
                    showStatusMenu: false
                ),
                settings: StatusItemController.MenuBarSettings(
                    showIcon: true,
                    showAmount: true,
                    showReset: true,
                    horizontalPadding: 6,
                    keepMenuOpenAfterRefresh: true
                )
            )
            let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view, name)
            let labels = allControls(of: overview, as: NSTextField.self).map(\.stringValue)
            XCTAssertTrue(labels.contains(tr(.keyResponseParsers5HourQuota)), name)
            XCTAssertTrue(labels.contains(tr(.keyResponseParsers7DayQuota2)), name)
            XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetTitle)), name)
            XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetProbabilityPrefix)), name)
            XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetConfidencePrefix)), name)
            XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetConfidenceHigh)), name)
            XCTAssertEqual(
                allControls(of: overview, as: QuotaProgressView.self).map(\.percentage),
                [80, 45],
                name
            )
            let largeFields = allControls(of: overview, as: NSTextField.self).filter {
                $0.identifier?.rawValue == "codex.bankedReset.probability24hAmount"
            }
            XCTAssertEqual(largeFields.map(\.stringValue), [largeText], name)
            let largeNumeric = allControls(of: overview, as: OverviewNumericTextView.self).filter {
                $0.identifier?.rawValue == "codex.bankedReset.probability24hAmount"
            }
            XCTAssertEqual(largeNumeric.count, 0, name)
            let primaryLink = allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.probability24hAmount"
            }
            XCTAssertEqual(primaryLink != nil, largeAnimates, name)
            let amountField = try XCTUnwrap(allControls(of: overview, as: HoverLinkTextField.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.probability24hAmount"
            }, name)
            let titleLink = try XCTUnwrap(bankedResetTitleLink(in: overview), name)
            XCTAssertTrue(titleLink.hoverHint.contains("codex-reset.com"), name)
            XCTAssertNotNil(titleLink.onActivate, name)
            XCTAssertNotNil(titleLink.forecastTooltipContent, name)
            XCTAssertEqual(amountField.hoverHint, "", name)
            XCTAssertNil(amountField.onActivate, name)
            XCTAssertNil(amountField.forecastTooltipContent, name)
            let drawingStyle = try XCTUnwrap(amountField.attributedStringValue.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle, name)
            XCTAssertEqual(drawingStyle.alignment, .right, name)
            XCTAssertEqual(largeFields[0].font?.pointSize, OpenCodexCardLayout.quotaAmountPointSize, name)
            XCTAssertEqual(largeFields[0].alignment, .right, name)
            if let primaryLink {
                XCTAssertNil(primaryLink.sample?.progressPercentage, name)
            }
            let small24Numeric = allControls(of: overview, as: OverviewNumericTextView.self).filter {
                $0.identifier?.rawValue == "codex.bankedReset.probability24h"
            }
            XCTAssertEqual(small24Numeric.count, 0, name)
            let small48Numeric = allControls(of: overview, as: OverviewNumericTextView.self).filter {
                $0.identifier?.rawValue == "codex.bankedReset.probability48h"
            }
            XCTAssertEqual(small48Numeric.count, 0, name)
            XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetProbability48hFormat, arguments: [text48])), name)
            let prefix48 = try XCTUnwrap(
                allControls(of: overview, as: AccountMarqueeView.self).first {
                    $0.identifier?.rawValue == "codex.bankedReset.forecastSubtitle"
                }
            )
            let probabilityTitle = try XCTUnwrap(
                allControls(of: overview, as: AccountMarqueeView.self).first {
                    $0.accountLabel.stringValue == tr(.keyCodexBankedResetProbabilityPrefix)
                },
                name
            )
            let resetTitle = try XCTUnwrap(
                allControls(of: overview, as: AccountMarqueeView.self).first {
                    $0.accountLabel.stringValue == tr(.keyCodexBankedResetTitle)
                },
                name
            )
            XCTAssertGreaterThan(overview.convert(prefix48.bounds, from: prefix48).minY, overview.convert(resetTitle.bounds, from: resetTitle).maxY, name)
            XCTAssertEqual(
                allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).count,
                largeAnimates ? 1 : 0,
                name
            )
        }
    }

    func testOfficialCodexMenuProbabilityBlockSwitchesToOfficialSignalPresentation() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        let date = Date()
        let bankedReset = CodexBankedReset(cards: [
            CodexBankedResetCard(
                id: "card",
                resetType: "codex_rate_limits",
                titleText: tr(.keyCodexBankedResetFullResetTitle),
                windowText: tr(.keyCodexBankedResetFullResetWindow),
                expiresAt: date.addingTimeInterval(3_600),
                expiresText: "later",
                remainingText: "1h",
                remainingIsWarning: false
            )
        ])
        let cases: [(
            String,
            CodexResetForecast,
            String,
            String,
            Bool,
            Bool
        )] = [
            (
                "signal-percent",
                CodexResetForecast(
                    probability24h: .percent(20),
                    probability48h: .percent(35),
                    confidence: .low,
                    updatedAt: date,
                    isCached: false,
                    officialSignal: CodexResetOfficialSignal(probability: .percent(71))
                ),
                "71%",
                "codex.bankedReset.probabilitySignalAmount",
                true,
                false
            ),
            (
                "signal-fallback",
                CodexResetForecast(
                    probability24h: .percent(20),
                    probability48h: .percent(35),
                    confidence: .low,
                    updatedAt: date,
                    isCached: false,
                    officialSignal: .probabilityUnavailable
                ),
                tr(.keyCodexBankedResetHighProbability),
                "codex.bankedReset.probabilityHighLabel",
                false,
                false
            ),
            (
                "confirmed-reset",
                CodexResetForecast(
                    probability24h: .percent(20),
                    probability48h: .percent(35),
                    confidence: .high,
                    updatedAt: date,
                    isCached: false,
                    officialSignal: CodexResetOfficialSignal(probability: .percent(93)),
                    officialResetObservation: .observed
                ),
                "已重置",
                "codex.bankedReset.probabilityConfirmedLabel",
                false,
                true
            )
        ]

        for (name, forecast, largeText, largeIdentifier, usesNumeric, confirmed) in cases {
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
                    iconChanged: { _ in }
                )
            )
            defer { controller.teardown() }
            controller.start(
                snapshot: .official(
                    "OpenAI Official",
                    45,
                    windows[1].label,
                    windows[1].reset,
                    date,
                    windows: windows,
                    bankedReset: bankedReset,
                    resetForecast: forecast
                ),
                refreshDate: date,
                menuInput: StatusItemController.MenuInput(
                    choices: [],
                    quickSwitchSummaries: [:],
                    activeClient: .codex,
                    openAIAccount: nil,
                    statusLinks: [],
                    showQuickSwitchMenu: false,
                    showOpenChatGPTMenu: false,
                    showOpenCCSwitchMenu: false,
                    showStatusMenu: false
                ),
                settings: StatusItemController.MenuBarSettings(
                    showIcon: true,
                    showAmount: true,
                    showReset: true,
                    horizontalPadding: 6,
                    keepMenuOpenAfterRefresh: true
                )
            )
            let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view, name)
            let frames = OpenCodexCardLayout.frames(
                for: .quota,
                officialQuotaWindows: windows,
                includesBankedReset: true,
                bankedResetCardCount: 1
            )
            XCTAssertEqual(overview.bounds.size, frames.cardSize, name)
            XCTAssertNotNil(frames.bankedResetForecastMetrics, name)
            let labels = allControls(of: overview, as: NSTextField.self).map(\.stringValue)
            XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetProbabilityPrefix)), name)
            XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetProbabilitySource)), name)
            XCTAssertTrue(labels.contains(largeText), name)
            XCTAssertTrue(
                labels.contains(
                    confirmed
                        ? tr(.keyCodexBankedResetOfficialHintConfirmed)
                        : tr(.keyCodexBankedResetOfficialHintNoTime)
                ),
                name
            )
            XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetOfficialHintTime)), name)
            XCTAssertFalse(labels.contains("10/5"), name)
            XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetProbability24h)), name)
            XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetProbability48h)), name)
            XCTAssertFalse(labels.contains("20%"), name)
            XCTAssertFalse(labels.contains("35%"), name)
            XCTAssertFalse(labels.contains("83%"), name)
            XCTAssertFalse(labels.contains("93%"), name)
            XCTAssertFalse(
                allControls(of: overview, as: NSView.self).contains {
                    $0.identifier?.rawValue == "codex.bankedReset.probability24hPrefix"
                },
                name
            )
            XCTAssertFalse(
                allControls(of: overview, as: NSView.self).contains {
                    $0.identifier?.rawValue == "codex.bankedReset.probability48hPrefix"
                },
                name
            )
            XCTAssertFalse(
                allControls(of: overview, as: NSView.self).contains {
                    $0.identifier?.rawValue == "codex.bankedReset.probability24h"
                },
                name
            )
            let officialHint = try XCTUnwrap(
                allControls(of: overview, as: NSTextField.self).first {
                    $0.identifier?.rawValue == "codex.bankedReset.officialHint"
                },
                name
            )
            XCTAssertEqual(
                officialHint.stringValue,
                tr(
                    confirmed
                        ? .keyCodexBankedResetOfficialHintConfirmed
                        : .keyCodexBankedResetOfficialHintNoTime
                ),
                name
            )
            XCTAssertEqual(officialHint.textColor, NSColor.secondaryLabelColor, name)
            XCTAssertFalse(officialHint is HoverLinkTextField, name)
            XCTAssertFalse(
                allControls(of: overview, as: QuotaProgressView.self).contains {
                    $0.identifier?.rawValue == "codex.bankedReset.officialCountdownProgress"
                },
                name
            )
            XCTAssertFalse(
                allControls(of: overview, as: NSView.self).contains {
                    $0.identifier?.rawValue == "codex.bankedReset.probability24hAmount"
                },
                name
            )
            let amountLink = allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).first
            XCTAssertEqual(amountLink != nil, name == "signal-percent", name)
            let sourceLink = allControls(of: overview, as: HoverLinkTextField.self).first {
                $0.identifier?.rawValue == largeIdentifier
            }
            XCTAssertEqual(sourceLink != nil, !confirmed, name)
            let titleLink = bankedResetTitleLink(in: overview)
            XCTAssertEqual(titleLink != nil, !confirmed, name)
            if let titleLink {
                XCTAssertEqual(titleLink.stringValue, tr(.keyCodexBankedResetProbabilityPrefix), name)
                XCTAssertEqual(titleLink.forecastTooltipContent?.title, "官方重置信号", name)
                XCTAssertNotNil(titleLink.onActivate, name)
                XCTAssertTrue(titleLink.hoverHint.contains("codex-reset.com"), name)
                XCTAssertEqual(
                    titleLink.hoverHintDelay,
                    OpenCodexCardLayout.bankedResetProbabilityHoverHintDelay,
                    accuracy: 0.001,
                    name
                )
            }
            if let sourceLink {
                XCTAssertEqual(sourceLink.hoverHint, "", name)
                XCTAssertNil(sourceLink.onActivate, name)
                XCTAssertNil(sourceLink.forecastTooltipContent, name)
            }
            if let amountLink {
                XCTAssertEqual(amountLink.stringValue, largeText, name)
                XCTAssertEqual(
                    amountLink.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                    NSColor.labelColor,
                    name
                )
                if name == "signal-percent", let titleLink {
                    let host = try XCTUnwrap(overview as? MenuHoverLinkHostView, name)
                    controller.menuWillOpen(controller.statusMenuForTesting)
                    defer { controller.menuDidClose(controller.statusMenuForTesting) }
                    // The amount is inert, even when a card reconcile registers it with the host.
                    XCTAssertEqual(amountLink.interactionMode, .menuHosted, name)
                    XCTAssertFalse(amountLink.decoratesOnHover, name)
                    XCTAssertNil(amountLink.onActivate, name)
                    host.track(amountLink)
                    host.track(titleLink)
                    let amountHit = amountLink.visibleTextHitRect
                    host.forwardHover(atHostPoint: host.convert(NSPoint(x: amountHit.midX, y: amountHit.midY), from: amountLink))
                    XCTAssertNil(amountLink.attributedStringValue.attribute(.underlineStyle, at: 0, effectiveRange: nil), name)
                    XCTAssertEqual(
                        amountLink.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                        NSColor.labelColor,
                        name
                    )
                    XCTAssertFalse(titleLink.isHoverHintScheduled, name)
                    // Hovering the title turns it into a blue underlined link and schedules the bubble above it.
                    XCTAssertTrue(titleLink.opensHoverHintAbove, name)
                    let hit = titleLink.visibleTextHitRect
                    XCTAssertFalse(hit.isEmpty, name)
                    host.forwardHover(atHostPoint: host.convert(NSPoint(x: hit.midX, y: hit.midY), from: titleLink))
                    XCTAssertNotNil(titleLink.attributedStringValue.attribute(.underlineStyle, at: 0, effectiveRange: nil), name)
                    XCTAssertEqual(
                        titleLink.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                        NSColor.linkColor,
                        name
                    )
                    XCTAssertTrue(titleLink.isHoverHintScheduled, name)
                    host.forwardHover(atHostPoint: NSPoint(x: host.bounds.maxX - 1, y: host.bounds.midY))
                    XCTAssertNil(titleLink.attributedStringValue.attribute(.underlineStyle, at: 0, effectiveRange: nil), name)
                    XCTAssertEqual(
                        titleLink.attributedStringValue.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor,
                        NSColor.labelColor,
                        name
                    )
                    XCTAssertFalse(titleLink.isHoverHintScheduled, name)
                }
            }
            let largeFields = allControls(of: overview, as: NSTextField.self).filter {
                $0.identifier?.rawValue == largeIdentifier
            }
            XCTAssertEqual(largeFields.map(\.stringValue), [largeText], name)
            XCTAssertEqual(largeFields.first?.alignment, .right, name)
            let largeNumeric = allControls(of: overview, as: OverviewNumericTextView.self).filter {
                $0.identifier?.rawValue == largeIdentifier
            }
            XCTAssertEqual(largeNumeric.count, 0, name)
            XCTAssertEqual(
                allControls(of: overview, as: OverviewNumericHoverLinkTextField.self)
                    .filter { $0.identifier?.rawValue == largeIdentifier }.count,
                usesNumeric ? 1 : 0,
                name
            )
            if usesNumeric {
                XCTAssertEqual(
                    amountLink?.font?.pointSize,
                    OpenCodexCardLayout.quotaAmountPointSize,
                    name
                )
            } else {
                XCTAssertEqual(
                    largeFields[0].font,
                    OpenCodexCardLayout.bankedResetPrimaryLabelFont(for: largeText),
                    name
                )
            }
        }
    }

    func testOfficialCodexMenuShowsConfirmedResetWithoutCreditCards() throws {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let demo = DevelopmentBankedResetDemo.snapshot(mode: .confirmed, providerName: "OpenAI Official", date: now)
        let snapshot = Snapshot.official("OpenAI Official", demo.amount ?? 100, demo.unit ?? "quota", demo.message, now, windows: demo.officialQuotaWindows, bankedReset: nil, resetForecast: demo.resetForecast)
        let controller = StatusItemController(actions: StatusItemController.Actions(
            manualRefresh: {}, openDashboard: {}, openChatGPT: {}, openCCSwitch: {}, quit: {}, switchProvider: { _ in }, openProviderWebsite: {}, openStatusLink: { _ in }, iconChanged: { _ in }
        ))
        defer { controller.teardown() }
        controller.start(
            snapshot: snapshot,
            refreshDate: now,
            menuInput: StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex, openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false, showOpenCCSwitchMenu: false, showStatusMenu: false),
            settings: StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true, horizontalPadding: 6, keepMenuOpenAfterRefresh: true)
        )
        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let labels = allControls(of: overview, as: NSTextField.self)
        XCTAssertEqual(labels.first { $0.identifier?.rawValue == "codex.bankedReset.probabilityConfirmedLabel" }?.stringValue, demo.resetForecast.menuPrimaryDisplayText())
        XCTAssertEqual(labels.first { $0.identifier?.rawValue == "codex.bankedReset.officialHint" }?.stringValue, demo.resetForecast.officialHintText())
        XCTAssertFalse(allControls(of: overview, as: QuotaProgressView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.officialCountdownProgress" })
        XCTAssertFalse(labels.contains { $0.identifier?.rawValue == "codex.bankedReset.count" })
        let frames = OpenCodexCardLayout.frames(for: .quota, officialQuotaWindows: demo.officialQuotaWindows, includesBankedReset: false, includesBankedResetForecastMetrics: false, includesResetProbability: true)
        XCTAssertNotNil(frames.bankedResetProbabilityRow)
        XCTAssertNil(frames.bankedResetSummaryRow)
    }

    func testOfficialCodexMenuProbabilityBlockShowsDeadlineWithoutFabricatedProgress() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let target = now.addingTimeInterval(3_665)
        let bankedReset = CodexBankedReset(cards: [
            CodexBankedResetCard(
                id: "card",
                resetType: "codex_rate_limits",
                titleText: tr(.keyCodexBankedResetFullResetTitle),
                windowText: tr(.keyCodexBankedResetFullResetWindow),
                expiresAt: now.addingTimeInterval(3_600),
                expiresText: "later",
                remainingText: "1h",
                remainingIsWarning: false
            )
        ])
        let forecast = CodexResetForecast(
            probability24h: .percent(20),
            probability48h: .percent(35),
            confidence: .low,
            updatedAt: now,
            isCached: false,
            officialSignal: CodexResetOfficialSignal(
                probability: .percent(71),
                targetAt: target
            )
        )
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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }
        controller.bankedResetCountdownNowForTesting = now
        controller.overviewNumericReduceMotionForTesting = false
        controller.start(
            snapshot: .official(
                "OpenAI Official",
                45,
                windows[1].label,
                windows[1].reset,
                now,
                windows: windows,
                bankedReset: bankedReset,
                resetForecast: forecast
            ),
            refreshDate: now,
            menuInput: StatusItemController.MenuInput(
                choices: [],
                quickSwitchSummaries: [:],
                activeClient: .codex,
                openAIAccount: nil,
                statusLinks: [],
                showQuickSwitchMenu: false,
                showOpenChatGPTMenu: false,
                showOpenCCSwitchMenu: false,
                showStatusMenu: false
            ),
            settings: StatusItemController.MenuBarSettings(
                showIcon: true,
                showAmount: true,
                showReset: true,
                horizontalPadding: 6,
                keepMenuOpenAfterRefresh: true,
                displayTimeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3_600))
            )
        )
        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let labels = allControls(of: overview, as: NSTextField.self)
        let labelTexts = labels.map(\.stringValue)
        XCTAssertTrue(labelTexts.contains(tr(.keyCodexBankedResetWindowDeadlineCountdown)))
        XCTAssertFalse(labelTexts.contains(tr(.keyCodexBankedResetProbabilityPrefix)))
        XCTAssertFalse(labelTexts.contains(tr(.keyCodexBankedResetOfficialHintTime)))
        XCTAssertFalse(labelTexts.contains(tr(.keyCodexBankedResetOfficialHintNoTime)))
        let deadline = try XCTUnwrap(labels.first {
            $0.identifier?.rawValue == "codex.bankedReset.officialCountdownDeadline"
        })
        XCTAssertEqual(deadline.stringValue, "11/15 07:14 (GMT+8)")
        XCTAssertEqual(deadline.textColor, NSColor.secondaryLabelColor)
        XCTAssertFalse(labels.contains { $0.stringValue == "71%" })
        XCTAssertFalse(labelTexts.contains(tr(.keyCodexBankedResetProbability24h)))
        XCTAssertFalse(labelTexts.contains(tr(.keyCodexBankedResetProbability48h)))
        let countdown = try XCTUnwrap(
            allControls(of: overview, as: OverviewNumericTextView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.probabilityCountdownAmount"
            }
        )
        XCTAssertEqual(countdown.textField.stringValue, "1h1m")
        XCTAssertEqual(countdown.sample?.format, .remainingMinutes)
        XCTAssertEqual(countdown.sample?.value, 61)
        XCTAssertFalse(
            allControls(of: overview, as: QuotaProgressView.self).contains {
                $0.identifier?.rawValue == "codex.bankedReset.officialCountdownProgress"
            }
        )
        let frames = OpenCodexCardLayout.frames(
            for: .quota,
            officialQuotaWindows: windows,
            includesQuotaProgress: false,
            includesBankedReset: true,
            bankedResetCardCount: 1
        )
        let probabilityRow = try XCTUnwrap(
            frames.sectionLayouts.first { $0.id == .resetProbability }?.row
        )
        XCTAssertEqual(probabilityRow.progress, .zero)
        XCTAssertEqual(countdown.frame, probabilityRow.amount)
        let deadlineView = try XCTUnwrap(
            allControls(of: overview, as: AccountMarqueeView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.officialCountdownDeadline"
            }
        )
        XCTAssertEqual(deadlineView.frame.minY, probabilityRow.reset.minY, accuracy: 0.001)
        XCTAssertEqual(deadlineView.frame.height, probabilityRow.reset.height, accuracy: 0.001)
        XCTAssertEqual(allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).count, 0)
        let titleLink = try XCTUnwrap(bankedResetTitleLink(in: overview))
        XCTAssertNotNil(titleLink.onActivate)
        XCTAssertEqual(titleLink.forecastTooltipContent?.title, "重置窗口")
        XCTAssertEqual(
            titleLink.forecastTooltipContent?.body,
            "倒计时窗口结束前，Codex 官方会发放重置卡，或进行全局额度重置。"
        )
        XCTAssertEqual(
            titleLink.forecastTooltipContent?.disclaimer,
            "实际额度以官方接口为准。"
        )

        controller.menuWillOpen(controller.statusMenuForTesting)
        let window = NSWindow(contentRect: overview.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = overview
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil) }
        XCTAssertNotNil(controller.bankedResetCountdownTimerForTesting)
        controller.bankedResetCountdownNowForTesting = now.addingTimeInterval(1)
        controller.bankedResetCountdownTimerForTesting?.fire()
        XCTAssertEqual(countdown.textField.stringValue, "1h1m")
        XCTAssertEqual(countdown.sample?.value, 61)
        controller.bankedResetCountdownNowForTesting = now.addingTimeInterval(66)
        controller.bankedResetCountdownTimerForTesting?.fire()
        XCTAssertEqual(countdown.textField.stringValue, "59m")
        XCTAssertEqual(countdown.sample?.value, 59)
        XCTAssertTrue(countdown.isDigitRollingForTesting)
        XCTAssertTrue(countdown.isHostingVisibleForTesting)
        XCTAssertEqual(deadline.stringValue, "11/15 07:14 (GMT+8)")
        controller.menuDidClose(controller.statusMenuForTesting)
        XCTAssertNil(controller.bankedResetCountdownTimerForTesting)
    }

    func testOfficialCodexMenuProbabilityBlockShowsBottomFullWidthCountdownProgress() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let published = now.addingTimeInterval(-3_600)
        let target = now.addingTimeInterval(3_665)
        let bankedReset = CodexBankedReset(cards: [
            CodexBankedResetCard(
                id: "card",
                resetType: "codex_rate_limits",
                titleText: tr(.keyCodexBankedResetFullResetTitle),
                windowText: tr(.keyCodexBankedResetFullResetWindow),
                expiresAt: now.addingTimeInterval(3_600),
                expiresText: "later",
                remainingText: "1h",
                remainingIsWarning: false
            )
        ])
        let forecast = CodexResetForecast(
            probability24h: .percent(20),
            probability48h: .percent(35),
            confidence: .low,
            updatedAt: now,
            isCached: false,
            officialSignal: CodexResetOfficialSignal(
                probability: .percent(71),
                targetAt: target,
                publishedAt: published
            )
        )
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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }
        controller.bankedResetCountdownNowForTesting = now
        controller.overviewNumericReduceMotionForTesting = true
        let snapshot = Snapshot.official(
            "OpenAI Official",
            45,
            windows[1].label,
            windows[1].reset,
            now,
            windows: windows,
            bankedReset: bankedReset,
            resetForecast: forecast
        )
        let input = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: nil,
            statusLinks: [],
            showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false,
            showStatusMenu: false
        )
        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true,
            showQuotaProgressBar: false,
            displayTimeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3_600))
        )
        controller.start(
            snapshot: snapshot,
            refreshDate: now,
            menuInput: input,
            settings: settings
        )
        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let labels = allControls(of: overview, as: NSTextField.self)
        let labelTexts = labels.map(\.stringValue)
        XCTAssertTrue(labelTexts.contains(tr(.keyCodexBankedResetWindowDeadlineCountdown)))
        XCTAssertEqual(
            labels.first {
                $0.identifier?.rawValue == "codex.bankedReset.officialCountdownDeadline"
            }?.stringValue,
            "11/15 07:14 (GMT+8)"
        )
        XCTAssertFalse(labelTexts.contains(tr(.keyCodexBankedResetOfficialHintTime)))
        XCTAssertFalse(labelTexts.contains(tr(.keyCodexBankedResetOfficialHintNoTime)))
        XCTAssertFalse(labels.contains { $0.stringValue == "71%" })
        XCTAssertFalse(labelTexts.contains(tr(.keyCodexBankedResetProbability24h)))
        XCTAssertFalse(labelTexts.contains(tr(.keyCodexBankedResetProbability48h)))
        XCTAssertFalse(
            allControls(of: overview, as: NSTextField.self).contains {
                $0.identifier?.rawValue == "codex.bankedReset.officialHint"
            }
        )
        let countdown = try XCTUnwrap(
            allControls(of: overview, as: OverviewNumericTextView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.probabilityCountdownAmount"
            }
        )
        XCTAssertEqual(countdown.textField.stringValue, "1h1m")
        let progressViews = allControls(of: overview, as: QuotaProgressView.self)
        XCTAssertEqual(progressViews.count, 1)
        let bar = try XCTUnwrap(progressViews.first)
        XCTAssertEqual(bar.identifier?.rawValue, "codex.bankedReset.officialCountdownProgress")
        XCTAssertEqual(bar.fillOrigin, .leading)
        let expectedRemaining = 3_665.0 / (3_600.0 + 3_665.0) * 100
        XCTAssertEqual(bar.percentage, expectedRemaining, accuracy: 0.001)
        let probabilitySection = try XCTUnwrap(
            OpenCodexCardLayout.frames(
                for: .quota,
                officialQuotaWindows: windows,
                includesQuotaProgress: false,
                includesBankedReset: true,
                bankedResetCardCount: 1,
                includesBankedResetCountdownProgress: true
            ).sectionLayouts.first { $0.id == .resetProbability }
        )
        let row = try XCTUnwrap(probabilitySection.row)
        XCTAssertEqual(probabilitySection.height, OpenCodexCardLayout.quotaProgressRowHeight, accuracy: 0.001)
        XCTAssertEqual(row.progress.minX, OpenCodexCardLayout.horizontalInset, accuracy: 0.001)
        XCTAssertEqual(row.progress.width, OpenCodexCardLayout.contentWidth, accuracy: 0.001)
        XCTAssertEqual(row.progress.height, OpenCodexCardLayout.quotaProgressHeight, accuracy: 0.001)
        XCTAssertEqual(bar.frame, row.progress)
        // The bar owns its own row below the text band and is never shortened
        // to the amount's rendered width.
        XCTAssertGreaterThan(countdown.frame.minY, bar.frame.maxY)
        XCTAssertGreaterThan(row.reset.minY, bar.frame.maxY)
        XCTAssertGreaterThan(row.quotaDetail.minY, row.reset.maxY)
        XCTAssertGreaterThan(row.progress.maxX, row.amount.minX)
        XCTAssertEqual(row.progress.maxX, OpenCodexCardLayout.cardWidth - OpenCodexCardLayout.horizontalInset, accuracy: 0.001)
        XCTAssertEqual(allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).count, 0)
        let titleLink = try XCTUnwrap(bankedResetTitleLink(in: overview))
        XCTAssertNotNil(titleLink.onActivate)
        XCTAssertEqual(titleLink.forecastTooltipContent?.title, "重置窗口")
        XCTAssertEqual(
            titleLink.forecastTooltipContent?.body,
            "倒计时窗口结束前，Codex 官方会发放重置卡，或进行全局额度重置。"
        )
        XCTAssertEqual(
            titleLink.forecastTooltipContent?.disclaimer,
            "实际额度以官方接口为准。"
        )

        controller.menuWillOpen(controller.statusMenuForTesting)
        controller.bankedResetCountdownNowForTesting = now.addingTimeInterval(1)
        controller.bankedResetCountdownTimerForTesting?.fire()
        XCTAssertEqual(countdown.textField.stringValue, "1h1m")
        let remainingAfterTick = 3_664.0 / (3_600.0 + 3_665.0) * 100
        XCTAssertEqual(bar.percentage, remainingAfterTick, accuracy: 0.001)
        XCTAssertEqual(bar.frame, row.progress)

        // Reformatting for a different display time zone keeps the same
        // countdown instant and progress; it does not ask for network data.
        controller.bankedResetCountdownNowForTesting = now
        let reformattedSettings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true,
            showQuotaProgressBar: false,
            displayTimeZone: try XCTUnwrap(TimeZone(secondsFromGMT: -4 * 3_600))
        )
        controller.update(
            snapshot: snapshot,
            refreshDate: now,
            menuInput: input,
            settings: reformattedSettings
        )
        let reformattedOverview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        XCTAssertEqual(
            allControls(of: reformattedOverview, as: NSTextField.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.officialCountdownDeadline"
            }?.stringValue,
            "11/14 19:14 (GMT-4)"
        )
        let reformattedCountdown = try XCTUnwrap(
            allControls(of: reformattedOverview, as: OverviewNumericTextView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.probabilityCountdownAmount"
            }
        )
        XCTAssertEqual(reformattedCountdown.textField.stringValue, "1h1m")
        XCTAssertEqual(reformattedCountdown.sample?.value, 61)
        let reformattedBar = try XCTUnwrap(
            allControls(of: reformattedOverview, as: QuotaProgressView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.officialCountdownProgress"
            }
        )
        XCTAssertEqual(reformattedBar.frame, row.progress)
        XCTAssertEqual(reformattedBar.percentage, expectedRemaining, accuracy: 0.001)
        controller.menuDidClose(controller.statusMenuForTesting)
    }

    func testOfficialCodexMenuCardHidesBankedResetWhenShowBankedResetIsOff() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        let input = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: OpenAIAccountPresentation(email: "person@example.com", subscription: .proFiveX),
            statusLinks: [],
            showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false,
            showStatusMenu: false,
            bankedResetDisplayMode: .detailed
        )
        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true,
            showBankedReset: false,
            showResetProbability: false
        )
        let date = Date()
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        let earlier = date.addingTimeInterval(6 * 3_600)
        let bankedReset = CodexBankedReset(cards: [
                CodexBankedResetCard(
                    id: "earlier",
                    resetType: "codex_rate_limits",
                    titleText: tr(.keyCodexBankedResetFullResetTitle),
                    windowText: tr(.keyCodexBankedResetFullResetWindow),
                    expiresAt: earlier,
                    expiresText: CodexBankedResetFormatting.expiryText(
                        for: earlier,
                        relativeTo: date
                    ),
                    remainingText: "6h",
                    remainingIsWarning: true
                )
            ])

        controller.start(
            snapshot: .official(
                "OpenAI Official",
                45,
                windows[1].label,
                windows[1].reset,
                date,
                windows: windows,
                bankedReset: bankedReset,
                resetForecast: .demo(updatedAt: date)
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )

        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let hiddenFrames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesBankedReset: false,
            bankedResetCardCount: 1,
            bankedResetDisplayMode: .detailed
        )
        let shownFrames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesBankedReset: true,
            bankedResetCardCount: 1,
            bankedResetDisplayMode: .detailed
        )
        XCTAssertEqual(overview.bounds.size, hiddenFrames.cardSize)
        XCTAssertEqual(hiddenFrames.cardSize, OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows
        ).cardSize)
        XCTAssertGreaterThan(shownFrames.cardSize.height, hiddenFrames.cardSize.height)
        XCTAssertNil(hiddenFrames.bankedResetSummaryRow)
        XCTAssertTrue(hiddenFrames.bankedResetDetailRows.isEmpty)
        let labels = allControls(of: overview, as: NSTextField.self).map(\.stringValue)
        XCTAssertTrue(labels.contains(tr(.keyResponseParsers5HourQuota)))
        XCTAssertTrue(labels.contains(tr(.keyResponseParsers7DayQuota2)))
        XCTAssertTrue(labels.contains("80%"))
        XCTAssertTrue(labels.contains("45%"))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetTitle)))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetProbabilityPrefix)))
        XCTAssertFalse(labels.contains(tr(.keyCodexBankedResetFullResetTitle)))
        XCTAssertFalse(allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.count" })
        XCTAssertFalse(allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.ticket" })
        XCTAssertFalse(allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.chrome" })
    }

    func testOfficialCodexMenuCardShowsZeroCountBankedResetInCompactAndDetailed() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        let date = Date()
        let expectedFrames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesBankedReset: true,
            bankedResetCardCount: 0,
            bankedResetDisplayMode: .compact
        )
        XCTAssertNotNil(expectedFrames.bankedResetSummaryRow)
        XCTAssertTrue(expectedFrames.bankedResetDetailRows.isEmpty)

        for mode in [CodexBankedResetDisplayMode.compact, .detailed] {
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
                    iconChanged: { _ in }
                )
            )
            defer { controller.teardown() }

            let input = StatusItemController.MenuInput(
                choices: [],
                quickSwitchSummaries: [:],
                activeClient: .codex,
                openAIAccount: OpenAIAccountPresentation(email: "person@example.com", subscription: .proFiveX),
                statusLinks: [],
                showQuickSwitchMenu: false,
                showOpenChatGPTMenu: false,
                showOpenCCSwitchMenu: false,
                showStatusMenu: false,
                bankedResetDisplayMode: mode
            )
            controller.start(
                snapshot: .official(
                    "OpenAI Official",
                    45,
                    windows[1].label,
                    windows[1].reset,
                    date,
                    windows: windows,
                    bankedReset: CodexBankedReset(cards: []),
                    resetForecast: .demo(updatedAt: date)
                ),
                refreshDate: date,
                menuInput: input,
                settings: StatusItemController.MenuBarSettings(
                    showIcon: true,
                    showAmount: true,
                    showReset: true,
                    horizontalPadding: 6,
                    keepMenuOpenAfterRefresh: true
                )
            )

            let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
            let frames = OpenCodexCardLayout.frames(
                for: .quota,
                includesAccount: true,
                includesSubscription: true,
                officialQuotaWindows: windows,
                includesBankedReset: true,
                bankedResetCardCount: 0,
                bankedResetDisplayMode: mode
            )
            XCTAssertEqual(overview.bounds.size, frames.cardSize, "card size for \(mode)")
            XCTAssertEqual(frames.cardSize, expectedFrames.cardSize, "0-count \(mode) matches compact summary")
            XCTAssertNotNil(frames.bankedResetSummaryRow, "summary row for \(mode)")
            XCTAssertTrue(frames.bankedResetDetailRows.isEmpty, "no tickets for 0-count \(mode)")
            let labels = allControls(of: overview, as: NSTextField.self).map(\.stringValue)
            XCTAssertTrue(labels.contains(tr(.keyResponseParsers5HourQuota)), "5h for \(mode)")
            XCTAssertTrue(labels.contains(tr(.keyResponseParsers7DayQuota2)), "7d for \(mode)")
            XCTAssertTrue(labels.contains(tr(.keyCodexBankedResetTitle)), "reset title for \(mode)")
            XCTAssertTrue(
                labels.contains(tr(.keyCodexBankedResetProbabilityPrefix)),
                "probability title for \(mode)"
            )
            XCTAssertFalse(
                labels.contains(tr(.keyCodexBankedResetProbabilitySource)),
                "probability source for \(mode)"
            )
            XCTAssertFalse(
                labels.contains(tr(.keyCodexBankedResetConfidencePrefix)),
                "no confidence for \(mode)"
            )
            let countField = try XCTUnwrap(
                allControls(of: overview, as: NSTextField.self).first {
                    $0.identifier?.rawValue == "codex.bankedReset.count"
                },
                "count field for \(mode)"
            )
            XCTAssertEqual(countField.stringValue, "0", "count 0 for \(mode)")
            let resetTitle = try XCTUnwrap(
                allControls(of: overview, as: AccountMarqueeView.self).first {
                    $0.accountLabel.stringValue == tr(.keyCodexBankedResetTitle)
                },
                "reset title for \(mode)"
            )
            let countView = try XCTUnwrap(
                allControls(of: overview, as: OverviewNumericTextView.self).first {
                    $0.identifier?.rawValue == "codex.bankedReset.count"
                },
                "count view for \(mode)"
            )
            XCTAssertEqual(
                overview.convert(resetTitle.bounds, from: resetTitle).minY
                    - overview.convert(countView.frame, from: countView.superview).minY,
                OpenCodexCardLayout.quotaDetailOffset - OpenCodexCardLayout.quotaResetOffset,
                accuracy: 1,
                "collapsed reset title offset for \(mode)"
            )
            XCTAssertFalse(
                allControls(of: overview, as: NSView.self).contains {
                    $0.identifier?.rawValue == "codex.bankedReset.nearestExpiry"
                },
                "no nearest expiry for \(mode)"
            )
            XCTAssertFalse(
                allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.ticket" },
                "no tickets for \(mode)"
            )
            XCTAssertFalse(
                allControls(of: overview, as: NSView.self).contains { $0.identifier?.rawValue == "codex.bankedReset.chrome" },
                "no chrome for \(mode)"
            )
        }
    }

    func testOfficialCodexMenuCardDetailedBankedResetClipsTicketsToTwoAndAHalfRows() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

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
                iconChanged: { _ in }
            )
        )
        defer { controller.teardown() }

        let input = StatusItemController.MenuInput(
            choices: [],
            quickSwitchSummaries: [:],
            activeClient: .codex,
            openAIAccount: OpenAIAccountPresentation(email: "person@example.com", subscription: .proFiveX),
            statusLinks: [],
            showQuickSwitchMenu: false,
            showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false,
            showStatusMenu: false
        )
        let settings = StatusItemController.MenuBarSettings(
            showIcon: true,
            showAmount: true,
            showReset: true,
            horizontalPadding: 6,
            keepMenuOpenAfterRefresh: true
        )
        let date = Date()
        let windows = [
            OfficialQuotaWindow(
                kind: .fiveHour,
                remaining: 80,
                label: tr(.keyResponseParsers5HourQuota),
                daysText: tr(.keyResponseParsers5Hours),
                reset: "2d0h",
                durationSeconds: 18_000
            ),
            OfficialQuotaWindow(
                kind: .sevenDay,
                remaining: 45,
                label: tr(.keyResponseParsers7DayQuota2),
                daysText: tr(.keyResponseParsers7Days4),
                reset: "7d0h",
                durationSeconds: 604_800
            )
        ]
        var cards: [CodexBankedResetCard] = []
        cards.reserveCapacity(10)
        for index in 0..<10 {
            let expiresAt = date.addingTimeInterval(TimeInterval((index + 1) * 86_400))
            cards.append(
                CodexBankedResetCard(
                    id: "card-\(index)",
                    resetType: "codex_rate_limits",
                    titleText: tr(.keyCodexBankedResetFullResetTitle),
                    windowText: tr(.keyCodexBankedResetFullResetWindow),
                    expiresAt: expiresAt,
                    expiresText: CodexBankedResetFormatting.expiryText(
                        for: expiresAt,
                        relativeTo: date
                    ),
                    remainingText: "\(index + 1)d",
                    remainingIsWarning: index == 0
                )
            )
        }
        let bankedReset = CodexBankedReset(cards: cards)

        controller.start(
            snapshot: .official(
                "OpenAI Official",
                45,
                windows[1].label,
                windows[1].reset,
                date,
                windows: windows,
                bankedReset: bankedReset,
                resetForecast: .demo(updatedAt: date)
            ),
            refreshDate: date,
            menuInput: input,
            settings: settings
        )

        let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let frames = OpenCodexCardLayout.frames(
            for: .quota,
            includesAccount: true,
            includesSubscription: true,
            officialQuotaWindows: windows,
            includesBankedReset: true,
            bankedResetCardCount: 10
        )
        XCTAssertEqual(overview.bounds.size, frames.cardSize)
        XCTAssertFalse(
            overview.subviews.contains { $0.identifier?.rawValue == "codex.bankedReset.chrome" },
            "Ticket chrome belongs to the document, never the root"
        )
        let scrollView = try XCTUnwrap(
            allControls(of: overview, as: BankedResetTicketScrollView.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.ticketScroll"
            }
        )
        XCTAssertEqual(overview.convert(scrollView.bounds, from: scrollView), try XCTUnwrap(frames.bankedResetTicketViewport))
        XCTAssertEqual(
            scrollView.frame.height,
            OpenCodexCardLayout.bankedResetTicketViewportMaxHeight,
            accuracy: 0.001
        )
        let document = try XCTUnwrap(scrollView.documentView)
        XCTAssertEqual(
            document.frame.height,
            OpenCodexCardLayout.bankedResetTicketStackHeight(cardCount: 10),
            accuracy: 0.001
        )
        let chromes = allControls(of: document, as: BankedResetChromeView.self)
        XCTAssertEqual(chromes.count, 10)
        XCTAssertEqual(
            chromes.map(\.frame),
            frames.bankedResetDetailRows.map(\.chrome)
        )
        XCTAssertEqual(
            allControls(of: overview, as: NSImageView.self).filter {
                $0.identifier?.rawValue == "codex.bankedReset.ticket"
            }.count,
            10
        )
        let remainingFields = allControls(of: overview, as: NSTextField.self).filter {
            $0.identifier?.rawValue == "codex.bankedReset.remaining"
        }
        XCTAssertEqual(remainingFields.count, 10)
        // Ticket countdowns render live from each card's expiry, not the fetched text.
        let renderNow = Date()
        XCTAssertEqual(
            remainingFields.map(\.stringValue),
            cards.map { CodexBankedResetFormatting.remaining(until: $0.expiresAt, now: renderNow)?.text ?? "" }
        )
        let visibleMinY = scrollView.contentView.bounds.minY
        let visibleMaxY = visibleMinY + scrollView.contentView.bounds.height
        XCTAssertEqual(
            visibleMaxY,
            document.bounds.height,
            accuracy: 1
        )
        XCTAssertGreaterThanOrEqual(chromes[0].frame.minY, visibleMinY - 0.5)
        XCTAssertLessThanOrEqual(chromes[0].frame.maxY, visibleMaxY + 0.5)
        XCTAssertGreaterThanOrEqual(chromes[1].frame.minY, visibleMinY - 0.5)
        XCTAssertLessThan(chromes[2].frame.minY, visibleMinY)
        XCTAssertGreaterThan(chromes[2].frame.maxY, visibleMinY)
        XCTAssertLessThan(chromes[9].frame.maxY, visibleMinY)
        let countField = try XCTUnwrap(
            allControls(of: overview, as: NSTextField.self).first {
                $0.identifier?.rawValue == "codex.bankedReset.count"
            }
        )
        XCTAssertEqual(countField.stringValue, "10")
    }

    func testOfficialSignalSubtitleChangesReplaceOnlyProbabilitySection() throws {
        let controller = StatusItemController(actions: .init(manualRefresh: {}, openDashboard: {}, openChatGPT: {},
            openCCSwitch: {}, quit: {}, switchProvider: { _ in }, openProviderWebsite: {}, openStatusLink: { _ in }, iconChanged: { _ in }))
        defer { controller.teardown() }
        let now = Date(timeIntervalSince1970: 1700000000)
        controller.bankedResetCountdownNowForTesting = now
        controller.overviewNumericReduceMotionForTesting = true
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false)
        let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
            horizontalPadding: 6, keepMenuOpenAfterRefresh: true,
            displayTimeZone: try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3_600)))
        let cards = (0..<5).map { index in
            CodexBankedResetCard(id: "signal-row-\(index)", resetType: "codex_rate_limits", titleText: "Full reset",
                windowText: "Weekly + 5-hour quota", expiresAt: Date().addingTimeInterval(Double(index + 1) * 86400),
                expiresText: nil, remainingText: "16 d 16 h", remainingIsWarning: false)
        }
        let window = OfficialQuotaWindow(kind: .fiveHour, remaining: 80, label: "5h", daysText: "5h", reset: "2h", durationSeconds: 18000)
        func snapshot(published: Date?) -> Snapshot {
            .official("OpenAI Official", 80, "5h", "2h", now, windows: [window],
                bankedReset: CodexBankedReset(cards: cards), resetForecast: CodexResetForecast(
                    probability24h: .percent(20), probability48h: .percent(35), confidence: .low, updatedAt: now,
                    isCached: false, officialSignal: CodexResetOfficialSignal(probability: .percent(83),
                        targetAt: now.addingTimeInterval(3600), publishedAt: published)))
        }
        controller.start(snapshot: snapshot(published: nil), refreshDate: now, menuInput: input, settings: settings)
        let root = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        let original = Dictionary(uniqueKeysWithValues: root.subviews.compactMap {
            ($0 as? OpenCodexOverviewSectionView).map { ($0.sectionID, $0) }
        })
        let scroll = try XCTUnwrap(allControls(of: root, as: BankedResetTicketScrollView.self).first)
        let document = try XCTUnwrap(scroll.documentView)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 50))
        let origin = scroll.contentView.bounds.origin
        controller.menuWillOpen(controller.statusMenuForTesting)
        defer { controller.menuDidClose(controller.statusMenuForTesting) }
        XCTAssertNotNil(allControls(of: root, as: AccountMarqueeView.self).first { $0.identifier?.rawValue == "codex.bankedReset.officialCountdownDeadline" })
        XCTAssertNil(allControls(of: root, as: AccountMarqueeView.self).first { $0.identifier?.rawValue == "codex.bankedReset.officialHint" })
        for published in [now.addingTimeInterval(-3600), nil, now.addingTimeInterval(-3600)] as [Date?] {
            let oldProbability = try XCTUnwrap(root.subviews.compactMap { $0 as? OpenCodexOverviewSectionView }.first { $0.sectionID == .resetProbability })
            controller.update(snapshot: snapshot(published: published), refreshDate: now, menuInput: input, settings: settings)
            XCTAssertTrue(controller.menuItemsForTesting.first?.view === root)
            let probability = try XCTUnwrap(root.subviews.compactMap { $0 as? OpenCodexOverviewSectionView }.first { $0.sectionID == .resetProbability })
            XCTAssertFalse(probability === oldProbability)
            let bars = allControls(of: probability, as: QuotaProgressView.self).filter { $0.identifier?.rawValue == "codex.bankedReset.officialCountdownProgress" }
            let hints = allControls(of: probability, as: AccountMarqueeView.self).filter { $0.identifier?.rawValue == "codex.bankedReset.officialHint" }
            let deadlines = allControls(of: probability, as: AccountMarqueeView.self).filter { $0.identifier?.rawValue == "codex.bankedReset.officialCountdownDeadline" }
            XCTAssertEqual(bars.count, published == nil ? 0 : 1)
            XCTAssertEqual(hints.count, 0)
            XCTAssertEqual(deadlines.count, 1)
            XCTAssertEqual(deadlines.first?.accountLabel.stringValue, "11/15 07:13 (GMT+8)")
            for (id, originalSection) in original where id != .resetProbability {
                XCTAssertTrue(root.subviews.contains { $0 === originalSection })
            }
            XCTAssertTrue(scroll.documentView === document)
            XCTAssertEqual(scroll.contentView.bounds.origin, origin)
            // The replacement title must still host the bubble on the visible card.
            let title = try XCTUnwrap(bankedResetTitleLink(in: probability))
            func style(_ link: HoverLinkTextField) -> (underlined: Bool, color: NSColor?) {
                let text = link.attributedStringValue
                return (text.attribute(.underlineStyle, at: 0, effectiveRange: nil) != nil,
                        text.attribute(.foregroundColor, at: 0, effectiveRange: nil) as? NSColor)
            }
            let away = NSPoint(x: root.bounds.maxX - 1, y: root.bounds.midY)
            let titleHit = title.visibleTextHitRect
            root.forwardHover(atHostPoint: root.convert(NSPoint(x: titleHit.midX, y: titleHit.midY), from: title))
            XCTAssertTrue(style(title).underlined)
            XCTAssertEqual(style(title).color, NSColor.linkColor)
            XCTAssertTrue(title.isHoverHintScheduled)
            root.forwardHover(atHostPoint: away)
            XCTAssertFalse(style(title).underlined)
            XCTAssertFalse(title.isHoverHintScheduled)
            let amount = try XCTUnwrap(allControls(of: probability, as: OverviewNumericTextView.self).first)
            root.forwardHover(atHostPoint: root.convert(NSPoint(x: amount.bounds.midX, y: amount.bounds.midY), from: amount))
            XCTAssertEqual(amount.textField.textColor, NSColor.labelColor)
            XCTAssertFalse(title.isHoverHintScheduled)
            root.forwardHover(atHostPoint: away)
        }
        let bar = try XCTUnwrap(allControls(of: root, as: QuotaProgressView.self).first { $0.identifier?.rawValue == "codex.bankedReset.officialCountdownProgress" })
        controller.bankedResetCountdownNowForTesting = now.addingTimeInterval(600)
        controller.bankedResetCountdownTimerForTesting?.fire()
        XCTAssertEqual(bar.percentage, 100 * 3000.0 / 7200.0, accuracy: 0.001)
        XCTAssertTrue(allControls(of: root, as: QuotaProgressView.self).contains { $0 === bar })
    }

    func testForecastSourceRefreshRetainsLinkAndUsesLatestTimestamp() throws {
        let controller = StatusItemController(actions: .init(manualRefresh: {}, openDashboard: {}, openChatGPT: {},
            openCCSwitch: {}, quit: {}, switchProvider: { _ in }, openProviderWebsite: {}, openStatusLink: { _ in }, iconChanged: { _ in }))
        defer { controller.teardown() }
        controller.overviewNumericReduceMotionForTesting = true
        let now = Date()
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false)
        let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
            horizontalPadding: 6, keepMenuOpenAfterRefresh: true)
        func forecast(_ value: Int, _ date: Date) -> CodexResetForecast {
            .init(probability24h: .percent(value), probability48h: .percent(35), confidence: .low,
                updatedAt: date, isCached: false, officialSignal: .init(probability: .percent(value)))
        }
        func snapshot(_ forecast: CodexResetForecast) -> Snapshot {
            .official("OpenAI Official", 80, "5h", "2h", now,
                windows: [.init(kind: .fiveHour, remaining: 80, label: "5h", daysText: "5h", reset: "2h", durationSeconds: 18000)],
                resetForecast: forecast)
        }
        controller.start(snapshot: snapshot(forecast(83, now)), refreshDate: now, menuInput: input, settings: settings)
        let root = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
        let link = try XCTUnwrap(allControls(of: root, as: HoverLinkTextField.self).first { $0.forecastTooltipContent != nil })
        let section = link.superview
        let oldContent = try XCTUnwrap(link.forecastTooltipContent)
        controller.menuWillOpen(controller.statusMenuForTesting)
        defer { controller.menuDidClose(controller.statusMenuForTesting) }
        let latest = forecast(85, now.addingTimeInterval(300))
        controller.update(snapshot: snapshot(latest), refreshDate: now, menuInput: input, settings: settings)
        XCTAssertTrue(controller.menuItemsForTesting.first?.view === root)
        XCTAssertTrue(link.superview === section)
        XCTAssertTrue(allControls(of: root, as: HoverLinkTextField.self).contains { $0 === link })
        let content = try XCTUnwrap(link.forecastTooltipContent)
        XCTAssertNotEqual(content.source, oldContent.source)
        XCTAssertEqual(content, StatusItemController.codexResetForecastTooltip(for: latest, timeZone: settings.displayTimeZone))
        XCTAssertEqual(link.hoverHint, content.plainText)
        XCTAssertEqual(link.identifier?.rawValue, "codex.bankedReset.probabilityTitleLink")
        XCTAssertEqual(allControls(of: root, as: OverviewNumericHoverLinkTextField.self).first?.currentValue, 85)
    }

    func testOtherQuotaRenameReplacesNumericIdentityWhileSameNameRefreshRetainsIt() throws {
        let controller = StatusItemController(actions: .init(manualRefresh: {}, openDashboard: {}, openChatGPT: {},
            openCCSwitch: {}, quit: {}, switchProvider: { _ in }, openProviderWebsite: {}, openStatusLink: { _ in }, iconChanged: { _ in }))
        defer { controller.teardown() }
        controller.overviewNumericReduceMotionForTesting = true
        let date = Date()
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false)
        let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
            horizontalPadding: 6, keepMenuOpenAfterRefresh: true)
        func snapshot(_ label: String, _ value: Double) -> Snapshot {
            .official("OpenAI Official", value, label, "2h", date,
                windows: [.init(kind: .other, remaining: value, label: label, daysText: "quota", reset: "2h", durationSeconds: nil)])
        }
        controller.start(snapshot: snapshot("Quota A", 80), refreshDate: date, menuInput: input, settings: settings)
        let root = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        let header = try XCTUnwrap(root.subviews.first { ($0 as? OpenCodexOverviewSectionView)?.sectionID == .account })
        let oldAmount = try XCTUnwrap(allControls(of: root, as: OverviewNumericTextView.self).first)
        controller.menuWillOpen(controller.statusMenuForTesting)
        defer { controller.menuDidClose(controller.statusMenuForTesting) }
        controller.update(snapshot: snapshot("Quota B", 20), refreshDate: date, menuInput: input, settings: settings)
        let newAmount = try XCTUnwrap(allControls(of: root, as: OverviewNumericTextView.self).first)
        XCTAssertFalse(oldAmount === newAmount)
        XCTAssertEqual(newAmount.sample?.identity, .officialOther(provider: "OpenAI Official", label: "Quota B"))
        XCTAssertEqual(newAmount.sample?.value, 20)
        XCTAssertEqual(newAmount.textField.stringValue, "20%")
        XCTAssertTrue(root.subviews.contains { $0 === header })
        XCTAssertTrue(controller.menuItemsForTesting.first?.view === root)
        controller.update(snapshot: snapshot("Quota B", 25), refreshDate: date, menuInput: input, settings: settings)
        XCTAssertTrue(allControls(of: root, as: OverviewNumericTextView.self).first === newAmount)
        XCTAssertEqual(newAmount.textField.stringValue, "25%")
        XCTAssertEqual(newAmount.sample?.value, 25)
        controller.overviewNumericReduceMotionForTesting = false
        controller.update(snapshot: snapshot("Quota B", 30), refreshDate: date, menuInput: input, settings: settings)
        XCTAssertTrue(allControls(of: root, as: OverviewNumericTextView.self).first === newAmount)
        XCTAssertTrue(newAmount.hasPendingAnimationForTesting)
        XCTAssertEqual(newAmount.sample?.value, 30)
    }

    func testOfficialSectionRefreshRetainsControlsAndRelayoutsOnlyChangedTopology() throws {
        let previousLanguage = AppLanguage.selected
        AppLanguage.selected = .english
        defer { AppLanguage.selected = previousLanguage }
        let controller = StatusItemController(actions: .init(manualRefresh: {}, openDashboard: {}, openChatGPT: {},
            openCCSwitch: {}, quit: {}, switchProvider: { _ in }, openProviderWebsite: {}, openStatusLink: { _ in }, iconChanged: { _ in }))
        defer { controller.teardown() }
        let date = Date()
        let input = StatusItemController.MenuInput(choices: [], quickSwitchSummaries: [:], activeClient: .codex,
            openAIAccount: nil, statusLinks: [], showQuickSwitchMenu: false, showOpenChatGPTMenu: false,
            showOpenCCSwitchMenu: false, showStatusMenu: false)
        let settings = StatusItemController.MenuBarSettings(showIcon: true, showAmount: true, showReset: true,
            horizontalPadding: 6, keepMenuOpenAfterRefresh: true)
        let cards = (0..<5).map { index in
            CodexBankedResetCard(id: "row-\(index)", resetType: "codex_rate_limits", titleText: "Full reset",
                windowText: "Weekly + 5-hour quota", expiresAt: date.addingTimeInterval(Double(index + 1) * 86400),
                expiresText: nil, remainingText: "16 d 16 h", remainingIsWarning: false)
        }
        func snapshot(_ kinds: [OfficialQuotaWindow.Kind], remaining: Double, ticketTitle: String = "Full reset") -> Snapshot {
            let windows = kinds.map { kind in
                OfficialQuotaWindow(kind: kind, remaining: remaining, label: kind == .fiveHour ? "5-hour quota" : "7-day quota",
                    daysText: "window", reset: "2h", durationSeconds: kind == .fiveHour ? 18000 : 604800)
            }
            return .official("OpenAI Official", remaining, "quota", "2h", date, windows: windows,
                bankedReset: CodexBankedReset(cards: cards.map { card in
                    CodexBankedResetCard(id: card.id, resetType: card.resetType, titleText: ticketTitle,
                        windowText: card.windowText, expiresAt: card.expiresAt, expiresText: card.expiresText,
                        remainingText: card.remainingText, remainingIsWarning: card.remainingIsWarning)
                }), resetForecast: .demo(updatedAt: date))
        }
        controller.start(snapshot: snapshot([.fiveHour, .sevenDay], remaining: 80), refreshDate: date,
                         menuInput: input, settings: settings)
        let root = try XCTUnwrap(controller.menuItemsForTesting.first?.view as? MenuHoverLinkHostView)
        XCTAssertTrue(root.subviews.allSatisfy { $0 is OpenCodexOverviewSectionView })
        let original = Dictionary(uniqueKeysWithValues: root.subviews.compactMap {
            ($0 as? OpenCodexOverviewSectionView).map { ($0.sectionID, $0) }
        })
        let first = try XCTUnwrap(original[.fiveHour] as? OpenCodexMetricSectionView)
        let amount = try XCTUnwrap(first.amountView)
        let scroll = try XCTUnwrap(allControls(of: root, as: BankedResetTicketScrollView.self).first)
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 50))
        let origin = scroll.contentView.bounds.origin
        controller.menuWillOpen(controller.statusMenuForTesting)
        defer { controller.menuDidClose(controller.statusMenuForTesting) }
        controller.update(snapshot: snapshot([.fiveHour, .sevenDay], remaining: 70), refreshDate: date,
                          menuInput: input, settings: settings)
        XCTAssertTrue(controller.menuItemsForTesting.first?.view === root)
        XCTAssertTrue(first.amountView === amount)
        XCTAssertEqual(scroll.contentView.bounds.origin, origin)
        for child in root.subviews.compactMap({ $0 as? OpenCodexOverviewSectionView }) {
            XCTAssertTrue(child === original[child.sectionID])
        }
        let longTitle = String(repeating: "Restablecimiento completo ", count: 4)
        controller.update(snapshot: snapshot([.fiveHour, .sevenDay], remaining: 70, ticketTitle: longTitle),
                          refreshDate: date, menuInput: input, settings: settings)
        XCTAssertTrue(allControls(of: root, as: BankedResetTicketScrollView.self).first === scroll)
        let titleViews = allControls(of: root, as: AccountMarqueeView.self).filter { $0.identifier?.rawValue == "codex.bankedReset.ticketTitle" }
        XCTAssertEqual(titleViews.count, 5)
        XCTAssertTrue(titleViews.allSatisfy { $0.accountLabel.stringValue == longTitle && $0.isScrollable })
        XCTAssertEqual(scroll.contentView.bounds.origin, origin)
        controller.update(snapshot: snapshot([.fiveHour], remaining: 60), refreshDate: date,
                          menuInput: input, settings: settings)
        XCTAssertTrue(controller.menuItemsForTesting.first?.view === root)
        XCTAssertTrue(root.subviews.contains { $0 === first })
        XCTAssertFalse(root.subviews.compactMap { $0 as? OpenCodexOverviewSectionView }.contains { $0.sectionID == .sevenDay })
        XCTAssertTrue(first.amountView === amount)
        XCTAssertTrue(allControls(of: root, as: BankedResetTicketScrollView.self).first === scroll)
        XCTAssertEqual(scroll.contentView.bounds.origin, origin)
        for section in try XCTUnwrap(root.overviewLayout).sectionLayouts {
            let actual = try XCTUnwrap(root.subviews.compactMap { $0 as? OpenCodexOverviewSectionView }.first { $0.sectionID == section.id })
            XCTAssertEqual(actual.frame, section.frame)
            XCTAssertEqual(actual.intrinsicContentSize.height, section.height)
        }
    }

    func testTenLongTicketsSuspendOffscreenMarqueesAndRestorePhase() throws {
        let host = MenuHoverLinkHostView(frame: NSRect(x: 0, y: 0, width: 304, height: 340))
        let window = NSWindow(contentRect: host.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = host
        let section = OpenCodexBankedResetSectionView(layout: .init(id: .bankedReset,
            frame: NSRect(x: 0, y: 8, width: 304, height: 300), row: nil))
        host.addSubview(section)
        let scroll = BankedResetTicketScrollView(frame: NSRect(x: 0, y: 0, width: 304, height: 256))
        let document = BankedResetTicketDocumentView(frame: NSRect(x: 0, y: 0, width: 304, height: 1032))
        scroll.documentView = document
        section.addSubview(scroll)
        host.trackTicketScroll(scroll)
        let inside = scroll.convert(NSPoint(x: 20, y: 20), to: nil)
        XCTAssertTrue(host.containsTicketScrollPoint(inside))
        XCTAssertFalse(host.containsTicketScrollPoint(scroll.convert(NSPoint(x: 20, y: 280), to: nil)))
        var marquees: [AccountMarqueeView] = []
        for index in 0..<10 {
            for line in 0..<3 {
                let text = AccountMarqueeView(text: String(repeating: "Wöchentliches Kontingent · ", count: 5),
                    font: .systemFont(ofSize: 13), textColor: .secondaryLabelColor,
                    frame: NSRect(x: 56, y: CGFloat(index * 104 + line * 20 + 28), width: 200, height: 18))
                document.addSubview(text)
                marquees.append(text)
            }
        }
        defer { host.setMenuContentVisible(false); window.contentView = nil }
        XCTAssertTrue(marquees.allSatisfy { !$0.hasActiveScrollTimer })
        scroll.scrollToTopOfDocument()
        host.setMenuContentVisible(true)
        let visible = marquees.filter { $0.hasActiveScrollTimer }
        XCTAssertFalse(visible.isEmpty)
        XCTAssertLessThanOrEqual(visible.count, 9)
        XCTAssertTrue(marquees.filter { $0.visibleRect.isEmpty }.allSatisfy { !$0.hasActiveScrollTimer })
        let first = try XCTUnwrap(visible.first)
        let activeLayer = try XCTUnwrap(first.accountLabel.layer)
        let pausedPhase: CFTimeInterval
        scroll.contentView.scroll(to: .zero)
        host.refreshMarqueeVisibility()
        XCTAssertFalse(first.hasActiveScrollTimer)
        XCTAssertEqual(activeLayer.speed, 0)
        pausedPhase = activeLayer.timeOffset
        XCTAssertGreaterThan(pausedPhase, 0)
        scroll.scrollToTopOfDocument()
        host.refreshMarqueeVisibility()
        XCTAssertTrue(first.hasActiveScrollTimer)
        XCTAssertEqual(activeLayer.speed, 1)
        XCTAssertNotNil(activeLayer.animation(forKey: AccountMarqueeView.animationKey))
        func sample(_ name: String) {
            let startCPU = clock()
            let startWall = ProcessInfo.processInfo.systemUptime
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
            let wall = ProcessInfo.processInfo.systemUptime - startWall
            let cpu = Double(clock() - startCPU) / Double(CLOCKS_PER_SEC)
            print("TICKET_CPU_SAMPLE phase=\(name) timers=\(marquees.filter { $0.hasActiveScrollTimer }.count) cpu_seconds=\(cpu) wall_seconds=\(wall)")
        }
        sample("open-top")
        scroll.contentView.scroll(to: .zero)
        host.refreshMarqueeVisibility()
        sample("open-bottom")
        host.setMenuContentVisible(false)
        XCTAssertTrue(marquees.allSatisfy { !$0.hasActiveScrollTimer })
        sample("closed")
        XCTAssertTrue(marquees.allSatisfy { !$0.hasActiveScrollTimer })
    }

    func testLocalizedResetTicketsMeasureEachRowAndKeepTextInsideChrome() throws {
        for language in [AppLanguage.simplifiedChinese, .english, .spanish, .german, .french] {
            for count in [1, 2, 4] {
                let previousLanguage = AppLanguage.selected
                defer { AppLanguage.selected = previousLanguage }
                AppLanguage.selected = language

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
                        iconChanged: { _ in }
                    )
                )
                defer { controller.teardown() }

                let input = StatusItemController.MenuInput(
                    choices: [],
                    quickSwitchSummaries: [:],
                    activeClient: .codex,
                    openAIAccount: OpenAIAccountPresentation(email: "person@example.com", subscription: .proFiveX),
                    statusLinks: [],
                    showQuickSwitchMenu: false,
                    showOpenChatGPTMenu: false,
                    showOpenCCSwitchMenu: false,
                    showStatusMenu: false
                )
                let settings = StatusItemController.MenuBarSettings(
                    showIcon: true,
                    showAmount: true,
                    showReset: true,
                    horizontalPadding: 6,
                    keepMenuOpenAfterRefresh: true
                )
                let date = Date()
                let windows = [
                    OfficialQuotaWindow(
                        kind: .fiveHour,
                        remaining: 80,
                        label: tr(.keyResponseParsers5HourQuota),
                        daysText: tr(.keyResponseParsers5Hours),
                        reset: "2d0h",
                        durationSeconds: 18_000
                    ),
                    OfficialQuotaWindow(
                        kind: .sevenDay,
                        remaining: 45,
                        label: tr(.keyResponseParsers7DayQuota2),
                        daysText: tr(.keyResponseParsers7Days4),
                        reset: "7d0h",
                        durationSeconds: 604_800
                    )
                ]
                var cards: [CodexBankedResetCard] = []
                cards.reserveCapacity(count)
                for index in 0..<count {
                    let expiresAt = date.addingTimeInterval(TimeInterval((index + 1) * 86_400))
                    cards.append(
                        CodexBankedResetCard(
                            id: "card-\(index)",
                            resetType: "codex_rate_limits",
                            titleText: tr(.keyCodexBankedResetFullResetTitle),
                            windowText: tr(.keyCodexBankedResetFullResetWindow),
                            expiresAt: expiresAt,
                            expiresText: CodexBankedResetFormatting.expiryText(
                                for: expiresAt,
                                relativeTo: date
                            ),
                            remainingText: language == .simplifiedChinese ? "1d" : "16 d 16 h",
                            remainingIsWarning: index == 0
                        )
                    )
                }
                let bankedReset = CodexBankedReset(cards: cards)

                controller.start(
                    snapshot: .official(
                        "OpenAI Official",
                        45,
                        windows[1].label,
                        windows[1].reset,
                        date,
                        windows: windows,
                        bankedReset: bankedReset,
                        resetForecast: CodexResetForecast(
                            probability24h: .percent(20), probability48h: .percent(35),
                            confidence: .low, updatedAt: date, isCached: false,
                            officialSignal: CodexResetOfficialSignal(probability: .percent(83))
                        )
                    ),
                    refreshDate: date,
                    menuInput: input,
                    settings: settings
                )

                let overview = try XCTUnwrap(controller.menuItemsForTesting.first?.view)
                let probability = try XCTUnwrap(allControls(of: overview, as: OverviewNumericHoverLinkTextField.self).first)
                let probabilityTextMinX = probability.frame.maxX - AccountMarqueeView.textWidth(of: probability.stringValue, font: try XCTUnwrap(probability.font))
                XCTAssertEqual(probability.stringValue, "83%")
                let probabilityHint = try XCTUnwrap(allControls(of: overview, as: AccountMarqueeView.self).first {
                    $0.identifier?.rawValue == "codex.bankedReset.officialHint"
                })
                XCTAssertGreaterThanOrEqual(probabilityTextMinX - probabilityHint.frame.maxX, 12 - 0.001)
                let probabilityTitle = try XCTUnwrap(allControls(of: overview, as: AccountMarqueeView.self).first {
                    $0.accountLabel.stringValue == tr(.keyCodexBankedResetProbabilityPrefix)
                })
                let anchor = AccountMarqueeView.leadingInkInset(of: probabilityTitle.accountLabel)
                XCTAssertEqual(probabilityHint.textClipFrame.minX, anchor, accuracy: 0.001)
                XCTAssertEqual(
                    probabilityHint.accountLabel.convert(NSPoint(x: AccountMarqueeView.leadingInkInset(of: probabilityHint.accountLabel), y: 0), to: overview).x,
                    probabilityTitle.accountLabel.convert(NSPoint(x: anchor, y: 0), to: overview).x,
                    accuracy: 0.001
                )
                let chromes = allControls(of: overview, as: BankedResetChromeView.self)
                XCTAssertEqual(chromes.count, count)
                for chrome in chromes {
                    let labels = allControls(of: overview, as: NSTextField.self).filter {
                        chrome.frame.contains($0.frame) && $0.superview === chrome.superview
                    }
                    let amount = try XCTUnwrap(labels.first { $0.identifier?.rawValue == "codex.bankedReset.remaining" })
                    XCTAssertEqual(amount.frame.maxX, chrome.frame.maxX - OpenCodexCardLayout.bankedResetChromeInset, accuracy: 0.001)
                    let textViews = chrome.superview?.subviews.filter {
                        ["codex.bankedReset.ticketTitle", "codex.bankedReset.ticketWindow", "codex.bankedReset.ticketExpiry"].contains($0.identifier?.rawValue ?? "")
                            && chrome.frame.contains($0.frame)
                    } ?? []
                    XCTAssertEqual(textViews.count, 3)
                    for textView in textViews {
                        XCTAssertTrue(textView.frame.intersection(amount.frame).isEmpty)
                        if let marquee = textView as? AccountMarqueeView {
                            XCTAssertTrue(marquee.isScrollable)
                            XCTAssertEqual(marquee.accountLabel.lineBreakMode, .byClipping)
                            XCTAssertTrue(marquee.layer?.masksToBounds == true)
                            XCTAssertGreaterThan(marquee.accountLabel.frame.width, marquee.bounds.width)
                            XCTAssertEqual(marquee.frame.maxX, chrome.frame.maxX - OpenCodexCardLayout.bankedResetChromeInset, accuracy: 0.001)
                        } else if let label = textView as? NSTextField {
                            let font = try XCTUnwrap(label.font)
                            let measured = ceil((label.stringValue as NSString).size(withAttributes: [.font: font]).width)
                            XCTAssertLessThanOrEqual(measured + 4, label.frame.width)
                        }
                    }
                    let window = try XCTUnwrap(textViews.first { $0.identifier?.rawValue == "codex.bankedReset.ticketWindow" } as? NSTextField)
                    XCTAssertEqual(window.stringValue, tr(.keyCodexBankedResetFullResetWindow))
                    XCTAssertEqual(chrome.frame.height, OpenCodexCardLayout.bankedResetDetailRowHeight)
                    XCTAssertEqual(window.frame.midY, amount.frame.midY, accuracy: 2)
                    XCTAssertEqual(chrome.frame.midY, try XCTUnwrap(allControls(of: overview, as: NSImageView.self).first {
                        $0.identifier?.rawValue == "codex.bankedReset.ticket" && chrome.frame.contains($0.frame)
                    }).frame.midY, accuracy: 0.001)
                }
                for index in 0..<count - 1 {
                    XCTAssertEqual(chromes[index].frame.minY - chromes[index + 1].frame.maxY, 8, accuracy: 0.001)
                }
                let scrolls = allControls(of: overview, as: BankedResetTicketScrollView.self)
                if count > 2 {
                    let scroll = try XCTUnwrap(scrolls.first)
                    XCTAssertEqual(scroll.frame.height, chromes[0].frame.height + chromes[1].frame.height + chromes[2].frame.height / 2 + 16, accuracy: 0.001)
                    XCTAssertEqual(try XCTUnwrap(scroll.documentView).frame.height, chromes.map { $0.frame.height }.reduce(0, +) + CGFloat(count - 1) * 8, accuracy: 0.001)
                } else {
                    XCTAssertTrue(scrolls.isEmpty)
                }
            }
        }
    }

    func testCCSwitchMenuItemStaysIndependentAndOpenCodexMenuItemIsAbsent() throws {
        for showOpenCCSwitchMenu in [true, false] {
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
                    iconChanged: { _ in }
                )
            )
            defer { controller.teardown() }

            controller.start(
                snapshot: .placeholder,
                refreshDate: nil,
                menuInput: StatusItemController.MenuInput(
                    choices: [
                        ProviderChoice(
                            id: "other",
                            name: "Other Provider",
                            isCurrent: true
                        )
                    ],
                    quickSwitchSummaries: [:],
                    activeClient: .claude,
                    openAIAccount: nil,
                    statusLinks: [
                        StatusLink(title: "Status", url: "https://status.example")
                    ],
                    showQuickSwitchMenu: true,
                    showOpenChatGPTMenu: true,
                    showOpenCCSwitchMenu: showOpenCCSwitchMenu,
                    showStatusMenu: true
                ),
                settings: StatusItemController.MenuBarSettings(
                    showIcon: true,
                    showAmount: true,
                    showReset: true,
                    horizontalPadding: 6,
                    keepMenuOpenAfterRefresh: true
                )
            )

            XCTAssertFalse(
                controller.menuItemsForTesting.contains {
                    $0.title.localizedCaseInsensitiveContains("OpenCodex")
                }
            )
            XCTAssertEqual(
                controller.menuItemsForTesting.contains {
                    $0.title == tr(.keyStatusItemControllerOpenCcSwitch)
                },
                showOpenCCSwitchMenu
            )

            let statusMenuItem = try XCTUnwrap(
                controller.menuItemsForTesting.first {
                    $0.title == tr(.keyStatusItemControllerViewStatus)
                }
            )
            XCTAssertEqual(statusMenuItem.submenu?.items.map(\.title), ["Status"])
        }
    }

    private func findStatusLinksEditor(in view: NSView) -> StatusLinksEditorHostingView? {
        if let editor = view as? StatusLinksEditorHostingView {
            return editor
        }
        for child in view.subviews {
            if let editor = findStatusLinksEditor(in: child) {
                return editor
            }
        }
        return nil
    }

    private func findStatusLinksEditors(in view: NSView) -> [StatusLinksEditorHostingView] {
        var result: [StatusLinksEditorHostingView] = []
        if let editor = view as? StatusLinksEditorHostingView {
            result.append(editor)
        }
        for child in view.subviews {
            result.append(contentsOf: findStatusLinksEditors(in: child))
        }
        return result
    }

    private func layoutDescendants(of view: NSView) {
        view.layoutSubtreeIfNeeded()
        for child in view.subviews {
            layoutDescendants(of: child)
        }
    }

    private func firstDescendant<T: NSView>(of view: NSView, as type: T.Type) -> T? {
        for child in view.subviews {
            if let match = child as? T {
                return match
            }
            if let match = firstDescendant(of: child, as: type) {
                return match
            }
        }
        return nil
    }

    private func ancestors(of view: NSView) -> [NSView] {
        var result: [NSView] = []
        var current = view.superview
        while let ancestor = current {
            result.append(ancestor)
            current = ancestor.superview
        }
        return result
    }

    private func menuPage(in window: NSWindow) -> NSView? {
        guard let contentView = window.contentView else { return nil }
        func containsScrollView(_ view: NSView) -> Bool {
            if view is NSScrollView { return true }
            return view.subviews.contains(where: containsScrollView)
        }
        return contentView.subviews
            .flatMap { $0.subviews }
            .first(where: containsScrollView)
    }

    private func firstControl<T: NSView>(
        of view: NSView,
        as type: T.Type,
        where predicate: (T) -> Bool
    ) -> T? {
        for child in view.subviews {
            if let match = child as? T, predicate(match) {
                return match
            }
            if let match = firstControl(of: child, as: type, where: predicate) {
                return match
            }
        }
        return nil
    }

    /// The "重置概率" title hosts the forecast bubble and website link; the amount is plain.
    private func bankedResetTitleLink(in view: NSView) -> HoverLinkTextField? {
        allControls(of: view, as: HoverLinkTextField.self).first {
            $0.identifier?.rawValue == "codex.bankedReset.probabilityTitleLink"
        }
    }

    private func allControls<T: NSView>(of view: NSView, as type: T.Type) -> [T] {
        var matches: [T] = []
        for child in view.subviews {
            if let match = child as? T {
                matches.append(match)
            }
            matches.append(contentsOf: allControls(of: child, as: type))
        }
        return matches
    }

    private func assertBankedResetForecastSubtitleFullyVisible(
        _ field: NSTextField,
        expected: String,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(field.stringValue, expected, file: file, line: line)
        XCTAssertEqual(field.lineBreakMode, .byClipping, file: file, line: line)
        XCTAssertFalse(field.stringValue.contains("..."), file: file, line: line)
        XCTAssertFalse(field.stringValue.contains("…"), file: file, line: line)
        let font = field.font ?? OpenCodexCardLayout.bankedResetForecastSubtitleFont
        XCTAssertGreaterThanOrEqual(
            field.frame.width,
            AccountMarqueeView.textWidth(of: expected, font: font),
            "\(expected) clipped in \(field.identifier?.rawValue ?? "label")",
            file: file,
            line: line
        )
    }

    private func assertBankedResetProbabilityLeadingAligned(
        in overview: NSView,
        title: AccountMarqueeView,
        subtitle: AccountMarqueeView,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(title.frame.minX, OpenCodexCardLayout.horizontalInset, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(subtitle.frame.minX, title.frame.minX, accuracy: 0.001, file: file, line: line)
        let titleInk = title.accountLabel.convert(NSPoint(x: AccountMarqueeView.leadingInkInset(of: title.accountLabel), y: 0), to: overview).x
        let subtitleInk = subtitle.accountLabel.convert(NSPoint(x: AccountMarqueeView.leadingInkInset(of: subtitle.accountLabel), y: 0), to: overview).x
        XCTAssertEqual(subtitleInk, titleInk, accuracy: 0.001, file: file, line: line)
    }
}
