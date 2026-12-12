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
/// same title share one lookup. A fresh ask goes to Seerr title by title and puts a title Seerr cannot name a rating key for
/// to the server itself, so a title that has just landed is never answered as one the library lacks.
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

    /// Where `item` stands, from the cache while fresh, else answered by Seerr or the Plex server. Never throws. A `fresh`
    /// ask skips both caches, asks Seerr title by title with its own refresh, and confirms with the server any title Seerr
    /// does not name a rating key for, which is what a tap on a card deciding which page to open needs. Only the lookup still
    /// registered for the title when it answers is kept: one overtaken by an invalidation, a forget or a fresher ask is not.
    package func availability(for item: DiscoveryItem, api: APIClient, fresh: Bool = false) async -> DiscoveryAvailability {
        let key = Self.key(for: item)
        if !fresh, let entry = states[key], Date().timeIntervalSince(entry.at) < entry.lifetime { return SeerrArrivals.shared.fuse(entry.value, for: item) }
        if !fresh, let running = tasks[key] { return SeerrArrivals.shared.fuse(await running.value.0, for: item) }
        let task = Task { await self.resolve(item, api: api, fresh: fresh) }
        tasks[key] = task
        let answer = await task.value
        if tasks[key] == task {
            tasks[key] = nil
            states[key] = (answer.0, Date(), answer.1)
        }
        return SeerrArrivals.shared.fuse(answer.0, for: item)
    }

    /// The answer kept for `item` while it is still fresh, so a card can draw its badge in the first pass.
    package func cached(for item: DiscoveryItem) -> DiscoveryAvailability? {
        guard let entry = states[Self.key(for: item)], Date().timeIntervalSince(entry.at) < entry.lifetime else { return nil }
        return SeerrArrivals.shared.fuse(entry.value, for: item)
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

    private func resolve(_ item: DiscoveryItem, api: APIClient, fresh: Bool) async -> (DiscoveryAvailability, TimeInterval) {
        guard account.isConnected else { return await serverAvailability(item, api: api) }
        guard let tmdb = item.ids.tmdb else {
            return fresh ? await serverAvailability(item, api: api) : (.unknown, Self.seerrLifetime)
        }
        if !fresh, !forced.contains(Self.key(for: item)), let map = await mediaMap() {
            let mapped = map[Self.mapKey(kind: item.kind, tmdb: tmdb)] ?? .unknown
            let answer = await keyed(mapped, item: item, api: api, confirms: false)
            return (answer, Self.cacheLifetime(of: answer))
        }
        guard let state = try? await titles.state(tmdbID: tmdb, kind: item.kind.seerrKind, refresh: fresh) else {
            return (.unknown, Self.seerrLifetime)
        }
        let answer = await keyed(Self.availability(of: state), item: item, api: api, confirms: fresh)
        return (answer, Self.cacheLifetime(of: answer))
    }

    /// A Seerr answer that names the server but not the rating key under it, or a fresh ask that found nothing, is put to
    /// the server itself: only its own match proves the title can be opened in Crucible.
    private func keyed(
        _ answer: DiscoveryAvailability,
        item: DiscoveryItem,
        api: APIClient,
        confirms: Bool
    ) async -> DiscoveryAvailability {
        guard answer.ratingKey == nil, confirms || answer.isOnServer else { return answer }
        guard let ratingKey = await Self.serverMatch(item, api: api) else { return answer }
        return .onServer(ratingKey: ratingKey)
    }

    /// A title Seerr says the server has but cannot name a key for is asked about again soon, since the library's own
    /// scan is what settles it; everything else keeps Seerr's own lifetime.
    private static func cacheLifetime(of answer: DiscoveryAvailability) -> TimeInterval {
        answer.isOnServer && answer.ratingKey == nil ? plexLifetime : seerrLifetime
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

    /// The rating key the server holds `item` under, by its ids or its name and year.
    static func serverMatch(_ item: DiscoveryItem, api: APIClient) async -> String? {
        guard let container = try? await api.requestContainer(.search(query: item.title)) else { return nil }
        let candidates = (container.Hub ?? []).flatMap { $0.Metadata ?? [] }
        return match(item, among: candidates)?.ratingKey
    }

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
