import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// What Picture First draws on Linux, and all it draws: a hairline in the black around the picture (or on its foot when the
/// picture fills the window) with the time beside it while a scrub moves, a skip lands or the title rests paused; a word for
/// what a run of skips added up to; and, the first few times, the line that says how the hand moves through the title here.
/// It takes no input: the player reads the pointer, the keys and the gamepad, and tells it what to show.
@MainActor
final class PictureFirstReadout: View {
    /// Where the picture shows in this view; the readout keeps to the black around it.
    var picture: Rect = .zero {
        didSet { if picture != oldValue { setNeedsDisplay() } }
    }
    /// The title's longest time, which the bars beside the picture have to hold before the times go there.
    var longest = "0:00" {
        didSet { if longest != oldValue { setNeedsDisplay() } }
    }
    /// A card holds the foot of the window (Up Next), so the readout fades out from under it until the card goes.
    var stepsAside = false {
        didSet {
            guard stepsAside != oldValue else { return }
            aside.set(stepsAside ? 0 : 1, animation: .timed(duration: 0.25, curve: .easeInOut))
            startAnimating()
        }
    }

    private var shown = Animated(0)
    private var aside = Animated(1)
    private var place: Double = 0
    private var time = ""
    private var detail: String?
    private var origin: Double?
    private var flash: (text: String, along: Float)?
    private var flashShown = Animated(0)
    private var flashTask: Task<Void, Never>?
    private var hint: String?
    private var hintShown = Animated(0)
    private var hintTask: Task<Void, Never>?

    var isShown: Bool { shown.target > 0.5 }

    /// The scrub or the playhead points `place` along the title (0 to 1) at `time`; `detail` says how far a scrub moved or
    /// what is left, and `origin`, where a scrub began, gets a mark of its own while it is away from there.
    func show(place: Double, time: String, detail: String?, origin: Double?) {
        self.place = min(max(place, 0), 1)
        self.time = time
        self.detail = detail
        self.origin = origin
        setNeedsDisplay()
    }

    func setShown(_ isShown: Bool) {
        let target: Float = isShown ? 1 : 0
        guard shown.target != target else { return }
        shown.set(target, animation: .timed(duration: isShown ? 0.12 : 0.35, curve: .easeInOut))
        startAnimating()
    }

    /// A word over the picture for a moment, `along` its width (a sixth in for a skip back, the middle, a sixth from the end
    /// for a skip ahead).
    func showFlash(_ text: String, along: Float) {
        flash = (text, along)
        flashShown.set(1, animation: .timed(duration: 0.1, curve: .easeOut))
        startAnimating()
        flashTask?.cancel()
        flashTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard !Task.isCancelled, let self else { return }
            self.flashShown.set(0, animation: .timed(duration: 0.3, curve: .easeIn))
            self.startAnimating()
        }
    }

    /// The line that says how the hand moves here, under the picture for a few seconds.
    func showHint(_ text: String, for seconds: Double = 4.5) {
        hint = text
        hintShown.set(1, animation: .timed(duration: 0.3, curve: .easeOut))
        startAnimating()
        hintTask?.cancel()
        hintTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, let self else { return }
            self.hintShown.set(0, animation: .timed(duration: 0.6, curve: .easeIn))
            self.startAnimating()
        }
    }

    func tearDown() {
        flashTask?.cancel()
        hintTask?.cancel()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [shown.advance(dt), aside.advance(dt), flashShown.advance(dt), hintShown.advance(dt)].contains(true)
        setNeedsDisplay()
        return moving
    }

    // MARK: Drawing

    private struct Style {
        let line: Float
        let inset: Float
        let gap: Float
        let time: Font
        let detail: Font
        let flash: Font
        let hint: Font

        @MainActor static var current: Style {
            let theme = Theme.current
            let metrics = theme.metrics
            var time = theme.type.subheadline
            time.weight = .semibold
            time.monospacedDigits = true
            var detail = theme.type.caption1
            detail.weight = .medium
            detail.monospacedDigits = true
            var flash = theme.type.title3
            flash.monospacedDigits = true
            return Style(line: max(metrics.tv(5), 2), inset: metrics.tv(90), gap: metrics.tv(16), time: time, detail: detail, flash: flash,
                         hint: theme.type.caption1)
        }
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale, picture.width > 0 else { return }
        let style = Style.current
        let visible = aside.value
        if shown.value > 0.01 {
            context.faded(shown.value * visible) { drawReadout(style, scale: scale, context: &$0) }
        }
        if let flash, flashShown.value > 0.01 {
            let layout = TextLayout(flash.text, font: style.flash, maxLines: 1, scale: scale)
            let rise = (1 - flashShown.value) * style.gap
            let origin = Point(x: (picture.minX + picture.width * flash.along - layout.size.width / 2).rounded(),
                               y: (picture.midY - layout.size.height / 2 + rise).rounded())
            context.faded(flashShown.value * visible) { shadowed(layout, at: origin, context: &$0) }
        }
        if let hint, hintShown.value > 0.01 {
            drawHint(hint, style: style, scale: scale, context: &context)
        }
    }

    private func drawReadout(_ style: Style, scale: Float, context: inout DrawContext) {
        let spot = spot(style, scale: scale)
        let line = lineFrame(style, spot: spot)
        context.fill(line, radius: line.height / 2, color: Color.white.withAlpha(0.24))
        let played = Rect(x: line.minX, y: line.minY, width: line.width * Float(place), height: line.height)
        context.fill(played, radius: line.height / 2, color: Color.white.withAlpha(0.92))
        if let origin, abs(origin - place) * Double(line.width) > 6 {
            let x = line.minX + line.width * Float(origin)
            context.fill(Rect(x: x - style.line / 2, y: line.midY - style.line * 2.5, width: style.line, height: style.line * 5),
                         radius: style.line / 2, color: Color.white.withAlpha(0.7))
        }
        let timeLayout = TextLayout(time, font: style.time, maxLines: 1, scale: scale)
        let detailLayout = detail.flatMap { $0.isEmpty ? nil : TextLayout($0, font: style.detail, maxLines: 1, scale: scale) }
        if case .beside(_, let bar) = spot {
            let room = Float(bar) - style.gap * 2
            shadowed(timeLayout, at: Point(x: (picture.minX - Float(bar) + style.gap + (room - timeLayout.size.width) / 2).rounded(),
                                           y: (line.midY - timeLayout.size.height / 2).rounded()), context: &context)
            if let detailLayout {
                shadowed(detailLayout, at: Point(x: (picture.maxX + style.gap + (room - detailLayout.size.width) / 2).rounded(),
                                                 y: (line.midY - detailLayout.size.height / 2).rounded()), color: .white.withAlpha(0.78),
                         context: &context)
            }
            return
        }
        let group = timeLayout.size.width + (detailLayout.map { style.gap + $0.size.width } ?? 0)
        let head = line.minX + line.width * Float(place)
        let x = min(max(head - group / 2, line.minX), max(line.minX, line.maxX - group)).rounded()
        let below: Bool
        if case .under = spot { below = true } else { below = false }
        let y = (below ? line.maxY + style.gap : line.minY - style.gap - timeLayout.size.height).rounded()
        shadowed(timeLayout, at: Point(x: x, y: y), context: &context)
        if let detailLayout {
            shadowed(detailLayout, at: Point(x: x + timeLayout.size.width + style.gap,
                                             y: (y + (timeLayout.size.height - detailLayout.size.height) / 2).rounded()),
                     color: .white.withAlpha(0.78), context: &context)
        }
    }

    /// The hint sits in the black under the picture, clear of the time under the hairline, when there is room there; else in
    /// the black over the picture; else just above the hairline.
    private func drawHint(_ text: String, style: Style, scale: Float, context: inout DrawContext) {
        let width = min(bounds.width - style.inset * 2, style.hint.size * 43)
        let layout = TextLayout(text, font: style.hint, maxWidth: width, maxLines: 2, alignment: .center, scale: scale)
        let spot = spot(style, scale: scale)
        let isUnder: Bool
        if case .under = spot { isUnder = true } else { isUnder = false }
        let timeHeight = TextLayout("0:00", font: style.time, maxLines: 1, scale: scale).size.height
        let clearOfTime = isUnder ? lineFrame(style, spot: spot).maxY + style.gap * 2 + timeHeight : picture.maxY + style.gap
        let under = max(picture.maxY + (bounds.maxY - picture.maxY) * 0.3, clearOfTime)
        let over = picture.minY - bounds.minY
        let y: Float
        if under + layout.size.height <= bounds.maxY - style.gap {
            y = under
        } else if over >= layout.size.height + style.gap * 2 {
            y = bounds.minY + (over - layout.size.height) / 2
        } else {
            y = Float(spot.line) - style.gap * 4 - layout.size.height
        }
        let origin = Point(x: (bounds.midX - layout.size.width / 2).rounded(), y: y.rounded())
        context.faded(hintShown.value * aside.value) { shadowed(layout, at: origin, color: .white.withAlpha(0.85), context: &$0) }
    }

    private func lineFrame(_ style: Style, spot: QuietReadout.Spot) -> Rect {
        let inset = min(style.inset, picture.width * 0.08)
        return Rect(x: picture.minX + inset, y: (Float(spot.line) - style.line / 2).rounded(), width: max(picture.width - inset * 2, 0),
                    height: style.line)
    }

    /// Where the readout goes around the picture, worked out on the television's canvas (the room the rule's margins were
    /// made for) and brought back to this window's points.
    private func spot(_ style: Style, scale: Float) -> QuietReadout.Spot {
        let k = Double(Theme.current.metrics.density.factor)
        func box(_ rect: Rect) -> QuietReadout.Box {
            QuietReadout.Box(x: Double(rect.x) / k, y: Double(rect.y) / k, width: Double(rect.width) / k, height: Double(rect.height) / k)
        }
        let time = TextLayout(longest, font: style.time, maxLines: 1, scale: scale).size
        let left = TextLayout("−" + longest, font: style.detail, maxLines: 1, scale: scale).size
        let reach = QuietReadout.Reach(beneath: Double(style.line / 2 + style.gap + time.height) / k,
                                       aside: Double(max(time.width, left.width).rounded(.up) + style.gap * 2) / k)
        switch QuietReadout.spot(room: box(bounds), picture: box(picture), bottomInset: 0, reach: reach) {
        case .under(let line): return .under(line: line * k)
        case .beside(let line, let bar): return .beside(line: line * k, bar: bar * k)
        case .over(let line): return .over(line: line * k)
        }
    }

    /// Text with a soft shadow under it, so it reads over a bright picture as well as in the black.
    private func shadowed(_ layout: TextLayout, at origin: Point, color: Color = .white, context: inout DrawContext) {
        context.text(layout, at: Point(x: origin.x, y: origin.y + 1), color: Color.black.withAlpha(0.55 * color.alpha))
        context.text(layout, at: origin, color: color)
    }
}
