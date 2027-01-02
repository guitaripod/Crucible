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

    /// iOS offers to keep the password in its own sheet, which no picture of a test shows and which takes the next touch.
    private func declineToSaveThePassword(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        IOSTest.settle(2)
    }

    /// The guide begins at the last half hour, so what starts past two thirds of its width has not begun yet.
    private func airingToCome(_ programs: XCUIElementQuery, in app: XCUIApplication) -> XCUIElement? {
        let edge = app.frame.width * 0.68
        return programs.allElementsBoundByIndex.first { $0.frame.minX > edge && $0.frame.minX < app.frame.width - 40 && $0.frame.maxY < app.frame.height * 0.85 }
    }

    private func assertHome(_ app: XCUIApplication, _ name: String) {
        XCTAssertTrue(IOSTest.tab(app, "Home").waitForExistence(timeout: 90), "the app never opened after the sign-in")
        IOSTest.settle(4)
        IOSTest.capture(name, in: self)
    }

    func testJellyfinAloneOpensTheAppAndPlays() async throws {
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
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

    /// The server's channels stand in the guide, one plays and closes from another device, and an airing to come is recorded.
    func testTheTelevisionOfAJellyfinServerPlaysAndRecords() async throws {
        let other = try await AnotherDevice(signingInTo: address, password: password, controls: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
        try await other.requireTelevision()
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        signIn(app)
        assertHome(app, "05-home-of-jellyfin-alone")
        let you = IOSTest.tab(app, "You")
        if !you.isHittable { declineToSaveThePassword(app) }
        you.tap()
        let row = element(app, "you.liveTV")
        XCTAssertTrue(row.waitForExistence(timeout: 20), "You offers Live TV")
        row.tap()
        let programs = app.descendants(matching: .any).matching(identifier: "livetv.program")
        XCTAssertTrue(programs.element(boundBy: 2).waitForExistence(timeout: 40), "the server's airings never came")
        IOSTest.settle(3)
        IOSTest.capture("20-guide", in: self)
        element(app, "livetv.info").tap()
        let player = element(app, "livetv.player")
        XCTAssertTrue(player.waitForExistence(timeout: 20), "the channel never opened")
        IOSTest.settle(8)
        IOSTest.capture("21-channel", in: self)
        try await other.stop()
        XCTAssertTrue(IOSTest.wait(for: player, "exists == false", timeout: 20), "the channel went on after another device stopped it")
        try XCTUnwrap(airingToCome(programs, in: app)).tap()
        let record = app.buttons["Record"]
        XCTAssertTrue(record.waitForExistence(timeout: 10), "an airing to come offers Record")
        record.tap()
        let episode = app.buttons["Record This Episode"]
        XCTAssertTrue(episode.waitForExistence(timeout: 15), "the server's choices are offered")
        IOSTest.capture("22-record-options", in: self)
        episode.tap()
        XCTAssertTrue(app.alerts["Recording scheduled"].waitForExistence(timeout: 15), "the recording is scheduled")
        app.alerts.buttons.firstMatch.tap()
        element(app, "livetv.actions").tap()
        app.buttons["Recordings"].tap()
        XCTAssertTrue(element(app, "livetv.recordings").waitForExistence(timeout: 15))
        IOSTest.settle(2)
        IOSTest.capture("23-recordings", in: self)
        let scheduled = try await other.cancelRecordings()
        XCTAssertEqual(scheduled, 1, "the server has the one recording that was asked for")
    }

    /// A server that no longer takes the saved sign-in is asked itself, at the address the app knows, and Home comes back.
    func testASignInTheServerTookAwayIsGivenAgain() async throws {
        let environment = ["CRUCIBLE_PRO": "lifetime"]
        var app = IOSTest.launch(extraEnvironment: environment)
        signIn(app)
        assertHome(app, "05-home-of-jellyfin-alone")
        let other = try await AnotherDevice(signingInTo: address, password: password, controls: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
        try await other.turnThePlayerOut()
        app.terminate()
        app = IOSTest.launch(fresh: false, extraEnvironment: environment)
        let again = app.buttons["Sign In Again"]
        XCTAssertTrue(again.waitForExistence(timeout: 60), "the app never said that its sign-in ran out")
        IOSTest.capture("30-sign-in-expired", in: self)
        again.tap()
        let account = element(app, "signin.account.Marcus")
        XCTAssertTrue(account.waitForExistence(timeout: 30), "signing in again goes straight to the server the app knows")
        IOSTest.settle(2)
        IOSTest.capture("31-who-is-watching", in: self)
        account.tap()
        let secure = app.secureTextFields.firstMatch
        XCTAssertTrue(IOSTest.wait(for: secure, "hasKeyboardFocus == true", timeout: 10))
        secure.typeText(password + "\n")
        assertHome(app, "32-home-again")
    }

    /// A film downloaded from the server plays once the server takes nothing from this app any more: only the file can be what plays.
    func testADownloadPlaysAfterTheServerTurnedTheAppAway() async throws {
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        signIn(app)
        assertHome(app, "05-home-of-jellyfin-alone")
        PhonePlayer.openFilm(app, "Afterglow")
        app.buttons["Download"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Downloaded"].waitForExistence(timeout: 240), "the film was never downloaded")
        IOSTest.capture("40-downloaded", in: self)
        let other = try await AnotherDevice(signingInTo: address, password: password, controls: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
        try await other.turnThePlayerOut()
        PhonePlayer.playFilm(app).tap()
        IOSTest.settle(4)
        IOSTest.capture("41-plays-from-the-file", in: self)
        XCTAssertFalse(app.alerts.firstMatch.exists, "the download does not play")
        IOSTest.settle(4)
        IOSTest.capture("42-goes-on", in: self)
        PhonePlayer.close(app)
    }

    func testAJellyfinServerStandsBesideThePlexServer() {
        let app = IOSTest.launch(extraEnvironment: IOSTest.mock.merging(["CRUCIBLE_PRO": "lifetime", "CRUCIBLE_WALK": "2:serverDetail"]) { _, own in own })
        let add = app.buttons["Add a Server"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 90), "Server & Connection offers to add a server")
        IOSTest.settle(3)
        IOSTest.capture("10-server-before", in: self)
        add.tap()
        signIn(app)
        assertHome(app, "11-home-of-both")
    }
}
