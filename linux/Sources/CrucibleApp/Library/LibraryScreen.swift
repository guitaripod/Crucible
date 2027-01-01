import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// A movie or show library (`TVLibraryViewController`): its title and count; the watch filter chips with the Genre, Sort and
/// Filters menus, Select, the owner's Manage menu and Clean Up, and the Collections and Folders buttons; a Recently Watched
/// shelf; and the poster grid, paged from the server as focus or scrolling nears the end of what is loaded, with an A-Z rail
/// on the trailing edge. Picking titles to act on together is `GridSelection`; everything else that is not drawing lives in
/// `LibraryGridModel`.
@MainActor
final class LibraryScreen: ScreenView {
    /// How long the grid waits for Recently Watched before it is shown without the shelf.
    private static let revealDeadline = Duration.milliseconds(1500)

    private enum Control {
        static let genre = "genre"
        static let sort = "sort"
        static let filters = "filters"
        static let collections = "collections"
        static let folders = "folders"
        static let manage = "manage"
        static let select = "select"
        static let cleanUp = "cleanUp"
    }

    private let api: APIClient
    private let directory: PlexDirectory
    private let kind: LibraryGridKind
    private let model: LibraryGridModel
    private let page = PageView()
    private let heading: ScreenTitleView
    private let controls = ChipRowView()
    private let recents = ShelfView(header: SectionHeader(title: String(localized: "Recently Watched"), hasSeeAll: true), style: .poster)
    private let grid = CardGridView()
    private let rail = AlphabetRailView()
    private let state = StateView()
    private var hasRevealedContent = false
    private var hasPassedRevealDeadline = false
    private var shelfInserted = false
    private var shownState: String?
    private var revealTask: Task<Void, Never>?
    private lazy var actions = LibraryActions(api: api, kind: kind, host: self) { [weak self] item, watched in
        self?.model.setWatched(ratingKey: item.id, watched: watched)
    }
    private lazy var selection = GridSelection(api: api, host: self)
    /// What Library Research made of each file, by rating key, once the paired Crucible Server said; empty for a library it
    /// does not research.
    private var research: [String: ResearchState] = [:]
    private var researchTask: Task<Void, Never>?
    private lazy var artworkShape = ArtworkShapeTracker { [weak self] limit in
        self?.artworkSamples(limit) ?? []
    } isScrolled: { [weak self] in
        (self?.page.offset ?? 0) > 1
    } onChange: { [weak self] in
        self?.applyArtworkShape()
    }

    private var coverWatch: CoverWatch?
    /// The buttons' ids in the order they stand in until the viewer gives them another.
    private var defaultControls: [String] = []
    private var orderObserver: UUID?

    init(api: APIClient, directory: PlexDirectory) {
        self.api = api
        self.directory = directory
        kind = LibraryGridKind(sectionType: directory.type) ?? .movie
        model = LibraryGridModel(api: api, sectionId: directory.key ?? "", kind: kind, offersContinueBanner: false,
                                 store: DefaultsLibraryOptionsStore())
        heading = ScreenTitleView(title: directory.title ?? "")
        super.init()
        [page, rail, state].forEach(addSubview)
        page.setSections([heading, controls, grid])
        page.onScroll = { [weak self] offset in
            self?.rootView?.contentScrolled(offset: offset)
            self?.loadMoreIfNeeded()
        }
        coverWatch = CoverWatch { [weak self] in
            guard let self, self.hasRevealedContent else { return }
            self.applyContent()
        }
        state.isHidden = true
        rail.isHidden = true
        rail.onSelect = { [weak self] letter in self?.jump(to: letter) }
        controls.onSelect = { [weak self] chip in self?.controlSelected(chip.id) }
        installArranging()
        installGrid()
        installRecents()
        installSelection()
        model.onUpdate = { [weak self] update in self?.updated(update) }
        updateControls()
        model.loadGenres()
    }

    isolated deinit {
        orderObserver.map(ControlOrder.removeObserver)
    }

    override var preferredFocusView: View? {
        guard state.isHidden else { return state }
        return shelfInserted && !recents.isHidden ? recents : grid
    }

    override var remembersFocus: Bool { true }

    override func screenDidAppear() {
        startRevealDeadline()
        model.appear(visibleGridIndex: firstVisibleGridIndex)
        loadResearch()
        warmCleanup()
    }

    /// Reads the owner's Clean Up report ahead, so Clean Up opens on it at once.
    private func warmCleanup() {
        guard ServerOwnership.allows(.cleanUp, on: model.sectionId) else { return }
        CleanupReports.shared.warm(sectionId: model.sectionId, matchesTitles: directory.matchesTitles, api: api,
                                   research: CompanionClient.paired())
    }

    override func handleBack() -> Bool {
        if controls.isArranging {
            controls.endArranging()
            return true
        }
        guard selection.isActive else { return false }
        selection.end()
        return true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        selection.keyPressed(event) || super.keyPressed(event)
    }

    override func screenWillDisappear() {
        model.disappear()
    }

    private func installGrid() {
        grid.onActivate = { [weak self] card in
            guard let self, !self.selection.activate(card.id), let item = self.model.item(withId: card.id) else { return }
            self.actions.select(item, isRecent: false)
        }
        grid.onPlay = { [weak self] card in
            guard let self, !self.selection.isActive, let item = self.model.item(withId: card.id) else { return false }
            return self.actions.play(item, isRecent: false)
        }
        grid.onToggleWatched = { [weak self] card in
            guard let self, let item = self.model.item(withId: card.id) else { return }
            self.actions.toggleWatched(item, card: card)
        }
        grid.onFocus = { [weak self] card in
            guard let self, let index = self.grid.index(of: card.id) else { return }
            self.model.loadNextPageIfNeeded(near: index)
            self.rail.currentLetter = self.model.letter(atGridIndex: index)
        }
        grid.onContextMenu = { [weak self] card, point in
            guard let self, let item = self.model.item(withId: card.id) else { return }
            self.actions.presentMenu(for: item, isRecent: false, at: point)
        }
    }

    /// Picking titles: the grid's ids and items, the whole library brought in for Select All, research for its tools, and the
    /// grid reloaded once an action went to the server. The card menu's Select starts it too.
    private func installSelection() {
        addSubview(selection.bar)
        selection.ids = { [weak self] in self?.model.gridIds ?? [] }
        selection.item = { [weak self] id in self?.model.item(withId: id) }
        selection.hasResearch = { [weak self] in !(self?.research.isEmpty ?? true) }
        selection.loadEverything = { [weak self] done in
            guard let self else { return }
            let pager = self.model.pager
            guard pager.serverOffset < pager.totalSize else { return done() }
            self.model.fetchPage(offset: pager.serverOffset, size: pager.totalSize - pager.serverOffset) { done() }
        }
        selection.onChange = { [weak self] in self?.selectionChanged() }
        selection.onFinished = { [weak self] action, items in
            guard let self else { return }
            CleanupReports.shared.changed(sectionId: self.model.sectionId, api: self.api, by: action.cleanupChange(for: items))
            self.model.reloadLoadedPages(anchor: self.firstVisibleGridIndex)
            self.loadResearch(again: true)
        }
        actions.onSelect = { [weak self] item in self?.selection.begin(with: item.id) }
        actions.isResearched = { [weak self] item in self?.research[item.id] != nil }
        actions.reload = { [weak self] in
            guard let self else { return }
            CleanupReports.shared.changed(sectionId: self.model.sectionId, api: self.api)
            self.model.reloadLoadedPages(anchor: self.firstVisibleGridIndex)
        }
    }

    /// The picks changed. Entering or leaving picking also takes the Recently Watched shelf away or brings it back: picking
    /// covers the library's grid, which Select All and the count speak of, and a shelf card would open or play instead.
    private func selectionChanged() {
        if recents.isHidden != shelfHidden {
            applyContent()
        } else {
            grid.setItems(grid.items.map(selection.card))
        }
        updateControls()
        setNeedsLayout()
    }

    private var shelfHidden: Bool {
        !shelfInserted || selection.isActive || model.visibleRecents.isEmpty
    }

    /// Asks the paired Crucible Server what research made of this library, for the owner only, once per visit unless
    /// `again`; a server that does not research it, or predates the question, leaves research's tools out.
    private func loadResearch(again: Bool = false) {
        guard ServerOwnership.allows(.crucibleServer, on: model.sectionId), researchTask == nil, again || research.isEmpty, let client = CompanionClient.paired() else { return }
        let section = model.sectionId
        researchTask = Task { [weak self] in
            let states = (try? await client.researchStates(library: section)) ?? []
            guard let self else { return }
            self.research = Dictionary(states.map { ($0.ratingKey, $0) }) { first, _ in first }
            self.researchTask = nil
        }
    }

    private func installRecents() {
        recents.isHidden = true
        recents.onActivate = { [weak self] card in
            guard let self, let item = self.model.recentItem(withId: card.id) else { return }
            self.actions.select(item, isRecent: true)
        }
        recents.onPlay = { [weak self] card in
            guard let self, let item = self.model.recentItem(withId: card.id) else { return false }
            return self.actions.play(item, isRecent: true)
        }
        recents.onContextMenu = { [weak self] card, point in
            guard let self, let item = self.model.recentItem(withId: card.id) else { return }
            self.actions.presentMenu(for: item, isRecent: true, at: point)
        }
        recents.onSeeAll = { [weak self] in self?.showAllRecent() }
        recents.onToggleWatched = { [weak self] card in
            guard let self, let item = self.model.recentItem(withId: card.id) else { return }
            self.actions.toggleWatched(item, card: card)
        }
    }

    // MARK: Model updates

    private func updated(_ update: LibraryGridModel.Update) {
        switch update {
        case .optionsChanged, .genres, .facets:
            updateControls()
            updateRail()
        case .contentState, .pageFailed:
            applyContentState()
        case .pageLoaded:
            revealContentIfReady()
            if hasRevealedContent { applyContent() }
            applyContentState()
        case .recents:
            revealContentIfReady()
            if hasRevealedContent {
                if !shelfInserted, !isFocusInGrid { shelfInserted = true }
                applyContent()
            }
            applyContentState()
        case .continueItem:
            break
        case .alphabet:
            updateRail()
        }
    }

    /// The first page and the Recently Watched shelf are shown together: a shelf that appeared later would push the posters,
    /// and the focus on them, down the screen. A slow history request must not hold the grid back, so after `revealDeadline`
    /// the grid is shown without the shelf, which then joins only while the focus is outside the grid.
    private func revealContentIfReady() {
        guard !hasRevealedContent, model.pager.hasLoaded, model.hasLoadedRecents || hasPassedRevealDeadline else { return }
        hasRevealedContent = true
        shelfInserted = model.hasLoadedRecents
        revealTask?.cancel()
        DemoTour.shared.record(.browse)
    }

    private func startRevealDeadline() {
        guard !hasRevealedContent, revealTask == nil else { return }
        revealTask = Task { [weak self] in
            try? await Task.sleep(for: Self.revealDeadline)
            guard !Task.isCancelled, let self else { return }
            self.hasPassedRevealDeadline = true
            self.revealContentIfReady()
            if self.hasRevealedContent { self.applyContent() }
            self.applyContentState()
        }
    }

    private var isFocusInGrid: Bool {
        window?.focusedView?.isDescendant(of: grid) ?? false
    }

    /// Adds a shelf that arrived late once the focus has left the grid.
    private func insertDeferredShelfIfSafe() {
        guard hasRevealedContent, !shelfInserted, model.hasLoadedRecents, !model.visibleRecents.isEmpty, !isFocusInGrid else { return }
        shelfInserted = true
        applyContent()
    }

    override func descendantFocusDidChange(to view: View?) {
        insertDeferredShelfIfSafe()
    }

    private func applyContent() {
        artworkShape.update()
        let aspect = Float(artworkShape.aspect)
        grid.aspect = aspect
        grid.setItems(model.gridIds.compactMap { id in model.item(withId: id).map { selection.card(LibraryCards.grid($0, kind: kind)) } })
        let shownRecents = shelfHidden ? [] : model.visibleRecents
        recents.setItems(shownRecents.map { LibraryCards.recent($0, kind: kind) })
        recents.isHidden = shownRecents.isEmpty
        page.setSections(recents.isHidden ? [heading, controls, grid] : [heading, controls, recents, grid])
        heading.summary = countText()
        setNeedsLayout()
        updateRail()
    }

    /// Artwork that loaded since showed the grid's real shape: lays the grid and the shelf out in it again.
    private func applyArtworkShape() {
        MidgarLog.info("Library artwork shape section=\(model.sectionId) aspect=\(artworkShape.aspect)", category: .ui)
        grid.aspect = Float(artworkShape.aspect)
        setNeedsLayout()
    }

    private func artworkSamples(_ limit: Int) -> [ArtworkAspect.Sample] {
        LibraryCards.samples(model.gridIds.prefix(limit).compactMap(model.item(withId:)).map { LibraryPoster(grid: $0, kind: kind) })
    }

    /// "1,248 movies", or "12 movies · Filtered" while a filter narrows the grid; empty until the first page arrived.
    private func countText() -> String? {
        guard model.pager.hasLoaded else { return nil }
        let total = model.pager.titleCount
        let count = total.formatted(.number.locale(Formatters.displayLocale))
        let summary: String
        switch (kind == .movie, total == 1) {
        case (true, true): summary = String(localized: "\(count) movie")
        case (true, false): summary = String(localized: "\(count) movies")
        case (false, true): summary = String(localized: "\(count) show")
        case (false, false): summary = String(localized: "\(count) shows")
        }
        return model.options.isFiltering ? String(localized: "\(summary) · Filtered") : summary
    }

    /// Shows what the model's state calls for, only when the state itself changes, so a page arriving never moves the focus
    /// off the chip that was just pressed.
    private func applyContentState() {
        let current = model.contentState
        let key: String
        switch current {
        case .content: key = hasRevealedContent ? "content" : "loading"
        case .loading: key = "loading"
        case .failed(let message): key = "failed \(message)"
        case .noMatches: key = "noMatches"
        case .empty: key = "empty"
        }
        guard key != shownState else {
            updateRail()
            return
        }
        shownState = key
        switch current {
        case .content where hasRevealedContent:
            showContent()
        case .content, .loading:
            showState(.loading(title: nil))
        case .failed(let message):
            showState(.error(title: String(localized: "Couldn’t Load Library"), message: message, retryTitle: String(localized: "Try Again"),
                             retry: { [weak self] in self?.model.refreshAll() }))
        case .noMatches:
            showState(.empty(title: String(localized: "No Matches"), message: String(localized: "Nothing in this library matches the current filters."),
                             symbol: "line.3.horizontal.decrease.circle",
                             action: StateView.Action(title: String(localized: "Clear Filters")) { [weak self] in self?.model.clearFilters() }))
        case .empty:
            showState(.empty(title: kind.emptyTitle, message: String(localized: "Add media to this library on your Plex server to see it here."),
                             symbol: Symbol(kind.placeholderIcon),
                             action: StateView.Action(title: String(localized: "Check Again")) { [weak self] in self?.model.refreshAll() }))
        }
        updateRail()
    }

    private func showState(_ newState: StateView.State) {
        let hadFocus = containsFocus
        state.show(newState)
        state.isHidden = false
        page.isHidden = true
        if hadFocus { window?.focus.focus(state, animated: false) }
    }

    private func showContent() {
        let hadFocus = state.containsFocus
        if !state.isHidden { page.fadeIn() }
        state.isHidden = true
        page.isHidden = false
        if hadFocus, let target = preferredFocusView { window?.focus.focus(target, animated: false) }
    }

    // MARK: Header controls

    /// Holding a button, or Arrange Buttons in its menu, makes the row jiggle until every button is where the viewer wants
    /// it; every library keeps the one order.
    private func installArranging() {
        controls.allowArranging(onMove: { [weak self] ids in
            guard let self else { return }
            ControlOrder.library.save(ids, defaultOrder: self.defaultControls)
        }, onReset: { ControlOrder.library.reset() })
        controls.isCustomized = { ControlOrder.library.isCustomized }
        controls.onArranging = { [weak self] arranging in
            self?.heading.detail = arranging ? DesktopArrangeCopy.buttons : nil
        }
        controls.onContextMenu = { [weak self] chip, point in self?.presentArrange(chip.id, at: point) }
        orderObserver = ControlOrder.addObserver { [weak self] scope in
            if scope == ControlOrder.library.scope { self?.updateControls() }
        }
    }

    private func presentArrange(_ id: String, at point: Point?) {
        guard let window, !controls.isArranging else { return }
        let frame = controls.frameInWindow(of: id) ?? controls.frameInWindow
        let entries: [ContextMenuView.Entry] = [.action(.init(ArrangeCopy.arrangeButtons, symbol: "arrow.left.arrow.right") { [weak self] in
            self?.controls.beginArranging(carrying: id)
        })] + (ControlOrder.library.isCustomized ? [.action(.init(ArrangeCopy.reset, symbol: "arrow.counterclockwise") { ControlOrder.library.reset() })] : [])
        let menu = point.map { ContextMenuView(at: $0, highlightingFirstRow: false) { entries } } ?? ContextMenuView(anchor: frame) { entries }
        menu.present(in: window)
    }

    private func updateControls() {
        let options = model.options
        var chips = LibraryWatchFilter.allCases.map { filter in
            ChipRowView.Chip(id: filter.rawValue, title: filter.title, isSelected: options.isChipSelected(filter))
        }
        if !model.genres.isEmpty {
            chips.append(.init(id: Control.genre, title: options.genre == nil ? String(localized: "Genre") : options.genreTitle(in: model.genres),
                               symbol: "theatermasks", isSelected: options.genre != nil, opensMenu: true))
        }
        chips.append(.init(id: Control.sort, title: SortMenu.title(sortMenu), opensMenu: true))
        if !model.availableFacets.isEmpty {
            chips.append(.init(id: Control.filters, title: String(localized: "Filters", comment: "Button that opens the menu of extra library filters"),
                               symbol: "line.3.horizontal.decrease", isSelected: !options.facets.isEmpty, opensMenu: true))
        }
        chips.append(.init(id: Control.collections, title: String(localized: "Collections"), symbol: "rectangle.stack"))
        chips.append(.init(id: Control.folders, title: String(localized: "Folders", comment: "Short name of the button that browses a library by its folders"),
                           symbol: "folder"))
        chips.append(.init(id: Control.select, title: SelectionCopy.select, symbol: Symbol(SelectionCopy.symbol), isSelected: selection.isActive))
        if ServerOwnership.allows(.cleanUp, on: model.sectionId) {
            chips.append(.init(id: Control.cleanUp, title: CleanupCopy.title, symbol: "sparkles"))
            chips.append(.init(id: Control.manage, title: ManageCopy.menuTitle, symbol: "wrench.and.screwdriver", opensMenu: true))
        }
        defaultControls = chips.map(\.id)
        let known = Dictionary(uniqueKeysWithValues: chips.map { ($0.id, $0) })
        controls.setChips(ControlOrder.library.arranged(defaultControls).compactMap { known[$0] })
        heading.summary = countText()
    }

    private func controlSelected(_ id: String) {
        if let filter = LibraryWatchFilter(rawValue: id) {
            model.selectChip(filter)
            return
        }
        switch id {
        case Control.genre: presentGenres()
        case Control.sort: presentSorts()
        case Control.filters: presentFacets()
        case Control.collections: openCollections()
        case Control.folders: browseFolders()
        case Control.select:
            if selection.isActive { selection.end() } else { selection.begin() }
        case Control.cleanUp:
            openCleanUp()
        case Control.manage:
            ManageTools.presentLibraryMenu(sectionId: model.sectionId, api: api, host: self,
                                           anchor: controls.frameInWindow(of: Control.manage) ?? controls.frameInWindow) { [weak self] in
                self?.openCleanUp()
            }
        default: break
        }
    }

    private func present(_ title: String, items: [MenuView.Item], from control: String, choose: @escaping (MenuView.Item) -> Void) {
        guard let window else { return }
        let anchor = controls.frameInWindow(of: control) ?? controls.frameInWindow
        let menu = MenuView(title: title, items: items, anchor: anchor)
        menu.onSelect = choose
        menu.present(in: window)
    }

    private func presentGenres() {
        let selected = model.options.genre
        let items = [MenuView.Item(id: "", title: String(localized: "All Genres"), isChecked: selected == nil)]
            + model.genres.map { MenuView.Item(id: "genre:\($0.key)", title: $0.title, isChecked: selected == $0.key) }
        present(String(localized: "Genre"), items: items, from: Control.genre) { [weak self] item in
            self?.model.setGenre(item.id.isEmpty ? nil : String(item.id.dropFirst("genre:".count)))
        }
    }

    private func presentSorts() {
        SortMenu.present(sortMenu, from: controls.frameInWindow(of: Control.sort) ?? controls.frameInWindow, in: window) { [weak self] key in
            self?.model.setSort(key)
        }
    }

    private var sortMenu: ListSortMenu { model.options.sortMenu(for: kind, sources: model.ratingSources) }

    /// Decade, Rated and Resolution, each showing what is chosen; picking one opens its values.
    private func presentFacets() {
        let options = model.options
        let items = model.availableFacets.map { facet in
            let choices = model.facetChoices[facet] ?? []
            let chosen = options.facets[facet].flatMap { key in choices.first { $0.key == key } }.map { facet.display($0.title) }
            return MenuView.Item(id: facet.rawValue, title: facet.title, detail: chosen ?? facet.allTitle, symbol: Symbol(facet.symbol),
                                 isChecked: chosen != nil)
        }
        present(String(localized: "Filters", comment: "Button that opens the menu of extra library filters"), items: items, from: Control.filters) { [weak self] item in
            guard let facet = LibraryFacet(rawValue: item.id) else { return }
            self?.presentChoices(of: facet)
        }
    }

    private func presentChoices(of facet: LibraryFacet) {
        let selected = model.options.facets[facet]
        let items = [MenuView.Item(id: "", title: facet.allTitle, isChecked: selected == nil)]
            + (model.facetChoices[facet] ?? []).map { MenuView.Item(id: "choice:\($0.key)", title: facet.display($0.title), isChecked: selected == $0.key) }
        present(facet.title, items: items, from: Control.filters) { [weak self] item in
            self?.model.setFacet(facet, item.id.isEmpty ? nil : String(item.id.dropFirst("choice:".count)))
        }
    }

    private func openCleanUp() {
        rootView?.push(CleanupScreen(api: api, directory: directory, kind: kind) { [weak self] in
            guard let self else { return }
            self.model.reloadLoadedPages(anchor: self.firstVisibleGridIndex)
            self.loadResearch(again: true)
        })
    }

    private func openCollections() {
        rootView?.push(LibraryScreens.collections(api: api, sectionId: model.sectionId))
    }

    private func browseFolders() {
        rootView?.push(FolderBrowserScreen(api: api, source: .section(model.sectionId), title: String(localized: "Browse Folders"),
                                           sectionId: model.sectionId, kind: kind))
    }

    private func showAllRecent() {
        rootView?.push(LibraryScreens.recentlyWatched(api: api, sectionId: model.sectionId, kind: kind, items: model.recentItems,
                                                      aspect: Float(artworkShape.aspect)))
    }

    // MARK: A-Z rail

    private func updateRail() {
        let visible = state.isHidden && model.offersAlphabetJump
        rail.isHidden = !visible
        page.scrollbarInset = visible ? AlphabetRailView.scrollbarInset : 0
        guard visible, let alphabet = model.alphabet else { return }
        rail.update(letters: alphabet.availableLetters)
        setNeedsLayout()
    }

    private func jump(to letter: String) {
        model.jump(to: letter) { [weak self] index in self?.scrollAndFocus(gridIndex: index) }
    }

    /// Scrolls the row holding the grid item just under the tab bar and moves the focus onto it.
    private func scrollAndFocus(gridIndex: Int) {
        let count = model.gridIds.count
        guard count > 0 else { return }
        if grid.items.count != count { applyContent() }
        page.layoutIfNeeded()
        grid.layoutIfNeeded()
        guard let card = grid.card(at: min(max(gridIndex, 0), count - 1)) else { return }
        let top = grid.frame.minY + card.frame.minY - Theme.current.metrics.tabBarClearance
        page.setOffset(min(max(top, 0), page.maximumOffset), animated: false)
        window?.focus.focus(card, animated: true, reveal: false)
    }

    /// The grid position on screen, so a deeply scrolled grid refreshes around it on return.
    private var firstVisibleGridIndex: Int {
        let top = page.offset - grid.frame.minY
        guard top > 0 else { return 0 }
        for index in 0..<grid.items.count {
            guard let card = grid.card(at: index) else { break }
            if card.frame.maxY >= top { return index }
        }
        return 0
    }

    /// How many screens of posters are kept loaded below the one in view, so scrolling fast does not reach their end.
    private static let screensAhead: Float = 6

    /// Scrolling near the end of the loaded posters asks for the next page.
    private func loadMoreIfNeeded() {
        let visibleBottom = page.offset + page.frame.height
        guard grid.frame.maxY - visibleBottom < page.frame.height * Self.screensAhead else { return }
        model.loadNextPageIfNeeded(near: max(0, model.gridIds.count - 1))
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        page.topInset = metrics.tabBarClearance
        page.frame = bounds
        layoutSelectionBar()
        state.frame = bounds
        let gridWidth = frame.width - metrics.sideMargin * 2
        recents.style = CardStyle.grid(aspect: grid.aspect, width: gridWidth)
        rail.frame = Rect(x: frame.width - AlphabetRailView.width, y: metrics.tabBarClearance, width: AlphabetRailView.width,
                          height: frame.height - metrics.tabBarClearance)
        page.setNeedsLayout()
    }

    /// The bar floats over the grid's foot while titles are picked, and the page leaves room under its last row for it.
    private func layoutSelectionBar() {
        let metrics = Theme.current.metrics
        guard selection.isActive else {
            page.bottomInset = 0
            return
        }
        let room = Size(width: frame.width - metrics.sideMargin * 2, height: frame.height)
        let size = selection.bar.sizeThatFits(room)
        let margin = metrics.tv(28)
        selection.bar.frame = Rect(x: ((frame.width - size.width) / 2).rounded(), y: frame.height - size.height - margin, width: size.width, height: size.height)
        page.bottomInset = size.height + margin * 2
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

extension LibraryScreen: Reloadable {
    func reload() {
        model.refreshAll()
    }
}
