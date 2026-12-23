import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
@preconcurrency import UIKit

/// The Community part of a title's page on iPhone and iPad, shared by the movie, episode and show pages: it loads the title's
/// Trakt community, says which items each of its three sections holds, lays them out, draws their cells and answers their
/// taps. The page owns the collection view and asks this block what to put in it.
@MainActor
final class TraktCommunityDetailBlock {
    enum Item: Hashable, Sendable {
        case pulse
        case sentiments
        case comment(Int)
        case unlock
        case actions
        case invite
    }

    enum Part: Hashable, Sendable {
        case overview
        case comments
        case actions
    }

    /// Where the block's community comes from: a server title's Plex rating key, which it loads and caches itself, or a
    /// Trakt subject whose snapshot the page builds and hands over.
    private enum Source {
        case plex(ratingKey: String)
        case trakt(TraktCommunitySubject)
    }

    private(set) var snapshot: TraktCommunity.Snapshot?
    private let api: APIClient
    private var source: Source
    private weak var host: UIViewController?
    var titleName: String = ""
    /// The page's title as its covers know it, whose rules and whether it was watched count for the community too.
    var coverSubject: CoverSubject? {
        didSet {
            guard coverSubject != oldValue, snapshot != nil else { return }
            introduce()
            coversChanged()
        }
    }
    /// The page applies a new snapshot of its sections: parts appeared, went or changed their items.
    var onStructureChange: (() -> Void)?
    /// The page reconfigures these items in place.
    var onReconfigure: (([Item]) -> Void)?
    /// Trakt was just connected from this page or anywhere else: the page reads itself again, scores included.
    var onConnected: (() -> Void)?

    private var revealed = Set<Int>()
    private var loadTask: Task<Void, Never>?
    private var changeObserver: NSObjectProtocol?
    private var proObserver: UUID?
    private var accountObserver: UUID?
    private var translationObserver: NSObjectProtocol?
    private var coverWatch: CoverWatch?
    private var barsAnimated = false
    private var wasConnected = TraktAccount.shared.isConnected

    private init(api: APIClient, source: Source, host: UIViewController) {
        self.api = api
        self.source = source
        self.host = host
        if case .plex(let ratingKey) = source {
            snapshot = TraktCommunity.shared.cachedSnapshot(ratingKey: ratingKey)
            barsAnimated = snapshot != nil
        }
        changeObserver = NotificationCenter.default.addObserver(forName: .traktCommunityChanged, object: nil, queue: .main) { [weak self] note in
            guard let change = note.object as? TraktCommunity.Change else { return }
            MainActor.assumeIsolated { self?.handle(change) }
        }
        coverWatch = CoverWatch { [weak self] in self?.coversChanged() }
        proObserver = ProAccess.shared.observe { [weak self] _ in self?.onStructureChange?() }
        accountObserver = TraktAccount.shared.observe { [weak self] in self?.accountChanged() }
        translationObserver = NotificationCenter.default.addObserver(forName: .translationChanged, object: nil, queue: .main) { [weak self] note in
            let key = note.object as? String
            MainActor.assumeIsolated { self?.translationChanged(key) }
        }
    }

    /// A server title's community, which the block loads and keeps by its rating key.
    convenience init(api: APIClient, ratingKey: String, host: UIViewController) {
        self.init(api: api, source: .plex(ratingKey: ratingKey), host: host)
    }

    /// A Trakt title's community, which the page builds from its own detail answer and seeds with `apply`.
    convenience init(api: APIClient, subject: TraktCommunitySubject, host: UIViewController) {
        self.init(api: api, source: .trakt(subject), host: host)
    }

    /// Tells the covers that the title Trakt answered for is the page's own.
    private func introduce() {
        guard let snapshot, let coverSubject else { return }
        CoverBook.shared.know(CoverSubject(snapshot.subject), as: coverSubject)
    }

    /// Redraws what can be blurred.
    private func coversChanged() {
        guard let snapshot else { return }
        onReconfigure?([.pulse, .sentiments] + snapshot.comments.map { .comment($0.id) })
    }

    private var areCommentsCovered: Bool { CoverBook.shared.coversComments(on: snapshot?.subject) }

    /// Redraws the cards whose translation changed, so their spoken words follow what they show; a translated phrase
    /// of What People Say redraws its card too.
    private func translationChanged(_ key: String?) {
        guard let snapshot else { return }
        let comments = snapshot.comments.filter { key == nil || TranslationCenter.key($0) == key }.map { Item.comment($0.id) }
        let sentiments: [Item] = key == nil || key?.hasPrefix(TraktSentimentsTranslation.prefix) == true ? [.sentiments] : []
        guard !(comments + sentiments).isEmpty else { return }
        onReconfigure?(comments + sentiments)
    }

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        if let translationObserver { NotificationCenter.default.removeObserver(translationObserver) }
        let pro = proObserver, account = accountObserver
        Task { @MainActor in
            if let pro { ProAccess.shared.stopObserving(pro) }
            if let account { TraktAccount.shared.stopObserving(account) }
        }
    }

    /// Loads the community when the page loads, without holding the page up; it fades in once Trakt answers. A block seeded
    /// by the page has nothing to load.
    func load() {
        guard case .plex(let ratingKey) = source else { return }
        guard TraktCommunity.shared.isAvailable else {
            if snapshot != nil {
                snapshot = nil
                onStructureChange?()
            }
            return
        }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            let loaded = await TraktCommunity.shared.snapshot(ratingKey: ratingKey, api: api)
            guard !Task.isCancelled, let loaded, loaded != snapshot else { return }
            snapshot = loaded
            introduce()
            onStructureChange?()
        }
    }

    func cancel() {
        loadTask?.cancel()
    }

    /// Seeds the community from a snapshot the page built itself; the pulse bars animate on their first draw rather than
    /// arriving already settled.
    func apply(_ snapshot: TraktCommunity.Snapshot?) {
        guard snapshot != self.snapshot else { return }
        self.snapshot = snapshot
        introduce()
        onStructureChange?()
    }

    /// Trakt connected brings the community in and the page's scores with it; disconnected takes the community away and leaves the
    /// invitation in its place, or nothing once it was put away.
    private func accountChanged() {
        let connected = TraktAccount.shared.isConnected
        defer { wasConnected = connected }
        if connected, !wasConnected {
            onConnected?()
            load()
        } else if !connected, snapshot != nil {
            snapshot = nil
        }
        onStructureChange?()
    }

    private var isUnlocked: Bool { TraktCommunity.shared.isUnlocked }

    // MARK: - Items

    /// Whether the page shows a Community part at all.
    var isVisible: Bool {
        snapshot != nil && TraktCommunity.shared.isAvailable
    }

    /// Set while the page shows another invitation, Crucible Server's: a page asks one thing at a time, so Trakt's
    /// waits until that one is answered.
    var yieldsInvite = false

    /// The invitation to connect Trakt that stands where the community would be, while Trakt is not connected, the viewer has not
    /// put it away and the page is not already inviting them to something else.
    var invite: TraktInvite? {
        guard !TraktCommunity.shared.isAvailable, !yieldsInvite else { return nil }
        return TraktInvite.current(titleName: titleName)
    }

    func items(in part: Part) -> [Item] {
        if invite != nil { return part == .actions ? [.invite] : [] }
        guard isVisible, let snapshot else { return [] }
        switch part {
        case .overview:
            var items: [Item] = []
            if snapshot.score != nil || snapshot.distribution != nil || !(snapshot.stats?.isEmpty ?? true) || !snapshot.watching.isEmpty {
                items.append(.pulse)
            }
            if let sentiments = snapshot.sentiments, !sentiments.isEmpty { items.append(.sentiments) }
            return items
        case .comments:
            guard !snapshot.comments.isEmpty else { return [] }
            if isUnlocked { return snapshot.comments.map { .comment($0.id) } }
            let free = snapshot.comments.prefix(TraktCommunity.freeCommentCount).map { Item.comment($0.id) }
            return free + (snapshot.commentCount > free.count ? [.unlock] : [])
        case .actions:
            return [.actions]
        }
    }

    /// The first part with items, which carries the Community heading.
    var headedPart: Part? {
        [Part.overview, .comments, .actions].first { !items(in: $0).isEmpty }
    }

    func comment(_ id: Int) -> TraktComment? {
        snapshot?.comments.first { $0.id == id }
    }

    // MARK: - Layout

    func layout(_ part: Part, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let section: NSCollectionLayoutSection
        switch part {
        case .overview:
            let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(220))
            let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
            section = NSCollectionLayoutSection(group: group)
            section.interGroupSpacing = Theme.Space.s
            section.contentInsets = DetailLayout.rowInsets(top: 0, bottom: Theme.Space.s, environment: environment)
        case .comments:
            let room = Theme.Room(environment)
            let width: CGFloat = room == .compact ? min(310, environment.container.effectiveContentSize.width - 56) : 340
            let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .estimated(250))
            let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)])
            section = NSCollectionLayoutSection(group: group)
            section.orthogonalScrollingBehavior = .groupPaging
            section.interGroupSpacing = Theme.Space.s
            section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: room.gutter, bottom: Theme.Space.s, trailing: room.gutter)
        case .actions:
            section = DetailLayout.fullWidth(top: Theme.Space.xs, bottom: Theme.Space.l, environment: environment)
        }
        if headedPart == part {
            let header = DetailLayout.header()
            if part != .comments { header.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: Theme.Space.m, bottom: 0, trailing: Theme.Space.m) }
            section.boundarySupplementaryItems = [header]
        }
        return section
    }

    // MARK: - Cells

    func configure(_ cell: UICollectionViewCell, item: Item) {
        if item == .invite {
            configureInvite(cell)
            return
        }
        guard let snapshot else { return }
        let covered = CoveredCommunity(snapshot)
        switch item {
        case .pulse:
            var config = TraktPulseConfiguration(covered)
            config.animatesBars = !barsAnimated
            barsAnimated = true
            config.onWatching = { [weak self] in self?.openWatching() }
            config.onReveal = { CoverBook.shared.openPulse(of: snapshot.subject) }
            cell.contentConfiguration = config
        case .sentiments:
            guard let sentiments = covered.snapshot.sentiments else { return }
            var config = TraktSentimentsConfiguration(sentiments: sentiments, isLocked: !isUnlocked, isCovered: covered.coversSentiments)
            config.onReveal = { CoverBook.shared.openSentiments(of: snapshot.subject) }
            config.onAspect = { [weak self] aspect in self?.openAspect(aspect) }
            config.onUnlock = { ProAccess.shared.requestUnlock(.traktCommunity) }
            cell.contentConfiguration = config
        case .comment(let id):
            guard let comment = comment(id) else { return }
            cell.contentConfiguration = commentConfiguration(comment)
            cell.accessibilityLabel = TraktCommunityCopy.accessibilityLabel(TranslationCenter.shared.displayed(comment), hidingSpoilers: !revealed.contains(id), areCommentsCovered: areCommentsCovered)
        case .unlock:
            cell.contentConfiguration = TraktUnlockCardConfiguration(count: snapshot.commentCount)
        case .actions:
            var config = TraktCommunityActionsConfiguration(
                commentCount: snapshot.commentCount,
                showsSeeAll: snapshot.commentCount > 0,
                note: snapshot.commentCount == 0 ? "\(TraktCommunityCopy.emptyTitle). \(TraktCommunityCopy.emptyMessage)" : nil
            )
            config.onWrite = { [weak self] in self?.write() }
            config.onSeeAll = { [weak self] in self?.seeAll() }
            cell.contentConfiguration = config
        case .invite:
            break
        }
    }

    private func configureInvite(_ cell: UICollectionViewCell) {
        guard let invite else { return }
        var config = TraktInviteCardConfiguration(invite: invite)
        config.onConnect = { [weak self] in
            guard let self, let host = self.host else { return }
            TraktInviteSheet.present(from: host, api: self.api)
        }
        config.onNotNow = { [weak self] in
            WelcomeLedger.shared.dismissTraktInvite()
            self?.onStructureChange?()
        }
        cell.contentConfiguration = config
    }

    private func commentConfiguration(_ comment: TraktComment) -> TraktCommentConfiguration {
        let community = TraktCommunity.shared
        var config = TraktCommentConfiguration(comment: comment, style: .card)
        config.isMine = community.isMine(comment)
        config.isRevealed = revealed.contains(comment.id)
        config.areCommentsCovered = areCommentsCovered
        config.isLiked = community.isLiked(comment.id)
        config.summary = community.cachedSummary(comment.id)
        config.mine = community.reactions(of: comment.id)
        config.onLike = { [weak self] in
            guard let self, let host = self.host else { return }
            TraktCommunityScreens.toggleLike(self.comment(comment.id) ?? comment, from: host)
        }
        config.onReplies = { [weak self] in self?.openThread(comment.id) }
        config.onReact = { [weak self] reaction in
            guard let host = self?.host else { return }
            TraktCommunityScreens.toggleReaction(reaction, on: comment.id, from: host)
        }
        config.onReveal = { [weak self] in self?.reveal(comment.id) }
        config.onOpen = { [weak self] in self?.openThread(comment.id) }
        config.onAuthor = { [weak self] in
            guard let host = self?.host else { return }
            TraktCommunityScreens.openMember(comment.user, from: host)
        }
        return config
    }

    /// Fetches the reactions of a comment card as it comes on screen.
    func willDisplay(_ item: Item) {
        guard case .comment(let id) = item, TraktCommunity.shared.cachedSummary(id) == nil else { return }
        Task { [weak self] in
            guard await TraktCommunity.shared.summary(for: id) != nil else { return }
            self?.onReconfigure?([.comment(id)])
        }
    }

    // MARK: - Taps

    func canSelect(_ item: Item) -> Bool {
        switch item {
        case .comment, .unlock: return true
        default: return false
        }
    }

    func didSelect(_ item: Item) {
        switch item {
        case .comment(let id):
            guard let comment = comment(id) else { return }
            if comment.hidesSomething(isRevealed: revealed.contains(id), areCommentsCovered: areCommentsCovered) { return reveal(id) }
            openThread(id)
        case .unlock:
            ProAccess.shared.requestUnlock(.traktCommunity)
        default:
            break
        }
    }

    func contextMenu(for item: Item) -> UIContextMenuConfiguration? {
        guard case .comment(let id) = item, let comment = comment(id), let host else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            TraktCommunityScreens.menu(for: comment, subject: self?.snapshot?.subject, titleName: self?.titleName, from: host, includesOpen: true)
        })
    }

    /// Shows what is hidden in a comment: all of the title's comments when they were blurred together, else its spoilers.
    private func reveal(_ id: Int) {
        if areCommentsCovered, let subject = snapshot?.subject { return CoverBook.shared.openComments(on: subject) }
        revealed.insert(id)
        onReconfigure?([.comment(id)])
    }

    private func openThread(_ id: Int) {
        guard let host, let comment = comment(id) else { return }
        let isFree = snapshot?.comments.prefix(TraktCommunity.freeCommentCount).contains { $0.id == id } ?? false
        TraktCommunityScreens.openThread(comment, subject: snapshot?.subject, titleName: titleName, isFree: isFree, from: host)
    }

    private func openWatching() {
        guard let host, let users = snapshot?.watching, !users.isEmpty else { return }
        TraktCommunityScreens.openWatching(users, titleName: titleName, from: host)
    }

    private func openAspect(_ aspect: TraktSentiments.Aspect) {
        guard let host, let subject = snapshot?.subject else { return }
        TraktCommunityScreens.openAspect(aspect, on: subject, titleName: titleName, from: host)
    }

    private func write() {
        guard let host, let subject = snapshot?.subject else { return }
        TraktCommunityScreens.compose(.new(subject, titleName: titleName), from: host)
    }

    private func seeAll() {
        guard let host, let subject = snapshot?.subject else { return }
        TraktCommunityScreens.openComments(on: subject, titleName: titleName, from: host)
    }

    // MARK: - Changes

    private func handle(_ change: TraktCommunity.Change) {
        guard let current = snapshot, let result = current.applying(change, isBlocked: TraktCommunity.shared.isBlocked) else { return }
        snapshot = result.snapshot
        if result.reshaped {
            onStructureChange?()
            return
        }
        switch change {
        case .updated(let comment): onReconfigure?([.comment(comment.id)])
        case .reactions(let id): onReconfigure?([.comment(id)])
        default: onReconfigure?([.pulse] + result.snapshot.comments.map { .comment($0.id) })
        }
    }
}
