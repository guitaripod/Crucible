import XCTest

/// A show keeps its own skip rules over Settings from the player menu's This Show: with its intros off the intro plays through with
/// no Skip Intro, and going back to Settings for everything brings the button back. Runs against the built-in demo with Skip Intro
/// set to Show Button, on an episode nobody started (the demo marks an intro from 4 to 14 s), restarting it from its first chapter
/// after each change so the intro is always ahead. In landscape a flat iPhone and an iPad play in the system player: Skip Intro
/// floats over it, and the menu sits behind the More button a tap on the picture brings up.
@MainActor
final class TitleRulesTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func enterDemo() -> XCUIApplication {
        let app = IOSTest.launch(arguments: ["-skipIntroMode", "0"])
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

    private func playEpisode(of show: String, in app: XCUIApplication) {
        if UIDevice.current.userInterfaceIdiom == .pad {
            openFromLibrary(show, in: app)
        } else {
            openFromSearch(show, in: app)
        }
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play' OR label BEGINSWITH 'Resume'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 30), "\(show) has no Play button")
        play.tap()
        XCTAssertTrue(IOSTest.wait(for: play, "hittable == false", timeout: 40), "Play did not open the player")
    }

    /// An iPad finds the show in the TV Shows library its sidebar lists; the last match is the library grid's poster.
    private func openFromLibrary(_ show: String, in app: XCUIApplication) {
        guard let shows = IPadDemo.libraryEntry(app, ["TV Shows", "Shows"]) else {
            XCTFail("the sidebar has no TV Shows library")
            return
        }
        shows.tap()
        let matches = app.cells.containing(NSPredicate(format: "label CONTAINS %@", show))
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 60), "TV Shows has no \(show)")
        (matches.allElementsBoundByIndex.last ?? matches.firstMatch).tap()
    }

    /// An iPhone finds the show by typing its name into Search.
    private func openFromSearch(_ show: String, in app: XCUIApplication) {
        let search = IOSTest.tab(app, "Search")
        XCTAssertTrue(search.waitForExistence(timeout: 30))
        let field = app.searchFields.firstMatch
        for _ in 0..<3 where !field.exists {
            search.tap()
            _ = field.waitForExistence(timeout: 10)
        }
        field.tap()
        field.typeText(show)
        let result = app.cells.containing(NSPredicate(format: "label CONTAINS %@", show)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "search found no \(show)")
        result.tap()
    }

    /// Shows the player's controls when they have faded, then opens its menu and walks `path` through it. A row with a subtitle reads
    /// its title and subtitle as one label ("Intros, Default (Show Button)"), so a row is found by the title it starts with.
    private func choose(_ path: [String], in app: XCUIApplication, capture: String? = nil) {
        let more = IOSTest.element(app, "player.more")
        for _ in 0..<4 where !more.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            _ = IOSTest.wait(for: more, "hittable == true", timeout: 3)
        }
        XCTAssertTrue(more.isHittable, "the player's menu button never showed")
        more.tap()
        for (index, title) in path.enumerated() {
            let row = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 10), "the player menu has no \(title)")
            if index == path.count - 1, let capture {
                IOSTest.settle(1)
                IOSTest.capture(capture, in: self)
            }
            row.tap()
        }
    }

    /// Jumps back to the episode's first chapter from the player menu, so its intro plays again.
    private func restartEpisode(in app: XCUIApplication) {
        choose(["Chapters"], in: app)
        let first = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Cold Open'")).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "the player menu lists no Cold Open chapter")
        first.tap()
    }

    /// Plays or pauses with the system player's own button, bringing its controls up first when they have faded. Menus are worked
    /// paused: a playing Skip Intro sweeps its fill every second, and the app never idles for a tap while it does.
    private func setPlaying(_ playing: Bool, in app: XCUIApplication) {
        let button = app.buttons["Play/Pause"].firstMatch
        for _ in 0..<3 where !button.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            _ = IOSTest.wait(for: button, "hittable == true", timeout: 2)
        }
        XCTAssertTrue(button.isHittable, "the player shows no play or pause button")
        if button.label == (playing ? "Play" : "Pause") { button.tap() }
        let settled = playing ? "Pause" : "Play"
        XCTAssertTrue(IOSTest.wait(for: button, "label == '\(settled)'", timeout: 5), "the player never showed \(settled)")
    }

    func testAShowsOwnIntroRuleTakesTheSkipButtonAwayAndSettingsBringItBack() {
        let app = enterDemo()
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        playEpisode(of: "Static Bloom", in: app)
        let skip = app.buttons["Skip Intro"]
        XCTAssertTrue(skip.waitForExistence(timeout: 20), "Settings never offered Skip Intro")
        setPlaying(false, in: app)

        choose(["This Show", "Intros", "Off"], in: app, capture: "01-intros-menu")
        XCTAssertTrue(IOSTest.wait(for: skip, "exists == false", timeout: 5), "turning the show's intros off left Skip Intro up")
        restartEpisode(in: app)
        setPlaying(true, in: app)
        XCTAssertFalse(skip.waitForExistence(timeout: 10), "the show's intros are off but its intro offered Skip Intro")
        setPlaying(false, in: app)

        choose(["This Show", "Use Settings for Everything"], in: app, capture: "02-own-settings")
        restartEpisode(in: app)
        setPlaying(true, in: app)
        XCTAssertTrue(skip.waitForExistence(timeout: 15), "going back to Settings did not bring Skip Intro back")
        IOSTest.capture("03-skip-intro-back", in: self)
    }
}
