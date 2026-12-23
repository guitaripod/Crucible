import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The rating and the comments of what plays, as one page in the player's dock: which title it is about, the viewer's stars with
/// Trakt's numbers, what people loved and did not, then every comment in the order the viewer picked last. A comment that hides
/// spoilers shows them first, and opens its thread after that.
@MainActor
final class AfterwordScreen: ScreenView {
    private let afterword: Afterword
    private let page = PageView()
    private let scopes = ChipRowView()
    private let rating = AfterwordRatingCard()
    private lazy var ratingRow = MarginRow(content: rating)
    private let aspects = ChipRowView()
    private let header = AfterwordCommentsHeader()
    private let list = AfterwordCommentList()
    private let notice = AfterwordNotice()
    private var barsRisen: Set<Afterword.Scope> = []

    init(afterword: Afterword) {
        self.afterword = afterword
        super.init()
        addSubview(page)
        rating.onRate = { [weak self] rating in self?.afterword.rate(rating) }
        rating.onReveal = { [weak self] in
            guard let subject = self?.afterword.page.snapshot?.subject else { return }
            CoverBook.shared.openPulse(of: subject)
        }
        scopes.onSelect = { [weak self] chip in Afterword.Scope(rawValue: chip.id).map { self?.afterword.show($0) } }
        aspects.onSelect = { [weak self] chip in self?.openAspect(chip.id) }
        header.onSort = { [weak self] anchor in self?.chooseSort(from: anchor) }
        list.onSelect = { [weak self] id in self?.open(id) }
        list.onMenu = { [weak self] id, point in self?.presentMenu(for: id, at: point) }
        list.onLayout = { [weak self] in self?.followScroll() }
        page.onScroll = { [weak self] _ in self?.followScroll() }
        render()
    }

    override var preferredFocusView: View? { rating }
    override var remembersFocus: Bool { true }

    /// Whether the keyboard is on the stars, where Space still pauses the picture.
    var isOnStars: Bool { rating.isOnStars }

    /// Writing needs a title Trakt knows.
    var canWrite: Bool { afterword.page.feed != nil }

    private var feed: TraktCommentFeed? { afterword.page.feed }

    // MARK: - What it shows

    func changed(_ change: Afterword.Change) {
        switch change {
        case .page:
            page.setOffset(0, animated: false)
            render()
        case .rating:
            showRating()
        case .covers:
            showRating()
            showAspects()
        case .comments(.list):
            showComments()
        case .comments(.comments(let ids)):
            ids.forEach(refresh)
            page.setNeedsLayout()
        case .comments(.posted(let id)):
            showComments()
            list.panel(of: id).map { _ = window?.focus.focus($0, animated: true) }
        case .ratingRefused:
            break
        }
    }

    private func render() {
        scopes.setChips(afterword.pages.map {
            ChipRowView.Chip(id: $0.scope.rawValue, title: AfterwordCopy.name(of: $0.scope), isSelected: $0 === afterword.page)
        })
        showRating()
        showAspects()
        showComments()
    }

    private func showRating() {
        let current = afterword.page
        let rises = current.snapshot?.distribution != nil && !barsRisen.contains(current.scope)
        if rises { barsRisen.insert(current.scope) }
        rating.apply(current, animatesBars: rises)
        ratingRow.setNeedsLayout()
        page.setNeedsLayout()
    }

    private func showAspects() {
        aspects.setChips(afterword.page.covered.map(CommunitySection.aspectChips) ?? [])
    }

    /// The comments the feed has, quieter while another order is on its way, and what stands in for them or ends them.
    private func showComments() {
        let comments = feed?.shown ?? []
        header.show(count: afterword.page.commentCount, sort: feed?.sort)
        list.show(comments.map(\.id))
        comments.forEach { refresh($0.id) }
        list.isWaiting = feed?.state == .loading && !comments.isEmpty
        notice.show(noticeState(comments.isEmpty))
        var sections: [View] = afterword.pages.count > 1 ? [scopes] : []
        sections.append(ratingRow)
        if afterword.page.snapshot?.sentiments?.isEmpty == false { sections.append(aspects) }
        if feed != nil { sections.append(header) }
        if !comments.isEmpty { sections.append(list) }
        if notice.isShowing { sections.append(notice) }
        if sections.map(ObjectIdentifier.init) != page.sections.map(ObjectIdentifier.init) { page.setSections(sections) }
        page.setNeedsLayout()
    }

    private func noticeState(_ isEmpty: Bool) -> AfterwordNotice.State? {
        switch afterword.page.community {
        case .closed:
            return afterword.invite.map { invite in
                .message(.empty(title: invite.title, message: invite.message, symbol: "bubble.left.and.bubble.right.fill",
                                action: .init(title: invite.action) { [weak self] in self?.navigation?.push(TraktSettingsScreen()) }))
            }
        case .unknown:
            return .message(.empty(title: AfterwordCopy.unknownTitle, message: AfterwordCopy.unknownMessage, symbol: "text.bubble", action: nil))
        case .failed where isEmpty:
            return failure(nil)
        case .loading, .failed, .ready:
            guard let feed else { return .skeleton }
            return isEmpty ? emptyState(feed) : endState(feed)
        }
    }

    private func emptyState(_ feed: TraktCommentFeed) -> AfterwordNotice.State {
        switch feed.state {
        case .loading: .skeleton
        case .failed(let reason): failure(reason)
        case .ready:
            .message(.empty(title: TraktCommunityCopy.emptyTitle, message: TraktCommunityCopy.emptyMessage, symbol: "bubble.left.and.bubble.right.fill",
                            action: .init(title: TraktCommunityCopy.writeReview) { [weak self] in self?.write() }))
        }
    }

    /// After the last comment: a spinner while there are more, or a way to ask again when they did not come.
    private func endState(_ feed: TraktCommentFeed) -> AfterwordNotice.State? {
        guard feed.hasMore else { return nil }
        return feed.isStuck ? .retry { [weak self] in self?.feed?.loadMore() } : .message(.loading(title: nil))
    }

    private func failure(_ reason: String?) -> AfterwordNotice.State {
        .message(.error(title: TraktCommunityCopy.loadFailed, message: reason, retryTitle: String(localized: "Retry")) { [weak self] in self?.retry() })
    }

    private func retry() {
        if afterword.page.community == .failed { afterword.retry() } else { feed?.reload() }
    }

    private func refresh(_ id: Int) {
        guard let comment = feed?.comment(id) else { return }
        let community = TraktCommunity.shared
        list.content(of: id)?.apply(comment: comment, isRevealed: feed?.isOpen(comment) ?? false, areCommentsCovered: feed?.areCommentsCovered ?? false,
                                    isLiked: community.isLiked(id), summary: community.cachedSummary(id), mine: community.reactions(of: id), isMine: community.isMine(comment))
    }

    // MARK: - What the viewer does

    private func open(_ id: Int) {
        guard let feed, let comment = feed.comment(id) else { return }
        guard !feed.isHiding(comment) else { return feed.open(id) }
        navigation?.push(CommentThreadScreen(comment: comment, subject: feed.subject, titleName: afterword.page.name))
    }

    private func presentMenu(for id: Int, at point: Point?) {
        guard let comment = feed?.comment(id) else { return }
        CommunityActions.presentMenu(for: comment, at: point, from: self)
    }

    func write() {
        guard let subject = feed?.subject else { return }
        navigation?.push(CommentComposerScreen(mode: .new(subject, titleName: afterword.page.name)))
    }

    private func openAspect(_ id: String) {
        let parts = id.split(separator: ".")
        guard let snapshot = afterword.page.snapshot, let sentiments = snapshot.sentiments, parts.count == 2, let index = Int(parts[1]) else { return }
        if CoveredCommunity(snapshot).coversSentiments { return CoverBook.shared.openSentiments(of: snapshot.subject) }
        let found = parts[0] == "good" ? sentiments.good : sentiments.bad
        guard found.indices.contains(index) else { return }
        navigation?.push(CommentsScreen(source: .aspect(found[index], snapshot.subject), titleName: afterword.page.name))
    }

    private func chooseSort(from anchor: Rect) {
        guard let window, let current = feed?.sort else { return }
        let items = TraktCommentSort.allCases.map { MenuView.Item(id: $0.rawValue, title: $0.title, isChecked: $0 == current) }
        let menu = MenuView(title: TraktCommunityCopy.sort, items: items, anchor: anchor)
        menu.onSelect = { [weak self] chosen in TraktCommentSort(rawValue: chosen.id).map { self?.afterword.setSort($0) } }
        menu.present(in: window)
    }

    // MARK: - Scrolling

    /// Asks for the next comments a screen before the last one, and for the reactions of the ones on screen.
    private func followScroll() {
        guard let feed, list.superview != nil, page.frame.height > 0 else { return }
        if page.offset + page.frame.height * 2 > page.contentLength { feed.loadMore() }
        list.ids(from: page.offset - list.frame.y, to: page.offset + page.frame.height - list.frame.y).forEach(feed.loadReactions)
    }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.sideMargin = Theme.current.metrics.tv(32)
        page.frame = bounds
        page.setNeedsLayout()
        page.layoutIfNeeded()
        followScroll()
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

/// "Comments 1.2K" and the order they are in, which opens the choice of another.
@MainActor
private final class AfterwordCommentsHeader: View {
    var onSort: ((Rect) -> Void)?
    private let sort = ButtonView(style: .chip(selected: false), title: nil, symbol: "chevron.down", symbolTrailing: true)
    private var count = 0

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        addSubview(sort)
        sort.hint = TraktCommunityCopy.sort
        sort.onPress = { [weak self] in self.map { $0.onSort?($0.sort.frameInWindow) } }
    }

    override var accessibilityRole: AccessibilityRole { .heading }
    override var accessibilityLabel: String? { "\(TraktCommunityCopy.comments), \(TraktCommunityCopy.commentCount(count))" }

    func show(count: Int, sort order: TraktCommentSort?) {
        self.count = count
        sort.isHidden = order == nil
        sort.title = order?.title
        setNeedsLayout()
        setNeedsDisplay()
    }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: Theme.current.metrics.chipHeight + Theme.current.metrics.tv(32))
    }

    override func layoutSubviews() {
        let size = sort.sizeThatFits(Size(width: frame.width / 2, height: 0))
        sort.frame = Rect(x: frame.width - pageSideMargin - size.width, y: ((frame.height - size.height) / 2).rounded(), width: size.width, height: size.height)
    }

    override func draw(_ context: inout DrawContext) {
        guard let scale = window?.scale else { return }
        let theme = Theme.current
        let title = TextLayout(TraktCommunityCopy.comments, font: theme.type.headline, scale: scale)
        let y = ((frame.height - title.size.height) / 2).rounded()
        context.text(title, at: Point(x: pageSideMargin, y: y), color: theme.palette.label)
        guard count > 0 else { return }
        let number = TextLayout(Formatters.compactCount(count), font: theme.type.callout, scale: scale)
        context.text(number, at: Point(x: pageSideMargin + title.size.width + theme.metrics.tv(12), y: y + title.baseline - number.baseline),
                     color: theme.palette.labelSecondary)
    }
}

/// The comments under each other, each a card as tall as its text.
@MainActor
private final class AfterwordCommentList: View {
    var onSelect: ((Int) -> Void)?
    var onMenu: ((Int, Point?) -> Void)?
    /// The cards have their places, so which of them are on screen can be told.
    var onLayout: (() -> Void)?
    /// Another order is on its way: the comments in the order before stay readable, quieter, until it lands.
    var isWaiting = false {
        didSet {
            guard isWaiting != oldValue else { return }
            dimming.set(isWaiting ? 0.4 : 1, animation: .fade)
            startAnimating()
        }
    }

    private var order: [Int] = []
    private var cards: [Int: (panel: StatsPanelView, content: CommentCardContent)] = [:]
    private var dimming = Animated(1)

    override var stacksFocusRows: Bool { true }

    func content(of id: Int) -> CommentCardContent? { cards[id]?.content }
    func panel(of id: Int) -> View? { cards[id]?.panel }

    func show(_ ids: [Int]) {
        guard ids != order else { return }
        let kept = Set(ids)
        for (id, card) in cards where !kept.contains(id) {
            card.panel.removeFromSuperview()
            cards[id] = nil
        }
        for id in ids where cards[id] == nil { cards[id] = makeCard(id) }
        order = ids
        setNeedsLayout()
    }

    private func makeCard(_ id: Int) -> (panel: StatsPanelView, content: CommentCardContent) {
        let content = CommentCardContent(commentID: id, grows: true)
        let panel = StatsPanelView(content: content, flush: true)
        panel.onSelect = { [weak self] in self?.onSelect?(id) }
        panel.onContextMenu = { [weak self] point in self?.onMenu?(id, point) }
        addSubview(panel)
        return (panel, content)
    }

    /// The comments whose cards reach into the stretch from `top` to `bottom` of the list.
    func ids(from top: Float, to bottom: Float) -> [Int] {
        order.filter { id in
            guard let frame = cards[id]?.panel.frame, frame.height > 0 else { return false }
            return frame.maxY > top && frame.minY < bottom
        }
    }

    private var spacing: Float { Theme.current.metrics.tv(20) }

    private func height(of id: Int, width: Float) -> Float {
        cards[id]?.content.sizeThatFits(Size(width: width, height: 0)).height ?? 0
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let width = size.width - pageSideMargin * 2
        return Size(width: size.width, height: order.reduce(Float(0)) { $0 + height(of: $1, width: width) + spacing })
    }

    override func layoutSubviews() {
        let width = frame.width - pageSideMargin * 2
        var y: Float = 0
        for id in order {
            let height = height(of: id, width: width)
            cards[id]?.panel.frame = Rect(x: pageSideMargin, y: y, width: width, height: height)
            y += height + spacing
        }
        onLayout?()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = dimming.advance(dt)
        alpha = dimming.value
        return moving
    }
}

/// What stands where the comments would, or after the last of them: rows on their way, an invitation, an error, a spinner, or a
/// button that asks again.
@MainActor
private final class AfterwordNotice: View {
    enum State {
        case skeleton
        case message(StateView.State)
        case retry(@MainActor () -> Void)
    }

    private(set) var isShowing = false
    private let skeleton = SkeletonRowsView()
    private let message = StateView()
    private let again = ButtonView(style: .glass, title: String(localized: "Retry"))

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        [skeleton, message, again].forEach(addSubview)
        [skeleton, message, again].forEach { $0.isHidden = true }
    }

    override var preferredFocusView: View? { [message, again].first { !$0.isHidden } }

    func show(_ state: State?) {
        isShowing = state != nil
        let wasLoading = !skeleton.isHidden
        [message, again].forEach { $0.isHidden = true }
        if case .skeleton = state {
            if !wasLoading { skeleton.show() }
        } else {
            skeleton.isHidden = true
        }
        switch state {
        case .message(let shown):
            message.show(shown)
            message.isHidden = false
        case .retry(let run):
            again.onPress = run
            again.isHidden = false
        case .skeleton, nil:
            break
        }
        setNeedsLayout()
    }

    private var padding: Float { Theme.current.metrics.tv(48) }

    override func sizeThatFits(_ size: Size) -> Size {
        let height: Float
        if !message.isHidden {
            height = message.sizeThatFits(size).height + padding * 2
        } else if !again.isHidden {
            height = Theme.current.metrics.primaryControlHeight + padding * 2
        } else {
            height = Theme.current.metrics.tv(720)
        }
        return Size(width: size.width, height: height)
    }

    override func layoutSubviews() {
        let inner = Rect(x: pageSideMargin, y: 0, width: frame.width - pageSideMargin * 2, height: frame.height)
        skeleton.frame = inner
        message.frame = bounds
        let size = again.sizeThatFits(inner.size)
        again.frame = Rect(x: ((frame.width - size.width) / 2).rounded(), y: padding, width: size.width, height: size.height)
    }
}
