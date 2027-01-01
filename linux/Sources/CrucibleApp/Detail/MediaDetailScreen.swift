import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// A movie or episode page (`TVMediaDetailViewController`): Play or Resume with the progress, Start Over, the watched
/// toggle, Rate, Add to Playlist, the Audio and Subtitles menus whose choice playback starts with, Part of a collection,
/// Go to Show and Next Episode for episodes, the watchlist; below, extras, Cast & Crew, More Like This and Information. On a
/// wide window's board an episode lists the rest of its season beside its cast, and a title's cast and crew take a column
/// of their own.
@MainActor
final class MediaDetailScreen: DetailScreen {
    private let ratingKey: String
    private let showRatingKey: String?
    private let seasonRatingKey: String?
    private var model: MovieDetailModel?
    private var audioID: Int?
    private var subtitleID: Int?
    /// Whether the viewer picked audio or subtitles here; until then the page shows the tracks playback would start with.
    private var tracksPicked = false
    private var subtitlesBeforeSearch: Set<Int>?
    private var isOnWatchlist: Bool?
    private var watchlistTask: Task<Void, Never>?
    private var copies: [PlexMetadata] = []
    private var copiesTask: Task<Void, Never>?
    private lazy var scores: [TraktScore] = TraktScores.shared.cached(ratingKey: ratingKey)
    private let extras = ShelfView(header: SectionHeader(title: String(localized: "Extras")), style: .episode)
    private let cast = ShelfView(header: SectionHeader(title: String(localized: "Cast & Crew")), style: .person)
    /// The cast and crew as the board's people column lists them.
    private let castList = ArtworkListView(shape: .portrait)
    /// An episode's season on the board, this episode lit, any other one a click away.
    private let seasonList = EpisodeListView()
    private var seasonEpisodes: [PlexMetadata] = []
    private var seasonTask: Task<Void, Never>?
    private lazy var related = DetailRelatedRail(api: api, host: self)
    private let fightCard = FightCardView()
    private var card: SportsCardAnswer?
    private var cardTask: Task<Void, Never>?
    private lazy var rating = RatingSaver(
        api: api,
        ratingKey: ratingKey,
        changed: { [weak self] in self?.rebuild() },
        reload: { [weak self] in self?.reload() },
        failed: { [weak self] in self?.alert(String(localized: "Couldn’t Update"), message: String(localized: "Your rating was not saved.")) }
    )

    init(api: APIClient, ratingKey: String, showRatingKey: String?, seasonRatingKey: String?, placeholder: PlexMetadata?) {
        self.ratingKey = ratingKey
        self.showRatingKey = showRatingKey
        self.seasonRatingKey = seasonRatingKey
        super.init(api: api, placeholder: placeholder)
        extras.onActivate = { [weak self] card in
            guard let self, let extra = self.model?.extras.first(where: { "extra.\($0.id)" == card.id }) else { return }
            self.rootView?.play(item: extra, api: self.api, from: 0)
        }
        cast.wraps = true
        extras.wraps = true
        cast.onActivate = { [weak self] card in self?.openCast(card.id) }
        cast.onContextMenu = { [weak self] card, point in self?.presentPersonMenu(card, at: point) }
        castList.header = String(localized: "Cast & Crew")
        castList.onSelect = { [weak self] row in self?.openCast(row.id) }
        castList.onContextMenu = { [weak self] row, point in self?.presentPersonMenu(CardItem(id: row.id, title: row.title), at: point) }
        configureSeasonList()
        extras.onPlay = { [weak self] card in
            guard let self, let extra = self.model?.extras.first(where: { "extra.\($0.id)" == card.id }) else { return false }
            self.rootView?.play(item: extra, api: self.api, from: 0)
            return true
        }
        community.onReshape = { [weak self] in self?.rebuild() }
        fightCard.onOpen = { [weak self] bout in self?.presentTape(bout) }
        card = SportsCards.cached(ratingKey: ratingKey)
    }

    override func playFromKey() {
        play(from: nil)
    }

    /// The page of an episode the viewer reached in the player, opened on what is known of it and of its season so it is there
    /// at once.
    private convenience init(api: APIClient, reached episode: PlexMetadata, showKey: String?, season: [PlexMetadata]) {
        self.init(api: api, ratingKey: episode.id, showRatingKey: showKey, seasonRatingKey: episode.parentRatingKey, placeholder: episode)
        model = MovieDetailModel(item: episode, showRatingKey: showKey, seasonRatingKey: episode.parentRatingKey)
        seasonEpisodes = season
        rebuild()
    }

    override var listedShow: String? { model.flatMap { $0.isEpisode ? $0.showKey : nil } }

    /// The title's progress is right at once, and an episode's page gives way to the page of the episode the viewer is at now,
    /// with Play in focus; Back still leads where this page was opened from.
    override func catchUp(with news: PlaybackBookmark.News) {
        guard let current = model else { return }
        seasonEpisodes = seasonEpisodes.map { $0.applying(news.titles) }
        if let show = listedShow, let left = news.landing,
           let episode = left.target(among: seasonEpisodes.isEmpty ? [current.item] : seasonEpisodes), episode.id != ratingKey {
            MidgarLog.notice("Back from the player: the page of \(ratingKey) gives way to \(episode.id), left \(left.ratingKey) finished=\(left.finished)", category: .playback)
            let sameSeason = seasonEpisodes.contains { $0.id == episode.id }
            navigation?.replaceTop(with: MediaDetailScreen(api: api, reached: episode.applying(news.titles), showKey: show, season: sameSeason ? seasonEpisodes : []),
                                   animated: false)
            return
        }
        guard !news.titles.isEmpty else { return }
        model = current.applying(news.titles)
        rebuild()
    }

    override var coverSubject: CoverSubject? { model?.item.coverSubject }
    override var synopsisTopic: CoverTopic { model?.isEpisode == true ? .episodeSynopses : .synopses }

    override func coversDidChange() {
        rebuild()
    }

    override var boardPage: DetailBoard.Page? { .title }

    override func boardDidChange() {
        rebuild()
    }

    /// The season list plays this episode and opens any other in this page's place, so Back still leads where the viewer
    /// came from.
    private func configureSeasonList() {
        seasonList.isCompact = true
        seasonList.selectedID = "episode.\(ratingKey)"
        seasonList.onActivate = { [weak self] card in
            guard let self, let episode = self.seasonEpisode(card.id) else { return }
            guard episode.id != self.ratingKey else { return self.play(from: nil) }
            self.openSibling(episode)
        }
        seasonList.onPlay = { [weak self] card in
            guard let self, let episode = self.seasonEpisode(card.id) else { return false }
            if episode.id == self.ratingKey {
                self.play(from: nil)
            } else {
                self.rootView?.play(item: episode, api: self.api)
            }
            return true
        }
        seasonList.onToggleWatched = { [weak self] card in
            guard let self, let episode = self.seasonEpisode(card.id) else { return }
            self.setWatched(!episode.isWatched, ratingKey: episode.id)
        }
    }

    private func seasonEpisode(_ cardID: String) -> PlexMetadata? {
        seasonEpisodes.first { "episode.\($0.id)" == cardID }
    }

    private func openSibling(_ episode: PlexMetadata) {
        guard let route = model?.nextEpisodeRoute(episode) else { return }
        navigation?.replaceTop(with: DetailScreen.make(api: api, route: route, placeholder: episode))
    }

    /// Loads the episode's season once, for the board's season list.
    private func loadSeason(of model: MovieDetailModel) {
        guard model.isEpisode, let seasonKey = model.seasonKey, seasonTask == nil else { return }
        let api = api
        seasonTask = Task { [weak self] in
            do {
                let episodes = try await MovieDetailLoader.seasonEpisodes(seasonKey, api: api)
                guard !Task.isCancelled, let self else { return }
                self.seasonEpisodes = episodes
                self.rebuild()
            } catch {
                MidgarLog.error("Season list failed seasonKey=\(seasonKey): \(error)", category: .networking)
            }
        }
    }

    /// The season's episodes as the show page lists them.
    private func seasonCards() -> [CardItem] {
        seasonEpisodes.map { ShowDetailScreen.episodeCard(for: $0, status: EpisodeStatus(episode: $0, isUpNext: false)) }
    }

    override func screenWillDisappear() {
        related.cancel()
        seasonTask?.cancel()
        seasonTask = nil
        super.screenWillDisappear()
    }

    override func fetch() async {
        fetchScores(ratingKey: ratingKey, cached: scores) { [weak self] in
            self?.scores = $0
            self?.rebuild()
        }
        do {
            guard let loaded = try await MovieDetailLoader.load(api: api, ratingKey: ratingKey, showRatingKey: showRatingKey,
                                                                seasonRatingKey: seasonRatingKey) else {
                if !hasContent { showUnavailable(DetailMessage.itemUnavailable) }
                return
            }
            guard !Task.isCancelled else { return }
            adopt(loaded)
        } catch {
            guard !Task.isCancelled else { return }
            MidgarLog.error("Detail load failed ratingKey=\(ratingKey): \(error)", category: .networking)
            if !hasContent { showFailure(title: String(localized: "Couldn’t Load"), message: ConnectionError.message(for: error)) }
        }
    }

    private func adopt(_ loaded: MovieDetailModel) {
        model = loaded
        related.show(page: loaded.item, server: loaded.related)
        if loaded.item.mediaType == "movie" { related.load(page: loaded.item) }
        rating.loaded()
        let remembered = loaded.isEpisode ? ShowTrackMemory.languages(forShow: loaded.showKey, server: ServerBootstrap.savedMachineIdentifier) : nil
        let tracks = loaded.reconciledTracks(audioId: audioID, subtitleId: subtitleID, viewerPicked: tracksPicked, remembered: remembered,
                                             captionLanguage: nil)
        audioID = tracks.audioId
        subtitleID = tracks.subtitleId
        selectDownloadedSubtitle(in: loaded)
        loadWatchlistState(for: loaded.item)
        loadCopies(of: loaded.item)
        loadCard(for: loaded.item)
        loadSeason(of: loaded)
        community.titleName = loaded.item.visibleTitle
        community.coverSubject = loaded.item.coverSubject
        rebuild()
        community.load(ratingKey: ratingKey)
    }

    private func rebuild() {
        guard let model else { return }
        let item = model.item
        StreamWarmUp.shared.warm(api: api, item: item, resume: model.resumePosition(offlineResumeSecs: nil),
                                 tracks: tracksPicked ? (audioID, subtitleID) : nil, in: window)
        extras.setItems(model.extras.map {
            CardItem(id: "extra.\($0.id)", artwork: $0.thumb.map { .path($0, .backdrop) }, title: $0.title, subtitle: DetailExtras.subtitle($0),
                     placeholderSymbol: "film")
        })
        let people = model.castAndCrew.enumerated().map { DetailMapping.person($1, index: $0) }
        cast.setItems(people)
        information.facts = DetailMapping.facts(model.facts, genres: item.genres)
        let board = boardFor(bounds.size)
        var sections: [(DetailBoard.Slot, View)] = []
        if let card {
            fightCard.setModel(FightCardMapping.model(card))
            sections.append((.fightCard, fightCard))
        }
        if board != nil, !seasonEpisodes.isEmpty {
            let watched = seasonEpisodes.filter(\.isWatched).count
            seasonList.header = SectionHeader(title: item.parentIndex.map { String(localized: "Season \($0)") } ?? String(localized: "Episodes"),
                                              secondaryText: String(localized: "\(watched) of \(seasonEpisodes.count) watched"))
            seasonList.setItems(seasonCards())
            sections.append((.episodes, seasonList))
        }
        if !model.extras.isEmpty { sections.append((.extras, extras)) }
        if !people.isEmpty {
            if board?.hasPeopleColumn == true {
                castList.setItems(DetailMapping.personRows(people))
                sections.append((.cast, castList))
            } else {
                sections.append((.cast, cast))
            }
        }
        let facts: [(DetailBoard.Slot, View)] = information.facts.isEmpty ? [] : [(.information, information)]
        sections += board == nil ? community.views.map { (.community, $0) } : communityAround(facts)
        sections.append((.related, related.view))
        if board == nil { sections += facts }
        present(hero: DetailMapping.hero(model.heroInfo(trakt: scores), progress: model.hasProgress ? model.progress.fraction : nil), artwork: model.heroArtwork,
                synopsis: model.hasSummary ? synopsis(of: item) : nil, synopsisTitle: item.visibleTitle, actions: actions(for: model),
                sections: sections.map(\.1), slots: sections.map(\.0))
    }

    /// The summary, without the bouts research lists after it once the fight card shows them.
    private func synopsis(of item: PlexMetadata) -> CoverableText? {
        guard let synopsis = item.visibleSynopsis, card != nil, !synopsis.isCovered else { return item.visibleSynopsis }
        return CoverableText(SportsCardFormat.synopsis(synopsis.text))
    }

    /// Asks the paired Crucible Server once for the fight card of a researched sports video.
    private func loadCard(for item: PlexMetadata) {
        guard card == nil, cardTask == nil, SportsCards.mayHaveCard(item) else { return }
        let ratingKey = ratingKey
        cardTask = Task { [weak self] in
            guard let answer = await SportsCards.card(ratingKey: ratingKey), !Task.isCancelled, let self else { return }
            self.card = answer
            self.rebuild()
        }
    }

    private func presentTape(_ bout: FightCardModel.Bout) {
        guard let window else { return }
        TaleOfTheTapeView(bout: bout, title: SportsCardFormat.taleOfTheTape).present(in: window)
    }

    private func actions(for model: MovieDetailModel) -> [DetailAction] {
        let item = model.item
        let primary = model.hasProgress ? String(localized: "\(model.playTitle) · \(model.progress.text)") : model.playTitle
        var list = [DetailAction(id: "primary", title: primary, symbol: "play.fill", isPrimary: true, behaviour: .run { [weak self] in self?.play(from: nil) })]
        if model.hasResumePosition {
            list.append(DetailAction(id: "startOver", title: String(localized: "Start Over"), symbol: "arrow.counterclockwise",
                                     behaviour: .run { [weak self] in self?.play(from: 0) }))
        }
        if Together.canStart(item) {
            list.append(DetailAction(id: TogetherMenu.item.id, title: TogetherCopy.title, symbol: Symbol(TogetherCopy.symbol), behaviour: .run { [weak self] in
                guard let self else { return }
                TogetherMenu.begin(item, at: model.resumePosition(offlineResumeSecs: nil), api: self.api, from: self)
            }))
        }
        list.append(DetailAction(id: "watched", title: model.watchedToggleTitle, symbol: item.isWatched ? "eye.slash" : "checkmark.circle",
                                 behaviour: .run { [weak self] in self?.markWatched(!item.isWatched) }))
        let current = rating.shown(served: model.userRating)
        let coversStars = current != nil && CoverBook.shared.covers(.stars, of: item.coverSubject)
        list.append(DetailAction(id: "rate", title: UserRatingCopy.actionTitle(for: current, isCovered: coversStars), symbol: current == nil ? "star" : "star.fill",
                                 behaviour: .run { [weak self] in self?.presentRating(title: item.visibleTitle, current: current) }))
        if let origin = ShareLinks.origin(of: item) {
            list.append(DetailAction(id: ShareLinks.item.id, title: SharingCopy.copyLink, symbol: ShareLinks.symbol, behaviour: .run { [weak self] in
                guard let self else { return }
                ShareLinks.copy(origin, api: self.api, from: self)
            }))
        }
        if let origin = WatchCardOrigin(item: item) {
            list.append(DetailAction(id: "shareCard", title: WatchCardScreen.title, symbol: "square.and.arrow.up",
                                     behaviour: .run { [weak self] in self?.openWatchCard(origin, rated: current) }))
        }
        if let checkIn = checkInAction(for: item, done: { [weak self] in self?.rebuild() }) { list.append(checkIn) }
        if item.isPlaylistable {
            list.append(DetailAction(id: "playlist", title: PlaylistFormat.addToPlaylist, symbol: "text.badge.plus", behaviour: .run { [weak self] in
                guard let self, let window = self.window else { return }
                PlaylistPicker.present(adding: [item], api: self.api, in: window)
            }))
        }
        if let value = model.audioButtonValue(selectedId: audioID) {
            list.append(DetailAction(id: "audio", title: String(localized: "Audio: \(value)"), behaviour: audioMenu(for: model)))
        }
        if let value = model.subtitleButtonValue(selectedId: subtitleID) {
            list.append(DetailAction(id: "subtitles", title: String(localized: "Subtitles: \(value)"), behaviour: subtitleMenu(for: model)))
        }
        if let name = model.collectionNames.first {
            let sectionId = item.librarySectionID.map(String.init)
            list.append(DetailAction(id: "collection", title: String(localized: "Part of \(name)"), symbol: "rectangle.stack",
                                     behaviour: .run { [weak self] in self?.openCollection(named: name, sectionId: sectionId) }))
        }
        if model.isEpisode, let route = model.showRoute {
            list.append(DetailAction(id: "goToShow", title: String(localized: "Go to Show"), symbol: "tv", behaviour: .run { [weak self] in self?.push(route) }))
        }
        if model.isEpisode, model.seasonKey != nil {
            list.append(DetailAction(id: "nextEpisode", title: String(localized: "Next Episode"), symbol: "forward.end.fill",
                                     behaviour: .run { [weak self] in self?.goToNextEpisode() }))
        }
        if let onWatchlist = isOnWatchlist, let guid = item.guid {
            list.append(DetailAction(id: "watchlist", title: onWatchlist ? WatchlistService.remove : WatchlistService.add,
                                     symbol: onWatchlist ? "bookmark.slash" : "bookmark",
                                     behaviour: .run { [weak self] in self?.setOnWatchlist(!onWatchlist, guid: guid) }))
        }
        list.append(CoverMenu.action(for: item.coverSubject, isShow: model.isEpisode))
        list.append(incompatibleAction(for: item))
        if let playback = playbackSettingsAction(for: item) { list.append(playback) }
        if let artwork = artworkAction(for: item) { list.append(artwork) }
        if let manage = manageAction(for: item) { list.append(manage) }
        if !copies.isEmpty {
            let copies = copies
            let items = copies.enumerated().map { index, copy in MenuView.Item(id: "\(index)", title: LibraryDuplicates.label(of: copy)) }
            list.append(DetailAction(id: "copies", title: LibraryDuplicates.otherCopiesTitle, symbol: "rectangle.on.rectangle",
                                     behaviour: .menu(title: LibraryDuplicates.otherCopiesTitle, items: items) { [weak self] chosen in
                guard let index = Int(chosen.id), copies.indices.contains(index), let key = copies[index].ratingKey else { return }
                self?.push(.item(ratingKey: key, mediaType: copies[index].mediaType, showRatingKey: nil, seasonRatingKey: nil))
            }))
        }
        return list
    }

    /// Looks up, once, the other copies of the title the server lists, for the Other Copies menu.
    private func loadCopies(of item: PlexMetadata) {
        guard copiesTask == nil else { return }
        let api = api
        copiesTask = Task { [weak self] in
            let found = await LibraryDuplicates.copies(of: item, api: api)
            guard let self, !found.isEmpty, !Task.isCancelled else { return }
            self.copies = found
            self.rebuild()
        }
    }

    private func audioMenu(for model: MovieDetailModel) -> DetailAction.Behaviour {
        let options = model.audioOptions(selectedId: audioID)
        let items = options.enumerated().map { index, option in
            MenuView.Item(id: "\(index)", title: option.title, detail: option.detail, isChecked: option.isSelected)
        }
        return .menu(title: String(localized: "Audio", comment: "Menu title for the audio track options"), items: items) { [weak self] chosen in
            guard let self, let index = Int(chosen.id), options.indices.contains(index) else { return }
            self.audioID = options[index].id
            self.tracksPicked = true
            self.rebuild()
        }
    }

    private func subtitleMenu(for model: MovieDetailModel) -> DetailAction.Behaviour {
        let options = model.subtitleOptions(selectedId: subtitleID).filter(\.isEnabled)
        var items = [MenuView.Item(id: "off", title: String(localized: "Off", comment: "Subtitle option that turns subtitles off"), isChecked: subtitleID == nil)]
        items += options.enumerated().map { index, option in
            MenuView.Item(id: "\(index)", title: option.title, detail: option.detail, isChecked: option.isSelected)
        }
        items.append(MenuView.Item(id: "search", title: SubtitleSearch.title, symbol: "magnifyingglass"))
        return .menu(title: String(localized: "Subtitles", comment: "Menu title for the subtitle options"), items: items) { [weak self] chosen in
            guard let self else { return }
            switch chosen.id {
            case "off":
                self.subtitleID = nil
            case "search":
                self.searchSubtitles(language: SubtitleLanguages.defaultCode())
                return
            default:
                guard let index = Int(chosen.id), options.indices.contains(index) else { return }
                self.subtitleID = options[index].id
            }
            self.tracksPicked = true
            self.rebuild()
        }
    }

    private func play(from position: Double?) {
        guard let model else { return }
        let resume = position ?? model.resumePosition(offlineResumeSecs: nil)
        rootView?.play(item: model.item, api: api, from: resume, tracks: tracksPicked ? (audioID, subtitleID) : nil)
    }

    /// Flips the button the moment it is pressed, then tells the server and reloads; a failure flips it back and says so.
    private func markWatched(_ watched: Bool) {
        guard let model else { return }
        setWatched(watched, ratingKey: model.item.id)
    }

    /// Marks `key` watched or unwatched, then loads the page and its season again.
    private func setWatched(_ watched: Bool, ratingKey key: String) {
        Task { [weak self] in
            guard let self else { return }
            do {
                try await WatchedService.setWatched(watched, ratingKey: key, api: self.api)
                self.seasonTask = nil
                self.reload()
            } catch {
                MidgarLog.error("Watched toggle failed: \(error)", category: .networking)
                self.alert(String(localized: "Couldn’t Update"), message: ConnectionError.message(for: error))
            }
        }
    }

    /// Opens the watch card screen for this title, carrying the rating the viewer has just given when there is one.
    private func openWatchCard(_ origin: WatchCardOrigin, rated: UserRating?) {
        rootView?.push(WatchCardScreen(api: api, origin: origin, rated: rated.map { (ratingKey, $0) }))
    }

    private func presentRating(title: String, current: UserRating?) {
        guard let window else { return }
        let panel = RatingPanelView(title: title, halfStars: current?.halfStars, clearTitle: String(localized: "Clear Rating"))
        panel.onCommit = { [weak self] halfStars in self?.rating.save(halfStars.flatMap(UserRating.init(halfStars:))) }
        panel.present(in: window)
    }

    private func openCast(_ id: String) {
        guard let person = person(id) else { return }
        openPerson(person, castmates: model?.castAndCrew ?? [], fromTitle: model?.personContextTitle)
    }

    private func person(_ id: String) -> PlexRole? {
        guard let index = Int(id.dropFirst("cast.".count)), let roles = model?.castAndCrew, roles.indices.contains(index) else { return nil }
        return PersonSeed(role: roles[index]).canOpen ? roles[index] : nil
    }

    private func goToNextEpisode() {
        guard let seasonKey = model?.seasonKey else { return }
        let ratingKey = ratingKey
        Task { [weak self] in
            guard let self else { return }
            do {
                guard let next = try await MovieDetailLoader.nextEpisode(after: ratingKey, inSeason: seasonKey, api: self.api),
                      let route = self.model?.nextEpisodeRoute(next) else { return }
                self.push(route)
            } catch {
                MidgarLog.error("Next episode lookup failed ratingKey=\(ratingKey): \(error)", category: .networking)
            }
        }
    }

    /// Finds out once whether the title is on the watchlist, so the page can offer the button that fits; an episode, a
    /// title without a guid or an account that cannot be reached leaves the button out.
    private func loadWatchlistState(for item: PlexMetadata) {
        guard isOnWatchlist == nil, watchlistTask == nil, let guid = item.guid, ["movie", "show"].contains(item.mediaType) else { return }
        let token = api.token
        watchlistTask = Task { [weak self] in
            guard let watchlist = try? await WatchlistService.items(token: token), !Task.isCancelled else { return }
            self?.isOnWatchlist = WatchlistService.contains(guid: guid, in: watchlist)
            self?.rebuild()
        }
    }

    private func setOnWatchlist(_ wanted: Bool, guid: String) {
        let token = api.token
        isOnWatchlist = wanted
        rebuild()
        Task { [weak self] in
            do {
                if wanted {
                    try await WatchlistService.add(guid: guid, token: token)
                } else {
                    try await WatchlistService.remove(guid: guid, token: token)
                }
            } catch {
                self?.isOnWatchlist = !wanted
                self?.rebuild()
                self?.alert(String(localized: "Couldn’t Update"), message: ConnectionError.message(for: error))
            }
        }
    }

    // MARK: Subtitle search

    private func searchSubtitles(language: String) {
        guard let model else { return }
        subtitlesBeforeSearch = Set(model.item.subtitleStreams.compactMap(\.id))
        let ratingKey = ratingKey
        Task { [weak self] in
            guard let self else { return }
            do {
                let found = try await SubtitleSearch.search(ratingKey: ratingKey, language: language, api: self.api)
                self.presentSubtitleChoices(found, language: language)
            } catch {
                MidgarLog.error("Subtitle search failed ratingKey=\(ratingKey): \(error)", category: .networking)
                self.alert(String(localized: "Couldn’t Load"), message: ConnectionError.message(for: error))
            }
        }
    }

    private func presentSubtitleChoices(_ found: [PlexSubtitleCandidate], language: String) {
        guard let window else { return }
        let name = SubtitleLanguages.name(for: language)
        var actions = found.prefix(8).map { candidate in
            let title = [candidate.perfectMatch ? "★" : nil, candidate.title, candidate.providerTitle].compactMap { $0 }.filter { !$0.isEmpty }
                .joined(separator: " · ")
            return AlertView.Action(title.isEmpty ? name : title) { [weak self] in self?.downloadSubtitle(candidate, language: language) }
        }
        actions.append(AlertView.Action(String(localized: "\(SubtitleSearch.languageTitle): \(name)")) { [weak self] in self?.chooseSubtitleLanguage() })
        actions.append(AlertView.Action(String(localized: "Cancel"), role: .cancel))
        AlertView(title: "\(SubtitleSearch.screenTitle) · \(name)", message: found.isEmpty ? SubtitleSearch.emptyText : nil, actions: Array(actions))
            .present(in: window)
    }

    private func chooseSubtitleLanguage() {
        guard let window else { return }
        let items = SubtitleLanguages.codes.map { MenuView.Item(id: $0, title: SubtitleLanguages.name(for: $0)) }
        let center = Rect(x: window.contentView.bounds.midX - 200, y: window.contentView.bounds.height * 0.2, width: 1, height: 1)
        let menu = MenuView(title: SubtitleSearch.languageTitle, items: items, anchor: center)
        menu.onSelect = { [weak self] chosen in self?.searchSubtitles(language: chosen.id) }
        menu.present(in: window)
    }

    private func downloadSubtitle(_ candidate: PlexSubtitleCandidate, language: String) {
        let ratingKey = ratingKey
        Task { [weak self] in
            guard let self else { return }
            do {
                try await SubtitleSearch.download(candidate, ratingKey: ratingKey, language: language, api: self.api)
                self.reload()
            } catch {
                self.alert(String(localized: "Couldn’t Download"), message: ConnectionError.message(for: error))
            }
        }
    }

    /// Once a downloaded subtitle shows up in the title's tracks it is the one selected.
    private func selectDownloadedSubtitle(in model: MovieDetailModel) {
        guard let before = subtitlesBeforeSearch,
              let added = model.item.subtitleStreams.compactMap(\.id).first(where: { !before.contains($0) }) else { return }
        subtitlesBeforeSearch = nil
        subtitleID = added
        tracksPicked = true
    }
}
