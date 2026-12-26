import CrucibleCore
import CrucibleDesign
import UIKit

/// The best match for the query: its poster, what it is, and the two things to do with it. The
/// card data is the design system's `TVCardItem` (poster, title, type line, highlighted query); the
/// view itself never takes focus, the Play and open buttons do. Hosted in a `TVHostCell`.
final class TVSearchTopResultView: UIView {
    private static let posterSize = CGSize(width: 200, height: 300)

    /// Taller than the poster for a title found from a description, whose reason can take two lines.
    static func height(for found: FoundTitle?) -> CGFloat {
        found?.reason == nil ? posterSize.height : 360
    }

    private let playButton: UIButton?
    private let openButton: UIButton
    private let sceneButton: UIButton?

    /// `found` is why this is the title the viewer described and where its scene begins, when Crucible Server found it.
    init(
        card: TVCardItem,
        found: FoundTitle?,
        playTitle: String?,
        openTitle: String,
        onPlay: @escaping @MainActor () -> Void,
        onPlayScene: @escaping @MainActor (Double) -> Void,
        onOpen: @escaping @MainActor () -> Void
    ) {
        sceneButton = found?.sceneStart.map { start in
            let button = TVButton.make(.glass, title: SearchCopy.playScene(at: start), symbol: "text.bubble") { onPlayScene(start) }
            button.accessibilityIdentifier = "search.top.scene"
            return button
        }
        playButton = playTitle.map { title in
            let button = TVButton.make(.primary, title: title, symbol: "play.fill", action: onPlay)
            button.accessibilityLabel = String(localized: "\(title) \(card.title)")
            button.accessibilityIdentifier = "search.top.play"
            return button
        }
        openButton = TVButton.make(.glass, title: openTitle, action: onOpen)
        super.init(frame: .zero)
        openButton.accessibilityLabel = String(localized: "\(openTitle), \(card.title)")
        openButton.accessibilityIdentifier = "search.top.open"
        buildHierarchy(card: card, reason: found?.reason)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        [playButton ?? openButton]
    }

    private func buildHierarchy(card: TVCardItem, reason: String?) {
        let artwork = TVArtworkView(kind: .poster, nominalSize: Self.posterSize, placeholderSymbol: card.placeholderSymbol)
        artwork.setArtwork(path: card.artworkPath, placeholderSymbol: card.placeholderSymbol)
        artwork.translatesAutoresizingMaskIntoConstraints = false

        let eyebrow = UILabel()
        eyebrow.text = SearchCopy.topResultEyebrow.uppercased()
        eyebrow.font = TVFont.eyebrow
        eyebrow.textColor = Theme.Color.accentText
        let title = UILabel()
        title.attributedText = .highlighting(card.title, query: card.highlight, font: TVFont.screenTitle, color: Theme.Color.label)
        title.numberOfLines = reason == nil ? 2 : 1
        let meta = UILabel()
        meta.text = card.subtitle
        meta.font = TVFont.screenSummary
        meta.textColor = Theme.Color.labelSecondary

        let why = UILabel()
        why.text = reason
        why.isHidden = reason == nil
        why.font = TVFont.screenDetail
        why.textColor = Theme.Color.label
        why.numberOfLines = 2

        let buttons = UIStackView(arrangedSubviews: [playButton, sceneButton, openButton].compactMap { $0 })
        buttons.axis = .horizontal
        buttons.spacing = Theme.Space.m

        let text = UIStackView(arrangedSubviews: [eyebrow, title, meta, why, buttons])
        text.axis = .vertical
        text.alignment = .leading
        text.spacing = Theme.Space.xs
        text.setCustomSpacing(reason == nil ? Theme.Space.m : Theme.Space.xs, after: meta)
        text.setCustomSpacing(Theme.Space.m, after: why)
        text.translatesAutoresizingMaskIntoConstraints = false

        addSubview(artwork)
        addSubview(text)
        NSLayoutConstraint.activate([
            artwork.leadingAnchor.constraint(equalTo: leadingAnchor),
            artwork.topAnchor.constraint(equalTo: topAnchor),
            artwork.widthAnchor.constraint(equalToConstant: Self.posterSize.width),
            artwork.heightAnchor.constraint(equalToConstant: Self.posterSize.height),
            text.leadingAnchor.constraint(equalTo: artwork.trailingAnchor, constant: TVMetrics.gutter),
            text.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor),
            reason == nil ? text.centerYAnchor.constraint(equalTo: artwork.centerYAnchor) : text.topAnchor.constraint(equalTo: topAnchor),
        ])
    }
}
