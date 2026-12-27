import XCTest

/// The free week on iPhone and iPad, against the mock Plex server named in `CRUCIBLE_PHONE_MOCK` (`tv.sh mock-up` prints it): the
/// first play begins it and plays at once, closing the player announces it, and after it Play asks for Crucible Pro.
@MainActor
final class FreeWeekTests: XCTestCase {
    private static let show = "The Salt Road"

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ store: [String: String]) throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        XCUIApplication().terminate()
        addTeardownBlock { @MainActor in XCUIApplication().terminate() }
        let environment = ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_PRO": "free", "CRUCIBLE_PRO_TRIAL": "0", "CRUCIBLE_NO_PROMPTS": "1"]
        return IOSTest.launch(
            extraEnvironment: environment.merging(store) { _, new in new },
            arguments: ["-playbackResumePoints", "<data></data>", "-streamingQuality", "0", "-autoplayNextEpisode", "<false/>"]
        )
    }

    func testTheFirstPlayStartsTheWeekAndClosingThePlayerAnnouncesItWithTheEarlyPrice() throws {
        let app = try launch(["CRUCIBLE_PRO_EARLY": "1"])
        PhonePlayer.openShow(app, Self.show)
        PhonePlayer.playFromThePage(app)
        IOSTest.settle(4)
        XCTAssertFalse(IOSTest.element(app, "paywall.buy").exists, "the first play asked for Crucible Pro")
        PhonePlayer.close(app)
        let start = IOSTest.element(app, "proWeek.start")
        XCTAssertTrue(start.waitForExistence(timeout: 20), "closing the first video never announced the week")
        XCTAssertTrue(IOSTest.element(app, "proWeek.earlyPrice").label.contains("$14.99"), "an early copy hears its price")
        IOSTest.settle(1)
        IOSTest.capture("01-week-announced", in: self)
        start.tap()
        XCTAssertTrue(start.waitForNonExistence(timeout: 10))
        PhonePlayer.playFromThePage(app)
        IOSTest.settle(2)
        PhonePlayer.close(app)
        XCTAssertFalse(start.waitForExistence(timeout: 4), "the week was announced twice")
    }

    func testPlayAfterTheWeekAsksForProAndPlaysOnceBought() throws {
        let app = try launch(["CRUCIBLE_PRO_WEEK": "8"])
        PhonePlayer.openShow(app, Self.show)
        PhonePlayer.pressPlay(app)
        let buy = IOSTest.element(app, "paywall.buy")
        XCTAssertTrue(IOSTest.element(app, "paywall.offer.monthly").waitForExistence(timeout: 30), "Play never asked for Crucible Pro after the week")
        XCTAssertTrue(app.staticTexts["Your Pro week has ended. Crucible Pro keeps your library playing."].exists)
        IOSTest.settle(1)
        IOSTest.capture("01-play-after-the-week", in: self)
        app.buttons["Close"].firstMatch.tap()
        XCTAssertTrue(buy.waitForNonExistence(timeout: 10))
        XCTAssertTrue(PhonePlayer.primary(app).isHittable, "leaving the paywall leaves the page as it was")

        PhonePlayer.pressPlay(app)
        XCTAssertTrue(IOSTest.element(app, "paywall.offer.monthly").waitForExistence(timeout: 30))
        buy.tap()
        XCTAssertTrue(buy.waitForNonExistence(timeout: 30), "the paywall never closed after the purchase")
        XCTAssertTrue(IOSTest.wait(for: PhonePlayer.primary(app), "hittable == false", timeout: 40), "the title never started once Crucible Pro was bought")
        IOSTest.settle(4)
        IOSTest.capture("02-playing-once-bought", in: self)
    }

    func testAnEarlyCopySeesItsPriceTheMonthAndNoYear() throws {
        let app = try launch(["CRUCIBLE_PRO_EARLY": "1", "CRUCIBLE_PRO_WEEK": "8"])
        PhonePlayer.openShow(app, Self.show)
        PhonePlayer.pressPlay(app)
        let lifetime = IOSTest.element(app, "paywall.offer.lifetime")
        XCTAssertTrue(lifetime.waitForExistence(timeout: 30))
        XCTAssertTrue(lifetime.isSelected && lifetime.label.contains("Early price") && lifetime.label.contains("$14.99"), lifetime.label)
        XCTAssertTrue(IOSTest.element(app, "paywall.offer.monthly").exists)
        XCTAssertFalse(IOSTest.element(app, "paywall.offer.annual").exists, "the year costs as much as lifetime for an early copy")
        XCTAssertEqual(IOSTest.element(app, "paywall.buy").label, "Unlock for $14.99")
        IOSTest.settle(1)
        IOSTest.capture("01-early-price", in: self)
    }
}
