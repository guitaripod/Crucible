import Foundation
import MidgarCore

/// A show the viewer has watched to the end of what the server has, whose next episode has aired but is not on it: the
/// card Up Next ends with, dimmed, until the server gets the episode.
package struct MissingNext: Codable, Hashable, Sendable, Identifiable {
    package let showRatingKey: String
    package let showTitle: String
    package let showGuid: String?
    package let posterPath: String?
    package let artPath: String?
    package let season: Int
    package let episode: Int
    package let title: String?
    package let airDate: String?
    /// The server's key for the season the episode belongs to when the server has that season, so the show opens on it.
    package let seasonRatingKey: String?

    package init(
        showRatingKey: String, showTitle: String, showGuid: String?, posterPath: String?, artPath: String?,
        season: Int, episode: Int, title: String?, airDate: String?, seasonRatingKey: String?
    ) {
        self.showRatingKey = showRatingKey
        self.showTitle = showTitle
        self.showGuid = showGuid
        self.posterPath = posterPath
        self.artPath = artPath
        self.season = season
        self.episode = episode
        self.title = title
        self.airDate = airDate
        self.seasonRatingKey = seasonRatingKey
    }

    package var id: String { "missingNext.\(showRatingKey)" }

    /// "S3 · E5 · Not on your server".
    package var caption: String {
        HomeFormat.episodeLine(season: season, episode: episode, tail: ShowGapsCopy.notOnServer)
    }

    /// The season the show page opens on: the server's when it has it, else the one it lacks.
    package var initialSeasonKey: String {
        seasonRatingKey ?? MissingSeason.id(season)
    }

    /// The show as a Plex-shaped title, for the request sheet.
    package var showMetadata: PlexMetadata {
        PlexMetadata(
            ratingKey: showRatingKey, key: "/library/metadata/\(showRatingKey)", type: "show", title: showTitle,
            grandparentTitle: nil, grandparentRatingKey: nil, grandparentThumb: nil, grandparentArt: nil, parentTitle: nil,
            parentRatingKey: nil, parentThumb: nil, parentIndex: nil, index: nil, year: nil, summary: nil, tagline: nil,
            contentRating: nil, studio: nil, rating: nil, audienceRating: nil, duration: nil, viewOffset: nil, viewCount: nil,
            lastViewedAt: nil, viewedAt: nil, accountID: nil, deviceID: nil, addedAt: nil, originallyAvailableAt: nil, thumb: posterPath,
            art: artPath, leafCount: nil, viewedLeafCount: nil, childCount: nil, librarySectionID: nil, librarySectionTitle: nil,
            Genre: nil, Role: nil, Director: nil, Writer: nil, Media: nil, Marker: nil, Related: nil,
            guid: showGuid
        )
    }
}

/// Finds the next aired episode the server lacks for shows the viewer is caught up on. The server's own episodes say where
/// the viewer is (its newest episode watched means caught up); Plex's catalogue says what aired after it, looking at that
/// season and the next one only.
package struct MissingNextCheck: Sendable {
    /// What one look at a show found: the episode it lacks, or else the day the catalogue says the next one airs.
    package struct Look: Sendable, Equatable {
        package var found: MissingNext?
        package var airs: String?

        package init(found: MissingNext? = nil, airs: String? = nil) {
            self.found = found
            self.airs = airs
        }
    }

    package var fetchLeaves: @Sendable (String) async throws -> [PlexMetadata]
    package var fetchChildren: @Sendable (String) async throws -> [PlexMetadata]
    /// The show itself, for its Plex guid when its episodes do not carry it.
    package var fetchShow: @Sendable (String) async throws -> PlexMetadata?
    /// The server's shows the viewer watched lately on any client, the most recently watched first.
    package var fetchWatchedShows: @Sendable () async throws -> [String]

    /// The most shows one look goes through, most recently watched first.
    package static let maxShows = 12
    /// How far back the server's watch history counts a show as followed, as Plex's relative filter writes it.
    package static let watchedWithin = "-60d"

    package init(
        fetchLeaves: @escaping @Sendable (String) async throws -> [PlexMetadata],
        fetchChildren: @escaping @Sendable (String) async throws -> [PlexMetadata],
        fetchShow: @escaping @Sendable (String) async throws -> PlexMetadata? = { _ in nil },
        fetchWatchedShows: @escaping @Sendable () async throws -> [String] = { [] }
    ) {
        self.fetchLeaves = fetchLeaves
        self.fetchChildren = fetchChildren
        self.fetchShow = fetchShow
        self.fetchWatchedShows = fetchWatchedShows
    }

    package static func live(api: APIClient) -> MissingNextCheck {
        MissingNextCheck(
            fetchLeaves: { try await api.requestContainer(.folderPath("/library/metadata/\($0)/allLeaves")).Metadata ?? [] },
            fetchChildren: WatchlistReleaseCheck.live(api: api).fetchChildren,
            fetchShow: { try await api.requestContainer(.metadata(ratingKey: $0)).Metadata?.first },
            fetchWatchedShows: { try await watchedShows(api: api) }
        )
    }

    /// The shows of every visible show library watched in the last two months, by anyone signed in as this viewer on any
    /// client, merged across libraries by when each was last watched.
    private static func watchedShows(api: APIClient) async throws -> [String] {
        let excluded = await MainActor.run { LibraryVisibility.excluded }
        let libraries = (try await api.requestContainer(.sections).Directory ?? [])
            .compactMap { $0.type == "show" ? $0.key : nil }
            .filter { !excluded.contains(Int($0) ?? -1) }
        let shows = try await withThrowingTaskGroup(of: [PlexMetadata].self) { group in
            for library in libraries {
                group.addTask {
                    try await api.requestContainer(.sectionItems(
                        sectionId: library, sort: "lastViewedAt:desc", size: maxShows,
                        filters: ["type": "2", "lastViewedAt>>": watchedWithin]
                    )).Metadata ?? []
                }
            }
            return try await group.reduce(into: [PlexMetadata]()) { $0 += $1 }
        }
        return shows.sorted { ($0.lastViewedAt ?? 0) > ($1.lastViewedAt ?? 0) }.compactMap(\.ratingKey)
    }

    /// What `shows` (server rating keys) are missing next, the day each show without one has its next episode coming, and
    /// the shows that could not be asked about.
    package func run(shows: [String], now: Date, calendar: Calendar = .current) async -> (found: [MissingNext], airs: [String: String], unknown: Set<String>) {
        var found = [MissingNext]()
        var airs = [String: String]()
        var unknown = Set<String>()
        await withTaskGroup(of: (key: String, look: Look, failed: Bool).self) { group in
            for key in shows.prefix(Self.maxShows) {
                group.addTask {
                    do {
                        return (key, try await look(at: key, now: now, calendar: calendar), false)
                    } catch {
                        MidgarLog.notice("Missing next: could not look at show \(key): \(error.localizedDescription)", category: .networking)
                        return (key, Look(), true)
                    }
                }
            }
            for await answer in group {
                if let next = answer.look.found { found.append(next) }
                if let day = answer.look.airs { airs[answer.key] = day }
                if answer.failed { unknown.insert(answer.key) }
            }
        }
        let order = Dictionary(shows.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        return (found.sorted { (order[$0.showRatingKey] ?? .max) < (order[$1.showRatingKey] ?? .max) }, airs, unknown)
    }

    func look(at showKey: String, now: Date, calendar: Calendar) async throws -> Look {
        let leaves = try await fetchLeaves(showKey).filter { $0.mediaType == "episode" && ($0.parentIndex ?? 0) > 0 && $0.index != nil }
        guard let newest = leaves.max(by: { ($0.parentIndex ?? 0, $0.index ?? 0) < ($1.parentIndex ?? 0, $1.index ?? 0) }),
              newest.isWatched, let lastSeason = newest.parentIndex, let lastEpisode = newest.index else { return Look() }
        let showGuid: String?
        if let carried = newest.grandparentGuid {
            showGuid = carried
        } else {
            showGuid = try await fetchShow(showKey)?.guid
        }
        guard let guid = showGuid, let key = WatchlistService.discoverKey(fromGuid: guid) else { return Look() }
        let seasons = try await fetchChildren(key)
            .filter { $0.mediaType == "season" && ($0.index ?? 0) >= lastSeason }
            .sorted { ($0.index ?? 0) < ($1.index ?? 0) }
        guard let current = seasons.first(where: { $0.index == lastSeason }) else { return Look() }
        let currentChildren = try await fetchChildren(current.id)
        guard currentChildren.contains(where: { $0.mediaType == "episode" && $0.index == lastEpisode }) else {
            MidgarLog.notice("Missing next: \(guid) is numbered differently on the server", category: .networking)
            return Look()
        }
        let found: (season: Int, episode: MissingEpisode)
        if let next = MissingEpisode.aired(currentChildren, season: lastSeason, now: now, calendar: calendar).first(where: { $0.episode > lastEpisode }) {
            found = (lastSeason, next)
        } else if let comingThisSeason = Self.firstUpcoming(currentChildren, after: lastEpisode, now: now, calendar: calendar) {
            return Look(airs: comingThisSeason)
        } else {
            guard let following = seasons.first(where: { ($0.index ?? 0) > lastSeason }), let number = following.index else { return Look() }
            if let premiere = following.originallyAvailableAt, let days = AirDate.daysAgo(premiere, now: now, calendar: calendar), days < 0 {
                return Look(airs: premiere)
            }
            let followingChildren = try await fetchChildren(following.id)
            guard let first = MissingEpisode.aired(followingChildren, season: number, now: now, calendar: calendar).first else {
                return Look(airs: Self.firstUpcoming(followingChildren, after: 0, now: now, calendar: calendar))
            }
            found = (number, first)
        }
        return Look(found: MissingNext(
            showRatingKey: showKey, showTitle: newest.grandparentTitle ?? newest.title, showGuid: guid,
            posterPath: newest.grandparentThumb, artPath: newest.grandparentArt,
            season: found.season, episode: found.episode.episode, title: found.episode.title, airDate: found.episode.airDate,
            seasonRatingKey: found.season == lastSeason ? newest.parentRatingKey : nil
        ))
    }

    /// The earliest air day the catalogue gives an episode after `episode` that has not aired yet.
    private static func firstUpcoming(_ children: [PlexMetadata], after episode: Int, now: Date, calendar: Calendar) -> String? {
        children
            .filter { $0.mediaType == "episode" && ($0.index ?? 0) > episode }
            .compactMap { item -> (days: Int, date: String)? in
                guard let date = item.originallyAvailableAt, let days = AirDate.daysAgo(date, now: now, calendar: calendar), days < 0 else { return nil }
                return (days, date)
            }
            .max { $0.days < $1.days }?
            .date
    }
}

/// What the looks at the shows the viewer is caught up on found, for whoever is watching on this server. A show is looked at
/// again once its last look is an hour old, on the day the catalogue said its next episode airs, or on a pull to refresh, so
/// a newly finished show is looked at on the next Home load without the others; a show the server lists a next episode for
/// again leaves at once.
@MainActor
package final class UpNextGaps {
    package static let shared = UpNextGaps(defaults: .standard)

    package static let storageKey = "upNextGaps.v2"
    package static let freshness: TimeInterval = 3_600

    private struct State: Codable {
        var owner: String
        var checked: [String: Date]
        var entries: [MissingNext]
        var airs: [String: String]?
    }

    private let defaults: UserDefaults
    private var state: State?
    private var running: (owner: String, task: Task<Void, Never>)?
    private var observers = [UUID: @MainActor () -> Void]()

    package init(defaults: UserDefaults) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey) {
            state = try? JSONDecoder().decode(State.self, from: data)
        }
    }

    /// The shows to look at: those the viewer finished an episode of lately that the server lists nothing next for
    /// (`nextUp`, its Continue Watching and On Deck).
    nonisolated package static func candidates(followed: [String], nextUp: [PlexMetadata]) -> [String] {
        let listed = shows(in: nextUp)
        var seen = Set<String>()
        return followed.filter { !listed.contains($0) && seen.insert($0).inserted }
    }

    /// The cards for `owner`, without a show the server lists something next for again (`nextUp`), such as the episode
    /// having arrived.
    package func entries(for owner: String? = WatchlistReleases.currentOwner, nextUp: [PlexMetadata] = []) -> [MissingNext] {
        guard let owner, let state, state.owner == owner else { return [] }
        let listed = Self.shows(in: nextUp)
        return state.entries.filter { !listed.contains($0.showRatingKey) }
    }

    /// The shows the episodes, seasons and shows of `items` belong to.
    nonisolated private static func shows(in items: [PlexMetadata]) -> Set<String> {
        Set(items.compactMap { item in
            switch item.mediaType {
            case "episode": item.grandparentRatingKey
            case "season": item.parentRatingKey
            case "show": item.ratingKey
            default: nil
            }
        })
    }

    /// Looks at the shows the viewer follows, on this device (`followed`) or on any client by the server's watch history,
    /// that the server lists nothing next for (`nextUp`).
    package func refresh(api: APIClient, followed: [String], nextUp: [PlexMetadata], force: Bool = false, now: Date = Date()) async {
        guard let owner = WatchlistReleases.currentOwner else { return }
        await refresh(owner: owner, check: .live(api: api), followed: followed, nextUp: nextUp, force: force, now: now)
    }

    package func refresh(
        owner: String, check: MissingNextCheck, followed: [String], nextUp: [PlexMetadata], force: Bool, now: Date, calendar: Calendar = .current
    ) async {
        let watched: [String]
        do {
            watched = try await check.fetchWatchedShows()
        } catch {
            MidgarLog.notice("Missing next: could not read the server's watched shows: \(error.localizedDescription)", category: .networking)
            watched = []
        }
        guard !Task.isCancelled else { return }
        await refresh(owner: owner, check: check, candidates: Self.candidates(followed: watched + followed, nextUp: nextUp), force: force, now: now, calendar: calendar)
    }

    package func refresh(owner: String, check: MissingNextCheck, candidates: [String], force: Bool, now: Date, calendar: Calendar = .current) async {
        if let running, running.owner != owner {
            running.task.cancel()
            self.running = nil
        }
        if let running { await running.task.value }
        let shows = Array(candidates.prefix(MissingNextCheck.maxShows))
        var current = state?.owner == owner ? state ?? State(owner: owner, checked: [:], entries: []) : State(owner: owner, checked: [:], entries: [])
        let wanted = Set(shows)
        current.checked = current.checked.filter { wanted.contains($0.key) }
        current.entries = current.entries.filter { wanted.contains($0.showRatingKey) }
        current.airs = current.airs?.filter { wanted.contains($0.key) }
        let due = shows.filter { show in
            guard !force, let checked = current.checked[show] else { return true }
            if let day = current.airs?[show], let days = AirDate.daysAgo(day, now: now, calendar: calendar), days >= 0 { return true }
            return now.timeIntervalSince(checked) >= Self.freshness || now < checked
        }
        guard !due.isEmpty else {
            adopt(current)
            return
        }
        let base = current
        let task = Task { @MainActor [weak self] in
            let (found, airs, unknown) = await check.run(shows: due, now: now, calendar: calendar)
            guard !Task.isCancelled, let self else { return }
            var updated = base
            let looked = Set(due).subtracting(unknown)
            updated.entries = base.entries.filter { !looked.contains($0.showRatingKey) } + found
            updated.airs = (base.airs ?? [:]).filter { !looked.contains($0.key) }.merging(airs) { _, new in new }
            for show in looked { updated.checked[show] = now }
            let order = Dictionary(shows.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
            updated.entries.sort { (order[$0.showRatingKey] ?? .max) < (order[$1.showRatingKey] ?? .max) }
            MidgarLog.info("Missing next: looked at \(looked.count) of \(shows.count) shows, \(found.count) found, \(unknown.count) unanswered", category: .networking)
            adopt(updated)
        }
        running = (owner, task)
        await task.value
        if running?.task == task { running = nil }
    }

    package func reset() {
        running?.task.cancel()
        running = nil
        state = nil
        defaults.removeObject(forKey: Self.storageKey)
        notify()
    }

    @discardableResult
    package func addObserver(_ handler: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    package func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    private func adopt(_ new: State) {
        let changed = new.entries != state?.entries || new.owner != state?.owner
        guard changed || new.checked != state?.checked || new.airs != state?.airs else { return }
        state = new
        if let data = try? JSONEncoder().encode(new) { defaults.set(data, forKey: Self.storageKey) }
        if changed { notify() }
    }

    private func notify() {
        observers.values.forEach { $0() }
    }
}
