@testable import CrucibleCore
import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A move between real servers that have the same films, in a circle: from a new account on a Jellyfin server to a new one on an Emby
/// server, to a Plex server nobody has claimed, and back to another new account on the first:
///
///     CRUCIBLE_MOVE_JELLYFIN=http://127.0.0.1:8096 CRUCIBLE_MOVE_JELLYFIN_TOKEN=<file with an owner's token> \
///     CRUCIBLE_MOVE_EMBY=http://127.0.0.1:8097 CRUCIBLE_MOVE_EMBY_TOKEN=<file> CRUCIBLE_MOVE_PLEX=http://127.0.0.1:8098 \
///     swift test --filter MoveHouseLive
///
/// What was done on the Plex server before is forgotten there.
///
/// A whole library of one's own goes from `CRUCIBLE_GATE_OLD` (a Plex server, its token in `CRUCIBLE_GATE_OLD_TOKEN`) to the fresh
/// servers `CRUCIBLE_MOVE_JELLYFIN` and then `CRUCIBLE_MOVE_PLEX` that hold the same files. Only counts and times are told.
@Suite("Move house live", .enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_MOVE_PLEX"] != nil), .serialized)
@MainActor
struct MoveHouseLiveTests {
    private let houses = LiveHouses()
    private var api: APIClient { houses.api }

    private func lists(_ house: Household) -> [String: [String]] {
        let names = houses.names(house)
        return Dictionary(uniqueKeysWithValues: house.lists.filter { $0.name.hasPrefix("Move test") }.map { list in
            let titles = list.titles.compactMap { names[$0] }
            return ("\(list.kind) \(list.name)", list.kind == .playlist ? titles : titles.sorted())
        })
    }

    /// The titles in Continue Watching, by name, the last watched first.
    private func deck(_ home: Home) async throws -> [String] {
        try await api.requestContainer(.onDeck, of: home.seat).Metadata?.map { CommonTitle.plain($0.grandparentTitle ?? $0.title) } ?? []
    }

    @Test func whatAViewerDidGoesRoundThreeKindsOfServerAndComesBackTheSame() async throws {
        let plex = try #require(ProcessInfo.processInfo.environment["CRUCIBLE_MOVE_PLEX"].flatMap(URL.init(string:)))
        let greeting = try #require(await ServerGreeting.from(plex))
        let accounts = [
            try await LiveHouses.account("Move One", on: "JELLYFIN", in: 2), try await LiveHouses.account("Move Two", on: "EMBY", in: 3),
            try await LiveHouses.account("Move Four", on: "JELLYFIN", in: 5),
        ]
        let third = ServerMember(seat: .init(rawValue: 4), kind: greeting.kind, id: greeting.id, name: "Plex 4", addresses: [plex])
        let members = [accounts[0].member, accounts[1].member, third, accounts[2].member]
        ServerFleet.install(ServerFleet(zip(members, [accounts[0].token, accounts[1].token, "none", accounts[2].token]).map(houses.post), books: [:]))
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: members.map { ($0.id, true) }), forKey: "serverOwnership.v1")
        let homes = members.map(Home.init)
        for home in homes { try await houses.forget(home) }
        defer { ServerFleet.install(nil) }

        try await live(in: homes[0])
        let old = try await houses.household(homes[0])
        #expect(houses.deeds(old, withDates: true).count == 12, "\(houses.deeds(old, withDates: true))")
        #expect(lists(old).count == 3)

        for (from, to) in zip(homes, homes.dropFirst()) {
            let move = HouseMove(old: from, new: to, api: api)
            let plan = try await move.survey { #expect((0...1).contains($0)) }
            #expect(plan.missing.isEmpty, "\(from.name) to \(to.name): \(plan.missing.map { "\($0.name) \($0.reason)" })")
            let refused = try await move.carry(out: plan) { #expect((0...1).contains($0)) }
            #expect(refused == 0)
            let (then, now) = (try await houses.household(from), try await houses.household(to))
            let isDated = from.kind != .plex && to.kind != .plex
            let (before, after) = (houses.deeds(then, withDates: isDated), houses.deeds(now, withDates: isDated))
            for (title, deed) in before { #expect(after[title] == deed, "\(title) from \(from.name) to \(to.name)") }
            #expect(after.count == before.count)
            #expect(lists(now) == lists(then))
            let (deckThen, deckNow) = (try await deck(from), try await deck(to))
            #expect(deckNow == deckThen, "Continue Watching on \(to.name)")
            let again = try await move.survey { _ in }
            #expect(again.isEmpty, "a second move from \(from.name) to \(to.name) has nothing to do")
        }
        #expect(houses.deeds(try await houses.household(homes[3]), withDates: false) == houses.deeds(old, withDates: false))

        for home in homes { try await houses.forget(home) }
    }

    @Test(.enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_GATE_OLD"] != nil))
    func aWholeLibraryGoesToAFreshServerAndOnToAnother() async throws {
        let environment = ProcessInfo.processInfo.environment
        let (old, plex) = (try #require(environment["CRUCIBLE_GATE_OLD"].flatMap(URL.init(string:))), try #require(environment["CRUCIBLE_MOVE_PLEX"].flatMap(URL.init(string:))))
        let between = try await LiveHouses.account(environment["CRUCIBLE_GATE_USER"] ?? "Gate", on: "JELLYFIN", in: 3)
        let members = [
            ServerMember(seat: .init(rawValue: 2), kind: .plex, id: try #require(await ServerGreeting.from(old)).id, name: "old", addresses: [old]),
            between.member,
            ServerMember(seat: .init(rawValue: 4), kind: .plex, id: try #require(await ServerGreeting.from(plex)).id, name: "last", addresses: [plex]),
        ]
        ServerFleet.install(ServerFleet(zip(members, [try #require(environment["CRUCIBLE_GATE_OLD_TOKEN"]), between.token, "none"]).map(houses.post), books: [:]))
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: members.map { ($0.id, true) }), forKey: "serverOwnership.v1")
        defer { ServerFleet.install(nil) }
        let homes = members.map(Home.init)
        for (from, to) in zip(homes, homes.dropFirst()) {
            let move = HouseMove(old: from, new: to, api: api)
            let clock = ContinuousClock()
            let began = Int(Date().timeIntervalSince1970)
            var plan: MovePlan?
            let reading = try await clock.measure { plan = try await move.survey { _ in } }
            let told = try #require(plan)
            var refused = 0
            let telling = try await clock.measure { refused = try await move.carry(out: told) { _ in } }
            print("GATE \(from.name) to \(to.name): read in \(reading), told in \(telling), \(told.changes.count) titles and \(told.lists.count) lists, \(refused) refused, \(told.guesses.count) by name")
            print("GATE missing \(Dictionary(grouping: told.missing) { "\($0.reason)" }.mapValues(\.count))")
            let again = try await move.survey { _ in }
            print("GATE again \(again.changes.count) titles and \(again.lists.count) lists")
            #expect(refused == 0)
            #expect(again.lists.isEmpty && again.changes.allSatisfy { ($0.at ?? 0) > began }, "only what somebody is watching meanwhile is new")
        }
    }

    /// Twelve titles somebody watched, began, or gave stars, two playlists and a collection.
    private func live(in home: Home) async throws {
        let house = try await houses.household(home)
        let libraries = Dictionary(grouping: house.titles.filter { $0.kind == .film && !$0.name.contains("Moth") }, by: \.section)
        let films = try #require(libraries.values.max { $0.count < $1.count })
        let episodes = house.titles.filter { $0.kind == .episode && $0.season == 1 }
        let show = try #require(house.titles.first { $0.kind == .show })
        for (place, film) in films.prefix(5).enumerated() {
            try await api.requestOnce(.settle(ratingKey: film.id, views: place + 1, viewedAt: 1_500_000_000 + place * 86_400, place: nil, rating: place == 1 ? 9 : nil))
        }
        for (place, film) in films.dropFirst(5).prefix(3).enumerated() {
            try await api.requestOnce(.settle(ratingKey: film.id, views: place == 2 ? 1 : nil, viewedAt: 1_700_000_000 + [2, 0, 1][place] * 3600, place: 120_000 + place * 1000, rating: nil))
        }
        for (place, episode) in episodes.prefix(3).enumerated() {
            try await api.requestOnce(.settle(ratingKey: episode.id, views: 1, viewedAt: 1_600_000_000 + place * 60, place: nil, rating: nil))
        }
        try await api.requestOnce(.settle(ratingKey: show.id, views: nil, viewedAt: nil, place: nil, rating: 8))
        _ = try await PlaylistService.create(title: "Move test evening", adding: [films[9], films[2], films[4]].map(\.id), api: api)
        _ = try await PlaylistService.create(title: "Move test long", adding: Array((films + episodes).prefix(130)).reversed().map(\.id), api: api)
        _ = try await CollectionService.create(title: "Move test coast", adding: [films[1], films[7]].map(\.id), sectionId: films[1].section, type: 1, api: api)
    }
}
