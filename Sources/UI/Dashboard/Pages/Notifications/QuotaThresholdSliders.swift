import AppKit

/// Both reminder lines on one colored track: red has reminded again, orange
/// has reminded, green is fine. The legend above it names the colors.
final class QuotaThresholdSliders: NSStackView, NotificationProviderRowContent {
    private static let boundaries: [QuotaProgressColor] = [.orange, .red]

    /// The saved lines, which may sit between two stops of the track.
    private var values: [QuotaProgressColor: Int] = [.orange: 0, .red: 0]
    private var editingEnabled = true
    private let slider: QuotaColorThresholdSlider
    private let legends: [QuotaProgressColor: NSTextField]
    var firstSlider: NSSlider { thumb(.orange) }
    var secondSlider: NSSlider { thumb(.red) }
    var onChange: ((Double, Double) -> Void)?

    init(title: String) {
        slider = QuotaColorThresholdSlider(configuration: Self.configuration(first: 0, second: 0))
        legends = Dictionary(uniqueKeysWithValues: Self.boundaries.map { ($0, notificationLabel("", wraps: true)) })
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        spacing = 0
        slider.boundaryLabel = { "\(title), \(Self.name(of: $0))" }
        slider.valueText = Self.text
        slider.onChange = { [weak self] in self?.commit($0) }
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let legend = NSStackView(views: Self.boundaries.compactMap { legends[$0] })
        legend.spacing = 16
        legend.alignment = .firstBaseline
        for label in legends.values {
            label.font = .monospacedDigitSystemFont(ofSize: 13, weight: .regular)
            // The thumbs already speak their name and value.
            label.setAccessibilityElement(false)
        }
        addArrangedSubview(legend)
        addArrangedSubview(slider)
        slider.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
        legend.widthAnchor.constraint(lessThanOrEqualTo: widthAnchor).isActive = true
        updateLegend()
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(first: Double, second: Double) {
        values = [.orange: Int(first), .red: Int(second)]
        slider.configuration = Self.configuration(first: Int(first), second: Int(second))
        updateLegend()
    }

    func setProviderRowEnabled(_ enabled: Bool) {
        guard editingEnabled != enabled else { return }
        editingEnabled = enabled
        slider.setEditingEnabled(enabled)
        updateLegend()
        DashboardKeyViewLoop.invalidate(window)
    }

    private static func configuration(first: Int, second: Int) -> QuotaProgressColorConfiguration {
        var configuration = QuotaProgressColorConfiguration(
            enabledColors: [.red, .orange, .green], redUpperBound: second, orangeUpperBound: first, yellowUpperBound: 0)
        configuration.allowsEmptySegments = true
        return configuration.normalized()
    }

    private func thumb(_ color: QuotaProgressColor) -> NSSlider {
        let index = slider.nativeSliderBoundaryColors.firstIndex(of: color) ?? 0
        return slider.nativeThumbSliders[index]
    }

    /// Only the moved line changes. The other keeps its saved value even when
    /// the track can only show the nearest stop.
    private func commit(_ configuration: QuotaProgressColorConfiguration) {
        let shown = Self.configuration(first: values[.orange] ?? 0, second: values[.red] ?? 0)
        for color in Self.boundaries {
            if let value = configuration.boundary(after: color), value != shown.boundary(after: color) { values[color] = value }
        }
        updateLegend()
        onChange?(Double(values[.orange] ?? 0), Double(values[.red] ?? 0))
    }

    private static func name(of color: QuotaProgressColor) -> String {
        tr(color == .red ? .notificationAlertAgain : .notificationAlert)
    }

    private static func text(_ value: Int) -> String {
        value == 0 ? tr("notifications.component.offPlaceholder") : "\(value)%"
    }

    private func updateLegend() {
        for (color, label) in legends {
            let font = label.font ?? .systemFont(ofSize: 13)
            let textColor: NSColor = editingEnabled ? .labelColor : .disabledControlTextColor
            let copy = NSMutableAttributedString(string: "● ", attributes: [
                .foregroundColor: editingEnabled ? color.nsColor : .disabledControlTextColor, .font: NSFont.systemFont(ofSize: 9),
                .baselineOffset: 1
            ])
            let value = values[color] ?? 0
            copy.append(NSAttributedString(string: "\(Self.name(of: color)) ", attributes: [.foregroundColor: textColor, .font: font]))
            copy.append(NSAttributedString(string: Self.text(value), attributes: [
                .foregroundColor: value == 0 && editingEnabled ? .secondaryLabelColor : textColor, .font: font
            ]))
            label.attributedStringValue = copy
        }
    }
}
