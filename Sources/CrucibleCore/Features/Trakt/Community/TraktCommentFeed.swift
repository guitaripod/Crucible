import Foundation
import MidgarCore

/// A title's comments as one list for a screen to draw: a page at a time in the order the viewer picked last, each comment
/// once, following likes, edits, posts, reactions and blocks as they happen. It also knows which spoilers are open.
@MainActor
package final class TraktCommentFeed {
    package enum State: Equatable, Sendable {
        /// The first page, or another order, is on its way. The comments from before stay until it lands.
        case loading
        case ready
        case failed(String)
    }

    /// What a screen has to draw again.
    package enum Change: Equatable, Sendable {
        /// Which comments there are, their order, or where loading stands.
        case list
        /// How these comments look.
        case comments([Int])
        /// The viewer's new comment, first in the list.
        case posted(Int)
    }

    package let subject: TraktCommunitySubject
    package private(set) var comments: [TraktComment]
    package private(set) var state = State.loading
    package private(set) var hasMore = false
    /// A page after the first did not load, so the list ends in a way to ask again instead of a spinner.
    package private(set) var isStuck = false
    package private(set) var sort: TraktCommentSort
    /// Every spoiler is open: there is nothing left to spoil.
    package var opensSpoilers = false {
        didSet {
            guard opensSpoilers != oldValue else { return }
            onChange?(.comments(comments.filter { $0.hidesSomething(isRevealed: false, areCommentsCovered: false) }.map(\.id)))
        }
    }
    package var onChange: ((Change) -> Void)?

    private let community: TraktCommunity
    private var page = 0
    private var opened: Set<Int> = []
    private var loading: Task<Void, Never>?
    private var isLoadingPage = false
    private var summariesAsked: Set<Int> = []
    /// Removed in deinit, which runs off the main actor; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var observers: [any NSObjectProtocol] = []

    /// `seed` is shown until the first page lands: the comments a title's page already has, which are in the most liked order.
    package init(subject: TraktCommunitySubject, seed: [TraktComment] = [], sort: TraktCommentSort = Preferences.commentSort, community: TraktCommunity = .shared) {
        self.subject = subject
        self.sort = sort
        self.community = community
        comments = sort == .likes ? seed : []
        observers = [
            NotificationCenter.default.addObserver(forName: .traktCommunityChanged, object: nil, queue: nil) { [weak self] note in
                guard let change = note.object as? TraktCommunity.Change else { return }
                MainActor.assumeIsolated { self?.follow(change) }
            },
            NotificationCenter.default.addObserver(forName: .coversChanged, object: nil, queue: nil) { [weak self] _ in
                MainActor.assumeIsolated { self?.coversChanged() }
            },
        ]
    }

    deinit {
        loading?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// The comments to draw: all that are loaded, or the first few in full for a viewer without Pro.
    package var shown: [TraktComment] {
        community.isUnlocked ? comments : Array(comments.prefix(TraktCommunity.freeCommentCount))
    }

    package func comment(_ id: Int) -> TraktComment? { comments.first { $0.id == id } }

    // MARK: - Loading

    /// Loads the first page again.
    package func reload() {
        loading?.cancel()
        page = 0
        isStuck = false
        state = .loading
        load(1)
        onChange?(.list)
    }

    /// Loads the page after the last one, when there is one and none is on its way.
    package func loadMore() {
        guard state == .ready, hasMore, !isLoadingPage else { return }
        let wasStuck = isStuck
        isStuck = false
        load(page + 1)
        if wasStuck { onChange?(.list) }
    }

    /// Lists the comments in another order, which every list of comments opens in from now on.
    package func setSort(_ sort: TraktCommentSort) {
        guard sort != self.sort else { return }
        self.sort = sort
        Preferences.commentSort = sort
        reload()
    }

    private func load(_ wanted: Int) {
        isLoadingPage = true
        let (community, subject, sort) = (community, subject, sort)
        loading = Task { [weak self] in
            do {
                let result = try await community.comments(on: subject, sort: sort, page: wanted)
                guard let self, !Task.isCancelled else { return }
                self.adopt(result, page: wanted)
            } catch {
                guard let self, !Task.isCancelled else { return }
                self.failed(error, page: wanted)
            }
        }
    }

    private func adopt(_ result: TraktPage<TraktComment>, page loaded: Int) {
        isLoadingPage = false
        page = loaded
        hasMore = result.hasMore(limit: TraktCommunityRoute.pageLimit)
        state = .ready
        if loaded == 1 { comments = [] }
        let known = Set(comments.map(\.id))
        comments += result.items.filter { !known.contains($0.id) }
        onChange?(.list)
    }

    private func failed(_ error: any Error, page: Int) {
        isLoadingPage = false
        MidgarLog.notice("Trakt comments page \(page) of \(subject.key) not loaded: \(error.localizedDescription)", category: .trakt)
        if page == 1 { state = .failed(error.localizedDescription) } else { isStuck = true }
        onChange?(.list)
    }

    /// Asks once for the reactions to a comment that is on screen, and says when they are there.
    package func loadReactions(to id: Int) {
        guard community.cachedSummary(id) == nil, summariesAsked.insert(id).inserted else { return }
        Task { [weak self, community] in
            guard await community.summary(for: id) != nil else { return }
            self?.onChange?(.comments([id]))
        }
    }

    // MARK: - Spoilers

    /// Whether a comment's spoilers are open, because the viewer opened them or because nothing is left to spoil.
    package func isOpen(_ comment: TraktComment) -> Bool {
        opensSpoilers || opened.contains(comment.id)
    }

    /// Whether the viewer has every comment on this title blurred.
    package var areCommentsCovered: Bool { CoverBook.shared.coversComments(on: subject) }

    /// Whether choosing a comment should show what is hidden in it before it opens its thread.
    package func isHiding(_ comment: TraktComment) -> Bool {
        comment.hidesSomething(isRevealed: isOpen(comment), areCommentsCovered: areCommentsCovered)
    }

    /// Shows what is hidden in a comment: all of the title's comments when they were blurred together, else its spoilers.
    package func open(_ id: Int) {
        if areCommentsCovered { return CoverBook.shared.openComments(on: subject) }
        guard opened.insert(id).inserted else { return }
        onChange?(.comments([id]))
    }

    /// Has every comment drawn again, as what the viewer has blurred changed.
    func coversChanged() {
        onChange?(.comments(comments.map(\.id)))
    }

    // MARK: - Following

    private func follow(_ change: TraktCommunity.Change) {
        switch change {
        case .updated(let comment):
            guard let index = comments.firstIndex(where: { $0.id == comment.id }) else { return }
            comments[index] = comment
            onChange?(.comments([comment.id]))
        case .removed(let id):
            drop { $0.id == id }
        case .posted(let comment, let subjectKey):
            guard subjectKey == subject.key, self.comment(comment.id) == nil else { return }
            comments.insert(comment, at: 0)
            onChange?(.posted(comment.id))
        case .reactions(let id):
            guard comment(id) != nil else { return }
            onChange?(.comments([id]))
        case .viewerState:
            onChange?(.comments(comments.map(\.id)))
        case .relationship:
            drop { community.isBlocked($0.user.handle) }
        }
    }

    private func drop(where isGone: (TraktComment) -> Bool) {
        let before = comments.count
        comments.removeAll(where: isGone)
        if comments.count != before { onChange?(.list) }
    }
}
