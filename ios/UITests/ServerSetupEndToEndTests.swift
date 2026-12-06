import XCTest

/// The whole first setup against a real Crucible Server: `crucible-server setup` waits beside the mock Plex server
/// named in `CRUCIBLE_PHONE_MOCK`, signed in to nothing, and shows the code given in `CRUCIBLE_SETUP_CODE`. Typing that
/// code into the guided setup, as the Plex server's owner, signs the server in to Plex and pairs this device at once.
/// Skipped without both, since it needs that server running on the simulator's host.
@MainActor
final class ServerSetupEndToEndTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testTheOwnersCodeSignsTheServerInAndPairsThisDevice() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let mock = environment["CRUCIBLE_PHONE_MOCK"], let code = environment["CRUCIBLE_SETUP_CODE"] else {
            throw XCTSkip("Needs CRUCIBLE_PHONE_MOCK and the code of a waiting crucible-server setup in CRUCIBLE_SETUP_CODE")
        }
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_WALK": "8:companionsetup"])
        let found = IOSTest.element(app, "companionSetup.found")
        XCTAssertTrue(found.waitForExistence(timeout: 90), "the guided setup never opened")
        XCTAssertTrue(IOSTest.wait(for: found, "label BEGINSWITH 'Found'", timeout: 30), "the waiting server was not found beside Plex: \(found.label)")
        IOSTest.settle(1.5)
        IOSTest.capture("01-found", in: self)

        let field = IOSTest.element(app, "companionSetup.code")
        for _ in 0..<4 where !(field.exists && field.isHittable) {
            app.swipeUp(velocity: .slow)
            IOSTest.settle(0.5)
        }
        field.tap()
        field.typeText(code)
        let done = IOSTest.element(app, "companionSetup.done")
        XCTAssertTrue(done.waitForExistence(timeout: 120), "typing the code did not finish setup: \(IOSTest.element(app, "companionSetup.pairStatus").label)")
        IOSTest.settle(2)
        IOSTest.capture("02-set", in: self)
    }
}
