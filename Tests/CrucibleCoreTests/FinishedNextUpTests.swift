import Foundation
import Testing
@testable import CrucibleCore

struct FinishedNextUpTests {
    private typealias F = HomeFixtures

    private static func episode(_ key: String, season: Int = 1, number: Int, fields: F.JSON = [:]) -> F.JSON {
        var base: F.JSON = ["grandparentRatingKey": "show", "parentIndex": season, "index": number, "duration": 1_000_000]
        base.merge(fields) { _, new in new }
        return F.raw(key, type: "episode", fields: base)
    }

    private static let season: [PlexMetadata] = [
        episode("e1", number: 1, fields: ["viewCount": 1]),
        episode("e2", number: 2, fields: ["viewCount": 1]),
        episode("e3", number: 3),
        episode("e4", number: 4),
        episode("s1", season: 0, number: 1),
    ].map { F.decode(PlexMetadata.self, $0) }

    private static func keys(_ container: PlexMediaContainer, hub: Int) -> [String] {
        container.Hub?[hub].Metadata?.map(\.id) ?? []
    }

    @Test func onlyAPositionCrucibleWouldNotResumeIsALeftover() {
        #expect(FinishedNextUp.isFinishedLeftover(F.item("w", type: "episode", fields: ["viewCount": 1, "viewOffset": 800_000, "duration": 1_000_000])))
        #expect(FinishedNextUp.isFinishedLeftover(F.item("end", type: "episode", fields: ["viewOffset": 995_000, "duration": 1_000_000])))
        #expect(FinishedNextUp.isFinishedLeftover(F.item("film", fields: ["viewCount": 2, "viewOffset": 10_000, "duration": 1_000_000])))
        #expect(!FinishedNextUp.isFinishedLeftover(F.item("mid", type: "episode", fields: ["viewOffset": 400_000, "duration": 1_000_000])))
        #expect(!FinishedNextUp.isFinishedLeftover(F.item("next", type: "episode", fields: ["viewCount": 1, "duration": 1_000_000])))
        #expect(!FinishedNextUp.isFinishedLeftover(F.item("fresh", type: "episode", fields: ["duration": 1_000_000])))
    }

    @Test func theNextEpisodeIsTheFirstUnwatchedOneAfterItOutsideTheSpecials() {
        let watched = F.item("e1", type: "episode", fields: ["parentIndex": 1, "index": 1])
        #expect(FinishedNextUp.next(after: watched, in: Self.season)?.id == "e3")
        let last = F.item("e4", type: "episode", fields: ["parentIndex": 1, "index": 4])
        #expect(FinishedNextUp.next(after: last, in: Self.season) == nil)
    }

    @Test func aWatchedEpisodeTheServerStillHoldsAPlaceInGivesWayToTheNextOne() async {
        let container = F.hubsContainer([
            F.hub("home.continue", [
                Self.episode("e1", number: 1, fields: ["viewCount": 1, "viewOffset": 800_000]),
                F.raw("m", fields: ["viewOffset": 300_000, "duration": 1_000_000]),
            ]),
            F.hub("home.ondeck", [Self.episode("e2", number: 2, fields: ["viewOffset": 999_000])]),
            F.hub("home.movies.recent", [F.raw("r", fields: ["viewCount": 1, "viewOffset": 900_000, "duration": 1_000_000])]),
        ])
        let fetches = Counter()
        let moved = await FinishedNextUp.applied(to: container) { show in
            fetches.add()
            #expect(show == "show")
            return Self.season
        }
        #expect(Self.keys(moved, hub: 0) == ["e3", "m"])
        #expect(Self.keys(moved, hub: 1) == ["e3"])
        #expect(Self.keys(moved, hub: 2) == ["r"])
        #expect(fetches.count == 1)
    }

    @Test func anEpisodeTheRowListsFurtherDownIsNotListedTwice() async {
        let container = F.hubsContainer([
            F.hub("home.continue", [
                Self.episode("e1", number: 1, fields: ["viewCount": 1, "viewOffset": 800_000]),
                F.raw("m", fields: ["viewOffset": 300_000, "duration": 1_000_000]),
                Self.episode("e3", number: 3, fields: ["viewOffset": 300_000]),
            ]),
        ])
        let moved = await FinishedNextUp.applied(to: container) { _ in Self.season }
        #expect(Self.keys(moved, hub: 0) == ["m", "e3"])
    }

    @Test func aFinishedFilmLeavesAndAShowThatCannotBeReadKeepsItsCard() async {
        struct Offline: Error {}
        let container = F.hubsContainer([
            F.hub("home.continue", [
                F.raw("film", fields: ["viewCount": 1, "viewOffset": 950_000, "duration": 1_000_000]),
                Self.episode("e1", number: 1, fields: ["viewCount": 1, "viewOffset": 800_000]),
            ]),
        ])
        let moved = await FinishedNextUp.applied(to: container) { _ in throw Offline() }
        #expect(Self.keys(moved, hub: 0) == ["e1"])
    }

    @Test func hubsWithNothingFinishedAreLeftAlone() async {
        let container = F.hubsContainer([F.hub("home.continue", [Self.episode("e3", number: 3, fields: ["viewOffset": 100_000])])])
        let moved = await FinishedNextUp.applied(to: container) { _ in
            Issue.record("No show needs reading")
            return []
        }
        #expect(Self.keys(moved, hub: 0) == ["e3"])
    }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func add() { lock.withLock { value += 1 } }
}
