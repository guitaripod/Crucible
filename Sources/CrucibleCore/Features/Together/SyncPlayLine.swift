import Foundation
import MidgarCore

/// A group that a Jellyfin server keeps, in the words its own apps speak: whoever watches with Jellyfin's page or another app of it is in the
/// same group as those with Crucible.
@MainActor
final class SyncPlayLine: TogetherLine {
    typealias Say = @Sendable (ServerQuestion, ServerSeat) async throws -> Data

    private struct Time: Decodable {
        let requestReceptionTime: String
        let responseTransmissionTime: String
    }

    private static let firstLooks = 4
    private static let betweenLooks: Duration = .seconds(30)

    var onNews: (@MainActor (TogetherNews) -> Void)?

    private let seat: ServerSeat
    private let hub: ServerEventHub
    private let say: Say
    private var clock = TogetherClock()
    private var group: String?
    /// The server's own name for the title the group watches now, which everything said of it carries.
    private var entry = ""
    private var saying: Task<Void, Never>?
    private var timing: Task<Void, Never>?
    private var listening: ServerEventListening?
    private var resync: UUID?

    init(seat: ServerSeat, hub: ServerEventHub = .shared, say: @escaping Say = { try await ServerFleet.say($0, to: $1) }) {
        self.seat = seat
        self.hub = hub
        self.say = say
    }

    /// The groups on the server in `seat` that this viewer may join.
    static func groups(at seat: ServerSeat, say: Say = { try await ServerFleet.say($0, to: $1) }) async -> [TogetherGroup] {
        guard let data = try? await say(ServerQuestion(path: "/together", timeout: 5), seat) else { return [] }
        return ((try? JSONDecoder().decode([TogetherGroup].self, from: data)) ?? []).map { $0.marked(for: seat) }
    }

    /// Listens to the server and learns its clock, before anything that counts is said.
    func open(api: APIClient) async {
        hub.isHeldOpen = true
        listening = hub.follow(api: api) { [weak self] event in
            if case .together(let news) = event { self?.hear(news) }
        }
        resync = hub.onResync { [weak self] in self?.comeBack() }
        for _ in 0..<Self.firstLooks { await learnTime() }
        timing = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: Self.betweenLooks)
                await self?.learnTime()
                self?.tellPing()
            }
        }
    }

    /// How far away this device is, which the server gives everyone time for.
    private func tellPing() {
        guard group != nil else { return }
        tell("ping", ["ms": String(Int(clock.ping * 1000))])
    }

    func canShow(_ ratingKey: String) -> Bool { ServerSeat.of(ratingKey) == seat }

    func make(named name: String) async throws { _ = try await say(question("new", ["name": name]), seat) }

    func join(_ id: String) async throws { _ = try await say(question("join", ["group": ServerSeat.bare(id)]), seat) }

    func ask(_ wish: TogetherWish) {
        switch wish {
        case .run: tell("run")
        case .hold: tell("hold")
        case .move(let place): tell("move", ["place": Self.milliseconds(place)])
        }
    }

    func ready(at place: Double) { tellWhere("ready", place) }

    func waiting(at place: Double) { tellWhere("waiting", place) }

    func show(_ ratingKey: String, at place: Double) { tell("show", ["ratingKey": ServerSeat.bare(ratingKey), "place": Self.milliseconds(place)]) }

    func leave() {
        group = nil
        tell("leave")
        close()
    }

    private func close() {
        timing?.cancel()
        listening?.cancel()
        listening = nil
        if let resync { hub.removeResyncHandler(resync) }
        resync = nil
        hub.isHeldOpen = false
    }

    private func tellWhere(_ word: String, _ place: Double) {
        let when = Int(clock.there(TogetherClock.now) * 1000)
        tell(word, ["entry": entry, "place": Self.milliseconds(place), "when": String(when)])
    }

    /// Says one thing after another, so that none overtakes the one before it.
    private func tell(_ word: String, _ words: [String: String] = [:]) {
        let (before, question, say, seat) = (saying, question(word, words), say, seat)
        saying = Task {
            await before?.value
            do { _ = try await say(question, seat) } catch { MidgarLog.error("The group did not hear \(word): \(error.localizedDescription)", category: .networking) }
        }
    }

    private func question(_ word: String, _ words: [String: String] = [:]) -> ServerQuestion {
        ServerQuestion(method: "POST", path: "/together/\(word)", query: words.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }, timeout: 8)
    }

    private static func milliseconds(_ place: Double) -> String { String(Int((max(0, place) * 1000).rounded())) }

    private func learnTime() async {
        let asked = TogetherClock.now
        guard let data = try? await say(ServerQuestion(path: "/together/clock", timeout: 5), seat), let time = try? JellyfinServer.read(Time.self, from: data),
              let heard = JellyfinTime.seconds(time.requestReceptionTime), let said = JellyfinTime.seconds(time.responseTransmissionTime) else { return }
        clock.learn(asked: asked, heard: heard, said: said, answered: TogetherClock.now)
    }

    /// The line to the server was gone for a while, and the server may have taken this device for gone too.
    private func comeBack() {
        guard let group else { return }
        Task { [weak self] in
            do { try await self?.join(group) } catch { self?.onNews?(.over(.refused)) }
        }
    }

    private func hear(_ news: SyncPlayNews) {
        switch news {
        case .joined(let group):
            self.group = group.id
            tellPing()
            onNews?(.joined(group))
        case .out(let end):
            guard group != nil || end != .left else { return }
            group = nil
            onNews?(.over(end))
        case .person(let name, let isHere): onNews?(.person(name, isHere: isHere))
        case .title(let ratingKey, let entry, let place):
            self.entry = entry
            onNews?(.title(ratingKey: ratingKey, place: place))
        case .command(let command, let entry, let place, let when):
            guard entry == self.entry else { return }
            switch command {
            case .run: onNews?(.order(.run(from: place, at: clock.here(when))))
            case .hold: onNews?(.order(.hold(place: place)))
            case .gather: onNews?(.order(.gather(place: place)))
            case .stop: onNews?(.stopped)
            }
        }
    }
}
