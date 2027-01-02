import AppIntentsTesting
import XCTest

/// What Siri, the Shortcuts app and the Control Center ask of Crucible, run through the system as they run it, against the mock
/// Plex server named in `CRUCIBLE_PHONE_MOCK`. `OutsideTests` covers what becomes of each wish; these prove that the system
/// reaches it. A bundle of its own, because Apple's `AppIntentsTesting` loads only on the iOS its Xcode was made for.
@MainActor
final class IntentTests: XCTestCase {
    private let crucible = IntentDefinitions(bundleIdentifier: "com.guitaripod.crucible")

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ extra: [String: String] = [:]) async throws -> (app: XCUIApplication, mock: MockPlex) {
        try await IOSTest.launchAtHome(extra)
    }

    func testContinueWatchingPlaysWhatWasStoppedLast() async throws {
        let (_, mock) = try await launch()
        _ = try await crucible.intents["ResumeWatchingIntent"].makeIntent().run()
        try await mock.assertPlays("4012")
    }

    func testANameIsPlayedOrSearchedFor() async throws {
        let (app, mock) = try await launch()
        _ = try await crucible.intents["PlayByNameIntent"].makeIntent(term: "the").run()
        XCTAssertTrue(app.searchFields.firstMatch.waitForExistence(timeout: 20), "nothing was searched for")
        XCTAssertEqual(app.searchFields.firstMatch.value as? String, "the")
        _ = try await crucible.intents["PlayByNameIntent"].makeIntent(term: "ironwood").run()
        try await mock.assertPlays("4087")
    }

    func testATitleIsPickedFromTheLibrary() async throws {
        let (_, mock) = try await launch()
        let titles = crucible.entities["TitleEntity"]
        let offered = try await titles.suggestedEntities()
        XCTAssertEqual(Array(try names(offered).prefix(3)), ["The Salt Road", "Deep Field", "Paper Lanterns"])
        let found = try await titles.entities(matching: "salt road")
        XCTAssertEqual(try names(found), ["The Salt Road"])
        _ = try await crucible.intents["PlayTitleIntent"].makeIntent(target: found[0]).run()
        try await mock.assertPlays("4012")
    }

    func testASceneSaidAloudAndAPageAreOpened() async throws {
        let (app, _) = try await launch(IOSTest.aTasteOfSceneSearch)
        _ = try await crucible.intents["FindSceneIntent"].makeIntent(words: "hair catches fire at christmas party").run()
        let top = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Top result, The Salt Road'")).firstMatch
        XCTAssertTrue(top.waitForExistence(timeout: 40), "the scene never came")
        _ = try await crucible.intents["OpenPageIntent"].makeIntent(target: crucible.enums["PageChoice"].makeCase("statistics")).run()
        XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 20), "Statistics never opened")
    }

    private func names(_ titles: [AnyAppEntity]) throws -> [String] {
        try titles.map { try $0.name }
    }
}
