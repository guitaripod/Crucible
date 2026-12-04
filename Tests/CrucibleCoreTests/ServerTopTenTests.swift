import Foundation
import Testing
@testable import CrucibleCore

struct ServerTopTenTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let day = 86_400

    private func ago(days: Double) -> Int { Int(now.timeIntervalSince1970) - Int(days * Double(day)) }

    private func movie(_ key: String, by account: Int, daysAgo: Double, section: Int = 1) -> [String: Any] {
        ["ratingKey": key, "type": "movie", "title": "Movie \(key)", "viewedAt": ago(days: daysAgo), "accountID": account, "librarySectionID": section]
    }

    private func episode(of show: String, by account: Int, daysAgo: Double, key: String = UUID().uuidString) -> [String: Any] {
        ["ratingKey": key, "type": "episode", "title": "Episode", "grandparentRatingKey": show, "grandparentTitle": "Show \(show)",
         "viewedAt": ago(days: daysAgo), "accountID": account, "librarySectionID": 2]
    }

    private func rows(_ rows: [[String: Any]]) throws -> [PlexHistoryEntry] {
        let data = try JSONSerialization.data(withJSONObject: ["MediaContainer": ["Metadata": rows]])
        return try JSONDecoder().decode(PlexHistoryResponse.self, from: data).MediaContainer.Metadata ?? []
    }

    @Test func moreViewersOutrankMorePlays() throws {
        let board = ServerTopTen.rank(try rows([
            episode(of: "binge", by: 1, daysAgo: 1), episode(of: "binge", by: 1, daysAgo: 1.1), episode(of: "binge", by: 1, daysAgo: 1.2),
            movie("shared", by: 1, daysAgo: 2), movie("shared", by: 2, daysAgo: 3),
        ]), now: now)
        #expect(board.entries.map(\.id) == ["shared", "binge"])
        #expect(board.entries.map(\.rank) == [1, 2])
        #expect(board.entries[0].viewers == 2)
        #expect(board.entries[1].plays == 3)
        #expect(board.viewers == 2)
    }

    @Test func playsThenTheLatestSettleEqualViewers() throws {
        let board = ServerTopTen.rank(try rows([
            movie("a", by: 1, daysAgo: 5),
            movie("b", by: 1, daysAgo: 1),
            movie("c", by: 1, daysAgo: 6), movie("c", by: 1, daysAgo: 6.5),
        ]), now: now)
        #expect(board.entries.map(\.id) == ["c", "b", "a"])
    }

    @Test func episodesCountForTheirShowAndOtherKindsCountForNothing() throws {
        var track = movie("song", by: 1, daysAgo: 1)
        track["type"] = "track"
        let board = ServerTopTen.rank(try rows([
            episode(of: "s1", by: 1, daysAgo: 1, key: "e1"), episode(of: "s1", by: 2, daysAgo: 1, key: "e2"), track,
        ]), now: now)
        #expect(board.entries.map(\.id) == ["s1"])
        #expect(board.entries[0].plays == 2)
        #expect(board.entries[0].viewers == 2)
    }

    @Test func onlyTheLastSevenDaysRankAndTheSevenBeforeGiveTheMove() throws {
        let board = ServerTopTen.rank(try rows([
            movie("risen", by: 1, daysAgo: 1), movie("risen", by: 2, daysAgo: 1),
            movie("fallen", by: 1, daysAgo: 2),
            movie("steady", by: 1, daysAgo: 3), movie("steady", by: 1, daysAgo: 3.5),
            movie("fallen", by: 1, daysAgo: 8), movie("fallen", by: 2, daysAgo: 8), movie("fallen", by: 3, daysAgo: 8),
            movie("steady", by: 1, daysAgo: 9), movie("steady", by: 2, daysAgo: 9),
            movie("risen", by: 1, daysAgo: 10),
            movie("gone", by: 1, daysAgo: 15),
        ]), now: now)
        #expect(board.entries.map(\.id) == ["risen", "steady", "fallen"])
        #expect(board.entries.map(\.movement) == [.up(2), .same, .down(2)])
        let fresh = ServerTopTen.rank(try rows([movie("x", by: 1, daysAgo: 0.5)]), now: now)
        #expect(fresh.entries.first?.movement == .new)
    }

    @Test func aPlayExactlySevenDaysOldBelongsToTheWeekBefore() throws {
        let board = ServerTopTen.rank(try rows([movie("edge", by: 1, daysAgo: 7), movie("in", by: 1, daysAgo: 6.99)]), now: now)
        #expect(board.entries.map(\.id) == ["in"])
    }

    @Test func librariesHomeLeavesOutStayOffTheBoard() throws {
        let board = ServerTopTen.rank(try rows([movie("kids", by: 1, daysAgo: 1, section: 9), movie("film", by: 1, daysAgo: 1)]), now: now, excluded: [9])
        #expect(board.entries.map(\.id) == ["film"])
    }

    @Test func theBoardHoldsTenAndShowsOnlyForAHouseholdWithEnoughTitles() throws {
        let many = (1...14).flatMap { [movie("m\($0)", by: 1, daysAgo: Double($0) / 3), movie("m\($0)", by: 2, daysAgo: Double($0) / 3)] }
        let full = ServerTopTen.rank(try rows(many), now: now)
        #expect(full.entries.count == ServerTopTen.length)
        #expect(full.isShown)
        let alone = ServerTopTen.rank(try rows((1...5).map { movie("m\($0)", by: 1, daysAgo: 1) }), now: now)
        #expect(alone.viewers == 1)
        #expect(!alone.isShown)
        let few = ServerTopTen.rank(try rows([movie("a", by: 1, daysAgo: 1), movie("b", by: 2, daysAgo: 1)]), now: now)
        #expect(!few.isShown)
    }

    @Test func loadingReadsBackAFortnightAndDropsWhatTheServerNoLongerHas() async throws {
        let recent = try rows((0..<200).map { movie(["a", "b", "c", "d"][$0 % 4], by: 1 + $0 % 3, daysAgo: Double($0) / 100) })
        let older = try rows((0..<200).map { movie("old\($0 % 2)", by: 1, daysAgo: 15 + Double($0) / 100) })
        let calls = Calls()
        let board = try await ServerTopTen.load(
            now: now,
            excluded: [],
            history: { start, size in
                await calls.note(start)
                return start == 0 ? recent : start == size ? older : []
            },
            items: { keys in keys.filter { $0 != "b" }.map { HomeFixtures.item($0) } }
        )
        #expect(await calls.notes == [0, 200])
        #expect(board.entries.map(\.id) == ["a", "c", "d"])
        #expect(board.entries.map(\.rank) == [1, 2, 3])
        #expect(board.entries.allSatisfy { $0.item?.id == $0.id })
    }

    @Test func aBoardNobodyWillSeeAsksForNoMetadata() async throws {
        let solo = try rows((1...5).map { movie("m\($0)", by: 1, daysAgo: 1) })
        let calls = Calls()
        let board = try await ServerTopTen.load(now: now, excluded: [], history: { start, _ in start == 0 ? solo : [] }, items: { _ in
            await calls.note(1)
            return []
        })
        #expect(!board.isShown)
        #expect(await calls.notes.isEmpty)
    }
}

/// What a loader's closures were asked, kept where a concurrent closure may write it.
private actor Calls {
    private(set) var notes: [Int] = []

    func note(_ value: Int) {
        notes.append(value)
    }
}
