import CrucibleCore
import CrucibleStats
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// A screen of titles in a poster grid (`TVMediaGridViewController`): a collection, a person's films, a playlist. Until the
/// first titles arrive its grid stands in skeleton posters under the title, which fade out over the cards. It loads every
/// time it appears, keeps what it showed while a reload runs, and opens a title's page on select; a right click offers
/// what every poster offers.
@MainActor
final class TitleGridScreen: ScreenView {
    struct Empty {
        var symbol: Symbol = "rectangle.stack"
        var title = String(localized: "Nothing Here")
        var message = String(localized: "This list is empty right now.")
    }

    var summary: ([PlexMetadata]) -> String? = { items in
        items.count == 1 ? String(localized: "1 title") : String(localized: "\(items.count) titles")
    }
    /// What a card shows; titles by default.
    var card: (PlexMetadata) -> CardItem = { TitleCards.card($0) }
    /// What selecting a card does; opening the title's page by default.
    var onSelect: ((PlexMetadata) -> Void)?
    /// The menu a right click or the Menu key opens; every poster's menu by default.
    var onMenu: ((PlexMetadata, Point?) -> Void)?
    /// The Play/Pause key and the card's play button; returns whether it played. A title plays by default, a show or season
    /// at the episode its page offers; nil leaves the cards without a play button, for grids of what cannot play.
    var onPlay: ((PlexMetadata) -> Bool)? {
        didSet { installPlay() }
    }
    /// A key on the focused card that the screen acts on (Delete, Alt with Up or Down); returns whether it took it.
    var onKey: ((PlexMetadata, KeyEvent) -> Bool)?
    /// The list's remembered order; giving one puts a Sort button beside the title. A key that moves titles by hand has to
    /// check `SortableList.isStandard()` itself.
    var sortable: SortableList? {
        didSet { if hasLoaded { display(loaded) } }
    }
    /// The titles in the order they are shown, for actions that need the whole list (a playlist's queue).
    var onLoaded: (([PlexMetadata]) -> Void)?
    /// Loads again this often while the screen is up (Server Activity's live list).
    var refreshInterval: Duration?
    /// Loads again when the server reports events that match (playback starting or stopping elsewhere).
    var liveRefresh: (@Sendable (ServerEvent) -> Bool)?
    /// How tall the cards' artwork is for its width.
    var aspect: Float {
        get { grid.aspect }
        set {
            grid.aspect = newValue
            skeleton.aspect = newValue
        }
    }

    private let api: APIClient
    private let empty: Empty
    private let load: () async throws -> [PlexMetadata]
    private let page = PageView()
    private let heading: ScreenTitleView
    private let grid = CardGridView()
    private let state = StateView()
    private let skeleton = SkeletonGridView()
    private var items: [String: PlexMetadata] = [:]
    private var loaded: [PlexMetadata] = []
    private var shown: [PlexMetadata] = []
    private var hasLoaded = false
    private var loadTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var liveTask: Task<Void, Never>?

    private var coverWatch: CoverWatch?

    /// `initial` shows at once while the full list loads (a shelf's items before its See All arrives).
    init(api: APIClient, title: String, empty: Empty = Empty(), initial: [PlexMetadata]? = nil, load: @escaping () async throws -> [PlexMetadata]) {
        self.api = api
        self.empty = empty
        self.load = load
        heading = ScreenTitleView(title: title)
        super.init()
        [page, skeleton, state].forEach(addSubview)
        coverWatch = CoverWatch { [weak self] in self?.refreshCards() }
        page.setSections([heading, grid])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        grid.onActivate = { [weak self] card in
            guard let self, let item = self.items[card.id] else { return }
            if let onSelect = self.onSelect {
                onSelect(item)
            } else {
                self.rootView?.push(DetailScreen.make(api: self.api, item: item))
            }
        }
        grid.onContextMenu = { [weak self] card, point in
            guard let self, let item = self.items[card.id] else { return }
            if let onMenu = self.onMenu {
                onMenu(item, point)
            } else {
                ItemActions.present(for: item, api: self.api, at: point, in: self) { [weak self] in self?.reload() }
            }
        }
        onPlay = { [weak self] item in
            guard let self else { return false }
            return ItemActions.playPause(item, api: self.api, from: self)
        }
        installPlay()
        state.isHidden = true
        if let initial, !initial.isEmpty {
            hasLoaded = true
            display(initial)
        }
    }

    private func installPlay() {
        grid.onPlay = onPlay == nil ? nil : { [weak self] card in
            guard let self, let item = self.items[card.id] else { return false }
            return self.onPlay?(item) ?? false
        }
    }

    override var preferredFocusView: View? { !skeleton.isHidden ? skeleton : state.isHidden ? grid : state }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard let onKey, let card = window?.focusedView as? CardView, card.isDescendant(of: grid), let item = items[card.item.id] else { return false }
        return onKey(item, event)
    }

    override func screenDidAppear() {
        reload()
        if let refreshInterval {
            pollTask = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: refreshInterval)
                    guard !Task.isCancelled else { return }
                    self?.reload()
                }
            }
        }
        if let liveRefresh {
            let api = api
            liveTask = Task { [weak self] in
                await ServerEventHub.shared.listen(api: api, every: .seconds(2), matching: liveRefresh) { self?.reload() }.hold()
            }
        }
    }

    override func screenWillDisappear() {
        loadTask?.cancel()
        pollTask?.cancel()
        liveTask?.cancel()
    }

    func reload() {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.load()
                guard !Task.isCancelled else { return }
                self.hasLoaded = true
                self.display(loaded)
            } catch {
                guard !Task.isCancelled, !self.hasLoaded else { return }
                MidgarLog.error("Grid load failed: \(error)", category: .networking)
                self.showFailure(error)
            }
        }
    }

    private func display(_ all: [PlexMetadata]) {
        var seen = Set<String>()
        loaded = all.filter { seen.insert($0.entryID).inserted }
        items = Dictionary(loaded.map { ($0.entryID, $0) }, uniquingKeysWith: { first, _ in first })
        shown = sortable?.sorted(loaded) ?? loaded
        refreshCards()
        heading.summary = summary(shown)
        SortMenu.show(sortable?.menu(for: loaded), on: heading) { [weak self] key in
            guard let self else { return }
            self.sortable?.select(key: key)
            self.display(self.loaded)
        }
        onLoaded?(shown)
        if loaded.isEmpty {
            skeleton.isHidden = true
            state.isHidden = false
            state.show(.empty(title: empty.title, message: empty.message, symbol: empty.symbol, action: nil))
        } else if !skeleton.isHidden, window == nil {
            skeleton.isHidden = true
        } else if !skeleton.isHidden {
            if skeleton.containsFocus { window?.focus.focus(grid, animated: false) }
            skeleton.fadeOut()
        } else {
            if !state.isHidden { page.fadeIn() }
            state.isHidden = true
        }
        page.setNeedsLayout()
    }

    /// The first load failed: what went wrong, with Retry, which brings the skeleton back while it loads again.
    private func showFailure(_ error: Error) {
        let hadFocus = containsFocus
        skeleton.isHidden = true
        state.isHidden = false
        state.show(.error(title: String(localized: "Couldn’t Load"), message: ConnectionError.message(for: error),
                          retryTitle: String(localized: "Retry"), retry: { [weak self] in
                              guard let self else { return }
                              self.state.isHidden = true
                              self.skeleton.show()
                              if self.containsFocus { self.window?.focus.focus(self.skeleton, animated: false) }
                              self.reload()
                          }))
        if hadFocus { window?.focus.focus(state, animated: false) }
    }

    /// Draws the cards again from what is shown, after something a card says changed (a request's state, a release).
    func refreshCards() {
        grid.setItems(shown.map { item in
            var drawn = card(item)
            drawn.id = item.entryID
            return drawn
        })
    }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
        state.frame = bounds
        let top = page.topInset + heading.sizeThatFits(Size(width: bounds.width, height: 0)).height
        skeleton.frame = Rect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

/// The card every list of titles draws for a movie, show or episode (`TVScreens.titleCard`).
@MainActor
enum TitleCards {
    static func card(_ item: PlexMetadata) -> CardItem {
        let card = DetailRelatedCard(item: item)
        return CardItem(id: item.entryID, artwork: card.posterPath.map { .path($0, .poster) }, title: card.title, subtitle: card.subtitle,
                        progress: card.progress, isUnwatched: card.isUnwatched, placeholderSymbol: card.isShow ? "tv" : "film").linked(to: item)
    }
}

extension CardItem {
    /// The card with `text` as its summary, for a list that shows one.
    func summarised(_ text: CoverableText?) -> CardItem {
        var card = self
        card.summary = text?.text
        card.coversSummary = text?.isCovered ?? false
        return card
    }

    /// The card with `item`'s `crucible://` link, which a middle click opens in a new window, and the scenes it plays while
    /// it is lifted.
    func linked(to item: PlexMetadata) -> CardItem {
        var card = self
        card.link = DeepLink.item(ratingKey: item.id, mediaType: item.mediaType).url
        card.montage = MontageSubject(item).map(CardMontage.init)
        return card
    }

    /// The card with the link of the title a statistic points at, when it is on the server.
    func linked(to destination: StatsDestination) -> CardItem {
        guard destination.isOnServer else { return self }
        var card = self
        switch destination {
        case .movie(let key): card.link = DeepLink.item(ratingKey: key, mediaType: "movie").url
        case .episode(let key, _): card.link = DeepLink.item(ratingKey: key, mediaType: "episode").url
        case .show(let key): card.link = DeepLink.item(ratingKey: key, mediaType: "show").url
        }
        card.montage = destination.montage.map(CardMontage.init)
        return card
    }
}

extension TitleGridScreen: Reloadable {}
