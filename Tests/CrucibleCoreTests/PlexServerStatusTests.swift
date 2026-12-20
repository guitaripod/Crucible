import Foundation
import Testing
@testable import CrucibleCore

@MainActor
struct PlexServerStatusTests {
    private let scan = PlexServerStatus.Job(id: "a", title: "Scanning", subject: "Movies", progress: 42)
    private let analysis = PlexServerStatus.Job(id: "b", title: "Analyzing", subject: nil, progress: nil)

    @Test func theCardSaysWhatMattersMostFirst() {
        var server = PlexServerStatus(name: "arch")
        #expect(PlexServerCard(server).health == .asking)
        #expect(PlexServerCard(server).badge == nil)

        server.reach = .unreachable
        let away = PlexServerCard(server)
        #expect(away.health == .trouble)
        #expect(away.isAlarming)
        #expect(away.status == ServerCardCopy.notAnswering)
        #expect(away.badge == "!")
        #expect(away.needsAttention)

        server.reach = .online
        server.version = "1.41.4"
        #expect(PlexServerCard(server).status == PlexServerCopy.online)
        #expect(PlexServerCard(server).tallies == [PlexServerCopy.version("1.41.4")])

        server.owner = PlexServerStatus.OwnerFacts(streams: 2, transcodes: 1, update: "1.42.0")
        let update = PlexServerCard(server)
        #expect(update.status == PlexServerCopy.updateAvailable("1.42.0"))
        #expect(update.badge == PlexServerCopy.updateBadge)
        #expect(update.needsAttention)
        #expect(update.tallies == [PlexServerCopy.streaming(2), PlexServerCopy.transcoding(1)], "two facts at most, streams before the version")

        server.owner?.jobs = [scan, analysis]
        let busy = PlexServerCard(server)
        #expect(busy.status == "Scanning")
        #expect(busy.tallies == ["Movies", PlexServerCopy.percent(42)])
        #expect(busy.badge == PlexServerCopy.percent(42))
        #expect(busy.health == .ready)
        #expect(!busy.isAlarming)
        #expect(!busy.needsAttention, "a job at work is shown, not flagged")

        server.owner?.isInstalling = true
        #expect(PlexServerCard(server).status == PlexServerCopy.installing)
        #expect(PlexServerCard(PlexServerStatus(name: "")).title == PlexServerCopy.title)
        #expect(PlexServerCopy.short("1.41.4.9463-630c9f557") == "1.41.4")
        #expect(PlexServerCopy.short("1.42") == "1.42")
        #expect(PlexServerCopy.version("1.41.4.9463-630c9f557") == PlexServerCopy.version("1.41.4"))
    }

    @Test func changesWorthALineAreNotedAndFadeAfterTenMinutes() {
        let start = Date(timeIntervalSince1970: 1_000_000)
        var online = PlexServerStatus(name: "arch", reach: .online, version: "1.41.4", owner: .init(jobs: [scan]))
        var away = online
        away.reach = .unreachable
        #expect(away.change(since: online) == nil, "the card already says it does not answer")
        #expect(online.change(since: away) == .cameBack)

        var newer = online
        newer.version = "1.42.0"
        #expect(newer.change(since: away) == .updated(to: "1.42.0"), "back on a newer version is an update")
        #expect(newer.change(since: online) == .updated(to: "1.42.0"))

        var waiting = online
        waiting.owner?.update = "1.42.0"
        #expect(waiting.change(since: online) == .updateArrived("1.42.0"))
        #expect(waiting.change(since: waiting) == nil)

        var done = online
        done.owner?.jobs = []
        #expect(done.change(since: online) == .finished("Scanning Movies"))
        #expect(online.change(since: PlexServerStatus(name: "arch")) == nil, "the first answer is no change")

        let noted = done.noting(since: online, at: start)
        #expect(noted.change == .finished("Scanning Movies"))
        #expect(PlexServerCard(noted).status == PlexServerCopy.finished("Scanning Movies"))
        let later = done.noting(since: noted, at: start.addingTimeInterval(PlexServerStatus.changeShown - 1))
        #expect(later.change == noted.change)
        let faded = done.noting(since: later, at: start.addingTimeInterval(PlexServerStatus.changeShown + 1))
        #expect(faded.change == nil)
        #expect(PlexServerCard(faded).status == PlexServerCopy.online)
        online.owner = nil
        #expect(online.change(since: done) == nil, "a viewer who lost the owner's facts saw nothing finish")
    }

    @Test func theWatchCallsAServerUnreachableOnlyAfterTwoFailedLooksAndHearsItComeBack() async throws {
        let answers = Answers()
        let watch = PlexServerWatch(environment: PlexServerWatch.Environment(
            reach: { _ in await answers.next() },
            ownerFacts: { _ in PlexServerStatus.OwnerFacts(streams: 1) },
            isOwner: { true },
            name: { "arch" },
            confirmWait: .milliseconds(50)
        ), hub: ServerEventHub())
        var seen: [PlexServerStatus.Reach] = []
        _ = watch.addObserver { seen.append($0.reach) }
        await answers.set([(true, "1.41.4")])
        let api = APIClient(baseURL: URL(string: "http://127.0.0.1:9")!, token: "t")
        watch.attach(api: api)
        try await until { watch.status.reach == .online }
        #expect(watch.status.owner?.streams == 1)
        #expect(watch.status.version == "1.41.4")

        await answers.set([(false, nil), (true, "1.41.4")])
        watch.lookNow()
        try await until { await answers.asked >= 2 }
        #expect(watch.status.reach == .online, "one failed look followed by an answer is no outage")

        await answers.set([(false, nil), (false, nil), (true, "1.42.0")])
        watch.lookNow()
        try await until { watch.status.reach == .unreachable }
        watch.lookNow()
        try await until { watch.status.reach == .online }
        #expect(watch.status.change == .updated(to: "1.42.0"))
        #expect(seen.contains(.unreachable))
        watch.detach()
    }

    private func until(seconds: Double = 2, _ condition: @MainActor () async -> Bool) async throws {
        let end = Date().addingTimeInterval(seconds)
        while await !condition() {
            guard Date() < end else {
                Issue.record("condition never held")
                return
            }
            try await Task.sleep(for: .milliseconds(20))
        }
    }
}

private actor Answers {
    private var queue: [(Bool, String?)] = []
    private var last: (Bool, String?) = (true, nil)
    private(set) var asked = 0

    func set(_ answers: [(Bool, String?)]) {
        queue = answers
        asked = 0
    }

    func next() -> (answers: Bool, version: String?) {
        asked += 1
        if !queue.isEmpty { last = queue.removeFirst() }
        return (last.0, last.1)
    }
}
