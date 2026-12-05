import Foundation

/// The videos the viewer lined up to play after the one playing: a playlist's rest when one was started, and whatever was
/// added with Play Next or Add to Queue. Each video is in it once; adding one already there moves it.
package struct WebQueue: Codable, Equatable, Sendable {
    package private(set) var entries: [WebEntry]

    package init(entries: [WebEntry] = []) {
        self.entries = []
        for entry in entries { append(entry) }
    }

    package var isEmpty: Bool { entries.isEmpty }
    package var count: Int { entries.count }

    package func contains(_ id: String) -> Bool {
        entries.contains { $0.id == id }
    }

    /// Puts the video first, to play when the one playing ends.
    package mutating func playNext(_ entry: WebEntry) {
        entries.removeAll { $0.id == entry.id }
        entries.insert(entry, at: 0)
    }

    /// Puts several videos first, in their order, ahead of what was queued.
    package mutating func playNext(_ added: [WebEntry]) {
        for entry in added.reversed() { playNext(entry) }
    }

    package mutating func append(_ entry: WebEntry) {
        entries.removeAll { $0.id == entry.id }
        entries.append(entry)
    }

    package mutating func remove(_ id: String) {
        entries.removeAll { $0.id == id }
    }

    /// Moves a video `offset` places, stopping at either end.
    package mutating func move(_ id: String, by offset: Int) {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return }
        let target = min(max(index + offset, 0), entries.count - 1)
        guard target != index else { return }
        let entry = entries.remove(at: index)
        entries.insert(entry, at: target)
    }

    package mutating func removeAll() {
        entries.removeAll()
    }

    /// Takes the first video off the queue to play it.
    package mutating func popFirst() -> WebEntry? {
        entries.isEmpty ? nil : entries.removeFirst()
    }

    /// Takes a video off wherever it is, to play it now.
    package mutating func take(_ id: String) -> WebEntry? {
        guard let index = entries.firstIndex(where: { $0.id == id }) else { return nil }
        return entries.remove(at: index)
    }

    /// Starts a list over: its videos replace the queue, in order.
    package mutating func replace(with listed: [WebEntry]) {
        self = WebQueue(entries: listed)
    }
}
