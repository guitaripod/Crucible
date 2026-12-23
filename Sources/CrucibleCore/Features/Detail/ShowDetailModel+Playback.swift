import Foundation

/// The show page after a sitting: what was watched is marked without asking the server, and the cursor has an episode to go to.
extension ShowDetailModel {
    /// The same screen as the server will describe it once it has heard where each of `left` was left: the episodes, and the
    /// watched counts of their seasons and of the show.
    package func applying(_ left: [LeftTitle]) -> ShowDetailModel {
        let keys = Set(left.map(\.ratingKey))
        guard !keys.isDisjoint(with: knownEpisodes.lazy.map(\.id)) else { return self }
        let updated = knownEpisodes.map { $0.applying(left) }
        let finished = zip(knownEpisodes, updated).filter { !$0.isWatched && $1.isWatched }.map(\.1)
        var perSeason: [String: Int] = [:]
        for episode in finished {
            guard let key = seasonKey(of: episode) else { continue }
            perSeason[key, default: 0] += 1
        }
        return ShowDetailModel(
            show: show.withMoreWatched(finished.count),
            seasons: seasons.map { $0.withMoreWatched(perSeason[$0.id] ?? 0) },
            selectedSeasonKey: selectedSeasonKey,
            episodes: episodes.map { $0.applying(left) },
            allEpisodes: allEpisodes.map { $0.applying(left) },
            episodesFailed: episodesFailed,
            essentials: essentials,
            gaps: gaps
        )
    }

    /// The episode the cursor belongs on for a viewer who left the player on `left` (`LeftTitle.target`). Nil when this show has
    /// no such episode.
    package func landingEpisode(for left: LeftTitle) -> PlexMetadata? {
        guard let own = knownEpisodes.first(where: { $0.id == left.ratingKey }) else { return nil }
        let target = left.target(among: knownEpisodes, hidden: essentials?.hiddenKeys ?? [])
        return knownEpisodes.first { $0.id == target?.id } ?? own
    }

    /// The same screen on the season `episode` is in, listing it at once from what is already known.
    package func showingSeason(of episode: PlexMetadata) -> ShowDetailModel {
        guard let key = seasonKey(of: episode), key != selectedSeasonKey, let known = knownEpisodes(inSeason: key) else { return self }
        return selectingSeason(key).replacingEpisodes(known)
    }

    /// A season's episodes as they came with the whole show, or nil when they did not and have to be asked for.
    package func knownEpisodes(inSeason key: String) -> [PlexMetadata]? {
        let found = IncompatibleTitles.shown(allEpisodes.filter { seasonKey(of: $0) == key })
        return found.isEmpty ? nil : found
    }

    /// Every episode the screen knows of: the whole show, or the selected season while the rest has not arrived.
    private var knownEpisodes: [PlexMetadata] { allEpisodes.isEmpty ? episodes : allEpisodes }

    private func seasonKey(of episode: PlexMetadata) -> String? {
        if let key = episode.parentRatingKey, seasons.contains(where: { $0.id == key }) { return key }
        return seasons.first { $0.index != nil && $0.index == episode.parentIndex }?.id
    }
}

extension MovieDetailModel {
    /// The same screen as the server will describe it once it has heard where the title was left.
    package func applying(_ left: [LeftTitle]) -> MovieDetailModel {
        guard left.contains(where: { $0.ratingKey == item.id }) else { return self }
        return MovieDetailModel(item: item.applying(left), showRatingKey: showRatingKey, seasonRatingKey: seasonRatingKey)
    }
}

extension PlexMetadata {
    /// A season or show with `count` more of its episodes watched, never more than it has.
    fileprivate func withMoreWatched(_ count: Int) -> PlexMetadata {
        guard count > 0 else { return self }
        var item = self
        item.viewedLeafCount = min((viewedLeafCount ?? 0) + count, leafCount ?? .max)
        return item
    }
}
