import XCTest

/// Add to Watchlist in the item menus throughout the phone app, against the built-in demo: a library poster's sections, the
/// change the account keeps, and the detail page's More menu naming the same change.
@MainActor
final class WatchlistMenuTests: XCTestCase {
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

    func testAPostersMenuOffersTheWatchlistAndTheChangeSticks() {
        let app = enterDemo()
        openLibrary(app)
        let afterglow = poster(app, "Afterglow, 2024")
        XCTAssertTrue(afterglow.waitForExistence(timeout: 30), "the library grid shows no Afterglow")
        afterglow.press(forDuration: 1.2)
        let add = app.buttons["Add to Watchlist"]
        XCTAssertTrue(add.waitForExistence(timeout: 20), "a poster's menu has no Add to Watchlist")
        for title in ["Add to Playlist", "View Details", "Share Card"] {
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10), "the poster's menu has no \(title)")
        }
        IOSTest.capture("01-poster-menu", in: self)

        add.tap()
        IOSTest.settle(1)
        afterglow.press(forDuration: 1.2)
        XCTAssertTrue(
            app.buttons["Remove from Watchlist"].waitForExistence(timeout: 20),
            "the poster's menu still offers Add after the title went on the watchlist"
        )
        IOSTest.capture("02-poster-listed", in: self)
        app.buttons["Remove from Watchlist"].tap()
        IOSTest.settle(1)
    }

    func testAHomeCardsMenuOffersTheWatchlist() {
        let app = enterDemo()
        tab(app, "Home").tap()
        let homeCard = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.card.continueWatching.'"))
            .firstMatch
        XCTAssertTrue(homeCard.waitForExistence(timeout: 90), "Home shows no Continue Watching card")
        homeCard.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Add to Watchlist"].waitForExistence(timeout: 20), "a Home card's menu has no Add to Watchlist")
        for title in ["Add to Playlist", "View Details", "Remove from Continue Watching"] {
            XCTAssertTrue(app.buttons[title].waitForExistence(timeout: 10), "a Home card's menu has no \(title)")
        }
        IOSTest.capture("01-home-menu", in: self)
    }

    func testTheDetailPagesMoreMenuNamesTheSameWatchlistChange() {        let app = enterDemo()
        openLibrary(app)
        let afterglow = poster(app, "Afterglow, 2024")
        XCTAssertTrue(afterglow.waitForExistence(timeout: 30), "the library grid shows no Afterglow")
        afterglow.tap()
        let more = app.buttons["More"]
        XCTAssertTrue(more.waitForExistence(timeout: 30), "the detail has no More button")
        more.tap()
        XCTAssertTrue(app.buttons["Add to Watchlist"].waitForExistence(timeout: 20), "the detail's menu has no Add to Watchlist")
        IOSTest.capture("01-detail-menu", in: self)
        app.buttons["Add to Watchlist"].tap()
        IOSTest.settle(1)
        more.tap()
        XCTAssertTrue(
            app.buttons["Remove from Watchlist"].waitForExistence(timeout: 20),
            "the detail's menu still offers Add after the title went on the watchlist"
        )
        IOSTest.capture("02-detail-listed", in: self)
        app.buttons["Remove from Watchlist"].tap()
        IOSTest.settle(1)
    }
}
