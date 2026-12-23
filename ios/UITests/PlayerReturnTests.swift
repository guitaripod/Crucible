import XCTest

/// Coming back from the player after more than one episode on iPhone and iPad, against the mock Plex server named in
/// `CRUCIBLE_PHONE_MOCK` (`tv.sh mock-up` prints it): the page underneath has moved on with the viewer, so it stands at the episode
/// they left, or at the next one when they left in the credits, whatever the server is still doing.
@MainActor
final class PlayerReturnTests: XCTestCase {
    private static let show = "The Salt Road"
    private static let episode = "4013"
    private static let nextEpisode = "4014"
    private static let finale = "4018"
    private static let nextPremiere = "4019"

    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        call("/mock/flags?clip_markers=0&latency_ms=0")
        call("/mock/reset")
    }

    /// Closing while the credits roll means the episode is over: the page opens on the one after it.
    func testClosingInTheCreditsShowsTheNextEpisode() throws {
        let app = try launch(leaving: Self.episode)
        openShow(app)
        playFromThePage(app)
        XCTAssertTrue(playNow(app).waitForExistence(timeout: 60), "the credits offer the next episode")
        closePlayer(app)
        assertRowInView(app, Self.nextEpisode)
        IOSTest.capture("01-at-the-next-episode", in: self)
        XCTAssertTrue(said(app, "Undertow", "watched").exists, "the finished episode is marked")
        IOSTest.settle(5)
        assertRowInView(app, Self.nextEpisode)
        IOSTest.capture("02-after-the-server-was-read", in: self)
    }

    /// The season's last episode and a few seconds of the next season's first, with every answer nine seconds late: the page is on
    /// that season as soon as the player has gone.
    func testANewSeasonIsOpenWhileTheServerIsSlow() throws {
        let app = try launch(leaving: Self.finale)
        openShow(app)
        playFromThePage(app)
        playNextFromTheCredits(app)
        waitForReport(Self.nextPremiere, "playing")
        IOSTest.settle(3)
        call("/mock/flags?latency_ms=9000")
        let left = Date()
        closePlayer(app)
        assertRowInView(app, Self.nextPremiere)
        XCTContext.runActivity(named: String(format: "season on screen %.2f s after the first tap", Date().timeIntervalSince(left))) { _ in }
        IOSTest.capture("01-in-the-next-season", in: self)
        call("/mock/flags?latency_ms=0")
        waitForReport(Self.nextPremiere, "stopped")
    }

    /// An episode's own page becomes the page of the episode the viewer got to, and the show page behind it has moved on as well.
    func testAnEpisodePageFollowsTheViewer() throws {
        let app = try launch(leaving: Self.episode)
        openShow(app)
        openEpisode(app, Self.episode)
        XCTAssertTrue(row(app, Self.episode).waitForNonExistence(timeout: 20), "the episode's page never opened")
        IOSTest.settle(1)
        playFromThePage(app)
        playNextFromTheCredits(app)
        waitForReport(Self.nextEpisode, "playing")
        IOSTest.settle(3)
        closePlayer(app)
        XCTAssertTrue(said(app, "The Long Ebb").waitForExistence(timeout: 5), "the page is not the one of the episode left")
        XCTAssertFalse(said(app, "Undertow").exists, "the page is still the one the evening started on")
        IOSTest.capture("01-page-of-the-episode-left", in: self)
        app.navigationBars.buttons.firstMatch.tap()
        assertRowInView(app, Self.nextEpisode)
        IOSTest.capture("02-show-page-behind-it", in: self)
    }

    private func launch(leaving ratingKey: String) throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        XCUIApplication().terminate()
        call("/mock/reset")
        addTeardownBlock { @MainActor in XCUIApplication().terminate() }
        call("/mock/flags?clip_markers=1&latency_ms=0")
        call("/:/unscrobble?key=\(ratingKey)&identifier=com.plexapp.plugins.library")
        call("/:/timeline?ratingKey=\(ratingKey)&key=/library/metadata/\(ratingKey)&state=stopped&time=100000&duration=2700000")
        return IOSTest.launch(
            extraEnvironment: ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_PRO": "lifetime", "CRUCIBLE_NO_PROMPTS": "1"],
            arguments: ["-playbackResumePoints", "<data></data>", "-streamingQuality", "0", "-autoplayNextEpisode", "<false/>", "-skipOutroMode", "0"]
        )
    }

    private func openShow(_ app: XCUIApplication) {
        let search = IOSTest.tab(app, "Search")
        XCTAssertTrue(search.waitForExistence(timeout: 90))
        let field = app.searchFields.firstMatch
        for _ in 0..<3 where !field.exists {
            search.tap()
            _ = field.waitForExistence(timeout: 10)
        }
        field.tap()
        field.typeText(Self.show)
        let result = app.cells.containing(NSPredicate(format: "label CONTAINS %@", Self.show)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "search found no \(Self.show)")
        result.tap()
        XCTAssertTrue(primary(app).waitForExistence(timeout: 60), "the show's page never opened")
        IOSTest.settle(2)
    }

    /// Scrolls the show's page until the episode's row stands clear of the tab bar, and opens it.
    private func openEpisode(_ app: XCUIApplication, _ ratingKey: String) {
        let row = row(app, ratingKey)
        for _ in 0..<8 where !row.exists || row.frame.maxY > app.frame.height * 0.8 {
            app.swipeUp(velocity: .slow)
            IOSTest.settle(0.4)
        }
        row.tap()
    }

    private func primary(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Continue' OR label BEGINSWITH 'Resume' OR label BEGINSWITH 'Play S'")).firstMatch
    }

    private func playFromThePage(_ app: XCUIApplication) {
        let play = primary(app)
        XCTAssertTrue(play.waitForExistence(timeout: 30), "the page has nothing to play")
        for _ in 0..<6 where !play.isHittable { app.swipeDown() }
        play.tap()
        XCTAssertTrue(IOSTest.wait(for: play, "hittable == false", timeout: 40), "the player never opened")
    }

    private func playNow(_ app: XCUIApplication) -> XCUIElement {
        app.buttons["Play Now"].firstMatch
    }

    private func playNextFromTheCredits(_ app: XCUIApplication) {
        XCTAssertTrue(playNow(app).waitForExistence(timeout: 60), "the credits offer the next episode")
        playNow(app).tap()
        XCTAssertTrue(playNow(app).waitForNonExistence(timeout: 20), "the card never went")
    }

    /// Shows the player's controls with a tap clear of its buttons and taps its close button where it stands, until it has gone.
    private func closePlayer(_ app: XCUIApplication) {
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'Done', 'Dismiss'} OR identifier IN {'Close', 'Done'}")).firstMatch
        for _ in 0..<4 {
            if !close.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
                _ = IOSTest.wait(for: close, "hittable == true", timeout: 2)
            }
            guard close.exists else { continue }
            let frame = close.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            if IOSTest.wait(for: close, "exists == false", timeout: 3) { return }
        }
        XCTFail("the player's close button never closed it")
    }

    private func row(_ app: XCUIApplication, _ ratingKey: String) -> XCUIElement {
        IOSTest.element(app, "detail.episode.\(ratingKey)")
    }

    /// The first element that reads out all of `parts`: the head of a title's page, and an episode's row, are one element each.
    private func said(_ app: XCUIApplication, _ parts: String...) -> XCUIElement {
        let wanted = NSCompoundPredicate(andPredicateWithSubpredicates: parts.map { NSPredicate(format: "label CONTAINS[c] %@", $0) })
        return app.descendants(matching: .any).matching(wanted).firstMatch
    }

    private func assertRowInView(_ app: XCUIApplication, _ ratingKey: String, file: StaticString = #filePath, line: UInt = #line) {
        let row = row(app, ratingKey)
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the page does not list \(ratingKey)", file: file, line: line)
        XCTAssertTrue(IOSTest.wait(for: row, "hittable == true", timeout: 5), "\(ratingKey) is out of view", file: file, line: line)
    }

    /// Waits until the mock has heard `state` of a title. A test whose stop is still on its way would hand it to the next one.
    private func waitForReport(_ ratingKey: String, _ state: String) {
        let deadline = Date().addingTimeInterval(40)
        while Date() < deadline {
            let reports = call("/mock/log?q=state=\(state)").flatMap { try? JSONDecoder().decode([String].self, from: $0) } ?? []
            if reports.contains(where: { $0.contains("ratingKey=\(ratingKey)") }) { return }
            IOSTest.settle(0.5)
        }
        XCTFail("the mock never heard \(state) of \(ratingKey)")
    }

    @discardableResult
    private nonisolated func call(_ path: String) -> Data? {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"], let url = URL(string: mock + path) else { return nil }
        final class Box: @unchecked Sendable { var data: Data? }
        let box = Box(), done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: url) { data, _, _ in
            box.data = data
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 15)
        return box.data
    }
}
