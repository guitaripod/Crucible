import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// YouTube on Home: one spotlight row of the followed channels' broadcasts on now, the videos begun and not finished, then
/// For You's best picks, each tile saying why it is there, as the YouTube page's own lead row draws them. Resting on a tile
/// puts the video in Home's hero; choosing one opens it, Play plays it with the rest of the row queued after it. The row
/// shows while yt-dlp is installed, the YouTube destination is on and `WebSettings.showsOnHome` holds.
@MainActor
final class HomeWebShelf {
    let shelf = ShelfView(header: SectionHeader(title: HomeWebShelf.title, hasSeeAll: true), style: WebCards.spotlightStyle)
    /// The hero shows a video: its eyebrow, title, facts, opening lines and backdrop.
    var onFeature: ((HeroInfo, ArtworkSource?) -> Void)?
    /// The row's videos changed; Home lays its rows out again.
    var onChange: (() -> Void)?
    private var entries: [String: WebEntry] = [:]
    private var eyebrows: [String: String] = [:]
    private var listed: [WebEntry] = []
    private var observers: [NSObjectProtocol] = []
    private var loadTask: Task<Void, Never>?

    static let title = String(localized: "YouTube for You", comment: "Home row: the viewer's YouTube picks, broadcasts on now and videos begun")

    /// Whether Home shows the row at all.
    static var isOn: Bool { RootView.showsWeb && WebSettings.showsOnHome && WebService.shared.isAvailable }

    init() {
        shelf.onFocus = { [weak self] card in self?.feature(card.id) }
        shelf.onHover = { [weak self] card in self?.feature(card.id) }
        shelf.onActivate = { [weak self] card in
            guard let self, let entry = self.entries[card.id] else { return }
            WebActions.open(entry, queue: self.queue(after: entry), from: self.shelf)
        }
        shelf.onPlay = { [weak self] card in
            guard let self, let entry = self.entries[card.id], entry.kind == .video else { return false }
            WebActions.play(entry, queue: self.queue(after: entry), from: self.shelf)
            return true
        }
        shelf.onContextMenu = { [weak self] card, point in
            guard let self, let entry = self.entries[card.id] else { return }
            WebActions.presentMenu(for: entry, at: point, in: self.shelf, afterChange: { [weak self] in self?.rebuild() }, offersNotInterested: true)
        }
        shelf.onSeeAll = { [weak self] in self?.shelf.rootView?.select(RootView.webID) }
        let center = NotificationCenter.default
        for name in [WebLibrary.didChange, WebFeedPicks.didChange, WebDownloads.didChange] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rebuild() }
            })
        }
        rebuild()
    }

    isolated deinit {
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        loadTask?.cancel()
    }

    /// Home appeared: reads the channels' feed when it is not at hand yet and asks how long the picks run.
    func refresh() {
        if !WebService.shared.isAvailable { WebService.shared.locateTool() }
        guard Self.isOn else { return }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            _ = await WebService.shared.subscriptionsFeed(fresh: false)
            guard !Task.isCancelled else { return }
            WebFeedPicks.shared.refresh()
            self?.rebuild()
        }
    }

    /// Whether the row has anything to show.
    var hasItems: Bool { Self.isOn && !listed.isEmpty }

    /// Broadcasts first, then up to four begun videos, then For You, eighteen tiles at most, each video once.
    private func rebuild() {
        guard Self.isOn else {
            setListed([])
            return
        }
        let picks = WebFeedPicks.shared
        let library = WebService.shared.library
        var seen = Set<String>()
        var listed: [WebEntry] = []
        var eyebrows: [String: String] = [:]
        func take(_ entry: WebEntry, eyebrow: String?) {
            guard listed.count < 18, seen.insert(entry.id).inserted else { return }
            listed.append(entry)
            eyebrows[entry.id] = eyebrow
        }
        for entry in picks.liveNow.prefix(4) { take(entry, eyebrow: WebHomeScreen.liveEyebrow(entry)) }
        for watch in library.continueWatching.prefix(4) {
            take(picks.applied(watch.entry), eyebrow: String(localized: "Continue Watching"))
        }
        for pick in picks.picks.prefix(40) where !pick.entry.isShort {
            take(pick.entry, eyebrow: WebFeedPicks.cardEyebrow(for: pick))
        }
        self.eyebrows = eyebrows
        setListed(listed)
    }

    private func setListed(_ listed: [WebEntry]) {
        let changed = listed.map(\.id) != self.listed.map(\.id) || listed.isEmpty != self.listed.isEmpty
        self.listed = listed
        entries = Dictionary(listed.map { (WebCards.prefix + $0.id, $0) }) { first, _ in first }
        shelf.setItems(listed.map { entry in
            var card = WebCards.card(entry)
            card.eyebrow = eyebrows[entry.id]
            return card
        })
        if changed { onChange?() }
    }

    /// The rest of the row after `entry`, so a sitting goes on through the picks.
    private func queue(after entry: WebEntry) -> [WebEntry] {
        guard let index = listed.firstIndex(where: { $0.id == entry.id }) else { return [] }
        return Array(listed[index...].prefix(25))
    }

    private func feature(_ id: String) {
        guard let entry = entries[id] else { return }
        let watch = WebService.shared.library.watch(of: entry.id)
        let info = HeroInfo(eyebrow: (["YouTube"] + [eyebrows[entry.id]].compactMap { $0 }).joined(separator: " · ").uppercased(), title: entry.title,
                            metaParts: WebHomeScreen.meta(entry, watch: watch), synopsis: WebHomeScreen.synopsis(entry.summary),
                            progress: watch.flatMap { $0.isFinished ? nil : $0.progress })
        onFeature?(info, WebHomeScreen.backdropSource(entry))
    }
}
