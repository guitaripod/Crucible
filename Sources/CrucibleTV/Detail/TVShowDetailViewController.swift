import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Show detail: the hero with Play or Continue for the up-next episode and a Mark Watched menu, a
/// row of season chips (selection is a press, never focus), the selected season's episodes, then
/// Cast & Crew and More Like This. The screen refreshes every time it appears.
@MainActor
final class TVShowDetailViewController: TVDetailViewController {
    private let showKey: String
    private let initialSeasonKey: String?
    private var model: ShowDetailModel?
    private lazy var scores: [TraktScore] = TraktScores.shared.cached(ratingKey: showKey)
    private var offersRequest = false
    /// Seerr's answer about the show, asked for as soon as the show itself arrived.
    private var pendingRequestTask: Task<Bool, Never>?
    private lazy var seasonSlot = makeTaskSlot()
    private lazy var requestSlot = makeTaskSlot()
    private var loadingSeasonKey: String?
    private var episodesByID: [String: PlexMetadata] = [:]
    private var missingByID: [String: MissingEpisode] = [:]
    private lazy var gapsSlot = makeTaskSlot()
    /// Whether the season the screen was opened on, when it is one the server lacks, has been shown once the catalogue answered.
    private var openedInitialMissingSeason = false
    /// The viewer chose a season themselves, which a late catalogue answer never overrides.
    private var viewerPickedSeason = false
    private var showsSkipped = false
    private var highlightsOnly = false
    private var isOnWatchlist: Bool?
    private var watchlistPending = false
    private lazy var watchlistSlot = makeTaskSlot()
    private lazy var rating = RatingSaver(
        api: env.api,
        ratingKey: showKey,
        changed: { [weak self] in self?.rebuild() },
        reload: { [weak self] in self?.reload() },
        failed: { [weak self] in self?.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: String(localized: "Your rating was not saved.")) }
    )

    override var communityKey: String? { showKey }

    override var coverSubject: CoverSubject? { model?.show.coverSubject }

    override func coversChanged() {
        easeIn { self.rebuild() }
    }

    /// A show whose page offers a Previously On has room for the invitation to the server that writes a better one.
    override var serverInvitePlace: ServerInvite.Place? {
        guard let model, PreviouslyOnRequest.offer(model) != .none else { return nil }
        return .show
    }

    override var followedRatingKeys: [String] {
        guard let model else { return [showKey] }
        return [showKey, model.show.id] + model.seasons.map(\.id) + model.allEpisodes.map(\.id) + model.episodes.map(\.id)
    }

    override var followedSectionID: String? { model?.show.librarySectionID.map(String.init) }

    init(env: TVAppEnvironment, ratingKey: String, initialSeasonKey: String?) {
        showKey = ratingKey
        self.initialSeasonKey = initialSeasonKey
        super.init(env: env)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("show")
    }

    override func fetch() async {
        let isFirst = model == nil
        let scoresTask = isFirst ? startScores() : nil
        let watchlistTask = isFirst && isOnWatchlist == nil ? startWatchlist() : nil
        pendingRequestTask = nil
        do {
            let loaded = try await ShowDetailLoader.load(
                api: env.api,
                showRatingKey: showKey,
                initialSeasonKey: initialSeasonKey,
                selectedSeasonKey: { [weak self] in self?.model?.selectedSeasonKey },
                onShow: { [weak self] show in
                    guard isFirst, let self else { return }
                    pendingRequestTask = startRequestState(for: show)
                }
            )
            guard let loaded else {
                if !hasContent { showUnavailable(DetailMessage.showUnavailable) }
                return
            }
            seasonSlot.cancel()
            loadingSeasonKey = nil
            let (kept, follow) = Self.keepingGaps(of: model, in: loaded)
            seedRelated(for: kept.show, server: kept.related)
            let relatedTask = startRelated(for: kept.show)
            let requestTask = pendingRequestTask
            async let settledScores = settle(scoresTask)
            async let settledRequest = settle(requestTask)
            async let settledRelated = settleRelated(relatedTask)
            async let settledWatchlist = settle(watchlistTask)
            let (scoresIn, requestIn, relatedIn, watchlistIn) = await (settledScores, settledRequest, settledRelated, settledWatchlist)
            guard !Task.isCancelled else { return }
            if let scoresIn { scores = scoresIn }
            if let requestIn { offersRequest = requestIn }
            if let relatedIn { applyRelatedTitles(relatedIn) }
            if let watchlistIn { isOnWatchlist = Self.contains(kept.show, in: watchlistIn) }
            watchlistPending = watchlistIn == nil && watchlistTask != nil
            model = kept
            rating.loaded()
            rebuild()
            if let follow { loadSeason(follow) }
            loadGaps()
            if scoresIn == nil, let scoresTask { finish(scoresTask) { $0.scores = $1 } }
            if requestIn == nil, let requestTask { finish(requestTask) { $0.offersRequest = $1 } }
            if relatedIn == nil, let relatedTask {
                finishRelated(relatedTask) { [weak self] in self?.rebuild() }
            }
            if watchlistIn == nil, let watchlistTask {
                let show = kept.show
                finish(watchlistTask) { screen, watchlist in
                    screen.watchlistPending = false
                    screen.isOnWatchlist = Self.contains(show, in: watchlist)
                }
            }
            if !isFirst { loadRequestState() }
        } catch {
            guard !Task.isCancelled else { return }
            MidgarLog.error("Show load failed ratingKey=\(showKey): \(error.localizedDescription)", category: .networking)
            if !hasContent { showFailure(title: String(localized: "Failed to load"), message: error.localizedDescription) }
        }
    }

    override var landingShowKey: String? { showKey }

    /// After an evening of episodes the page opens where the viewer stopped, in whatever season that is: on the episode they
    /// left, or on the next one when they left in the credits.
    override func catchUp(with news: PlaybackBookmark.News) {
        guard let current = model else { return }
        let updated = current.applying(news.titles)
        guard let left = news.landing, let episode = updated.landingEpisode(for: left) else {
            model = updated
            rebuild()
            return
        }
        seasonSlot.cancel()
        loadingSeasonKey = nil
        model = updated.showingSeason(of: episode)
        let card = Item.episode("episode.\(episode.id)")
        rebuild()
        if !lists(card) {
            showsSkipped = true
            highlightsOnly = false
            rebuild()
        }
        MidgarLog.notice("Back from the player: cursor to \(episode.id), left \(left.ratingKey) finished=\(left.finished)", category: .playback)
        landFocus(on: card)
    }

    private func lists(_ card: Item) -> Bool {
        guard case .episode(let id) = card else { return false }
        return episodesByID[id] != nil
    }

    override func didSelect(_ item: Item) {
        switch item {
        case .season(let id):
            viewerPickedSeason = true
            selectSeason(id)
        case .episode(let id):
            if let episode = episodesByID[id] { play(TVPlaybackRequest(item: episode)) }
            if missingByID[id] != nil { requestMissing() }
        case .related(let id):
            openRelated(id)
        case .person(let id):
            if let person = person(withID: id), let model {
                let cast = MovieDetailModel(item: model.show).castAndCrew
                TVNavigation.push(TVScreens.person(env, person: person, castmates: cast, fromTitle: model.show.title), from: self)
            }
        default:
            break
        }
    }

    private func person(withID id: String) -> PlexRole? {
        guard let index = Int(id.dropFirst("cast.".count)), let model else { return nil }
        let roles = MovieDetailModel(item: model.show).castAndCrew
        guard roles.indices.contains(index) else { return nil }
        return PersonSeed(role: roles[index]).canOpen ? roles[index] : nil
    }

    override func retryEpisodes() {
        guard let key = model?.selectedSeasonKey else { return }
        loadSeason(key)
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        if declinesRelatedPlay(itemIdentifier(at: indexPath)) { return false }
        if case .episode(let id)? = itemIdentifier(at: indexPath), let episode = episodesByID[id] {
            play(TVPlaybackRequest(item: episode))
            return true
        }
        if case .episode(let id)? = itemIdentifier(at: indexPath), missingByID[id] != nil { return true }
        guard model?.upNext != nil else { return false }
        playUpNext()
        return true
    }

    override func contextMenu(for item: Item) -> UIMenu? {
        if case .related(let id) = item { return relatedContextMenu(for: id) }
        guard case .episode(let id) = item, let model, let episode = episodesByID[id] else { return nil }
        let status = model.status(for: episode)
        var children: [UIMenuElement] = [
            UIAction(title: status.playTitle, image: UIImage(systemName: "play.fill")) { [weak self] _ in
                self?.play(TVPlaybackRequest(item: episode))
            },
        ]
        if status.canPlayFromBeginning {
            children.append(UIAction(title: String(localized: "Play from Beginning"), image: UIImage(systemName: "gobackward")) { [weak self] _ in
                self?.play(TVPlaybackRequest(item: episode, resumeSeconds: 0))
            })
        }
        if let together = TogetherMenu.title(episode, api: env.api, alerting: { [weak self] in self }) { children.append(together) }
        children.append(UIMenu(title: String(localized: "Watched", comment: "Watch state of an item or season"), image: UIImage(systemName: "eye"), children: [
            UIAction(
                title: String(localized: "Mark Watched"),
                image: UIImage(systemName: "checkmark.circle"),
                state: episode.isWatched ? .on : .off
            ) { [weak self] _ in
                self?.markWatched(true, ratingKey: episode.id)
            },
            UIAction(
                title: String(localized: "Mark Unwatched"),
                image: UIImage(systemName: "eye.slash"),
                state: episode.isWatched ? .off : .on
            ) { [weak self] _ in
                self?.markWatched(false, ratingKey: episode.id)
            },
        ]))
        if let plan = model.essentials, plan.wouldHide(episode.id), let n = plan.number(of: episode.id) {
            let kept = !plan.hides(episode.id)
            children.append(UIAction(title: kept ? EssentialsCopy.hideAgain : EssentialsCopy.keep, image: UIImage(systemName: kept ? "minus.circle" : "plus.circle")) { [weak self] _ in
                var choice = plan.choice
                if kept { choice.kept.remove(n) } else { choice.kept.insert(n) }
                self?.saveEssentials(choice)
            })
        }
        children.append(UIAction(title: String(localized: "Episode Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
            self?.push(.item(ratingKey: episode.id, mediaType: "episode", showRatingKey: self?.showKey, seasonRatingKey: model.selectedSeasonKey))
        })
        children += CoverMenu.elements(for: episode)
        children += TVArtworkMenu.elements(for: episode, api: env.api, host: self) { [weak self] in self?.reload() }
        if let share = TVShareActions.element(for: episode, api: env.api, host: self) { children.append(share) }
        return UIMenu(children: children)
    }

    private func rebuild() {
        guard let model else { return }
        let highlightKeys = model.highlightKeys
        let rows = model.episodeRows(showingSkipped: showsSkipped, highlights: highlightsOnly && model.essentials == nil ? highlightKeys : nil)
        var episodeCards: [TVCardItem] = []
        episodesByID = [:]
        missingByID = [:]
        for row in rows {
            switch row {
            case .episode(let episode):
                let card = TVDetailMapping.episode(episode, status: model.status(for: episode, highlights: highlightKeys))
                episodesByID[card.id] = episode
                episodeCards.append(card)
            case .missing(let missing):
                let card = TVDetailMapping.missingEpisode(missing, showKey: showKey)
                missingByID[card.id] = missing
                episodeCards.append(card)
            }
        }
        let episodesState: TVDetailContent.EpisodesState = model.episodesFailed ? .failed : (loadingSeasonKey == nil ? .loaded : .loading)

        present(TVDetailContent(
            artwork: model.heroArtwork,
            header: TVDetailMapping.heroInfo(model.heroInfo(trakt: scores), progress: nil),
            synopsis: model.hasSummary ? model.show.visibleSynopsis : nil,
            synopsisTitle: model.show.title,
            actions: actions(for: model),
            seasons: model.seasonChips.map {
                TVChipItem(id: $0.id, title: [$0.title, $0.watchedText].compactMap { $0 }.joined(separator: "  ·  "), isSelected: $0.isSelected, isDimmed: $0.isMissing)
            },
            episodesHeader: TVSectionHeader(
                title: model.selectedSeasonTitle,
                secondaryText: episodesState == .loaded ? Self.episodesDetail(model, count: Self.countedEpisodes(model, rows: rows)) : nil
            ),
            episodes: episodeCards,
            showsEpisodes: model.selectedSeason != nil || model.selectedMissingSeason != nil,
            episodesState: episodesState,
            cast: TVDetailMapping.people(MovieDetailModel(item: model.show).castAndCrew),
            related: currentRelatedCards()
        ))
    }

    /// The line beside the season's name: what Essentials hides, else how many episodes are listed, and for a season the
    /// server lacks, that it is not there.
    private static func episodesDetail(_ model: ShowDetailModel, count: Int) -> String {
        if model.selectedMissingSeason != nil { return [ShowGapsCopy.notOnServer, episodeCount(count)].joined(separator: "  ·  ") }
        return model.essentials.flatMap { EssentialsCopy.seasonDetail($0, season: model.episodes) } ?? episodeCount(count)
    }

    /// The episodes the header counts: what the season lists, but for a season the server has, only the episodes on it.
    private static func countedEpisodes(_ model: ShowDetailModel, rows: [ShowDetailModel.EpisodeRow]) -> Int {
        guard model.selectedMissingSeason == nil else { return rows.count }
        return rows.filter { if case .episode = $0 { true } else { false } }.count
    }

    /// A reload keeps what the catalogue said, and a season the server lacks stays open, until the next look answers; once the
    /// server has that season, the screen moves to it (`follow`).
    private static func keepingGaps(of previous: ShowDetailModel?, in loaded: ShowDetailModel) -> (model: ShowDetailModel, follow: String?) {
        guard let previous, !previous.gaps.isEmpty else { return (loaded, nil) }
        let kept = loaded.replacingGaps(previous.gaps)
        guard let open = previous.selectedMissingSeason else { return (kept, nil) }
        if let arrived = loaded.seasons.first(where: { $0.index == open.index }) {
            return (kept, arrived.id == loaded.selectedSeasonKey ? nil : arrived.id)
        }
        return (kept.selectingSeason(open.id).replacingEpisodes([]), nil)
    }

    /// Asks Plex's catalogue what has aired that the server lacks, once every episode on the server is known; the page
    /// never waits for it.
    private func loadGaps() {
        guard let loaded = model, !loaded.allEpisodes.isEmpty || loaded.seasons.isEmpty else { return }
        let show = loaded.show, episodes = loaded.allEpisodes, check = ShowGapsCheck.live(api: env.api)
        gapsSlot.run { [weak self] in
            guard let gaps = await ShowGapsCenter.shared.gaps(show: show, serverEpisodes: episodes, check: check),
                  !Task.isCancelled, let self, let current = self.model else { return }
            adoptGaps(gaps.keepingOpened(from: current.gaps), in: current)
        }
    }

    /// Puts a look's answer on screen: opens the missing season the screen was opened on, once and only while the viewer has
    /// not picked a season; leaves a missing season that is no longer missing; and lists an open missing season whose episodes
    /// the answer does not carry yet.
    private func adoptGaps(_ gaps: ShowGaps, in current: ShowDetailModel) {
        let updated = current.replacingGaps(gaps)
        let initial = openedInitialMissingSeason ? nil : gaps.season(id: initialSeasonKey)
        openedInitialMissingSeason = true
        if let initial, !viewerPickedSeason, !updated.seasons.contains(where: { $0.index == initial.index }) {
            model = updated
            loadSeason(initial.id)
            return
        }
        if updated.leftMissingSeason, let target = updated.arrivedSeason ?? updated.seasons.first {
            model = updated
            loadSeason(target.id)
            return
        }
        if updated.needsMissingEpisodes, let missing = updated.selectedMissingSeason, loadingSeasonKey != missing.id {
            model = updated
            loadSeason(missing.id)
            return
        }
        guard updated.gaps != current.gaps else { return }
        model = updated
        easeIn { self.rebuild() }
    }

    /// Asks Seerr for what the server lacks of the show, or says how to connect Seerr when it is not.
    private func requestMissing() {
        guard let show = model?.show else { return }
        TVSeerrRequestViewController.open(show, env: env, isOnServer: true, from: self)
    }

    /// Asks Seerr whether the show is missing seasons nobody asked for, which adds Request More Seasons; the page never waits.
    private func loadRequestState() {
        guard SeerrAccount.shared.isConnected, let show = model?.show else { return }
        requestSlot.run { [weak self] in
            guard let self else { return }
            let state = try? await SeerrTitles.shared.state(for: show, api: env.api)
            guard !Task.isCancelled else { return }
            let offers = state?.canRequest(with: SeerrAccount.shared.permissions) ?? false
            guard offers != offersRequest else { return }
            offersRequest = offers
            easeIn { self.rebuild() }
        }
    }

    /// Starts fetching Trakt's scores for the meta line alongside the page, when Trakt is connected and none are cached.
    private func startScores() -> Task<[TraktScore], Never>? {
        guard TraktAccount.shared.isConnected, scores.isEmpty else { return nil }
        let ratingKey = showKey, api = env.api
        return Task { await TraktScores.shared.scores(ratingKey: ratingKey, api: api) }
    }

    /// Starts asking Seerr about the show as soon as the show itself is known, while its seasons still load.
    private func startRequestState(for show: PlexMetadata) -> Task<Bool, Never>? {
        guard SeerrAccount.shared.isConnected else { return nil }
        let api = env.api
        return Task {
            guard let state = try? await SeerrTitles.shared.state(for: show, api: api) else { return false }
            return state.canRequest(with: SeerrAccount.shared.permissions)
        }
    }

    private func startWatchlist() -> Task<[PlexMetadata]?, Never> {
        let token = env.api.token
        return Task { try? await WatchlistService.items(token: token) }
    }

    private static func contains(_ item: PlexMetadata, in watchlist: [PlexMetadata]?) -> Bool? {
        guard let watchlist, let guid = item.guid, ["movie", "show"].contains(item.mediaType) else { return nil }
        return WatchlistService.contains(guid: guid, in: watchlist)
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

    private func settle<Value: Sendable>(_ task: Task<Value, Never>?) async -> Value? {
        guard let task else { return nil }
        return await Settle.value(of: task, within: Settle.detailGrace)
    }

    /// What arrived after the page appeared eases in with one refresh.
    private func finish<Value: Sendable & Equatable>(_ task: Task<Value, Never>, apply: @escaping @MainActor (TVShowDetailViewController, Value) -> Void) {
        Task { [weak self] in
            let value = await task.value
            guard let self, !Task.isCancelled else { return }
            apply(self, value)
            easeIn { self.rebuild() }
        }
    }

    /// Shows the show's Previously On: the paired Crucible Server's, or without one the last finished episodes'
    /// descriptions, read as they are or written into one recap by Crucible's AI after saying what that sends.
    private func showPreviouslyOn() {
        guard let model, presentedViewController == nil else { return }
        guard PreviouslyOnRequest.offer(model) == .descriptions else {
            showServerPreviouslyOn(model)
            return
        }
        let episodes = DescribedRecap.episodes(of: model)
        let title = CompanionCopy.previouslyOnTitle(model.show.title)
        guard DescribedRecap.canWrite(show: model.show.title, episodes: episodes) else {
            present(TVSynopsisViewController(title: title, text: Self.descriptions(episodes)), animated: TVMotion.animationsEnabled)
            return
        }
        let choice = UIAlertController(title: title, message: DescribedRecapCopy.sends, preferredStyle: .alert)
        choice.addAction(UIAlertAction(title: DescribedRecapCopy.write, style: .default) { [weak self] _ in
            self?.writeRecapIfAllowed(model, episodes: episodes)
        })
        choice.addAction(UIAlertAction(title: DescribedRecapCopy.readDescriptions, style: .default) { [weak self] _ in
            self?.present(TVSynopsisViewController(title: title, text: Self.descriptions(episodes)), animated: TVMotion.animationsEnabled)
        })
        choice.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(choice, animated: TVMotion.animationsEnabled)
    }

    /// The finished episodes as Plex describes them, with what Crucible Server would add.
    private static func descriptions(_ episodes: [DescribedEpisode]) -> String {
        let blocks = episodes.map { episode in
            (episode.code == episode.title ? episode.title : "\(episode.code) · \(episode.title)") + "\n" + episode.description
        }
        return (blocks + [DescribedRecapCopy.withServer]).joined(separator: "\n\n")
    }

    /// Has the recap written for a viewer who may have it: whole with Crucible Pro or a Pro Week, once on this Apple TV as a
    /// taste without either, and after that by way of the paywall.
    private func writeRecapIfAllowed(_ model: ShowDetailModel, episodes: [DescribedEpisode]) {
        switch ProAccess.shared.tasteAccess(to: .writtenRecap) {
        case .whole:
            writeRecap(model, episodes: episodes, asTaste: false)
        case .taste:
            writeRecap(model, episodes: episodes, asTaste: true)
        case .locked:
            ProAccess.shared.requestUnlock(.previouslyOn) { [weak self] unlocked in
                guard unlocked else { return }
                self?.writeRecap(model, episodes: episodes, asTaste: false)
            }
        }
    }

    /// Has Crucible's AI write the descriptions into one recap, saying so meanwhile. A recap written as a taste is shown
    /// as far as its opening, with the button that opens the rest.
    private func writeRecap(_ model: ShowDetailModel, episodes: [DescribedEpisode], asTaste: Bool) {
        guard presentedViewController == nil else { return }
        let title = CompanionCopy.previouslyOnTitle(model.show.title)
        let waiting = UIAlertController(title: title, message: DescribedRecapCopy.writing, preferredStyle: .alert)
        let task = Task { [weak self, weak waiting] in
            let panel: TVSynopsisViewController
            var wasWritten = false
            do throws(HostedBrainError) {
                let recap = try await DescribedRecap.write(show: model.show.title, episodes: episodes)
                panel = Self.recapPanel(title: title, recap: recap, basis: DescribedRecap.basis(episodes), asTaste: asTaste)
                wasWritten = true
            } catch {
                panel = TVSynopsisViewController(title: title, text: "\(DescribedRecapCopy.failure(error))\n\n\(Self.descriptions(episodes))")
            }
            guard !Task.isCancelled, let waiting else { return }
            if asTaste, wasWritten { ProAccess.shared.noteTasteGiven(.writtenRecap) }
            waiting.dismiss(animated: TVMotion.animationsEnabled) {
                self?.present(panel, animated: TVMotion.animationsEnabled)
            }
        }
        waiting.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in task.cancel() })
        present(waiting, animated: TVMotion.animationsEnabled)
    }

    /// The panel a written recap is read in: all of it with what it draws on, or for a taste how it begins, what the rest
    /// is, and the button that opens the paywall and then the rest in the same panel. A recap too short to split is
    /// shown whole.
    private static func recapPanel(title: String, recap: String, basis: String, asTaste: Bool) -> TVSynopsisViewController {
        let whole = "\(recap)\n\n\(basis)"
        let taste = DescribedRecap.taste(of: recap)
        guard asTaste, !ProAccess.shared.hasFullAccess, !taste.rest.isEmpty else {
            return TVSynopsisViewController(title: title, text: whole)
        }
        let unseal = TVSynopsisViewController.Action(title: DescribedRecapCopy.readWhole, symbol: "lock.fill") { panel in
            ProAccess.shared.requestUnlock(.previouslyOn) { [weak panel] unlocked in
                if unlocked { panel?.show(text: whole) }
            }
        }
        return TVSynopsisViewController(title: title, text: "\(taste.opening)\n\n\(DescribedRecapCopy.sealedNote)", action: unseal)
    }

    /// Asks the paired Crucible Server for a Previously On, saying it is being written meanwhile.
    private func showServerPreviouslyOn(_ model: ShowDetailModel) {
        guard presentedViewController == nil else { return }
        let waiting = UIAlertController(title: CompanionCopy.previouslyOnTitle(model.show.title), message: CompanionCopy.writing, preferredStyle: .alert)
        let task = Task { [weak self, weak waiting] in
            let text: String
            do throws(CompanionError) {
                let (recap, server) = try await PreviouslyOnRequest.recap(model)
                text = "\(recap.text)\n\n\(CompanionCopy.basis(recap, server: server))"
            } catch {
                text = error.message
            }
            guard !Task.isCancelled, let waiting else { return }
            waiting.dismiss(animated: TVMotion.animationsEnabled) {
                self?.present(TVSynopsisViewController(title: CompanionCopy.previouslyOnTitle(model.show.title), text: text), animated: TVMotion.animationsEnabled)
            }
        }
        waiting.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel) { _ in task.cancel() })
        present(waiting, animated: TVMotion.animationsEnabled)
    }

    private func actions(for model: ShowDetailModel) -> [TVDetailAction] {
        var actions = [
            TVDetailAction(
                kind: .primary,
                title: model.primaryTitle,
                symbol: "play.fill",
                appearance: .primary,
                isEnabled: model.isPrimaryEnabled,
                accessibilityLabel: model.primaryAccessibilityLabel,
                handler: { [weak self] in self?.playUpNext() }
            ),
        ]
        TVDetailAction.uncover(coverSubject).map { actions.append($0) }
        if PreviouslyOnRequest.offer(model) != .none {
            actions.append(TVDetailAction(kind: .previouslyOn, title: CompanionCopy.previouslyOn, symbol: "text.quote", handler: { [weak self] in self?.showPreviouslyOn() }))
        }
        if let plan = model.essentials, EssentialsCopy.shouldOffer(plan) {
            let preview = plan.preview(EssentialsChoice(level: .skipAnimeOnly))
            actions.append(TVDetailAction(
                kind: .essentialsOffer,
                title: String(localized: "Skip \(preview.hidden) Anime-Only · Save \(EssentialsCopy.duration(preview.seconds))", comment: "Apple TV button that turns on Skip Anime-Only, e.g. Skip 21 Anime-Only · Save 8 h 6 min"),
                symbol: "sparkles",
                accessibilityLabel: EssentialsCopy.offerTitle(plan, show: model.show.title) + " " + EssentialsCopy.offerMessage(plan),
                handler: { [weak self] in self?.answerOffer() }
            ))
        }
        if let menu = essentialsMenu(for: model) {
            actions.append(TVDetailAction(
                kind: .essentials,
                title: model.essentials.map(EssentialsCopy.barTitle) ?? (highlightsOnly ? Highlights.title : EssentialsLevel.all.title),
                symbol: "line.3.horizontal.decrease",
                menu: menu,
                accessibilityLabel: String(localized: "Episodes: \(model.essentials.map(EssentialsCopy.barTitle) ?? EssentialsLevel.all.title)", comment: "VoiceOver label of the Essentials button, e.g. Episodes: Skip Anime-Only")
            ))
        }
        if let menu = watchedMenu(for: model) {
            actions.append(TVDetailAction(
                kind: .watched,
                title: model.isWatched ? String(localized: "Watched", comment: "Watch state of an item or season") : WatchedService.title(isWatched: false),
                menu: menu,
                accessibilityLabel: model.watchedAccessibilityLabel
            ))
        }
        let current = rating.shown(served: model.userRating)
        let coversRating = CoverBook.shared.covers(.stars, of: model.show.coverSubject)
        actions.append(TVDetailAction(
            kind: .rate,
            title: UserRatingCopy.actionTitle(for: current, isCovered: coversRating),
            symbol: current == nil ? "star" : "star.fill",
            accessibilityLabel: UserRatingCopy.accessibilityLabel(for: current, isCovered: coversRating),
            handler: { [weak self] in
                guard let self else { return }
                presentRating(title: model.show.title, rating: current) { self.rating.save($0) }
            }
        ))
        if let onWatchlist = isOnWatchlist, let guid = model.show.guid {
            actions.append(TVDetailAction(
                kind: .watchlist,
                title: onWatchlist ? WatchlistService.remove : WatchlistService.add,
                symbol: onWatchlist ? "bookmark.slash" : "bookmark",
                handler: { [weak self] in self?.setOnWatchlist(!onWatchlist, guid: guid) }
            ))
        }
        let show = model.show
        if SharedTitles.isAvailable, let origin = WatchCardOrigin(item: show) {
            actions.append(TVDetailAction(kind: .share, title: SharingCopy.share, symbol: TVShareActions.symbol, handler: { [weak self] in
                guard let self else { return }
                TVShareActions.share(origin, title: show.title, api: env.api, from: self)
            }))
        }
        if offersRequest {
            actions.append(TVDetailAction(kind: .request, title: SeerrCopy.requestMore, symbol: "plus.rectangle.on.rectangle", handler: { [weak self] in
                guard let self else { return }
                TVSeerrRequestViewController.open(show, env: env, isOnServer: true, from: self)
            }))
        }
        actions.append(TVDetailAction(
            kind: .playlist,
            title: PlaylistFormat.addToPlaylist,
            symbol: "text.badge.plus",
            handler: { [weak self] in
                guard let self else { return }
                TVPlaylistPicker.present(adding: [show], env: env, from: self)
            }
        ))
        if let maker = LibraryChannelMaker(show) {
            actions.append(TVDetailAction(kind: .channel, title: maker.title, symbol: maker.symbol, handler: { [weak self] in
                TVLibraryChannelActions.toggle(maker, host: self)
                self?.rebuild()
            }))
        }
        actions.append(playbackSettingsAction(name: show.title))
        actions.append(.covers(show.coverSubject, isShow: true))
        actions.append(TVIncompatibleAction.button(for: show, env: env, host: self, reload: { [weak self] in self?.reload() }))
        if let manage = TVManageMenus.itemMenu(for: show, env: env, host: self, leavesScreenWhenDeleted: true, reload: { [weak self] in self?.reload() }) {
            let artwork = TVArtworkMenu.elements(for: show, api: env.api, host: self) { [weak self] in self?.reload() }
            actions.append(TVDetailAction(kind: .manage, title: ManageCopy.menuTitle, symbol: "wrench.and.screwdriver", menu: manage.replacingChildren(artwork + manage.children)))
        }
        return actions
    }

    /// Which episodes the page lists, for a show with an Essentials guide or highlights; nil for any other.
    private func essentialsMenu(for model: ShowDetailModel) -> UIMenu? {
        var sections: [UIMenuElement] = []
        if let plan = model.essentials {
            sections.append(UIMenu(options: .displayInline, children: EssentialsLevel.allCases.map { level in
                let action = UIAction(title: level.title, state: plan.choice.level == level ? .on : .off) { [weak self] _ in
                    var choice = plan.choice
                    choice.level = level
                    choice.offered = true
                    self?.saveEssentials(choice)
                }
                action.subtitle = EssentialsCopy.levelSubtitle(plan, level: level)
                return action
            }))
            var toggles: [UIMenuElement] = []
            if let range = plan.guide.ranges.first {
                let retold = UIAction(title: EssentialsCopy.retoldTitle(range), image: UIImage(systemName: "film"), state: plan.choice.seenRetold ? .on : .off) { [weak self] _ in
                    var choice = plan.choice
                    choice.seenRetold.toggle()
                    choice.offered = true
                    self?.saveEssentials(choice)
                }
                retold.subtitle = EssentialsCopy.retoldSubtitle(range)
                toggles.append(retold)
            }
            if !plan.hiddenKeys.isEmpty {
                toggles.append(UIAction(title: EssentialsCopy.showSkipped, image: UIImage(systemName: "eye"), state: showsSkipped ? .on : .off) { [weak self] _ in
                    self?.showsSkipped.toggle()
                    self?.rebuild()
                })
            }
            if !toggles.isEmpty { sections.append(UIMenu(options: .displayInline, children: toggles)) }
        } else if !model.highlightKeys.isEmpty {
            sections.append(UIMenu(options: .displayInline, children: [false, true].map { highlights in
                let action = UIAction(title: highlights ? Highlights.title : EssentialsLevel.all.title, state: highlightsOnly == highlights ? .on : .off) { [weak self] _ in
                    self?.highlightsOnly = highlights
                    self?.rebuild()
                }
                action.subtitle = highlights ? Highlights.subtitle : nil
                return action
            }))
        }
        guard !sections.isEmpty else { return nil }
        let title = model.essentials.map { EssentialsCopy.title + " · " + EssentialsCopy.sourceLine($0.guide) } ?? EssentialsCopy.title
        return UIMenu(title: title, children: sections)
    }

    /// Playback Settings: how this show skips, plays on and counts down its own way (`TVTitleRulesViewController`).
    private func playbackSettingsAction(name: String) -> TVDetailAction {
        let showKey = showKey
        return TVDetailAction(kind: .titleRules, title: TitleRulesCopy.pageTitle, symbol: "slider.horizontal.3", handler: { [weak self] in
            guard let self else { return }
            TVNavigation.push(TVTitleRulesViewController(ratingKey: showKey, name: name, isShow: true), from: self)
        })
    }

    private func saveEssentials(_ choice: EssentialsChoice) {
        Task { [weak self] in
            guard let self else { return }
            let plan = await EssentialsCenter.shared.save(choice, showRatingKey: showKey)
            model = model?.replacingEssentials(plan)
            rebuild()
        }
    }

    private func answerOffer() {
        guard let plan = model?.essentials else { return }
        var choice = plan.choice
        choice.offered = true
        choice.level = .skipAnimeOnly
        saveEssentials(choice)
    }

    private func watchedMenu(for model: ShowDetailModel) -> UIMenu? {
        let options = model.watchedOptions
        guard !options.show.isEmpty || !options.season.isEmpty else { return nil }
        let groups = [options.show, options.season].filter { !$0.isEmpty }.map { group in
            UIMenu(title: "", options: .displayInline, children: group.map(watchedAction))
        }
        return UIMenu(title: "", children: groups)
    }

    private func watchedAction(_ option: ShowDetailModel.WatchedOption) -> UIAction {
        UIAction(title: option.title, image: UIImage(systemName: option.watched ? "checkmark.circle" : "eye.slash")) { [weak self] _ in
            self?.markWatched(option.watched, ratingKey: option.ratingKey)
        }
    }

    private func playUpNext() {
        guard let request = poisedRequest else { return }
        play(request)
    }

    override var poisedRequest: TVPlaybackRequest? {
        (model?.upNext?.episode).map { TVPlaybackRequest(item: $0) }
    }

    /// Selecting the season already shown does nothing unless its fetch failed, in which case it is the retry.
    private func selectSeason(_ key: String) {
        guard let current = model else { return }
        guard current.selectedSeasonKey != key || current.episodesFailed || current.needsMissingEpisodes else { return }
        loadSeason(key)
    }

    /// Shows `key` with a loading shelf at once and fills it when its episodes arrive. A response for a
    /// season that is no longer selected is dropped, so a slow earlier pick cannot replace a later one.
    private func loadSeason(_ key: String) {
        guard let current = model else { return }
        model = current.loadingSeason(key)
        loadingSeasonKey = key
        rebuild()
        if let missing = current.gaps.season(id: key) {
            openMissingSeason(missing, key: key)
            return
        }
        if let known = current.knownEpisodes(inSeason: key) {
            seasonSlot.cancel()
            loadingSeasonKey = nil
            model = model?.replacingEpisodes(known)
            rebuild()
            return
        }
        seasonSlot.run { [weak self] in
            guard let self else { return }
            let result = await ShowDetailLoader.loadSeason(key, api: env.api)
            guard model?.selectedSeasonKey == key, loadingSeasonKey == key else { return }
            switch result {
            case .loaded(let episodes): model = model?.replacingEpisodes(episodes)
            case .failed: model = model?.failingEpisodes()
            case .cancelled: return
            }
            loadingSeasonKey = nil
            rebuild()
        }
    }

    /// Lists the aired episodes of a season the server has none of, asking the catalogue for them the first time.
    private func openMissingSeason(_ missing: MissingSeason, key: String) {
        guard let current = model else { return }
        let show = current.show, gaps = current.gaps, check = ShowGapsCheck.live(api: env.api)
        seasonSlot.run { [weak self] in
            guard let self else { return }
            let filled = await ShowGapsCenter.shared.opening(missing, of: show, in: gaps, check: check)
            guard !Task.isCancelled, model?.selectedSeasonKey == key, loadingSeasonKey == key else { return }
            if let filled {
                model = model?.replacingGaps(filled)
            } else {
                model = model?.failingEpisodes()
            }
            loadingSeasonKey = nil
            rebuild()
        }
    }

    private static func episodeCount(_ count: Int) -> String {
        count == 1 ? String(localized: "1 episode") : String(localized: "\(count) episodes")
    }
}
