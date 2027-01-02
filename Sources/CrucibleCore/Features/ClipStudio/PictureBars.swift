import Foundation

/// Finds the black bars a wide film carries above and below its picture (or an old one beside it), so a clip is cut from the
/// picture alone.
package enum PictureBars {
    /// The brightness of a frame on a small grid, row after row, each from 0 to 255.
    package struct Frame: Sendable {
        package let columns: Int
        package let rows: Int
        package let values: [UInt8]

        package init(columns: Int, rows: Int, values: [UInt8]) {
            self.columns = columns
            self.rows = rows
            self.values = values
        }
    }

    /// The brightest a bar gets: video black is 16, and compression leaves a little noise on it.
    private static let darkest: UInt8 = 26
    /// How bright the picture has to get somewhere before its dark edges mean anything.
    private static let lit: UInt8 = 70
    /// The least of a side that counts as a bar, and the most two opposite bars may differ by.
    private static let least = 0.02
    private static let lopsided = 0.02

    /// The picture inside the bars of `frames`, all from one title; the whole frame when they show none.
    package static func picture(in frames: [Frame]) -> ClipPicture {
        guard let first = frames.first, first.columns > 0, first.rows > 0 else { return ClipPicture() }
        let alike = frames.filter { $0.columns == first.columns && $0.rows == first.rows && $0.values.count == first.columns * first.rows }
        var rows = [UInt8](repeating: 0, count: first.rows)
        var columns = [UInt8](repeating: 0, count: first.columns)
        for frame in alike {
            for row in 0..<first.rows {
                for column in 0..<first.columns {
                    let value = frame.values[row * first.columns + column]
                    rows[row] = max(rows[row], value)
                    columns[column] = max(columns[column], value)
                }
            }
        }
        guard rows.contains(where: { $0 >= lit }) else { return ClipPicture() }
        let upright = inset(rows)
        let across = inset(columns)
        return ClipPicture(left: across, top: upright, width: 1 - across * 2, height: 1 - upright * 2)
    }

    /// How much of each end of `lines` is bar, as a share of them all.
    private static func inset(_ lines: [UInt8]) -> Double {
        let count = Double(lines.count)
        let leading = Double(lines.prefix { $0 <= darkest }.count) / count
        let trailing = Double(lines.reversed().prefix { $0 <= darkest }.count) / count
        guard leading >= least, trailing >= least, abs(leading - trailing) <= lopsided, leading + trailing < 0.6 else { return 0 }
        return min(max(leading, trailing) + 1 / count / 2, 0.3)
    }
}
