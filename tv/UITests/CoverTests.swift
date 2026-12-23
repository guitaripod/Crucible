import XCTest

/// Spoilers & Scores in the demo through the real focus engine: what is blurred until it is watched goes out of focus on Home, a
/// show's page, a movie's page and its Trakt community, and Select on it shows it.
@MainActor
final class CoverTests: TVTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launchIntoDemo() -> XCUIApplication {
        let board = XCUIApplication(bundleIdentifier: "com.apple.PineBoard")
        for _ in 0..<3 where board.buttons.matching(NSPredicate(format: "label == 'Cancel'")).firstMatch.exists {
            TVTest.remote.press(.menu)
            TVTest.settle(1)
        }
        let app = XCUIApplication()
        app.launchEnvironment["CRUCIBLE_UITEST"] = "1"
        for (key, value) in ProcessInfo.processInfo.environment where key.hasPrefix("CRUCIBLE_") && key != "CRUCIBLE_MOCK" && key != "CRUCIBLE_DEMO_URL" {
            app.launchEnvironment[key] = value
        }
        app.launchEnvironment["CRUCIBLE_FRESH"] = "1"
        app.launch()
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.signIn", timeout: 60), "Welcome never appeared")
        TVTest.settle()
        TVTest.remote.press(.down)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.demo"), "Down from Sign in should reach Try the demo")
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "demo.intro.start", timeout: 90), "the intro never appeared")
        TVTest.settle(1.5)
        TVTest.remote.press(.select)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 60), "the main UI never appeared")
        XCTAssertTrue(AppNavigation.firstElement(app, prefix: AppNavigation.homeCardPrefix).waitForExistence(timeout: 60), "Home never showed a card")
        TVTest.settle(1.5)
        return app
    }

    private func connectTrakt(_ app: XCUIApplication) {
        AppNavigation.selectTab("You", in: app)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "you.demo"), "the Demo library row should lead the list")
        YouNavigation.openRow(app, "you.trakt")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "trakt.connect"), "focus should rest on Connect")
        TVTest.remote.press(.select)
        XCTAssertTrue(YouNavigation.row(app, "trakt.profile").waitForExistence(timeout: 60), "the demo's approval never connected Trakt")
        TVTest.settle(1)
        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "you.trakt"), "Menu from Trakt should return to its You row")
    }

    private func blurEverything(_ app: XCUIApplication) {
        var steps = 0
        while AppNavigation.focusedIdentifier(app) != "you.appearance", steps < 40 {
            TVTest.remote.press(steps < 20 ? .down : .up)
            TVTest.settle(0.3)
            steps += 1
        }
        XCTAssertEqual(AppNavigation.focusedIdentifier(app), "you.appearance", "You has no Appearance row")
        TVTest.remote.press(.select)
        TVTest.settle(1)
        YouNavigation.openRow(app, "appearance.dest.covers")
        XCTAssertTrue(YouNavigation.row(app, "covers.preset.everythingShown").waitForExistence(timeout: 15), "Spoilers & Scores never opened")
        TVTest.settle(1)
        TVTest.capture("01-settings", in: self)
        YouNavigation.openRow(app, "covers.preset.everythingCovered")
        YouNavigation.moveFocus(app, to: "covers.topic.scores")
        TVTest.settle(0.6)
        TVTest.capture("02-settings-everything", in: self)
        TVTest.remote.press(.select)
        TVTest.settle(1)
        TVTest.capture("03-settings-scores", in: self)
        TVTest.remote.press(.menu)
        TVTest.settle(1)
    }

    func testEverythingBlursUntilItIsSelected() {
        let app = launchIntoDemo()
        connectTrakt(app)
        blurEverything(app)
        for _ in 0..<2 { TVTest.remote.press(.menu); TVTest.settle(1) }
        AppNavigation.selectTab("Home", in: app)
        TVTest.settle(3)
        TVTest.capture("04-home", in: self)

        AppNavigation.openFromOutside("crucible://item/2001?type=show", in: self)
        XCTAssertTrue(AppNavigation.detailPrimary(app).waitForExistence(timeout: 30), "the show's page never appeared")
        TVTest.settle(3)
        TVTest.capture("05-show", in: self)
        XCTAssertTrue(AppNavigation.move(app, .right, untilFocusHasPrefix: "detail.action.covers"), "the show's page has no Spoilers & Scores")
        TVTest.remote.press(.select)
        TVTest.settle(1)
        TVTest.capture("06-show-own-answer", in: self)
        TVTest.remote.press(.menu)
        TVTest.settle(1)
        for _ in 0..<2 { TVTest.remote.press(.down); TVTest.settle(0.8) }
        TVTest.capture("07-show-episodes", in: self)

        AppNavigation.openFromOutside("crucible://item/1001?type=movie", in: self)
        XCTAssertTrue(AppNavigation.detailPrimary(app).waitForExistence(timeout: 30), "the movie's page never appeared")
        TVTest.settle(4)
        XCTAssertFalse(app.descendants(matching: .any).matching(NSPredicate(format: "label MATCHES %@", ".*Trakt [0-9]+%.*")).firstMatch.exists, "the blurred score is still spoken")
        TVTest.capture("08-movie", in: self)
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "trakt.community.pulse", limit: 16), "focus never reached the Community pulse")
        TVTest.settle(1.5)
        TVTest.capture("09-community", in: self)
        TVTest.remote.press(.select)
        TVTest.settle(1.5)
        TVTest.capture("10-community-scores-shown", in: self)
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "trakt.comment.", limit: 4), "focus never reached a comment card")
        TVTest.settle(1)
        TVTest.capture("11-comments", in: self)
        TVTest.remote.press(.select)
        TVTest.settle(1.5)
        TVTest.capture("12-comments-shown", in: self)
    }

    func testDiscoverBlursUntilItIsSelected() {
        let app = launchIntoDemo()
        connectTrakt(app)
        blurEverything(app)
        for _ in 0..<2 { TVTest.remote.press(.menu); TVTest.settle(1) }
        AppNavigation.selectTab("Discover", in: app)
        XCTAssertTrue(app.collectionViews["discover.feed"].waitForExistence(timeout: 60), "Discover feed never appeared")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "discover.action.primary", timeout: 30), "focus should start on the hero primary action")
        TVTest.settle(3)
        TVTest.capture("01-discover", in: self)
        let detail = app.collectionViews["discover.detail"]
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "discover.card."), "focus never reached the shelves")
        for _ in 0..<6 where !detail.exists {
            TVTest.remote.press(.select)
            if detail.waitForExistence(timeout: 8) { break }
            TVTest.remote.press(.menu)
            TVTest.settle(1)
            TVTest.remote.press(.right)
            TVTest.settle(0.5)
        }
        XCTAssertTrue(detail.exists, "no Discover card opened Discover's own page")
        TVTest.settle(3)
        TVTest.capture("02-title", in: self)
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "discover.detail.score.", limit: 12), "focus never reached a score")
        TVTest.settle(1.5)
        TVTest.capture("03-scores", in: self)
        TVTest.remote.press(.select)
        TVTest.settle(1.5)
        TVTest.capture("04-scores-shown", in: self)
    }
}
