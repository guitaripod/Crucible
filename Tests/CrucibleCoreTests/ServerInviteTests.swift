import Foundation
import Testing
@testable import CrucibleCore

@Suite struct ServerInviteTests {
    private let then = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func onlyTheOwnerWithoutAServerIsInvited() {
        #expect(ServerInvite.due(.show, isPaired: false, isOwner: true, isDemo: false, dismissed: false, firstChance: nil) != nil)
        #expect(ServerInvite.due(.show, isPaired: true, isOwner: true, isDemo: false, dismissed: false, firstChance: nil) == nil)
        #expect(ServerInvite.due(.show, isPaired: false, isOwner: false, isDemo: false, dismissed: false, firstChance: nil) == nil)
        #expect(ServerInvite.due(.show, isPaired: false, isOwner: true, isDemo: true, dismissed: false, firstChance: nil) == nil)
        #expect(ServerInvite.due(.video, isPaired: false, isOwner: true, isDemo: false, dismissed: true, firstChance: nil) == nil)
    }

    @Test func homeWaitsTwoDaysFromItsFirstChance() {
        #expect(ServerInvite.due(.home, isPaired: false, isOwner: true, isDemo: false, dismissed: false, firstChance: nil, now: then) == nil)
        #expect(ServerInvite.due(.home, isPaired: false, isOwner: true, isDemo: false, dismissed: false, firstChance: then, now: then.addingTimeInterval(3600)) == nil)
        #expect(ServerInvite.due(.home, isPaired: false, isOwner: true, isDemo: false, dismissed: false, firstChance: then, now: then.addingTimeInterval(ServerInvite.homeWait)) != nil)
    }

    @Test func eachPlaceLeadsWithWhatItWouldShowThere() {
        #expect(ServerInvite(.show).benefits.first == .recaps)
        #expect(ServerInvite(.video).benefits == [.research, .fightCards])
        #expect(ServerInvite(.home).benefits.count == 4)
        #expect(Set(ServerInvite.Place.allCases.map { ServerInvite($0).title }).count == 3)
    }

    @Test func notNowPutsOnePlaceAwayAndKeepsTheOthers() throws {
        let defaults = try #require(UserDefaults(suiteName: "ServerInviteTests.\(UUID().uuidString)"))
        let ledger = ServerInviteLedger(defaults: defaults)
        #expect(!ledger.isDismissed(.show))
        ledger.dismiss(.show)
        #expect(ledger.isDismissed(.show) && !ledger.isDismissed(.video) && !ledger.isDismissed(.home))
        #expect(ledger.firstChance == nil)
        ledger.noteFirstChance(now: then)
        ledger.noteFirstChance(now: then.addingTimeInterval(99))
        #expect(ledger.firstChance == then)
    }

    @Test func onlyVideosPlexKnowsNothingAboutSuitTheVideoCard() {
        #expect(ServerInvite.suits(DetailFixtures.item(["ratingKey": "1", "type": "movie", "title": "UFC.300.mkv", "guid": "local://1"])))
        #expect(!ServerInvite.suits(DetailFixtures.item(["ratingKey": "2", "type": "movie", "title": "Halcyon", "guid": "plex://movie/abc"])))
        #expect(!ServerInvite.suits(DetailFixtures.item(["ratingKey": "3", "type": "episode", "title": "Pilot", "guid": "local://3"])))
    }
}
