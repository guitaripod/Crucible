import Foundation
import Testing
@testable import CrucibleStats

struct StatsLoopRepeatsTests {
    private func temporaryURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("stats-loop-tests-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent("Stats", isDirectory: true)
            .appendingPathComponent("stats.sqlite")
    }

    private func cleanUp(_ url: URL) {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent().deletingLastPathComponent())
    }

    private func play(_ ratingKey: String, at viewedAt: Int, account: Int? = nil) -> Play {
        let components = StatsTime().components(forViewedAt: viewedAt)
        return Play(
            id: nil, ratingKey: ratingKey, type: "movie", title: "7-7-04", grandparentTitle: nil, grandparentRatingKey: nil,
            grandparentThumb: nil, thumb: nil, parentIndex: nil, idx: nil, viewedAt: viewedAt, dayEpoch: components.dayEpoch,
            hourLocal: components.hourLocal, weekday: components.weekday, monthEpoch: components.monthEpoch,
            monthDay: components.monthDay, year: components.year, librarySectionID: nil, librarySectionTitle: nil,
            accountID: account, deviceID: nil
        )
    }

    @Test func thePlaysALoopLeftCollapseToOne() async throws {
        let url = temporaryURL()
        defer { cleanUp(url) }
        let store = StatsStore(database: try StatsDatabase(url: url))
        let start = 1_700_000_000
        try await store.insertPlays((0..<7).map { play("18197", at: start + $0 * 30) })
        try await store.saveItemMeta(ItemMeta(ratingKey: "18197", durationMs: 69_102, year: 2004, enrichedAt: 0), genres: [])

        #expect(try await store.collapseLoopRepeats() == 6)
        #expect(try await store.totalRows() == 1)
        #expect(try await store.collapseLoopRepeats() == 0)
    }

    @Test func aSecondViewingAfterTheTitleEndedStays() async throws {
        let url = temporaryURL()
        defer { cleanUp(url) }
        let store = StatsStore(database: try StatsDatabase(url: url))
        let start = 1_700_000_000
        try await store.insertPlays([play("18197", at: start), play("18197", at: start + 70)])
        try await store.saveItemMeta(ItemMeta(ratingKey: "18197", durationMs: 69_102, year: 2004, enrichedAt: 0), genres: [])

        #expect(try await store.collapseLoopRepeats() == 0)
        #expect(try await store.totalRows() == 2)
    }

    @Test func aTitleWithoutAKnownLengthKeepsEveryPlay() async throws {
        let url = temporaryURL()
        defer { cleanUp(url) }
        let store = StatsStore(database: try StatsDatabase(url: url))
        let start = 1_700_000_000
        try await store.insertPlays((0..<4).map { play("18197", at: start + $0 * 10) })

        #expect(try await store.collapseLoopRepeats() == 0)
        #expect(try await store.totalRows() == 4)
    }

    @Test func theSameTitleWatchedByTwoViewersIsNotCollapsed() async throws {
        let url = temporaryURL()
        defer { cleanUp(url) }
        let store = StatsStore(database: try StatsDatabase(url: url))
        let start = 1_700_000_000
        try await store.insertPlays([play("18197", at: start, account: 1), play("18197", at: start + 5, account: 2)])
        try await store.saveItemMeta(ItemMeta(ratingKey: "18197", durationMs: 69_102, year: 2004, enrichedAt: 0), genres: [])

        #expect(try await store.collapseLoopRepeats() == 0)
        #expect(try await store.totalRows() == 2)
    }

    @Test func differentTitlesAreNotCollapsedTogether() async throws {
        let url = temporaryURL()
        defer { cleanUp(url) }
        let store = StatsStore(database: try StatsDatabase(url: url))
        let start = 1_700_000_000
        try await store.insertPlays([play("a", at: start), play("b", at: start + 5)])
        try await store.saveItemMeta(ItemMeta(ratingKey: "a", durationMs: 600_000, year: nil, enrichedAt: 0), genres: [])
        try await store.saveItemMeta(ItemMeta(ratingKey: "b", durationMs: 600_000, year: nil, enrichedAt: 0), genres: [])

        #expect(try await store.collapseLoopRepeats() == 0)
        #expect(try await store.totalRows() == 2)
    }
}
