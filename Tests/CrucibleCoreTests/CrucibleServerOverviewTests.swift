import Foundation
import Testing
@testable import CrucibleCore

struct CrucibleServerOverviewTests {
    private let server = CompanionServer(name: "arch", hosts: ["192.168.1.2:32500"], fingerprint: "AB", token: "t", deviceID: "me", plexMachineIdentifier: nil)

    private func hello() throws -> CompanionHello {
        let json = """
        {"protocol": 1, "name": "arch", "version": "0.9.0", "fingerprint": "3fa1b2c3d4e5f60718293a4b5c6d7e8f", "brain": true,
         "plexMachineIdentifier": "m", "sports": true, "addresses": ["192.168.1.2:32500", "100.64.0.2:32500"]}
        """
        return try JSONDecoder().decode(CompanionHello.self, from: Data(json.utf8))
    }

    private func devices() throws -> [CompanionDevice] {
        let json = """
        {"devices": [{"id": "tv", "name": "Living Room", "platform": "tvos", "created": 1, "lastSeen": 1000},
                     {"id": "me", "name": "arch", "platform": "linux", "created": 2, "lastSeen": 900},
                     {"id": "phone", "name": "iPhone Air", "platform": "ios", "created": 3, "lastSeen": 2000}]}
        """
        return try JSONDecoder().decode(CompanionDevices.self, from: Data(json.utf8)).devices
    }

    @Test func decodesTheServersOverview() throws {
        let json = #"{"started": 1796400000, "owner": true, "device": "me", "recaps": 41, "events": 12, "cards": 3, "port": 32500}"#
        let overview = try JSONDecoder().decode(CompanionOverview.self, from: Data(json.utf8))
        #expect(overview == CompanionOverview(started: 1_796_400_000, owner: true, device: "me", recaps: 41, events: 12, cards: 3, port: 32500))
    }

    @Test func listsThisDeviceFirstThenTheMostRecentlySeen() throws {
        let overview = CrucibleServerOverview(server: server, devices: try devices())
        #expect(overview.sortedDevices.map(\.id) == ["me", "phone", "tv"])
    }

    @Test func onlyTheOwnerUnpairsOtherDevices() throws {
        let all = try devices()
        var overview = CrucibleServerOverview(server: server, overview: CompanionOverview(started: 0, owner: false, device: "me"), devices: all)
        #expect(overview.canRemove(all[1]))
        #expect(!overview.canRemove(all[0]))
        overview.overview?.owner = true
        #expect(overview.canRemove(all[0]))
    }

    @Test func namesEachDeviceByKindAndWhenItWasSeen() throws {
        let all = try devices()
        let overview = CrucibleServerOverview(server: server, devices: all)
        #expect(overview.deviceDetail(all[1]) == "Linux · \(ServerOverviewCopy.thisDevice)")
        #expect(overview.deviceDetail(all[0], now: Date(timeIntervalSince1970: 1000 + 300)).hasPrefix("Apple TV · "))
        #expect(all.map(\.symbol) == ["appletv", "desktopcomputer", "iphone"])
    }

    @Test func talliesOnlyWhatTheServerKeeps() throws {
        let tallies = CompanionOverview(started: 0, owner: true, device: "me", recaps: 41, events: 0, cards: 0)
        let plain = CrucibleServerOverview(server: server, overview: tallies, devices: try devices())
        #expect(plain.stats.map(\.id) == ["recaps"])
        #expect(plain.stats.first?.value == 41)
        var withCards = tallies
        withCards.cards = 2
        #expect(CrucibleServerOverview(server: server, overview: withCards).stats.map(\.id) == ["recaps", "cards", "events"])
        #expect(CrucibleServerOverview(server: server).stats.isEmpty)
    }

    @Test func describesTheServerAndWhereItsModelRuns() throws {
        let now = Date(timeIntervalSince1970: 1_796_400_000 + 3 * 86_400 + 100)
        var overview = CrucibleServerOverview(server: server, hello: try hello(), brain: CompanionBrain(model: "bolt", reachable: true),
                                              overview: CompanionOverview(started: 1_796_400_000, owner: true, device: "me"))
        let details = overview.details(now: now)
        #expect(details.map(\.id) == ["version", "uptime", "model", "modelPlace", "addresses", "fingerprint"])
        #expect(details[0].value == "0.9.0")
        #expect(details[1].value.contains("3"))
        #expect(details[3].value == ServerOverviewCopy.ownHardware)
        #expect(details[4].value == "192.168.1.2:32500\n100.64.0.2:32500")
        #expect(details[5].value == "3f:a1:b2:c3:d4:e5:f6:07…")
        overview.brain = CompanionBrain(model: nil, reachable: false)
        #expect(overview.details(now: now).map(\.id) == ["version", "uptime", "model", "addresses", "fingerprint"])
        overview.brain = CompanionBrain(model: "flash", reachable: true, outside: "openrouter.ai")
        #expect(overview.details(now: now).first { $0.id == "modelPlace" }?.value == "openrouter.ai")
    }

    @Test func turnsRecapsOnOnlyWithAModel() throws {
        var overview = CrucibleServerOverview(server: server, hello: try hello(), brain: CompanionBrain(model: nil, reachable: false))
        #expect(overview.features.map(\.isOn) == [true, false, false])
        overview.brain = CompanionBrain(model: "bolt", reachable: true)
        #expect(overview.features.map(\.isOn) == [true, true, false])
        #expect(CrucibleServerOverview(server: server).features.isEmpty)
    }

    @Test func shortensOnlyLargeTallies() {
        let small = CrucibleServerOverview.Stat(id: "a", value: 4_210, label: "", symbol: "")
        let large = CrucibleServerOverview.Stat(id: "a", value: 12_345, label: "", symbol: "")
        #expect(small.formattedValue.filter(\.isNumber) == "4210")
        #expect(large.formattedValue.count < 6)
    }

    @Test func saysHowLongTheServerHasRun() {
        let start = Date(timeIntervalSince1970: 0)
        #expect(ServerOverviewCopy.runningFor(since: start, now: Date(timeIntervalSince1970: 86_400 * 1.5)) == ServerOverviewCopy.runningFor(since: start, now: Date(timeIntervalSince1970: 86_400)))
        #expect(ServerOverviewCopy.runningFor(since: start, now: Date(timeIntervalSince1970: 86_400 * 4)).contains("4"))
        #expect(ServerOverviewCopy.runningFor(since: start, now: Date(timeIntervalSince1970: 7_500)).contains("2"))
    }

    @Test func statusSaysWhyTheServerIsSilent() {
        #expect(CrucibleServerOverview(server: server, failure: .unreachable).status == CompanionError.unreachable.message)
        #expect(!CrucibleServerOverview(server: server, failure: .unreachable).answers)
        #expect(CrucibleServerOverview(server: server).status == CompanionCopy.checking)
    }
}
