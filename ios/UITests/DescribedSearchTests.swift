import XCTest

/// A search in the viewer's own words on iPhone and iPad, against the mock Plex server named in `CRUCIBLE_PHONE_MOCK` with
/// the answer scripted by `CRUCIBLE_FIND`.
@MainActor
final class DescribedSearchTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func search(_ words: String, answer: String) throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        let app = IOSTest.launch(extraEnvironment: [
            "CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_PRO": "lifetime",
            "CRUCIBLE_FIND": answer, "CRUCIBLE_FIND_DELAY_MS": "4000",
        ], arguments: ["-upNext.countdown", "<integer>30</integer>"])
        let tab = IOSTest.tab(app, "Search")
        XCTAssertTrue(tab.waitForExistence(timeout: 90), "the main UI never appeared")
        tab.tap()
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 5) { openCompactField(app) }
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText(words)
        XCTAssertTrue(app.staticTexts["Working out what you mean…"].waitForExistence(timeout: 10), "nothing says the words are being worked out")
        IOSTest.capture("looking", in: self)
        return app
    }

    /// An upright iPad keeps the search field behind a button of the page's own bar.
    private func openCompactField(_ app: XCUIApplication) {
        let button = app.navigationBars["Search"].buttons["Search"].firstMatch
        if button.waitForExistence(timeout: 5) { button.tap() }
    }

    func testADescribedSceneIsFoundAndPlaysFromThere() throws {
        let app = try search("hair catches fire at chrismas party", answer: "ok")
        let top = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Top result, The Salt Road'")).firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 20), "the described scene never came")
        XCTAssertTrue(top.label.contains("sets her hair on fire"), top.label)
        IOSTest.settle(1)
        IOSTest.capture("found", in: self)
        XCTAssertTrue(app.staticTexts["It Could Also Be"].exists)
        app.swipeUp()
        IOSTest.settle(1)
        IOSTest.capture("found-below", in: self)
        XCTAssertTrue(app.staticTexts["More Like This"].exists)
        app.swipeDown()
        IOSTest.settle(1)
        playSceneButton(in: top).tap()
        XCTAssertTrue(top.waitForNonExistence(timeout: 20), "the scene never opened the player")
        IOSTest.settle(4)
        IOSTest.capture("playing", in: self)
        upNextHasTheScreenToItself(app)
    }

    /// The scene is past the end of the mock's short file, so the episode ends at once with the Up Next card up. The system player
    /// shows its controls by itself then, which would lie over the card and take its first tap.
    private func upNextHasTheScreenToItself(_ app: XCUIApplication) {
        let next = app.buttons["Play Now"].firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 20), "the end of the episode brought no Up Next card")
        XCTAssertFalse(systemControls(app).exists, "the player's own controls lie over the card")
        XCTAssertTrue(next.isHittable, "Play Now is under something")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
        XCTAssertTrue(systemControls(app).waitForExistence(timeout: 5), "a tap on the picture did not bring the controls back")
        IOSTest.settle(0.7)
        IOSTest.capture("controls-back", in: self)
    }

    /// The system player's skip buttons, which stand in the middle of the picture whenever its controls are up.
    private func systemControls(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'skip back' OR label CONTAINS[c] 'backward' OR identifier CONTAINS[c] 'skip back'")).firstMatch
    }

    /// Play Scene's place on the top result, which VoiceOver and so a test reads as one element: the row above Play, whose own
    /// row is 40 points tall inside the card's margin. It starts beside the poster and is only as wide as its words.
    private func playSceneButton(in top: XCUIElement) -> XCUICoordinate {
        top.coordinate(withNormalizedOffset: CGVector(dx: 0, dy: 1)).withOffset(CGVector(dx: 150, dy: -76))
    }

    func testATitleTheServerDoesNotHaveIsNamed() throws {
        let app = try search("dream inside a dream", answer: "missing")
        XCTAssertTrue(app.staticTexts["That sounds like Inception (2010)"].waitForExistence(timeout: 20), "the missing title was never named")
        IOSTest.capture("missing", in: self)
    }

    /// Without Crucible Server nothing is sent until the viewer presses for it. The press finds the scene, the first answer is a
    /// taste for who has no Pro, and the next press opens the paywall.
    func testWithoutCrucibleServerAPressFindsTheScene() throws {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        let app = IOSTest.launch(extraEnvironment: [
            "CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_PRO": "free", "CRUCIBLE_TASTE": "fresh",
            "CRUCIBLE_BRAIN": "ok", "CRUCIBLE_BRAIN_DELAY_MS": "1500",
        ])
        let tab = IOSTest.tab(app, "Search")
        XCTAssertTrue(tab.waitForExistence(timeout: 90), "the main UI never appeared")
        tab.tap()
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 5) { openCompactField(app) }
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("hair catches fire at chrismas party")
        let press = app.buttons["Find the Scene"]
        XCTAssertTrue(press.waitForExistence(timeout: 20), "nothing offers to find the scene")
        IOSTest.settle(1)
        IOSTest.capture("offer", in: self)
        press.tap()
        XCTAssertTrue(app.staticTexts["Working out what you mean…"].waitForExistence(timeout: 5), "nothing says the words are being worked out")
        let top = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Top result, The Salt Road'")).firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 20), "the scene never came")
        XCTAssertTrue(top.label.contains("sets her hair on fire"), top.label)
        IOSTest.settle(1)
        IOSTest.capture("found-by-asking", in: self)

        field.tap()
        field.typeText(" again")
        XCTAssertTrue(press.waitForExistence(timeout: 20), "the next description gets no offer")
        IOSTest.settle(1)
        IOSTest.capture("offer-after-the-taste", in: self)
        press.tap()
        XCTAssertTrue(IOSTest.element(app, "paywall.offer.annual").waitForExistence(timeout: 30), "a second search did not open the paywall")
        IOSTest.settle(1)
        IOSTest.capture("paywall", in: self)
    }

    /// Words some title shares keep their results, and the offer stands above them.
    func testTheOfferStandsAboveResultsAndSaysWhyItFailed() throws {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        let app = IOSTest.launch(extraEnvironment: [
            "CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_PRO": "lifetime", "CRUCIBLE_BRAIN": "busy",
        ])
        let tab = IOSTest.tab(app, "Search")
        XCTAssertTrue(tab.waitForExistence(timeout: 90), "the main UI never appeared")
        tab.tap()
        let field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 5) { openCompactField(app) }
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("the salt road hair catches fire")
        let press = app.buttons["Find the Scene"].firstMatch
        XCTAssertTrue(press.waitForExistence(timeout: 20), "nothing offers to find the scene")
        IOSTest.settle(1)
        IOSTest.capture("offer-above-results", in: self)
        press.tap()
        XCTAssertTrue(app.buttons["Try Again"].waitForExistence(timeout: 20), "nothing says it failed")
        IOSTest.settle(1)
        IOSTest.capture("offer-failed", in: self)
    }
}
