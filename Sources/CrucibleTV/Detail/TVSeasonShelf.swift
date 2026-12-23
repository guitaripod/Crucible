import CrucibleCore
import MidgarCore
import UIKit

/// An episode page's own season, the shelf under its actions: the episodes as the show page draws them, under Spoiler Shield
/// as it does there, with the page's episode lit, and the long-press menu of any other one.
@MainActor
struct TVSeasonShelf {
    /// The page's episode.
    let ratingKey: String
    /// The season as last read, nil until the first answer.
    private(set) var episodes: [PlexMetadata]?
    /// The season could not be read and nothing was shown yet, so the page leaves the shelf out.
    private(set) var failed = false
    /// The shelf has been scrolled to the page's episode once, which a refresh never repeats.
    private var revealed = false

    init(ratingKey: String) {
        self.ratingKey = ratingKey
    }

    /// The page's own card, which a move down onto the shelf lands on once the season is there.
    var currentItem: TVDetailViewController.Item? {
        episodes == nil ? nil : .episode("episode.\(ratingKey)")
    }

    /// The season's episodes from the server, nil when it could not be read.
    static func read(_ seasonKey: String, api: APIClient) async -> [PlexMetadata]? {
        do {
            return try await MovieDetailLoader.seasonEpisodes(seasonKey, api: api)
        } catch {
            if !Task.isCancelled { MidgarLog.error("Season list failed seasonKey=\(seasonKey): \(error.localizedDescription)", category: .networking) }
            return nil
        }
    }

    /// Takes a read's answer: a season replaces the one shown, a failure leaves the shelf out only while nothing was shown.
    mutating func apply(_ season: [PlexMetadata]?) {
        if let season { episodes = season }
        failed = episodes == nil
    }

    /// Marks what the viewer just watched, before the season is read again.
    mutating func apply(_ left: [LeftTitle]) {
        episodes = episodes?.map { $0.applying(left) }
    }

    /// The page's card the first time the season is there, for the shelf to scroll to; nil every time after.
    mutating func revealOnce() -> TVDetailViewController.Item? {
        guard !revealed, let current = currentItem else { return nil }
        revealed = true
        return current
    }

    /// The episode behind a card of the shelf.
    func episode(_ cardID: String) -> PlexMetadata? {
        episodes?.first { "episode.\($0.id)" == cardID }
    }

    func cards(of model: MovieDetailModel) -> [TVCardItem] {
        let shield = model.showKey.map { SpoilerShield.isOn($0) } ?? false
        return (episodes ?? []).map { episode in
            let shielded = shield && !episode.isWatched
            var status = EpisodeStatus(episode: episode, isUpNext: false)
            if shielded { status.title = SpoilerShield.title(for: episode) }
            var card = TVDetailMapping.episode(episode, status: status, shielded: shielded)
            card.isCurrent = episode.id == ratingKey
            return card
        }
    }

    /// The season's name with how much of it is watched.
    func header(of model: MovieDetailModel) -> TVSectionHeader {
        let title = model.item.parentIndex.map { String(localized: "Season \($0)") } ?? String(localized: "Episodes")
        guard let episodes else { return TVSectionHeader(title: title) }
        return TVSectionHeader(title: title, secondaryText: String(localized: "\(episodes.filter(\.isWatched).count) of \(episodes.count) watched"))
    }

    /// Play, Play from Beginning for a started one, Mark Watched or Unwatched, and `share`.
    static func menu(for episode: PlexMetadata, play: @escaping (TVPlaybackRequest) -> Void, markWatched: @escaping (Bool) -> Void, share: UIAction?) -> UIMenu {
        let status = EpisodeStatus(episode: episode, isUpNext: false)
        var children: [UIMenuElement] = [
            UIAction(title: status.playTitle, image: UIImage(systemName: "play.fill")) { _ in play(TVPlaybackRequest(item: episode)) },
        ]
        if status.canPlayFromBeginning {
            children.append(UIAction(title: String(localized: "Play from Beginning"), image: UIImage(systemName: "gobackward")) { _ in
                play(TVPlaybackRequest(item: episode, resumeSeconds: 0))
            })
        }
        children.append(UIAction(
            title: episode.isWatched ? String(localized: "Mark Unwatched") : String(localized: "Mark Watched"),
            image: UIImage(systemName: episode.isWatched ? "eye.slash" : "checkmark.circle")
        ) { _ in markWatched(!episode.isWatched) })
        if let share { children.append(share) }
        return UIMenu(children: children)
    }
}
