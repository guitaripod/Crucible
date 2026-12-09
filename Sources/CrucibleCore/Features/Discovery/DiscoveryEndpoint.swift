import Foundation

/// Every Discover route Crucible calls on Trakt: its charts, the personal shelves, search, a title's parts, the watchlist,
/// the Not Interested write, and the lookup that resolves a TMDB id to a Trakt title.
package enum DiscoveryRoute: Sendable {
    case chart(DiscoveryChart, kind: DiscoveryKind, page: Int, limit: Int)
    case recommendations(DiscoveryKind, limit: Int)
    case related(DiscoveryKind, id: String, limit: Int)
    case search(query: String, kinds: [DiscoveryKind], filters: DiscoveryFilters, page: Int, limit: Int)
    case exactSearch(query: String, kinds: [DiscoveryKind], filters: DiscoveryFilters, page: Int, limit: Int)
    case title(DiscoveryKind, id: String)
    case people(DiscoveryKind, id: String)
    case videos(DiscoveryKind, id: String)
    case translations(DiscoveryKind, id: String, language: String?)
    case studios(DiscoveryKind, id: String)
    case aliases(DiscoveryKind, id: String)
    case watchNow(DiscoveryKind, id: String, country: String)
    case watchlist(DiscoveryKind, page: Int, limit: Int)
    case addToWatchlist(DiscoveryKind, ids: [TraktIDs])
    case removeFromWatchlist(DiscoveryKind, ids: [TraktIDs])
    case notInterested(DiscoveryKind, id: String)
    case tmdb(id: Int, kind: DiscoveryKind)
    case person(id: Int)
    case personMovies(id: Int, limit: Int)
    case personShows(id: Int, limit: Int)
    case genres(DiscoveryKind)
    case languages(DiscoveryKind)
    case countries(DiscoveryKind)
    case networks

    package var method: String {
        switch self {
        case .addToWatchlist, .removeFromWatchlist: return "POST"
        case .notInterested: return "DELETE"
        default: return "GET"
        }
    }

    /// Charts, search and a title's parts are public; the watchlist, recommendations and Not Interested belong to the viewer.
    package var requiresToken: Bool {
        switch self {
        case .watchlist, .addToWatchlist, .removeFromWatchlist, .notInterested, .recommendations: return true
        default: return false
        }
    }

    package var path: String {
        switch self {
        case .chart(let chart, let kind, _, _): return Self.chartPath(chart, kind: kind)
        case .recommendations(let kind, _): return "/recommendations/\(kind.pathComponent)"
        case .related(let kind, let id, _): return "/\(kind.pathComponent)/\(Self.escaped(id))/related"
        case .search(_, let kinds, _, _, _): return "/search/\(Self.searchTypes(kinds))"
        case .exactSearch(_, let kinds, _, _, _): return "/search/\(Self.searchTypes(kinds))/exact"
        case .title(let kind, let id): return "/\(kind.pathComponent)/\(Self.escaped(id))"
        case .people(let kind, let id): return "/\(kind.pathComponent)/\(Self.escaped(id))/people"
        case .videos(let kind, let id): return "/\(kind.pathComponent)/\(Self.escaped(id))/videos"
        case .translations(let kind, let id, let language):
            let suffix = language.map { "/\(Self.escaped($0))" } ?? ""
            return "/\(kind.pathComponent)/\(Self.escaped(id))/translations\(suffix)"
        case .studios(let kind, let id): return "/\(kind.pathComponent)/\(Self.escaped(id))/studios"
        case .aliases(let kind, let id): return "/\(kind.pathComponent)/\(Self.escaped(id))/aliases"
        case .watchNow(let kind, let id, let country):
            return "/\(kind.pathComponent)/\(Self.escaped(id))/watchnow/\(Self.escaped(country.lowercased()))"
        case .watchlist(let kind, _, _): return "/sync/watchlist/\(kind.pathComponent)/rank/asc"
        case .addToWatchlist: return "/sync/watchlist"
        case .removeFromWatchlist: return "/sync/watchlist/remove"
        case .notInterested(let kind, let id): return "/recommendations/\(kind.pathComponent)/\(Self.escaped(id))"
        case .tmdb(let id, _): return "/search/tmdb/\(id)"
        case .person(let id): return "/people/\(id)"
        case .personMovies(let id, _): return "/people/\(id)/movies"
        case .personShows(let id, _): return "/people/\(id)/shows"
        case .genres(let kind): return "/genres/\(kind.pathComponent)"
        case .languages(let kind): return "/languages/\(kind.pathComponent)"
        case .countries(let kind): return "/countries/\(kind.pathComponent)"
        case .networks: return "/networks"
        }
    }

    package var queryItems: [URLQueryItem] {
        switch self {
        case .chart(_, _, let page, let limit), .watchlist(_, let page, let limit):
            return Self.paging(page, limit) + Self.fullImages
        case .recommendations(_, let limit):
            return [
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "extended", value: "full,images"),
                URLQueryItem(name: "ignore_collected", value: "true"),
            ]
        case .related(_, _, let limit):
            return [URLQueryItem(name: "limit", value: String(limit))] + Self.fullImages
        case .search(let query, _, let filters, let page, let limit), .exactSearch(let query, _, let filters, let page, let limit):
            return [
                URLQueryItem(name: "query", value: query),
                URLQueryItem(name: "page", value: String(max(page, 1))),
                URLQueryItem(name: "limit", value: String(limit)),
                URLQueryItem(name: "extended", value: "full,images"),
            ] + filters.searchQueryItems()
        case .title, .people:
            return Self.fullImages
        case .person:
            return Self.fullImages
        case .personMovies(_, let limit), .personShows(_, let limit):
            return [URLQueryItem(name: "limit", value: String(limit))] + Self.fullImages
        case .translations, .studios, .aliases:
            return [URLQueryItem(name: "extended", value: "full")]
        case .tmdb(_, let kind):
            return [URLQueryItem(name: "type", value: kind.searchComponent), URLQueryItem(name: "extended", value: "full,images")]
        case .videos, .watchNow, .addToWatchlist, .removeFromWatchlist, .notInterested, .genres, .languages, .countries, .networks:
            return []
        }
    }

    /// The body of a watchlist change: the titles under their kind's key, named by their ids.
    package func body() throws -> Data? {
        switch self {
        case .addToWatchlist(let kind, let ids), .removeFromWatchlist(let kind, let ids):
            return try JSONEncoder().encode(WatchlistBody(kind: kind, ids: ids))
        default:
            return nil
        }
    }

    private static let fullImages = [
        URLQueryItem(name: "extended", value: "full,images"),
    ]

    private static func paging(_ page: Int, _ limit: Int) -> [URLQueryItem] {
        [URLQueryItem(name: "page", value: String(max(page, 1))), URLQueryItem(name: "limit", value: String(limit))]
    }

    private static func searchTypes(_ kinds: [DiscoveryKind]) -> String {
        kinds.isEmpty ? "movie,show" : kinds.map(\.searchComponent).joined(separator: ",")
    }

    private static func chartPath(_ chart: DiscoveryChart, kind: DiscoveryKind) -> String {
        switch chart {
        case .boxOffice: return "/movies/boxoffice"
        case .streaming: return "/\(kind.pathComponent)/streaming/weekly"
        case .watched: return "/\(kind.pathComponent)/watched/monthly"
        case .played: return "/\(kind.pathComponent)/played/weekly"
        case .collected: return "/\(kind.pathComponent)/collected/weekly"
        case .favorited: return "/\(kind.pathComponent)/favorited/weekly"
        case .trending, .popular, .anticipated, .hot: return "/\(kind.pathComponent)/\(chart.rawValue)"
        }
    }

    /// A title's Trakt id or slug as one path segment: a slash would split the path, so it is escaped.
    private static func escaped(_ segment: String) -> String {
        var allowed = CharacterSet.urlPathAllowed
        allowed.remove(charactersIn: "/")
        return segment.addingPercentEncoding(withAllowedCharacters: allowed) ?? segment
    }

    private struct WatchlistBody: Encodable {
        struct Item: Encodable { let ids: TraktIDs }

        let movies: [Item]?
        let shows: [Item]?

        init(kind: DiscoveryKind, ids: [TraktIDs]) {
            let items = ids.map(Item.init)
            movies = kind == .movie ? items : nil
            shows = kind == .show ? items : nil
        }
    }
}
