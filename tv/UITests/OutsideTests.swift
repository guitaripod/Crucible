import XCTest

/// What Siri and the Shortcuts app ask of Crucible on an Apple TV, as the links they all turn into, against the mock server.
@MainActor
final class OutsideTests: TVTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(asking link: String, _ extra: [String: String] = [:]) async throws -> (app: XCUIApplication, mock: MockPlex) {
        let mock = try XCTUnwrap(MockPlex(), "the test needs the mock server")
        try await mock.startsAnew()
        return (TVTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "lifetime", "CRUCIBLE_OPEN_LINK": link].merging(extra) { _, new in new }), mock)
    }

    private func assertPlays(_ ratingKey: String, on mock: MockPlex) async throws {
        let plays = try await mock.waits(untilAsked: "/:/timeline", "ratingKey=\(ratingKey)")
        XCTAssertTrue(plays, "\(ratingKey) never played")
    }

    func testContinueWatchingPlaysTheEpisodeStoppedLast() async throws {
        let (_, mock) = try await launch(asking: "crucible://resume")
        try await assertPlays("4012", on: mock)
        TVTest.capture("resumed", in: self)
    }

    func testAShowAskedForByNamePlaysTheEpisodeTheViewerIsOn() async throws {
        let (_, mock) = try await launch(asking: "crucible://play?q=ironwood")
        try await assertPlays("4087", on: mock)
    }

    func testAShowPickedInAShortcutPlays() async throws {
        let (_, mock) = try await launch(asking: "crucible://play/2004")
        try await assertPlays("4087", on: mock)
    }

    func testANameThatCouldMeanSeveralTitlesIsSearchedFor() async throws {
        let (app, _) = try await launch(asking: "crucible://play?q=the")
        XCTAssertTrue(app.staticTexts["The Long Weekend"].firstMatch.waitForExistence(timeout: 60), "nothing was searched for")
        TVTest.settle(2)
        TVTest.capture("searched", in: self)
    }

    func testASceneSaidAloudIsFound() async throws {
        let (app, _) = try await launch(asking: "crucible://scene?q=hair%20catches%20fire%20at%20christmas%20party", ["CRUCIBLE_FIND": "ok", "CRUCIBLE_FIND_DELAY_MS": "500"])
        let why = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'sets her hair on fire'")).firstMatch
        XCTAssertTrue(why.waitForExistence(timeout: 60), "the scene never came")
        TVTest.settle(1)
        TVTest.capture("scene", in: self)
    }

    func testAPageOpensInPlaceOfTheFilm() async throws {
        let (app, mock) = try await launch(asking: "crucible://resume", ["CRUCIBLE_OPEN_LINK_LATER": "25:crucible://page/statistics"])
        try await assertPlays("4012", on: mock)
        XCTAssertTrue(app.collectionViews["stats.collection"].waitForExistence(timeout: 60), "Statistics never opened")
        TVTest.settle(2)
        TVTest.capture("page", in: self)
    }
}
