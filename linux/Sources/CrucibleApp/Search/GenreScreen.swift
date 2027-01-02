import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// Every title of one genre as a six-column poster grid sorted by title (`TVGenreBrowseViewController`), paging in more as
/// the focus nears the end; Select opens a title, Play and the menu play a movie.
@MainActor
final class GenreScreen: ScreenView {
    private let api: APIClient
    private let genre: SearchGenre
    private let model: GenreGridModel
    /// The titles are being read again in another order, so the focus goes back to the Sort button.
    private var isSorting = false
    private let page = PageView()
    private let heading: ScreenTitleView
    private let grid = CardGridView()
    private let state = StateView()

    init(api: APIClient, genre: SearchGenre) {
        self.api = api
        self.genre = genre
        model = GenreGridModel(genre: genre, loader: SearchLoader(api: api))
        heading = ScreenTitleView(title: genre.title)
        super.init()
        [page, state].forEach(addSubview)
        page.setSections([heading, grid])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        grid.columns = 6
        grid.onActivate = { [weak self] card in self?.open(card.id) }
        grid.onFocus = { [weak self] card in
            guard let self, let index = self.model.items.firstIndex(where: { $0.id == card.id }) else { return }
            self.model.itemFocused(at: index)
        }
        grid.onPlay = { [weak self] card in self?.playMovie(card.id) ?? false }
        grid.onContextMenu = { [weak self] card, point in self?.presentMenu(card.id, at: point) }
        model.onUpdate = { [weak self] update in self?.render(update) }
        showState(.loading(title: nil))
    }

    override var preferredFocusView: View? { state.isHidden ? grid : state }

    override func screenDidAppear() { model.appear() }
    override func screenWillDisappear() { model.disappear() }

    private var countText: String {
        let count = model.pager.totalCount ?? model.items.count
        return count == 1 ? String(localized: "1 title") : String(localized: "\(count) titles")
    }

    private func render(_ update: GenreGridModel.Update) {
        switch update {
        case .contentState: renderState()
        case .pageLoaded: applyItems()
        case .pageFailed: break
        }
    }

    private func renderState() {
        switch model.contentState {
        case .loading:
            showState(.loading(title: nil))
        case .content:
            applyItems()
            let hadFocus = state.containsFocus
            if !state.isHidden { page.fadeIn() }
            state.isHidden = true
            page.isHidden = false
            if hadFocus { window?.focus.focus(isSorting ? heading.accessory ?? grid : grid, animated: false) }
            isSorting = false
        case .empty:
            showState(.empty(title: SearchCopy.genreEmptyTitle(genre.title), message: SearchCopy.genreEmptyMessage, symbol: "film.stack",
                             action: StateView.Action(title: String(localized: "Back")) { [weak self] in _ = self?.navigation?.pop() }))
        case .failed(let message):
            showState(.error(title: SearchCopy.genreFailureTitle(genre.title), message: message, retryTitle: SearchCopy.retry,
                             retry: { [weak self] in self?.model.appear() }))
        }
    }

    private func applyItems() {
        grid.setItems(model.items.map { item in
            let poster = SearchPosterModel(item: item)
            return CardItem(id: item.id, artwork: poster.posterPath.map { .path($0, .poster) }, title: poster.title, subtitle: poster.subtitle,
                            progress: poster.progress, isUnwatched: poster.isUnwatched, placeholderSymbol: Symbol(poster.placeholderIcon)).linked(to: item)
        })
        heading.summary = countText
        SortMenu.show(model.sortMenu, on: heading) { [weak self] key in
            self?.isSorting = true
            self?.model.setSort(key: key)
        }
        page.setNeedsLayout()
    }

    private func showState(_ newState: StateView.State) {
        let hadFocus = containsFocus
        state.show(newState)
        state.isHidden = false
        page.isHidden = true
        if hadFocus { window?.focus.focus(state, animated: false) }
    }

    private func open(_ id: String) {
        guard let item = model.items.first(where: { $0.id == id }) else { return }
        switch SearchDestination(item: item) {
        case .show(let ratingKey, let initialSeasonKey):
            rootView?.push(DetailScreen.make(api: api, route: .show(ratingKey: ratingKey, initialSeasonKey: initialSeasonKey), placeholder: item))
        case .movie, .episode:
            rootView?.push(DetailScreen.make(api: api, item: item))
        }
    }

    private func playMovie(_ id: String) -> Bool {
        guard let item = model.items.first(where: { $0.id == id }), item.mediaType == "movie" else { return false }
        rootView?.play(item: item, api: api)
        return true
    }

    private func presentMenu(_ id: String, at point: Point?) {
        guard let item = model.items.first(where: { $0.id == id }), let window else { return }
        var entries: [MenuView.Item] = []
        if item.mediaType == "movie" { entries.append(.init(id: "play", title: SearchItemActions.playTitle(for: item), symbol: "play.fill")) }
        if ArtworkPanel.offers(item) { entries.append(ArtworkPanel.menuItem) }
        guard !entries.isEmpty else { return }
        let frame = window.focusedView?.frameInWindow ?? frameInWindow
        let anchor = Rect(x: point.map { $0.x } ?? frame.minX, y: point.map { $0.y } ?? frame.maxY, width: 1, height: 1)
        let menu = MenuView(title: item.title, items: entries, anchor: anchor)
        menu.onSelect = { [weak self] chosen in
            guard let self else { return }
            if chosen.id == ArtworkPanel.menuItem.id {
                guard let window = self.window else { return }
                ArtworkPanel.present(for: item, api: self.api, in: window) { [weak self] in self?.model.reload() }
                return
            }
            self.rootView?.play(item: item, api: self.api)
        }
        menu.present(in: window)
    }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
        state.frame = bounds
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}
