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
        XCTAssertEqual(toggle.controlSize, .mini)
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

    func testNotificationResourceTypographyAndRestoreKeepTheSameHeight() throws {
        for kind in [BalanceNotificationResourceKind.quotaPercent, .balance] {
            let row = ResourceRuleRow(title: "Quota", kind: kind, unit: nil)
            row.apply(first: 20, second: 0, detail: "Current 42%", canRestore: false)
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 512, height: 180))
            host.addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                row.topAnchor.constraint(equalTo: host.topAnchor)
            ])
            host.layoutSubtreeIfNeeded()
            XCTAssertEqual(row.heading.titleLabel.font?.pointSize, 14)
            let current = try XCTUnwrap(row.heading.titleAccessory as? NSTextField)
            XCTAssertEqual(current.font?.pointSize, 12)
            XCTAssertTrue(row.restoreButton.isHidden)
            let height = row.heading.frame.height
            XCTAssertGreaterThan(height, 0)
            for available in [true, false] {
                row.setRestoreAvailable(available)
                host.layoutSubtreeIfNeeded()
                XCTAssertEqual(row.restoreButton.isHidden, !available)
                XCTAssertEqual(row.heading.frame.height, height, accuracy: 0.5)
            }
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
        var opacity = resource.quotaSliders?.firstSlider.alphaValue ?? 1
        var view: NSView? = resource
        while let current = view {
            opacity *= current.alphaValue
            view = current.superview
        }
        XCTAssertEqual(opacity, 1, accuracy: 0.001)
        XCTAssertEqual(resource.quotaSliders?.firstSlider.isEnabled, false)
        XCTAssertEqual(resource.heading.titleLabel.textColor, .disabledControlTextColor)
        provider.isEnabled = true
        XCTAssertEqual(provider.alphaValue, 1)
        XCTAssertEqual(descendant(in: provider, as: NSSwitch.self)?.isEnabled, true)
        XCTAssertEqual(descendants(of: provider, as: NSTextField.self).first { $0.stringValue == "Claude Relay" }?.textColor, .labelColor)
        XCTAssertEqual(resource.quotaSliders?.firstSlider.isEnabled, false)
        provider.isOn = true
        XCTAssertEqual(resource.quotaSliders?.firstSlider.isEnabled, true)
    }

    func testGermanNotificationBalanceFieldsStayBesideTheirLabelsAt800And1000Points() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        AppLanguage.selected = .german

        for windowWidth: CGFloat in [800, 1000] {
            let row = ResourceRuleRow(title: tr(.notificationBalance), kind: .balance, unit: "$")
            row.apply(first: 5, second: 0.5, detail: "Aktuell 2,81 USD", canRestore: false)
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
            for (field, key) in zip(fields, ["notifications.component.alert", "notifications.component.secondAlert"]) {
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

    func testMenuColorThumbsKeepAlignmentHaptics() {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        defer { slider.teardown() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 80), styleMask: .borderless, backing: .buffered, defer: false)
        slider.frame = NSRect(x: 0, y: 0, width: 420, height: 70)
        window.contentView?.addSubview(slider)
        XCTAssertEqual(slider.nativeSliderBoundaryColors, [.red, .orange, .yellow])
        slider.beginTrackingForTesting(.red)
        slider.applyRawThumbValueForTesting(15, after: .red)
        XCTAssertEqual(slider.debugLastAlignmentHapticValue, 15)
        slider.finishTrackingForTesting(.red)
    }

    func testNativeQuotaSlidersPreserveSavedIntegersAndClampOnlyTheMovingSlider() throws {
        let row = ResourceRuleRow(title: "5h", kind: .quotaPercent, unit: nil)
        var changes: [[Double]] = []
        row.onChange = { changes.append([$0, $1]) }
        row.apply(first: 18, second: 17, detail: "42%", canRestore: true)
        let sliders = descendants(of: row, as: NSSlider.self).sorted { $0.tag < $1.tag }
        let hint = try XCTUnwrap(row.heading.titleAccessory as? NSTextField)
        XCTAssertEqual(sliders.map(\.integerValue), [18, 17])
        XCTAssertTrue(sliders.allSatisfy { !$0.allowsTickMarkValuesOnly && $0.numberOfTickMarks == 21 && $0.altIncrementValue == 5 })
        XCTAssertEqual(sliders.map { $0.accessibilityLabel() }, ["5h, " + tr(.notificationAlert), "5h, " + tr(.notificationAlertAgain)])
        func drag(_ index: Int, _ value: Double) {
            sliders[index].doubleValue = value
            XCTAssertTrue(sliders[index].sendAction(sliders[index].action, to: sliders[index].target))
        }
        drag(0, 0)
        drag(1, 100)
        XCTAssertEqual(sliders.map(\.integerValue), [18, 17])
        XCTAssertTrue(changes.isEmpty)
        row.apply(first: 20, second: 5, canRestore: false)
        drag(0, 0)
        XCTAssertEqual(changes, [[10, 5]])
        XCTAssertEqual(hint.stringValue, tr("notifications.component.firstMustExceedPercent", arguments: ["5%"]))
        drag(0, 19.2)
        drag(1, 100)
        XCTAssertEqual(changes.last, [20, 15])
        XCTAssertEqual(hint.stringValue, tr("notifications.component.secondMustBeLowerPercent", arguments: ["20%"]))
        XCTAssertTrue(sliders[1].accessibilityPerformIncrement())
        XCTAssertEqual(changes.count, 3)
        XCTAssertTrue(sliders[1].accessibilityPerformDecrement())
        XCTAssertEqual(changes.last, [20, 10])
        let left = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
            windowNumber: 0, context: nil, characters: "\u{f702}", charactersIgnoringModifiers: "\u{f702}", isARepeat: false, keyCode: 123))
        sliders[0].keyDown(with: left)
        sliders[0].keyDown(with: left)
        XCTAssertEqual(changes.last, [15, 10])
        drag(1, 0)
        drag(0, 0)
        XCTAssertEqual(changes.last, [0, 0])
        XCTAssertFalse(sliders[1].isEnabled)
        XCTAssertFalse(sliders[1].accessibilityPerformIncrement())
        XCTAssertEqual(sliders[0].accessibilityValueDescription(), tr("notifications.component.offPlaceholder"))
    }

    func testNotificationBalanceDraftSurvivesRefreshUntilEscapeAndStepsRespectBounds() throws {
        let row = ResourceRuleRow(title: "Balance", kind: .balance, unit: "USD")
        row.apply(first: 0.10, second: 0.05, canRestore: true)
        let fields = try XCTUnwrap(row.balanceFields)
        let first = fields.firstField
        var changes: [[Double]] = []
        row.onChange = { changes.append([$0, $1]) }
        fields.stepForTesting(second: false, up: false)
        XCTAssertTrue(changes.isEmpty)
        XCTAssertEqual(first.stringValue, "0.10")
        XCTAssertTrue(fields.isSecondEnabledForTesting)
        XCTAssertEqual((row.heading.titleAccessory as? NSTextField)?.stringValue,
                       tr("notifications.component.firstMustExceedValue", arguments: ["$0.05"]))
        first.stringValue = "oops"
        fields.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: first))
        XCTAssertEqual(fields.errorForTesting, "")
        fields.enterForTesting("oops", second: false)
        XCTAssertFalse(fields.errorForTesting.isEmpty)
        fields.apply(first: 0.10, second: 0.05, unit: "USD")
        XCTAssertEqual(first.stringValue, "oops")
        XCTAssertTrue(changes.isEmpty)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 490, height: 160), styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = row
        defer { window.orderOut(nil) }
        XCTAssertTrue(window.makeFirstResponder(first))
        let editor = try XCTUnwrap(first.currentEditor() as? NSTextView)
        XCTAssertTrue(fields.control(first, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertEqual(editor.string, "0.10")
        XCTAssertEqual(fields.errorForTesting, "")
        editor.string = "2,20"
        XCTAssertTrue(fields.control(first, textView: editor, doCommandBy: #selector(NSResponder.moveUpAndModifySelection(_:))))
        XCTAssertEqual(changes, [[2.20, 0.05], [3.20, 0.05]])
        XCTAssertTrue(fields.control(first, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(changes.last, [3.10, 0.05])
        XCTAssertEqual(editor.string, "3.10")
    }

    func testInvalidAmountIsDiscardedWhenProviderClosesOrIsDisabled() {
        let provider = NotificationProviderDisclosureRow(providerName: "Relay")
        let fields = BalanceThresholdFields(unit: "USD")
        fields.apply(first: 5, second: 2, unit: "USD")
        provider.contentView = fields
        provider.isExpanded = true
        fields.enterForTesting("invalid", second: false)
        provider.isExpanded = false
        XCTAssertEqual(fields.firstField.stringValue, "5.00")
        XCTAssertEqual(fields.errorForTesting, "")
        provider.isExpanded = true
        fields.enterForTesting("1", second: false)
        provider.isOn = false
        XCTAssertEqual(fields.firstField.stringValue, "5.00")
        XCTAssertEqual(fields.errorForTesting, "")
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
        fields.discardDrafts()
        XCTAssertTrue(steppers.allSatisfy(\.autorepeat))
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

    func testProviderSummaryTogglesOnReleaseInsideHeaderOnly() throws {
        let row = NotificationProviderDisclosureRow(providerName: "Provider", subtitle: "Summary")
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 80), styleMask: .titled, backing: .buffered, defer: false)
        defer { window.orderOut(nil) }
        window.contentView = row
        window.layoutIfNeeded()
        let summary = try XCTUnwrap(descendants(of: row, as: NSTextField.self).first { $0.stringValue == "Summary" })
        let point = summary.convert(NSPoint(x: summary.bounds.midX, y: summary.bounds.midY), to: nil)
        let parent = try XCTUnwrap(row.superview)
        XCTAssertTrue(row.hitTest(parent.convert(point, from: nil)) === row)
        func mouse(_ type: NSEvent.EventType, _ location: NSPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: location, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        row.mouseDown(with: try mouse(.leftMouseDown, point))
        XCTAssertFalse(row.isExpanded)
        row.mouseUp(with: try mouse(.leftMouseUp, NSPoint(x: -10, y: -10)))
        XCTAssertFalse(row.isExpanded)
        row.mouseDown(with: try mouse(.leftMouseDown, point))
        row.mouseUp(with: try mouse(.leftMouseUp, point))
        XCTAssertTrue(row.isExpanded)
        row.subtitleUsesWarningColor = true
        let warning = try XCTUnwrap(descendants(of: row, as: NSImageView.self).first { $0.contentTintColor == .systemOrange })
        XCTAssertFalse(warning.isHiddenOrHasHiddenAncestor)
    }

    func testQuotaReadoutsAndBoundaryHintsStayAlignedInNarrowWindows() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        for language in [AppLanguage.simplifiedChinese, .english, .german] {
            AppLanguage.selected = language
            let row = ResourceRuleRow(title: tr(.notificationFiveHour), kind: .quotaPercent, unit: nil)
            let current = tr("notifications.current_remaining_full", arguments: ["88%"])
            row.apply(first: 20, second: 5, detail: current, canRestore: false)
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 489, height: 250))
            host.addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                row.topAnchor.constraint(equalTo: host.topAnchor)
            ])
            let sliders = descendants(of: row, as: NSSlider.self).sorted { $0.tag < $1.tag }
            let hint = try XCTUnwrap(row.heading.titleAccessory as? NSTextField)
            func settle() {
                for _ in 0..<3 {
                    host.layoutSubtreeIfNeeded()
                    SettingsRowView.flushPendingWrappingHeightCommits(in: host)
                }
            }
            settle()
            let height = row.heading.frame.height
            let first = sliders[0].convert(sliders[0].bounds, to: row)
            row.setRestoreAvailable(true)
            for index in [0, 1] {
                sliders[index].doubleValue = index == 0 ? 0 : 100
                XCTAssertTrue(sliders[index].sendAction(sliders[index].action, to: sliders[index].target))
                settle()
                let title = row.heading.titleLabel
                let text = hint.convert(hint.bounds, to: row)
                let button = row.restoreButton.convert(row.restoreButton.bounds, to: row)
                XCTAssertLessThanOrEqual(title.convert(title.bounds, to: row).maxX, text.minX)
                XCTAssertLessThanOrEqual(text.maxX, button.minX)
                XCTAssertEqual(row.heading.frame.height, height, accuracy: 1, "\(language)")
                for slider in sliders {
                    let frame = slider.convert(slider.bounds, to: row)
                    XCTAssertEqual(frame.minX, first.minX, accuracy: 0.5)
                    XCTAssertEqual(frame.width, first.width, accuracy: 0.5)
                }
            }
        }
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
        let slider = QuotaThresholdSliders(title: "Quota")
        slider.apply(first: 20, second: 5)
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
