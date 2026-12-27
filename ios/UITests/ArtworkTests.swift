import XCTest

/// Change Artwork in a card's menu against the built-in demo, whose account owns its server: a picture is seen large before it is
/// used, a title's other pictures are a tap away, and using one closes the sheet.
@MainActor
final class ArtworkTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func thumbnails(_ app: XCUIApplication) -> XCUIElementQuery {
        app.collectionViews["artwork.strip"].cells
    }

    func testATitlesArtworkChangesFromItsCard() {
        let app = IPadDemo.enter()
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.card.continueWatching.'"))
            .firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "Home shows no Continue Watching card")
        IOSTest.settle(2)
        card.press(forDuration: 2)
        let open = app.buttons["Change Artwork…"]
        XCTAssertTrue(open.waitForExistence(timeout: 20), "the card's menu offers no Change Artwork")
        IOSTest.settle(1)
        IOSTest.capture("01-menu", in: self)
        open.tap()
        let preview = app.descendants(matching: .any)["artwork.preview"]
        XCTAssertTrue(preview.waitForExistence(timeout: 20), "no picture is shown large")
        IOSTest.settle(2.5)
        IOSTest.capture("02-in-use", in: self)
        let use = app.buttons["artwork.use"]
        XCTAssertFalse(use.isEnabled, "the picture in use can be used again")
        XCTAssertGreaterThan(app.segmentedControls["artwork.places"].frame.height, 24, "the places are squashed")
        XCTAssertLessThan(use.frame.height, 80, "the button is stretched")
        let before = preview.label
        thumbnails(app).element(boundBy: 2).tap()
        IOSTest.settle(2)
        IOSTest.capture("03-looked", in: self)
        XCTAssertNotEqual(preview.label, before, "the large picture never changed")
        XCTAssertTrue(use.isEnabled)
        app.segmentedControls["artwork.places"].buttons["Background"].tap()
        IOSTest.settle(2.5)
        IOSTest.capture("04-background", in: self)
        XCTAssertLessThan(use.frame.height, 80, "the button is stretched")
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2.5)
        IOSTest.capture("05-landscape", in: self)
        app.segmentedControls["artwork.places"].buttons.element(boundBy: 0).tap()
        IOSTest.settle(2)
        IOSTest.capture("06-landscape-poster", in: self)
        XCUIDevice.shared.orientation = .portrait
        IOSTest.settle(2)
        XCTAssertTrue(use.isEnabled, "the picture looked at was forgotten")
        use.tap()
        XCTAssertTrue(preview.waitForNonExistence(timeout: 20), "the sheet stayed open after choosing")
        IOSTest.settle(2.5)
        IOSTest.capture("07-changed", in: self)
    }
}
