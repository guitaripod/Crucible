import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// A scheduled broadcast or premiere that has not begun (`UpNextCard`'s glass card, for a start instead of a next episode):
/// its still, its title, the countdown to the start and when it is, with Check Now, which asks the site at once. The player
/// keeps asking on its own schedule and plays the broadcast as soon as it is live.
@MainActor
final class UpcomingCard: View {
    let entry: WebEntry
    private(set) var startsAt: Date?
    /// Asks the site now.
    var onCheck: (() -> Void)?
    /// Leaves the player.
    var onLeave: (() -> Void)?

    private let artwork = ArtworkView()
    private let check: ButtonView
    private let leave: ButtonView
    private var now = Date()
    private var appear = Animated(0)
    private var tone = GlassTone()
    private var textTone = GlassTone()

    init(entry: WebEntry, startsAt: Date?) {
        self.entry = entry
        self.startsAt = startsAt
        check = ButtonView(style: .primary, title: String(localized: "Check Now", comment: "Button that asks the site whether a scheduled web video has begun"),
                           symbol: "arrow.clockwise")
        leave = ButtonView(style: .glass, title: String(localized: "Close", comment: "Alert button that dismisses the error"))
        super.init()
        artwork.source = WebArtwork.source(for: entry)
        artwork.cornerRadius = Theme.current.metrics.radiusS
        check.onPress = { [weak self] in self?.onCheck?() }
        leave.onPress = { [weak self] in self?.onLeave?() }
        [artwork, check, leave].forEach(addSubview)
    }

    override var preferredFocusView: View? { check }
    override var remembersFocus: Bool { true }
    override var overdraw: Float { Theme.current.metrics.tv(60) }

    func appearNow() {
        appear.set(1, animation: .spring(response: 0.4, dampingFraction: 0.85))
        startAnimating()
    }

    /// Moves the countdown to `now`, and to a start time learned since the card came up.
    func refresh(startsAt: Date?, now: Date) {
        self.startsAt = startsAt
        self.now = now
        setNeedsDisplay()
    }

    private var cardWidth: Float { Theme.current.metrics.tv(840) }
    private var inset: Float { Theme.current.metrics.tv(28) }
    private var thumbSize: Size {
        let width = (cardWidth * 0.4).rounded()
        return Size(width: width, height: (width * 9 / 16).rounded())
    }
    /// The still and the text column share one band; the text needs about this much height for its four lines.
    private var bandHeight: Float { max(thumbSize.height, Theme.current.metrics.tv(200)) }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        return Size(width: cardWidth, height: inset * 2 + bandHeight + metrics.tv(24) + metrics.primaryControlHeight)
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        artwork.frame = Rect(origin: Point(x: inset, y: inset), size: thumbSize)
        let checkSize = check.sizeThatFits(Size(width: 400, height: 200))
        let leaveSize = leave.sizeThatFits(Size(width: 400, height: 200))
        let y = inset + bandHeight + metrics.tv(24)
        check.frame = Rect(x: inset, y: y, width: checkSize.width, height: checkSize.height)
        leave.frame = Rect(x: check.frame.maxX + metrics.tv(20), y: y, width: leaveSize.width, height: leaveSize.height)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [appear.advance(dt), tone.advance(dt), textTone.advance(dt)].contains(true)
        alpha = appear.value
        translation = Point(x: (1 - appear.value) * Theme.current.metrics.tv(60), y: 0)
        if moving { setNeedsDisplay() }
        return moving
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let metrics = theme.metrics
        if tone.update(context, rect: bounds) { startAnimating() }
        GlassStyle.capsule(in: bounds, radius: metrics.radiusL, light: Point(x: bounds.midX, y: bounds.minY - bounds.height), floating: true,
                           tone: tone.value, context: &context)
        let x = artwork.frame.maxX + metrics.tv(28)
        let width = bounds.width - x - metrics.tv(28)
        if textTone.update(context, rect: Rect(x: x, y: 0, width: width, height: bandHeight + inset), on: tone) { startAnimating() }
        let label = GlassStyle.label(tone: textTone.value)
        let secondary = GlassStyle.secondaryLabel(tone: textTone.value)
        var y = metrics.tv(30)
        let eyebrow = TextLayout(String(localized: "Scheduled", comment: "A web video that has not begun yet: the eyebrow of its waiting card"),
                                 font: theme.type.eyebrow, maxWidth: width, scale: scale)
        context.text(eyebrow, at: Point(x: x, y: y), color: theme.palette.accentText)
        y += eyebrow.size.height + metrics.tv(6)
        let title = TextLayout(entry.title, font: theme.type.cardTitle, maxWidth: width, maxLines: 2, scale: scale)
        context.text(title, at: Point(x: x, y: y), color: label)
        y += title.size.height + metrics.tv(14)
        let countdown = TextLayout(countdownLine, font: theme.type.title2, maxWidth: width, scale: scale)
        context.text(countdown, at: Point(x: x, y: y), color: label)
        y += countdown.size.height + metrics.tv(6)
        let detail = TextLayout(detailLine, font: theme.type.cardSubtitle, maxWidth: width, scale: scale)
        context.text(detail, at: Point(x: x, y: y), color: secondary)
    }

    /// "Starts in 6:58" while the start is ahead; the site's own name for the wait when the start is unknown or has passed.
    private var countdownLine: String {
        guard let startsAt else { return String(localized: "Starts when it begins", comment: "A web video that has not begun, with no start time from the site") }
        guard startsAt > now else { return String(localized: "Waiting for it to begin", comment: "A scheduled web video whose start has passed and that is not live yet") }
        return WebFormatting.startsIn(startsAt, now: now)
    }

    /// The channel, then the start on the viewer's clock.
    private var detailLine: String {
        let start = startsAt.map { String(localized: "Starts at \(WebFormatting.startClock($0, now: now))", comment: "When a scheduled web video starts, as in \"Starts at 20:00\"") }
        return [entry.channel, start].compactMap { $0 }.joined(separator: " · ")
    }
}
