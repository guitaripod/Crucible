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

/// The tabs under the scrubber: Info, which stands in for the system's own, Episodes for an episode, Chapters, More Like This and
/// Cast & Crew. They stay the same controllers while a title plays, so what changes in them changes under the viewer's focus.
@MainActor
final class TVPlayerPanels {
    /// An episode's show as the server has it, for what the episode's own record does not say: its seasons, its main cast and the
    /// titles like it.
    struct Show {
        let key: String
        let record: PlexMetadata?
        let seasons: [PlexMetadata]
    }

    let info = TVPlayerInfoPanel()
    let episodes = TVPlayerShelfPanel(title: String(localized: "Episodes"), style: TVPlayerShelfPanel.episode, identifier: "player.episodes")
    let chapters = TVPlayerShelfPanel(title: ChapterList.title, style: TVPlayerShelfPanel.chapter, identifier: "player.chapters")
    let related = TVPlayerShelfPanel(title: String(localized: "More Like This"), style: TVPlayerShelfPanel.poster, identifier: "player.related")
    let people = TVPlayerShelfPanel(title: String(localized: "Cast & Crew"), style: .person, identifier: "player.people")
    /// The season in the Episodes tab as last read, which is another than the one playing once the viewer has gone on to it.
    private(set) var season: (key: String, episodes: [PlexMetadata])?
    private(set) var show: Show?
    private var seasonTask: Task<Void, Never>?
    private var showTask: (key: String, task: Task<Void, Never>)?

    /// What belongs to the title that stopped. The season and the show stay, since the next episode is most often in them.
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

    /// Reads the show of the episode playing once, and again only for another show.
    func readShow(_ key: String, api: APIClient, then done: @escaping @MainActor () -> Void) {
        guard show?.key != key, showTask?.key != key else { return }
        showTask?.task.cancel()
        showTask = (key, Task { [weak self] in
            async let record = try? api.requestContainer(.metadata(ratingKey: key)).Metadata?.first
            async let seasons = try? api.requestContainer(.children(ratingKey: key)).Metadata
            let read = await (record: record, seasons: seasons)
            guard !Task.isCancelled, let self else { return }
            showTask = nil
            guard read.record != nil || read.seasons != nil else { return }
            show = Show(key: key, record: read.record, seasons: (read.seasons ?? []).filter { $0.mediaType == "season" })
            done()
        })
    }
}

extension TVPlayerCoordinator {
    /// Brings the tabs up to date with the title and the stream playing. The player is handed a new set of tabs only when the set
    /// itself changed and none is open, since that closes the one that is.
    func refreshPanels() {
        guard let session, let stream = session.stream else { return }
        if let showKey { panels.readShow(showKey, api: api) { [weak self] in self?.refreshPanels() } }
        refreshInfo(session, stream: stream)
        refreshChapters()
        refreshPeople()
        refreshRelated()
        refreshEpisodes()
        let tabs: [UIViewController] = [
            panels.info,
            seasonKey == nil ? nil : panels.episodes,
            chapters.isEmpty ? nil : panels.chapters,
            relatedTitles.isEmpty ? nil : panels.related,
            castAndCrew.isEmpty ? nil : panels.people,
        ].compactMap { $0 }
        guard playerVC.customInfoViewControllers != tabs else { return }
        guard playerVC.presentedViewController == nil || playerVC.customInfoViewControllers.isEmpty else { return }
        playerVC.customInfoViewControllers = tabs
    }

    /// The show of the episode playing, nil for anything else.
    private var showKey: String? {
        request.isEpisode ? request.showRatingKey ?? titleDetail?.grandparentRatingKey : nil
    }

    /// The show's record once it has been read.
    private var showRecord: PlexMetadata? {
        panels.show.flatMap { $0.key == showKey ? $0.record : nil }
    }

    // MARK: - Info

    private func refreshInfo(_ session: PlaybackSession, stream playing: ResolvedStream) {
        let stream = StreamPose.shown(playing)
        var info = TVPlayerInfo()
        let display = request.metadata
        let audio = stream.audioTracks.first { $0.id == PlaybackTrackMenu.playingAudioId(stream.audioTracks, selectedId: session.selectedAudioStreamId) }
        info.title = titleDetail?.visibleTitle ?? display?.title ?? ""
        info.eyebrow = display?.showName.map { [$0, Formatters.episodeCode(display?.seasonNumber, display?.episodeNumber)].compactMap { $0 }.joined(separator: " · ") }
        if let titleDetail {
            let meta = MovieDetailModel(item: titleDetail).heroInfo.meta
            info.facts = meta.leading + [titleDetail.genres.prefix(3).joined(separator: ", ")].filter { !$0.isEmpty }
            info.ratings = meta.ratings
            info.synopsis = titleDetail.visibleSynopsis
        }
        info.badges = DetailFormat.technicalBadges(for: titleDetail, contentRating: titleDetail?.contentRating, audio: audio)
        info.posterPath = display?.showPosterPath ?? titleDetail?.grandparentThumb ?? titleDetail?.thumb ?? display?.posterPath
        info.about = TitleInfo.contentLines(detail: titleDetail, durationSecs: request.durationSecs, for: .inThePlayer) + TitleInfo.partLines(stream)
        info.stream = StreamInfo.lines(
            stream: stream,
            route: HomeServerRoute.classify(stream.url),
            quality: QualityPolicy.current(for: stream.url),
            audioId: session.selectedAudioStreamId,
            subtitleId: session.selectedSubtitleId
        )
        info.library = TitleInfo.libraryLines(detail: titleDetail, serverName: ServerBootstrap.connection()?.serverName, versionIndex: stream.mediaIndex)
        panels.info.liveLines = { [weak self] in StreamPose.shown(LiveStreamInfo.lines(of: self?.session?.player?.currentItem), playing: stream.media) }
        panels.info.clock = { [weak self] in self?.infoClock ?? TVPlayerInfoClock() }
        panels.info.onUncover = { [weak self] in
            guard let self, let subject = titleDetail?.coverSubject else { return }
            CoverBook.shared.open(subject.synopsisTopic, of: subject)
            refreshPanels()
        }
        panels.info.show(info, actions: infoActions())
    }

    /// Start Over, and for an episode the one after it and its show's page.
    private func infoActions() -> [TVPlayerInfoAction] {
        var actions = [TVPlayerInfoAction(title: String(localized: "Start Over"), symbol: "gobackward", identifier: "player.info.startOver") { [weak self] in
            self?.afterTabsClose { $0.play(from: 0) }
        }]
        if let offer = upNextOffer, offer.episode.mediaType == "episode" {
            actions.append(TVPlayerInfoAction(title: String(localized: "Next Episode"), symbol: "forward.end.fill", identifier: "player.info.next") { [weak self] in
                guard let self, let offer = upNextOffer else { return }
                afterTabsClose { $0.advance(to: offer, byViewer: true) }
            })
        }
        if showKey != nil {
            actions.append(TVPlayerInfoAction(title: String(localized: "Go to Show"), symbol: "rectangle.stack", identifier: "player.info.show") { [weak self] in
                self?.openShow()
            })
        }
        return actions
    }

    /// Go to Show, for an episode: its season's page opens under the picture.
    func showPageAction() -> UIAction? {
        guard showKey != nil else { return nil }
        return UIAction(title: String(localized: "Go to Show"), image: UIImage(systemName: "rectangle.stack")) { [weak self] _ in self?.openShow() }
    }

    private func openShow() {
        guard let showKey else { return }
        open(.title(.show(ratingKey: showKey, initialSeasonKey: seasonKey)))
    }

    /// How far the title is, and when it is over at the speed it plays, or would play if it is paused.
    private var infoClock: TVPlayerInfoClock {
        guard let session, let position = session.absolutePosition, request.durationSecs > 0 else { return TVPlayerInfoClock() }
        let rate = Double(session.player?.rate ?? 0)
        return TVPlayerInfoClock(
            left: DetailFormat.remaining(position: position, duration: request.durationSecs),
            endsAt: HomeFormat.endsAt(secondsLeft: (request.durationSecs - position) / (rate > 0 ? rate : 1)),
            progress: min(1, max(0, position / request.durationSecs))
        )
    }

    // MARK: - Cast & Crew

    /// Who made the title and who is in it, and for an episode the show's own cast after its guests. Nobody twice.
    private var castAndCrew: [PlexRole] {
        guard let titleDetail else { return [] }
        var seen = Set<String>()
        return (MovieDetailModel(item: titleDetail).castAndCrew + (showRecord?.cast ?? []).prefix(20)).filter { seen.insert($0.tag ?? "").inserted }
    }

    private func refreshPeople() {
        let people = castAndCrew
        let title = titleDetail.map { MovieDetailModel(item: $0).personContextTitle }
        panels.people.show(TVDetailMapping.people(people).map(TVPlayerShelfPanel.Card.person))
        panels.people.onPick = { [weak self] id in
            guard let index = id.split(separator: ".").last.flatMap({ Int($0) }), people.indices.contains(index), PersonSeed(role: people[index]).canOpen else { return }
            self?.open(.person(people[index], castmates: people, fromTitle: title))
        }
    }

    // MARK: - More Like This

    /// Titles like the film, or like the show the episode is from.
    private var relatedTitles: [PlexMetadata] {
        guard !request.isExtra, let record = request.isEpisode ? showRecord : titleDetail else { return [] }
        return DetailRelated.items(in: record)
    }

    private func refreshRelated() {
        let titles = relatedTitles
        let cards = zip(titles, TVDetailMapping.related(titles)).map { item, card in (item, Self.described(card, item)) }
        panels.related.show(cards.map { .title($0.1) })
        panels.related.onPick = { [weak self] id in
            guard let item = cards.first(where: { $0.1.id == id })?.0 else { return }
            self?.pick(item)
        }
    }

    /// The card with its score on the poster, and its length and genres under its name.
    private static func described(_ card: TVCardItem, _ item: PlexMetadata) -> TVCardItem {
        var card = card
        let score = DetailFormat.ratings(audience: item.audienceRating, audienceImage: item.audienceRatingImage, critic: item.rating, criticImage: item.ratingImage)
            .covered(for: item.coverSubject).first
        card.rating = score.map { CoverableText(standIn: $0.scoreSource == nil ? "\u{2605} \($0.text)" : $0.text, isCovered: $0.isCovered) }
        if item.mediaType == "movie" {
            card.subtitle = [card.subtitle, DetailFormat.runtime(item.durationSecs)].compactMap { $0 }.joined(separator: " · ")
        }
        card.note = CoverableText(item.genres.prefix(2).joined(separator: ", "))
        return card
    }

    // MARK: - Episodes

    /// The season playing, nil for anything that is not an episode of one.
    private var seasonKey: String? {
        request.isEpisode ? request.seasonRatingKey ?? titleDetail?.parentRatingKey : nil
    }

    private func refreshEpisodes() {
        guard let seasonKey else { return }
        panels.episodes.onOpen = { [weak self] in self?.showSeason(seasonKey) }
        panels.episodes.onPick = { [weak self] id in
            guard let self else { return }
            if let season = panels.show?.seasons.first(where: { Self.cardID(season: $0) == id }) { return showSeason(season.id) }
            guard let episode = panels.season?.episodes.first(where: { "episode.\($0.id)" == id }), episode.id != request.ratingKey else { return }
            pick(episode)
        }
        drawEpisodes(of: panels.season?.key ?? seasonKey)
    }

    /// Puts a season in the tab: as it was last read at once, then as it is now. The season there stays until another is read.
    private func showSeason(_ key: String) {
        let isHere = panels.season?.key == key
        if isHere || panels.season == nil || panels.episodes.isEmpty { drawEpisodes(of: key) }
        panels.readSeason(key, api: api) { [weak self] failed in
            guard let self, !failed || isHere || panels.episodes.isEmpty else { return }
            drawEpisodes(of: key, failed: failed)
        }
    }

    /// The season as last read between the seasons before and after it, with the episode playing lit and as far along as the
    /// picture is. In another season the focus lands on the end nearer to the one playing.
    private func drawEpisodes(of key: String, failed: Bool = false) {
        let episodes = panels.season.flatMap { $0.key == key ? $0.episodes : nil } ?? []
        let cards = episodes.map(episodeCard)
        let seasons = panels.show.flatMap { $0.key == showKey ? $0.seasons : nil } ?? []
        let index = seasons.firstIndex { $0.id == key }
        let before = index.flatMap { seasons[safe: $0 - 1] }.map(Self.seasonCard), after = index.flatMap { seasons[safe: $0 + 1] }.map(Self.seasonCard)
        let isEarlier = index.flatMap { index in seasons.firstIndex { $0.id == seasonKey }.map { index < $0 } } ?? false
        let landing = episodes.first { $0.id == request.ratingKey } ?? (isEarlier ? episodes.last : episodes.first)
        panels.episodes.show(
            cards.isEmpty ? [] : ([before] + cards + [after]).compactMap { $0 }.map(TVPlayerShelfPanel.Card.title),
            current: landing.map { "episode.\($0.id)" },
            message: failed ? String(localized: "Couldn\u{2019}t load this season.") : nil
        )
    }

    private func episodeCard(_ episode: PlexMetadata) -> TVCardItem {
        var card = TVDetailMapping.episode(episode, status: EpisodeStatus(episode: episode, isUpNext: false))
        card.accessibilityHint = nil
        card.montage = nil
        card.note = episode.visibleSynopsis
        guard episode.id == request.ratingKey else { return card }
        let position = session?.absolutePosition ?? 0, duration = request.durationSecs
        card.isCurrent = true
        card.isDimmed = false
        card.isWatched = false
        card.eyebrow = String(localized: "Now Playing", comment: "Accessibility label of the mini player bar")
        card.progress = duration > 0 ? position / duration : nil
        card.subtitle = DetailFormat.remaining(position: position, duration: duration) ?? card.subtitle
        return card
    }

    private static func cardID(season: PlexMetadata) -> String { "season.\(season.id)" }

    /// The way on to another season, at the end of the row that is nearer to it.
    private static func seasonCard(_ season: PlexMetadata) -> TVCardItem {
        var subtitle: String?
        if let count = season.leafCount, count > 0 { subtitle = String(localized: "\(season.viewedLeafCount ?? 0) of \(count) watched") }
        return TVCardItem(id: cardID(season: season), artworkPath: season.art ?? season.thumb, title: season.title, subtitle: subtitle, placeholderSymbol: "rectangle.stack")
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
    func afterTabsClose(_ then: @escaping @MainActor (TVPlayerCoordinator) -> Void) {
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
        guard showKey != nil else { return false }
        openShow()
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
