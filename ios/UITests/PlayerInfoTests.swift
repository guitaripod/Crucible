import XCTest

/// Info in the player's menu against the built-in demo: what the title is, then how its stream reaches the screen.
@MainActor
final class PlayerInfoTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testInfoSaysWhatTheTitleIsAndHowItStreams() {
        let app = IPadDemo.enter()
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.card.continueWatching.'"))
            .firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "Home shows no Continue Watching card")
        card.tap()
        XCTAssertTrue(IOSTest.wait(for: card, "hittable == false", timeout: 60), "the card did not open the player")
        IOSTest.settle(2)
        let more = IOSTest.element(app, "player.more")
        for _ in 0..<6 where !more.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            _ = IOSTest.wait(for: more, "hittable == true", timeout: 3)
        }
        XCTAssertTrue(more.isHittable, "the player's menu button never showed")
        more.tap()
        let info = app.buttons["Info"]
        let isThere = info.waitForExistence(timeout: 10)
        IOSTest.capture("00-menu", in: self)
        XCTAssertTrue(isThere, "the menu offers no Info")
        info.tap()
        let panel = IOSTest.element(app, "player.titleInfo")
        XCTAssertTrue(panel.waitForExistence(timeout: 10), "the panel never opened")
        IOSTest.settle(2)
        IOSTest.capture("01-info", in: self)
        XCTAssertGreaterThan(panel.descendants(matching: .cell).count, 3, "the panel says next to nothing")
    }
}
