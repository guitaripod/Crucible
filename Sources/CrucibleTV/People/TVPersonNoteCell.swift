import CrucibleDesign
import UIKit

/// A quiet footnote row on a person's page: the biography's source credit or the page's footer.
@MainActor
final class TVPersonNoteCell: UICollectionViewCell {
    private let icon = UIImageView()
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = .staticText

        icon.contentMode = .center
        icon.tintColor = Theme.Color.labelTertiary
        icon.setContentHuggingPriority(.required, for: .horizontal)

        label.font = Theme.Font.footnote
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelTertiary
        label.numberOfLines = 0

        let row = UIStackView(arrangedSubviews: [icon, label])
        row.axis = .horizontal
        row.alignment = .top
        row.spacing = Theme.Space.xs
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: Theme.Space.xs),
            row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -Theme.Space.xs),
            row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            row.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
            icon.widthAnchor.constraint(equalToConstant: 26),
            icon.heightAnchor.constraint(equalToConstant: 26),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { false }

    static func registration(symbol: String? = nil) -> UICollectionView.CellRegistration<TVPersonNoteCell, String> {
        UICollectionView.CellRegistration<TVPersonNoteCell, String> { cell, _, text in
            cell.configure(text: text, symbol: symbol)
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        icon.image = nil
        label.text = nil
        accessibilityLabel = nil
    }

    func configure(text: String, symbol: String?) {
        label.text = text
        icon.image = symbol.flatMap { UIImage(systemName: $0) }
        icon.isHidden = symbol == nil
        accessibilityLabel = text
    }
}
