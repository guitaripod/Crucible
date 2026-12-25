import Foundation
import Testing
@testable import CrucibleCore

@MainActor
struct ArrangeTests {
    private let order = ["all", "unwatched", "inProgress", "genre", "collections", "sort"]

    private func controls() -> ControlOrder {
        let name = "ArrangeTests.\(UUID().uuidString)"
        return ControlOrder(scope: "test", defaults: UserDefaults(suiteName: name)!)
    }

    @Test func theDefaultOrderIsKeptAsNoOrder() {
        let controls = controls()
        #expect(controls.arranged(order) == order)
        controls.save(order, defaultOrder: order)
        #expect(!controls.isCustomized)
        let moved = ["collections", "all", "unwatched", "inProgress", "genre", "sort"]
        controls.save(moved, defaultOrder: order)
        #expect(controls.isCustomized)
        #expect(controls.arranged(order) == moved)
        controls.save(order, defaultOrder: order)
        #expect(!controls.isCustomized)
    }

    @Test func aButtonThatIsAwayKeepsItsPlace() {
        let controls = controls()
        controls.save(["sort", "genre", "all", "unwatched", "inProgress", "collections"], defaultOrder: order)
        let without = order.filter { $0 != "genre" }
        #expect(controls.arranged(without) == ["sort", "all", "unwatched", "inProgress", "collections"])
        controls.save(["all", "sort", "unwatched", "inProgress", "collections"], defaultOrder: without)
        #expect(controls.arranged(order) == ["all", "genre", "sort", "unwatched", "inProgress", "collections"])
    }

    @Test func aNewButtonJoinsBehindItsNeighbour() {
        let controls = controls()
        controls.save(["sort", "collections", "all", "unwatched", "inProgress", "genre"], defaultOrder: order)
        let grown = ["first", "all", "unwatched", "inProgress", "genre", "decade", "collections", "sort"]
        #expect(controls.arranged(grown) == ["first", "sort", "collections", "all", "unwatched", "inProgress", "genre", "decade"])
    }

    @Test func arrangingNeverLosesOrRepeatsAButton() {
        for _ in 0..<500 {
            let ids = (0..<9).map(String.init).filter { _ in Bool.random() }
            let saved = (0..<14).map { _ in String(Int.random(in: 0..<12)) }
            let arranged = ControlOrder.arranged(ids, by: saved)
            #expect(arranged.count == ids.count && Set(arranged) == Set(ids))
            let moved = arranged.shuffled()
            let merged = ControlOrder.merged(moved, into: saved)
            #expect(Set(merged).count == merged.count)
            #expect(ControlOrder.arranged(ids, by: merged) == moved)
        }
    }

    @Test func observersHearWhichRowChanged() {
        let controls = controls()
        var heard: [String] = []
        let token = ControlOrder.addObserver { if $0 == "test" { heard.append($0) } }
        controls.save(order.reversed(), defaultOrder: order)
        controls.reset()
        controls.reset()
        ControlOrder.removeObserver(token)
        #expect(heard.count == 2)
    }

    @Test func everyTileSizeFillsTheScreenFromMarginToMargin() {
        for size in TileSize.allCases {
            for columns in [size.posterColumns, size.stillColumns] {
                let used = TileSize.width(columns: columns) * Double(columns) + TileSize.gutter * Double(columns - 1)
                #expect(used <= TileSize.contentWidth && TileSize.contentWidth - used < Double(columns))
            }
        }
        #expect(TileSize.standard.posterWidth == 260)
        #expect(TileSize.standard.stillWidth == 410)
        #expect(TileSize.allCases.map(\.posterWidth) == TileSize.allCases.map(\.posterWidth).sorted())
    }

    @Test func theTileSizeIsRememberedAndTheStandardOneIsNoChoice() {
        let defaults = UserDefaults(suiteName: "ArrangeTests.\(UUID().uuidString)")!
        #expect(TileSize.saved(in: defaults) == .standard)
        TileSize.select(.large, in: defaults)
        #expect(TileSize.saved(in: defaults) == .large)
        TileSize.select(.standard, in: defaults)
        #expect(defaults.object(forKey: TileSize.storageKey) == nil)
    }
}
