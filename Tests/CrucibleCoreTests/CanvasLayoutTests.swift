import Foundation
import Testing
@testable import CrucibleCore

struct CanvasLayoutTests {
    @Test func columnsFitTheirMinimumAndStopAtTheMaximum() {
        #expect(CanvasLayout.columns(width: 300, minimum: 400, gutter: 20) == 1)
        #expect(CanvasLayout.columns(width: 820, minimum: 400, gutter: 20) == 2)
        #expect(CanvasLayout.columns(width: 819, minimum: 400, gutter: 20) == 1)
        #expect(CanvasLayout.columns(width: 2300, minimum: 400, gutter: 20, maximum: 3) == 3)
        #expect(CanvasLayout.columns(width: 0, minimum: 400, gutter: 20) == 1)
    }

    @Test func equalColumnsFillTheWidthWithTheirGutters() {
        for count in 1...5 {
            let width = CanvasLayout.columnWidth(width: 1500, count: count, gutter: 24)
            #expect(abs(width * Double(count) + 24 * Double(count - 1) - 1500) < 0.001)
        }
    }

    @Test func shortRowsShareALineInOrder() {
        #expect(CanvasLayout.pack(widths: [500, 500, 900, 300], width: 1100, gutter: 40) == [[0, 1], [2], [3]])
        #expect(CanvasLayout.pack(widths: [500, 520], width: 1060, gutter: 40) == [[0, 1]])
        #expect(CanvasLayout.pack(widths: [500, 521], width: 1060, gutter: 40) == [[0], [1]])
    }

    @Test func aWideOrMarkedRowStandsAlone() {
        #expect(CanvasLayout.pack(widths: [300, 2000, 300, 300], width: 1200, gutter: 40) == [[0], [1], [2, 3]])
        #expect(CanvasLayout.pack(widths: [300, 300, 300], width: 1200, gutter: 40, alone: [1]) == [[0], [1], [2]])
    }

    @Test func packingKeepsEveryItemOnceAndInOrder() {
        var generator = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let widths = (0..<Int.random(in: 0...12, using: &generator)).map { _ in Double.random(in: 50...1500, using: &generator) }
            let rows = CanvasLayout.pack(widths: widths, width: 1200, gutter: 30)
            #expect(rows.flatMap { $0 } == Array(widths.indices))
            for row in rows where row.count > 1 {
                let used = row.map { widths[$0] }.reduce(0, +) + 30 * Double(row.count - 1)
                #expect(used <= 1200)
            }
        }
    }

    @Test func aListAndItsPaneSplitOnlyWhenBothFit() throws {
        #expect(CanvasLayout.split(width: 900, gutter: 40, listMinimum: 520, listMaximum: 900, paneMinimum: 420) == nil)
        let split = try #require(CanvasLayout.split(width: 2200, gutter: 40, listMinimum: 520, listMaximum: 900, paneMinimum: 420))
        #expect(split.list == 900)
        #expect(abs(split.list + 40 + split.pane - 2200) < 0.001)
        let tight = try #require(CanvasLayout.split(width: 980, gutter: 40, listMinimum: 520, listMaximum: 900, paneMinimum: 420))
        #expect(tight.list == 520)
        #expect(tight.pane == 420)
    }

    @Test func masonryFillsTheShortestColumnFirst() {
        #expect(CanvasLayout.masonry(heights: [300, 100, 100, 100], columns: 2, spacing: 10) == [0, 1, 1, 1])
        #expect(CanvasLayout.masonry(heights: [100, 100, 100], columns: 1, spacing: 10) == [0, 0, 0])
        #expect(CanvasLayout.masonry(heights: [100, 200, 50, 50, 50], columns: 3, spacing: 0) == [0, 1, 2, 2, 0])
    }
}
