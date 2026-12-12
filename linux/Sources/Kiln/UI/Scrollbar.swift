import Foundation

/// The Desktop layout's scrollbar: a hairline capsule in a lane of its own along a scroller's trailing edge that shows
/// while the content scrolls or the pointer is on the lane and fades at rest, widens under the pointer, drags and pages
/// on a click. A scroll view draws one, and so does the
/// TV guide's timeline grid, which scrolls its channels and time by hand.
@MainActor
public enum DesktopScrollbar {
    /// How wide the strip the bar lives in is, in points.
    public static let laneWidth: Float = 16

    /// Where the thumb starts in its lane and how long it is, from the lengths of the viewport and the content and how
    /// far along the content the viewport is.
    public static func thumb(viewport: Float, content: Float, progress: Float) -> (start: Float, length: Float) {
        let length = max(viewport * viewport / max(content, 1), 36)
        let travel = max(viewport - length - 8, 0)
        return (4 + travel * min(max(progress, 0), 1), length)
    }

    /// Draws the bar in `lane`, a strip `laneWidth` wide along the scroller's trailing edge, with `thumb` in the lane's
    /// points: at rest it is a hairline, and it grows and darkens as `widen` goes to 1 under the pointer.
    public static func draw(_ context: inout DrawContext, lane: Rect, thumb: (start: Float, length: Float), widen: Float, color: Color) {
        let thickness = 3 + 4 * widen
        let rect = Rect(x: lane.maxX - thickness - 2, y: lane.minY + thumb.start, width: thickness, height: thumb.length)
        context.fill(rect, radius: thickness / 2, color: color.withAlpha((0.42 + 0.2 * widen) * color.alpha))
    }
}

/// When a scrollbar shows: at once while its content scrolls or the pointer holds its lane, fading out a moment after
/// both stop.
public struct ScrollbarReveal: Sendable {
    private var shown = Animated(0)
    private var idle: Float = 0

    public init() {}

    /// How visible the bar is, 0 to 1.
    public var value: Float { shown.value }

    /// Shows the bar and restarts the wait before it fades.
    public mutating func show() {
        shown.set(1, animation: .timed(duration: 0.12, curve: .easeOut))
        idle = 0
    }

    /// Advances by `dt` seconds; while `held` the bar stays. Returns whether it needs another frame.
    public mutating func advance(_ dt: Float, held: Bool) -> Bool {
        if held {
            idle = 0
        } else if shown.target > 0 {
            idle += dt
            if idle > 0.8 { shown.set(0, animation: .timed(duration: 0.3, curve: .easeInOut)) }
        }
        let fading = shown.advance(dt)
        return fading || (shown.target > 0 && !held)
    }
}
