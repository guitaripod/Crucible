import XCTest

/// Drives the demo through the real focus engine, against the real in-app demo library. Every launch is a new install
/// (`CRUCIBLE_FRESH=1`) with the scripted free store (`CRUCIBLE_PRO=free`), so locks, the Crucible Pro row and the paywall are
/// all in play, and none of them may show while the demo runs.
///
/// The app is launched without `CRUCIBLE_MOCK`. While the in-app library is being built, `CRUCIBLE_DEMO_VIA_MOCK=1` points the demo
/// at the mock server instead (`CRUCIBLE_DEMO_URL`), which serves the same shapes.
@MainActor
final class DemoTests: TVTestCase {
    private static let searchQuery = "the"
    private static let stepIDs = ["play", "browse", "search", "fightCard", "whatToWatch", "statistics"]

    override func setUp() {
        continueAfterFailure = false
        TVTest.configureMock()
    }

    private func launch(fresh: Bool = true, extraEnvironment: [String: String] = [:]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchEnvironment["CRUCIBLE_UITEST"] = "1"
        let environment = ProcessInfo.processInfo.environment
        for (key, value) in environment where key == "TZ" || (key.hasPrefix("CRUCIBLE_") && key != "CRUCIBLE_MOCK" && key != "CRUCIBLE_DEMO_URL") {
            app.launchEnvironment[key] = value
        }
        app.launchEnvironment["CRUCIBLE_PRO"] = "free"
        if fresh { app.launchEnvironment["CRUCIBLE_FRESH"] = "1" }
        if environment["CRUCIBLE_DEMO_VIA_MOCK"] == "1", let mock = environment["CRUCIBLE_MOCK"] {
            app.launchEnvironment["CRUCIBLE_DEMO_URL"] = mock
        }
        app.launchEnvironment.merge(extraEnvironment) { _, new in new }
        app.launch()
        return app
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        AppNavigation.element(app, identifier)
    }

    private func waitForWelcome(_ app: XCUIApplication) {
        XCTAssertTrue(element(app, "onboarding.signIn").waitForExistence(timeout: 30), "Welcome never appeared")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.signIn"))
        TVTest.settle()
    }

    private func startDemo(_ app: XCUIApplication) {
        waitForWelcome(app)
        AppNavigation.focusDemo(app)
        TVTest.remote.press(.select)
    }

    private func waitForIntro(_ app: XCUIApplication) {
        XCTAssertTrue(element(app, "demo.intro.start").waitForExistence(timeout: 90), "the intro never appeared")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "demo.intro.start"), "focus should rest on Start exploring")
        TVTest.settle(1.5)
    }

    private func waitForHome(_ app: XCUIApplication) {
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 60), "the main UI never appeared")
        XCTAssertTrue(AppNavigation.firstElement(app, prefix: AppNavigation.homeCardPrefix).waitForExistence(timeout: 60), "Home never showed a card")
        TVTest.settle(1.5)
    }

    private func enterDemo(_ app: XCUIApplication) {
        startDemo(app)
        waitForIntro(app)
        TVTest.remote.press(.select)
        waitForHome(app)
    }

    private func launchIntoHome() -> XCUIApplication {
        let app = launch()
        enterDemo(app)
        return app
    }

    private func openYou(_ app: XCUIApplication) {
        AppNavigation.selectTab("You", in: app)
        XCTAssertTrue(element(app, "you.demo").waitForExistence(timeout: 15), "the Demo library row is missing")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "you.demo"), "the Demo library row should lead the list")
        TVTest.settle()
    }

    private func openTour(_ app: XCUIApplication) {
        openYou(app)
        TVTest.remote.press(.select)
        XCTAssertTrue(element(app, "demo.step.play").waitForExistence(timeout: 15), "the tour never opened")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "demo.step.play"))
        TVTest.settle()
    }

    private static let tourOrder = ["demo.step.play", "demo.step.browse", "demo.step.search", "demo.step.scene", "demo.step.fightCard", "demo.step.whatToWatch", "demo.step.statistics", "demo.connect", "demo.pro", "demo.leave"]

    /// Walks Up or Down the tour list to `identifier`, from wherever focus came back to.
    private func focusTourRow(_ app: XCUIApplication, _ identifier: String) {
        guard let target = Self.tourOrder.firstIndex(of: identifier) else { return XCTFail("unknown row \(identifier)") }
        for _ in 0..<10 {
            if element(app, identifier).hasFocus { return }
            guard let current = Self.tourOrder.firstIndex(where: { element(app, $0).hasFocus }) else {
                TVTest.remote.press(.down)
                TVTest.settle(0.4)
                continue
            }
            TVTest.remote.press(target > current ? .down : .up)
            TVTest.settle(0.4)
        }
        XCTAssertTrue(element(app, identifier).hasFocus, "focus never reached \(identifier)")
    }

    private func isDone(_ app: XCUIApplication, _ step: String) -> Bool {
        element(app, "demo.step.\(step)").value as? String == "Done"
    }

    private func waitForDone(_ app: XCUIApplication, _ step: String, timeout: TimeInterval = 30) {
        let row = element(app, "demo.step.\(step)")
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Done'"), object: row)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: timeout), .completed, "the \(step) step never got its check mark")
    }

    private func press(button title: String, in alert: XCUIElement) {
        let button = alert.buttons[title].firstMatch
        for _ in 0..<3 where !button.hasFocus {
            TVTest.remote.press(.right)
            TVTest.settle(0.5)
        }
        XCTAssertTrue(button.hasFocus, "focus never reached \(title)")
        TVTest.remote.press(.select)
    }

    /// Presses Menu until the player is gone: the tour screen is back, or the finale already covers it (which hides the screen
    /// below from the accessibility tree, so one more Menu would close the finale).
    private func leavePlayer(_ app: XCUIApplication, until screen: XCUIElement) {
        let finale = element(app, "demo.finale.keep")
        for _ in 0..<6 where !screen.exists && !finale.exists {
            TVTest.remote.press(.menu)
            TVTest.settle(2)
        }
        XCTAssertTrue(screen.waitForExistence(timeout: 15) || finale.exists, "Menu leaves the player")
    }

    private func playFromTour(_ app: XCUIApplication) {
        focusTourRow(app, "demo.step.play")
        TVTest.remote.press(.select)
        XCTAssertTrue(app.otherElements["player.view"].waitForExistence(timeout: 90), "the resume item never played")
        TVTest.settle(3)
    }

    private func doStatistics(_ app: XCUIApplication) {
        focusTourRow(app, "demo.step.statistics")
        TVTest.remote.press(.select)
        XCTAssertTrue(app.collectionViews["stats.collection"].waitForExistence(timeout: 90), "Statistics never appeared")
        TVTest.settle(2)
        TVTest.remote.press(.menu)
        XCTAssertTrue(element(app, "demo.step.statistics").waitForExistence(timeout: 15))
        TVTest.settle()
    }

    private func doBrowse(_ app: XCUIApplication) {
        focusTourRow(app, "demo.step.browse")
        TVTest.remote.press(.select)
        XCTAssertTrue(AppNavigation.firstElement(app, prefix: "tv.library.media.").waitForExistence(timeout: 60), "the library grid never appeared")
        TVTest.settle(2)
    }

    private func doSearch(_ app: XCUIApplication) {
        AppNavigation.selectTab("Search", in: app)
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 15))
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "the search keyboard never appeared")
        if app.tabBars.firstMatch.buttons["Search"].hasFocus {
            TVTest.remote.press(.down)
            TVTest.settle(1)
        }
        app.typeText(Self.searchQuery)
        TVTest.settle(3)
    }

    func testWelcomeOffersTheDemoBelowSignIn() {
        let app = launch()
        waitForWelcome(app)
        let demo = app.buttons["onboarding.demo"]
        XCTAssertTrue(demo.exists, "Welcome should offer Try the demo")
        XCTAssertEqual(demo.label, "Try the demo")
        XCTAssertEqual(element(app, "onboarding.demoCaption").label, "No server needed. Explore a fictional library.")
        TVTest.capture("01-welcome", in: self)

        AppNavigation.focusDemo(app)
        TVTest.settle()
        TVTest.capture("02-welcome-demo-focused", in: self)
    }

    func testEnteringShowsTheIntroThenAPopulatedHome() {
        let app = launch()
        startDemo(app)
        waitForIntro(app)
        TVTest.capture("03-intro", in: self)
        XCTAssertTrue(element(app, "demo.steps").exists, "the intro should list the things to try")

        TVTest.remote.press(.select)
        XCTAssertFalse(element(app, "demo.intro.start").waitForExistence(timeout: 3), "Start exploring should close the intro")
        waitForHome(app)
        TVTest.capture("04-home", in: self)
        XCTAssertFalse(element(app, "demo.finale.keep").exists, "the finale must not show before the tour is done")
    }

    func testMenuClosesTheIntroToo() {
        let app = launch()
        startDemo(app)
        waitForIntro(app)
        TVTest.remote.press(.menu)
        waitForHome(app)
        XCTAssertFalse(element(app, "demo.intro.start").exists)
    }

    func testYouListsTheDemoRowAndTheTourAtTheTop() {
        let app = launchIntoHome()
        openYou(app)
        TVTest.capture("05-you", in: self)
        XCTAssertTrue(element(app, "you.demo").label.hasPrefix("Demo library, "))
        YouNavigation.moveFocus(app, to: "you.leaveDemo", limit: 30)
        XCTAssertFalse(element(app, "you.signOut").exists, "Sign Out is replaced by Leave the Demo")
        XCTAssertFalse(element(app, "you.server").exists, "Server & Connection is hidden while the demo runs")
        YouNavigation.moveFocusUp(app, to: "you.demo", limit: 30)

        TVTest.remote.press(.select)
        XCTAssertTrue(element(app, "demo.step.play").waitForExistence(timeout: 15))
        TVTest.settle(1.5)
        TVTest.capture("06-tour", in: self)
        for step in Self.stepIDs {
            XCTAssertTrue(element(app, "demo.step.\(step)").exists, "the \(step) step is missing")
        }
        for step in ["play", "search", "statistics"] {
            XCTAssertFalse(isDone(app, step), "\(step) cannot be done before anything was tried")
        }
        XCTAssertFalse(element(app, "demo.step.poster").exists, "the poster step is an iPhone feature")
        XCTAssertFalse(element(app, "demo.step.download").exists, "downloads are an iPhone feature")
        XCTAssertFalse(element(app, "demo.step.sidebar").exists, "the sidebar that slides over the tabs is the iPhone's")
        XCTAssertTrue(element(app, "demo.connect").exists)
        XCTAssertTrue(element(app, "demo.pro").exists)
        XCTAssertTrue(element(app, "demo.leave").exists)
    }

    func testPlayingATitleTicksThePlayStep() {
        let app = launchIntoHome()
        openTour(app)
        playFromTour(app)
        TVTest.capture("07-playing", in: self)
        leavePlayer(app, until: element(app, "demo.step.play"))
        waitForDone(app, "play")
        TVTest.settle()
        TVTest.capture("08-tour-play-done", in: self)
        XCTAssertFalse(element(app, "demo.finale.keep").waitForExistence(timeout: 4), "one step must not open the finale")
    }

    func testBrowsingTheLibraryAndStatisticsTickTheirSteps() {
        let app = launchIntoHome()
        openTour(app)
        doStatistics(app)
        waitForDone(app, "statistics")
        doBrowse(app)
        AppNavigation.selectTab("You", in: app)
        XCTAssertTrue(element(app, "demo.step.browse").waitForExistence(timeout: 15))
        waitForDone(app, "browse")
        XCTAssertEqual(element(app, "demo.step.play").value as? String, "Show me")
    }

    func testTheDemoOwnersMoviesHeaderReachesEveryButton() {
        let app = launchIntoHome()
        AppNavigation.selectTab("Movies", in: app)
        LibraryHeaderWalk.walk(app, capture: "20-demo-library-header", in: self)
    }

    func testTheFightNightShowsItsCardAndTicksItsStep() {
        let app = launchIntoHome()
        openTour(app)
        focusTourRow(app, "demo.step.fightCard")
        XCTAssertFalse(isDone(app, "fightCard"), "the fight card cannot be done before its page was opened")
        TVTest.remote.press(.select)
        let headline = element(app, "detail.fightCard.bout.Main card.0")
        XCTAssertTrue(headline.waitForExistence(timeout: 30), "the fight night's page never showed its card")
        XCTAssertTrue(headline.label.contains("Varga") && headline.label.contains("Okoro"), "the headline bout does not name its fighters: \(headline.label)")
        TVTest.settle(2)
        TVTest.capture("fight-night", in: self)
        XCTAssertTrue(reach("detail.fightCard.bout.Main card.0", in: app, pressing: .down), "Down never reached the card")
        TVTest.settle(1.5)
        TVTest.capture("fight-card", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(element(app, "detail.fightCard.tape").waitForExistence(timeout: 10), "Select on a bout did not open its tale of the tape")
        TVTest.settle(1.5)
        TVTest.capture("fight-tape", in: self)
        TVTest.remote.press(.menu)
        TVTest.settle(1)
        TVTest.remote.press(.menu)
        XCTAssertTrue(element(app, "demo.step.fightCard").waitForExistence(timeout: 15), "Menu never came back to the tour")
        waitForDone(app, "fightCard")
    }

    /// The scene step types a description, and one press finds the episode it is from, with nothing sent anywhere.
    func testTheSceneStepFindsTheEpisodeTheWordsDescribe() {
        let app = launchIntoHome()
        openTour(app)
        focusTourRow(app, "demo.step.scene")
        TVTest.remote.press(.select)
        let find = app.buttons["Find the Scene"]
        XCTAssertTrue(find.waitForExistence(timeout: 20), "the typed scene gets no offer")
        TVTest.settle(1)
        TVTest.capture("scene-offer", in: self)
        for _ in 0..<6 where !find.hasFocus {
            TVTest.remote.press(.down)
            TVTest.settle(0.6)
        }
        XCTAssertTrue(find.hasFocus, "Down never reached the offer, the focus is on \(AppNavigation.focusedIdentifier(app))")
        TVTest.remote.press(.select)
        let episode = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Low Tide'")).firstMatch
        XCTAssertTrue(episode.waitForExistence(timeout: 20), "the scene was not found")
        TVTest.settle(1.5)
        TVTest.capture("scene-found", in: self)
        AppNavigation.selectTab("You", in: app)
        XCTAssertTrue(element(app, "demo.step.scene").waitForExistence(timeout: 15), "the You tab did not keep the tour")
        waitForDone(app, "scene")
    }

    func testSearchResultsTickTheSearchStep() {
        let app = launchIntoHome()
        doSearch(app)
        TVTest.capture("09-search-results", in: self)
        openYou(app)
        TVTest.remote.press(.select)
        XCTAssertTrue(element(app, "demo.step.search").waitForExistence(timeout: 15))
        waitForDone(app, "search")
    }

    func testLiveTVShowsTheDemoGuide() {
        let app = launchIntoHome()
        AppNavigation.selectTab("Live TV", in: app)
        XCTAssertTrue(element(app, "livetv.guide").waitForExistence(timeout: 30), "the demo has Live TV")
        XCTAssertTrue(TVTest.waitForFocus(app.cells.matching(identifier: "livetv.program").firstMatch, timeout: 30), "the focus lands in the guide")
        TVTest.remote.press(.down)
        TVTest.settle(3)
        TVTest.capture("11-live-tv", in: self)
    }

    /// Opens Statistics in the demo and, while the year is still an estimate, starts the app again: one launch learns the
    /// running time of only so many titles, and the demo's year holds more.
    private func launchUntilEveryPlayIsCounted() -> XCUIApplication {
        var app = launchIntoHome()
        for attempt in 0..<4 {
            openYou(app)
            YouNavigation.openRow(app, "you.statistics")
            XCTAssertTrue(app.collectionViews["stats.collection"].waitForExistence(timeout: 90))
            TVTest.settle(2)
            let estimate = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'estimate'")).firstMatch
            for _ in 0..<10 where estimate.exists { TVTest.settle(1.5) }
            guard estimate.exists, attempt < 3 else { return app }
            app.terminate()
            app = launch(fresh: false)
            XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 90), "the demo should resume into the main UI")
        }
        return app
    }

    func testStatisticsHasEveryRangeUnlocked() {
        let app = launchUntilEveryPlayIsCounted()
        TVTest.capture("10-statistics", in: self)
        for range in ["week", "month", "year", "all"] {
            let chip = app.buttons["stats.range.\(range)"]
            XCTAssertTrue(chip.exists, "the \(range) chip is missing")
            XCTAssertFalse(chip.label.contains("locked"), "the \(range) chip is locked during the demo")
        }
        XCTAssertFalse(app.buttons["stats.libraries"].label.contains("locked"), "the Libraries filter is locked during the demo")

        for _ in 0..<4 where !app.buttons["stats.range.month"].hasFocus {
            TVTest.remote.press(.right)
            TVTest.settle(0.4)
        }
        XCTAssertTrue(app.buttons["stats.range.month"].hasFocus)
        TVTest.remote.press(.select)
        TVTest.settle(2)
        XCTAssertFalse(element(app, "paywall.buy").exists, "Month must not open the paywall during the demo")
        XCTAssertTrue(app.buttons["stats.range.month"].isSelected, "Month should be chosen")
    }

    private func waitForValue(_ element: XCUIElement, _ value: String, timeout: TimeInterval = 10) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == %@", value), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    func testPreviewFreeVersionLocksTheRangesUntilItIsTurnedOff() {
        let app = launchIntoHome()
        openYou(app)
        let row = element(app, "you.demoFreePreview")
        XCTAssertTrue(row.waitForExistence(timeout: 15), "the demo offers Preview Free Version")
        XCTAssertEqual(row.value as? String, "Off", "the demo starts with everything unlocked")
        YouNavigation.openRow(app, "you.demoFreePreview")
        XCTAssertTrue(waitForValue(row, "On"), "selecting the row turned the preview on")
        TVTest.capture("12-free-preview-on", in: self)
        YouNavigation.openRow(app, "you.statistics")
        XCTAssertTrue(app.collectionViews["stats.collection"].waitForExistence(timeout: 90))
        TVTest.settle(2)
        XCTAssertTrue(app.buttons["stats.range.month"].label.contains("locked"), "Month is locked in the free preview")
        TVTest.capture("13-free-preview-statistics", in: self)
        TVTest.remote.press(.menu)
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        YouNavigation.moveFocusUp(app, to: "you.demoFreePreview")
        TVTest.remote.press(.select)
        XCTAssertTrue(waitForValue(row, "Off"), "selecting the row again turned the preview off")
        YouNavigation.openRow(app, "you.statistics")
        XCTAssertTrue(app.collectionViews["stats.collection"].waitForExistence(timeout: 90))
        TVTest.settle(2)
        XCTAssertFalse(app.buttons["stats.range.month"].label.contains("locked"), "with the preview off every range is open")
    }

    func testTheDemosHomeSwitchesToTheKidsProfileAndBack() {
        let app = launchIntoHome()
        openYou(app)
        YouNavigation.moveFocus(app, to: "you.activity")
        XCTAssertTrue(element(app, "you.dashboard").exists, "the demo's owner has the Server Dashboard")
        YouNavigation.moveFocusUp(app, to: "you.switchProfile")
        TVTest.remote.press(.select)
        let kids = element(app, "profiles.8c2f6a4d1e9b3c75")
        XCTAssertTrue(kids.waitForExistence(timeout: 20), "the demo's Home lists Kids")
        XCTAssertTrue(element(app, "profiles.5a3e9c1f7b2d4e60").exists, "the demo's Home lists Sam")
        TVTest.settle(1)
        TVTest.capture("14-demo-profiles", in: self)
        YouNavigation.moveFocus(app, to: "profiles.8c2f6a4d1e9b3c75")
        TVTest.remote.press(.select)
        waitForHome(app)
        openYou(app)
        let switchRow = element(app, "you.switchProfile")
        XCTAssertTrue(switchRow.waitForExistence(timeout: 20))
        XCTAssertTrue(switchRow.label.contains("Kids") || (switchRow.value as? String ?? "").contains("Kids"), "You names Kids, not \(switchRow.label)")
        YouNavigation.moveFocus(app, to: "you.activity")
        XCTAssertFalse(element(app, "you.dashboard").exists, "a managed profile gets no owner tools")
        TVTest.capture("15-kids", in: self)
        YouNavigation.moveFocusUp(app, to: "you.switchProfile")
        TVTest.remote.press(.select)
        let owner = element(app, "profiles.d3a41e7b5c9f4a2e")
        XCTAssertTrue(owner.waitForExistence(timeout: 20))
        YouNavigation.moveFocusUp(app, to: "profiles.d3a41e7b5c9f4a2e")
        TVTest.remote.press(.select)
        waitForHome(app)
        openYou(app)
        TVTest.settle(3)
        YouNavigation.moveFocus(app, to: "you.activity")
        XCTAssertTrue(element(app, "you.dashboard").waitForExistence(timeout: 20), "back as the owner, the owner's tools return")
    }

    func testCrucibleProRowStillShowsThePaywallDuringTheDemo() {
        let app = launchIntoHome()
        openYou(app)
        YouNavigation.openRow(app, "you.pro")
        XCTAssertTrue(element(app, "paywall.buy").waitForExistence(timeout: 30), "the Crucible Pro row must open the paywall in the demo")
        TVTest.settle(1.5)
        TVTest.capture("11-paywall", in: self)
        TVTest.remote.press(.menu)
        XCTAssertTrue(element(app, "you.pro").waitForExistence(timeout: 15))
    }

    func testFinishingTheTourShowsTheFinaleOnceAndNeverOverThePlayer() {
        let app = launchIntoHome()
        openTour(app)
        doStatistics(app)
        doBrowse(app)
        doSearch(app)
        AppNavigation.selectTab("You", in: app)
        XCTAssertTrue(element(app, "demo.step.play").waitForExistence(timeout: 15))
        playFromTour(app)

        let finale = element(app, "demo.finale.keep")
        XCTAssertFalse(finale.waitForExistence(timeout: 8), "the finale must wait while the player is up")
        TVTest.capture("12-player-no-finale", in: self)

        leavePlayer(app, until: element(app, "demo.step.play"))
        XCTAssertTrue(finale.waitForExistence(timeout: 20), "the finale never appeared after the player closed")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "demo.finale.connect"))
        TVTest.settle(1.5)
        TVTest.capture("13-finale", in: self)

        TVTest.remote.press(.down)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "demo.finale.pro"))
        TVTest.settle()
        TVTest.capture("14-finale-pro-focused", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(element(app, "paywall.buy").waitForExistence(timeout: 30), "See Crucible Pro opens the paywall")
        TVTest.settle(1.5)
        TVTest.remote.press(.menu)
        XCTAssertTrue(finale.waitForExistence(timeout: 15), "closing the paywall returns to the finale")

        TVTest.remote.press(.down)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "demo.finale.keep"))
        TVTest.remote.press(.select)
        XCTAssertFalse(finale.waitForExistence(timeout: 3), "Keep exploring should close the finale")
        XCTAssertTrue(element(app, "demo.step.play").exists)

        playFromTour(app)
        leavePlayer(app, until: element(app, "demo.step.play"))
        XCTAssertFalse(finale.waitForExistence(timeout: 8), "the finale shows once")
    }

    func testMenuClosesTheFinale() {
        let app = launchIntoHome()
        openTour(app)
        doStatistics(app)
        doBrowse(app)
        doSearch(app)
        AppNavigation.selectTab("You", in: app)
        playFromTour(app)
        leavePlayer(app, until: element(app, "demo.step.play"))
        XCTAssertTrue(element(app, "demo.finale.keep").waitForExistence(timeout: 20))
        TVTest.remote.press(.menu)
        XCTAssertFalse(element(app, "demo.finale.keep").waitForExistence(timeout: 3), "Menu closes the finale like Keep exploring")
    }

    func testLeavingAsksFirstAndReturnsToWelcome() {
        let app = launchIntoHome()
        openYou(app)
        YouNavigation.moveFocus(app, to: "you.leaveDemo", limit: 30)
        TVTest.remote.press(.select)
        let alert = app.alerts["Leave the Demo?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        TVTest.settle()
        TVTest.capture("15-leave-confirmation", in: self)
        TVTest.remote.press(.menu)
        XCTAssertFalse(alert.waitForExistence(timeout: 3), "Menu cancels the confirmation")
        XCTAssertTrue(element(app, "you.leaveDemo").exists, "cancelling stays in the demo")

        TVTest.remote.press(.select)
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        press(button: "Leave the Demo", in: alert)
        waitForWelcome(app)
        XCTAssertTrue(app.buttons["onboarding.demo"].exists, "after leaving, Welcome offers the demo again")
        TVTest.capture("16-welcome-after-leaving", in: self)
    }

    func testTheTourCanLeaveTheDemoToo() {
        let app = launchIntoHome()
        openTour(app)
        focusTourRow(app, "demo.leave")
        TVTest.remote.press(.select)
        let alert = app.alerts["Leave the Demo?"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        press(button: "Leave the Demo", in: alert)
        waitForWelcome(app)
    }

    func testConnectYourPlexServerLeavesTheDemoAfterAskingToo() {
        let app = launchIntoHome()
        openTour(app)
        focusTourRow(app, "demo.connect")
        TVTest.remote.press(.select)
        let alert = app.alerts["Connect your own server"]
        XCTAssertTrue(alert.waitForExistence(timeout: 10))
        TVTest.settle()
        TVTest.capture("17-connect-confirmation", in: self)
        press(button: "Connect", in: alert)
        waitForWelcome(app)
    }

    func testRelaunchingMidDemoResumesItWithoutTheIntro() {
        let app = launchIntoHome()
        openTour(app)
        doStatistics(app)
        waitForDone(app, "statistics")
        openYou(app)
        let progress = element(app, "you.demo").label
        XCTAssertTrue(progress.hasPrefix("Demo library, "))
        app.terminate()

        let relaunched = launch(fresh: false)
        XCTAssertTrue(relaunched.tabBars.firstMatch.waitForExistence(timeout: 90), "the demo should resume into the main UI, not Welcome")
        XCTAssertFalse(element(relaunched, "onboarding.signIn").exists)
        XCTAssertFalse(element(relaunched, "demo.intro.start").waitForExistence(timeout: 4), "the intro shows once per demo")
        TVTest.settle(2)
        openYou(relaunched)
        XCTAssertEqual(element(relaunched, "you.demo").label, progress, "the tour progress survives a relaunch")
        TVTest.capture("18-resumed", in: self)
    }

    func testLeavingForgetsTheDemoForGood() {
        let app = launchIntoHome()
        openYou(app)
        YouNavigation.moveFocus(app, to: "you.leaveDemo", limit: 30)
        TVTest.remote.press(.select)
        press(button: "Leave the Demo", in: app.alerts["Leave the Demo?"])
        waitForWelcome(app)
        app.terminate()

        let relaunched = launch(fresh: false)
        waitForWelcome(relaunched)
        XCTAssertFalse(relaunched.tabBars.firstMatch.exists, "a left demo must not come back")
    }

    /// Brings focus to the search keyboard of the Search tab the tour just opened.
    private func focusSearchKeyboard(_ app: XCUIApplication) {
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 15), "the search keyboard never appeared")
        if app.keyboards.keys.matching(NSPredicate(format: "hasFocus == true")).count == 0 {
            TVTest.remote.press(.down)
            TVTest.settle(1)
        }
    }

    func testTheFinaleWaitsForTheTypingToStopWhenSearchIsTheLastStep() {
        let app = launchIntoHome()
        openTour(app)
        doStatistics(app)
        doBrowse(app)
        AppNavigation.selectTab("You", in: app)
        XCTAssertTrue(element(app, "demo.step.play").waitForExistence(timeout: 15))
        playFromTour(app)
        leavePlayer(app, until: element(app, "demo.step.play"))
        waitForDone(app, "play")
        focusTourRow(app, "demo.step.search")
        TVTest.remote.press(.select)
        focusSearchKeyboard(app)

        let finale = element(app, "demo.finale.keep")
        for letter in ["t", "h", "e"] {
            app.typeText(letter)
            TVTest.settle(0.4)
            XCTAssertFalse(finale.exists, "the finale covered the keyboard while \(letter) was being typed")
        }
        TVTest.settle(1)
        XCTAssertTrue(app.buttons["search.top.play"].exists, "the results of the query should be showing")
        XCTAssertFalse(finale.exists, "the finale must not land right after the last letter")
        TVTest.capture("15-search-results-no-finale", in: self)

        XCTAssertTrue(finale.waitForExistence(timeout: 20), "the finale never appeared once the typing stopped")
        TVTest.capture("16-finale-after-typing", in: self)
        TVTest.settle(1)
        for _ in 0..<4 where AppNavigation.focusedIdentifier(app) != "demo.finale.keep" {
            TVTest.remote.press(.down)
            TVTest.settle(0.6)
        }
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "demo.finale.keep"), "focus never reached Keep exploring, it is on \(AppNavigation.focusedIdentifier(app))")
        TVTest.remote.press(.select)
        XCTAssertFalse(finale.waitForExistence(timeout: 3), "Keep exploring should close the finale")
        XCTAssertTrue(app.buttons["search.top.play"].exists, "the results are still there after the finale")
    }

    /// Moves down from the tab bar into Home's first row of cards, then along it until the focused card names `title`.
    private func focusHomeCard(_ app: XCUIApplication, named title: String) -> Bool {
        guard AppNavigation.move(app, .down, untilFocusHasPrefix: AppNavigation.homeCardPrefix, limit: 4) else { return false }
        for _ in 0..<12 {
            if AppNavigation.focusedElement(app).label.contains(title) { return true }
            TVTest.remote.press(.right)
            TVTest.settle(0.5)
        }
        return AppNavigation.focusedElement(app).label.contains(title)
    }

    func testPaperLanternsOffersEssentialsOnceAndSkipsItsAnimeOnlyEpisodes() {
        let app = launchIntoHome()
        XCTAssertTrue(focusHomeCard(app, named: "Paper Lanterns"), "Home has no Paper Lanterns card, focus is on \(AppNavigation.focusedIdentifier(app)): \(AppNavigation.focusedElement(app).label)")
        TVTest.remote.longPress(.select, duration: 1.6)
        TVTest.settle(1)
        XCTAssertTrue(AppNavigation.focusMenuItem(app, "Go to Show"), "the card's menu has no Go to Show")
        TVTest.remote.press(.select)

        let offer = app.buttons["detail.action.essentialsOffer"]
        XCTAssertTrue(offer.waitForExistence(timeout: 30), "Paper Lanterns never offered Essentials")
        XCTAssertTrue(offer.label.contains("Skip the 11 anime-only episodes"), offer.label)
        for _ in 0..<4 where !offer.hasFocus {
            TVTest.remote.press(.right)
            TVTest.settle(0.5)
        }
        XCTAssertTrue(offer.hasFocus, "focus never reached the offer, it is on \(AppNavigation.focusedIdentifier(app))")
        TVTest.settle(2)
        TVTest.capture("17-essentials-offer", in: self)

        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(offer, timeout: 10), "accepting should retire the offer")
        let episodes = app.buttons["detail.action.essentials"]
        XCTAssertTrue(episodes.waitForExistence(timeout: 10), "the show has no Episodes button")
        XCTAssertEqual(episodes.label, "Episodes: Skip Anime-Only")
        TVTest.settle(1.5)
        TVTest.capture("18-essentials-on", in: self)
    }

    private func focused(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier
    }

    /// Presses `button` until focus rests on `identifier`, at most six times; returns whether it got there.
    private func reach(_ identifier: String, in app: XCUIApplication, pressing button: XCUIRemote.Button) -> Bool {
        for _ in 0..<6 where focused(app) != identifier {
            TVTest.remote.press(button)
            TVTest.settle(0.6)
        }
        return focused(app) == identifier
    }

    func testWhatToWatchAnswersItsExamplesFromPreparedPicks() {
        let app = launch(extraEnvironment: ["CRUCIBLE_OPEN": "whattowatch"])
        startDemo(app)
        waitForIntro(app)
        TVTest.remote.press(.select)
        XCTAssertTrue(element(app, "watch.example.0").waitForExistence(timeout: 90), "What to Watch never opened in the demo")
        TVTest.settle(2)
        XCTAssertFalse(element(app, "watch.own").exists, "the demo offers a request it cannot answer")
        TVTest.capture("watch-ask", in: self)
        XCTAssertTrue(reach("watch.example.1", in: app, pressing: .down), "focus never reached the second example, it is on \(focused(app))")
        TVTest.remote.press(.select)
        let picks = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'watch.pick.'"))
        XCTAssertTrue(picks.firstMatch.waitForExistence(timeout: 30), "the demo gave no picks")
        TVTest.settle(1.5)
        XCTAssertGreaterThanOrEqual(picks.count, 3)
        TVTest.capture("watch-picks", in: self)
    }

    func testAShowStartedInTheDemoWritesItsPreparedRecap() {
        let app = launch(extraEnvironment: ["CRUCIBLE_OPEN_LINK": "crucible://item/2005?type=show"])
        startDemo(app)
        waitForIntro(app)
        TVTest.remote.press(.select)
        XCTAssertTrue(element(app, "detail.action.primary").waitForExistence(timeout: 90), "the show page never opened in the demo")
        TVTest.settle(2)
        XCTAssertTrue(reach("detail.action.primary", in: app, pressing: .down), "focus never reached the show's buttons, it is on \(focused(app))")
        let reached = reach("detail.action.previouslyOn", in: app, pressing: .right)
        TVTest.capture("recap-page", in: self)
        XCTAssertTrue(reached, "the show has no Previously On in the demo, focus is on \(focused(app))")
        TVTest.remote.press(.select)
        let choice = app.alerts.firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5), "the demo offers no recap of the episodes it starts with")
        TVTest.settle(1)
        TVTest.capture("recap-choice", in: self)
        TVTest.remote.press(.select)
        let text = element(app, "detail.synopsis.text")
        XCTAssertTrue(text.waitForExistence(timeout: 30), "no recap came back")
        TVTest.settle(1)
        TVTest.capture("recap", in: self)
        XCTAssertGreaterThan(text.label.count, 40)
    }
}
