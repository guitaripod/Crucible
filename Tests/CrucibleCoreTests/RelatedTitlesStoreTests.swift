import Foundation
import Testing
@testable import CrucibleCore

@MainActor
struct RelatedTitlesStoreTests {
    private final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var entries: [String] = []
        func add(_ entry: String) { lock.withLock { entries.append(entry) } }
        var all: [String] { lock.withLock { entries } }
    }

    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_000_000)
        func advance(_ seconds: TimeInterval) { now = now.addingTimeInterval(seconds) }
    }

    private final class Answers {
        var items: [DiscoveryItem] = []
        var error: Error?
        var calls = 0
        var limit: Int?
        var source: DiscoveryItem?
    }

    private final class AvailabilityHolder {
        var answer: DiscoveryAvailability?
    }

    @MainActor
    private final class Gate {
        var entered = false
        private var opened = false
        private var waiting: CheckedContinuation<Void, Never>?

        func pass() async {
            entered = true
            guard !opened else { return }
            await withCheckedContinuation { waiting = $0 }
        }

        func open() {
            opened = true
            waiting?.resume()
            waiting = nil
        }
    }

    private struct Rig {
        let store: RelatedTitlesStore
        let answers: Answers
        let clock: Clock
        let calls: Log
    }

    private func page(type: String = "movie", related: [[String: Any]] = []) -> PlexMetadata {
        DetailFixtures.item([
            "ratingKey": "1", "type": type, "title": "Halcyon", "year": 2019,
            "Guid": [["id": "imdb://tt100"], ["id": "tmdb://5"]],
            "Related": ["Hub": [["hubIdentifier": "related", "Metadata": related]]],
        ])
    }

    private func trakt(
        _ id: Int,
        title: String = "Copper Sky",
        year: Int? = 2019,
        kind: DiscoveryKind = .movie,
        tmdb: Int? = nil
    ) -> DiscoveryItem {
        DiscoveryItem(kind: kind, ids: TraktIDs(trakt: id, tmdb: tmdb), title: title, year: year)
    }

    private let matchJSON = #"[{"type":"movie","movie":{"title":"Halcyon","ids":{"trakt":9,"imdb":"tt100","tmdb":5}}}]"#

    private func rig(
        connected: Bool = true,
        search: String? = nil,
        searchFails: Bool = false,
        availability: @escaping (DiscoveryItem) -> DiscoveryAvailability? = { _ in nil }
    ) -> Rig {
        let calls = Log()
        let answers = Answers()
        let clock = Clock()
        let matchJSON = self.matchJSON
        let lookup = TraktResolver.Lookup(
            search: { id, kind in
                calls.add("search \(id.pathType)/\(id.pathValue) \(kind.rawValue)")
                if searchFails { throw TraktError.offline }
                return try JSONDecoder().decode([TraktSearchResult].self, from: Data((search ?? matchJSON).utf8))
            },
            episode: { _, _, _ in
                calls.add("episode")
                throw TraktError.notFound
            },
            plexItem: { key, _ in
                calls.add("plex \(key)")
                return nil
            }
        )
        let store = RelatedTitlesStore(
            isConnected: { connected },
            resolver: TraktResolver(lookup: lookup, storage: nil),
            related: { source, limit in
                answers.calls += 1
                answers.source = source
                answers.limit = limit
                if let error = answers.error { throw error }
                return answers.items
            },
            server: { "server" },
            now: { clock.now },
            availability: availability
        )
        return Rig(store: store, answers: answers, clock: clock, calls: calls)
    }

    private func gatedStore(_ gate: Gate, answers: Answers) -> RelatedTitlesStore {
        let matchJSON = self.matchJSON
        let clock = Clock()
        let lookup = TraktResolver.Lookup(
            search: { _, _ in
                try JSONDecoder().decode([TraktSearchResult].self, from: Data(matchJSON.utf8))
            },
            episode: { _, _, _ in throw TraktError.notFound },
            plexItem: { _, _ in nil }
        )
        return RelatedTitlesStore(
            isConnected: { true },
            resolver: TraktResolver(lookup: lookup, storage: nil),
            related: { source, _ in
                answers.calls += 1
                answers.source = source
                await gate.pass()
                return answers.items
            },
            server: { "server" },
            now: { clock.now },
            availability: { _ in nil }
        )
    }

    @Test func traktDisconnectedLeavesTheServerRailAlone() async throws {
        let item = page(related: [["ratingKey": "2", "type": "movie", "title": "Heat", "year": 1995]])
        let rig = rig(connected: false)
        let titles = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(titles.map(\.id) == ["plex.2"])
        #expect(rig.answers.calls == 0)
        #expect(rig.calls.all.isEmpty)
        #expect(rig.store.cached(for: item) == nil)
    }

    @Test func anUnmatchedTitleShowsTheServerRailAndIsKept() async throws {
        let item = page(related: [["ratingKey": "2", "type": "movie", "title": "Heat", "year": 1995]])
        let rig = rig(search: "[]")
        let titles = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(titles.map(\.id) == ["plex.2"])
        #expect(rig.answers.calls == 0)
        #expect(rig.calls.all == ["search imdb/tt100 movie", "search tmdb/5 movie"])
        #expect(rig.store.cached(for: item)?.map(\.id) == ["plex.2"])
    }

    @Test func aMatchedMovieAsksTraktOnceWithItsFetchLimit() async throws {
        let item = page(related: [["ratingKey": "2", "type": "movie", "title": "Heat", "year": 1995]])
        let rig = rig()
        rig.answers.items = [trakt(901)]
        let titles = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 1)
        #expect(rig.answers.limit == 24)
        #expect(rig.answers.source?.kind == .movie)
        #expect(rig.answers.source?.ids.trakt == 9)
        #expect(rig.answers.source?.title == "Halcyon")
        #expect(rig.answers.source?.year == 2019)
        #expect(titles.map(\.id) == ["plex.2", "trakt.movie.901"])
        #expect(!rig.calls.all.contains { $0.hasPrefix("plex ") })
    }

    @Test func anEpisodePageNeverAsksTrakt() async throws {
        let item = page(type: "episode", related: [["ratingKey": "2", "type": "movie", "title": "Heat", "year": 1995]])
        let rig = rig()
        let titles = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(titles.map(\.id) == ["plex.2"])
        #expect(rig.answers.calls == 0)
        #expect(rig.calls.all.isEmpty)
    }

    @Test func theRailIsKeptForFiveMinutesUntilItIsForcedOrForgotten() async throws {
        let item = page()
        let rig = rig()
        rig.answers.items = [trakt(901)]
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 1)
        rig.clock.advance(60)
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 1)
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api, force: true)
        #expect(rig.answers.calls == 2)
        rig.store.invalidate(item)
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 3)
        rig.store.forgetAll()
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 4)
        rig.clock.advance(RelatedTitlesStore.lifetime)
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 5)
    }

    @Test func anAnswerThatLandsAfterEverythingIsForgottenIsNotKept() async throws {
        let item = page()
        let gate = Gate()
        let answers = Answers()
        answers.items = [trakt(901)]
        let store = gatedStore(gate, answers: answers)
        let load = Task { try await store.titles(for: item, api: TraktFixtures.api) }
        for _ in 0..<1_000 {
            if gate.entered { break }
            await Task.yield()
        }
        #expect(gate.entered)
        store.forgetAll()
        gate.open()
        _ = try await load.value
        #expect(store.cached(for: item) == nil)
        _ = try await store.titles(for: item, api: TraktFixtures.api)
        #expect(answers.calls == 2)
    }

    @Test func twoAppearancesAtOnceShareOneTraktRequest() async throws {
        let item = page()
        let gate = Gate()
        let answers = Answers()
        answers.items = [trakt(901)]
        let store = gatedStore(gate, answers: answers)
        let first = Task { try await store.titles(for: item, api: TraktFixtures.api) }
        for _ in 0..<1_000 {
            if gate.entered { break }
            await Task.yield()
        }
        #expect(gate.entered)
        let second = Task { try await store.titles(for: item, api: TraktFixtures.api) }
        for _ in 0..<100 { await Task.yield() }
        gate.open()
        let firstTitles = try await first.value
        let secondTitles = try await second.value
        #expect(answers.calls == 1)
        #expect(firstTitles.map(\.id) == secondTitles.map(\.id))
    }

    @Test func aPassingFailureIsThrownAndTriedAgain() async throws {
        let item = page(related: [
            ["ratingKey": "2", "type": "movie", "title": "Heat", "year": 1995],
        ])
        let rig = rig()
        rig.answers.error = TraktError.offline
        await #expect(throws: TraktError.offline) {
            try await rig.store.titles(for: item, api: TraktFixtures.api)
        }
        #expect(rig.store.cached(for: item) == nil)
        rig.answers.error = nil
        rig.answers.items = [trakt(901)]
        let titles = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 2)
        #expect(titles.map(\.id) == ["plex.2", "trakt.movie.901"])
    }

    @Test func aTitleTraktDoesNotKnowKeepsTheServerRailWithoutAskingAgain() async throws {
        let item = page()
        let rig = rig()
        rig.answers.error = TraktError.notFound
        let first = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(first.allSatisfy { $0.trakt == nil })
        rig.answers.error = nil
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 1)
    }

    @Test func anotherMissingAnswerIsKeptToo() async throws {
        let item = page()
        let rig = rig()
        rig.answers.error = TraktError.invalidItem
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 1)
    }

    @Test func aCancellationIsThrownAndNeverKept() async throws {
        let item = page()
        let rig = rig()
        rig.answers.error = CancellationError()
        await #expect(throws: CancellationError.self) {
            try await rig.store.titles(for: item, api: TraktFixtures.api)
        }
        #expect(rig.store.cached(for: item) == nil)
        rig.answers.error = nil
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.answers.calls == 2)
    }

    @Test func aTitleTraktCannotAnswerYetIsNotKept() async throws {
        let item = page(related: [
            ["ratingKey": "2", "type": "movie", "title": "Heat", "year": 1995],
        ])
        let rig = rig(searchFails: true)
        let titles = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(titles.map(\.id) == ["plex.2"])
        #expect(rig.store.cached(for: item) == nil)
        _ = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(rig.calls.all.count == 2)
    }

    @Test func thePagesOwnTitleAndItsDuplicatesAreFiltered() async throws {
        let item = page(related: [
            ["ratingKey": "2", "type": "movie", "title": "Heat", "year": 1995, "Guid": [["id": "tmdb://6"]]],
        ])
        let rig = rig()
        rig.answers.items = [
            trakt(900, title: "Halcyon", year: 2019, tmdb: 5),
            trakt(901, title: "Heat", year: 1995, tmdb: 6),
            trakt(902, title: "Copper Sky", year: 2019, tmdb: 40),
            trakt(902, title: "Copper Sky", year: 2019, tmdb: 40),
        ]
        let titles = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(titles.map(\.id) == ["plex.2", "trakt.movie.902"])
    }

    @Test func aCachedRailLearnsTheAvailabilityTheBookHasSinceFound() async throws {
        let item = page()
        let book = AvailabilityHolder()
        book.answer = .inSeerr(.notRequested)
        let rig = rig(availability: { _ in book.answer })
        rig.answers.items = [trakt(901)]
        let first = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(first.last?.availability == .inSeerr(.notRequested))
        book.answer = .onServer(ratingKey: "77")
        let cached = try #require(rig.store.cached(for: item))
        #expect(cached.last?.availability == .onServer(ratingKey: "77"))
        let refreshed = try await rig.store.titles(for: item, api: TraktFixtures.api)
        #expect(refreshed.last?.availability == .onServer(ratingKey: "77"))
        #expect(rig.answers.calls == 1)
    }

    @Test func theRailIsKeyedByServerAndRatingKey() async throws {
        let item = page()
        let first = rig()
        first.answers.items = [trakt(901)]
        _ = try await first.store.titles(for: item, api: TraktFixtures.api)
        #expect(first.store.cached(for: item) != nil)
        let otherPage = DetailFixtures.item(["ratingKey": "2", "type": "movie", "title": "Heat", "year": 1995])
        #expect(first.store.cached(for: otherPage) == nil)
    }
}
