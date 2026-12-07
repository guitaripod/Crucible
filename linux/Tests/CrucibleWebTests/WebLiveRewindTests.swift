import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebLiveRewindTests {
    private func time(_ seconds: Double) -> Date {
        Date(timeIntervalSince1970: 1_700_000_000 + seconds)
    }

    private func expectBehind(_ shown: Double, _ expected: Double) {
        #expect(abs(shown - expected) < 0.000_1, "\(shown) instead of \(expected)")
    }

    @Test func aFreshValueIsLive() {
        let rewind = WebLiveRewind()
        #expect(rewind.behind == 0)
        #expect(rewind.pausedAt == nil)
        #expect(rewind.shownBehind(at: time(0)) == 0)
        #expect(rewind.shownBehind(at: time(500)) == 0)
    }

    @Test func aPauseIsShownWhileItLastsAndKeptAfterIt() {
        var rewind = WebLiveRewind()
        rewind.tick(paused: true, at: time(0))
        expectBehind(rewind.shownBehind(at: time(20)), 20)
        #expect(rewind.behind == 0)

        rewind.tick(paused: false, at: time(20))
        #expect(rewind.behind == 20)
        #expect(rewind.pausedAt == nil)
        expectBehind(rewind.shownBehind(at: time(40)), 20)
        expectBehind(rewind.shownBehind(at: time(400)), 20)
    }

    @Test func tickingWhilePausedDoesNotCountTheSameTimeTwice() {
        var rewind = WebLiveRewind()
        rewind.tick(paused: true, at: time(0))
        rewind.tick(paused: true, at: time(10))
        expectBehind(rewind.shownBehind(at: time(10)), 10)

        rewind.tick(paused: true, at: time(25))
        expectBehind(rewind.shownBehind(at: time(25)), 25)

        rewind.tick(paused: false, at: time(25))
        #expect(rewind.behind == 25)
        expectBehind(rewind.shownBehind(at: time(90)), 25)
    }

    @Test func seekingBackWhileLivePutsPlaybackBehindIt() {
        var rewind = WebLiveRewind()
        rewind.seek(by: -10)
        #expect(rewind.behind == 10)
        expectBehind(rewind.shownBehind(at: time(5)), 10)
        expectBehind(rewind.shownBehind(at: time(50)), 10)
    }

    @Test func seekingForwardMovesTheCountTowardsLive() {
        var rewind = WebLiveRewind(behind: 25)
        rewind.seek(by: 10)
        #expect(rewind.behind == 15)
        expectBehind(rewind.shownBehind(at: time(5)), 15)
    }

    @Test func seekingPastLiveStopsAtIt() {
        var rewind = WebLiveRewind(behind: 10)
        rewind.seek(by: 100)
        #expect(rewind.behind == 0)
        #expect(rewind.shownBehind(at: time(10)) == 0)

        rewind.seek(by: -10)
        rewind.seek(by: 10)
        #expect(rewind.behind == 0)
    }

    @Test func aSeekWhilePausedAddsToThePauseUnderWay() {
        var rewind = WebLiveRewind(behind: 5)
        rewind.tick(paused: true, at: time(0))
        rewind.seek(by: -10)
        #expect(rewind.behind == 15)
        #expect(rewind.pausedAt == time(0))
        expectBehind(rewind.shownBehind(at: time(10)), 25)

        rewind.tick(paused: false, at: time(10))
        #expect(rewind.behind == 25)
        #expect(rewind.pausedAt == nil)
        expectBehind(rewind.shownBehind(at: time(20)), 25)
    }

    @Test func returningLiveClearsTheCountAndThePause() {
        var rewind = WebLiveRewind(behind: 30)
        rewind.tick(paused: true, at: time(0))
        rewind.returnedLive()
        #expect(rewind.behind == 0)
        #expect(rewind.pausedAt == nil)
        #expect(rewind.shownBehind(at: time(60)) == 0)

        rewind.tick(paused: false, at: time(60))
        #expect(rewind.behind == 0)
        #expect(rewind.shownBehind(at: time(120)) == 0)

        rewind.tick(paused: true, at: time(120))
        expectBehind(rewind.shownBehind(at: time(125)), 5)
    }

    @Test func aSeekThatIsNotANumberChangesNothing() {
        var rewind = WebLiveRewind(behind: 12)
        for value in [Double.nan, .infinity, -Double.infinity, 0, -0.0] {
            rewind.seek(by: value)
            #expect(rewind.behind == 12)
        }
        expectBehind(rewind.shownBehind(at: time(5)), 12)
    }

    @Test func aClockThatWentBackwardsAddsNothing() {
        var rewind = WebLiveRewind(behind: 4)
        rewind.tick(paused: true, at: time(30))
        expectBehind(rewind.shownBehind(at: time(10)), 4)

        rewind.tick(paused: false, at: time(5))
        #expect(rewind.behind == 4)
        #expect(rewind.pausedAt == nil)
        expectBehind(rewind.shownBehind(at: time(50)), 4)
    }

    @Test func anInitialCountBelowZeroOrNotANumberStartsAtZero() {
        #expect(WebLiveRewind(behind: -12).behind == 0)
        #expect(WebLiveRewind(behind: .nan).behind == 0)
        #expect(WebLiveRewind(behind: .infinity).behind == 0)
        #expect(WebLiveRewind(behind: -Double.infinity).behind == 0)
        #expect(WebLiveRewind(behind: 8).behind == 8)
    }
}
