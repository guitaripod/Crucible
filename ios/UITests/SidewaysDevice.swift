import XCTest

/// Turns an iPad simulator on its side and leaves it there, for captures that are not made by a UI test: simctl cannot turn a device, and
/// an iPad app cannot turn itself. Runs only with `CRUCIBLE_TURN=1` (`marketing/shots/turn-ipad.sh`).
@MainActor
final class SidewaysDevice: XCTestCase {
    func testStaysInLandscape() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CRUCIBLE_TURN"] == "1", "for captures only")
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        XCTAssertEqual(XCUIDevice.shared.orientation, .landscapeLeft)
    }
}
