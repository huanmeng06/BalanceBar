import AppKit
import QuartzCore

/// Small rounded controls can reveal themselves using their own background.
protocol DashboardRevealBackgroundTarget: AnyObject {}

protocol SettingsRowAccessoryLayout: AnyObject {
    func updateAvailableRowWidth(_ width: CGFloat)
    var allowsTextDrivenDedicatedRow: Bool { get }
    /// Minimum width the labels column needs to remain beside this accessory.
    /// Zero means the accessory never requests a dedicated row for label space.
    var minimumInlineLabelWidth: CGFloat { get }
    /// Uncompressed width of the accessory in its current orientation.
    /// Horizontal: sum of children natural widths + spacing.
    /// Vertical: max of children natural widths.
    var naturalAccessoryWidth: CGFloat { get }
}

extension SettingsRowAccessoryLayout {
    var allowsTextDrivenDedicatedRow: Bool { false }
}

/// Compatibility rows stack for `makeSettingsSection`. Production pages use
/// `SettingsSectionView`; this keeps the older factory's live card-height
/// constraint in sync with visible row intrinsic height so a window-sized
/// contentView cannot stretch the first row.
private final class CompatibilitySettingsRowsStackView: NSStackView {
    var cardHeightConstraint: NSLayoutConstraint?
    var separators: [NSView] = []
    var rowHeight: ((NSView) -> CGFloat?)?

    override func layout() {
        super.layout()
        syncCardHeight(relayout: false)
    }

    func syncCardHeight(relayout: Bool = true) {
        guard let constraint = cardHeightConstraint else { return }
        let height = DashboardSettingsComponents.settingsSectionIntrinsicHeight(
            rowsStack: self,
            separators: separators,
            rowHeight: rowHeight,
            relayout: relayout
        )
        guard height > 0, abs(constraint.constant - height) > 0.5 else { return }
        constraint.constant = height
    }
}

enum DashboardSettingsLayoutMetrics {
    /// Always-0 sentinels. The legacy preferred-row-height, wrapping-cache,
    /// card-height, and control-fitting engines have been removed; these
    /// counters exist so tests can prove those paths no longer run.
    static var textLineMeasurements = 0
    static var preferredHeightMeasurements = 0
    static var cardHeightMeasurements = 0
    static var controlFittingMeasurements = 0

    static func reset() {
        textLineMeasurements = 0
        preferredHeightMeasurements = 0
        cardHeightMeasurements = 0
        controlFittingMeasurements = 0
    }
}

enum DashboardSettingsComponents {
    static let settingsSectionSpacing: CGFloat = 28
    static func invalidateHostedSettingsRowHeight(for view: NSView) {
        var current: NSView? = view
        var passedSection = false
        while let candidate = current {
            candidate.invalidateIntrinsicContentSize()
            candidate.needsLayout = true
            if candidate is SettingsSectionView {
                passedSection = true
            }
            if passedSection,
               candidate.identifier == DashboardPageSearch.globalSearchGroupIdentifier {
                candidate.superview?.invalidateIntrinsicContentSize()
                candidate.superview?.needsLayout = true
                break
            }
            current = candidate.superview
        }
    }
    static let settingsSeparatorHeight: CGFloat = 1
    static let standardRowHeight: CGFloat = 62
    static let settingsRowContentControlSpacing: CGFloat = 12
    // This is an inclusive placement budget, not a text truncation limit.
    // Text fields remain uncapped; a fifth natural line moves the control
    // below the complete content.
    static let settingsTextLineReflowThreshold = 4
    static let settingsTitleMaximumNumberOfLines = 0
    static let settingsSubtitleMaximumNumberOfLines = 0

    /// Word wrapping for every language. The text system's line breaking already
    /// breaks CJK text between characters, and unlike character wrapping it keeps
    /// closing punctuation off line starts, opening quotes off line ends, Latin
    /// words (Claude, BalanceBar) whole, and non-breaking-space groups (`0.0 pt`)
    /// together. Measured line counts match character wrapping for CJK copy.
    static func settingsSubtitleLineBreakMode(for subtitle: String) -> NSLineBreakMode {
        .byWordWrapping
    }

    /// Semantic subtitles use word wrapping so AppKit honors the invisible
    /// non-breaking layout tokens inside marked ranges. CJK text still gets
    /// character-boundary opportunities from Unicode's line-break engine;
    /// the marker ranges provide the stronger group-boundary behavior.
    static func settingsSubtitleLineBreakMode(
        for subtitle: LocalizedSubtitle
    ) -> NSLineBreakMode {
        return .byWordWrapping
    }

    /// Builds the text used by AppKit for one subtitle layout pass. The
    /// source ranges come from the localization resource and remain valid for
    /// any language or key that uses the shared semantic marker contract.
    static func subtitleDisplayText(
        _ subtitle: LocalizedSubtitle,
        constrainedTo width: CGFloat,
        font: NSFont
    ) -> String {
        guard width > 0 else { return subtitle.text }
        let source = subtitle.text as NSString
        var replacements: [(range: NSRange, text: String)] = []

        for semanticRange in subtitle.lineBreakBeforeSemanticGroups {
            guard sourceRangeIsValid(semanticRange, in: source),
                  subtitle.semanticGroups.contains(where: { $0 == semanticRange }),
                  let breakRange = lineBreakRange(before: semanticRange, in: source) else {
                continue
            }
            replacements.append((breakRange, "\n"))
        }

        for semanticRange in subtitle.semanticGroups {
            guard sourceRangeIsValid(semanticRange, in: source) else { continue }
            let groupText = source.substring(with: semanticRange)
            let groupWidth = groupText.size(withAttributes: [.font: font]).width
            if groupWidth <= width + 0.5 {
                replacements.append((
                    semanticRange,
                    nonBreakingSemanticText(groupText)
                ))
            } else {
                for atomicRange in subtitle.atomicGroups where contains(
                    semanticRange,
                    inner: atomicRange
                ) {
                    guard sourceRangeIsValid(atomicRange, in: source) else { continue }
                    replacements.append((
                        atomicRange,
                        nonBreakingAtomicText(source.substring(with: atomicRange))
                    ))
                }
            }
        }

        for atomicRange in subtitle.atomicGroups {
            guard sourceRangeIsValid(atomicRange, in: source),
                  !subtitle.semanticGroups.contains(where: {
                      contains($0, inner: atomicRange)
                  }) else {
                continue
            }
            replacements.append((
                atomicRange,
                nonBreakingAtomicText(source.substring(with: atomicRange))
            ))
        }

        guard !replacements.isEmpty else { return subtitle.text }
        let rendered = NSMutableString(string: subtitle.text)
        for replacement in replacements.sorted(by: { lhs, rhs in
            if lhs.range.location == rhs.range.location {
                return lhs.range.length > rhs.range.length
            }
            return lhs.range.location > rhs.range.location
        }) {
            guard replacement.range.location >= 0,
                  NSMaxRange(replacement.range) <= rendered.length else {
                continue
            }
            rendered.replaceCharacters(in: replacement.range, with: replacement.text)
        }
        return rendered as String
    }

    static func makeSubtitleLabel(_ subtitle: LocalizedSubtitle) -> NSTextField {
        let label = SettingsSemanticSubtitleLabel(frame: .zero)
        label.setLocalizedSubtitle(subtitle)
        return label
    }

    static func updateSubtitleLabel(
        _ label: NSTextField?,
        with subtitle: LocalizedSubtitle
    ) {
        // Page refreshes resend every subtitle. Re-invalidating an unchanged row
        // re-solves its wrapping layout, which dominated entering Settings search.
        if let semanticLabel = label as? SettingsSemanticSubtitleLabel {
            guard semanticLabel.localizedSubtitle != subtitle else { return }
            semanticLabel.setLocalizedSubtitle(subtitle)
        } else {
            guard label?.stringValue != subtitle.text else { return }
            label?.stringValue = subtitle.text
        }
        label?.invalidateIntrinsicContentSize()
        label?.superview?.needsLayout = true
        notifySettingsRowContentChanged(label)
    }

    static func notifySettingsRowContentChanged(_ view: NSView?) {
        var ancestor = view
        while let current = ancestor {
            if let row = current as? SettingsRowView {
                row.invalidateAfterContentChange()
                return
            }
            ancestor = current.superview
        }
        view?.invalidateIntrinsicContentSize()
        view?.needsLayout = true
        view?.superview?.needsLayout = true
    }

    private static func sourceRangeIsValid(_ range: NSRange, in source: NSString) -> Bool {
        range.location >= 0 && range.length > 0 && NSMaxRange(range) <= source.length
    }

    private static func contains(_ outer: NSRange, inner: NSRange) -> Bool {
        outer.location <= inner.location && NSMaxRange(inner) <= NSMaxRange(outer)
    }

    private static func lineBreakRange(
        before range: NSRange,
        in source: NSString
    ) -> NSRange? {
        guard range.location > 0 else {
            return NSRange(location: range.location, length: 0)
        }

        let prefix = source.substring(to: range.location)
        var whitespaceLength = 0
        for character in prefix.reversed() {
            guard isSubtitleWhitespace(character) else { break }
            whitespaceLength += character.utf16.count
        }
        if whitespaceLength > 0 {
            return NSRange(
                location: range.location - whitespaceLength,
                length: whitespaceLength
            )
        }
        return NSRange(location: range.location, length: 0)
    }

    private static func nonBreakingSemanticText(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        for character in characters {
            if !result.isEmpty {
                result.append("\u{2060}")
            }
            if isSubtitleWhitespace(character) {
                result.append("\u{00A0}")
                continue
            }
            result.append(character)
        }
        return result
    }

    private static func nonBreakingAtomicText(_ text: String) -> String {
        let characters = Array(text)
        var result = ""
        for character in characters {
            if !result.isEmpty {
                result.append("\u{2060}")
            }
            if isSubtitleWhitespace(character) {
                result.append("\u{00A0}")
                continue
            }
            result.append(character)
        }
        return result
    }

    private static func isSubtitleWhitespace(_ character: Character) -> Bool {
        character == "\u{00A0}" || character.unicodeScalars.allSatisfy {
            CharacterSet.whitespacesAndNewlines.contains($0)
        }
    }

    struct PopUpItem {
        let title: String
        let representedObject: Any?

        init(title: String, representedObject: Any? = nil) {
            self.title = title
            self.representedObject = representedObject
        }
    }

    /// Settings sections stack only. Page-level `NSScrollView` chrome, the
    /// 52pt viewport inset, and the 34pt document width contract belong to
    /// `DashboardScrollablePageViewController`.
    static func makeSettingsPageContent(_ sections: [NSView], stack: NSStackView = NSStackView()) -> NSStackView {
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = settingsSectionSpacing
        stack.distribution = .gravityAreas
        stack.translatesAutoresizingMaskIntoConstraints = false
        // Horizontal width belongs to the scroll document, not to whichever
        // arranged section happens to have the widest intrinsic content. This
        // keeps a page stable when rows are hidden or revealed in place.
        stack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        stack.setContentCompressionResistancePriority(.required, for: .horizontal)
        stack.setContentHuggingPriority(.required, for: .vertical)
        stack.setContentCompressionResistancePriority(.required, for: .vertical)
        stack.setHuggingPriority(.required, for: .vertical)
        stack.setClippingResistancePriority(.required, for: .vertical)
        for section in sections {
            // Top gravity keeps leftover height below the last card instead of
            // opening a gravity gap between sections.
            stack.addView(section, in: .top)
            section.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
            section.setContentHuggingPriority(.defaultLow, for: .horizontal)
            section.setContentCompressionResistancePriority(.required, for: .horizontal)
            section.setContentHuggingPriority(.required, for: .vertical)
            section.setContentCompressionResistancePriority(.required, for: .vertical)
        }
        return stack
    }

    static func makeSettingsPageContent(groups: [[NSView]]) -> NSView {
        let stack = makeSettingsPageContent(groups.flatMap { $0 })
        for group in groups {
            for card in group.dropLast() { stack.setCustomSpacing(12, after: card) }
        }
        return stack
    }

    @discardableResult
    static func reveal(
        _ target: NSView, matching query: String? = nil, kind: DashboardSettingsIndex.Entry.Kind = .setting,
        reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    ) -> NSView? {
        guard kind != .page else { return nil }
        target.window?.layoutIfNeeded()
        let highlightsOwnBackground = target is DashboardRevealBackgroundTarget
        let section = target as? SettingsSectionView
        let settingRow = kind == .setting ? enclosingRevealRow(for: target) : nil
        let (title, labels) = revealTextFields(in: settingRow ?? target, kind: kind)
        let words = query.map(DashboardSettingsIndex.words) ?? []
        var matches = highlightsOwnBackground ? []
            : revealTextMatches(title: title, labels: labels, words: words)
        guard let scrollView = DashboardPageScrollPosition.outermostScrollView(containing: target),
              let document = scrollView.documentView else { return nil }
        let revealTitle = kind == .group ? title : nil
        let revealCopy = kind == .setting ? nil : matches.first
        let rect: NSRect
        if let revealTitle {
            rect = revealTitle.convert(revealTitle.bounds, to: document)
        } else if let revealCopy {
            rect = revealCopy.label.convert(revealCopy.rects[0], to: document)
        } else {
            rect = target.convert(target.bounds, to: document)
        }
        let viewport = scrollView.contentView.bounds.height
        let margin = max(0, (viewport - rect.height) / 2)
        let viewportRect = NSRect(
            x: rect.minX, y: document.isFlipped ? rect.minY - margin : rect.maxY + margin - viewport,
            width: rect.width, height: min(viewport, rect.height + 2 * margin)
        )
        if revealTitle != nil || revealCopy != nil {
            let offset = DashboardScrollGeometry(scrollView: scrollView).visualOffset(for: viewportRect)
            DashboardPageScrollPosition.restore(visualOffsetY: offset, in: scrollView)
        } else {
            document.scrollToVisible(viewportRect)
        }
        guard query != nil else {
            flashRevealHighlight(on: target, reduceMotion: reduceMotion)
            return target
        }
        // Scrolling can trigger a final AppKit layout pass, including wrapped
        // row heights. Measure the marker against the settled labels.
        if !highlightsOwnBackground {
            target.window?.layoutIfNeeded()
            matches = revealTextMatches(title: title, labels: labels, words: words)
        }
        let animationStart = CACurrentMediaTime() + revealHighlightDelay
        if highlightsOwnBackground {
            flashOwnRevealBackground(on: target, startingAt: animationStart, reduceMotion: reduceMotion)
            return target
        }
        let highlightOwner: NSView
        if kind == .setting {
            highlightOwner = settingRow ?? target
            flashRevealHighlight(on: highlightOwner, startingAt: animationStart, reduceMotion: reduceMotion)
        } else {
            highlightOwner = section?.cardView as NSView? ?? target
            removeRevealHighlight(from: highlightOwner)
        }
        flashRevealMarkers(matches, ownedBy: highlightOwner, startingAt: animationStart, reduceMotion: reduceMotion)
        return highlightOwner
    }

    private static func enclosingRevealRow(for target: NSView) -> NSView? {
        var view: NSView? = target
        while let candidate = view, !(candidate is SettingsSectionCardView) {
            if candidate is SettingsRowView || candidate is MenuDedicatedControlRow {
                return candidate
            }
            view = candidate.superview
        }
        return nil
    }

    /// `part` is the area of `row` to mark instead of the whole row. The mark still spans the card's width.
    static func flashRevealHighlight(
        on row: NSView, part: NSRect? = nil, startingAt start: CFTimeInterval? = nil,
        reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    ) {
        let card = row as? SettingsSectionCardView ?? row.superview as? SettingsSectionCardView
        let visibleRows = card?.arrangedSubviews.filter {
            !$0.isHidden && ($0 as? NSBox)?.boxType != .separator
        } ?? []
        if let card, row !== card, !visibleRows.contains(where: { $0 === row }) { return }
        row.wantsLayer = true
        guard let layer = row.layer else { return }
        removeRevealHighlight(from: row)

        let border = SettingsSectionView.borderWidth
        let band = part?.intersection(row.bounds) ?? row.bounds
        let touchesTop = row.isFlipped ? band.minY <= row.bounds.minY + 1 : band.maxY >= row.bounds.maxY - 1
        let touchesBottom = row.isFlipped ? band.maxY >= row.bounds.maxY - 1 : band.minY <= row.bounds.minY + 1
        let first = touchesTop && (row === card || card == nil || row === visibleRows.first)
        let last = touchesBottom && (row === card || card == nil || row === visibleRows.last)
        // The parent layer's geometry determines which edge of its sublayer is up.
        let minYIsTop = layer.isGeometryFlipped
        let insetMinY = (minYIsTop ? first : last) ? border : 0
        let insetMaxY = (minYIsTop ? last : first) ? border : 0
        var corners: CACornerMask = []
        if insetMinY > 0 { corners.formUnion([.layerMinXMinYCorner, .layerMaxXMinYCorner]) }
        if insetMaxY > 0 { corners.formUnion([.layerMinXMaxYCorner, .layerMaxXMaxYCorner]) }

        let highlight = CALayer()
        highlight.name = revealHighlightAnimationKey
        highlight.frame = CGRect(
            x: layer.bounds.minX + border,
            y: layer.bounds.minY + insetMinY + (part == nil ? 0 : band.minY - row.bounds.minY),
            width: max(0, layer.bounds.width - 2 * border),
            height: max(0, (part == nil ? layer.bounds.height : band.height) - insetMinY - insetMaxY)
        )
        highlight.autoresizingMask = part == nil ? [.layerWidthSizable, .layerHeightSizable] : .layerWidthSizable
        if layer.cornerRadius > 0 {
            highlight.cornerRadius = max(layer.cornerRadius, corners.isEmpty ? 0 : SettingsSectionView.cornerRadius - border)
            highlight.maskedCorners = layer.maskedCorners
            highlight.cornerCurve = layer.cornerCurve
        } else {
            highlight.cornerRadius = corners.isEmpty ? 0 : SettingsSectionView.cornerRadius - border
            highlight.maskedCorners = corners
            if let cardLayer = card?.layer { highlight.cornerCurve = cardLayer.cornerCurve }
        }

        let base = NSColor.clear.cgColor
        let accent = revealBackgroundColor(for: row)
        highlight.backgroundColor = reduceMotion ? accent : base
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer.insertSublayer(highlight, at: 0)
        let duration = start == nil ? ordinaryRevealHighlightDuration : revealHighlightDuration
        if !reduceMotion {
            let animation: CAKeyframeAnimation
            if let start {
                animation = revealAnimation(
                    keyPath: "backgroundColor", values: [base, accent, accent, base],
                    on: highlight, startingAt: start
                )
            } else {
                animation = CAKeyframeAnimation(keyPath: "backgroundColor")
                animation.values = [base, accent, base]
                animation.keyTimes = [0, 0.25, 1]
                animation.duration = duration
                animation.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            }
            highlight.add(animation, forKey: revealHighlightAnimationKey)
        }
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + duration) { [weak highlight] in
            highlight?.removeFromSuperlayer()
        }
    }

    private static func flashOwnRevealBackground(on target: NSView, startingAt start: CFTimeInterval, reduceMotion: Bool) {
        guard let layer = target.layer else { return }
        removeRevealHighlight(from: target)
        let base = layer.backgroundColor ?? NSColor.clear.cgColor
        let accent = revealBackgroundColor(for: target, over: NSColor(cgColor: base))
        let animation: CAPropertyAnimation
        if reduceMotion {
            let hold = CABasicAnimation(keyPath: "backgroundColor")
            hold.fromValue = accent
            hold.toValue = accent
            hold.duration = revealHighlightDuration
            hold.beginTime = layer.convertTime(CACurrentMediaTime(), from: nil)
            animation = hold
        } else {
            animation = revealAnimation(
                keyPath: "backgroundColor", values: [base, accent, accent, base], on: layer, startingAt: start
            )
        }
        // Keep the model color owned by the view so completion and cancellation
        // both restore the current appearance, including changes during a pulse.
        layer.add(animation, forKey: revealHighlightAnimationKey)
        let beginTime = animation.beginTime
        DispatchQueue.main.asyncAfter(deadline: .now() + revealHighlightDuration) { [weak layer] in
            guard layer?.animation(forKey: revealHighlightAnimationKey)?.beginTime == beginTime else { return }
            layer?.removeAnimation(forKey: revealHighlightAnimationKey)
        }
    }

    private static func revealBackgroundColor(for target: NSView, over background: NSColor? = nil) -> CGColor {
        var color = NSColor.clear.cgColor
        target.effectiveAppearance.performAsCurrentDrawingAppearance {
            let accent = NSColor.controlAccentColor
            color = (background?.blended(withFraction: 0.24, of: accent)
                ?? accent.withAlphaComponent(0.24)).cgColor
        }
        return color
    }

    static func removeRevealHighlight(from row: NSView?) {
        guard let row else { return }
        row.layer?.removeAnimation(forKey: revealHighlightAnimationKey)
        for layer in revealBackgroundLayers(on: row) {
            layer.removeAllAnimations()
            layer.removeFromSuperlayer()
        }
        revealMarkers(on: row).forEach { $0.removeFromSuperview() }
        objc_setAssociatedObject(row, &revealMarkersKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
    }

    private static func revealBackgroundLayers(on owner: NSView) -> [CALayer] {
        owner.layer?.sublayers?.filter { $0.name == revealHighlightAnimationKey } ?? []
    }

    static let revealHighlightAnimationKey = "settingsRowRevealHighlight"
    static let revealMarkerLayerName = "settingsRevealTextMarker"
    static let ordinaryRevealHighlightDuration: TimeInterval = 0.72
    static let revealHighlightDelay: TimeInterval = 0.35
    private static let revealStrokeDuration: TimeInterval = 0.5
    private static let revealHoldDuration: TimeInterval = 1.2
    private static let revealFadeDuration: TimeInterval = 0.6
    private static let revealAnimationDuration = revealStrokeDuration + revealHoldDuration + revealFadeDuration
    static let revealHighlightDuration = revealHighlightDelay + revealAnimationDuration
    static let revealResizeFadeDuration: TimeInterval = 0.15
    private(set) static var revealBitmapDrawCountForTesting = 0
    private static var revealMarkersKey: UInt8 = 0

    private static func revealAnimation(
        keyPath: String, values: [Any], on layer: CALayer, startingAt start: CFTimeInterval
    ) -> CAKeyframeAnimation {
        let animation = CAKeyframeAnimation(keyPath: keyPath)
        animation.values = values
        animation.keyTimes = [
            0, NSNumber(value: revealStrokeDuration / revealAnimationDuration),
            NSNumber(value: (revealStrokeDuration + revealHoldDuration) / revealAnimationDuration), 1
        ]
        animation.timingFunctions = Array(repeating: CAMediaTimingFunction(name: .easeInEaseOut), count: 3)
        animation.beginTime = layer.convertTime(start, from: nil)
        animation.fillMode = .backwards
        animation.duration = revealAnimationDuration
        return animation
    }

    private static func revealMarkers(on owner: NSView) -> [RevealMarkerView] {
        objc_getAssociatedObject(owner, &revealMarkersKey) as? [RevealMarkerView] ?? []
    }

    private struct RevealTextMatch {
        let label: NSControl
        let rects: [NSRect]
    }

    private static func revealTextFields(
        in target: NSView, kind: DashboardSettingsIndex.Entry.Kind
    ) -> (title: NSControl?, labels: [NSControl]) {
        let title: NSControl?
        let labels: [NSControl?]
        let section = target as? SettingsSectionView
        switch kind {
        case .setting:
            if let row = target as? SettingsRowView {
                title = row.titleLabel
                labels = [title, row.detailLabel]
            } else if let row = target as? MenuDedicatedControlRow {
                title = row.titleLabel
                labels = [title, row.detailLabel]
            } else if let button = target as? NSButton, !(target is NSPopUpButton) {
                title = button
                labels = [title]
            } else {
                // About also indexes key/value rows.
                title = (target as? DashboardAboutKeyValueRow)?.nameLabel
                    ?? (target as? NSTextField)
                labels = [title]
            }
        case .group:
            title = section?.searchGroupTitleLabel ?? section?.headingLabel
            labels = [title]
        case .card:
            title = section?.headingLabel ?? (target as? DashboardSearchTitledView)?.settingsSearchTitleLabel
            labels = [section?.footnoteLabel, section?.footnoteDetailLabel, target as? NSTextField,
                      (target as? DashboardSearchTitledView)?.settingsSearchTitleLabel]
        case .page:
            return (nil, [])
        }
        func visible(_ label: NSControl?) -> NSControl? {
            guard let label, (label as? NSTextField)?.isEditable != true,
                  !label.isHiddenOrHasHiddenAncestor else { return nil }
            return label
        }
        return (visible(title), labels.compactMap(visible))
    }

    private static func revealTextMatches(
        title: NSControl?, labels: [NSControl], words: [String]
    ) -> [RevealTextMatch] {
        guard !words.isEmpty else { return [] }
        func match(in label: NSControl, ranges: [NSRange]) -> RevealTextMatch? {
            let rects = revealTextRects(in: label, ranges: ranges)
            guard !rects.isEmpty else { return nil }
            return RevealTextMatch(label: label, rects: rects)
        }
        let found = labels.compactMap { match(in: $0, ranges: revealRanges(in: $0, words: words)) }
        guard found.isEmpty, let title,
              let fallback = match(in: title, ranges: [NSRange(location: 0, length: revealText(in: title).length)])
        else { return found }
        return [fallback]
    }

    private static func revealText(in label: NSControl) -> NSAttributedString {
        (label as? NSButton)?.attributedTitle ?? label.attributedStringValue
    }

    private static func revealRanges(in label: NSControl, words: [String]) -> [NSRange] {
        DashboardSettingsIndex.matchRanges(
            in: revealText(in: label).string, words: words,
            prefixLength: (label as? NSTextField)?.revealSearchablePrefixLength
        )
    }

    private static func revealTextRects(in label: NSControl, ranges: [NSRange]) -> [NSRect] {
        guard !ranges.isEmpty, let cell = label.cell else { return [] }
        let original = revealText(in: label)
        guard let full = renderRevealText(cell, in: label) else { return [] }
        var rects: [NSRect] = []
        for range in ranges {
            guard let maskedCell = cell.copy() as? NSCell else { continue }
            let maskedText = NSMutableAttributedString(attributedString: original)
            maskedText.addAttribute(.foregroundColor, value: NSColor.clear, range: range)
            if let button = maskedCell as? NSButtonCell {
                button.attributedTitle = maskedText
            } else {
                maskedCell.attributedStringValue = maskedText
            }
            guard let masked = renderRevealText(maskedCell, in: label) else { continue }
            rects += revealInkRects(full: full, masked: masked, in: label)
        }
        return rects
    }


    // The native cell measures and paints with its own insets, fallback fonts,
    // and glyph bearings. Use the native draw for both axes so a glyph that
    // wraps cannot contribute pixels to the neighboring line's marker.
    private static let revealRasterScale: CGFloat = 2

    private static func renderRevealText(_ cell: NSCell, in label: NSControl) -> NSBitmapImageRep? {
        let width = Int(ceil(label.bounds.width * revealRasterScale))
        let height = Int(ceil(label.bounds.height * revealRasterScale))
        guard width > 0, height > 0,
              let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
                  bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                  colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let graphics = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        let context = graphics.cgContext
        context.clear(CGRect(x: 0, y: 0, width: width, height: height))
        context.scaleBy(x: revealRasterScale, y: revealRasterScale)
        if label.isFlipped {
            context.translateBy(x: 0, y: CGFloat(height) / revealRasterScale)
            context.scaleBy(x: 1, y: -1)
        }
        context.translateBy(x: -label.bounds.minX, y: -label.bounds.minY)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: label.isFlipped)
        label.effectiveAppearance.performAsCurrentDrawingAppearance {
            revealBitmapDrawCountForTesting += 1
            cell.drawInterior(withFrame: label.bounds, in: label)
        }
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    private static func revealInkRects(
        full: NSBitmapImageRep, masked: NSBitmapImageRep, in label: NSControl
    ) -> [NSRect] {
        guard let fullBytes = full.bitmapData, let maskedBytes = masked.bitmapData else { return [] }
        let scale = revealRasterScale
        let fontSize = label.font?.pointSize ?? NSFont.systemFontSize
        let maxColumnGap = Int(ceil(fontSize * scale / 2))
        // Small gaps within a glyph (for example, the dot on an “i”) still
        // belong to the same line.
        let maxRowGap = Int(scale)
        var rects: [NSRect] = []
        var firstRow = 0
        var lastRow = -1
        var columns = Array(repeating: 0, count: full.pixelsWide)

        func appendLine() {
            guard lastRow >= firstRow else { return }
            var firstColumn = 0
            var lastColumn = -1
            for column in columns.indices where columns[column] >= 2 {
                if lastColumn < 0 || column - lastColumn - 1 > maxColumnGap {
                    appendSegment()
                    firstColumn = column
                }
                lastColumn = column
            }
            appendSegment()

            func appendSegment() {
                guard lastColumn > firstColumn else { return }
                let top = max(0, CGFloat(firstRow) / scale - 1)
                let bottom = min(label.bounds.height, CGFloat(lastRow + 1) / scale + 1)
                let rect = NSRect(
                    x: label.bounds.minX + CGFloat(firstColumn) / scale,
                    y: label.bounds.minY + (label.isFlipped ? top : label.bounds.height - bottom),
                    width: CGFloat(lastColumn - firstColumn + 1) / scale, height: bottom - top
                ).intersection(label.bounds)
                if !rect.isEmpty { rects.append(rect) }
            }
        }

        for y in 0..<full.pixelsHigh {
            let originalRow = fullBytes + y * full.bytesPerRow
            let maskedRow = maskedBytes + y * masked.bytesPerRow
            var changedColumns: [Int] = []
            for x in 0..<full.pixelsWide {
                let pixel = x * 4
                if (0..<4).contains(where: { abs(Int(originalRow[pixel + $0]) - Int(maskedRow[pixel + $0])) >= 8 }) {
                    changedColumns.append(x)
                }
            }
            // Ignore isolated raster differences before extending a line or segment.
            guard changedColumns.count >= 2 else { continue }
            if lastRow < 0 || y - lastRow - 1 > maxRowGap {
                appendLine()
                columns = Array(repeating: 0, count: full.pixelsWide)
                firstRow = y
            }
            lastRow = y
            for column in changedColumns { columns[column] += 1 }
        }
        appendLine()
        return rects
    }

    private static func flashRevealMarkers(
        _ matches: [RevealTextMatch], ownedBy owner: NSView, startingAt start: CFTimeInterval, reduceMotion: Bool
    ) {
        guard !matches.isEmpty else { return }
        let markers = matches.compactMap { match -> RevealMarkerView? in
            guard let parent = match.label.superview else { return nil }
            let marker = RevealMarkerView(label: match.label, startingAt: start, reduceMotion: reduceMotion)
            marker.install(in: parent, rects: match.rects)
            return marker
        }
        guard let first = markers.first else { return }
        // Resolve the new sibling constraints before observing layout. AppKit
        // can lay out one marker while its sibling still has an initial frame.
        owner.window?.layoutIfNeeded()
        objc_setAssociatedObject(owner, &revealMarkersKey, markers, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        for marker in markers {
            marker.onValidate = { [weak owner] checksAlignment in
                if let owner { validateReveal(on: owner, reduceMotion: reduceMotion, checksAlignment: checksAlignment) }
            }
        }
        first.startValidation()
        DispatchQueue.main.asyncAfter(deadline: .now() + revealHighlightDuration) { [weak owner] in
            markers.forEach { $0.removeFromSuperview() }
            if let owner, revealMarkers(on: owner) == markers {
                objc_setAssociatedObject(owner, &revealMarkersKey, nil, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
            }
        }
    }

    private static func validateReveal(on owner: NSView, reduceMotion: Bool, checksAlignment: Bool) {
        let markers = revealMarkers(on: owner)
        guard let first = markers.first else { return }
        let changes = markers.compactMap { $0.labelChange(checksAlignment: checksAlignment) }
        guard !changes.isEmpty else { return }
        if reduceMotion || changes.contains(.invalidGeometry) {
            removeRevealHighlight(from: owner)
            return
        }
        guard !first.isFading else { return }
        first.isFading = true
        let layers = markers.compactMap(\.layer) + revealBackgroundLayers(on: owner)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for layer in layers {
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.fromValue = layer.presentation()?.opacity ?? layer.opacity
            fade.toValue = 0
            fade.duration = revealResizeFadeDuration
            layer.opacity = 0
            layer.add(fade, forKey: "settingsRevealResizeFade")
        }
        CATransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + revealResizeFadeDuration) { [weak owner] in
            guard let owner, revealMarkers(on: owner) == markers else { return }
            removeRevealHighlight(from: owner)
        }
    }

    final class RevealMarkerView: NSView {
        enum LabelChange {
            case sizeOrText
            case invalidGeometry
        }

        private(set) weak var label: NSControl?
        var onValidate: ((Bool) -> Void)?
        var isFading = false
        private let start: CFTimeInterval
        private let reduceMotion: Bool
        private let initialSize: NSSize
        private let initialText: NSAttributedString
        private weak var initialWindow: NSWindow?
        private weak var initialParent: NSView?
        private var bands: [CAShapeLayer] = []
        private var validationTimer: Timer?

        var isValidatingForTesting: Bool { validationTimer?.isValid == true }

        override var isFlipped: Bool { label?.isFlipped ?? false }
        override var alignmentRectInsets: NSEdgeInsets { label?.alignmentRectInsets ?? .init() }

        init(label: NSControl, startingAt start: CFTimeInterval, reduceMotion: Bool) {
            self.label = label
            self.start = start
            self.reduceMotion = reduceMotion
            initialSize = label.bounds.size
            initialText = NSAttributedString(attributedString: revealText(in: label))
            initialWindow = label.window
            initialParent = label.superview
            super.init(frame: label.frame)
            translatesAutoresizingMaskIntoConstraints = false
            wantsLayer = true
            clipsToBounds = false
            setAccessibilityElement(false)
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        func install(in parent: NSView, rects: [NSRect]) {
            guard let label else { return }
            parent.wantsLayer = true
            label.wantsLayer = true
            parent.addSubview(self, positioned: .below, relativeTo: label)
            NSLayoutConstraint.activate([
                leadingAnchor.constraint(equalTo: label.leadingAnchor),
                trailingAnchor.constraint(equalTo: label.trailingAnchor),
                topAnchor.constraint(equalTo: label.topAnchor),
                bottomAnchor.constraint(equalTo: label.bottomAnchor),
            ])
            installBands(rects, in: label)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func setFrameSize(_ newSize: NSSize) {
            let resized = frame.size != newSize
            super.setFrameSize(newSize)
            if resized { needsLayout = true }
        }

        override func layout() {
            super.layout()
            // Sibling views can still have their previous frames while their
            // parent is laying them out. Validate alignment on the timer.
            onValidate?(false)
        }

        func labelChange(checksAlignment: Bool) -> LabelChange? {
            guard let label, let initialWindow, let initialParent,
                  label.window === initialWindow, label.superview === initialParent,
                  superview === initialParent,
                  !label.isHiddenOrHasHiddenAncestor, label.alphaValue >= 1,
                  label.contentFilters.isEmpty, !checksAlignment || hasAlignedFrame(with: label)
            else { return .invalidGeometry }
            // Backing-pixel rounding can settle after the view is mounted.
            let pixel = 1 / initialWindow.backingScaleFactor
            let resized = abs(label.bounds.width - initialSize.width) > pixel
                || abs(label.bounds.height - initialSize.height) > pixel
            return resized || !initialText.isEqual(to: revealText(in: label))
                ? .sizeOrText : nil
        }

        private func hasAlignedFrame(with label: NSControl) -> Bool {
            // AppKit can round a text field and its constraint-aligned
            // sibling to adjacent backing pixels during the same layout.
            let pixel = 1 / (window?.backingScaleFactor ?? 1)
            return abs(label.frame.minX - frame.minX) <= pixel
                && abs(label.frame.minY - frame.minY) <= pixel
                && abs(label.frame.maxX - frame.maxX) <= pixel
                && abs(label.frame.maxY - frame.maxY) <= pixel
        }

        func startValidation() {
            let timer = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] timer in
                guard let self else {
                    timer.invalidate()
                    return
                }
                self.onValidate?(true)
            }
            validationTimer = timer
            RunLoop.main.add(timer, forMode: .common)
        }

        override func viewDidMoveToSuperview() {
            super.viewDidMoveToSuperview()
            guard superview == nil else { return }
            validationTimer?.invalidate()
            validationTimer = nil
            onValidate = nil
            removeBands()
        }

        private func removeBands() {
            for band in bands {
                band.removeAllAnimations()
                band.removeFromSuperlayer()
            }
            bands.removeAll()
        }

        private func installBands(_ rects: [NSRect], in label: NSControl) {
            guard let layer else { return }
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            defer { CATransaction.commit() }
            for original in rects {
                let band = makeBand(in: layer, for: label)
                var rect = original.offsetBy(dx: -label.bounds.minX, dy: -label.bounds.minY)
                if isFlipped != layer.isGeometryFlipped { rect.origin.y = label.bounds.height - rect.maxY }
                rect = rect.insetBy(dx: -2, dy: 0)
                band.frame = rect
                band.lineWidth = rect.height
                let path = CGMutablePath()
                path.move(to: CGPoint(x: 0, y: rect.height / 2))
                path.addLine(to: CGPoint(x: rect.width, y: rect.height / 2))
                band.path = path
                bands.append(band)
            }
        }

        private func makeBand(in layer: CALayer, for label: NSControl) -> CAShapeLayer {
            let band = CAShapeLayer()
            band.name = revealMarkerLayerName
            band.lineCap = .butt
            label.effectiveAppearance.performAsCurrentDrawingAppearance {
                let dark = label.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                band.strokeColor = NSColor.controlAccentColor.withAlphaComponent(dark ? 0.45 : 0.35).cgColor
            }
            layer.addSublayer(band)
            if !reduceMotion {
                let stroke = CABasicAnimation(keyPath: "strokeEnd")
                stroke.fromValue = 0
                stroke.toValue = 1
                stroke.duration = revealStrokeDuration
                stroke.beginTime = band.convertTime(start, from: nil)
                stroke.fillMode = .backwards
                stroke.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                band.add(stroke, forKey: "strokeEnd")
                band.opacity = 0
                band.add(revealAnimation(
                    keyPath: "opacity", values: [1, 1, 1, 0], on: band, startingAt: start
                ), forKey: "opacity")
            }
            return band
        }
    }

    /// Compatibility facade for tests that still assemble a complete page view
    /// without a page controller. Production pages wrap
    /// `makeSettingsPageContent` in `DashboardScrollablePageViewController`.
    static func makeSettingsPage(_ sections: [NSView]) -> NSView {
        DashboardScrollablePageViewController.makePageView(
            hosting: makeSettingsPageContent(sections)
        )
    }

    static func makeSettingsSection(
        _ title: String,
        rows: [NSView],
        separatorIndices: Set<Int>? = nil,
        rowWidthReference: NSView? = nil,
        rowHeight: ((NSView) -> CGFloat?)? = nil,
        onLayoutCreated: ((NSStackView, NSLayoutConstraint, [NSView]) -> Void)? = nil
    ) -> NSView {
        let heading = NSTextField(labelWithString: title)
        heading.font = SettingsSectionView.headingFont
        heading.setContentHuggingPriority(.required, for: .vertical)
        heading.setContentCompressionResistancePriority(.required, for: .vertical)
        let headingMinHeight = ceil(SettingsSectionView.headingFont.boundingRectForFont.height)
        heading.heightAnchor.constraint(greaterThanOrEqualToConstant: headingMinHeight).isActive = true

        let card = SettingsSectionCardView()
        card.detachesHiddenViews = true
        card.setContentHuggingPriority(.required, for: .vertical)
        card.setContentCompressionResistancePriority(.required, for: .vertical)

        let rowsStack = CompatibilitySettingsRowsStackView()
        rowsStack.orientation = .vertical
        rowsStack.alignment = .leading
        rowsStack.distribution = .fill
        rowsStack.spacing = 0
        rowsStack.translatesAutoresizingMaskIntoConstraints = false
        rowsStack.detachesHiddenViews = true
        rowsStack.setContentHuggingPriority(.required, for: .vertical)
        rowsStack.setContentCompressionResistancePriority(.defaultHigh, for: .vertical)
        rowsStack.rowHeight = rowHeight
        card.addSubview(rowsStack)
        NSLayoutConstraint.activate([
            rowsStack.topAnchor.constraint(equalTo: card.topAnchor),
            rowsStack.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            rowsStack.trailingAnchor.constraint(equalTo: card.trailingAnchor),
            rowsStack.bottomAnchor.constraint(equalTo: card.bottomAnchor)
        ])
        // Exact content height, not a circular card==stack equality. A
        // window-sized contentView would otherwise stretch the first row.
        let cardHeightConstraint = card.heightAnchor.constraint(equalToConstant: 0)
        cardHeightConstraint.priority = NSLayoutConstraint.Priority(rawValue: 999)
        cardHeightConstraint.isActive = true
        rowsStack.cardHeightConstraint = cardHeightConstraint

        var separators: [NSView] = []
        for (index, row) in rows.enumerated() {
            row.translatesAutoresizingMaskIntoConstraints = false
            row.setContentHuggingPriority(.required, for: .vertical)
            row.setContentCompressionResistancePriority(.required, for: .vertical)
            rowsStack.addArrangedSubview(row)
            if let rowWidthReference, row !== rowWidthReference {
                row.widthAnchor.constraint(equalTo: rowWidthReference.widthAnchor).isActive = true
            } else {
                row.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
            }
            let hasFollowingRow = index < rows.count - 1
            let shouldInsertSeparator = hasFollowingRow
                && (separatorIndices?.contains(index) ?? true)
            if shouldInsertSeparator {
                let separator = NSBox()
                separator.boxType = .separator
                separator.translatesAutoresizingMaskIntoConstraints = false
                separator.heightAnchor.constraint(equalToConstant: settingsSeparatorHeight).isActive = true
                rowsStack.addArrangedSubview(separator)
                separator.widthAnchor.constraint(equalTo: rowsStack.widthAnchor).isActive = true
                separators.append(separator)
            }
        }
        rowsStack.separators = separators
        rowsStack.syncCardHeight()

        let section = NSStackView()
        section.orientation = .vertical
        section.alignment = .leading
        section.spacing = SettingsSectionView.headingToCardSpacing
        section.distribution = .gravityAreas
        section.setContentHuggingPriority(.defaultLow, for: .horizontal)
        section.setContentCompressionResistancePriority(.required, for: .horizontal)
        section.setContentHuggingPriority(.required, for: .vertical)
        section.setContentCompressionResistancePriority(.required, for: .vertical)
        section.setHuggingPriority(.required, for: .vertical)
        section.setClippingResistancePriority(.required, for: .vertical)
        section.identifier = DashboardPageSearch.sectionIdentifier
        section.addView(heading, in: .top)
        section.addView(card, in: .top)
        card.widthAnchor.constraint(equalTo: section.widthAnchor).isActive = true
        onLayoutCreated?(rowsStack, cardHeightConstraint, separators)
        return section
    }

    static func makeSettingsRow(
        _ title: String,
        titleLabel: NSTextField? = nil,
        subtitle: String? = nil,
        subtitleContent: LocalizedSubtitle? = nil,
        subtitleLabel: NSTextField? = nil,
        titleAccessory: NSView? = nil,
        headerTrailingAccessory: NSView? = nil,
        trailingControl: NSView? = nil,
        control: NSView? = nil,
        minimumHeight: CGFloat = 58,
        verticalPadding: CGFloat = 11,
        forceDedicatedControlRow: Bool = false
    ) -> NSView {
        let accessory = control ?? trailingControl ?? headerTrailingAccessory
        let detail = subtitle ?? subtitleContent?.text
        let suppliedDetailLabel: NSTextField?
        if let subtitleLabel {
            if let subtitleContent {
                if let semanticLabel = subtitleLabel as? SettingsSemanticSubtitleLabel {
                    semanticLabel.setLocalizedSubtitle(subtitleContent)
                } else if subtitleLabel.stringValue.isEmpty {
                    subtitleLabel.stringValue = subtitleContent.text
                }
            }
            suppliedDetailLabel = subtitleLabel
        } else if let subtitleContent {
            suppliedDetailLabel = makeSubtitleLabel(subtitleContent)
        } else {
            suppliedDetailLabel = nil
        }
        return SettingsRowView(
            title: title,
            detail: detail,
            titleLabel: titleLabel,
            detailLabel: suppliedDetailLabel,
            titleAccessory: titleAccessory,
            accessoryView: accessory,
            minimumHeight: minimumHeight,
            verticalPadding: verticalPadding,
            forceDedicatedControlRow: forceDedicatedControlRow
        )
    }

    static func settingsSectionIntrinsicHeight(
        rowsStack: NSStackView,
        separators: [NSView],
        rowHeight: ((NSView) -> CGFloat?)? = nil,
        relayout: Bool = true
    ) -> CGFloat {
        if relayout {
            rowsStack.layoutSubtreeIfNeeded()
        }
        let rowsHeight = rowsStack.arrangedSubviews.reduce(CGFloat(0)) { total, row in
            guard !(row is NSBox),
                  !row.isHidden,
                  !DashboardSearchVisibility.isCollapsedForSearchLayout(row)
            else { return total }
            if let customHeight = rowHeight?(row) {
                return total + max(1, customHeight)
            }
            if let nativeRow = row as? SettingsRowView {
                return total + nativeRow.hostedCardHeight()
            }
            let frameHeight = row.frame.height
            if frameHeight > 1 {
                return total + frameHeight
            }
            return total + standardRowHeight
        }
        let separatorHeight = CGFloat(separators.filter { !$0.isHidden }.count) * settingsSeparatorHeight
        return max(0, ceil(rowsHeight + separatorHeight))
    }

    static func makePageHeader(_ title: String, subtitle: String) -> NSStackView {
        let heading = NSTextField(labelWithString: title)
        heading.font = .systemFont(ofSize: 24, weight: .semibold)
        let detail = NSTextField(wrappingLabelWithString: subtitle)
        detail.font = .systemFont(ofSize: 12)
        detail.textColor = .secondaryLabelColor
        let stack = NSStackView(views: [heading, detail])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 4
        return stack
    }

    static func makeSwitch(
        identifier: String,
        isOn: Bool,
        target: AnyObject?,
        action: Selector?
    ) -> NSSwitch {
        let control = NSSwitch()
        control.identifier = NSUserInterfaceItemIdentifier(identifier)
        control.state = isOn ? .on : .off
        control.target = target
        control.action = action
        return control
    }

    /// Native `NSSwitch` slide duration. Programmatic state restores that
    /// follow a click wait for this before presenting a modal confirmation, so
    /// the alert cannot interrupt (or visually freeze) the system animation.
    /// Reduce Motion removes the slide, so the confirmation need not wait.
    static var switchAnimationDuration: TimeInterval {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.2
    }

    /// Amount editors (low-balance threshold). Fits `10000.00` at regular cell size.
    static let amountCapacityTemplate = "00000.00"
    /// FPS editors. Legal values are two digits (`6...30`).
    static let frameRateCapacityTemplate = "00"

    /// SettingsRow-safe accessory around a compact numeric `NSTextField`.
    /// `SettingsRowView` may lower this stack's vertical hugging; the inner
    /// field keeps `.required` so the cell is not stretched to the row height.
    /// Owns the completion-suppressing delegate wrapper because
    /// `NSTextField.delegate` is weak.
    final class CompactNumericFieldAccessory: NSStackView {
        let field: NSTextField
        let capacityTemplate: String
        fileprivate let numericEditingDelegate: CompactNumericFieldDelegate
        private let fieldWidthConstraint: NSLayoutConstraint

        fileprivate init(
            field: NSTextField,
            fieldWidthConstraint: NSLayoutConstraint,
            capacityTemplate: String,
            trailingViews: [NSView],
            externalDelegate: NSTextFieldDelegate?
        ) {
            self.field = field
            self.fieldWidthConstraint = fieldWidthConstraint
            self.capacityTemplate = capacityTemplate
            self.numericEditingDelegate = CompactNumericFieldDelegate(
                externalDelegate: externalDelegate
            )
            super.init(frame: .zero)
            translatesAutoresizingMaskIntoConstraints = false
            orientation = .horizontal
            alignment = .centerY
            spacing = trailingViews.isEmpty ? 0 : 6
            setContentHuggingPriority(.required, for: .horizontal)
            setContentHuggingPriority(.required, for: .vertical)
            setContentCompressionResistancePriority(.required, for: .horizontal)
            setContentCompressionResistancePriority(.required, for: .vertical)
            field.delegate = numericEditingDelegate
            addArrangedSubview(field)
            for view in trailingViews {
                addArrangedSubview(view)
            }
        }

        func setFieldWidth(_ width: CGFloat) {
            fieldWidthConstraint.constant = max(1, width)
            invalidateIntrinsicContentSize()
        }

        required init?(coder: NSCoder) {
            fatalError("init(coder:) has not been implemented")
        }
    }

    /// Intercepts field-editor completion without replacing page delegates.
    /// `NSTextFieldCell` has no `completes` in the current SDK; only
    /// `NSComboBoxCell` does. Completion is disabled on the field and on
    /// this editing session's shared field editor.
    fileprivate final class CompactNumericFieldDelegate: NSObject, NSTextFieldDelegate {
        weak var externalDelegate: NSTextFieldDelegate?
        private var storedFieldEditorPolicy: NumericFieldEditorPolicy?
        private weak var configuredFieldEditor: NSTextView?

        init(externalDelegate: NSTextFieldDelegate?) {
            self.externalDelegate = externalDelegate
        }

        func controlTextDidBeginEditing(_ notification: Notification) {
            if let field = notification.object as? NSTextField,
               let textView = field.currentEditor() as? NSTextView {
                applyNumericFieldEditorPolicy(to: textView)
            }
            externalDelegate?.controlTextDidBeginEditing?(notification)
        }

        func controlTextDidChange(_ notification: Notification) {
            externalDelegate?.controlTextDidChange?(notification)
        }

        func controlTextDidEndEditing(_ notification: Notification) {
            if let field = notification.object as? NSTextField {
                if let textView = field.currentEditor() as? NSTextView {
                    restoreNumericFieldEditorPolicy(on: textView)
                }
                acceptPlaceholderIfFieldIsEmpty(field)
            }
            externalDelegate?.controlTextDidEndEditing?(notification)
        }

        func control(_ control: NSControl, textShouldBeginEditing fieldEditor: NSText) -> Bool {
            if let textView = fieldEditor as? NSTextView {
                applyNumericFieldEditorPolicy(to: textView)
            }
            return externalDelegate?.control?(control, textShouldBeginEditing: fieldEditor) ?? true
        }

        func control(_ control: NSControl, textShouldEndEditing fieldEditor: NSText) -> Bool {
            let allowed = externalDelegate?.control?(
                control,
                textShouldEndEditing: fieldEditor
            ) ?? true
            if allowed, let textView = fieldEditor as? NSTextView {
                restoreNumericFieldEditorPolicy(on: textView)
            }
            return allowed
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            completions words: [String],
            forPartialWordRange charRange: NSRange,
            indexOfSelectedItem index: UnsafeMutablePointer<Int>
        ) -> [String] {
            index.pointee = -1
            return []
        }

        func control(
            _ control: NSControl,
            textView: NSTextView,
            doCommandBy commandSelector: Selector
        ) -> Bool {
            if commandSelector == #selector(NSResponder.complete(_:)) {
                return true
            }
            if externalDelegate?.control?(
                control,
                textView: textView,
                doCommandBy: commandSelector
            ) == true {
                return true
            }
            return false
        }

        func textField(
            _ textField: NSTextField,
            textView: NSTextView,
            candidatesForSelectedRange selectedRange: NSRange
        ) -> [Any]? {
            []
        }

        func textField(
            _ textField: NSTextField,
            textView: NSTextView,
            candidates: [NSTextCheckingResult],
            forSelectedRange selectedRange: NSRange
        ) -> [NSTextCheckingResult] {
            []
        }

        func textField(
            _ textField: NSTextField,
            textView: NSTextView,
            shouldSelectCandidateAt index: Int
        ) -> Bool {
            false
        }

        private func applyNumericFieldEditorPolicy(to textView: NSTextView) {
            if storedFieldEditorPolicy == nil {
                storedFieldEditorPolicy = NumericFieldEditorPolicy(textView)
                configuredFieldEditor = textView
            }
            textView.isAutomaticTextCompletionEnabled = false
            textView.isAutomaticSpellingCorrectionEnabled = false
            textView.isAutomaticQuoteSubstitutionEnabled = false
            textView.isAutomaticDashSubstitutionEnabled = false
            textView.isAutomaticTextReplacementEnabled = false
            textView.isContinuousSpellCheckingEnabled = false
            textView.isGrammarCheckingEnabled = false
            textView.isAutomaticDataDetectionEnabled = false
            textView.isAutomaticLinkDetectionEnabled = false
            textView.smartInsertDeleteEnabled = false
            textView.inlinePredictionType = .no
            if #available(macOS 15.0, *) {
                textView.mathExpressionCompletionType = .no
                textView.writingToolsBehavior = .none
            }
        }

        private func restoreNumericFieldEditorPolicy(on textView: NSTextView) {
            guard configuredFieldEditor === textView,
                  let policy = storedFieldEditorPolicy else {
                return
            }
            policy.apply(to: textView)
            storedFieldEditorPolicy = nil
            configuredFieldEditor = nil
        }

        /// An empty numeric field shows a gray placeholder. Tab / focus loss
        /// should commit that placeholder, not restore the previous value.
        /// Non-numeric placeholders such as "不提醒" stay gray; pages parse
        /// empty as zero themselves.
        private func acceptPlaceholderIfFieldIsEmpty(_ field: NSTextField) {
            let current = (field.currentEditor()?.string ?? field.stringValue)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard current.isEmpty,
                  let placeholder = field.placeholderString?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                  !placeholder.isEmpty,
                  Double(placeholder) != nil else {
                return
            }
            field.currentEditor()?.string = placeholder
            field.stringValue = placeholder
        }
    }

    /// Snapshot of window-shared field-editor traits so numeric editing
    /// does not leak disabled completion into the next control.
    fileprivate struct NumericFieldEditorPolicy {
        var isAutomaticTextCompletionEnabled: Bool
        var isAutomaticSpellingCorrectionEnabled: Bool
        var isAutomaticQuoteSubstitutionEnabled: Bool
        var isAutomaticDashSubstitutionEnabled: Bool
        var isAutomaticTextReplacementEnabled: Bool
        var isContinuousSpellCheckingEnabled: Bool
        var isGrammarCheckingEnabled: Bool
        var isAutomaticDataDetectionEnabled: Bool
        var isAutomaticLinkDetectionEnabled: Bool
        var smartInsertDeleteEnabled: Bool
        var inlinePredictionType: NSTextInputTraitType
        var mathExpressionCompletionTypeRaw: Int?
        var writingToolsBehaviorRaw: Int?

        init(_ textView: NSTextView) {
            isAutomaticTextCompletionEnabled = textView.isAutomaticTextCompletionEnabled
            isAutomaticSpellingCorrectionEnabled = textView.isAutomaticSpellingCorrectionEnabled
            isAutomaticQuoteSubstitutionEnabled = textView.isAutomaticQuoteSubstitutionEnabled
            isAutomaticDashSubstitutionEnabled = textView.isAutomaticDashSubstitutionEnabled
            isAutomaticTextReplacementEnabled = textView.isAutomaticTextReplacementEnabled
            isContinuousSpellCheckingEnabled = textView.isContinuousSpellCheckingEnabled
            isGrammarCheckingEnabled = textView.isGrammarCheckingEnabled
            isAutomaticDataDetectionEnabled = textView.isAutomaticDataDetectionEnabled
            isAutomaticLinkDetectionEnabled = textView.isAutomaticLinkDetectionEnabled
            smartInsertDeleteEnabled = textView.smartInsertDeleteEnabled
            inlinePredictionType = textView.inlinePredictionType
            if #available(macOS 15.0, *) {
                mathExpressionCompletionTypeRaw = textView.mathExpressionCompletionType.rawValue
                writingToolsBehaviorRaw = textView.writingToolsBehavior.rawValue
            }
        }

        func apply(to textView: NSTextView) {
            textView.isAutomaticTextCompletionEnabled = isAutomaticTextCompletionEnabled
            textView.isAutomaticSpellingCorrectionEnabled = isAutomaticSpellingCorrectionEnabled
            textView.isAutomaticQuoteSubstitutionEnabled = isAutomaticQuoteSubstitutionEnabled
            textView.isAutomaticDashSubstitutionEnabled = isAutomaticDashSubstitutionEnabled
            textView.isAutomaticTextReplacementEnabled = isAutomaticTextReplacementEnabled
            textView.isContinuousSpellCheckingEnabled = isContinuousSpellCheckingEnabled
            textView.isGrammarCheckingEnabled = isGrammarCheckingEnabled
            textView.isAutomaticDataDetectionEnabled = isAutomaticDataDetectionEnabled
            textView.isAutomaticLinkDetectionEnabled = isAutomaticLinkDetectionEnabled
            textView.smartInsertDeleteEnabled = smartInsertDeleteEnabled
            textView.inlinePredictionType = inlinePredictionType
            if #available(macOS 15.0, *) {
                if let mathExpressionCompletionTypeRaw,
                   let mathType = NSTextInputTraitType(rawValue: mathExpressionCompletionTypeRaw) {
                    textView.mathExpressionCompletionType = mathType
                }
                if let writingToolsBehaviorRaw,
                   let writingTools = NSWritingToolsBehavior(rawValue: writingToolsBehaviorRaw) {
                    textView.writingToolsBehavior = writingTools
                }
            }
        }
    }

    /// Compact numeric editor: `NSTextField(string:)`, regular `controlSize`,
    /// rounded bezel, monospaced digits at `NSFont.systemFontSize(for: .regular)`.
    /// Width is `NSCell.cellSize` of `capacityTemplate`, not the current value.
    /// Overflow and the caret scroll inside the cell (`isScrollable`,
    /// `wraps == false`); AppKit pairs that with clipping instead of wrapping.
    /// Height comes from the cell; this factory never installs a height
    /// constraint or a screenshot width. Tab commits the current string; an
    /// empty field commits `placeholderString` before page validation. The
    /// shared field editor's text completion / inline prediction is off for
    /// this editing session only. The returned stack is the accessory.
    static func makeNumericTextField(
        identifier: String? = nil,
        value: String? = nil,
        placeholder: String? = nil,
        capacityTemplate: String,
        trailingViews: [NSView] = [],
        delegate: NSTextFieldDelegate? = nil,
        target: AnyObject? = nil,
        action: Selector? = nil,
        toolTip: String? = nil
    ) -> CompactNumericFieldAccessory {
        let field = NSTextField(string: value ?? "")
        if let identifier {
            field.identifier = NSUserInterfaceItemIdentifier(identifier)
        }
        field.placeholderString = placeholder
        field.controlSize = .regular
        field.cell?.controlSize = .regular
        field.isBezeled = true
        field.bezelStyle = .roundedBezel
        field.font = .monospacedDigitSystemFont(
            ofSize: NSFont.systemFontSize(for: .regular),
            weight: .regular
        )
        field.alignment = .right
        field.isEditable = true
        field.isSelectable = true
        field.usesSingleLineMode = true
        field.maximumNumberOfLines = 1
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.isAutomaticTextCompletionEnabled = false
        field.allowsCharacterPickerTouchBarItem = false
        field.focusRingType = .default
        field.toolTip = toolTip
        field.translatesAutoresizingMaskIntoConstraints = false
        let compactWidth = compactNumericWidth(for: field, capacityTemplate: capacityTemplate)
        let fieldWidthConstraint = field.widthAnchor.constraint(equalToConstant: compactWidth)
        fieldWidthConstraint.isActive = true
        field.setContentHuggingPriority(.required, for: .horizontal)
        field.setContentHuggingPriority(.required, for: .vertical)
        field.setContentCompressionResistancePriority(.required, for: .horizontal)
        field.setContentCompressionResistancePriority(.required, for: .vertical)
        field.target = target
        field.action = action
        return CompactNumericFieldAccessory(
            field: field,
            fieldWidthConstraint: fieldWidthConstraint,
            capacityTemplate: capacityTemplate,
            trailingViews: trailingViews,
            externalDelegate: delegate
        )
    }

    /// Width AppKit needs to draw `capacityTemplate` in this field's cell,
    /// including bezel chrome. Independent of the live `stringValue`.
    static func compactNumericWidth(
        for field: NSTextField,
        capacityTemplate: String
    ) -> CGFloat {
        let original = field.stringValue
        field.stringValue = capacityTemplate
        let width = ceil(field.cell?.cellSize.width ?? 0)
        field.stringValue = original
        return width
    }

    static func disconnectPopUpButtonActions(in view: NSView?) {
        guard let view else { return }
        if let popup = view as? NSPopUpButton {
            popup.target = nil
            popup.action = nil
        }
        for subview in view.subviews {
            disconnectPopUpButtonActions(in: subview)
        }
    }

    static func makePopUpButton(
        identifier: String? = nil,
        items: [PopUpItem],
        selectedIndex: Int? = nil,
        target: AnyObject?,
        action: Selector?,
        ignoresScrollWheel: Bool = false
    ) -> NSPopUpButton {
        let popup = DashboardSettingsPopUpButton(frame: .zero, pullsDown: false)
        popup.ignoresScrollWheel = ignoresScrollWheel
        if let identifier {
            popup.identifier = NSUserInterfaceItemIdentifier(identifier)
        }
        for (index, item) in items.enumerated() {
            popup.addItem(withTitle: item.title)
            popup.item(at: index)?.representedObject = item.representedObject
        }
        if let selectedIndex {
            popup.selectItem(at: selectedIndex)
        }
        // Bind after the initial selection so programmatic selectItem cannot
        // deliver a leftover action from the previous language.
        popup.target = target
        popup.action = action
        return popup
    }

    static func makeIntervalPopUpButton(
        values: [(Double, String)],
        selected: TimeInterval,
        identifier: String,
        target: AnyObject?,
        action: Selector?
    ) -> NSPopUpButton {
        let popup = makePopUpButton(
            identifier: identifier,
            items: values.map { PopUpItem(
                title: $0.1,
                representedObject: NSNumber(value: $0.0)
            ) },
            selectedIndex: values.firstIndex { abs($0.0 - selected) < 0.001 },
            target: target,
            action: action
        )
        // A fixed 108pt width fits the English and German interval labels but
        // truncates longer localized values such as French "Toutes les 10 s"
        // and Spanish "Durante 30 s". AppKit already measures the complete
        // popup item set, so retain the compact minimum when it is sufficient
        // and grow only the controls whose localized titles need more room.
        // Paired controls can add a required equal-width constraint afterward
        // so their labels share one right-aligned column.
        let compactWidth: CGFloat = 108
        let localizedWidth = ceil(popup.fittingSize.width)
        popup.widthAnchor.constraint(greaterThanOrEqualToConstant: max(compactWidth, localizedWidth)).isActive = true
        return popup
    }
}

/// Settings documents use a top-origin coordinate system. NSScrollView remains
/// the only user-scroll bounds owner.
final class DashboardSettingsDocumentView: NSView {
    override var isFlipped: Bool { true }
}

/// Hosts a settings scroll view in a top-origin coordinate system. The class
/// only supplies AppKit's coordinate convention; it does not write bounds or
/// participate in user scrolling.
final class DashboardSettingsPageView: NSView {
    override var isFlipped: Bool { true }
}

/// Pop-up button styled like System Settings: at rest only the title and a round
/// arrow are visible; the full bezel appears while hovered, pressed or open.
/// Layout still reserves room for the longest item, but everything visible or
/// clickable hugs the selected title, so the menu opens right over that title.
class HoverBezelPopUpButton: NSPopUpButton {
    private(set) var isHovered = false {
        didSet { if isHovered != oldValue { needsDisplay = true } }
    }
    private(set) var isMenuOpen = false {
        didSet { if isMenuOpen != oldValue { needsDisplay = true } }
    }
    private var hoverTrackingArea: NSTrackingArea?
    private let titleMeasuringCell = NSPopUpButtonCell(textCell: "", pullsDown: false)

    var showsFullBezel: Bool {
        isEnabled && (isHovered || isMenuOpen || isHighlighted)
    }

    /// The area a pop-up button holding only the selected title would occupy.
    var activeRect: NSRect {
        titleMeasuringCell.controlSize = controlSize
        titleMeasuringCell.font = font
        titleMeasuringCell.removeAllItems()
        titleMeasuringCell.addItem(withTitle: title)
        let width = min(bounds.width, ceil(titleMeasuringCell.cellSize.width))
        let x = alignment == .left ? bounds.minX : bounds.maxX - width
        return NSRect(x: x, y: bounds.minY, width: width, height: bounds.height)
    }

    override class var cellClass: AnyClass? {
        get { HoverBezelPopUpButtonCell.self }
        set {}
    }

    override init(frame: NSRect, pullsDown: Bool) {
        super.init(frame: frame, pullsDown: pullsDown)
        alignment = .right
        // Menu notifications cover mouse, keyboard and VoiceOver alike, and
        // leave `menu.delegate` free for subclasses.
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(menuTrackingChanged(_:)),
                           name: NSMenu.didBeginTrackingNotification, object: nil)
        center.addObserver(self, selector: #selector(menuTrackingChanged(_:)),
                           name: NSMenu.didEndTrackingNotification, object: nil)
        // Scrolling moves the button without a mouse event or a tracking-area
        // update. Filtering by ancestry stays correct when the page is rehosted.
        center.addObserver(self, selector: #selector(boundsChanged(_:)),
                           name: NSView.boundsDidChangeNotification, object: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    override func hitTest(_ point: NSPoint) -> NSView? {
        activeRect.contains(convert(point, from: superview)) ? super.hitTest(point) : nil
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let hoverTrackingArea { removeTrackingArea(hoverTrackingArea) }
        let area = NSTrackingArea(rect: bounds,
            options: [.mouseEnteredAndExited, .mouseMoved, .activeInKeyWindow], owner: self)
        addTrackingArea(area)
        hoverTrackingArea = area
        refreshHover()
    }

    override func mouseEntered(with event: NSEvent) { updateHover(at: event.locationInWindow) }
    override func mouseMoved(with event: NSEvent) { updateHover(at: event.locationInWindow) }
    override func mouseExited(with event: NSEvent) { isHovered = false }

    override func viewDidHide() {
        super.viewDidHide()
        isHovered = false
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        let center = NotificationCenter.default
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification] {
            if let window { center.removeObserver(self, name: name, object: window) }
            if let newWindow {
                center.addObserver(self, selector: #selector(refreshHover), name: name, object: newWindow)
            }
        }
        isHovered = false
    }

    @objc private func refreshHover() {
        guard let window, window.isKeyWindow else {
            isHovered = false
            return
        }
        updateHover(at: window.mouseLocationOutsideOfEventStream)
    }

    /// `point` is in window coordinates. Hit-testing from the frame view also
    /// rejects buttons scrolled out of view or under the toolbar.
    func updateHover(at point: NSPoint) {
        isHovered = bounds.contains(convert(point, from: nil))
            && window?.contentView?.superview?.hitTest(point)?.isDescendant(of: self) == true
    }

    @objc private func boundsChanged(_ notification: Notification) {
        guard let clip = notification.object as? NSClipView, isDescendant(of: clip) else { return }
        refreshHover()
    }

    @objc private func menuTrackingChanged(_ notification: Notification) {
        guard let menu, notification.object as? NSMenu === menu else { return }
        isMenuOpen = notification.name == NSMenu.didBeginTrackingNotification
        // The new selection, and with it `activeRect`, settles after tracking ends.
        if !isMenuOpen { DispatchQueue.main.async { [weak self] in self?.refreshHover() } }
    }
}

/// At rest, reveals only the part of the system bezel around the arrow, so the
/// arrow keeps the system's position, colors and disabled look in every state.
private final class HoverBezelPopUpButtonCell: NSPopUpButtonCell {
    private func activeRect(in controlView: NSView, fallback: NSRect) -> NSRect {
        (controlView as? HoverBezelPopUpButton)?.activeRect ?? fallback
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.draw(withFrame: activeRect(in: controlView, fallback: cellFrame), in: controlView)
    }

    override func drawFocusRingMask(withFrame cellFrame: NSRect, in controlView: NSView) {
        super.drawFocusRingMask(withFrame: activeRect(in: controlView, fallback: cellFrame), in: controlView)
    }

    /// Mouse, keyboard and accessibility clicks all pass through here, and the
    /// menu is positioned from this frame.
    override func trackMouse(with event: NSEvent, in cellFrame: NSRect, of controlView: NSView, untilMouseUp flag: Bool) -> Bool {
        super.trackMouse(with: event, in: activeRect(in: controlView, fallback: cellFrame), of: controlView, untilMouseUp: flag)
    }

    override func drawBezel(withFrame frame: NSRect, in controlView: NSView) {
        guard (controlView as? HoverBezelPopUpButton)?.showsFullBezel == false else {
            super.drawBezel(withFrame: frame, in: controlView)
            return
        }
        // Measured from SwiftUI's grouped-form Picker on macOS 27.
        let width: CGFloat = controlSize == .small ? 16 : 20
        let height = min(20, frame.height)
        let arrow = NSRect(x: frame.maxX - 3.5 - width, y: frame.midY - height / 2, width: width, height: height)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: arrow, xRadius: width / 2, yRadius: width / 2).addClip()
        super.drawBezel(withFrame: frame, in: controlView)
        NSGraphicsContext.restoreGraphicsState()
    }
}

/// NSPopUpButton changes the selected item on scroll-wheel. Language must not
/// persist unless the user actually chose a menu item.
final class DashboardSettingsPopUpButton: HoverBezelPopUpButton {
    var ignoresScrollWheel = false

    override func scrollWheel(with event: NSEvent) {
        guard ignoresScrollWheel else {
            super.scrollWheel(with: event)
            return
        }
        nextResponder?.scrollWheel(with: event)
    }
}
