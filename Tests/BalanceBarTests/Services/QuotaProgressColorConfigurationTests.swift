import AppKit
import XCTest
@testable import BalanceBar

final class QuotaProgressColorConfigurationTests: XCTestCase {
    func testUsedAxisMirrorsKnobsTrackAndShownValuesWithoutChangingStorage() throws {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 120),
                              styleMask: .borderless, backing: .buffered, defer: false)
        slider.frame = NSRect(x: 20, y: 30, width: 440, height: 48)
        window.contentView?.addSubview(slider)
        window.contentView?.layoutSubtreeIfNeeded()
        defer { slider.teardown() }
        let remainingCenters = slider.debugRenderedColorBoundaryCenters
        slider.axis = .used
        slider.layoutSubtreeIfNeeded()
        let usedCenters = slider.debugRenderedColorBoundaryCenters
        for color in [.red, .orange, .yellow] as [QuotaProgressColor] {
            let remaining = try XCTUnwrap(remainingCenters[color])
            let used = try XCTUnwrap(usedCenters[color])
            XCTAssertEqual(remaining + used, slider.bounds.width, accuracy: 1)
        }
        XCTAssertEqual(slider.debugRenderedColorTrackSegments.map(\.color), [.green, .yellow, .orange, .red])
        XCTAssertEqual(slider.configuration, .default)
        var shown: [QuotaProgressColor: Int] = [:]
        slider.onShownValuesChange = { shown = $0 }
        XCTAssertEqual(shown, [.red: 90, .orange: 75, .yellow: 50])
        slider.beginTrackingForTesting(.red)
        defer { slider.finishTrackingForTesting(.red) }
        slider.applyRawThumbValueForTesting(80, after: .red)
        XCTAssertEqual(slider.configuration.redUpperBound, 20)
        XCTAssertEqual(shown[.red], 80)
        slider.applyRawThumbValueForTesting(90, after: .red)
        XCTAssertEqual(slider.configuration.redUpperBound, 10)
        XCTAssertEqual(shown[.red], 90)
    }

    func testDefaultPreservesExistingBoundarySemantics() {
        XCTAssertTrue(QuotaProgressView.progressColor(for: 9.99).isEqual(NSColor.systemRed))
        XCTAssertTrue(QuotaProgressView.progressColor(for: 10).isEqual(NSColor.systemOrange))
        XCTAssertTrue(QuotaProgressView.progressColor(for: 24.99).isEqual(NSColor.systemOrange))
        XCTAssertTrue(QuotaProgressView.progressColor(for: 25).isEqual(NSColor.systemYellow))
        XCTAssertTrue(QuotaProgressView.progressColor(for: 50).isEqual(NSColor.systemYellow))
        XCTAssertTrue(QuotaProgressView.progressColor(for: 50.01).isEqual(NSColor.systemGreen))
    }

    func testPersistenceRoundTripAndNormalization() {
        let suite = "QuotaProgressColorConfigurationTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!; defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["red"], forKey: AppPreferences.quotaProgressEnabledColorsKey)
        defaults.set(-12, forKey: AppPreferences.quotaProgressRedUpperBoundKey)
        defaults.set(27, forKey: AppPreferences.quotaProgressOrangeUpperBoundKey)
        defaults.set(108, forKey: AppPreferences.quotaProgressYellowUpperBoundKey)
        let configuration = AppPreferences(defaults: defaults).quotaProgressColorConfiguration
        XCTAssertEqual(configuration.enabledColors, Set(QuotaProgressColor.allCases))
        XCTAssertEqual([configuration.redUpperBound, configuration.orangeUpperBound, configuration.yellowUpperBound], [5, 25, 95])
        XCTAssertEqual(AppPreferences(defaults: defaults).quotaProgressColorConfiguration, configuration)
    }

    func testGetterDoesNotWriteNormalizedValues() {
        let suite = "QuotaProgressColorConfigurationTests.getter.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(["red"], forKey: AppPreferences.quotaProgressEnabledColorsKey)
        defaults.set(27, forKey: AppPreferences.quotaProgressOrangeUpperBoundKey)
        let before = defaults.persistentDomain(forName: suite) ?? [:]
        _ = AppPreferences(defaults: defaults).quotaProgressColorConfiguration
        let after = defaults.persistentDomain(forName: suite) ?? [:]
        XCTAssertTrue((before as NSDictionary).isEqual(to: after))
    }

    func testColorCountsDisableTakeoverAndHistoricalRestore() {
        let original = QuotaProgressColorConfiguration(enabledColors: Set(QuotaProgressColor.allCases), redUpperBound: 25, orangeUpperBound: 50, yellowUpperBound: 75).normalized()
        let three = original.settingEnabled(.orange, to: false)
        XCTAssertEqual(three.thumbCount, 2)
        XCTAssertEqual(three.orangeUpperBound, 50)
        XCTAssertTrue(QuotaProgressView.progressColor(for: 25, configuration: three).isEqual(NSColor.systemYellow))
        let two = three.settingEnabled(.red, to: false)
        XCTAssertEqual(two.thumbCount, 1)
        XCTAssertEqual(two.settingEnabled(.yellow, to: false).enabledColors.count, 2)
        XCTAssertEqual(three.settingEnabled(.orange, to: true), original)
    }

    func testMinimumGapSnapAndDenseScaleTicks() {
        let configuration = QuotaProgressColorConfiguration.default.settingBoundary(after: .orange, to: 11)
        XCTAssertEqual(configuration.orangeUpperBound, 15)
        XCTAssertGreaterThanOrEqual(configuration.orangeUpperBound - configuration.redUpperBound, 5)
        XCTAssertEqual(QuotaThresholdSliderMath.snapped(12.6), 15)
        XCTAssertEqual(QuotaThresholdSliderMath.logicalTicks.count, 21)
        XCTAssertEqual(QuotaThresholdSliderMath.displayTicks, QuotaThresholdSliderMath.logicalTicks)
        XCTAssertEqual(QuotaThresholdSliderMath.nativeScaleTicks, [0, 25, 50, 75, 100])
        XCTAssertTrue(PreferencesMigrationPlan.allKeys.contains(AppPreferences.quotaProgressEnabledColorsKey))
        XCTAssertTrue(PreferencesMigrationPlan.allKeys.contains(AppPreferences.showQuotaProgressBarKey))
    }

    func testScaleUsesDenseHighContrastTicksWithoutTextLabels() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 520, height: 120),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let configuration = QuotaProgressColorConfiguration.default
            .settingBoundary(after: .red, to: 15)
            .settingBoundary(after: .orange, to: 35)
            .settingBoundary(after: .yellow, to: 60)
        let slider = QuotaColorThresholdSlider(configuration: configuration)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 50)
        window.contentView?.addSubview(slider)
        window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertEqual(slider.intrinsicContentSize.height, 34 + slider.debugScaleRequiredHeight, accuracy: 0.01)
        XCTAssertEqual(slider.debugScaleTicks, QuotaThresholdSliderMath.logicalTicks)
        XCTAssertEqual(slider.debugScaleNativeTickMarkCount, 5)
        XCTAssertEqual(slider.debugScaleNativeTickRendererCount, 5)
        XCTAssertEqual(slider.debugScaleNativeTickMarkPosition, .below)
        XCTAssertFalse(slider.debugScaleAllowsNativeTickMarkValuesOnly)
        XCTAssertTrue(slider.debugScaleUsesNativeTickMarks)
        XCTAssertTrue(slider.debugScaleAllRenderersUseStockCells)
        XCTAssertEqual(slider.debugScaleTextLabelCount, 0)
        XCTAssertTrue(slider.debugScaleNativeTickMarksAreFullyVisible)
        XCTAssertTrue(slider.debugScaleNativeTickClipsAreDiscrete)
        XCTAssertEqual(slider.debugScaleHighContrastTickCount, 21)
        XCTAssertTrue(slider.debugScaleUsesSecondaryLabelColorForHighContrastTicks)
        XCTAssertEqual(slider.debugScaleHighContrastTickDiameter, 2, accuracy: 0.01)
        XCTAssertEqual(slider.debugScaleFrame.height, slider.debugScaleRequiredHeight, accuracy: 0.01)
        XCTAssertEqual(slider.debugScaleGapBelowNativeTrack, 3, accuracy: 0.01)
        XCTAssertEqual(
            slider.debugScaleFrame.maxY,
            slider.debugNativeTrackRect.minY - slider.debugScaleGapBelowNativeTrack,
            accuracy: 0.01
        )
        XCTAssertEqual(slider.debugSliderFrame.maxY, slider.bounds.maxY - 3, accuracy: 0.01)
        XCTAssertTrue(slider.debugScaleDrawsBelowKnobs)
        XCTAssertTrue(slider.debugScaleDoesNotHitTest)

        let nativeTickBands = slider.debugScaleNativeTickBands
        let nativeTickClipFrames = slider.debugScaleNativeTickClipFrames
        XCTAssertEqual(nativeTickBands.count, 5)
        XCTAssertEqual(nativeTickClipFrames.count, 5)
        for (nativeTickBand, nativeTickClipFrame) in zip(nativeTickBands, nativeTickClipFrames) {
            XCTAssertFalse(nativeTickBand.isNull)
            XCTAssertGreaterThan(nativeTickClipFrame.width, 0)
            XCTAssertGreaterThan(nativeTickClipFrame.height, 0)
            XCTAssertTrue(nativeTickBand.intersects(nativeTickClipFrame))
            XCTAssertEqual(nativeTickBand.minY, nativeTickClipFrame.minY, accuracy: 0.01)
            XCTAssertEqual(nativeTickBand.maxY, nativeTickClipFrame.maxY, accuracy: 0.01)
            XCTAssertLessThanOrEqual(nativeTickClipFrame.maxY, slider.debugScaleFrame.maxY + 0.01)
        }

        let centers = slider.debugScaleTickCenters
        assertTickCenters(centers, match: slider.debugScaleGeometryTickCenters)
        assertTickCenters(
            slider.debugScaleNativeTickCenters,
            match: Dictionary(uniqueKeysWithValues: QuotaThresholdSliderMath.nativeScaleTicks.compactMap { value in
                slider.debugScaleGeometryTickCenters[value].map { (value, $0) }
            })
        )
        assertTickCenterSequence(
            slider.debugScaleHighContrastTickCenters,
            match: centers.keys.sorted().compactMap { centers[$0] }
        )
        XCTAssertEqual(centers.keys.sorted(), QuotaThresholdSliderMath.logicalTicks)
        let orderedCenters = centers.sorted { $0.key < $1.key }.map(\.value)
        XCTAssertTrue(zip(orderedCenters, orderedCenters.dropFirst()).allSatisfy { current, next in
            current < next
        })

        slider.frame.size.width = 260
        window.contentView?.layoutSubtreeIfNeeded()
        let resizedCenters = slider.debugScaleTickCenters
        assertTickCenters(resizedCenters, match: slider.debugScaleGeometryTickCenters)
        assertTickCenters(
            slider.debugScaleNativeTickCenters,
            match: Dictionary(uniqueKeysWithValues: QuotaThresholdSliderMath.nativeScaleTicks.compactMap { value in
                slider.debugScaleGeometryTickCenters[value].map { (value, $0) }
            })
        )
        XCTAssertTrue(slider.debugScaleNativeTickMarksAreFullyVisible)
        XCTAssertTrue(slider.debugScaleNativeTickClipsAreDiscrete)
        XCTAssertEqual(slider.debugScaleGapBelowNativeTrack, 3, accuracy: 0.01)
        XCTAssertTrue(slider.debugScaleDrawsBelowKnobs)
        assertTickCenterSequence(
            slider.debugScaleHighContrastTickCenters,
            match: resizedCenters.keys.sorted().compactMap { resizedCenters[$0] }
        )
        XCTAssertEqual(resizedCenters.keys.sorted(), QuotaThresholdSliderMath.logicalTicks)
        let orderedResizedCenters = resizedCenters.sorted { $0.key < $1.key }.map(\.value)
        XCTAssertTrue(zip(orderedResizedCenters, orderedResizedCenters.dropFirst()).allSatisfy { current, next in
            current < next
        })

        slider.configuration = configuration.settingEnabled(.orange, to: false)
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(slider.debugScaleTicks, QuotaThresholdSliderMath.logicalTicks)
        XCTAssertEqual(slider.debugScaleNativeTickMarkCount, 5)
        XCTAssertEqual(slider.debugScaleTextLabelCount, 0)
        XCTAssertTrue(slider.debugScaleNativeTickMarksAreFullyVisible)
        XCTAssertTrue(slider.debugScaleNativeTickClipsAreDiscrete)
        XCTAssertEqual(slider.debugScaleHighContrastTickCount, 21)
        XCTAssertEqual(slider.debugScaleTickCenters.keys.sorted(), QuotaThresholdSliderMath.logicalTicks)
        XCTAssertTrue(slider.debugScaleDrawsBelowKnobs)
    }

    func testRedKnobAtTheEndIsRemovedOnlyWhenReleasedThere() throws {
        for axis in MenuBarQuotaValueMode.allCases {
            let (window, slider) = makeVisibleSlider()
            defer { window.close() }
            slider.axis = axis
            let end = axis == .used ? 100 : 0, back = axis == .used ? 90 : 10
            var shown: [QuotaProgressColor: Int] = [:], removals = 0, stored: [Int] = []
            slider.onShownValuesChange = { shown = $0 }
            slider.onChange = { stored.append($0.redUpperBound) }
            slider.onRemoveColor = { color, _ in
                XCTAssertEqual(color, .red)
                removals += 1
            }

            slider.beginTrackingForTesting(.red)
            slider.applyRawThumbValueForTesting(Double(end), after: .red)
            XCTAssertEqual(shown[.red], end)
            XCTAssertEqual(slider.nativeThumbSliders.first?.doubleValue, Double(end))
            XCTAssertEqual(slider.nativeThumbSliders.first?.accessibilityValueDescription(), "\(end)%")
            XCTAssertEqual(stored, [5], "a color never gets an empty range")
            slider.applyRawThumbValueForTesting(Double(back), after: .red)
            slider.finishTrackingForTesting(.red)
            spinEvents(for: afterLanding)
            XCTAssertEqual(shown[.red], back)
            XCTAssertEqual(removals, 0, "the knob came back before the release")

            slider.beginTrackingForTesting(.red)
            slider.applyRawThumbValueForTesting(Double(end), after: .red)
            XCTAssertEqual(removals, 0, "still held")
            slider.finishTrackingForTesting(.red)
            XCTAssertEqual(shown[.red], end, "the knob does not jump back first")
            spinEvents(for: 0.05)
            XCTAssertEqual(removals, 0, "the knob lands first")
            spinEvents(for: afterLanding)
            XCTAssertEqual(removals, 1)

            // A new configuration from elsewhere wins over the held knob.
            slider.configuration = .default
            slider.beginTrackingForTesting(.red)
            slider.applyRawThumbValueForTesting(Double(end), after: .red)
            slider.configuration = .default.settingBoundary(after: .red, to: 20)
            slider.finishTrackingForTesting(.red)
            spinEvents(for: afterLanding)
            XCTAssertEqual(removals, 1)
            XCTAssertEqual(shown[.red], axis == .used ? 80 : 20)
            slider.teardown()
        }
    }

    func testClickOnTheEndOfTheTrackRemovesRedAfterTheNativeRelease() throws {
        let (window, slider) = makeVisibleSlider()
        defer { window.close() }
        slider.onRemoveColor = { [weak slider] in slider?.configuration = $1 }
        let point = try trackPoint(at: 0.5, in: slider)
        try sendMouse(.leftMouseDown, at: point, in: window)
        spinEvents(for: 0.1)
        XCTAssertEqual(slider.nativeSliderBoundaryColors, [.red, .orange, .yellow])
        try sendMouse(.leftMouseUp, at: point, in: window)
        spinEvents(for: afterLanding)
        XCTAssertEqual(slider.nativeSliderBoundaryColors, [.orange, .yellow])
        XCTAssertEqual(slider.configuration.settingEnabled(.red, to: true).redUpperBound, 5)
        slider.teardown()
    }

    func testEveryColorWithoutRoomIsRemovedAndTheLastTwoColorsStay() throws {
        // Knob, where it is released, the color that has no room there, and the knobs left behind.
        let cases: [(QuotaProgressColor, Int, QuotaProgressColor, [QuotaProgressColor: Int])] = [
            (.red, 0, .red, [.orange: 25, .yellow: 50]),
            (.red, 25, .orange, [.red: 25, .yellow: 50]),
            (.orange, 10, .orange, [.red: 10, .yellow: 50]),
            (.orange, 50, .yellow, [.red: 10, .orange: 50]),
            (.yellow, 25, .yellow, [.red: 10, .orange: 25]),
            (.yellow, 100, .green, [.red: 10, .orange: 25])
        ]
        for axis in MenuBarQuotaValueMode.allCases {
            for (knob, stop, removed, left) in cases {
                let message = "\(axis) \(knob) to \(stop)"
                let slider = QuotaColorThresholdSlider(configuration: .default)
                slider.axis = axis
                func shownStop(_ value: Int) -> Int { axis == .used ? 100 - value : value }
                var shown: [QuotaProgressColor: Int] = [:], removals: [QuotaProgressColor] = []
                slider.onShownValuesChange = { shown = $0 }
                slider.onRemoveColor = { [weak slider] in
                    removals.append($0)
                    slider?.configuration = $1
                }
                slider.beginTrackingForTesting(knob)
                // Past the neighbor: the knob stops on top of it.
                let far = stop <= (QuotaProgressColorConfiguration.default.boundary(after: knob) ?? 0) ? 0 : 100
                slider.applyRawThumbValueForTesting(Double(shownStop(far)), after: knob)
                XCTAssertEqual(shown[knob], shownStop(stop), message)
                XCTAssertEqual(slider.configuration.enabledColors.count, 4, message)
                XCTAssertTrue(removals.isEmpty, message)
                slider.finishTrackingForTesting(knob)
                spinEvents(for: afterLanding)
                XCTAssertEqual(removals, [removed], message)
                XCTAssertEqual(shown, left.mapValues(shownStop), message)

                let restored = slider.configuration.settingEnabled(removed, to: true)
                let bounds = [0, restored.redUpperBound, restored.orangeUpperBound, restored.yellowUpperBound, 100]
                let index = try XCTUnwrap(QuotaProgressColor.allCases.firstIndex(of: removed))
                XCTAssertEqual(bounds[index + 1] - bounds[index], 5, "\(message): it comes back with the smallest range")
            }
        }

        let slider = QuotaColorThresholdSlider(
            configuration: .default.settingEnabled(.orange, to: false).settingEnabled(.yellow, to: false))
        slider.onRemoveColor = { _, _ in XCTFail("two colors always stay") }
        slider.applyRawThumbValueForTesting(0, after: .red)
        XCTAssertEqual(slider.nativeThumbSliders.first?.doubleValue, 5)
        slider.applyRawThumbValueForTesting(100, after: .red)
        XCTAssertEqual(slider.nativeThumbSliders.first?.doubleValue, 95)
    }

    func testRemovedColorAndItsKnobFadeOutWhereTheyWere() throws {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 0, y: 0, width: 420, height: 34)
        slider.layoutSubtreeIfNeeded()
        slider.animatesForTesting = true
        var centers: [QuotaProgressColor: CGFloat] = [:]
        slider.onKnobCentersChange = { centers = $0 }
        let red = try XCTUnwrap(slider.nativeThumbSliders.first)
        let redSegment = try XCTUnwrap(slider.debugRenderedColorTrackSegments.first)

        slider.configuration = .default.settingEnabled(.red, to: false)
        slider.layoutSubtreeIfNeeded()
        XCTAssertEqual(slider.nativeSliderBoundaryColors, [.orange, .yellow], "the knob can no longer be used")
        XCTAssertTrue(red.superview === slider)
        XCTAssertEqual(slider.debugDepartingColorTrackSegments, [redSegment])
        XCTAssertNotNil(centers[.red], "the leader line stays on its knob")
        var opacities: [CGFloat] = []
        while red.superview != nil, opacities.count < 60 {
            slider.advanceDeparture(by: 1.0 / 60)
            opacities.append(red.alphaValue)
        }
        XCTAssertEqual(opacities, opacities.sorted(by: >))
        XCTAssertTrue(12...17 ~= opacities.count, "about a quarter of a second, not \(opacities.count) frames")
        XCTAssertTrue(slider.debugDepartingColorTrackSegments.isEmpty)
        slider.layoutSubtreeIfNeeded()

        // Bringing a color back during the fade gives it a new knob.
        slider.configuration = .default
        slider.configuration = .default.settingEnabled(.yellow, to: false)
        slider.advanceDeparture(by: 0.1)
        slider.configuration = .default
        XCTAssertTrue(slider.debugDepartingSliders.isEmpty)
        XCTAssertEqual(slider.nativeThumbSliders.map(\.alphaValue), [1, 1, 1])

        slider.animatesForTesting = false
        let yellow = slider.nativeThumbSliders[2]
        slider.configuration = .default.settingEnabled(.yellow, to: false)
        XCTAssertNil(yellow.superview, "reduced motion removes it at once")
    }

    /// AppKit's glass layer around a knob that was just released ignores the slider's opacity.
    func testKnobReleasedAtTheEndLandsAndThenASliderThatWasNeverPressedFades() throws {
        let (window, slider) = makeVisibleSlider()
        defer { window.close() }
        slider.animatesForTesting = true
        slider.onRemoveColor = { [weak slider] in slider?.configuration = $1 }
        let red = slider.nativeThumbSliders[0]
        slider.beginTrackingForTesting(.red)
        slider.applyRawThumbValueForTesting(0, after: .red)
        slider.finishTrackingForTesting(.red)
        spinEvents(for: 0.05)
        XCTAssertTrue(slider.nativeThumbSliders[0] === red)
        XCTAssertEqual(red.alphaValue, 1)

        spinEvents(for: afterLanding)
        XCTAssertNil(red.superview)
        let fading = try XCTUnwrap(slider.debugDepartingSliders.first)
        XCTAssertEqual(fading.frame, red.frame)
        XCTAssertEqual(fading.doubleValue, 0)
        XCTAssertFalse(fading.isAccessibilityElement())
        slider.advanceDeparture(by: QuotaColorThresholdSlider.fadeOutTime / 2)
        XCTAssertEqual(fading.alphaValue, 0.5, accuracy: 0.01)
        slider.advanceDeparture(by: QuotaColorThresholdSlider.fadeOutTime)
        XCTAssertNil(fading.superview)
        slider.teardown()
    }

    func testLandingKnobCanBeGrabbedAgainButAnotherPressRemovesItsColorAtOnce() throws {
        for percent in [0.5, 50] {
            let (window, slider) = makeVisibleSlider()
            defer { window.close() }
            var removals: [QuotaProgressColor] = []
            slider.onRemoveColor = { [weak slider] in
                removals.append($0)
                slider?.configuration = $1
            }
            slider.beginTrackingForTesting(.red)
            slider.applyRawThumbValueForTesting(0, after: .red)
            slider.finishTrackingForTesting(.red)
            let point = try trackPoint(at: percent, in: slider)
            try sendMouse(.leftMouseDown, at: point, in: window)
            spinEvents(for: 0.05)
            XCTAssertEqual(removals, percent == 50 ? [.red] : [], "pressed at \(percent)%")
            spinEvents(for: afterLanding)
            XCTAssertEqual(removals, percent == 50 ? [.red] : [], "held at \(percent)%")
            slider.applyRawThumbValueForTesting(percent == 50 ? 50 : 10, after: percent == 50 ? .yellow : .red)
            try sendMouse(.leftMouseUp, at: point, in: window)
            spinEvents(for: 0.05)
            slider.teardown()
        }
    }

    func testKnobReleasedAgainWhileLandingGetsItsFullLandingTime() throws {
        let (window, slider) = makeVisibleSlider()
        defer { window.close() }
        var removedAt: [TimeInterval] = []
        slider.onRemoveColor = { [weak slider] in
            removedAt.append(ProcessInfo.processInfo.systemUptime)
            slider?.configuration = $1
        }
        slider.beginTrackingForTesting(.red)
        slider.applyRawThumbValueForTesting(0, after: .red)
        slider.finishTrackingForTesting(.red)
        spinEvents(for: QuotaColorThresholdSlider.landingTime / 2)
        slider.beginTrackingForTesting(.red)
        let secondRelease = ProcessInfo.processInfo.systemUptime
        slider.finishTrackingForTesting(.red)
        spinEvents(for: afterLanding)
        XCTAssertEqual(removedAt.count, 1)
        XCTAssertGreaterThanOrEqual(try XCTUnwrap(removedAt.first) - secondRelease, QuotaColorThresholdSlider.landingTime)
        slider.teardown()
    }

    func testContinuousColorTrackRemainsUnderEveryNativeKnob() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let cases: [(CGFloat, QuotaProgressColorConfiguration)] = [
            (620, .default),
            (420, .default.settingEnabled(.orange, to: false)),
            (
                260,
                .default
                    .settingEnabled(.red, to: false)
                    .settingEnabled(.orange, to: false)
            )
        ]

        for (width, configuration) in cases {
            let slider = QuotaColorThresholdSlider(configuration: configuration)
            slider.frame = NSRect(x: 20, y: 30, width: width, height: 34)
            window.contentView?.addSubview(slider)
            window.contentView?.layoutSubtreeIfNeeded()

            let colors = configuration.enabledColorsInOrder
            let segments = slider.debugRenderedColorTrackSegments
            XCTAssertEqual(segments.count, colors.count)
            let firstSegment = try XCTUnwrap(segments.first)
            let lastSegment = try XCTUnwrap(segments.last)
            XCTAssertEqual(firstSegment.frame.minX, slider.debugNativeTrackRect.minX, accuracy: 0.01)
            XCTAssertEqual(lastSegment.frame.maxX, slider.debugNativeTrackRect.maxX, accuracy: 0.01)
            XCTAssertTrue(slider.debugColorTrackSourceFrames.contains { $0 == slider.bounds })

            for (index, color) in colors.enumerated() {
                let segment = try XCTUnwrap(segments[safe: index])
                XCTAssertEqual(segment.color, color)
                XCTAssertEqual(segment.frame.minY, slider.debugNativeTrackRect.minY, accuracy: 0.01)
                XCTAssertEqual(segment.frame.height, slider.debugNativeTrackRect.height, accuracy: 0.01)
                if let boundary = slider.debugRenderedColorBoundaryCenters[color] {
                    XCTAssertEqual(segment.frame.maxX, boundary, accuracy: 0.01)
                    if index + 1 < segments.count {
                        XCTAssertEqual(segments[index + 1].frame.minX, boundary, accuracy: 0.01)
                    }
                }
            }

                XCTAssertTrue(slider.debugHasContinuousColorTrackUnderNativeKnob)
            for color in colors.dropLast() {
                slider.setTrackingColorForTesting(color)
                XCTAssertTrue(slider.debugHasContinuousColorTrackUnderNativeKnob)
            }
            slider.setTrackingColorForTesting(nil)
            slider.removeFromSuperview()
        }
    }

    func testCustomColorTrackMatchesConvertedNativeBarRect() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 120),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        for (width, configuration) in [
            (260, QuotaProgressColorConfiguration.default),
            (420, QuotaProgressColorConfiguration.default.settingEnabled(.orange, to: false)),
            (
                620,
                QuotaProgressColorConfiguration.default
                    .settingEnabled(.red, to: false)
                    .settingEnabled(.orange, to: false)
            )
        ] {
            let slider = QuotaColorThresholdSlider(configuration: configuration)
            slider.frame = NSRect(x: 20, y: 40, width: CGFloat(width), height: 34)
            window.contentView?.addSubview(slider)
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertEqual(slider.debugCustomColorTrackRect, slider.debugNativeTrackRect)
            XCTAssertEqual(slider.debugCustomColorTrackRect.height, slider.debugNativeTrackRect.height)
            slider.removeFromSuperview()
        }

        let nonSixPointBar = NSRect(x: 9, y: 4, width: 280, height: 4)
        XCTAssertEqual(
            QuotaThresholdTrackGeometry.customColorTrackRect(from: nonSixPointBar),
            nonSixPointBar
        )
    }

    func testThumbCountMatchesEnabledColorCount() {
        let all = QuotaColorThresholdSlider(configuration: .default)
        XCTAssertEqual(all.thumbCount, 3)
        XCTAssertEqual(all.nativeThumbSliders.count, 3)
        XCTAssertEqual(all.subviews.compactMap { $0 as? NSSlider }.count, all.nativeThumbSliders.count)
        XCTAssertTrue(all.usesNSSliderThumbs)
        XCTAssertFalse(all.usesCustomSliderCell)
        XCTAssertTrue(all.nativeThumbSliders.allSatisfy { $0.numberOfTickMarks == 21 && $0.allowsTickMarkValuesOnly })
        XCTAssertEqual(all.nativeSliderBoundaryColors, [.red, .orange, .yellow])
        XCTAssertEqual(all.thumbIdentitySet.count, 3)
        XCTAssertEqual(all.nativeSliderCellIdentityByColor.count, 3)
        XCTAssertEqual(Set(all.nativeSliderCellIdentityByColor.values).count, 3)
        let identities = all.thumbIdentitySet
        let cellIdentities = all.nativeSliderCellIdentityByColor
        all.configuration = .default.settingBoundary(after: .orange, to: 35)
        XCTAssertEqual(all.thumbIdentitySet, identities)
        XCTAssertEqual(all.nativeSliderCellIdentityByColor, cellIdentities)
        let three = QuotaProgressColorConfiguration.default.settingEnabled(.orange, to: false)
        let threeSlider = QuotaColorThresholdSlider(configuration: three)
        XCTAssertEqual(threeSlider.thumbCount, 2)
        XCTAssertEqual(threeSlider.nativeThumbSliders.count, 2)
        XCTAssertEqual(threeSlider.subviews.compactMap { $0 as? NSSlider }.count, 2)
        XCTAssertEqual(threeSlider.nativeSliderBoundaryColors, [.red, .yellow])
        let two = three.settingEnabled(.red, to: false)
        let twoSlider = QuotaColorThresholdSlider(configuration: two)
        XCTAssertEqual(twoSlider.thumbCount, 1)
        XCTAssertEqual(twoSlider.nativeThumbSliders.count, 1)
        XCTAssertEqual(twoSlider.subviews.compactMap { $0 as? NSSlider }.count, 1)
        XCTAssertEqual(twoSlider.nativeSliderBoundaryColors, [.yellow])
    }

    func testThumbRangesValuesAndGeometrySurviveUpdates() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(slider)
        window.contentView?.layoutSubtreeIfNeeded()

        let initial = slider.debugThumbStates
        XCTAssertEqual(initial.map(\.color), [.red, .orange, .yellow])
        XCTAssertEqual(initial.map(\.minimumValue), [0, 0, 0])
        XCTAssertEqual(initial.map(\.maximumValue), [100, 100, 100])
        XCTAssertEqual(initial.map(\.value), [10, 25, 50])
        XCTAssertEqual(initial.map(\.knobMidX), initial.map(\.knobMidX).sorted())
        XCTAssertTrue(slider.usesNSSliderThumbs)
        XCTAssertEqual(slider.nativeThumbSliders.count, 3)
        XCTAssertEqual(slider.subviews.compactMap { $0 as? NSSlider }.count, 3)
        XCTAssertFalse(slider.usesCustomSliderCell)
        XCTAssertTrue(slider.nativeThumbSliders.allSatisfy { $0.cell is NSSliderCell })
        for state in initial {
            guard let index = slider.nativeSliderBoundaryColors.firstIndex(of: state.color) else {
                return XCTFail("Missing native slider for \(state.color)")
            }
            XCTAssertTrue(slider.hitTest(slider.convert(NSPoint(x: state.knobMidX, y: state.knobMidY), to: slider.superview))?.isDescendant(of: slider.nativeThumbSliders[index]) ?? false)
        }

        slider.configuration = .default.settingBoundary(after: .red, to: 15)
        let moved = slider.debugThumbStates
        XCTAssertNotEqual(moved[0].knobMidX, initial[0].knobMidX)
        XCTAssertEqual(moved[1].knobMidX, initial[1].knobMidX, accuracy: 0.01)
        XCTAssertEqual(moved[2].knobMidX, initial[2].knobMidX, accuracy: 0.01)
        XCTAssertEqual(moved.map(\.minimumValue), [0, 0, 0])
        XCTAssertEqual(moved.map(\.maximumValue), [100, 100, 100])

        slider.beginTrackingForTesting(.red)
        slider.applyRawThumbValueForTesting(12.6, after: .red)
        XCTAssertEqual(slider.configuration.redUpperBound, 15)
        XCTAssertEqual(slider.debugThumbStates.first?.value ?? -1, 15, accuracy: 0.01)
        slider.finishTrackingForTesting(.red)
        XCTAssertEqual(slider.debugThumbStates.first?.value, 15)

        let identities = slider.thumbIdentitySet
        slider.configuration = slider.configuration
        XCTAssertEqual(slider.thumbIdentitySet, identities)
        XCTAssertEqual(slider.debugThumbStates.map(\.minimumValue), [0, 0, 0])
        XCTAssertEqual(slider.debugThumbStates.map(\.maximumValue), [100, 100, 100])

        slider.configuration = slider.configuration.settingEnabled(.orange, to: false)
        slider.configuration = slider.configuration.settingEnabled(.orange, to: true)
        XCTAssertEqual(slider.debugThumbStates.map(\.minimumValue), [0, 0, 0])
        XCTAssertEqual(slider.debugThumbStates.map(\.maximumValue), [100, 100, 100])
    }

    func testFirstSnapKeepsPersistentSliderIdentityAndRenderedBoundaryInSync() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(slider)
        window.contentView?.layoutSubtreeIfNeeded()

        let identities = slider.nativeSliderIdentityByColor
        let cellIdentities = slider.nativeSliderCellIdentityByColor
        let beforeCenters = slider.debugRenderedColorBoundaryCenters
        let beforeSegments = slider.debugRenderedColorTrackSegments

        slider.setTrackingColorForTesting(.red)
        slider.applyRawThumbValueForTesting(12.6, after: .red)

        XCTAssertEqual(slider.configuration.redUpperBound, 15)
        XCTAssertEqual(slider.nativeSliderIdentityByColor, identities)
        XCTAssertEqual(slider.nativeSliderCellIdentityByColor, cellIdentities)
        XCTAssertEqual(slider.thumbIdentitySet.count, 3)

        let afterState = try XCTUnwrap(slider.debugThumbStates.first(where: { $0.color == .red }))
        let afterCenter = try XCTUnwrap(slider.debugRenderedColorBoundaryCenters[.red])
        XCTAssertEqual(afterCenter, afterState.knobMidX, accuracy: 0.01)
        let beforeRedCenter = try XCTUnwrap(beforeCenters[.red])
        let beforeOrangeCenter = try XCTUnwrap(beforeCenters[.orange])
        let beforeYellowCenter = try XCTUnwrap(beforeCenters[.yellow])
        let afterOrangeCenter = try XCTUnwrap(slider.debugRenderedColorBoundaryCenters[.orange])
        let afterYellowCenter = try XCTUnwrap(slider.debugRenderedColorBoundaryCenters[.yellow])
        XCTAssertNotEqual(afterCenter, beforeRedCenter)
        XCTAssertEqual(afterOrangeCenter, beforeOrangeCenter, accuracy: 0.01)
        XCTAssertEqual(afterYellowCenter, beforeYellowCenter, accuracy: 0.01)

        let afterSegments = slider.debugRenderedColorTrackSegments
        XCTAssertNotEqual(afterSegments, beforeSegments)
        XCTAssertTrue(afterSegments.contains { $0.color == .red && $0.frame.maxX <= afterCenter + 0.01 })
        XCTAssertFalse(afterSegments.contains { $0.color == .red && $0.frame.minX < afterCenter - 0.01 && $0.frame.maxX > afterCenter + 0.01 })
    }

    func testFirstSnapRenderStateStaysSynchronizedForEveryBoundary() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(slider)
        window.contentView?.layoutSubtreeIfNeeded()
        let identities = slider.nativeSliderIdentityByColor
        let cellIdentities = slider.nativeSliderCellIdentityByColor

        for (color, rawValue) in [
            (QuotaProgressColor.red, 12.6),
            (.orange, 32.6),
            (.yellow, 57.6)
        ] {
            let oldCenter = try XCTUnwrap(slider.debugRenderedColorBoundaryCenters[color])
            slider.setTrackingColorForTesting(color)
            slider.applyRawThumbValueForTesting(rawValue, after: color)

            let state = try XCTUnwrap(slider.debugThumbStates.first(where: { $0.color == color }))
            let renderedCenter = try XCTUnwrap(slider.debugRenderedColorBoundaryCenters[color])
            XCTAssertEqual(renderedCenter, state.knobMidX, accuracy: 0.01)
            XCTAssertNotEqual(renderedCenter, oldCenter)
            XCTAssertEqual(slider.nativeSliderIdentityByColor, identities)
            XCTAssertEqual(slider.nativeSliderCellIdentityByColor, cellIdentities)
            XCTAssertTrue(slider.debugRenderedColorTrackSegments.contains {
                $0.color == color && $0.frame.minY == slider.debugNativeTrackRect.minY &&
                    $0.frame.height == slider.debugNativeTrackRect.height
            })
        }
    }

    func testNativeKnobAndColorTrackStayOnFivePercentStopsDuringTracking() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(slider)
        window.contentView?.layoutSubtreeIfNeeded()

        slider.setTrackingColorForTesting(.red)
        slider.setNativeSliderPresentationValueForTesting(12.6, after: .red)
        slider.applyRawThumbValueForTesting(12.6, after: .red)

        let nativeCenter = try XCTUnwrap(slider.debugThumbStates.first(where: { $0.color == .red })?.knobMidX)
        let semanticCenter = try XCTUnwrap(slider.debugRenderedColorBoundaryCenters[.red])
        XCTAssertEqual(nativeCenter, semanticCenter, accuracy: 0.01)
        XCTAssertEqual(slider.configuration.redUpperBound, 15)
        XCTAssertEqual(slider.debugThumbStates.first(where: { $0.color == .red })?.value ?? -1, 15, accuracy: 0.01)
        XCTAssertEqual(slider.nativeThumbSliders.count, 3)
        XCTAssertTrue(slider.debugRenderedColorTrackSegments.contains {
            $0.color == .red && abs($0.frame.maxX - semanticCenter) <= 0.01
        })
    }

    func testOneNativeKnobPerBoundaryRemainsVisibleDuringTracking() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(slider)
        window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertEqual(slider.nativeThumbSliders.count, slider.thumbCount)
        XCTAssertEqual(slider.subviews.compactMap { $0 as? NSSlider }.count, slider.thumbCount)
        XCTAssertTrue(slider.debugNativeSliderAlphaByColor.values.allSatisfy { $0 == 1 })

        slider.setTrackingColorForTesting(.orange)
        XCTAssertEqual(slider.debugNativeSliderAlphaByColor[.red], 1)
        XCTAssertEqual(slider.debugNativeSliderAlphaByColor[.orange], 1)
        XCTAssertEqual(slider.debugNativeSliderAlphaByColor[.yellow], 1)
        XCTAssertEqual(slider.subviews.compactMap { $0 as? NSSlider }.count, slider.thumbCount)

        slider.setTrackingColorForTesting(nil)
        XCTAssertTrue(slider.debugNativeSliderAlphaByColor.values.allSatisfy { $0 == 1 })
    }

    /// Overriding a cell's drawing methods silently turns off the Liquid Glass
    /// knob, so the visible slider must keep the stock cell and still show the
    /// quota colours without the native bar on top.
    func testVisibleSliderHidesNativeBarAndKeepsStockGlassCell() throws {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(slider)
        window.orderFrontRegardless()
        defer { window.close() }

        let deadline = Date().addingTimeInterval(3)
        while !slider.debugNativeSliderBarIsSuppressed, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        XCTAssertTrue(slider.debugNativeSliderBarIsSuppressed)
        if #available(macOS 26.0, *) {
            XCTAssertTrue(slider.nativeThumbSliders.allSatisfy { $0.cell.map { type(of: $0) == NSSliderCell.self } ?? false })
            // Clicks must land where a stock slider takes them: its inner view on
            // macOS 27, the slider itself on macOS 26. Overriding mouseDown makes
            // macOS 27 return the slider itself and use another animation.
            let state = try XCTUnwrap(slider.debugThumbStates.first)
            let point = slider.convert(NSPoint(x: state.knobMidX, y: state.knobMidY), to: slider.superview)
            let hitView = try XCTUnwrap(slider.hitTest(point))
            let stock = NSSlider(frame: slider.nativeThumbSliders[0].frame)
            window.contentView?.addSubview(stock)
            window.contentView?.layoutSubtreeIfNeeded()
            let stockHitView = try XCTUnwrap(stock.hitTest(NSPoint(x: stock.frame.midX, y: stock.frame.midY)))
            XCTAssertEqual(hitView is NSSlider, stockHitView is NSSlider)
            XCTAssertTrue(hitView.isDescendant(of: slider.nativeThumbSliders[0]))
        }
    }

    func testTrackingMovesOnlyByFivePercent() {
        let slider = QuotaColorThresholdSlider(configuration: .default)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(slider)
        let orangeIndex = slider.nativeSliderBoundaryColors.firstIndex(of: .orange)!
        let orangeSlider = slider.nativeThumbSliders[orangeIndex]
        slider.beginTrackingForTesting(.orange)

        slider.applyRawThumbValueForTesting(37.6, after: .orange)

        XCTAssertEqual(slider.configuration.orangeUpperBound, 40)
        XCTAssertEqual(orangeSlider.doubleValue, 40, accuracy: 0.01)
        slider.finishTrackingForTesting(.orange)
        XCTAssertEqual(orangeSlider.doubleValue, 40, accuracy: 0.01)
    }

    func testClickingTrackMovesOnceToNearestStop() throws {
        // Clicks land between stops, one step and several steps away. Sending an
        // event directly leaves NSApp.currentEvent unrelated to the click.
        let clicks: [(Double, QuotaProgressColor, Int, Bool)] = [
            (16.3, .red, 15, true), (84.7, .yellow, 85, true), (99.9, .yellow, 95, true),
            (16.3, .red, 15, false), (84.7, .yellow, 85, false)
        ]
        for (percent, color, stop, queued) in clicks {
            let (window, slider) = makeVisibleSlider()
            defer { window.close() }
            var changes: [Int?] = []
            slider.onChange = { changes.append($0.boundary(after: color)) }
            let point = try trackPoint(at: percent, in: slider)

            try sendMouse(.leftMouseDown, at: point, in: window, queued: queued)
            spinEvents(for: 0.05)
            try sendMouse(.leftMouseUp, at: point, in: window, queued: queued)
            spinEvents(for: 0.35)

            let state = try XCTUnwrap(slider.debugThumbStates.first { $0.color == color })
            XCTAssertEqual(state.value, Double(stop), accuracy: 0.01, "clicked at \(percent)%")
            XCTAssertEqual(state.knobMidX, slider.debugScaleGeometryTickCenters[stop] ?? -2, accuracy: 0.01)
            XCTAssertEqual(changes, [stop], "clicked at \(percent)%, queued: \(queued)")
            XCTAssertEqual(slider.configuration.boundary(after: color), stop)
            slider.teardown()
        }
    }

    func testClickingTrackThenDraggingStopsAtEveryCrossedTick() throws {
        try XCTSkipUnless(stockSliderFollowsSimulatedDrag(), "This system's stock NSSlider ignores simulated drags")
        let (window, slider) = makeVisibleSlider()
        defer { window.close() }
        var changes: [Int] = []
        slider.onChange = { changes.append($0.yellowUpperBound) }

        try sendMouse(.leftMouseDown, at: trackPoint(at: 80, in: slider), in: window)
        spinEvents(for: 0.4)
        for percent in [77.0, 74, 71, 68] {
            try sendMouse(.leftMouseDragged, at: trackPoint(at: percent, in: slider), in: window)
            spinEvents(for: 0.03)
        }
        try sendMouse(.leftMouseUp, at: trackPoint(at: 68, in: slider), in: window)
        spinEvents(for: 0.35)

        XCTAssertEqual(slider.configuration.yellowUpperBound, 70)
        XCTAssertEqual(changes, [80, 75, 70])
        slider.teardown()
    }

    /// macOS 26 sliders move on a simulated click but not on a simulated drag.
    private func stockSliderFollowsSimulatedDrag() throws -> Bool {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let stock = NSSlider(value: 80, minValue: 0, maxValue: 100, target: nil, action: nil)
        stock.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(stock)
        window.orderFrontRegardless()
        spinEvents(for: 0.05)
        let y = stock.frame.midY
        try sendMouse(.leftMouseDown, at: NSPoint(x: 350, y: y), in: window)
        spinEvents(for: 0.4)
        for x in [320.0, 290, 260] {
            try sendMouse(.leftMouseDragged, at: NSPoint(x: x, y: y), in: window)
            spinEvents(for: 0.03)
        }
        try sendMouse(.leftMouseUp, at: NSPoint(x: 260, y: y), in: window)
        spinEvents(for: 0.1)
        return stock.doubleValue < 70
    }

    func testExternalConfigurationDuringPressSurvivesRelease() throws {
        let (window, slider) = makeVisibleSlider()
        defer { window.close() }
        var changes: [Int] = []
        slider.onChange = { changes.append($0.redUpperBound) }
        let point = try trackPoint(at: 10, in: slider)

        try sendMouse(.leftMouseDown, at: point, in: window)
        spinEvents(for: 0.1)
        slider.configuration = .default.settingBoundary(after: .red, to: 20)
        spinEvents(for: 0.1)
        try sendMouse(.leftMouseUp, at: point, in: window)
        spinEvents(for: 0.35)

        XCTAssertEqual(slider.configuration.redUpperBound, 20)
        XCTAssertEqual(slider.debugThumbStates.first?.value ?? -1, 20, accuracy: 0.01)
        XCTAssertEqual(changes, [])
        slider.teardown()
    }

    func testDraggingAfterExternalConfigurationStillCommitsUserValue() {
        let (window, slider) = makeVisibleSlider()
        defer { window.close() }
        slider.beginTrackingForTesting(.red)
        slider.configuration = .default.settingBoundary(after: .red, to: 20)
        slider.finishTrackingForTesting(.red)
        XCTAssertEqual(slider.configuration.redUpperBound, 20)

        slider.beginTrackingForTesting(.red)
        slider.configuration = .default.settingBoundary(after: .red, to: 10)
        slider.applyRawThumbValueForTesting(15, after: .red)
        slider.finishTrackingForTesting(.red)
        XCTAssertEqual(slider.configuration.redUpperBound, 15)
        slider.teardown()
    }

    private let afterLanding = QuotaColorThresholdSlider.landingTime + 0.1

    private func makeVisibleSlider() -> (NSWindow, QuotaColorThresholdSlider) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 460, height: 100), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(slider)
        window.orderFrontRegardless()
        window.contentView?.layoutSubtreeIfNeeded()
        spinEvents(for: 0.05)
        return (window, slider)
    }

    private func trackPoint(at percent: Double, in slider: QuotaColorThresholdSlider) throws -> NSPoint {
        let minimum = try XCTUnwrap(slider.debugScaleGeometryTickCenters[0])
        let maximum = try XCTUnwrap(slider.debugScaleGeometryTickCenters[100])
        let x = minimum + (maximum - minimum) * percent / 100
        return slider.convert(NSPoint(x: x, y: slider.debugNativeTrackRect.midY), to: nil)
    }

    /// Dispatches through NSApp, as real clicks do: calling the slider's own
    /// mouseDown would bypass the native inner view.
    private func sendMouse(_ type: NSEvent.EventType, at point: NSPoint, in window: NSWindow, queued: Bool = true) throws {
        let event = try XCTUnwrap(NSEvent.mouseEvent(
            with: type,
            location: point,
            modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: window.windowNumber,
            context: nil,
            eventNumber: 1,
            clickCount: 1,
            pressure: type == .leftMouseUp ? 0 : 1
        ))
        if queued { NSApp.postEvent(event, atStart: false) } else { NSApp.sendEvent(event) }
    }

    private func spinEvents(for duration: TimeInterval) {
        let deadline = Date().addingTimeInterval(duration)
        while Date() < deadline {
            if let event = NSApp.nextEvent(matching: .any, until: Date().addingTimeInterval(0.01), inMode: .default, dequeue: true) {
                NSApp.sendEvent(event)
            }
        }
    }

    func testPersistentSliderIdentitySurvivesResizeAndEnabledColorReconciliation() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 700, height: 120),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 20, y: 40, width: 620, height: 34)
        window.contentView?.addSubview(slider)
        window.contentView?.layoutSubtreeIfNeeded()
        let initialIDs = slider.nativeSliderIdentityByColor
        let initialCellIDs = slider.nativeSliderCellIdentityByColor

        slider.frame.size.width = 260
        window.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(slider.nativeSliderIdentityByColor, initialIDs)
        XCTAssertEqual(slider.nativeSliderCellIdentityByColor, initialCellIDs)
        XCTAssertEqual(slider.nativeThumbSliders.count, 3)
        XCTAssertEqual(slider.subviews.compactMap { $0 as? NSSlider }.count, 3)
        XCTAssertEqual(slider.debugCustomColorTrackRect, slider.debugNativeTrackRect)

        slider.configuration = slider.configuration.settingEnabled(.orange, to: false)
        XCTAssertEqual(slider.nativeThumbSliders.count, 2)
        XCTAssertEqual(slider.subviews.compactMap { $0 as? NSSlider }.count, 2)
        XCTAssertEqual(slider.nativeSliderBoundaryColors, [.red, .yellow])
        XCTAssertEqual(slider.nativeSliderIdentityByColor[.red], initialIDs[.red])
        XCTAssertEqual(slider.nativeSliderIdentityByColor[.yellow], initialIDs[.yellow])
        XCTAssertEqual(slider.nativeSliderCellIdentityByColor[.red], initialCellIDs[.red])
        XCTAssertEqual(slider.nativeSliderCellIdentityByColor[.yellow], initialCellIDs[.yellow])

        slider.configuration = slider.configuration.settingEnabled(.orange, to: true)
        XCTAssertEqual(slider.nativeThumbSliders.count, 3)
        XCTAssertEqual(slider.subviews.compactMap { $0 as? NSSlider }.count, 3)
        XCTAssertEqual(slider.nativeSliderIdentityByColor[.red], initialIDs[.red])
        XCTAssertEqual(slider.nativeSliderIdentityByColor[.yellow], initialIDs[.yellow])
        XCTAssertNotEqual(slider.nativeSliderIdentityByColor[.orange], initialIDs[.orange])
        XCTAssertEqual(slider.nativeSliderCellIdentityByColor[.red], initialCellIDs[.red])
        XCTAssertEqual(slider.nativeSliderCellIdentityByColor[.yellow], initialCellIDs[.yellow])
        XCTAssertNotEqual(slider.nativeSliderCellIdentityByColor[.orange], initialCellIDs[.orange])
    }

    func testResetButtonUsesStandardRoundedStyle() {
        let button = NSButton()
        DashboardMenuPage.configureQuotaColorResetButton(button)
        XCTAssertEqual(button.controlSize, .regular)
        XCTAssertEqual(button.bezelStyle, .rounded)
        XCTAssertTrue(button.isEnabled)
    }

    func testPersistentNativeSlidersRouteBoundaryHitsToExactChild() {
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 460, height: 100),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        let slider = QuotaColorThresholdSlider(configuration: .default)
        slider.frame = NSRect(x: 20, y: 30, width: 420, height: 34)
        window.contentView?.addSubview(slider)
        window.contentView?.layoutSubtreeIfNeeded()

        XCTAssertTrue(slider.acceptsFirstMouse(for: nil))
        XCTAssertEqual(slider.nativeThumbSliders.count, 3)
        XCTAssertEqual(slider.subviews.compactMap { $0 as? NSSlider }.count, 3)
        XCTAssertTrue(slider.nativeThumbSliders.allSatisfy { $0.acceptsFirstMouse(for: nil) })

        for state in slider.debugThumbStates {
            guard let index = slider.nativeSliderBoundaryColors.firstIndex(of: state.color) else {
                return XCTFail("Missing native slider for \(state.color)")
            }
            let hit = slider.hitTest(slider.convert(NSPoint(x: state.knobMidX, y: state.knobMidY), to: slider.superview))
            XCTAssertTrue(hit?.isDescendant(of: slider.nativeThumbSliders[index]) ?? false)
        }

        let emptyTrackPoint = NSPoint(x: slider.bounds.maxX - 2, y: slider.bounds.midY)
        XCTAssertTrue(emptyTrackPoint.x > slider.debugThumbStates.last!.knobMidX)
        XCTAssertTrue(slider.hitTest(slider.convert(emptyTrackPoint, to: slider.superview))?.isDescendant(of: slider.nativeThumbSliders.last!) ?? false)
    }

    private func assertTickCenters(
        _ actual: [Int: CGFloat],
        match expected: [Int: CGFloat],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.keys.sorted(), expected.keys.sorted(), file: file, line: line)
        for value in actual.keys.sorted() {
            guard let actualCenter = actual[value], let expectedCenter = expected[value] else { continue }
            XCTAssertEqual(actualCenter, expectedCenter, accuracy: 0.01, file: file, line: line)
        }
    }

    private func assertTickCenterSequence(
        _ actual: [CGFloat],
        match expected: [CGFloat],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(actual.count, expected.count, file: file, line: line)
        for (actualCenter, expectedCenter) in zip(actual, expected) {
            XCTAssertEqual(actualCenter, expectedCenter, accuracy: 0.01, file: file, line: line)
        }
    }
}

private extension Array {
    subscript(safe index: Index) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
