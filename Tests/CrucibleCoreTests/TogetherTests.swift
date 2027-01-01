@testable import CrucibleCore
import Foundation
import Testing

/// What `Together` does with a group and a player, over a line that only writes down what it is told.
@Suite("Together")
@MainActor
struct TogetherTests {
    @MainActor
    final class FakeLine: TogetherLine {
        enum Word: Equatable { case ask(TogetherWish), ready(Double), waiting(Double), show(String, Double), leave }

        var onNews: (@MainActor (TogetherNews) -> Void)?
        private(set) var words: [Word] = []

        func ask(_ wish: TogetherWish) { words.append(.ask(wish)) }
        func ready(at place: Double) { words.append(.ready(place)) }
        func waiting(at place: Double) { words.append(.waiting(place)) }
        func canShow(_ ratingKey: String) -> Bool { ServerSeat.of(ratingKey) == .first }
        func show(_ ratingKey: String, at place: Double) { words.append(.show(ratingKey, place)) }
        func leave() { words.append(.leave) }

        var shown: [String] { words.compactMap { if case .show(let key, _) = $0 { key } else { nil } } }
    }

    @MainActor
    final class Setting {
        let line = FakeLine()
        let together: Together
        private(set) var opened: [String] = []
        private(set) var changes: [Together.Change] = []

        init(together: Together? = nil) {
            var open: (String) -> Void = { _ in }
            self.together = together ?? Together(openTitle: { open($0) })
            open = { [weak self] in self?.opened.append($0) }
            _ = self.together.observe { [weak self] in self?.changes.append($0) }
            self.together.adopt(line)
            line.onNews?(.joined(TogetherGroup(id: "g", name: "Ironwood", people: ["Marcus", "Noor"])))
        }

        func hears(_ news: TogetherNews) { line.onNews?(news) }
    }

    @Test("A title begun in a group turns the group to it, from where it is")
    func turnsTheGroup() {
        let setting = Setting()
        setting.together.began(CountingPlayer(at: 12), of: "7", at: 12)
        #expect(setting.line.words == [.show("7", 12)])
    }

    @Test("The next title is told once, before it is open, and no news of it opens it again")
    func goesOn() {
        let setting = Setting()
        setting.together.began(CountingPlayer(at: 0), of: "7", at: 0)
        setting.together.turns(to: "8", at: 3)
        #expect(setting.line.shown == ["7", "8"])
        setting.hears(.title(ratingKey: "8", place: 3))
        setting.together.began(CountingPlayer(at: 3), of: "8", at: 3)
        #expect(setting.line.shown == ["7", "8"])
        #expect(setting.opened.isEmpty)
    }

    @Test("A player that goes on to what the group already turned to says nothing")
    func goesOnAfterTheGroup() {
        let setting = Setting()
        setting.hears(.title(ratingKey: "8", place: 0))
        setting.together.turns(to: "8", at: 0)
        #expect(setting.line.shown.isEmpty)
    }

    @Test("A title the group turns to opens here, from where the group begins it")
    func follows() async throws {
        let setting = Setting()
        setting.together.began(CountingPlayer(at: 0), of: "7", at: 0)
        setting.hears(.title(ratingKey: "9", place: 40))
        try await Task.sleep(for: .milliseconds(100))
        #expect(setting.opened == ["9"])
        #expect(setting.together.place(toBegin: "9") == 40)
        #expect(setting.together.place(toBegin: "7") == nil)
    }

    @Test("A viewer whose player closed has left, and one who opens the next title has not")
    func parts() async throws {
        let setting = Setting()
        let player = CountingPlayer(at: 0)
        setting.together.began(player, of: "7", at: 0)
        setting.together.ended(player)
        #expect(setting.together.group != nil)
        let next = CountingPlayer(at: 0)
        setting.together.began(next, of: "8", at: 0)
        try await Task.sleep(for: .milliseconds(1200))
        #expect(setting.together.group != nil)
        setting.together.ended(next)
        try await Task.sleep(for: .milliseconds(1200))
        #expect(setting.together.group == nil)
        #expect(setting.line.words.last == .leave)
    }

    @Test("A title of another server is watched alone")
    func anotherServer() {
        let setting = Setting()
        setting.together.began(CountingPlayer(at: 0), of: "2~7", at: 0)
        #expect(setting.together.group == nil)
        #expect(setting.line.words == [.leave])
    }

    @Test("Orders reach the player, and it tells the group when it is ready")
    func orders() async throws {
        let setting = Setting()
        let player = CountingPlayer(at: 0)
        setting.hears(.title(ratingKey: "7", place: 0))
        setting.together.began(player, of: "7", at: 0)
        #expect(setting.line.words == [.ready(0)])
        setting.hears(.order(.run(from: 0, at: TogetherClock.now)))
        try await Task.sleep(for: .milliseconds(500))
        #expect(player.isRunning)
        setting.hears(.order(.hold(place: player.place)))
        #expect(!player.isRunning)
        #expect(!setting.line.words.contains(.ask(.hold)))
    }

    @Test("The others are only waited for in words once that takes long enough to notice")
    func waits() async throws {
        let setting = Setting()
        let player = CountingPlayer(at: 0)
        setting.hears(.title(ratingKey: "7", place: 0))
        setting.together.began(player, of: "7", at: 0)
        #expect(!setting.together.isWaiting)
        try await Task.sleep(for: .milliseconds(1100))
        #expect(setting.together.isWaiting)
        #expect(setting.together.status == TogetherCopy.waiting)
        setting.hears(.order(.run(from: 0, at: TogetherClock.now)))
        #expect(!setting.together.isWaiting)
        #expect(setting.changes.filter { $0 == .waiting }.count == 2)
    }

    @Test("People come and go, and the last one left is told")
    func people() {
        let setting = Setting()
        setting.hears(.person("Ada", isHere: true))
        #expect(setting.together.word(for: .person("Ada", isHere: true)) == .say(TogetherCopy.joined("Ada"), symbol: "person.badge.plus"))
        setting.hears(.person("Ada", isHere: false))
        setting.hears(.person("Noor", isHere: false))
        setting.hears(.person("Marcus", isHere: false))
        #expect(setting.together.status == TogetherCopy.alone)
        setting.hears(.over(.gone))
        #expect(setting.together.group == nil)
        #expect(setting.changes.last == .over(.gone))
    }

    @Test("In a group nothing skips by itself, and what was off stays off")
    func skips() {
        #expect(SkipMode.allCases.map(Together.skipping) == SkipMode.allCases)
        let setting = Setting(together: .shared)
        #expect([.button, .automatic, .afterFirstEpisode, .off].map(Together.skipping) == [.button, .button, .button, .off])
        setting.together.leave()
        #expect(Together.skipping(.automatic) == .automatic)
    }
}
