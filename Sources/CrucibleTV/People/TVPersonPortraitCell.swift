import CrucibleCore
import CrucibleDesign
import UIKit

struct TVPersonPortraitCard: Hashable, Sendable {
    var path: String
    var label: String
}

/// One of the person's portraits as a rounded 3:4 card that opens the full-screen viewer.
@MainActor
final class TVPersonPortraitCell: UICollectionViewCell {
    static let size = CGSize(width: 360, height: 480)

    private let artwork = TVArtworkView(
        kind: .poster,
        nominalSize: TVPersonPortraitCell.size,
        shape: .rounded,
        cornerRadius: Theme.Radius.m,
        placeholderSymbol: "person.fill"
    )

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = .button
        accessibilityHint = PersonCopy.openPortrait
        artwork.isAccessibilityElement = false
        artwork.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(artwork)
        NSLayoutConstraint.activate([
            artwork.topAnchor.constraint(equalTo: contentView.topAnchor),
            artwork.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            artwork.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            artwork.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { true }

    static func registration() -> UICollectionView.CellRegistration<TVPersonPortraitCell, TVPersonPortraitCard> {
        UICollectionView.CellRegistration<TVPersonPortraitCell, TVPersonPortraitCard> { cell, _, card in
            cell.configure(with: card)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        artwork.reset()
        accessibilityLabel = nil
    }

    func configure(with card: TVPersonPortraitCard) {
        artwork.setArtwork(path: card.path, placeholderSymbol: "person.fill")
        accessibilityLabel = card.label
    }
}
