import XCTest

/// Moving from the Plex server the app knows to a real Jellyfin server on iPhone and iPad, without Crucible Pro. Takes the same
/// `CRUCIBLE_JELLYFIN` and `CRUCIBLE_JELLYFIN_PASSWORD` as `ServerSignInTests`, and is skipped without them.
@MainActor
final class MoveHouseTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { IOSTest.element(app, identifier) }

    func testWhatWasWatchedGoesToAnotherServerAndTheAppOpensWithIt() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["CRUCIBLE_JELLYFIN"] else { throw XCTSkip("no Jellyfin server to move to") }
        let owner = try await AnotherDevice(signingInTo: address, password: environment["CRUCIBLE_JELLYFIN_PASSWORD"] ?? "", controls: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
        let account = try await owner.newcomer()

        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "pro", "CRUCIBLE_WALK": "2:serverDetail"])
        let row = element(app, "server.moveHouse")
        XCTAssertTrue(row.waitForExistence(timeout: 90), "Server & Connection offers Move House")
        IOSTest.settle(2)
        row.tap()
        let choose = element(app, "moveHouse.action.signIn")
        XCTAssertTrue(choose.waitForExistence(timeout: 10), "one server is not enough to move")
        IOSTest.settle(2)
        IOSTest.capture("01-move-house", in: self)
        choose.tap()
        element(app, "onboarding.ownServer").tap()
        let field = app.textFields["Server address"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(address + "\n")
        let newcomer = element(app, "signin.account.\(account.Name)")
        XCTAssertTrue(newcomer.waitForExistence(timeout: 30), "the server never showed its accounts")
        newcomer.tap()
        let secure = app.secureTextFields.firstMatch
        XCTAssertTrue(IOSTest.wait(for: secure, "hasKeyboardFocus == true", timeout: 10), "Jellyfin does not say who has no password")
        secure.typeText("\n")

        let move = element(app, "moveHouse.action.move")
        XCTAssertTrue(move.waitForExistence(timeout: 30), "both servers are read after the sign-in")
        XCTAssertTrue(element(app, "moveHouse.watched").waitForExistence(timeout: 60), "there is something to take along")
        IOSTest.settle(2)
        IOSTest.capture("02-ready", in: self)
        let before = try await owner.watched(by: account)
        XCTAssertEqual(before, 0, "nothing is written before Move")
        move.tap()
        let open = element(app, "moveHouse.action.open")
        XCTAssertTrue(open.waitForExistence(timeout: 120), "the move never ended")
        IOSTest.settle(1)
        IOSTest.capture("03-moved", in: self)
        let after = try await owner.watched(by: account)
        XCTAssertGreaterThan(after, 0, "the new server knows what was watched")
        let behind = element(app, "moveHouse.behind")
        if behind.exists {
            behind.tap()
            IOSTest.settle(2)
            IOSTest.capture("04-stays-behind", in: self)
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(open.waitForExistence(timeout: 10))
        }
        open.tap()
        XCTAssertTrue(IOSTest.tab(app, "Home").waitForExistence(timeout: 90), "the app never opened with the new server")
        IOSTest.settle(5)
        IOSTest.capture("05-home-of-the-new-server", in: self)
    }
}
