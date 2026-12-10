import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// What a Discover title's hero shows, gathered as the page learns it: the title itself, what Trakt answered, where it
/// stands on the viewer's server, whether it is on their Trakt watchlist, and its trailer.
struct DiscoverHeroConfiguration {
    var item: DiscoveryItem
    var detail: DiscoveryDetail?
    var availability: DiscoveryAvailability
    var watchlisted: Bool
    var trailer: URL?
}

/// A Discover title's hero (`DiscoveryDetailHeroContentView`): the poster beside Trakt's name over the title, its tagline,
/// its year, length and certification, its genres and score against the backdrop, where it stands in the corner, and the
/// actions a viewer takes from the page, the first one filled in Trakt's purple.
@MainActor
final class DiscoverDetailHero: View {
    /// The primary action: Open in Crucible for a title the server plays, the request state otherwise, which opens the
    /// request sheet.
    var onPrimary: (() -> Void)?
    /// The Trakt watchlist toggle.
    var onWatchlist: (() -> Void)?
    /// The trailer, when Trakt carries one.
    var onTrailer: (() -> Void)?
    /// The title page's menu.
    var onMore: (() -> Void)?

    private let poster = ArtworkView()
    private let actions = DetailActionRow()
    private var configuration: DiscoverHeroConfiguration?

    private struct Layout {
        var poster: Rect
        var eyebrow: TextLayout
        var title: TextLayout
        var tagline: TextLayout?
        var meta: TextLayout?
        var genres: TextLayout?
        var score: (text: TextLayout, width: Float)?
        var actionsY: Float
        var actionsHeight: Float
        var height: Float
    }

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        poster.cornerRadius = Theme.current.metrics.cardCornerRadius
        actions.tint = Brand.trakt
        addSubview(poster)
        addSubview(actions)
    }

    /// What a screen reader reads for the block's text; the actions read on their own.
    override var accessibilityRole: AccessibilityRole { configuration == nil ? .none : .heading }
    override var accessibilityLabel: String? {
        guard let configuration else { return nil }
        let item = configuration.detail?.item ?? configuration.item
        return [item.title, item.tagline, item.metaLine, item.displayGenres.prefix(3).joined(separator: ", ")]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ". ")
    }

    /// The button a screen puts the focus on as it opens.
    var preferredFocus: View? { actions.preferredFocusView }

    /// Puts a title's current answer on the hero.
    func configure(_ newConfiguration: DiscoverHeroConfiguration) {
        configuration = newConfiguration
        let item = newConfiguration.detail?.item ?? newConfiguration.item
        poster.source = DiscoverArt.poster(item)
        actions.setActions(actionList(for: newConfiguration))
        setNeedsLayout()
        superview?.setNeedsLayout()
        setNeedsDisplay()
    }

    private func actionList(for configuration: DiscoverHeroConfiguration) -> [DetailAction] {
        let item = configuration.detail?.item ?? configuration.item
        let availability = configuration.availability
        let canWatchlist = TraktAccount.shared.isConnected && item.ids.trakt != nil
        var list = [
            DetailAction(id: "discover.primary", title: DiscoverActions.requestTitle(availability),
                         symbol: DiscoverActions.requestSymbol(availability), isPrimary: true,
                         behaviour: .run { [weak self] in self?.onPrimary?() }),
        ]
        let watchlisted = configuration.watchlisted
        list.append(DetailAction(id: "discover.watchlist", title: String(localized: "Watchlist", comment: "Button that saves a Discover title to the Trakt watchlist"),
                                 symbol: watchlisted ? "bookmark.fill" : "bookmark", isEnabled: canWatchlist,
                                 behaviour: .run { [weak self] in self?.onWatchlist?() }))
        if configuration.trailer != nil {
            list.append(DetailAction(id: "discover.trailer", title: DiscoveryCopy.trailer, symbol: "play.rectangle",
                                     behaviour: .run { [weak self] in self?.onTrailer?() }))
        }
        list.append(DetailAction(id: "discover.more", title: String(localized: "More", comment: "Button that opens the rest of a Discover title's actions"),
                                 symbol: "ellipsis", behaviour: .run { [weak self] in self?.onMore?() }))
        return list
    }

    private func layout(width: Float, scale: Float) -> Layout {
        let metrics = Theme.current.metrics
        let type = Theme.current.type
        let item = configuration?.detail?.item ?? configuration?.item ?? DiscoveryItem(kind: .movie, title: "")
        let margin = metrics.sideMargin
        let posterWidth = metrics.tv(200)
        let posterRect = Rect(x: margin, y: 0, width: posterWidth, height: (posterWidth * 1.5).rounded())
        let textX = posterRect.maxX + metrics.tv(48)
        let column = max(width - textX - margin, metrics.tv(240))
        let eyebrows = TextLayout(TraktCopy.name.uppercased(), font: eyebrowFont, maxWidth: column, scale: scale)
        let title = TextLayout(item.title, font: type.title1, maxWidth: column, maxLines: 3, scale: scale)
        let taglineText = item.tagline ?? ""
        let tagline = taglineText.isEmpty ? nil
            : TextLayout(taglineText, font: taglineFont, maxWidth: column, maxLines: 2, scale: scale)
        let scoreText = DiscoveryCopy.rating(item.rating)
        let score = scoreText.map { text in
            (text: TextLayout(text, font: type.badge, scale: scale), width: scoreWidth(for: text, scale: scale))
        }
        let metaText = [item.year.map(String.init), item.runtimeText, item.certification]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ·  ")
        let scoreRoom = score.map { $0.width + metrics.tv(16) } ?? 0
        let meta = metaText.isEmpty ? nil : TextLayout(metaText, font: type.callout, maxWidth: max(column - scoreRoom, 1), scale: scale)
        let genresText = item.displayGenres.prefix(3).joined(separator: "  ·  ")
        let genres = genresText.isEmpty ? nil : TextLayout(genresText, font: type.footnote, maxWidth: column, maxLines: 2, scale: scale)

        var y: Float = 0
        y += eyebrows.size.height
        y += metrics.tv(10)
        y += title.size.height
        if let tagline {
            y += metrics.tv(8)
            y += tagline.size.height
        }
        let scoreHeight = score.map { $0.text.size.height + metrics.badgeInsetVertical * 2 } ?? 0
        let metaHeight = max(meta?.size.height ?? 0, scoreHeight)
        if metaHeight > 0 {
            y += metrics.tv(14)
            y += metaHeight
        }
        if let genres {
            y += metrics.tv(10)
            y += genres.size.height
        }
        let contentBottom = max(posterRect.maxY, y)
        let actionsHeight = actions.sizeThatFits(Size(width: width, height: 0)).height
        let actionsY = contentBottom + metrics.tv(8)
        return Layout(poster: posterRect, eyebrow: eyebrows, title: title, tagline: tagline, meta: meta, genres: genres,
                      score: score, actionsY: actionsY, actionsHeight: actionsHeight, height: actionsY + actionsHeight)
    }

    private var eyebrowFont: Font {
        var font = Theme.current.type.caption1
        font.letterSpacing = 1.4
        return font
    }

    private var taglineFont: Font {
        var font = Theme.current.type.subheadline
        font.italic = true
        return font
    }

    private func scoreWidth(for text: String, scale: Float) -> Float {
        let metrics = Theme.current.metrics
        let layout = TextLayout(text, font: Theme.current.type.badge, scale: scale)
        return (metrics.badgeInsetHorizontal * 2 + metrics.tv(8) + metrics.tv(8) + layout.size.width).rounded(.up)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: layout(width: size.width, scale: window?.scale ?? 1).height)
    }

    override func layoutSubviews() {
        let laidOut = layout(width: frame.width, scale: window?.scale ?? 1)
        poster.frame = laidOut.poster
        actions.frame = Rect(x: 0, y: laidOut.actionsY, width: frame.width, height: laidOut.actionsHeight)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let palette = Theme.current.palette
        let metrics = Theme.current.metrics
        let laidOut = layout(width: frame.width, scale: scale)
        let textX = laidOut.poster.maxX + metrics.tv(48)
        var y: Float = 0
        context.text(laidOut.eyebrow, at: Point(x: textX, y: y), color: Brand.traktOnArt)
        y += laidOut.eyebrow.size.height + metrics.tv(10)
        context.text(laidOut.title, at: Point(x: textX, y: y), color: palette.onArt)
        y += laidOut.title.size.height
        if let tagline = laidOut.tagline {
            y += metrics.tv(8)
            context.text(tagline, at: Point(x: textX, y: y), color: palette.onArtSecondary)
            y += tagline.size.height
        }
        let scoreHeight = laidOut.score.map { $0.text.size.height + metrics.badgeInsetVertical * 2 } ?? 0
        let metaHeight = max(laidOut.meta?.size.height ?? 0, scoreHeight)
        if metaHeight > 0 {
            y += metrics.tv(14)
            let top = y + ((metaHeight - scoreHeight) / 2).rounded()
            var leading = textX
            if let score = laidOut.score {
                leading = drawScore(score, at: Point(x: textX, y: top), scale: scale, context: &context) + metrics.tv(16)
            }
            if let meta = laidOut.meta {
                context.text(meta, at: Point(x: leading, y: y + ((metaHeight - meta.size.height) / 2).rounded()), color: palette.onArtSecondary)
            }
            y += metaHeight
        }
        if let genres = laidOut.genres {
            y += metrics.tv(10)
            context.text(genres, at: Point(x: textX, y: y), color: palette.onArtMuted)
        }
        drawAvailability(scale: scale, context: &context)
    }

    /// The score on a dark capsule with Trakt's dot, as the cards draw it, clear of the backdrop behind.
    private func drawScore(_ score: (text: TextLayout, width: Float), at origin: Point, scale: Float, context: inout DrawContext) -> Float {
        let metrics = Theme.current.metrics
        let height = score.text.size.height + metrics.badgeInsetVertical * 2
        let capsule = Rect(x: origin.x, y: origin.y, width: score.width, height: height)
        context.fill(capsule, radius: height / 2, color: Color.shade(0.62))
        let dot = metrics.tv(8)
        let gap = metrics.tv(8)
        context.fill(Rect(x: capsule.x + metrics.badgeInsetHorizontal, y: capsule.midY - dot / 2, width: dot, height: dot), radius: dot / 2,
                     color: Brand.traktOnArt)
        context.text(score.text, at: Point(x: capsule.x + metrics.badgeInsetHorizontal + dot + gap, y: capsule.y + metrics.badgeInsetVertical),
                     color: Theme.current.palette.onArt)
        return capsule.maxX
    }

    /// Where the title stands, in the page's top-right corner, coloured by meaning as a card's pill is.
    private func drawAvailability(scale: Float, context: inout DrawContext) {
        guard let configuration, let text = DiscoveryCopy.badge(configuration.availability), !text.isEmpty else { return }
        let metrics = Theme.current.metrics
        let maxWidth = frame.width - metrics.sideMargin * 2
        let width = min(DiscoverCardDecorations.availabilityWidth(text, scale: scale), maxWidth)
        BadgeStyle.draw(text, at: Point(x: frame.width - metrics.sideMargin - width, y: 0), maxWidth: maxWidth, scale: scale,
                        tone: DiscoverCards.tone(configuration.availability), context: &context)
    }
}
