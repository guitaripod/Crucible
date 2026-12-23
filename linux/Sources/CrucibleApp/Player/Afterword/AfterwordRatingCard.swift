import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The viewer's stars on one card with what Trakt's members gave the same title: the question, five stars in half steps that a
/// click or Return gives at once, what they say and how that compares, then Trakt's score, who is watching now and the spread of
/// its votes with a star standing on the viewer's.
@MainActor
final class AfterwordRatingCard: View {
    var onRate: ((UserRating?) -> Void)?
    /// The viewer asked to see the score and the votes they have blurred.
    var onReveal: (() -> Void)?

    private let stars = StarRowView(halfStars: 0, starSide: 84, start: 8)
    private let clear = ButtonView(style: .plain, title: nil, symbol: "xmark.circle.fill")
    private let mark = BrandMarkView("trakt")
    private let histogram = RatingHistogramView(barHeight: 64, showsAxis: false)
    /// Over a blurred score or votes, showing them.
    private let reveal = ButtonView(style: .chip(selected: false), title: nil, symbol: "eye")
    private var question = ""
    private var rating: UserRating?
    private var standing: String?
    private var preview: UserRating?
    private var covered: CoveredCommunity?
    private var snapshot: TraktCommunity.Snapshot? { covered?.snapshot }

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        [stars, clear, mark, histogram, reveal].forEach(addSubview)
        reveal.isHidden = true
        reveal.onPress = { [weak self] in self?.showNumbers() }
        stars.onPreview = { [weak self] step in self?.previewed(step) }
        stars.onCommit = { [weak self] step in self?.give(UserRating(halfStars: step)) }
        clear.spokenTitle = UserRatingCopy.clear
        clear.tint = Theme.current.palette.labelSecondary
        clear.onPress = { [weak self] in self?.clearRating() }
        clear.isHidden = true
    }

    override var preferredFocusView: View? { stars }
    override var accessibilityRole: AccessibilityRole { .group }
    override var accessibilityLabel: String? { [question, rating.map(\.spokenText), standing].compactMap { $0 }.joined(separator: ", ") }

    /// Whether the keyboard is on the stars, where Space still pauses the picture.
    var isOnStars: Bool { stars.isFocused }

    /// Shows `page`'s question, the viewer's rating and Trakt's numbers. The bars rise the first time a title shows them.
    func apply(_ page: Afterword.Page, animatesBars: Bool) {
        question = page.question
        rating = page.rating
        standing = page.standing
        covered = page.covered
        stars.show(rating?.halfStars)
        clear.isHidden = rating == nil
        mark.isHidden = snapshot?.score == nil
        histogram.isHidden = snapshot?.distribution == nil
        if let distribution = snapshot?.distribution { histogram.show(distribution, animated: animatesBars) }
        histogram.isBlurred = covered?.coversVotes ?? false
        histogram.mark(histogram.isBlurred ? nil : rating?.halfStars)
        let cover = covered?.pulseCover
        reveal.isHidden = cover == nil
        reveal.title = covered?.coversScore == true ? CoverCopy.openScores : CoverCopy.openVotes
        reveal.spokenTitle = cover.map { [$0, reveal.title].compactMap { $0 }.joined(separator: ", ") }
        setNeedsLayout()
        setNeedsDisplay()
    }

    /// Shows the score and the votes; the button goes with them, so the keyboard returns to the stars.
    private func showNumbers() {
        if reveal.isFocused { window?.focus.focus(stars, animated: true) }
        onReveal?()
    }

    private func previewed(_ step: Int?) {
        preview = step.flatMap(UserRating.init(halfStars:))
        setNeedsDisplay()
    }

    private func give(_ rating: UserRating?) {
        guard rating != self.rating else { return }
        onRate?(rating)
    }

    /// Takes the rating back. The button goes with it, so the keyboard returns to the stars first.
    private func clearRating() {
        if clear.isFocused { window?.focus.focus(stars, animated: true) }
        give(nil)
    }

    // MARK: - Layout

    private var metrics: Metrics { Theme.current.metrics }
    private var type: TypeScale { Theme.current.type }
    private var inset: Float { metrics.tv(32) }
    private var rasterScale: Float { window?.scale ?? 1 }
    private var hasNumbers: Bool { snapshot?.score != nil || snapshot?.distribution != nil || snapshot?.watching.isEmpty == false }
    private var scoreFont: Font { Font(size: metrics.tv(46), weight: .heavy) }
    private var markSide: Float { metrics.tv(34) }

    private func questionLayout(width: Float) -> TextLayout {
        TextLayout(question, font: type.headline, maxWidth: width, maxLines: 2, scale: rasterScale)
    }

    /// Under the stars: the step the pointer or the keyboard is on, else the viewer's rating with how it compares, else how to rate.
    private func verdict(width: Float) -> TextLayout {
        let text: String
        if let preview {
            text = UserRatingCopy.detail(for: preview)
        } else if let rating {
            text = [UserRatingCopy.detail(for: rating), standing].compactMap { $0 }.joined(separator: "  \u{00B7}  ")
        } else {
            text = AfterwordCopy.slideHint
        }
        return TextLayout(text, font: type.cardSubtitle, maxWidth: width, maxLines: 1, scale: rasterScale)
    }

    private var verdictHeight: Float { (type.cardSubtitle.size * 1.35).rounded(.up) }

    /// Trakt's score and its votes over who is watching now, each line only when there is something to say.
    private var numbersHeight: Float {
        guard hasNumbers else { return 0 }
        let bars = histogram.isHidden ? 0 : histogram.sizeThatFits(Size(width: barsWidth, height: 0)).height
        return max(bars, scoreFont.size * 1.25 + type.cardSubtitle.size * 1.35)
    }

    private var barsWidth: Float { metrics.tv(240) }

    override func sizeThatFits(_ size: Size) -> Size {
        let inner = size.width - inset * 2
        var height = inset + questionLayout(width: inner).size.height + metrics.tv(16) + stars.preferredHeight + metrics.tv(8) + verdictHeight
        if hasNumbers { height += metrics.tv(24) * 2 + numbersHeight }
        return Size(width: size.width, height: (height + inset).rounded(.up))
    }

    override func layoutSubviews() {
        let inner = frame.width - inset * 2
        let starsY = inset + questionLayout(width: inner).size.height + metrics.tv(16)
        stars.frame = Rect(x: inset, y: starsY, width: stars.preferredWidth, height: stars.preferredHeight)
        let clearSize = clear.sizeThatFits(Size(width: inner, height: 0))
        clear.frame = Rect(x: min(stars.frame.maxX + metrics.tv(12), frame.width - clearSize.width),
                           y: starsY + ((stars.preferredHeight - metrics.tv(24) - clearSize.height) / 2).rounded(), width: clearSize.width, height: clearSize.height)
        let top = numbersTop
        mark.frame = Rect(x: inset, y: top + ((scoreFont.size * 1.25 - markSide) / 2).rounded(), width: markSide, height: markSide)
        let bars = histogram.sizeThatFits(Size(width: barsWidth, height: 0))
        histogram.frame = Rect(x: frame.width - inset - barsWidth, y: top + numbersHeight - bars.height, width: barsWidth, height: bars.height)
        let revealSize = reveal.sizeThatFits(Size(width: inner, height: 0))
        let area = covered?.coversScore == true ? Rect(x: inset, y: top, width: inner, height: numbersHeight) : histogram.frame
        reveal.frame = Rect(x: (area.midX - revealSize.width / 2).rounded(), y: (area.midY - revealSize.height / 2).rounded(), width: revealSize.width, height: revealSize.height)
    }

    private var numbersTop: Float { frame.height - inset - numbersHeight }

    override func draw(_ context: inout DrawContext) {
        let palette = Theme.current.palette
        context.fill(bounds, radius: metrics.radiusM, color: palette.surface)
        context.stroke(bounds, radius: metrics.radiusM, width: 1, color: palette.separator)
        let inner = frame.width - inset * 2
        context.text(questionLayout(width: inner), at: Point(x: inset, y: inset), color: palette.label)
        context.text(verdict(width: inner), at: Point(x: inset, y: stars.frame.maxY + metrics.tv(8)),
                     color: preview == nil && rating == nil ? palette.labelTertiary : palette.labelSecondary)
        guard hasNumbers else { return }
        context.fill(Rect(x: inset, y: numbersTop - metrics.tv(24), width: inner, height: 1), radius: 0, color: palette.separator)
        drawNumbers(palette, context: &context)
    }

    private func drawNumbers(_ palette: Palette, context: inout DrawContext) {
        let room = frame.width - inset * 2 - (histogram.isHidden ? 0 : barsWidth + metrics.tv(24))
        let small = type.cardSubtitle
        var y = numbersTop
        if let score = snapshot?.score {
            let isCovered = covered?.coversScore ?? false
            let value = TextLayout(TraktCopy.value(score), font: scoreFont, scale: rasterScale).blurred(isCovered)
            let x = inset + markSide + metrics.tv(12)
            context.text(value, at: Point(x: x, y: y), color: palette.label)
            let votesX = x + value.size.width + metrics.tv(14)
            let votes = TextLayout(TraktCopy.detail(score), font: small, maxWidth: max(inset + room - votesX, 1), scale: rasterScale).blurred(isCovered)
            context.text(votes, at: Point(x: votesX, y: y + value.baseline - votes.baseline), color: palette.labelSecondary)
            y += scoreFont.size * 1.25
        }
        guard let count = snapshot?.watching.count, count > 0 else { return }
        let dot = metrics.tv(14)
        let live = TextLayout(TraktCommunityCopy.watchingNow(count), font: small, maxWidth: room - dot - metrics.tv(10), scale: rasterScale)
        context.fill(Rect(x: inset, y: y + ((live.size.height - dot) / 2).rounded(), width: dot, height: dot), radius: dot / 2,
                     color: Color(srgbRed: 1, green: 0.23, blue: 0.19))
        context.text(live, at: Point(x: inset + dot + metrics.tv(10), y: y), color: palette.labelSecondary)
    }
}
