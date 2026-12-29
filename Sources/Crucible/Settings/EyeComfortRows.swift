import CrucibleCore
import CrucibleDesign
import UIKit

/// The row that is Eye Comfort's switch, as wide as the page.
struct EyeComfortLevelContentConfiguration: UIContentConfiguration {
    func makeContentView() -> UIView & UIContentView { EyeComfortLevelContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> Self { self }
}

final class EyeComfortLevelContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration

    init(configuration: EyeComfortLevelContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        let control = EyeComfortLevelControl(named: true)
        control.translatesAutoresizingMaskIntoConstraints = false
        addSubview(control)
        NSLayoutConstraint.activate([
            control.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.s),
            control.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.s),
            control.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            control.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
            control.heightAnchor.constraint(greaterThanOrEqualToConstant: 40),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// One of a light's sliders: its name and value over the track.
struct EyeComfortSliderContentConfiguration: UIContentConfiguration {
    var part: EyeComfort.Part
    var level: EyeComfort.Level
    var value: Int

    func makeContentView() -> UIView & UIContentView { EyeComfortSliderContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> Self { self }
}

final class EyeComfortSliderContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration { didSet { apply() } }

    private let nameLabel = UILabel()
    private let valueLabel = UILabel()
    private let slider = UISlider()

    init(configuration: EyeComfortSliderContentConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        build()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        nameLabel.font = Theme.Font.body
        nameLabel.textColor = Theme.Color.label
        nameLabel.adjustsFontForContentSizeCategory = true
        valueLabel.font = Theme.Font.body
        valueLabel.textColor = Theme.Color.labelSecondary
        valueLabel.adjustsFontForContentSizeCategory = true
        valueLabel.setContentHuggingPriority(.required, for: .horizontal)
        [nameLabel, valueLabel].forEach { $0.isAccessibilityElement = false }
        slider.addAction(UIAction { [weak self] _ in self?.slid() }, for: .valueChanged)

        let words = UIStackView(arrangedSubviews: [nameLabel, valueLabel])
        words.spacing = Theme.Space.s
        let stack = UIStackView(arrangedSubviews: [words, slider])
        stack.axis = .vertical
        stack.spacing = Theme.Space.xxs
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.s),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xs),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
        ])
    }

    private func apply() {
        guard let content = configuration as? EyeComfortSliderContentConfiguration else { return }
        slider.minimumValue = Float(content.part.range.lowerBound)
        slider.maximumValue = Float(content.part.range.upperBound)
        slider.minimumTrackTintColor = .systemOrange
        slider.accessibilityLabel = EyeComfortCopy.title(content.part, of: content.level)
        slider.accessibilityIdentifier = "eyeComfort.\(content.level).\(content.part)"
        nameLabel.text = EyeComfortCopy.title(content.part)
        if !slider.isTracking { slider.setValue(Float(content.value), animated: window != nil) }
        write(content.value)
    }

    private func write(_ value: Int) {
        valueLabel.text = EyeComfortCopy.percent(value)
        slider.accessibilityValue = EyeComfortCopy.percent(value)
    }

    /// The light follows the finger to every percent, with a tick at each step it passes.
    private func slid() {
        guard let content = configuration as? EyeComfortSliderContentConfiguration else { return }
        let value = Int(slider.value.rounded())
        let last = EyeComfort.value(content.part, of: content.level)
        guard value != last else { return }
        if value / EyeComfort.Part.step != last / EyeComfort.Part.step { Haptics.selection() }
        EyeComfort.set(content.part, to: value, of: content.level)
        write(value)
    }
}
