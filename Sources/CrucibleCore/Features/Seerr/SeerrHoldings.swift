import Foundation
import MidgarCore

/// A show Seerr says the server has, as the Requests screen checks it: Seerr's number for it and the Plex key it plays under.
package struct SeerrHeldShow: Hashable, Sendable {
    package let tmdbID: Int
    package let ratingKey: String

    package init(tmdbID: Int, ratingKey: String) {
        self.tmdbID = tmdbID
        self.ratingKey = ratingKey
    }
}

/// What a request or a show still lacks of what has aired: whole seasons, and episodes of seasons the server has.
package struct SeerrLacking: Equatable, Sendable {
    package var seasons: [Int] = []
    package var episodes: [SeerrMissingEpisode] = []

    package init(seasons: [Int] = [], episodes: [SeerrMissingEpisode] = []) {
        self.seasons = seasons
        self.episodes = episodes
    }

    package var isEmpty: Bool { seasons.isEmpty && episodes.isEmpty }

    /// Every season something is missing from, for asking which downloads would fill it.
    package var affectedSeasons: [Int] { Set(seasons + episodes.map(\.season)).sorted() }

    /// "Season 1 · Episode 12", "Season 1 · 5 episodes, Seasons 3–4", or nil when nothing is missing.
    package var detail: String? {
        guard !isEmpty else { return nil }
        let partial = Dictionary(grouping: episodes, by: \.season).sorted { $0.key < $1.key }.map { SeerrCopy.missing(season: $0, episodes: $1.map(\.episode)) }
        return (partial + [SeerrCopy.seasons(seasons)].compactMap { $0 }).joined(separator: ", ")
    }
}

/// What the Plex server really has of a show, read from its own episodes and held against what Plex's catalogue says has
/// aired. Seerr compares episode counts, so it calls a season with a double episode split in two, or one still airing,
/// partly there for good, and it never closes a report whose episode arrived; the lists correct it with this.
package struct SeerrHoldings: Equatable, Sendable {
    package enum Standing: Equatable, Sendable {
        /// Everything that has aired is on the server.
        case whole
        case partial([SeerrMissingEpisode])
        /// It has aired and the server has none of it.
        case absent
        /// The catalogue does not list it, numbers it differently or could not be asked, or it has not aired.
        case unknown
    }

    private let owned: [Int: Set<Int>]
    private let gaps: ShowGaps

    package init(owned: [Int: Set<Int>], gaps: ShowGaps) {
        self.owned = owned
        self.gaps = gaps
    }

    package func has(season: Int, episode: Int) -> Bool {
        owned[season]?.contains(episode) == true
    }

    package func standing(ofSeason number: Int) -> Standing {
        guard owned[number]?.isEmpty == false else {
            return gaps.season(id: MissingSeason.id(number)) == nil ? .unknown : .absent
        }
        guard gaps.compared.contains(number) else { return .unknown }
        let missing = gaps.missing(inSeason: number).map(SeerrMissingEpisode.init)
        return missing.isEmpty ? .whole : .partial(missing)
    }

    /// The aired episodes the server lacks, of the seasons whose episodes are known.
    package var missingEpisodes: [SeerrMissingEpisode] {
        gaps.episodes.sorted { $0.key < $1.key }.flatMap { $0.value.map(SeerrMissingEpisode.init) }
    }

    /// Where a request for `seasons` stands by what is on the server, and what it still lacks; nil when any of them cannot be
    /// told, so Seerr's word stands.
    package func verdict(on seasons: [Int]) -> (availability: SeerrAvailability, lacking: SeerrLacking)? {
        guard !seasons.isEmpty else { return nil }
        var lacking = SeerrLacking()
        var hasAny = false
        for season in seasons.sorted() {
            switch standing(ofSeason: season) {
            case .whole: hasAny = true
            case .partial(let missing):
                hasAny = true
                lacking.episodes += missing
            case .absent: lacking.seasons.append(season)
            case .unknown: return nil
            }
        }
        guard hasAny else { return (.approved, SeerrLacking()) }
        return (lacking.isEmpty ? .available : .partiallyAvailable, lacking)
    }

    /// Reads what the server has of `show`, or nil when Plex cannot be asked or keeps another title under that key.
    @MainActor
    package static func read(_ show: SeerrHeldShow, api: APIClient) async -> SeerrHoldings? {
        async let record = api.requestContainer(.metadata(ratingKey: show.ratingKey))
        async let leaves = api.requestContainer(.folderPath("/library/metadata/\(show.ratingKey)/allLeaves"))
        do {
            guard let item = try await record.Metadata?.first, item.externalIDs.tmdb.map({ $0 == show.tmdbID }) ?? true else { return nil }
            let episodes = try await leaves.Metadata ?? []
            var owned: [Int: Set<Int>] = [:]
            for episode in episodes where episode.mediaType == "episode" {
                guard let season = episode.parentIndex, let number = episode.index else { continue }
                owned[season, default: []].insert(number)
            }
            guard !owned.isEmpty else { return nil }
            let gaps = await ShowGapsCenter.shared.gaps(show: item, serverEpisodes: episodes, check: .live(api: api))
            return SeerrHoldings(owned: owned, gaps: gaps ?? .none)
        } catch {
            MidgarLog.notice("Seerr: show \(show.tmdbID) not checked on the server: \(error.localizedDescription)", category: .seerr)
            return nil
        }
    }
}

extension SeerrMissingEpisode {
    init(_ missing: MissingEpisode) {
        self.init(season: missing.season, episode: missing.episode, title: missing.title)
    }
}

/// The Requests screen's list: the requests and the reports of missing episodes, each corrected by what the server really
/// has once that is known. Until then a show's request says it is being checked and its reports wait, so nothing untrue is
/// ever shown first.
package struct SeerrRequestBoard: Equatable, Sendable {
    private enum Answer: Equatable, Sendable {
        case found(SeerrHoldings)
        case unanswered
    }

    private let listed: [SeerrRequestEntry]
    private let reported: [SeerrMissingReportEntry]
    private var answers: [SeerrHeldShow: Answer] = [:]
    package private(set) var entries: [SeerrRequestEntry] = []
    package private(set) var reports: [SeerrMissingReportEntry] = []

    package init(entries: [SeerrRequestEntry] = [], reports: [SeerrMissingReportEntry] = []) {
        listed = entries
        reported = reports
        rebuild()
    }

    /// The shows whose episodes decide what the list says.
    package var shows: Set<SeerrHeldShow> {
        Set(listed.compactMap(\.heldShow) + reported.compactMap(\.heldShow))
    }

    /// Whether some show's answer is still awaited.
    package var isChecking: Bool { shows.contains { answers[$0] == nil } }

    package var isEmpty: Bool { entries.isEmpty && reports.isEmpty }

    /// Takes what the server has of `show`; nil, when it could not be read, keeps an earlier answer or leaves Seerr's word.
    package mutating func settle(_ show: SeerrHeldShow, with holdings: SeerrHoldings?) {
        if let holdings {
            answers[show] = .found(holdings)
        } else if answers[show] == nil {
            answers[show] = .unanswered
        }
        rebuild()
    }

    /// Lays the torrent client's downloads over the list, as they stand now.
    @MainActor
    package mutating func fuse(with arrivals: SeerrArrivals = .shared) {
        entries = entries.map { $0.fused(with: arrivals) }
        reports = reports.map { $0.fused(with: arrivals) }
    }

    private mutating func rebuild() {
        entries = listed.map { entry in
            guard let show = entry.heldShow else { return entry }
            switch answers[show] {
            case .found(let holdings): return entry.checked(against: holdings)
            case .unanswered: return entry
            case nil: return entry.awaitingCheck()
            }
        }
        reports = reported.compactMap { report in
            guard let show = report.heldShow else { return report }
            switch answers[show] {
            case .found(let holdings): return report.checked(against: holdings)
            case .unanswered: return report
            case nil: return nil
            }
        }
    }
}

extension SeerrRequests {
    /// Loads the list and hands it to `update` at once, then again as each show's episodes are read from `api`'s server. What
    /// was read of a show before shows right away while it is read again.
    package func board(scope: Scope, pendingOnly: Bool = false, api: APIClient, update: @MainActor (SeerrRequestBoard) -> Void) async throws {
        async let reported = pendingOnly ? [] : missingReports(scope: scope)
        let entries = try await load(scope: scope, pendingOnly: pendingOnly)
        var board = SeerrRequestBoard(entries: entries, reports: await reported)
        let shows = board.shows
        for show in shows {
            if let known = known(show, api: api) { board.settle(show, with: known) }
        }
        board.fuse()
        try Task.checkCancellation()
        update(board)
        await withTaskGroup(of: (SeerrHeldShow, SeerrHoldings?).self) { group in
            for show in shows {
                group.addTask { (show, await SeerrHoldings.read(show, api: api)) }
            }
            for await (show, found) in group {
                guard !Task.isCancelled else { return }
                if let found { remember(found, of: show, api: api) }
                board.settle(show, with: found)
                board.fuse()
                update(board)
            }
        }
        try Task.checkCancellation()
    }
}
