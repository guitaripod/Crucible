@testable import CrucibleCore
import Foundation
import Testing

/// Two real servers kept in step, each pair of the three that `MoveHouseLiveTests` is told of.
@Suite("In step live", .enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_MOVE_PLEX"] != nil), .serialized)
@MainActor
struct InStepLiveTests {
    enum Pair: String, CaseIterable, Sendable { case jellyfinAndPlex, plexAndJellyfin, embyAndPlex, jellyfinAndEmby }

    private let houses = LiveHouses()
    private var api: APIClient { houses.api }

    private func members(_ pair: Pair) async throws -> [(ServerMember, String)] {
        func plex(_ seat: Int) async throws -> (ServerMember, String) {
            let address = try #require(ProcessInfo.processInfo.environment["CRUCIBLE_MOVE_PLEX"].flatMap(URL.init(string:)))
            return (ServerMember(seat: .init(rawValue: seat), kind: .plex, id: "PLEX", name: "Plex", addresses: [address]), "none")
        }
        func own(_ name: String, _ seat: Int) async throws -> (ServerMember, String) {
            let account = try await LiveHouses.account("Move Step", on: name, in: seat)
            return (account.member, account.token)
        }
        return switch pair {
        case .jellyfinAndPlex: [try await own("JELLYFIN", 2), try await plex(3)]
        case .plexAndJellyfin: [try await plex(2), try await own("JELLYFIN", 3)]
        case .embyAndPlex: [try await own("EMBY", 2), try await plex(3)]
        case .jellyfinAndEmby: [try await own("JELLYFIN", 2), try await own("EMBY", 3)]
        }
    }

    /// What was done on a server, by what everyone calls the titles.
    private func deeds(_ home: Home) async throws -> [String: String] {
        let house = try await houses.household(home)
        let names = houses.names(house)
        return Dictionary(uniqueKeysWithValues: house.titles.filter { $0.views > 0 || $0.place > 0 }.map { (names[$0.id] ?? "", "views \(min($0.views, 1)) place \($0.place / 1000)") })
    }

    private func play(_ id: String, _ state: String, at seconds: Int) async throws {
        try await api.requestOnce(.timeline(ratingKey: id, state: state, timeMs: seconds * 1000, durationMs: 3_600_000))
    }

    @Test(arguments: Pair.allCases) func whatHappensOnOneServerHappensOnTheOther(_ pair: Pair) async throws {
        let members = try await members(pair)
        ServerFleet.install(ServerFleet(members.map { houses.post($0.0, token: $0.1) }, books: [:]))
        defer { ServerFleet.install(nil) }
        let (one, other) = (Home(members[0].0), Home(members[1].0))
        for home in [one, other] { try await houses.forget(home) }
        let shelf = StepShelf(directory: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        defer { try? FileManager.default.removeItem(at: shelf.directory) }

        func titles(_ home: Home) async throws -> [String: String] {
            let house = try await houses.household(home)
            return Dictionary(houses.names(house).map { ($1, $0) }) { first, _ in first }
        }
        let (here, there) = (try await titles(one), try await titles(other))
        let shared = here.keys.filter { there[$0] != nil && !$0.contains("moth") }.sorted()
        let films = shared.filter { $0.contains(" 20") }, episodes = shared.filter { $0.contains(" s1 e") }
        func settled(_ step: String) async throws {
            let (ours, theirs) = (try await deeds(one), try await deeds(other))
            #expect(ours == theirs, "\(pair.rawValue), \(step)")
        }

        try await api.requestOnce(.scrobble(ratingKey: try #require(here[films[0]])))
        try await api.requestOnce(.progress(ratingKey: try #require(here[films[1]]), timeMs: 120_000))
        try await api.requestOnce(.scrobble(ratingKey: try #require(there[films[2]])))
        try await api.requestOnce(.scrobble(ratingKey: try #require(there[episodes[0]])))
        var keeper = StepKeeper(StepPair(one: one, other: other, viewer: "v"), api: api, shelf: shelf, patience: [.zero])
        #expect(try await keeper.round().count == 4)
        try await settled("the first time")
        #expect(try await keeper.round().isEmpty)

        keeper = StepKeeper(StepPair(one: other, other: one, viewer: "v"), api: api, shelf: shelf, patience: [.zero])
        try await Task.sleep(for: .seconds(1))
        try await api.requestOnce(.scrobble(ratingKey: try #require(there[films[3]])))
        try await api.requestOnce(.scrobble(ratingKey: try #require(here[episodes[1]])))
        #expect(try await keeper.round().count == 2, "the book is the same with the servers the other way round")
        try await settled("later")

        for (names, home) in [(here, one), (there, other)] {
            let film = try #require(names[films[4]])
            try await play(film, "playing", at: 5)
            try await Task.sleep(for: .seconds(1))
            try await play(film, "paused", at: 100)
            _ = try await keeper.follow([film])
            try await settled("paused on \(home.name)")
            try await Task.sleep(for: .seconds(1))
            try await play(film, "playing", at: 100)
            try await play(film, "stopped", at: 200)
            #expect(try await keeper.follow([film]).count == 1)
            try await settled("stopped on \(home.name)")
            #expect(try await deeds(home)[films[4]] == "views 0 place 200")
            #expect(try await keeper.follow([try #require(here[films[4]]), try #require(there[films[4]])]).isEmpty, "a server that says what it was told says nothing new")
            #expect(try await keeper.round().isEmpty)
            try await play(film, "playing", at: 200)
            try await play(film, "stopped", at: 300)
            #expect(try await keeper.round().count == 1, "a place that moved without a new date is found as well")
            try await settled("moved on \(home.name)")
            try await api.requestOnce(.scrobble(ratingKey: film))
            #expect(try await keeper.round().count == 1)
            try await settled("finished on \(home.name)")
            try await api.requestConfirmed(.unscrobble(ratingKey: film))
            try await keeper.pass(on: .unwatched, of: [film])
            try await settled("unwatched on \(home.name)")
            #expect(try await deeds(home)[films[4]] == nil)
            #expect(try await keeper.round().isEmpty)
        }

        try await keeper.pass(on: .rated(8), of: [try #require(here[films[5]])])
        if other.kind != .emby { #expect(try await houses.household(other).titles.first { $0.id == there[films[5]] }?.stars == 8) }

        let clock = ContinuousClock()
        var changed: Set<String> = []
        let quiet = try await clock.measure { changed = try await keeper.round() }
        #expect(changed.isEmpty)
        print("STEP \(pair.rawValue): a look with nothing new took \(quiet)")
        for home in [one, other] { try await houses.forget(home) }
    }
}
