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

    func testNotificationProviderNoteTellsApartProvidersWithTheSameName() throws {
        for (note, tag) in [("GPT", nil), ("Grok", "In use"), (String(repeating: "A very long note ", count: 12), "In use")] as [(String, String?)] {
            let row = NotificationProviderDisclosureRow(providerName: "tokenshop", note: note, tag: tag)
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 400, height: 120))
            row.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: host.topAnchor),
                row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: host.trailingAnchor)
            ])
            for _ in 0..<3 { host.layoutSubtreeIfNeeded() }
            let tags = descendants(of: row, as: SourceAudienceTagView.self)
            XCTAssertEqual(tags.map(\.text), [note, tag].compactMap { $0 })
            let toggle = try XCTUnwrap(descendant(in: row, as: NSSwitch.self))
            let title = try XCTUnwrap(descendants(of: row, as: NSTextField.self).first { $0.stringValue == "tokenshop" })
            let edges = [title.convert(title.bounds, to: row).maxX] + tags.flatMap { tag -> [CGFloat] in
                let frame = tag.convert(tag.bounds, to: row)
                return [frame.minX, frame.maxX]
            } + [toggle.convert(toggle.bounds, to: row).minX]
            XCTAssertEqual(edges, edges.sorted())
            XCTAssertLessThan(title.frame.height, 24, "a long note must not squeeze the name")
            XCTAssertEqual(tags[0].toolTip != nil, note.count > 20)
            XCTAssertTrue(toggle.accessibilityLabel()?.contains(note) == true)
        }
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

    func testProviderMessageKeepsItsDistanceAndLinesUpWithTheSummaryText() throws {
        let provider = NotificationProviderDisclosureRow(providerName: "Relay", subtitle: "HTTP 401")
        let stack = NSStackView(views: [NotificationProviderMessages(showsWaiting: true)])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.arrangedSubviews[0].widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        provider.contentView = stack
        provider.isExpanded = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 160), styleMask: .titled, backing: .buffered, defer: false)
        let host = try XCTUnwrap(window.contentView)
        provider.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(provider)
        NSLayoutConstraint.activate([
            provider.topAnchor.constraint(equalTo: host.topAnchor),
            provider.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            provider.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        defer { window.orderOut(nil) }
        let labels = descendants(of: provider, as: NSTextField.self)
        let summary = try XCTUnwrap(labels.first { $0.stringValue == "HTTP 401" })
        let message = try XCTUnwrap(labels.first { $0.stringValue == tr("notifications.no_resource_data") })
        for warns in [false, true, false] {
            provider.subtitleUsesWarningColor = warns
            window.layoutIfNeeded()
            let above = summary.convert(summary.bounds, to: nil), below = message.convert(message.bounds, to: nil)
            XCTAssertEqual(above.minX, below.minX, accuracy: 0.5, "warning: \(warns)")
            XCTAssertEqual(above.minY - below.maxY, 10, accuracy: 1, "warning: \(warns)")
        }
    }

    func testHeaderAccessoryAppearsOnlyWhileExpandedAndNeverMovesTheHeader() throws {
        let provider = NotificationProviderDisclosureRow(providerName: "Relay", subtitle: "API balance $1.49")
        let row = ResourceRuleRow(title: "API balance", kind: .balance, unit: "USD")
        row.apply(first: 7, second: 2, canRestore: true)
        row.removeHeading()
        provider.contentView = row
        provider.headerAccessory = row.restoreButton
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 200), styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = provider
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        let header = try XCTUnwrap(descendant(in: provider, as: NSSwitch.self)?.superview)
        let size = header.frame.size
        XCTAssertTrue(row.restoreButton.isHiddenOrHasHiddenAncestor)
        provider.isExpanded = true
        window.layoutIfNeeded()
        XCTAssertEqual(header.frame.size, size)
        XCTAssertNil(row.heading.superview)
        XCTAssertFalse(row.restoreButton.isHiddenOrHasHiddenAncestor)
        let button = row.restoreButton
        let point = button.convert(NSPoint(x: button.bounds.midX, y: button.bounds.midY), to: nil)
        XCTAssertTrue(provider.hitTest(try XCTUnwrap(provider.superview).convert(point, from: nil)) === button)
        row.setRestoreAvailable(false)
        window.layoutIfNeeded()
        XCTAssertEqual(header.frame.size, size)
        XCTAssertTrue(button.isHiddenOrHasHiddenAncestor)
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
            for field in [first, second] {
                XCTAssertEqual(field.convert(field.alignmentRect(forFrame: field.bounds), to: row).maxX,
                               contentWidth - SettingsRowView.horizontalPadding, accuracy: 0.5)
            }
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

    func testMenuColorThumbsCommitTrackedValue() {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        defer { slider.teardown() }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 420, height: 80), styleMask: .borderless, backing: .buffered, defer: false)
        slider.frame = NSRect(x: 0, y: 0, width: 420, height: 70)
        window.contentView?.addSubview(slider)
        XCTAssertEqual(slider.nativeSliderBoundaryColors, [.red, .orange, .yellow])
        slider.beginTrackingForTesting(.red)
        slider.applyRawThumbValueForTesting(15, after: .red)
        XCTAssertEqual(slider.configuration.redUpperBound, 15)
        slider.finishTrackingForTesting(.red)
    }

    func testChosenStopIsSavedEvenWhereTheKnobAlreadySat() throws {
        let row = ResourceRuleRow(title: "5h", kind: .quotaPercent, unit: nil)
        var changes: [[Double]] = []
        row.onChange = { changes.append([$0, $1]) }
        let first = try XCTUnwrap(row.quotaSliders?.firstSlider)
        for (saved, chosen) in [((1.0, 0.0), 0.0), ((18, 3), 20)] {
            changes = []
            row.apply(first: saved.0, second: saved.1, canRestore: true)
            for _ in 0..<2 {
                first.doubleValue = chosen
                XCTAssertTrue(first.sendAction(first.action, to: first.target))
            }
            XCTAssertEqual(changes, [[chosen, saved.1]], "saved once, and the other line stays")
        }
    }

    func testReminderTrackKeepsSavedLinesAndMovesOnlyTheDraggedOne() throws {
        let row = ResourceRuleRow(title: "5h", kind: .quotaPercent, unit: nil)
        var changes: [[Double]] = []
        row.onChange = { changes.append([$0, $1]) }
        let sliders = try XCTUnwrap(row.quotaSliders)
        let first = sliders.firstSlider, second = sliders.secondSlider
        func drag(_ slider: NSSlider, _ value: Double) {
            slider.doubleValue = value
            XCTAssertTrue(slider.sendAction(slider.action, to: slider.target))
        }
        func captions() -> [String] {
            [sliders.captions.text(for: .orange), sliders.captions.text(for: .red)]
        }
        func expectedCaptions(_ first: String, _ second: String) -> [String] {
            ["\(tr(.notificationAlert)) \(first)", "\(tr(.notificationAlertAgain)) \(second)"]
        }
        let off = tr("notifications.component.offPlaceholder")

        // Older versions could save values between two stops.
        row.apply(first: 18, second: 17, detail: "42%", canRestore: true)
        XCTAssertEqual(captions(), expectedCaptions("18%", "17%"))
        XCTAssertTrue(changes.isEmpty)
        drag(first, 40)
        XCTAssertEqual(changes, [[40, 17]], "the untouched line keeps its saved value")

        row.apply(first: 20, second: 5, canRestore: false)
        XCTAssertEqual([first, second].map { $0.accessibilityLabel() },
                       ["5h, " + tr(.notificationAlert), "5h, " + tr(.notificationAlertAgain)])
        drag(first, 0)
        XCTAssertEqual(changes.last, [10, 5], "lines cannot cross")
        drag(second, 100)
        XCTAssertEqual(changes.last, [10, 5])
        drag(first, 100)
        XCTAssertEqual(changes.last, [100, 5])
        drag(second, 0)
        XCTAssertEqual(captions(), ["\(tr(.notificationAlert)) 100%", tr("notifications.component.secondOff")])
        drag(first, 0)
        XCTAssertEqual(changes.last, [0, 0])
        XCTAssertEqual(captions(), [off, ""], "there is no second reminder without a first one")
        XCTAssertEqual(first.accessibilityValueDescription(), off)
        let count = changes.count
        drag(second, 50)
        XCTAssertEqual(changes.count, count, "there is no second reminder without a first one")
        XCTAssertEqual(second.doubleValue, 0)
    }

    func testReminderCaptionsSitAboveTheirKnobsWithoutTouchingInAnyLanguage() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        for language in AppLanguage.allCases {
            AppLanguage.selected = language
            let sliders = QuotaThresholdSliders(title: "Quota")
            sliders.translatesAutoresizingMaskIntoConstraints = false
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 380, height: 90), styleMask: .borderless, backing: .buffered, defer: false)
            let host = try XCTUnwrap(window.contentView)
            host.addSubview(sliders)
            NSLayoutConstraint.activate([
                sliders.topAnchor.constraint(equalTo: host.topAnchor),
                sliders.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                sliders.trailingAnchor.constraint(equalTo: host.trailingAnchor)
            ])
            let captions = sliders.captions
            for (first, second) in [(20, 5), (10, 5), (5, 5), (5, 0), (55, 50), (100, 95), (100, 100), (100, 0)] {
                sliders.apply(first: Double(first), second: Double(second))
                window.layoutIfNeeded()
                let message = "\(language) \(first)/\(second)"
                let left = try XCTUnwrap(captions.captionFrame(for: .red), message)
                let right = try XCTUnwrap(captions.captionFrame(for: .orange), message)
                XCTAssertGreaterThanOrEqual(left.minX, 0, message)
                XCTAssertGreaterThanOrEqual(right.minX - left.maxX, 11, message)
                XCTAssertLessThanOrEqual(right.maxX, captions.bounds.maxX, message)
                for color in [QuotaProgressColor.red, .orange] {
                    let label = try XCTUnwrap(descendants(of: captions, as: NSTextField.self)
                        .first { $0.stringValue == captions.text(for: color) })
                    XCTAssertGreaterThanOrEqual(label.frame.width, try XCTUnwrap(label.cell).cellSize.width, "\(message) is cut off")
                }
            }
            sliders.apply(first: 0, second: 0)
            window.layoutIfNeeded()
            XCTAssertNil(captions.captionFrame(for: .red))
            XCTAssertNotNil(captions.captionFrame(for: .orange))
            // AppKit glides the knobs to new values and the captions go with them.
            guard language == .simplifiedChinese else { continue }
            sliders.apply(first: 80, second: 40)
            func distance(_ slider: NSSlider, _ color: QuotaProgressColor) -> CGFloat {
                guard let cell = slider.cell as? NSSliderCell, let caption = captions.captionFrame(for: color) else { return .infinity }
                let knob = cell.knobRect(flipped: slider.isFlipped)
                return abs(slider.convert(NSPoint(x: knob.midX, y: knob.midY), to: captions).x - caption.midX)
            }
            RunLoop.main.run(until: Date().addingTimeInterval(1))
            XCTAssertLessThan(distance(sliders.firstSlider, .orange), 1)
            XCTAssertLessThan(distance(sliders.secondSlider, .red), 1)
        }
    }

    func testReminderCaptionsGlideAndFadeInsteadOfJumping() throws {
        let captions = QuotaReminderLineCaptions()
        captions.frame = NSRect(x: 0, y: 0, width: 460, height: 30)
        func show(first: String, isOff: Bool, second: String) {
            captions.show(first, for: .orange, isOff: isOff)
            captions.show(second, for: .red, isOff: true)
        }
        captions.knobCenters = [.red: 10, .orange: 32]
        show(first: "Remind 5%", isOff: false, second: "No second reminder")
        captions.animatesForTesting = true
        /// Runs one change at 60 frames a second and returns where the first caption was in each frame.
        func run(_ message: String) throws -> [CGFloat] {
            var xs: [CGFloat] = [try XCTUnwrap(captions.captionFrame(for: .orange)).minX]
            for _ in 0..<40 {
                captions.advance(by: 1.0 / 60)
                xs.append(try XCTUnwrap(captions.captionFrame(for: .orange)).minX)
                XCTAssertLessThan(captions.visibleFrame(for: .red).maxX, max(1, xs[xs.count - 1]), "\(message): captions overlap")
            }
            return xs
        }
        let start = try XCTUnwrap(captions.captionFrame(for: .orange)).minX
        XCTAssertGreaterThan(start, 100)

        show(first: "Off", isOff: true, second: "")
        captions.knobCenters = [.red: 10, .orange: 10]
        XCTAssertEqual(captions.captionOpacity(for: .red), 1, accuracy: 0.01, "the second caption fades out")
        let closing = try run("to 0")
        XCTAssertEqual(closing[0], start, accuracy: 0.5, "nothing moves before the first frame")
        XCTAssertGreaterThan(closing[1], start * 0.8, "the glide starts softly")
        XCTAssertLessThan(closing[12], 3, "and is over after a fifth of a second")
        XCTAssertEqual(closing, closing.sorted(by: >))
        XCTAssertEqual(closing.last ?? -1, 0, accuracy: 0.5)
        XCTAssertEqual(captions.captionOpacity(for: .red), 0)

        show(first: "Remind 5%", isOff: false, second: "No second reminder")
        captions.knobCenters = [.red: 10, .orange: 32]
        let opening = try run("from 0")
        XCTAssertEqual(opening[0], 0, accuracy: 0.5)
        XCTAssertEqual(opening, opening.sorted())
        XCTAssertEqual(opening.last ?? -1, start, accuracy: 0.5)
        XCTAssertEqual(captions.captionOpacity(for: .red), 1)

        captions.animatesForTesting = false
        show(first: "Off", isOff: true, second: "")
        XCTAssertEqual(captions.captionFrame(for: .orange)?.minX ?? -1, 32 - (captions.captionFrame(for: .orange)?.width ?? 0) / 2,
                       accuracy: 0.5, "reduced motion moves at once")
    }

    func testLeaderLinesOfMeetingKnobsDoNotAddUp() throws {
        let captions = QuotaReminderLineCaptions(order: [.red, .orange, .yellow])
        captions.frame = NSRect(x: 0, y: 0, width: 200, height: 30)
        captions.animatesForTesting = false
        captions.leavesWithKnob = true
        /// The strongest line pixel right above the knob.
        func lineOpacity() throws -> CGFloat {
            let image = try XCTUnwrap(captions.bitmapImageRepForCachingDisplay(in: captions.bounds))
            captions.cacheDisplay(in: captions.bounds, to: image)
            let scale = CGFloat(image.pixelsWide) / captions.bounds.width
            return (Int(98 * scale)...Int(103 * scale)).compactMap {
                image.colorAt(x: $0, y: image.pixelsHigh - 1 - Int(scale))?.alphaComponent
            }.max() ?? 0
        }
        captions.knobCenters = [.red: 100, .orange: 100]
        captions.show("25%", for: .red, isOff: false)
        let single = try lineOpacity()
        XCTAssertGreaterThan(single, 0.05)
        captions.show("25%", for: .orange, isOff: false)
        XCTAssertEqual(try lineOpacity(), single, accuracy: 0.01)

        // The one that goes neither darkens the line nor cuts off the text that stays.
        captions.animatesForTesting = true
        captions.show("", for: .orange, isOff: false)
        for _ in 0..<5 {
            captions.advance(by: 1.0 / 60)
            XCTAssertEqual(try lineOpacity(), single, accuracy: 0.01)
            let text = try XCTUnwrap(captions.captionFrame(for: .red)), going = captions.visibleFrame(for: .orange)
            XCTAssertGreaterThanOrEqual(captions.visibleFrame(for: .red).width, text.width)
            XCTAssertGreaterThanOrEqual(going.minX, text.maxX)
            XCTAssertEqual(going.width, captions.visibleFrame(for: .red).width, accuracy: 0.6, "the leaving text stays whole")
        }
    }

    func testClickOnTwoReminderKnobsAtZeroMovesTheFirstLine() throws {
        let sliders = QuotaThresholdSliders(title: "Quota")
        sliders.translatesAutoresizingMaskIntoConstraints = false
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 520, height: 90), styleMask: .titled, backing: .buffered, defer: false)
        let host = try XCTUnwrap(window.contentView)
        host.addSubview(sliders)
        NSLayoutConstraint.activate([
            sliders.topAnchor.constraint(equalTo: host.topAnchor),
            sliders.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            sliders.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        defer { window.orderOut(nil) }
        func hit(_ percent: CGFloat) throws -> NSView {
            window.layoutIfNeeded()
            let thumb = sliders.firstSlider
            let point = thumb.convert(NSPoint(x: thumb.bounds.width * percent / 100, y: thumb.bounds.midY), to: host.superview)
            return try XCTUnwrap(host.hitTest(point))
        }
        sliders.apply(first: 0, second: 0)
        for percent: CGFloat in [2, 60] { XCTAssertTrue(try hit(percent).isDescendant(of: sliders.firstSlider), "\(percent)") }
        sliders.apply(first: 60, second: 10)
        XCTAssertTrue(try hit(12).isDescendant(of: sliders.secondSlider))
        XCTAssertTrue(try hit(70).isDescendant(of: sliders.firstSlider))
        sliders.setProviderRowEnabled(false)
        XCTAssertFalse(sliders.firstSlider.isEnabled)
    }

    func testNotificationBalanceDraftSurvivesRefreshUntilEscapeAndStepsRespectBounds() throws {
        let row = ResourceRuleRow(title: "Balance", kind: .balance, unit: "USD")
        row.apply(first: 0.10, second: 0.05, canRestore: true)
        let fields = try XCTUnwrap(row.balanceFields)
        let first = fields.firstField
        var changes: [[Double]] = []
        row.onChange = { changes.append([$0, $1]) }
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 490, height: 160), styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = row
        defer { window.orderOut(nil) }
        func edit() throws -> NSTextView {
            XCTAssertTrue(window.makeFirstResponder(first))
            return try XCTUnwrap(first.currentEditor() as? NSTextView)
        }
        var editor = try edit()
        XCTAssertTrue(fields.control(first, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertTrue(changes.isEmpty)
        XCTAssertEqual(editor.string, "0.10")
        XCTAssertTrue(fields.isSecondEnabledForTesting)
        XCTAssertEqual(fields.messageForTesting(second: false),
                       tr("notifications.component.firstMustExceedValue", arguments: ["$0.05"]))
        editor.string = "oops"
        fields.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: first))
        XCTAssertEqual(fields.messageForTesting(second: false), "", "typing is not validated")
        XCTAssertTrue(fields.control(first, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(fields.messageForTesting(second: false), tr("notifications.component.invalidAmount"))
        XCTAssertNotNil(first.currentEditor(), "Return keeps rejected input open for correction")
        fields.apply(first: 0.10, second: 0.05, unit: "USD")
        XCTAssertEqual(editor.string, "oops")
        XCTAssertTrue(changes.isEmpty)
        XCTAssertTrue(fields.control(first, textView: editor, doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertNil(first.currentEditor())
        XCTAssertEqual(first.stringValue, "0.10")
        XCTAssertEqual(fields.messageForTesting(second: false), "")
        editor = try edit()
        editor.string = "2,20"
        XCTAssertTrue(fields.control(first, textView: editor, doCommandBy: #selector(NSResponder.moveUpAndModifySelection(_:))))
        XCTAssertEqual(changes, [[2.20, 0.05], [3.20, 0.05]])
        XCTAssertTrue(fields.control(first, textView: editor, doCommandBy: #selector(NSResponder.moveDown(_:))))
        XCTAssertEqual(changes.last, [3.10, 0.05])
        XCTAssertEqual(editor.string, "3.10")
        editor.string = "4"
        XCTAssertTrue(fields.control(first, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
        XCTAssertEqual(changes.last, [4, 0.05])
        XCTAssertNil(first.currentEditor())
        XCTAssertEqual(first.stringValue, "4.00")
    }

    func testInvalidAmountIsDiscardedWhenProviderClosesOrIsDisabled() throws {
        let provider = NotificationProviderDisclosureRow(providerName: "Relay")
        let fields = BalanceThresholdFields(unit: "USD")
        fields.apply(first: 5, second: 2, unit: "USD")
        provider.contentView = fields
        provider.isExpanded = true
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 490, height: 180), styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = provider
        defer { window.orderOut(nil) }
        for (input, close) in [("invalid", { provider.isExpanded = false }), ("1", { provider.isOn = false })] {
            provider.isExpanded = true
            XCTAssertTrue(window.makeFirstResponder(fields.firstField))
            let editor = try XCTUnwrap(fields.firstField.currentEditor() as? NSTextView)
            editor.string = input
            XCTAssertTrue(fields.control(fields.firstField, textView: editor, doCommandBy: #selector(NSResponder.insertNewline(_:))))
            XCTAssertFalse(fields.messageForTesting(second: false).isEmpty)
            close()
            XCTAssertNil(fields.firstField.currentEditor())
            XCTAssertEqual(fields.firstField.stringValue, "5.00")
            XCTAssertEqual(fields.messageForTesting(second: false), "")
        }
    }

    func testLeavingARejectedAmountRestoresTheSavedOneAndSaysWhy() {
        let fields = BalanceThresholdFields(unit: "USD")
        var changes: [[Double]] = []
        fields.onChange = { changes.append([$0, $1]) }
        let tooHigh = tr("notifications.component.secondMustBeLowerValue", arguments: ["$7.50"])
        let malformed = tr("notifications.component.invalidAmount")
        let inputs = descendants(of: fields, as: NSTextField.self).filter(\.isEditable)
        fields.apply(first: 7.5, second: 2, unit: "USD")
        for (input, reason) in [("9", tooHigh), ("7.5", tooHigh), ("abc", malformed), ("-1", malformed), ("1.234", malformed)] {
            fields.enterForTesting(input, second: true)
            XCTAssertEqual(inputs.map(\.stringValue), ["7.50", "2.00"], input)
            XCTAssertEqual(fields.messageForTesting(second: true), reason, input)
        }
        fields.enterForTesting("2", second: false)
        XCTAssertEqual(inputs.first?.stringValue, "7.50")
        XCTAssertEqual(fields.messageForTesting(second: false), tr("notifications.component.firstMustExceedValue", arguments: ["$2.00"]))
        XCTAssertTrue(changes.isEmpty)
        fields.enterForTesting("", second: true)
        XCTAssertEqual(changes, [[7.5, 0]])
        XCTAssertEqual(fields.messageForTesting(second: true), "")
        fields.enterForTesting("9", second: true)
        XCTAssertEqual(inputs.last?.stringValue, "")
        XCTAssertEqual(fields.messageForTesting(second: true), tooHigh)
        XCTAssertEqual(changes.count, 1)
    }

    func testReminderTrackSpansFromTheTitleToTheAmounts() throws {
        let quota = ResourceRuleRow(title: "Quota", kind: .quotaPercent, unit: nil)
        let balance = ResourceRuleRow(title: "Balance", kind: .balance, unit: "USD")
        quota.apply(first: 20, second: 5, canRestore: false)
        balance.apply(first: 5, second: 2, canRestore: false)
        for row in [quota, balance] {
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 560, height: 200))
            row.translatesAutoresizingMaskIntoConstraints = false
            host.addSubview(row)
            NSLayoutConstraint.activate([
                row.topAnchor.constraint(equalTo: host.topAnchor),
                row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: host.trailingAnchor)
            ])
            host.layoutSubtreeIfNeeded()
        }
        func frame(_ row: ResourceRuleRow, where matches: (String) -> Bool) throws -> NSRect {
            let label = try XCTUnwrap(descendants(of: row, as: NSTextField.self).first { matches($0.stringValue) })
            return label.convert(label.alignmentRect(forFrame: label.bounds), to: row)
        }
        let slider = try XCTUnwrap(descendant(in: quota, as: QuotaColorThresholdSlider.self))
        let track = slider.convert(slider.bounds, to: quota)
        let title = try frame(quota) { $0 == "Quota" }
        XCTAssertEqual(try frame(quota) { $0.hasPrefix(tr(.notificationAlertAgain)) }.minX, title.minX, accuracy: 0.5)
        XCTAssertEqual(track.minX, title.minX, accuracy: 2.5)
        XCTAssertEqual(track.maxX, try frame(balance) { $0 == "5.00" }.maxX, accuracy: 2.5)
        let labels = try [LocalizationKey.notificationAlert, .notificationAlertAgain].map { key in try frame(balance) { $0 == tr(key) }.minX }
        XCTAssertEqual(labels[0], try frame(balance) { $0 == "Balance" }.minX + ResourceRuleRow.indent, accuracy: 0.5)
        XCTAssertEqual(labels[0], labels[1], accuracy: 0.5)
    }

    func testWholeBalanceRowIsTheTextInputWithoutAnyFrame() throws {
        let fields = BalanceThresholdFields(unit: "USD")
        fields.apply(first: 7.5, second: 0, unit: "USD")
        let host = NSView(frame: NSRect(x: 0, y: 0, width: 420, height: 120))
        fields.translatesAutoresizingMaskIntoConstraints = false
        host.addSubview(fields)
        NSLayoutConstraint.activate([
            fields.topAnchor.constraint(equalTo: host.topAnchor),
            fields.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            fields.trailingAnchor.constraint(equalTo: host.trailingAnchor)
        ])
        let window = NSWindow(contentRect: host.frame, styleMask: .titled, backing: .buffered, defer: false)
        window.contentView = host
        defer { window.orderOut(nil) }
        window.layoutIfNeeded()
        let rows = descendants(of: fields, as: BalanceAmountRow.self)
        XCTAssertEqual(rows.map(\.frame.height), [37, 37])
        XCTAssertTrue(descendants(of: fields, as: NSStepper.self).isEmpty)
        for row in rows {
            XCTAssertFalse(row.field.isBezeled || row.field.isBordered || row.field.drawsBackground)
            XCTAssertEqual(row.field.focusRingType, .none)
        }
        func click(_ row: BalanceAmountRow, at fraction: CGFloat) throws {
            let point = row.convert(NSPoint(x: row.bounds.width * fraction, y: row.bounds.midY), to: nil)
            let hit = try XCTUnwrap(host.hitTest(try XCTUnwrap(host.superview).convert(point, from: nil)))
            XCTAssertTrue(hit === row, "\(fraction)")
            hit.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        for fraction: CGFloat in [0.01, 0.5, 0.98] {
            for row in rows {
                try click(row, at: fraction)
                let editor = try XCTUnwrap(row.field.currentEditor(), "\(fraction)")
                XCTAssertEqual(editor.selectedRange, NSRange(location: 0, length: (row.field.stringValue as NSString).length))
            }
        }
        // Clearing the first amount while moving to the second one turns the second row off.
        try click(rows[0], at: 0.5)
        rows[0].field.currentEditor()?.string = ""
        try click(rows[1], at: 0.5)
        XCTAssertFalse(rows[1].field.isEnabled)
        XCTAssertNil(rows[1].field.currentEditor())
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

        var changes: [[Double]] = []
        fields.onChange = { changes.append([$0, $1]) }
        func step(second: Bool, up: Bool) {
            let command = up ? #selector(NSResponder.moveUp(_:)) : #selector(NSResponder.moveDown(_:))
            XCTAssertTrue(fields.control(inputs[second ? 1 : 0], textView: NSTextView(), doCommandBy: command))
        }
        for invalid in ["not a number", "3.141", "-1", "NaN", "3e2"] {
            fields.enterForTesting(invalid, second: false)
            XCTAssertTrue(fields.messageForTesting(second: false).hasPrefix(tr("notifications.component.invalidAmount")))
        }
        XCTAssertTrue(changes.isEmpty)
        fields.discardDrafts()
        XCTAssertEqual(fields.messageForTesting(second: false), "")
        fields.enterForTesting("2,15", second: true)
        step(second: true, up: true)
        step(second: false, up: false)
        XCTAssertEqual(changes, [[7, 2.15], [7, 2.25], [6.90, 2.25]])
        fields.apply(first: 2.30, second: 2.25, unit: "CNY")
        step(second: true, up: true)
        step(second: false, up: false)
        XCTAssertEqual(changes.count, 3)
        XCTAssertEqual(inputs.map(\.stringValue), ["2.30", "2.25"])
        XCTAssertEqual(fields.messageForTesting(second: true),
                       tr("notifications.component.secondMustBeLowerValue", arguments: ["¥2.30"]))
        fields.enterForTesting("0", second: false)
        XCTAssertEqual(changes.last, [0, 0])
        XCTAssertFalse(fields.isSecondEnabledForTesting)
        XCTAssertEqual(inputs.last?.stringValue, "")
        XCTAssertEqual(inputs.first?.stringValue, "")
        let off = labels.filter { $0.stringValue == tr("notifications.component.offPlaceholder") }
        XCTAssertEqual(off.map(\.textColor), [.secondaryLabelColor, .disabledControlTextColor])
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

    func testReminderTrackAndHeadingStayPutWhileEditingInNarrowWindows() throws {
        let previous = AppLanguage.selected
        defer { AppLanguage.selected = previous }
        for language in [AppLanguage.simplifiedChinese, .english, .german] {
            AppLanguage.selected = language
            let row = ResourceRuleRow(title: tr(.notificationFiveHour), kind: .quotaPercent, unit: nil)
            let current = tr("notifications.follows_default_named", arguments: [tr(.notificationFiveHour)])
            row.apply(first: 20, second: 5, detail: current, canRestore: false)
            let host = NSView(frame: NSRect(x: 0, y: 0, width: 489, height: 250))
            host.addSubview(row)
            row.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                row.leadingAnchor.constraint(equalTo: host.leadingAnchor),
                row.trailingAnchor.constraint(equalTo: host.trailingAnchor),
                row.topAnchor.constraint(equalTo: host.topAnchor)
            ])
            let sliders = [try XCTUnwrap(row.quotaSliders).firstSlider, try XCTUnwrap(row.quotaSliders).secondSlider]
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

    func testBannerCloseButtonAnswersThePointer() throws {
        let button = NotificationCloseButton(label: "Close")
        button.frame = NSRect(x: 0, y: 0, width: 24, height: 24)
        XCTAssertEqual(button.accessibilityLabel(), "Close")
        /// Alpha left of the cross, inside the backdrop.
        func backdrop() throws -> CGFloat {
            let bitmap = try XCTUnwrap(button.bitmapImageRepForCachingDisplay(in: button.bounds))
            button.cacheDisplay(in: button.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.colorAt(x: bitmap.pixelsWide / 8, y: bitmap.pixelsHigh / 2)).alphaComponent
        }
        let event = try XCTUnwrap(NSEvent.enterExitEvent(
            with: .mouseEntered, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0, context: nil,
            eventNumber: 0, trackingNumber: 0, userData: nil))
        XCTAssertEqual(try backdrop(), 0)
        button.mouseEntered(with: event)
        let hovered = try backdrop()
        XCTAssertGreaterThan(hovered, 0)
        button.highlight(true)
        XCTAssertGreaterThan(try backdrop(), hovered, "pressing is darker than hovering")
        button.highlight(false)
        button.mouseExited(with: event)
        XCTAssertEqual(try backdrop(), 0)
        button.mouseEntered(with: event)
        button.isHidden = true
        XCTAssertFalse(button.isHovered, "it must not come back highlighted")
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
