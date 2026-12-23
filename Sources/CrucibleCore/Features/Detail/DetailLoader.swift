import Foundation
import MidgarCore

/// Messages for a detail screen whose item the server no longer has.
package enum DetailMessage {
    package static let itemUnavailable = String(localized: "This item is no longer available on the server.")
    package static let showUnavailable = String(localized: "This show is no longer available on the server.")
}

/// Loads the movie or episode behind a detail screen.
package enum MovieDetailLoader {
    /// Fetches the item's metadata with markers and related titles. Returns nil when the server no
    /// longer has it; throws on a failed request and `CancellationError` when the task was cancelled.
    package static func load(
        api: APIClient,
        ratingKey: String,
        showRatingKey: String? = nil,
        seasonRatingKey: String? = nil
    ) async throws -> MovieDetailModel? {
        let overlay = await PlaybackOverlay.begin()
        let container = try await api.requestContainer(.metadata(ratingKey: ratingKey))
        try Task.checkCancellation()
        guard let item = container.Metadata?.first else { return nil }
        return MovieDetailModel(item: item.applying(await overlay.titles()), showRatingKey: showRatingKey, seasonRatingKey: seasonRatingKey)
    }

    /// The episode after `ratingKey` within the season `seasonKey`; nil at the end of the season.
    package static func nextEpisode(after ratingKey: String, inSeason seasonKey: String, api: APIClient) async throws -> PlexMetadata? {
        MovieDetailModel.nextEpisode(after: ratingKey, in: try await seasonEpisodes(seasonKey, api: api))
    }

    /// The episodes of the season `seasonKey` that the app can play, in the server's order.
    package static func seasonEpisodes(_ seasonKey: String, api: APIClient) async throws -> [PlexMetadata] {
        let overlay = await PlaybackOverlay.begin()
        let container = try await api.requestContainer(.children(ratingKey: seasonKey))
        let left = await overlay.titles()
        return IncompatibleTitles.shown(container.Metadata ?? []).map { $0.applying(left) }
    }
}

/// Loads the show, its seasons and episodes behind a show detail screen.
package enum ShowDetailLoader {
    /// Fetches the show, its seasons and every episode of the show, all at once. Returns nil when the server no longer has the
    /// show; throws on a failed show or season request and `CancellationError` when the task was cancelled. The selected
    /// season is listed out of every episode, and only asked for by itself when those did not arrive or hold none of it: a
    /// season that then fails shows no episodes, and up next falls back to the season.
    /// A season picked while the load was in flight wins, with its own episodes. What the viewer just watched here is laid over
    /// an answer from before the server heard of it (`PlaybackOverlay`).
    ///
    /// `onShow` runs as soon as the show itself arrives, so the screen can set its title and artwork
    /// while seasons are still loading. `selectedSeasonKey` is read once the seasons have arrived so a
    /// season picked meanwhile is honoured.
    package static func load(
        api: APIClient,
        showRatingKey: String,
        initialSeasonKey: String?,
        selectedSeasonKey: @MainActor () -> String?,
        onShow: @MainActor (PlexMetadata) -> Void
    ) async throws -> ShowDetailModel? {
        let overlay = await PlaybackOverlay.begin()
        async let showRequest = api.requestContainer(.metadata(ratingKey: showRatingKey))
        async let seasonsRequest = api.requestContainer(.children(ratingKey: showRatingKey))
        async let leavesRequest = try? api.requestContainer(.folderPath("/library/metadata/\(showRatingKey)/allLeaves"))

        let show = try await showRequest.Metadata?.first
        try Task.checkCancellation()
        guard let show else { return nil }
        await onShow(show)

        let seasons = (try await seasonsRequest.Metadata ?? []).filter { $0.mediaType == "season" }
        let allEpisodes = (await leavesRequest)?.Metadata?.filter { $0.mediaType == "episode" } ?? []
        try Task.checkCancellation()

        let essentials = await EssentialsCenter.shared.plan(show: show, episodes: allEpisodes)
        var model = ShowDetailModel(show: show, seasons: seasons, allEpisodes: allEpisodes, essentials: essentials)
        var picked = await selectedSeasonKey()
        while true {
            let selected = ShowDetailModel.resolvedSeasonKey(
                current: picked,
                seasons: seasons,
                preferred: initialSeasonKey,
                upNext: model.applying(await overlay.titles()).upNext
            )
            if let selected { model = try await model.listingSeason(selected, api: api) }
            let latest = await selectedSeasonKey()
            guard let latest, latest != picked, latest != selected, seasons.contains(where: { $0.id == latest }) else { break }
            picked = latest
        }
        return model.applying(await overlay.titles())
    }

    /// How fetching one season's episodes ended: with episodes (possibly none), with a failed request, or cancelled.
    package enum SeasonResult: Sendable {
        case loaded([PlexMetadata])
        case failed
        case cancelled
    }

    /// The episodes of one season. A failed request is logged and reported as `.failed`, which a
    /// screen can tell apart from a season that genuinely has no episodes.
    package static func loadSeason(_ seasonKey: String, api: APIClient) async -> SeasonResult {
        do {
            let overlay = await PlaybackOverlay.begin()
            let container = try await api.requestContainer(.children(ratingKey: seasonKey))
            let left = await overlay.titles()
            guard !Task.isCancelled else { return .cancelled }
            return .loaded(IncompatibleTitles.shown(container.Metadata ?? []).map { $0.applying(left) })
        } catch {
            guard !Task.isCancelled else { return .cancelled }
            MidgarLog.error("Season load failed ratingKey=\(seasonKey): \(error.localizedDescription)", category: .networking)
            return .failed
        }
    }

    /// The episodes of one season. A failed request is logged and yields no episodes; nil means the task was cancelled.
    package static func episodes(inSeason seasonKey: String, api: APIClient) async -> [PlexMetadata]? {
        switch await loadSeason(seasonKey, api: api) {
        case .loaded(let episodes): return episodes
        case .failed: return []
        case .cancelled: return nil
        }
    }
}

extension ShowDetailModel {
    /// The same screen on the season `key`, its episodes taken from the whole show or, failing that, asked for.
    fileprivate func listingSeason(_ key: String, api: APIClient) async throws -> ShowDetailModel {
        if let known = knownEpisodes(inSeason: key) { return selectingSeason(key).replacingEpisodes(known) }
        switch await ShowDetailLoader.loadSeason(key, api: api) {
        case .loaded(let loaded): return selectingSeason(key).replacingEpisodes(loaded)
        case .failed: return selectingSeason(key).failingEpisodes()
        case .cancelled: throw CancellationError()
        }
    }
}
