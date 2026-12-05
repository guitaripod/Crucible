import CrucibleCore
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The app's one queue of web videos: what plays after the video playing, kept on disk so it is still there after a
/// relaunch, and announced on every change so the Up Next panel and the menus follow it.
@MainActor
final class WebPlayQueue {
    static let shared = WebPlayQueue()
    static let didChange = Notification.Name("org.guitaripod.Crucible.WebPlayQueueDidChange")

    private(set) var queue: WebQueue
    private let file: URL

    init(file: URL = AppPlatform.persistentDirectory.appendingPathComponent("web/queue.json")) {
        self.file = file
        queue = (try? Data(contentsOf: file)).flatMap { try? JSONDecoder().decode(WebQueue.self, from: $0) } ?? WebQueue()
    }

    var entries: [WebEntry] { queue.entries }

    func playNext(_ entry: WebEntry) { change { $0.playNext(entry) } }
    func append(_ entry: WebEntry) { change { $0.append(entry) } }
    func remove(_ id: String) { change { $0.remove(id) } }
    func move(_ id: String, by offset: Int) { change { $0.move(id, by: offset) } }
    func removeAll() { change { $0.removeAll() } }
    func replace(with listed: [WebEntry]) { change { $0.replace(with: listed) } }

    func popFirst() -> WebEntry? {
        var taken: WebEntry?
        change { taken = $0.popFirst() }
        return taken
    }

    func take(_ id: String) -> WebEntry? {
        var taken: WebEntry?
        change { taken = $0.take(id) }
        return taken
    }

    private func change(_ mutate: (inout WebQueue) -> Void) {
        let before = queue
        mutate(&queue)
        guard queue != before else { return }
        save()
        NotificationCenter.default.post(name: Self.didChange, object: self)
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONEncoder().encode(queue).write(to: file, options: .atomic)
        } catch {
            MidgarLog.notice("The web queue could not be saved: \(error)", category: .lifecycle)
        }
    }
}
