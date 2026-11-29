import Foundation
import Testing
@testable import CrucibleCore

struct ReturnRuleTests {
    private let wentAway = Date(timeIntervalSince1970: 1_795_000_000)

    private func verdict(offset: Double = 0, watched: Bool = false, viewedAfter: TimeInterval? = nil) -> ReturnVerdict {
        ReturnRule.verdict(
            snapshot: 960,
            awaySince: wentAway,
            serverOffsetSecs: offset,
            serverWatched: watched,
            serverViewedAt: viewedAfter.map { wentAway.addingTimeInterval($0) }
        )
    }

    @Test func anEpisodeFinishedOnAnotherClientOvernightClosesThePlayer() {
        #expect(verdict(watched: true, viewedAfter: 15 * 3600) == .finishedElsewhere)
    }

    @Test func aFinishWithALeftoverPositionStillCountsAsFinished() {
        #expect(verdict(offset: 1840, watched: true, viewedAfter: 15 * 3600) == .finishedElsewhere)
    }

    @Test func aRewatchOfAnEpisodeFinishedBeforeTheBreakStays() {
        #expect(verdict(offset: 960, watched: true, viewedAfter: -7 * 24 * 3600) == .stay)
    }

    @Test func aFinishThisPlayerMadeAsItWentAwayStays() {
        #expect(verdict(watched: true, viewedAfter: 30) == .stay)
    }

    @Test func aWatchedItemWithNoViewingDateStays() {
        #expect(verdict(watched: true) == .stay)
    }

    @Test func anotherClientWatchingOnMovesThePlayer() {
        #expect(verdict(offset: 1500, viewedAfter: 15 * 3600) == .follow(1500))
    }

    @Test func aServerAtOrBehindTheSnapshotLeavesThePlayer() {
        #expect(verdict(offset: 961) == .stay)
        #expect(verdict(offset: 400) == .stay)
    }
}
