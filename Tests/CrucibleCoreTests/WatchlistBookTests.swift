import Foundation
import Testing
@testable import CrucibleCore

struct WatchlistBookTests {
    /// A read the test answers by hand, so a change can land while the read is still on its way.
    private actor Gate {
        private var waiting: [CheckedContinuation<Set<String>?, Never>] = []
        private(set) var asked: [String] = []

        func read(_ token: String) async -> Set<String>? {
            asked.append(token)
            return await withCheckedContinuation { waiting.append($0) }
        }

        func answer(_ guids: Set<String>?) {
            waiting.removeFirst().resume(returning: guids)
        }

        var pending: Int { waiting.count }
    }

    private func settle(_ gate: Gate, until count: Int) async {
        while await gate.pending < count { await Task.yield() }
    }

    @Test func aChangeMadeWhileTheListIsReadOutlivesTheOlderAnswer() async {
        let gate = Gate()
        let book = WatchlistBook(load: { await gate.read($0) })
        async let first = book.contains("plex://movie/a", token: "alice")
        await settle(gate, until: 1)
        await book.setListed(true, guid: "plex://movie/a")
        await gate.answer(["plex://movie/b"])
        #expect(await first == true)
        #expect(await book.contains("plex://movie/b", token: "alice") == true)
        #expect(await gate.asked == ["alice"])
    }

    @Test func anotherAccountAsksAgainInsteadOfReadingTheLastViewersList() async {
        let gate = Gate()
        let book = WatchlistBook(load: { await gate.read($0) })
        async let alice = book.contains("plex://movie/a", token: "alice")
        await settle(gate, until: 1)
        await gate.answer(["plex://movie/a"])
        #expect(await alice == true)

        async let bob = book.contains("plex://movie/a", token: "bob")
        await settle(gate, until: 1)
        await gate.answer([])
        #expect(await bob == false)
        #expect(await gate.asked == ["alice", "bob"])
    }
}
