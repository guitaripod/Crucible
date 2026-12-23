import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The colours of the Discover tab: Trakt's purple wherever the rest of the app wears its amber, over the app's own canvas
/// and surfaces. Purple marks one thing in a view, never a wash.
enum DiscoveryPalette {
    /// Trakt's purple, exactly as the brand mark in the app draws it.
    static let accent = UIColor(hex: 0x6438D0)

    /// The deeper cut of Trakt's purple, which a light canvas needs before purple is readable.
    static let accentDeep = UIColor(hex: 0x47249C)

    /// Trakt purple for words and small marks: the bright cut on the dark canvas, the deepened cut on the light one.
    static let accentText = UIColor { trait in
        trait.userInterfaceStyle == .dark ? UIColor(hex: 0xB49CFF) : DiscoveryPalette.accentDeep
    }

    /// The sixteen percent of purple a selected chip wears as its background.
    static let accentTint = accent.withAlphaComponent(0.16)

    /// The colour of a word or a glyph on a filled purple control.
    static let onAccent = UIColor.white

    /// Trakt purple for anything drawn over artwork or the near-black glass, where the solid purple is too dark.
    static let accentOnArt = UIColor(hex: 0xB49CFF)

    /// Plex's gold, for the badge of a title the server already plays.
    static let gold = UIColor(hex: 0xE5A00D)

    /// A title that has arrived and is ready to play.
    static let ok = Theme.Color.statusOK

    /// The near-black a score pill is drawn on, so a bright poster never washes the number out.
    static let ink = UIColor(hex: 0x111111)

    /// The wash a hero may lay over its backdrop: Trakt purple through its deeper cut and out, for the corner that names Trakt.
    static func heroColors() -> [UIColor] {
        [accent.withAlphaComponent(0.55), accentDeep.withAlphaComponent(0.3), ink.withAlphaComponent(0)]
    }
}

/// The type of the Discover tab: the house fonts everywhere, the rounded design for numbers, every size on Dynamic Type and
/// nothing below eleven points.
enum DiscoveryType {
    /// The uppercase, tracked line that names Trakt above the hero or a shelf.
    static var eyebrow: UIFont {
        Theme.Font.scaled(.caption2, 11, .heavy, maximum: 15)
    }

    /// The featured title over a hero's backdrop.
    static var heroTitle: UIFont {
        Theme.Font.scaled(.largeTitle, 34, .bold, maximum: 48)
    }

    /// A hero's year, length, genre and score.
    static var heroMeta: UIFont {
        Theme.Font.scaled(.subheadline, 15, .semibold, maximum: 24)
    }

    /// A shelf's name.
    static var shelfTitle: UIFont {
        Theme.Font.scaled(.title3, 20, .bold, maximum: 30)
    }

    /// The line under a shelf's name, and a hero's story under its title.
    static var shelfSubtitle: UIFont {
        Theme.Font.scaled(.footnote, 13, .regular, maximum: 20)
    }

    /// A card's title under its poster.
    static var cardTitle: UIFont {
        Theme.Font.scaled(.footnote, 13, .semibold, maximum: 20)
    }

    /// A card's year, length and genre under its title.
    static var cardMeta: UIFont {
        Theme.Font.scaled(.caption1, 12, .regular, maximum: 18)
    }

    /// A chart place, in the rounded design the app counts with.
    static var rank: UIFont {
        rounded(Theme.Font.scaled(.title2, 28, .heavy, maximum: 44))
    }

    /// A Trakt score, in the same rounded design as the ranks.
    static var score: UIFont {
        rounded(Theme.Font.scaled(.caption1, 12, .heavy, maximum: 18))
    }

    /// The running text of a story or an empty state.
    static var body: UIFont {
        Theme.Font.body
    }

    /// The word inside a pill or a badge.
    static var pill: UIFont {
        Theme.Font.scaled(.caption2, 11, .bold, maximum: 15)
    }

    /// The house font in the rounded design numbers are drawn in.
    private static func rounded(_ font: UIFont) -> UIFont {
        font.withSystemDesign(.rounded)
    }
}

/// The controls of the Discover tab: Trakt's purple primary, glass for everything beside it, and the pills a card and a hero wear
/// for a score or for where a title stands on the viewer's server.
@MainActor
enum DiscoveryStyle {
    /// The one filled control of a view, in Trakt's purple: the hero's Request, or the way to connect Trakt.
    static func primaryButton(title: String, symbol: String) -> UIButton {
        let button = UIButton(configuration: primaryConfiguration(title: title, symbol: symbol))
        button.isPointerInteractionEnabled = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.primaryButtonHeight).isActive = true
        return button
    }

    /// A glass capsule for the action beside the primary one, such as the hero's Watchlist.
    static func secondaryButton(title: String, symbol: String) -> UIButton {
        let button = UIButton(configuration: secondaryConfiguration(title: title, symbol: symbol))
        button.isPointerInteractionEnabled = true
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
        return button
    }

    /// A round glass control for a single symbol, at the smallest size a finger may hit.
    static func iconButton(symbol: String, accessibilityLabel: String) -> UIButton {
        var config = Glass.glassButton {
            var fallback = UIButton.Configuration.filled()
            fallback.baseBackgroundColor = Theme.Color.surfaceRaised
            return fallback
        }
        config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 18, weight: .medium))
        config.baseForegroundColor = Theme.Color.label
        config.cornerStyle = .capsule
        config.contentInsets = .zero
        let button = UIButton(configuration: config)
        button.isPointerInteractionEnabled = true
        button.accessibilityLabel = accessibilityLabel
        button.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            button.widthAnchor.constraint(equalToConstant: Theme.Size.iconButton),
            button.heightAnchor.constraint(equalToConstant: Theme.Size.iconButton),
        ])
        return button
    }

    /// Paints the primary look onto a button that is already on screen, keeping its place and its actions.
    static func applyPrimary(_ button: UIButton, title: String, symbol: String) {
        button.configuration = primaryConfiguration(title: title, symbol: symbol)
    }

    /// Paints the glass look onto a button that is already on screen, keeping its place and its actions.
    static func applySecondary(_ button: UIButton, title: String, symbol: String) {
        button.configuration = secondaryConfiguration(title: title, symbol: symbol)
    }

    /// A word in a capsule tinted with its own colour, for a count or a state that is not on artwork.
    static func pill(title: String, tint: UIColor) -> UILabel {
        let label = DiscoveryCapsuleLabel()
        label.text = title
        label.font = DiscoveryType.pill
        label.adjustsFontForContentSizeCategory = true
        label.textColor = tint
        label.backgroundColor = tint.withAlphaComponent(0.16)
        label.accessibilityLabel = title
        return label
    }

    /// Trakt's score on a card: a red dot and the percentage, out of focus while the viewer has scores blurred, white on the
    /// near-black glass that reads over any poster.
    static func ratingPill(_ text: CoverableText) -> UIView {
        capsule(text: text, textColor: .white, dotColor: DiscoveryPalette.accentOnArt, font: DiscoveryType.score)
    }

    /// Where a title stands on the viewer's server, in the colour of that state, over the same near-black glass.
    static func availabilityPill(_ text: String, color: UIColor) -> UIView {
        capsule(text: CoverableText(text), textColor: color, dotColor: color, font: DiscoveryType.pill)
    }

    private static func primaryConfiguration(title: String, symbol: String) -> UIButton.Configuration {
        var config = UIButton.Configuration.filled()
        config.title = title
        config.baseBackgroundColor = DiscoveryPalette.accent
        config.baseForegroundColor = DiscoveryPalette.onAccent
        config.cornerStyle = .capsule
        config.imagePadding = 8
        config.contentInsets = NSDirectionalEdgeInsets(top: 14, leading: 24, bottom: 14, trailing: 24)
        config.titleLineBreakMode = .byWordWrapping
        if !symbol.isEmpty {
            config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        }
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.buttonLabel
            return outgoing
        }
        return config
    }

    private static func secondaryConfiguration(title: String, symbol: String) -> UIButton.Configuration {
        var config = Glass.glassButton {
            var fallback = UIButton.Configuration.filled()
            fallback.baseBackgroundColor = Theme.Color.surfaceRaised
            return fallback
        }
        config.title = title
        config.baseForegroundColor = Theme.Color.label
        config.cornerStyle = .capsule
        config.imagePadding = 8
        config.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 18, bottom: 12, trailing: 18)
        config.titleLineBreakMode = .byWordWrapping
        if !symbol.isEmpty {
            config.image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .semibold))
        }
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.buttonLabel
            return outgoing
        }
        return config
    }

    /// A capsule of near-black glass holding a coloured dot and a word, sized by the word so it grows with Dynamic Type.
    private static func capsule(text: CoverableText, textColor: UIColor, dotColor: UIColor, font: UIFont) -> UIView {
        let container = DiscoveryCapsuleContainer()
        container.isAccessibilityElement = false

        let glass = Glass.effectView(fallback: .systemUltraThinMaterialDark)
        glass.translatesAutoresizingMaskIntoConstraints = false
        glass.layer.cornerCurve = .continuous
        glass.clipsToBounds = true
        container.glass = glass
        container.addSubview(glass)

        let shade = UIView()
        shade.backgroundColor = DiscoveryPalette.ink.withAlphaComponent(0.55)
        shade.translatesAutoresizingMaskIntoConstraints = false
        glass.contentView.addSubview(shade)

        let label = CoverableLabel()
        label.show(text)
        label.font = font
        label.adjustsFontForContentSizeCategory = true
        label.textColor = textColor
        label.lineBreakMode = .byTruncatingTail
        label.setContentHuggingPriority(.required, for: .horizontal)
        label.setContentCompressionResistancePriority(.required, for: .horizontal)

        let row = UIStackView()
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 4
        let dot = UIView()
        dot.backgroundColor = dotColor
        dot.layer.cornerRadius = 3
        dot.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            dot.widthAnchor.constraint(equalToConstant: 6),
            dot.heightAnchor.constraint(equalToConstant: 6),
        ])
        row.addArrangedSubview(dot)
        row.addArrangedSubview(label)
        row.translatesAutoresizingMaskIntoConstraints = false
        shade.addSubview(row)

        NSLayoutConstraint.activate([
            glass.topAnchor.constraint(equalTo: container.topAnchor),
            glass.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            glass.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            glass.bottomAnchor.constraint(equalTo: container.bottomAnchor),

            shade.topAnchor.constraint(equalTo: glass.contentView.topAnchor),
            shade.leadingAnchor.constraint(equalTo: glass.contentView.leadingAnchor),
            shade.trailingAnchor.constraint(equalTo: glass.contentView.trailingAnchor),
            shade.bottomAnchor.constraint(equalTo: glass.contentView.bottomAnchor),

            row.topAnchor.constraint(equalTo: shade.topAnchor, constant: 4),
            row.bottomAnchor.constraint(equalTo: shade.bottomAnchor, constant: -4),
            row.leadingAnchor.constraint(equalTo: shade.leadingAnchor, constant: 8),
            row.trailingAnchor.constraint(equalTo: shade.trailingAnchor, constant: -8),
        ])
        return container
    }
}

/// A label that draws its words inside a capsule's padding and rounds itself to the height it is given.
private final class DiscoveryCapsuleLabel: UILabel {
    private let padding = UIEdgeInsets(top: 4, left: 9, bottom: 4, right: 9)

    override init(frame: CGRect) {
        super.init(frame: frame)
        textAlignment = .center
        clipsToBounds = true
        layer.cornerCurve = .continuous
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func drawText(in rect: CGRect) {
        super.drawText(in: rect.inset(by: readingInsets))
    }

    override var intrinsicContentSize: CGSize {
        let size = super.intrinsicContentSize
        return CGSize(width: size.width + padding.left + padding.right, height: size.height + padding.top + padding.bottom)
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let fitted = super.sizeThatFits(size)
        return CGSize(width: fitted.width + padding.left + padding.right, height: fitted.height + padding.top + padding.bottom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        layer.cornerRadius = bounds.height / 2
    }

    /// The padding on the side the reader's layout direction starts from.
    private var readingInsets: UIEdgeInsets {
        effectiveUserInterfaceLayoutDirection == .rightToLeft
            ? UIEdgeInsets(top: padding.top, left: padding.right, bottom: padding.bottom, right: padding.left)
            : padding
    }
}

/// The rounded glass behind a score or availability pill, rounded to half its own height so a larger text size still
/// makes a clean capsule rather than a rounded rectangle with straight sides.
private final class DiscoveryCapsuleContainer: UIView {
    weak var glass: UIVisualEffectView?

    override func layoutSubviews() {
        super.layoutSubviews()
        glass?.layer.cornerRadius = bounds.height / 2
    }
}
