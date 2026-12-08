import Foundation
import Testing
@testable import CrucibleCore

struct LoopReportingTests {
    @Test func aLoopPassPastThePlayedThresholdIsReportedBelowIt() {
        let duration = 69.102
        let capped = LoopReporting.position(63.263, durationSecs: duration, creditsStartSecs: nil)
        #expect(capped == duration * LoopReporting.playedThreshold - LoopReporting.margin)
        #expect(capped / duration < 0.90)
    }

    @Test func aLoopPassBeforeTheThresholdKeepsItsPlace() {
        #expect(LoopReporting.position(53.253, durationSecs: 69.102, creditsStartSecs: nil) == 53.253)
    }

    @Test func theFirstCreditsMarkerCapsEarlierThanTheThreshold() {
        let capped = LoopReporting.position(1_900, durationSecs: 7_200, creditsStartSecs: 1_800)
        #expect(capped == 1_799)
    }

    @Test func withoutADurationOrMarkersNothingIsCapped() {
        #expect(LoopReporting.position(6_800, durationSecs: 0, creditsStartSecs: nil) == 6_800)
    }

    @Test func aTitleShorterThanTheMarginNeverReportsBelowZero() {
        #expect(LoopReporting.position(0.9, durationSecs: 1, creditsStartSecs: nil) == 0)
    }
}
