import XCTest

/// What the widgets, Siri, the Shortcuts app and the Control Center ask of Crucible, as the links they all turn into, against the
/// mock Plex server named in `CRUCIBLE_PHONE_MOCK`. `IntentTests` runs the same through Siri's own door.
@MainActor
final class OutsideTests: XCTestCase {
    private static let salt = NSPredicate(format: "label BEGINSWITH 'Top result, The Salt Road'")

    override func setUp() {
        continueAfterFailure = false
    }

    private func ask(_ link: String) throws {
        XCUIDevice.shared.system.open(try XCTUnwrap(URL(string: link)))
    }

    func testContinueWatchingStartsTheAppWithTheEpisodeStoppedLast() async throws {
        let (_, mock) = try await IOSTest.launchAtHome(opening: URL(string: "crucible://resume"))
        try await mock.assertPlays("4012")
        IOSTest.settle(2)
        IOSTest.capture("resumed", in: self)
    }

    func testAShowAskedForByNamePlaysTheEpisodeTheViewerIsOn() async throws {
        let (_, mock) = try await IOSTest.launchAtHome()
        try ask("crucible://play?q=ironwood")
        try await mock.assertPlays("4087")
        IOSTest.settle(2)
        IOSTest.capture("played", in: self)
    }

    func testANameThatCouldMeanSeveralTitlesIsSearchedFor() async throws {
        let (app, _) = try await IOSTest.launchAtHome()
        try ask("crucible://play?q=the")
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 20), "nothing was searched for")
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "the")
        IOSTest.settle(2)
        IOSTest.capture("searched", in: self)
    }

    func testASceneSaidAloudIsFound() async throws {
        let (app, _) = try await IOSTest.launchAtHome(IOSTest.aTasteOfSceneSearch)
        try ask("crucible://scene?q=hair%20catches%20fire%20at%20christmas%20party")
        XCTAssertTrue(app.buttons.matching(Self.salt).firstMatch.waitForExistence(timeout: 40), "the scene never came")
        IOSTest.capture("scene", in: self)
    }

    func testAPageOpensOverTheFilmThatPlaysOn() async throws {
        let (app, mock) = try await IOSTest.launchAtHome()
        try ask("crucible://resume")
        try await mock.assertPlays("4012")
        IOSTest.settle(4)
        try ask("crucible://page/statistics")
        XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 20), "Statistics never opened")
        XCTAssertTrue(app.buttons["Pause"].firstMatch.waitForExistence(timeout: 10), "the film is gone from its bar")
        IOSTest.settle(2)
        IOSTest.capture("page", in: self)
    }

    func testCommandPGoesOnFromTheKeyboard() async throws {
        let (app, mock) = try await IOSTest.launchAtHome()
        app.typeKey("p", modifierFlags: .command)
        try await mock.assertPlays("4012")
        IOSTest.settle(2)
        IOSTest.capture("keyboard", in: self)
    }

    func testALockedWidgetLeadsToPro() async throws {
        let (app, _) = try await IOSTest.launchAtHome(["CRUCIBLE_PRO": "free", "CRUCIBLE_PRO_WEEK": "none"])
        try ask("crucible://pro/widgets")
        IOSTest.settle(4)
        IOSTest.capture("pro", in: self)
        XCTAssertFalse(app.tabBars.buttons["Home"].isHittable, "nothing covers Home")
    }
}
