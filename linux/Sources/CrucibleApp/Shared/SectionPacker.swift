import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Puts runs of consecutive short sections side by side on a wide page (`CanvasLayout.pack`): sections that need the whole
/// line, or that the line cannot hold beside the next, keep a line of their own. The rows it makes are kept and reused
/// in order, so focus and scroll positions inside them survive a repack.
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
        for row in rows[used...] { row.setColumns([]) }
        rows.removeSubrange(used...)
        return packed
    }
}
