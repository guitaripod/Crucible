import CrucibleWeb
import Foundation
import Kiln
import Testing
@testable import CrucibleApp

@MainActor
@Suite(.serialized) struct WebQueueAdvanceTests {
    private func entry(_ id: String) -> WebEntry {
        WebEntry(id: id, url: "https://www.youtube.com/watch?v=\(id)", title: "Video \(id)")
    }

    private func screen(playing id: String) -> PlayerScreen {
        PlayerScreen(source: .web(WebPlayback(entry: entry(id))))
    }

    @Test func theEndOfAVideoStartsTheQueueHeadNext() {
        let queue = WebPlayQueue.shared
        queue.removeAll()
        queue.append(entry("b"))
        queue.append(entry("c"))
        let player = screen(playing: "a")
        var handed: [String] = []
        player.onPlayWeb = { playback, _ in handed.append(playback.entry.id) }
        player.handle(.ended)
        #expect(handed == ["b"], "the video that ended hands the queue's first video to its replacement")
        #expect(queue.entries.map(\.id) == ["c"], "the head leaves the queue; the rest wait in order")
        queue.removeAll()
    }

    @Test func aQueuedVideoPlaysEvenWithAutoplayOff() {
        let queue = WebPlayQueue.shared
        queue.removeAll()
        queue.append(entry("b"))
        let player = screen(playing: "a")
        var handed: [String] = []
        player.onPlayWeb = { playback, _ in handed.append(playback.entry.id) }
        let autoplay = WebSettings.autoplay
        WebSettings.autoplay = false
        player.offerNext(.playbackEnded)
        WebSettings.autoplay = autoplay
        #expect(handed == ["b"], "the queue does not depend on Autoplay")
        #expect(queue.entries.isEmpty)
        queue.removeAll()
    }

    @Test func anEmptyQueueWithAutoplayOffEndsPlayback() {
        let queue = WebPlayQueue.shared
        queue.removeAll()
        let player = screen(playing: "a")
        var handed: [String] = []
        var closed = false
        player.onPlayWeb = { playback, _ in handed.append(playback.entry.id) }
        player.onClose = { closed = true }
        let autoplay = WebSettings.autoplay
        WebSettings.autoplay = false
        player.handle(.ended)
        WebSettings.autoplay = autoplay
        #expect(handed.isEmpty)
        #expect(closed, "with nothing queued and Autoplay off, the player closes")
    }

    @Test func playNextPutsASelectionAheadOfTheQueueInItsOrder() {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("queue-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        let queue = WebPlayQueue(file: file)
        queue.append(entry("old1"))
        queue.append(entry("old2"))
        WebActions.lineUp([entry("b"), entry("c"), entry("d")], next: true, in: queue)
        #expect(queue.entries.map(\.id) == ["b", "c", "d", "old1", "old2"])
        WebActions.lineUp([entry("z"), entry("y")], next: false, in: queue)
        #expect(queue.entries.map(\.id) == ["b", "c", "d", "old1", "old2", "z", "y"])
    }
}
