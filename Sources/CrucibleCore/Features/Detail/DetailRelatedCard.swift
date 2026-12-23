import Foundation

/// One title of a "More Like This" shelf, reduced to what a poster card shows: artwork, title, the
/// year or season count, progress and whether it is still unwatched. iPhone and Apple TV build their
/// cards from it, so the two never disagree about what a related title says.
package struct DetailRelatedCard: Equatable, Sendable {
    package let id: String
    package let posterPath: String?
    /// The artwork of a title the server does not hold, which has a remote picture instead of a path on the server.
    package let posterURL: URL?
    package let title: String
    package let subtitle: String?
    package let progress: Double?
    package let isUnwatched: Bool
    package let isShow: Bool

    package init(item: PlexMetadata) {
        id = item.id
        let isEpisode = item.mediaType == "episode"
        posterPath = isEpisode ? (item.grandparentThumb ?? item.visibleThumb) : (item.posterPath ?? item.grandparentThumb)
        posterURL = nil
        title = item.visibleTitle
        isShow = item.mediaType == "show"
        if isShow, let count = item.childCount, count > 0 {
            subtitle = count == 1 ? String(localized: "1 season") : String(localized: "\(count) seasons")
        } else if isEpisode {
            let parts = [item.grandparentTitle, DetailFormat.episodeCode(season: item.parentIndex, episode: item.index)].compactMap { $0 }
            subtitle = parts.isEmpty ? nil : parts.joined(separator: " · ")
        } else {
            subtitle = item.year.map(String.init)
        }
        progress = item.progressPercent > 0 ? item.progressPercent : nil
        isUnwatched = !isShow && !item.isWatched && item.positionSecs == 0
    }

    /// A title the server does not hold: Trakt's poster, its year, length and first genre, and no progress or dot to show.
    package init(item: DiscoveryItem) {
        id = item.id
        posterPath = nil
        posterURL = item.posterURL ?? item.thumbURL
        title = item.title
        subtitle = item.metaLine
        progress = nil
        isUnwatched = false
        isShow = item.kind == .show
    }
}
