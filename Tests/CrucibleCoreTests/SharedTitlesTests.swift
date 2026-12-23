import Foundation
import Testing
@testable import CrucibleCore

@MainActor
@Suite
struct SharedTitlesTests {
    private let server = DetailStubServer()

    private func titles(facts: SharedSite.Facts? = nil, trakt: Bool = false, elsewhere: Int? = nil, posts: Bool = true) -> SharedTitles {
        let site = SharedSite { request in
            if request.httpMethod == "POST" {
                return posts ? (Data(#"{"url":"https://crucible.midgarcorp.cc/list/abcd1234"}"#.utf8), 200) : (Data(), 500)
            }
            return try facts.map { (try JSONEncoder().encode($0), 200) } ?? (Data(), 404)
        }
        return SharedTitles(site: site, isTraktConnected: { trakt }, elsewhere: { _, _ in elsewhere })
    }

    private func json(_ key: String, _ type: String, _ title: String, tmdb: Int? = nil, _ more: [String: Any] = [:]) -> [String: Any] {
        var fields: [String: Any] = ["ratingKey": key, "type": type, "title": title]
        if let tmdb { fields["Guid"] = [["id": "imdb://tt1"], ["id": "tmdb://\(tmdb)"]] }
        return fields.merging(more) { _, new in new }
    }

    private func reply(_ path: String, _ items: [[String: Any]]) {
        server.reply(path: path, body: ["MediaContainer": ["size": items.count, "Metadata": items]])
    }

    private func searchFinds(_ items: [[String: Any]]) {
        server.reply(path: "/hubs/search", body: ["MediaContainer": ["Hub": [["type": "movie", "Metadata": items]]]])
    }

    private func haveBreakingBad() {
        reply("/library/metadata/20", [json("20", "show", "Breaking Bad", tmdb: 1396)])
        reply("/library/metadata/25", [json("25", "season", "Season 5", ["index": 5, "parentRatingKey": "20"])])
        reply("/library/metadata/30", [json("30", "episode", "Ozymandias", tmdb: 62161, ["index": 14, "parentIndex": 5, "grandparentRatingKey": "20", "parentRatingKey": "25"])])
        reply("/library/metadata/20/children", [json("21", "season", "Season 1", ["index": 1]), json("25", "season", "Season 5", ["index": 5, "parentRatingKey": "20"])])
        reply("/library/metadata/25/children", [json("29", "episode", "To'hajiilee", ["index": 13]), json("30", "episode", "Ozymandias", ["index": 14])])
    }

    // MARK: - Making links

    @Test func aTitleGoesByItsOwnMatch() async throws {
        reply("/library/metadata/1", [json("1", "movie", "Dune: Part Two", tmdb: 693134)])
        let link = try await titles().link(for: WatchCardOrigin(initial: .movie, movieKey: "1"), api: server.client)
        #expect(link.url.path == "/movie/693134-dune-part-two")
    }

    @Test func anEpisodeAndASeasonGoByTheirShow() async throws {
        haveBreakingBad()
        let origin = WatchCardOrigin(initial: .episode, episodeKey: "30", seasonKey: "25", showKey: "20")
        let titles = titles()
        #expect(try await titles.link(for: origin, api: server.client).url.path == "/show/1396-breaking-bad/season/5/episode/14")
        #expect(try await titles.link(for: origin, scope: .season, api: server.client).url.path == "/show/1396-breaking-bad/season/5")
        #expect(try await titles.link(for: origin, scope: .show, api: server.client).url.path == "/show/1396-breaking-bad")
        #expect(try await titles.link(for: WatchCardOrigin(initial: .season, seasonKey: "25"), api: server.client).url.path == "/show/1396-breaking-bad/season/5")
        #expect(try await titles.link(for: WatchCardOrigin(initial: .season, seasonIndex: 5, showKey: "20"), api: server.client).url.path == "/show/1396-breaking-bad/season/5")
    }

    @Test func aShareCardsLinkIsAboutWhatTheCardIsAbout() async throws {
        haveBreakingBad()
        let titles = titles()
        let movie = WatchCardSubject(scope: .movie, item: DetailFixtures.item(json("1", "movie", "Dune: Part Two", tmdb: 693134)))
        #expect(try await titles.link(for: movie, api: server.client).url.path == "/movie/693134-dune-part-two")
        let season = DetailFixtures.item(json("25", "season", "Season 5", ["index": 5, "parentRatingKey": "20"]))
        let withShow = WatchCardSubject(scope: .season, item: season, show: DetailFixtures.item(json("20", "show", "Breaking Bad", tmdb: 1396)), episodes: [])
        #expect(try await titles.link(for: withShow, api: server.client).url.path == "/show/1396-breaking-bad/season/5")
        let episode = DetailFixtures.item(json("30", "episode", "Ozymandias", tmdb: 62161, ["index": 14, "parentIndex": 5, "grandparentRatingKey": "20"]))
        #expect(try await titles.link(for: WatchCardSubject(scope: .episode, item: episode), api: server.client).url.path == "/show/1396-breaking-bad/season/5/episode/14")
    }

    @Test func aTitleWithoutANumberIsLookedUpElsewhereOrRefused() async throws {
        reply("/library/metadata/1", [json("1", "movie", "Home Video")])
        let origin = WatchCardOrigin(initial: .movie, movieKey: "1")
        #expect(try await titles(elsewhere: 77).link(for: origin, api: server.client).tmdb == 77)
        await #expect(throws: SharingError.unidentified) { try await titles().link(for: origin, api: server.client) }
    }

    @Test func aServerThatDoesNotAnswerIsNotAnUnknownTitle() async {
        server.failTransport(path: "/library/metadata/1")
        do {
            _ = try await titles().link(for: WatchCardOrigin(initial: .movie, movieKey: "1"), api: server.client)
            Issue.record("expected the server's error")
        } catch {
            #expect(!(error is SharingError))
        }
    }

    @Test func aListKeepsItsOrderAndCountsAShowOnce() async throws {
        haveBreakingBad()
        reply("/library/metadata/1", [json("1", "movie", "Dune: Part Two", tmdb: 693134, ["year": 2024])])
        let items = [
            DetailFixtures.item(["ratingKey": "30", "type": "episode", "grandparentRatingKey": "20"]),
            DetailFixtures.item(["ratingKey": "1", "type": "movie", "title": "Dune: Part Two"]),
            DetailFixtures.item(["ratingKey": "29", "type": "episode", "grandparentRatingKey": "20"]),
            DetailFixtures.item(["ratingKey": "404", "type": "movie", "title": "Gone"]),
            DetailFixtures.item(["ratingKey": "9", "type": "track", "title": "A Song"]),
        ]
        let list = try await titles().list(kind: .playlist, name: "Mixed", items: items, api: server.client)
        #expect(list.entries.map(\.tmdb) == [1396, 693134])
        #expect(list.entries.map(\.year) == [nil, 2024])
        #expect(try await titles().link(kind: .playlist, name: "Mixed", items: items, api: server.client).path == "/list/abcd1234")
        #expect(try await titles(posts: false).link(kind: .playlist, name: "Mixed", items: items, api: server.client).path == "/list/\(list.code)")
        await #expect(throws: SharingError.emptyList) { try await titles().list(kind: .playlist, name: "None", items: Array(items.suffix(2)), api: server.client) }
    }

    // MARK: - Opening links

    private let ozymandias = SharedTitleLink(kind: .show, tmdb: 1396, title: "Breaking Bad", season: 5, episode: 14)

    @Test func aLinkOpensTheServersOwnCopy() async throws {
        haveBreakingBad()
        searchFinds([json("19", "movie", "Breaking Bad", tmdb: 9), json("18", "show", "Breaking Bad", tmdb: 8), json("20", "show", "Breaking Bad", tmdb: 1396)])
        let titles = titles()
        #expect(try await titles.destination(of: ozymandias, api: server.client).key == "30")
        #expect(try await titles.destination(of: SharedTitleLink(kind: .show, tmdb: 1396, title: "Breaking Bad", season: 5), api: server.client).key == "25")
        #expect(try await titles.destination(of: SharedTitleLink(kind: .show, tmdb: 1396, title: "Breaking Bad"), api: server.client).key == "20")
    }

    @Test func numberingTheServerLacksFallsBackToWhatHoldsIt() async throws {
        haveBreakingBad()
        searchFinds([json("20", "show", "Breaking Bad", tmdb: 1396)])
        #expect(try await titles().destination(of: SharedTitleLink(kind: .show, tmdb: 1396, title: "Breaking Bad", season: 5, episode: 40), api: server.client).key == "25")
        #expect(try await titles().destination(of: SharedTitleLink(kind: .show, tmdb: 1396, title: "Breaking Bad", season: 9, episode: 1), api: server.client).key == "20")
    }

    @Test func theSameNameIsEnoughOnlyWithoutIds() async throws {
        let dune = SharedTitleLink(kind: .movie, tmdb: 693134, title: "Dune: Part Two")
        let facts = SharedSite.Facts(title: "Dune: Part Two", year: 2024)
        searchFinds([json("1", "movie", "Dune – Part Two", ["year": 2024])])
        #expect(try await titles(facts: facts).destination(of: dune, api: server.client).key == "1")
        searchFinds([json("1", "movie", "Dune – Part Two", tmdb: 5, ["year": 2024])])
        #expect(try await titles(facts: facts).destination(of: dune, api: server.client).key == nil)
        searchFinds([json("1", "movie", "Dune – Part Two", ["year": 1984])])
        #expect(try await titles(facts: facts).destination(of: dune, api: server.client).key == nil)
    }

    @Test func aTitleTheServerLacksOpensInDiscoverOnlyWithTrakt() async throws {
        searchFinds([])
        let facts = SharedSite.Facts(title: "Breaking Bad", year: 2008, trakt: 1388, slug: "breaking-bad")
        guard case .discovery(let item) = try await titles(facts: facts, trakt: true).destination(of: ozymandias, api: server.client) else { return #expect(Bool(false)) }
        #expect(item.ids.trakt == 1388 && item.title == "Breaking Bad" && item.kind == .show)
        guard case .absent(let absent) = try await titles(facts: facts).destination(of: ozymandias, api: server.client) else { return #expect(Bool(false)) }
        #expect(absent.ids.tmdb == 1396)
        guard case .absent(let unnamed) = try await titles(trakt: true).destination(of: ozymandias, api: server.client) else { return #expect(Bool(false)) }
        #expect(unnamed.title == "Breaking Bad")
    }

    @Test func aServerThatDoesNotAnswerDoesNotLackTheTitle() async {
        server.failTransport(path: "/hubs/search")
        await #expect(throws: (any Error).self) { try await titles().destination(of: ozymandias, api: server.client) }
    }

    @Test func aListComesFromItsLinkOrFromTheSite() async {
        let list = SharedList(kind: .picks, name: "Picks", entries: [.init(kind: .movie, tmdb: 1, title: "One", year: 2000)])!
        let code = list.code
        let kept = SharedTitles(site: SharedSite { _ in (Data(#"{"code":"\#(code)"}"#.utf8), 200) }, isTraktConnected: { false }, elsewhere: { _, _ in nil })
        #expect(await kept.list(at: "abcd1234") == list)
        #expect(await titles().list(at: code) == list)
        #expect(await titles().list(at: "abcd1234") == nil)
        #expect(list.entries[0].discovery.posterURL?.absoluteString == "https://crucible.midgarcorp.cc/poster/movie/1.webp")
    }
}

private extension SharedDestination {
    var key: String? {
        if case .server(let item) = self { return item.ratingKey }
        return nil
    }
}
