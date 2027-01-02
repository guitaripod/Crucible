import AVKit
import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

/// A page of the app the viewer asks for from inside the player.
enum TVPlayerPage {
    case title(DetailRoute)
    case person(PlexRole, castmates: [PlexRole], fromTitle: String?)

    typealias Opener = @MainActor (TVPlayerPage, UIViewController) -> Void
}

/// The tabs beside the system's Info under the scrubber: Episodes for an episode, More Like This for a movie, Cast & Crew, and
/// Details. They stay the same controllers while a title plays, so what changes in them changes under the viewer's focus.
@MainActor
final class TVPlayerPanels {
    let episodes = TVPlayerShelfPanel(title: String(localized: "Episodes"), style: TVPlayerShelfPanel.episode, identifier: "player.episodes")
    let related = TVPlayerShelfPanel(title: String(localized: "More Like This"), style: TVPlayerShelfPanel.poster, identifier: "player.related")
    let people = TVPlayerShelfPanel(title: String(localized: "Cast & Crew"), style: .person, identifier: "player.people")
    let details = TVPlayerDetailsPanel()
    /// The season's episodes as last read, with the season they belong to.
    private(set) var season: (key: String, episodes: [PlexMetadata])?
    private var seasonTask: Task<Void, Never>?

    /// What belongs to the title that stopped. The season stays, since the next episode is most often in it.
    func clear() {
        seasonTask?.cancel()
        seasonTask = nil
    }

    /// Reads the season again each time its tab opens: what was watched meanwhile, here or on another device, shows.
    func readSeason(_ key: String, api: APIClient, then done: @escaping @MainActor (_ failed: Bool) -> Void) {
        seasonTask?.cancel()
        seasonTask = Task { [weak self] in
            let read = await TVSeasonShelf.read(key, api: api)
            guard !Task.isCancelled, let self else { return }
            if let read { season = (key, read) }
            done(read == nil)
        }
    }
}

extension TVPlayerCoordinator {
    /// Brings the tabs and the Info tab's buttons up to date with the title and the stream playing. The player is handed a new
    /// set of tabs only when the set itself changed, since that closes the one open.
    func refreshPanels() {
        guard let session, let stream = session.stream else { return }
        refreshDetails(session, stream: stream)
        refreshPeople()
        refreshRelated()
        refreshEpisodes()
        let tabs: [UIViewController] = [
            seasonKey == nil ? nil : panels.episodes,
            relatedTitles.isEmpty ? nil : panels.related,
            titleDetail?.cast.isEmpty == false ? panels.people : nil,
            panels.details,
        ].compactMap { $0 }
        if playerVC.customInfoViewControllers != tabs { playerVC.customInfoViewControllers = tabs }
        refreshInfoActions()
    }

    // MARK: - Info

    /// From Beginning as the system has it, and beside it the next episode, or the show's page after the last one: the tab has
    /// room for two.
    private func refreshInfoActions() {
        playerVC.infoViewActions = [systemInfoActions.first, nextEpisodeAction() ?? showPageAction()].compactMap { $0 }
    }

    private func nextEpisodeAction() -> UIAction? {
        guard let offer = upNextOffer, offer.episode.mediaType == "episode" else { return nil }
        return UIAction(title: String(localized: "Next Episode"), image: UIImage(systemName: "forward.end.fill")) { [weak self] _ in
            self?.afterTabsClose { $0.advance(to: offer, byViewer: true) }
        }
    }

    /// Go to Show, for an episode: its season's page opens under the picture.
    func showPageAction() -> UIAction? {
        guard request.isEpisode, let show = request.showRatingKey ?? titleDetail?.grandparentRatingKey else { return nil }
        let season = seasonKey
        return UIAction(title: String(localized: "Go to Show"), image: UIImage(systemName: "rectangle.stack")) { [weak self] _ in
            self?.open(.title(.show(ratingKey: show, initialSeasonKey: season)))
        }
    }

    // MARK: - Details

    private func refreshDetails(_ session: PlaybackSession, stream: ResolvedStream) {
        var details = TVPlayerDetails()
        let audio = stream.audioTracks.first { $0.id == PlaybackTrackMenu.playingAudioId(stream.audioTracks, selectedId: session.selectedAudioStreamId) }
        details.badges = DetailFormat.technicalBadges(for: titleDetail, contentRating: titleDetail?.contentRating, audio: audio)
        details.summary = titleDetail?.plainSynopsis
        details.about = TitleInfo.contentLines(detail: titleDetail, durationSecs: request.durationSecs, for: .inThePlayer)
        details.stream = StreamInfo.lines(
            stream: stream,
            route: HomeServerRoute.classify(stream.url),
            quality: QualityPolicy.current(for: stream.url),
            audioId: session.selectedAudioStreamId,
            subtitleId: session.selectedSubtitleId
        )
        panels.details.liveLines = { [weak self] in LiveStreamInfo.lines(of: self?.session?.player?.currentItem) }
        panels.details.endsAt = { [weak self] in self?.endsAt }
        panels.details.show(details)
    }

    /// When the title is over at the speed it plays, or would play if it is paused.
    private var endsAt: String? {
        guard let session, let position = session.absolutePosition, request.durationSecs > 0 else { return nil }
        let rate = Double(session.player?.rate ?? 0)
        return HomeFormat.endsAt(secondsLeft: (request.durationSecs - position) / (rate > 0 ? rate : 1))
    }

    // MARK: - Cast & Crew

    private func refreshPeople() {
        guard let detail = titleDetail else { return panels.people.show([]) }
        let roles = detail.cast
        panels.people.show(TVDetailMapping.people(roles).map(TVPlayerShelfPanel.Card.person))
        panels.people.onPick = { [weak self] id in
            guard let index = id.split(separator: ".").last.flatMap({ Int($0) }), roles.indices.contains(index), PersonSeed(role: roles[index]).canOpen else { return }
            self?.open(.person(roles[index], castmates: roles, fromTitle: detail.visibleTitle))
        }
    }

    // MARK: - More Like This

    private var relatedTitles: [PlexMetadata] {
        guard !request.isEpisode, !request.isExtra, let titleDetail else { return [] }
        return DetailRelated.items(in: titleDetail)
    }

    private func refreshRelated() {
        let titles = relatedTitles
        let cards = zip(titles, TVDetailMapping.related(titles)).map { item, card in (item, card) }
        panels.related.show(cards.map { .title($0.1) })
        panels.related.onPick = { [weak self] id in
            guard let item = cards.first(where: { $0.1.id == id })?.0 else { return }
            self?.pick(item)
        }
    }

    // MARK: - Episodes

    /// The season playing, nil for anything that is not an episode of one.
    private var seasonKey: String? {
        request.isEpisode ? request.seasonRatingKey ?? titleDetail?.parentRatingKey : nil
    }

    private func refreshEpisodes() {
        guard let seasonKey else { return }
        panels.episodes.onOpen = { [weak self] in
            guard let self else { return }
            drawEpisodes()
            panels.readSeason(seasonKey, api: api) { [weak self] failed in self?.drawEpisodes(failed: failed) }
        }
        panels.episodes.onPick = { [weak self] id in
            guard let self, let episode = panels.season?.episodes.first(where: { "episode.\($0.id)" == id }), episode.id != request.ratingKey else { return }
            pick(episode)
        }
        drawEpisodes()
    }

    /// The season as last read, with the episode playing lit and as far along as the picture is.
    private func drawEpisodes(failed: Bool = false) {
        guard let seasonKey else { return }
        let episodes = panels.season.flatMap { $0.key == seasonKey ? $0.episodes : nil } ?? []
        let playing = request.ratingKey
        let position = session?.absolutePosition ?? 0
        let duration = request.durationSecs
        let cards = episodes.map { episode in
            var card = TVDetailMapping.episode(episode, status: EpisodeStatus(episode: episode, isUpNext: false))
            card.accessibilityHint = nil
            card.montage = nil
            guard episode.id == playing else { return TVPlayerShelfPanel.Card.title(card) }
            card.isCurrent = true
            card.isDimmed = false
            card.isWatched = false
            card.eyebrow = String(localized: "Now Playing", comment: "Accessibility label of the mini player bar")
            card.progress = duration > 0 ? position / duration : nil
            card.subtitle = DetailFormat.remaining(position: position, duration: duration) ?? card.subtitle
            return .title(card)
        }
        panels.episodes.show(cards, current: "episode.\(playing)", message: failed ? String(localized: "Couldn\u{2019}t load this season.") : nil)
    }

    // MARK: - Going somewhere else

    /// Plays a title picked in a tab, in this player, in the languages playing now. A show has no one thing to play, so its page opens.
    private func pick(_ item: PlexMetadata) {
        guard !isFinishing, !isAdvancing else { return }
        guard item.mediaType != "show" else { return open(.title(.related(item))) }
        viewerActed()
        unattendedEpisodes = 0
        isAdvancing = true
        MidgarLog.notice("Picked in the player ratingKey=\(item.id)", category: .playback)
        request = PlaybackRequest(picked: item, trackLanguages: session?.trackLanguages)
        afterTabsClose { $0.restartSession() }
    }

    /// Closes the tabs, which the system keeps open over whatever plays next, then runs `then`.
    private func afterTabsClose(_ then: @escaping @MainActor (TVPlayerCoordinator) -> Void) {
        guard playerVC.presentedViewController != nil else { return then(self) }
        playerVC.dismiss(animated: TVMotion.animationsEnabled) { [weak self] in
            guard let self, !isFinishing else { return }
            then(self)
        }
    }

    /// Opens a page without giving up the title: the picture shrinks into the corner and plays on over it, and where that cannot
    /// be, the player closes first.
    func open(_ page: TVPlayerPage) {
        guard !isFinishing else { return }
        viewerActed()
        afterTabsClose { player in
            player.pageUnderCorner = page
            guard !player.shrinkToCorner() else { return }
            player.pageUnderCorner = nil
            player.close(for: page)
        }
    }

    /// Closes the player and opens `page` on the screen it was started from.
    func close(for page: TVPlayerPage) {
        if let presenter = rootPresenter, let openPage {
            afterDismiss = { openPage(page, presenter) }
        }
        Task { await finish(animated: true) }
    }

    #if DEBUG
    func debugOpenShow() -> Bool {
        guard let show = request.showRatingKey ?? titleDetail?.grandparentRatingKey else { return false }
        open(.title(.show(ratingKey: show, initialSeasonKey: seasonKey)))
        return true
    }

    func debugPickEpisode(_ index: Int) -> Bool {
        guard let seasonKey else { return false }
        panels.readSeason(seasonKey, api: api) { [weak self] _ in
            guard let self, let episodes = panels.season?.episodes, episodes.indices.contains(index) else { return }
            pick(episodes[index])
        }
        return true
    }
    #endif
}
