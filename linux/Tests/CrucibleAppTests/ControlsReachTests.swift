@testable import CrucibleApp
import Testing

/// Settings' Show Controls: from how far up the picture the pointer brings the player's controls.
struct ControlsReachTests {
    @Test func theLowerQuarterIsTheStandardAndStopsAtItsEdge() {
        #expect(ControlsReach.standard == .lower25)
        #expect(!ControlsReach.lower25.contains(y: 1619, height: 2160, controlsTop: 1900))
        #expect(ControlsReach.lower25.contains(y: 1620, height: 2160, controlsTop: 1900))
    }

    @Test func theControlsAreInReachWhereTheyStandHigherThanIt() {
        #expect(ControlsReach.lower15.contains(y: 250, height: 400, controlsTop: 240))
        #expect(!ControlsReach.lower15.contains(y: 239, height: 400, controlsTop: 240))
    }

    @Test func anywhereReachesTheTop() {
        #expect(ControlsReach.anywhere.contains(y: 0, height: 2160, controlsTop: 1900))
    }

    @Test(arguments: ControlsReach.allCases) func theFootIsAlwaysInReach(_ reach: ControlsReach) {
        #expect(reach.contains(y: 1080, height: 1080, controlsTop: 900))
    }
}
