import XCTest

/// Change Artwork in a card's menu against the built-in demo, whose account owns its server: a grid of pictures, each seen full
/// screen before it is used, and saved, shared and copied from there, from its menu or several at once.
@MainActor
final class ArtworkTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func pictures(_ app: XCUIApplication) -> XCUIElementQuery {
        app.collectionViews["artwork.grid"].cells
    }

    private func openFromACard(_ app: XCUIApplication) {
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.card.continueWatching.'"))
            .firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "Home shows no Continue Watching card")
        IOSTest.settle(2)
        card.press(forDuration: 2)
        let open = app.buttons["Change Artwork…"]
        XCTAssertTrue(open.waitForExistence(timeout: 20), "the card's menu offers no Change Artwork")
        IOSTest.settle(1)
        open.tap()
        XCTAssertTrue(pictures(app).firstMatch.waitForExistence(timeout: 20), "the grid never filled")
        IOSTest.settle(2)
    }

    func testATitlesArtworkChangesFromItsCard() {
        let app = IPadDemo.enter()
        openFromACard(app)
        IOSTest.capture("01-grid", in: self)
        let first = pictures(app).element(boundBy: 0)
        XCTAssertTrue(first.label.contains("In Use"), "the picture in use is not first")
        XCTAssertLessThan(pictures(app).element(boundBy: 1).frame.minY, first.frame.maxY, "the pictures are not side by side")
        first.tap()
        let use = app.buttons["artwork.use"]
        XCTAssertTrue(use.waitForExistence(timeout: 10), "the picture did not open")
        IOSTest.settle(2)
        IOSTest.capture("02-in-use", in: self)
        XCTAssertFalse(use.isEnabled, "the picture in use can be used again")
        let caption = app.staticTexts["artwork.caption"]
        XCTAssertTrue(caption.label.hasPrefix("1 /"))
        app.swipeLeft()
        IOSTest.settle(1.5)
        XCTAssertTrue(caption.label.hasPrefix("2 /"), "a swipe did not go to the next picture")
        XCTAssertTrue(use.isEnabled)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).doubleTap()
        IOSTest.settle(1.5)
        IOSTest.capture("03-close-up", in: self)
        XCTAssertTrue(use.isHittable, "a double tap took the buttons away")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)).doubleTap()
        IOSTest.settle(1)
        app.buttons["artwork.close"].tap()
        XCTAssertTrue(use.waitForNonExistence(timeout: 10))
        app.segmentedControls["artwork.places"].buttons["Background"].tap()
        IOSTest.settle(2.5)
        IOSTest.capture("04-backgrounds", in: self)
        pictures(app).element(boundBy: 1).tap()
        XCTAssertTrue(use.waitForExistence(timeout: 10))
        IOSTest.settle(2)
        IOSTest.capture("05-background", in: self)
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2.5)
        IOSTest.capture("06-landscape", in: self)
        XCTAssertTrue(use.isHittable)
        XCUIDevice.shared.orientation = .portrait
        IOSTest.settle(2)
        XCTAssertTrue(use.isEnabled, "the picture looked at was forgotten")
        use.tap()
        XCTAssertTrue(app.collectionViews["artwork.grid"].waitForNonExistence(timeout: 20), "the sheet stayed open after choosing")
        IOSTest.settle(2)
        IOSTest.capture("07-changed", in: self)
    }

    func testPicturesAreSavedAndShared() {
        let app = IPadDemo.enter()
        openFromACard(app)
        pictures(app).element(boundBy: 1).tap()
        let save = app.buttons["artwork.save"]
        XCTAssertTrue(save.waitForExistence(timeout: 10))
        IOSTest.settle(1)
        save.tap()
        allowAddingToPhotos()
        XCTAssertTrue(IOSTest.wait(for: save, "enabled == true", timeout: 20), "saving never ended")
        XCTAssertFalse(app.alerts.firstMatch.exists, "the picture was not saved")
        app.buttons["artwork.share"].tap()
        let sheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 20), "the share sheet never opened")
        IOSTest.settle(2)
        IOSTest.capture("02-share", in: self)
        closeShareSheet(app)
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 10))
        app.buttons["artwork.close"].tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
        pictures(app).element(boundBy: 2).press(forDuration: 1.5)
        XCTAssertTrue(app.buttons["Save to Photos"].waitForExistence(timeout: 10), "a held picture offers no menu")
        IOSTest.settle(1)
        IOSTest.capture("03-menu", in: self)
        app.buttons["Copy"].tap()
        IOSTest.settle(1)
        XCTAssertFalse(app.alerts.firstMatch.exists, "the picture was not copied")
        app.buttons["Select"].tap()
        let saveSelected = app.buttons["artwork.saveSelected"]
        XCTAssertTrue(saveSelected.waitForExistence(timeout: 10))
        XCTAssertFalse(saveSelected.isEnabled, "nothing picked can be saved")
        [0, 1, 3].forEach { pictures(app).element(boundBy: $0).tap() }
        IOSTest.settle(1)
        IOSTest.capture("04-picked", in: self)
        XCTAssertTrue(app.staticTexts["3 Selected"].exists)
        saveSelected.tap()
        XCTAssertTrue(IOSTest.wait(for: saveSelected, "enabled == true", timeout: 20), "saving never ended")
        XCTAssertFalse(app.alerts.firstMatch.exists, "the pictures were not saved")
        app.buttons["artwork.shareSelected"].tap()
        XCTAssertTrue(sheet.waitForExistence(timeout: 20), "the share sheet never opened for several")
        IOSTest.settle(2)
        IOSTest.capture("05-share-several", in: self)
    }

    /// Answers the system's question, which a simulator that was asked before leaves out. The toast that says a picture was
    /// saved is gone before a test can see it, since a tap waits until every animation has ended.
    private func allowAddingToPhotos() {
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons
            .matching(NSPredicate(format: "label IN {'Allow', 'OK', 'Add Photos Only'}")).firstMatch
        if allow.waitForExistence(timeout: 4) { allow.tap() }
    }

    private func closeShareSheet(_ app: XCUIApplication) {
        let close = app.buttons.matching(NSPredicate(format: "identifier == 'header.closeButton'")).firstMatch
        if close.exists { close.tap() } else { app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.06)).tap() }
    }
}
