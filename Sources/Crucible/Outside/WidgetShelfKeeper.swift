import CrucibleCore
import CrucibleDesign
import CrucibleShelf
import MidgarCore
import UIKit
import WidgetKit

/// Keeps the widget level with Home. It asks the server for nothing while the app is open: Home tells it its rows each time it
/// has read them, and what was watched since is laid over them as the app is left. The server is asked only by the background
/// refresh, and only while somebody has the widget placed.
///
/// The widget is part of Crucible Pro and shows titles in the Pro Week too, with its end written beside them. The demo's titles
/// are made up and never reach the real Home Screen.
@MainActor
final class WidgetShelfKeeper {
    static let shared = WidgetShelfKeeper()

    /// Whether somebody has the widget on a screen, as of the last time the app was opened or left.
    private(set) var isPlaced = false
    private let store = WidgetShelfStore.shared
    private var home: HomeBuckets?
    private var server: String?
    private var bookmark = PlaybackBookmark()
    private var work: Task<Void, Never>?
    private var proObserver: UUID?

    func attach(server: String) {
        if self.server != server { home = nil }
        self.server = server
        if proObserver == nil { proObserver = ProAccess.shared.observe { [weak self] _ in self?.publish() } }
        lookForWidgets()
        publish()
    }

    func homeChanged(_ rows: HomeBuckets) {
        home = rows
        bookmark = PlaybackBookmark()
        if !DemoMode.shared.isActive { OutsideTitles.shared.homeChanged(rows) }
        publish()
    }

    /// The app goes to the background: whoever looks at the Home Screen now sees where they stopped a second ago.
    func appLeft() {
        lookForWidgets()
        let watched = bookmark.take().titles
        guard let rows = home, !watched.isEmpty else { return }
        home = rows.applying(watched)
        publish()
        guard let work else { return }
        let time = UIApplication.shared.beginBackgroundTask(withName: "widget")
        Task {
            await work.value
            UIApplication.shared.endBackgroundTask(time)
        }
    }

    /// Reads Home's rows from the server while the app is not open. Without a widget nobody would see them.
    func refreshInBackground() async {
        guard isPlaced, !DemoMode.shared.isActive, let connection = ServerBootstrap.connection() else { return }
        server = connection.machineIdentifier
        ImageLoader.shared.configure(baseURL: connection.serverURI, token: connection.authToken, machineIdentifier: connection.machineIdentifier)
        guard let rows = try? await OutsideLibrary(api: APIClient(baseURL: connection.serverURI, token: connection.authToken)).home(), !Task.isCancelled else { return }
        homeChanged(rows)
        await work?.value
    }

    /// What one account watched is not left for the next.
    func clear() {
        work?.cancel()
        work = nil
        home = nil
        server = nil
        guard store.load() != nil else { return }
        store.clear()
        reload()
    }

    private func publish() {
        guard let server else { return }
        guard !DemoMode.shared.isActive else { return clearForDemo() }
        switch ProTVTopShelf.action(for: ProAccess.shared.status, isProWeekActive: ProAccess.shared.proWeekPhase.isActive) {
        case .publish:
            guard let home else { return }
            work?.cancel()
            work = Task { await write(WidgetShelfBuilder.entries(home: home), server: server) }
        case .clear:
            work?.cancel()
            save(.locked(server: server))
        case .wait:
            break
        }
    }

    private func clearForDemo() {
        work?.cancel()
        guard store.load() != nil else { return }
        store.clear()
        reload()
    }

    /// Pictures first, so the widget is never told of one that is not there yet.
    private func write(_ entries: [WidgetShelfBuilder.Entry], server: String) async {
        var hasNewPicture = false
        for entry in entries {
            guard let name = entry.title.picture, let path = entry.picturePath, store.picture(named: name) == nil,
                  let data = await Self.picture(at: path) else { continue }
            guard !Task.isCancelled else { return }
            hasNewPicture = store.savePicture(data, named: name) || hasNewPicture
        }
        guard !Task.isCancelled else { return }
        save(WidgetShelf(server: server, titles: entries.map(\.title), availableUntil: ProAccess.shared.proWeekEndsAt), anyway: hasNewPicture)
    }

    private static func picture(at path: String) async -> Data? {
        guard let image = await ImageLoader.shared.loadBackdrop(path: path, width: WidgetShelfBuilder.pictureWidth) else { return nil }
        return await Task.detached(priority: .utility) { image.jpegData(compressionQuality: 0.8) }.value
    }

    /// A shelf that says what the last one said is not announced again.
    private func save(_ shelf: WidgetShelf, anyway: Bool = false) {
        guard anyway || store.load() != shelf else { return }
        guard store.save(shelf) else {
            MidgarLog.error("The widget's shelf could not be written", category: .persistence)
            return
        }
        MidgarLog.info("Widget shelf: \(shelf.isLocked ? "locked" : "\(shelf.titles.count) titles")", category: .lifecycle)
        reload()
    }

    private func reload() {
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShelf.widgetKind)
    }

    private func lookForWidgets() {
        WidgetCenter.shared.getCurrentConfigurations { [weak self] result in
            let isPlaced = (try? result.get())?.contains { $0.kind == WidgetShelf.widgetKind } ?? false
            Task { @MainActor in self?.isPlaced = isPlaced }
        }
    }
}
