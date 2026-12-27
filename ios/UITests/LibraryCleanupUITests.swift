import XCTest

/// The owner's library management on the iPhone, against the built-in demo, whose account owns its server: a poster's menu starts
/// Select, the toolbar picks every title and offers the actions for them, and the library's title menu opens Clean Up.
@MainActor
final class LibraryCleanupUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func enterDemo() -> XCUIApplication {
        let app = IOSTest.launch()
        let demo = IOSTest.element(app, "onboarding.demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 120), "Welcome never showed Try the demo")
        demo.tap()
        let start = IOSTest.element(app, "demo.intro.start")
        XCTAssertTrue(start.waitForExistence(timeout: 180), "the demo intro never appeared")
        start.tap()
        XCTAssertTrue(IOSTest.wait(for: start, "exists == false OR hittable == false", timeout: 30), "the intro never closed")
        IOSTest.settle(2)
        return app
    }

    private func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let bar = app.tabBars.buttons[name]
        return bar.waitForExistence(timeout: 5) ? bar : app.buttons.matching(identifier: name).firstMatch
    }

    private func openLibrary(_ app: XCUIApplication) {
        let library = tab(app, "Library")
        XCTAssertTrue(library.waitForExistence(timeout: 30), "the tab bar has no Library")
        library.tap()
        XCTAssertTrue(IOSTest.element(app, "library.folders").waitForExistence(timeout: 60), "the library never loaded")
        IOSTest.settle(1)
    }

    private func poster(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.cells.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
    }

    /// Opens the library's title menu, which lists the libraries, its rooms, Select and the owner's Manage menu. The grid's
    /// posters sit below the Recently Watched rail, whose cards offer no Select.
    private func openTitleMenu(_ app: XCUIApplication) {
        let title = app.navigationBars.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Movies'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10), "the library has no Movies title to open its menu")
        title.tap()
    }

    func testSelectingPicksEveryTitleAndOffersActions() {
        let app = enterDemo()
        openLibrary(app)
        let film = poster(app, "Deep Field, 2026")
        XCTAssertTrue(film.waitForExistence(timeout: 30), "the library grid does not lead with the film under way")
        film.press(forDuration: 1.2)
        let select = app.buttons["Select"]
        XCTAssertTrue(select.waitForExistence(timeout: 10), "a poster's menu has no Select")
        XCTAssertTrue(app.buttons["Manage"].exists, "the owner's poster menu has no Manage")
        IOSTest.capture("01-poster-menu", in: self)
        select.tap()

        let selectAll = app.buttons["Select All"]
        XCTAssertTrue(selectAll.waitForExistence(timeout: 10), "Select never showed the selection toolbar")
        XCTAssertTrue(app.staticTexts["1 Selected"].waitForExistence(timeout: 5), "the poster the menu came from is not picked")
        IOSTest.capture("02-one-selected", in: self)
        selectAll.tap()
        let count = app.staticTexts.matching(NSPredicate(format: "label ENDSWITH ' Selected' AND label != '1 Selected'")).firstMatch
        XCTAssertTrue(count.waitForExistence(timeout: 30), "Select All picked nothing more")
        XCTAssertTrue(app.buttons["Select None"].waitForExistence(timeout: 5), "Select All did not turn into Select None")

        app.buttons["Actions"].tap()
        XCTAssertTrue(app.buttons["Add to Playlist"].waitForExistence(timeout: 10), "the actions offer no Add to Playlist")
        XCTAssertTrue(app.buttons["Merge into One Title"].exists || app.buttons["Delete from Server…"].exists, "the owner's actions are missing")
        IOSTest.capture("03-actions", in: self)
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        IOSTest.settle(1)

        app.navigationBars.buttons["Done"].tap()
        XCTAssertTrue(IOSTest.wait(for: selectAll, "exists == false", timeout: 10), "Done left the selection toolbar up")
        XCTAssertTrue(tab(app, "Library").waitForExistence(timeout: 10), "the tab bar never came back")
    }

    func testCleanUpOpensFromTheLibraryMenu() {
        let app = enterDemo()
        openLibrary(app)
        openTitleMenu(app)
        let manage = app.buttons["Manage"]
        XCTAssertTrue(manage.waitForExistence(timeout: 10), "the library's menu has no Manage")
        manage.tap()
        let cleanUp = app.buttons["Clean Up"]
        XCTAssertTrue(cleanUp.waitForExistence(timeout: 10), "Manage has no Clean Up")
        IOSTest.capture("01-manage-menu", in: self)
        cleanUp.tap()

        XCTAssertTrue(app.navigationBars["Clean Up"].waitForExistence(timeout: 20), "Clean Up never opened")
        let kinds = ["Duplicates", "Several Versions", "Not Matched", "Needs a Look", "Left Alone", "Under a Minute"]
        let chip = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@ OR label BEGINSWITH %@",
                                                    kinds[0], kinds[1], kinds[2], kinds[3], kinds[4], kinds[5])).firstMatch
        let clean = app.staticTexts["Nothing to Clean Up"]
        var found = false
        for _ in 0..<60 where !found {
            found = chip.exists || clean.exists
            if !found { IOSTest.settle(0.5) }
        }
        XCTAssertTrue(found, "Clean Up showed neither a kind of trouble nor that the library is clean")
        IOSTest.capture("02-clean-up", in: self)
        if chip.exists {
            chip.tap()
            IOSTest.settle(1)
            IOSTest.capture("03-kind", in: self)
        }
    }
}
