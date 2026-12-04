import Foundation

/// A show's next unwatched episodes, the way someone watching in order meets them.
package enum UpcomingEpisodes {
    /// The first `count` unwatched episodes after the last watched one, read fresh from the server. A fully watched season only
    /// starts the window again, and a season with nothing watched is not fetched once the window is full.
    package static func load(show showKey: String, count: Int, api: APIClient) async throws -> [PlexMetadata] {
        await api.invalidate(ratingKey: showKey)
        let seasonContainer = try await api.requestContainer(.children(ratingKey: showKey))
        let seasons = (seasonContainer.Metadata ?? [])
            .filter { $0.mediaType == "season" && ($0.index ?? 0) > 0 }
            .sorted { ($0.index ?? 0) < ($1.index ?? 0) }

        var window: [PlexMetadata] = []
        for season in seasons {
            let leaves = season.leafCount ?? 0
            let viewed = season.viewedLeafCount ?? 0
            if leaves > 0, viewed >= leaves {
                window.removeAll()
                continue
            }
            if viewed == 0, window.count >= count { continue }
            await api.invalidate(ratingKey: season.id)
            let container = try await api.requestContainer(.children(ratingKey: season.id))
            let episodes = (container.Metadata ?? [])
                .filter { $0.mediaType == "episode" }
                .sorted { ($0.index ?? 0) < ($1.index ?? 0) }
            for episode in episodes {
                if episode.isWatched {
                    window.removeAll()
                } else {
                    window.append(episode)
                }
            }
        }
        return Array(window.prefix(count))
    }
}
