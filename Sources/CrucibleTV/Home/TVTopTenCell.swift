import CrucibleCore
import CrucibleDesign
import UIKit

/// One place on the Top 10 shelf: its rank and the poster card of the title there.
struct TVTopTenCard: Hashable {
    var rank: Int
    var card: TVCardItem
    var spokenLabel: String
}

/// A place on Top 10 on Your Server: the rank as a tall outlined numeral that brightens with focus, and the title's poster
/// standing over its trailing side, lifting with focus as every poster does.
final class TVTopTenCell: UICollectionViewCell {
    static var size: CGSize {
        let poster = TVCardStyle.poster.itemSize
        return CGSize(width: RankNumeralView.Geometry.cardWidth(poster: poster.width), height: poster.height)
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = .button
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    static func registration() -> UICollectionView.CellRegistration<TVTopTenCell, TVTopTenCard> {
        UICollectionView.CellRegistration<TVTopTenCell, TVTopTenCard> { cell, _, card in
            cell.contentConfiguration = TVTopTenConfiguration(card: card)
            cell.accessibilityLabel = card.spokenLabel
        }
    }

    override func didUpdateFocus(in context: UIFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        super.didUpdateFocus(in: context, with: coordinator)
        (contentView as? TVTopTenContentView)?.poster.focusChanged(isFocused)
        coordinator.addCoordinatedAnimations({
            self.contentView.layoutIfNeeded()
        })
    }
}

struct TVTopTenConfiguration: UIContentConfiguration, Hashable {
    var card: TVTopTenCard
    var isFocused = false

    func makeContentView() -> UIView & UIContentView {
        TVTopTenContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> TVTopTenConfiguration {
        var updated = self
        updated.isFocused = (state as? UICellConfigurationState)?.isFocused ?? false
        return updated
    }
}

final class TVTopTenContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let numeral = RankNumeralView()
    fileprivate let poster: TVCardContentView
    private let style = TVCardStyle.poster

    init(configuration: TVTopTenConfiguration) {
        self.configuration = configuration
        poster = TVCardContentView(configuration: TVCardConfiguration(item: configuration.card.card, style: style))
        super.init(frame: .zero)
        build()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Built for one poster size, so a card gets a new view once the viewer picks another Tile Size.
    func supports(_ configuration: UIContentConfiguration) -> Bool {
        configuration is TVTopTenConfiguration && style == .poster
    }

    private func build() {
        let geometry = RankNumeralView.Geometry.self
        numeral.translatesAutoresizingMaskIntoConstraints = false
        poster.translatesAutoresizingMaskIntoConstraints = false
        addSubview(numeral)
        addSubview(poster)
        NSLayoutConstraint.activate([
            poster.topAnchor.constraint(equalTo: topAnchor),
            poster.trailingAnchor.constraint(equalTo: trailingAnchor),
            poster.bottomAnchor.constraint(equalTo: bottomAnchor),
            poster.widthAnchor.constraint(equalToConstant: style.itemWidth),
            numeral.topAnchor.constraint(equalTo: topAnchor),
            numeral.leadingAnchor.constraint(equalTo: leadingAnchor),
            numeral.widthAnchor.constraint(equalToConstant: style.itemWidth * (geometry.room + geometry.behind)),
            numeral.heightAnchor.constraint(equalToConstant: style.artworkSize.height),
        ])
    }

    private func apply() {
        guard let config = configuration as? TVTopTenConfiguration else { return }
        numeral.rank = config.card.rank
        poster.configuration = TVCardConfiguration(item: config.card.card, style: style)
        guard numeral.isHighlighted != config.isFocused else { return }
        guard window != nil else {
            numeral.isHighlighted = config.isFocused
            return
        }
        UIView.transition(with: numeral, duration: TVMotion.animationsEnabled ? TVMetrics.Duration.focus : 0, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.numeral.isHighlighted = config.isFocused
        }
    }
}
