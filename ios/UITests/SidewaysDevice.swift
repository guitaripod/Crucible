import XCTest

/// Makes an iPad simulator ready for captures that are not made by a UI test, and leaves it so: every app over the whole screen, without the
/// handle a window has in its corner, and the iPad on its side. simctl can do neither, and an iPad app cannot turn itself. Runs only with
/// `CRUCIBLE_TURN=1` (`marketing/shots/turn-ipad.sh`).
@MainActor
final class SidewaysDevice: XCTestCase {
    override func setUp() async throws {
        continueAfterFailure = false
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CRUCIBLE_TURN"] == "1", "for captures only")
    }

    func testAppsFillTheScreen() throws {
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "only an iPad has windows")
        XCUIDevice.shared.orientation = .landscapeLeft
        let settings = XCUIApplication(bundleIdentifier: "com.apple.Preferences")
        settings.launch()
        let page = settings.staticTexts["Multitasking & Gestures"].firstMatch
        for _ in 0..<4 where !page.waitForExistence(timeout: 5) || !page.isHittable { settings.collectionViews.firstMatch.swipeUp() }
        page.tap()
        let choice = settings.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Full Screen Apps'")).firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 15), "Settings offers no Full Screen Apps")
        choice.tap()
        IOSTest.settle(3)
        IOSTest.capture("full-screen-apps", in: self)
        settings.terminate()
    }

    func testStaysInLandscape() {
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        XCTAssertEqual(XCUIDevice.shared.orientation, .landscapeLeft)
    }
}
