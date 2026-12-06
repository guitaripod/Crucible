import XCTest

/// A sports event's fight card on its title page, against the mock Plex server named in `CRUCIBLE_PHONE_MOCK`
/// (`tv.sh mock-up` prints it), whose `/crucible/card` stands in for a paired Crucible Server.
@MainActor
final class FightCardTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func openFightNight(_ extra: [String: String] = [:]) throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        let app = IOSTest.launch(extraEnvironment: [
            "CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_FIGHT_CARD": mock + "/crucible/card", "CRUCIBLE_WALK": "8:title=9100",
        ].merging(extra) { _, new in new })
        let heading = app.staticTexts["Fight Card"]
        if !heading.waitForExistence(timeout: 90) { IOSTest.capture("launch", in: self) }
        XCTAssertTrue(heading.exists, "The event's page never showed its fight card")
        return app
    }

    func testAnEventsPageShowsItsCardAndABoutOpensTheTaleOfTheTape() throws {
        let app = try openFightNight()
        IOSTest.settle(2)
        IOSTest.capture("page", in: self)
        app.swipeUp()
        IOSTest.settle(1)
        IOSTest.capture("card", in: self)
        let headline = IOSTest.element(app, "detail.fightCard.bout.Main card.0")
        XCTAssertTrue(headline.waitForExistence(timeout: 5), "The card has no headline bout")
        XCTAssertTrue(headline.label.contains("Varga") && headline.label.contains("Okoro"), "The headline bout does not name its fighters: \(headline.label)")
        XCTAssertTrue(headline.label.contains("Main Event"), "The first bout is not billed as the main event: \(headline.label)")
        app.swipeUp()
        IOSTest.settle(1)
        IOSTest.capture("prelims", in: self)
        XCTAssertTrue(IOSTest.element(app, "detail.fightCard.bout.Prelims.0").waitForExistence(timeout: 5), "The prelims are not on the card")
        app.swipeDown()
        IOSTest.settle(1)
        let bout = IOSTest.element(app, "detail.fightCard.bout.Main card.1")
        XCTAssertTrue(bout.waitForExistence(timeout: 5), "The co-main event is not on the card")
        bout.tap()
        XCTAssertTrue(IOSTest.element(app, "detail.fightCard.tape").waitForExistence(timeout: 5), "A tap on a bout did not open its tale of the tape")
        IOSTest.settle(1)
        IOSTest.capture("tape", in: self)
        let reach = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Reach:'")).firstMatch
        XCTAssertTrue(reach.exists, "The tape does not compare reach")
        app.swipeUp()
        IOSTest.settle(1)
        IOSTest.capture("tape-whole", in: self)
    }

    func testTheCardReadsInTheDark() throws {
        let app = try openFightNight(["CRUCIBLE_WALK": "6:dark,8:title=9100"])
        IOSTest.settle(2)
        IOSTest.capture("dark-page", in: self)
        app.swipeUp()
        IOSTest.settle(1)
        IOSTest.capture("dark-card", in: self)
        let headline = IOSTest.element(app, "detail.fightCard.bout.Main card.0")
        XCTAssertTrue(headline.waitForExistence(timeout: 5), "The card has no headline bout")
        headline.tap()
        XCTAssertTrue(IOSTest.element(app, "detail.fightCard.tape").waitForExistence(timeout: 5), "A tap on the headline bout did not open its tale of the tape")
        IOSTest.settle(1)
        IOSTest.capture("dark-tape", in: self)
    }
}
