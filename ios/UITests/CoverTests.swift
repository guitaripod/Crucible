import XCTest

/// Spoilers & Scores in the demo: what is blurred until it is watched goes out of focus on Home, a show's page, a movie's page and
/// its Trakt community, and each thing shows itself when it is tapped.
@MainActor
final class CoverTests: XCTestCase {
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

    private func scrollTo(_ element: XCUIElement, in app: XCUIApplication, limit: Int = 8) {
        for _ in 0..<limit where !element.exists || !element.isHittable {
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
            IOSTest.settle(0.4)
        }
    }

    private func openCategory(_ category: String, in app: XCUIApplication) {
        let row = IOSTest.element(app, "settings.category.\(category)")
        scrollTo(row, in: app)
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Settings has no \(category)")
        row.tap()
    }

    private func openSettings(_ app: XCUIApplication) {
        IOSTest.tab(app, "You").tap()
        let settings = IOSTest.element(app, "you.settings")
        scrollTo(settings, in: app)
        XCTAssertTrue(settings.waitForExistence(timeout: 20), "You has no Settings row")
        settings.tap()
    }

    private func connectTrakt(_ app: XCUIApplication) {
        openCategory("integrations", in: app)
        let trakt = IOSTest.element(app, "settings.dest.trakt")
        XCTAssertTrue(trakt.waitForExistence(timeout: 20), "Integrations has no Trakt row")
        trakt.tap()
        let connect = IOSTest.element(app, "trakt.connect")
        XCTAssertTrue(connect.waitForExistence(timeout: 20), "Trakt offers no Connect")
        connect.tap()
        XCTAssertTrue(IOSTest.element(app, "trakt.profile").waitForExistence(timeout: 60), "the demo's approval never connected Trakt")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        IOSTest.settle(0.8)
        app.navigationBars.buttons.element(boundBy: 0).tap()
        IOSTest.settle(0.8)
    }

    private func blurEverything(_ app: XCUIApplication) {
        openCategory("appearance", in: app)
        let row = IOSTest.element(app, "settings.dest.covers")
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Appearance has no Spoilers & Scores")
        row.tap()
        let everything = IOSTest.element(app, "covers.preset.everythingCovered")
        XCTAssertTrue(everything.waitForExistence(timeout: 20), "Spoilers & Scores never opened")
        everything.tap()
        IOSTest.settle(1)
        IOSTest.capture("01-settings", in: self)
        XCTAssertTrue(labelled("label BEGINSWITH 'Scores, ' AND label ENDSWITH 'Blur Until Watched'", in: app).exists, "Scores does not follow Blur Everything")
        app.swipeUp()
        IOSTest.settle(1)
        IOSTest.capture("02-settings-more", in: self)
    }

    private func labelled(_ format: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: format)).firstMatch
    }

    private func openDiscover(_ app: XCUIApplication) {
        app.terminate()
        app.launch()
        IOSTest.tab(app, "Discover").tap()
        let feed = IOSTest.element(app, "discover.feed")
        XCTAssertTrue(feed.waitForExistence(timeout: 60), "Discover never showed its feed")
        XCTAssertTrue(IOSTest.wait(for: feed.cells.element(boundBy: 2), "exists == true", timeout: 60), "Discover never filled")
        IOSTest.settle(3)
        IOSTest.capture("13-discover", in: self)
        let hero = labelled("label CONTAINS 'Copper Sky'", in: app)
        if hero.waitForExistence(timeout: 10) { hero.tap() } else { feed.cells.element(boundBy: 1).tap() }
        XCTAssertTrue(IOSTest.element(app, "discover.detail").waitForExistence(timeout: 30), "a Discover title never opened")
        IOSTest.settle(3)
        IOSTest.capture("14-discover-title", in: self)
        app.swipeUp(velocity: .slow)
        IOSTest.settle(1.5)
        IOSTest.capture("15-discover-title-scores", in: self)
    }

    func testEverythingBlursUntilItIsTapped() {
        let app = enterDemo()
        openSettings(app)
        connectTrakt(app)
        blurEverything(app)

        IOSTest.tab(app, "Home").tap()
        IOSTest.settle(3)
        IOSTest.capture("03-home", in: self)

        app.launchEnvironment["CRUCIBLE_FRESH"] = nil
        app.open(URL(string: "crucible://show/902001-the-salt-road")!)
        XCTAssertTrue(labelled("label BEGINSWITH 'The Salt Road, TV show'", in: app).waitForExistence(timeout: 60), "the show's page never opened")
        IOSTest.settle(3)
        IOSTest.capture("04-show", in: self)
        app.swipeUp()
        IOSTest.settle(1.5)
        XCTAssertFalse(labelled("label CONTAINS 'Low Tide'", in: app).exists, "an unwatched episode still gives its title away")
        IOSTest.capture("05-show-episodes", in: self)

        app.open(URL(string: "crucible://movie/901001-halcyon")!)
        let score = labelled("label MATCHES '.*Trakt [0-9]+%.*'", in: app)
        XCTAssertTrue(app.navigationBars.buttons["More"].firstMatch.waitForExistence(timeout: 60), "the movie's page never opened")
        IOSTest.settle(4)
        XCTAssertFalse(score.exists, "the blurred score is still spoken")
        IOSTest.capture("06-movie", in: self)

        let pulse = IOSTest.element(app, "trakt.community.pulse")
        scrollTo(pulse, in: app, limit: 14)
        app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        IOSTest.settle(1.5)
        XCTAssertTrue(pulse.exists, "the movie has no community")
        XCTAssertFalse(labelled("label CONTAINS '85%'", in: app).exists, "the community still tells the blurred score")
        IOSTest.capture("07-community", in: self)
        pulse.buttons["Scores are blurred"].firstMatch.tap()
        XCTAssertTrue(labelled("label CONTAINS '85%'", in: app).waitForExistence(timeout: 10), "a tap never showed the scores")
        IOSTest.settle(1)
        IOSTest.capture("08-community-scores-shown", in: self)

        let comment = labelled("identifier BEGINSWITH 'trakt.comment.'", in: app)
        scrollTo(comment, in: app, limit: 8)
        IOSTest.settle(1)
        IOSTest.capture("09-comments", in: self)

        app.navigationBars.buttons["More"].firstMatch.tap()
        IOSTest.settle(1)
        IOSTest.capture("10-more-menu", in: self)
        let show = app.buttons["Show What’s Blurred"]
        if !show.exists { app.buttons["Spoilers & Scores"].firstMatch.tap() }
        XCTAssertTrue(show.waitForExistence(timeout: 10), "More does not offer to show what is blurred")
        IOSTest.capture("11-own-answer", in: self)
        show.tap()
        IOSTest.settle(2)
        IOSTest.capture("12-everything-shown", in: self)
        openDiscover(app)
    }
}
