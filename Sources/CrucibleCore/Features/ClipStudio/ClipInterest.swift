import Foundation

/// Where in a picture the eye goes: how much each of its columns and rows draws it. It tells a clip narrower than its film which
/// part to begin with, so an upright one opens on the face and not on the wall beside it.
package struct ClipInterest: Equatable, Sendable {
    package let columns: [Double]
    package let rows: [Double]

    package init(columns: [Double], rows: [Double]) {
        self.columns = columns
        self.rows = rows
    }

    /// Several moments of one clip weighed as one, each counting the same.
    package init?(joining moments: [ClipInterest]) {
        guard let first = moments.first, moments.allSatisfy({ $0.columns.count == first.columns.count && $0.rows.count == first.rows.count }) else { return nil }
        columns = Self.sum(moments.map(\.columns))
        rows = Self.sum(moments.map(\.rows))
    }

    private static func sum(_ lines: [[Double]]) -> [Double] {
        lines.dropFirst().reduce(lines.first.map(shares) ?? []) { total, line in zip(total, shares(line)).map(+) }
    }

    private static func shares(_ line: [Double]) -> [Double] {
        let whole = line.reduce(0, +)
        return whole > 0 ? line.map { $0 / whole } : line
    }

    /// A picture of `aspect` filling a clip of `shape`, with the best of it in view.
    package func placement(in shape: Double, of aspect: Double) -> ClipPlacement {
        ClipPlacement(
            zoom: 1,
            x: StageFocus.offset(weights: columns, shownShare: min(shape / aspect, 1)),
            y: StageFocus.offset(weights: rows, shownShare: min(aspect / shape, 1))
        )
    }
}

/// The format somebody last made a clip in, which the next one begins with.
package struct ClipFormat: Equatable, Sendable {
    package var shape = ClipShape.original
    package var showsWhole = false

    private static let shapeKey = "clip.format.shape"
    private static let wholeKey = "clip.format.whole"

    package init(shape: ClipShape = .original, showsWhole: Bool = false) {
        self.shape = shape
        self.showsWhole = showsWhole
    }

    package static func last(in defaults: UserDefaults = .standard) -> ClipFormat {
        ClipFormat(shape: defaults.string(forKey: shapeKey).flatMap(ClipShape.init(rawValue:)) ?? .original, showsWhole: defaults.bool(forKey: wholeKey))
    }

    package func remember(in defaults: UserDefaults = .standard) {
        defaults.set(shape.rawValue, forKey: Self.shapeKey)
        defaults.set(showsWhole, forKey: Self.wholeKey)
    }
}
