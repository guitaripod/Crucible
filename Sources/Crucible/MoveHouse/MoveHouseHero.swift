import CrucibleCore
import CrucibleDesign
import UIKit

/// The top of Move House: both servers with a path between them that fills as the move goes on, and what is going on in words.
struct MoveHouseHeroConfiguration: UIContentConfiguration {
    var old: Home?
    var new: Home?
    var status: MoveHouseCopy.Status

    func makeContentView() -> UIView & UIContentView { MoveHouseHeroView(configuration: self) }
    func updated(for state: UIConfigurationState) -> MoveHouseHeroConfiguration { self }
}

private final class MoveHouseHeroView: UIView, UIContentView {
    var configuration: UIContentConfiguration { didSet { apply() } }

    private let oldWell = SymbolWellView(symbol: "server.rack", tint: Theme.Color.label, size: 56, cornerRadius: 16, pointSize: 26)
    private let newWell = SymbolWellView(symbol: "server.rack", tint: .white, size: 56, cornerRadius: 16, pointSize: 26, background: Theme.Color.accent)
    private let path = UIProgressView(progressViewStyle: .default)
    private let titleLabel = UILabel()
    private let detailLabel = UILabel()

    init(configuration: MoveHouseHeroConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        build()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        path.progressTintColor = Theme.Color.accent
        path.trackTintColor = Theme.Color.surfaceRaised
        path.setContentHuggingPriority(.defaultLow, for: .horizontal)
        let servers = UIStackView(arrangedSubviews: [oldWell, path, newWell])
        servers.alignment = .center
        servers.spacing = 12

        titleLabel.font = Theme.Font.title3
        titleLabel.textColor = Theme.Color.label
        detailLabel.font = Theme.Font.subheadline
        detailLabel.textColor = Theme.Color.labelSecondary
        for label in [titleLabel, detailLabel] {
            label.numberOfLines = 0
            label.adjustsFontForContentSizeCategory = true
        }
        let root = UIStackView(arrangedSubviews: [servers, titleLabel, detailLabel])
        root.axis = .vertical
        root.spacing = 6
        root.setCustomSpacing(18, after: servers)
        root.pin(to: self, insets: NSDirectionalEdgeInsets(top: 20, leading: 16, bottom: 18, trailing: 16))
        isAccessibilityElement = true
        accessibilityIdentifier = "moveHouse.status"
    }

    private func apply() {
        guard let config = configuration as? MoveHouseHeroConfiguration else { return }
        let share = Float(config.status.progress ?? (config.status.tone == .ok ? 1 : 0))
        path.setProgress(share, animated: window != nil && share > path.progress)
        newWell.alpha = config.new == nil ? 0.4 : 1
        titleLabel.text = config.status.title
        titleLabel.textColor = config.status.tone == .failure ? Theme.Color.destructive : Theme.Color.label
        detailLabel.text = config.status.detail
        detailLabel.isHidden = config.status.detail == nil
        accessibilityLabel = [config.status.title, config.status.detail].compactMap(\.self).joined(separator: ". ")
        accessibilityValue = config.status.progress.map { $0.formatted(.percent.precision(.fractionLength(0))) }
        accessibilityTraits = config.status.progress == nil ? .header : .updatesFrequently
    }
}

/// A full-width button in the list, the first one filled and any other of glass.
struct MoveHouseActionConfiguration: UIContentConfiguration {
    var title: String
    var isFirst: Bool
    var isEnabled: Bool
    var action: () -> Void

    func makeContentView() -> UIView & UIContentView { MoveHouseActionView(configuration: self) }
    func updated(for state: UIConfigurationState) -> MoveHouseActionConfiguration { self }
}

private final class MoveHouseActionView: UIView, UIContentView {
    var configuration: UIContentConfiguration { didSet { apply() } }

    private let button = UIButton()

    init(configuration: MoveHouseActionConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        button.addAction(UIAction { [weak self] _ in (self?.configuration as? MoveHouseActionConfiguration)?.action() }, for: .primaryActionTriggered)
        button.isPointerInteractionEnabled = true
        button.translatesAutoresizingMaskIntoConstraints = false
        addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: topAnchor),
            button.bottomAnchor.constraint(equalTo: bottomAnchor),
            button.leadingAnchor.constraint(equalTo: leadingAnchor),
            button.trailingAnchor.constraint(equalTo: trailingAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 50),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? MoveHouseActionConfiguration else { return }
        button.configuration = config.isFirst ? ThemeButton.primaryConfiguration(title: config.title) : ThemeButton.glassConfiguration(title: config.title)
        button.isEnabled = config.isEnabled
    }
}
