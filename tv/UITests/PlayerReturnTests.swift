import XCTest

/// Coming back from the player after more than one episode: the page underneath has moved on with the viewer, so focus lands on the
/// episode they left, or on the next one when they left in the credits, and never on the one the evening started with.
@MainActor
final class PlayerReturnTests: PlayerTestCase {
    private static let show = "2001"
    private static let penultimate = "4017"
    private static let finale = "4018"
    private static let nextPremiere = "4019"
    private static let nextSeason = "3003"

    override func setUp() {
        super.setUp()
        TVTest.resetMock()
        setFlags("clip_markers=1")
    }

    /// The app goes first: left running it would report where it stands to the mock just put back.
    override func tearDown() {
        XCUIApplication().terminate()
        TVTest.resetMock()
        super.tearDown()
    }

    /// Two episodes to the end of the season and a few seconds of the next season's first: the page opens on that season.
    func testMenuInALaterSeasonLandsOnThatEpisode() {
        setProgress(Self.penultimate, seconds: 104)
        let app = open(show: Self.show)
        focusEpisode(Self.penultimate, in: app)
        TVTest.remote.press(.playPause)
        XCTAssertTrue(waitForPlayback(in: app))
        playNextFromTheCredits(in: app)
        XCTAssertTrue(waitForPlaying(Self.finale), "the season's last episode plays")
        TVTest.settle(4)
        for _ in 0..<10 { TVTest.remote.press(.right) }
        playNextFromTheCredits(in: app)
        XCTAssertTrue(waitForPlaying(Self.nextPremiere), "the next season's first episode plays")
        TVTest.settle(4)

        leavePlayer(in: app)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.episode.\(Self.nextPremiere)", timeout: 8), "focus is on \(focused(in: app))")
        TVTest.capture("01-back-on-the-episode-left", in: self)
        XCTAssertTrue(app.staticTexts["Season 3"].exists, "the page shows the season of the episode")
        TVTest.settle(6)
        XCTAssertEqual(focused(in: app), "detail.episode.\(Self.nextPremiere)", "reading the server again leaves focus where it is")
        TVTest.capture("02-after-the-server-was-read", in: self)
        TVTest.remote.press(.up)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "tv.chip.\(Self.nextSeason)", timeout: 5), "Up lands on the season: \(focused(in: app))")
    }

    /// Leaving while the credits roll means the episode is over: the cursor waits on the one after it, and the one before is watched.
    func testMenuInTheCreditsLandsOnTheNextEpisode() {
        setProgress(Self.episode, seconds: 104)
        let app = open(show: Self.show)
        focusEpisode(Self.episode, in: app)
        TVTest.remote.press(.playPause)
        XCTAssertTrue(waitForPlayback(in: app))
        XCTAssertTrue(waitForFocusedUpNextCard(in: app))
        TVTest.remote.press(.menu)
        TVTest.settle(1)

        leavePlayer(in: app)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.episode.\(Self.nextEpisode)", timeout: 8), "focus is on \(focused(in: app))")
        TVTest.capture("01-back-on-the-next-episode", in: self)
        let left = app.descendants(matching: .any)["detail.episode.\(Self.episode)"]
        XCTAssertEqual(left.value as? String, "Watched", "the finished episode is marked")
        TVTest.settle(6)
        XCTAssertEqual(focused(in: app), "detail.episode.\(Self.nextEpisode)")
    }

    /// Nothing about the way back waits for the server: with every answer nine seconds late the cursor still lands at once.
    func testTheCursorLandsWhileTheServerIsSlow() {
        setProgress(Self.episode, seconds: 104)
        let app = open(show: Self.show)
        focusEpisode(Self.episode, in: app)
        TVTest.remote.press(.playPause)
        XCTAssertTrue(waitForPlayback(in: app))
        playNextFromTheCredits(in: app)
        XCTAssertTrue(waitForPlaying(Self.nextEpisode))
        TVTest.settle(4)
        setFlags("latency_ms=9000")
        let started = Date()
        leavePlayer(in: app)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.episode.\(Self.nextEpisode)", timeout: 6), "focus is on \(focused(in: app))")
        XCTAssertLessThan(Date().timeIntervalSince(started), 7)
        TVTest.capture("01-back-while-the-server-is-slow", in: self)
        setFlags("latency_ms=0")
        XCTAssertTrue(waitForReport(Self.nextEpisode, state: "stopped", since: 0, timeout: 40), "the stop reaches the mock before the next test starts")
    }

    /// An episode's own page turns into the page of the episode the viewer got to, with Play in focus.
    func testAnEpisodePageBecomesThePageOfTheEpisodeLeft() {
        setProgress(Self.episode, seconds: 104)
        let app = launch(opening: "crucible://item/\(Self.episode)?type=episode")
        enterContent(app)
        TVTest.remote.press(.select)
        XCTAssertTrue(waitForPlayback(in: app))
        playNextFromTheCredits(in: app)
        XCTAssertTrue(waitForPlaying(Self.nextEpisode))
        TVTest.settle(4)

        leavePlayer(in: app)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.action.primary", timeout: 8), "focus is on \(focused(in: app))")
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", "season 2 episode 6")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 5), "the page is the one of the episode left")
        TVTest.capture("01-page-of-the-episode-left", in: self)
        TVTest.settle(4)
        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForNoElement(app.buttons["detail.action.primary"], timeout: 10), "Menu goes back past the page, not to the episode before")
    }

    /// Home's card of the show is now the episode the viewer got to, in Up Next while it has barely begun, and focus is on it.
    func testHomeKeepsFocusOnTheShowItWasPlayedFrom() {
        setProgress(Self.episode, seconds: 104)
        let app = launch(opening: nil)
        let started = "home.card.continueWatching.\(Self.episode)"
        XCTAssertTrue(app.descendants(matching: .any)[started].waitForExistence(timeout: 60), "Continue Watching never listed the episode")
        TVTest.settle(2)
        for _ in 0..<10 where focused(in: app) != started {
            TVTest.remote.press(focused(in: app).hasPrefix("home.card.") ? .right : .down)
            TVTest.settle(0.6)
        }
        XCTAssertEqual(focused(in: app), started)
        TVTest.remote.press(.playPause)
        XCTAssertTrue(waitForPlayback(in: app))
        playNextFromTheCredits(in: app)
        XCTAssertTrue(waitForPlaying(Self.nextEpisode))
        TVTest.settle(4)

        leavePlayer(in: app)
        let reached = "home.card.upNext.\(Self.nextEpisode)"
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: reached, timeout: 8), "focus is on \(focused(in: app))")
        TVTest.capture("01-home-on-the-episode-left", in: self)
        TVTest.settle(6)
        XCTAssertTrue(focused(in: app).hasSuffix(".\(Self.nextEpisode)"), "reading the server again leaves focus on the episode: \(focused(in: app))")
    }

    private func open(show: String) -> XCUIApplication {
        let app = launch(opening: "crucible://item/\(show)?type=show")
        enterContent(app)
        return app
    }

    private func launch(opening link: String?) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += ["-playbackResumePoints", "<data></data>", "-streamingQuality", Self.defaultQuality]
        app.launchArguments += ["-autoplayNextEpisode", "<false/>", "-skipIntroMode", "2"]
        for (key, value) in ProcessInfo.processInfo.environment where key.hasPrefix("CRUCIBLE_") {
            app.launchEnvironment[key] = value
        }
        app.launchEnvironment["CRUCIBLE_UITEST"] = "1"
        app.launchEnvironment["CRUCIBLE_OPEN_LINK"] = link
        app.launch()
        return app
    }

    /// A link that opens a screen leaves focus on the tab bar, so the first Down enters the content.
    private func enterContent(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["detail.action.primary"].waitForExistence(timeout: 60), "the page never appeared")
        TVTest.settle(1)
        for _ in 0..<4 {
            if TVTest.waitForFocus(on: app, identifier: "detail.action.primary", timeout: 2) { return }
            TVTest.remote.press(.down)
        }
        XCTFail("the page never took focus: \(focused(in: app))")
    }

    private func focusEpisode(_ ratingKey: String, in app: XCUIApplication) {
        let target = "detail.episode.\(ratingKey)"
        for _ in 0..<8 where !focused(in: app).hasPrefix("detail.episode.") {
            TVTest.remote.press(.down)
            TVTest.settle(0.4)
        }
        for _ in 0..<14 {
            let now = focused(in: app)
            if now == target { return }
            TVTest.remote.press(now > target ? .left : .right)
            TVTest.settle(0.4)
        }
        XCTFail("focus never reached \(target): \(focused(in: app))")
    }

    private func playNextFromTheCredits(in app: XCUIApplication) {
        XCTAssertTrue(waitForFocusedUpNextCard(in: app), "the credits offer the next episode")
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(app.otherElements["player.upNext"], timeout: 20))
    }

    private func leavePlayer(in app: XCUIApplication) {
        for _ in 0..<3 {
            TVTest.remote.press(.menu)
            if app.otherElements["player.view"].waitForNonExistence(timeout: 4) { return }
        }
        XCTFail("the player never closed")
    }

    private func waitForPlaying(_ ratingKey: String, timeout: TimeInterval = 40) -> Bool {
        waitForReport(ratingKey, state: "playing", since: 0, timeout: timeout)
    }

    private func focused(in app: XCUIApplication) -> String {
        let element = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true AND identifier != ''")).firstMatch
        return element.exists ? element.identifier : "nothing named"
    }
}
