import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
@preconcurrency import UIKit

/// The discovery half of the shared detail page: Trakt's title load, its sections and cells, its request state in the hero's
/// action row and the bar, its menu, and what its scores, cast, streaming rows and related titles open.
extension MediaDetailViewController {
    // MARK: - Loading

    func loadDiscovery(_ item: DiscoveryItem) {
        loadTask?.cancel()
        discoveryStateTask?.cancel()
        if discoveryModel == nil {
            showDetailSkeleton(.title, heroRatio: heroRatio)
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            async let detailAnswer = DiscoveryStore.shared.detail(item)
            async let availabilityAnswer = discoveryAvailability(for: item, fresh: false)
            async let listedAnswer = DiscoveryStore.shared.watchlistContains(item)
            let detail: DiscoveryDetail
            do {
                detail = try await detailAnswer
            } catch {
                guard !Task.isCancelled else { return }
                MidgarLog.error("Discovery detail load failed id=\(item.id): \(error.localizedDescription)", category: .trakt)
                if discoveryModel == nil {
                    showLoadError(message: error.localizedDescription)
                } else {
                    presentSimpleAlert(title: DiscoveryCopy.loadFailed, message: error.localizedDescription)
                }
                return
            }
            guard !Task.isCancelled else { return }
            await displayDiscovery(detail)

            let answer = await availabilityAnswer
            let listed = await listedAnswer
            guard !Task.isCancelled else { return }
            availability = answer
            watchlisted = listed
            reconfigure([.hero, .actions])
            updateBarChrome()
            refreshDiscoveryMenu()
        }
    }

    func displayDiscovery(_ detail: DiscoveryDetail) async {
        discoveryDetail = detail
        discoveryModel = DiscoveryDetailModel(detail: detail)
        model = MovieDetailModel(item: PlexMetadata.discovery(detail.item))
        scores = detail.scores
        let titleName = detail.item.title
        title = titleName
        (tabBarController as? TabBarController)?.updateWindowTitle()
        hero.chrome.setTitle(titleName)
        hero.chrome.setPlay(label: discoveryRequestState.title, available: false)
        community.titleName = titleName
        let snapshot = communitySnapshot(from: detail)
        if snapshot != seededCommunity {
            seededCommunity = snapshot
            community.apply(snapshot)
        }
        hero.backdrop.loadRemoteImage(detail.item.backdropURL ?? detail.item.posterURL)
        await applySnapshot()
        revealLoadedPage()
        updateBarChrome()
        refreshDiscoveryMenu()
    }

    func communitySnapshot(from detail: DiscoveryDetail) -> TraktCommunity.Snapshot? {
        guard let subject = detail.subject else { return nil }
        return TraktCommunity.Snapshot(
            subject: subject,
            stats: detail.stats,
            score: detail.scores.first { $0.source == .trakt },
            distribution: detail.distribution,
            sentiments: detail.sentiments,
            watching: detail.watching,
            comments: detail.comments,
            commentCount: detail.commentCount
        )
    }

    func seerrState(refresh: Bool) async -> SeerrTitleState? {
        guard let discovery, SeerrAccount.shared.isConnected, let tmdb = discovery.ids.tmdb else { return nil }
        return try? await SeerrTitles.shared.state(tmdbID: tmdb, kind: discovery.seerrKind, refresh: refresh)
    }

    /// Where the page's title stands: the book and Seerr's own state merged, and, when that says the server has the title
    /// but cannot name the key it plays under, the book asked again by title so the page never offers a title it cannot open.
    func discoveryAvailability(for item: DiscoveryItem, fresh: Bool) async -> DiscoveryAvailability {
        if !fresh {
            async let bookAnswer = DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
            async let seerrAnswer = seerrState(refresh: false)
            let book = await bookAnswer
            let state = await seerrAnswer
            let merged = DiscoveryAvailability.merging(book, seerr: state)
            if !(merged.isOnServer && merged.ratingKey == nil) { return merged }
        }
        return await DiscoveryAvailabilityBook.shared.availability(for: item, api: api, fresh: true)
    }

    func observeDiscoveryChanges() {
        let center = NotificationCenter.default
        discoveryObservers = [
            center.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDiscoveryState() }
            },
            center.addObserver(forName: .traktWatchlistChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refreshDiscoveryWatchlist() }
            },
        ]
    }

    /// Asks where the title stands again, after a request, a watchlist change or a Seerr event, and redraws the parts that say so.
    func refreshDiscoveryState() {
        guard let discovery else { return }
        DiscoveryAvailabilityBook.shared.invalidate(discovery)
        discoveryStateTask?.cancel()
        discoveryStateTask = Task { [weak self] in
            guard let self else { return }
            async let availabilityAnswer = discoveryAvailability(for: discovery, fresh: true)
            async let listedAnswer = DiscoveryStore.shared.watchlistContains(discovery, refresh: true)
            let answer = await availabilityAnswer
            let listed = await listedAnswer
            guard !Task.isCancelled else { return }
            availability = answer
            watchlisted = listed
            reconfigure([.hero, .actions])
            updateBarChrome()
            refreshDiscoveryMenu()
        }
    }

    /// A Trakt watchlist change does not change where the title stands on the server, so this reads the list alone.
    func refreshDiscoveryWatchlist() {
        guard let discovery else { return }
        discoveryStateTask?.cancel()
        discoveryStateTask = Task { [weak self] in
            guard let self else { return }
            let listed = await DiscoveryStore.shared.watchlistContains(discovery, refresh: true)
            guard !Task.isCancelled else { return }
            watchlisted = listed
            reconfigure([.actions])
            updateBarChrome()
            refreshDiscoveryMenu()
        }
    }

    // MARK: - Snapshot

    func applyDiscoverySnapshot(animated: Bool) async {
        guard let model, let discoveryModel else { return }
        let detail = discoveryModel.detail
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()

        snapshot.appendSections([.hero, .actions])
        snapshot.appendItems([.hero], toSection: .hero)
        snapshot.appendItems([.actions], toSection: .actions)

        if model.hasSummary {
            snapshot.appendSections([.overview])
            snapshot.appendItems([.overview], toSection: .overview)
        }
        if discoveryModel.translation != nil {
            snapshot.appendSections([.translation])
            snapshot.appendItems([.discoveryTranslation], toSection: .translation)
        }
        if !model.item.genres.isEmpty {
            snapshot.appendSections([.genres])
            snapshot.appendItems([.genres], toSection: .genres)
        }
        if !detail.scores.isEmpty {
            snapshot.appendSections([.ratings])
            snapshot.appendItems(detail.scores.map { .discoveryScore($0.source) }, toSection: .ratings)
        }
        if !detail.cast.isEmpty {
            snapshot.appendSections([.cast])
            snapshot.appendItems(detail.cast.indices.map { .discoveryCast($0) }, toSection: .cast)
        }

        appendCommunity(to: &snapshot)

        let factItems = discoveryModel.facts.map { Item.fact($0) }
        if !factItems.isEmpty {
            snapshot.appendSections([.details])
            snapshot.appendItems(factItems, toSection: .details)
        }
        if !detail.whereToWatch.isEmpty {
            snapshot.appendSections([.whereToWatch])
            snapshot.appendItems(detail.whereToWatch.indices.map { .discoveryWatch($0) }, toSection: .whereToWatch)
        }
        if !detail.aliases.isEmpty {
            snapshot.appendSections([.aliases])
            snapshot.appendItems([.discoveryAliases(detail.aliases)], toSection: .aliases)
        }
        if !detail.related.isEmpty {
            var seen = Set<String>()
            let relatedItems = detail.related.compactMap { entry -> Item? in
                seen.insert(entry.id).inserted ? .discoveryRelated(entry) : nil
            }
            snapshot.appendSections([.related])
            snapshot.appendItems(relatedItems, toSection: .related)
        }

        await dataSource.apply(snapshot, animatingDifferences: animated)

        var refreshed = dataSource.snapshot()
        var dynamic: [Item] = [.hero, .actions, .overview, .genres, .discoveryTranslation]
        dynamic += detail.scores.map { .discoveryScore($0.source) }
        dynamic += detail.cast.indices.map { .discoveryCast($0) }
        dynamic += detail.whereToWatch.indices.map { .discoveryWatch($0) }
        let present = dynamic.filter { refreshed.indexOfItem($0) != nil }
        if !present.isEmpty {
            refreshed.reconfigureItems(present)
            await dataSource.apply(refreshed, animatingDifferences: false)
        }
        hero.scrolled(collectionView)
    }

    // MARK: - Data source

    func configureDiscoveryDataSource() {
        let heroReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = discoveryHeroConfiguration()
        }
        let actionsReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = discoveryActionsConfiguration()
        }
        let overviewReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let model else { return }
            cell.contentConfiguration = overviewConfiguration(model, translationKey: nil)
        }
        let genresReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            cell.contentConfiguration = DetailChipsConfiguration(chips: self?.model?.item.genres ?? [])
        }
        let translationReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self, let translation = discoveryModel?.translation else { return }
            let isCovered = coverSubject.map { CoverBook.shared.covers(.synopses, of: $0) } ?? false
            cell.contentConfiguration = DiscoveryTranslationConfiguration(title: translation.title, overview: CoverableText(translation.overview, isCovered: isCovered))
        }
        let scoreReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard case .discoveryScore(let source) = item, let self, let visible = discoveryDetail?.visibleScores,
                  let score = visible.scores.first(where: { $0.source == source }) else { return }
            var configuration = DiscoveryScoreConfiguration(score: score)
            configuration.isCovered = visible.coversScores
            configuration.highlightsDistribution = source == .trakt && visible.distribution != nil
            cell.contentConfiguration = configuration
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = visible.coversScores ? "\(TraktCopy.sourceName(source)), \(CoverCopy.spokenScores)" : TraktCopy.accessibilityLabel(score)
            cell.accessibilityHint = configuration.spokenHint
            cell.accessibilityTraits = self.discoveryScoreIsSelectable(source) ? .button : .staticText
        }
        let castReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard case .discoveryCast(let index) = item, let member = self?.discoveryDetail?.cast[index] else { return }
            cell.contentConfiguration = DiscoveryCastConfiguration(member: member)
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = [member.name, member.character].compactMap { $0 }.joined(separator: ", ")
            cell.accessibilityTraits = member.id > 0 ? .button : .staticText
        }
        let watchReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            guard case .discoveryWatch(let index) = item, let watch = self?.discoveryDetail?.whereToWatch[index] else { return }
            cell.contentConfiguration = DiscoveryWatchConfiguration(watch: watch)
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = watch.url == nil
                ? watch.source
                : String(localized: "Open on \(watch.source)", comment: "Accessibility label of a streaming service row that opens its link")
            cell.accessibilityTraits = watch.url == nil ? .staticText : .button
        }
        let aliasesReg = UICollectionView.CellRegistration<UICollectionViewCell, Item> { cell, _, item in
            guard case .discoveryAliases(let aliases) = item else { return }
            cell.contentConfiguration = DetailChipsConfiguration(
                chips: aliases.map(\.title),
                accessibilityPrefix: DiscoveryCopy.alsoKnownAs
            )
        }
        let factReg = UICollectionView.CellRegistration<UICollectionViewCell, Fact> { cell, _, fact in
            cell.contentConfiguration = DetailFactConfiguration(key: fact.key, value: fact.value)
        }
        let relatedReg = UICollectionView.CellRegistration<UICollectionViewCell, DiscoveryItem> { cell, _, entry in
            cell.contentConfiguration = DetailLayout.posterConfiguration(for: entry)
        }
        let communityReg = UICollectionView.CellRegistration<UICollectionViewCell, TraktCommunityDetailBlock.Item> { [weak self] cell, _, item in
            self?.community.configure(cell, item: item)
        }
        let emptyReg = Self.emptyRegistration()

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { cv, indexPath, item in
            switch item {
            case .hero: return cv.dequeueConfiguredReusableCell(using: heroReg, for: indexPath, item: item)
            case .actions: return cv.dequeueConfiguredReusableCell(using: actionsReg, for: indexPath, item: item)
            case .overview: return cv.dequeueConfiguredReusableCell(using: overviewReg, for: indexPath, item: item)
            case .genres: return cv.dequeueConfiguredReusableCell(using: genresReg, for: indexPath, item: item)
            case .discoveryTranslation: return cv.dequeueConfiguredReusableCell(using: translationReg, for: indexPath, item: item)
            case .discoveryScore(let source): return cv.dequeueConfiguredReusableCell(using: scoreReg, for: indexPath, item: .discoveryScore(source))
            case .discoveryCast(let index): return cv.dequeueConfiguredReusableCell(using: castReg, for: indexPath, item: .discoveryCast(index))
            case .discoveryWatch(let index): return cv.dequeueConfiguredReusableCell(using: watchReg, for: indexPath, item: .discoveryWatch(index))
            case .discoveryAliases(let aliases): return cv.dequeueConfiguredReusableCell(using: aliasesReg, for: indexPath, item: .discoveryAliases(aliases))
            case .fact(let fact): return cv.dequeueConfiguredReusableCell(using: factReg, for: indexPath, item: fact)
            case .discoveryRelated(let entry): return cv.dequeueConfiguredReusableCell(using: relatedReg, for: indexPath, item: entry)
            case .community(let community): return cv.dequeueConfiguredReusableCell(using: communityReg, for: indexPath, item: community)
            default: return cv.dequeueConfiguredReusableCell(using: emptyReg, for: indexPath, item: item)
            }
        }
    }

    // MARK: - Hero, actions and menu

    func discoveryHeroConfiguration() -> DetailHeroConfiguration {
        guard let info = discoveryModel?.heroInfo else {
            return DetailHeroConfiguration(minimumHeight: hero.minimumHeroCellHeight)
        }
        return DetailHeroConfiguration(
            eyebrow: info.eyebrow,
            title: info.title,
            meta: info.meta.isEmpty ? nil : DetailFormat.metaLine(info.meta, traits: traitCollection),
            badges: info.badges,
            minimumHeight: hero.minimumHeroCellHeight,
            accessibilityText: info.accessibilityText,
            onReveal: info.meta.coversScores ? { [weak self] in self?.revealScores() } : nil
        )
    }

    func discoveryActionsConfiguration() -> DetailActionsConfiguration {
        let state = discoveryRequestState
        var config = DetailActionsConfiguration()
        config.primaryTitle = state.title
        config.primarySymbol = state.symbol
        config.primaryAccessibilityLabel = state.title
        config.onPrimary = { [weak self] in self?.requestOrPlay() }
        config.showsWatchState = false
        config.isRatable = false
        config.watchlist = watchlisted
        config.watchlistAccessibilityLabel = watchlisted
            ? String(localized: "Remove from Trakt Watchlist", comment: "Action that takes a Discover title off the viewer's Trakt watchlist")
            : DiscoveryCopy.addToTraktWatchlist
        config.onToggleWatchlist = { [weak self] in
            guard let self, let discovery else { return }
            DiscoveryActions.toggleWatchlist(discovery, from: self) { [weak self] in self?.refreshDiscoveryWatchlist() }
        }
        return config
    }

    var discoveryRequestState: DiscoveryRequestState {
        DiscoveryRequestState(availability)
    }

    func requestOrPlay() {
        guard let discovery else {
            play()
            return
        }
        if discoveryRequestState.opensSheet {
            DiscoveryActions.request(discovery, api: api, from: self) { [weak self] in self?.refreshDiscoveryState() }
        } else {
            DiscoveryActions.playOnPlex(discovery, availability: availability, api: api, from: self)
        }
    }

    func discoveryMenu() -> UIMenu {
        guard let discovery else { return UIMenu() }
        var extra: [UIMenuElement] = []
        if let url = discoveryModel?.trailerURL {
            extra.append(UIAction(title: DiscoveryCopy.trailer, image: UIImage(systemName: "play.rectangle")) { _ in
                Haptics.light()
                UIApplication.shared.open(url)
            })
        }
        extra.append(UIAction(title: String(localized: "Refresh", comment: "Menu item that reads a Discover title again"), image: UIImage(systemName: "arrow.clockwise")) { [weak self] _ in
            self?.refreshPage()
        })
        extra.append(notInterestedAction())
        return DiscoveryActions.menu(for: discovery, api: api, host: self, extra: extra) { [weak self] in
            self?.refreshDiscoveryState()
        }
    }

    func refreshDiscoveryMenu() {
        guard discovery != nil else { return }
        moreItem.menu = discoveryMenu()
    }

    private func notInterestedAction() -> UIAction {
        UIAction(title: DiscoveryCopy.notInterested, image: UIImage(systemName: "eye.slash"), attributes: .destructive) { [weak self] _ in
            guard let self, let discovery else { return }
            Task { @MainActor in
                do {
                    try await DiscoveryStore.shared.notInterested(discovery)
                    Haptics.success()
                    navigationController?.popViewController(animated: true)
                } catch {
                    Haptics.error()
                    presentTraktMessage(error.localizedDescription)
                }
            }
        }
    }

    // MARK: - Selection

    func discoveryScoreIsSelectable(_ source: TraktScore.Source) -> Bool {
        guard let detail = discoveryDetail, let score = detail.scores.first(where: { $0.source == source }) else { return false }
        return detail.visibleScores.coversScores || (source == .trakt && detail.distribution != nil) || score.link != nil
    }

    func openDiscoveryScore(_ source: TraktScore.Source) {
        guard let detail = discoveryDetail, let score = detail.scores.first(where: { $0.source == source }) else { return }
        if detail.visibleScores.coversScores {
            Haptics.light()
            revealScores()
        } else if source == .trakt, detail.distribution != nil {
            presentDiscoveryDistribution()
        } else if let link = score.link {
            Haptics.light()
            UIApplication.shared.open(link)
        }
    }

    private func presentDiscoveryDistribution() {
        guard let detail = discoveryDetail, detail.distribution != nil else { return }
        let sheet = DiscoveryDistributionViewController(detail: detail)
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.modalPresentationStyle = .pageSheet
        navigation.sheetPresentationController?.detents = [.medium(), .large()]
        navigation.sheetPresentationController?.prefersGrabberVisible = true
        present(navigation, animated: true)
    }

    func discoveryCastIsSelectable(_ index: Int) -> Bool {
        guard let member = discoveryDetail?.cast[index] else { return false }
        return member.id > 0
    }

    func discoveryWatchIsSelectable(_ index: Int) -> Bool {
        discoveryDetail?.whereToWatch[index].url != nil
    }

    func openDiscoveryPerson(at index: Int) {
        guard let member = discoveryDetail?.cast[index] else { return }
        openDiscoveryPerson(member)
    }

    func openDiscoveryWatch(at index: Int) {
        guard let watch = discoveryDetail?.whereToWatch[index] else { return }
        openDiscoveryWatch(watch)
    }

    func openDiscoveryPerson(_ member: DiscoveryCastMember) {
        guard member.id > 0 else { return }
        let person = DiscoveryPerson(
            id: member.id,
            name: member.name,
            biography: member.biography,
            headshotURL: member.headshotURL
        )
        Haptics.selection()
        navigationController?.pushViewController(DiscoveryPersonViewController(api: api, person: person), animated: true)
    }

    func openDiscoveryWatch(_ watch: DiscoveryWatch) {
        guard let url = watch.url else { return }
        Haptics.light()
        UIApplication.shared.open(url)
    }
}
