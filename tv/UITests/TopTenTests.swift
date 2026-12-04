import XCTest

/// Top 10 on Your Server on Apple TV Home. With `MOCK_HOUSEHOLD=1` three more people watch: The Salt Road holds first place,
/// Halcyon rises three places to second and Low Tide is new at sixth. Without it the server has one viewer, and the shelf stays
/// off Home.
@MainActor
final class TopTenTests: TVTestCase {
    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        AppNavigation.element(app, identifier)
    }

    func testTheHouseholdsWeekIsAShelfOfNumberedPosters() {
        let app = AppNavigation.launchHome(mock: ["MOCK_HOUSEHOLD": "1"])
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "home.top10.", limit: 12), "focus never reached the Top 10 shelf")
        XCTAssertTrue(AppNavigation.move(app, .left, untilFocusHasPrefix: "home.top10.1", limit: 10))
        XCTAssertTrue(app.staticTexts["Top 10 on Marcus-PC"].exists, "the shelf is named after the server")
        let first = element(app, "home.top10.1")
        XCTAssertTrue(first.label.hasPrefix("Number 1, The Salt Road"), first.label)
        XCTAssertTrue(first.label.hasSuffix("Same place as last week"), first.label)
        let second = element(app, "home.top10.2")
        XCTAssertTrue(second.label.hasPrefix("Number 2, Halcyon") && second.label.hasSuffix("Up 3 places"), second.label)
        TVTest.settle(1)
        TVTest.capture("01-top-ten", in: self)

        XCTAssertTrue(AppNavigation.move(app, .right, untilFocusHasPrefix: "home.top10.10", limit: 12), "the shelf runs to tenth place")
        XCTAssertTrue(element(app, "home.top10.10").label.hasPrefix("Number 10, "), element(app, "home.top10.10").label)
        TVTest.settle(1)
        TVTest.capture("02-tenth", in: self)

        XCTAssertTrue(AppNavigation.move(app, .left, untilFocusHasPrefix: "home.top10.6", limit: 6))
        let sixth = element(app, "home.top10.6")
        XCTAssertTrue(sixth.label.hasPrefix("Number 6, Low Tide") && sixth.label.hasSuffix("New this week"), sixth.label)
        TVTest.remote.press(.select)
        let heading = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Low Tide'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 15), "selecting a place opens its title")
        XCTAssertFalse(sixth.isHittable, "the title's page replaced Home")
        TVTest.capture("03-opened", in: self)
    }

    func testAServerWithOneViewerHasNoTopTenShelf() {
        let app = AppNavigation.launchHome()
        _ = AppNavigation.move(app, .down, untilFocusHasPrefix: "home.top10.", limit: 10)
        XCTAssertFalse(element(app, "home.top10.1").exists, "a board of one person's plays is not shown")
        XCTAssertFalse(app.staticTexts["Top 10 on Marcus-PC"].exists)
    }
}
