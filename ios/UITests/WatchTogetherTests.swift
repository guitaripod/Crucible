import XCTest

/// Watching one film with somebody else on a real Jellyfin server, on iPhone and iPad. Takes the same `CRUCIBLE_JELLYFIN` and
/// `CRUCIBLE_JELLYFIN_PASSWORD` as `ServerSignInTests`, and is skipped without them.
@MainActor
final class WatchTogetherTests: XCTestCase {
    private static let film = "Deep Field"

    private var address = ""
    private var password = ""
    private var device: String { UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone" }

    override func setUp() async throws {
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["CRUCIBLE_JELLYFIN"] else { throw XCTSkip("no Jellyfin server to watch on") }
        (address, password) = (server, environment["CRUCIBLE_JELLYFIN_PASSWORD"] ?? "")
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { IOSTest.element(app, identifier) }

    private func launchSignedIn(pro: String) -> XCUIApplication {
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PRO": pro])
        let own = element(app, "onboarding.ownServer")
        XCTAssertTrue(own.waitForExistence(timeout: 30), "the welcome never offered Jellyfin or Emby")
        own.tap()
        let field = app.textFields["Server address"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.tap()
        field.typeText(address + "\n")
        let account = element(app, "signin.account.Marcus")
        XCTAssertTrue(account.waitForExistence(timeout: 30), "the server never showed its accounts")
        account.tap()
        let secure = app.secureTextFields.firstMatch
        XCTAssertTrue(IOSTest.wait(for: secure, "hasKeyboardFocus == true", timeout: 10), "choosing an account goes on to its password")
        secure.typeText(password + "\n")
        XCTAssertTrue(IOSTest.tab(app, "Home").waitForExistence(timeout: 90), "the app never opened after the sign-in")
        return app
    }

    /// iOS offers to keep the password in its own sheet, which takes the next touch.
    private func declineToSaveThePassword(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1)).tap()
        IOSTest.settle(2)
    }

    /// Shows the player's controls with a tap clear of its buttons.
    private func showControls(_ app: XCUIApplication, reaching button: XCUIElement) {
        for _ in 0..<6 where !button.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            _ = IOSTest.wait(for: button, "hittable == true", timeout: 3)
        }
        XCTAssertTrue(button.isHittable, "the player's controls never showed")
    }

    /// Someone who never bought anything joins from Home, and from then on a pause, a jump and going on are for both, whoever does them.
    func testAnInvitationOnHomeIsJoinedForFreeAndBothPlayersStayInStep() async throws {
        let noor = try await FellowViewer(signingInTo: address, name: "Noor", password: password)
        try await noor.starts(Self.film, at: 600)
        let app = launchSignedIn(pro: "free")
        let invitation = element(app, "home.invitation")
        XCTAssertTrue(invitation.waitForExistence(timeout: 30), "Home never said that somebody watches")
        IOSTest.settle(2)
        if !invitation.isHittable { declineToSaveThePassword(app) }
        IOSTest.capture("01-invitation", in: self)
        await noor.forgets()
        invitation.tap()
        let came = try await noor.hears(.came("Marcus"))
        XCTAssertTrue(came, "the group never heard of the newcomer")
        let runs = try await noor.hears(.runs, timeout: 40)
        XCTAssertTrue(runs, "the newcomer's player never got ready")
        IOSTest.settle(4)
        IOSTest.capture("02-watching", in: self)

        let other = try await AnotherDevice(signingInTo: address, password: password, controls: device)
        try await noor.pauses()
        let held = try await other.waits(untilPaused: true)
        XCTAssertTrue(held, "a pause elsewhere is no pause here")
        IOSTest.capture("03-paused-elsewhere", in: self)
        await noor.forgets()
        let play = app.buttons.matching(NSPredicate(format: "identifier == 'player.deck.play' OR label == 'Play'")).firstMatch
        showControls(app, reaching: play)
        play.tap()
        let goesOn = try await noor.hears(.runs)
        XCTAssertTrue(goesOn, "going on here is not going on for the group")
        await noor.forgets()
        try await noor.jumps(to: 1800)
        let together = try await noor.hears(.runs, timeout: 30)
        XCTAssertTrue(together, "the player never said that it followed the jump")
        IOSTest.settle(3)
        try await noor.leaves()
        let card = element(app, "player.together")
        XCTAssertTrue(IOSTest.wait(for: card, "label == 'Noor left the group'", timeout: 10), card.label)
        IOSTest.capture("04-left-alone", in: self)
    }

    /// Closing the player is nobody else's pause: the film goes on for the others, and the group is one person smaller.
    func testClosingThePlayerLeavesTheOthersWatching() async throws {
        let noor = try await FellowViewer(signingInTo: address, name: "Noor", password: password)
        try await noor.starts(Self.film, at: 600)
        let app = launchSignedIn(pro: "free")
        let invitation = element(app, "home.invitation")
        XCTAssertTrue(invitation.waitForExistence(timeout: 30), "Home never said that somebody watches")
        IOSTest.settle(2)
        if !invitation.isHittable { declineToSaveThePassword(app) }
        await noor.forgets()
        invitation.tap()
        let runs = try await noor.hears(.runs, timeout: 40)
        XCTAssertTrue(runs, "the newcomer's player never got ready")
        IOSTest.settle(5)
        await noor.forgets()
        PhonePlayer.close(app)
        let went = try await noor.hears(.went("Marcus"))
        XCTAssertTrue(went, "closing the player is not leaving the group")
        let stopped = try await noor.hears(.holds, timeout: 1)
        XCTAssertFalse(stopped, "closing the player stopped the film for everybody")
    }

    /// An episode that ends is followed by the next one for everybody in the group.
    func testTheNextEpisodeIsForTheWholeGroup() async throws {
        let noor = try await FellowViewer(signingInTo: address, name: "Noor", password: password)
        try await noor.starts("Moth Night", at: 600)
        let app = launchSignedIn(pro: "free")
        let invitation = element(app, "home.invitation")
        XCTAssertTrue(invitation.waitForExistence(timeout: 30), "Home never said that somebody watches")
        IOSTest.settle(2)
        if !invitation.isHittable { declineToSaveThePassword(app) }
        await noor.forgets()
        invitation.tap()
        let runs = try await noor.hears(.runs, timeout: 40)
        XCTAssertTrue(runs, "the newcomer's player never got ready")
        await noor.forgets()
        try await noor.jumps(to: 1485)
        let goesOn = try await noor.hears(.titles, timeout: 60)
        XCTAssertTrue(goesOn, "the next episode began for nobody else")
        let next = try await noor.title()
        XCTAssertEqual(next, "Dawn Release")
        await noor.forgets()
        let together = try await noor.hears(.runs, timeout: 30)
        XCTAssertTrue(together, "the next episode never ran for the group")
        IOSTest.settle(4)
        IOSTest.capture("20-next-episode", in: self)
        try await noor.leaves()
        let card = element(app, "player.together")
        XCTAssertTrue(IOSTest.wait(for: card, "label == 'Noor left the group'", timeout: 10), card.label)
    }

    /// Somebody with Pro starts a group from the player, and is told when the other comes.
    func testAGroupStartedInThePlayerIsFoundByOthers() async throws {
        let noor = try await FellowViewer(signingInTo: address, name: "Noor", password: password)
        let app = launchSignedIn(pro: "lifetime")
        PhonePlayer.openShow(app, "Paper Lanterns")
        PhonePlayer.primary(app).tap()
        IOSTest.settle(6)
        let more = element(app, "player.more")
        showControls(app, reaching: more)
        more.tap()
        let start = app.buttons["Watch Together"]
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the player's menu offers Watch Together")
        IOSTest.capture("10-menu", in: self)
        start.tap()
        let card = element(app, "player.together")
        XCTAssertTrue(IOSTest.wait(for: card, "label BEGINSWITH 'Everyone on this server'", timeout: 15), "nothing says how others join")
        IOSTest.capture("11-started", in: self)
        let group = try await noor.joins()
        XCTAssertEqual(group?.hasPrefix("Paper Lanterns"), true, group ?? "no group")
        XCTAssertTrue(IOSTest.wait(for: card, "label == 'Noor joined the group'", timeout: 15), card.label)
        IOSTest.capture("12-joined", in: self)
        let runs = try await noor.hears(.runs, timeout: 30)
        XCTAssertTrue(runs, "the group never went on with both")
        showControls(app, reaching: more)
        more.tap()
        let menu = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Watch Together'")).firstMatch
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        menu.tap()
        let leave = app.buttons["Leave the Group"]
        XCTAssertTrue(leave.waitForExistence(timeout: 10), "the menu leads out of the group")
        IOSTest.capture("13-with-whom", in: self)
        leave.tap()
        let went = try await noor.hears(.went("Marcus"))
        XCTAssertTrue(went, "leaving here is not leaving the group")
    }
}
