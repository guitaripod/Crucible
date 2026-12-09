import CrucibleCore
import Foundation

extension DemoLibrary {
    /// One page of a Trakt list, with the page and item counts Trakt reports in its headers.
    static func discoveryPage(_ items: [DemoJSON], request: DemoRequest, defaultLimit: Int = 10) -> DemoResponse {
        let page = max(request.int("page") ?? 1, 1)
        let limit = min(max(request.int("limit") ?? defaultLimit, 1), 100)
        let start = (page - 1) * limit
        let slice = start < items.count ? Array(items[start..<min(start + limit, items.count)]) : []
        var response = DemoResponse.json(slice)
        let pageCount = items.isEmpty ? 0 : Int((Double(items.count) / Double(limit)).rounded(.up))
        response.headers["X-Pagination-Page-Count"] = String(pageCount)
        response.headers["X-Pagination-Item-Count"] = String(items.count)
        return response
    }

    static func discoveryDelta(_ index: Int) -> Int {
        [2, -1, 0, 3, -2, 1, 0, -3, 4, -1][index % 10]
    }

    static func discoveryNotFound() -> DemoResponse {
        .json(["error": "not found"] as DemoJSON, status: 404)
    }

    func discoveryChartResponse(
        _ chart: DiscoveryChart,
        kind: DiscoveryKind,
        baseURL: String,
        request: DemoRequest
    ) -> DemoResponse {
        let entries = DemoDiscoveryCatalogue.chart(chart, kind: kind).enumerated().map { index, title in
            title.chartEntry(chart, baseURL: baseURL, rank: index + 1, delta: Self.discoveryDelta(index))
        }
        return Self.discoveryPage(entries, request: request)
    }

    func discoveryRecommendationResponse(kind: DiscoveryKind, baseURL: String, request: DemoRequest) -> DemoResponse {
        let limit = min(max(request.int("limit") ?? 24, 1), 100)
        let titles = DemoDiscoveryCatalogue
            .recommendations(kind: kind, hidden: traktNotInterested, seed: discoverySeed)
            .prefix(limit)
        return .json(titles.map { $0.itemJSON(baseURL: baseURL) })
    }

    func discoveryRelatedResponse(kind: DiscoveryKind, id: String, baseURL: String, request: DemoRequest) -> DemoResponse {
        let limit = min(max(request.int("limit") ?? 24, 1), 100)
        let titles: [DemoDiscoveryTitle]
        if let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) {
            titles = DemoDiscoveryCatalogue.related(to: title)
        } else if let item = items[id] {
            let genres = item.genres.map(Self.discoveryGenreSlug)
            titles = DemoDiscoveryCatalogue.related(kind: kind, genres: genres, excluding: nil)
        } else {
            return Self.discoveryNotFound()
        }
        return .json(titles.prefix(limit).map { $0.itemJSON(baseURL: baseURL) })
    }

    static func discoveryGenreSlug(_ name: String) -> String {
        let lowered = name.lowercased()
        if lowered == "sci-fi" || lowered == "science fiction" { return "science-fiction" }
        return lowered.replacingOccurrences(of: " ", with: "-")
    }

    func discoveryTitleResponse(kind: DiscoveryKind, id: String, baseURL: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        return .json(title.itemJSON(baseURL: baseURL))
    }

    func discoveryPeopleResponse(kind: DiscoveryKind, id: String, baseURL: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        let cast = DemoDiscoveryCatalogue.cast(for: title).map { member in
            ["character": member.character, "person": member.person.json(baseURL: baseURL)] as DemoJSON
        }
        return .json(["cast": cast] as DemoJSON)
    }

    func discoveryVideosResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        return .json([
            [
                "id": "demo-trailer-\(title.trakt)", "title": "Official Trailer", "url": "https://www.youtube.com/watch?v=aqz-KE-bpKQ",
                "site": "youtube", "type": "trailer", "official": true, "language": "en", "country": "us",
            ] as DemoJSON,
        ])
    }

    func discoveryTranslationsResponse(kind: DiscoveryKind, id: String, language: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        let wanted = language.lowercased()
        if wanted == "all" {
            return .json(title.translatedTitles.sorted { $0.key < $1.key }.map { key, value in
                ["language": key, "title": value] as DemoJSON
            })
        }
        guard let translated = title.translatedTitles[wanted] else { return .json([] as [Any]) }
        return .json([["language": wanted, "title": translated] as DemoJSON])
    }

    func discoveryStudiosResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        return .json([["name": title.studio.name, "country": title.studio.country] as DemoJSON])
    }

    func discoveryAliasesResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        guard let german = title.translatedTitles["de"] else { return .json([] as [Any]) }
        return .json([["title": german, "country": "de", "language": "de"] as DemoJSON])
    }

    func discoveryRatingsResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        var ratings: DemoJSON = [
            "trakt": [
                "rating": title.rating, "votes": title.votes,
                "distribution": Self.traktDistribution(audience: title.rating, votes: title.votes, seed: title.trakt % 97),
            ] as DemoJSON,
            "imdb": ["rating": min(10, title.rating + 0.1), "votes": title.votes * 4 + 1_200] as DemoJSON,
            "tmdb": ["rating": max(1, title.rating - 0.2), "votes": title.votes / 3 + 40] as DemoJSON,
        ]
        if kind == .movie {
            ratings["rotten_tomatoes"] = ["rating": min(99, Int((title.rating * 11).rounded())), "state": "fresh"] as DemoJSON
            ratings["metascore"] = ["rating": min(96, Int((title.rating * 10).rounded()))] as DemoJSON
            ratings["letterboxd"] = ["rating": (title.rating / 2 * 10).rounded() / 10] as DemoJSON
        }
        return .json(ratings)
    }

    func discoveryStatsResponse(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        return .json([
            "watchers": title.watchers, "plays": title.playCount, "collectors": title.collectorCount,
            "comments": title.commentCount, "lists": title.listCount, "votes": title.votes,
            "favorited": title.favoriteCount,
        ] as DemoJSON)
    }

    func discoverySearchResponse(
        query: String,
        kinds: [DiscoveryKind],
        exact: Bool,
        baseURL: String,
        request: DemoRequest
    ) -> DemoResponse {
        let filters = DemoDiscoverySearchFilters(request)
        let wanted = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !wanted.isEmpty else { return Self.discoveryPage([], request: request) }
        var scored: [(title: DemoDiscoveryTitle, score: Int)] = []
        for title in DemoDiscoveryCatalogue.titles where kinds.isEmpty || kinds.contains(title.kind) {
            guard filters.matches(title), let score = Self.discoveryScore(title, query: wanted, exact: exact) else { continue }
            scored.append((title, score))
        }
        scored.sort { lhs, rhs in
            if lhs.score != rhs.score { return lhs.score > rhs.score }
            if lhs.title.rating != rhs.title.rating { return lhs.title.rating > rhs.title.rating }
            return lhs.title.trakt < rhs.title.trakt
        }
        return Self.discoveryPage(scored.map { $0.title.searchHit(baseURL: baseURL, score: $0.score) }, request: request)
    }

    private static func discoveryScore(_ title: DemoDiscoveryTitle, query: String, exact: Bool) -> Int? {
        let name = Self.discoveryNormalized(title.title)
        let needle = Self.discoveryNormalized(query)
        let slug = Self.discoveryNormalized(title.slug)
        if name == needle { return 1_000 }
        if slug == needle { return 950 }
        guard !exact else { return nil }
        if name.hasPrefix(needle) { return 750 }
        if slug.hasPrefix(needle) { return 700 }
        if name.contains(needle) { return 500 }
        if slug.contains(needle) { return 450 }
        return nil
    }

    private static func discoveryNormalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    func discoveryTMDBResponse(id: Int, kind: DiscoveryKind, baseURL: String) -> DemoResponse? {
        guard let title = DemoDiscoveryCatalogue.title(tmdb: id, kind: kind) else { return nil }
        return .json([title.searchHit(baseURL: baseURL, score: 1_000)])
    }

    func discoveryPersonResponse(id: Int, baseURL: String) -> DemoResponse {
        guard let person = DemoDiscoveryCatalogue.person(id: id) else { return Self.discoveryNotFound() }
        return .json(person.json(baseURL: baseURL))
    }

    func discoveryPersonCreditsResponse(id: Int, kind: DiscoveryKind, baseURL: String, request: DemoRequest) -> DemoResponse {
        guard let person = DemoDiscoveryCatalogue.person(id: id) else { return Self.discoveryNotFound() }
        let limit = min(max(request.int("limit") ?? 30, 1), 100)
        return .json(DemoDiscoveryCatalogue.credits(for: person, kind: kind).prefix(limit).map { $0.itemJSON(baseURL: baseURL) })
    }

    func discoveryGenresResponse(kind: DiscoveryKind) -> DemoResponse {
        .json(DemoDiscoveryCatalogue.genres(kind))
    }

    func discoveryLanguagesResponse(kind: DiscoveryKind) -> DemoResponse {
        .json(DemoDiscoveryCatalogue.languages(kind))
    }

    func discoveryCountriesResponse(kind: DiscoveryKind) -> DemoResponse {
        .json(DemoDiscoveryCatalogue.countries(kind))
    }

    func discoveryNetworksResponse() -> DemoResponse {
        .json(DemoDiscoveryCatalogue.networks())
    }

    func discoveryWatchlistResponse(kind: DiscoveryKind, baseURL: String, request: DemoRequest) -> DemoResponse {
        let ids = traktWatchlist.filter { DemoDiscoveryCatalogue.title(trakt: $0)?.kind == kind }
        let entries = ids.enumerated().compactMap { index, id -> DemoJSON? in
            guard let title = DemoDiscoveryCatalogue.title(trakt: id) else { return nil }
            var entry: DemoJSON = ["rank": index + 1, "id": title.trakt, "type": title.key]
            entry[title.key] = title.itemJSON(baseURL: baseURL)
            return entry
        }
        return Self.discoveryPage(entries, request: request, defaultLimit: 100)
    }

    func discoveryWatchlistChange(_ body: Data, adding: Bool) -> DemoResponse {
        guard let object = (try? JSONSerialization.jsonObject(with: body)) as? DemoJSON else {
            return .json(["error": "bad request"] as DemoJSON, status: 400)
        }
        let movies = Self.discoveryWatchlistIDs(object["movies"])
        let shows = Self.discoveryWatchlistIDs(object["shows"])
        var changedMovies = 0
        var changedShows = 0
        for (kind, ids) in [(DiscoveryKind.movie, movies), (.show, shows)] {
            for id in ids {
                guard let title = DemoDiscoveryCatalogue.title(trakt: id), title.kind == kind else { continue }
                if adding {
                    if !traktWatchlist.contains(id) {
                        traktWatchlist.insert(id, at: 0)
                        if kind == .movie { changedMovies += 1 } else { changedShows += 1 }
                    }
                } else if let index = traktWatchlist.firstIndex(of: id) {
                    traktWatchlist.remove(at: index)
                    if kind == .movie { changedMovies += 1 } else { changedShows += 1 }
                }
            }
        }
        if adding {
            return .json([
                "added": ["movies": changedMovies, "shows": changedShows] as DemoJSON,
                "updated": ["movies": 0, "shows": 0] as DemoJSON,
                "not_found": ["movies": [] as [Any], "shows": [] as [Any]] as DemoJSON,
            ] as DemoJSON, status: 201)
        }
        return .json([
            "deleted": ["movies": changedMovies, "shows": changedShows] as DemoJSON,
            "not_found": ["movies": [] as [Any], "shows": [] as [Any]] as DemoJSON,
        ] as DemoJSON)
    }

    private static func discoveryWatchlistIDs(_ value: Any?) -> [Int] {
        guard let list = value as? [DemoJSON] else { return [] }
        return list.compactMap { ($0["ids"] as? DemoJSON)?.int("trakt") }
    }

    func discoveryNotInterested(kind: DiscoveryKind, id: String) -> DemoResponse {
        guard let title = DemoDiscoveryCatalogue.title(pathID: id, kind: kind) else { return Self.discoveryNotFound() }
        traktNotInterested.insert(title.trakt)
        return .empty(204)
    }
}
