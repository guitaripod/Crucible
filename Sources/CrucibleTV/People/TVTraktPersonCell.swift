import CrucibleCore
import CrucibleDesign
import UIKit

/// The top of a Trakt person's page: their headshot beside their name, when and where they were born and their biography.
/// The headshot is 2:3, rounded, and loaded from Trakt's image host while the words sit in a column beside it.
@MainActor
final class TVTraktPersonHeaderCell: UICollectionViewCell {
    private let surface = TVFocusableSurface(cornerRadius: Theme.Radius.l)
    private let headshot = TVArtworkView(
        kind: .poster,
        nominalSize: CGSize(width: 260, height: 390),
        shape: .rounded,
        cornerRadius: Theme.Radius.m,
        placeholderSymbol: "person.fill"
    )
    private let nameLabel = UILabel()
    private let bornLabel = UILabel()
    private let biographyEyebrow = UILabel()
    private let biographyLabel = UILabel()
    private let row = UIStackView()
    private let textStack = UIStackView()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        isAccessibilityElement = false

        headshot.isAccessibilityElement = false
        surface.translatesAutoresizingMaskIntoConstraints = false
        surface.accessibilityIdentifier = "discover.person.header"
        surface.accessibilityTraits = [.header, .staticText]
        contentView.addSubview(surface)
        NSLayoutConstraint.activate([
            surface.topAnchor.constraint(equalTo: contentView.topAnchor),
            surface.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            surface.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            surface.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])

        nameLabel.font = Theme.Font.title1
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2
        nameLabel.lineBreakMode = .byWordWrapping

        bornLabel.font = Theme.Font.subheadline
        bornLabel.textColor = Theme.Color.labelSecondary
        bornLabel.numberOfLines = 0

        biographyEyebrow.font = TVFont.eyebrow
        biographyEyebrow.textColor = Theme.Color.labelTertiary
        biographyEyebrow.text = DiscoveryCopy.biography.uppercased()

        biographyLabel.font = Theme.Font.body
        biographyLabel.textColor = Theme.Color.labelSecondary
        biographyLabel.numberOfLines = 0

        textStack.axis = .vertical
        textStack.alignment = .leading
        textStack.spacing = Theme.Space.xs
        textStack.setContentHuggingPriority(.defaultLow, for: .horizontal)
        textStack.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        [nameLabel, bornLabel, biographyEyebrow, biographyLabel].forEach(textStack.addArrangedSubview)
        textStack.setCustomSpacing(Theme.Space.m, after: bornLabel)
        textStack.setCustomSpacing(Theme.Space.xs, after: biographyEyebrow)

        row.axis = .horizontal
        row.alignment = .top
        row.spacing = Theme.Space.l
        row.addArrangedSubview(headshot)
        row.addArrangedSubview(textStack)
        row.translatesAutoresizingMaskIntoConstraints = false
        surface.contentView.addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: surface.contentView.layoutMarginsGuide.topAnchor),
            row.leadingAnchor.constraint(equalTo: surface.contentView.layoutMarginsGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: surface.contentView.layoutMarginsGuide.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: surface.contentView.layoutMarginsGuide.bottomAnchor),
            headshot.widthAnchor.constraint(equalToConstant: 260),
            headshot.heightAnchor.constraint(equalToConstant: 390),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { false }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [surface] }

    static func registration(
        person: @escaping @MainActor () -> DiscoveryPerson
    ) -> UICollectionView.CellRegistration<TVTraktPersonHeaderCell, Int> {
        UICollectionView.CellRegistration<TVTraktPersonHeaderCell, Int> { cell, _, _ in
            cell.configure(with: person())
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        headshot.reset()
        surface.accessibilityLabel = nil
    }

    func configure(with person: DiscoveryPerson) {
        nameLabel.text = person.name
        let born = Self.bornLine(person)
        bornLabel.text = born
        bornLabel.isHidden = born == nil
        let biography = person.biography?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        biographyLabel.text = biography
        biographyLabel.isHidden = biography.isEmpty
        biographyEyebrow.isHidden = biography.isEmpty
        if let url = person.headshotURL {
            headshot.setArtwork(url: url, placeholderSymbol: "person.fill")
        } else {
            headshot.reset()
        }
        let parts = [person.name, born, biography.isEmpty ? nil : biography]
            .compactMap { $0 }
            .filter { !$0.isEmpty }
        surface.accessibilityLabel = parts.joined(separator: ". ")
    }

    private static func bornLine(_ person: DiscoveryPerson) -> String? {
        var parts: [String] = []
        if let birthday = person.birthday {
            parts.append("\(DiscoveryCopy.born) \(birthday.formatted(date: .long, time: .omitted))")
        }
        if let birthplace = person.birthplace, !birthplace.isEmpty {
            parts.append("\(DiscoveryCopy.birthplace) \(birthplace)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The heading over the movies and shows a Trakt person is known for.
@MainActor
final class TVTraktPersonHeadingCell: UICollectionViewCell {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        isAccessibilityElement = true
        accessibilityTraits = .header
        accessibilityIdentifier = "discover.person.knownFor"

        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = Theme.Font.title2
        label.textColor = Theme.Color.label
        label.numberOfLines = 1
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            label.trailingAnchor.constraint(lessThanOrEqualTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { false }

    static func registration(
        title: @escaping @MainActor () -> String
    ) -> UICollectionView.CellRegistration<TVTraktPersonHeadingCell, Int> {
        UICollectionView.CellRegistration<TVTraktPersonHeadingCell, Int> { cell, _, _ in
            cell.configure(title: title())
        }
    }

    func configure(title: String) {
        label.text = title
        accessibilityLabel = title
    }
}
