import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Puts runs of consecutive short sections side by side on a wide page (`CanvasLayout.pack`): sections that need the whole
/// line, or that the line cannot hold beside the next, keep a line of their own. Or deals a long run of similar sections
/// (the days of a history) into columns, each to the shortest so far (`CanvasLayout.masonry`). The rows it makes are kept
/// and reused in order, so focus and scroll positions inside them survive a repack.
@MainActor
final class SectionPacker {
    private var rows: [ColumnsView] = []
    var gutter: Float

    init(gutter: Float = Theme.current.metrics.tv(64)) {
        self.gutter = gutter
    }

    /// `sections` as a page shows them across `width` between margins of `margin`, with runs that fit side by side in one
    /// row each. Only sections that provide a natural width are packed.
    func pack(_ sections: [View], width: Float, margin: Float) -> [View] {
        let available = Double(width - margin * 2)
        var alone = Set<Int>()
        let widths: [Double] = sections.enumerated().map { index, section in
            guard let natural = (section as? NaturalWidthProviding)?.naturalWidth(margin: 0) else {
                alone.insert(index)
                return available + 1
            }
            return Double(natural)
        }
        let groups = CanvasLayout.pack(widths: widths, width: available, gutter: Double(gutter), alone: alone)
        var packed: [View] = []
        var used = 0
        for group in groups {
            guard group.count > 1 else {
                packed.append(sections[group[0]])
                continue
            }
            if used == rows.count { rows.append(ColumnsView(gutter: gutter)) }
            let row = rows[used]
            used += 1
            row.gutter = gutter
            row.setColumns(group.map { ColumnsView.Column([sections[$0]], width: Float(widths[$0])) })
            packed.append(row)
        }
        release(from: used)
        return packed
    }

    /// `sections` dealt into as many columns of at least `minimum` points as fit across `width` between margins of `margin`,
    /// up to `maximum`, each to the column that is shortest so far, so the first screen shows the newest of each; one column
    /// gives the sections back as they are.
    func masonry(_ sections: [View], width: Float, margin: Float, minimum: Float, maximum: Int = .max) -> [View] {
        masonry(groups: sections.map { [$0] }, width: width, margin: margin, minimum: minimum, maximum: maximum)
    }

    /// `groups` of sections that stay together (a heading over its rows) dealt into columns as `masonry` deals sections.
    func masonry(groups: [[View]], width: Float, margin: Float, minimum: Float, maximum: Int = .max) -> [View] {
        let available = Double(width - margin * 2)
        let count = CanvasLayout.columns(width: available, minimum: Double(minimum), gutter: Double(gutter), maximum: maximum)
        guard count > 1, groups.count > 1 else {
            release(from: 0)
            return groups.flatMap { $0 }
        }
        let columnWidth = Float(CanvasLayout.columnWidth(width: available, count: count, gutter: Double(gutter)))
        let measure = Size(width: columnWidth + gutter, height: 0)
        let heights = groups.map { group in Double(group.reduce(0) { $0 + $1.sizeThatFits(measure).height }) }
        let placed = CanvasLayout.masonry(heights: heights, columns: count, spacing: 0)
        var columns = Array(repeating: [View](), count: count)
        for (group, column) in zip(groups, placed) { columns[column] += group }
        if rows.isEmpty { rows.append(ColumnsView(gutter: gutter)) }
        release(from: 1)
        rows[0].gutter = gutter
        rows[0].setColumns(columns.map { ColumnsView.Column($0) })
        return [rows[0]]
    }

    private func release(from index: Int) {
        guard index < rows.count else { return }
        for row in rows[index...] { row.setColumns([]) }
        rows.removeSubrange(index...)
    }
}
