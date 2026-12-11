import XCTest

/// Walks the Trakt-powered Discover tab in the demo, whose stand-in Trakt and Seerr answer every route: the feed, a title,
/// a request with its seasons, search, filters and the shows switch.
@MainActor
final class DiscoveryTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func enterDemo() -> XCUIApplication {
        let app = IOSTest.launch()
        let demo = IOSTest.element(app, "onboarding.demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 60), "Welcome never showed Try the demo")
        demo.tap()
        let start = IOSTest.element(app, "demo.intro.start")
        XCTAssertTrue(start.waitForExistence(timeout: 120), "the demo intro never appeared")
        start.tap()
        XCTAssertTrue(IOSTest.wait(for: start, "exists == false OR hittable == false", timeout: 30), "the intro never closed")
        IOSTest.settle(2)
        return app
    }

    private func connectTrakt(_ app: XCUIApplication) {
        IOSTest.tab(app, "You").tap()
        let settings = IOSTest.element(app, "you.settings")
        for _ in 0..<6 where !settings.isHittable {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(settings.waitForExistence(timeout: 20), "You has no Settings row")
        settings.tap()
        let category = IOSTest.element(app, "settings.category.integrations")
        for _ in 0..<4 where !category.isHittable {
            app.collectionViews.firstMatch.swipeUp()
        }
        XCTAssertTrue(category.waitForExistence(timeout: 20), "Settings has no Integrations")
        category.tap()
        let trakt = IOSTest.element(app, "settings.dest.trakt")
        XCTAssertTrue(trakt.waitForExistence(timeout: 20), "Integrations has no Trakt row")
        trakt.tap()
        let connect = IOSTest.element(app, "trakt.connect")
        XCTAssertTrue(connect.waitForExistence(timeout: 20), "Trakt offers no Connect")
        connect.tap()
        let profile = IOSTest.element(app, "trakt.profile")
        XCTAssertTrue(profile.waitForExistence(timeout: 30), "the demo's approval never connected Trakt")
        IOSTest.settle(1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    private func connectSeerr(_ app: XCUIApplication) {
        var seerr = IOSTest.element(app, "settings.dest.seerr")
        if !seerr.waitForExistence(timeout: 3) {
            IOSTest.tab(app, "You").tap()
            let settings = IOSTest.element(app, "you.settings")
            for _ in 0..<6 where !settings.isHittable { app.collectionViews.firstMatch.swipeUp() }
            XCTAssertTrue(settings.waitForExistence(timeout: 20), "You has no Settings row")
            settings.tap()
            let category = IOSTest.element(app, "settings.category.integrations")
            for _ in 0..<4 where !category.isHittable { app.collectionViews.firstMatch.swipeUp() }
            XCTAssertTrue(category.waitForExistence(timeout: 20), "Settings has no Integrations")
            category.tap()
            seerr = IOSTest.element(app, "settings.dest.seerr")
            XCTAssertTrue(seerr.waitForExistence(timeout: 20), "Integrations has no Seerr row")
        }
        seerr.tap()
        let found = IOSTest.element(app, "seerr.found")
        XCTAssertTrue(found.waitForExistence(timeout: 30), "Crucible did not find the demo's Seerr")
        IOSTest.element(app, "seerr.connect").tap()
        XCTAssertTrue(IOSTest.element(app, "seerr.user").waitForExistence(timeout: 30), "connecting never showed the Seerr account")
        IOSTest.settle(1)
        app.navigationBars.buttons.element(boundBy: 0).tap()
    }

    func testDiscoverFeedTitleRequestAndSearch() {
        let app = enterDemo()
        connectTrakt(app)
        connectSeerr(app)
        IOSTest.tab(app, "Discover").tap()
        let feed = IOSTest.element(app, "discover.feed")
        XCTAssertTrue(feed.waitForExistence(timeout: 30), "Discover never showed its feed")
        XCTAssertTrue(IOSTest.wait(for: feed.cells.element(boundBy: 2), "exists == true", timeout: 40), "Discover never filled a shelf")
        IOSTest.settle(3)
        IOSTest.capture("01-discover-feed", in: self)

        let hero = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Copper Sky'")).firstMatch
        if hero.waitForExistence(timeout: 10) {
            hero.tap()
        } else {
            feed.cells.element(boundBy: 1).tap()
        }
        let detail = IOSTest.element(app, "discover.detail")
        XCTAssertTrue(detail.waitForExistence(timeout: 30), "a Discover title never opened")
        IOSTest.settle(3)
        IOSTest.capture("02-discover-title", in: self)

        let addWatchlist = app.buttons["Add to Trakt Watchlist"].firstMatch
        XCTAssertTrue(addWatchlist.waitForExistence(timeout: 20), "the title offers no Trakt watchlist")
        addWatchlist.tap()
        XCTAssertTrue(app.buttons["Remove from Trakt Watchlist"].waitForExistence(timeout: 20), "the Trakt watchlist did not toggle")

        let request = app.buttons.matching(NSPredicate(format: "label == 'Request'")).firstMatch
        XCTAssertTrue(request.waitForExistence(timeout: 20), "the title offers no Request")
        request.tap()
        let sheet = IOSTest.element(app, "discover.request")
        XCTAssertTrue(sheet.waitForExistence(timeout: 20), "the request sheet never opened")
        IOSTest.settle(2)
        IOSTest.capture("03-discover-request", in: self)
        IOSTest.element(app, "discover.request.close").tap()

        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(feed.waitForExistence(timeout: 20), "back never returned to the feed")
        let seeAll = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See All'")).firstMatch
        if seeAll.waitForExistence(timeout: 5) {
            seeAll.tap()
            let browse = IOSTest.element(app, "discover.browse")
            XCTAssertTrue(browse.waitForExistence(timeout: 20), "See All opened no chart")
            IOSTest.settle(3)
            IOSTest.capture("04b-discover-browse", in: self)
            app.navigationBars.buttons.element(boundBy: 0).tap()
            XCTAssertTrue(feed.waitForExistence(timeout: 20), "back never returned from a chart")
        }
        IOSTest.element(app, "discover.search").tap()
        let search = IOSTest.element(app, "discover.search.screen")
        XCTAssertTrue(search.waitForExistence(timeout: 20), "search never opened")
        var field = app.searchFields.firstMatch
        if !field.waitForExistence(timeout: 5) { field = app.textFields.firstMatch }
        XCTAssertTrue(field.waitForExistence(timeout: 20), "search has no field")
        field.tap()
        field.typeText("Glass")
        IOSTest.settle(3)
        IOSTest.capture("04-discover-search", in: self)
    }


    func testDiscoverShowSeasons() {
        let app = enterDemo()
        connectTrakt(app)
        connectSeerr(app)
        IOSTest.tab(app, "Discover").tap()
        let feed = IOSTest.element(app, "discover.feed")
        XCTAssertTrue(feed.waitForExistence(timeout: 30), "Discover never showed its feed")
        IOSTest.element(app, "discover.kind.shows").tap()
        XCTAssertTrue(IOSTest.wait(for: feed.cells.element(boundBy: 2), "exists == true", timeout: 40), "the shows feed never filled")
        IOSTest.settle(2)
        let show = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Stone & Sky'")).firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 20), "the shows hero is missing")
        show.tap()
        XCTAssertTrue(IOSTest.element(app, "discover.detail").waitForExistence(timeout: 30), "the show never opened")
        let request = app.buttons.matching(NSPredicate(format: "label == 'Request'")).firstMatch
        XCTAssertTrue(request.waitForExistence(timeout: 20), "the show offers no Request")
        request.tap()
        XCTAssertTrue(IOSTest.element(app, "discover.request").waitForExistence(timeout: 20), "the request sheet never opened")
        XCTAssertTrue(IOSTest.element(app, "discover.request.season.1").waitForExistence(timeout: 20), "the request sheet lists no seasons")
        IOSTest.capture("07-discover-seasons", in: self)
        IOSTest.element(app, "discover.request.season.3").tap()
        IOSTest.settle(1)
        IOSTest.capture("08-discover-seasons-picked", in: self)
        IOSTest.element(app, "discover.request.submit").tap()
        IOSTest.settle(4)
        IOSTest.capture("09-discover-seasons-requested", in: self)
        IOSTest.element(app, "discover.request.close").tap()
        let page = app.collectionViews["discover.detail"]
        XCTAssertTrue(IOSTest.wait(for: page.buttons["Request"], "exists == false", timeout: 20), "the page still offers Request after asking")
        let person = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Elin Ferreira'")).firstMatch
        for _ in 0..<6 where !person.isHittable { page.swipeUp() }
        IOSTest.settle(2)
        IOSTest.capture("10-discover-detail-lower", in: self)
        XCTAssertTrue(person.isHittable, "the cast rail never came into view")
        person.tap()
        let screen = IOSTest.element(app, "discover.person")
        XCTAssertTrue(screen.waitForExistence(timeout: 20), "a cast member opened no person")
        IOSTest.settle(2)
        IOSTest.capture("10b-discover-person", in: self)
    }


    func testDiscoverAsksToConnectTrakt() {
        let app = enterDemo()
        IOSTest.tab(app, "Discover").tap()
        let connect = IOSTest.element(app, "discover.connect")
        XCTAssertTrue(connect.waitForExistence(timeout: 30), "Discover never offered Connect Trakt")
        XCTAssertTrue(app.staticTexts["Discover what to watch next"].waitForExistence(timeout: 5), "Discover's connect card has no headline")
        XCTAssertFalse(IOSTest.element(app, "discover.search").exists, "Discover offers Search before Trakt is connected")
        XCTAssertFalse(IOSTest.element(app, "discover.refresh").exists, "Discover offers Refresh before Trakt is connected")
        IOSTest.settle(1)
        IOSTest.capture("11-discover-connect", in: self)
        connect.tap()
        XCTAssertTrue(IOSTest.element(app, "trakt.code").waitForExistence(timeout: 20), "the connect sheet never showed a code")
        let feed = IOSTest.element(app, "discover.feed")
        XCTAssertTrue(IOSTest.wait(for: feed.cells.element(boundBy: 2), "exists == true", timeout: 90), "the feed never loaded after connecting")
        XCTAssertTrue(IOSTest.element(app, "discover.search").waitForExistence(timeout: 10), "connecting Trakt never brought Search back")
        IOSTest.settle(2)
        IOSTest.capture("12-discover-after-connect", in: self)
    }


    func testDiscoverShelvesAndSeeAll() {
        let app = enterDemo()
        connectTrakt(app)
        connectSeerr(app)
        IOSTest.tab(app, "Discover").tap()
        let feed = IOSTest.element(app, "discover.feed")
        XCTAssertTrue(feed.waitForExistence(timeout: 30), "Discover never showed its feed")
        XCTAssertTrue(IOSTest.wait(for: feed.cells.element(boundBy: 2), "exists == true", timeout: 40), "Discover never filled a shelf")
        feed.swipeUp()
        feed.swipeUp()
        IOSTest.settle(2)
        IOSTest.capture("06a-discover-shelves", in: self)
        let seeAll = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'See All'")).firstMatch
        XCTAssertTrue(seeAll.waitForExistence(timeout: 20), "a chart shelf offers no See All")
        seeAll.tap()
        XCTAssertTrue(IOSTest.element(app, "discover.browse").waitForExistence(timeout: 20), "See All opened no chart")
        IOSTest.settle(3)
        IOSTest.capture("06b-discover-browse", in: self)
    }

    func testNotInterestedTakesTheCardOffForYouInPlace() {
        let app = enterDemo()
        connectTrakt(app)
        IOSTest.tab(app, "Discover").tap()
        let feed = IOSTest.element(app, "discover.feed")
        XCTAssertTrue(feed.waitForExistence(timeout: 30), "Discover never showed its feed")
        let firstPick = feed.cells.element(boundBy: 2)
        XCTAssertTrue(IOSTest.wait(for: firstPick, "exists == true", timeout: 40), "Discover never filled For You")
        IOSTest.settle(2)
        let named = NSPredicate(format: "label != ''")
        let dismissed = firstPick.descendants(matching: .any).matching(named).firstMatch.label
        XCTAssertFalse(dismissed.isEmpty, "the first For You card reads nothing")
        firstPick.press(forDuration: 1.2)
        let notInterested = app.buttons["Not Interested"].firstMatch
        XCTAssertTrue(notInterested.waitForExistence(timeout: 10), "a For You card offers no Not Interested")
        notInterested.tap()
        let replaced = NSPredicate { _, _ in
            feed.cells.element(boundBy: 2).descendants(matching: .any).matching(named).firstMatch.label != dismissed
        }
        let moved = XCTNSPredicateExpectation(predicate: replaced, object: nil)
        XCTAssertEqual(XCTWaiter().wait(for: [moved], timeout: 3), .completed, "the dismissed title stayed first in For You")
        XCTAssertTrue(feed.cells.element(boundBy: 1).exists, "the feed lost its hero while For You changed")
        XCTAssertTrue(app.buttons["Request"].firstMatch.exists, "the feed redrew as skeletons")
        IOSTest.settle(1)
        IOSTest.capture("13-discover-not-interested", in: self)
    }

    func testDiscoverFiltersAndShows() {
        let app = enterDemo()
        connectTrakt(app)
        connectSeerr(app)
        IOSTest.tab(app, "Discover").tap()
        let feed = IOSTest.element(app, "discover.feed")
        XCTAssertTrue(feed.waitForExistence(timeout: 30), "Discover never showed its feed")
        XCTAssertTrue(IOSTest.wait(for: feed.cells.element(boundBy: 2), "exists == true", timeout: 40), "Discover never filled a shelf")
        IOSTest.element(app, "discover.filters").tap()
        XCTAssertTrue(IOSTest.element(app, "discover.filters.apply").waitForExistence(timeout: 20), "the filter sheet never opened")
        IOSTest.settle(1)
        IOSTest.capture("05-discover-filters", in: self)
        let drama = IOSTest.element(app, "discover.filters.genre.drama")
        if drama.exists { drama.tap() }
        IOSTest.element(app, "discover.filters.apply").tap()
        XCTAssertTrue(IOSTest.wait(for: feed.cells.element(boundBy: 2), "exists == true", timeout: 40), "the filtered feed never filled")
        IOSTest.element(app, "discover.filters").tap()
        XCTAssertTrue(IOSTest.element(app, "discover.filters.reset").waitForExistence(timeout: 20), "the filter sheet offers no Reset")
        IOSTest.element(app, "discover.filters.reset").tap()
        IOSTest.settle(2)
        IOSTest.element(app, "discover.kind.shows").tap()
        XCTAssertTrue(IOSTest.wait(for: feed.cells.element(boundBy: 2), "exists == true", timeout: 40), "the shows feed never filled")
        IOSTest.settle(3)
        IOSTest.capture("06-discover-shows", in: self)
    }
}
