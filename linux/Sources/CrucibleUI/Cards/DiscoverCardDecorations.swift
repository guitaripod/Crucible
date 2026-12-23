import Foundation
import Kiln

/// What a Discover card's availability pill means, which picks its colour: the server plays it, Seerr has it, has some of it,
/// is getting it, or refused it.
public enum DiscoverCardTone: Hashable, Sendable {
    case onServer, available, partial, incoming, neutral
}

/// The Discover card's own marks on its artwork (`DiscoveryCardContentView`): the chart position top-left with the places it
/// moved under it, where the title stands top-right, and its score bottom-left. Cards that carry none of them draw nothing
/// new, and the caption below is never touched.
@MainActor
public enum DiscoverCardDecorations {
    public static func draw(_ item: CardItem, in art: Rect, scale: Float, context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let inset = metrics.badgeInset
        let leading = art.x + inset
        let top = art.y + inset
        if let rank = item.rank {
            drawRank(rank, movement: item.rankMovement, at: Point(x: leading, y: top), width: art.width - inset * 2, scale: scale,
                     context: &context)
        }
        if let availability = item.availability, !availability.isEmpty {
            let maxWidth = art.width - inset * 2
            let width = min(availabilityWidth(availability, scale: scale), maxWidth)
            BadgeStyle.draw(availability, at: Point(x: art.maxX - inset - width, y: top), maxWidth: maxWidth, scale: scale,
                            tone: item.availabilityTone, context: &context)
        }
        if let score = item.score, !score.isEmpty {
            drawScore(score, isCovered: item.coversScore, in: art, inset: inset, scale: scale, context: &context)
        }
    }

    /// How wide an availability pill for `text` is drawn, so the top-right corner can line it up from its trailing edge.
    public static func availabilityWidth(_ text: String, scale: Float) -> Float {
        TextLayout(text, font: Theme.current.type.badge, scale: scale).size.width + Theme.current.metrics.badgeInsetHorizontal * 2
    }

    /// The chart position, purple over a dark offset copy so it reads on any still, with the places it moved under it.
    private static func drawRank(_ rank: Int, movement: Int?, at origin: Point, width: Float, scale: Float, context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let offset = metrics.tv(2)
        let layout = TextLayout("#\(rank)", font: Font(size: metrics.tv(34), weight: .heavy), maxWidth: width, scale: scale)
        context.text(layout, at: Point(x: origin.x + offset, y: origin.y + offset), color: Color.shade(0.55))
        context.text(layout, at: origin, color: Brand.traktOnArt)
        guard let movement else { return }
        drawMovement(movement, at: Point(x: origin.x, y: origin.y + layout.size.height), scale: scale, context: &context)
    }

    /// Up is purple, down and no change are white, as the chart says them: a filled triangle and the count, or a dash.
    private static func drawMovement(_ movement: Int, at origin: Point, scale: Float, context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let font = Font(size: metrics.tv(16), weight: .heavy)
        let color = movement > 0 ? Brand.traktOnArt : Color.white.withAlpha(0.78)
        let glyph = metrics.tv(13)
        let gap = metrics.tv(5)
        let line = TextLayout("0", font: font, scale: scale).size.height
        let symbol: Symbol = movement > 0 ? "arrowtriangle.up.fill" : movement < 0 ? "arrowtriangle.down.fill" : "minus"
        let glyphRect = Rect(x: origin.x, y: origin.y + ((line - glyph) / 2).rounded(), width: glyph, height: glyph)
        context.symbol(symbol, in: glyphRect, color: color)
        guard movement != 0 else { return }
        let layout = TextLayout("\(abs(movement))", font: font, scale: scale)
        context.text(layout, at: Point(x: origin.x + glyph + gap, y: origin.y), color: color)
    }

    /// A title's score at the artwork's foot: a small purple dot and the number on a dark capsule.
    private static func drawScore(_ text: String, isCovered: Bool, in art: Rect, inset: Float, scale: Float, context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let dot = metrics.tv(8)
        let gap = metrics.tv(8)
        let padding = metrics.badgeInsetHorizontal
        let chrome = padding * 2 + dot + gap
        let layout = TextLayout(text, font: Theme.current.type.badge, maxWidth: max(art.width - inset * 2 - chrome, 1), scale: scale)
            .blurred(isCovered)
        let height = layout.size.height + metrics.badgeInsetVertical * 2
        let capsule = Rect(x: art.x + inset, y: art.maxY - inset - height, width: chrome + layout.size.width, height: height)
        context.fill(capsule, radius: height / 2, color: Color.shade(0.62))
        context.fill(Rect(x: capsule.x + padding, y: capsule.midY - dot / 2, width: dot, height: dot), radius: dot / 2, color: Brand.traktOnArt)
        context.clipped(to: capsule) { context in
            context.text(layout, at: Point(x: capsule.x + padding + dot + gap, y: capsule.y + metrics.badgeInsetVertical),
                         color: Theme.current.palette.onArt)
        }
    }
}
