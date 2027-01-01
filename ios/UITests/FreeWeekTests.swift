import XCTest

/// The free week on iPhone and iPad, against the mock Plex server named in `CRUCIBLE_PHONE_MOCK` (`tv.sh mock-up` prints it): the
/// first play begins it and plays at once, closing the player announces it, and after it playing stays free while what is part of Crucible Pro asks for it.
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

    func testPlayAfterTheWeekPlaysAsBefore() throws {
        let app = try launch(["CRUCIBLE_PRO_WEEK": "8"])
        PhonePlayer.openShow(app, Self.show)
        PhonePlayer.playFromThePage(app)
        IOSTest.settle(4)
        XCTAssertFalse(IOSTest.element(app, "paywall.buy").exists, "playing asked for Crucible Pro after the week")
        IOSTest.capture("01-playing-after-the-week", in: self)
        PhonePlayer.close(app)
        XCTAssertFalse(IOSTest.element(app, "proWeek.start").waitForExistence(timeout: 4), "a week that is over was announced")
    }

    func testMakingAChannelAfterTheWeekShowsAnEarlyCopyItsPriceTheMonthAndNoYear() throws {
        let app = try launch(["CRUCIBLE_PRO_EARLY": "1", "CRUCIBLE_PRO_WEEK": "8"])
        PhonePlayer.openShow(app, Self.show)
        let more = app.navigationBars.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        more.tap()
        let make = app.buttons["Make a Channel"]
        XCTAssertTrue(make.waitForExistence(timeout: 20), "a show's menu makes a channel of it")
        make.tap()
        let lifetime = IOSTest.element(app, "paywall.offer.lifetime")
        XCTAssertTrue(lifetime.waitForExistence(timeout: 30), "a channel from the library never asked for Crucible Pro")
        XCTAssertTrue(app.staticTexts["Channels from Your Library is part of Crucible Pro"].exists)
        XCTAssertTrue(lifetime.isSelected && lifetime.label.contains("Early price") && lifetime.label.contains("$14.99"), lifetime.label)
        XCTAssertTrue(IOSTest.element(app, "paywall.offer.monthly").exists)
        XCTAssertFalse(IOSTest.element(app, "paywall.offer.annual").exists, "the year costs as much as lifetime for an early copy")
        XCTAssertEqual(IOSTest.element(app, "paywall.buy").label, "Unlock for $14.99")
        IOSTest.settle(1)
        IOSTest.capture("01-early-price", in: self)
    }
}
