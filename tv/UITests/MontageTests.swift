import XCTest

/// A title's scenes on its own card: they play while focus rests on it, and the artwork is back once focus moves on.
@MainActor
final class MontageTests: TVTestCase {
    func testTheFocusedCardPlaysScenesFromItsTitle() {
        let app = AppNavigation.launchHome()
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: AppNavigation.homeCardPrefix), "focus never reached a card")
        for index in 1...6 {
            TVTest.settle(1.1)
            TVTest.capture("0\(index)-scenes", in: self)
        }
        let first = AppNavigation.focusedIdentifier(app)
        TVTest.remote.press(.right)
        TVTest.settle(0.4)
        XCTAssertNotEqual(AppNavigation.focusedIdentifier(app), first)
        TVTest.capture("07-moved-on", in: self)
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "home.card.recentlyAdded", limit: 8), "focus never reached Recently Added")
        TVTest.settle(3)
        TVTest.capture("08-poster", in: self)
    }
}
