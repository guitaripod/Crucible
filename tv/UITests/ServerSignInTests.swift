import XCTest

/// Adding a server beside the first one, and signing in to a Jellyfin server.
///
/// The tests that need a real one take `CRUCIBLE_JELLYFIN=<address>` with the library of `marketing/mock/jellyfin/setup.py` and
/// `CRUCIBLE_JELLYFIN_PASSWORD`; without them they are skipped.
@MainActor
final class ServerSignInTests: TVTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() async throws {
        await MainActor.run { AppNavigation.setMockFlags("latency_ms=0") }
    }

    private var mock: String { ProcessInfo.processInfo.environment["CRUCIBLE_MOCK"] ?? "" }

    private func jellyfin() throws -> (address: String, password: String) {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["CRUCIBLE_JELLYFIN"] else { throw XCTSkip("no Jellyfin server to sign in to") }
        return (address, environment["CRUCIBLE_JELLYFIN_PASSWORD"] ?? "")
    }

    /// From anywhere in the app to the choice of what kind of server to add.
    private func openAddServer(_ app: XCUIApplication) {
        YouNavigation.openYouTab(app)
        YouNavigation.openRow(app, "you.server")
        YouNavigation.openRow(app, "server.addServer")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.signIn", timeout: 15), "adding a server starts with its kind")
    }

    private func openAddressForm(_ app: XCUIApplication) {
        YouNavigation.openRow(app, "onboarding.ownServer")
        XCTAssertTrue(YouNavigation.row(app, "signin.address").waitForExistence(timeout: 15))
        TVTest.settle(2)
        TVTest.capture("02-servers-heard-at-home", in: self)
        YouNavigation.openRow(app, "signin.address")
        XCTAssertTrue(app.textFields["signin.address"].waitForExistence(timeout: 15))
        TVTest.settle()
    }

    private func type(_ text: String, into identifier: String, in app: XCUIApplication) {
        if !YouNavigation.row(app, identifier).hasFocus { YouNavigation.moveFocusUp(app, to: identifier, limit: 4) }
        TVTest.remote.press(.select)
        TVTest.settle(2)
        app.typeText(text + "\n")
        TVTest.settle()
    }

    /// Types into a password field, whose keyboard takes no return: its go key is under the letters.
    private func typePassword(_ text: String, in app: XCUIApplication) {
        if !YouNavigation.row(app, "signin.password").hasFocus { YouNavigation.moveFocusUp(app, to: "signin.password", limit: 4) }
        TVTest.remote.press(.select)
        TVTest.settle(2)
        app.typeText(text)
        TVTest.settle()
        for _ in 0..<3 { TVTest.remote.press(.down) }
        TVTest.remote.press(.select)
        TVTest.settle()
    }

    func testAddingAServerStartsWithItsKindAndSaysWhatIsWrongWithAnAddress() {
        let app = TVTest.launch()
        openAddServer(app)
        TVTest.capture("01-what-kind-of-server", in: self)
        openAddressForm(app)

        TVTest.remote.press(.down)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "signin.connect"))
        TVTest.remote.press(.select)
        XCTAssertTrue(app.staticTexts["signin.error"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["signin.error"].label.hasPrefix("That isn\u{2019}t an address") || app.staticTexts["signin.error"].label.hasPrefix("That isn't an address"), app.staticTexts["signin.error"].label)
        TVTest.capture("03-empty-address", in: self)

        type("127.0.0.1:1", into: "signin.address", in: app)
        let refused = NSPredicate(format: "label CONTAINS '127.0.0.1:1'")
        let error = app.staticTexts["signin.error"]
        XCTAssertEqual(XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: refused, object: error)], timeout: 40), .completed, error.label)
        TVTest.settle()
        TVTest.capture("04-nobody-there", in: self)
    }

    func testMenuLeavesTheAddressWhileItConnectsAndNothingFollows() throws {
        let host = try XCTUnwrap(URL(string: mock).map { "\($0.host ?? "127.0.0.1"):\($0.port ?? 32400)" })
        let app = TVTest.launch()
        openAddServer(app)
        openAddressForm(app)
        AppNavigation.setMockFlags("latency_ms=8000")
        type(host, into: "signin.address", in: app)
        TVTest.capture("03-connecting", in: self)
        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "signin.address", timeout: 10), "Menu while connecting leads back to the servers heard at home")
        XCTAssertFalse(app.textFields["signin.address"].exists)
        TVTest.remote.press(.menu)
        XCTAssertTrue(app.buttons["onboarding.ownServer"].waitForExistence(timeout: 10))
        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "server.addServer", timeout: 15), "Menu from the choice leads back to the Server screen")
    }

    /// The one server the app shows already is not offered again, and the only other one that answers is taken without asking.
    func testAnotherPlexServerOfTheAccountStandsBesideTheFirst() {
        let account = URL(string: mock + "/mock/plextv-config?pin_polls=1&pin_expires=900&servers=several&reject_token=0")!
        _ = TVTest.fetch(account)
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_PLEXTV": mock, "CRUCIBLE_PRO": "lifetime"])
        _ = TVTest.fetch(account)
        openAddServer(app)
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(app.buttons["onboarding.ownServer"], timeout: 10))
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 60), "the app opens again with both servers")
        TVTest.settle(4)
        TVTest.capture("03-home-of-both", in: self)
        YouNavigation.openYouTab(app)
        YouNavigation.openRow(app, "you.server")
        let joined = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'server.joined.'"))
        XCTAssertTrue(joined.firstMatch.waitForExistence(timeout: 20))
        TVTest.settle(3)
        TVTest.capture("04-two-servers", in: self)
        XCTAssertGreaterThanOrEqual(joined.count, 2)
    }

    private func signIn(_ app: XCUIApplication, _ server: (address: String, password: String)) {
        openAddressForm(app)
        type(server.address, into: "signin.address", in: app)
        let account = YouNavigation.row(app, "signin.account.Marcus")
        XCTAssertTrue(account.waitForExistence(timeout: 40), "the server never showed its accounts")
        TVTest.settle(3)
        TVTest.capture("05-code-and-accounts", in: self)
        YouNavigation.openRow(app, "signin.account.Marcus")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "signin.password", timeout: 10), "the name is known, so the password is next")
        typePassword("wrong", in: app)
        XCTAssertTrue(app.staticTexts["The name or the password is wrong."].waitForExistence(timeout: 20))
        TVTest.capture("06-wrong-password", in: self)
        typePassword(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 8) + server.password, in: app)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 90), "the app never opened after the sign-in")
        TVTest.settle(5)
    }

    func testJellyfinAloneOpensTheAppAndPlays() async throws {
        let server = try jellyfin()
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_MOCK": "", "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_FRESH": "1"])
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.signIn", timeout: 30))
        TVTest.capture("01-welcome", in: self)
        signIn(app, server)
        TVTest.capture("07-home-of-jellyfin-alone", in: self)
        TVTest.remote.press(.down)
        TVTest.settle(2)
        TVTest.remote.press(.playPause)
        TVTest.settle(10)
        TVTest.capture("08-playing", in: self)

        let other = try await AnotherDevice(signingInTo: server.address, password: server.password, controls: "Apple TV")
        let isPlaying = try await other.waits { $0 != nil }
        XCTAssertTrue(isPlaying, "the server never heard that the player plays")
        try await other.stop()
        let hasStopped = try await other.waits { $0 == nil }
        XCTAssertTrue(hasStopped, "the player went on after another device stopped it")
        let film = try await other.film()
        try await other.play(film)
        let plays = try await other.waits { [name = film.Name] in $0 == name }
        XCTAssertTrue(plays, "a film sent from another device never played")
        TVTest.settle(4)
        TVTest.capture("09-sent-from-another-device", in: self)
        try await other.stop()
    }

    /// The server's channels stand in the guide, one plays and closes from another device, and an airing to come is recorded.
    func testTheTelevisionOfAJellyfinServerPlaysAndRecords() async throws {
        let server = try jellyfin()
        let other = try await AnotherDevice(signingInTo: server.address, password: server.password, controls: "Apple TV")
        try await other.requireTelevision()
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_MOCK": "", "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_FRESH": "1", "CRUCIBLE_PRO": "lifetime"])
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.signIn", timeout: 30))
        signIn(app, server)
        AppNavigation.selectTab("Live TV", in: app)
        XCTAssertTrue(TVTest.waitForFocus(app.cells.matching(identifier: "livetv.program").firstMatch, timeout: 40), "the focus lands in the guide")
        TVTest.settle(3)
        TVTest.capture("20-guide", in: self)
        TVTest.remote.press(.select)
        let player = AppNavigation.element(app, "livetv.player")
        XCTAssertTrue(player.waitForExistence(timeout: 30), "the channel never opened")
        TVTest.settle(8)
        TVTest.capture("21-channel", in: self)
        try await other.stop()
        XCTAssertTrue(TVTest.waitForNoElement(player, timeout: 20), "the channel went on after another device stopped it")
        TVTest.settle(2)
        TVTest.remote.press(.right)
        TVTest.settle(0.8)
        TVTest.remote.press(.select)
        let record = app.buttons["Record"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 10), "an airing to come offers Record")
        for _ in 0..<4 where !record.hasFocus {
            TVTest.remote.press(.down)
            TVTest.settle(0.4)
        }
        TVTest.remote.press(.select)
        XCTAssertTrue(app.buttons["Record This Episode"].firstMatch.waitForExistence(timeout: 15), "the server's choices are offered")
        TVTest.settle(0.8)
        TVTest.capture("22-record-options", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(app.alerts["Recording scheduled"].waitForExistence(timeout: 15), "the recording is scheduled")
        let scheduled = try await other.cancelRecordings()
        XCTAssertEqual(scheduled, 1, "the server has the one recording that was asked for")
    }

    /// A server that no longer takes the saved sign-in is asked itself, at the address the app knows, and Home comes back.
    func testASignInTheServerTookAwayIsGivenAgain() async throws {
        let server = try jellyfin()
        let environment = ["CRUCIBLE_MOCK": "", "CRUCIBLE_PLEXTV": mock]
        var app = TVTest.launch(extraEnvironment: environment.merging(["CRUCIBLE_FRESH": "1"]) { _, new in new })
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.signIn", timeout: 30))
        signIn(app, server)
        let other = try await AnotherDevice(signingInTo: server.address, password: server.password, controls: "Apple TV")
        try await other.turnThePlayerOut()
        app.terminate()
        app = TVTest.launch(extraEnvironment: environment)
        XCTAssertTrue(app.buttons["Sign In Again"].waitForExistence(timeout: 60), "the app never said that its sign-in ran out")
        TVTest.settle(2)
        TVTest.capture("30-sign-in-expired", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(YouNavigation.row(app, "signin.account.Marcus").waitForExistence(timeout: 40), "signing in again goes straight to the server the app knows")
        TVTest.settle(3)
        TVTest.capture("31-who-is-watching", in: self)
        YouNavigation.openRow(app, "signin.account.Marcus")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "signin.password", timeout: 10))
        typePassword(server.password, in: app)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 90), "the app never opened after the sign-in")
        TVTest.settle(4)
        TVTest.capture("32-home-again", in: self)
    }

    func testAJellyfinServerStandsBesideThePlexServer() throws {
        let server = try jellyfin()
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        openAddServer(app)
        signIn(app, server)
        TVTest.capture("07-home-of-both", in: self)
        YouNavigation.openYouTab(app)
        YouNavigation.openRow(app, "you.server")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'server.joined.'")).firstMatch.waitForExistence(timeout: 20))
        TVTest.settle(3)
        TVTest.capture("08-two-servers", in: self)
    }
}
