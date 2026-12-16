import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// A screen of web videos in a grid: a playlist, a search, the whole subscriptions feed, Watch Later, the history. It
/// loads when it appears, keeps what it showed while a reload runs, plays a video on select and offers every card's
/// menu on a right click. A marquee drag picks the cards the box covers and offers the card menu's actions over the
/// picks (`CardGridView.onMarqueePicks`).
@MainActor
final class WebListScreen: ScreenView, Reloadable {
    struct Empty {
        var symbol: Symbol = "play.rectangle"
        var title = String(localized: "Nothing Here")
        var message = String(localized: "This list is empty right now.")
    }

    /// Whether selecting a video queues the ones after it (a playlist plays on; a search does not).
    var playsOn = false
    /// Whether the cards name their channel (off on a list that is all one channel's).
    var showsChannel = true

    private let empty: Empty
    private let load: (_ fresh: Bool) async throws -> [WebEntry]
    private let page = PageView()
    private let heading: ScreenTitleView
    private let grid = CardGridView()
    private let state = StateView()
    private var shown: [WebEntry] = []
    private var hasLoaded = false
    private var loadTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?
    private var progressObserver: NSObjectProtocol?

    init(title: String, empty: Empty = Empty(), initial: [WebEntry] = [], load: @escaping (_ fresh: Bool) async throws -> [WebEntry]) {
        self.empty = empty
        self.load = load
        heading = ScreenTitleView(title: title)
        super.init()
        [page, state].forEach(addSubview)
        page.setSections([heading, grid])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        grid.aspect = 9.0 / 16.0
        grid.titleLines = 2
        grid.onActivate = { [weak self] card in
            guard let self, let index = self.shown.firstIndex(where: { WebCards.prefix + $0.id == card.id }) else { return }
            let queue = self.playsOn ? Array(self.shown[(index + 1)...].filter { $0.kind == .video }) : []
            WebActions.open(self.shown[index], queue: queue, from: self)
        }
        grid.onPlay = { [weak self] card in
            guard let self, let entry = self.shown.first(where: { WebCards.prefix + $0.id == card.id }), entry.kind == .video else { return false }
            WebActions.play(entry, from: self)
            return true
        }
        grid.onContextMenu = { [weak self] card, point in
            guard let self, let entry = self.shown.first(where: { WebCards.prefix + $0.id == card.id }) else { return }
            WebActions.presentMenu(for: entry, at: point, in: self, showsChannel: self.showsChannel) { [weak self] in self?.reload() }
        }
        grid.onMarqueePicks = { [weak self] picks, point in self?.presentBulkMenu(for: picks, at: point) }
        state.show(.loading(title: nil))
        if !initial.isEmpty {
            hasLoaded = true
            display(initial)
        }
        observer = NotificationCenter.default.addObserver(forName: WebLibrary.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshCards() }
        }
        progressObserver = NotificationCenter.default.addObserver(forName: WebDownloads.progressDidChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshCards() }
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        if let progressObserver { NotificationCenter.default.removeObserver(progressObserver) }
        loadTask?.cancel()
    }

    /// The videos of the playlist `entry` stands for, which play on one after another.
    static func playlist(_ entry: WebEntry) -> WebListScreen {
        let screen = WebListScreen(title: entry.title) { fresh in
            try await WebService.shared.listing(entry.url, limit: 200, fresh: fresh).entries
        }
        screen.playsOn = true
        return screen
    }

    /// The menu a marquee box's picks offer: what the card menu offers a video, run over every pick. The picks stay lit
    /// on their cards until the menu closes.
    private func presentBulkMenu(for picks: [CardItem], at point: Point) {
        guard let window else { return }
        let byID = Dictionary(shown.map { (WebCards.prefix + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let entries = picks.compactMap { byID[$0.id] }
        guard !entries.isEmpty else { return }
        let videos = entries.filter { $0.kind == .video }
        let library = WebService.shared.library
        let downloadable = videos.filter { !$0.isLive && !$0.isUpcoming }
        let unsaved = videos.filter { !library.isSavedForLater($0.id) }
        var items: [MenuView.Item] = []
        if !videos.isEmpty {
            items.append(.init(id: "queue.next", title: WebCopy.playNext, symbol: "text.insert"))
            items.append(.init(id: "queue.add", title: WebCopy.addToQueue, symbol: "text.append"))
        }
        if !downloadable.isEmpty {
            items.append(.init(id: "download", title: WebDownloads.downloadTitle, symbol: "arrow.down.circle"))
        }
        if !videos.isEmpty {
            items.append(.init(id: "later", title: unsaved.isEmpty ? String(localized: "Remove from Watch Later", comment: "Web video menu")
                                                                : String(localized: "Watch Later", comment: "Web video menu: save the video for later"),
                               symbol: unsaved.isEmpty ? "minus.circle" : "clock"))
            items.append(.init(id: "notInterested", title: WebCopy.notInterested, symbol: "hand.thumbsdown"))
        }
        let menu = MenuView(title: entries.count == 1 ? String(localized: "1 video", comment: "Count under a web list's title")
                                                       : String(localized: "\(entries.count) videos", comment: "Count under a web list's title"),
                            items: items, anchor: Rect(x: point.x, y: point.y, width: 1, height: 1))
        menu.onSelect = { [weak self] item in
            guard let self else { return }
            switch item.id {
            case "queue.next": WebActions.enqueueAll(entries, next: true, from: self)
            case "queue.add": WebActions.enqueueAll(entries, next: false, from: self)
            case "download":
                for entry in downloadable { WebDownloads.shared.start(entry, in: window) }
            case "later":
                if unsaved.isEmpty {
                    for entry in videos { library.removeFromWatchLater(entry.id) }
                } else {
                    for entry in unsaved { library.saveForLater(entry) }
                }
            case "notInterested":
                for entry in entries { WebFeedPicks.shared.setNotInterested(true, in: entry) }
            default: break
            }
        }
        menu.onDismiss = { [weak self] in self?.grid.clearMarquee() }
        menu.present(in: window)
    }

    override var preferredFocusView: View? { state.isHidden ? grid : state }

    override func screenDidAppear() {
        reload(fresh: false)
    }

    override func screenWillDisappear() {
        loadTask?.cancel()
    }

    func reload() {
        reload(fresh: true)
    }

    private func reload(fresh: Bool) {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await self.load(fresh)
                guard !Task.isCancelled else { return }
                self.hasLoaded = true
                self.display(loaded)
            } catch {
                guard !Task.isCancelled, !self.hasLoaded else { return }
                MidgarLog.error("A web list failed to load: \(error)", category: .networking)
                self.state.isHidden = false
                self.state.show(.error(title: String(localized: "Couldn’t Load"), message: WebService.message(for: error),
                                       retryTitle: String(localized: "Retry"), retry: { [weak self] in
                                           self?.state.show(.loading(title: nil))
                                           self?.reload()
                                       }))
            }
        }
    }

    private func display(_ all: [WebEntry]) {
        var seen = Set<String>()
        shown = all.filter { seen.insert($0.id).inserted }
        refreshCards()
        let videos = shown.count
        heading.summary = videos == 0 ? nil : (videos == 1 ? String(localized: "1 video", comment: "Count under a web list's title")
                                                           : String(localized: "\(videos) videos", comment: "Count under a web list's title"))
        if shown.isEmpty {
            state.isHidden = false
            state.show(.empty(title: empty.title, message: empty.message, symbol: empty.symbol, action: nil))
        } else {
            if !state.isHidden { page.fadeIn() }
            state.isHidden = true
        }
        page.setNeedsLayout()
    }

    /// Draws the cards again, as after the viewer's progress in one of them moved or a download on one of them did.
    private func refreshCards() {
        grid.setItems(shown.map { WebCards.card($0, showsChannel: showsChannel, inGrid: true) })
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
