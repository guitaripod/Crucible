import XCTest

/// The App Store's 13-inch iPad screens, captured in landscape from the built-in demo with the sidebar showing, as an owner of
/// Crucible Pro so no offer covers a screen. Runs only on an iPad with `CRUCIBLE_STORE_SHOTS=1` (set by `marketing/store/shoot-ipad.sh`);
/// the captures are composed by `marketing/store/compose.py`.
@MainActor
final class IPadStoreShots: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
        try XCTSkipUnless(UIDevice.current.userInterfaceIdiom == .pad, "iPad only")
        try XCTSkipUnless(ProcessInfo.processInfo.environment["CRUCIBLE_STORE_SHOTS"] == "1", "store captures only")
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func press(_ app: XCUIApplication, _ key: String, _ flags: XCUIElement.KeyModifierFlags = .command, settle: TimeInterval = 3) {
        app.typeKey(key, modifierFlags: flags)
        IOSTest.settle(settle)
        XCTAssertEqual(app.state, .runningForeground, "the app stopped after \(key)")
    }

    /// Opens the poster called `title`; the last match is the library grid's, after a Continue banner or a Recently Watched rail.
    private func open(_ title: String, in app: XCUIApplication) {
        IPadDemo.reveal(title, in: app)
        let matches = app.cells.containing(NSPredicate(format: "label CONTAINS %@", title))
        XCTAssertTrue(matches.firstMatch.waitForExistence(timeout: 60), "\(title) is not on screen")
        let cell = matches.allElementsBoundByIndex.last ?? matches.firstMatch
        cell.tap()
        XCTAssertTrue(IPadDemo.backButton(app).waitForExistence(timeout: 30), "\(title) did not open")
        IOSTest.settle(4)
    }

    /// Brings back the player's controls and taps its close button.
    private func closePlayer(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        IOSTest.settle(1)
        let close = ["Close", "Done", "Dismiss"].lazy.map { app.buttons[$0].firstMatch }.first { $0.exists }
        XCTAssertNotNil(close, "the player has no close button")
        close?.tap()
        XCTAssertTrue(IOSTest.wait(for: IPadDemo.backButton(app), "exists == true", timeout: 20), "the player did not close")
        IOSTest.settle(2)
    }

    /// Drags the content column (right of the sidebar) up by half the screen.
    private func scrollContent(_ app: XCUIApplication) {
        let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.75))
        from.press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.6, dy: 0.3)))
        IOSTest.settle(1)
    }

    /// Opens You › Settings › Integrations. You comes with Command-4, because in the sidebar its name is a section's title.
    private func openIntegrations(_ app: XCUIApplication) {
        press(app, "4")
        let settingsRow = IOSTest.element(app, "you.settings")
        for _ in 0..<10 where !settingsRow.isHittable {
            scrollContent(app)
        }
        XCTAssertTrue(settingsRow.waitForExistence(timeout: 20), "You has no Settings row")
        settingsRow.tap()
        let settings = app.collectionViews["settings.root"]
        XCTAssertTrue(settings.waitForExistence(timeout: 30), "Settings did not open")
        let category = IOSTest.element(app, "settings.category.integrations")
        for _ in 0..<6 where !category.isHittable {
            settings.swipeUp()
        }
        XCTAssertTrue(category.waitForExistence(timeout: 20), "Settings has no Integrations")
        category.tap()
    }

    /// Taps `destination` in Integrations, then its Connect, waits for the account it signs in to and goes back.
    private func connect(_ destination: String, button: String, account: String, in app: XCUIApplication) {
        let row = IOSTest.element(app, destination)
        XCTAssertTrue(row.waitForExistence(timeout: 20), "Integrations has no \(destination)")
        row.tap()
        let connect = IOSTest.element(app, button)
        XCTAssertTrue(connect.waitForExistence(timeout: 30), "\(destination) offers no Connect")
        connect.tap()
        XCTAssertTrue(IOSTest.element(app, account).waitForExistence(timeout: 60), "\(destination) never connected")
        IOSTest.settle(2)
        IPadDemo.backButton(app).tap()
        IOSTest.settle(2)
    }

    /// Connects the demo's stand-in Trakt and Seerr, so the screens show what both add: Trakt's score on a title, Everything in
    /// Statistics and Seerr's titles in Search.
    private func connectIntegrations(_ app: XCUIApplication) {
        openIntegrations(app)
        connect("settings.dest.trakt", button: "trakt.connect", account: "trakt.profile", in: app)
        connect("settings.dest.seerr", button: "seerr.connect", account: "seerr.user", in: app)
        press(app, "1", settle: 4)
        XCTAssertTrue(IOSTest.wait(for: IPadDemo.homeTitle(app), "exists == true", timeout: 30), "Home did not come back")
    }

    func testCapturesTheStoreScreens() {
        let app = IPadDemo.enter(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(4)
        connectIntegrations(app)
        XCTAssertNotNil(IPadDemo.libraryEntry(app, ["Movies"]), "the sidebar is not showing")
        IOSTest.capture("01-home", in: self)

        press(app, "2", settle: 5)
        IOSTest.capture("02-library", in: self)

        open("Cold Meridian", in: app)
        IOSTest.capture("03-detail", in: self)
        captureCommunity(app)
        press(app, "[")

        guard let shows = IPadDemo.libraryEntry(app, ["TV Shows", "Shows"]) else {
            XCTFail("the sidebar has no TV Shows library")
            return
        }
        shows.tap()
        IOSTest.settle(4)
        open("The Salt Road", in: app)
        app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        app.collectionViews.firstMatch.swipeUp(velocity: .slow)
        IOSTest.settle(2)
        IOSTest.capture("04-show", in: self)

        press(app, " ", [], settle: 2)
        let skip = app.buttons["Skip Intro"]
        XCTAssertTrue(skip.waitForExistence(timeout: 45), "the episode never offered Skip Intro")
        IOSTest.settle(4)
        IOSTest.capture("05-player", in: self)
        closePlayer(app)

        press(app, "[")
        open("Paper Lanterns", in: app)
        let accept = app.buttons["Skip Them"]
        XCTAssertTrue(accept.waitForExistence(timeout: 30), "Paper Lanterns never offered Essentials")
        for _ in 0..<3 where accept.frame.maxY > app.frame.height * 0.8 {
            app.collectionViews.firstMatch.swipeUp(velocity: .slow)
            IOSTest.settle(1)
        }
        IOSTest.settle(2)
        IOSTest.capture("04c-essentials", in: self)
        press(app, "[")

        press(app, "f")
        let field = app.searchFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 30), "Command-F did not open Search")
        field.typeText("hal\n")
        IOSTest.settle(4)
        IOSTest.capture("06-search", in: self)
        field.tap()
        field.typeKey("a", modifierFlags: .command)
        field.typeText("orchard\n")
        IOSTest.settle(4)
        IOSTest.capture("06b-search-request", in: self)

        press(app, "s", [.command, .shift], settle: 8)
        IOSTest.capture("07-stats", in: self)

        press(app, "y", settle: 5)
        IOSTest.capture("08-history", in: self)

        captureEyeComfort(app)
        captureWhatToWatch(app)
    }

    /// Only Live TV's guide from its tab in the sidebar, for adding its screen to a set without the whole tour.
    func testCapturesLiveTV() {
        let app = IPadDemo.enter(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(4)
        guard let live = IPadDemo.libraryEntry(app, ["Live TV"]) else {
            XCTFail("the sidebar has no Live TV")
            return
        }
        live.tap()
        XCTAssertTrue(IOSTest.element(app, "livetv.guide").waitForExistence(timeout: 30), "Live TV did not open")
        IOSTest.settle(8)
        IOSTest.capture("11-livetv", in: self)
    }

    /// Only Eye Comfort's page in Evening, for adding its screen to a set without the whole tour.
    func testCapturesEyeComfort() {
        let app = IPadDemo.enter(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(4)
        captureEyeComfort(app)
    }

    /// Opens Eye Comfort's page from You, captures it in Bedtime and in Evening and leaves the light off again.
    private func captureEyeComfort(_ app: XCUIApplication) {
        press(app, "4")
        let row = IOSTest.element(app, "you.eyeComfort")
        for _ in 0..<3 where !row.exists && IPadDemo.backButton(app).exists {
            IPadDemo.backButton(app).tap()
            IOSTest.settle(2)
        }
        for _ in 0..<10 where !row.isHittable {
            scrollContent(app)
        }
        XCTAssertTrue(row.waitForExistence(timeout: 20), "You has no Eye Comfort row")
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        XCTAssertTrue(app.sliders["Bedtime Warmth"].firstMatch.waitForExistence(timeout: 20), "Eye Comfort's page did not open")
        for (light, name) in [("Bedtime", "12b-eye-comfort-bedtime"), ("Evening", "12-eye-comfort")] {
            app.buttons[light].firstMatch.tap()
            IOSTest.settle(2)
            IOSTest.capture(name, in: self)
        }
        app.buttons["Off"].firstMatch.tap()
    }

    /// Only What to Watch, for adding its screen to a set without the whole tour.
    func testCapturesWhatToWatch() {
        let app = IPadDemo.enter(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(4)
        captureWhatToWatch(app)
    }

    /// Only Cold Meridian's Trakt community, for adding its screen to a set without the whole tour.
    func testCapturesCommunity() {
        let app = IPadDemo.enter(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(4)
        connectIntegrations(app)
        press(app, "2", settle: 5)
        open("Cold Meridian", in: app)
        captureCommunity(app)
    }

    /// Walks the open title down to its Trakt community and lifts the pulse to just under the top, so the screen shows Trakt's
    /// score and how the votes spread, who is watching, what people say and the first comments.
    private func captureCommunity(_ app: XCUIApplication) {
        let pulse = IOSTest.element(app, "trakt.community.pulse")
        for _ in 0..<12 where !(pulse.exists && pulse.isHittable) {
            scrollContent(app)
        }
        XCTAssertTrue(pulse.waitForExistence(timeout: 30), "the title shows no Trakt community")
        let lift = pulse.frame.minY - app.frame.height * 0.2
        if lift > 24 {
            let origin = app.coordinate(withNormalizedOffset: .zero)
            let x = app.frame.width * 0.75
            let from = origin.withOffset(CGVector(dx: x, dy: app.frame.height * 0.85))
            from.press(forDuration: 0.05, thenDragTo: origin.withOffset(CGVector(dx: x, dy: app.frame.height * 0.85 - lift)), withVelocity: .slow, thenHoldForDuration: 0.5)
        }
        IOSTest.settle(3)
        IOSTest.capture("10-community", in: self)
    }

    /// Asks the demo's second example on Home's What to Watch and captures its picks.
    private func captureWhatToWatch(_ app: XCUIApplication) {
        press(app, "1", settle: 4)
        let entry = IOSTest.element(app, "home.whatToWatch")
        XCTAssertTrue(entry.waitForExistence(timeout: 30), "Home has no What to Watch button")
        entry.tap()
        let request = IOSTest.element(app, "watch.example.1")
        XCTAssertTrue(request.waitForExistence(timeout: 15), "What to Watch never opened")
        request.tap()
        let pick = app.cells.matching(NSPredicate(format: "identifier BEGINSWITH 'watch.pick.'")).firstMatch
        XCTAssertTrue(pick.waitForExistence(timeout: 30), "the demo gave no picks")
        IOSTest.settle(3)
        IOSTest.capture("09-what-to-watch", in: self)
    }
}
