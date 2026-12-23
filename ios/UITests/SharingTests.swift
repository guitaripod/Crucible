import XCTest

/// Sharing a title by its page on the web and opening such a page's link in the app, against the mock Plex server named in
/// `CRUCIBLE_PHONE_MOCK` (`tv.sh mock-up` prints it). The mock's titles carry TMDB numbers of their own, 900000 and up.
@MainActor
final class SharingTests: XCTestCase {
    private static let title = "Halcyon"
    /// A list that stays on the site for these tests.
    private static let list = "crucible://list/axkAd9AA"

    override func setUp() {
        continueAfterFailure = false
    }

    func testSharingAMovieFromItsPage() throws {
        let app = try launch()
        openFromSearch(app)
        openMore(app)
        app.buttons["share.link"].firstMatch.tap()
        XCTAssertTrue(shareSheet(app).waitForExistence(timeout: 30), "Share never opened the share sheet")
        IOSTest.settle(2)
        IOSTest.capture("01-share-sheet", in: self)
        let site = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'crucible.midgarcorp.cc'")).firstMatch
        XCTAssertTrue(site.waitForExistence(timeout: 15), "the share sheet names another address")
        UIPasteboard.general.items = []
        action("Copy", in: app).tap()
        XCTAssertTrue(IOSTest.wait(for: shareSheet(app), "exists == false", timeout: 15), "Copy never closed the share sheet")
        XCTAssertTrue(UIPasteboard.general.hasURLs, "Copy left no link behind")
    }

    func testAShareCardSendsItsLink() throws {
        let app = try launch()
        openFromSearch(app)
        openMore(app)
        app.buttons["Share Card"].firstMatch.tap()
        let preview = IOSTest.element(app, "watchCard.preview")
        XCTAssertTrue(IOSTest.wait(for: preview, "label CONTAINS 'Halcyon'", timeout: 60), "the card never showed the movie")
        let chip = IOSTest.element(app, "watchCard.option.link")
        XCTAssertTrue(chip.waitForExistence(timeout: 10), "the card screen has no Link option")
        IOSTest.capture("01-card-with-link", in: self)
        IOSTest.element(app, "watchCard.share").tap()
        XCTAssertTrue(shareSheet(app).waitForExistence(timeout: 30), "Share never opened the share sheet")
        IOSTest.settle(2)
        IOSTest.capture("02-share-sheet", in: self)
        XCTAssertTrue(action("Copy", in: app).exists, "the picture cannot be copied")
        XCTAssertTrue(action("Save Image", in: app).exists, "the picture cannot be saved")
    }

    func testOpeningLinks() throws {
        let app = try launch()
        XCTAssertTrue(IOSTest.tab(app, "Search").waitForExistence(timeout: 90))
        IOSTest.settle(3)

        app.open(URL(string: "crucible://movie/901001-halcyon")!)
        XCTAssertTrue(app.navigationBars.buttons["More"].firstMatch.waitForExistence(timeout: 60), "the movie's page never opened")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Halcyon'")).firstMatch.exists)
        IOSTest.capture("01-movie-on-the-server", in: self)

        app.open(URL(string: "crucible://show/902001-the-salt-road/season/3")!)
        let show = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'The Salt Road, TV show'")).firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 60), "the show's page never opened")
        let season = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Season 3'")).firstMatch
        for _ in 0..<4 where !season.exists { app.swipeUp() }
        XCTAssertTrue(season.exists, "the show's page is not on its third season")
        IOSTest.settle(2)
        IOSTest.capture("02-season-on-the-server", in: self)

        app.open(URL(string: "crucible://movie/550-fight-club")!)
        let alert = app.alerts["Fight Club"]
        XCTAssertTrue(alert.waitForExistence(timeout: 60), "a title the server lacks said nothing")
        IOSTest.capture("03-not-on-the-server", in: self)
        alert.buttons["Cancel"].tap()

        app.open(URL(string: Self.list)!)
        XCTAssertTrue(app.navigationBars["Rainy Sunday"].waitForExistence(timeout: 60), "the list never opened")
        IOSTest.settle(6)
        IOSTest.capture("04-list", in: self)
    }

    func testSharingACollection() throws {
        let app = try launch()
        let library = IOSTest.tab(app, "Library")
        XCTAssertTrue(library.waitForExistence(timeout: 90))
        library.tap()
        let collections = app.buttons["Collections"].firstMatch
        XCTAssertTrue(collections.waitForExistence(timeout: 60), "the library has no Collections button")
        collections.tap()
        let collection = app.cells.containing(NSPredicate(format: "label CONTAINS 'Salvage Stories'")).firstMatch
        XCTAssertTrue(collection.waitForExistence(timeout: 30), "the library shows no collection")
        collection.press(forDuration: 1.2)
        let share = app.buttons["share.list"].firstMatch
        XCTAssertTrue(share.waitForExistence(timeout: 10), "a collection's menu has no Share List")
        IOSTest.capture("01-collection-menu", in: self)
        share.tap()
        XCTAssertTrue(shareSheet(app).waitForExistence(timeout: 30), "Share List never opened the share sheet")
        IOSTest.settle(2)
        IOSTest.capture("02-share-sheet", in: self)
    }

    private func launch() throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        XCUIApplication().terminate()
        return IOSTest.launch(extraEnvironment: ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_PRO": "lifetime"])
    }

    private func openFromSearch(_ app: XCUIApplication) {
        let search = IOSTest.tab(app, "Search")
        XCTAssertTrue(search.waitForExistence(timeout: 90))
        let field = app.searchFields.firstMatch
        for _ in 0..<3 where !field.exists {
            search.tap()
            if !field.waitForExistence(timeout: 5) { openCompactField(app) }
        }
        field.tap()
        field.typeText(Self.title)
        let result = app.cells.containing(NSPredicate(format: "label CONTAINS %@", Self.title)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "search found no \(Self.title)")
        result.tap()
        IOSTest.settle(2)
    }

    /// An upright iPad keeps the search field behind a button of the page's own bar.
    private func openCompactField(_ app: XCUIApplication) {
        let button = app.navigationBars["Search"].buttons["Search"].firstMatch
        if button.exists { button.tap() }
        _ = app.searchFields.firstMatch.waitForExistence(timeout: 5)
    }

    private func openMore(_ app: XCUIApplication) {
        let more = app.navigationBars.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 30), "the page has no More button")
        more.tap()
        XCTAssertTrue(app.buttons["share.link"].firstMatch.waitForExistence(timeout: 15), "the More menu has no Share")
        IOSTest.capture("00-menu", in: self)
    }

    private func shareSheet(_ app: XCUIApplication) -> XCUIElement {
        app.otherElements["ActivityListView"].firstMatch
    }

    /// One of the share sheet's own actions, which it draws as cells.
    private func action(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.cells.matching(NSPredicate(format: "label == %@", name)).firstMatch
    }
}
