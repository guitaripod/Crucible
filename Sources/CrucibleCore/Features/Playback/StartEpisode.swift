import Foundation
import MidgarCore

/// What a Play button starts on a show or a season card: the episode its page's own Play button offers (the one in
/// progress, else the one after the last watched, else the first), so pressing Play plays instead of opening the page.
package enum StartEpisode {
    /// Whether `item` is a show or a season, whose Play button resolves an episode before it plays.
    package static func applies(to item: PlexMetadata) -> Bool {
        item.mediaType == "show" || item.mediaType == "season"
    }

    /// Whether a Play button on `item` starts playback: a film, episode or clip directly, a show or season through
    /// `resolve`.
    package static func canPlay(_ item: PlexMetadata) -> Bool {
        HomeMediaRules.isPlayable(item) || applies(to: item)
    }

    /// The episode Play starts for a show or season and whether it resumes; nil when it has none or is neither.
    package static func resolve(_ item: PlexMetadata, api: APIClient) async throws -> ShowDetailModel.UpNext? {
        let overlay = await PlaybackOverlay.begin()
        switch item.mediaType {
        case "show":
            let leaves = try await api.requestContainer(.folderPath("/library/metadata/\(item.id)/allLeaves"))
            let left = await overlay.titles()
            let episodes = (leaves.Metadata ?? []).filter { $0.mediaType == "episode" }.map { $0.applying(left) }
            let essentials = await EssentialsCenter.shared.plan(show: item, episodes: episodes)
            return ShowDetailModel.computeUpNext(in: episodes, hidden: essentials?.hiddenKeys ?? [])
        case "season":
            let children = try await api.requestContainer(.children(ratingKey: item.id))
            let left = await overlay.titles()
            return ShowDetailModel.computeUpNext(in: (children.Metadata ?? []).filter { $0.mediaType == "episode" }.map { $0.applying(left) })
        default:
            return nil
        }
    }

    /// `resolve` for a Play press: nil, logged, when the server could not answer, so the press does nothing rather than
    /// opening a page.
    package static func find(_ item: PlexMetadata, api: APIClient) async -> ShowDetailModel.UpNext? {
        do {
            let found = try await resolve(item, api: api)
            if found == nil { MidgarLog.notice("Play found no episode ratingKey=\(item.id) type=\(item.mediaType)", category: .playback) }
            return found
        } catch {
            MidgarLog.error("Play could not find an episode ratingKey=\(item.id): \(error.localizedDescription)", category: .playback)
            return nil
        }
    }

    /// What a Play press on `item` plays and from where: a film, episode or clip itself from its own saved point, a show or a
    /// season from `find`'s episode; nil when there is nothing to play.
    package static func start(of item: PlexMetadata, api: APIClient) async -> (item: PlexMetadata, position: Double?)? {
        guard applies(to: item) else { return DeepLink.isPlayableType(item.mediaType) ? (item, nil) : nil }
        return await find(item, api: api).map { ($0.episode, position(for: $0)) }
    }

    /// Where playback of `upNext` begins: its saved point when it resumes, else the start.
    package static func position(for upNext: ShowDetailModel.UpNext) -> Double? {
        upNext.kind == .resume ? nil : 0
    }
}
