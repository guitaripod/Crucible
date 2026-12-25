import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The titles someone sent together (`SharedListViewController`), as posters that say which of them the viewer's own server
/// has. Selecting one opens it there, or offers to ask for it; its menu copies its link, and Ctrl+C the list's.
@MainActor
final class SharedListScreen: ScreenView {
    private let list: SharedList
    private let address: String
    private let api: APIClient
    private let titles: [DiscoveryItem]
    private let page = PageView()
    private let grid = CardGridView()
    private let heading: ScreenTitleView
    private let availability: DiscoverAvailabilityLoader
    private var coverWatch: CoverWatch?

    init(list: SharedList, address: String, api: APIClient) {
        self.list = list
        self.address = address
        self.api = api
        titles = list.entries.map(\.discovery)
        heading = ScreenTitleView(title: list.name, summary: Self.count(list.entries.count), detail: SharingCopy.sharedWithYou)
        availability = DiscoverAvailabilityLoader(api: api)
        super.init()
        addSubview(page)
        grid.titleLines = 2
        page.setSections([heading, grid])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        grid.onActivate = { [weak self] card in self?.open(card.id) }
        grid.onPlay = { [weak self] card in self?.play(card.id) ?? false }
        grid.onContextMenu = { [weak self] card, point in self?.presentMenu(card.id, at: point) }
        availability.onChange = { [weak self] in self?.updateCards() }
        coverWatch = CoverWatch { [weak self] in self?.updateCards() }
        updateCards()
    }

    override var preferredFocusView: View? { grid }
    override var remembersFocus: Bool { true }

    override func screenDidAppear() { reload() }
    override func screenWillDisappear() { availability.cancelAll() }

    func reload() {
        availability.seed(titles)
        availability.load(titles)
        updateCards()
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.clipboardCommand == .copy, !event.isRepeat, let window else { return false }
        window.copy(SharedLink.list(address).url.absoluteString)
        PlayerToast.flash(SharingCopy.linkCopied, symbol: ShareLinks.symbol, in: window)
        return true
    }

    private static func count(_ titles: Int) -> String {
        titles == 1 ? String(localized: "1 title") : String(localized: "\(titles) titles")
    }

    private func updateCards() {
        let sortable = SortableList.sharedList
        let isRanked = list.kind == .top && sortable.isStandard()
        SortMenu.show(sortable.menu(for: titles), on: heading) { [weak self] key in
            sortable.select(key: key)
            self?.updateCards()
        }
        grid.setItems(sortable.sorted(titles).enumerated().map { index, item in
            var card = DiscoverCards.card(for: item, availability: availability.state(for: item.id))
            if isRanked { card.rank = index + 1 }
            return card
        })
    }

    private func title(_ id: String) -> DiscoveryItem? {
        titles.first { $0.id == id }
    }

    private func open(_ id: String) {
        guard let item = title(id), let root = rootView, let link = SharedTitles.link(for: item) else { return }
        let known = availability.state(for: id)
        if known.isOnServer {
            DiscoverActions.open(item, api: api, from: self, availability: known)
        } else {
            ShareLinks.open(.title(link), in: root)
        }
    }

    private func play(_ id: String) -> Bool {
        guard let item = title(id) else { return false }
        DiscoverActions.primary(item, api: api, from: self, availability: availability.state(for: id))
        return true
    }

    private func presentMenu(_ id: String, at point: Point?) {
        guard let item = title(id) else { return }
        DiscoverActions.menu(for: item, api: api, from: self, availability: availability.state(for: id), at: point, allowsNotInterested: false) { [weak self] in
            self?.availability.resolve(item, force: true)
        }
    }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

extension SharedListScreen: Reloadable {}
