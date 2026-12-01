import Foundation

/// The Desktop layout's scrollbar: a slim capsule in a lane of its own along a scroller's trailing edge that stays while
/// there is more to scroll, widens under the pointer, drags and pages on a click. A scroll view draws one, and so does the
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
    /// points: at rest it is slim and quiet, and it grows and darkens as `widen` goes to 1 under the pointer.
    public static func draw(_ context: inout DrawContext, lane: Rect, thumb: (start: Float, length: Float), widen: Float, color: Color) {
        let thickness = 5 + 4 * widen
        let rect = Rect(x: lane.maxX - thickness - 3, y: lane.minY + thumb.start, width: thickness, height: thumb.length)
        context.fill(rect, radius: thickness / 2, color: color.withAlpha((0.42 + 0.2 * widen) * color.alpha))
    }
}
