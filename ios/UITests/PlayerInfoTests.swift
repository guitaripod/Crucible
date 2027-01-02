import XCTest

/// Crucible's own buttons in the player against the built-in demo: Info, which says what the title is and how its stream reaches the
/// screen, and the two at the edge, which come and go with the system's controls.
@MainActor
final class PlayerInfoTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    /// Opens the first title of Continue Watching and brings up the player's controls.
    private func play(_ app: XCUIApplication) -> XCUIElement {
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.card.continueWatching.'"))
            .firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "Home shows no Continue Watching card")
        card.tap()
        XCTAssertTrue(IOSTest.wait(for: card, "hittable == false", timeout: 60), "the card did not open the player")
        IOSTest.settle(2)
        return showControls(app)
    }

    private func showControls(_ app: XCUIApplication) -> XCUIElement {
        let more = IOSTest.element(app, "player.more")
        for _ in 0..<6 where !more.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            _ = IOSTest.wait(for: more, "hittable == true", timeout: 3)
        }
        XCTAssertTrue(more.isHittable, "the player's menu button never showed")
        return more
    }

    /// Info stands at the top of the menu, which opens at its lower end where it is taller than the screen.
    private func openInfo(_ app: XCUIApplication, from more: XCUIElement) -> XCUIElement {
        more.tap()
        let info = app.buttons["Info"]
        for _ in 0..<3 where !info.waitForExistence(timeout: 3) {
            PhonePlayer.scrollMenuUp(app)
        }
        XCTAssertTrue(info.waitForExistence(timeout: 5), "the menu offers no Info")
        info.tap()
        let panel = IOSTest.element(app, "player.titleInfo")
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "the panel never opened")
        IOSTest.settle(2)
        return panel
    }

    func testInfoSaysWhatTheTitleIsAndHowItStreams() {
        let app = IPadDemo.enter()
        let panel = openInfo(app, from: play(app))
        IOSTest.capture("01-info", in: self)
        XCTAssertGreaterThan(panel.descendants(matching: .cell).count, 3, "the panel says next to nothing")
        guard UIDevice.current.userInterfaceIdiom == .phone else { return }
        XCTAssertGreaterThan(panel.frame.minY, app.frame.height * 0.45, "the panel covers the film")
    }

    func testInfoOpensAndClosesInLandscape() {
        let app = IPadDemo.enter()
        _ = play(app)
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(6)
        let panel = openInfo(app, from: showControls(app))
        IOSTest.capture("02-info-landscape", in: self)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(IOSTest.wait(for: panel, "exists == false", timeout: 10), "Done did not close the panel")
    }

    /// Brings the controls up and presses Pause, which stands in the middle of the screen, right after: on a busy Mac they are gone again
    /// before the button has been looked up.
    private func pause(_ app: XCUIApplication) {
        let play = app.buttons["Play"].firstMatch
        for _ in 0..<4 where !play.exists {
            _ = IOSTest.wait(for: IOSTest.element(app, "player.more"), "hittable == false", timeout: 6)
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
            _ = play.waitForExistence(timeout: 3)
        }
        XCTAssertTrue(play.exists, "the film never paused")
    }

    func testTheButtonsStayWithTheSystemsWhileTheFilmIsPaused() {
        let app = IPadDemo.enter()
        let more = play(app)
        pause(app)
        IOSTest.settle(8)
        IOSTest.capture("03-paused", in: self)
        XCTAssertTrue(app.buttons["Play"].firstMatch.isHittable, "the system's controls left a paused film")
        XCTAssertTrue(more.isHittable, "the menu button left a paused film before the system's controls did")
        app.buttons["Play"].firstMatch.tap()
        XCTAssertTrue(IOSTest.wait(for: more, "hittable == false", timeout: 15), "the menu button stayed over a playing film")
    }
}
