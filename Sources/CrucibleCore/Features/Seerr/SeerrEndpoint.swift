import Foundation

/// The Seerr routes Crucible uses, under `/api/v1` of the address the viewer connected.
package enum SeerrEndpoint: Sendable, Equatable {
    case status
    case publicSettings
    case signInWithPlex(token: String)
    /// Asks Jellyfin, through Seerr, for a code that whoever is signed in to that Jellyfin can approve.
    case startQuickConnect
    case signInWithQuickConnect(secret: String)
    case signInWithPassword(name: String, password: String)
    case me
    case signOut
    case movie(tmdbID: Int)
    case show(tmdbID: Int)
    case createRequest(kind: SeerrMediaKind, tmdbID: Int, tvdbID: Int?, seasons: [Int]?)
    case requests(take: Int, skip: Int, filter: String, requestedBy: Int?)
    case cancelRequest(id: Int)
    case moderate(id: Int, approve: Bool)
    case retry(id: Int)
    case quota(userID: Int)
    case search(query: String)
    /// The titles Seerr tracks, a page at a time: what the Discover tab's availability map is built from.
    case media(take: Int, skip: Int, filter: String)
    /// A Seerr issue on the title Seerr knows as `mediaID` (its own media id, not TMDB's): `season` and `episode` 0 mean
    /// the whole title or season.
    case reportIssue(mediaID: Int, season: Int, episode: Int, message: String)
    /// The open issues, newest first, a page of `take`.
    case openIssues(take: Int)

    package var method: String {
        switch self {
        case .signInWithPlex, .startQuickConnect, .signInWithQuickConnect, .signInWithPassword, .signOut, .createRequest, .moderate, .retry, .reportIssue: return "POST"
        case .cancelRequest: return "DELETE"
        default: return "GET"
        }
    }

    package var path: String {
        switch self {
        case .status: return "status"
        case .publicSettings: return "settings/public"
        case .signInWithPlex: return "auth/plex"
        case .startQuickConnect: return "auth/jellyfin/quickconnect/initiate"
        case .signInWithQuickConnect: return "auth/jellyfin/quickconnect/authenticate"
        case .signInWithPassword: return "auth/jellyfin"
        case .me: return "auth/me"
        case .signOut: return "auth/logout"
        case .movie(let id): return "movie/\(id)"
        case .show(let id): return "tv/\(id)"
        case .createRequest, .requests: return "request"
        case .cancelRequest(let id): return "request/\(id)"
        case .moderate(let id, let approve): return "request/\(id)/\(approve ? "approve" : "decline")"
        case .retry(let id): return "request/\(id)/retry"
        case .quota(let id): return "user/\(id)/quota"
        case .search: return "search"
        case .media: return "media"
        case .reportIssue, .openIssues: return "issue"
        }
    }

    /// Routes anyone may call: they need no session, and a refusal there says nothing about the viewer's sign-in.
    package var isPublic: Bool {
        switch self {
        case .status, .publicSettings, .signInWithPlex, .startQuickConnect, .signInWithQuickConnect, .signInWithPassword: return true
        default: return false
        }
    }

    package var queryItems: [URLQueryItem] {
        switch self {
        case .requests(let take, let skip, let filter, let requestedBy):
            var items = [
                URLQueryItem(name: "take", value: "\(take)"),
                URLQueryItem(name: "skip", value: "\(skip)"),
                URLQueryItem(name: "filter", value: filter),
                URLQueryItem(name: "sort", value: "modified"),
            ]
            if let requestedBy { items.append(URLQueryItem(name: "requestedBy", value: "\(requestedBy)")) }
            return items
        case .status:
            return [URLQueryItem(name: "checkUpdateAvailable", value: "false")]
        case .openIssues(let take):
            return [URLQueryItem(name: "take", value: "\(take)"), URLQueryItem(name: "skip", value: "0"),
                    URLQueryItem(name: "filter", value: "open"), URLQueryItem(name: "sort", value: "added")]
        case .search(let query):
            return [URLQueryItem(name: "query", value: query), URLQueryItem(name: "page", value: "1")]
        case .media(let take, let skip, let filter):
            return [
                URLQueryItem(name: "take", value: "\(take)"),
                URLQueryItem(name: "skip", value: "\(skip)"),
                URLQueryItem(name: "filter", value: filter),
            ]
        default:
            return []
        }
    }

    package var body: Data? {
        switch self {
        case .signInWithPlex(let token):
            return try? JSONSerialization.data(withJSONObject: ["authToken": token])
        case .signInWithQuickConnect(let secret):
            return try? JSONSerialization.data(withJSONObject: ["secret": secret])
        case .signInWithPassword(let name, let password):
            return try? JSONSerialization.data(withJSONObject: ["username": name, "password": password])
        case .createRequest(let kind, let tmdbID, let tvdbID, let seasons):
            var object: [String: Any] = ["mediaType": kind.rawValue, "mediaId": tmdbID, "is4k": false]
            if let tvdbID { object["tvdbId"] = tvdbID }
            if kind == .tv { object["seasons"] = seasons.map { $0 as Any } ?? "all" }
            return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        case .reportIssue(let mediaID, let season, let episode, let message):
            let object: [String: Any] = ["issueType": SeerrIssueKind.other, "message": message, "mediaId": mediaID,
                                         "problemSeason": season, "problemEpisode": season > 0 ? episode : 0]
            return try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
        default:
            return nil
        }
    }

    /// The URL of this route under `base`, which may carry a path of its own when Seerr sits behind a reverse proxy.
    package func url(base: URL) -> URL? {
        var components = URLComponents(url: base.appendingPathComponent("api/v1/" + path), resolvingAgainstBaseURL: false)
        let items = queryItems
        components?.queryItems = items.isEmpty ? nil : items
        return components?.url
    }
}

/// Seerr's issue types (`IssueType` in Seerr): missing episodes are filed as Other.
package enum SeerrIssueKind {
    package static let video = 1
    package static let audio = 2
    package static let subtitles = 3
    package static let other = 4
}

/// Artwork Seerr fetches from TMDB on the server's behalf, so the device asks only the viewer's own Seerr.
package enum SeerrImage {
    package static func poster(_ path: String?, base: URL) -> URL? {
        image(path, size: "w342", base: base)
    }

    package static func backdrop(_ path: String?, base: URL) -> URL? {
        image(path, size: "w1280", base: base)
    }

    private static func image(_ path: String?, size: String, base: URL) -> URL? {
        guard let path, path.hasPrefix("/"), !path.contains("://") else { return nil }
        return base.appendingPathComponent("imageproxy/tmdb/t/p/\(size)" + path)
    }
}
