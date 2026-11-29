import AppKit
import XCTest
@testable import BalanceBar

@MainActor
final class SettingsRowViewTests: XCTestCase {
    func testDependencyStateDimsNestedAccessoryLabelsAndRestoresOriginalState() {
        let unit = NSTextField(labelWithString: "fps")
        unit.textColor = .labelColor
        let endpoint = NSTextField(labelWithString: "Up")
        endpoint.textColor = .secondaryLabelColor
        let field = NSTextField(string: "30")
        let unavailable = NSButton(title: "Unavailable", target: nil, action: nil)
        unavailable.isEnabled = false
        let accessory = NSStackView(views: [NSStackView(views: [field, unit]), endpoint, unavailable])
        let row = SettingsRowView(title: "Frame Rate", accessoryView: accessory)

        for _ in 0..<2 {
            row.setDependencyEnabled(false)
            row.setDependencyEnabled(false)
            XCTAssertFalse(row.isHidden)
            XCTAssertFalse(field.isEnabled)
            XCTAssertFalse(unavailable.isEnabled)
            XCTAssertEqual(unit.textColor, .disabledControlTextColor)
            XCTAssertEqual(endpoint.textColor, .disabledControlTextColor)
            XCTAssertEqual(field.stringValue, "30")

            row.setDependencyEnabled(true)
            XCTAssertTrue(field.isEnabled)
            XCTAssertFalse(unavailable.isEnabled)
            XCTAssertEqual(unit.textColor, .labelColor)
            XCTAssertEqual(endpoint.textColor, .secondaryLabelColor)
        }
    }

    func testNativeRowUsesAutoLayoutHierarchyAndSkipsLegacyHeightCaches() throws {
        DashboardSettingsLayoutMetrics.reset()
        let control = NSSwitch()
        let row = SettingsRowView(
            title: "Silent Launch",
            detail: "Start in the background without opening the dashboard.",
            accessoryView: control
        )

        XCTAssertFalse(row is NSStackView)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.alignment, .centerY)
        XCTAssertEqual(row.contentStack.spacing, SettingsRowView.contentSpacing)
        XCTAssertEqual(row.labelsStack.orientation, .vertical)
        XCTAssertEqual(row.labelsStack.spacing, SettingsRowView.labelSpacing)
        XCTAssertEqual(row.titleLabel.font, .systemFont(ofSize: 14, weight: .semibold))
        XCTAssertEqual(row.detailLabel.font, .systemFont(ofSize: 12))
        XCTAssertEqual(row.detailLabel.textColor, .secondaryLabelColor)
        XCTAssertFalse(row.titleLabel.usesSingleLineMode)
        XCTAssertFalse(row.detailLabel.usesSingleLineMode)
        XCTAssertEqual(row.titleLabel.maximumNumberOfLines, 0)
        XCTAssertEqual(row.detailLabel.maximumNumberOfLines, 0)
        XCTAssertEqual(row.contentHuggingPriority(for: .vertical), .required)
        XCTAssertEqual(row.contentCompressionResistancePriority(for: .vertical), .required)
        XCTAssertEqual(row.contentHuggingPriority(for: .horizontal), .defaultLow)
        XCTAssertEqual(row.contentCompressionResistancePriority(for: .horizontal), .defaultLow)
        XCTAssertEqual(control.contentHuggingPriority(for: .horizontal), .required)
        XCTAssertEqual(control.contentCompressionResistancePriority(for: .horizontal), .required)
        XCTAssertEqual(row.titleLabel.contentCompressionResistancePriority(for: .horizontal), .defaultLow)
        XCTAssertEqual(row.detailLabel.contentCompressionResistancePriority(for: .horizontal), .defaultLow)
        XCTAssertIdentical(row.accessoryView, control)
        XCTAssertIdentical(control.superview, row.contentStack)
        XCTAssertIdentical(SettingsRowView.enclosing(control), row)

        let section = DashboardSettingsComponents.makeSettingsSection(
            "Native row",
            rows: [row]
        )
        let window = makeTestWindow(width: 640)
        window.contentView = section
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        section.layoutSubtreeIfNeeded()

        XCTAssertGreaterThanOrEqual(row.frame.height, SettingsRowView.minimumHeight)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.textLineMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.controlFittingMeasurements, 0)
    }

    func testNativeRowDoesNotOverwriteSuppliedDetailLabelContent() {
        let detail = RecordingSettingsLabel(labelWithString: "Fine-tune the icon's vertical position Y axis + 0.0 pt")
        detail.resetAssignments()
        let row = SettingsRowView(
            title: "Icon Offset",
            detail: "Fine-tune the icon's vertical position Y axis + 0.0 pt",
            detailLabel: detail,
            accessoryView: NSSlider()
        )
        XCTAssertIdentical(row.detailLabel, detail)
        XCTAssertEqual(
            detail.stringValue,
            "Fine-tune the icon's vertical position Y axis + 0.0 pt"
        )
        XCTAssertTrue(
            detail.assignedValues.isEmpty,
            "supplied detail label content must not be rewritten"
        )
        XCTAssertEqual(detail.font, .systemFont(ofSize: 12))
        XCTAssertEqual(detail.textColor, .secondaryLabelColor)
        XCTAssertFalse(detail.usesSingleLineMode)
    }

    func testSuppliedSemanticSubtitleKeepsForcedLineBreakWithoutRefresh() throws {
        let text = "Fine-tune the icon's vertical position Y axis + 0.0 pt"
        let suffix = "Y axis + 0.0 pt"
        let range = (text as NSString).range(of: suffix)
        XCTAssertNotEqual(range.location, NSNotFound)
        let subtitle = DashboardSettingsComponents.makeSubtitleLabel(
            LocalizedSubtitle(
                text: text,
                semanticGroups: [range],
                lineBreakBeforeSemanticGroups: [range]
            )
        )
        let row = SettingsRowView(
            title: "Icon Offset",
            detail: text,
            detailLabel: subtitle,
            accessoryView: NSSlider(),
            minimumHeight: 66
        )
        let section = SettingsSectionView(title: "Layout", contentViews: [row])
        let window = makeTestWindow(width: 880)
        _ = pinningHost(for: section, in: window, width: 880)
        defer { window.orderOut(nil) }

        XCTAssertIdentical(row.detailLabel, subtitle)
        XCTAssertTrue(
            subtitle.stringValue.contains("\n"),
            "semantic line-break metadata must survive SettingsRowView configuration without a later refresh"
        )
    }

    func testLongDetailWrapsAndGrowsHeightAtNarrowWidthWithoutOverlappingControl() throws {
        let longDetail = "This native settings description must wrap onto additional lines when the dashboard content column is narrow so the switch stays visible beside the complete text."
        let control = NSSwitch()
        let row = SettingsRowView(
            title: "Silent Launch",
            detail: longDetail,
            accessoryView: control
        )
        let peer = DashboardSettingsComponents.makeSettingsRow("Peer")
        let section = DashboardSettingsComponents.makeSettingsSection(
            "Native wrapping",
            rows: [row, peer]
        )
        let window = makeTestWindow(width: 880)
        let host = pinningHost(for: section, in: window, width: 880)
        defer { window.orderOut(nil) }

        func layout(at width: CGFloat) {
            pin(section, to: host, window: window, width: width)
        }

        layout(at: 880)
        let wideHeight = row.frame.height
        let wideWrappingWidth = row.detailLabel.preferredMaxLayoutWidth
        XCTAssertGreaterThan(wideWrappingWidth, 1)
        XCTAssertGreaterThanOrEqual(wideHeight, SettingsRowView.minimumHeight)
        XCTAssertGreaterThanOrEqual(peer.frame.height, DashboardSettingsComponents.standardRowHeight)
        assertLabelsDoNotOverlapControl(in: row, control: control, width: 880)

        layout(at: 516)
        let narrowHeight = row.frame.height
        XCTAssertGreaterThan(row.detailLabel.preferredMaxLayoutWidth, 1)
        XCTAssertLessThan(
            row.detailLabel.preferredMaxLayoutWidth,
            wideWrappingWidth,
            "narrow layout must shrink wrapping width; row=\(row.frame) labels=\(row.labelsStack.bounds) preferred=\(row.detailLabel.preferredMaxLayoutWidth) host=\(host.bounds)"
        )
        XCTAssertGreaterThanOrEqual(narrowHeight, SettingsRowView.minimumHeight)
        XCTAssertGreaterThanOrEqual(
            narrowHeight,
            wideHeight - 0.5,
            "wrapping at the narrow content width must not shrink the native row"
        )
        let wrappedDetailHeight = row.detailLabel.cell?.cellSize(
            forBounds: NSRect(
                x: 0,
                y: 0,
                width: max(1, row.detailLabel.bounds.width),
                height: 10_000
            )
        ).height ?? 0
        XCTAssertGreaterThan(
            wrappedDetailHeight,
            16,
            "detail text wraps to more than a single clipped line at the narrow width"
        )
        assertLabelsDoNotOverlapControl(in: row, control: control, width: 516)
        XCTAssertFalse(row.titleLabel.stringValue.isEmpty)
        XCTAssertEqual(row.detailLabel.stringValue, longDetail)
    }

    func testLongTitleWrapsAndGrowsHeightAtNarrowWidthWithoutOverlappingControl() throws {
        let longTitle = "This native settings title must wrap onto additional lines when the dashboard content column is too narrow to keep it on one line beside the switch."
        let control = NSSwitch()
        let row = SettingsRowView(
            title: longTitle,
            detail: "Keep the detail visible while the title wraps.",
            accessoryView: control
        )
        let section = DashboardSettingsComponents.makeSettingsSection(
            "Native title wrapping",
            rows: [row]
        )
        let window = makeTestWindow(width: 880)
        let host = pinningHost(for: section, in: window, width: 880)
        defer { window.orderOut(nil) }

        func layout(at width: CGFloat) {
            pin(section, to: host, window: window, width: width)
        }

        layout(at: 880)
        let wideHeight = row.frame.height
        let wideWrappingWidth = row.titleLabel.preferredMaxLayoutWidth
        XCTAssertGreaterThan(wideWrappingWidth, 1)
        assertLabelsDoNotOverlapControl(in: row, control: control, width: 880)

        layout(at: 516)
        XCTAssertGreaterThan(row.titleLabel.preferredMaxLayoutWidth, 1)
        XCTAssertLessThan(row.titleLabel.preferredMaxLayoutWidth, wideWrappingWidth)
        XCTAssertGreaterThanOrEqual(row.frame.height, SettingsRowView.minimumHeight)
        XCTAssertGreaterThanOrEqual(
            row.frame.height,
            wideHeight - 0.5,
            "a wrapping title must not shrink the native row"
        )
        let wrappedTitleHeight = row.titleLabel.cell?.cellSize(
            forBounds: NSRect(
                x: 0,
                y: 0,
                width: max(1, row.titleLabel.bounds.width),
                height: 10_000
            )
        ).height ?? 0
        XCTAssertGreaterThan(
            wrappedTitleHeight,
            20,
            "title text wraps to more than a single clipped line at the narrow width"
        )
        assertLabelsDoNotOverlapControl(in: row, control: control, width: 516)
        XCTAssertEqual(row.titleLabel.stringValue, longTitle)
    }

    func testDualButtonRowWrappingSettlesAcrossWideNarrowWideResize() throws {
        let accessory = NSStackView(views: [
            NSButton(title: "Reload", target: nil, action: nil),
            NSButton(title: "Show in Finder", target: nil, action: nil)
        ])
        accessory.orientation = .horizontal
        accessory.spacing = 8
        accessory.setHuggingPriority(.required, for: .horizontal)
        accessory.setClippingResistancePriority(.required, for: .horizontal)
        let row = SettingsRowView(
            title: "Debug Log",
            detail: "Records runtime status and errors so wrapping must follow the remaining label width beside the two trailing buttons.",
            accessoryView: accessory
        )
        let section = SettingsSectionView(title: "Diagnostics", contentViews: [row])
        let window = makeTestWindow(width: 880)
        let host = pinningHost(for: section, in: window, width: 880)
        defer { window.orderOut(nil) }

        var wrappingByWidth: [CGFloat: CGFloat] = [:]
        var heightByWidth: [CGFloat: CGFloat] = [:]
        for width in [880, 640, 516, 720, 880, 516] as [CGFloat] {
            pin(section, to: host, window: window, width: width)
            let wrappingWidth = row.detailLabel.preferredMaxLayoutWidth
            XCTAssertGreaterThan(wrappingWidth, 1)
            section.layoutSubtreeIfNeeded()
            XCTAssertEqual(
                row.detailLabel.preferredMaxLayoutWidth,
                wrappingWidth,
                accuracy: 0.5,
                "wrapping width must already be settled after layout; layout must not keep mutating it at \(width)"
            )
            XCTAssertGreaterThanOrEqual(row.frame.height, SettingsRowView.minimumHeight)
            assertLabelsDoNotOverlapControl(in: row, control: accessory, width: width)
            wrappingByWidth[width] = wrappingWidth
            heightByWidth[width] = row.frame.height
        }
        XCTAssertGreaterThan(
            wrappingByWidth[880] ?? 0,
            wrappingByWidth[516] ?? 0,
            "narrower rows must wrap against a smaller preferredMaxLayoutWidth"
        )
        XCTAssertGreaterThanOrEqual(
            heightByWidth[516] ?? 0,
            heightByWidth[880] ?? 0,
            "narrow width must not shrink the dual-button row below its wide height"
        )
    }

    func testTitleHeightShrinksToSingleLineAfterNarrowThenWideResize() throws {
        let badge = DashboardUpdateBadgeView()
        let row = SettingsRowView(
            title: "BalanceBar Mod 实时增强",
            detail: "等待数据：打开桌面端后即可获得实时读数。",
            titleAccessory: badge,
            accessoryView: NSButton(title: "了解更多", target: nil, action: nil)
        )
        let section = SettingsSectionView(title: "Mod", contentViews: [row])
        let window = makeTestWindow(width: 720)
        let host = pinningHost(for: section, in: window, width: 720)
        defer { window.orderOut(nil) }

        let singleLineTitle = row.titleLabel.frame.height
        let wideRowHeight = row.frame.height
        for width in [300, 260, 720, 280, 640, 250, 800] as [CGFloat] {
            // 每一步转一轮 run loop，让延后的换行高度提交落地（不在 layout() 内同步提交，
            // 那样会在布局期间失效 intrinsic size，真实窗口里会触发约束更新异常）。
            window.setContentSize(NSSize(width: width, height: 360))
            host.setFrameSize(NSSize(width: width, height: 360))
            window.layoutIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
            window.layoutIfNeeded()
            section.layoutSubtreeIfNeeded()
            let needed = measuredLabelHeight(row.titleLabel, width: row.titleLabel.preferredMaxLayoutWidth)
            XCTAssertEqual(row.titleLabel.frame.height, needed, accuracy: 0.5, "title height stale after resize turn at \(width)")
        }
        pin(section, to: host, window: window, width: 720)
        XCTAssertEqual(row.titleLabel.frame.height, singleLineTitle, accuracy: 0.5)
        XCTAssertEqual(row.frame.height, wideRowHeight, accuracy: 0.5)
    }

    /// 连续缩放 + 转动 run loop：不能引发约束更新循环，
    /// 且同一宽度下反复布局后高度必须稳定。
    func testRepeatedResizeKeepsWrappingHeightsStableAcrossRunLoopTurns() throws {
        let row = SettingsRowView(
            title: "BalanceBar Mod 实时增强",
            detail: "等待数据：打开桌面端后即可获得实时读数。",
            titleAccessory: DashboardUpdateBadgeView(),
            accessoryView: NSButton(title: "了解更多", target: nil, action: nil)
        )
        let section = SettingsSectionView(title: "Mod", contentViews: [row])
        let window = makeTestWindow(width: 720)
        let host = pinningHost(for: section, in: window, width: 720)
        defer { window.orderOut(nil) }

        for round in 0..<3 {
            for width in [300, 260, 720, 280, 640, 250, 800, 320] as [CGFloat] {
                window.setContentSize(NSSize(width: width, height: 360))
                host.setFrameSize(NSSize(width: width, height: 360))
                window.layoutIfNeeded()
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.01))
                window.layoutIfNeeded()
                let needed = measuredLabelHeight(row.titleLabel, width: row.titleLabel.preferredMaxLayoutWidth)
                XCTAssertEqual(row.titleLabel.frame.height, needed, accuracy: 0.5, "round \(round) width \(width)")

                let settledRow = row.frame.height
                let settledTitle = row.titleLabel.frame.height
                for _ in 0..<5 {
                    row.needsLayout = true
                    window.layoutIfNeeded()
                }
                XCTAssertEqual(row.frame.height, settledRow, accuracy: 0.5, "row height drifted at \(width)")
                XCTAssertEqual(row.titleLabel.frame.height, settledTitle, accuracy: 0.5, "title height drifted at \(width)")
            }
        }
    }

    /// 真实的 Mod 状态行（两行副标题 + 标题徽标）：在换行阈值附近（例如行宽 528pt、
    /// 副标题第二行刚好放得下）行高模型不能多算一行，否则标题上方和标题与副标题之间
    /// 会出现多余空白。按每 4pt 扫一遍，先窄后宽、再先宽后窄，每步都检查。
    func testModStatusRowHasNoPhantomLineAcrossWrapThresholds() throws {
        let rows = RealtimeBoostSettingsRows(
            status: .waitingForData, onInstall: { _ in }, onShowDescription: { _ in }
        )
        let row = rows.statusRow
        let section = SettingsSectionView(title: "Mod", contentViews: [row])
        let window = makeTestWindow(width: 720)
        let host = pinningHost(for: section, in: window, width: 720)
        defer { window.orderOut(nil) }

        func actualWrappedHeight(_ label: NSTextField) -> CGFloat {
            guard let cell = label.cell else { return 0 }
            return cell.cellSize(
                forBounds: NSRect(x: 0, y: 0, width: label.frame.width, height: .greatestFiniteMagnitude)
            ).height
        }
        func assertTight(_ context: String) {
            let title = row.titleLabel.convert(row.titleLabel.bounds, to: row)
            let detail = row.detailLabel.convert(row.detailLabel.bounds, to: row)
            XCTAssertEqual(row.titleLabel.frame.height, actualWrappedHeight(row.titleLabel), accuracy: 0.5, "title \(context)")
            XCTAssertEqual(row.detailLabel.frame.height, actualWrappedHeight(row.detailLabel), accuracy: 0.5, "detail \(context)")
            XCTAssertLessThanOrEqual(title.minY - detail.maxY, 4, "extra space between title and detail \(context)")
        }

        let widths = Array(stride(from: 720, through: 400, by: -4)) + Array(stride(from: 400, through: 720, by: 4))
        for width in widths {
            let w = CGFloat(width)
            window.setContentSize(NSSize(width: w, height: 360))
            host.setFrameSize(NSSize(width: w, height: 360))
            window.layoutIfNeeded()
            RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.03))
            window.layoutIfNeeded()
            assertTight("at width \(width)")
        }
    }

    /// #690：缩放窗口时，换行宽度变化的那一次布局里行高就要到位，不能等下一轮
    /// run loop 的延迟提交；否则拖动时行高晚一帧，长文字行和页面顶部看起来上下闪跳。
    /// 分组处于 live resize（不报告固有高度）和普通状态两种情况都要满足。
    func testWidthChangeSettlesWrappingRowHeightInTheSameLayoutPass() throws {
        let longDetail = "Beta: synchronized mode redraws the menu bar on every display refresh so animations stay smooth, but it costs more CPU than the efficient mode on older Macs."
        for liveResize in [true, false] {
            let row = SettingsRowView(
                title: "Animation rendering mode",
                detail: longDetail,
                accessoryView: NSSwitch()
            )
            let peer = SettingsRowView(title: "Peer", accessoryView: NSSwitch())
            let section = SettingsSectionView(title: "Menu bar", contentViews: [row, peer])
            let window = makeTestWindow(width: 720)
            let host = pinningHost(for: section, in: window, width: 720)
            defer { window.orderOut(nil) }
            section.liveResizeOverrideForTesting = liveResize ? true : nil

            for width in [640, 520, 430, 360, 300, 380, 470, 560, 700, 330] as [CGFloat] {
                let context = "liveResize=\(liveResize) width=\(width)"
                window.setContentSize(NSSize(width: width, height: 360))
                host.setFrameSize(NSSize(width: width, height: 360))
                window.layoutIfNeeded()

                let rowHeight = row.frame.height
                let detailHeight = row.detailLabel.frame.height
                let sectionHeight = section.frame.height
                XCTAssertEqual(
                    detailHeight,
                    measuredLabelHeight(row.detailLabel, width: row.detailLabel.frame.width),
                    accuracy: 1.0,
                    "detail height must match its wrapped text in the same pass, \(context)"
                )
                XCTAssertEqual(rowHeight, row.hostedCardHeight(), accuracy: 0.5, "row height \(context)")

                // 之后的 run loop / 补提交不能再改高度（再改就是用户看到的跳动）。
                RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.02))
                SettingsRowView.flushPendingWrappingHeightCommits(in: section)
                window.layoutIfNeeded()
                XCTAssertEqual(row.frame.height, rowHeight, accuracy: 0.5, "row height jumped later, \(context)")
                XCTAssertEqual(row.detailLabel.frame.height, detailHeight, accuracy: 0.5, "detail jumped later, \(context)")
                XCTAssertEqual(section.frame.height, sectionHeight, accuracy: 0.5, "section jumped later, \(context)")
            }
        }
    }

    private func measuredLabelHeight(_ label: NSTextField, width: CGFloat) -> CGFloat {
        guard let cell = label.cell else { return 0 }
        return cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height
    }

    func testWrappingHeightCommitsAfterLiveResizeEndsWithoutLayoutInvalidation() throws {
        let longDetail = "This native settings description must wrap onto additional lines when the dashboard content column is narrow so the switch stays visible beside the complete text."
        let row = SettingsRowView(
            title: "Silent Launch",
            detail: longDetail,
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(title: "Startup", contentViews: [row])
        let window = makeTestWindow(width: 880)
        let host = pinningHost(for: section, in: window, width: 880)
        defer { window.orderOut(nil) }

        let wideHeight = row.frame.height
        let wideWrappingWidth = row.detailLabel.preferredMaxLayoutWidth
        XCTAssertGreaterThan(wideWrappingWidth, 1)

        window.setContentSize(NSSize(width: 516, height: 360))
        host.setFrameSize(NSSize(width: 516, height: 360))
        window.layoutIfNeeded()
        section.layoutSubtreeIfNeeded()

        row.viewDidEndLiveResize()
        XCTAssertLessThan(row.detailLabel.preferredMaxLayoutWidth, wideWrappingWidth)
        XCTAssertGreaterThan(row.detailLabel.preferredMaxLayoutWidth, 1)
        XCTAssertGreaterThanOrEqual(row.frame.height, SettingsRowView.minimumHeight)
        XCTAssertGreaterThanOrEqual(
            row.frame.height,
            wideHeight - 0.5,
            "viewDidEndLiveResize must commit wrapping height after a narrow resize"
        )
    }

    func testWrappingHeightCommitsDuringWidthSequenceWithoutMouseUpSettle() throws {
        let longDetail = "This native settings description must wrap onto additional lines when the dashboard content column is narrow so the switch stays visible beside the complete text."
        let row = SettingsRowView(
            title: "Silent Launch",
            detail: longDetail,
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(title: "Startup", contentViews: [row])
        let window = makeTestWindow(width: 720)
        let host = pinningHost(for: section, in: window, width: 720)
        defer { window.orderOut(nil) }

        let wideHeight = row.frame.height
        XCTAssertGreaterThanOrEqual(wideHeight, SettingsRowView.minimumHeight)
        XCTAssertGreaterThan(row.detailLabel.preferredMaxLayoutWidth, 80)

        for width in [516, 320, 516, 720] as [CGFloat] {
            pin(section, to: host, window: window, width: width)
            assertLabelsAreVisibleAndUnclipped(in: row, width: width)
            XCTAssertGreaterThan(
                row.titleLabel.preferredMaxLayoutWidth,
                80,
                "title wrapping must follow the solved labels column at \(width), not an 80pt leftover floor"
            )
            XCTAssertGreaterThan(row.detailLabel.preferredMaxLayoutWidth, 80)
            XCTAssertGreaterThanOrEqual(row.frame.height, SettingsRowView.minimumHeight)
        }

        XCTAssertEqual(
            row.frame.height,
            wideHeight,
            accuracy: 0.5,
            "returning to 720 must restore ordinary height before viewDidEndLiveResize"
        )
        XCTAssertGreaterThan(row.detailLabel.preferredMaxLayoutWidth, 80)
    }

    func testRepeatedLayoutPassesDoNotChurnWrappingWidth() throws {
        let row = SettingsRowView(
            title: "Silent Launch",
            detail: "Start in the background without opening the dashboard.",
            accessoryView: NSSwitch()
        )
        let section = SettingsSectionView(title: "Startup", contentViews: [row])
        let window = makeTestWindow(width: 640)
        _ = pinningHost(for: section, in: window, width: 640)
        defer { window.orderOut(nil) }

        let wrappingWidth = row.detailLabel.preferredMaxLayoutWidth
        XCTAssertGreaterThan(wrappingWidth, 1)
        for _ in 0..<24 {
            row.layoutSubtreeIfNeeded()
            section.layoutSubtreeIfNeeded()
            window.layoutIfNeeded()
        }
        XCTAssertEqual(
            row.detailLabel.preferredMaxLayoutWidth,
            wrappingWidth,
            accuracy: 0.5,
            "stable width must not keep mutating preferredMaxLayoutWidth across extra layout passes"
        )
        XCTAssertGreaterThanOrEqual(row.frame.height, SettingsRowView.minimumHeight)
    }

    func testGeneralSilentLaunchRowUsesNativeSettingsRowView() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "SettingsRowViewTests.SilentLaunch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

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
        let row = try XCTUnwrap(SettingsRowView.enclosing(silentLaunchSwitch))
        XCTAssertEqual(
            row.titleLabel.stringValue,
            tr(.keyDashboardGeneralAndRefreshPagesSilentLaunch)
        )
        XCTAssertEqual(
            row.detailLabel.stringValue,
            tr(.keyDashboardGeneralAndRefreshPagesSilentLaunchDescription)
        )
        XCTAssertIdentical(row.accessoryView, silentLaunchSwitch)

        let launchAtLoginSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == LaunchAtLoginController.toggleIdentifier }
        )
        let launchAtLoginRow = try XCTUnwrap(SettingsRowView.enclosing(launchAtLoginSwitch))
        XCTAssertEqual(
            launchAtLoginRow.titleLabel.stringValue,
            tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLogin)
        )

        let launchWithChatGPTSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == LaunchWithChatGPTController.toggleIdentifier }
        )
        XCTAssertNotNil(SettingsRowView.enclosing(launchWithChatGPTSwitch))
    }

    func testAdvancedDebugLogRowUsesNativeSettingsRowView() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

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
        let row = try XCTUnwrap(SettingsRowView.enclosing(revealButton))
        XCTAssertEqual(row.titleLabel.stringValue, tr(.keyDashboardAdvancedPageDebugLog))
        XCTAssertEqual(
            row.detailLabel.stringValue,
            tr(.keyDashboardAdvancedPageRecordsRuntimeStatusAndErrors)
        )
        XCTAssertIdentical(row.accessoryView, revealButton.superview)
        let logButtons = try XCTUnwrap(row.accessoryView as? NSStackView)
        XCTAssertEqual(logButtons.arrangedSubviews.compactMap { ($0 as? NSButton)?.action }, [
            #selector(DashboardPreferencePageRelay.revealLog(_:)),
            #selector(DashboardPreferencePageRelay.exportLog(_:))
        ])
        XCTAssertEqual(revealButton.action, #selector(DashboardPreferencePageRelay.revealLog(_:)))
        XCTAssertNil(SettingsRowView.enclosing(logViewer))
    }

    func testAdvancedDebugLogRowWrappingSettlesWithoutMutatingDuringLayout() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let logViewer = NSView()
        logViewer.translatesAutoresizingMaskIntoConstraints = false
        logViewer.heightAnchor.constraint(
            equalToConstant: DashboardAdvancedPage.logViewerHeight(listHeight: 260, detailHeight: 240)
        ).isActive = true
        let page = DashboardAdvancedPage().make(.init(
            relay: DashboardPreferencePageRelay(),
            logViewer: logViewer
        ))
        let window = makeTestWindow(width: 880)
        let host = pinningHost(for: page, in: window, width: 880)
        defer { window.orderOut(nil) }

        let revealButton = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .first { $0.title == tr(.keyDashboardAdvancedPageShowInFinder) }
        )
        let row = try XCTUnwrap(SettingsRowView.enclosing(revealButton))

        for width in [880, 640, 516, 720, 880, 516] as [CGFloat] {
            pin(page, to: host, window: window, width: width)
            let wrappingWidth = row.detailLabel.preferredMaxLayoutWidth
            XCTAssertGreaterThan(wrappingWidth, 1)
            page.layoutSubtreeIfNeeded()
            XCTAssertEqual(
                row.detailLabel.preferredMaxLayoutWidth,
                wrappingWidth,
                accuracy: 0.5,
                "wrapping width must already be settled after layout; layout must not keep mutating it at \(width)"
            )
            XCTAssertGreaterThanOrEqual(row.frame.height, SettingsRowView.minimumHeight)
            assertLabelsDoNotOverlapControl(
                in: row,
                control: try XCTUnwrap(row.accessoryView),
                width: width
            )
        }
    }

    func testTitleToSubtitleVisualSpacingMatchesLegacyRowInTheSameCard() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let legacyControl = NSSwitch()
        let nativeControl = NSSwitch()
        let legacyRow = DashboardSettingsComponents.makeSettingsRow(
            tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLogin),
            subtitle: tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginDescription),
            control: legacyControl
        )
        let nativeRow = SettingsRowView(
            title: tr(.keyDashboardGeneralAndRefreshPagesSilentLaunch),
            detail: tr(.keyDashboardGeneralAndRefreshPagesSilentLaunchDescription),
            accessoryView: nativeControl
        )
        let section = DashboardSettingsComponents.makeSettingsSection(
            tr(.keyDashboardGeneralAndRefreshPagesStartup),
            rows: [legacyRow, nativeRow]
        )
        let window = makeTestWindow(width: 880)
        window.contentView = section
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        section.layoutSubtreeIfNeeded()
        SettingsRowView.flushPendingWrappingHeightCommits(in: section)
        window.layoutIfNeeded()
        section.layoutSubtreeIfNeeded()

        let legacyFields = descendants(of: legacyRow).compactMap { $0 as? NSTextField }
        let legacyTitle = try XCTUnwrap(
            legacyFields.first { $0.stringValue == tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLogin) }
        )
        let legacySubtitle = try XCTUnwrap(
            legacyFields.first { $0.stringValue == tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLoginDescription) }
        )

        assertLabelUsesIntrinsicHeight(legacyTitle, name: "legacy title")
        assertLabelUsesIntrinsicHeight(legacySubtitle, name: "legacy subtitle")
        assertLabelUsesIntrinsicHeight(nativeRow.titleLabel, name: "native title")
        assertLabelUsesIntrinsicHeight(nativeRow.detailLabel, name: "native subtitle")

        let legacyVisual = visualTitleToSubtitleSpacing(title: legacyTitle, subtitle: legacySubtitle)
        let nativeVisual = visualTitleToSubtitleSpacing(
            title: nativeRow.titleLabel,
            subtitle: nativeRow.detailLabel
        )
        let legacyBaseline = titleToSubtitleBaselineSpacing(title: legacyTitle, subtitle: legacySubtitle)
        let nativeBaseline = titleToSubtitleBaselineSpacing(
            title: nativeRow.titleLabel,
            subtitle: nativeRow.detailLabel
        )

        XCTAssertGreaterThanOrEqual(legacyVisual, 0)
        XCTAssertEqual(
            nativeVisual,
            legacyVisual,
            accuracy: 1.0,
            "native drawn title-to-subtitle gap must match a same-card legacy row"
        )
        XCTAssertEqual(
            nativeBaseline,
            legacyBaseline,
            accuracy: 1.0,
            "native title-to-subtitle baseline gap must match a same-card legacy row"
        )
    }

    func testGeneralSilentLaunchVisualSpacingMatchesNeighboringNativeRow() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "SettingsRowViewTests.SilentLaunchSpacing.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let page = DashboardGeneralPage().make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6"))),
            launchAtLoginState: LaunchAtLoginState(status: .notRegistered),
            launchWithChatGPTState: LaunchWithChatGPTState(status: .notRegistered)
        ))
        let window = makeTestWindow(width: 880)
        _ = pinningHost(for: page, in: window, width: 880, height: 760)
        defer { window.orderOut(nil) }

        let silentLaunchSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == AppPreferences.silentLaunchKey }
        )
        let nativeRow = try XCTUnwrap(SettingsRowView.enclosing(silentLaunchSwitch))
        let launchAtLoginSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == LaunchAtLoginController.toggleIdentifier }
        )
        let launchAtLoginRow = try XCTUnwrap(SettingsRowView.enclosing(launchAtLoginSwitch))

        assertLabelUsesIntrinsicHeight(nativeRow.titleLabel, name: "Silent Launch title")
        assertLabelUsesIntrinsicHeight(nativeRow.detailLabel, name: "Silent Launch subtitle")
        assertLabelUsesIntrinsicHeight(launchAtLoginRow.titleLabel, name: "登录时自动启动 title")
        assertLabelUsesIntrinsicHeight(launchAtLoginRow.detailLabel, name: "登录时自动启动 subtitle")

        let neighboringVisual = visualTitleToSubtitleSpacing(
            title: launchAtLoginRow.titleLabel,
            subtitle: launchAtLoginRow.detailLabel
        )
        let nativeVisual = visualTitleToSubtitleSpacing(
            title: nativeRow.titleLabel,
            subtitle: nativeRow.detailLabel
        )
        XCTAssertEqual(
            nativeVisual,
            neighboringVisual,
            accuracy: 1.0,
            "Silent Launch drawn title-to-subtitle gap must match 登录时自动启动. "
            + "A stretched title field (frame taller than intrinsic height) is the "
            + "regression from f840971: frame edge gap stayed 2pt while glyphs sat farther apart."
        )

        let neighboringBaseline = titleToSubtitleBaselineSpacing(
            title: launchAtLoginRow.titleLabel,
            subtitle: launchAtLoginRow.detailLabel
        )
        let nativeBaseline = titleToSubtitleBaselineSpacing(
            title: nativeRow.titleLabel,
            subtitle: nativeRow.detailLabel
        )
        XCTAssertEqual(
            nativeBaseline,
            neighboringBaseline,
            accuracy: 1.0,
            "Silent Launch baseline gap must match 登录时自动启动 in the Startup card"
        )
    }

    func testTitleAccessorySitsBesideTitleWithoutConsumingDetailWrappingWidth() throws {
        let badge = DashboardUpdateBadgeView()
        let control = NSButton(title: "Download and Install", target: nil, action: nil)
        let row = SettingsRowView(
            title: "Check for Updates",
            detail: "A new version is available: 1.0.6 -> 1.0.7",
            titleAccessory: badge,
            accessoryView: control
        )
        XCTAssertIdentical(row.titleAccessory, badge)
        XCTAssertIdentical(badge.superview, row.titleHeaderStack)
        XCTAssertIdentical(row.titleLabel.superview, row.titleHeaderStack)
        XCTAssertIdentical(row.detailLabel.superview, row.labelsStack)

        let section = SettingsSectionView(title: "Application", contentViews: [row])
        let window = makeTestWindow(width: 640)
        let host = pinningHost(for: section, in: window, width: 640)
        defer { window.orderOut(nil) }

        XCTAssertGreaterThan(row.titleLabel.preferredMaxLayoutWidth, 1)
        XCTAssertGreaterThan(row.detailLabel.preferredMaxLayoutWidth, 1)
        XCTAssertGreaterThan(
            row.detailLabel.preferredMaxLayoutWidth,
            row.titleLabel.preferredMaxLayoutWidth,
            "detail wrapping uses the full labels column; the title yields space to the badge"
        )
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
        _ = host
    }

    func testDedicatedRowUsesInlineLabelWidthContractNotLineCount() throws {
        DashboardSettingsLayoutMetrics.reset()
        let leading = NSButton(title: "Every 10 sec", target: nil, action: nil)
        let trailing = NSButton(title: "For 30 sec", target: nil, action: nil)
        [leading, trailing].forEach { button in
            button.bezelStyle = .rounded
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.widthAnchor.constraint(equalToConstant: 120).isActive = true
        }
        let controls = DashboardAdaptiveControlsStackView(views: [leading, trailing])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 5
        controls.minimumInlineLabelWidth = SettingsRowView.minimumInlineLabelWidth
        let row = SettingsRowView(
            title: "Balance updates during tasks",
            detail: "Requests the current provider's balance while an agent is running.",
            accessoryView: controls
        )
        let section = SettingsSectionView(title: "Refresh", contentViews: [row])
        let window = makeTestWindow(width: 720)
        let host = pinningHost(for: section, in: window, width: 720)
        defer { window.orderOut(nil) }

        func layout(at width: CGFloat) {
            pin(section, to: host, window: window, width: width)
        }
        func remainingInlineLabelWidth() -> CGFloat {
            let available = max(0, row.bounds.width - SettingsRowView.horizontalPadding * 2)
            return available - max(1, controls.naturalAccessoryWidth) - SettingsRowView.contentSpacing
        }

        layout(at: 720)
        XCTAssertEqual(controls.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        XCTAssertGreaterThanOrEqual(remainingInlineLabelWidth() + 0.5, SettingsRowView.minimumInlineLabelWidth)

        layout(at: 400)
        XCTAssertEqual(controls.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.orientation, .vertical)
        XCTAssertLessThan(remainingInlineLabelWidth() + 0.5, SettingsRowView.minimumInlineLabelWidth)
        let labelsFrame = row.labelsStack.convert(row.labelsStack.bounds, to: row)
        let controlsFrame = controls.convert(controls.bounds, to: row)
        XCTAssertLessThanOrEqual(controlsFrame.maxY, labelsFrame.minY + 0.5)
        XCTAssertEqual(
            row.detailLabel.preferredMaxLayoutWidth,
            max(0, row.bounds.width - SettingsRowView.horizontalPadding * 2),
            accuracy: 1
        )

        layout(at: 720)
        XCTAssertEqual(controls.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.textLineMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.cardHeightMeasurements, 0)
    }

    func testHiddenAccessoryReleasesConstraintGraphAndRestoresInlineAndVerticalLayouts() throws {
        let leading = NSButton(title: "Every 10 sec", target: nil, action: nil)
        let trailing = NSButton(title: "For 30 sec", target: nil, action: nil)
        [leading, trailing].forEach { button in
            button.bezelStyle = .rounded
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.widthAnchor.constraint(equalToConstant: 120).isActive = true
        }
        let controls = DashboardAdaptiveControlsStackView(views: [leading, trailing])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 5
        controls.minimumInlineLabelWidth = SettingsRowView.minimumInlineLabelWidth
        let row = SettingsRowView(
            title: "Balance updates during tasks",
            detail: "Requests the current provider's balance while an agent is running.",
            accessoryView: controls
        )
        let section = SettingsSectionView(title: "Refresh", contentViews: [row])
        let window = makeTestWindow(width: 720)
        let host = pinningHost(for: section, in: window, width: 720)
        defer { window.orderOut(nil) }

        func layout(at width: CGFloat) {
            pin(section, to: host, window: window, width: width)
        }

        func availableLabelWidth() -> CGFloat {
            max(0, row.bounds.width - SettingsRowView.horizontalPadding * 2)
        }

        layout(at: 720)
        XCTAssertEqual(controls.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        let wideVisibleLabelWidth = row.labelsStack.bounds.width
        XCTAssertLessThan(wideVisibleLabelWidth, availableLabelWidth() - 1)

        controls.isHidden = true
        layout(at: 720)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        XCTAssertEqual(row.labelsStack.bounds.width, availableLabelWidth(), accuracy: 1)
        XCTAssertEqual(
            row.detailLabel.preferredMaxLayoutWidth,
            availableLabelWidth(),
            accuracy: 1,
            "hidden inline accessories must release the reserved label width"
        )
        XCTAssertGreaterThan(row.labelsStack.bounds.width, wideVisibleLabelWidth + 1)

        controls.isHidden = false
        layout(at: 720)
        XCTAssertEqual(controls.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        XCTAssertEqual(row.labelsStack.bounds.width, wideVisibleLabelWidth, accuracy: 1)

        layout(at: 280)
        XCTAssertEqual(controls.orientation, .vertical)
        XCTAssertEqual(row.contentStack.orientation, .vertical)
        let narrowVisibleHeight = row.frame.height
        XCTAssertEqual(row.labelsStack.bounds.width, availableLabelWidth(), accuracy: 1)

        controls.isHidden = true
        layout(at: 280)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        XCTAssertEqual(row.labelsStack.bounds.width, availableLabelWidth(), accuracy: 1)
        XCTAssertLessThan(
            row.frame.height,
            narrowVisibleHeight - 8,
            "hidden dedicated accessories must not retain their vertical layout space"
        )
        XCTAssertTrue(
            row.bounds.insetBy(dx: 0, dy: -0.5).contains(
                row.labelsStack.convert(row.labelsStack.bounds, to: row)
            )
        )

        controls.isHidden = false
        layout(at: 280)
        XCTAssertEqual(controls.orientation, .vertical)
        XCTAssertEqual(row.contentStack.orientation, .vertical)
        XCTAssertEqual(row.frame.height, narrowVisibleHeight, accuracy: 1)
    }

    func testVerticalControlsCanStayBesideContentUntilInlineLabelWidthIsExhausted() throws {
        DashboardSettingsLayoutMetrics.reset()
        let leading = NSButton(title: "View Release Notes", target: nil, action: nil)
        let trailing = NSButton(title: "Download and Install", target: nil, action: nil)
        [leading, trailing].forEach { button in
            button.bezelStyle = .rounded
            button.setContentHuggingPriority(.required, for: .horizontal)
            button.setContentCompressionResistancePriority(.required, for: .horizontal)
            button.widthAnchor.constraint(equalToConstant: 180).isActive = true
        }
        let controls = DashboardAdaptiveControlsStackView(views: [leading, trailing])
        controls.orientation = .horizontal
        controls.alignment = .centerY
        controls.spacing = 8
        controls.minimumInlineLabelWidth = SettingsRowView.minimumInlineLabelWidth
        let row = SettingsRowView(
            title: "Check for Updates",
            detail: "New version available: 1.2.3 -> 123.456.789",
            accessoryView: controls
        )
        let section = SettingsSectionView(title: "Application", contentViews: [row])
        let window = makeTestWindow(width: 720)
        let host = pinningHost(for: section, in: window, width: 720)
        defer { window.orderOut(nil) }

        func layout(at width: CGFloat) {
            pin(section, to: host, window: window, width: width)
        }

        layout(at: 720)
        XCTAssertEqual(controls.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)

        layout(at: 380)
        XCTAssertEqual(controls.orientation, .vertical)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        let besideLabels = row.labelsStack.convert(row.labelsStack.bounds, to: row)
        let besideControls = controls.convert(controls.bounds, to: row)
        XCTAssertLessThan(besideLabels.maxX, besideControls.minX - 0.5)
        XCTAssertFalse(besideLabels.intersects(besideControls))

        layout(at: 280)
        XCTAssertEqual(controls.orientation, .vertical)
        XCTAssertEqual(row.contentStack.orientation, .vertical)
        XCTAssertEqual(
            row.detailLabel.preferredMaxLayoutWidth,
            max(0, row.bounds.width - SettingsRowView.horizontalPadding * 2),
            accuracy: 1
        )

        layout(at: 720)
        XCTAssertEqual(controls.orientation, .horizontal)
        XCTAssertEqual(row.contentStack.orientation, .horizontal)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.textLineMeasurements, 0)
        XCTAssertEqual(DashboardSettingsLayoutMetrics.preferredHeightMeasurements, 0)
    }

    func testStartupChineseTitlesDoNotPrematurelyWrapWhenSpaceIsSufficient() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .simplifiedChinese

        let suiteName = "SettingsRowViewTests.StartupChineseWrap.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let page = DashboardGeneralPage().make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            updateState: .idle(current: try XCTUnwrap(AppSemanticVersion("1.0.6"))),
            launchAtLoginState: LaunchAtLoginState(status: .notRegistered),
            launchWithChatGPTState: LaunchWithChatGPTState(status: .notRegistered)
        ))
        let window = makeTestWindow(width: 720)
        let host = pinningHost(for: page, in: window, width: 720, height: 760)
        defer { window.orderOut(nil) }

        let launchAtLoginSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == LaunchAtLoginController.toggleIdentifier }
        )
        let launchWithChatGPTSwitch = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSSwitch }
                .first { $0.identifier?.rawValue == LaunchWithChatGPTController.toggleIdentifier }
        )
        let launchAtLoginRow = try XCTUnwrap(SettingsRowView.enclosing(launchAtLoginSwitch))
        let launchWithChatGPTRow = try XCTUnwrap(SettingsRowView.enclosing(launchWithChatGPTSwitch))
        XCTAssertEqual(
            launchAtLoginRow.titleLabel.stringValue,
            tr(.keyDashboardGeneralAndRefreshPagesLaunchAtLogin)
        )
        XCTAssertEqual(
            launchWithChatGPTRow.titleLabel.stringValue,
            tr(.keyDashboardGeneralAndRefreshPagesLaunchWithChatGPT)
        )

        for width in [720, 516, 320, 516, 720] as [CGFloat] {
            pin(page, to: host, window: window, width: width, height: 760)
            for row in [launchAtLoginRow, launchWithChatGPTRow] {
                assertLabelsAreVisibleAndUnclipped(in: row, width: width)
                XCTAssertGreaterThan(
                    row.titleLabel.preferredMaxLayoutWidth,
                    80,
                    "\(row.titleLabel.stringValue) must not use the 80pt leftover floor at \(width)"
                )
                if width >= 516 {
                    XCTAssertEqual(
                        row.titleLabel.frame.height,
                        row.titleLabel.intrinsicContentSize.height,
                        accuracy: 1.0
                    )
                    XCTAssertLessThan(
                        row.titleLabel.frame.height,
                        28,
                        "\(row.titleLabel.stringValue) must stay on one line when space is sufficient at \(width)"
                    )
                }
            }
        }
    }

    func testUpdateDualButtonRowPlacementFollowsMouseDownWidthSequence() throws {
        let previousLanguage = AppLanguage.selected
        defer { AppLanguage.selected = previousLanguage }
        AppLanguage.selected = .english

        let suiteName = "SettingsRowViewTests.UpdateDualButtonSequence.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let page = DashboardGeneralPage().make(.init(
            preferences: AppPreferences(defaults: defaults),
            relay: DashboardPreferencePageRelay(),
            updateState: .available(
                current: try XCTUnwrap(AppSemanticVersion("1.2.3")),
                latest: try XCTUnwrap(AppSemanticVersion("1.2.5"))
            )
        ))
        let window = makeTestWindow(width: 720)
        let host = pinningHost(for: page, in: window, width: 720, height: 760)
        defer { window.orderOut(nil) }

        let updateButton = try XCTUnwrap(
            descendants(of: page)
                .compactMap { $0 as? NSButton }
                .first { $0.identifier?.rawValue == "checkForUpdatesButton" }
        )
        let controls = try XCTUnwrap(updateButton.superview as? DashboardAdaptiveControlsStackView)
        let row = try XCTUnwrap(SettingsRowView.enclosing(controls))
        let wideHeight = row.frame.height

        func leftoverLabelWidth() -> CGFloat {
            let available = max(0, row.bounds.width - SettingsRowView.horizontalPadding * 2)
            return available - max(1, controls.naturalAccessoryWidth) - SettingsRowView.contentSpacing
        }

        func assertStage(width: CGFloat) {
            pin(page, to: host, window: window, width: width, height: 760)
            assertLabelsAreVisibleAndUnclipped(in: row, width: width)
            let labelsFrame = row.labelsStack.convert(row.labelsStack.bounds, to: row)
            let controlsFrame = controls.convert(controls.bounds, to: row)
            XCTAssertFalse(labelsFrame.intersects(controlsFrame), "update actions overlap labels at \(width)")
            let placesAccessoryBelowLabels = leftoverLabelWidth() + 0.5 < SettingsRowView.minimumInlineLabelWidth
            if width >= 720 {
                XCTAssertEqual(controls.orientation, .horizontal)
                XCTAssertEqual(row.contentStack.orientation, .horizontal)
                XCTAssertGreaterThanOrEqual(controlsFrame.minX, labelsFrame.maxX + 19.5)
            } else if width <= 320 {
                XCTAssertEqual(controls.orientation, .vertical)
                XCTAssertEqual(row.contentStack.orientation, .vertical)
                XCTAssertLessThanOrEqual(controlsFrame.maxY, labelsFrame.minY + 0.5)
            } else {
                XCTAssertEqual(
                    row.contentStack.orientation,
                    placesAccessoryBelowLabels ? .vertical : .horizontal,
                    "medium width may stack buttons but placement follows leftover vs 120pt at \(width)"
                )
                if !placesAccessoryBelowLabels, controls.orientation == .vertical {
                    XCTAssertGreaterThanOrEqual(controlsFrame.minX, labelsFrame.maxX + 0.5)
                }
            }
        }

        assertStage(width: 720)
        assertStage(width: 516)
        assertStage(width: 320)
        assertStage(width: 516)
        assertStage(width: 720)
        XCTAssertEqual(
            row.frame.height,
            wideHeight,
            accuracy: 1.0,
            "update row must return to ordinary height before viewDidEndLiveResize"
        )
    }

    private func assertLabelsDoNotOverlapControl(
        in row: SettingsRowView,
        control: NSView,
        width: CGFloat
    ) {
        let labelsFrame = row.labelsStack.convert(row.labelsStack.bounds, to: row)
        let controlFrame = control.convert(control.bounds, to: row)
        XCTAssertTrue(
            row.bounds.insetBy(dx: 0, dy: -0.5).contains(labelsFrame),
            "labels stay inside the native row at \(width)"
        )
        XCTAssertTrue(
            row.bounds.insetBy(dx: 0, dy: -0.5).contains(controlFrame),
            "control stays inside the native row at \(width)"
        )
        XCTAssertFalse(
            labelsFrame.intersects(controlFrame),
            "labels do not overlap the trailing control at \(width)"
        )
    }

    private func assertLabelUsesIntrinsicHeight(_ field: NSTextField, name: String) {
        let intrinsicHeight = field.intrinsicContentSize.height
        XCTAssertGreaterThan(intrinsicHeight, 0, "\(name) has a real intrinsic height")
        XCTAssertEqual(
            field.bounds.height,
            intrinsicHeight,
            accuracy: 1.0,
            "\(name) must not be stretched vertically; stretched title fields keep a 2pt frame gap while the drawn glyphs sit farther apart"
        )
    }

    /// Drawn-text gap assuming AppKit `NSTextField` paints from the top of the field.
    /// Using frame-edge distance alone missed the f840971 regression: the title
    /// field was stretched 17→23pt, frame gap stayed 2pt, visual gap became ~8pt.
    private func visualTitleToSubtitleSpacing(title: NSTextField, subtitle: NSTextField) -> CGFloat {
        let container = title.superview ?? title
        let titleFrame = title.convert(title.bounds, to: container)
        let subtitleFrame = subtitle.convert(subtitle.bounds, to: container)
        let titleTextHeight = max(title.intrinsicContentSize.height, 1)
        let titleTextMinY = titleFrame.maxY - titleTextHeight
        return titleTextMinY - subtitleFrame.maxY
    }

    private func titleToSubtitleBaselineSpacing(title: NSTextField, subtitle: NSTextField) -> CGFloat {
        let container = title.superview ?? title
        let titleFrame = title.convert(title.bounds, to: container)
        let subtitleFrame = subtitle.convert(subtitle.bounds, to: container)
        let titleBaselineY = titleFrame.maxY - title.firstBaselineOffsetFromTop
        let subtitleBaselineY = subtitleFrame.maxY - subtitle.firstBaselineOffsetFromTop
        return titleBaselineY - subtitleBaselineY
    }

    private func makeTestWindow(width: CGFloat) -> NSWindow {
        NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: width, height: 360),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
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
        window.layoutIfNeeded()
        host.layoutSubtreeIfNeeded()
        section.layoutSubtreeIfNeeded()
        SettingsRowView.flushPendingWrappingHeightCommits(in: section)
        window.layoutIfNeeded()
        section.layoutSubtreeIfNeeded()
    }

    private func assertLabelsAreVisibleAndUnclipped(in row: SettingsRowView, width: CGFloat) {
        let titleFrame = row.titleLabel.convert(row.titleLabel.bounds, to: row)
        XCTAssertGreaterThan(titleFrame.width, 1, "title width at \(width)")
        XCTAssertGreaterThan(titleFrame.height, 1, "title height at \(width)")
        XCTAssertTrue(
            row.bounds.insetBy(dx: 0, dy: -0.5).contains(titleFrame),
            "title stays inside the row at \(width)"
        )
        XCTAssertGreaterThan(row.titleLabel.preferredMaxLayoutWidth, 1)
        if !row.detailLabel.isHidden {
            let detailFrame = row.detailLabel.convert(row.detailLabel.bounds, to: row)
            XCTAssertGreaterThan(detailFrame.width, 1, "detail width at \(width)")
            XCTAssertGreaterThan(detailFrame.height, 1, "detail height at \(width)")
            XCTAssertTrue(
                row.bounds.insetBy(dx: 0, dy: -0.5).contains(detailFrame),
                "detail stays inside the row at \(width)"
            )
            XCTAssertGreaterThan(row.detailLabel.preferredMaxLayoutWidth, 1)
            XCTAssertEqual(
                row.detailLabel.preferredMaxLayoutWidth,
                row.labelsStack.bounds.width,
                accuracy: 1,
                "detail wrapping must share the solved labels column at \(width)"
            )
        }
    }

    private func descendants(of view: NSView) -> [NSView] {
        view.subviews + view.subviews.flatMap(descendants)
    }
}

private final class RecordingSettingsLabel: NSTextField {
    private(set) var assignedValues: [String] = []

    func resetAssignments() {
        assignedValues.removeAll()
    }

    override var stringValue: String {
        get { super.stringValue }
        set {
            assignedValues.append(newValue)
            super.stringValue = newValue
        }
    }
}
