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

    /// The airing of the server's own channels that starts last of those on screen. Theirs are the first six rows, and the channels made from
    /// the library below them are nothing to record.
    private func airingToCome(_ programs: XCUIElementQuery, in app: XCUIApplication) -> XCUIElement? {
        programs.allElementsBoundByIndex
            .filter { $0.frame.minX < app.frame.width - 40 && $0.frame.maxY < app.frame.height * 0.66 }
            .max { $0.frame.minX < $1.frame.minX }
    }

    private func assertHome(_ app: XCUIApplication, _ name: String) {
        XCTAssertTrue(IOSTest.tab(app, "Home").waitForExistence(timeout: 90), "the app never opened after the sign-in")
        IOSTest.settle(4)
        IOSTest.capture(name, in: self)
    }

    /// The way the review notes send App Review: the server the Jellyfin project keeps open for everybody, whose account has no password.
    /// Runs only with `CRUCIBLE_JELLYFIN_PUBLIC=https://demo.jellyfin.org/stable`, before a version goes to review.
    func testThePublicDemoOfJellyfinOpensAndPlays() throws {
        guard let open = ProcessInfo.processInfo.environment["CRUCIBLE_JELLYFIN_PUBLIC"] else { throw XCTSkip("no public server named") }
        let app = IOSTest.launch()
        let own = element(app, "onboarding.ownServer")
        XCTAssertTrue(own.waitForExistence(timeout: 30))
        own.tap()
        let field = app.textFields["Server address"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        IOSTest.settle(3)
        field.tap()
        field.typeText(open + "\n")
        let account = element(app, "signin.account.demo")
        XCTAssertTrue(account.waitForExistence(timeout: 40), "the public server never showed its account")
        IOSTest.capture("01-the-open-account", in: self)
        account.tap()
        IOSTest.settle(2)
        IOSTest.capture("02-after-the-account", in: self)
        let secure = app.secureTextFields.firstMatch
        if secure.exists { secure.typeText("\n") }
        assertHome(app, "03-home-of-the-public-server")
        let play = PhonePlayer.playFilm(app)
        XCTAssertTrue(play.waitForExistence(timeout: 30), "Home has nothing to play")
        play.tap()
        let onThePage = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Resume' OR label BEGINSWITH 'Play'")).firstMatch
        XCTAssertTrue(app.staticTexts["Audio"].waitForExistence(timeout: 30), "the title's page never opened")
        onThePage.tap()
        XCTAssertTrue(IOSTest.wait(for: onThePage, "hittable == false", timeout: 40), "the player never opened")
        IOSTest.settle(8)
        IOSTest.capture("04-playing", in: self)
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

    /// The link somebody who runs the server sends, as the page it leads to hands it to the app.
    private func invite() async throws -> URL {
        let server = try XCTUnwrap(URL(string: address))
        try XCTSkipIf(server.host == "127.0.0.1" || server.host == "localhost", "nobody is invited to this very device")
        struct Greeting: Decodable { let Id: String }
        let (data, _) = try await URLSession.shared.data(from: server.appendingPathComponent("System/Info/Public"))
        let id = try JSONDecoder().decode(Greeting.self, from: data).Id
        return try XCTUnwrap(URL(string: "crucible://join#k=jellyfin&n=The%20Attic&i=\(id)&a=\(address)"))
    }

    /// Opens the invite, which asks first and names the address, and signs in where it leads.
    private func take(_ invite: URL, in app: XCUIApplication, _ name: String) {
        app.open(invite)
        XCTAssertTrue(app.alerts["Sign In to The Attic?"].waitForExistence(timeout: 20), "the invite never asked")
        let host = URL(string: address)?.host ?? ""
        XCTAssertTrue(app.alerts.staticTexts.matching(NSPredicate(format: "label CONTAINS %@", host)).firstMatch.exists, "the question names the address")
        IOSTest.settle(1)
        IOSTest.capture(name, in: self)
        app.alerts.buttons["Continue"].tap()
        let account = element(app, "signin.account.Marcus")
        XCTAssertTrue(account.waitForExistence(timeout: 30), "the invite never led to the server's accounts")
        account.tap()
        let secure = app.secureTextFields.firstMatch
        XCTAssertTrue(IOSTest.wait(for: secure, "hasKeyboardFocus == true", timeout: 10))
        secure.typeText(password + "\n")
    }

    /// A new install goes from the link to the library, and the same link opened again can be sent on.
    func testAnInviteLeadsANewInstallToItsServer() async throws {
        let invite = try await invite()
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "free"])
        XCTAssertTrue(element(app, "onboarding.ownServer").waitForExistence(timeout: 30))
        take(invite, in: app, "50-invited")
        assertHome(app, "51-home-of-the-invite")
        declineToSaveThePassword(app)
        XCUIDevice.shared.system.open(invite)
        let share = app.alerts.buttons["Share Link"]
        XCTAssertTrue(share.waitForExistence(timeout: 20), "a server that is here offers to send its link on")
        IOSTest.capture("52-already-here", in: self)
        share.tap()
        IOSTest.settle(4)
        IOSTest.capture("53-share-sheet", in: self)
    }

    func testAnInviteStandsItsServerBesideThePlexServer() async throws {
        let invite = try await invite()
        let app = IOSTest.launch(extraEnvironment: IOSTest.mock.merging(["CRUCIBLE_PRO": "lifetime", "CRUCIBLE_WALK": "2:serverDetail"]) { _, own in own })
        let send = element(app, "server.invite")
        XCTAssertTrue(send.waitForExistence(timeout: 90), "the owner of a server can invite somebody")
        IOSTest.settle(3)
        IOSTest.capture("54-server", in: self)
        send.tap()
        XCTAssertTrue(app.alerts["Invite Someone"].waitForExistence(timeout: 10), "a Plex server's link says what has to be shared first")
        IOSTest.capture("55-before-the-link", in: self)
        app.alerts.buttons["Cancel"].tap()
        take(invite, in: app, "56-invited-beside")
        assertHome(app, "57-home-of-both")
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
