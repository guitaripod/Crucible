import Foundation

/// How a screen fills a wide canvas instead of leaving it empty beside one narrow column: how many columns a list or a set
/// of panels takes, which short rows share a line, and how a list and the pane beside it split the width. Pure functions of
/// the canvas, so the Linux client and the iPad decide alike and tests pin every size.
package enum CanvasLayout {
    /// How many columns of at least `minimum` points fit across `width` with `gutter` between them, from one up to `maximum`.
    package static func columns(width: Double, minimum: Double, gutter: Double, maximum: Int = .max) -> Int {
        guard width > 0, minimum > 0 else { return 1 }
        let fit = Int(((width + gutter) / (minimum + gutter)).rounded(.down))
        return min(max(fit, 1), max(maximum, 1))
    }

    /// The width of each of `count` equal columns across `width` with `gutter` between them.
    package static func columnWidth(width: Double, count: Int, gutter: Double) -> Double {
        let count = max(count, 1)
        return max((width - gutter * Double(count - 1)) / Double(count), 0)
    }

    /// Rows of consecutive items, in order, each row holding as many as fit across `width` at their `widths` with `gutter`
    /// between them. An item wider than the line, or one marked in `alone`, stands on a line of its own.
    package static func pack(widths: [Double], width: Double, gutter: Double, alone: Set<Int> = []) -> [[Int]] {
        var rows: [[Int]] = []
        var line: [Int] = []
        var used = 0.0
        for (index, itemWidth) in widths.enumerated() {
            let solo = alone.contains(index) || itemWidth > width
            let needed = line.isEmpty ? itemWidth : used + gutter + itemWidth
            if solo || needed > width {
                if !line.isEmpty { rows.append(line) }
                line = []
                used = 0
            }
            if solo {
                rows.append([index])
                continue
            }
            used = line.isEmpty ? itemWidth : used + gutter + itemWidth
            line.append(index)
        }
        if !line.isEmpty { rows.append(line) }
        return rows
    }

    /// A list beside the pane that reads its selection (a history entry, a research result, a settings page): the list
    /// keeps `listMinimum` and grows to `listMaximum`, the pane takes the rest down to `paneMinimum`; nil when the canvas
    /// cannot give both their minimum, which keeps the list alone.
    package static func split(width: Double, gutter: Double, listMinimum: Double, listMaximum: Double, paneMinimum: Double,
                              listShare: Double = 0.45) -> (list: Double, pane: Double)? {
        guard width >= listMinimum + gutter + paneMinimum else { return nil }
        let list = min(max(width * listShare, listMinimum), listMaximum, width - gutter - paneMinimum)
        return (list, width - gutter - list)
    }

    /// Items placed in `columns` columns top to bottom, each item going to the column that is shortest so far (a masonry):
    /// returns the column of each item. `heights` are the items' heights at the column width.
    package static func masonry(heights: [Double], columns: Int, spacing: Double) -> [Int] {
        let count = max(columns, 1)
        var filled = Array(repeating: 0.0, count: count)
        return heights.map { height in
            let column = filled.indices.min { filled[$0] < filled[$1] } ?? 0
            filled[column] += (filled[column] > 0 ? spacing : 0) + height
            return column
        }
    }
}
