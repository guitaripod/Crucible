import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The shared body of the movie, episode and show pages (`TVDetailViewController`): the backdrop, the hero over it, the
/// synopsis with More, the action row and the sections below. It loads every time it appears, so a page shows the new
/// progress after playback; a refresh while the page is on screen updates it in place.
@MainActor
class DetailScreen: ScreenView {
    let api: APIClient
    let backdrop = BackdropView()
    let hero = HeroInfoView()
    let page = PageView()
    let heroRoom = SpacerView(height: 0)
    let synopsis = SynopsisView(text: "")
    let actions = DetailActionRow()
    let information = InformationView()
    let state = StateView()
    private let skeleton = DetailSkeletonView()
    private(set) var hasContent = false
    /// The title's Trakt community, after Cast & Crew.
    lazy var community = CommunitySection(api: api, host: self)
    private var loadTask: Task<Void, Never>?
    private var synopsisTitle = ""
    /// The page's sections under its actions, and the board slot each one stands in when the page has columns.
    private var bodySections: [View] = []
    private var bodySlots: [DetailBoard.Slot]?
    private var hasSynopsis = false
    private var bodyHidden = false
    /// The header and the columns of the board, over the backdrop, in place of the page while the window has room for them.
    private let boardView = BoardView()
    private var columns: [DetailBoard.Column: PageView] = [:]
    /// How each shelf the board made wrap was laid out before, put back when the page goes back to one column.
    private var shelvesBeforeBoard: [ObjectIdentifier: (shelf: ShelfView, wraps: Bool, lines: Int?)] = [:]
    /// The rows of panels the board made wrap, which scroll sideways again on one column.
    private var panelsOnBoard: [ObjectIdentifier: PanelShelfView] = [:]

    private var coverWatch: CoverWatch?

    /// The title as the viewer's covers know it, once the page knows the title.
    var coverSubject: CoverSubject? { nil }
    /// What the title's synopsis is, for the covers: an episode has rules of its own.
    var synopsisTopic: CoverTopic { .synopses }

    /// What the viewer has blurred changed: the page draws itself again.
    func coversDidChange() {}

    /// What the page is on a wide window's board (`DetailBoard`); nil keeps it one column at every size.
    var boardPage: DetailBoard.Page? { nil }
    /// How many seasons a show lists, which decides whether they take a column of their own.
    var boardSeasonCount: Int { 0 }
    /// The columns the page stands in now; nil while it is one column.
    fileprivate(set) var board: DetailBoard?

    /// The window crossed into or out of the board, or between its shapes: the sections move to their new places. A page
    /// whose sections differ by shape (a show's seasons are a column or a chip) builds them again instead.
    func boardDidChange() {
        arrange()
    }

    /// The page for a title from a card: shows open the show page, everything else the movie or episode page.
    static func make(api: APIClient, item: PlexMetadata) -> DetailScreen {
        make(api: api, route: .related(item), placeholder: item)
    }

    static func make(api: APIClient, route: DetailRoute, placeholder: PlexMetadata? = nil) -> DetailScreen {
        let screen: DetailScreen = switch route {
        case .show(let ratingKey, let season):
            ShowDetailScreen(api: api, ratingKey: ratingKey, initialSeasonKey: season, placeholder: placeholder)
        case .item(let ratingKey, _, let showKey, let seasonKey):
            MediaDetailScreen(api: api, ratingKey: ratingKey, showRatingKey: showKey, seasonRatingKey: seasonKey, placeholder: placeholder)
        }
        screen.route = route
        return screen
    }

    /// The title this page shows, which a relaunch reopens (`WindowRestoration`).
    private(set) var route: DetailRoute?

    init(api: APIClient, placeholder: PlexMetadata?) {
        self.api = api
        super.init()
        [backdrop, hero, page, boardView, state, skeleton].forEach(addSubview)
        boardView.isHidden = true
        skeleton.isHidden = true
        page.onScroll = { [weak self] offset in
            guard let self else { return }
            self.hero.translation = Point(x: 0, y: -offset)
            self.backdrop.dimming = min(max(offset / max(self.heroRoom.height * 0.8, 1), 0), 1)
            self.rootView?.contentScrolled(offset: offset)
        }
        synopsis.onMore = { [weak self] in self?.presentSynopsis() }
        synopsis.revealTitle = CoverCopy.openSynopsis
        synopsis.coveredName = CoverCopy.spokenSynopsis
        synopsis.onReveal = { [weak self] in self?.reveal(.synopsis) }
        hero.onReveal = { [weak self] in self?.reveal($0) }
        coverWatch = CoverWatch { [weak self] in self?.coversDidChange() }
        community.onConnected = { [weak self] in self?.reload() }
        state.isHidden = true
        if let placeholder {
            hero.configure(HeroInfo(title: placeholder.title), animated: false)
            let art = placeholder.art ?? placeholder.grandparentArt
            backdrop.show(art.map { .path($0, .backdrop) }, immediate: true)
            page.setSections([heroRoom, actions])
        } else {
            showLoading()
        }
    }

    /// Shows the scores or the synopsis the viewer clicked, until the app closes.
    private func reveal(_ cover: HeroInfoView.Cover) {
        guard let coverSubject else { return }
        CoverBook.shared.open(cover == .ratings ? .scores : synopsisTopic, of: coverSubject)
    }

    override var preferredFocusView: View? { !skeleton.isHidden ? skeleton : state.isHidden ? actions : state }
    override var remembersFocus: Bool { true }

    /// What the viewer watched here since the page was last seen, which it draws before the server has said so.
    private(set) lazy var playback = PlaybackFollower(show: { [weak self] in
        self?.listedShow
    }, isOnScreen: { [weak self] in
        self?.isShowing ?? false
    }, catchUp: { [weak self] news in
        self?.catchUp(with: news)
    }, confirmed: { [weak self] in
        self?.reload()
    })

    /// The show whose episodes the page follows the viewer through.
    var listedShow: String? { nil }

    /// Draws what was watched since the page was last seen, and puts the focus where the viewer left off.
    func catchUp(with news: PlaybackBookmark.News) {}

    /// The page is the one in front, with no player over it.
    var isShowing: Bool {
        window != nil && navigation?.top === self && rootView?.isCovered == false
    }

    override func screenDidAppear() {
        let asksServer = playback.settle()
        guard navigation?.top === self else { return }
        if asksServer || !hasContent { reload() }
        community.start()
    }

    override func screenWillDisappear() {
        loadTask?.cancel()
        community.stop()
    }

    /// Loads the title; subclasses fetch and then call `present`.
    func fetch() async {}

    /// The Play/Pause key anywhere on the page a focused card did not take: subclasses play the page's title.
    func playFromKey() {}

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == .mediaPlay || event.key == .mediaPause, hasContent else { return super.keyPressed(event) }
        playFromKey()
        return true
    }

    func reload() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in await self?.fetch() }
    }

    /// Puts the loaded page on screen: hero, a backdrop from anywhere (Plex's server or the web), synopsis, actions, then
    /// `sections`; a nil backdrop leaves the canvas. `slots` names the board slot of each section, for a page that stands
    /// in columns on a wide window; without them the page is one column at every size.
    func present(hero info: HeroInfo, remoteArtwork: ArtworkSource?, synopsis text: CoverableText?, synopsisTitle: String,
                 actions list: [DetailAction], sections: [View], slots: [DetailBoard.Slot]? = nil) {
        hasContent = true
        let stateHadFocus = state.containsFocus
        hero.isHidden = false
        hero.configure(info, animated: true)
        if let remoteArtwork { backdrop.show(remoteArtwork, immediate: true) }
        self.synopsisTitle = synopsisTitle
        actions.setActions(list)
        hasSynopsis = text?.text.isEmpty == false
        if let text, hasSynopsis { synopsis.show(text.text, covered: text.isCovered) }
        bodySections = sections
        bodySlots = slots.flatMap { $0.count == sections.count ? $0 : nil }
        arrange()
        setBodyHidden(false)
        state.isHidden = true
        revealFromSkeleton()
        if stateHadFocus { window?.focus.focus(actions, animated: false) }
        setNeedsLayout()
    }

    /// Puts the loaded page on screen with the server's artwork behind it.
    func present(hero info: HeroInfo, artwork: DetailArtwork, synopsis text: CoverableText?, synopsisTitle: String, actions list: [DetailAction],
                 sections: [View], slots: [DetailBoard.Slot]? = nil) {
        present(hero: info, remoteArtwork: artwork.path.map { .path($0, artwork.isBackdrop ? .backdrop : .poster) },
                synopsis: text, synopsisTitle: synopsisTitle, actions: list, sections: sections, slots: slots)
    }

    /// The skeleton holds the screen while nothing of the title is known.
    func showLoading() {
        hasContent = false
        let hadFocus = containsFocus
        skeleton.show()
        if hadFocus { window?.focus.focus(skeleton, animated: false) }
        setBodyHidden(true)
        state.isHidden = true
    }

    /// The first page fades in under the skeleton, taking the focus it held to the actions.
    private func revealFromSkeleton() {
        guard !skeleton.isHidden else { return }
        if skeleton.containsFocus { window?.focus.focus(actions, animated: false) }
        skeleton.fadeOut()
    }

    /// A title that is gone or cannot be shown, with Go Back.
    func showUnavailable(_ message: String) {
        showState(.empty(title: String(localized: "Not Available"), message: message, symbol: "questionmark.circle",
                         action: StateView.Action(title: String(localized: "Go Back")) { [weak self] in _ = self?.navigation?.pop() }))
    }

    func showFailure(title: String, message: String) {
        showState(.error(title: title, message: message, retryTitle: String(localized: "Retry", comment: "Button that retries loading the screen"),
                         retry: { [weak self] in
                             self?.showLoading()
                             self?.reload()
                         }))
    }

    /// A state in place of the title, for a page that has nothing to lay out yet and a reason of its own to give: the focus
    /// goes to it, and the title's page waits behind it.
    func showState(_ content: StateView.State) {
        hasContent = false
        skeleton.isHidden = true
        setBodyHidden(true)
        hero.isHidden = true
        state.isHidden = false
        state.show(content)
        window?.focus.focus(state, animated: false)
    }

    /// Playback Settings for a show, a movie or an episode's show: how it skips, plays on and matches the screen its own
    /// way, and what the player remembered for it (`TitleRulesScreen`).
    func playbackSettingsAction(for item: PlexMetadata) -> DetailAction? {
        guard let owner = TitleRulesStore.owner(of: item) else { return nil }
        return DetailAction(id: "playbackSettings", title: TitleRulesCopy.pageTitle, symbol: "slider.horizontal.3", behaviour: .run { [weak self] in
            self?.rootView?.push(TitleRulesScreen(ratingKey: owner.ratingKey, name: owner.name, isShow: owner.isShow))
        })
    }

    /// The owner's Change Artwork button for `item`.
    func artworkAction(for item: PlexMetadata) -> DetailAction? {
        guard ArtworkPanel.offers(item) else { return nil }
        return DetailAction(id: ArtworkPanel.menuItem.id, title: ArtworkCopy.title, symbol: Symbol(ArtworkCopy.symbol), behaviour: .run { [weak self] in
            guard let self, let window = self.window else { return }
            ArtworkPanel.present(for: item, api: self.api, in: window) { [weak self] in self?.reload() }
        })
    }

    /// The owner's Manage button for `item`, last in the action row; deleting the title leaves its page.
    func manageAction(for item: PlexMetadata) -> DetailAction? {
        guard ManageTools.offers(item) else { return nil }
        let tools = ManageTools.itemMenu(for: item, api: api, host: self, leavesScreenWhenDeleted: true) { [weak self] in self?.reload() }
        return DetailAction(id: "manage", title: ManageCopy.menuTitle, symbol: "wrench.and.screwdriver",
                            behaviour: .menu(title: ManageCopy.menuTitle, items: tools.items, choose: tools.choose))
    }

    /// Marking a title as one the app cannot play here, which leaves it out of Home, search and the libraries on every
    /// device of the server, or putting it back (`IncompatibleTitles`).
    func incompatibleAction(for item: PlexMetadata) -> DetailAction {
        let marked = IncompatibleTitles.hides(item)
        return DetailAction(
            id: "incompatible",
            title: marked ? IncompatibleCopy.unmark : IncompatibleCopy.mark,
            symbol: marked ? "eye" : "eye.slash",
            behaviour: .run { [weak self] in self?.toggleIncompatible(item, marked: marked) }
        )
    }

    private func toggleIncompatible(_ item: PlexMetadata, marked: Bool) {
        Task { [weak self, api] in
            guard let self else { return }
            if marked, let mark = IncompatibleTitles.marks.first(where: { $0.ratingKey == item.id }) {
                do {
                    try await IncompatibleTitles.unmark(mark, api: api)
                } catch {
                    alert(IncompatibleCopy.unmark, message: ConnectionError.message(for: error))
                    return
                }
            } else {
                await IncompatibleTitles.markManually(item, api: api)
            }
            reload()
        }
    }

    func alert(_ title: String, message: String? = nil) {
        guard let window else { return }
        AlertView.notice(title: title, message: message, in: window)
    }

    /// Fetches Trakt's scores for the hero's meta line alongside the page, when Trakt is connected and `cached` is empty, and
    /// hands them to `arrived` once there are some.
    func fetchScores(ratingKey: String, cached: [TraktScore], arrived: @escaping @MainActor ([TraktScore]) -> Void) {
        guard TraktAccount.shared.isConnected, cached.isEmpty else { return }
        let api = api
        Task {
            let scores = await TraktScores.shared.scores(ratingKey: ratingKey, api: api)
            guard !scores.isEmpty else { return }
            arrived(scores)
        }
    }

    /// The Check In action (Cancel Check-In while checked in to this title) for a movie or episode, while Trakt is connected
    /// and allowed to send changes (`TVMediaDetailViewController`).
    func checkInAction(for item: PlexMetadata, done: @escaping @MainActor () -> Void) -> DetailAction? {
        guard TraktAccount.shared.isConnected, TraktAccount.shared.choices.sendsChanges else { return nil }
        let checkedIn = TraktCheckin.isCheckedIn(to: item.id)
        return DetailAction(id: "checkIn", title: checkedIn ? TraktCopy.cancelCheckIn : TraktCopy.checkIn,
                            symbol: checkedIn ? "mappin.slash" : "mappin.and.ellipse",
                            behaviour: .run { [weak self] in self?.checkIn(ratingKey: item.id, durationSecs: item.durationSecs, done: done) })
    }

    /// Checks in to `ratingKey` on Trakt, or cancels the check-in already on it, offering to replace a check-in to something
    /// else still running (`TVDetailNavigation.checkIn`).
    private func checkIn(ratingKey: String, durationSecs: Double?, replacing: Bool = false, done: @escaping @MainActor () -> Void) {
        let api = api
        Task { [weak self] in
            do {
                if TraktCheckin.isCheckedIn(to: ratingKey), !replacing {
                    try await TraktCheckin.cancel()
                    self?.alert(TraktCopy.checkInCancelled)
                    done()
                    return
                }
                if replacing { try await TraktCheckin.cancel() }
                switch try await TraktCheckin.checkIn(ratingKey: ratingKey, durationSecs: durationSecs, api: api) {
                case .checkedIn:
                    self?.alert(TraktCopy.checkedIn)
                    done()
                case .notMatched:
                    self?.alert(TraktCopy.checkIn, message: TraktCopy.checkInNotMatched)
                case .alreadyWatching(let until):
                    self?.offerReplacingCheckIn(until: until) { [weak self] in
                        self?.checkIn(ratingKey: ratingKey, durationSecs: durationSecs, replacing: true, done: done)
                    }
                }
            } catch {
                MidgarLog.error("Trakt check-in failed ratingKey=\(ratingKey): \(error)", category: .trakt)
                self?.alert(TraktCopy.checkIn, message: ConnectionError.message(for: error))
            }
        }
    }

    /// Asks whether to replace the check-in to something else that runs until `until`.
    private func offerReplacingCheckIn(until: Date?, replace: @escaping () -> Void) {
        guard let window else { return }
        let time = until.map { $0.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Formatters.displayLocale)) }
        AlertView.confirm(title: TraktCopy.checkIn, message: TraktCopy.alreadyCheckedIn(until: time), confirm: TraktCopy.replaceCheckIn,
                          in: window, action: replace)
    }

    private func presentSynopsis() {
        guard let window else { return }
        AlertView(title: synopsisTitle, message: synopsis.text, actions: [AlertView.Action(String(localized: "Close"), role: .cancel)]).present(in: window)
    }

    func push(_ route: DetailRoute) {
        rootView?.push(DetailScreen.make(api: api, route: route))
    }

    /// A cast or crew card's right click or menu key: Copy Name.
    func presentPersonMenu(_ card: CardItem, at point: Point?) {
        guard let window, !card.title.isEmpty else { return }
        let frame = window.focusedView?.frameInWindow ?? frameInWindow
        let anchor = Rect(x: point.map { $0.x } ?? frame.minX, y: point.map { $0.y } ?? frame.maxY, width: 1, height: 1)
        let menu = MenuView(title: card.title, items: [.init(id: "copy", title: String(localized: "Copy Name"), symbol: "doc.on.doc")], anchor: anchor)
        menu.onSelect = { [weak window] _ in window?.copy(card.title) }
        menu.present(in: window)
    }

    /// The page sits over the hero, which shows through its top: a point on the hero's text there goes to the hero, so the
    /// title can be selected.
    override func hitTest(_ point: Point) -> View? {
        let hit = super.hitTest(point)
        guard hit === page, !hero.isHidden else { return hit }
        return hero.hitTest(hero.convert(point, from: self)) ?? hit
    }

    /// A cast or crew member's page (`TVScreens.person`), with the rest of `castmates` from the title named `fromTitle`.
    func openPerson(_ person: PlexRole, castmates: [PlexRole], fromTitle: String?) {
        rootView?.push(PersonScreen(api: api, seed: PersonSeed(role: person, castmates: castmates, fromTitle: fromTitle)))
    }

    /// The collection a title's tag names, found by name in its library (`TVScreens.openCollection`).
    func openCollection(named name: String, sectionId: String?) {
        guard let sectionId else { return }
        let api = api
        Task { [weak self] in
            do {
                guard let collection = try await CollectionsFeed.collection(named: name, inSection: sectionId, api: api) else {
                    self?.alert(name, message: String(localized: "This collection is no longer on the server."))
                    return
                }
                let grid = TitleGridScreen(api: api, title: collection.title, empty: .init(
                    symbol: "rectangle.stack", title: String(localized: "Empty Collection"), message: String(localized: "This collection has no titles.")
                )) { try await CollectionsFeed.items(inCollection: collection.id, api: api) }
                grid.sortable = .collection(collection.id)
                self?.rootView?.push(grid)
            } catch {
                self?.alert(String(localized: "Couldn’t Load"), message: ConnectionError.message(for: error))
            }
        }
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        backdrop.frame = bounds
        page.frame = bounds
        boardView.frame = bounds
        state.frame = bounds
        skeleton.frame = bounds
        let next = bodySlots == nil ? nil : boardFor(bounds.size)
        if next?.lanes.map(\.column) != board?.lanes.map(\.column) {
            boardDidChange()
        } else if next != board {
            board = next
        }
        if let board {
            layoutBoard(board)
            return
        }
        let heroHeight = Theme.current.density == .desk ? max(metrics.heroHeight, frame.height * 0.36) : max(metrics.heroHeight, frame.height * 0.5)
        heroRoom.height = heroHeight
        hero.frame = Rect(x: metrics.sideMargin, y: metrics.heroTopClearance, width: frame.width - metrics.sideMargin * 2,
                          height: heroHeight - metrics.heroTopClearance - metrics.heroBottomClearance)
        page.setNeedsLayout()
    }
}

extension DetailScreen {
    /// The space between two columns of the board.
    private var boardGutter: Float { Theme.current.metrics.tv(56) }

    /// The board a page of `size` stands in: only on a desk, where a mouse reaches every column, and only for a page that
    /// says what it is.
    func boardFor(_ size: Size) -> DetailBoard? {
        guard let page = boardPage, Theme.current.density == .desk else { return nil }
        let metrics = Theme.current.metrics
        return DetailBoard.layout(page, width: Double(size.width), height: Double(size.height), margin: Double(metrics.sideMargin),
                                  gutter: Double(boardGutter), seasons: boardSeasonCount)
    }

    /// Puts the sections where the board in force says: into its columns, the header's synopsis and actions above them, or
    /// all of it into the one page when there is no board.
    func arrange() {
        let focused = window?.focusedView.flatMap { $0.isDescendant(of: self) ? $0 : nil }
        defer { keepFocus(on: focused) }
        board = bodySlots == nil ? nil : boardFor(bounds.size)
        guard let board, let slots = bodySlots else {
            for column in columns.values {
                column.setSections([])
                column.isHidden = true
            }
            restoreShelves()
            actions.foldsToOneLine = false
            synopsis.leadingInset = nil
            synopsis.maxLines = 4
            var all: [View] = [heroRoom]
            if hasSynopsis { all.append(synopsis) }
            all.append(actions)
            all.append(contentsOf: bodySections)
            page.setSections(all)
            backdrop.dimming = 0
            setBodyHidden(bodyHidden)
            setNeedsLayout()
            return
        }
        page.setSections([])
        page.setOffset(0, animated: false)
        hero.translation = .zero
        for view in [synopsis, actions] where view.superview !== boardView { boardView.addSubview(view) }
        actions.foldsToOneLine = true
        synopsis.isHidden = !hasSynopsis
        var placed: [DetailBoard.Column: [View]] = [:]
        for (slot, view) in zip(slots, bodySections) { placed[board.column(for: slot), default: []].append(view) }
        for lane in board.lanes {
            let column = column(lane.column)
            column.isHidden = false
            column.setSections(placed[lane.column] ?? [])
        }
        for (key, column) in columns where board.lane(key) == nil {
            column.setSections([])
            column.isHidden = true
        }
        for view in bodySections { wrapForBoard(view) }
        backdrop.dimming = 0.55
        setBodyHidden(bodyHidden)
        setNeedsLayout()
    }

    /// The community's sections with `facts` (Information and the like) between its pulse and its comments, as the board's
    /// aside reads them: the facts stay on the aside's first screen however many comments follow.
    func communityAround(_ facts: [(DetailBoard.Slot, View)]) -> [(DetailBoard.Slot, View)] {
        var views = community.views
        let comments = views.count > 1 ? views.removeLast() : nil
        return views.map { (.community, $0) } + facts + (comments.map { [(.community, $0)] } ?? [])
    }

    /// Moving a section between the page and the board's columns takes it out of the window for a moment, which drops the
    /// focus it held: it goes back to the same view in its new place.
    private func keepFocus(on view: View?) {
        guard let view, let window, view.window === window, view.isDescendant(of: self), window.focusedView !== view else { return }
        window.focus.focus(view, animated: false)
    }

    private func column(_ key: DetailBoard.Column) -> PageView {
        if let column = columns[key] { return column }
        let column = PageView()
        column.sideMargin = boardGutter / 2
        boardView.addSubview(column)
        columns[key] = column
        return column
    }

    /// A shelf or a row of panels on the board wraps into lines instead of scrolling sideways in a column that is narrower
    /// than the window.
    private func wrapForBoard(_ view: View) {
        if let panels = view as? PanelShelfView {
            panels.wraps = true
            panelsOnBoard[ObjectIdentifier(panels)] = panels
            return
        }
        guard let shelf = view as? ShelfView, !shelf.wraps else { return }
        shelvesBeforeBoard[ObjectIdentifier(shelf)] = (shelf, shelf.wraps, shelf.collapsedLines)
        shelf.wraps = true
        shelf.collapsedLines = 2
    }

    private func restoreShelves() {
        for (shelf, wraps, lines) in shelvesBeforeBoard.values {
            shelf.wraps = wraps
            shelf.collapsedLines = lines
        }
        shelvesBeforeBoard.removeAll()
        for panels in panelsOnBoard.values { panels.wraps = false }
        panelsOnBoard.removeAll()
    }

    /// Hides or shows the title's body wherever it stands now: the page, or the board's header and columns.
    private func setBodyHidden(_ hidden: Bool) {
        bodyHidden = hidden
        page.isHidden = hidden || board != nil
        boardView.isHidden = hidden || board == nil
    }

    /// The board's header (hero, with the synopsis beside it when the window is wide enough for both, then the actions)
    /// and its columns under it, each scrolling on its own.
    private func layoutBoard(_ board: DetailBoard) {
        let metrics = Theme.current.metrics
        let margin = metrics.sideMargin
        let top = metrics.heroTopClearance
        let heroWidth = metrics.heroTextColumn
        let heroHeight = max(hero.fittingHeight(width: heroWidth), metrics.tv(120))
        let gap = metrics.tv(80)
        hero.translation = .zero
        var bottom = top + heroHeight
        if hasSynopsis, bounds.width - margin * 2 >= heroWidth * 2 + gap {
            synopsis.leadingInset = 0
            synopsis.maxLines = 5
            let x = margin + heroWidth + gap
            let width = bounds.width - x - margin
            let synopsisHeight = synopsis.sizeThatFits(Size(width: width, height: 0)).height
            let block = max(heroHeight, synopsisHeight - metrics.tv(28))
            hero.frame = Rect(x: margin, y: top, width: heroWidth, height: block)
            synopsis.frame = Rect(x: x, y: top + block - heroHeight, width: width, height: synopsisHeight)
            bottom = top + block
        } else {
            synopsis.leadingInset = nil
            synopsis.maxLines = 3
            hero.frame = Rect(x: margin, y: top, width: bounds.width - margin * 2, height: heroHeight)
            if hasSynopsis {
                let height = synopsis.sizeThatFits(Size(width: bounds.width, height: 0)).height
                synopsis.frame = Rect(x: 0, y: bottom + metrics.tv(20), width: bounds.width, height: height)
                bottom = synopsis.frame.maxY - metrics.tv(28)
            }
        }
        let actionsHeight = actions.sizeThatFits(Size(width: bounds.width, height: 0)).height
        actions.frame = Rect(x: 0, y: bottom + metrics.tv(36), width: bounds.width, height: actionsHeight)
        let columnsTop = actions.frame.maxY + metrics.tv(12)
        let inner = boardGutter / 2
        for lane in board.lanes {
            guard let column = columns[lane.column] else { continue }
            column.sideMargin = inner
            column.frame = Rect(x: Float(lane.x) - inner, y: columnsTop, width: Float(lane.width) + inner * 2, height: max(bounds.height - columnsTop, 0))
        }
    }
}

/// The board's own layer: the header's synopsis and actions and the columns, laid out by the screen.
@MainActor
private final class BoardView: View {}

/// Core's detail values in the design system's terms.
@MainActor
enum DetailMapping {
    static func hero(_ info: DetailHeroInfo, progress: Double?) -> HeroInfo {
        HeroInfo(eyebrow: info.eyebrow, title: info.title, metaParts: info.meta.leading, ratings: info.meta.ratings.map(rating),
                 badges: info.badges, progress: progress, titleStyle: .title1, spokenText: info.accessibilityText)
    }

    /// A score under its source's mark, as `RatingLine` draws it: Rotten Tomatoes' rotten splat below 60%, Letterboxd's
    /// dots in the appearance's colour.
    static func rating(_ rating: DetailRating) -> HeroRating {
        switch rating.mark {
        case .none: return HeroRating(mark: nil, text: rating.text, spoken: rating.spoken, isCovered: rating.isCovered)
        case .star: return HeroRating(mark: .star, text: rating.text, spoken: rating.spoken, isCovered: rating.isCovered)
        case .score(let score):
            let mark: HeroRating.Mark
            switch score.source {
            case .trakt: mark = .brand("trakt", isWordmark: false)
            case .imdb: mark = .brand("imdb", isWordmark: true)
            case .tmdb: mark = .brand("tmdb", isWordmark: true)
            case .rottenTomatoes: mark = .brand(score.value >= 60 ? "rottentomatoes-fresh" : "rottentomatoes-rotten", isWordmark: false)
            case .metascore: mark = .brand("metacritic", isWordmark: false)
            case .letterboxd: mark = .brand(Theme.current.palette.appearance == .dark ? "letterboxd-dark" : "letterboxd-light", isWordmark: false)
            case .myAnimeList: mark = .brand("myanimelist", isWordmark: true)
            }
            return HeroRating(mark: mark, text: rating.text, spoken: rating.spoken, isCovered: rating.isCovered)
        }
    }

    /// Cast cards as the board's people column lists them.
    static func personRows(_ cards: [CardItem]) -> [ArtworkRowItem] {
        cards.map { ArtworkRowItem(id: $0.id, title: $0.title, detail: $0.subtitle, artwork: $0.artwork, monogram: $0.monogram) }
    }

    static func person(_ role: PlexRole, index: Int) -> CardItem {
        let name = role.tag ?? ""
        var card = CardItem(id: "cast.\(index)", artwork: role.thumb.flatMap(URL.init(string:)).map { .url($0) }, title: name, subtitle: role.role,
                            placeholderSymbol: "person")
        let gradient = CastAvatar.gradient(for: name)
        card.monogram = CardItem.Monogram(initials: DetailFormat.initials(name), top: Color(hex: gradient.start), bottom: Color(hex: gradient.end))
        return card
    }

    /// One card per "More Like This" title, server or Trakt: a server title keeps its own card, progress and link; a Trakt
    /// title gets Discover's card with its score and where it stands, and the Plex page's link when the server holds it.
    static func related(_ titles: [RelatedTitle], availability: (DiscoveryItem) -> DiscoveryAvailability) -> [CardItem] {
        titles.map { title in
            switch title.source {
            case .server(let item):
                var card = TitleCards.card(item)
                card.id = title.cardID
                return card
            case .trakt(let item):
                let state = availability(item)
                var card = DiscoverCards.card(for: item, availability: state)
                card.id = title.cardID
                if let ratingKey = state.ratingKey {
                    card.link = DeepLink.item(ratingKey: ratingKey, mediaType: item.kind.plexType).url
                }
                return card
            }
        }
    }

    static func facts(_ facts: [DetailFact], genres: [String]) -> [(key: String, value: String)] {
        var all = facts.map { (key: $0.key, value: $0.value) }
        if !genres.isEmpty { all.insert((key: String(localized: "Genres"), value: genres.joined(separator: ", ")), at: 0) }
        return all
    }
}

extension DetailScreen: Reloadable {}
