import XCTest

/// A show keeps its own skip rules over Settings from the player menu's This Show: with its intros off the intro plays through with
/// no Skip Intro, and going back to Settings for everything brings the button back. A long press on Skip Intro sets the same rule,
/// which Settings › Playback › Shows & Movies then lists and the show's Playback Settings page takes back. Runs against the
/// built-in demo with Skip Intro set to Show Button (the demo marks an intro from 4 to 14 s), pausing inside the intro to work
/// the menus and restarting the episode from its first chapter so the intro is always ahead. In landscape a flat iPhone and an iPad
/// play in the system player: Skip Intro floats over it, and the menu sits behind the More button a tap on the picture brings up.
@MainActor
final class TitleRulesTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// Enters the demo with Settings' Skip Intro at Show Button (0) or Skip Automatically (1).
    private func enterDemo(skipIntroMode: Int = 0, arguments: [String] = []) -> XCUIApplication {
        let app = IOSTest.launch(arguments: ["-skipIntroMode", String(skipIntroMode)] + arguments)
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
        openFromSearch(show, in: app)
        let play = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Play' OR label BEGINSWITH 'Resume' OR label BEGINSWITH 'Continue S'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 30), "\(show) has no Play button")
        play.tap()
        XCTAssertTrue(IOSTest.wait(for: play, "hittable == false", timeout: 40), "Play did not open the player")
    }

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
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            _ = IOSTest.wait(for: more, "hittable == true", timeout: 3)
        }
        XCTAssertTrue(more.isHittable, "the player's menu button never showed")
        more.tap()
        for (index, title) in path.enumerated() {
            IOSTest.settle(1)
            scrollMenu(toward: title, in: app)
            let row = menuRow(title, in: app)
            XCTAssertTrue(row.waitForExistence(timeout: 5), "the player menu has no \(title)")
            if index == path.count - 1, let capture {
                IOSTest.settle(1)
                IOSTest.capture(capture, in: self)
            }
            row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        }
    }

    /// The row `title` of the menu in front: the ones behind an open submenu stay up, and can have a row of the same name.
    private func menuRow(_ title: String, in app: XCUIApplication) -> XCUIElement {
        (openMenus(app).last ?? app).buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", title, title + ",")).firstMatch
    }

    /// Scrolls the menu in front until its row `title` is on screen: on an iPhone held sideways the player's menu is taller than the screen and
    /// opens at its lower end, and a menu makes its rows as they scroll in.
    private func scrollMenu(toward title: String, in app: XCUIApplication) {
        for _ in 0..<3 where !isShown(title, in: app) { PhonePlayer.scrollMenuUp(app) }
        for _ in 0..<4 where !isShown(title, in: app) {
            guard let menu = openMenus(app).last?.frame.intersection(app.frame), !menu.isNull else { return }
            let bottom = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: menu.midX, dy: menu.maxY - 30))
            bottom.press(forDuration: 0.02, thenDragTo: bottom.withOffset(CGVector(dx: 0, dy: 90 - menu.height)), withVelocity: .fast, thenHoldForDuration: 0)
            IOSTest.settle(0.5)
        }
    }

    private func openMenus(_ app: XCUIApplication) -> [XCUIElement] {
        app.collectionViews.allElementsBoundByIndex.filter { $0.frame.width < app.frame.width * 0.7 }
    }

    /// Whether the middle of the row `title` is inside the menu in front, and on the screen, which a tall menu reaches beyond. Asking a row that is
    /// scrolled out of a menu whether it can be tapped ends the test.
    private func isShown(_ title: String, in app: XCUIApplication) -> Bool {
        let row = menuRow(title, in: app)
        guard row.exists else { return false }
        let middle = CGPoint(x: row.frame.midX, y: row.frame.midY)
        return (openMenus(app).last?.frame ?? app.frame).intersection(app.frame).insetBy(dx: 0, dy: 10).contains(middle)
    }

    /// Starts the episode again from its first chapter, so its intro is ahead however far the demo had it, and pauses once Skip
    /// Intro shows (the demo marks 4 to 14 s). Under UI tests the button's fill steps instead of sweeping, so the app idles and
    /// the pause lands inside the intro.
    private func pauseOnSkipIntro(_ skip: XCUIElement, in app: XCUIApplication) {
        restartEpisode(in: app)
        XCTAssertTrue(skip.waitForExistence(timeout: 20), "Settings never offered Skip Intro")
        setPlaying(false, in: app)
        XCTAssertTrue(skip.exists, "the intro ended before the player paused on Skip Intro")
    }

    /// Jumps back to the episode's first chapter from the player menu, so its intro plays again.
    private func restartEpisode(in app: XCUIApplication) {
        jump(toChapter: "Cold Open", in: app)
    }

    private func jump(toChapter name: String, in app: XCUIApplication) {
        choose(["Chapters"], in: app)
        let chapter = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", name)).firstMatch
        XCTAssertTrue(chapter.waitForExistence(timeout: 10), "the player menu lists no \(name) chapter")
        chapter.tap()
    }

    /// Fails where one of the app's buttons stands on one of the system player's, or further out than them: under the Dynamic Island of an
    /// iPhone held sideways. The system's buttons report their symbols, so each is measured with the circle around it.
    private func assertButtonsStandClear(of skip: XCUIElement, _ name: String, in app: XCUIApplication) {
        let more = IOSTest.element(app, "player.more")
        for _ in 0..<4 where !more.isHittable {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            _ = IOSTest.wait(for: more, "hittable == true", timeout: 3)
        }
        IOSTest.capture(name, in: self)
        let own = [skip, more, IOSTest.element(app, "player.clip")].map { (label: $0.label, frame: $0.frame) }
        let names = ["AVPlaybackSpeedControl", "Overflow Menu", "Mute/Unmute", "Play/Pause", "Skip Forward", "Skip Backward", "AirPlay", "Close Button"]
        let system = names.map { app.buttons[$0].firstMatch }.filter(\.exists).map { button in
            let frame = button.frame
            return (label: button.label, frame: frame.insetBy(dx: min(0, (frame.width - 44) / 2), dy: min(0, (frame.height - 44) / 2)))
        }
        XCTAssertGreaterThan(system.count, 4, "the system's controls are not up")
        for (index, button) in own.enumerated() {
            for other in system + own.dropFirst(index + 1) {
                XCTAssertFalse(button.frame.intersects(other.frame), "\(name): \(button.label) \(button.frame) stands on \(other.label) \(other.frame)")
            }
            let outermost = system.map(\.frame.maxX).max() ?? app.frame.maxX
            XCTAssertLessThanOrEqual(button.frame.maxX, outermost + 4, "\(name): \(button.label) stands further out than the system's buttons")
        }
    }

    /// Plays or pauses with the system player's own button, bringing its controls up first when they have faded. Menus are worked
    /// paused: a playing Skip Intro sweeps its fill every second, and the app never idles for a tap while it does.
    private func setPlaying(_ playing: Bool, in app: XCUIApplication) {
        let button = app.buttons["Play/Pause"].firstMatch
        for _ in 0..<3 where !button.isHittable {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            _ = IOSTest.wait(for: button, "hittable == true", timeout: 2)
        }
        XCTAssertTrue(button.isHittable, "the player shows no play or pause button")
        if button.label == (playing ? "Play" : "Pause") { button.tap() }
        let settled = playing ? "Pause" : "Play"
        XCTAssertTrue(IOSTest.wait(for: button, "label == '\(settled)'", timeout: 5), "the player never showed \(settled)")
    }

    /// Closes the system player with its own button, bringing its controls up first when they have faded.
    private func closePlayer(_ app: XCUIApplication) {
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'Done', 'Dismiss'}")).firstMatch
        for _ in 0..<4 where !close.isHittable {
            app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.25)).tap()
            _ = IOSTest.wait(for: close, "hittable == true", timeout: 3)
        }
        XCTAssertTrue(close.isHittable, "the player shows no close button")
        close.tap()
        XCTAssertTrue(IOSTest.wait(for: app.buttons["Play/Pause"].firstMatch, "exists == false", timeout: 20), "the player did not close")
        if UIDevice.current.userInterfaceIdiom == .phone { XCUIDevice.shared.orientation = .portrait }
        IOSTest.settle(2)
    }

    /// What a row says, title, subtitle or value: a row reads as one element whose label joins them, or as texts of its own.
    private func text(in row: XCUIElement, containing part: String) -> XCUIElement {
        let says = NSPredicate(format: "label CONTAINS %@", part)
        return row.label.contains(part) ? row : row.descendants(matching: .any).matching(says).firstMatch
    }

    /// Scrolls the screen's content up a page: a drag right of centre, which misses an iPad's sidebar.
    private func scrollContent(_ app: XCUIApplication) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.75))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.3)))
        IOSTest.settle(1)
    }

    /// Opens Settings › Playback › Shows & Movies through You.
    private func openShowsAndMovies(_ app: XCUIApplication) {
        IOSTest.tab(app, "You").tap()
        let settings = IOSTest.element(app, "you.settings")
        for _ in 0..<10 where !settings.isHittable {
            scrollContent(app)
        }
        XCTAssertTrue(settings.waitForExistence(timeout: 20), "You has no Settings row")
        settings.tap()
        let playback = IOSTest.element(app, "settings.category.playback")
        XCTAssertTrue(playback.waitForExistence(timeout: 20), "Settings has no Playback")
        playback.tap()
        let row = IOSTest.element(app, "settings.dest.titleRules")
        for _ in 0..<8 where !row.isHittable {
            scrollContent(app)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 10), "Playback has no Shows & Movies")
        XCTAssertTrue(text(in: row, containing: "1 Title").waitForExistence(timeout: 10), "Shows & Movies does not count the show")
        IOSTest.capture("04-playback-shows-and-movies", in: self)
        row.tap()
    }

    func testSkipIntroStandsClearOfTheSystemsButtonsHoweverTheDeviceIsHeld() {
        let app = enterDemo()
        playEpisode(of: "Static Bloom", in: app)
        let skip = app.buttons["Skip Intro"].firstMatch
        pauseOnSkipIntro(skip, in: app)
        assertButtonsStandClear(of: skip, "09-upright", in: app)
        for (name, side) in [("10-sideways-left", UIDeviceOrientation.landscapeLeft), ("11-sideways-right", .landscapeRight)] {
            XCUIDevice.shared.orientation = side
            IOSTest.settle(2)
            assertButtonsStandClear(of: skip, name, in: app)
        }
        XCUIDevice.shared.orientation = .portrait
    }

    /// Both in the credits and at the end of the episode, where the system brings its controls up by itself. Only the second tap is checked: in the
    /// credits the controls fade again sooner than a test can look for them.
    func testTheControlsLeaveTheUpNextCardToItselfAndATapOnThePictureBringsThemBack() {
        let app = enterDemo(arguments: ["-upNext.countdown", "<integer>20</integer>"])
        playEpisode(of: "Static Bloom", in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        jump(toChapter: "Part Two", in: app)
        let (pause, playNow) = (app.buttons["Play/Pause"].firstMatch, app.buttons["Play Now"].firstMatch)
        let picture = app.windows.firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.3))
        for _ in 0..<12 where !playNow.exists {
            if !pause.exists { picture.tap() }
            _ = playNow.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(playNow.exists, "the credits brought no Up Next card")
        XCTAssertTrue(IOSTest.wait(for: pause, "exists == false", timeout: 3), "the system's controls lie over the Up Next card")
        IOSTest.capture("13-up-next-alone", in: self)
        IOSTest.settle(0.5)
        picture.tap()

        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label == 'Close' AND identifier != 'Close Button'")).firstMatch.waitForExistence(timeout: 15), "the card never said the episode ended")
        XCTAssertTrue(IOSTest.wait(for: pause, "exists == false", timeout: 3), "the system's controls lie over the card at the end")
        IOSTest.capture("14-up-next-at-the-end", in: self)
        IOSTest.settle(0.5)
        picture.tap()
        XCTAssertTrue(pause.waitForExistence(timeout: 3), "a tap on the picture did not bring the controls back at the end")
        IOSTest.capture("15-controls-back-at-the-end", in: self)
        XCUIDevice.shared.orientation = .portrait
    }

    func testSkippingIntrosAutomaticallyOffersAnUndo() {
        let app = enterDemo(skipIntroMode: 1)
        playEpisode(of: "Static Bloom", in: app)
        let undo = app.buttons["Undo skip"].firstMatch
        if !undo.waitForExistence(timeout: 12) {
            setPlaying(false, in: app)
            restartEpisode(in: app)
            setPlaying(true, in: app)
        }
        XCTAssertTrue(undo.waitForExistence(timeout: 20), "the intro was not skipped, or the player closed as it was")
        IOSTest.capture("12-skipped-automatically", in: self)
        undo.tap()
        XCTAssertTrue(IOSTest.wait(for: undo, "exists == false", timeout: 5), "Undo did nothing")
        XCTAssertEqual(app.state, .runningForeground)
    }

    func testAShowsOwnIntroRuleTakesTheSkipButtonAwayAndSettingsBringItBack() {
        let app = enterDemo()
        playEpisode(of: "Static Bloom", in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        let skip = app.buttons["Skip Intro"]
        pauseOnSkipIntro(skip, in: app)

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

    func testALongPressOnSkipIntroKeepsTheShowsRuleWhichSettingsListsAndItsPageTakesBack() {
        let app = enterDemo()
        playEpisode(of: "Static Bloom", in: app)
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        let skip = app.buttons["Skip Intro"]
        pauseOnSkipIntro(skip, in: app)

        skip.press(forDuration: 1.2)
        let heading = app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Static Bloom' AND label CONTAINS 'Intros'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "a long press on Skip Intro opened no menu for the show's intros")
        let firstEpisode = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'After the First Episode'")).firstMatch
        XCTAssertTrue(firstEpisode.exists, "the long press does not offer After the First Episode")
        IOSTest.capture("05-skip-long-press", in: self)
        app.buttons.matching(NSPredicate(format: "label == 'Off'")).firstMatch.tap()
        XCTAssertTrue(IOSTest.wait(for: skip, "exists == false", timeout: 5), "turning the show's intros off from the long press left Skip Intro up")

        closePlayer(app)
        openShowsAndMovies(app)
        let show = app.cells.containing(NSPredicate(format: "label CONTAINS 'Static Bloom'")).firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 10), "Shows & Movies does not list Static Bloom")
        XCTAssertTrue(text(in: show, containing: "Intros: Off").exists, "the row does not say what the show does")
        show.tap()

        let intros = IOSTest.element(app, "titleRules.skip.intro")
        XCTAssertTrue(intros.waitForExistence(timeout: 10), "the show's page has no Intros row")
        XCTAssertTrue(text(in: intros, containing: "Off").exists, "Intros does not show the show's own Off")
        IOSTest.capture("06-show-playback-settings", in: self)
        intros.tap()
        let following = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Default ('")).firstMatch
        XCTAssertTrue(following.waitForExistence(timeout: 10), "Intros offers no choice that follows Settings")
        following.tap()
        XCTAssertTrue(IOSTest.wait(for: intros, "label CONTAINS 'Default ('", timeout: 5) || text(in: intros, containing: "Default (").waitForExistence(timeout: 5), "Intros did not go back to Settings")
        let autoplay = IOSTest.element(app, "titleRules.autoplay")
        for _ in 0..<6 where !autoplay.isHittable {
            scrollContent(app)
        }
        XCTAssertTrue(autoplay.waitForExistence(timeout: 5), "a show's page has no Autoplay Next Episode")
        let countdown = IOSTest.element(app, "titleRules.countdown")
        for _ in 0..<3 where !countdown.exists {
            scrollContent(app)
        }
        XCTAssertTrue(countdown.exists, "a show's page has no Up Next countdown")
        IOSTest.capture("07-show-up-next", in: self)

        IPadDemo.backButton(app).tap()
        let empty = app.staticTexts["No show or movie has settings of its own yet."]
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "Shows & Movies still lists a show that follows Settings again")
        IOSTest.capture("08-shows-and-movies-empty", in: self)
    }
}
