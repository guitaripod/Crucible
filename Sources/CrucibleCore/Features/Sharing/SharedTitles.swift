import Foundation
import MidgarCore

/// Where a shared title opens.
package enum SharedDestination: Equatable, Sendable {
    /// The viewer's own server has it: the movie, the show, or the season or episode the link names.
    case server(PlexMetadata)
    /// The server lacks it and Trakt is connected, so its Discover page stands in, with the request button.
    case discovery(DiscoveryItem)
    /// The server lacks it and there is no page for it in the app.
    case absent(DiscoveryItem)

    package static func == (lhs: SharedDestination, rhs: SharedDestination) -> Bool {
        switch (lhs, rhs) {
        case let (.server(a), .server(b)): return a.id == b.id
        case let (.discovery(a), .discovery(b)), let (.absent(a), .absent(b)): return a == b
        default: return false
        }
    }
}

package enum SharingError: Error, Equatable, LocalizedError {
    /// No TMDB number is known for the title, so there is no page to link to.
    case unidentified
    /// None of a list's titles could be identified.
    case emptyList

    package var errorDescription: String? {
        switch self {
        case .unidentified: return SharingCopy.unidentified
        case .emptyList: return SharingCopy.emptyList
        }
    }
}

/// Turns what is on screen into a link anyone can open, and a link back into what is on this server. A title's page on the
/// site goes by its TMDB number, which Plex's own match gives; one without it is looked up in Plex's catalogue, and on Trakt
/// when that is connected.
@MainActor
package final class SharedTitles {
    package static let shared = SharedTitles()

    private static let lookupsAtOnce = 6

    private let site: SharedSite
    private let isTraktConnected: @MainActor () -> Bool
    private let elsewhere: @MainActor (PlexMetadata, APIClient?) async -> Int?

    package init(
        site: SharedSite = .live,
        isTraktConnected: @escaping @MainActor () -> Bool = { TraktAccount.shared.isConnected },
        elsewhere: @escaping @MainActor (PlexMetadata, APIClient?) async -> Int? = SharedTitles.lookup
    ) {
        self.site = site
        self.isTraktConnected = isTraktConnected
        self.elsewhere = elsewhere
    }

    /// Whether titles can be shared by link here. The demo library's are made up, so no page exists for them.
    package static var isAvailable: Bool { !DemoMode.shared.isActive }

    // MARK: - Making links

    /// The link to `scope` of what `origin` names. Throws `SharingError.unidentified` when no number is known for it, and
    /// the server's own error when it does not answer.
    package func link(for origin: WatchCardOrigin, scope: WatchCardScope? = nil, api: APIClient) async throws -> SharedTitleLink {
        switch scope ?? origin.startingScope {
        case .movie:
            return try await link(kind: .movie, item: item(origin.movieKey, api: api), api: api)
        case .show:
            return try await link(kind: .show, item: item(origin.showKey, api: api), api: api)
        case .season:
            var index = origin.seasonIndex
            var showKey = origin.showKey
            if index == nil || showKey == nil {
                let season = try await item(origin.seasonKey, api: api)
                index = index ?? season.index
                showKey = showKey ?? season.parentRatingKey
            }
            return try await link(kind: .show, item: item(showKey, api: api), season: index, api: api)
        case .episode:
            let episode = try await item(origin.episodeKey, api: api)
            let show = try await item(episode.grandparentRatingKey ?? origin.showKey, api: api)
            return try await link(kind: .show, item: show, season: episode.parentIndex, episode: episode.index, api: api)
        }
    }

    /// The link to what a share card is about, from the records the card has already loaded.
    package func link(for subject: WatchCardSubject, api: APIClient) async throws -> SharedTitleLink {
        let item = subject.item
        switch subject.scope {
        case .movie, .show:
            return try await link(for: item, api: api)
        case .season, .episode:
            var show = subject.show
            if show == nil { show = try await self.item(subject.scope == .season ? item.parentRatingKey : item.grandparentRatingKey, api: api) }
            guard let show else { throw SharingError.unidentified }
            let isEpisode = subject.scope == .episode
            return try await link(kind: .show, item: show, season: isEpisode ? item.parentIndex : item.index, episode: isEpisode ? item.index : nil, api: api)
        }
    }

    /// The link to a title already loaded, on a server or on the watchlist.
    package func link(for item: PlexMetadata, api: APIClient?) async throws -> SharedTitleLink {
        guard let kind = DiscoveryKind(rawValue: item.mediaType) else { throw SharingError.unidentified }
        return try await link(kind: kind, item: item, api: api)
    }

    /// The link to a Discover title; nil when Trakt has no TMDB number for it.
    package nonisolated static func link(for item: DiscoveryItem) -> SharedTitleLink? {
        item.ids.tmdb.map { SharedTitleLink(kind: item.kind, tmdb: $0, title: item.title) }
    }

    /// The list `items` make, in their order: an episode or a season stands for its show, a title comes once, and one that
    /// cannot be identified is left out.
    package func list(kind: SharedList.Kind, name: String, items: [PlexMetadata], api: APIClient?) async throws -> SharedList {
        let titles = Self.titles(of: items)
        var entries = [SharedList.Entry?](repeating: nil, count: titles.count)
        await withTaskGroup(of: (Int, SharedList.Entry?).self) { group in
            var next = 0
            func startOne() {
                guard next < titles.count else { return }
                let (index, title) = (next, titles[next])
                next += 1
                group.addTask { await (index, self.entry(for: title, api: api)) }
            }
            for _ in 0..<Self.lookupsAtOnce { startOne() }
            for await (index, entry) in group {
                entries[index] = entry
                startOne()
            }
        }
        try Task.checkCancellation()
        guard let list = SharedList(kind: kind, name: name, entries: entries.compactMap { $0 }) else { throw SharingError.emptyList }
        return list
    }

    /// The short link of a list made from `items`.
    package func link(kind: SharedList.Kind, name: String, items: [PlexMetadata], api: APIClient?) async throws -> URL {
        try await site.link(to: list(kind: kind, name: name, items: items, api: api))
    }

    private func link(kind: DiscoveryKind, item: PlexMetadata, season: Int? = nil, episode: Int? = nil, api: APIClient?) async throws -> SharedTitleLink {
        guard let tmdb = await tmdb(of: item, api: api) else {
            MidgarLog.notice("Share: no TMDB id for \(item.mediaType) \(item.id)", category: .networking)
            throw SharingError.unidentified
        }
        return SharedTitleLink(kind: kind, tmdb: tmdb, title: item.title, season: season, episode: episode)
    }

    private func item(_ key: String?, api: APIClient) async throws -> PlexMetadata {
        guard let key, let item = try await api.requestContainer(.metadata(ratingKey: key)).Metadata?.first else { throw SharingError.unidentified }
        return item
    }

    private func tmdb(of item: PlexMetadata, api: APIClient?) async -> Int? {
        if let known = TraktResolver.ids(of: item).tmdb { return known }
        return await elsewhere(item, api)
    }

    /// A title Plex matched without a TMDB number: its entry in Plex's catalogue, then its match on Trakt when connected.
    package static func lookup(_ item: PlexMetadata, api: APIClient?) async -> Int? {
        if let found = await SeerrTitles.shared.identify(item, api: nil)?.tmdbID { return found }
        guard let api, TraktAccount.shared.isConnected, let ratingKey = item.ratingKey, let server = ServerBootstrap.machineIdentifier else { return nil }
        return await TraktResolver.shared.target(ratingKey: ratingKey, server: server, api: api)?.ids.tmdb
    }

    /// A title of a list: its own record, or the key of the show it belongs to.
    private enum Title: Sendable {
        case item(PlexMetadata, DiscoveryKind)
        case show(key: String)
    }

    private static func titles(of items: [PlexMetadata]) -> [Title] {
        var seen = Set<String>()
        var titles: [Title] = []
        for item in items where titles.count < SharedList.maxEntries {
            let show = item.mediaType == "episode" ? item.grandparentRatingKey : item.mediaType == "season" ? item.parentRatingKey : nil
            guard seen.insert(show ?? item.guid ?? item.id).inserted else { continue }
            if let show {
                titles.append(.show(key: show))
            } else if let kind = DiscoveryKind(rawValue: item.mediaType) {
                titles.append(.item(item, kind))
            }
        }
        return titles
    }

    /// A list's own records leave the ids out, so the server is asked for the title's full one.
    private func entry(for title: Title, api: APIClient?) async -> SharedList.Entry? {
        let found: PlexMetadata
        let kind: DiscoveryKind
        switch title {
        case .show(let key):
            guard let api, let show = try? await item(key, api: api) else { return nil }
            (found, kind) = (show, .show)
        case .item(let item, let own):
            kind = own
            guard item.externalIDs.tmdb == nil, let api, let key = item.ratingKey, let full = try? await self.item(key, api: api) else {
                found = item
                break
            }
            found = full
        }
        guard let tmdb = await tmdb(of: found, api: api) else { return nil }
        return SharedList.Entry(kind: kind, tmdb: tmdb, title: found.title, year: found.year)
    }

    // MARK: - Opening links

    /// Where `link` opens for this viewer. Throws only when their server does not answer.
    package func destination(of link: SharedTitleLink, api: APIClient) async throws -> SharedDestination {
        let facts = await site.facts(kind: link.kind, tmdb: link.tmdb)
        let item = DiscoveryItem(
            kind: link.kind,
            ids: TraktIDs(trakt: facts?.trakt, slug: facts?.slug, imdb: facts?.imdb, tmdb: link.tmdb),
            title: facts?.title ?? link.words.capitalized(with: Formatters.interfaceLocale),
            year: facts?.year
        )
        if let found = try await find(item, link: link, originalTitle: facts?.originalTitle, api: api) {
            return .server(try await part(of: found, link: link, api: api))
        }
        MidgarLog.notice("Shared link: \(link.kind.rawValue) \(link.tmdb) is not on the server", category: .networking)
        return isTraktConnected() && facts?.trakt != nil ? .discovery(item) : .absent(item)
    }

    package func list(at address: String) async -> SharedList? {
        await site.list(at: address)
    }

    /// The server's copy, searched for by every name the title is known by, in a library that may use any of them.
    private func find(_ item: DiscoveryItem, link: SharedTitleLink, originalTitle: String?, api: APIClient) async throws -> PlexMetadata? {
        var asked = Set<String>()
        for query in [item.title, originalTitle, link.words].compactMap({ $0 }) where !query.isEmpty && asked.insert(query.lowercased()).inserted {
            let hubs = try await api.requestContainer(.search(query: query)).Hub ?? []
            let candidates = hubs.flatMap { $0.Metadata ?? [] }.filter { $0.ratingKey != nil }
            if let match = DiscoveryAvailabilityBook.match(item, among: candidates) ?? Self.namesake(of: link, year: item.year, among: candidates) { return match }
        }
        return nil
    }

    /// The one candidate the address spells out, for a server whose match carries no outside ids.
    static func namesake(of link: SharedTitleLink, year: Int?, among candidates: [PlexMetadata]) -> PlexMetadata? {
        let same = candidates.filter {
            $0.mediaType == link.kind.plexType && !link.slug.isEmpty && SharedText.slug($0.title) == link.slug
                && $0.externalIDs.tmdb == nil && (year == nil || $0.year == nil || $0.year == year)
        }
        return same.count == 1 ? same[0] : nil
    }

    /// The season or episode the link names, as close as this server's own numbering comes to it.
    private func part(of show: PlexMetadata, link: SharedTitleLink, api: APIClient) async throws -> PlexMetadata {
        guard let number = link.season else { return show }
        let seasons = try await api.requestContainer(.children(ratingKey: show.id)).Metadata ?? []
        guard let season = seasons.first(where: { $0.mediaType == "season" && $0.index == number }) else { return show }
        guard let wanted = link.episode else { return season }
        let episodes = try await api.requestContainer(.children(ratingKey: season.id)).Metadata ?? []
        return episodes.first { $0.mediaType == "episode" && $0.index == wanted } ?? season
    }
}
