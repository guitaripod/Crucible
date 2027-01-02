import XCTest

/// About on iPhone and iPad: every piece of open source software the app is built with is named there, and its licence opens in full.
@MainActor
final class AboutTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testALicenseOpensInFull() throws {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_NO_PROMPTS": "1", "CRUCIBLE_WALK": "2:about"])
        let engine = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'AetherEngine'")).firstMatch
        XCTAssertTrue(app.navigationBars["About Crucible"].waitForExistence(timeout: 30), "About never opened")
        XCTAssertTrue(IOSTest.reach(engine, in: app), "About does not name the engine")
        IOSTest.capture("01-about", in: self)
        engine.tap()
        let license = IOSTest.element(app, "license.text")
        XCTAssertTrue(license.waitForExistence(timeout: 10))
        XCTAssertTrue((license.value as? String ?? "").contains("APP STORE / DRM EXCEPTION"), "the licence is not there in full")
        IOSTest.capture("02-license", in: self)
    }
}
