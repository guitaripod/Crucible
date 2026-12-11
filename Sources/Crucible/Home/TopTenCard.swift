import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// A place on Top 10 on Your Server: the rank as a tall outlined numeral with the title's poster standing over its trailing
/// side, captioned with who watched it and how much this week, and its move since the week before in the poster's corner.
struct TopTenCardConfiguration: UIContentConfiguration, Hashable {
    /// Whether a finger or pointer holds the card down.
    var isPressed = false
    var rank = 1
    var poster = PosterContentConfiguration()
    var spokenLabel = ""

    func makeContentView() -> UIView & UIContentView {
        TopTenCardView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> TopTenCardConfiguration {
        var updated = self
        updated.isPressed = state.isPressed
        return updated
    }
}

extension TopTenCardConfiguration {
    /// The card for `entry`, whose metadata the board has already put on it.
    @MainActor init(entry: ServerTopTen.Entry, item: PlexMetadata) {
        var poster = HomeMediaActions.posterConfiguration(for: item, bucket: .recentlyAdded)
        poster.subtitle = TopTenCopy.caption(entry)
        poster.badgeText = TopTenCopy.badge(entry.movement)
        self.init(rank: entry.rank, poster: poster, spokenLabel: TopTenCopy.spoken(entry, title: poster.title))
    }
}

final class TopTenCardView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let numeral = RankNumeralView()
    private let posterView: PosterContentView

    init(configuration: TopTenCardConfiguration) {
        self.configuration = configuration
        posterView = PosterContentView(configuration: configuration.poster)
        super.init(frame: .zero)
        preferContentHeight()
        build()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        numeral.translatesAutoresizingMaskIntoConstraints = false
        posterView.translatesAutoresizingMaskIntoConstraints = false
        posterView.accessibilityElementsHidden = true
        addSubview(numeral)
        addSubview(posterView)
        let geometry = RankNumeralView.Geometry.self
        let posterShare = 1 / (1 + geometry.room)
        let bottomPin = posterView.bottomAnchor.constraint(equalTo: bottomAnchor)
        bottomPin.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            posterView.topAnchor.constraint(equalTo: topAnchor),
            posterView.trailingAnchor.constraint(equalTo: trailingAnchor),
            posterView.widthAnchor.constraint(equalTo: widthAnchor, multiplier: posterShare),
            bottomPin,
            numeral.topAnchor.constraint(equalTo: topAnchor),
            numeral.leadingAnchor.constraint(equalTo: leadingAnchor),
            numeral.widthAnchor.constraint(equalTo: widthAnchor, multiplier: (geometry.room + geometry.behind) * posterShare),
            numeral.heightAnchor.constraint(equalTo: posterView.widthAnchor, multiplier: Theme.Size.posterAspect),
        ])
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    private func apply() {
        guard let config = configuration as? TopTenCardConfiguration else { return }
        posterView.showsPress(config.isPressed)
        numeral.rank = config.rank
        posterView.configuration = config.poster
        accessibilityLabel = config.spokenLabel
    }
}
