import Foundation

/// Preview stills drawn side by side on large sheets, as Jellyfin keeps them: one still every `interval` seconds, `columns` by
/// `rows` of them on a sheet. A sheet is one picture of a few hundred kilobytes and covers a quarter of an hour of a film.
package struct StillSheets: Decodable, Sendable, Hashable {
    /// Where a still lies: on which sheet, and how many stills from its left and its top.
    package struct Place: Sendable, Hashable {
        package let sheet: Int
        package let column: Int
        package let row: Int
    }

    package let key: String
    package let width: Int
    package let height: Int
    package let columns: Int
    package let rows: Int
    package let count: Int
    /// Milliseconds from one still to the next.
    package let interval: Int

    private var perSheet: Int { columns * rows }

    /// Whether the numbers describe sheets at all.
    package var isUsable: Bool { width > 0 && height > 0 && columns > 0 && rows > 0 && count > 0 && interval > 0 }

    package var sheetCount: Int { (count + perSheet - 1) / perSheet }

    /// How many seconds lie between one still and the next.
    package var seconds: Double { Double(interval) / 1000 }

    package func path(of sheet: Int) -> String { "\(key)/\(sheet)" }

    /// The still that shows `seconds`: the last one taken at or before it.
    package func still(at seconds: Double) -> Int {
        guard seconds.isFinite else { return 0 }
        return min(max(Int(seconds / self.seconds), 0), count - 1)
    }

    package func place(of still: Int) -> Place {
        Place(sheet: still / perSheet, column: still % perSheet % columns, row: still % perSheet / columns)
    }

    /// How many stills away one may be from the one wanted and still stand in for it: `ScrubStills.standInReach` seconds.
    package var standInReach: Int { max(Int(Double(ScrubStills.standInReach) / seconds), 1) }

    /// The sheets in the order worth fetching them around `sheet`: its own, then the nearest on either side, the one ahead first.
    package func outward(from sheet: Int) -> [Int] {
        (0..<sheetCount).sorted { (abs($0 - sheet), $0 < sheet ? 1 : 0) < (abs($1 - sheet), $1 < sheet ? 1 : 0) }
    }
}
