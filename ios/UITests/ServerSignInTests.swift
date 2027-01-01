import XCTest

/// Signing in to a real Jellyfin server on iPhone and iPad: alone on a new install, and beside the Plex server that is already there.
/// Needs `CRUCIBLE_JELLYFIN=<address>` with the library of `marketing/mock/jellyfin/setup.py` and `CRUCIBLE_JELLYFIN_PASSWORD`; without
/// them the tests are skipped.
@MainActor
final class ServerSignInTests: XCTestCase {
    private var address = ""
    private var password = ""

    override func setUp() async throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["CRUCIBLE_JELLYFIN"] else { throw XCTSkip("no Jellyfin server to sign in to") }
        address = server
        password = environment["CRUCIBLE_JELLYFIN_PASSWORD"] ?? ""
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { IOSTest.element(app, identifier) }

    private func signIn(_ app: XCUIApplication) {
        let own = element(app, "onboarding.ownServer")
        XCTAssertTrue(own.waitForExistence(timeout: 30), "the welcome never offered Jellyfin or Emby")
        IOSTest.capture("01-welcome", in: self)
        own.tap()
        let field = app.textFields["Server address"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        IOSTest.settle(3)
        IOSTest.capture("02-find-your-server", in: self)
        field.tap()
        field.typeText(address + "\n")
        let account = element(app, "signin.account.Marcus")
        XCTAssertTrue(account.waitForExistence(timeout: 30), "the server never showed its accounts")
        IOSTest.settle(2)
        IOSTest.capture("03-who-is-watching", in: self)
        account.tap()
        let secure = app.secureTextFields.firstMatch
        XCTAssertTrue(IOSTest.wait(for: secure, "hasKeyboardFocus == true", timeout: 10), "choosing an account goes on to its password")
        secure.typeText("wrong\n")
        XCTAssertTrue(app.staticTexts["The name or the password is wrong."].waitForExistence(timeout: 20))
        IOSTest.capture("04-wrong-password", in: self)
        account.tap()
        XCTAssertTrue(IOSTest.wait(for: secure, "hasKeyboardFocus == true", timeout: 10))
        secure.typeText(password + "\n")
    }

    private func assertHome(_ app: XCUIApplication, _ name: String) {
        XCTAssertTrue(IOSTest.tab(app, "Home").waitForExistence(timeout: 90), "the app never opened after the sign-in")
        IOSTest.settle(4)
        IOSTest.capture(name, in: self)
    }

    func testJellyfinAloneOpensTheAppAndPlays() async throws {
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PHONE_MOCK": "", "CRUCIBLE_PRO": "lifetime"])
        signIn(app)
        assertHome(app, "05-home-of-jellyfin-alone")
        PhonePlayer.openShow(app, "Paper Lanterns")
        IOSTest.capture("06-show", in: self)
        PhonePlayer.primary(app).tap()
        IOSTest.settle(8)
        IOSTest.capture("07-playing", in: self)

        let other = try await AnotherDevice(signingInTo: address, password: password, controls: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
        let isPlaying = try await other.waits { $0 != nil }
        XCTAssertTrue(isPlaying, "the server never heard that the player plays")
        try await other.stop()
        let hasStopped = try await other.waits { $0 == nil }
        XCTAssertTrue(hasStopped, "the player went on after another device stopped it")
        XCTAssertTrue(PhonePlayer.primary(app).waitForExistence(timeout: 20), "the player stayed over the page")
        let film = try await other.film()
        try await other.play(film)
        let plays = try await other.waits { [name = film.Name] in $0 == name }
        XCTAssertTrue(plays, "a film sent from another device never played")
        IOSTest.settle(4)
        IOSTest.capture("08-sent-from-another-device", in: self)
        try await other.stop()
    }

    func testAJellyfinServerStandsBesideThePlexServer() {
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "lifetime", "CRUCIBLE_WALK": "2:serverDetail"])
        let add = app.buttons["Add a Server"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 90), "Server & Connection offers to add a server")
        IOSTest.settle(3)
        IOSTest.capture("10-server-before", in: self)
        add.tap()
        signIn(app)
        assertHome(app, "11-home-of-both")
    }
}
