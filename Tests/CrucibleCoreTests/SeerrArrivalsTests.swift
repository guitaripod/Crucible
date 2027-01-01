import Foundation
import Testing
@testable import CrucibleCore

/// A torrent client stand-in: answers each read with what it holds now and counts the reads.
private final class ArrivalsScript: @unchecked Sendable {
    private let lock = NSLock()
    private var answer: [String: CompanionArrival] = [:]
    private var failure: CompanionError?
    private(set) var asked: [[SeerrArrivalTitle]] = []

    func hold(_ answer: [String: CompanionArrival]) { lock.withLock { self.answer = answer; failure = nil } }
    func fail(_ error: CompanionError) { lock.withLock { failure = error } }
    var reads: Int { lock.withLock { asked.count } }

    var fetch: SeerrArrivals.Fetch {
        { [self] titles in
            try lock.withLock {
                asked.append(titles)
                if let failure { throw failure }
                return answer
            }
        }
    }
}

@MainActor
struct SeerrArrivalsTests {
    private let movie = SeerrArrivalTitle(kind: .movie, tmdbID: 969_681, title: "Spider-Man: Brand New Day", year: 2026)
    private let moving = CompanionArrival(progress: 0.55, size: 100, left: 45, speed: 13_600_000, eta: 840, phase: .moving, torrents: 1)

    private func settle(_ arrivals: SeerrArrivals, _ script: ArrivalsScript, reads: Int) async {
        for _ in 0..<100 where script.reads < reads { try? await Task.sleep(for: .milliseconds(20)) }
        try? await Task.sleep(for: .milliseconds(30))
    }

    @Test func anApprovedTitleReadsTheTorrentClientsLiveDownload() async {
        let script = ArrivalsScript()
        script.hold(["movie/969681": moving])
        let now = Date(timeIntervalSince1970: 1_000_000)
        let arrivals = SeerrArrivals(fetch: script.fetch, clock: { now })
        #expect(arrivals.fuse(.approved, title: movie) == .approved)
        await settle(arrivals, script, reads: 1)
        let fused = arrivals.fuse(.approved, title: movie)
        guard case .downloading(let progress, let eta, let transfer) = fused else { Issue.record("not downloading: \(fused)"); return }
        #expect(progress == 0.55)
        #expect(eta == now.addingTimeInterval(840))
        #expect(transfer == SeerrTransfer(phase: .moving, speed: 13_600_000))
        #expect(script.asked.first == [movie])
    }

    @Test func aDownloadThatFillsAGapIsReadApartFromTheShowsOwnAndOnlyWhileItRuns() async {
        let script = ArrivalsScript()
        script.hold(["tv/9/s1": moving, "tv/9/s2": CompanionArrival(progress: 1, size: 100, left: 0, speed: 0, eta: nil, phase: .done, torrents: 11)])
        let now = Date(timeIntervalSince1970: 1_000_000)
        let arrivals = SeerrArrivals(fetch: script.fetch, clock: { now })
        #expect(arrivals.underWay(tmdbID: 9, title: "Lost", year: 2004, seasons: [1]) == nil)
        #expect(arrivals.underWay(tmdbID: 9, title: "Lost", year: 2004, seasons: [2]) == nil)
        await settle(arrivals, script, reads: 1)
        let running = arrivals.underWay(tmdbID: 9, title: "Lost", year: 2004, seasons: [1])
        #expect(running == .downloading(progress: nil, eta: now.addingTimeInterval(840), transfer: SeerrTransfer(phase: .moving, speed: 13_600_000)))
        #expect(arrivals.underWay(tmdbID: 9, title: "Lost", year: 2004, seasons: [2]) == nil, "finished torrents bring nothing more")
    }

    @Test func titlesNotOnTheirWayAreLeftAloneAndNeverAskedAbout() async {
        let script = ArrivalsScript()
        let arrivals = SeerrArrivals(fetch: script.fetch)
        for state in [SeerrAvailability.available, .pending, .notRequested, .declined, .partiallyAvailable] {
            #expect(arrivals.fuse(state, title: movie) == state)
        }
        try? await Task.sleep(for: .milliseconds(400))
        #expect(script.reads == 0)
    }

    @Test func aTitleNoTorrentBringsKeepsSeerrsWord() async {
        let script = ArrivalsScript()
        let arrivals = SeerrArrivals(fetch: script.fetch)
        _ = arrivals.fuse(.approved, title: movie)
        await settle(arrivals, script, reads: 1)
        #expect(arrivals.fuse(.approved, title: movie) == .approved)
        #expect(arrivals.fuse(.downloading(progress: 0.2, eta: nil), title: movie) == .downloading(progress: 0.2, eta: nil))
    }

    @Test func aFailedReadDropsTheDownloadsItShowed() async {
        let script = ArrivalsScript()
        script.hold(["movie/969681": CompanionArrival(progress: 1, size: 100, left: 0, speed: 0, eta: nil, phase: .done, torrents: 1)])
        var now = Date(timeIntervalSince1970: 1_000_000)
        let arrivals = SeerrArrivals(fetch: script.fetch, clock: { now })
        _ = arrivals.fuse(.approved, title: movie)
        await settle(arrivals, script, reads: 1)
        let shown = arrivals.fuse(.approved, title: movie)
        #expect(shown.transfer != nil)
        script.fail(.unreachable)
        now = now.addingTimeInterval(SeerrArrivals.freshFor + 1)
        _ = arrivals.fuse(.approved, title: movie)
        await settle(arrivals, script, reads: 2)
        #expect(arrivals.fuse(.approved, title: movie) == .approved)
        #expect(arrivals.fuse(shown, title: movie) == .approved)
    }

    @Test func movedDownloadsAreAnnouncedByTitle() async {
        let script = ArrivalsScript()
        script.hold(["movie/969681": moving])
        let arrivals = SeerrArrivals(fetch: script.fetch)
        let heard = HeardIDs()
        let observer = NotificationCenter.default.addObserver(forName: .seerrArrivalsChanged, object: nil, queue: nil) { note in
            heard.add(SeerrArrivals.ids(in: note))
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        _ = arrivals.fuse(.approved, title: movie)
        await settle(arrivals, script, reads: 1)
        #expect(heard.ids.contains("movie/969681"))
    }

    @Test func eachPhaseSaysWhatIsHappeningInWords() {
        let at = { (phase: SeerrTransfer.Phase) in SeerrAvailability.downloading(progress: 0.4, eta: nil, transfer: SeerrTransfer(phase: phase, speed: 0)) }
        #expect(SeerrCopy.label(at(.moving)) == "Downloading 40%")
        #expect(SeerrCopy.label(at(.stalled)) == "Stalled at 40%")
        #expect(SeerrCopy.label(at(.paused)) == "Paused at 40%")
        #expect(SeerrCopy.label(at(.done)) == "Downloaded")
        #expect(SeerrCopy.label(at(.queued)) == "Queued")
        #expect(SeerrCopy.detail(at(.done)) == "Waiting for your server to add it")
        #expect(SeerrCopy.detail(at(.stalled)) == "Nobody is sending it right now")
        let now = Date()
        let fast = SeerrAvailability.downloading(progress: 0.5, eta: now.addingTimeInterval(900), transfer: SeerrTransfer(phase: .moving, speed: 13_600_000))
        let line = SeerrCopy.detail(fast, now: now) ?? ""
        #expect(line.hasPrefix("13.6 MB/s · Ready"))
        #expect(DiscoveryCopy.badge(.inSeerr(at(.stalled))) == "Stalled at 40%")
        #expect(DiscoveryCopy.badge(.inSeerr(at(.moving))) == "40%")
    }

    @Test func theServersPageSaysWhereDownloadsComeFromOrWhatToDo() {
        let server = CompanionServer(name: "arch", hosts: [], fingerprint: "ab", token: "", deviceID: "d")
        let hello = CompanionHello(protocolVersion: 1, name: "arch", version: "0.13.0", fingerprint: "ab", brain: false, plexMachineIdentifier: nil, sports: nil, addresses: nil, awaitingOwner: nil)
        func page(_ downloads: CompanionDownloads?) -> CrucibleServerOverview {
            CrucibleServerOverview(server: server, hello: hello, overview: CompanionOverview(started: 0, owner: true, device: "d", downloads: downloads))
        }
        let on = page(CompanionDownloads(state: .on, client: "qBittorrent v5.3.1"))
        #expect(on.features.first { $0.id == "downloads" }?.isOn == true)
        #expect(on.details().first { $0.id == "downloads" }?.value == "qBittorrent v5.3.1")
        let missing = page(CompanionDownloads(state: .missing))
        #expect(missing.features.first { $0.id == "downloads" }?.isOn == false)
        #expect(missing.details().first { $0.id == "downloads" }?.value.contains("crucible-server downloads") == true)
        #expect(page(nil).features.allSatisfy { $0.id != "downloads" })
    }

    @Test func theServersOverviewDecodesDownloadsAndToleratesStatesItDoesNotKnow() throws {
        let known = try JSONDecoder().decode(CompanionOverview.self, from: Data(#"{"started":1,"owner":true,"device":"d","recaps":0,"events":0,"cards":0,"downloads":{"state":"signIn"}}"#.utf8))
        #expect(known.downloads == CompanionDownloads(state: .signIn))
        let unknown = try JSONDecoder().decode(CompanionDownloads.self, from: Data(#"{"state":"later"}"#.utf8))
        #expect(unknown.state == .missing)
    }
}

private final class HeardIDs: @unchecked Sendable {
    private let lock = NSLock()
    private var heard = Set<String>()
    func add(_ ids: Set<String>) { lock.withLock { heard.formUnion(ids) } }
    var ids: Set<String> { lock.withLock { heard } }
}
