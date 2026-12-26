import AppKit
import XCTest
@testable import BalanceBar

@MainActor
final class DashboardScrollablePageViewControllerTests: XCTestCase {
    func testLiveResizeKeepsNotificationAndSettingsSectionsAtNaturalHeight() throws {
        let suite = "DashboardScrollablePageViewControllerTests.Notifications.\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let coordinator = BalanceNotificationCoordinator(defaults: defaults, client: DashboardNotificationTestClient())
        coordinator.setGlobalEnabled(true)
        let notifications = DashboardNotificationPages(configuration: .init(
            coordinator: coordinator,
            providerChoices: { agent in
                guard agent == .claude else { return [] }
                return [
                    ProviderChoice(id: "relay", name: "Relay", isCurrent: true),
                    ProviderChoice(id: "backup", name: "Backup", isCurrent: false)
                ]
            }
        ))
        coordinator.process(snapshot: .balance("Relay", 2.81, "USD", nil, Date()), agent: .claude, providerID: "relay")
        let notificationContent = notifications.make()
        let ordinarySection = SettingsSectionView(title: "General", contentViews: [
            SettingsRowView(title: "Launch at login", accessoryView: NSSwitch())
        ])
        let ordinaryContent = DashboardSettingsComponents.makeSettingsPageContent([ordinarySection])

        for (name, content) in [("notification home", notificationContent), ("Agent", notificationContent),
                                ("ordinary settings", ordinaryContent)] {
            if name == "Agent" { notifications.showAgent(.claude) }
            let page = DashboardScrollablePageViewController(wrapping: content)
            let window = makeWindow(width: 700, height: 1400, hosting: page)
            defer { window.orderOut(nil) }
            page.settleInitialLayout()
            let sections = descendants(of: content).compactMap { $0 as? SettingsSectionView }
                .filter { !$0.isHiddenOrHasHiddenAncestor }
            XCTAssertEqual(sections.count, name == "ordinary settings" ? 1 : (name == "Agent" ? 2 : 3))
            let providerSections = sections.filter { !$0.usesIntrinsicHeight }
            XCTAssertEqual(providerSections.count, name == "Agent" ? 1 : 0)
            if name == "Agent" { XCTAssertEqual(providerSections.first?.contentViews.count, 2) }
            for section in providerSections {
                XCTAssertEqual(section.bounds.height, section.contentStack.fittingSize.height, accuracy: 1)
            }
            for section in sections {
                section.liveResizeOverrideForTesting = true
                section.invalidateIntrinsicContentSize()
            }

            for width: CGFloat in [700, 560, 700, 1000, 800] {
                window.setContentSize(NSSize(width: width, height: 1400))
                window.layoutIfNeeded()
                page.settleInitialLayout()
                for section in sections {
                    let naturalHeight = section.usesIntrinsicHeight
                        ? section.naturalHeight : section.contentStack.fittingSize.height
                    XCTAssertEqual(
                        section.bounds.height, naturalHeight, accuracy: 1,
                        "\(name) section \(section.headingLabel.stringValue) at width \(width)"
                    )
                }
            }
        }
    }

    func testSettleInitialLayoutKeepsWrappingGeometryStableAcrossNextLayout() throws {
        let row = SettingsRowView(
            title: "Progress",
            detail: "A long localized description that must wrap at the solved page width before the page becomes visible.",
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(title: "Menu", contentViews: [row])
        let content = DashboardSettingsComponents.makeSettingsPageContent([section])
        let page = DashboardScrollablePageViewController(wrapping: content)
        let window = makeWindow(width: 420, height: 520, hosting: page)
        defer { window.orderOut(nil) }

        page.settleInitialLayout()
        let initialRowFrame = row.convert(row.bounds, to: page.view)
        let initialSectionFrame = section.convert(section.bounds, to: page.view)

        // This models the next main-runloop work that used to commit wrapping
        // heights after the page had already been displayed.
        SettingsRowView.flushPendingWrappingHeightCommits(in: page.view)
        page.view.layoutSubtreeIfNeeded()

        assertFrame(row.convert(row.bounds, to: page.view), equals: initialRowFrame)
        assertFrame(section.convert(section.bounds, to: page.view), equals: initialSectionFrame)
    }

    private func assertFrame(_ actual: NSRect, equals expected: NSRect, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(actual.minX, expected.minX, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.minY, expected.minY, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.width, expected.width, accuracy: 0.5, file: file, line: line)
        XCTAssertEqual(actual.height, expected.height, accuracy: 0.5, file: file, line: line)
    }

    private func initialSettingsGeometry(of page: DashboardScrollablePageViewController) -> [NSRect] {
        descendants(of: page.view).compactMap { view in
            guard view is SettingsRowView || view is SettingsSectionView else { return nil }
            return view.convert(view.bounds, to: page.view)
        }
    }

    private func assertSettingsGeometry(
        _ actual: [NSRect],
        equals expected: [NSRect],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (actualFrame, expectedFrame) in zip(actual, expected) {
            assertFrame(actualFrame, equals: expectedFrame, file: file, line: line)
        }
    }

    func testControllerCreatesAndOwnsPageScrollChromeForOrdinaryContent() throws {
        let filler = tallFiller(height: 1800)
        let content = DashboardSettingsComponents.makeSettingsPageContent([filler])
        XCTAssertNil(firstDescendant(of: content, as: NSScrollView.self))

        let controller = DashboardScrollablePageViewController(wrapping: content)
        let window = makeWindow(width: 480, height: 280, hosting: controller)
        defer { window.orderOut(nil) }

        XCTAssertTrue(controller.pageScrollView === controller.scrollViewForTesting)
        XCTAssertTrue(controller.documentViewForTesting === controller.pageScrollView.documentView)
        XCTAssertTrue(controller.clipViewForTesting === controller.pageScrollView.contentView)
        XCTAssertTrue(controller.documentViewForTesting is DashboardSettingsDocumentView)
        XCTAssertTrue(controller.pageScrollView.contentView is NSClipView)
        XCTAssertFalse(controller.pageScrollView.contentView is DashboardClipView)
        XCTAssertTrue(content.isDescendant(of: controller.documentViewForTesting))
        XCTAssertFalse(content.superview === controller.documentViewForTesting)
        XCTAssertEqual(
            descendants(of: controller.view).compactMap { $0 as? NSScrollView }.count,
            1
        )

        XCTAssertEqual(controller.layoutPolicy, DashboardPageScrollLayoutPolicy.current)
        XCTAssertEqual(
            controller.pageScrollView.automaticallyAdjustsContentInsets,
            controller.layoutPolicy.automaticallyAdjustsContentInsets
        )
        XCTAssertEqual(controller.pageScrollView.contentInsets.top, 0, accuracy: 0.001)
        XCTAssertEqual(controller.pageScrollView.contentInsets.bottom, 0, accuracy: 0.001)
        XCTAssertEqual(controller.pageScrollView.verticalScrollElasticity, .none)
        XCTAssertEqual(controller.pageScrollView.horizontalScrollElasticity, .none)
        XCTAssertTrue(controller.clipViewObserverInstalledForTesting)
        XCTAssertTrue(controller.clipViewForTesting.postsBoundsChangedNotifications)
        XCTAssertTrue(controller.isAtTop)
        XCTAssertEqual(controller.scrollOffset, 0, accuracy: 1)

        let viewportFrameInPage = controller.pageScrollView.convert(
            controller.pageScrollView.bounds,
            to: controller.view
        )
        XCTAssertEqual(
            viewportFrameInPage.minY - controller.view.bounds.minY,
            controller.layoutPolicy.viewportTopInset,
            accuracy: 1
        )
        XCTAssertEqual(
            viewportFrameInPage.minX,
            controller.view.safeAreaRect.minX,
            accuracy: 1
        )
        XCTAssertEqual(
            viewportFrameInPage.maxX,
            controller.view.safeAreaRect.maxX,
            accuracy: 1
        )

        let document = try XCTUnwrap(controller.documentViewForTesting)
        XCTAssertEqual(
            content.frame.minX - document.bounds.minX,
            DashboardScrollablePageViewController.documentHorizontalInset,
            accuracy: 1
        )
        XCTAssertEqual(
            document.bounds.maxX - content.frame.maxX,
            DashboardScrollablePageViewController.documentHorizontalInset,
            accuracy: 1
        )
        XCTAssertEqual(controller.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        let contentInDocument = content.convert(content.bounds, to: document)
        XCTAssertEqual(
            contentInDocument.minY - document.bounds.minY,
            controller.documentTopSpacingForTesting,
            accuracy: 1
        )
    }

    func testNestedScrollViewIsNotTreatedAsThePageScrollView() throws {
        let nestedScroll = NSScrollView()
        nestedScroll.identifier = NSUserInterfaceItemIdentifier("nested-page-content-scroll")
        nestedScroll.hasVerticalScroller = true
        nestedScroll.drawsBackground = false
        nestedScroll.translatesAutoresizingMaskIntoConstraints = false
        let nestedDocument = NSView(frame: NSRect(x: 0, y: 0, width: 240, height: 2400))
        nestedScroll.documentView = nestedDocument
        nestedScroll.contentView.postsBoundsChangedNotifications = true
        nestedScroll.heightAnchor.constraint(equalToConstant: 120).isActive = true

        let filler = tallFiller(height: 1800)
        let content = NSView()
        content.translatesAutoresizingMaskIntoConstraints = false
        content.addSubview(nestedScroll)
        content.addSubview(filler)
        NSLayoutConstraint.activate([
            nestedScroll.topAnchor.constraint(equalTo: content.topAnchor),
            nestedScroll.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            nestedScroll.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            filler.topAnchor.constraint(equalTo: nestedScroll.bottomAnchor, constant: 8),
            filler.leadingAnchor.constraint(equalTo: content.leadingAnchor),
            filler.trailingAnchor.constraint(equalTo: content.trailingAnchor),
            filler.bottomAnchor.constraint(equalTo: content.bottomAnchor)
        ])

        let controller = DashboardScrollablePageViewController(wrapping: content)
        let window = makeWindow(width: 480, height: 280, hosting: controller)
        defer { window.orderOut(nil) }

        XCTAssertTrue(controller.pageScrollView !== nestedScroll)
        XCTAssertTrue(
            DashboardPageScrollPosition.firstScrollView(in: content) === nestedScroll
        )
        XCTAssertTrue(controller.clipViewForTesting !== nestedScroll.contentView)
        XCTAssertTrue(controller.clipViewObserverInstalledForTesting)

        nestedScroll.contentView.scroll(to: NSPoint(x: 0, y: 80))
        nestedScroll.reflectScrolledClipView(nestedScroll.contentView)
        XCTAssertTrue(controller.isAtTop)
        XCTAssertEqual(controller.scrollOffset, 0, accuracy: 1)

        nestedScroll.contentView.scroll(to: NSPoint(x: 0, y: 40))
        nestedScroll.reflectScrolledClipView(nestedScroll.contentView)

        var observedPageClipChanges = 0
        var observedNestedClipChanges = 0
        let pageObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: controller.clipViewForTesting,
            queue: nil
        ) { _ in
            observedPageClipChanges += 1
        }
        let nestedObserver = NotificationCenter.default.addObserver(
            forName: NSView.boundsDidChangeNotification,
            object: nestedScroll.contentView,
            queue: nil
        ) { _ in
            observedNestedClipChanges += 1
        }
        defer {
            NotificationCenter.default.removeObserver(pageObserver)
            NotificationCenter.default.removeObserver(nestedObserver)
        }

        nestedScroll.contentView.scroll(to: NSPoint(x: 0, y: 120))
        nestedScroll.reflectScrolledClipView(nestedScroll.contentView)
        XCTAssertEqual(controller.scrollOffset, 0, accuracy: 1)
        XCTAssertGreaterThan(observedNestedClipChanges, 0)
        XCTAssertEqual(observedPageClipChanges, 0)

        controller.restoreScrollOffset(140)
        window.layoutIfNeeded()
        XCTAssertFalse(controller.isAtTop)
        XCTAssertEqual(controller.scrollOffset, 140, accuracy: 2)
        XCTAssertEqual(
            DashboardPageScrollPosition.visualOffsetY(of: controller.pageScrollView),
            140,
            accuracy: 2
        )
        XCTAssertNotEqual(
            DashboardPageScrollPosition.visualOffsetY(of: nestedScroll),
            controller.scrollOffset,
            accuracy: 1
        )
        XCTAssertGreaterThan(observedPageClipChanges, 0)
    }

    func testScrollRestoreClampsAndSurvivesResizeOnFlippedDocument() throws {
        let controller = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)])
        )
        let window = makeWindow(width: 480, height: 280, hosting: controller)
        defer { window.orderOut(nil) }

        XCTAssertTrue(try XCTUnwrap(controller.documentViewForTesting).isFlipped)
        XCTAssertTrue(controller.isAtTop)
        XCTAssertEqual(controller.scrollOffset, 0, accuracy: 1)

        controller.restoreScrollOffset(0)
        XCTAssertEqual(controller.scrollOffset, 0, accuracy: 1)
        XCTAssertTrue(controller.isAtTop)

        controller.restoreScrollOffset(140)
        window.layoutIfNeeded()
        XCTAssertEqual(controller.scrollOffset, 140, accuracy: 2)
        XCTAssertFalse(controller.isAtTop)

        let geometry = DashboardScrollGeometry(
            documentBounds: try XCTUnwrap(controller.documentViewForTesting).bounds,
            viewportHeight: controller.clipViewForTesting.bounds.height,
            isDocumentFlipped: true
        )
        XCTAssertGreaterThan(geometry.maximumOffset, 140)

        controller.restoreScrollOffset(geometry.maximumOffset + 400)
        window.layoutIfNeeded()
        XCTAssertEqual(controller.scrollOffset, geometry.maximumOffset, accuracy: 2)

        window.setContentSize(NSSize(width: 480, height: 520))
        window.layoutIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        let resizedGeometry = DashboardScrollGeometry(
            documentBounds: try XCTUnwrap(controller.documentViewForTesting).bounds,
            viewportHeight: controller.clipViewForTesting.bounds.height,
            isDocumentFlipped: true
        )
        XCTAssertGreaterThanOrEqual(controller.scrollOffset, 0)
        XCTAssertLessThanOrEqual(
            controller.scrollOffset,
            resizedGeometry.maximumOffset + 1
        )
        XCTAssertEqual(
            controller.scrollOffset,
            resizedGeometry.clampedVisualOffset(controller.scrollOffset),
            accuracy: 2
        )
    }

    func testWindowControllerDelegatesScrollRestoreToThePageController() throws {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)])
        )
        let windowController = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in page },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
        defer { windowController.teardown() }

        windowController.open(initialSection: .advanced)
        let window = try XCTUnwrap(windowController.window)
        window.setContentSize(NSSize(width: 880, height: 620))
        window.layoutIfNeeded()
        windowController.contentHost.layoutSubtreeIfNeeded()

        let hostedPage = try XCTUnwrap(windowController.scrollablePageForTesting)
        XCTAssertTrue(hostedPage === page)
        XCTAssertTrue(windowController.pageContainerForTesting.currentPage === page)
        XCTAssertTrue(hostedPage.pageScrollView === page.pageScrollView)

        windowController.restorePageScrollOffsetY(160)
        XCTAssertEqual(hostedPage.scrollOffset, 160, accuracy: 2)
        XCTAssertEqual(windowController.pageScrollOffsetY(), 160, accuracy: 2)
        XCTAssertFalse(hostedPage.isAtTop)
        XCTAssertEqual(
            DashboardPageScrollPosition.visualOffsetY(of: hostedPage.pageScrollView),
            hostedPage.scrollOffset,
            accuracy: 2
        )
    }

    func testCompositionSettingsPagesAndAboutUseScrollableController() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-389-scrollable-page.db")
            )
        )
        let composition = appDelegate.dashboardCompositionForTesting
        defer { composition.teardownForTesting() }

        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .advanced))
        window.layoutIfNeeded()
        window.displayIfNeeded()

        let advancedPage = try XCTUnwrap(composition.scrollablePageForTesting)
        XCTAssertTrue(
            composition.pageContainerForTesting.currentPage is DashboardScrollablePageViewController
        )
        XCTAssertTrue(advancedPage.clipViewObserverInstalledForTesting)
        XCTAssertTrue(advancedPage.pageScrollView === advancedPage.scrollViewForTesting)
        let nestedScrollViews = descendants(of: advancedPage.hostedContentForTesting)
            .compactMap { $0 as? NSScrollView }
        if let nestedScroll = nestedScrollViews.first {
            XCTAssertTrue(advancedPage.pageScrollView !== nestedScroll)
        }

        composition.showSection(.about)
        window.layoutIfNeeded()
        let aboutPage = try XCTUnwrap(composition.scrollablePageForTesting)
        XCTAssertTrue(aboutPage.clipViewObserverInstalledForTesting)
        XCTAssertTrue(
            firstDescendant(
                of: try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view),
                as: NSScrollView.self
            ) === aboutPage.pageScrollView
        )
        window.setContentSize(NSSize(width: 800, height: 540))
        window.layoutIfNeeded()
        aboutPage.settleInitialLayout()
        XCTAssertGreaterThan(aboutPage.pageScrollView.documentView?.bounds.height ?? 0, aboutPage.pageScrollView.contentView.bounds.height)

        composition.showSection(.menuBar)
        window.setContentSize(NSSize(width: 880, height: 620))
        window.layoutIfNeeded()
        composition.contentHost.layoutSubtreeIfNeeded()
        let menuBarPage = try XCTUnwrap(composition.scrollablePageForTesting)
        let menuBarInitialGeometry = initialSettingsGeometry(of: menuBarPage)
        SettingsRowView.flushPendingWrappingHeightCommits(in: menuBarPage.view)
        menuBarPage.view.layoutSubtreeIfNeeded()
        assertSettingsGeometry(
            initialSettingsGeometry(of: menuBarPage),
            equals: menuBarInitialGeometry
        )
        composition.restorePageScrollOffsetY(96)
        XCTAssertEqual(composition.pageScrollOffsetY(), 96, accuracy: 2)
        XCTAssertEqual(menuBarPage.scrollOffset, 96, accuracy: 2)
        XCTAssertFalse(menuBarPage.isAtTop)
        XCTAssertTrue(menuBarPage.pageScrollView === menuBarPage.scrollViewForTesting)

        composition.showSection(.menu)
        window.layoutIfNeeded()
        let menuPage = try XCTUnwrap(composition.scrollablePageForTesting)
        let menuInitialGeometry = initialSettingsGeometry(of: menuPage)
        SettingsRowView.flushPendingWrappingHeightCommits(in: menuPage.view)
        menuPage.view.layoutSubtreeIfNeeded()
        assertSettingsGeometry(initialSettingsGeometry(of: menuPage), equals: menuInitialGeometry)
    }

    func testClipViewListeningLivesOnThePageNotTheWindow() throws {
        let repositoryRoot = try TestRepositoryRoot.locate(from: #filePath)
        let windowSource = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardWindowController.swift"
            ),
            encoding: .utf8
        )
        let pageSource = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardScrollablePageViewController.swift"
            ),
            encoding: .utf8
        )
        let settingsSource = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/Components/DashboardSettingsComponents.swift"
            ),
            encoding: .utf8
        )

        let sessionSource = try String(
            contentsOf: repositoryRoot.appendingPathComponent(
                "Sources/UI/Dashboard/DashboardPageSession.swift"
            ),
            encoding: .utf8
        )
        XCTAssertFalse(windowSource.contains("boundsDidChangeNotification"))
        XCTAssertFalse(windowSource.contains("postsBoundsChangedNotifications"))
        XCTAssertFalse(windowSource.contains("visualOffsetY(in: contentHost)"))
        XCTAssertFalse(windowSource.contains("restore(visualOffsetY: offset, in: contentHost)"))
        XCTAssertFalse(windowSource.contains("firstScrollView(in: contentHost)"))
        XCTAssertTrue(sessionSource.contains("scrollablePage?.scrollOffset"))
        XCTAssertTrue(sessionSource.contains("scrollablePage?.restoreScrollOffset"))
        XCTAssertTrue(windowSource.contains("applyTitlebarSeparators"))
        XCTAssertFalse(windowSource.contains("titlebarSeparatorStyle = .none"))
        XCTAssertFalse(windowSource.contains("allowedPocketEdges"))
        XCTAssertFalse(windowSource.contains("alwaysShownPocketEdges"))
        XCTAssertFalse(windowSource.contains("scrollPocketStyle"))
        XCTAssertFalse(windowSource.contains("topShadowTopInset"))
        XCTAssertFalse(windowSource.contains("NSScrollPocket"))
        XCTAssertFalse(windowSource.contains("preferredScrollEdgeEffectStyle"))
        XCTAssertFalse(windowSource.contains("dashboardPageScrollEdgeHairline"))

        XCTAssertTrue(pageSource.contains("boundsDidChangeNotification"))
        XCTAssertTrue(pageSource.contains("postsBoundsChangedNotifications"))
        XCTAssertTrue(pageSource.contains("let pageScrollView: NSScrollView"))
        XCTAssertTrue(pageSource.contains("var isAtTop"))
        XCTAssertTrue(pageSource.contains("var scrollOffset"))
        XCTAssertTrue(pageSource.contains("root.safeAreaLayoutGuide.leadingAnchor"))
        XCTAssertTrue(pageSource.contains("root.safeAreaLayoutGuide.trailingAnchor"))
        XCTAssertTrue(pageSource.contains("dashboardPageDocumentFill"))
        XCTAssertTrue(pageSource.contains("DashboardSettingsDocumentFillView"))
        XCTAssertTrue(pageSource.contains("DashboardSettingsContentHost"))
        XCTAssertTrue(pageSource.contains("greaterThanOrEqualTo: scrollView.safeAreaLayoutGuide.heightAnchor"))
        XCTAssertTrue(pageSource.contains("layoutPolicy.apply(to: scrollView)"))
        XCTAssertTrue(pageSource.contains("layoutPolicy.viewportTopInset"))
        XCTAssertTrue(pageSource.contains("documentView.addSubview(contentHost)"))
        XCTAssertTrue(pageSource.contains("documentView.addSubview(documentFill)"))
        XCTAssertTrue(pageSource.contains("contentView.bottomAnchor.constraint(equalTo: contentHost.bottomAnchor)"))
        XCTAssertTrue(pageSource.contains("equalToSystemSpacingBelow: contentHost.topAnchor"))
        XCTAssertFalse(pageSource.contains("spaciousTopSpacingMultiplier"))
        XCTAssertFalse(pageSource.contains("tallViewportHeight"))
        XCTAssertTrue(pageSource.contains("override func viewDidLayout()"))
        XCTAssertFalse(pageSource.contains("postsFrameChangedNotifications"))
        XCTAssertFalse(pageSource.contains("frameDidChangeNotification"))
        XCTAssertFalse(pageSource.contains("self?.updateTopSpacingModeIfNeeded()"))
        XCTAssertFalse(pageSource.contains("documentTopSpacingMultiplier"))
        XCTAssertFalse(pageSource.contains("window.isZoomed"))
        XCTAssertFalse(pageSource.contains(".fullScreen"))
        XCTAssertFalse(pageSource.contains("static let viewportTopInset: CGFloat = 0"))
        XCTAssertFalse(pageSource.contains("static let viewportTopInset: CGFloat = 52"))
        XCTAssertFalse(pageSource.contains("dashboardPageScrollEdgeHairline"))
        XCTAssertFalse(pageSource.contains("DashboardScrollEdgeHairline"))
        XCTAssertFalse(pageSource.contains("CAGradientLayer"))
        XCTAssertFalse(pageSource.contains("shadowRadius"))
        XCTAssertFalse(pageSource.contains("shadowOffset"))
        XCTAssertFalse(pageSource.contains("compressedContentHeight"))
        XCTAssertFalse(pageSource.contains("arrangedSubviews.filter"))
        XCTAssertFalse(pageSource.contains("content.fittingSize"))
        XCTAssertFalse(pageSource.contains("view.fittingSize.height"))
        XCTAssertFalse(pageSource.contains("content.intrinsicContentSize.height"))
        XCTAssertFalse(pageSource.contains("lastReportedHeight"))
        XCTAssertFalse(pageSource.contains("override func layout()"))
        XCTAssertFalse(pageSource.contains("greaterThanOrEqualTo: contentView.bottomAnchor"))
        XCTAssertFalse(pageSource.contains("lessThanOrEqualTo: contentHost.bottomAnchor"))
        XCTAssertFalse(pageSource.contains("NSStackView(views: [contentHost, documentFill])"))
        XCTAssertFalse(pageSource.contains("firstScrollView(in:"))
        XCTAssertFalse(pageSource.contains("allowedPocketEdges"))
        XCTAssertFalse(pageSource.contains("alwaysShownPocketEdges"))
        XCTAssertFalse(pageSource.contains("scrollPocketStyle"))
        XCTAssertFalse(pageSource.contains("topShadowTopInset"))
        XCTAssertFalse(pageSource.contains("NSScrollPocket"))
        XCTAssertFalse(pageSource.contains("automaticallyAdjustsSafeAreaInsets"))
        XCTAssertFalse(pageSource.contains("preferredSidebarThickness"))
        XCTAssertFalse(pageSource.contains("minimumSidebarThickness"))
        XCTAssertFalse(pageSource.contains("additionalSafeAreaInsets"))
        XCTAssertFalse(pageSource.contains("NSGlassEffectView"))
        XCTAssertFalse(pageSource.contains("NSVisualEffectView"))
        XCTAssertFalse(pageSource.contains("shadowOpacity"))
        XCTAssertFalse(pageSource.contains("titlebarAccessory"))

        XCTAssertTrue(settingsSource.contains("makeSettingsPageContent"))
        XCTAssertTrue(settingsSource.contains("addView(section, in: .top)"))
        XCTAssertTrue(settingsSource.contains("addView(heading, in: .top)"))
        XCTAssertFalse(settingsSource.contains("let viewportTopInset: CGFloat = 52"))
        XCTAssertFalse(settingsSource.contains("NSScrollView()"))
    }

    func testPreTahoeLayoutKeepsTitlebarClearanceWithoutSystemInsetAssumptions() throws {
        let shortPage = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 80)]),
            layoutPolicy: .titlebarClearance
        )
        let shortWindow = makeWindow(width: 480, height: 280, hosting: shortPage)
        defer { shortWindow.orderOut(nil) }
        shortWindow.setContentSize(NSSize(width: 480, height: 280))
        shortPage.view.frame = NSRect(x: 0, y: 0, width: 480, height: 280)
        shortWindow.layoutIfNeeded()
        shortPage.view.layoutSubtreeIfNeeded()

        XCTAssertEqual(shortPage.layoutPolicy, .titlebarClearance)
        XCTAssertFalse(shortPage.pageScrollView.automaticallyAdjustsContentInsets)
        XCTAssertEqual(shortPage.pageScrollView.contentInsets.top, 0, accuracy: 0.001)
        XCTAssertEqual(shortPage.pageScrollView.contentInsets.bottom, 0, accuracy: 0.001)
        XCTAssertEqual(shortPage.pageScrollView.scrollerInsets.top, 0, accuracy: 0.001)
        let shortViewport = shortPage.pageScrollView.convert(
            shortPage.pageScrollView.bounds,
            to: shortPage.view
        )
        XCTAssertEqual(
            shortViewport.minY - shortPage.view.bounds.minY,
            DashboardPageScrollLayoutPolicy.preTahoeTitlebarClearanceInset,
            accuracy: 1
        )
        XCTAssertTrue(shortPage.isAtTop)
        XCTAssertEqual(shortPage.scrollOffset, 0, accuracy: 1)
        let shortGeometry = DashboardScrollGeometry(scrollView: shortPage.pageScrollView)
        XCTAssertEqual(shortGeometry.topContentInset, 0, accuracy: 0.001)
        XCTAssertEqual(shortGeometry.restOriginY, shortPage.documentViewForTesting.bounds.minY, accuracy: 1)
        XCTAssertGreaterThan(shortPage.pageScrollView.bounds.height, 1)
        XCTAssertLessThanOrEqual(
            shortPage.documentViewForTesting.bounds.height - shortPage.pageScrollView.bounds.height,
            1
        )

        let tallPage = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .titlebarClearance
        )
        let tallWindow = makeWindow(width: 480, height: 280, hosting: tallPage)
        defer { tallWindow.orderOut(nil) }

        XCTAssertEqual(tallPage.scrollOffset, 0, accuracy: 1)
        XCTAssertTrue(tallPage.isAtTop)
        let tallViewport = tallPage.pageScrollView.convert(
            tallPage.pageScrollView.bounds,
            to: tallPage.view
        )
        XCTAssertEqual(
            tallViewport.minY - tallPage.view.bounds.minY,
            DashboardPageScrollLayoutPolicy.preTahoeTitlebarClearanceInset,
            accuracy: 1
        )
        let firstRow = tallPage.hostedContentForTesting
        let firstRowInPage = firstRow.convert(firstRow.bounds, to: tallPage.view)
        XCTAssertEqual(tallPage.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertEqual(
            firstRowInPage.minY,
            DashboardPageScrollLayoutPolicy.preTahoeTitlebarClearanceInset + systemTopSpacing(),
            accuracy: 1
        )

        tallPage.restoreScrollOffset(140)
        tallWindow.layoutIfNeeded()
        XCTAssertFalse(tallPage.isAtTop)
        XCTAssertEqual(tallPage.scrollOffset, 140, accuracy: 2)

        let geometry = DashboardScrollGeometry(scrollView: tallPage.pageScrollView)
        XCTAssertGreaterThan(geometry.maximumOffset, 140)
        tallPage.restoreScrollOffset(geometry.maximumOffset)
        tallWindow.layoutIfNeeded()
        XCTAssertEqual(tallPage.scrollOffset, geometry.maximumOffset, accuracy: 2)

        let replacement = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .titlebarClearance
        )
        tallWindow.contentViewController = replacement
        tallWindow.layoutIfNeeded()
        replacement.view.layoutSubtreeIfNeeded()
        XCTAssertTrue(replacement.isAtTop)
        XCTAssertEqual(replacement.scrollOffset, 0, accuracy: 1)
        XCTAssertFalse(replacement.pageScrollView.automaticallyAdjustsContentInsets)
    }

    func testCompactViewportKeepsFixedDocumentTopSpacing() throws {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .titlebarClearance
        )
        let window = makePageWindow(clipHeight: Self.compactClipHeight, hosting: page)
        defer { window.orderOut(nil) }

        XCTAssertEqual(
            page.clipViewForTesting.bounds.height,
            Self.compactClipHeight,
            accuracy: 2
        )
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        let viewport = page.pageScrollView.convert(page.pageScrollView.bounds, to: page.view)
        XCTAssertEqual(
            viewport.minY - page.view.bounds.minY,
            DashboardPageScrollLayoutPolicy.preTahoeTitlebarClearanceInset,
            accuracy: 1
        )
        XCTAssertEqual(page.pageScrollView.contentInsets.top, 0, accuracy: 0.001)
    }

    func testTallViewportKeepsFixedDocumentTopSpacing() throws {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .titlebarClearance
        )
        let window = makePageWindow(clipHeight: Self.tallClipHeight, hosting: page)
        defer { window.orderOut(nil) }

        XCTAssertEqual(
            page.clipViewForTesting.bounds.height,
            Self.tallClipHeight,
            accuracy: 2
        )
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        let viewport = page.pageScrollView.convert(page.pageScrollView.bounds, to: page.view)
        XCTAssertEqual(
            viewport.minY - page.view.bounds.minY,
            DashboardPageScrollLayoutPolicy.preTahoeTitlebarClearanceInset,
            accuracy: 1
        )
        XCTAssertEqual(page.pageScrollView.contentInsets.top, 0, accuracy: 0.001)
    }

    func testViewportResizeKeepsFixedDocumentTopSpacingAtRest() throws {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .titlebarClearance
        )
        let window = makePageWindow(clipHeight: Self.compactClipHeight, hosting: page)
        defer { window.orderOut(nil) }

        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        let compactViewport = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )

        resize(window, hosting: page, clipHeight: Self.tallClipHeight)
        XCTAssertEqual(
            page.clipViewForTesting.bounds.height,
            Self.tallClipHeight,
            accuracy: 2
        )
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        let tallViewport = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )
        XCTAssertEqual(
            tallViewport.minY - page.view.bounds.minY,
            compactViewport.minY - page.view.bounds.minY,
            accuracy: 1
        )
        XCTAssertEqual(page.pageScrollView.contentInsets.top, 0, accuracy: 0.001)

        resize(window, hosting: page, clipHeight: Self.compactClipHeight)
        XCTAssertEqual(
            page.clipViewForTesting.bounds.height,
            Self.compactClipHeight,
            accuracy: 2
        )
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        let restoredViewport = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )
        XCTAssertEqual(
            restoredViewport.minY - page.view.bounds.minY,
            DashboardPageScrollLayoutPolicy.preTahoeTitlebarClearanceInset,
            accuracy: 1
        )
    }

    func testViewportResizeKeepsScrollOffsetWhenNotAtTop() throws {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .titlebarClearance
        )
        let window = makePageWindow(clipHeight: Self.compactClipHeight, hosting: page)
        defer { window.orderOut(nil) }

        page.restoreScrollOffset(140)
        window.layoutIfNeeded()
        XCTAssertFalse(page.isAtTop)
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        let relativeVisibleBefore = visibleContentOrigin(in: page)

        resize(window, hosting: page, clipHeight: Self.tallClipHeight)
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertFalse(page.isAtTop)
        XCTAssertEqual(visibleContentOrigin(in: page), relativeVisibleBefore, accuracy: 2)
        XCTAssertEqual(
            page.scrollOffset,
            140,
            accuracy: 2
        )

        let spacingWhileTall = page.documentTopSpacingForTesting
        resize(window, hosting: page, clipHeight: Self.compactClipHeight)
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertFalse(page.isAtTop)
        XCTAssertEqual(visibleContentOrigin(in: page), relativeVisibleBefore, accuracy: 2)
        XCTAssertEqual(page.scrollOffset, 140, accuracy: 2)
        XCTAssertEqual(spacingWhileTall, systemTopSpacing(), accuracy: 1)
    }

    func testDocumentTopSpacingBelongsToTheScrollDocumentAndScrollsAway() throws {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .titlebarClearance
        )
        let window = makePageWindow(clipHeight: Self.tallClipHeight, hosting: page)
        defer { window.orderOut(nil) }

        let documentTopSpacing = page.documentTopSpacingForTesting
        XCTAssertEqual(documentTopSpacing, systemTopSpacing(), accuracy: 1)
        XCTAssertEqual(page.pageScrollView.contentInsets.top, 0, accuracy: 0.001)
        XCTAssertEqual(page.scrollOffset, 0, accuracy: 1)
        XCTAssertTrue(page.isAtTop)

        let viewportAtRest = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )
        XCTAssertEqual(
            viewportAtRest.minY - page.view.bounds.minY,
            DashboardPageScrollLayoutPolicy.preTahoeTitlebarClearanceInset,
            accuracy: 1
        )

        let firstRowInDocument = page.hostedContentForTesting.convert(
            page.hostedContentForTesting.bounds,
            to: page.documentViewForTesting
        )
        XCTAssertEqual(firstRowInDocument.minY, documentTopSpacing, accuracy: 1)

        let restVisible = page.clipViewForTesting.convert(
            page.clipViewForTesting.bounds,
            to: page.documentViewForTesting
        )
        XCTAssertEqual(
            restVisible.minY,
            page.documentViewForTesting.bounds.minY,
            accuracy: 1
        )
        XCTAssertGreaterThan(firstRowInDocument.minY, restVisible.minY)

        page.restoreScrollOffset(documentTopSpacing)
        window.layoutIfNeeded()
        XCTAssertEqual(page.scrollOffset, documentTopSpacing, accuracy: 2)
        XCTAssertFalse(page.isAtTop)

        let visibleAfterSpacing = page.clipViewForTesting.convert(
            page.clipViewForTesting.bounds,
            to: page.documentViewForTesting
        )
        XCTAssertEqual(visibleAfterSpacing.minY, firstRowInDocument.minY, accuracy: 2)

        let viewportAfterSpacing = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )
        XCTAssertEqual(
            viewportAfterSpacing.minY - page.view.bounds.minY,
            DashboardPageScrollLayoutPolicy.preTahoeTitlebarClearanceInset,
            accuracy: 1
        )
        XCTAssertEqual(page.pageScrollView.contentInsets.top, 0, accuracy: 0.001)

        page.restoreScrollOffset(documentTopSpacing + 80)
        window.layoutIfNeeded()
        let visibleFurther = page.clipViewForTesting.convert(
            page.clipViewForTesting.bounds,
            to: page.documentViewForTesting
        )
        XCTAssertGreaterThan(visibleFurther.minY, firstRowInDocument.minY)
        XCTAssertEqual(page.scrollOffset, documentTopSpacing + 80, accuracy: 2)
        let viewportFurther = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )
        XCTAssertEqual(
            viewportFurther.minY - page.view.bounds.minY,
            DashboardPageScrollLayoutPolicy.preTahoeTitlebarClearanceInset,
            accuracy: 1
        )

        page.restoreScrollOffset(0)
        window.layoutIfNeeded()
        XCTAssertTrue(page.isAtTop)
        XCTAssertEqual(page.scrollOffset, 0, accuracy: 1)
        let restoredVisible = page.clipViewForTesting.convert(
            page.clipViewForTesting.bounds,
            to: page.documentViewForTesting
        )
        XCTAssertEqual(
            restoredVisible.minY,
            page.documentViewForTesting.bounds.minY,
            accuracy: 1
        )
    }

    /// #690：拖窗口高度时，第一个分组标题和窗口顶部的距离在任何高度都不变，
    /// 像「系统设置」一样没有按高度分档的顶部留白。旧的 760pt 断点会让标题
    /// 在断点附近上下跳一段系统间距。
    func testFirstSectionHeadingStaysPutAcrossViewportHeights() throws {
        for policy in [DashboardPageScrollLayoutPolicy.titlebarClearance, .systemScrollEdge] {
            let section = SettingsSectionView(
                title: "System",
                contentViews: [SettingsRowView(title: "CC Switch", accessoryView: NSSwitch())]
            )
            let page = DashboardScrollablePageViewController(
                wrapping: DashboardSettingsComponents.makeSettingsPageContent([section, tallFiller(height: 1800)]),
                layoutPolicy: policy
            )
            let window = makePageWindow(clipHeight: Self.compactClipHeight, hosting: page)
            defer { window.orderOut(nil) }

            func headingTop() -> CGFloat {
                section.headingLabel.convert(section.headingLabel.bounds, to: page.view).minY
            }
            let restingTop = headingTop()
            let heights = Array(stride(from: 600, through: 860, by: 4))
                + Array(stride(from: 860, through: 600, by: -4))
            for height in heights {
                resize(window, hosting: page, clipHeight: CGFloat(height))
                XCTAssertTrue(page.isAtTop, "\(policy) clip \(height)")
                XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 0.5, "\(policy) clip \(height)")
                XCTAssertEqual(headingTop(), restingTop, accuracy: 0.5, "heading moved at \(policy) clip \(height)")
            }
        }
    }

    func testDashboardWindowUsesSystemTitlebarInsetsWithoutCustomScrollEdgeOverlay() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26,
            "Requires macOS 26 AppKit titlebar content insets; 14/15 layout is covered by injected titlebarClearance tests"
        )
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .systemScrollEdge
        )
        let windowController = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { _ in page },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
        defer { windowController.teardown() }

        windowController.open(initialSection: .advanced)
        let window = try XCTUnwrap(windowController.window)
        window.setContentSize(NSSize(width: 880, height: 620))
        window.layoutIfNeeded()
        window.displayIfNeeded()
        windowController.contentHost.layoutSubtreeIfNeeded()

        let hostedPage = try XCTUnwrap(windowController.scrollablePageForTesting)
        XCTAssertTrue(hostedPage === page)
        XCTAssertEqual(page.layoutPolicy, .systemScrollEdge)
        XCTAssertTrue(page.pageScrollView.automaticallyAdjustsContentInsets)
        XCTAssertEqual(page.layoutPolicy.viewportTopInset, 0, accuracy: 0.001)
        XCTAssertEqual(window.titlebarSeparatorStyle, .automatic)
        let splitController = try XCTUnwrap(
            window.contentViewController as? DashboardSplitViewController
        )
        XCTAssertEqual(splitController.splitViewItems[0].titlebarSeparatorStyle, .none)
        XCTAssertEqual(
            try XCTUnwrap(splitController.contentSplitViewItem).titlebarSeparatorStyle,
            .automatic
        )
        if #available(macOS 26.1, *) {
            let edge = try XCTUnwrap(
                splitController.contentScrollEdgeAccessory as? NSSplitViewItemAccessoryViewController
            )
            XCTAssertEqual(splitController.contentSplitViewItem?.topAlignedAccessoryViewControllers, [edge])
            XCTAssertIdentical(edge.preferredScrollEdgeEffectStyle, NSScrollEdgeEffectStyle.soft)
            let search = try XCTUnwrap(splitController.splitViewItems[0].topAlignedAccessoryViewControllers.first)
            XCTAssertIdentical(search.preferredScrollEdgeEffectStyle, NSScrollEdgeEffectStyle.soft)
        }

        let viewportFrameInPage = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )
        XCTAssertEqual(viewportFrameInPage.minY - page.view.bounds.minY, 0, accuracy: 1)

        let titlebarHeight = window.frame.height - window.contentLayoutRect.height
        XCTAssertGreaterThan(titlebarHeight, 1)
        XCTAssertEqual(page.pageScrollView.contentInsets.top, titlebarHeight, accuracy: 1)
        XCTAssertEqual(page.pageScrollView.contentInsets.bottom, 0, accuracy: 0.001)
        XCTAssertEqual(page.clipViewForTesting.contentInsets.top, titlebarHeight, accuracy: 1)

        XCTAssertTrue(page.isAtTop)
        XCTAssertEqual(page.scrollOffset, 0, accuracy: 1)
        let restVisible = page.clipViewForTesting.convert(
            page.clipViewForTesting.bounds,
            to: page.documentViewForTesting
        )
        XCTAssertEqual(
            restVisible.minY,
            page.documentViewForTesting.bounds.minY - page.pageScrollView.contentInsets.top,
            accuracy: 1
        )

        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)

        page.restoreScrollOffset(140)
        window.layoutIfNeeded()
        XCTAssertFalse(page.isAtTop)
        XCTAssertEqual(page.scrollOffset, 140, accuracy: 2)

        window.setContentSize(NSSize(width: 880, height: 720))
        window.layoutIfNeeded()
        page.view.layoutSubtreeIfNeeded()
        let resizedGeometry = DashboardScrollGeometry(scrollView: page.pageScrollView)
        XCTAssertGreaterThan(page.pageScrollView.contentInsets.top, 0)
        XCTAssertGreaterThanOrEqual(page.scrollOffset, 0)
        XCTAssertLessThanOrEqual(
            page.scrollOffset,
            resizedGeometry.maximumOffset + 1
        )
        XCTAssertEqual(
            page.scrollOffset,
            resizedGeometry.clampedVisualOffset(page.scrollOffset),
            accuracy: 2
        )

        page.restoreScrollOffset(0)
        window.layoutIfNeeded()
        XCTAssertTrue(page.isAtTop)
        XCTAssertEqual(page.scrollOffset, 0, accuracy: 1)

        XCTAssertNil(firstDescendant(of: page.view, as: NSVisualEffectView.self))
        XCTAssertEqual(
            descendants(of: page.view).compactMap { $0 as? NSScrollView }.count,
            1
        )
        XCTAssertTrue(
            descendants(of: page.view).allSatisfy { view in
                view.layer?.shadowOpacity ?? 0 == 0
            }
        )
        XCTAssertTrue(windowController.accessoryHostForTesting.mountedKind == .none)
    }

    func testSystemScrollEdgeCompactViewportKeepsFixedDocumentTopSpacing() {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .systemScrollEdge
        )
        let window = makePageWindow(clipHeight: Self.compactClipHeight, hosting: page)
        defer { window.orderOut(nil) }

        XCTAssertTrue(page.pageScrollView.automaticallyAdjustsContentInsets)
        XCTAssertEqual(page.layoutPolicy.viewportTopInset, 0, accuracy: 0.001)
        XCTAssertEqual(
            page.clipViewForTesting.bounds.height,
            Self.compactClipHeight,
            accuracy: 2
        )
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        let viewport = page.pageScrollView.convert(page.pageScrollView.bounds, to: page.view)
        XCTAssertEqual(viewport.minY - page.view.bounds.minY, 0, accuracy: 1)
    }

    func testSystemScrollEdgeTallViewportKeepsFixedDocumentTopSpacing() {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .systemScrollEdge
        )
        let window = makePageWindow(clipHeight: Self.tallClipHeight, hosting: page)
        defer { window.orderOut(nil) }

        XCTAssertTrue(page.pageScrollView.automaticallyAdjustsContentInsets)
        XCTAssertEqual(page.layoutPolicy.viewportTopInset, 0, accuracy: 0.001)
        XCTAssertEqual(
            page.clipViewForTesting.bounds.height,
            Self.tallClipHeight,
            accuracy: 2
        )
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        let viewport = page.pageScrollView.convert(page.pageScrollView.bounds, to: page.view)
        XCTAssertEqual(viewport.minY - page.view.bounds.minY, 0, accuracy: 1)
    }

    func testSystemScrollEdgeViewportResizeKeepsFixedDocumentTopSpacingAtRest() {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .systemScrollEdge
        )
        let window = makePageWindow(clipHeight: Self.compactClipHeight, hosting: page)
        defer { window.orderOut(nil) }

        let compactViewport = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        XCTAssertEqual(compactViewport.minY - page.view.bounds.minY, 0, accuracy: 1)

        resize(window, hosting: page, clipHeight: Self.tallClipHeight)
        XCTAssertEqual(
            page.clipViewForTesting.bounds.height,
            Self.tallClipHeight,
            accuracy: 2
        )
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        let tallViewport = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )
        XCTAssertEqual(
            tallViewport.minY - page.view.bounds.minY,
            compactViewport.minY - page.view.bounds.minY,
            accuracy: 1
        )

        resize(window, hosting: page, clipHeight: Self.compactClipHeight)
        XCTAssertEqual(
            page.clipViewForTesting.bounds.height,
            Self.compactClipHeight,
            accuracy: 2
        )
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertTrue(page.isAtTop)
        let restoredViewport = page.pageScrollView.convert(
            page.pageScrollView.bounds,
            to: page.view
        )
        XCTAssertEqual(restoredViewport.minY - page.view.bounds.minY, 0, accuracy: 1)
    }

    func testSystemScrollEdgeViewportResizeKeepsScrollOffsetWhenNotAtTop() {
        let page = DashboardScrollablePageViewController(
            wrapping: DashboardSettingsComponents.makeSettingsPageContent([tallFiller(height: 1800)]),
            layoutPolicy: .systemScrollEdge
        )
        let window = makePageWindow(clipHeight: Self.compactClipHeight, hosting: page)
        defer { window.orderOut(nil) }

        page.restoreScrollOffset(140)
        window.layoutIfNeeded()
        XCTAssertFalse(page.isAtTop)
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        let relativeVisibleBefore = visibleContentOrigin(in: page)

        resize(window, hosting: page, clipHeight: Self.tallClipHeight)
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertFalse(page.isAtTop)
        XCTAssertEqual(visibleContentOrigin(in: page), relativeVisibleBefore, accuracy: 2)
        XCTAssertEqual(
            page.scrollOffset,
            140,
            accuracy: 2
        )

        let spacingWhileTall = page.documentTopSpacingForTesting
        resize(window, hosting: page, clipHeight: Self.compactClipHeight)
        XCTAssertEqual(page.documentTopSpacingForTesting, systemTopSpacing(), accuracy: 1)
        XCTAssertFalse(page.isAtTop)
        XCTAssertEqual(visibleContentOrigin(in: page), relativeVisibleBefore, accuracy: 2)
        XCTAssertEqual(page.scrollOffset, 140, accuracy: 2)
        XCTAssertEqual(spacingWhileTall, systemTopSpacing(), accuracy: 1)
    }

    func testOfficialDashboardPagesDoNotPublishTopAccessory() throws {
        let repositoryRoot = try TestRepositoryRoot.locate(from: #filePath)
        let dashboardRoot = repositoryRoot.appendingPathComponent("Sources/UI/Dashboard")
        let enumerator = try XCTUnwrap(
            FileManager.default.enumerator(
                at: dashboardRoot,
                includingPropertiesForKeys: nil
            )
        )
        var pageSources: [URL] = []
        var dashboardSources: [URL] = []
        while let item = enumerator.nextObject() as? URL {
            guard item.pathExtension == "swift" else { continue }
            dashboardSources.append(item)
            if item.path.contains("/Pages/") {
                pageSources.append(item)
            }
        }
        XCTAssertFalse(pageSources.isEmpty)

        for url in pageSources {
            let source = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(
                source.contains("DashboardPageTopAccessoryProviding"),
                "Official page \(url.lastPathComponent) must not invent accessory ownership"
            )
            XCTAssertFalse(source.contains("dashboardPageTopAccessory"))
            XCTAssertFalse(source.contains("NSSplitViewItemAccessoryViewController"))
            XCTAssertFalse(source.contains("preferredScrollEdgeEffectStyle"))
            XCTAssertFalse(
                source.contains("NSSearchField("),
                "Official page \(url.lastPathComponent) has no floating search chrome"
            )
        }

        var protocolAdopters: [String] = []
        for url in dashboardSources {
            let source = try String(contentsOf: url, encoding: .utf8)
            let name = url.lastPathComponent
            if name == "DashboardPageTopAccessory.swift" {
                XCTAssertTrue(source.contains("protocol DashboardPageTopAccessoryProviding"))
                continue
            }
            if source.contains("DashboardPageTopAccessoryProviding") {
                protocolAdopters.append(name)
            }
        }
        XCTAssertEqual(
            protocolAdopters,
            ["DashboardAccessoryHarnessController.swift"],
            "Only the non-production harness may adopt page top accessory ownership"
        )
    }

    /// Diagnostic only: the public `preferredScrollEdgeEffectStyle` setter
    /// exists on split-item accessories. Production pages must not install an
    /// accessory or force `.soft` / `.hard`; AppKit chooses the edge style.
    func testShellScrollEdgeAccessorySurvivesPageAccessoryMountAndRemoval() throws {
        try XCTSkipUnless(
            ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26,
            "Public scroll-edge style APIs and split-item accessories require macOS 26"
        )

        let chrome = ScrollEdgeProbeAccessoryController()
        var chromePage: ScrollEdgeChromePage?
        let dashboard = DashboardShellTestHarness(
            actions: DashboardWindowControllerActions(
                makeSectionPage: { section in
                    let content = DashboardSettingsComponents.makeSettingsPageContent(
                        [self.tallFiller(height: 1800)]
                    )
                    if section == .menu {
                        let page = ScrollEdgeChromePage(
                            wrapping: content,
                            accessory: .contentSplitItem(viewController: chrome)
                        )
                        chromePage = page
                        return page
                    }
                    return DashboardScrollablePageViewController(
                        wrapping: content,
                        layoutPolicy: .systemScrollEdge
                    )
                },
                makeProviderPage: { _ in DashboardHostedPageViewController() },
                providerChoices: { [] },
                prepareForPageReplacement: {},
                didShowPage: {},
                didClose: {},
                didResize: {}
            )
        )
        defer { dashboard.teardown() }
        dashboard.open(initialSection: .general)
        let dashboardWindow = try XCTUnwrap(dashboard.window)
        dashboardWindow.setContentSize(NSSize(width: 880, height: 620))
        dashboardWindow.layoutIfNeeded()
        dashboardWindow.displayIfNeeded()

        let dashboardPage = try XCTUnwrap(dashboard.scrollablePageForTesting)
        let dashboardSplit = try XCTUnwrap(
            dashboardWindow.contentViewController as? DashboardSplitViewController
        )
        let dashboardContentItem = try XCTUnwrap(dashboardSplit.contentSplitViewItem)
        XCTAssertEqual(dashboard.accessoryHostForTesting.mountedKind, .none)
        XCTAssertTrue(dashboardWindow.titlebarAccessoryViewControllers.isEmpty)
        XCTAssertEqual(
            Array(DashboardToolbarController.defaultItemIdentifiers.prefix(3)),
            [.flexibleSpace, .toggleSidebar, .sidebarTrackingSeparator]
        )
        XCTAssertEqual(
            dashboardWindow.toolbar?.items.map(\.itemIdentifier),
            DashboardToolbarController.defaultItemIdentifiers
        )
        XCTAssertTrue(dashboardPage.pageScrollView.automaticallyAdjustsContentInsets)
        XCTAssertGreaterThan(dashboardPage.pageScrollView.contentInsets.top, 1)
        dashboardPage.restoreScrollOffset(120)
        dashboardWindow.layoutIfNeeded()
        XCTAssertGreaterThan(dashboardPage.scrollOffset, 1)
        XCTAssertEqual(dashboard.accessoryHostForTesting.mountedKind, .none)

        guard #available(macOS 26.0, *) else { return }
        let shellAccessories = dashboardContentItem.topAlignedAccessoryViewControllers

        dashboard.showSection(.menu)
        dashboardWindow.layoutIfNeeded()
        dashboardWindow.displayIfNeeded()
        XCTAssertEqual(dashboard.accessoryHostForTesting.mountedKind, .contentSplitItem)
        XCTAssertEqual(dashboardContentItem.topAlignedAccessoryViewControllers.count, shellAccessories.count + 1)
        let accessory = try XCTUnwrap(
            dashboard.accessoryHostForTesting.contentSplitItemAccessoryForTesting
                as? NSSplitViewItemAccessoryViewController
        )
        XCTAssertTrue(dashboardContentItem.topAlignedAccessoryViewControllers.contains(accessory))
        XCTAssertGreaterThan(chrome.view.fittingSize.height, 1)
        let mountedChrome = try XCTUnwrap(chromePage)
        XCTAssertTrue(mountedChrome.scrollPage.pageScrollView.automaticallyAdjustsContentInsets)
        XCTAssertGreaterThan(mountedChrome.scrollPage.pageScrollView.contentInsets.top, 1)
        mountedChrome.scrollPage.restoreScrollOffset(120)
        dashboardWindow.layoutIfNeeded()
        XCTAssertGreaterThan(mountedChrome.scrollPage.scrollOffset, 1)
        XCTAssertEqual(dashboardContentItem.topAlignedAccessoryViewControllers.count, shellAccessories.count + 1)

        dashboard.showSection(.general)
        dashboardWindow.layoutIfNeeded()
        XCTAssertEqual(dashboard.accessoryHostForTesting.mountedKind, .none)
        XCTAssertEqual(dashboardContentItem.topAlignedAccessoryViewControllers, shellAccessories)
    }

    private static let compactClipHeight: CGFloat = 620
    private static let tallClipHeight: CGFloat = 800

    private func pageHeight(
        forClipHeight clipHeight: CGFloat,
        policy: DashboardPageScrollLayoutPolicy
    ) -> CGFloat {
        clipHeight + policy.viewportTopInset
    }

    /// The public Auto Layout system spacing the page uses above its first
    /// section, measured instead of hard-coded so it follows the OS value.
    private func systemTopSpacing() -> CGFloat {
        // Same relation as the page: a child placed one system spacing below
        // its container's top edge.
        let container = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 200))
        let child = NSView()
        child.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(child)
        NSLayoutConstraint.activate([
            child.topAnchor.constraint(equalToSystemSpacingBelow: container.topAnchor, multiplier: 1),
            child.heightAnchor.constraint(equalToConstant: 10),
            child.leadingAnchor.constraint(equalTo: container.leadingAnchor)
        ])
        container.layoutSubtreeIfNeeded()
        return container.bounds.maxY - child.frame.maxY
    }

    private func makePageWindow(
        clipHeight: CGFloat,
        hosting page: DashboardScrollablePageViewController,
        width: CGFloat = 880
    ) -> NSWindow {
        let height = pageHeight(forClipHeight: clipHeight, policy: page.layoutPolicy)
        let window = makeWindow(width: width, height: height, hosting: page)
        applyClipHeight(clipHeight, to: page, width: width)
        return window
    }

    private func resize(
        _ window: NSWindow,
        hosting page: DashboardScrollablePageViewController,
        clipHeight: CGFloat,
        width: CGFloat = 880
    ) {
        let height = pageHeight(forClipHeight: clipHeight, policy: page.layoutPolicy)
        window.setContentSize(NSSize(width: width, height: height))
        applyClipHeight(clipHeight, to: page, width: width)
    }

    /// Drive the page clip view to an exact height so breakpoint tests do not
    /// depend on screen-available window size. Mode switch happens in
    /// `viewDidLayout`; compensation is applied on the following pass.
    private func applyClipHeight(
        _ clipHeight: CGFloat,
        to page: DashboardScrollablePageViewController,
        width: CGFloat
    ) {
        let height = pageHeight(forClipHeight: clipHeight, policy: page.layoutPolicy)
        page.view.setFrameSize(NSSize(width: width, height: height))
        page.view.needsLayout = true
        page.view.layoutSubtreeIfNeeded()
        page.pageScrollView.tile()
        if abs(page.clipViewForTesting.bounds.height - clipHeight) > 2 {
            var scrollFrame = page.pageScrollView.frame
            scrollFrame.size.height = clipHeight
            page.pageScrollView.setFrameSize(scrollFrame.size)
            page.pageScrollView.tile()
            page.clipViewForTesting.setFrameSize(
                NSSize(width: max(page.clipViewForTesting.bounds.width, 1), height: clipHeight)
            )
            page.pageScrollView.tile()
        }
        page.view.needsLayout = true
        page.view.layoutSubtreeIfNeeded()
        page.view.needsLayout = true
        page.view.layoutSubtreeIfNeeded()
        page.view.needsLayout = true
        page.view.layoutSubtreeIfNeeded()
        XCTAssertEqual(
            page.clipViewForTesting.bounds.height,
            clipHeight,
            accuracy: 2,
            "Breakpoint tests must pin clip-view height, not window/screen size"
        )
    }

    private func visibleContentOrigin(in page: DashboardScrollablePageViewController) -> CGFloat {
        let visible = page.clipViewForTesting.convert(
            page.clipViewForTesting.bounds,
            to: page.documentViewForTesting
        )
        let content = page.hostedContentForTesting.convert(
            page.hostedContentForTesting.bounds,
            to: page.documentViewForTesting
        )
        return visible.minY - content.minY
    }

    private func makeWindow(
        width: CGFloat,
        height: CGFloat,
        hosting controller: NSViewController
    ) -> NSWindow {
        let window = UnconstrainedLayoutWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = controller
        window.setContentSize(NSSize(width: width, height: height))
        controller.view.setFrameSize(NSSize(width: width, height: height))
        window.layoutIfNeeded()
        controller.view.layoutSubtreeIfNeeded()
        if let page = controller as? DashboardScrollablePageViewController {
            page.pageScrollView.tile()
            page.view.needsLayout = true
            page.view.layoutSubtreeIfNeeded()
            page.view.needsLayout = true
            page.view.layoutSubtreeIfNeeded()
        }
        return window
    }

    private func tallFiller(height: CGFloat) -> NSView {
        let filler = NSView()
        filler.translatesAutoresizingMaskIntoConstraints = false
        filler.heightAnchor.constraint(equalToConstant: height).isActive = true
        return filler
    }

    private func firstDescendant<T: NSView>(of view: NSView, as type: T.Type) -> T? {
        if let match = view as? T { return match }
        for child in view.subviews {
            if let match = firstDescendant(of: child, as: type) { return match }
        }
        return nil
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + descendants(of: $0) }
    }
}

/// Test windows must not shrink to the host screen, or breakpoint fixtures
/// would depend on CI display size.
private final class UnconstrainedLayoutWindow: NSWindow {
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect {
        frameRect
    }
}

private final class ScrollEdgeChromePage: NSViewController, DashboardPageTopAccessoryProviding {
    let dashboardPageTopAccessory: DashboardPageTopAccessory
    let scrollPage: DashboardScrollablePageViewController

    init(wrapping content: NSView, accessory: DashboardPageTopAccessory) {
        dashboardPageTopAccessory = accessory
        scrollPage = DashboardScrollablePageViewController(
            wrapping: content,
            layoutPolicy: .systemScrollEdge
        )
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        addChild(scrollPage)
        view = scrollPage.view
    }
}

private final class ScrollEdgeProbeAccessoryController: NSViewController {
    init() {
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func loadView() {
        let strip = ScrollEdgeProbeAccessoryView()
        let label = NSTextField(labelWithString: "Scroll-edge probe")
        label.translatesAutoresizingMaskIntoConstraints = false
        strip.addSubview(label)
        NSLayoutConstraint.activate([
            label.leadingAnchor.constraint(equalTo: strip.leadingAnchor, constant: 12),
            label.centerYAnchor.constraint(equalTo: strip.centerYAnchor)
        ])
        view = strip
    }
}

private final class ScrollEdgeProbeAccessoryView: NSView {
    init() {
        super.init(frame: NSRect(x: 0, y: 0, width: 240, height: 36))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override var intrinsicContentSize: NSSize {
        NSSize(width: NSView.noIntrinsicMetric, height: 36)
    }
}
