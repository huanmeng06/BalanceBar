import AppKit
import XCTest
@testable import BalanceBar

@MainActor
final class DashboardAccessibilityTests: XCTestCase {
    func testNotificationProviderLayoutKeepsTitleAndSummaryAlignedWhenToggled() throws {
        let provider = NotificationProviderDisclosureRow(providerName: "Claude Relay", subtitle: "5-hour 72%")
        provider.contentView = NSView(frame: .zero)
        provider.frame.size = NSSize(width: 550, height: 100)
        provider.layoutSubtreeIfNeeded()
        let labels = descendants(of: provider, as: NSTextField.self)
        let title = try XCTUnwrap(labels.first { $0.stringValue == "Claude Relay" })
        let subtitle = try XCTUnwrap(labels.first { $0.stringValue == "5-hour 72%" })
        let toggle = try XCTUnwrap(descendant(in: provider, as: NSSwitch.self))
        let disclosure = try XCTUnwrap(descendant(in: provider, as: NSButton.self))
        let titleX = title.convert(title.bounds, to: provider).minX
        let header = try XCTUnwrap(title.superview)
        let headerFrame = header.frame
        let toggleFrame = toggle.frame
        XCTAssertEqual(titleX, subtitle.convert(subtitle.bounds, to: provider).minX, accuracy: 0.5)
        XCTAssertEqual(disclosure.convert(disclosure.bounds, to: provider).minX, SettingsRowView.horizontalPadding, accuracy: 0.5)
        XCTAssertEqual(provider.bounds.maxX - toggle.convert(toggle.bounds, to: provider).maxX,
                       SettingsRowView.horizontalPadding, accuracy: 0.5)
        XCTAssertEqual(toggle.controlSize, .small)
        provider.isExpanded = true
        provider.layoutSubtreeIfNeeded()
        XCTAssertEqual(title.convert(title.bounds, to: provider).minX, titleX, accuracy: 0.5)
        XCTAssertEqual(disclosure.frame.width, 16, accuracy: 0.5)
        XCTAssertEqual(header.frame, headerFrame)
        XCTAssertEqual(toggle.frame, toggleFrame)
    }

    func testNotificationProviderTypographyFitsLongNamesAndWrappedSummary() throws {
        let name = "Claude Team · Platform Operations (platform-operations@example.com)"
        let summary = "Last refresh failed · " + String(repeating: "The service is temporarily unavailable. ", count: 4)
        let row = NotificationProviderDisclosureRow(providerName: name, subtitle: summary, tag: "In use")
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 512, height: 300))
        row.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: host.topAnchor),
            row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        for _ in 0..<3 { host.layoutSubtreeIfNeeded() }
        let labels = descendants(of: row, as: NSTextField.self)
        let title = try XCTUnwrap(labels.first { $0.stringValue == name })
        let subtitle = try XCTUnwrap(labels.first { $0.stringValue == summary })
        let tag = try XCTUnwrap(descendant(in: row, as: SourceAudienceTagView.self))
        let toggle = try XCTUnwrap(descendant(in: row, as: NSSwitch.self))
        XCTAssertEqual(title.font?.pointSize, 14)
        XCTAssertEqual(subtitle.font?.pointSize, 12)
        XCTAssertGreaterThan(title.frame.height, 24)
        XCTAssertGreaterThan(subtitle.frame.height, 24)
        XCTAssertLessThan(title.convert(title.bounds, to: row).maxX, tag.convert(tag.bounds, to: row).minX)
        XCTAssertLessThan(tag.convert(tag.bounds, to: row).maxX, toggle.convert(toggle.bounds, to: row).minX)
        for label in [title, subtitle] {
            let cell = try XCTUnwrap(label.cell)
            let required = cell.cellSize(forBounds: NSRect(x: 0, y: 0, width: label.bounds.width, height: 1000))
            XCTAssertGreaterThanOrEqual(label.bounds.height + 1, required.height)
            XCTAssertTrue(row.bounds.contains(label.convert(label.bounds, to: row)))
        }
        row.accentSubtitleSuffix("temporarily unavailable.")
        XCTAssertEqual((subtitle.attributedStringValue.attribute(.font, at: 0, effectiveRange: nil) as? NSFont)?.pointSize, 12)
    }

    func testNotificationResourceTypographyUsesItsPlacement() throws {
        for isInsideProviderCard in [false, true] {
            let quota = ResourceRuleRow(title: "5-hour quota", kind: .quotaPercent, unit: nil,
                                        isInsideProviderCard: isInsideProviderCard)
            let balance = ResourceRuleRow(title: "API balance", kind: .balance, unit: "USD",
                                          isInsideProviderCard: isInsideProviderCard)
            quota.apply(first: 20, second: 0, canRestore: false)
            balance.apply(first: 5, second: 0, detail: NSAttributedString(string: "Current $1.49"), canRestore: false)
            for row in [quota, balance] {
                XCTAssertEqual(row.heading.titleLabel.font?.pointSize, isInsideProviderCard ? 13 : 14)
            }
            let explanation = try XCTUnwrap(descendants(of: quota, as: NSTextField.self).first {
                $0.stringValue == tr("notifications.quota_once", arguments: ["20%"])
            })
            let current = try XCTUnwrap(balance.heading.titleAccessory as? NSTextField)
            XCTAssertEqual(explanation.font?.pointSize, 12)
            XCTAssertEqual(current.font?.pointSize, 12)
        }
    }

    func testCollapsedNotificationProviderFitsOnlyHeaderAndSummary() {
        let provider = NotificationProviderDisclosureRow(providerName: "Claude Relay", subtitle: "API balance ¥0.32 · Follows defaults")
        provider.contentView = NSView(frame: .zero)
        provider.isExpanded = false
        provider.layoutSubtreeIfNeeded()
        let header = provider.subviews.compactMap { $0 as? NSStackView }.first?.arrangedSubviews.first
        XCTAssertLessThanOrEqual(provider.fittingSize.height,
                                 (header?.fittingSize.height ?? 24) + provider.subviews.first!.fittingSize.height + 2 * SettingsRowView.verticalPadding + 8)
    }

    func testNotificationProviderAndParentDisabledTogetherDimResourceOnlyOnce() {
        let provider = NotificationProviderDisclosureRow(providerName: "Claude Relay")
        let resource = ResourceRuleRow(title: "Quota", kind: .quotaPercent, unit: nil)
        provider.contentView = resource
        provider.isExpanded = true
        provider.isOn = false
        provider.isEnabled = false
        var opacity = resource.slider?.alphaValue ?? 1
        var view: NSView? = resource
        while let current = view {
            opacity *= current.alphaValue
            view = current.superview
        }
        XCTAssertEqual(opacity, 0.42, accuracy: 0.001)
        XCTAssertEqual(resource.slider?.isEnabled, false)
        provider.isEnabled = true
        XCTAssertEqual(resource.slider?.isEnabled, false)
        provider.isOn = true
        XCTAssertEqual(resource.slider?.isEnabled, true)
    }

    func testGermanNotificationBalanceFieldsStayBesideTheirLabelsAt800And1000Points() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .german

        for windowWidth: CGFloat in [800, 1000] {
            let row = ResourceRuleRow(title: tr(.notificationBalance), kind: .balance, unit: "$")
            row.apply(first: 5, second: 0.5, detail: NSAttributedString(string: "Aktuell 2,81 USD"), canRestore: false)
            // Reserve the Dashboard sidebar and both document insets.
            let contentWidth = windowWidth - 220 - 2 * DashboardScrollablePageViewController.documentHorizontalInset
            let host = NSView(frame: NSRect(x: 0, y: 0, width: contentWidth, height: 120))
            row.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: host.topAnchor),
                row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: host.trailingAnchor)
            ])
            host.layoutSubtreeIfNeeded()
            SettingsRowView.flushPendingWrappingHeightCommits(in: host)
            host.layoutSubtreeIfNeeded()
            let fields = descendants(of: row, as: NSTextField.self).filter(\.isEditable)
            XCTAssertEqual(fields.count, 2)
            let first = try XCTUnwrap(fields.first)
            let second = try XCTUnwrap(fields.last)
            XCTAssertEqual(first.frame.width, second.frame.width, accuracy: 0.5)
            XCTAssertEqual(first.convert(first.bounds, to: row).minX, second.convert(second.bounds, to: row).minX, accuracy: 0.5)
            for (field, key) in zip(fields, ["notifications.component.firstTitle", "notifications.component.secondTitle"]) {
                let label = try XCTUnwrap(descendants(of: row, as: NSTextField.self).first { $0.stringValue == tr(key) })
                let editor = field.convert(field.bounds, to: row)
                let text = label.convert(label.bounds, to: row)
                XCTAssertTrue((text.minY...text.maxY).contains(editor.midY))
                XCTAssertLessThanOrEqual(text.maxX, editor.minX)
            }
            let accessory = try XCTUnwrap(row.heading.accessoryView)
            XCTAssertEqual(accessory.convert(accessory.bounds, to: row).maxX,
                           contentWidth - SettingsRowView.horizontalPadding, accuracy: 1)
            XCTAssertEqual(row.frame.width, contentWidth, accuracy: 1)
            let accessoryBounds = accessory.convert(accessory.bounds, to: row)
            XCTAssertGreaterThanOrEqual(accessoryBounds.minX, SettingsRowView.horizontalPadding - 1)
            XCTAssertFalse(accessoryBounds.intersects(row.heading.titleLabel.convert(row.heading.titleLabel.bounds, to: row)))
        }
    }

    func testNotificationSliderKeepsNativeHitGeometryAlignedAndPrefersYellowAtZero() throws {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        defer { slider.teardown() }
        slider.allowsZeroBoundaries = true
        slider.configuration = QuotaProgressColorConfiguration(
            enabledColors: [.red, .yellow, .green], redUpperBound: 10, orangeUpperBound: 25, yellowUpperBound: 30
        )
        slider.frame = NSRect(x: 0, y: 0, width: 420, height: 78)
        slider.layoutSubtreeIfNeeded()
        let controls = Dictionary(uniqueKeysWithValues: zip(slider.nativeSliderBoundaryColors, slider.nativeThumbSliders))
        let states = Dictionary(uniqueKeysWithValues: slider.debugThumbStates.map { ($0.color, $0) })
        XCTAssertEqual(controls[.red]?.minValue, 0)
        XCTAssertEqual(controls[.red]?.maxValue, 100)
        XCTAssertEqual(controls[.yellow]?.minValue, 0)
        XCTAssertEqual(controls[.yellow]?.maxValue, 100)
        XCTAssertEqual(states[.red]?.knobMidX ?? -1, slider.debugRenderedColorBoundaryCenters[.red] ?? -2, accuracy: 1)
        XCTAssertEqual(states[.yellow]?.knobMidX ?? -1, slider.debugRenderedColorBoundaryCenters[.yellow] ?? -2, accuracy: 1)

        slider.configuration = QuotaProgressColorConfiguration(
            enabledColors: [.red, .yellow, .green], redUpperBound: 40, orangeUpperBound: 25, yellowUpperBound: 50
        )
        slider.applyRawThumbValueForTesting(35, after: .yellow)
        XCTAssertEqual(slider.configuration.yellowUpperBound, 45, "yellow must stay at least five points above red")

        slider.configuration = QuotaProgressColorConfiguration(
            enabledColors: [.red, .yellow, .green], redUpperBound: 0, orangeUpperBound: 25, yellowUpperBound: 0
        )
        slider.layoutSubtreeIfNeeded()
        let yellow = try XCTUnwrap(zip(slider.nativeSliderBoundaryColors, slider.nativeThumbSliders).first { $0.0 == .yellow }?.1)
        let center = try XCTUnwrap(slider.debugRenderedColorBoundaryCenters[.yellow])
        XCTAssertTrue(slider.hitTest(NSPoint(x: center, y: slider.debugNativeTrackRect.midY)) === yellow)
    }

    func testNotificationModeToggleReconcilesColorThumbsAndKeepsMenuHaptics() {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        defer { slider.teardown() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 80), styleMask: .borderless, backing: .buffered, defer: false)
        slider.frame = NSRect(x: 0, y: 0, width: 420, height: 70)
        window.contentView?.addSubview(slider)
        XCTAssertEqual(slider.nativeSliderBoundaryColors, [.red, .orange, .yellow])
        slider.allowsZeroBoundaries = true
        XCTAssertEqual(slider.nativeSliderBoundaryColors, [.red, .yellow])

        slider.allowsZeroBoundaries = false
        slider.beginTrackingForTesting(.red)
        slider.applyRawThumbValueForTesting(15, after: .red)
        XCTAssertEqual(slider.debugLastAlignmentHapticValue, 15)
        slider.finishTrackingForTesting(.red)
    }

    func testNotificationQuotaSliderAllowsZeroAndKeepsKeyboardStepsAtFivePercent() throws {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        defer { slider.teardown() }
        slider.allowsZeroBoundaries = true
        slider.configuration = QuotaProgressColorConfiguration(
            enabledColors: [.red, .yellow, .green],
            redUpperBound: 0,
            orangeUpperBound: 25,
            yellowUpperBound: 0
        )
        slider.frame = NSRect(x: 0, y: 0, width: 420, height: 78)
        slider.layoutSubtreeIfNeeded()

        let byColor = Dictionary(uniqueKeysWithValues: slider.debugThumbStates.map { ($0.color, $0) })
        XCTAssertEqual(byColor[.red]?.value, 0)
        XCTAssertEqual(byColor[.yellow]?.value, 0)
        XCTAssertEqual(byColor[.red]?.maximumValue, 100)
        XCTAssertEqual(byColor[.yellow]?.minimumValue, 0)
        XCTAssertEqual(byColor[.yellow]?.maximumValue, 100)

        let yellowSlider = try XCTUnwrap(
            zip(slider.nativeSliderBoundaryColors, slider.nativeThumbSliders)
                .first(where: { $0.0 == .yellow })?.1
        )
        let event = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\u{F703}",
            charactersIgnoringModifiers: "\u{F703}",
            isARepeat: false,
            keyCode: 124
        ))
        yellowSlider.keyDown(with: event)
        XCTAssertEqual(slider.configuration.yellowUpperBound, 5)
        XCTAssertEqual(
            yellowSlider.accessibilityValueDescription() as? String,
            tr("notifications.component.reminderValue", arguments: ["5"])
        )
    }

    func testNotificationSliderPreservesSavedThresholdsBetweenDragSteps() {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.allowsZeroBoundaries = true
        slider.configuration = QuotaProgressColorConfiguration(
            enabledColors: [.red, .yellow, .green], redUpperBound: 17, orangeUpperBound: 0, yellowUpperBound: 18
        )
        XCTAssertEqual(slider.configuration.redUpperBound, 17)
        XCTAssertEqual(slider.configuration.yellowUpperBound, 18)
        slider.applyRawThumbValueForTesting(25, after: .yellow)
        XCTAssertEqual(slider.configuration.redUpperBound, 17)
        XCTAssertEqual(slider.configuration.yellowUpperBound, 25)
    }

    func testNotificationQuotaCurrentMarkerUsesSliderPositionAndDoesNotHitTest() {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        defer { slider.teardown() }
        slider.allowsZeroBoundaries = true
        slider.configuration = QuotaProgressColorConfiguration(
            enabledColors: [.red, .yellow, .green],
            redUpperBound: 40,
            orangeUpperBound: 25,
            yellowUpperBound: 50
        )
        slider.currentValueMarker = 40
        slider.frame = NSRect(x: 0, y: 0, width: 420, height: 78)
        slider.layoutSubtreeIfNeeded()

        XCTAssertEqual(slider.debugCurrentValueMarkerCenter, slider.debugRenderedColorBoundaryCenters[.red] ?? -1, accuracy: 1)
        XCTAssertFalse(slider.debugCurrentValueMarkerReceivesEvents)
        XCTAssertTrue(
            try XCTUnwrap(slider.nativeThumbSliders.first?.accessibilityValueDescription() as? String)
                .contains(tr("notifications.current_remaining_full", arguments: ["40%"]))
        )
        XCTAssertEqual(slider.intrinsicContentSize.height, 34 + slider.debugScaleRequiredHeight, accuracy: 1)
    }

    func testNotificationQuotaMarkerHoverAndKnobs() throws {
        let slider = QuotaColorThresholdSlider(configuration: .init(
            enabledColors: [.red, .yellow, .green], redUpperBound: 15,
            orangeUpperBound: 20, yellowUpperBound: 30
        ))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 160),
                              styleMask: .titled, backing: .buffered, defer: false)
        let root = try XCTUnwrap(window.contentView)
        slider.frame = NSRect(x: 20, y: 20, width: 380, height: 78)
        root.addSubview(slider)
        ApplicationWindowPresentation.presentInBackground(window)
        defer { slider.teardown(); window.orderOut(nil) }
        slider.layoutSubtreeIfNeeded()
        XCTAssertNil(slider.debugCurrentValueTrackingRect)

        slider.currentValueMarker = 88
        slider.layoutSubtreeIfNeeded()
        XCTAssertTrue(slider.debugCurrentValueMarkerDrawsAboveCoversAndBelowPassiveKnobs)
        let trackingRect = try XCTUnwrap(slider.debugCurrentValueTrackingRect)
        XCTAssertEqual(trackingRect.size, NSSize(width: 16, height: 18))
        let atRest = slider.debugCurrentValueTick.bodyLayer.bounds.height

        func move(to point: NSPoint) throws {
            slider.mouseMoved(with: try XCTUnwrap(NSEvent.mouseEvent(
                with: .mouseMoved, location: slider.convert(point, to: nil), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 0, clickCount: 0, pressure: 0
            )))
        }
        try move(to: NSPoint(x: trackingRect.midX, y: trackingRect.midY))
        XCTAssertGreaterThan(slider.debugCurrentValueTick.bodyLayer.bounds.height, atRest)
        RunLoop.main.run(until: Date().addingTimeInterval(PaceHoverTiming.tooltipDelay + 0.1))
        XCTAssertEqual(slider.debugCurrentValuePopoverText,
                       tr("notifications.current_remaining_hover", arguments: ["88%"]))
        slider.currentValueMarker = 91
        slider.layoutSubtreeIfNeeded()
        XCTAssertEqual(slider.debugCurrentValuePopoverText,
                       tr("notifications.current_remaining_hover", arguments: ["91%"]))
        try move(to: .zero)
        RunLoop.main.run(until: Date().addingTimeInterval(PaceHoverTiming.exitDebounce + 0.05))
        XCTAssertNil(slider.debugCurrentValuePopoverText)
        XCTAssertEqual(slider.debugCurrentValueTick.bodyLayer.bounds.height, atRest)

        for (color, value) in [(QuotaProgressColor.red, 15), (.yellow, 30)] {
            slider.currentValueMarker = value
            slider.layoutSubtreeIfNeeded()
            let marker = try XCTUnwrap(slider.debugCurrentValueTrackingRect)
            let local = NSPoint(x: marker.midX, y: marker.midY)
            try move(to: local)
            XCTAssertFalse(slider.debugCurrentValueTick.isHovered)
            XCTAssertNil(slider.debugCurrentValuePopoverText)
            let native = try XCTUnwrap(zip(slider.nativeSliderBoundaryColors, slider.nativeThumbSliders)
                .first { $0.0 == color }?.1)
            XCTAssertTrue(slider.hitTest(slider.convert(local, to: root)) === native)
            slider.beginTrackingForTesting(color)
            XCTAssertTrue(slider.debugCurrentValueMarkerExcludesActiveKnob)
            XCTAssertNil(slider.debugCurrentValuePopoverText)
            slider.finishTrackingForTesting(color)
            XCTAssertFalse(slider.debugCurrentValueMarkerExcludesActiveKnob)
        }
    }

    func testNotificationBalanceFieldsValidateAndStepInProviderCurrency() throws {
        let fields = BalanceThresholdFields(unit: "CNY")
        fields.apply(first: 7, second: 2, unit: "CNY")
        func textFields(in view: NSView) -> [NSTextField] {
            view.subviews.flatMap { ($0 as? NSTextField).map { [$0] } ?? textFields(in: $0) }
        }
        let labels = textFields(in: fields)
        let inputs = labels.filter(\.isEditable)
        XCTAssertEqual(inputs.map(\.stringValue), ["7.00", "2.00"])
        XCTAssertTrue(labels.contains { $0.stringValue == "¥" })

        let steppers = descendants(of: fields, as: NSStepper.self)
        XCTAssertEqual(steppers.count, 2)
        XCTAssertEqual(steppers.map(\.controlSize), [.regular, .regular])
        XCTAssertEqual(steppers.map(\.increment), [0.10, 0.10])
        XCTAssertEqual(steppers.map(\.doubleValue), [7, 2])
        XCTAssertTrue(descendants(of: fields, as: NSButton.self).isEmpty)

        var changes: [[Double]] = []
        fields.onChange = { changes.append([$0, $1]) }
        fields.enterForTesting("2", second: false)
        XCTAssertEqual(fields.errorForTesting, tr("notifications.component.firstMustExceedValue", arguments: ["¥2"]))
        fields.enterForTesting("7", second: true)
        XCTAssertEqual(fields.errorForTesting, tr("notifications.component.secondMustBeLowerValue", arguments: ["¥7"]))
        for invalid in ["not a number", "3.141", "-1", "NaN", "3e2"] {
            fields.enterForTesting(invalid, second: false)
            XCTAssertEqual(fields.errorForTesting, tr("notifications.component.invalidAmount"))
        }
        XCTAssertTrue(changes.isEmpty)
        fields.enterForTesting("2,15", second: true)
        fields.stepForTesting(second: true, up: true)
        fields.stepForTesting(second: false, up: false)
        XCTAssertEqual(changes, [[7, 2.15], [7, 2.25], [6.90, 2.25]])
        XCTAssertEqual(fields.errorForTesting, "")
        fields.apply(first: 2.30, second: 2.25, unit: "CNY")
        fields.stepForTesting(second: true, up: true)
        fields.stepForTesting(second: false, up: false)
        XCTAssertEqual(changes.count, 3)
        XCTAssertEqual(steppers.map(\.doubleValue), [2.30, 2.25])
        XCTAssertEqual(fields.errorForTesting, "")
        fields.enterForTesting("0", second: false)
        XCTAssertEqual(changes.last, [0, 0])
        XCTAssertFalse(steppers.last?.isEnabled ?? true)
        XCTAssertFalse(fields.isSecondEnabledForTesting)
        XCTAssertEqual(inputs.last?.stringValue, "")
        XCTAssertEqual(inputs.first?.stringValue, "")
        XCTAssertEqual(inputs.map(\.placeholderString), [tr("notifications.component.offPlaceholder"),
                                                            tr("notifications.component.offPlaceholder")])
        XCTAssertFalse(labels.contains { $0.stringValue == "¥" })
    }

    func testNotificationRowsExposeAccessibleActionsAndKeepSwitchIndependent() throws {
        let agent = NotificationAgentNavigationRow(agent: .claude, subtitle: "2 providers")
        XCTAssertEqual(agent.accessibilityRole(), .button)
        XCTAssertEqual(agent.accessibilityLabel(), "Claude, 2 providers")
        XCTAssertTrue(agent.canBecomeKeyView)
        var openCount = 0
        agent.onOpen = { openCount += 1 }
        let returnEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: "\r",
            charactersIgnoringModifiers: "\r",
            isARepeat: false,
            keyCode: 36
        ))
        agent.keyDown(with: returnEvent)
        XCTAssertEqual(openCount, 1)
        let spaceEvent = try XCTUnwrap(NSEvent.keyEvent(
            with: .keyDown,
            location: .zero,
            modifierFlags: [],
            timestamp: 0,
            windowNumber: 0,
            context: nil,
            characters: " ",
            charactersIgnoringModifiers: " ",
            isARepeat: false,
            keyCode: 49
        ))
        agent.keyDown(with: spaceEvent)
        XCTAssertEqual(openCount, 2)
        XCTAssertTrue(agent.accessibilityPerformPress())
        XCTAssertEqual(openCount, 3)
        XCTAssertEqual(agent.focusRingType, .default)

        let provider = NotificationProviderDisclosureRow(providerName: "OpenAI", subtitle: "Primary", tag: "In use")
        let disclosure = try XCTUnwrap(descendant(in: provider, as: NSButton.self))
        let toggle = try XCTUnwrap(descendant(in: provider, as: NSSwitch.self))
        provider.isOn = true
        var toggledExpansion = false
        provider.onToggleExpanded = { toggledExpansion = true }
        disclosure.performClick(nil)
        XCTAssertTrue(provider.isExpanded)
        XCTAssertTrue(toggledExpansion)
        let nestedBalances = BalanceThresholdFields(unit: "$")
        nestedBalances.apply(first: 0, second: 0, unit: "$")
        provider.contentView = nestedBalances
        provider.isOn = false
        XCTAssertFalse(nestedBalances.isSecondEnabledForTesting)
        XCTAssertEqual(provider.subviews.first?.alphaValue, 1, "the faded state belongs to the expanded content only")
        nestedBalances.apply(first: 5, second: 2, unit: "$")
        XCTAssertFalse(nestedBalances.isSecondEnabledForTesting)
        provider.isOn = true
        XCTAssertTrue(nestedBalances.isSecondEnabledForTesting)
        provider.isOn = false
        nestedBalances.apply(first: 0, second: 0, unit: "$")
        XCTAssertFalse(nestedBalances.isSecondEnabledForTesting)
        provider.isOn = true
        XCTAssertFalse(nestedBalances.isSecondEnabledForTesting)
        var switchState: Bool?
        provider.onSwitchChanged = { switchState = $0 }
        toggle.state = .on
        toggle.performClick(nil)
        XCTAssertEqual(switchState, false)
        XCTAssertTrue(provider.isExpanded)
        XCTAssertEqual(toggle.accessibilityLabel(), tr("notifications.component.providerReminder", arguments: ["OpenAI"]))

        // The page clears the status while an enabled provider is expanded,
        // and can still supply an Off subtitle when the switch is disabled.
        provider.subtitle = ""
        XCTAssertTrue(provider.subtitleIsHiddenForTesting)
        provider.subtitle = "Warning"
        provider.subtitleUsesWarningColor = true
        XCTAssertFalse(provider.subtitleIsHiddenForTesting)
    }

    func testProviderDisclosureHitTestingUsesParentCoordinatesAndPreservesContentHits() throws {
        let parent = NSView(frame: NSRect(x: 0, y: 0, width: 360, height: 200))
        let first = NotificationProviderDisclosureRow(providerName: "First")
        let second = NotificationProviderDisclosureRow(providerName: "Second")
        first.frame = NSRect(x: 0, y: 100, width: 360, height: 70)
        second.frame = NSRect(x: 0, y: 10, width: 360, height: 70)
        second.isExpanded = true
        let contentButton = NSButton(title: "Open", target: nil, action: nil)
        second.contentView = contentButton
        parent.addSubview(first)
        parent.addSubview(second)
        parent.layoutSubtreeIfNeeded()
        second.layoutSubtreeIfNeeded()

        XCTAssertNil(second.hitTest(NSPoint(x: 20, y: 110)), "a point in the sibling row must not be claimed")
        let contentPoint = contentButton.convert(NSPoint(x: contentButton.bounds.midX, y: contentButton.bounds.midY), to: parent)
        XCTAssertTrue(second.hitTest(contentPoint) === contentButton)
    }

    func testProviderContentClickCommitsBalanceWithoutCollapsing() throws {
        let provider = NotificationProviderDisclosureRow(providerName: "Claude Relay")
        let amounts = BalanceThresholdFields(unit: "USD")
        amounts.apply(first: 5, second: 0, unit: "USD")
        provider.contentView = amounts
        provider.isExpanded = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 450, height: 180),
                              styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = provider
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        let input = try XCTUnwrap(descendants(of: amounts, as: NSTextField.self).filter(\.isEditable).last)
        XCTAssertTrue(window.makeFirstResponder(input))
        let editor = try XCTUnwrap(input.currentEditor())
        editor.string = "0.10"
        var saved: [Double]?
        amounts.onChange = { saved = [$0, $1] }
        let point = amounts.convert(NSPoint(x: amounts.bounds.midX, y: amounts.bounds.midY), to: nil)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))

        // A descendant without its own mouse handler forwards the event here.
        provider.mouseDown(with: event)

        XCTAssertTrue(provider.isExpanded)
        XCTAssertNil(input.currentEditor())
        XCTAssertEqual(saved, [5, 0.10])
    }

    func testNotificationPermissionBannerCallsItsAction() throws {
        let banner = NotificationPermissionBanner(frame: NSRect(x: 0, y: 0, width: 460, height: 70))
        let button = try XCTUnwrap(descendant(in: banner, as: NSButton.self))
        XCTAssertEqual(button.title, tr("notifications.component.openSettings"))
        var opened = false
        banner.onAction = { opened = true }
        button.performClick(nil)
        XCTAssertTrue(opened)
    }

    func testNotificationComponentsRenderTogetherForReviewScreenshot() throws {
        let canvas = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 470))
        canvas.wantsLayer = true
        canvas.layer?.backgroundColor = NSColor.windowBackgroundColor.cgColor
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.allowsZeroBoundaries = true
        slider.currentValueMarker = 42
        slider.frame = NSRect(x: 24, y: 390, width: 512, height: 78)
        let balances = BalanceThresholdFields(unit: "USD")
        balances.apply(first: 5, second: 2, unit: "USD")
        balances.frame = NSRect(x: 24, y: 300, width: 512, height: 82)
        let agent = NotificationAgentNavigationRow(agent: .claude, subtitle: "2 providers")
        agent.frame = NSRect(x: 24, y: 246, width: 512, height: 48)
        let provider = NotificationProviderDisclosureRow(providerName: "Anthropic", subtitle: "Claude Pro", tag: "In use")
        provider.isExpanded = true
        provider.contentView = NSTextField(labelWithString: "Quota thresholds appear here")
        provider.frame = NSRect(x: 24, y: 170, width: 512, height: 68)
        let banner = NotificationPermissionBanner(frame: NSRect(x: 24, y: 78, width: 512, height: 78))
        for component in [slider, balances, agent, provider, banner] as [NSView] {
            canvas.addSubview(component)
        }
        let window = NSWindow(
            contentRect: canvas.bounds,
            styleMask: .borderless,
            backing: .buffered,
            defer: false
        )
        window.contentView = canvas
        canvas.layoutSubtreeIfNeeded()
        canvas.displayIfNeeded()
        let bitmap = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: bitmap)
        let imageData = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        try imageData.write(to: URL(fileURLWithPath: "/tmp/BalanceBar-Issue761-components.png"), options: .atomic)
        slider.teardown()
    }

    func testStandardSwitchBindsTitleUIElementAndUsesDetailAsHelp() {
        let control = NSSwitch()
        let row = SettingsRowView(
            title: "Silent Launch",
            detail: "Start in the background without opening the dashboard.",
            accessoryView: control
        )

        XCTAssertIdentical(control.accessibilityTitleUIElement() as AnyObject?, row.titleLabel)
        XCTAssertFalse(row.titleLabel.isAccessibilityElement())
        XCTAssertEqual(
            control.accessibilityHelp(),
            "Start in the background without opening the dashboard."
        )
        XCTAssertFalse(row.detailLabel.isAccessibilityElement())
        XCTAssertFalse(row.isAccessibilityElement())
    }

    func testSemanticSubtitleHelpUsesSourceTextWithoutLayoutBreaks() throws {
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
        let control = NSSwitch()
        let row = SettingsRowView(
            title: "Icon Offset",
            detail: text,
            detailLabel: subtitle,
            accessoryView: control
        )

        XCTAssertIdentical(row.detailLabel, subtitle)
        XCTAssertEqual(control.accessibilityHelp(), text)
        XCTAssertEqual(
            (subtitle as? SettingsSemanticSubtitleLabel)?.sourceAccessibilityText,
            text
        )
    }

    func testCompactNumericFieldBindsOnInnerFieldNotStack() {
        let accessory = DashboardSettingsComponents.makeNumericTextField(
            value: "10.00",
            placeholder: "0.01",
            capacityTemplate: DashboardSettingsComponents.amountCapacityTemplate
        )
        let row = SettingsRowView(
            title: "Low Balance Display Threshold",
            detail: "Keep the progress bar red below this amount.",
            accessoryView: accessory
        )

        XCTAssertIdentical(
            DashboardSettingsAccessibility.primaryStandardControl(in: accessory),
            accessory.field
        )
        XCTAssertIdentical(
            accessory.field.accessibilityTitleUIElement() as AnyObject?,
            row.titleLabel
        )
        XCTAssertNil(accessory.accessibilityTitleUIElement())
        XCTAssertFalse(row.titleLabel.isAccessibilityElement())
        XCTAssertEqual(
            accessory.field.accessibilityHelp(),
            "Keep the progress bar red below this amount."
        )
    }

    func testExplicitCheckboxLabelIsNotReplacedByRowTitle() {
        let checkbox = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        checkbox.setAccessibilityLabel("Green")
        let row = SettingsRowView(
            title: "Displayed Colors",
            accessoryView: checkbox
        )

        XCTAssertNil(DashboardSettingsAccessibility.primaryStandardControl(in: checkbox))
        XCTAssertEqual(checkbox.accessibilityLabel(), "Green")
        XCTAssertNil(checkbox.accessibilityTitleUIElement())
        XCTAssertEqual(row.titleLabel.stringValue, "Displayed Colors")
    }

    func testMultiButtonColorStackDoesNotBindRowTitleToAnyCheckbox() {
        let green = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        green.setAccessibilityLabel("Green")
        let red = NSButton(checkboxWithTitle: "", target: nil, action: nil)
        red.setAccessibilityLabel("Red")
        let greenSwatch = NSImageView()
        greenSwatch.setAccessibilityElement(false)
        let redSwatch = NSImageView()
        redSwatch.setAccessibilityElement(false)
        let stack = NSStackView(views: [
            NSStackView(views: [green, greenSwatch]),
            NSStackView(views: [red, redSwatch])
        ])
        let row = SettingsRowView(
            title: "Displayed Colors",
            accessoryView: stack
        )

        XCTAssertNil(DashboardSettingsAccessibility.primaryStandardControl(in: stack))
        XCTAssertEqual(green.accessibilityLabel(), "Green")
        XCTAssertEqual(red.accessibilityLabel(), "Red")
        XCTAssertNil(green.accessibilityTitleUIElement())
        XCTAssertNil(red.accessibilityTitleUIElement())
        XCTAssertEqual(row.titleLabel.stringValue, "Displayed Colors")
        XCTAssertEqual(greenSwatch.isAccessibilityElement(), false)
        XCTAssertEqual(redSwatch.isAccessibilityElement(), false)
    }

    func testPopUpButtonBindsTitleEvenWhenSelectedItemIsDefaultLabel() {
        let popup = DashboardSettingsComponents.makePopUpButton(
            items: [
                DashboardSettingsComponents.PopUpItem(title: "English"),
                DashboardSettingsComponents.PopUpItem(title: "Deutsch")
            ],
            selectedIndex: 0,
            target: nil,
            action: nil
        )
        let row = SettingsRowView(
            title: "Language",
            accessoryView: popup
        )

        XCTAssertEqual(popup.titleOfSelectedItem, "English")
        XCTAssertIdentical(popup.accessibilityTitleUIElement() as AnyObject?, row.titleLabel)
        XCTAssertFalse(row.titleLabel.isAccessibilityElement())
    }

    func testRowWithoutAccessoryKeepsTitleAndDetailReadable() {
        let row = SettingsRowView(
            title: "No Results",
            detail: "Try a different search."
        )

        XCTAssertNil(DashboardSettingsAccessibility.primaryStandardControl(in: nil))
        XCTAssertEqual(row.titleLabel.stringValue, "No Results")
        XCTAssertEqual(row.detailLabel.stringValue, "Try a different search.")
        XCTAssertNil(row.titleLabel.accessibilityTitleUIElement())
    }

    func testQuotaSliderDecorationsStayNonElementsAndInteractiveSlidersKeepRole() {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        defer { slider.teardown() }
        slider.frame = NSRect(x: 0, y: 0, width: 420, height: 50)
        slider.layoutSubtreeIfNeeded()

        XCTAssertNil(DashboardSettingsAccessibility.primaryStandardControl(in: slider))
        let sliders = descendants(of: slider, as: NSSlider.self)
        XCTAssertFalse(sliders.isEmpty)
        let interactive = sliders.filter { $0.isAccessibilityElement() }
        XCTAssertFalse(interactive.isEmpty)
        for item in interactive {
            XCTAssertEqual(item.accessibilityRole(), .slider)
        }
        let decorative = sliders.filter { !$0.isAccessibilityElement() }
        XCTAssertFalse(decorative.isEmpty)
    }

    func testMenuColorSwatchesAreNotAccessibilityElements() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-445-dashboard-accessibility.db")
            )
        )
        defer { appDelegate.dashboardCompositionForTesting.teardownForTesting() }
        let composition = appDelegate.dashboardCompositionForTesting
        let window = try XCTUnwrap(composition.makeWindowForTesting(showing: .menu))
        window.layoutIfNeeded()
        window.displayIfNeeded()
        let page = try XCTUnwrap(composition.pageContainerForTesting.currentPage?.view)

        let green = try XCTUnwrap(
            descendant(in: page, as: NSButton.self) {
                $0.identifier?.rawValue == "quotaProgressColor.green"
            }
        )
        XCTAssertEqual(green.accessibilityLabel(), tr(.keyDashboardMenuPageColorGreen))
        XCTAssertNil(green.accessibilityTitleUIElement())
        let itemStack = try XCTUnwrap(green.superview as? NSStackView)
        let swatch = try XCTUnwrap(itemStack.arrangedSubviews.compactMap { $0 as? NSImageView }.first)
        XCTAssertEqual(swatch.isAccessibilityElement(), false)
    }

    func testRebuildRebindsTitleUIElementToNewTitleLabelInstance() throws {
        let appDelegate = AppDelegate(
            repository: CCSwitchRepository(
                databaseURL: URL(fileURLWithPath: "/nonexistent/issue-445-rebuild-ax.db")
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
        XCTAssertNotNil(originalTitle)
        XCTAssertIdentical(
            originalTitle,
            SettingsRowView.enclosing(originalSwitch)?.titleLabel
        )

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
        XCTAssertFalse(restoredSwitch === originalSwitch)
        let restoredTitle = restoredSwitch.accessibilityTitleUIElement() as AnyObject?
        XCTAssertIdentical(
            restoredTitle,
            SettingsRowView.enclosing(restoredSwitch)?.titleLabel
        )
        XCTAssertFalse(restoredTitle === originalTitle)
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

    private func descendants<T: NSView>(of view: NSView, as type: T.Type) -> [T] {
        var matches: [T] = []
        if let match = view as? T {
            matches.append(match)
        }
        for child in view.subviews {
            matches.append(contentsOf: descendants(of: child, as: type))
        }
        return matches
    }
}
