import Foundation
import MidgarCore

/// What the viewer rates and reads beside the picture: the title playing and, for an episode, its show, each with the viewer's
/// rating and its Trakt community. The player opens it over the credits, or whenever the viewer asks, and it remembers which of
/// the two was read last, in which order, and whether the credits lift the spoiler covers.
@MainActor
package final class Afterword {
    package enum Scope: String, CaseIterable, Sendable {
        /// The episode or movie playing.
        case title
        /// The show the episode belongs to.
        case show
    }

    /// Where the community of a page stands.
    package enum Community: Equatable, Sendable {
        case loading
        /// It comes from Trakt, which is not connected.
        case closed
        /// Trakt has no title for this item.
        case unknown
        /// Plex or Trakt did not answer.
        case failed
        case ready
    }

    /// What a surface has to draw again.
    package enum Change: Equatable, Sendable {
        /// Another page, or what the page is made of.
        case page
        /// The viewer's rating and how it compares.
        case rating
        /// What the viewer has blurred of the score, the votes and what people say.
        case covers
        case comments(TraktCommentFeed.Change)
        /// The server refused a rating, which went back to what it was.
        case ratingRefused
    }

    /// One of the titles the afterword is about.
    @MainActor
    package final class Page {
        package let scope: Scope
        package let ratingKey: String
        package let name: String
        /// Asks for the rating, naming what it is of.
        package let question: String
        package fileprivate(set) var community = Community.loading
        package fileprivate(set) var snapshot: TraktCommunity.Snapshot?
        package fileprivate(set) var feed: TraktCommentFeed?
        /// The title as the viewer's covers know it.
        package fileprivate(set) var coverSubject: CoverSubject
        fileprivate var served: UserRating?
        fileprivate var hasServedRating = false
        fileprivate var saver: RatingSaver?
        fileprivate var loading: Task<Void, Never>?

        fileprivate init(scope: Scope, ratingKey: String, showKey: String? = nil, name: String, question: String) {
            self.scope = scope
            self.ratingKey = ratingKey
            self.name = name
            self.question = question
            coverSubject = CoverSubject(plexKey: ratingKey, showKey: showKey, isWatched: false)
        }

        deinit { loading?.cancel() }

        package var rating: UserRating? { saver?.shown(served: served) ?? served }

        /// The community as it may be drawn, what the viewer has covered out of focus.
        package var covered: CoveredCommunity? { snapshot.map { CoveredCommunity($0) } }

        /// How the viewer's rating compares with the votes on Trakt; nil without a rating, without votes or while they are covered.
        package var standing: String? {
            guard let rating, let distribution = snapshot?.distribution, !CoverBook.shared.covers(.votes, of: coverSubject) else { return nil }
            return AfterwordCopy.standing(distribution.standing(of: rating.halfStars))
        }

        /// How many comments Trakt has, as far as is known.
        package var commentCount: Int { max(snapshot?.commentCount ?? 0, feed?.comments.count ?? 0) }

        /// Comments beyond the ones a viewer without Pro reads.
        package var hasLockedComments: Bool {
            guard let feed, !TraktCommunity.shared.isUnlocked else { return false }
            return commentCount > feed.shown.count
        }
    }

    /// The pages there are, the title playing first. A movie has one, and so does an episode whose show is not known.
    package let pages: [Page]
    /// The title playing, for a heading: the show for an episode, else the movie.
    package let heading: String
    /// Under the heading: which episode it is.
    package let subheading: String?
    package private(set) var page: Page
    package var onChange: ((Change) -> Void)?

    /// The credits have started, so nothing in the title playing is left to spoil.
    package var isPastCredits = false {
        didSet {
            guard isPastCredits != oldValue else { return }
            liftSpoilerCovers()
            finishedTitle()
        }
    }

    private let api: APIClient
    private let community: TraktCommunity
    private let account: TraktAccount
    private var wasAvailable: Bool
    private var wasUnlocked: Bool
    private var accountObserver: UUID?
    private var proObserver: UUID?
    /// Removed in deinit, which runs off the main actor; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var changeObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var coverObserver: (any NSObjectProtocol)?

    /// Nil for a trailer or another extra, which has neither a rating nor a community of its own.
    package init?(request: PlaybackRequest, api: APIClient, community: TraktCommunity = .shared, account: TraktAccount = .shared) {
        guard !request.isExtra else { return nil }
        self.api = api
        self.community = community
        self.account = account
        let title = request.metadata?.title ?? ""
        let show = request.metadata?.showName ?? ""
        var pages = [Page(
            scope: .title,
            ratingKey: request.ratingKey,
            showKey: request.isEpisode ? request.showRatingKey : nil,
            name: title,
            question: request.isEpisode ? AfterwordCopy.askEpisode : AfterwordCopy.askMovie
        )]
        if request.isEpisode, let showKey = request.showRatingKey, !showKey.isEmpty {
            pages.append(Page(scope: .show, ratingKey: showKey, name: show, question: AfterwordCopy.askShow))
        }
        self.pages = pages
        heading = request.isEpisode && !show.isEmpty ? show : title
        subheading = request.isEpisode ? Self.episodeLine(request.metadata) : nil
        page = pages.first { $0.scope == Preferences.afterwordScope } ?? pages[0]
        wasAvailable = community.isAvailable
        wasUnlocked = community.isUnlocked
        follow()
    }

    deinit {
        if let changeObserver { NotificationCenter.default.removeObserver(changeObserver) }
        if let coverObserver { NotificationCenter.default.removeObserver(coverObserver) }
        Task { @MainActor [account, accountObserver, proObserver] in
            if let accountObserver { account.stopObserving(accountObserver) }
            if let proObserver { ProAccess.shared.stopObserving(proObserver) }
        }
    }

    /// The code and name of an episode on one line.
    private static func episodeLine(_ metadata: PlaybackMetadata?) -> String? {
        guard let metadata else { return nil }
        let code = Formatters.episodeCode(metadata.seasonNumber, metadata.episodeNumber)
        let line = [code, metadata.title].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
        return line.isEmpty ? nil : line
    }

    /// The invitation to connect Trakt that stands in for the community. It is there whenever connecting would help, even for a
    /// viewer who put it away on a title's page: here they asked for the comments.
    package var invite: TraktInvite? {
        guard page.community == .closed else { return nil }
        return TraktInvite.due(status: account.status, dismissed: false, titleName: page.name)
    }

    // MARK: - Choosing

    /// Shows the title playing or its show, and opens on it from now on.
    package func show(_ scope: Scope) {
        guard scope != page.scope, let next = pages.first(where: { $0.scope == scope }) else { return }
        Preferences.afterwordScope = scope
        page = next
        load()
        onChange?(.page)
    }

    /// Whether the credits lift the spoiler covers, which the viewer can turn off.
    package var showsSpoilers: Bool {
        get { Preferences.afterwordShowsSpoilers }
        set {
            Preferences.afterwordShowsSpoilers = newValue
            liftSpoilerCovers()
        }
    }

    /// Opens every spoiler about the title playing once its credits run. The show's comments keep their covers: they can be about
    /// episodes still to come.
    private func liftSpoilerCovers() {
        for page in pages {
            page.feed?.opensSpoilers = lifts(page)
        }
    }

    /// A title whose credits run has been watched, before the server says so: what is blurred until then is shown.
    private func finishedTitle() {
        guard isPastCredits, let title = pages.first(where: { $0.scope == .title }) else { return }
        noteWatched(title)
    }

    /// Has the covers know that the page's title, and so its community on Trakt, was watched.
    private func noteWatched(_ page: Page) {
        guard !page.coverSubject.isWatched else { return }
        page.coverSubject = page.coverSubject.watched
        if let subject = page.feed?.subject ?? page.snapshot?.subject { CoverBook.shared.know(CoverSubject(subject), as: page.coverSubject) }
        page.feed?.coversChanged()
        changed(.covers, on: page)
    }

    func lifts(_ page: Page) -> Bool {
        page.scope == .title && isPastCredits && showsSpoilers
    }

    // MARK: - Rating

    package func rate(_ rating: UserRating?) {
        guard rating != page.rating else { return }
        MidgarLog.notice("Rated \(page.scope.rawValue) ratingKey=\(page.ratingKey) in the player: \(rating?.text ?? "cleared")", category: .playback)
        saver(for: page).save(rating)
    }

    /// Keeps the viewer's choice on screen until a refusal: the served rating is brought up to date behind it, so one rating
    /// after another never flickers back.
    private func saver(for page: Page) -> RatingSaver {
        if let saver = page.saver { return saver }
        let saver = RatingSaver(
            api: api,
            ratingKey: page.ratingKey,
            changed: { [weak self, weak page] in self?.changed(.rating, on: page) },
            reload: { [weak self, weak page] in
                guard let self, let page else { return }
                Task { await self.loadRating(of: page) }
            },
            failed: { [weak self, weak page] in self?.changed(.ratingRefused, on: page) }
        )
        page.saver = saver
        return saver
    }

    private func loadRating(of page: Page) async {
        do {
            let item = try await api.requestContainer(.metadata(ratingKey: page.ratingKey)).Metadata?.first
            page.served = UserRating(plexValue: item?.userRating)
            page.hasServedRating = true
            if item?.coverSubject.isWatched == true { noteWatched(page) }
            changed(.rating, on: page)
        } catch {
            MidgarLog.notice("Rating of ratingKey=\(page.ratingKey) not loaded for the player: \(error.localizedDescription)", category: .networking)
        }
    }

    // MARK: - Community

    /// Loads the page on screen, once: called ahead of time when the credits start, so it is filled when it opens.
    package func load() {
        let page = page
        guard page.loading == nil else { return }
        adoptCached(page)
        page.loading = Task { [weak self] in
            async let rating: Void? = page.hasServedRating ? nil : self?.loadRating(of: page)
            await self?.loadCommunity(of: page)
            _ = await rating
        }
    }

    /// Asks again for a community that did not load, or that belongs to another account by now.
    package func retry() {
        page.loading?.cancel()
        page.loading = nil
        page.community = .loading
        load()
        onChange?(.page)
    }

    /// Fills the page with what Crucible has read of it in the last minutes, so it is there in the first frame.
    private func adoptCached(_ page: Page) {
        guard community.isAvailable else {
            page.community = .closed
            return
        }
        guard page.snapshot == nil, let cached = community.cachedSnapshot(ratingKey: page.ratingKey) else { return }
        adopt(cached, on: page)
    }

    private func loadCommunity(of page: Page) async {
        guard community.isAvailable else { return settle(.closed, page) }
        guard page.snapshot == nil else { return }
        guard let subject = await community.subject(ratingKey: page.ratingKey, api: api) else {
            guard !Task.isCancelled else { return }
            let unmatched = await community.isUnmatched(ratingKey: page.ratingKey, api: api)
            return settle(unmatched ? .unknown : .failed, page)
        }
        guard !Task.isCancelled else { return }
        openFeed(on: subject, seed: [], page: page)
        let snapshot = await community.snapshot(ratingKey: page.ratingKey, api: api)
        guard !Task.isCancelled else { return }
        guard let snapshot else { return settle(.failed, page) }
        adopt(snapshot, on: page)
        changed(.page, on: page)
    }

    private func adopt(_ snapshot: TraktCommunity.Snapshot, on page: Page) {
        page.snapshot = snapshot
        page.community = .ready
        openFeed(on: snapshot.subject, seed: snapshot.comments, page: page)
    }

    private func settle(_ state: Community, _ page: Page) {
        page.community = state
        changed(.page, on: page)
    }

    /// Starts the page's comments in the order the viewer picked last.
    private func openFeed(on subject: TraktCommunitySubject, seed: [TraktComment], page: Page) {
        guard page.feed?.subject != subject else { return }
        CoverBook.shared.know(CoverSubject(subject), as: page.coverSubject)
        let feed = TraktCommentFeed(subject: subject, seed: seed, community: community)
        feed.opensSpoilers = lifts(page)
        feed.onChange = { [weak self, weak page] change in self?.changed(.comments(change), on: page) }
        page.feed = feed
        feed.reload()
    }

    /// Lists the comments in another order, on both pages and everywhere else from now on.
    package func setSort(_ sort: TraktCommentSort) {
        Preferences.commentSort = sort
        pages.forEach { $0.feed?.setSort(sort) }
    }

    // MARK: - Following

    /// Passes on a change of the page on screen; the other one is drawn whole when it is chosen.
    private func changed(_ change: Change, on page: Page?) {
        guard let page, page === self.page else { return }
        onChange?(change)
    }

    /// Follows Trakt being connected, Pro being unlocked and what happens to comments while the afterword is open.
    private func follow() {
        accountObserver = account.observe { [weak self] in self?.accountChanged() }
        proObserver = ProAccess.shared.observe { [weak self] _ in self?.proChanged() }
        changeObserver = NotificationCenter.default.addObserver(forName: .traktCommunityChanged, object: nil, queue: nil) { [weak self] note in
            guard let change = note.object as? TraktCommunity.Change else { return }
            MainActor.assumeIsolated { self?.communityChanged(change) }
        }
        coverObserver = NotificationCenter.default.addObserver(forName: .coversChanged, object: nil, queue: nil) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange?(.covers) }
        }
    }

    private func accountChanged() {
        guard community.isAvailable != wasAvailable else { return }
        wasAvailable = community.isAvailable
        for page in pages {
            page.loading?.cancel()
            page.loading = nil
            page.snapshot = nil
            page.feed = nil
            page.community = .loading
        }
        load()
        onChange?(.page)
    }

    private func proChanged() {
        guard community.isUnlocked != wasUnlocked else { return }
        wasUnlocked = community.isUnlocked
        onChange?(.page)
    }

    private func communityChanged(_ change: TraktCommunity.Change) {
        for page in pages {
            guard let next = page.snapshot?.applying(change, isBlocked: community.isBlocked) else { continue }
            page.snapshot = next.snapshot
        }
    }
}
