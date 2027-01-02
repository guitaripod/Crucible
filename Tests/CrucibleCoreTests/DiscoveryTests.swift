import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CrucibleCore

struct DiscoveryEndpointTests {
    private func request(_ route: DiscoveryRoute) throws -> URLRequest {
        try TraktEndpoint.discovery(route).urlRequest(token: "token", clientID: "client")
    }

    private func query(_ request: URLRequest) -> [String: String] {
        let components = request.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }
        return Dictionary((components?.queryItems ?? []).map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { first, _ in first })
    }

    @Test func everyChartAsksForItsKindAndExtendedArtwork() throws {
        let trending = try request(.chart(.trending, kind: .movie, page: 2, limit: 30))
        #expect(trending.url?.path == "/movies/trending")
        #expect(query(trending)["page"] == "2")
        #expect(query(trending)["limit"] == "30")
        #expect(query(trending)["extended"] == "full,images")

        #expect(try request(.chart(.popular, kind: .show, page: 1, limit: 24)).url?.path == "/shows/popular")
        #expect(try request(.chart(.boxOffice, kind: .movie, page: 1, limit: 24)).url?.path == "/movies/boxoffice")
        #expect(try request(.chart(.streaming, kind: .show, page: 1, limit: 24)).url?.path == "/shows/streaming/weekly")
        #expect(try request(.chart(.watched, kind: .movie, page: 1, limit: 24)).url?.path == "/movies/watched/monthly")
        #expect(try request(.chart(.played, kind: .show, page: 1, limit: 24)).url?.path == "/shows/played/weekly")
        #expect(try request(.chart(.collected, kind: .movie, page: 1, limit: 24)).url?.path == "/movies/collected/weekly")
        #expect(try request(.chart(.favorited, kind: .show, page: 1, limit: 24)).url?.path == "/shows/favorited/weekly")
    }

    @Test func thePersonalShelvesCarryTheViewerToken() throws {
        let endpoint = TraktEndpoint.discovery(.recommendations(.movie, limit: 20))
        #expect(endpoint.requiresToken)
        #expect(!endpoint.isWrite)
        #expect(try request(.recommendations(.show, limit: 20)).url?.path == "/recommendations/shows")

        let watchlist = TraktEndpoint.discovery(.watchlist(.movie, page: 1, limit: 100))
        #expect(watchlist.requiresToken)
        #expect(try request(.watchlist(.show, page: 1, limit: 100)).url?.path == "/sync/watchlist/shows/rank/asc")
    }

    @Test func searchCarriesEveryFilterTraktTakes() throws {
        let filters = DiscoveryFilters(
            genres: ["drama", "science-fiction"], decade: .tens, minimumRating: 70, runtime: .standard,
            language: "en", country: "us", network: "hbo"
        )
        let request = try request(.search(query: "glass", kinds: [.movie, .show], filters: filters, page: 1, limit: 24))
        #expect(request.url?.path == "/search/movie,show")
        let items = query(request)
        #expect(items["query"] == "glass")
        #expect(items["genres"] == "drama,science-fiction")
        #expect(items["years"] == "2010-2019")
        #expect(items["ratings"] == "70-100")
        #expect(items["runtime"] == "90-120")
        #expect(items["languages"] == "en")
        #expect(items["countries"] == "us")
        #expect(items["networks"] == "hbo")
        #expect(items["extended"] == "full,images")
    }

    @Test func watchlistWritesNameTheKindAndHeading() throws {
        let ids = TraktIDs(trakt: 42, slug: "glass")
        let add = TraktEndpoint.discovery(.addToWatchlist(.movie, ids: [ids]))
        let request = try add.urlRequest(token: "token", clientID: "client")
        #expect(request.url?.path == "/sync/watchlist")
        #expect(request.httpMethod == "POST")
        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        #expect((json["movies"] as? [[String: Any]])?.count == 1)
        #expect(json["shows"] == nil)

        let remove = TraktEndpoint.discovery(.removeFromWatchlist(.show, ids: [ids]))
        let removeRequest = try remove.urlRequest(token: nil, clientID: "client")
        #expect(removeRequest.url?.path == "/sync/watchlist/remove")
        #expect(removeRequest.httpMethod == "POST")
    }

    @Test func notInterestedIsADeleteOnTheRecommendation() throws {
        let endpoint = TraktEndpoint.discovery(.notInterested(.show, id: "42"))
        #expect(endpoint.requiresToken)
        #expect(endpoint.isWrite)
        let request = try endpoint.urlRequest(token: "token", clientID: "client")
        #expect(request.httpMethod == "DELETE")
        #expect(request.url?.path == "/recommendations/shows/42")
    }

    @Test func aTitlePartsAndPeopleArePublicReads() throws {
        #expect(try request(.title(.movie, id: "42")).url?.path == "/movies/42")
        #expect(try request(.people(.show, id: "42")).url?.path == "/shows/42/people")
        #expect(try request(.videos(.movie, id: "42")).url?.path == "/movies/42/videos")
        #expect(try request(.translations(.movie, id: "42", language: "fi")).url?.path == "/movies/42/translations/fi")
        #expect(try request(.studios(.show, id: "42")).url?.path == "/shows/42/studios")
        #expect(try request(.aliases(.movie, id: "42")).url?.path == "/movies/42/aliases")
        #expect(try request(.watchNow(.show, id: "42", country: "FI")).url?.path == "/shows/42/watchnow/fi")
        #expect(!TraktEndpoint.discovery(.title(.movie, id: "42")).requiresToken)
    }

    @Test func aTmdbLookupSendsItsType() throws {
        let request = try request(.tmdb(id: 900, kind: .show))
        #expect(request.url?.path == "/search/tmdb/900")
        #expect(query(request)["type"] == "show")
    }

    @Test func aRelatedCallNamesTheKindTheLimitAndTheArtwork() throws {
        let movie = try request(.related(.movie, id: "42", limit: 24))
        #expect(movie.url?.path == "/movies/42/related")
        #expect(query(movie)["limit"] == "24")
        #expect(query(movie)["extended"] == "full,images")
        #expect(!TraktEndpoint.discovery(.related(.movie, id: "42", limit: 24)).requiresToken)
        #expect(try request(.related(.show, id: "glass-orchard", limit: 8)).url?.path == "/shows/glass-orchard/related")
    }
}

struct DiscoveryModelTests {
    private func decode<T: Decodable>(_ type: T.Type, _ json: String) throws -> T {
        try JSONDecoder().decode(T.self, from: Data(json.utf8))
    }

    @Test func aTrendingWrapperReadsTheArtworkAndTheScore() throws {
        let entries = try decode([DiscoveryEntry].self, """
        [{"watchers": 120, "movie": {
          "title": "Copper Sky", "year": 2019, "ids": {"trakt": 42, "slug": "copper-sky", "tmdb": 900},
          "runtime": 121, "certification": "PG-13", "country": "us", "language": "en",
          "genres": ["western", "adventure"], "rating": 7.2, "votes": 10300, "comment_count": 141,
          "tagline": "A map, a mule and a very bad idea.", "overview": "A retired marshal.",
          "released": "2019-01-21", "trailer": "aqz-KE-bpKQ",
          "images": {"poster": {"full": "walter.trakt.tv/poster.jpg"}, "fanart": {"full": "walter.trakt.tv/fanart.jpg"}}
        }}]
        """)
        let entry = try #require(entries.first)
        #expect(entry.item.kind == .movie)
        #expect(entry.item.title == "Copper Sky")
        #expect(entry.item.ids.trakt == 42)
        #expect(entry.watchers == 120)
        #expect(entry.item.posterURL?.absoluteString == "https://walter.trakt.tv/poster.jpg")
        #expect(entry.item.backdropURL?.absoluteString == "https://walter.trakt.tv/fanart.jpg")
        #expect(entry.item.displayGenres == ["Western", "Adventure"])
        #expect(entry.item.metaLine == "2019 · 2 h 1 m · Western")
        #expect(entry.item.pathID == "42")
    }

    @Test func aFlatSearchHitAndAShowAreReadFromTheirOwnShape() throws {
        let hit = try decode(DiscoveryEntry.self, """
        {"type": "show", "score": 1000, "show": {
          "title": "Glass Orchard", "year": 2023, "ids": {"trakt": 7, "slug": "glass-orchard"},
          "first_aired": "2023-03-14T20:00:00.000Z", "airs": {"day": "Tuesday", "time": "20:00"},
          "network": "Lumen", "status": "returning series", "rating": 8.6, "votes": 400
        }}
        """)
        #expect(hit.item.kind == .show)
        #expect(hit.item.network == "Lumen")
        #expect(hit.item.airsDay == "Tuesday")
        #expect(hit.item.firstAired != nil)

        let flat = try decode(DiscoveryEntry.self, """
        {"title": "Nebula", "year": 2024, "ids": {"trakt": 9}, "first_aired": "2024-01-01T00:00:00.000Z"}
        """)
        #expect(flat.item.kind == .show)
        #expect(flat.item.title == "Nebula")
    }


    @Test func aPersonsCreditsAreReadFromTraktsCastAndCrewObject() throws {
        let credits = try decode(DiscoveryCredits.self, """
        {"cast": [{"character": "Odysseus", "characters": ["Odysseus"], "movie": {"title": "Wine Dark Sea", "year": 2026, "ids": {"trakt": 1}}},
                  {"character": "", "characters": [], "movie": {"title": "Copper Sky", "year": 2019, "ids": {"trakt": 2}}}],
         "crew": {"production": [{"jobs": ["Producer"], "movie": {"title": "Copper Sky", "year": 2019, "ids": {"trakt": 2}}}],
                  "art": [{"jobs": ["Set Dresser"], "movie": {"title": "Paper Moon Lane", "year": 2001, "ids": {"trakt": 5}}}],
                  "directing": [{"jobs": ["Director"], "movie": {"title": "Low Tide", "year": 2015, "ids": {"trakt": 3}}}]}}
        """)
        #expect(credits.entries.map(\.item.title) == ["Wine Dark Sea", "Copper Sky", "Low Tide", "Paper Moon Lane"])
        let rated = try decode(DiscoveryCredits.self, """
        {"cast": [{"movie": {"title": "Announced", "ids": {"trakt": 1}}},
                  {"movie": {"title": "Cult Hit", "votes": 900, "ids": {"trakt": 2}}},
                  {"movie": {"title": "Blockbuster", "votes": 52000, "ids": {"trakt": 3}}}],
         "crew": {"directing": [{"movie": {"title": "Debut", "votes": 900, "ids": {"trakt": 4}}}]}}
        """)
        #expect(rated.entries.map(\.item.title) == ["Blockbuster", "Cult Hit", "Debut", "Announced"])
        let empty = try decode(DiscoveryCredits.self, "{}")
        #expect(empty.entries.isEmpty)
        let listed = try decode(DiscoveryCredits.self, """
        [{"title": "One", "year": 2020, "ids": {"trakt": 1}},
         {"title": "Two", "year": 2021, "ids": {"trakt": 2}}]
        """)
        #expect(listed.entries.map(\.item.title) == ["One", "Two"])
    }

    @Test func realTraktImageArraysAreReadWithoutAScheme() throws {
        let entry = try decode(DiscoveryEntry.self, """
        {"watchers": 9, "movie": {"title": "Clayface", "ids": {"trakt": 1146041},
          "images": {"poster": ["media.trakt.tv/movies/1146041/medium/poster.webp"],
                     "fanart": ["media.trakt.tv/movies/1146041/medium/fanart.webp"],
                     "logo": []}}}
        """)
        #expect(entry.item.posterURL?.absoluteString == "https://media.trakt.tv/movies/1146041/medium/poster.webp")
        #expect(entry.item.backdropURL?.absoluteString == "https://media.trakt.tv/movies/1146041/medium/fanart.webp")
        #expect(entry.item.logoURL == nil)
    }

    @Test func aStreamingRowKeepsItsRankAndMovement() throws {
        let entry = try decode(DiscoveryEntry.self, """
        {"rank": 3, "delta": -2, "movie": {"title": "Nebula", "ids": {"trakt": 5}}}
        """)
        #expect(entry.rank == 3)
        #expect(entry.delta == -2)
    }

    @Test func aTmdbOnlyTitleAsksTraktForItsTmdbId() {
        let item = DiscoveryItem(kind: .movie, ids: TraktIDs(tmdb: 900), title: "Nebula")
        #expect(item.pathID == "tmdb:900")
    }
}

struct DiscoveryFiltersTests {
    private let item = DiscoveryItem(
        kind: .movie, ids: TraktIDs(trakt: 1), title: "Glass Orchard", year: 2013, runtime: 100,
        country: "us", language: "en", genres: ["drama", "science-fiction"], rating: 7.8
    )

    @Test func aTitlePassesEveryFilterAtOnce() {
        let filters = DiscoveryFilters(genres: ["science-fiction"], decade: .tens, minimumRating: 70, runtime: .standard, language: "en", country: "us")
        #expect(filters.matches(item))
        #expect(!filters.matches(DiscoveryItem(kind: .movie, ids: TraktIDs(trakt: 2), title: "Nebula", year: 1994, runtime: 100, genres: ["drama"], rating: 7.8)))
    }

    @Test func aGenreFilterTakesAnyOfItsGenres() {
        #expect(DiscoveryFilters(genres: ["comedy", "drama"]).matches(item))
        #expect(!DiscoveryFilters(genres: ["horror"]).matches(item))
    }

    @Test func theDecadeBoundsAndTheTraktSearchValueAgree() {
        #expect(DiscoveryDecade.twenties.years == 2020...2029)
        #expect(DiscoveryDecade.older.years == 1900...1989)
        #expect(DiscoveryDecade.tens.searchValue == "2010-2019")
        #expect(DiscoveryRuntimeFilter.standard.range == 90...120)
        #expect(DiscoveryRuntimeFilter.standard.searchValue == "90-120")
    }

    @Test func anOpenFilterLeavesEverythingAlone() {
        let open = DiscoveryFilters()
        #expect(!open.isActive)
        #expect(open.matches(item))
        #expect(open.searchQueryItems().isEmpty)
    }
}

struct DiscoveryCopyTests {
    @Test func aNotRequestedTitleWearsNoBadge() {
        #expect(DiscoveryCopy.badge(.notAvailable) == nil)
        #expect(DiscoveryCopy.badge(.unknown) == nil)
        #expect(DiscoveryCopy.badge(.inSeerr(.notRequested)) == nil)
        #expect(DiscoveryCopy.badge(.onServer(ratingKey: "1")) == DiscoveryCopy.inCrucible)
    }

    @Test func aScoreIsWrittenTheWayTraktWritesIt() {
        #expect(DiscoveryCopy.rating(8.4) == "84%")
        #expect(DiscoveryCopy.rating(nil) == nil)
        #expect(DiscoveryCopy.rating(0) == nil)
    }
}

struct DiscoveryFeedShapeTests {
    private func entries(_ prefix: String, _ count: Int) -> [DiscoveryEntry] {
        (1...count).map { DiscoveryEntry(item: DiscoveryItem(kind: .movie, ids: TraktIDs(trakt: $0), title: "\(prefix) \($0)")) }
    }

    @Test func aShowsMetaLineNamesItsNetworkNotAnEpisodesLength() {
        let show = DiscoveryItem(kind: .show, title: "Stone & Sky", year: 2019, runtime: 54, network: "Meridian", genres: ["history"])
        #expect(show.metaLine == "2019 · Meridian · History")
        let unnamed = DiscoveryItem(kind: .show, title: "Static", year: 2022, runtime: 44, network: "  ", genres: ["drama"])
        #expect(unnamed.metaLine == "2022 · Drama")
        let movie = DiscoveryItem(kind: .movie, title: "Copper Sky", year: 2019, runtime: 121, network: "Ignored", genres: ["western"])
        #expect(movie.metaLine == "2019 · 2 h 1 m · Western")
    }

    @Test func notInterestedTakesTheTitleOffForYouAndLeavesTheChartsAlone() {
        let picks = entries("Pick", 5)
        let dismissed = picks[2].item
        let chart = [DiscoveryEntry(item: dismissed)] + entries("Chart", 4)
        let feed = DiscoveryFeed(kind: .movie, shelves: [
            DiscoveryShelf(kind: .chart(.trending), title: "Trending", subtitle: nil, entries: chart),
            DiscoveryShelf(kind: .recommendations, title: "For You", subtitle: nil, entries: picks),
        ])
        let trimmed = feed.dismissing(dismissed)
        #expect(trimmed.generatedAt == feed.generatedAt)
        #expect(trimmed.shelves.map(\.id) == ["trending", "recommendations"])
        #expect(trimmed.shelves[0].entries.map(\.id) == chart.map(\.id))
        #expect(trimmed.shelves[1].entries.map(\.item.id) == picks.map(\.item.id).filter { $0 != dismissed.id })
    }

    @Test func aForYouShelfTooShortToFillARailLeavesTheFeed() {
        let picks = entries("Pick", DiscoveryStore.shelfMinimum)
        let feed = DiscoveryFeed(kind: .movie, shelves: [
            DiscoveryShelf(kind: .recommendations, title: "For You", subtitle: nil, entries: picks),
            DiscoveryShelf(kind: .chart(.popular), title: "Popular", subtitle: nil, entries: entries("Chart", 6)),
        ])
        #expect(feed.dismissing(picks[0].item).shelves.map(\.id) == ["popular"])
    }
}
