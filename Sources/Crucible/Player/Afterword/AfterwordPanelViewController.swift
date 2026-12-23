import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
@preconcurrency import UIKit

/// The rating and the comments of what is playing, as one list beside the picture. A wide window with room under its picture
/// splits it in two: the rating and the numbers there, and the comments on their own here. Threads, members and the composer
/// open from it as they do from a title's page.
final class AfterwordPanelViewController: UICollectionViewController {
    enum Role {
        /// Everything, or the comments alone where the rest has a place of its own.
        case panel
        /// The rating and the numbers, under a wide window's picture.
        case overview
    }

    private enum Section: Hashable { case overview, comments, notice, more }

    private enum Item: Hashable {
        case scope
        case rating
        case pulse
        case sentiments
        case comment(Int)
        case unlock
        case skeleton
        case invite
        case unknown
        case failed(String)
        case empty
        case loading
        case stuck
    }

    var onClose: (() -> Void)?
    var onViewerActed: (() -> Void)?
    /// The screen that opens threads and the composer for this one, when this one has no stack to push them on.
    weak var actionHost: UIViewController?

    private let afterword: Afterword
    private let api: APIClient
    private let role: Role
    private var showsOverview = true
    private var barsAnimated: Set<Afterword.Scope> = []
    /// Removed in deinit, which runs off the main actor; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var translationObserver: (any NSObjectProtocol)?
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!

    private var page: Afterword.Page { afterword.page }
    private var host: UIViewController { actionHost ?? self }
    private var isUnlocked: Bool { TraktCommunity.shared.isUnlocked }

    init(afterword: Afterword, api: APIClient, role: Role) {
        self.afterword = afterword
        self.api = api
        self.role = role
        super.init(collectionViewLayout: UICollectionViewFlowLayout())
        collectionView.setCollectionViewLayout(makeLayout(), animated: false)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let translationObserver { NotificationCenter.default.removeObserver(translationObserver) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = role == .panel ? Theme.Color.canvas : .clear
        collectionView.accessibilityIdentifier = role == .panel ? "afterword.panel" : "afterword.overview"
        collectionView.showsVerticalScrollIndicator = role == .panel
        if role == .panel { configureBar() }
        configureDataSource()
        apply(animated: false)
        translationObserver = NotificationCenter.default.addObserver(forName: .translationChanged, object: nil, queue: .main) { [weak self] note in
            let key = note.object as? String
            MainActor.assumeIsolated {
                guard key == nil || key?.hasPrefix(TraktSentimentsTranslation.prefix) == true else { return }
                self?.reconfigure([.sentiments])
            }
        }
    }

    /// Whether the rating and the numbers are here, above the comments, or in a place of their own.
    func setShowsOverview(_ shows: Bool) {
        guard shows != showsOverview else { return }
        showsOverview = shows
        if isViewLoaded { apply(animated: false) }
    }

    // MARK: - The bar

    private func configureBar() {
        navigationItem.title = afterword.heading
        navigationItem.largeTitleDisplayMode = .never
        if #available(iOS 26.0, *) { navigationItem.subtitle = afterword.subheading }
        let close = UIBarButtonItem(image: UIImage(systemName: "xmark"), primaryAction: UIAction { [weak self] _ in self?.onClose?() })
        close.accessibilityLabel = AfterwordCopy.close
        close.accessibilityIdentifier = "afterword.close"
        navigationItem.leftBarButtonItem = close
        let options = UIBarButtonItem(image: UIImage(systemName: "ellipsis"), menu: UIMenu(children: [
            UIDeferredMenuElement.uncached { [weak self] completion in completion(self?.options() ?? []) },
        ]))
        options.accessibilityLabel = String(localized: "Options")
        options.accessibilityIdentifier = "afterword.options"
        let write = UIBarButtonItem(systemItem: .compose, primaryAction: UIAction { [weak self] _ in self?.write() })
        write.accessibilityLabel = TraktCommunityCopy.writeReview
        write.accessibilityIdentifier = "afterword.write"
        writeItem = write
        optionsItem = options
        showBarItems()
    }

    private var writeItem: UIBarButtonItem?
    private var optionsItem: UIBarButtonItem?

    /// Writing needs a title Trakt knows.
    private func showBarItems() {
        let canWrite = page.feed != nil
        let items = [optionsItem, canWrite ? writeItem : nil].compactMap { $0 }
        guard navigationItem.rightBarButtonItems ?? [] != items else { return }
        navigationItem.rightBarButtonItems = items
    }

    /// What the viewer sets once and keeps: whether the credits uncover spoilers, and what happens when they start.
    private func options() -> [UIMenuElement] {
        let spoilers = UIAction(
            title: AfterwordCopy.spoilers,
            image: UIImage(systemName: "eye"),
            state: afterword.showsSpoilers ? .on : .off
        ) { [weak self] _ in
            guard let self else { return }
            Haptics.selection()
            afterword.showsSpoilers.toggle()
        }
        let atCredits = UIMenu(
            title: AfterwordCopy.atCredits,
            options: [.displayInline, .singleSelection],
            children: CreditsAfterword.allCases.map { choice in
                UIAction(title: choice.title, state: Preferences.creditsAfterword == choice ? .on : .off) { _ in
                    Haptics.selection()
                    Preferences.creditsAfterword = choice
                }
            }
        )
        return [spoilers, atCredits]
    }

    // MARK: - Items

    private func sections() -> [(Section, [Item])] {
        var sections: [(Section, [Item])] = []
        if role == .overview || showsOverview { sections.append((.overview, overviewItems())) }
        guard role == .panel else { return sections }
        switch page.community {
        case .closed:
            if afterword.invite != nil { sections.append((.notice, [.invite])) }
        case .unknown:
            sections.append((.notice, [.unknown]))
        case .failed where page.feed?.comments.isEmpty != false:
            sections.append((.notice, [.failed("")]))
        case .loading, .failed, .ready:
            sections += commentSections()
        }
        return sections
    }

    private func overviewItems() -> [Item] {
        var items: [Item] = afterword.pages.count > 1 ? [.scope] : []
        items.append(.rating)
        guard let snapshot = page.snapshot else { return items }
        if role == .overview, snapshot.score != nil || snapshot.distribution != nil || !(snapshot.stats?.isEmpty ?? true) || !snapshot.watching.isEmpty {
            items.append(.pulse)
        }
        if let sentiments = snapshot.sentiments, !sentiments.isEmpty { items.append(.sentiments) }
        return items
    }

    /// The comments as the feed has them, and what stands in for them while there are none.
    private func commentSections() -> [(Section, [Item])] {
        guard let feed = page.feed else { return [(.comments, []), (.notice, [.skeleton])] }
        let comments = feed.shown.map { Item.comment($0.id) }
        var sections: [(Section, [Item])] = [(.comments, comments)]
        if comments.isEmpty {
            switch feed.state {
            case .loading: sections.append((.notice, [.skeleton]))
            case .ready: sections.append((.notice, [.empty]))
            case .failed(let reason): sections.append((.notice, [.failed(reason)]))
            }
        } else if page.hasLockedComments {
            sections.append((.notice, [.unlock]))
        } else if feed.hasMore, isUnlocked {
            sections.append((.more, [feed.isStuck ? .stuck : .loading]))
        }
        return sections
    }

    private func apply(animated: Bool) {
        guard dataSource != nil else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        for (section, items) in sections() {
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        let kept = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(kept.contains))
        dataSource.apply(snapshot, animatingDifferences: animated && view.window != nil)
        refreshHeader()
        if role == .panel { showBarItems() }
    }

    private func reconfigure(_ items: [Item]) {
        guard dataSource != nil else { return }
        var snapshot = dataSource.snapshot()
        let present = items.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - What changed

    func afterwordChanged(_ change: Afterword.Change) {
        guard isViewLoaded else { return }
        switch change {
        case .page:
            turnPage()
        case .rating:
            reconfigure([.rating, .pulse])
        case .covers:
            reconfigure([.rating, .pulse, .sentiments])
        case .ratingRefused:
            guard role == .panel else { return }
            Haptics.error()
            let alert = UIAlertController(title: AfterwordCopy.couldNotSave, message: nil, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
            present(alert, animated: true)
        case .comments(.list):
            apply(animated: true)
            dimWhileReordering()
        case .comments(.comments(let ids)):
            reconfigure(ids.map(Item.comment))
        case .comments(.posted(let id)):
            apply(animated: true)
            guard let index = dataSource.indexPath(for: .comment(id)) else { return }
            collectionView.scrollToItem(at: index, at: .centeredVertically, animated: !UIAccessibility.isReduceMotionEnabled)
        }
    }

    /// Another title, or another state of this one, dissolves in where the list stands.
    private func turnPage() {
        guard view.window != nil, !UIAccessibility.isReduceMotionEnabled else { return apply(animated: false) }
        UIView.transition(with: collectionView, duration: 0.22, options: [.transitionCrossDissolve, .allowUserInteraction]) {
            self.apply(animated: false)
        }
    }

    /// The comments in the order before stay readable, quieter, until the new order lands.
    private func dimWhileReordering() {
        let reorders = page.feed?.state == .loading && page.feed?.comments.isEmpty == false
        for path in collectionView.indexPathsForVisibleItems {
            guard case .comment = dataSource.itemIdentifier(for: path), let cell = collectionView.cellForItem(at: path) else { continue }
            UIView.animate(withDuration: 0.2) { cell.contentView.alpha = reorders ? 0.4 : 1 }
        }
    }

    // MARK: - Layout

    private func makeLayout() -> UICollectionViewLayout {
        let configuration = UICollectionViewCompositionalLayoutConfiguration()
        return UICollectionViewCompositionalLayout(sectionProvider: { [weak self] index, environment in
            guard let self else { return nil }
            return section(at: index, environment)
        }, configuration: configuration)
    }

    private func section(at index: Int, _ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection? {
        let kind = dataSource?.sectionIdentifier(for: index) ?? .overview
        guard kind != .comments else { return commentsSection(environment) }
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(120))
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
        let section = NSCollectionLayoutSection(group: group)
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.s, leading: 0, bottom: Theme.Space.s, trailing: 0)
        if role == .overview {
            section.contentInsets.leading = -Theme.Space.m
            section.contentInsets.trailing = -Theme.Space.m
        }
        Theme.centerReadable(section, environment)
        return section
    }

    /// Rows of comment text under a heading that stays while they scroll.
    private func commentsSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        var list = UICollectionLayoutListConfiguration(appearance: .plain)
        list.backgroundColor = .clear
        list.separatorConfiguration.color = Theme.Color.separator
        list.headerMode = .supplementary
        list.headerTopPadding = 0
        let section = NSCollectionLayoutSection.list(using: list, layoutEnvironment: environment)
        Theme.centerReadable(section, environment)
        if let header = section.boundarySupplementaryItems.first(where: { $0.elementKind == UICollectionView.elementKindSectionHeader }) {
            header.pinToVisibleBounds = true
            header.contentInsets.leading = section.contentInsets.leading
            header.contentInsets.trailing = section.contentInsets.trailing
        }
        return section
    }

    // MARK: - Cells

    private func configureDataSource() {
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            guard let self, case .comment(let id) = item, let comment = page.feed?.comment(id) else { return }
            cell.contentConfiguration = configuration(for: comment)
            cell.contentView.alpha = 1
            cell.accessories = [.disclosureIndicator()]
            cell.backgroundConfiguration = .clear()
        }
        let card = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, item in
            self?.configure(cell, item: item)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            if case .comment = item { return collectionView.dequeueConfiguredReusableCell(using: row, for: indexPath, item: item) }
            return collectionView.dequeueConfiguredReusableCell(using: card, for: indexPath, item: item)
        }
        let header = UICollectionView.SupplementaryRegistration<AfterwordCommentsHeader>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, _ in
            self?.configure(view)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func refreshHeader() {
        collectionView.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader).forEach { ($0 as? AfterwordCommentsHeader).map(configure) }
    }

    private func configure(_ header: AfterwordCommentsHeader) {
        header.show(count: page.commentCount, sort: isUnlocked ? page.feed?.sort : nil, menu: sortMenu())
    }

    private func sortMenu() -> UIMenu {
        let current = page.feed?.sort
        return UIMenu(title: TraktCommunityCopy.sort, options: .singleSelection, children: TraktCommentSort.allCases.map { option in
            UIAction(title: option.title, image: UIImage(systemName: option.symbol), state: option == current ? .on : .off) { [weak self] _ in
                Haptics.selection()
                self?.onViewerActed?()
                self?.afterword.setSort(option)
            }
        })
    }

    private func configure(_ cell: UICollectionViewCell, item: Item) {
        switch item {
        case .comment:
            break
        case .scope:
            cell.contentConfiguration = AfterwordScopeConfiguration(scopes: afterword.pages.map(\.scope), selected: page.scope) { [weak self] scope in
                self?.onViewerActed?()
                self?.afterword.show(scope)
            }
        case .rating:
            cell.contentConfiguration = ratingConfiguration()
        case .pulse:
            cell.contentConfiguration = pulseConfiguration()
        case .sentiments:
            guard let covered = page.covered, let sentiments = covered.snapshot.sentiments else { return }
            var config = TraktSentimentsConfiguration(sentiments: sentiments, isLocked: !isUnlocked, isCovered: covered.coversSentiments)
            config.onReveal = { [weak self] in
                self?.onViewerActed?()
                CoverBook.shared.openSentiments(of: covered.snapshot.subject)
            }
            config.onAspect = { [weak self] aspect in self?.openAspect(aspect) }
            config.onUnlock = { ProAccess.shared.requestUnlock(.traktCommunity) }
            cell.contentConfiguration = config
        case .unlock:
            cell.contentConfiguration = AfterwordInsetConfiguration(content: TraktUnlockCardConfiguration(count: page.commentCount))
        case .skeleton:
            cell.contentConfiguration = AfterwordSkeletonConfiguration()
        case .invite:
            guard let invite = afterword.invite else { return }
            var config = TraktInviteCardConfiguration(invite: invite, onNotNow: nil)
            config.onConnect = { [weak self] in
                guard let self else { return }
                TraktInviteSheet.present(from: host, api: api)
            }
            cell.contentConfiguration = config
        case .unknown:
            cell.contentConfiguration = notice("questionmark.bubble", AfterwordCopy.unknownTitle, AfterwordCopy.unknownMessage)
        case .failed(let reason):
            cell.contentConfiguration = notice("exclamationmark.triangle", TraktCommunityCopy.loadFailed, reason, button: String(localized: "Retry")) { [weak self] in
                self?.retry()
            }
        case .empty:
            cell.contentConfiguration = notice(
                "bubble.left.and.text.bubble.right", TraktCommunityCopy.emptyTitle, TraktCommunityCopy.emptyMessage, button: TraktCommunityCopy.writeReview
            ) { [weak self] in self?.write() }
        case .loading:
            var config = UIContentUnavailableConfiguration.loading()
            config.text = nil
            cell.contentConfiguration = config
        case .stuck:
            cell.contentConfiguration = notice(nil, nil, nil, button: String(localized: "Retry")) { [weak self] in self?.page.feed?.loadMore() }
        }
    }

    /// The stars, with Trakt's numbers under them where the numbers have no card of their own. The comments start higher that way.
    private func ratingConfiguration() -> AfterwordRatingConfiguration {
        var config = AfterwordRatingConfiguration(question: page.question, rating: page.rating, standing: page.standing)
        if role == .panel, let covered = page.covered {
            config.numbers = covered
            config.animatesBars = barsAnimated.insert(page.scope).inserted
            config.onReveal = { [weak self] in self?.revealPulse() }
        }
        config.onRate = { [weak self] rating in
            self?.onViewerActed?()
            self?.afterword.rate(rating)
        }
        return config
    }

    private func pulseConfiguration() -> TraktPulseConfiguration {
        var config = TraktPulseConfiguration(page.covered, mine: page.rating)
        config.animatesBars = barsAnimated.insert(page.scope).inserted
        config.onReveal = { [weak self] in self?.revealPulse() }
        config.onWatching = { [weak self] in
            guard let self, let users = page.snapshot?.watching, !users.isEmpty else { return }
            TraktCommunityScreens.openWatching(users, titleName: page.name, from: host)
        }
        return config
    }

    private func revealPulse() {
        guard let subject = page.snapshot?.subject else { return }
        onViewerActed?()
        CoverBook.shared.openPulse(of: subject)
    }

    /// Something said in the comments' place: a symbol, a line or two, and a button when there is something to do about it.
    private func notice(_ symbol: String?, _ title: String?, _ message: String?, button: String? = nil, action: (() -> Void)? = nil) -> UIContentUnavailableConfiguration {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = symbol.flatMap { UIImage(systemName: $0) }
        config.text = title
        config.secondaryText = message
        guard let button else { return config }
        config.button = ThemeButton.glassConfiguration(title: button)
        config.buttonProperties.primaryAction = UIAction { _ in action?() }
        return config
    }

    private func configuration(for comment: TraktComment) -> TraktCommentConfiguration {
        let community = TraktCommunity.shared
        let id = comment.id
        var config = TraktCommentConfiguration(comment: comment, style: .row)
        config.isMine = community.isMine(comment)
        config.isRevealed = page.feed?.isOpen(comment) == true
        config.areCommentsCovered = page.feed?.areCommentsCovered == true
        config.isLiked = community.isLiked(id)
        config.summary = community.cachedSummary(id)
        config.mine = community.reactions(of: id)
        config.menu = TraktCommunityScreens.menu(for: comment, subject: page.feed?.subject, titleName: page.name, from: self)
        config.onLike = { [weak self] in
            guard let self, let current = page.feed?.comment(id) else { return }
            onViewerActed?()
            TraktCommunityScreens.toggleLike(current, from: self)
        }
        config.onReplies = { [weak self] in self?.openThread(id) }
        config.onReact = { [weak self] reaction in
            guard let self else { return }
            onViewerActed?()
            TraktCommunityScreens.toggleReaction(reaction, on: id, from: self)
        }
        config.onReveal = { [weak self] in self?.page.feed?.open(id) }
        config.onOpen = { [weak self] in self?.openThread(id) }
        config.onAuthor = { [weak self] in
            guard let self else { return }
            TraktCommunityScreens.openMember(comment.user, from: self)
        }
        config.onLink = { TraktCommunityScreens.open($0) }
        return config
    }

    // MARK: - Collection view

    override func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .loading:
            page.feed?.loadMore()
        case .comment(let id):
            page.feed?.loadReactions(to: id)
            guard let shown = page.feed?.shown, isUnlocked, shown.suffix(4).contains(where: { $0.id == id }), page.feed?.isStuck == false else { return }
            page.feed?.loadMore()
        default:
            break
        }
    }

    override func scrollViewWillBeginDragging(_ scrollView: UIScrollView) {
        onViewerActed?()
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .comment, .unlock: return true
        default: return false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .unlock:
            ProAccess.shared.requestUnlock(.traktCommunity)
        case .comment(let id):
            guard let feed = page.feed, let comment = feed.comment(id) else { return }
            if feed.isHiding(comment) { return feed.open(id) }
            openThread(id)
        default:
            break
        }
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, case .comment(let id) = dataSource.itemIdentifier(for: indexPath), let comment = page.feed?.comment(id) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            return TraktCommunityScreens.menu(for: comment, subject: page.feed?.subject, titleName: page.name, from: self, includesOpen: true)
        })
    }

    // MARK: - Opening

    private func openThread(_ id: Int) {
        guard let feed = page.feed, let comment = feed.comment(id) else { return }
        onViewerActed?()
        TraktCommunityScreens.openThread(comment, subject: feed.subject, titleName: page.name, isFree: feed.shown.contains { $0.id == id }, from: host)
    }

    private func openAspect(_ aspect: TraktSentiments.Aspect) {
        guard let subject = page.feed?.subject else { return }
        onViewerActed?()
        TraktCommunityScreens.openAspect(aspect, on: subject, titleName: page.name, from: host)
    }

    private func write() {
        guard let subject = page.feed?.subject else { return }
        onViewerActed?()
        TraktCommunityScreens.compose(.new(subject, titleName: page.name), from: host)
    }

    /// A community that never answered starts over; comments that did not load are asked for again on their own.
    private func retry() {
        onViewerActed?()
        guard page.community == .ready || page.community == .loading, let feed = page.feed else { return afterword.retry() }
        feed.reload()
    }
}

/// Another cell's content set in from the panel's sides, for a card that is as wide as its cell elsewhere.
struct AfterwordInsetConfiguration: UIContentConfiguration {
    var content: any UIContentConfiguration

    func makeContentView() -> UIView & UIContentView { AfterwordInsetContentView(configuration: self) }
    func updated(for state: UIConfigurationState) -> AfterwordInsetConfiguration { self }
}

private final class AfterwordInsetContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet {
            guard let config = configuration as? AfterwordInsetConfiguration else { return }
            content.configuration = config.content
        }
    }

    private let content: UIView & UIContentView

    init(configuration: AfterwordInsetConfiguration) {
        self.configuration = configuration
        content = configuration.content.makeContentView()
        super.init(frame: .zero)
        content.translatesAutoresizingMaskIntoConstraints = false
        addSubview(content)
        NSLayoutConstraint.activate([
            content.topAnchor.constraint(equalTo: topAnchor),
            content.bottomAnchor.constraint(equalTo: bottomAnchor),
            content.leadingAnchor.constraint(equalTo: leadingAnchor, constant: Theme.Space.m),
            content.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -Theme.Space.m),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}
