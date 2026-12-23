import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The pulse of a title's Trakt community (`TVCommunityPulseView`), inside a focusable panel: Trakt's score with how its
/// voters spread, how many watch, play, list, discuss and love the title, and who is watching right now. In a narrow panel
/// (a board's aside) who is watching takes a line of its own under the score and the counts wrap onto more lines, so
/// nothing overlaps or runs past the panel's edge. A score or votes the viewer has blurred are drawn out of focus.
@MainActor
final class CommunityPulseContent: View {
    private let mark = BrandMarkView("trakt")
    private let histogram = RatingHistogramView()
    private var faces: [TraktAvatarView] = []
    private var covered: CoveredCommunity?
    private var snapshot: TraktCommunity.Snapshot? { covered?.snapshot }

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        [mark, histogram].forEach(addSubview)
    }

    override var isPointerInteractive: Bool { false }

    /// The score and its votes, who is watching now, then each count with its name.
    override var accessibilityLabel: String? {
        guard let snapshot else { return nil }
        var parts = [TraktCommunityCopy.title]
        if let cover = covered?.pulseCover { parts.append(cover) }
        if let score = snapshot.score, covered?.coversScore == false { parts += [TraktCopy.value(score), TraktCopy.detail(score)] }
        if !snapshot.watching.isEmpty { parts.append(TraktCommunityCopy.watchingNow(snapshot.watching.count)) }
        parts += stats.map { "\(Formatters.compactCount($0.value)) \($0.label)" }
        return parts.joined(separator: ", ")
    }

    func apply(_ covered: CoveredCommunity, animatesBars: Bool) {
        self.covered = covered
        let snapshot = covered.snapshot
        mark.isHidden = snapshot.score == nil
        histogram.isHidden = snapshot.distribution == nil
        if let distribution = snapshot.distribution { histogram.show(distribution, animated: animatesBars) }
        histogram.isBlurred = covered.coversVotes
        let watching = Array(snapshot.watching.prefix(5))
        while faces.count < watching.count {
            let face = TraktAvatarView()
            faces.append(face)
            addSubview(face)
        }
        for (index, face) in faces.enumerated() {
            face.isHidden = index >= watching.count
            if index < watching.count { face.configure(watching[index]) }
        }
        setNeedsLayout()
        setNeedsDisplay()
    }

    private var metrics: Metrics { Theme.current.metrics }
    private var scoreFont: Font { Font(size: metrics.tv(88), weight: .heavy) }
    private var numberFont: Font { Font(size: metrics.tv(40), weight: .bold) }
    private var markSide: Float { metrics.tv(44) }
    private var faceSide: Float { metrics.tv(48) }

    private var stats: [(symbol: Symbol, value: Int, label: String)] {
        guard let stats = snapshot?.stats else { return [] }
        var entries: [(Symbol, Int, String)] = [
            ("eye.fill", stats.watchers, TraktCommunityCopy.statWatchers),
            ("play.fill", stats.plays, TraktCommunityCopy.statPlays),
            ("list.bullet.rectangle.fill", stats.lists, TraktCommunityCopy.statLists),
            ("bubble.left.fill", stats.comments, TraktCommunityCopy.statComments),
        ]
        if let favorited = stats.favorited, favorited > 0 { entries.append(("heart.fill", favorited, TraktCommunityCopy.statFavorites)) }
        return entries
    }

    private var topHeight: Float {
        let score: Float = snapshot?.score == nil ? 0 : scoreFont.size * 1.25 + Theme.current.type.cardSubtitle.size * 1.4
        let bars: Float = snapshot?.distribution == nil ? 0 : histogram.sizeThatFits(Size(width: metrics.tv(600), height: 0)).height
        let live: Float = snapshot?.watching.isEmpty == false ? faceSide : 0
        return max(score, bars, live)
    }

    private var tileHeight: Float {
        numberFont.size * 1.3 + Theme.current.type.cardSubtitle.size * 1.4
    }

    private var tileGap: Float { metrics.tv(48) }
    private var tileLineGap: Float { metrics.tv(24) }

    /// Where the pulse's parts go across `width`: whether who is watching fits beside the histogram, and each count's
    /// place in lines under the top.
    private struct Arrangement {
        var liveInline: Bool
        var liveTop: Float
        var tilesTop: Float
        var tiles: [Point]
        var height: Float
    }

    private func arrangement(width: Float, scale: Float) -> Arrangement {
        let top = topHeight
        let hasLive = snapshot?.watching.isEmpty == false
        let barsEnd = histogram.isHidden ? (snapshot?.score == nil ? 0 : scoreWidth(scale: scale)) : barsX(scale: scale) + barsWidth
        let liveInline = !hasLive || barsEnd + metrics.tv(48) + liveWidth(scale: scale) <= width
        var y = top
        let liveTop = liveInline ? 0 : y + metrics.tv(28)
        if !liveInline { y = liveTop + faceSide }
        var tiles: [Point] = []
        let tilesTop = y + (y > 0 && !stats.isEmpty ? metrics.tv(36) : 0)
        var x: Float = 0
        var line: Float = 0
        for tileWidth in tileWidths(scale: scale) {
            if x > 0, x + tileWidth > width {
                x = 0
                line += 1
            }
            tiles.append(Point(x: x, y: tilesTop + line * (tileHeight + tileLineGap)))
            x += tileWidth + tileGap
        }
        let height = stats.isEmpty ? y : tilesTop + (line + 1) * tileHeight + line * tileLineGap
        return Arrangement(liveInline: liveInline, liveTop: liveTop, tilesTop: tilesTop, tiles: tiles, height: height)
    }

    private func tileWidths(scale: Float) -> [Float] {
        let icon = metrics.tv(28)
        return stats.map { entry in
            let number = TextLayout(Formatters.compactCount(entry.value), font: numberFont, scale: scale)
            let caption = TextLayout(entry.label, font: Theme.current.type.cardSubtitle, scale: scale)
            return max(icon + metrics.tv(12) + number.size.width, caption.size.width)
        }
    }

    /// The red dot, "Watching now" and the faces, end to end.
    private func liveWidth(scale: Float) -> Float {
        guard let snapshot, !snapshot.watching.isEmpty else { return 0 }
        let label = TextLayout(TraktCommunityCopy.watchingNow(snapshot.watching.count), font: Theme.current.type.cardTitle, scale: scale)
        let shown = Float(min(snapshot.watching.count, 5))
        return metrics.tv(16) + metrics.tv(14) + label.size.width + metrics.tv(14) + shown * faceSide - (shown - 1) * metrics.tv(14)
    }

    private func barsX(scale: Float) -> Float {
        snapshot?.score == nil ? 0 : scoreWidth(scale: scale) + metrics.tv(64)
    }

    private var barsWidth: Float { histogram.sizeThatFits(Size(width: metrics.tv(600), height: 0)).width }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: arrangement(width: size.width, scale: window?.scale ?? 1).height)
    }

    /// Where the score block ends, so the histogram starts after it.
    private func scoreWidth(scale: Float) -> Float {
        guard let score = snapshot?.score else { return 0 }
        let value = TextLayout(TraktCopy.value(score), font: scoreFont, scale: scale)
        let votes = TextLayout(TraktCopy.detail(score), font: Theme.current.type.cardSubtitle, scale: scale)
        return max(markSide + metrics.tv(16) + value.size.width, votes.size.width)
    }

    override func layoutSubviews() {
        let scale = window?.scale ?? 1
        let top = topHeight
        mark.frame = Rect(x: 0, y: (top - markSide) / 2 - metrics.tv(14), width: markSide, height: markSide)
        let barsX = barsX(scale: scale)
        let barsSize = histogram.sizeThatFits(Size(width: metrics.tv(600), height: 0))
        histogram.frame = Rect(x: barsX, y: (top - barsSize.height) / 2, width: min(barsSize.width, max(0, frame.width - barsX)), height: barsSize.height)
        let placed = arrangement(width: frame.width, scale: scale)
        let faceTop = placed.liveInline ? (top - faceSide) / 2 : placed.liveTop
        var x = placed.liveInline ? frame.width : liveWidth(scale: scale)
        for face in faces.reversed() where !face.isHidden {
            x -= faceSide
            face.frame = Rect(x: x, y: faceTop, width: faceSide, height: faceSide)
            x += metrics.tv(14)
        }
    }

    override func draw(_ context: inout DrawContext) {
        guard let snapshot, let scale = window?.scale else { return }
        let palette = Theme.current.palette
        let type = Theme.current.type
        let top = topHeight
        if let score = snapshot.score {
            let value = TextLayout(TraktCopy.value(score), font: scoreFont, scale: scale).blurred(covered?.coversScore == true)
            let votes = TextLayout(TraktCopy.detail(score), font: type.cardSubtitle, scale: scale).blurred(covered?.coversScore == true)
            let blockHeight = value.size.height + votes.size.height
            let y = ((top - blockHeight) / 2).rounded()
            context.text(value, at: Point(x: markSide + metrics.tv(16), y: y), color: palette.label)
            context.text(votes, at: Point(x: 0, y: y + value.size.height), color: palette.labelSecondary)
        }
        let placed = arrangement(width: frame.width, scale: scale)
        if !snapshot.watching.isEmpty {
            let label = TextLayout(TraktCommunityCopy.watchingNow(snapshot.watching.count), font: type.cardTitle, scale: scale)
            let band = placed.liveInline ? Rect(x: 0, y: 0, width: frame.width, height: top) : Rect(x: 0, y: placed.liveTop, width: frame.width, height: faceSide)
            let firstFace = faces.first { !$0.isHidden }?.frame.minX ?? frame.width
            let labelX = firstFace - metrics.tv(14) - label.size.width
            context.text(label, at: Point(x: labelX, y: (band.midY - label.size.height / 2).rounded()), color: palette.label)
            let dot = metrics.tv(16)
            context.fill(Rect(x: labelX - metrics.tv(14) - dot, y: band.midY - dot / 2, width: dot, height: dot), radius: dot / 2,
                         color: Color(srgbRed: 1, green: 0.23, blue: 0.19))
        }
        for (entry, origin) in zip(stats, placed.tiles) {
            let number = TextLayout(Formatters.compactCount(entry.value), font: numberFont, scale: scale)
            let caption = TextLayout(entry.label, font: type.cardSubtitle, scale: scale)
            let icon = metrics.tv(28)
            context.symbol(entry.symbol, in: Rect(x: origin.x, y: origin.y + (number.size.height - icon) / 2, width: icon, height: icon), color: palette.accent)
            context.text(number, at: Point(x: origin.x + icon + metrics.tv(12), y: origin.y), color: palette.label)
            context.text(caption, at: Point(x: origin.x, y: origin.y + number.size.height + metrics.tv(2)), color: palette.labelSecondary)
        }
    }

    /// Says over the bars, or over the score alone, that they are blurred.
    override func drawOverlay(_ context: inout DrawContext) {
        guard let covered, let cover = covered.pulseCover, let scale = window?.scale else { return }
        let score = Rect(x: 0, y: 0, width: covered.coversScore ? scoreWidth(scale: scale) : 0, height: topHeight)
        let area = covered.coversVotes ? score.union(histogram.frame) : score
        CoverStyle.drawBadge(cover, in: covered.coversScore ? area : histogram.frame, scale: scale, context: &context)
    }
}

/// One Trakt comment as a card (`TVCommentCardView`), inside a focusable panel: who wrote it with their rating and how
/// long ago, the text, out of focus while it is a spoiler or the viewer has comments blurred, and its likes, replies and reactions. In a rail every card has one
/// size; a card that grows is as wide as its column and as tall as its text, up to a limit past which the thread has the rest.
@MainActor
final class CommentCardContent: View {
    let commentID: Int
    private let grows: Bool
    private var measured: (width: Float, scale: Float, height: Float)?
    private let avatar = TraktAvatarView()
    private let gif = GIFView()
    private var comment: TraktComment?
    private var cover: CommentCover?
    private var isRevealed = false
    private var isLiked = false
    private var summary: TraktReactionSummary?
    private var mine: Set<TraktReaction> = []
    private var isMine = false

    init(commentID: Int, grows: Bool = false) {
        self.commentID = commentID
        self.grows = grows
        super.init()
        addSubview(avatar)
        addSubview(gif)
        gif.isHidden = true
    }

    override var isPointerInteractive: Bool { false }
    override var accessibilityLabel: String? { comment.map { TraktCommunityCopy.accessibilityLabel($0, hidingSpoilers: !isRevealed, areCommentsCovered: cover == .comments) } }

    static var size: Size { Size(width: Theme.current.metrics.tv(640), height: Theme.current.metrics.tv(380)) }

    func apply(comment: TraktComment, isRevealed: Bool, areCommentsCovered: Bool, isLiked: Bool, summary: TraktReactionSummary?, mine: Set<TraktReaction>,
               isMine: Bool) {
        cover = comment.cover(isRevealed: isRevealed, areCommentsCovered: areCommentsCovered)
        self.comment = cover.map(comment.disguised) ?? comment
        self.isRevealed = isRevealed
        self.isLiked = isLiked
        self.summary = summary
        self.mine = mine
        self.isMine = isMine
        avatar.configure(comment.user)
        let shownGIF = cover == nil ? comment.gifURL : nil
        gif.isHidden = shownGIF == nil
        gif.url = shownGIF
        measured = nil
        setNeedsLayout()
        setNeedsDisplay()
    }

    /// The most lines a growing card shows.
    private static let mostLines = 14

    /// The GIF takes what the card has left once two lines of text have room, at most 150 points on a TV; a growing card has
    /// room for a larger one.
    private var gifHeight: Float {
        guard !gif.isHidden else { return 0 }
        if grows { return metrics.tv(240) }
        let type = Theme.current.type
        let top = insets.top + avatarSide + metrics.tv(18)
        let bottom = insets.bottom + type.cardSubtitle.size * 1.3 + metrics.tv(18)
        let twoLines = type.callout.size * 1.3 * 2
        return min(metrics.tv(150), max(0, frame.height - top - bottom - twoLines - metrics.tv(18)))
    }

    private var metrics: Metrics { Theme.current.metrics }
    private var insets: (top: Float, side: Float, bottom: Float) { (metrics.tv(28), metrics.tv(32), metrics.tv(24)) }
    private var avatarSide: Float { metrics.tv(64) }

    override func sizeThatFits(_ size: Size) -> Size {
        grows ? Size(width: size.width, height: grownHeight(width: size.width)) : Self.size
    }

    /// The height of the header, the text, the GIF and the footer at `width`, kept until the comment changes.
    private func grownHeight(width: Float) -> Float {
        let scale = window?.scale ?? 1
        if let measured, measured.width == width, measured.scale == scale { return measured.height }
        let text = bodyLayout(width: width - insets.side * 2, maxLines: Self.mostLines, scale: scale)?.size.height ?? 0
        let body = cover == nil ? text : max(text, metrics.tv(72))
        let picture = gif.isHidden ? 0 : gifHeight + metrics.tv(18)
        let height = (insets.top + avatarSide + metrics.tv(18) + body + picture + metrics.tv(18) + footerLayout(scale: scale).size.height + insets.bottom)
            .rounded(.up)
        measured = (width, scale, height)
        return height
    }

    /// The comment's text in at most `maxLines` lines. A growing card keeps the writer's paragraphs while they all fit; otherwise
    /// they run together, so the lines that show are full ones.
    private func bodyLayout(width: Float, maxLines: Int, scale: Float) -> TextLayout? {
        guard let comment else { return nil }
        let font = Theme.current.type.callout
        let markup = CommentMarkup.markup(TraktCommentText(comment.text), revealed: isRevealed)
        if grows {
            let whole = TextLayout(markup, font: font, maxWidth: width, maxLines: 0, scale: scale, markup: true, inColor: true)
            if whole.lineCount <= maxLines { return whole.blurred(cover != nil) }
        }
        return TextLayout(Self.oneParagraph(markup), font: font, maxWidth: width, maxLines: maxLines, scale: scale, markup: true, inColor: true)
            .blurred(cover != nil)
    }

    override func layoutSubviews() {
        avatar.frame = Rect(x: insets.side, y: insets.top, width: avatarSide, height: avatarSide)
        let footerTop = frame.height - insets.bottom - Theme.current.type.cardSubtitle.size * 1.3
        gif.cornerRadius = metrics.radiusS
        gif.frame = Rect(x: insets.side, y: footerTop - metrics.tv(18) - gifHeight, width: frame.width - insets.side * 2, height: gifHeight)
    }

    /// VIP, Review and Spoiler, each in its colour.
    static func tags(_ comment: TraktComment) -> [(text: String, color: Color)] {
        let palette = Theme.current.palette
        var tags: [(String, Color)] = []
        if comment.user.isVIP { tags.append((TraktCommunityCopy.vip, palette.accent)) }
        if comment.isReview { tags.append((TraktCommunityCopy.review.uppercased(), Color(srgbRed: 0.35, green: 0.78, blue: 0.85))) }
        if comment.isSpoiler { tags.append((TraktCommunityCopy.spoiler.uppercased(), Color(srgbRed: 1, green: 0.27, blue: 0.23))) }
        return tags
    }

    override func draw(_ context: inout DrawContext) {
        guard let comment, let scale = window?.scale else { return }
        let palette = Theme.current.palette
        let type = Theme.current.type
        let chevron = metrics.tv(22)
        let textX = insets.side + avatarSide + metrics.tv(20)
        let textRight = frame.width - insets.side - chevron - metrics.tv(8)
        let textWidth = textRight - textX
        let nameText = isMine ? "\(comment.user.displayName) (\(TraktCommunityCopy.you))" : comment.user.displayName
        let name = TextLayout(nameText, font: type.cardTitle, maxWidth: textWidth, scale: scale)
        let metaText = [comment.authorRating.map { "★ \($0)/10" }, TraktCommunityCopy.age(comment.createdAt)].compactMap { $0 }.joined(separator: "  ·  ")
        let meta = TextLayout(metaText, font: type.cardSubtitle, maxWidth: textWidth, scale: scale)
        let headerHeight = name.size.height + metrics.tv(2) + meta.size.height
        let headerY = insets.top + ((avatarSide - headerHeight) / 2).rounded()
        context.text(name, at: Point(x: textX, y: headerY), color: palette.label)
        var tagX = textX + name.size.width + metrics.tv(12)
        for tag in Self.tags(comment) {
            let layout = TextLayout(tag.text, font: type.eyebrow, scale: scale)
            guard tagX + layout.size.width <= textRight else { break }
            context.text(layout, at: Point(x: tagX, y: headerY + (name.size.height - layout.size.height) / 2), color: tag.color)
            tagX += layout.size.width + metrics.tv(8)
        }
        context.text(meta, at: Point(x: textX, y: headerY + name.size.height + metrics.tv(2)), color: palette.labelSecondary)
        context.symbol("chevron.right", in: Rect(x: textRight + metrics.tv(8), y: headerY + ((name.size.height - chevron) / 2).rounded(),
                                               width: chevron, height: chevron), color: palette.labelTertiary)

        let footer = footerLayout(scale: scale)
        let footerY = frame.height - insets.bottom - footer.size.height
        let bodyTop = insets.top + avatarSide + metrics.tv(18)
        let gifRoom = gif.isHidden ? 0 : gifHeight + metrics.tv(18)
        let bodyArea = Rect(x: insets.side, y: bodyTop, width: frame.width - insets.side * 2, height: footerY - metrics.tv(18) - bodyTop - gifRoom)
        let lines = grows ? Self.mostLines : max(1, Int(bodyArea.height / (type.callout.size * 1.3)))
        if let body = bodyLayout(width: bodyArea.width, maxLines: lines, scale: scale) {
            if cover == nil {
                context.clipped(to: bodyArea) { inner in inner.text(body, at: bodyArea.origin, color: palette.label) }
            } else {
                context.text(body, at: bodyArea.origin, color: palette.label)
            }
            if let cover {
                CoverStyle.drawBadge(cover.title, in: Rect(x: bodyArea.x, y: bodyArea.y, width: bodyArea.width, height: grows ? bodyArea.height : body.size.height),
                                     scale: scale, context: &context)
            }
        }
        context.text(footer, at: Point(x: insets.side, y: footerY), color: palette.labelSecondary)
    }

    /// `markup` with its paragraphs run together, since Pango counts a line limit per paragraph and the card has room for
    /// a few lines in all.
    static func oneParagraph(_ markup: String) -> String {
        markup.split(whereSeparator: \.isNewline).joined(separator: " ")
    }

    /// "♥ 12   💬 3   😂 5 ❤️ 2", the viewer's like and reactions marked.
    private func footerLayout(scale: Float) -> TextLayout {
        guard let comment else { return TextLayout("", font: Theme.current.type.cardSubtitle, scale: scale) }
        var parts = ["\(isLiked ? "♥" : "♡") \(Formatters.compactCount(comment.likeCount))", "💬 \(Formatters.compactCount(comment.replyCount))"]
        for (reaction, count) in (summary?.ranked ?? []).prefix(3) {
            parts.append("\(reaction.emoji) \(Formatters.compactCount(count))\(mine.contains(reaction) ? "•" : "")")
        }
        return TextLayout(parts.joined(separator: "     "), font: Theme.current.type.cardSubtitle, scale: scale, inColor: true)
    }
}

/// A card at the end of the comments rail (`TVCommunityActionCard`): Write a Review, or See All with how many there are.
@MainActor
final class CommunityActionContent: View {
    enum Kind: Equatable {
        case write
        case seeAll(Int)
    }

    var kind: Kind { didSet { if kind != oldValue { setNeedsDisplay() } } }

    init(_ kind: Kind) {
        self.kind = kind
        super.init()
    }

    override var accessibilityLabel: String? {
        switch kind {
        case .write: return "\(TraktCommunityCopy.writeReview), \(TraktCommunityCopy.emptyMessage)"
        case .seeAll(let count): return "\(TraktCommunityCopy.seeAll), \(TraktCommunityCopy.commentCount(count))"
        }
    }

    override var isPointerInteractive: Bool { false }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: Theme.current.metrics.tv(420), height: CommentCardContent.size.height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let metrics = Theme.current.metrics
        let palette = Theme.current.palette
        let symbol: Symbol
        let title: String
        let subtitle: String
        switch kind {
        case .write:
            (symbol, title, subtitle) = ("square.and.pencil", TraktCommunityCopy.writeReview, TraktCommunityCopy.emptyMessage)
        case .seeAll(let count):
            (symbol, title, subtitle) = ("bubble.left.and.bubble.right.fill", TraktCommunityCopy.seeAll, TraktCommunityCopy.commentCount(count))
        }
        let width = frame.width - metrics.tv(64)
        let titleLayout = TextLayout(title, font: Theme.current.type.title3, maxWidth: width, maxLines: 2, alignment: .center, scale: scale)
        let subtitleLayout = TextLayout(subtitle, font: Theme.current.type.cardSubtitle, maxWidth: width, maxLines: 2, alignment: .center, scale: scale)
        let icon = metrics.tv(64)
        let total = icon + metrics.tv(14) + titleLayout.size.height + metrics.tv(14) + subtitleLayout.size.height
        var y = ((frame.height - total) / 2).rounded()
        context.symbol(symbol, in: Rect(x: (frame.width - icon) / 2, y: y, width: icon, height: icon), color: palette.accent)
        y += icon + metrics.tv(14)
        context.text(titleLayout, at: Point(x: ((frame.width - titleLayout.size.width) / 2).rounded(), y: y), color: palette.label)
        y += titleLayout.size.height + metrics.tv(14)
        context.text(subtitleLayout, at: Point(x: ((frame.width - subtitleLayout.size.width) / 2).rounded(), y: y), color: palette.labelSecondary)
    }
}
