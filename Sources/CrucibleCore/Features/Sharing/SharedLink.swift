import Foundation

/// A page of crucible.midgarcorp.cc that Crucible opens itself: a title someone shared, or a list of them. Each has a twin
/// behind the app's own scheme, `crucible://movie/693134-dune-part-two` for `https://crucible.midgarcorp.cc/movie/693134-dune-part-two`,
/// which is what the page's Open in Crucible button uses.
package enum SharedLink: Equatable, Hashable, Sendable {
    case title(SharedTitleLink)
    /// A list by its eight-character id, or by the whole of it written out.
    case list(String)

    package static let host = "crucible.midgarcorp.cc"
    static let site = URL(string: "https://\(host)")!

    package init?(url: URL) {
        guard let scheme = url.scheme?.lowercased(), let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        var parts = components.path.split(separator: "/").map(String.init)
        switch scheme {
        case "https", "http":
            guard components.host?.lowercased() == Self.host else { return nil }
        case DeepLink.scheme:
            guard let first = components.host?.lowercased() else { return nil }
            parts.insert(first, at: 0)
        default:
            return nil
        }
        if parts.count == 2, parts[0] == "list" {
            guard SharedList.isAddress(parts[1]) else { return nil }
            self = .list(parts[1])
        } else if let title = SharedTitleLink(path: parts, query: Self.queryItems(components)) {
            self = .title(title)
        } else {
            return nil
        }
    }

    /// An address as someone typed or pasted it, with or without its https://.
    package init?(text: String) {
        let address = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: address.contains("://") ? address : "https://\(address)") else { return nil }
        self.init(url: url)
    }

    /// The page's address on the site.
    package var url: URL {
        switch self {
        case .title(let link): return link.url
        case .list(let address): return Self.site.appendingPathComponent("list").appendingPathComponent(address)
        }
    }

    /// The shortest address of the page, for someone who types it: a title's words are not needed to find it.
    package var typedAddress: String {
        switch self {
        case .title(let link): return Self.host + link.shortPath
        case .list(let address): return "\(Self.host)/list/\(address)"
        }
    }

    /// Browsers write a space in a query as a plus, which `URLComponents` leaves alone.
    private static func queryItems(_ components: URLComponents) -> [URLQueryItem] {
        var components = components
        components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%20")
        return components.queryItems ?? []
    }
}

/// One movie, show, season or episode as its page on the site, with what the sender says about it.
package struct SharedTitleLink: Equatable, Hashable, Sendable {
    package let kind: DiscoveryKind
    package let tmdb: Int
    /// The title's words in the address, which search the viewer's server when nothing better is known.
    package let slug: String
    package let season: Int?
    package let episode: Int?
    package let take: SharedTake?

    package init(kind: DiscoveryKind, tmdb: Int, title: String, season: Int? = nil, episode: Int? = nil, take: SharedTake? = nil) {
        self.init(kind: kind, tmdb: tmdb, slug: SharedText.slug(title), season: season, episode: episode, take: take)
    }

    private init(kind: DiscoveryKind, tmdb: Int, slug: String, season: Int?, episode: Int?, take: SharedTake?) {
        self.kind = kind
        self.tmdb = tmdb
        self.slug = slug
        self.season = kind == .show ? season : nil
        self.episode = kind == .show && season != nil ? episode : nil
        self.take = take
    }

    init?(path: [String], query: [URLQueryItem]) {
        guard path.count >= 2, let kind = DiscoveryKind(rawValue: path[0]) else { return nil }
        let head = path[1].split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard let tmdb = Self.number(head[0], digits: 9), tmdb > 0 else { return nil }
        let slug = head.count > 1 ? SharedText.slug(head[1]) : ""
        var season: Int?
        var episode: Int?
        switch path.count {
        case 2:
            break
        case 4 where kind == .show && path[2] == "season", 6 where kind == .show && path[2] == "season" && path[4] == "episode":
            guard let number = Self.number(path[3], digits: 4) else { return nil }
            season = number
            if path.count == 6 {
                guard let number = Self.number(path[5], digits: 5) else { return nil }
                episode = number
            }
        default:
            return nil
        }
        self.init(kind: kind, tmdb: tmdb, slug: slug, season: season, episode: episode, take: SharedTake(query: query))
    }

    package func carrying(_ take: SharedTake?) -> SharedTitleLink {
        SharedTitleLink(kind: kind, tmdb: tmdb, slug: slug, season: season, episode: episode, take: take)
    }

    package var url: URL {
        var components = URLComponents()
        components.scheme = "https"
        components.host = SharedLink.host
        components.path = path
        if let items = take?.queryItems, !items.isEmpty {
            components.queryItems = items
            components.percentEncodedQuery = components.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B").replacingOccurrences(of: "%20", with: "+")
        }
        return components.url ?? SharedLink.site
    }

    var path: String { path(title: slug.isEmpty ? "\(tmdb)" : "\(tmdb)-\(slug)") }
    var shortPath: String { path(title: "\(tmdb)") }

    private func path(title: String) -> String {
        let title = "/\(kind.rawValue)/\(title)"
        guard let season else { return title }
        guard let episode else { return "\(title)/season/\(season)" }
        return "\(title)/season/\(season)/episode/\(episode)"
    }

    /// The words of the address with their spaces back, "dune part two".
    package var words: String { slug.replacingOccurrences(of: "-", with: " ") }

    private static func number(_ text: String, digits: Int) -> Int? {
        guard (1...digits).contains(text.count), text.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        return Int(text)
    }
}
