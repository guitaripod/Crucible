import CrucibleCore
import CrucibleDesign
import UIKit

/// One researched file in the results list: its poster (or the state that needs a look), the title research gave it or its
/// own file name, and when and where it was.
struct SportsResultConfiguration: UIContentConfiguration {
    var item: SportsItem

    func makeContentView() -> UIView & UIContentView { SportsResultView(configuration: self) }
    func updated(for state: UIConfigurationState) -> SportsResultConfiguration { self }
}

final class SportsResultView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private static let posterWidth: CGFloat = 44
    private static let posterHeight: CGFloat = posterWidth * Theme.Size.posterAspect

    private let art = UIView()
    private let poster = SportsPosterView()
    private let stateTile = UIView()
    private let stateIcon = UIImageView()
    private let titleLabel = UILabel()
    private let noteLabel = UILabel()
    private let chevron = UIImageView()
    private let row = UIStackView()

    init(configuration: SportsResultConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        build()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        art.layer.cornerRadius = Theme.Radius.xs
        art.layer.cornerCurve = .continuous
        art.clipsToBounds = true
        stateTile.backgroundColor = Theme.Color.surfaceRaised
        stateTile.layer.borderWidth = 1
        stateTile.layer.borderColor = Theme.Color.artHairline.cgColor
        stateIcon.contentMode = .scaleAspectFit
        stateIcon.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 17, weight: .semibold)
        for view in [stateTile, poster, stateIcon] {
            view.translatesAutoresizingMaskIntoConstraints = false
            art.addSubview(view)
        }
        NSLayoutConstraint.activate([
            art.widthAnchor.constraint(equalToConstant: Self.posterWidth),
            art.heightAnchor.constraint(equalToConstant: Self.posterHeight),
            stateTile.topAnchor.constraint(equalTo: art.topAnchor),
            stateTile.bottomAnchor.constraint(equalTo: art.bottomAnchor),
            stateTile.leadingAnchor.constraint(equalTo: art.leadingAnchor),
            stateTile.trailingAnchor.constraint(equalTo: art.trailingAnchor),
            poster.topAnchor.constraint(equalTo: art.topAnchor),
            poster.bottomAnchor.constraint(equalTo: art.bottomAnchor),
            poster.leadingAnchor.constraint(equalTo: art.leadingAnchor),
            poster.trailingAnchor.constraint(equalTo: art.trailingAnchor),
            stateIcon.centerXAnchor.constraint(equalTo: art.centerXAnchor),
            stateIcon.centerYAnchor.constraint(equalTo: art.centerYAnchor),
        ])

        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 2
        titleLabel.setContentCompressionResistancePriority(.required, for: .vertical)
        noteLabel.font = Theme.Font.footnote
        noteLabel.adjustsFontForContentSizeCategory = true
        noteLabel.textColor = Theme.Color.labelSecondary
        noteLabel.numberOfLines = 2
        noteLabel.setContentCompressionResistancePriority(.required, for: .vertical)

        let text = UIStackView(arrangedSubviews: [titleLabel, noteLabel])
        text.axis = .vertical
        text.spacing = 3
        text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        chevron.image = UIImage(systemName: "chevron.right", withConfiguration: UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold))
        chevron.tintColor = Theme.Color.labelTertiary
        chevron.contentMode = .center
        chevron.setContentHuggingPriority(.required, for: .horizontal)
        chevron.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = self.row
        row.addArrangedSubview(art)
        row.addArrangedSubview(text)
        row.addArrangedSubview(chevron)
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = Theme.Space.s
        row.pin(to: self, insets: NSDirectionalEdgeInsets(top: Theme.Space.xs, leading: Theme.Space.m, bottom: Theme.Space.xs, trailing: Theme.Space.m))

        isAccessibilityElement = true
        accessibilityTraits = .button
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (self: Self, _: UITraitCollection) in self.apply() }
    }

    private func apply() {
        guard let item = (configuration as? SportsResultConfiguration)?.item else { return }
        let artwork = item.showsArtwork
        poster.isHidden = !artwork
        stateTile.isHidden = artwork
        poster.show(path: artwork ? item.posterPath : nil, width: Self.posterWidth, kind: item.kind)
        if !artwork {
            stateIcon.image = UIImage(systemName: stateSymbol(item))
            stateIcon.tintColor = stateTint(item)
        }
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        row.alignment = large ? .top : .center
        let matched = item.state == "matched" || item.state == "edited"
        titleLabel.text = SportsItemLabel.title(item)
        titleLabel.font = matched
            ? Theme.Font.subheadlineSemibold
            : Theme.Font.scaled(.footnote, .monospacedSystemFont(ofSize: 13, weight: .medium))
        titleLabel.numberOfLines = large ? 0 : 2
        titleLabel.lineBreakMode = matched ? .byTruncatingTail : large ? .byCharWrapping : .byTruncatingMiddle
        noteLabel.text = SportsCopy.meta(item)
        noteLabel.isHidden = noteLabel.text?.isEmpty ?? true
        noteLabel.numberOfLines = large ? 0 : 2
        let state = SportsCopy.itemState(item.state)
        accessibilityLabel = matched ? SportsCopy.becomes(item.fileName, SportsItemLabel.title(item)) : item.fileName
        accessibilityValue = [item.state == "matched" ? nil : state, noteLabel.text].compactMap { $0 }.joined(separator: ", ")
    }

    /// What the tile draws for an item with no artwork: the state that needs the owner, or the file's kind.
    private func stateSymbol(_ item: SportsItem) -> String {
        switch item.state {
        case "attention": "questionmark"
        case "failed": "arrow.clockwise"
        case "undone": "arrow.uturn.backward"
        default: item.kind.posterSymbol
        }
    }

    private func stateTint(_ item: SportsItem) -> UIColor {
        switch item.state {
        case "attention", "failed": .systemOrange
        default: Theme.Color.labelSecondary
        }
    }
}
