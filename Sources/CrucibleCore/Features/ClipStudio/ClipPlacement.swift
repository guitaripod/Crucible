import Foundation

/// How a title's picture lies in a clip of another shape: how close it is, and which part of it shows.
package struct ClipPlacement: Equatable, Hashable, Sendable {
    /// How large the picture is drawn: 1 fills the clip with nothing to spare, more is closer, and less leaves room around it, down
    /// to all of it showing. Anything below that, 0 included, means all of it whatever the shape.
    package var zoom = 1.0
    /// Which part of the picture shows where it is larger than the clip, from its left edge (0) to its right (1).
    package var x = 0.5
    /// The same from its top edge (0) to its bottom (1).
    package var y = 0.5

    package init() {}

    package init(zoom: Double, x: Double = 0.5, y: Double = 0.5) {
        self.zoom = zoom
        self.x = x
        self.y = y
    }

    package static let closest = 4.0
    /// How near to filling the clip, or to showing the whole picture, a pinch has to come to be held there.
    private static let pull = 0.05

    /// The zoom at which a picture of `aspect` just shows all of itself in a clip of `shape`, both width over height.
    package static func whole(in shape: Double, of aspect: Double) -> Double { min(shape / aspect, aspect / shape) }

    /// The zoom the picture is drawn with.
    package func zoom(in shape: Double, of aspect: Double) -> Double {
        min(max(zoom, Self.whole(in: shape, of: aspect)), Self.closest)
    }

    package func showsWhole(in shape: Double, of aspect: Double) -> Bool { zoom(in: shape, of: aspect) < 1 - 1e-6 }

    /// What two fingers, or one, make of this placement: `scale` is how far they have spread, `anchor` where between them they began
    /// and `moved` how far that has travelled, both as shares of the clip's width and height. What lay under the fingers stays under
    /// them, as far as the picture's edges allow.
    package func gripped(at anchor: CGPoint, scale: Double, moved: CGSize, in shape: Double, of aspect: Double) -> ClipPlacement {
        let old = zoom(in: shape, of: aspect)
        let new = Self.held(old * scale, in: shape, of: aspect, from: old)
        let width = { (zoom: Double) in zoom * max(aspect / shape, 1) }
        let height = { (zoom: Double) in zoom * max(shape / aspect, 1) }
        return ClipPlacement(
            zoom: new,
            x: Self.follow(x, from: width(old), to: width(new), at: Double(anchor.x), moved: Double(moved.width)),
            y: Self.follow(y, from: height(old), to: height(new), at: Double(anchor.y), moved: Double(moved.height))
        )
    }

    /// `zoom` within its limits, drawn to the two places a hand usually means. One finger alone never changes it.
    private static func held(_ zoom: Double, in shape: Double, of aspect: Double, from old: Double) -> Double {
        let whole = whole(in: shape, of: aspect)
        guard zoom != old else { return old }
        if abs(zoom - 1) < pull { return 1 }
        return zoom < whole * (1 + pull) ? whole : min(zoom, closest)
    }

    /// Where along one side the picture is after it grew from `old` to `new` clip lengths around the point `anchor` and that point moved.
    private static func follow(_ pan: Double, from old: Double, to new: Double, at anchor: Double, moved: Double) -> Double {
        guard new > 1 + 1e-6 else { return pan }
        let edge = old > 1 ? (1 - old) * pan : (1 - old) / 2
        let held = (anchor - edge) / old
        return min(max((anchor + moved - held * new) / (1 - new), 0), 1)
    }
}
