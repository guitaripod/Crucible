import Foundation

/// One title of the "More Like This" rail: a title the server holds, or one only Trakt relates to the page. The two are
/// woven into one list, the server's own titles first and a Trakt title after every few of them, and each platform reads
/// this value to draw its card and open the right page.
package struct RelatedTitle: Identifiable, Sendable {
    package enum Source: Sendable {
        case server(PlexMetadata)
        case trakt(DiscoveryItem)
    }

    package let source: Source
    /// Where the title stands for the viewer's server. The store seeds it, and each platform's availability loader
    /// updates it; it is what the card draws, never what tells two entries apart.
    package var availability: DiscoveryAvailability

    package init(source: Source) {
        self.source = source
        switch source {
        case .server(let item): availability = .onServer(ratingKey: item.id)
        case .trakt: availability = .unknown
        }
    }

    package init(server item: PlexMetadata) {
        self.init(source: .server(item))
    }

    package init(trakt item: DiscoveryItem) {
        self.init(source: .trakt(item))
    }

    package var id: String {
        switch source {
        case .server(let item): return "plex.\(item.id)"
        case .trakt(let item): return "trakt.\(item.id)"
        }
    }

    package var cardID: String {
        switch source {
        case .server(let item): return "related.\(item.id)"
        case .trakt(let item): return "related.trakt.\(item.id)"
        }
    }

    package var server: PlexMetadata? {
        if case .server(let item) = source { return item }
        return nil
    }

    package var trakt: DiscoveryItem? {
        if case .trakt(let item) = source { return item }
        return nil
    }

    package var card: DetailRelatedCard {
        switch source {
        case .server(let item): return DetailRelatedCard(item: item)
        case .trakt(let item): return DetailRelatedCard(item: item)
        }
    }

    package var kind: DiscoveryKind? {
        switch source {
        case .server(let item): return DiscoveryKind(rawValue: item.mediaType)
        case .trakt(let item): return item.kind
        }
    }
}

/// What tells two titles apart when the server and Trakt both name one: the kind, then the first outside id both carry,
/// and only when neither carries one, the same normalized title in the same year. A nil year or a different year is never
/// a match, so a remake stays a title of its own.
package struct TitleIdentity: Sendable {
    package let kind: DiscoveryKind
    package let tmdb: Int?
    package let imdb: String?
    package let tvdb: Int?
    package let title: String
    package let year: Int?

    package init(item: PlexMetadata) {
        let ids = TraktResolver.ids(of: item)
        self.init(
            kind: DiscoveryKind(rawValue: item.mediaType) ?? .movie,
            tmdb: ids.tmdb,
            imdb: ids.imdb,
            tvdb: ids.tvdb,
            title: item.title,
            year: item.year
        )
    }

    package init(item: DiscoveryItem) {
        self.init(
            kind: item.kind,
            tmdb: item.ids.tmdb,
            imdb: item.ids.imdb,
            tvdb: item.ids.tvdb,
            title: item.title,
            year: item.year
        )
    }

    package init(kind: DiscoveryKind, tmdb: Int?, imdb: String?, tvdb: Int?, title: String, year: Int?) {
        self.kind = kind
        self.tmdb = tmdb
        self.imdb = imdb
        self.tvdb = tvdb
        self.title = title
        self.year = year
    }

    package func matches(_ other: TitleIdentity) -> Bool {
        guard kind == other.kind else { return false }
        if let tmdb, let theirs = other.tmdb { return tmdb == theirs }
        if let imdb = imdb?.lowercased(), let theirs = other.imdb?.lowercased() { return imdb == theirs }
        if let tvdb, let theirs = other.tvdb { return tvdb == theirs }
        guard let year, let theirYear = other.year, year == theirYear else { return false }
        let name = Self.normalized(title)
        return !name.isEmpty && name == Self.normalized(other.title)
    }

    /// A title as the comparison sees it: case, diacritics and text width folded away, its runs of whitespace collapsed to
    /// one space and the ends trimmed, in a fixed locale so the answer never follows the viewer's language.
    package static func normalized(_ title: String) -> String {
        let folded = title.folding(
            options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive],
            locale: Locale(identifier: "en_US_POSIX")
        )
        return folded.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
}

package extension DetailRelated {
    /// How many Trakt titles a rail keeps after the server's own have taken their places.
    static let traktLimit = 8
    /// How many Trakt titles one related request asks for, so the ones the server's rail already carries still leave a rail of
    /// eight behind them.
    static let traktFetchLimit = 24
    /// How many server titles stand between two Trakt titles.
    static let traktStride = 3

    /// The page's own related titles with Trakt's woven between them: the server's order and cards untouched, one Trakt
    /// title after every three server titles and any left over at the end. A title the server already carries is dropped from
    /// Trakt's side, as is the page itself, a title of another kind and a repeat, so the server always wins. A page that is
    /// not a movie or a show keeps its server titles alone.
    static func merged(
        server: [PlexMetadata],
        trakt: [DiscoveryItem],
        page: PlexMetadata,
        kind: DiscoveryKind,
        serverLimit: Int = DetailRelated.limit,
        traktLimit: Int = DetailRelated.traktLimit
    ) -> [RelatedTitle] {
        let serverTitles = server.prefix(serverLimit).map(RelatedTitle.init(server:))
        guard page.mediaType == kind.plexType else { return Array(serverTitles) }
        let traktTitles = keptTrakt(trakt, page: page, kind: kind, server: server, limit: traktLimit)
        guard !serverTitles.isEmpty, !traktTitles.isEmpty else {
            return Array(serverTitles) + traktTitles.map(RelatedTitle.init(trakt:))
        }
        var merged: [RelatedTitle] = []
        var nextTrakt = 0
        for (index, title) in serverTitles.enumerated() {
            merged.append(title)
            guard (index + 1).isMultiple(of: traktStride), nextTrakt < traktTitles.count else { continue }
            merged.append(RelatedTitle(trakt: traktTitles[nextTrakt]))
            nextTrakt += 1
        }
        merged.append(contentsOf: traktTitles[nextTrakt...].map(RelatedTitle.init(trakt:)))
        return merged
    }

    private static func keptTrakt(
        _ trakt: [DiscoveryItem],
        page: PlexMetadata,
        kind: DiscoveryKind,
        server: [PlexMetadata],
        limit: Int
    ) -> [DiscoveryItem] {
        let pageIdentity = TitleIdentity(item: page)
        let serverIdentities = server.map(TitleIdentity.init(item:))
        var seenIDs = Set<String>()
        var seenIdentities: [TitleIdentity] = []
        var kept: [DiscoveryItem] = []
        for item in trakt {
            guard kept.count < limit else { break }
            guard item.kind == kind, !item.pathID.isEmpty,
                  !item.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
            let identity = TitleIdentity(item: item)
            guard !identity.matches(pageIdentity) else { continue }
            guard !serverIdentities.contains(where: { $0.matches(identity) }) else { continue }
            guard !seenIdentities.contains(where: { $0.matches(identity) }) else { continue }
            guard seenIDs.insert(item.id).inserted else { continue }
            seenIdentities.append(identity)
            kept.append(item)
        }
        return kept
    }
}
