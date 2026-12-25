import Testing
@testable import CrucibleUI
@testable import Kiln

@MainActor
@Suite(.serialized) struct ArrangerTests {
    private static func row(_ ids: [String]) -> ChipRowView {
        let row = ChipRowView()
        row.setChips(ids.map { ChipRowView.Chip(id: $0, title: $0) })
        row.frame = Rect(x: 0, y: 0, width: 1600, height: 200)
        return row
    }

    private static func order(_ row: ChipRowView) -> [String] {
        row.layoutIfNeeded()
        return ["a", "b", "c", "d"].compactMap { id in row.frameInWindow(of: id).map { (id, $0.minY, $0.minX) } }
            .sorted { ($0.1, $0.2) < ($1.1, $1.2) }.map(\.0)
    }

    @Test func arrowsCarryThePickedUpChipAndStopAtTheEnds() {
        let row = Self.row(["a", "b", "c", "d"])
        var saved: [[String]] = []
        row.allowArranging(onMove: { saved.append($0) }, onReset: {})
        row.beginArranging(carrying: "b")
        #expect(row.isArranging)
        #expect(row.keyPressed(KeyEvent(key: .right)))
        #expect(row.keyPressed(KeyEvent(key: .right)))
        #expect(row.keyPressed(KeyEvent(key: .right)))
        #expect(saved == [["a", "c", "b", "d"], ["a", "c", "d", "b"]])
        #expect(Self.order(row) == ["a", "c", "d", "b"])
        #expect(row.keyPressed(KeyEvent(key: .escape)))
        #expect(!row.isArranging)
        #expect(!row.keyPressed(KeyEvent(key: .right)))
    }

    @Test func aRowThatCannotBeArrangedIgnoresTheHold() {
        let row = Self.row(["a", "b"])
        row.beginArranging(carrying: "a")
        #expect(!row.isArranging)
    }

    @Test func onlyTheMovableRowsOfAListTradePlaces() {
        let list = RowListView()
        list.setItems(["a", "b", "fixed", "c"].map { RowItem(id: $0, title: $0) })
        list.frame = Rect(x: 0, y: 0, width: 900, height: 600)
        var saved: [[String]] = []
        list.allowArranging({ $0 != "fixed" }, onMove: { saved.append($0) })
        list.beginArranging(carrying: "b")
        #expect(list.keyPressed(KeyEvent(key: .down)))
        #expect(saved == [["a", "c", "b"]])
        #expect(list.items.map(\.id) == ["a", "c", "fixed", "b"])
        #expect(list.carriedID == "b")
        list.endArranging()
        #expect(list.carriedID == nil)
    }
}
