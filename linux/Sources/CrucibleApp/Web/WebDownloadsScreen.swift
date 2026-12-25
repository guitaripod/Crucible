import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// The videos saved to this computer: those being saved right now, with how far each has got and a way to stop it, above
/// the ones already here, newest first until sorted otherwise, which play from their files. The page follows the downloads as they move and
/// reads nothing from the network.
@MainActor
final class WebDownloadsScreen: ScreenView, Reloadable {
    private let downloadsPage: DownloadsPage
    private var running: [String: WebEntry] = [:]
    private var saved: [String: WebEntry] = [:]
    private var observers: [NSObjectProtocol] = []
    private var refreshQueued = false

    override init(frame: Rect = .zero) {
        let shown = Self.model()
        downloadsPage = DownloadsPage(model: shown.page)
        running = shown.running
        saved = shown.saved
        super.init(frame: frame)
        addSubview(downloadsPage)
        downloadsPage.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        downloadsPage.onActivate = { [weak self] id in self?.activate(id) }
        downloadsPage.onCancel = { id in WebDownloads.shared.cancel(id) }
        downloadsPage.onMenu = { [weak self] id, rect in
            guard let self, let entry = self.running[id] else { return }
            WebActions.presentMenu(for: entry, at: rect.origin, in: self)
        }
        downloadsPage.onCardMenu = { [weak self] card, rect in
            guard let self, let entry = self.saved[card.id] else { return }
            WebActions.presentMenu(for: entry, at: rect.origin, in: self)
        }
        for name in [WebDownloads.progressDidChange, WebDownloads.didChange, WebLibrary.didChange] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.downloadsChanged() }
            })
        }
    }

    isolated deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    override var preferredFocusView: View? { downloadsPage.preferredFocusView }

    override func screenDidAppear() {
        render()
    }

    func reload() {
        render()
    }

    /// An active row opens its video's page, where the download can be stopped; a saved card plays its file.
    private func activate(_ id: String) {
        if let entry = running[id] {
            rootView?.push(WebVideoScreen(entry: entry))
        } else if let entry = saved[id] {
            WebActions.play(entry, from: self)
        }
    }

    /// A download moves on or the library changes: the page is built again once after a burst of changes, without reading
    /// anything from the network.
    private func downloadsChanged() {
        guard rootView?.isCovered != true else { return }
        guard !refreshQueued else { return }
        refreshQueued = true
        Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(200))
            guard let self else { return }
            self.refreshQueued = false
            self.render()
        }
    }

    private func render() {
        let shown = Self.model()
        running = shown.running
        saved = shown.saved
        downloadsPage.model = shown.page
        SortMenu.show(Self.sortable.menu(for: WebService.shared.library.downloads), on: downloadsPage.heading) { [weak self] key in
            Self.sortable.select(key: key)
            self?.render()
        }
        setNeedsLayout()
    }

    private static let sortable = SortableList(scope: "webDownloads", fields: [.standard, .title, .size, .duration],
                                               standard: .newestFirst(ListSortField.dateAdded.title))

    /// What the page shows now, and the videos behind its rows: the running ones by their own id, the saved ones by their
    /// card's.
    private static func model() -> (page: DownloadsPageModel, running: [String: WebEntry], saved: [String: WebEntry]) {
        let downloads = WebService.shared.library.downloads
        var running: [String: WebEntry] = [:]
        let active: [DownloadsPageModel.Active] = WebDownloads.shared.active.compactMap { entry in
            guard let progress = WebDownloads.shared.progress(of: entry.id) else { return nil }
            running[entry.id] = entry
            return DownloadsPageModel.Active(id: entry.id, artwork: WebArtwork.source(for: entry), title: entry.title,
                                             subtitle: entry.channel, phase: phase(for: progress.phase),
                                             fraction: progress.fraction, detail: detail(for: progress))
        }
        var saved: [String: WebEntry] = [:]
        let completed = sortable.sorted(downloads).map { download -> CardItem in
            saved[WebCards.prefix + download.entry.id] = download.entry
            return WebCards.card(download.entry, showsChannel: true, inGrid: true)
        }
        let page = DownloadsPageModel(title: WebDownloads.listTitle, summary: summary(downloads: downloads, running: active.count),
                                      activeTitle: Copy.activeTitle, active: active, completedTitle: Copy.completedTitle,
                                      completed: completed, emptyTitle: Copy.emptyTitle, emptyMessage: Copy.emptyMessage)
        return (page, running, saved)
    }

    /// The line under the title: what is being saved right now, then how many videos are here and the room they take.
    private static func summary(downloads: [WebDownload], running: Int) -> String? {
        var parts: [String] = []
        if running > 0 {
            parts.append(running == 1 ? String(localized: "1 downloading", comment: "Downloads page: a video is being saved right now")
                                      : String(localized: "\(running) downloading", comment: "Downloads page: how many videos are being saved right now"))
        }
        if !downloads.isEmpty {
            let space = Formatters.fileSize(downloads.reduce(Int64(0)) { $0 + size(of: $1.path) })
            parts.append(downloads.count == 1 ? String(localized: "1 video · \(space) on this computer", comment: "Downloads page: one saved video and the room it takes")
                                              : String(localized: "\(downloads.count) videos · \(space) on this computer", comment: "Downloads page: how many videos are saved and the room they take"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// How a running download is getting on in one line: how fast it comes and the time it has left.
    private static func detail(for progress: DownloadProgress) -> String? {
        let left = progress.eta.map { String(localized: "\($0) left", comment: "A web video's download: the time it has left, as yt-dlp prints it (00:42)") }
        let parts = [progress.speed, left].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// A download's phase as the card model names it.
    private static func phase(for phase: DownloadProgress.Phase) -> CardItem.Download.Phase {
        switch phase {
        case .downloading: .downloading
        case .finishing: .finishing
        case .converting: .converting
        }
    }

    /// The bytes the file at `path` takes, 0 when it cannot be read.
    private static func size(of path: String) -> Int64 {
        let values = try? URL(fileURLWithPath: path).resourceValues(forKeys: [.fileSizeKey])
        return Int64(values?.fileSize ?? 0)
    }

    /// The page's own words: what is being saved above what is saved, and the empty page's copy.
    private enum Copy {
        static let activeTitle = String(localized: "Downloading Now", comment: "Downloads page: the title over the videos being saved now")
        static let completedTitle = String(localized: "On This Computer", comment: "Downloads page: the title over the videos saved to this computer")
        static let emptyTitle = String(localized: "Nothing Here")
        static let emptyMessage = String(localized: "Download a video from its menu to watch it without a connection.",
                                         comment: "Empty web downloads list")
    }

    override func layoutSubviews() {
        downloadsPage.frame = bounds
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

extension WebDownload: ListSortable {
    package func sortValue(_ field: ListSortField) -> ListSortValue? {
        switch field {
        case .title: .text(entry.title)
        case .size: ((try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? NSNumber).map { .number($0.doubleValue) }
        case .duration: entry.duration.map { .number(Double($0)) }
        default: nil
        }
    }
}
