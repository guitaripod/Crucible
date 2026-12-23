import CrucibleCore
import CrucibleDesign
import CrucibleIntelligence
import MidgarCore
import UIKit

/// What stands around the picture while the viewer rates and reads on Apple TV: the stars, Trakt's votes and the next episode
/// under it, and the comments in a column beside it. Threads, members and the composer open from it as they do from a title's page.
@MainActor
final class TVAfterwordPanelViewController: UIViewController, UICollectionViewDelegate {
    enum Metrics {
        /// Where the picture stands, which this screen leaves free.
        static let picture = CGRect(x: 80, y: 60, width: 1020, height: 574)
        static let columnX: CGFloat = 1160
        static let columnWidth: CGFloat = 680
        /// Room around the cards for the focus to lift them into.
        static let lift: CGFloat = 40
    }

    private enum Item: Hashable, Sendable {
        case comment(Int)
        case unlock
        case skeleton(Int)
        case notice
        case more
    }

    var onViewerActed: (() -> Void)?
    var onPlayNext: ((UpNextOffer) -> Void)?

    private let afterword: Afterword
    private let heading = UILabel()
    private let question = UILabel()
    private let stars = TVStarRow(starSide: 72, gap: 12)
    private let verdict = UILabel()
    private let score = TVAfterwordScoreView()
    private let upNext = TVAfterwordUpNextView()
    private let controls = UIStackView()
    private var offer: UpNextOffer?
    private var scopeButtons: [Afterword.Scope: UIButton] = [:]
    private var focusedComment: Int?
    private var returnsToStars = false
    private var dataSource: UICollectionViewDiffableDataSource<Int, Item>!
    private lazy var clearButton = iconButton("star.slash", label: UserRatingCopy.clear, id: "clear") { [weak self] in self?.rate(nil) }
    private lazy var writeButton = iconButton("square.and.pencil", label: TraktCommunityCopy.writeReview, id: "write") { [weak self] in self?.write() }
    private lazy var optionsButton = iconButton("ellipsis", label: String(localized: "Options"), id: "options")
    private lazy var sortButton: UIButton = {
        let button = UIButton(type: .system)
        button.accessibilityIdentifier = "afterword.sort"
        return button
    }()

    private lazy var collectionView = TVCollectionView(frame: .zero, collectionViewLayout: UICollectionViewCompositionalLayout { _, _ in
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(320))
        let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = NSDirectionalEdgeInsets(top: Theme.Space.s, leading: Metrics.lift, bottom: TVMetrics.topInset, trailing: Metrics.lift)
        return section
    })

    private var page: Afterword.Page { afterword.page }

    init(afterword: Afterword) {
        self.afterword = afterword
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
        view.accessibilityIdentifier = "afterword.panel"
        configureRating()
        configureColumn()
        configureDataSource()
        install()
        refresh()
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if returnsToStars { return [stars] }
        if let focusedComment, let cell = cell(of: .comment(focusedComment)) { return [cell] }
        if page.rating != nil, let first = page.feed?.shown.first, let cell = cell(of: .comment(first.id)) { return [cell] }
        return [stars]
    }

    private func cell(of item: Item) -> UICollectionViewCell? {
        dataSource.indexPath(for: item).flatMap(collectionView.cellForItem)
    }

    // MARK: - Building

    private func configureRating() {
        heading.font = TVFont.cardSubtitle
        heading.textColor = Theme.Color.labelSecondary
        heading.text = [afterword.heading, afterword.subheading].compactMap { $0 }.joined(separator: " · ")
        question.font = Theme.Font.title3
        question.textColor = Theme.Color.label
        question.adjustsFontSizeToFitWidth = true
        question.minimumScaleFactor = 0.7
        question.accessibilityTraits = .header
        verdict.font = TVFont.cardSubtitle
        verdict.textColor = Theme.Color.labelSecondary
        verdict.adjustsFontSizeToFitWidth = true
        verdict.minimumScaleFactor = 0.7
        verdict.accessibilityIdentifier = "afterword.verdict"
        stars.onPick = { [weak self] rating in self?.rate(rating) }
        stars.onPreview = { [weak self] rating in self?.describe(rating) }
        upNext.isHidden = offer == nil
        upNext.addAction(UIAction { [weak self] _ in
            guard let self, let offer else { return }
            onPlayNext?(offer)
        }, for: .primaryActionTriggered)
    }

    private func configureColumn() {
        optionsButton.menu = options()
        optionsButton.showsMenuAsPrimaryAction = true
        controls.axis = .vertical
        controls.alignment = .leading
        controls.spacing = Theme.Space.s
        if afterword.pages.count > 1 {
            let scopes = afterword.pages.map(\.scope).map { scope in
                let button = TVButton.make(.chip(selected: scope == page.scope), title: AfterwordCopy.name(of: scope)) { [weak self] in self?.choose(scope) }
                button.accessibilityIdentifier = "afterword.scope.\(scope.rawValue)"
                scopeButtons[scope] = button
                return button
            }
            controls.addArrangedSubview(row(scopes + [optionsButton]))
            controls.addArrangedSubview(row([sortButton, writeButton]))
        } else {
            controls.addArrangedSubview(row([sortButton, writeButton, optionsButton]))
        }
        collectionView.delegate = self
        collectionView.clipsToBounds = true
        collectionView.accessibilityIdentifier = "afterword.comments"
    }

    private func row(_ views: [UIView]) -> UIStackView {
        let row = UIStackView(arrangedSubviews: views)
        row.spacing = Theme.Space.xs
        return row
    }

    private func iconButton(_ symbol: String, label: String, id: String, action: (@MainActor () -> Void)? = nil) -> UIButton {
        let button = TVButton.make(.glass, title: nil, symbol: symbol, action: action)
        button.accessibilityLabel = label
        button.accessibilityIdentifier = "afterword.\(id)"
        return button
    }

    /// The rating keeps to the picture's width and the comments to the column's, both down to the bottom of the screen.
    private func install() {
        let starRow = row([stars, clearButton])
        starRow.alignment = .center
        starRow.setCustomSpacing(Theme.Space.s, after: stars)
        for part in [heading, question, starRow, verdict, score, upNext, controls, collectionView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
        }
        let picture = Metrics.picture
        NSLayoutConstraint.activate([
            heading.topAnchor.constraint(equalTo: view.topAnchor, constant: picture.maxY + 34),
            heading.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: picture.minX),
            heading.trailingAnchor.constraint(lessThanOrEqualTo: view.leadingAnchor, constant: picture.maxX),
            question.topAnchor.constraint(equalTo: heading.bottomAnchor, constant: 4),
            question.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            question.trailingAnchor.constraint(lessThanOrEqualTo: score.leadingAnchor, constant: -Theme.Space.m),
            starRow.topAnchor.constraint(equalTo: question.bottomAnchor, constant: 10),
            starRow.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            verdict.topAnchor.constraint(equalTo: starRow.bottomAnchor),
            verdict.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            verdict.trailingAnchor.constraint(lessThanOrEqualTo: score.leadingAnchor, constant: -Theme.Space.s),
            score.bottomAnchor.constraint(equalTo: verdict.bottomAnchor),
            score.trailingAnchor.constraint(equalTo: view.leadingAnchor, constant: picture.maxX),
            upNext.leadingAnchor.constraint(equalTo: heading.leadingAnchor),
            upNext.widthAnchor.constraint(equalToConstant: picture.width),
            upNext.bottomAnchor.constraint(equalTo: view.bottomAnchor, constant: -48),
            controls.topAnchor.constraint(equalTo: view.topAnchor, constant: picture.minY),
            controls.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: Metrics.columnX),
            collectionView.topAnchor.constraint(equalTo: controls.bottomAnchor, constant: Theme.Space.xs),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: controls.leadingAnchor, constant: -Metrics.lift),
            collectionView.widthAnchor.constraint(equalToConstant: Metrics.columnWidth + Metrics.lift * 2),
        ])
    }

    // MARK: - What it shows

    func afterwordChanged(_ change: Afterword.Change) {
        guard isViewLoaded else { return }
        switch change {
        case .page:
            refresh()
        case .rating:
            showRating()
        case .covers:
            showRating()
            optionsButton.menu = options()
        case .ratingRefused:
            presentAlert(title: AfterwordCopy.couldNotSave)
        case .comments(.list):
            apply()
        case .comments(.comments(let ids)):
            ids.forEach(redraw)
        case .comments(.posted(let id)):
            focusedComment = id
            apply()
        }
    }

    private func refresh() {
        for (scope, button) in scopeButtons { TVButton.setChipSelected(scope == page.scope, on: button) }
        question.text = page.question
        optionsButton.menu = options()
        showRating()
        apply()
    }

    private func showRating() {
        stars.show(page.rating)
        clearButton.isHidden = page.rating == nil
        score.show(page.covered, mine: page.rating)
        describe(nil)
    }

    /// Under the stars: the step the focus is on, else how the viewer's rating compares, else how rating works.
    private func describe(_ preview: UserRating?) {
        if let preview, preview != page.rating {
            verdict.text = UserRatingCopy.detail(for: preview)
        } else if let rating = page.rating {
            verdict.text = [UserRatingCopy.detail(for: rating), page.standing].compactMap { $0 }.joined(separator: " · ")
        } else {
            verdict.text = UserRatingCopy.tvHint
        }
    }

    /// Offers the next episode under the rating. It waits: the viewer is reading.
    func show(upNext offer: UpNextOffer, preview: UIImage?) {
        let isNew = self.offer == nil
        self.offer = offer
        upNext.show(offer, preview: preview)
        guard isViewLoaded, isNew else { return }
        upNext.isHidden = false
        guard view.window != nil else { return }
        TVMotion.stagger([upNext])
    }

    // MARK: - Comments

    private func items() -> [Item] {
        switch page.community {
        case .closed: return afterword.invite == nil ? [] : [.notice]
        case .unknown: return [.notice]
        case .failed where page.feed?.comments.isEmpty != false: return [.notice]
        case .loading, .failed, .ready: break
        }
        guard let feed = page.feed else { return [.skeleton(0), .skeleton(1), .skeleton(2)] }
        guard !feed.shown.isEmpty else { return feed.state == .loading ? [.skeleton(0), .skeleton(1), .skeleton(2)] : [.notice] }
        var items = feed.shown.map { Item.comment($0.id) }
        if page.hasLockedComments {
            items.append(.unlock)
        } else if feed.hasMore, TraktCommunity.shared.isUnlocked {
            items.append(feed.isStuck ? .more : .skeleton(0))
        }
        return items
    }

    private func apply() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Item>()
        snapshot.appendSections([0])
        snapshot.appendItems(items())
        dataSource.applyReconfiguringExisting(snapshot, animated: view.window != nil)
        showControls()
        let reorders = page.feed?.state == .loading && page.feed?.comments.isEmpty == false
        TVMotion.animate { self.collectionView.alpha = reorders ? 0.45 : 1 }
    }

    /// Sorting and writing need a title Trakt knows, and sorting needs all of its comments. Without the order beside it, the way
    /// to write says what it is.
    private func showControls() {
        let feed = page.feed
        let sorts = TraktCommunity.shared.isUnlocked
        writeButton.isHidden = feed == nil
        writeButton.configuration = TVButton.configuration(.glass, title: sorts ? nil : TraktCommunityCopy.writeReview, symbol: "square.and.pencil")
        sortButton.isHidden = feed == nil || !sorts
        guard let feed else { return }
        TVButton.configure(menu: sortMenu(feed.sort), title: feed.sort.title, on: sortButton)
    }

    private func sortMenu(_ current: TraktCommentSort) -> UIMenu {
        UIMenu(title: TraktCommunityCopy.sort, options: .singleSelection, children: TraktCommentSort.allCases.map { option in
            UIAction(title: option.title, image: UIImage(systemName: option.symbol), state: option == current ? .on : .off) { [weak self] _ in
                self?.onViewerActed?()
                self?.focusedComment = nil
                self?.afterword.setSort(option)
            }
        })
    }

    /// What is blurred about the title shown for now, and what the viewer sets once and keeps: whether the credits uncover
    /// spoilers, and what happens when they start.
    private func options() -> UIMenu {
        let spoilers = UIAction(title: AfterwordCopy.spoilers, image: UIImage(systemName: "eye"), state: afterword.showsSpoilers ? .on : .off) { [weak self] _ in
            self?.afterword.showsSpoilers.toggle()
            self?.optionsButton.menu = self?.options()
        }
        let atCredits = UIMenu(title: AfterwordCopy.atCredits, options: [.displayInline, .singleSelection], children: CreditsAfterword.allCases.map { choice in
            UIAction(title: choice.title, state: Preferences.creditsAfterword == choice ? .on : .off) { [weak self] _ in
                Preferences.creditsAfterword = choice
                self?.optionsButton.menu = self?.options()
            }
        })
        return UIMenu(children: [UIMenu(options: .displayInline, children: CoverMenu.momentActions(for: page.coverSubject)), spoilers, atCredits])
    }

    private func configureDataSource() {
        let registration = UICollectionView.CellRegistration<TVHostCell, Item> { [weak self] cell, _, item in self?.configure(cell, item: item) }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: item)
        }
    }

    /// Updates the view a cell already hosts where it can, so a comment that changes under the focus keeps it.
    private func configure(_ cell: TVHostCell, item: Item) {
        switch item {
        case .comment(let id):
            if (cell.hosted as? TVCommentCardView)?.commentID != id { cell.host(card(id)) }
            redraw(id, in: cell)
        case .unlock:
            let kind = TVCommunityActionCard.Kind.unlock(page.commentCount)
            if let card = cell.hosted as? TVCommunityActionCard { return card.apply(kind) }
            let card = TVCommunityActionCard(kind)
            card.heightAnchor.constraint(equalToConstant: 300).isActive = true
            card.addAction(UIAction { _ in ProAccess.shared.requestUnlock(.traktCommunity) }, for: .primaryActionTriggered)
            cell.host(card)
        case .skeleton:
            if !(cell.hosted is TVAfterwordSkeletonView) { cell.host(TVAfterwordSkeletonView(height: 260)) }
        case .notice:
            guard let content = notice() else { return }
            if (cell.hosted as? TVAfterwordNoticeView)?.shows(content) != true {
                cell.host(TVAfterwordNoticeView(content) { [weak self] in self?.answerNotice() })
            }
        case .more:
            let button = TVButton.make(.glass, title: String(localized: "Retry"), symbol: "arrow.clockwise") { [weak self] in self?.page.feed?.loadMore() }
            cell.host(button)
        }
    }

    private func card(_ id: Int) -> TVCommentCardView {
        let card = TVCommentCardView(commentID: id, grows: true)
        card.addAction(UIAction { [weak self] _ in self?.select(id) }, for: .primaryActionTriggered)
        card.contextMenuProvider = { [weak self] in
            guard let self, let comment = page.feed?.comment(id) else { return nil }
            onViewerActed?()
            return TVCommunityScreens.menu(for: comment, from: self)
        }
        return card
    }

    private func redraw(_ id: Int, in cell: TVHostCell) {
        guard let feed = page.feed, let comment = feed.comment(id), let card = cell.hosted as? TVCommentCardView else { return }
        let community = TraktCommunity.shared
        card.apply(
            comment: comment, isRevealed: feed.isOpen(comment), areCommentsCovered: feed.areCommentsCovered, isLiked: community.isLiked(id), summary: community.cachedSummary(id),
            mine: community.reactions(of: id), isMine: community.isMine(comment)
        )
        feed.loadReactions(to: id)
    }

    /// Draws one comment again, and lets its card take the height its text needs by now.
    private func redraw(_ id: Int) {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.comment(id)) != nil else { return }
        snapshot.reconfigureItems([.comment(id)])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func notice() -> TVAfterwordNoticeView.Content? {
        switch page.community {
        case .closed:
            guard let invite = afterword.invite else { return nil }
            return .init(symbol: nil, title: invite.title, message: invite.message, button: invite.action, id: "connect")
        case .unknown:
            return .init(symbol: "questionmark.bubble", title: AfterwordCopy.unknownTitle, message: AfterwordCopy.unknownMessage, button: nil, id: "unknown")
        case .loading, .failed, .ready:
            guard page.community != .failed, page.feed?.state == .ready else {
                return .init(symbol: "exclamationmark.triangle", title: TraktCommunityCopy.loadFailed, message: failure, button: String(localized: "Retry"), id: "retry")
            }
            return .init(
                symbol: "bubble.left.and.text.bubble.right", title: TraktCommunityCopy.emptyTitle, message: TraktCommunityCopy.emptyMessage,
                button: TraktCommunityCopy.writeReview, id: "first"
            )
        }
    }

    private var failure: String {
        guard case .failed(let reason) = page.feed?.state else { return "" }
        return reason
    }

    // MARK: - What the viewer does

    /// Clearing takes its own button away, so the focus goes to the stars first instead of wherever is nearest.
    private func rate(_ rating: UserRating?) {
        onViewerActed?()
        if rating == nil {
            returnsToStars = true
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
            returnsToStars = false
        }
        afterword.rate(rating)
    }

    private func choose(_ scope: Afterword.Scope) {
        onViewerActed?()
        focusedComment = nil
        afterword.show(scope)
        collectionView.setContentOffset(.zero, animated: false)
    }

    /// Opens a comment's spoilers first, then its thread.
    private func select(_ id: Int) {
        guard let feed = page.feed, let comment = feed.comment(id) else { return }
        onViewerActed?()
        if feed.isHiding(comment) { return feed.open(id) }
        TVCommunityScreens.openThread(comment, subject: feed.subject, titleName: page.name, isFree: feed.shown.contains { $0.id == id }, from: self)
    }

    private func write() {
        guard let subject = page.feed?.subject else { return }
        onViewerActed?()
        TVCommunityScreens.compose(.new(subject, titleName: page.name), from: self)
    }

    private func answerNotice() {
        onViewerActed?()
        switch page.community {
        case .closed: TVNavigation.push(TVTraktSettingsViewController(), from: self)
        case .ready where page.feed?.state == .ready: write()
        case .ready: page.feed?.reload()
        case .loading, .failed, .unknown: afterword.retry()
        }
    }

    // MARK: - Focus

    func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext, with coordinator: UIFocusAnimationCoordinator) {
        guard let next = context.nextFocusedIndexPath, case .comment(let id) = dataSource.itemIdentifier(for: next) else {
            if context.nextFocusedView != nil { focusedComment = nil }
            return
        }
        focusedComment = id
        onViewerActed?()
    }

    func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard indexPath.item >= collectionView.numberOfItems(inSection: 0) - 4, page.feed?.isStuck == false, TraktCommunity.shared.isUnlocked else { return }
        page.feed?.loadMore()
    }
}
