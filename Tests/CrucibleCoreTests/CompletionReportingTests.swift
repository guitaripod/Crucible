import Foundation
import Testing
@testable import CrucibleCore

struct CompletionReportingTests {
    @Test func aLoopPassPastThePlayedThresholdIsReportedBelowIt() {
        let duration = 69.102
        let capped = CompletionReporting.capped(63.263, durationSecs: duration, creditsStartSecs: nil)
        #expect(capped == duration * CompletionReporting.playedThreshold - CompletionReporting.margin)
        #expect(capped / duration < 0.90)
    }

    @Test func aLoopPassBeforeTheThresholdKeepsItsPlace() {
        #expect(CompletionReporting.capped(53.253, durationSecs: 69.102, creditsStartSecs: nil) == 53.253)
    }

    @Test func theFirstCreditsMarkerCapsEarlierThanTheThreshold() {
        #expect(CompletionReporting.capped(1_900, durationSecs: 7_200, creditsStartSecs: 1_800) == 1_799)
    }

    @Test func withoutADurationOrMarkersNothingIsCapped() {
        #expect(CompletionReporting.capped(6_800, durationSecs: 0, creditsStartSecs: nil) == 6_800)
    }

    @Test func aTitleShorterThanTheMarginNeverReportsBelowZero() {
        #expect(CompletionReporting.capped(0.9, durationSecs: 1, creditsStartSecs: nil) == 0)
    }

    @Test func aLongEpisodeWithoutCreditsFiveMinutesFromTheEndStaysUnderTheServersPoint() {
        let duration = 3_158.38
        let reported = CompletionReporting.position(2_849, durationSecs: duration, creditsStartSecs: nil)
        #expect(reported / duration < CompletionReporting.playedThreshold)
    }

    @Test func aFinishedEpisodeReportsItsRealPosition() {
        #expect(CompletionReporting.position(3_010, durationSecs: 3_158.38, creditsStartSecs: nil) == 3_010)
        #expect(CompletionReporting.position(1_805, durationSecs: 2_400, creditsStartSecs: 1_800) == 1_805)
    }

    @Test func anUnfinishedResumePointIsHeldUnderTheServersPoint() {
        let point = ResumePoint(server: "s", ratingKey: "e", positionSecs: 2_849, durationSecs: 3_158.38, savedAt: Date())
        #expect(point.reportSecs / point.durationSecs < CompletionReporting.playedThreshold)
        let finished = ResumePoint(server: "s", ratingKey: "e", positionSecs: 3_010, durationSecs: 3_158.38, savedAt: Date(), finished: true)
        #expect(finished.reportSecs == 3_158.38)
    }
}
