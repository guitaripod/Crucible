import Foundation
import Testing
@testable import CrucibleCore

@MainActor
struct DemoCrucibleServerTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private var overview: CrucibleServerOverview {
        DemoCrucibleServer.overview(deviceName: "Hallway", platform: "ios", now: now)
    }

    @Test func theStandInAnswersReadyWithEveryFeatureOn() {
        let overview = overview
        #expect(overview.answers)
        #expect(overview.features.map(\.id) == ["skips", "recaps", "sports", "downloads"])
        #expect(overview.features.map(\.isOn) == [true, true, true, true])
        let card = ServerCard(overview)
        #expect(card.health == .ready)
        #expect(card.status == CompanionCopy.status(CompanionBrain(model: "gemma4-12b", reachable: true)))
        #expect(card.tallies == ["7 \(ServerOverviewCopy.recapsWritten)"])
    }

    @Test func itsTalliesCountWhatTheDemoLibraryHolds() {
        let stats = overview.stats
        #expect(stats.map(\.id) == ["recaps", "cards", "events", "files"])
        #expect(stats.map(\.value) == [7, 1, 1, 1])
    }

    @Test func thisDeviceLeadsThePairedOnesAndNoneCanBeUnpaired() {
        let overview = overview
        #expect(overview.sortedDevices.map(\.name) == ["Hallway", "Living Room", "Study"])
        #expect(overview.deviceDetail(overview.sortedDevices[0], now: now).hasSuffix(ServerOverviewCopy.thisDevice))
        let others = overview.devices.filter { $0.id != overview.thisDevice }
        #expect(others.count == 2)
        #expect(others.map(overview.canRemove) == [false, false])
    }

    @Test func itsDetailsNameNoAddressToReach() {
        let details = overview.details(now: now)
        #expect(details.map(\.id) == ["version", "uptime", "model", "modelPlace", "downloads", "fingerprint"])
        let uptime = details.first { $0.id == "uptime" }?.value
        #expect(uptime == ServerOverviewCopy.runningFor(since: now.addingTimeInterval(-3 * 86_400 - 5 * 3600), now: now))
    }

    @Test func nothingOfItShowsOutsideTheDemo() {
        #expect(!DemoCrucibleServer.isShown)
        #expect(DemoCrucibleServer.shownName == nil)
        #expect(DemoCrucibleServer.fightNight == nil)
    }
}
