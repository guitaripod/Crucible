import XCTest

/// Drives the Statistics redesign in the built-in demo: the vitals band, the guided path, and One View
/// with its module switches and shapes.
@MainActor
final class StatsExperienceUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func dismissSystemPrompts() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let deny = springboard.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Don'")).firstMatch
        for _ in 0..<3 where deny.waitForExistence(timeout: 4) {
            if deny.isHittable { deny.tap() }
        }
    }

    private func openTab(_ app: XCUIApplication, _ name: String) -> Bool {
        for _ in 0..<4 {
            let button = app.buttons.matching(NSPredicate(format: "label == %@", name)).firstMatch
            if button.exists, button.isHittable {
                button.tap()
                return true
            }
            let next = app.buttons["Next Page"]
            guard next.exists, next.isHittable else { break }
            next.tap()
            IOSTest.settle(0.5)
        }
        return false
    }

    private func openStatistics(_ app: XCUIApplication) {
        XCTAssertTrue(openTab(app, "You"), "the You tab never appeared")
        let row = IOSTest.element(app, "you.statistics")
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the You tab has no Statistics row")
        row.tap()
        XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 20), "Statistics never opened")
        IOSTest.settle(8)
    }

    func testDashboardJourneyAndOneView() {
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_DEMO": "pro", "CRUCIBLE_NO_PROMPTS": "1"])
        dismissSystemPrompts()
        openStatistics(app)
        IOSTest.capture("01-statistics-top", in: self)

        let path = IOSTest.element(app, "stats.path")
        XCTAssertTrue(path.waitForExistence(timeout: 20), "the guided path card is missing")
        IOSTest.capture("02-path-card", in: self)
        path.tap()

        let next = IOSTest.element(app, "journey.next")
        XCTAssertTrue(next.waitForExistence(timeout: 15), "the journey never opened")
        IOSTest.settle(1)
        IOSTest.capture("03-journey-first", in: self)
        next.tap()
        IOSTest.settle(1)
        next.tap()
        IOSTest.settle(1)
        IOSTest.capture("04-journey-third", in: self)
        IOSTest.element(app, "journey.close").tap()
        IOSTest.settle(1)

        let oneView = IOSTest.element(app, "stats.oneView")
        XCTAssertTrue(oneView.waitForExistence(timeout: 15), "the One View button is missing")
        oneView.tap()

        let preview = IOSTest.element(app, "oneView.preview")
        XCTAssertTrue(preview.waitForExistence(timeout: 30), "One View never showed its preview")
        let segmented = app.segmentedControls.firstMatch
        XCTAssertTrue(segmented.waitForExistence(timeout: 10), "One View has no shape control")
        segmented.buttons["Portrait"].tap()
        IOSTest.settle(2)
        IOSTest.capture("05-one-view", in: self)

        let libraries = IOSTest.element(app, "oneView.module.libraries")
        if libraries.waitForExistence(timeout: 5), libraries.isHittable { libraries.tap() }
        IOSTest.settle(1)
        segmented.buttons["Square"].tap()
        IOSTest.settle(2)
        IOSTest.capture("06-one-view-square", in: self)
        assertARowFlipsItsBlock(app)
        assertPresetsAndResetMoveTheBlocks(app)
        XCTAssertTrue(app.state == .runningForeground, "the app left the foreground in One View")
        IOSTest.element(app, "oneView.close").tap()
        IOSTest.settle(1)
        XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 10), "One View never closed back to Statistics")
    }

    /// A block's words and its switch both answer, and a tap on the switch itself flips it once.
    private func assertARowFlipsItsBlock(_ app: XCUIApplication) {
        let vitals = IOSTest.element(app, "oneView.module.vitals")
        let share = IOSTest.element(app, "oneView.share")
        for _ in 0..<8 where !(vitals.exists && vitals.isHittable && vitals.frame.maxY < share.frame.minY - 8) {
            app.swipeUp(velocity: .slow)
            IOSTest.settle(0.5)
        }
        XCTAssertTrue(vitals.isHittable, "the Vitals switch never came into reach")
        let title = app.staticTexts["Vitals"].firstMatch
        XCTAssertTrue(title.exists, "the Vitals row lost its title")

        let beforeRow = vitals.value as? String
        title.tap()
        IOSTest.settle(1)
        XCTAssertNotEqual(vitals.value as? String, beforeRow, "a tap on the Vitals row did not flip its switch")

        let beforeSwitch = vitals.value as? String
        vitals.tap()
        IOSTest.settle(1)
        XCTAssertNotEqual(vitals.value as? String, beforeSwitch, "a tap on the Vitals switch did not flip it")
    }

    /// Essentials keeps only the short card, Everything turns every block back on, and Reset returns to
    /// the range's defaults and then rests disabled until something changes again.
    private func assertPresetsAndResetMoveTheBlocks(_ app: XCUIApplication) {
        let taste = IOSTest.element(app, "oneView.module.taste")
        let essentials = IOSTest.element(app, "oneView.preset.essentials")
        let everything = IOSTest.element(app, "oneView.preset.everything")
        let reset = IOSTest.element(app, "oneView.reset")
        XCTAssertTrue(essentials.waitForExistence(timeout: 5), "the Essentials preset is missing")

        essentials.tap()
        IOSTest.settle(1)
        XCTAssertEqual(taste.value as? String, "0", "Essentials left Taste on")
        XCTAssertTrue(essentials.isSelected, "Essentials did not show itself as the current pick")
        XCTAssertTrue(reset.isEnabled, "Reset stayed disabled after a change")

        everything.tap()
        IOSTest.settle(1)
        XCTAssertEqual(taste.value as? String, "1", "Everything did not turn Taste back on")

        essentials.tap()
        IOSTest.settle(1)
        reset.tap()
        IOSTest.settle(1)
        XCTAssertFalse(reset.isEnabled, "Reset is still enabled after resetting")
        XCTAssertTrue(app.segmentedControls.firstMatch.buttons["Portrait"].isSelected, "Reset did not return to Portrait")
    }

    func testComingFromTheYearCardOpensTheYear() {
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_DEMO": "pro", "CRUCIBLE_NO_PROMPTS": "1"])
        dismissSystemPrompts()
        XCTAssertTrue(openTab(app, "You"), "the You tab never appeared")
        IOSTest.settle(4)
        let year = IOSTest.element(app, "you.year")
        guard year.waitForExistence(timeout: 10), year.isHittable else {
            XCTFail("the You tab has no Year in Review card")
            return
        }
        year.tap()
        XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 20), "the Year card never opened Statistics")
        IOSTest.settle(5)
        IOSTest.capture("07-year-from-card", in: self)
        let yearChip = app.buttons["Year"]
        XCTAssertTrue(yearChip.waitForExistence(timeout: 10), "the range chips are missing")
        XCTAssertTrue(yearChip.isSelected, "arriving from the Year card should select the year")
    }

    func testDashboardCardsThroughTheScroll() {
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_DEMO": "pro", "CRUCIBLE_NO_PROMPTS": "1"])
        dismissSystemPrompts()
        openStatistics(app)
        for index in 1...8 {
            IOSTest.capture(String(format: "10-dashboard-%02d", index), in: self)
            app.swipeUp(velocity: .slow)
            IOSTest.settle(1)
        }
        XCTAssertTrue(app.state == .runningForeground, "the dashboard left the foreground")
    }
}
