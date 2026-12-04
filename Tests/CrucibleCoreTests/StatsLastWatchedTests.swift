import Foundation
import GRDB
import Testing
@testable import CrucibleCore
@testable import CrucibleStats

struct StatsLastWatchedTests {
    private typealias F = StatsFixtures

    private func makeStore() throws -> (StatsStore, URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("last-watched-tests-\(UUID().uuidString)", isDirectory: true)
        let url = folder.appendingPathComponent("Stats", isDirectory: true).appendingPathComponent("stats.sqlite")
        return (StatsStore(database: try StatsDatabase(url: url)), folder)
    }

    private func film(_ ratingKey: String, poster: String?, at date: Date, account: Int? = nil) -> Play {
        play(ratingKey, type: "movie", show: nil, showPoster: nil, poster: poster, at: date, account: account)
    }

    private func episode(_ ratingKey: String, of show: String, showPoster: String?, still: String? = nil, at date: Date, account: Int? = nil) -> Play {
        play(ratingKey, type: "episode", show: show, showPoster: showPoster, poster: still, at: date, account: account)
    }

    private func play(_ ratingKey: String, type: String, show: String?, showPoster: String?, poster: String?, at date: Date, account: Int?) -> Play {
        let viewedAt = F.unix(date)
        let components = F.time.components(forViewedAt: viewedAt)
        return Play(
            id: nil, ratingKey: ratingKey, type: type, title: ratingKey, grandparentTitle: show, grandparentRatingKey: show,
            grandparentThumb: showPoster, thumb: poster, parentIndex: nil, idx: nil, viewedAt: viewedAt, dayEpoch: components.dayEpoch,
            hourLocal: components.hourLocal, weekday: components.weekday, monthEpoch: components.monthEpoch,
            monthDay: components.monthDay, year: components.year, librarySectionID: nil, librarySectionTitle: nil,
            accountID: account, deviceID: nil
        )
    }

    @Test func aMirrorWithNoPlaysHasNoPosters() async throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(try await store.lastWatchedPosters(limit: 5).isEmpty)
    }

    @Test func theTitleWatchedLastComesFirst() async throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.insertPlays([
            film("m1", poster: "/m1/thumb", at: F.date(2026, 3, 1)),
            episode("e1", of: "s1", showPoster: "/s1/thumb", at: F.date(2026, 6, 1)),
            film("m2", poster: "/m2/thumb", at: F.date(2026, 4, 1)),
            episode("e9", of: "s2", showPoster: "/s2/thumb", at: F.date(2025, 12, 1)),
        ])
        #expect(try await store.lastWatchedPosters(limit: 5) == ["/s1/thumb", "/m2/thumb", "/m1/thumb", "/s2/thumb"])
    }

    @Test func aTitleHangsOnceHoweverOftenItWasWatched() async throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.insertPlays([
            episode("e1", of: "s1", showPoster: "/s1/thumb", at: F.date(2026, 6, 1)),
            episode("e2", of: "s1", showPoster: "/s1/thumb", at: F.date(2026, 6, 2)),
            episode("e3", of: "s1", showPoster: "/s1/thumb", at: F.date(2026, 2, 1)),
            film("m1", poster: "/m1/thumb", at: F.date(2026, 5, 1)),
            film("m1", poster: "/m1/thumb", at: F.date(2026, 1, 1)),
        ])
        #expect(try await store.lastWatchedPosters(limit: 5) == ["/s1/thumb", "/m1/thumb"])
    }

    @Test func aShowHangsItsOwnPosterNotAnEpisodesStill() async throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.insertPlays([episode("e1", of: "s1", showPoster: "/s1/thumb", still: "/e1/still", at: F.date(2026, 6, 1))])
        #expect(try await store.lastWatchedPosters(limit: 5) == ["/s1/thumb"])
    }

    @Test func aTitleWithNoPosterIsLeftOut() async throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.insertPlays([
            film("m1", poster: nil, at: F.date(2026, 6, 1)),
            film("m2", poster: "", at: F.date(2026, 5, 1)),
            episode("e1", of: "s1", showPoster: nil, still: "/e1/still", at: F.date(2026, 4, 1)),
            film("m3", poster: "/m3/thumb", at: F.date(2026, 3, 1)),
        ])
        #expect(try await store.lastWatchedPosters(limit: 5) == ["/m3/thumb"])
    }

    @Test func noMoreThanTheLimitComeBack() async throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.insertPlays((1...8).map { film("m\($0)", poster: "/m\($0)/thumb", at: F.date(2026, $0, 1)) })
        #expect(try await store.lastWatchedPosters(limit: 3) == ["/m8/thumb", "/m7/thumb", "/m6/thumb"])
        #expect(try await store.lastWatchedPosters(limit: 0).isEmpty)
    }

    @Test func onASharedServerOnlyTheOwnersTitlesHang() async throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.insertPlays([
            film("m1", poster: "/m1/thumb", at: F.date(2026, 6, 1), account: 2),
            film("m2", poster: "/m2/thumb", at: F.date(2026, 5, 1), account: 1),
            episode("e1", of: "s1", showPoster: "/s1/thumb", at: F.date(2026, 4, 1), account: 2),
            episode("e2", of: "s2", showPoster: "/s2/thumb", at: F.date(2026, 3, 1), account: 1),
        ])
        #expect(try await store.lastWatchedPosters(limit: 5) == ["/m2/thumb", "/s2/thumb"])
    }

    @Test func aFailedReadHangsNothing() async throws {
        let (store, folder) = try makeStore()
        defer { try? FileManager.default.removeItem(at: folder) }
        try await store.dbQueue.write { db in try db.execute(sql: "DROP TABLE play") }
        await #expect(throws: (any Error).self) { try await store.lastWatchedPosters(limit: 5) }
        #expect(await store.lastWatchedPostersOrEmpty(limit: 5).isEmpty)
    }
}
