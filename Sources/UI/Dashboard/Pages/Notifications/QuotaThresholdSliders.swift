import AppKit

/// Both reminder lines on one colored track: red has reminded twice, orange
/// once, green not at all. Each knob names its line in its bubble.
final class QuotaThresholdSliders: NSStackView, NotificationProviderRowContent {
    private static let boundaries: [QuotaProgressColor] = [.orange, .red]

    /// The saved lines, which may sit between two stops of the track.
    private var values: [QuotaProgressColor: Int] = [.orange: 0, .red: 0]
    private var editingEnabled = true
    private let slider: QuotaColorThresholdSlider
    var firstSlider: NSSlider { thumb(.orange) }
    var secondSlider: NSSlider { thumb(.red) }
    var onChange: ((Double, Double) -> Void)?

    init(title: String) {
        slider = QuotaColorThresholdSlider(configuration: Self.configuration(first: 0, second: 0))
        super.init(frame: .zero)
        orientation = .vertical
        alignment = .leading
        slider.showsBubbleOnHover = true
        slider.boundaryLabel = { "\(title), \(tr($0 == .red ? .notificationAlertAgain : .notificationAlert))" }
        slider.valueText = { $0 == 0 ? tr("notifications.component.offPlaceholder") : "\($0)%" }
        slider.bubbleText = { [weak self] color, value in
            guard let self else { return "" }
            // A saved line between two stops is shown exactly until it moves.
            return Self.bubbleText(color, value == shownConfiguration.boundary(after: color) ? values[color] ?? value : value)
        }
        slider.onChange = { [weak self] in self?.commit($0) }
        slider.setContentHuggingPriority(.defaultLow, for: .horizontal)
        addArrangedSubview(slider)
        slider.widthAnchor.constraint(equalTo: widthAnchor).isActive = true
    }

    required init(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func apply(first: Double, second: Double) {
        values = [.orange: Int(first), .red: Int(second)]
        slider.configuration = shownConfiguration
    }

    func setProviderRowEnabled(_ enabled: Bool) {
        guard editingEnabled != enabled else { return }
        editingEnabled = enabled
        slider.setEditingEnabled(enabled)
        DashboardKeyViewLoop.invalidate(window)
    }

    static func bubbleText(_ color: QuotaProgressColor, _ value: Int) -> String {
        let name = color == .red ? "second" : "first"
        return value == 0 ? tr("notifications.component.\(name)LineOff")
            : tr("notifications.component.\(name)LineAt", arguments: ["\(value)%"])
    }

    private var shownConfiguration: QuotaProgressColorConfiguration {
        Self.configuration(first: values[.orange] ?? 0, second: values[.red] ?? 0)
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
        let shown = shownConfiguration
        for color in Self.boundaries {
            if let value = configuration.boundary(after: color), value != shown.boundary(after: color) { values[color] = value }
        }
        onChange?(Double(values[.orange] ?? 0), Double(values[.red] ?? 0))
    }
}
