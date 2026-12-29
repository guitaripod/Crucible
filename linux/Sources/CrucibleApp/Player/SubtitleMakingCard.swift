import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The making of subtitles over the picture (`SubtitleMakingCard` on Apple's platforms): a glass card in the top corner that
/// says what Crucible Server is doing, shrinks to its ring and percentage after a moment so the film stays the viewer's, and
/// opens again to say the subtitles are on or why there are none. It takes no pointer and no focus.
@MainActor
final class SubtitleMakingCard: View {
    private var status: SubtitleMakingStatus?
    private var shown = Animated(0)
    private var opened = Animated(1)
    private var filled = Animated(0)
    private var phase: Float = 0
    private var tone = GlassTone()
    private var readingTask: Task<Void, Never>?

    private static let turningArc: Float = 0.28
    /// The turning arc's steps in a round and the filling arc's in a whole ring, so a few shapes serve every frame.
    private static let turnSteps: Float = 40
    private static let fillSteps: Float = 100

    override var accessibilityLabel: String? {
        guard let status else { return nil }
        return [status.title, status.percent, status.detail].compactMap { $0 }.joined(separator: ", ")
    }

    /// A new step moves the ring and the words in place; the first one, and an ending, bring the whole card up.
    func show(_ next: SubtitleMakingStatus) {
        guard next != status else { return }
        let opens = status?.isWorking != next.isWorking
        status = next
        filled.set(Float(next.fraction ?? 0), animation: .timed(duration: 0.9, curve: .easeInOut))
        if opens {
            shown.set(1, animation: .timed(duration: 0.25, curve: .easeOut))
            opened.set(1, animation: .spring(response: 0.45, dampingFraction: 0.86))
            readingTask?.cancel()
            readingTask = Task { [weak self] in
                try? await Task.sleep(for: next.readingTime)
                guard !Task.isCancelled, let self else { return }
                if next.isWorking { self.shrink() } else { self.dismiss() }
            }
        }
        startAnimating()
        setNeedsDisplay()
    }

    func dismiss() {
        readingTask?.cancel()
        shown.set(0, animation: .timed(duration: 0.3, curve: .easeInOut))
        startAnimating()
    }

    private func shrink() {
        opened.set(0, animation: .spring(response: 0.45, dampingFraction: 0.86))
        startAnimating()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = [shown.advance(dt), opened.advance(dt), filled.advance(dt), tone.advance(dt)].contains(true)
        let turns = turns
        if turns { phase = (phase + dt / 1.1).truncatingRemainder(dividingBy: 1) }
        setNeedsDisplay()
        return moving || turns
    }

    /// Whether the arc turns because the server cannot say how long the step takes.
    private var turns: Bool {
        guard window != nil, shown.value > 0.01, let status, status.isWorking, !Animation.reduceMotion else { return false }
        return status.fraction == nil
    }

    @MainActor
    private struct Words {
        let title: TextLayout
        let detail: TextLayout?
        let percent: TextLayout?

        var width: Float { max(title.size.width, detail?.size.width ?? 0) }
        var height: Float { title.size.height + (detail.map { $0.size.height } ?? 0) }
    }

    private func words(for status: SubtitleMakingStatus, scale: Float) -> Words {
        let type = Theme.current.type
        let limit = max(min(Theme.current.metrics.tv(620), bounds.width - Theme.current.metrics.tv(150)), 1)
        let line: String? = if case .working(let step) = status { SubtitleMakingCopy.menuDetail(step) } else { status.detail }
        return Words(
            title: TextLayout(status.title, font: type.callout, maxWidth: limit, maxLines: 2, scale: scale),
            detail: line.map { TextLayout($0, font: type.cardSubtitle, maxWidth: limit, maxLines: 4, scale: scale) },
            percent: status.percent.map { TextLayout($0, font: type.cardSubtitle, maxLines: 1, scale: scale) }
        )
    }

    /// The card grows leftwards from its corner, the words fading in as it makes room for them.
    override func draw(_ context: inout DrawContext) {
        guard shown.value > 0.01, let status, let scale = window?.scale else { return }
        let metrics = Theme.current.metrics
        let words = words(for: status, scale: scale)
        let ring = metrics.tv(44)
        let inset = metrics.tv(20)
        let gap = metrics.tv(20)
        let open = min(max(opened.value, 0), 1)
        let small = Size(width: inset * 2 + ring + (words.percent.map { $0.size.width + gap * 0.7 } ?? 0), height: inset * 2 + ring)
        let whole = Size(width: inset * 2 + ring + gap + words.width + metrics.tv(12), height: inset * 2 + max(ring, words.height))
        let size = Size(width: small.width + (whole.width - small.width) * open, height: small.height + (whole.height - small.height) * open)
        let card = Rect(x: bounds.width - size.width, y: 0, width: size.width, height: size.height)
        if tone.update(context, rect: card) { startAnimating() }
        let label = GlassStyle.label(tone: tone.value)
        let secondary = GlassStyle.secondaryLabel(tone: tone.value)
        context.faded(shown.value) { faded in
            GlassStyle.capsule(in: card, radius: min(card.height / 2, metrics.radiusL + (1 - open) * card.height), light: Point(x: card.midX, y: -card.height),
                               floating: true, tone: tone.value, context: &faded)
            drawRing(status, in: Rect(x: card.x + inset, y: card.midY - ring / 2, width: ring, height: ring), track: label, context: &faded)
            let x = card.x + inset + ring
            if open < 0.5, let percent = words.percent {
                faded.faded(1 - open * 2) { $0.text(percent, at: snapped(x + gap * 0.7, card.midY - percent.size.height / 2, scale), color: label) }
            }
            guard open > 0.5 else { return }
            faded.clipped(to: card) { inside in
                inside.faded(open * 2 - 1) { inner in
                    let top = card.midY - words.height / 2
                    inner.text(words.title, at: snapped(x + gap, top, scale), color: label)
                    if let detail = words.detail { inner.text(detail, at: snapped(x + gap, top + words.title.size.height, scale), color: secondary) }
                }
            }
        }
    }

    private func snapped(_ x: Float, _ y: Float, _ scale: Float) -> Point {
        Point(x: (x * scale).rounded() / scale, y: (y * scale).rounded() / scale)
    }

    private func drawRing(_ status: SubtitleMakingStatus, in rect: Rect, track: Color, context: inout DrawContext) {
        let accent = Theme.current.palette.accent
        if case .failed = status {
            return context.symbol("exclamationmark.triangle.fill", in: rect.insetBy(rect.width * 0.08, rect.width * 0.08), color: accent)
        }
        let line = rect.width * 0.115
        let center = Point(x: rect.width / 2, y: rect.height / 2)
        func arc(from start: Float, length: Float, color: Color) {
            var path = Path()
            path.arc(center: center, radius: (rect.width - line) / 2, from: start, to: start + length * 2 * .pi)
            path.stroke(width: line)
            context.shape(path, in: rect, color: color)
        }
        arc(from: 0, length: 1, color: track.multipliedAlpha(0.2))
        let top = -Float.pi / 2
        if status.isWorking, status.fraction == nil {
            arc(from: top + (phase * Self.turnSteps).rounded() / Self.turnSteps * 2 * .pi, length: Self.turningArc, color: accent)
        } else {
            let share = status.isWorking ? (filled.value * Self.fillSteps).rounded() / Self.fillSteps : 1
            if share > 0 { arc(from: top, length: min(share, 1), color: accent) }
        }
        guard !status.isWorking else { return }
        context.symbol(status == .ready ? "checkmark" : "clock", in: rect.insetBy(rect.width * 0.27, rect.width * 0.27), color: accent)
    }
}
