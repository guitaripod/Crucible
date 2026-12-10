import Foundation
import MidgarCore

/// Where a discovery title stands for the viewer's own server: on it, on its way through Seerr, or neither. It never throws,
/// so a card can always lay itself out while the answer is on its way.
package enum DiscoveryAvailability: Equatable, Sendable {
    /// Nothing could be asked yet: without Seerr the server is searched, and that search has not answered.
    case unknown
    /// The server plays the title, under this rating key.
    case onServer(ratingKey: String)
    /// Seerr knows the title and where it stands.
    case inSeerr(SeerrAvailability)
    /// Nothing has it and nobody asked for it.
    case notAvailable

    package var isOnServer: Bool {
        switch self {
        case .onServer: return true
        case .inSeerr(let availability): return availability == .available || availability == .partiallyAvailable
        default: return false
        }
    }

    package var seerr: SeerrAvailability? {
        if case .inSeerr(let availability) = self { return availability }
        return nil
    }

    /// The Plex rating key to play the title by, when the answer names one.
    package var ratingKey: String? {
        if case .onServer(let ratingKey) = self { return ratingKey }
        return nil
    }
}

/// Answers where each discovery title stands, from Seerr's media map when the viewer may read it, from Seerr title by title
/// otherwise, and from a Plex search when Seerr is not connected. A title is answered once per few minutes, and calls for the
/// same title share one lookup.
@MainActor
package final class DiscoveryAvailabilityBook {
    package static let shared = DiscoveryAvailabilityBook()

    static let seerrLifetime: TimeInterval = 5 * 60
    static let plexLifetime: TimeInterval = 2 * 60
    static let mapLifetime: TimeInterval = 5 * 60

    /// How much of Seerr's media map is read: all of it, a page at a time.
    static let mapPageSize = 100
    static let mapLimit = 1000

    private let client: SeerrClient
    private let titles: SeerrTitles
    private let account: SeerrAccount

    private var states: [String: (value: DiscoveryAvailability, at: Date, lifetime: TimeInterval)] = [:]
    private var tasks: [String: Task<(DiscoveryAvailability, TimeInterval), Never>] = [:]
    private var mapped: [String: DiscoveryAvailability] = [:]
    private var mappedAt: Date?
    /// Seerr refused the media map, so titles are answered one at a time from now on.
    private var mapUnsupported = false
    private var mapTask: Task<(map: [String: DiscoveryAvailability]?, refused: Bool), Never>?
    /// Titles whose state changed since the media map was read, which are asked about one at a time until they answer.
    private var forced = Set<String>()
    /// Bumped whenever what was kept is forgotten, so an answer for the viewer before is not kept.
    private var generation = 0

    package init(client: SeerrClient = .shared, titles: SeerrTitles = .shared, account: SeerrAccount = .shared) {
        self.client = client
        self.titles = titles
        self.account = account
    }

    /// Where `item` stands, from the cache while fresh, else answered by Seerr or the Plex server. Never throws.
    package func availability(for item: DiscoveryItem, api: APIClient) async -> DiscoveryAvailability {
        let key = Self.key(for: item)
        if let entry = states[key], Date().timeIntervalSince(entry.at) < entry.lifetime { return entry.value }
        if let running = tasks[key] { return await running.value.0 }
        let started = generation
        let task = Task { await self.resolve(item, api: api) }
        tasks[key] = task
        let answer = await task.value
        if started == generation {
            tasks[key] = nil
            states[key] = (answer.0, Date(), answer.1)
        }
        return answer.0
    }

    /// The answer kept for `item` while it is still fresh, so a card can draw its badge in the first pass.
    package func cached(for item: DiscoveryItem) -> DiscoveryAvailability? {
        guard let entry = states[Self.key(for: item)], Date().timeIntervalSince(entry.at) < entry.lifetime else { return nil }
        return entry.value
    }

    /// Forgets one title's answer, so a request it just sent is asked about again instead of the media map's older state.
    package func invalidate(_ item: DiscoveryItem) {
        let key = Self.key(for: item)
        states[key] = nil
        tasks[key]?.cancel()
        tasks[key] = nil
        forced.insert(key)
        if let tmdb = item.ids.tmdb {
            mapped[Self.mapKey(kind: item.kind, tmdb: tmdb)] = nil
        }
    }

    /// Forgets every answer and asks Seerr's media map again, as a pull to refresh does.
    package func refresh() async {
        forget()
        _ = await mediaMap()
    }

    /// Forgets every answer, for the account that was connected.
    package func forgetAll() {
        forget()
    }

    private func forget() {
        generation += 1
        states = [:]
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        mapped = [:]
        mappedAt = nil
        mapUnsupported = false
        mapTask?.cancel()
        mapTask = nil
        forced = []
    }

    private func resolve(_ item: DiscoveryItem, api: APIClient) async -> (DiscoveryAvailability, TimeInterval) {
        if account.isConnected {
            guard let tmdb = item.ids.tmdb else { return (.unknown, Self.seerrLifetime) }
            let key = Self.key(for: item)
            if !forced.contains(key), let map = await mediaMap() {
                return (map[Self.mapKey(kind: item.kind, tmdb: tmdb)] ?? .notAvailable, Self.seerrLifetime)
            }
            if let state = try? await titles.state(tmdbID: tmdb, kind: item.kind.seerrKind) {
                return (Self.availability(of: state), Self.seerrLifetime)
            }
            return (.unknown, Self.seerrLifetime)
        }
        return await serverAvailability(item, api: api)
    }

    /// Seerr's media map, read once in five minutes; nil when Seerr is not connected, refused it, or did not answer.
    private func mediaMap() async -> [String: DiscoveryAvailability]? {
        guard account.isConnected, !mapUnsupported else { return nil }
        if let mappedAt, Date().timeIntervalSince(mappedAt) < Self.mapLifetime { return mapped }
        if let mapTask { return (await mapTask.value).map }
        let started = generation
        let task = Task { await self.loadMap() }
        mapTask = task
        let loaded = await task.value
        guard started == generation else { return nil }
        mapTask = nil
        guard let map = loaded.map else {
            if loaded.refused {
                mapUnsupported = true
                MidgarLog.notice("Seerr media map refused; titles are looked up one at a time", category: .seerr)
            }
            return nil
        }
        mapped = map
        mappedAt = Date()
        return map
    }

    private func loadMap() async -> (map: [String: DiscoveryAvailability]?, refused: Bool) {
        var result: [String: DiscoveryAvailability] = [:]
        var skip = 0
        do {
            while skip < Self.mapLimit {
                let page = try await client.send(
                    .media(take: Self.mapPageSize, skip: skip, filter: "all"),
                    as: SeerrPage<SeerrMediaInfo>.self
                )
                guard !page.results.isEmpty else { break }
                for media in page.results {
                    guard let entry = Self.mapping(media) else { continue }
                    result[entry.key] = entry.value
                }
                skip += page.results.count
            }
            return (result, false)
        } catch {
            if !(error is CancellationError) {
                MidgarLog.notice("Seerr media map not read: \(error.localizedDescription)", category: .seerr)
            }
            return (nil, Self.isRefusal(error))
        }
    }

    private static func isRefusal(_ error: Error) -> Bool {
        switch error {
        case SeerrError.notAllowed, SeerrError.signedOut, SeerrError.notFound, SeerrError.decoding: return true
        default: return false
        }
    }

    /// The server's own answer for a title no Seerr tracks: a Plex search matches the title by its TMDB or IMDb id, or by
    /// name and year.
    private func serverAvailability(_ item: DiscoveryItem, api: APIClient) async -> (DiscoveryAvailability, TimeInterval) {
        do {
            let container = try await api.requestContainer(.search(query: item.title))
            let candidates = (container.Hub ?? []).flatMap { $0.Metadata ?? [] }
            guard let match = Self.match(item, among: candidates), let ratingKey = match.ratingKey else {
                return (.notAvailable, Self.plexLifetime)
            }
            return (.onServer(ratingKey: ratingKey), Self.plexLifetime)
        } catch {
            if !(error is CancellationError) {
                MidgarLog.notice("Discover server match not loaded: \(error.localizedDescription)", category: .networking)
            }
            return (.unknown, Self.plexLifetime)
        }
    }

    // MARK: - Matching

    /// The candidate Plex has for `item`: its TMDB id, its IMDb id, or else its name and year.
    static func match(_ item: DiscoveryItem, among candidates: [PlexMetadata]) -> PlexMetadata? {
        let titles = candidates.filter { $0.mediaType == item.kind.plexType }
        if let tmdb = item.ids.tmdb, let exact = titles.first(where: { $0.externalIDs.tmdb == tmdb }) { return exact }
        if let imdb = item.ids.imdb, let exact = titles.first(where: { $0.externalIDs.imdb == imdb }) { return exact }
        return titles.first {
            $0.title.caseInsensitiveCompare(item.title) == .orderedSame && (item.year == nil || $0.year == item.year)
        }
    }

    static func key(for item: DiscoveryItem) -> String {
        let identifier = item.ids.tmdb.map(String.init) ?? item.ids.trakt.map(String.init) ?? item.ids.slug ?? item.title
        return "\(item.kind.rawValue)/\(identifier)"
    }

    static func mapKey(kind: DiscoveryKind, tmdb: Int) -> String {
        "\(kind.rawValue)/\(tmdb)"
    }

    /// One title of Seerr's media map, keyed the way a discovery item asks for it.
    static func mapping(_ media: SeerrMediaInfo) -> (key: String, value: DiscoveryAvailability)? {
        guard let tmdb = media.tmdbId, let type = media.mediaType, let seerrKind = SeerrMediaKind(rawValue: type) else { return nil }
        let kind: DiscoveryKind = seerrKind == .movie ? .movie : .show
        let availability = SeerrAvailability(media: media)
        if let ratingKey = media.ratingKey, availability == .available || availability == .partiallyAvailable {
            return (mapKey(kind: kind, tmdb: tmdb), .onServer(ratingKey: ratingKey))
        }
        return (mapKey(kind: kind, tmdb: tmdb), .inSeerr(availability))
    }

    static func availability(of state: SeerrTitleState) -> DiscoveryAvailability {
        if let ratingKey = state.ratingKey, state.availability == .available || state.availability == .partiallyAvailable {
            return .onServer(ratingKey: ratingKey)
        }
        return .inSeerr(state.availability)
    }
}
