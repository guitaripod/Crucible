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
        ])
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
    }

    /// Play Scene's place on the top result, which VoiceOver and so a test reads as one element: the row above Play, whose own
    /// row is 40 points tall inside the card's margin.
    private func playSceneButton(in top: XCUIElement) -> XCUICoordinate {
        top.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 1)).withOffset(CGVector(dx: 0, dy: -76))
    }

    func testATitleTheServerDoesNotHaveIsNamed() throws {
        let app = try search("dream inside a dream", answer: "missing")
        XCTAssertTrue(app.staticTexts["That sounds like Inception (2010)"].waitForExistence(timeout: 20), "the missing title was never named")
        IOSTest.capture("missing", in: self)
    }
}
