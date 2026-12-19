import XCTest

/// Drives the Discover tab and person pages on Apple TV against the demo's Trakt stand-in.
@MainActor
final class DiscoveryTests: TVTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func dismissLeftoverPrompt() {
        let board = XCUIApplication(bundleIdentifier: "com.apple.PineBoard")
        for _ in 0..<3 where board.buttons.matching(NSPredicate(format: "label == 'Cancel'")).firstMatch.exists {
            TVTest.remote.press(.menu)
            TVTest.settle(1)
        }
    }

    private func launchIntoDemo() -> XCUIApplication {
        dismissLeftoverPrompt()
        let app = XCUIApplication()
        app.launchEnvironment["CRUCIBLE_UITEST"] = "1"
        let environment = ProcessInfo.processInfo.environment
        for (key, value) in environment where key.hasPrefix("CRUCIBLE_") && key != "CRUCIBLE_MOCK" && key != "CRUCIBLE_DEMO_URL" {
            app.launchEnvironment[key] = value
        }
        app.launchEnvironment["CRUCIBLE_FRESH"] = "1"
        app.launch()
        let signIn = AppNavigation.element(app, "onboarding.signIn")
        XCTAssertTrue(signIn.waitForExistence(timeout: 30), "Welcome never appeared")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.signIn"))
        TVTest.settle()
        TVTest.remote.press(.down)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.demo"), "Down from Sign in should reach Try the demo")
        TVTest.remote.press(.select)
        XCTAssertTrue(AppNavigation.element(app, "demo.intro.start").waitForExistence(timeout: 90), "the intro never appeared")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "demo.intro.start"))
        TVTest.settle(1.5)
        TVTest.remote.press(.select)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 60), "the main UI never appeared")
        XCTAssertTrue(AppNavigation.firstElement(app, prefix: AppNavigation.homeCardPrefix).waitForExistence(timeout: 60), "Home never showed a card")
        TVTest.settle(1.5)
        return app
    }

    private func connectTrakt(_ app: XCUIApplication) {
        AppNavigation.selectTab("You", in: app)
        XCTAssertTrue(AppNavigation.element(app, "you.demo").waitForExistence(timeout: 15))
        YouNavigation.moveFocus(app, to: "you.trakt", limit: 32)
        TVTest.remote.press(.select)
        TVTest.settle()
        XCTAssertTrue(YouNavigation.row(app, "trakt.connect").waitForExistence(timeout: 15))
        TVTest.remote.press(.select)
        XCTAssertTrue(AppNavigation.element(app, "trakt.qr").waitForExistence(timeout: 15))
        XCTAssertTrue(YouNavigation.row(app, "trakt.profile").waitForExistence(timeout: 30))
        TVTest.remote.press(.menu)
        TVTest.settle()
    }

    func testDiscoverFeedShowsFromTraktDemo() {
        let app = launchIntoDemo()
        connectTrakt(app)
        AppNavigation.selectTab("Discover", in: app)
        let feed = app.collectionViews["discover.feed"]
        XCTAssertTrue(feed.waitForExistence(timeout: 60), "Discover feed never appeared")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "discover.action.primary", timeout: 30), "focus should start on the hero primary action")
        TVTest.settle(2)
        TVTest.capture("01-discover-feed", in: self)
        TVTest.remote.press(.up)
        TVTest.settle(0.3)
        TVTest.remote.press(.up)
        TVTest.settle(0.3)
        let shows = app.buttons["tv.chip.discover.kind.shows"]
        XCTAssertTrue(shows.waitForExistence(timeout: 10))
        for _ in 0..<6 where AppNavigation.focusedIdentifier(app) != "tv.chip.discover.kind.shows" {
            TVTest.remote.press(.right)
            TVTest.settle(0.3)
        }
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "tv.chip.discover.kind.shows", timeout: 10), "focus never reached Shows")
        TVTest.remote.press(.select)
        TVTest.settle(2)
        TVTest.capture("02-discover-shows", in: self)

        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "discover.card."), "focus never reached the shelves")
        TVTest.settle(1)
        TVTest.capture("03-discover-shelf", in: self)

        let focused = AppNavigation.focusedIdentifier(app)
        XCTAssertTrue(focused.hasPrefix("discover.card."), focused)
        TVTest.remote.press(.select)
        let discoverDetail = app.collectionViews["discover.detail"]
        let detailPrimary = app.buttons["detail.action.primary"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !discoverDetail.exists, !detailPrimary.exists {
            TVTest.settle(0.5)
        }
        XCTAssertTrue(discoverDetail.exists || detailPrimary.exists, "selecting a Discover card opened neither detail page")
        TVTest.settle(2)
        TVTest.capture("04-card-detail", in: self)

        if discoverDetail.exists {
            XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "discover.detail.cast.", limit: 24), "cast shelf never took focus")
            TVTest.remote.press(.select)
            XCTAssertTrue(app.collectionViews["discover.person"].waitForExistence(timeout: 20), "cast member did not open the Trakt person page")
            TVTest.settle(2)
            TVTest.capture("05-discover-person", in: self)
        } else {
            XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "detail.cast.", limit: 24), "cast shelf never took focus")
            TVTest.remote.press(.select)
            XCTAssertTrue(app.collectionViews["person.page"].waitForExistence(timeout: 20), "cast member did not open the person page")
            TVTest.settle(2)
            TVTest.capture("05-plex-person", in: self)
        }
    }

    func testUpFromAnywhereReachesTheTabBar() {
        let app = launchIntoDemo()
        connectTrakt(app)
        AppNavigation.selectTab("Discover", in: app)
        XCTAssertTrue(app.collectionViews["discover.feed"].waitForExistence(timeout: 60), "Discover feed never appeared")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "discover.action.primary", timeout: 30))
        TVTest.settle(2)

        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "discover.card."), "focus never reached the shelves")
        press(.right, times: 6)
        TVTest.capture("10-far-right-card", in: self)
        expectUp(app, landsOn: "discover.action.", "Up from a card at the right of the first shelf")
        expectUp(app, landsOn: "tv.chip.discover.genre.", "Up from the hero's actions")
        press(.right, times: 12)
        TVTest.capture("11-far-right-genre", in: self)
        expectUp(app, landsOn: "tv.chip.discover.refresh", "Up from a genre past the end of the controls should land on the nearest control")
        TVTest.remote.press(.down)
        TVTest.settle(0.8)
        XCTAssertTrue(AppNavigation.focusedIdentifier(app).hasPrefix("tv.chip.discover.genre."), "Down from the controls should land on a genre, not \(AppNavigation.focusedIdentifier(app))")
        TVTest.remote.press(.down)
        TVTest.settle(0.8)
        XCTAssertTrue(AppNavigation.focusedIdentifier(app).hasPrefix("discover.action."), "Down from a genre should land on the hero's actions, not \(AppNavigation.focusedIdentifier(app))")
        TVTest.remote.press(.down)
        TVTest.settle(0.8)
        XCTAssertTrue(AppNavigation.focusedIdentifier(app).hasPrefix("discover.card."), "Down from the actions should land on a card, not \(AppNavigation.focusedIdentifier(app))")
        for _ in 0..<6 {
            let focused = AppNavigation.focusedIdentifier(app)
            if focused.hasPrefix("tv.chip.discover."), !focused.hasPrefix("tv.chip.discover.genre.") { break }
            TVTest.remote.press(.up)
            TVTest.settle(0.6)
        }
        press(.right, times: 8)
        TVTest.remote.press(.up)
        TVTest.settle(0.8)
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.buttons.matching(NSPredicate(format: "hasFocus == true")).firstMatch.waitForExistence(timeout: 5), "Up from the last control should reach the tab bar, focus is on \(AppNavigation.focusedIdentifier(app))")
        TVTest.capture("12-tab-bar", in: self)
    }

    private func press(_ button: XCUIRemote.Button, times: Int) {
        for _ in 0..<times {
            TVTest.remote.press(button)
            TVTest.settle(0.35)
        }
    }

    private func expectUp(_ app: XCUIApplication, landsOn prefix: String, _ context: String, file: StaticString = #filePath, line: UInt = #line) {
        let before = AppNavigation.focusedIdentifier(app)
        TVTest.remote.press(.up)
        TVTest.settle(0.8)
        let after = AppNavigation.focusedIdentifier(app)
        XCTAssertTrue(after.hasPrefix(prefix), "\(context) (\(before)) landed on \(after)", file: file, line: line)
    }
}

extension DiscoveryTests {
    func testPlexPersonPageAndMergedRelatedRail() {
        let app = launchIntoDemo()
        connectTrakt(app)
        AppNavigation.selectTab("Search", in: app)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 15), "Search never appeared")
        TVTest.settle(1)
        TVTest.remote.press(.down)
        TVTest.settle(0.5)
        app.typeText("halcyon")
        TVTest.settle(2)
        TVTest.remote.press(.down)
        TVTest.remote.press(.down)
        TVTest.remote.press(.right)
        XCTAssertTrue(app.buttons["search.top.open"].waitForExistence(timeout: 20), "Halcyon's top result has no Open button")
        TVTest.remote.press(.select)
        XCTAssertTrue(AppNavigation.detailPrimary(app).waitForExistence(timeout: 30), "the detail screen never appeared")
        TVTest.settle(2)
        TVTest.capture("00-halcyon-detail", in: self)

        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "detail.cast.", limit: 24), "cast shelf never took focus")
        TVTest.remote.press(.select)
        XCTAssertTrue(app.collectionViews["person.page"].waitForExistence(timeout: 20), "cast member did not open the Plex person page")
        TVTest.settle(2)
        TVTest.capture("01-plex-person", in: self)
        XCTAssertTrue(AppNavigation.focusedIdentifier(app).hasPrefix("person."), "person page has no focused item: \(AppNavigation.focusedIdentifier(app))")

        TVTest.remote.press(.menu)
        TVTest.settle(2)
        TVTest.capture("01b-after-menu", in: self)
        XCTAssertTrue(AppNavigation.focusedIdentifier(app).hasPrefix("detail."), "focus should stay on the title page")
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "detail.related.", limit: 20), "the related rail never took focus")
        for _ in 0..<14 where !AppNavigation.focusedIdentifier(app).hasPrefix("detail.related.trakt.") {
            TVTest.remote.press(.right)
            TVTest.settle(0.35)
        }
        XCTAssertTrue(AppNavigation.focusedIdentifier(app).hasPrefix("detail.related.trakt."), "the related rail has no Trakt card; focus is \(AppNavigation.focusedIdentifier(app))")
        TVTest.settle(1.5)
        TVTest.capture("02-related-trakt", in: self)
        TVTest.remote.press(.select)
        let discoverDetail = app.collectionViews["discover.detail"]
        let detailPrimary = app.buttons["detail.action.primary"]
        let deadline = Date().addingTimeInterval(15)
        while Date() < deadline, !discoverDetail.exists, !detailPrimary.exists {
            TVTest.settle(0.5)
        }
        XCTAssertTrue(discoverDetail.exists || detailPrimary.exists, "selecting the Trakt related card opened no page")
        TVTest.settle(2)
        TVTest.capture("03-related-open", in: self)

        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "discover.detail.action.primary", timeout: 15), "Discover title page should focus Request")
        TVTest.remote.press(.select)
        TVTest.settle(2)
        let alerts = app.alerts.firstMatch
        let watchlist = YouNavigation.row(app, "seerr.request.watchlist")
        let submit = YouNavigation.row(app, "seerr.request.submit")
        let requestDeadline = Date().addingTimeInterval(12)
        while Date() < requestDeadline, !alerts.exists, !watchlist.exists, !submit.exists {
            TVTest.settle(0.5)
        }
        XCTAssertTrue(alerts.exists || watchlist.exists || submit.exists, "Request opened neither the request screen nor its setup alert")
        TVTest.capture("04-request", in: self)
    }
}

extension DiscoveryTests {
    func testDiscoverSearchAndFilters() {
        let app = launchIntoDemo()
        connectTrakt(app)
        AppNavigation.selectTab("Discover", in: app)
        XCTAssertTrue(app.collectionViews["discover.feed"].waitForExistence(timeout: 60))
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "discover.action.primary", timeout: 30))
        TVTest.settle(1.5)

        TVTest.remote.press(.up)
        TVTest.settle(0.3)
        TVTest.remote.press(.up)
        TVTest.settle(0.3)
        for _ in 0..<8 where AppNavigation.focusedIdentifier(app) != "tv.chip.discover.search" {
            TVTest.remote.press(.right)
            TVTest.settle(0.25)
        }
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "tv.chip.discover.search", timeout: 10), "focus never reached Search; it is \(AppNavigation.focusedIdentifier(app))")
        TVTest.remote.press(.select)
        XCTAssertTrue(app.collectionViews["discover.search.screen"].waitForExistence(timeout: 20), "Discover search never appeared")
        TVTest.settle(1.5)
        TVTest.capture("01-discover-search", in: self)
        XCTAssertTrue(app.staticTexts["Trending on Trakt"].exists, "Discover search has no trending shelf")
        TVTest.remote.press(.menu)
        TVTest.settle(1.5)

        for _ in 0..<8 where AppNavigation.focusedIdentifier(app) != "tv.chip.discover.filters" {
            TVTest.remote.press(.right)
            TVTest.settle(0.25)
        }
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "tv.chip.discover.filters", timeout: 10), "focus never reached Filters; it is \(AppNavigation.focusedIdentifier(app))")
        TVTest.remote.press(.select)
        XCTAssertTrue(YouNavigation.row(app, "discover.filters.apply").waitForExistence(timeout: 15), "Discover filters never appeared")
        TVTest.settle(1)
        TVTest.capture("03-discover-filters", in: self)
        TVTest.remote.press(.menu)
        TVTest.settle(1.5)
    }
}

extension DiscoveryTests {
    func testTvSettingsAppearanceAndSearchRows() {
        let app = launchIntoDemo()
        AppNavigation.selectTab("You", in: app)
        TVTest.settle(1.5)
        var trail = [AppNavigation.focusedIdentifier(app)]
        for _ in 0..<18 where trail.last != "you.appearance" {
            TVTest.remote.press(.down)
            TVTest.settle(0.35)
            trail.append(AppNavigation.focusedIdentifier(app))
        }
        TVTest.capture("01-you-rows", in: self)
        XCTAssertEqual(trail.last, "you.appearance", "focus never reached you.appearance: \(trail)")
        TVTest.remote.press(.select)
        XCTAssertTrue(YouNavigation.row(app, "appearance.appearance").waitForExistence(timeout: 15), "Appearance category never opened")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "appearance.appearance", timeout: 10))
        TVTest.capture("02-appearance", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(YouNavigation.row(app, "choice.2").waitForExistence(timeout: 10), "Appearance offers no Light choice")
        YouNavigation.moveFocus(app, to: "choice.2")
        TVTest.remote.press(.select)
        TVTest.settle(1.5)
        TVTest.capture("03-appearance-light", in: self)
    }
}
