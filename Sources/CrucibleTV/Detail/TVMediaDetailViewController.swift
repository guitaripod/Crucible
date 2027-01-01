import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

/// Movie and episode detail: backdrop hero, Play or Resume, Start Over, Mark Watched, the Audio and
/// Subtitles menus, and for episodes Go to Show and Next Episode; below, an episode's whole season with
/// this episode lit, then Cast & Crew, More Like This and the Information panel. The screen refreshes
/// every time it appears, so it shows the new progress after playback.
@MainActor
final class TVMediaDetailViewController: TVDetailViewController, TVPlaybackOrigin {
    private let ratingKey: String
    private var model: MovieDetailModel?
    /// The page has read its title from the server, rather than opened on what another page knew of it.
    private var hasRead = false
    private lazy var scores: [TraktScore] = TraktScores.shared.cached(ratingKey: ratingKey)
    private var audioID: Int?
    private var subtitleID: Int?
    /// Whether the viewer picked audio or subtitles here; until then the screen shows the tracks playback would start with.
    private var tracksPicked = false
    private var extrasByID: [String: PlexMetadata] = [:]
    private var subtitlesBeforeSearch: Set<Int>?
    private var isOnWatchlist: Bool?
    /// The watchlist is being read alongside the page, so a second read is not started.
    private var watchlistPending = false
    private var copies: [PlexMetadata] = []
    private var copiesLoadedFor: String?
    private lazy var card: FightCardSheet? = SportsCards.cached(ratingKey: ratingKey).map { FightCardSheet($0) }
    private var cardTask: Task<Void, Never>?
    private lazy var watchlistSlot = makeTaskSlot()
    private lazy var subtitleSearchSlot = makeTaskSlot()
    private lazy var nextEpisodeSlot = makeTaskSlot()
    private lazy var seasonSlot = makeTaskSlot()
    /// An episode's season, read again each time the page is, so what was just watched shows as watched.
    private lazy var season = TVSeasonShelf(ratingKey: ratingKey)
    private lazy var rating = RatingSaver(
        api: env.api,
        ratingKey: ratingKey,
        changed: { [weak self] in self?.rebuild() },
        reload: { [weak self] in self?.reload() },
        failed: { [weak self] in self?.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: String(localized: "Your rating was not saved.")) }
    )

    init(env: TVAppEnvironment, ratingKey: String) {
        self.ratingKey = ratingKey
        super.init(env: env)
    }

    /// The page of an episode the viewer reached in the player, opened on what is known of it so it is there at once, with the
    /// season it is in when that is known too.
    private convenience init(env: TVAppEnvironment, reached episode: PlexMetadata, showKey: String?, season episodes: [PlexMetadata]?) {
        self.init(env: env, ratingKey: episode.id)
        model = MovieDetailModel(item: episode, showRatingKey: showKey, seasonRatingKey: episode.parentRatingKey)
        if let episodes { season.apply(episodes) }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        guard model != nil else { return }
        rebuild()
        if let current = season.revealOnce() { scrollShelf(to: current) }
    }

    override var landingShowKey: String? { model.flatMap { $0.isEpisode ? $0.showKey : nil } }

    override func catchUp(with news: PlaybackBookmark.News) {
        guard let current = model, !news.titles.isEmpty else { return }
        model = current.applying(news.titles)
        season.apply(news.titles)
        rebuild()
    }

    /// An episode page follows the viewer: when they went on to other episodes, or finished this one, the page of the episode
    /// they are at now takes its place, with focus on Play. Menu still leads back to where this page was opened from.
    func playerWillLeave() -> UIViewController {
        guard let model, let showKey = landingShowKey else { return self }
        let news = playbackBookmark.peek(inShow: showKey)
        let listed = season.episodes?.map { $0.applying(news.titles) }
        guard let left = news.landing, let episode = left.target(among: listed ?? [model.item]), episode.id != ratingKey else { return self }
        let sameSeason = listed?.contains { $0.id == episode.id } == true
        let page = TVMediaDetailViewController(env: env, reached: episode.applying(news.titles), showKey: showKey, season: sameSeason ? listed : nil)
        guard TVNavigation.replaceCovered(self, with: page) else { return self }
        MidgarLog.notice("Back from the player: the page of \(ratingKey) gave way to \(episode.id), left \(left.ratingKey) finished=\(left.finished)", category: .playback)
        return page
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("detail")
    }

    override var communityKey: String? { ratingKey }

    override var coverSubject: CoverSubject? { model?.item.coverSubject }

    override func coversChanged() {
        easeIn { self.rebuild() }
    }

    override var fightCard: FightCardSheet? {
        guard let card, !card.bouts.isEmpty else { return nil }
        return card
    }

    /// An unnamed video with no fight card has room for the invitation to the server that would name it.
    override var serverInvitePlace: ServerInvite.Place? {
        guard fightCard == nil, let item = model?.item, ServerInvite.suits(item) else { return nil }
        return .video
    }

    override var followedRatingKeys: [String] {
        [ratingKey, model?.item.parentRatingKey, model?.item.grandparentRatingKey].compactMap { $0 }
    }

    override func fetch() async {
        let isFirst = !hasRead
        let scoresTask = isFirst ? startScores() : nil
        let watchlistTask = isFirst && isOnWatchlist == nil && model?.isEpisode != true ? startWatchlist() : nil
        do {
            guard let loaded = try await MovieDetailLoader.load(api: env.api, ratingKey: ratingKey) else {
                if !hasContent { showUnavailable(DetailMessage.itemUnavailable) }
                return
            }
            seedRelated(for: loaded.item, server: loaded.related)
            let relatedTask = startRelated(for: loaded.item)
            async let settledScores = settle(scoresTask)
            async let settledWatchlist = settle(watchlistTask)
            async let settledRelated = settleRelated(relatedTask)
            let (scoresIn, watchlistIn, relatedIn) = await (settledScores, settledWatchlist, settledRelated)
            guard !Task.isCancelled else { return }
            if let scoresIn { scores = scoresIn }
            if let watchlistIn { isOnWatchlist = Self.contains(loaded.item, in: watchlistIn) }
            if let relatedIn { applyRelatedTitles(relatedIn) }
            watchlistPending = watchlistIn == nil && watchlistTask != nil
            adopt(loaded)
            if scoresIn == nil, let scoresTask { finish(scoresTask) { $0.scores = $1 } }
            if relatedIn == nil, let relatedTask {
                finishRelated(relatedTask) { [weak self] in self?.rebuild() }
            }
            if watchlistIn == nil, let watchlistTask {
                finish(watchlistTask) { screen, watchlist in
                    screen.watchlistPending = false
                    screen.isOnWatchlist = Self.contains(loaded.item, in: watchlist)
                }
            }
        } catch {
            guard !Task.isCancelled else { return }
            MidgarLog.error("Detail load failed ratingKey=\(ratingKey): \(error.localizedDescription)", category: .networking)
            if !hasContent { showFailure(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription) }
        }
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        if declinesRelatedPlay(itemIdentifier(at: indexPath)) { return false }
        if case .episode(let id)? = itemIdentifier(at: indexPath), let episode = season.episode(id), episode.id != ratingKey {
            play(TVPlaybackRequest(item: episode))
            return true
        }
        play(startingAt: nil)
        return true
    }

    override func contextMenu(for item: Item) -> UIMenu? {
        if case .related(let id) = item { return relatedContextMenu(for: id) }
        guard case .episode(let id) = item, let episode = season.episode(id), episode.id != ratingKey else { return nil }
        return TVSeasonShelf.menu(for: episode, play: { [weak self] in self?.play($0) }, markWatched: { [weak self] in self?.markWatched($0, ratingKey: episode.id) },
                                  artwork: TVArtworkMenu.elements(for: episode, api: env.api, host: self) { [weak self] in self?.reload() },
                                  share: TVShareActions.element(for: episode, api: env.api, host: self))
    }

    override var shelfEntryItem: Item? { season.currentItem }

    /// Another episode of the season opens in this page's place, so Menu still leads back to where the viewer came from.
    private func openSibling(_ episode: PlexMetadata) {
        guard let route = model?.nextEpisodeRoute(episode) else { return }
        TVNavigation.replace(self, with: TVScreens.screen(for: route, env: env))
    }

    /// Reads the episode's season for the shelf under the actions; the first answer scrolls the shelf to this episode, so Down
    /// from the actions lands on it.
    private func loadSeason(of loaded: MovieDetailModel) {
        guard loaded.isEpisode, let seasonKey = loaded.seasonKey else { return }
        let api = env.api
        seasonSlot.run { [weak self] in
            let answer = await TVSeasonShelf.read(seasonKey, api: api)
            guard !Task.isCancelled, let self else { return }
            season.apply(answer)
            rebuild()
            if let current = season.revealOnce() { scrollShelf(to: current) }
        }
    }

    override func didSelect(_ item: Item) {
        switch item {
        case .related(let id):
            openRelated(id)
        case .extra(let id):
            if let extra = extrasByID[id], let title = model?.item { playExtra(extra, of: title) }
        case .episode(let id):
            guard let episode = season.episode(id) else { return }
            if episode.id == ratingKey { play(startingAt: nil) } else { openSibling(episode) }
        case .person(let id):
            if let person = person(withID: id), let model {
                TVNavigation.push(TVScreens.person(env, person: person, castmates: model.castAndCrew, fromTitle: model.personContextTitle), from: self)
            }
        default:
            break
        }
    }

    /// The best matches the server finds for the title in `language` as the buttons of an alert, with a button to change the language.
    /// Finds out whether the title is on the watchlist, once, so the screen can offer the button that fits; a title that cannot be saved
    /// there (an episode, one with no guid) or an account that cannot be reached leaves the button out.
    private func loadWatchlistState(for item: PlexMetadata) {
        guard isOnWatchlist == nil, !watchlistPending, let guid = item.guid, ["movie", "show"].contains(item.mediaType) else { return }
        let token = env.api.token
        watchlistSlot.run { [weak self] in
            guard let watchlist = try? await WatchlistService.items(token: token), !Task.isCancelled else { return }
            self?.isOnWatchlist = WatchlistService.contains(guid: guid, in: watchlist)
            self?.rebuild()
        }
    }

    private func setOnWatchlist(_ wanted: Bool, guid: String) {
        let token = env.api.token
        isOnWatchlist = wanted
        rebuild()
        watchlistSlot.run(.keepAlive) { [weak self] in
            do {
                if wanted {
                    try await WatchlistService.add(guid: guid, token: token)
                } else {
                    try await WatchlistService.remove(guid: guid, token: token)
                }
            } catch {
                self?.isOnWatchlist = !wanted
                self?.rebuild()
                self?.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: error.localizedDescription)
            }
        }
    }

    private func searchSubtitles(language: String) {
        guard let model, presentedViewController == nil else { return }
        subtitlesBeforeSearch = Set(model.item.subtitleStreams.compactMap(\.id))
        let ratingKey = ratingKey
        let api = env.api
        subtitleSearchSlot.run { [weak self] in
            do {
                let found = try await SubtitleSearch.search(ratingKey: ratingKey, language: language, api: api)
                guard !Task.isCancelled, let self else { return }
                presentSubtitleChoices(found, language: language)
            } catch {
                guard !Task.isCancelled, let self else { return }
                MidgarLog.error("Subtitle search failed ratingKey=\(ratingKey): \(error.localizedDescription)", category: .networking)
                presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }

    private func presentSubtitleChoices(_ found: [PlexSubtitleCandidate], language: String) {
        guard presentedViewController == nil else { return }
        let name = SubtitleLanguages.name(for: language)
        let alert = UIAlertController(
            title: "\(SubtitleSearch.screenTitle) · \(name)",
            message: found.isEmpty ? SubtitleSearch.emptyText : nil,
            preferredStyle: .alert
        )
        for candidate in found.prefix(8) {
            let title = [candidate.perfectMatch ? "\u{2605}" : nil, candidate.title, candidate.providerTitle].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            alert.addAction(UIAlertAction(title: title.isEmpty ? name : title, style: .default) { [weak self] _ in
                self?.downloadSubtitle(candidate, language: language)
            })
        }
        alert.addAction(UIAlertAction(title: String(localized: "\(SubtitleSearch.languageTitle): \(name)"), style: .default) { [weak self] _ in
            self?.chooseSubtitleLanguage()
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: TVMotion.animationsEnabled)
    }

    private func chooseSubtitleLanguage() {
        guard presentedViewController == nil else { return }
        let alert = UIAlertController(title: SubtitleSearch.languageTitle, message: nil, preferredStyle: .alert)
        for code in SubtitleLanguages.codes {
            alert.addAction(UIAlertAction(title: SubtitleLanguages.name(for: code), style: .default) { [weak self] _ in
                self?.searchSubtitles(language: code)
            })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: TVMotion.animationsEnabled)
    }

    private func downloadSubtitle(_ candidate: PlexSubtitleCandidate, language: String) {
        let ratingKey = ratingKey
        let api = env.api
        subtitleSearchSlot.run(.keepAlive) { [weak self] in
            do {
                try await SubtitleSearch.download(candidate, ratingKey: ratingKey, language: language, api: api)
                self?.reload()
            } catch {
                self?.presentAlert(title: String(localized: "Couldn\u{2019}t Download"), message: error.localizedDescription)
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

    private func playExtra(_ extra: PlexMetadata, of title: PlexMetadata) {
        play(TVPlaybackRequest(
            ratingKey: extra.id,
            mediaType: PlaybackRequest.extraMediaType,
            display: TVPlaybackRequest.Display(
                title: extra.title,
                showName: title.title,
                seasonNumber: nil,
                episodeNumber: nil,
                posterPath: title.thumb ?? extra.thumb,
                durationSeconds: extra.durationSecs
            )
        ))
    }

    private func person(withID id: String) -> PlexRole? {
        guard let index = Int(id.dropFirst("cast.".count)), let roles = model?.castAndCrew, roles.indices.contains(index) else { return nil }
        return PersonSeed(role: roles[index]).canOpen ? roles[index] : nil
    }

    /// The languages last chosen on the episode's show, which the episode starts in.
    private func rememberedLanguages(for loaded: MovieDetailModel) -> TrackLanguages? {
        guard loaded.isEpisode else { return nil }
        return ShowTrackMemory.languages(forShow: loaded.showKey, server: ServerBootstrap.savedMachineIdentifier)
    }

    /// Starts fetching Trakt's scores for the meta line alongside the page, when Trakt is connected and none are cached.
    private func startScores() -> Task<[TraktScore], Never>? {
        guard TraktAccount.shared.isConnected, scores.isEmpty else { return nil }
        let ratingKey = ratingKey, api = env.api
        return Task { await TraktScores.shared.scores(ratingKey: ratingKey, api: api) }
    }

    /// Starts reading the watchlist alongside the page, so the screen knows which watchlist button to show in its first pass.
    private func startWatchlist() -> Task<[PlexMetadata]?, Never> {
        let token = env.api.token
        return Task { try? await WatchlistService.items(token: token) }
    }

    private static func contains(_ item: PlexMetadata, in watchlist: [PlexMetadata]?) -> Bool? {
        guard let watchlist, let guid = item.guid, ["movie", "show"].contains(item.mediaType) else { return nil }
        return WatchlistService.contains(guid: guid, in: watchlist)
    }

    private func settle<Value: Sendable>(_ task: Task<Value, Never>?) async -> Value? {
        guard let task else { return nil }
        return await Settle.value(of: task, within: Settle.detailGrace)
    }

    /// What arrived after the page appeared eases in with one refresh.
    private func finish<Value: Sendable>(_ task: Task<Value, Never>, apply: @escaping @MainActor (TVMediaDetailViewController, Value) -> Void) {
        Task { [weak self] in
            let value = await task.value
            guard let self, !Task.isCancelled else { return }
            apply(self, value)
            easeIn { self.rebuild() }
        }
    }

    private func adopt(_ loaded: MovieDetailModel) {
        hasRead = true
        model = loaded
        rating.loaded()
        let tracks = loaded.reconciledTracks(
            audioId: audioID,
            subtitleId: subtitleID,
            viewerPicked: tracksPicked,
            remembered: rememberedLanguages(for: loaded),
            captionLanguage: SystemCaptions.alwaysOnLanguage
        )
        audioID = tracks.audioId
        subtitleID = tracks.subtitleId
        selectDownloadedSubtitle(in: loaded)
        loadWatchlistState(for: loaded.item)
        loadCopies(of: loaded.item)
        loadFightCard(for: loaded.item)
        rebuild()
        loadSeason(of: loaded)
    }

    /// Asks the paired Crucible Server, once, for the fight card of a video that can have one.
    private func loadFightCard(for item: PlexMetadata) {
        guard card == nil, cardTask == nil, SportsCards.mayHaveCard(item) else { return }
        let ratingKey = ratingKey
        cardTask = Task { [weak self] in
            guard let answer = await SportsCards.card(ratingKey: ratingKey), !Task.isCancelled, let self else { return }
            card = FightCardSheet(answer)
            rebuild()
        }
    }

    /// Looks up, once, the other copies of the title the server lists, for the Other Copies menu.
    private func loadCopies(of item: PlexMetadata) {
        guard copiesLoadedFor != item.id else { return }
        copiesLoadedFor = item.id
        let api = env.api
        Task { [weak self] in
            let found = await LibraryDuplicates.copies(of: item, api: api)
            guard let self, !found.isEmpty else { return }
            copies = found
            rebuild()
        }
    }

    private func copiesMenu() -> UIMenu {
        UIMenu(title: LibraryDuplicates.otherCopiesTitle, children: copies.map { copy in
            UIAction(title: LibraryDuplicates.label(of: copy), image: UIImage(systemName: "square.on.square")) { [weak self] _ in
                guard let key = copy.ratingKey else { return }
                self?.push(.item(ratingKey: key, mediaType: copy.mediaType, showRatingKey: nil, seasonRatingKey: nil))
            }
        })
    }

    private func rebuild() {
        guard let model else { return }
        let extras = model.extras
        extrasByID = Dictionary(extras.map { ("extra.\($0.id)", $0) }, uniquingKeysWith: { first, _ in first })
        present(content(for: model))
    }

    private func content(for model: MovieDetailModel) -> TVDetailContent {
        let item = model.item
        var facts = model.facts
        if !item.genres.isEmpty {
            facts.insert(DetailFact(key: String(localized: "Genres"), value: item.genres.joined(separator: ", ")), at: 0)
        }
        let listsSeason = model.isEpisode && model.seasonKey != nil && !season.failed
        return TVDetailContent(
            artwork: model.heroArtwork,
            header: TVDetailMapping.heroInfo(model.heroInfo(trakt: scores), progress: model.hasProgress ? model.progress.fraction : nil),
            synopsis: model.hasSummary ? synopsis(of: item) : nil,
            synopsisTitle: item.visibleTitle,
            actions: actions(for: model),
            episodesHeader: listsSeason ? season.header(of: model) : nil,
            episodes: listsSeason ? season.cards(of: model) : [],
            showsEpisodes: listsSeason,
            episodesState: season.episodes == nil ? .loading : .loaded,
            extras: model.extras.map { TVCardItem(id: "extra.\($0.id)", artworkPath: $0.thumb, title: $0.title, subtitle: DetailExtras.subtitle($0), placeholderSymbol: "film") },
            cast: TVDetailMapping.people(model.castAndCrew),
            related: currentRelatedCards(),
            facts: facts
        )
    }

    /// What the title is about, without the card a fight night's own section lists, out of focus while the viewer has it blurred.
    private func synopsis(of item: PlexMetadata) -> CoverableText? {
        let subject = item.coverSubject
        return CoverableText(item.summary.map { fightCard == nil ? $0 : SportsCardFormat.synopsis($0) }, isCovered: CoverBook.shared.covers(subject.synopsisTopic, of: subject))
    }

    private func actions(for model: MovieDetailModel) -> [TVDetailAction] {
        let item = model.item
        let primaryTitle = model.hasProgress ? String(localized: "\(model.playTitle) · \(model.progress.text)") : model.playTitle
        var actions = [
            TVDetailAction(
                kind: .primary,
                title: primaryTitle,
                symbol: "play.fill",
                appearance: .primary,
                accessibilityLabel: model.playAccessibilityLabel,
                handler: { [weak self] in self?.play(startingAt: nil) }
            ),
        ]
        if model.hasResumePosition {
            actions.append(TVDetailAction(
                kind: .startOver,
                title: String(localized: "Start Over"),
                symbol: "arrow.counterclockwise",
                handler: { [weak self] in self?.play(startingAt: 0) }
            ))
        }
        if Together.canStart(item) {
            actions.append(TVDetailAction(kind: .together, title: TogetherCopy.title, symbol: TogetherCopy.symbol, handler: { [weak self] in
                guard let self else { return }
                Together.shared.begin(item, at: model.resumePosition(offlineResumeSecs: nil), api: env.api) { [weak self] in TogetherMenu.alert($0, over: self) }
            }))
        }
        TVDetailAction.uncover(coverSubject).map { actions.append($0) }
        actions.append(TVDetailAction(
            kind: .watched,
            title: model.watchedToggleTitle,
            symbol: item.isWatched ? "eye.slash" : "checkmark.circle",
            handler: { [weak self] in self?.markWatched(!item.isWatched, ratingKey: item.id) }
        ))
        let current = rating.shown(served: model.userRating)
        let coversRating = CoverBook.shared.covers(.stars, of: item.coverSubject)
        actions.append(TVDetailAction(
            kind: .rate,
            title: UserRatingCopy.actionTitle(for: current, isCovered: coversRating),
            symbol: current == nil ? "star" : "star.fill",
            accessibilityLabel: UserRatingCopy.accessibilityLabel(for: current, isCovered: coversRating),
            handler: { [weak self] in
                guard let self else { return }
                presentRating(title: item.visibleTitle, rating: current) { self.rating.save($0) }
            }
        ))
        if SharedTitles.isAvailable, let origin = WatchCardOrigin(item: item) {
            actions.append(TVDetailAction(kind: .share, title: SharingCopy.share, symbol: TVShareActions.symbol, handler: { [weak self] in
                guard let self else { return }
                TVShareActions.share(origin, title: item.title, api: env.api, from: self)
            }))
        }
        if TraktAccount.shared.isConnected, TraktAccount.shared.choices.sendsChanges {
            let checkedIn = TraktCheckin.isCheckedIn(to: item.id)
            actions.append(TVDetailAction(
                kind: .checkIn,
                title: checkedIn ? TraktCopy.cancelCheckIn : TraktCopy.checkIn,
                symbol: checkedIn ? "mappin.slash" : "mappin.and.ellipse",
                handler: { [weak self] in self?.checkIn(ratingKey: item.id, durationSecs: item.durationSecs) { self?.rebuild() } }
            ))
        }
        if item.isPlaylistable {
            actions.append(TVDetailAction(
                kind: .playlist,
                title: PlaylistFormat.addToPlaylist,
                symbol: "text.badge.plus",
                handler: { [weak self] in
                    guard let self else { return }
                    TVPlaylistPicker.present(adding: [item], env: env, from: self)
                }
            ))
        }
        if let value = model.audioButtonValue(selectedId: audioID) {
            actions.append(TVDetailAction(
                kind: .audio,
                title: String(localized: "Audio: \(value)"),
                menu: audioMenu(for: model),
                accessibilityLabel: String(localized: "Audio, \(value)")
            ))
        }
        if let value = model.subtitleButtonValue(selectedId: subtitleID) {
            actions.append(TVDetailAction(
                kind: .subtitles,
                title: String(localized: "Subtitles: \(value)"),
                menu: subtitleMenu(for: model),
                accessibilityLabel: String(localized: "Subtitles, \(value)")
            ))
        }
        if let name = model.collectionNames.first {
            let sectionId = item.librarySectionID.map(String.init)
            actions.append(TVDetailAction(
                kind: .collection,
                title: String(localized: "Part of \(name)"),
                symbol: "rectangle.stack",
                accessibilityLabel: String(localized: "Part of the \(name) collection"),
                handler: { [weak self] in
                    guard let self else { return }
                    TVScreens.openCollection(named: name, sectionId: sectionId, env: env, from: self)
                }
            ))
        }
        if model.isEpisode, let route = model.showRoute {
            actions.append(TVDetailAction(kind: .goToShow, title: String(localized: "Go to Show"), symbol: "tv", handler: { [weak self] in self?.push(route) }))
        }
        if model.isEpisode, model.seasonKey != nil {
            actions.append(TVDetailAction(
                kind: .nextEpisode,
                title: String(localized: "Next Episode"),
                symbol: "forward.end.fill",
                handler: { [weak self] in self?.goToNextEpisode() }
            ))
        }
        if let onWatchlist = isOnWatchlist, let guid = item.guid {
            actions.append(TVDetailAction(
                kind: .watchlist,
                title: onWatchlist ? WatchlistService.remove : WatchlistService.add,
                symbol: onWatchlist ? "bookmark.slash" : "bookmark",
                handler: { [weak self] in self?.setOnWatchlist(!onWatchlist, guid: guid) }
            ))
        }
        if let owner = TitleRulesStore.owner(of: item) {
            actions.append(TVDetailAction(kind: .titleRules, title: TitleRulesCopy.pageTitle, symbol: "slider.horizontal.3", handler: { [weak self] in
                guard let self else { return }
                TVNavigation.push(TVTitleRulesViewController(ratingKey: owner.ratingKey, name: owner.name, isShow: owner.isShow), from: self)
            }))
        }
        if ["movie", "episode"].contains(item.mediaType) { actions.append(.covers(item.coverSubject, isShow: model.isEpisode)) }
        actions.append(TVIncompatibleAction.button(for: item, env: env, host: self, reload: { [weak self] in self?.reload() }))
        if let manage = TVManageMenus.itemMenu(for: item, env: env, host: self, leavesScreenWhenDeleted: true, reload: { [weak self] in self?.reload() }) {
            let artwork = TVArtworkMenu.elements(for: item, api: env.api, host: self) { [weak self] in self?.reload() }
            actions.append(TVDetailAction(kind: .manage, title: ManageCopy.menuTitle, symbol: "wrench.and.screwdriver", menu: manage.replacingChildren(artwork + manage.children)))
        }
        if !copies.isEmpty {
            actions.append(TVDetailAction(kind: .copies, title: LibraryDuplicates.otherCopiesTitle, symbol: "square.on.square", menu: copiesMenu()))
        }
        return actions
    }

    private func audioMenu(for model: MovieDetailModel) -> UIMenu {
        let actions = model.audioOptions(selectedId: audioID).map { option in
            let action = UIAction(title: option.title, state: option.isSelected ? .on : .off) { [weak self] _ in
                self?.audioID = option.id
                self?.tracksPicked = true
                self?.rebuild()
            }
            action.subtitle = option.detail
            return action
        }
        return UIMenu(title: String(localized: "Audio", comment: "Menu title for the audio track options"), options: .singleSelection, children: actions)
    }

    private func subtitleMenu(for model: MovieDetailModel) -> UIMenu {
        let off = UIAction(title: String(localized: "Off", comment: "Subtitle option that turns subtitles off"), state: subtitleID == nil ? .on : .off) { [weak self] _ in
            self?.subtitleID = nil
            self?.tracksPicked = true
            self?.rebuild()
        }
        let actions = model.subtitleOptions(selectedId: subtitleID).map { option in
            let action = UIAction(
                title: option.title,
                attributes: option.isEnabled ? [] : .disabled,
                state: option.isSelected ? .on : .off
            ) { [weak self] _ in
                guard option.isEnabled else { return }
                self?.subtitleID = option.id
                self?.tracksPicked = true
                self?.rebuild()
            }
            action.subtitle = option.detail
            return action
        }
        let search = UIAction(title: SubtitleSearch.title, image: UIImage(systemName: "magnifyingglass")) { [weak self] _ in
            self?.searchSubtitles(language: SubtitleLanguages.defaultCode())
        }
        let choices = UIMenu(title: "", options: [.singleSelection, .displayInline], children: [off] + actions)
        return UIMenu(title: String(localized: "Subtitles", comment: "Menu title for the subtitle options"), children: [choices, UIMenu(options: .displayInline, children: [search])])
    }

    private func play(startingAt position: Double?) {
        guard let request = request(startingAt: position) else { return }
        play(request)
    }

    private func request(startingAt position: Double?) -> TVPlaybackRequest? {
        guard let model else { return nil }
        let resume = position ?? model.resumePosition(offlineResumeSecs: nil)
        return TVPlaybackRequest(
            item: model.item,
            resumeSeconds: resume,
            selectedAudioStreamID: audioID,
            selectedSubtitleStreamID: subtitleID,
            following: position == nil ? .resume : nil
        )
    }

    override var poisedRequest: TVPlaybackRequest? { request(startingAt: nil) }

    private func goToNextEpisode() {
        guard let seasonKey = model?.seasonKey else { return }
        nextEpisodeSlot.run { [weak self] in
            guard let self else { return }
            do {
                guard let next = try await MovieDetailLoader.nextEpisode(after: ratingKey, inSeason: seasonKey, api: env.api),
                      let route = model?.nextEpisodeRoute(next) else { return }
                push(route)
            } catch {
                MidgarLog.error("Next episode lookup failed ratingKey=\(ratingKey): \(error.localizedDescription)", category: .networking)
            }
        }
    }
}
