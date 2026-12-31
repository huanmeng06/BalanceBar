import AppKit
import XCTest
@testable import BalanceBar

@MainActor
final class SettingsSectionViewTests: XCTestCase {
    func testNativeSectionUsesAutoLayoutHierarchyAndSkipsLegacyCardHeightLoop() throws {
        DashboardSettingsLayoutMetrics.reset()
        let row = SettingsRowView(
            title: "Silent Launch",
            detail: "Start in the background without opening the dashboard.",
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(title: "Startup", contentViews: [row])

        XCTAssertEqual(section.cardView.orientation, .vertical)
        XCTAssertEqual(section.cardView.spacing, 0)
        XCTAssertEqual(section.contentStack.orientation, .vertical)
        XCTAssertEqual(section.contentStack.spacing, SettingsSectionView.headingToCardSpacing)
        XCTAssertEqual(section.headingLabel.font, SettingsSectionView.headingFont)
        XCTAssertEqual(section.headingLabel.stringValue, "Startup")
        XCTAssertEqual(section.cardView.layer?.cornerRadius, SettingsSectionView.cornerRadius)
        XCTAssertEqual(section.contentHuggingPriority(for: .vertical), .required)
        XCTAssertEqual(section.contentCompressionResistancePriority(for: .vertical), .required)
        XCTAssertEqual(section.cardView.contentHuggingPriority(for: .vertical), .required)
        XCTAssertIdentical(section.rowsStack, section.cardView)
        XCTAssertEqual(section.contentViews.count, 1)
        XCTAssertTrue(section.separators.isEmpty)
        XCTAssertFalse(
            section.cardView.constraints.contains { constraint in
                constraint.firstAttribute == .height
                    && constraint.secondItem == nil
                    && constraint.relation == .equal
            }
        )

        let window = makeTestWindow(width: 640)
        window.contentView = section
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        section.layoutSubtreeIfNeeded()

        XCTAssertGreaterThanOrEqual(row.frame.height, SettingsRowView.minimumHeight)
        XCTAssertEqual(section.cardView.frame.height, row.frame.height, accuracy: 0.5)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.textLineMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.controlFittingMeasurements, 0)
    }

    func testRevealHighlightInsetsVisibleCardEdgesAndReplacesPreviousHighlight() throws {
        let rows = ["Hidden start", "First", "Middle", "Last", "Hidden end"].map { SettingsRowView(title: $0) }
        rows[0].isHidden = true
        rows[4].isHidden = true
        let section = SettingsSectionView(title: "Settings", contentViews: rows)
        let window = makeTestWindow(width: 640)
        window.contentView = section
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        section.cardView.layer?.cornerCurve = .continuous
        let key = DashboardSettingsComponents.revealHighlightAnimationKey
        let border = SettingsSectionView.borderWidth

        func check(_ row: SettingsRowView, top: Bool, bottom: Bool) throws -> CALayer {
            let background = row.layer?.backgroundColor
            let before = CACurrentMediaTime()
            DashboardSettingsComponents.flashRevealHighlight(
                on: row, startingAt: before + DashboardSettingsComponents.revealHighlightDelay, reduceMotion: false
            )
            let after = CACurrentMediaTime()
            let parent = try XCTUnwrap(row.layer)
            let highlight = try XCTUnwrap(parent.sublayers?.first)
            XCTAssertEqual(highlight.name, key)
            XCTAssertEqual(parent.backgroundColor, background)
            XCTAssertEqual(highlight.cornerCurve, .continuous)
            XCTAssertEqual(highlight.cornerRadius, top || bottom ? SettingsSectionView.cornerRadius - border : 0)
            let minYInset = (parent.isGeometryFlipped ? top : bottom) ? border : 0
            let maxYInset = (parent.isGeometryFlipped ? bottom : top) ? border : 0
            XCTAssertEqual(highlight.frame.minX, parent.bounds.minX + border, accuracy: 0.01)
            XCTAssertEqual(highlight.frame.maxX, parent.bounds.maxX - border, accuracy: 0.01)
            XCTAssertEqual(highlight.frame.minY, parent.bounds.minY + minYInset, accuracy: 0.01)
            XCTAssertEqual(highlight.frame.maxY, parent.bounds.maxY - maxYInset, accuracy: 0.01)
            var corners: CACornerMask = []
            if minYInset > 0 { corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
            if maxYInset > 0 { corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }
            XCTAssertEqual(highlight.maskedCorners, corners)
            let animation = try XCTUnwrap(highlight.animation(forKey: key) as? CAKeyframeAnimation)
            let delay = DashboardSettingsComponents.revealHighlightDelay
            XCTAssertEqual(delay, 0.35, accuracy: 0.001)
            XCTAssertGreaterThanOrEqual(animation.beginTime, highlight.convertTime(before + delay, from: nil))
            XCTAssertLessThanOrEqual(animation.beginTime, highlight.convertTime(after + delay, from: nil))
            XCTAssertEqual(animation.fillMode, .backwards)
            XCTAssertEqual(animation.duration, 2.3, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(animation.keyTimes?[1]).doubleValue * animation.duration, 0.5, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(animation.keyTimes?[2]).doubleValue * animation.duration, 1.7, accuracy: 0.001)
            XCTAssertEqual(animation.duration + delay, DashboardSettingsComponents.revealHighlightDuration, accuracy: 0.001)
            XCTAssertEqual(animation.timingFunctions?.count, 3)
            return highlight
        }

        let first = try check(rows[1], top: true, bottom: false)
        _ = try check(rows[2], top: false, bottom: false)
        _ = try check(rows[3], top: false, bottom: true)
        rows[2].isHidden = true
        rows[3].isHidden = true
        section.reconcileSeparators()
        window.layoutIfNeeded()
        let replacement = try check(rows[1], top: true, bottom: true)
        XCTAssertNil(first.superlayer)
        DashboardSettingsComponents.removeRevealHighlight(from: rows[1])
        XCTAssertNil(replacement.superlayer)
    }

    func testRevealHighlightKeepsTheTargetsRoundedCorners() throws {
        let target = NSView(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
        target.wantsLayer = true
        let layer = try XCTUnwrap(target.layer)
        layer.cornerRadius = 10
        layer.cornerCurve = .continuous

        DashboardSettingsComponents.flashRevealHighlight(on: target)
        defer { DashboardSettingsComponents.removeRevealHighlight(from: target) }
        let highlight = try XCTUnwrap(layer.sublayers?.first { $0.name == DashboardSettingsComponents.revealHighlightAnimationKey })
        XCTAssertGreaterThanOrEqual(highlight.cornerRadius, layer.cornerRadius)
        XCTAssertEqual(highlight.cornerCurve, layer.cornerCurve)
        XCTAssertEqual(highlight.maskedCorners, layer.maskedCorners)
    }

    func testSectionHeightFollowsArrangedRowsAndSeparatorsWithoutParentRemeasurement() throws {
        DashboardSettingsLayoutMetrics.reset()
        let first = SettingsRowView(title: "First", accessoryView: NSSwitch())
        let second = SettingsRowView(
            title: "Second",
            detail: "A second native row keeps its own intrinsic height.",
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(title: "Native", contentViews: [first, second])
        let window = makeTestWindow(width: 880)
        let host = pinningHost(for: section, in: window, width: 880)
        defer { window.orderOut(nil) }

        XCTAssertEqual(section.separators.count, 1)
        let expectedHeight = first.frame.height
            + second.frame.height
            + DashboardSettingsComponents.settingsSeparatorHeight
        XCTAssertEqual(section.cardView.frame.height, expectedHeight, accuracy: 0.5)
        XCTAssertGreaterThan(section.frame.height, section.cardView.frame.height)
        XCTAssertEqual(
            section.headingLabel.frame.minY - section.cardView.frame.maxY,
            SettingsSectionView.headingToCardSpacing,
            accuracy: 1.0
        )
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)

        pin(section, to: host, window: window, width: 516)
        let narrowHeight = first.frame.height
            + second.frame.height
            + DashboardSettingsComponents.settingsSeparatorHeight
        XCTAssertEqual(section.cardView.frame.height, narrowHeight, accuracy: 0.5)
        XCTAssertEqual(section.cardView.frame.width, section.frame.width, accuracy: 0.5)
        XCTAssertEqual(first.frame.width, section.cardView.frame.width, accuracy: 0.5)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
    }

    func testMixedLegacyAndNativeRowsKeepBaselineCardHeightWithoutLegacyCardView() throws {
        DashboardSettingsLayoutMetrics.reset()
        let legacy = DashboardSettingsComponents.makeSettingsRow(
            tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLogin),
            subtitle: tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginDescription),
            control: NSSwitch()
        )
        let native = SettingsRowView(
            title: tr(.keyDashboardGeneralAndRefreshPagesSilentLaunch),
            detail: tr(.keyDashboardGeneralAndRefreshPagesSilentLaunchDescription),
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(
            title: tr(.keyDashboardGeneralAndRefreshPagesStartup),
            contentViews: [legacy, native]
        )
        let window = makeTestWindow(width: 880)
        _ = pinningHost(for: section, in: window, width: 880)
        defer { window.orderOut(nil) }

        let expected = DashboardSettingsComponents.settingsSectionIntrinsicHeight(
            rowsStack: section.rowsStack,
            separators: section.separators
        )
        XCTAssertEqual(section.cardView.frame.height, expected, accuracy: 1.0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertGreaterThanOrEqual(legacy.frame.height, DashboardSettingsComponents.standardRowHeight)
        XCTAssertGreaterThanOrEqual(native.frame.height, SettingsRowView.minimumHeight)
    }

    func testGeneralPageUsesNativeSectionsForSystemRefreshStartupAndApplication() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "SettingsSectionViewTests.GeneralNative.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        DashboardSettingsLayoutMetrics.reset()
        let page = DashboardGeneralPage().make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6"))),
            launchAtLoginState: LaunchAtLoginState(status: .notRegistered),
            launchWithChatGPTState: LaunchWithChatGPTState(status: .notRegistered)
        ))
        let silentLaunchSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == AppPreferences.silentLaunchKey }
        )
        let startup = try XCTUnwrap(SettingsSectionView.enclosing(silentLaunchSwitch))
        XCTAssertTrue(startup.headingLabel.isHidden)
        XCTAssertEqual(startup.contentViews.count, 1)
        XCTAssertNotNil(SettingsRowView.enclosing(silentLaunchSwitch))

        let openButton = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .first { $0.title == tr(.keyDashboardGeneralAndRefreshPagesOpenCcSwitch) }
        )
        let system = try XCTUnwrap(SettingsSectionView.enclosing(openButton))
        XCTAssertEqual(
            system.headingLabel.stringValue,
            tr(.keyDashboardGeneralDataSources)
        )
        XCTAssertNotNil(SettingsRowView.enclosing(openButton))

        let refreshButton = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .first { $0.title == tr(.keyDashboardGeneralAndRefreshPagesRefreshNow) }
        )
        // Manual refresh is the last card under the same Refresh heading.
        let refresh = try XCTUnwrap(SettingsSectionView.enclosing(refreshButton))
        XCTAssertTrue(refresh.headingLabel.isHidden)
        XCTAssertNotNil(SettingsRowView.enclosing(refreshButton))

        let languagePopup = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSPopUpButton }
                .first { $0.identifier?.rawValue == AppLanguage.preferenceKey }
        )
        let application = try XCTUnwrap(SettingsSectionView.enclosing(languagePopup))
        XCTAssertEqual(
            application.headingLabel.stringValue,
            tr(.keyDashboardGeneralAndRefreshPagesApplication)
        )
        XCTAssertNotNil(SettingsRowView.enclosing(languagePopup))
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.textLineMeasurements, 0)
    }

    func testAdvancedDiagnosticsSectionUsesNativeContainerAndSkipsLegacyMeasurement() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        DashboardSettingsLayoutMetrics.reset()
        let logViewer = NSView()
        logViewer.translatesAutoresizingMaskIntoConstraints = false
        logViewer.heightAnchor.constraint(equalToConstant: DashboardAdvancedPage.logViewerHeight(listHeight: 260, detailHeight: 240)).isActive = true
        let page = DashboardAdvancedPage().make(.init(
            relay: DashboardPreferencePageRelay(),
            logViewer: logViewer
        ))
        let revealButton = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .first { $0.title == tr(.keyDashboardAdvancedPageShowInFinder) }
        )
        let diagnostics = try XCTUnwrap(SettingsSectionView.enclosing(revealButton))
        let logActions = (SettingsRowView.enclosing(revealButton)?.accessoryView as? NSStackView)?
            .arrangedSubviews.compactMap { ($0 as? NSButton)?.action }
        XCTAssertEqual(logActions, [
            #selector(DashboardPreferencePageRelay.revealLog(_:)),
            #selector(DashboardPreferencePageRelay.exportLog(_:))
        ])
        XCTAssertEqual(
            diagnostics.headingLabel.stringValue,
            tr(.keyDashboardAdvancedPageDiagnostics)
        )
        XCTAssertEqual(diagnostics.contentViews.count, 2)
        let logHost = diagnostics.contentViews[1]
        XCTAssertEqual(
            logHost.identifier,
            DashboardAdvancedPage.logViewerHostIdentifier
        )
        XCTAssertTrue(logViewer.isDescendant(of: logHost))
        XCTAssertNotNil(SettingsRowView.enclosing(revealButton))
        XCTAssertIdentical(SettingsSectionView.enclosing(logViewer), diagnostics)
        XCTAssertEqual(diagnostics.separators.count, 1)

        let window = makeTestWindow(width: 880)
        let host = pinningHost(for: page, in: window, width: 880)
        defer { window.orderOut(nil) }

        let debugLogRow = try XCTUnwrap(SettingsRowView.enclosing(revealButton))
        XCTAssertGreaterThanOrEqual(debugLogRow.frame.height, SettingsRowView.minimumHeight)
        XCTAssertEqual(
            logHost.frame.height,
            DashboardAdvancedPage.logViewerHeight(listHeight: 260, detailHeight: 240),
            accuracy: 0.5
        )
        let expectedHeight = debugLogRow.frame.height
            + logHost.frame.height
            + DashboardSettingsComponents.settingsSeparatorHeight
        XCTAssertEqual(diagnostics.cardView.frame.height, expectedHeight, accuracy: 0.5)
        XCTAssertFalse(
            diagnostics.cardView.constraints.contains { constraint in
                constraint.firstAttribute == .height
                    && constraint.secondItem == nil
                    && constraint.relation == .equal
            }
        )
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.textLineMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.controlFittingMeasurements, 0)

        pin(page, to: host, window: window, width: 516)
        XCTAssertGreaterThanOrEqual(debugLogRow.frame.height, SettingsRowView.minimumHeight)
        XCTAssertEqual(
            logHost.frame.height,
            DashboardAdvancedPage.logViewerHeight(listHeight: 260, detailHeight: 240),
            accuracy: 0.5
        )
        let narrowHeight = debugLogRow.frame.height
            + logHost.frame.height
            + DashboardSettingsComponents.settingsSeparatorHeight
        XCTAssertEqual(diagnostics.cardView.frame.height, narrowHeight, accuracy: 0.5)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
    }

    func testAdvancedRealLogViewerStaysCompactInsideTallPageHost() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let longLog = (0..<120).map { index in
            "[2026-11-28T14:51:41.995Z] [INFO] [test] [session=pending] line \(index) " + String(repeating: "x", count: 48)
        }.joined(separator: "\n")
        let logsPage = DashboardLogsPage(visibility: { _ in true }) { .data(longLog, truncated: false, warnings: []) }
        let logViewer = logsPage.makeViewer()
        let table = try XCTUnwrap(descendants(of: logViewer).compactMap { $0 as? NSTableView }.first)
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 120 }, object: nil)
        wait(for: [loaded], timeout: 3)

        let page = DashboardAdvancedPage().make(.init(
            relay: DashboardPreferencePageRelay(),
            logViewer: logViewer
        ))
        let window = makeTestWindow(width: 640)
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 640, height: 760))
        window.contentView = host
        host.addSubview(page)
        pin(page, to: host, window: window, width: 640)
        window.setContentSize(NSSize(width: 640, height: 760))
        host.setFrameSize(NSSize(width: 640, height: 760))
        window.layoutIfNeeded()
        page.layoutSubtreeIfNeeded()
        defer { window.orderOut(nil) }

        let revealButton = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .first { $0.title == tr(.keyDashboardAdvancedPageShowInFinder) }
        )
        let diagnostics = try XCTUnwrap(SettingsSectionView.enclosing(revealButton))
        let logActions = (SettingsRowView.enclosing(revealButton)?.accessoryView as? NSStackView)?
            .arrangedSubviews.compactMap { ($0 as? NSButton)?.action }
        XCTAssertEqual(logActions, [
            #selector(DashboardPreferencePageRelay.revealLog(_:)),
            #selector(DashboardPreferencePageRelay.exportLog(_:))
        ])
        let logHost = try XCTUnwrap(
            descendants(of: diagnostics).first {
                $0.identifier == DashboardAdvancedPage.logViewerHostIdentifier
            }
        )
        let debugLogRow = try XCTUnwrap(SettingsRowView.enclosing(revealButton))

        XCTAssertEqual(
            logHost.frame.height,
            DashboardAdvancedPage.logViewerHeight(listHeight: 260, detailHeight: 240),
            accuracy: 0.5
        )
        XCTAssertEqual(logViewer.frame.height, logHost.frame.height, accuracy: 0.5)
        let expectedCardHeight = debugLogRow.frame.height
            + logHost.frame.height
            + DashboardSettingsComponents.settingsSeparatorHeight
        XCTAssertEqual(
            diagnostics.cardView.frame.height,
            expectedCardHeight,
            accuracy: 1.0,
            "card=\(diagnostics.cardView.frame.height) row=\(debugLogRow.frame.height) host=\(logHost.frame.height)"
        )
        XCTAssertLessThan(
            debugLogRow.frame.height,
            120,
            "debug log row should stay compact; row=\(debugLogRow.frame.height) w=\(debugLogRow.frame.width) wrap=\(debugLogRow.detailLabel.preferredMaxLayoutWidth) titleH=\(debugLogRow.titleLabel.frame.height) detailH=\(debugLogRow.detailLabel.frame.height) accessoryFit=\(debugLogRow.accessoryView?.fittingSize.width ?? -1) accessoryBounds=\(debugLogRow.accessoryView?.bounds.width ?? -1)"
        )
        XCTAssertLessThan(
            diagnostics.cardView.frame.height,
            DashboardAdvancedPage.logViewerHeight(listHeight: 260, detailHeight: 240) + 80,
            "Diagnostics card must stay a compact card, not expand to the log document or page; card=\(diagnostics.cardView.frame.height) row=\(debugLogRow.frame.height) host=\(logHost.frame.height) page=\(host.bounds.height)"
        )
        XCTAssertGreaterThan(
            host.bounds.height,
            diagnostics.cardView.frame.height + 80,
            "the tall page host must have leftover space below the compact Diagnostics card"
        )
        XCTAssertGreaterThan(
            table.frame.height,
            logHost.frame.height,
            "extra log rows scroll inside the fixed-height list"
        )
        let originalHeight = logHost.frame.height
        let originalListHeight = try XCTUnwrap(table.enclosingScrollView).frame.height
        table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(logHost.frame.height, originalHeight, accuracy: 0.5)
        XCTAssertEqual(logHost.frame.height, logViewer.intrinsicContentSize.height, accuracy: 0.5)
        XCTAssertEqual(table.enclosingScrollView?.frame.height, originalListHeight)
    }

    func testDiagnosticsCardTracksAsyncLogHeightAndViewport() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english
        let prefix = "[2026-11-28T14:51:41.995Z] [INFO] [test] [session=pending] "
        let fields = (0..<40).map { "field_\($0)=Long diagnostic detail" }.joined(separator: "; ")
        let snapshot = (0..<757).map { prefix + ($0 == 755 ? "Long entry; " + fields : "Entry \($0)") }
            .joined(separator: "\n")
        var visible = false
        let logs = DashboardLogsPage(visibility: { _ in visible }) {
            .data(snapshot, truncated: true, warnings: [])
        }
        let viewer = logs.makeViewer()
        let page = DashboardAdvancedPage().make(.init(relay: DashboardPreferencePageRelay(), logViewer: viewer))
        let window = makeTestWindow(width: 760, height: 760)
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 760, height: 760))
        scroll.automaticallyAdjustsContentInsets = false
        scroll.documentView = NSView(frame: NSRect(x: 0, y: 0, width: 760, height: 1200))
        window.contentView = scroll
        let document = try XCTUnwrap(scroll.documentView)
        document.addSubview(page)
        page.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            page.topAnchor.constraint(equalTo: document.topAnchor),
            page.leadingAnchor.constraint(equalTo: document.leadingAnchor),
            page.trailingAnchor.constraint(equalTo: document.trailingAnchor)
        ])
        func layout() {
            window.layoutIfNeeded()
            document.layoutSubtreeIfNeeded()
        }
        layout()
        let host = try XCTUnwrap(viewer.superview)
        let diagnostics = try XCTUnwrap(SettingsSectionView.enclosing(viewer))
        let table = try XCTUnwrap(descendants(of: viewer).compactMap { $0 as? NSTableView }.first)
        let box = try XCTUnwrap(viewer.subviews.first as? NSBox)
        let background = try XCTUnwrap(box.contentView)
        let detail = try XCTUnwrap(descendants(of: viewer).compactMap { $0 as? DashboardLogDetailScrollView }.first)

        func check(_ height: CGFloat, line: UInt = #line) {
            layout()
            XCTAssertEqual(viewer.intrinsicContentSize.height, height, accuracy: 0.5, line: line)
            XCTAssertEqual(host.frame.height, height, accuracy: 0.5, line: line)
            XCTAssertEqual(viewer.frame.height, height, accuracy: 0.5, line: line)
            XCTAssertEqual(diagnostics.frame.height, diagnostics.contentStack.fittingSize.height, accuracy: 0.5, line: line)
            XCTAssertEqual(box.frame.height, height - 24, accuracy: 0.5, line: line)
            let detailBounds = background.convert(detail.bounds, from: detail)
            XCTAssertGreaterThanOrEqual(detailBounds.minY, background.bounds.minY - 0.5, line: line)
            XCTAssertLessThanOrEqual(detailBounds.maxY, background.bounds.maxY + 0.5, line: line)
            let managedViews = [viewer, box, detail] + background.subviews
            XCTAssertFalse(managedViews.contains(where: \.hasAmbiguousLayout), line: line)
        }

        check(157)
        visible = true
        logs.updateVisibility()
        let loaded = XCTNSPredicateExpectation(predicate: NSPredicate { _, _ in table.numberOfRows == 757 }, object: nil)
        wait(for: [loaded], timeout: 3)
        check(736)
        for selection in [IndexSet(integer: 756), IndexSet(integer: 755), IndexSet([755, 756]), IndexSet()] {
            table.selectRowIndexes(selection, byExtendingSelection: false)
            check(736)
        }
        let heights = background.subviews.map { $0.constraints.filter { $0.firstAttribute == .height }.map(\.constant) }
        viewer.layout()
        XCTAssertEqual(background.subviews.map { $0.constraints.filter { $0.firstAttribute == .height }.map(\.constant) }, heights)

        window.setContentSize(NSSize(width: 760, height: 600))
        check(576)
        let picker = try XCTUnwrap(descendants(of: viewer).compactMap { $0 as? NSPopUpButton }.first)
        picker.selectItem(at: 3)
        XCTAssertTrue(picker.sendAction(picker.action, to: picker.target))
        check(133)
        let clear = try XCTUnwrap(descendants(of: viewer).compactMap { $0 as? NSButton }
            .first { $0.title == tr(.keyDashboardLogsPageClearFilters) })
        clear.performClick(nil)
        check(576)
    }

    func testLongNativeRowGrowsSectionHeightAtNarrowWidth() throws {
        let longDetail = "This native settings description must wrap onto additional lines when the dashboard content column is narrow so the section height follows the row instead of a cached card measurement."
        let row = SettingsRowView(
            title: "Silent Launch",
            detail: longDetail,
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(title: "Startup", contentViews: [row])
        let window = makeTestWindow(width: 880)
        let host = pinningHost(for: section, in: window, width: 880)
        defer { window.orderOut(nil) }

        DashboardSettingsLayoutMetrics.reset()
        let wideCardHeight = section.cardView.frame.height
        pin(section, to: host, window: window, width: 516)
        XCTAssertGreaterThanOrEqual(
            section.cardView.frame.height,
            wideCardHeight - 0.5
        )
        XCTAssertEqual(section.cardView.frame.height, row.frame.height, accuracy: 0.5)
        XCTAssertGreaterThan(row.detailLabel.preferredMaxLayoutWidth, 1)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
    }

    func testHiddenRowsCollapseAndRestoreSectionIntrinsicHeight() throws {
        DashboardSettingsLayoutMetrics.reset()
        let master = SettingsRowView(title: "Master", accessoryView: NSSwitch())
        let dependent = SettingsRowView(
            title: "Dependent",
            detail: "This row hides with the master switch.",
            accessoryView: NSSwitch()
        )
        let extra = SettingsRowView(title: "Extra", accessoryView: NSSwitch())
        let section = SettingsSectionView(
            title: "Progress",
            contentViews: [master, dependent, extra]
        )
        XCTAssertTrue(section.cardView.detachesHiddenViews)
        XCTAssertTrue(section.contentStack.detachesHiddenViews)

        let window = makeTestWindow(width: 516, height: 640)
        let page = DashboardSettingsComponents.makeSettingsPageContent([section])
        let host = pinningHost(for: page, in: window, width: 516, height: 640)
        defer { window.orderOut(nil) }

        XCTAssertEqual(section.contentViews.filter { !$0.isHidden }.count, 3)
        let expandedCard = section.cardView.frame.height
        let expandedSection = section.frame.height
        let expandedIntrinsic = section.intrinsicContentSize.height
        XCTAssertGreaterThan(expandedCard, SettingsRowView.minimumHeight + 8)
        XCTAssertGreaterThan(expandedSection, expandedCard)
        XCTAssertEqual(expandedIntrinsic, expandedSection, accuracy: 1.0)
        XCTAssertEqual(
            section.cardView.frame.height,
            visibleArrangedHeight(in: section.cardView),
            accuracy: 1.0
        )

        dependent.isHidden = true
        extra.isHidden = true
        section.separators.forEach { $0.isHidden = true }
        section.cardView.invalidateHostedSettingsRowHeight()
        pin(page, to: host, window: window, width: 516, height: 640)

        XCTAssertEqual(section.contentViews.filter { !$0.isHidden }.count, 1)
        XCTAssertLessThan(section.cardView.frame.height + 8, expandedCard)
        XCTAssertLessThan(section.frame.height + 8, expandedSection)
        XCTAssertLessThan(section.intrinsicContentSize.height + 8, expandedIntrinsic)
        XCTAssertEqual(section.cardView.frame.height, master.frame.height, accuracy: 1.0)
        XCTAssertEqual(
            section.cardView.frame.height,
            visibleArrangedHeight(in: section.cardView),
            accuracy: 1.0
        )
        XCTAssertTrue(dependent.isHidden)
        XCTAssertTrue(extra.isHidden)

        dependent.isHidden = false
        extra.isHidden = false
        section.separators.forEach { $0.isHidden = false }
        section.cardView.invalidateHostedSettingsRowHeight()
        pin(page, to: host, window: window, width: 516, height: 640)

        XCTAssertEqual(section.contentViews.filter { !$0.isHidden }.count, 3)
        XCTAssertEqual(section.cardView.frame.height, expandedCard, accuracy: 1.0)
        XCTAssertEqual(section.frame.height, expandedSection, accuracy: 1.0)
        XCTAssertEqual(section.intrinsicContentSize.height, expandedIntrinsic, accuracy: 1.0)
        XCTAssertTrue(dependent.superview === section.cardView)
        XCTAssertTrue(extra.superview === section.cardView)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
    }

    func testSectionHeightRestoresAfterNarrowThenWideResize() throws {
        DashboardSettingsLayoutMetrics.reset()
        let longDetail = "This native settings description must wrap onto additional lines when the dashboard content column is narrow so the section intrinsic height follows Auto Layout instead of a parent-measured card height, then restore when the column is wide again."
        let row = SettingsRowView(
            title: "Keep Open",
            detail: longDetail,
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(title: "Behavior", contentViews: [row])
        let window = makeTestWindow(width: 880, height: 640)
        let page = DashboardSettingsComponents.makeSettingsPageContent([section])
        let host = pinningHost(for: page, in: window, width: 880, height: 640)
        defer { window.orderOut(nil) }

        let wideCard = section.cardView.frame.height
        let wideSection = section.frame.height
        let wideIntrinsic = section.intrinsicContentSize.height
        XCTAssertEqual(wideIntrinsic, wideSection, accuracy: 1.0)

        pin(page, to: host, window: window, width: 516, height: 640)
        XCTAssertGreaterThan(section.cardView.frame.height, wideCard - 0.5)
        XCTAssertGreaterThan(section.frame.height, wideSection - 0.5)
        XCTAssertGreaterThan(section.intrinsicContentSize.height, wideIntrinsic - 0.5)
        XCTAssertEqual(section.cardView.frame.height, row.frame.height, accuracy: 1.0)

        pin(page, to: host, window: window, width: 880, height: 640)
        XCTAssertEqual(section.cardView.frame.height, wideCard, accuracy: 1.0)
        XCTAssertEqual(section.frame.height, wideSection, accuracy: 1.0)
        XCTAssertEqual(section.intrinsicContentSize.height, wideIntrinsic, accuracy: 1.0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
    }

    func testRowInvalidationPropagatesToSectionIntrinsicContentSize() throws {
        DashboardSettingsLayoutMetrics.reset()
        let row = SettingsRowView(
            title: "Status Links",
            detail: "Short.",
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(title: "Links", contentViews: [row])
        let window = makeTestWindow(width: 516, height: 640)
        let page = DashboardSettingsComponents.makeSettingsPageContent([section])
        let host = pinningHost(for: page, in: window, width: 516, height: 640)
        defer { window.orderOut(nil) }

        let shortCard = section.cardView.frame.height
        let shortSection = section.intrinsicContentSize.height
        XCTAssertGreaterThan(shortSection, 0)

        row.detailLabel.stringValue = "This subtitle must wrap across several lines at the dashboard content width so invalidating the hosted row height bubbles to the section intrinsic size instead of a parent remeasurement loop."
        row.detailLabel.preferredMaxLayoutWidth = 0
        row.detailLabel.invalidateIntrinsicContentSize()
        row.invalidateIntrinsicContentSize()
        row.needsLayout = true
        section.cardView.invalidateHostedSettingsRowHeight()
        XCTAssertTrue(section.needsLayout)
        pin(page, to: host, window: window, width: 516, height: 640)

        XCTAssertGreaterThan(section.cardView.frame.height, shortCard + 8)
        XCTAssertGreaterThan(section.intrinsicContentSize.height, shortSection + 8)
        XCTAssertEqual(section.cardView.frame.height, row.frame.height, accuracy: 1.0)
        XCTAssertEqual(
            section.intrinsicContentSize.height,
            section.frame.height,
            accuracy: 1.0
        )
        XCTAssertFalse(
            section.cardView.constraints.contains { constraint in
                constraint.firstAttribute == .height
                    && constraint.secondItem == nil
                    && constraint.relation == .equal
                    && constraint.constant > 1
                    && constraint.identifier == "settingsSectionIntrinsicHeight"
            }
        )
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.controlFittingMeasurements, 0)
    }

    private func makeTestWindow(width: CGFloat, height: CGFloat = 360) -> NSWindow {
        NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: height),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
    }

    func testLiveResizeSkipsIntrinsicHeightAndKeepsLayoutHeightsMatchingNaturalHeights() throws {
        let long = String(repeating: "A long wrapping subtitle that needs several lines. ", count: 4)
        let rows = (0..<6).map { index in
            SettingsRowView(title: "Row \(index)", detail: long, accessoryView: NSSwitch())
        }
        let section = SettingsSectionView(title: "Resize", contentViews: rows, footnote: long)
        let window = makeTestWindow(width: 640, height: 900)
        let page = DashboardSettingsComponents.makeSettingsPageContent([section])
        let host = pinningHost(for: page, in: window, width: 640, height: 900)
        defer { window.orderOut(nil) }

        let widths: [CGFloat] = [640, 560, 470, 420, 520, 610]
        for width in widths {
            section.liveResizeOverrideForTesting = true
            pin(page, to: host, window: window, width: width, height: 900)
            window.layoutIfNeeded()
            XCTAssertEqual(section.intrinsicContentSize.height, NSView.noIntrinsicMetric)

            section.liveResizeOverrideForTesting = nil
            section.invalidateIntrinsicContentSize()
            SettingsRowView.flushPendingWrappingHeightCommits(in: section)
            window.layoutIfNeeded()
            XCTAssertEqual(section.intrinsicContentSize.height, section.naturalHeight, accuracy: 0.5)
            XCTAssertEqual(section.frame.height, section.naturalHeight, accuracy: 1.0, "width \(width)")
        }
    }

    /// #690 前置回归：多行副标题、窄宽度下控件换到文字下方、分组注脚、搜索过滤，
    /// 在一组宽度上来回缩放并稳定后布局都正确。改行高提交时机前后都必须通过。
    func testResizeSweepKeepsWrappedRowsFootnoteAndSearchFilterSettled() throws {
        let long = "This native settings description must wrap onto additional lines when the dashboard content column is narrow so the control stays visible beside or below the complete text."
        let wrapped = SettingsRowView(title: "Animation rendering", detail: long, accessoryView: NSSwitch())
        let picker = NSSegmentedControl(
            labels: ["Efficient mode", "Synchronized mode", "Fallback"],
            trackingMode: .selectOne,
            target: nil,
            action: nil
        )
        let narrowControl = SettingsRowView(title: "Frame pacing", detail: "Choose a mode.", accessoryView: picker)
        let peer = SettingsRowView(title: "Peer", accessoryView: NSSwitch())
        let footnoteText = String(repeating: "Longer means fewer rate limits but possibly older data. ", count: 4)
        let section = SettingsSectionView(
            title: "Menu bar",
            contentViews: [wrapped, narrowControl, peer],
            footnote: footnoteText
        )
        let window = makeTestWindow(width: 720, height: 900)
        let page = DashboardSettingsComponents.makeSettingsPageContent([section])
        let host = pinningHost(for: page, in: window, width: 720, height: 900)
        defer { window.orderOut(nil) }
        let footnote = try XCTUnwrap(section.footnoteLabel)

        func wrappedHeight(_ label: NSTextField) -> CGFloat {
            label.cell?.cellSize(
                forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: .greatestFiniteMagnitude)
            ).height ?? 0
        }
        func assertRow(_ row: SettingsRowView, _ context: String) {
            XCTAssertEqual(row.frame.height, row.hostedCardHeight(), accuracy: 1.0, "row height \(context)")
            XCTAssertEqual(row.titleLabel.frame.height, wrappedHeight(row.titleLabel), accuracy: 1.0, "title \(context)")
            if !row.detailLabel.isHidden {
                XCTAssertEqual(row.detailLabel.frame.height, wrappedHeight(row.detailLabel), accuracy: 1.0, "detail \(context)")
            }
            let labels = row.labelsStack.convert(row.labelsStack.bounds, to: row)
            XCTAssertTrue(row.bounds.insetBy(dx: 0, dy: -0.5).contains(labels), "labels inside row \(context)")
            if let accessory = row.accessoryView, !accessory.isHidden {
                let control = accessory.convert(accessory.bounds, to: row)
                XCTAssertTrue(row.bounds.insetBy(dx: -0.5, dy: -0.5).contains(control), "control inside row \(context)")
                XCTAssertFalse(labels.insetBy(dx: 0.5, dy: 0.5).intersects(control), "labels overlap control \(context)")
            }
        }
        func assertSettled(_ visibleRows: [SettingsRowView], _ context: String) {
            XCTAssertEqual(section.frame.height, section.naturalHeight, accuracy: 1.0, "section \(context)")
            visibleRows.forEach { assertRow($0, context) }
            XCTAssertEqual(footnote.frame.height, wrappedHeight(footnote), accuracy: 1.0, "footnote \(context)")
            let footnoteFrame = footnote.convert(footnote.bounds, to: section)
            XCTAssertTrue(section.bounds.insetBy(dx: 0, dy: -0.5).contains(footnoteFrame), "footnote inside section \(context)")
        }

        let widths: [CGFloat] = [720, 560, 420, 340, 300, 460, 640, 720]
        for width in widths {
            pin(page, to: host, window: window, width: width, height: 900)
            assertSettled([wrapped, narrowControl, peer], "width \(width)")
        }
        // 窄宽度下分段控件放不下，必须换到文字下方。
        pin(page, to: host, window: window, width: 300, height: 900)
        let labels = narrowControl.labelsStack.convert(narrowControl.labelsStack.bounds, to: narrowControl)
        let control = picker.convert(picker.bounds, to: narrowControl)
        XCTAssertLessThanOrEqual(control.maxY, labels.minY + 0.5, "segmented control stacks below labels at 300pt")

        let filter = DashboardPageSearchFilter()
        XCTAssertTrue(filter.apply(query: "Animation", to: page, pageTitle: "Menu bar", mode: .titles))
        for width in widths {
            pin(page, to: host, window: window, width: width, height: 900)
            XCTAssertFalse(wrapped.isHidden, "matched row stays visible at \(width)")
            XCTAssertTrue(narrowControl.isHidden, "unmatched row stays hidden at \(width)")
            XCTAssertTrue(peer.isHidden, "unmatched row stays hidden at \(width)")
            assertRow(wrapped, "filtered width \(width)")
        }

        XCTAssertTrue(filter.apply(query: "", to: page, pageTitle: "Menu bar", mode: .titles))
        for width in widths {
            pin(page, to: host, window: window, width: width, height: 900)
            assertSettled([wrapped, narrowControl, peer], "restored width \(width)")
        }
    }

    private func pinningHost(
        for section: NSView,
        in window: NSWindow,
        width: CGFloat,
        height: CGFloat = 360
    ) -> NSView {
        let host = NSView(frame: NSRect(x: 0, y: 0, width: width, height: height))
        window.contentView = host
        host.addSubview(section)
        pin(section, to: host, window: window, width: width, height: height)
        return host
    }

    private func pin(
        _ section: NSView,
        to host: NSView,
        window: NSWindow,
        width: CGFloat,
        height: CGFloat = 360
    ) {
        window.setContentSize(NSSize(width: width, height: height))
        host.setFrameSize(NSSize(width: width, height: height))
        section.translatesAutoresizingMaskIntoConstraints = false
        section.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        host.removeConstraints(host.constraints)
        NSLayoutConstraint.activate([
            section.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            section.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            section.topAnchor.constraint(equalTo: host.topAnchor)
        ])
        var previousHeight: CGFloat = -1
        for _ in 0..<6 {
            window.layoutIfNeeded()
            host.layoutSubtreeIfNeeded()
            section.layoutSubtreeIfNeeded()
            SettingsRowView.flushPendingWrappingHeightCommits(in: section)
            window.layoutIfNeeded()
            section.layoutSubtreeIfNeeded()
            let fitted = section.fittingSize.height
            if abs(fitted - previousHeight) < 0.5 {
                break
            }
            previousHeight = fitted
        }
    }

    private func visibleArrangedHeight(in stack: NSStackView) -> CGFloat {
        let visible = stack.arrangedSubviews.filter { !$0.isHidden && $0.superview === stack }
        guard let minY = visible.map(\.frame.minY).min(),
              let maxY = visible.map(\.frame.maxY).max() else {
            return 0
        }
        return maxY - minY
    }

    func testLongFootnoteWrapsToTheSectionWidthInsteadOfClipping() throws {
        let text = String(repeating: "Longer means fewer rate limits but possibly older data. ", count: 6)
        let row = SettingsRowView(title: "Row", accessoryView: NSSwitch())
        let section = SettingsSectionView(title: "Section", contentViews: [row], footnote: text)
        let window = makeTestWindow(width: 480)
        window.contentView = section
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        section.layoutSubtreeIfNeeded()

        let footnote = try XCTUnwrap(section.footnoteLabel)
        let inset = SettingsLayout.rowHorizontalInset
        XCTAssertLessThanOrEqual(footnote.alignmentRect(forFrame: footnote.frame).width, section.bounds.width - 2 * inset + 0.5)
        XCTAssertGreaterThan(footnote.frame.height, footnote.font!.boundingRectForFont.height * 2,
                             "a long footnote must occupy several lines")
    }

    func testPopUpButtonShowsOnlyTheArrowUntilHoveredOrOpened() throws {
        for controlSize in [NSControl.ControlSize.regular, .small] {
            let popup = HoverBezelPopUpButton(frame: .zero, pullsDown: false)
            popup.controlSize = controlSize
            popup.addItems(withTitles: ["Short", "A much longer option"])
            popup.frame = NSRect(x: 40, y: 40, width: 200, height: popup.fittingSize.height)
            let active = popup.activeRect
            let window = makeTestWindow(width: 320)
            window.contentView?.addSubview(popup)
            defer { window.orderOut(nil) }
            let inside = NSPoint(x: popup.frame.minX + active.midX, y: popup.frame.midY)
            // Inside the frame, but left of the title.
            let outside = NSPoint(x: popup.frame.minX + active.minX - 10, y: popup.frame.midY)
            XCTAssertNil(popup.hitTest(outside))

            func assertBezel(_ visible: Bool, _ state: String) throws {
                XCTAssertEqual(popup.showsFullBezel, visible, state)
                let image = try XCTUnwrap(popup.bitmapImageRepForCachingDisplay(in: popup.bounds))
                popup.cacheDisplay(in: popup.bounds, to: image)
                let scale = CGFloat(image.pixelsWide) / popup.bounds.width
                func alpha(_ x: CGFloat) throws -> CGFloat {
                    try XCTUnwrap(image.colorAt(x: Int(x * scale), y: image.pixelsHigh / 2)).alphaComponent
                }
                XCTAssertEqual(try alpha(active.minX + 4) > 0, visible, "\(state): bezel left of the title")
                XCTAssertEqual(try alpha(active.minX - 6), 0, "\(state): bezel wider than the title")
                XCTAssertGreaterThan(try alpha(popup.bounds.maxX - 13), 0, "\(state): arrow")
            }

            try assertBezel(false, "idle")
            popup.updateHover(at: inside)
            try assertBezel(true, "hovered")
            popup.updateHover(at: outside)
            try assertBezel(false, "left")

            NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: NSMenu())
            try assertBezel(false, "another menu opened")
            NotificationCenter.default.post(name: NSMenu.didBeginTrackingNotification, object: popup.menu)
            try assertBezel(true, "menu opened")
            NotificationCenter.default.post(name: NSMenu.didEndTrackingNotification, object: popup.menu)
            try assertBezel(false, "menu closed")

            popup.updateHover(at: inside)
            NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: window)
            try assertBezel(false, "window resigned key")

            popup.updateHover(at: inside)
            popup.isHidden = true
            popup.isHidden = false
            try assertBezel(false, "page hidden")

            popup.isEnabled = false
            popup.updateHover(at: inside)
            try assertBezel(false, "disabled")
        }
    }

    func testScrollingAPopUpButtonAwayFromThePointerClearsItsHover() throws {
        let popup = HoverBezelPopUpButton(frame: NSRect(x: 40, y: 300, width: 200, height: 24), pullsDown: false)
        popup.addItems(withTitles: ["A", "B"])
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 320, height: 200))
        let document = NSView(frame: NSRect(x: 0, y: 0, width: 320, height: 800))
        document.addSubview(popup)
        scroll.documentView = document
        let window = makeTestWindow(width: 320)
        window.contentView?.addSubview(scroll)
        ApplicationWindowPresentation.presentInBackground(window)
        defer { window.orderOut(nil) }
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 220))
        let pointer = popup.convert(NSPoint(x: popup.activeRect.midX, y: popup.activeRect.midY), to: nil)
        popup.updateHover(at: pointer)
        XCTAssertTrue(popup.showsFullBezel)

        NotificationCenter.default.post(name: NSView.boundsDidChangeNotification, object: NSClipView())
        XCTAssertTrue(popup.showsFullBezel, "another scroll view must not affect this button")
        scroll.contentView.scroll(to: NSPoint(x: 0, y: 252))

        XCTAssertTrue(scroll.contentView.bounds.contains(popup.frame), "the button must stay visible")
        XCTAssertFalse(popup.bounds.contains(popup.convert(pointer, from: nil)))
        XCTAssertFalse(popup.isHovered)
        XCTAssertFalse(popup.showsFullBezel)
    }

    func testPopUpButtonActiveAreaHugsTheSelectedTitle() {
        let popup = HoverBezelPopUpButton(frame: NSRect(x: 0, y: 0, width: 260, height: 24), pullsDown: false)
        popup.addItems(withTitles: ["Short", "A much longer option"])
        for title in ["Short", "A much longer option"] {
            popup.selectItem(withTitle: title)
            let system = NSPopUpButton(frame: .zero, pullsDown: false)
            system.addItem(withTitle: title)
            popup.alignment = .right
            XCTAssertEqual(popup.activeRect.width, system.fittingSize.width, accuracy: 1, title)
            XCTAssertEqual(popup.activeRect.maxX, 260, title)
            popup.alignment = .left
            XCTAssertEqual(popup.activeRect.minX, 0, title)
        }
        popup.frame.size.width = 80
        XCTAssertEqual(popup.activeRect, popup.bounds, "a compressed button never draws outside itself")
    }

    func testEveryPopUpEntryPointUsesTheHoverBezelStyle() throws {
        let made = DashboardSettingsComponents.makePopUpButton(
            items: [.init(title: "A", representedObject: nil)], target: nil, action: nil
        )
        XCTAssertTrue(made is HoverBezelPopUpButton)
        let viewer = DashboardLogsPage().makeViewer()
        XCTAssertNotNil(descendants(of: viewer).first { $0 is HoverBezelPopUpButton })
        XCTAssertTrue(DashboardTimeZoneComboBox.self is HoverBezelPopUpButton.Type)
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}
