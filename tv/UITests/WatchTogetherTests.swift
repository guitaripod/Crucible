import XCTest

/// Watching one film with somebody else on a real Jellyfin server, on Apple TV. Takes the same `CRUCIBLE_JELLYFIN` and
/// `CRUCIBLE_JELLYFIN_PASSWORD` as `ServerSignInTests`, and is skipped without them.
@MainActor
final class WatchTogetherTests: TVTestCase {
    private static let film = "Deep Field"

    private var address = ""
    private var password = ""

    override func setUp() async throws {
        try await super.setUp()
        continueAfterFailure = false
        let environment = ProcessInfo.processInfo.environment
        guard let server = environment["CRUCIBLE_JELLYFIN"] else { throw XCTSkip("no Jellyfin server to watch on") }
        (address, password) = (server, environment["CRUCIBLE_JELLYFIN_PASSWORD"] ?? "")
    }

    private func launchSignedIn(pro: String) -> XCUIApplication {
        let plextv = ProcessInfo.processInfo.environment["CRUCIBLE_MOCK"] ?? ""
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_MOCK": "", "CRUCIBLE_PLEXTV": plextv, "CRUCIBLE_FRESH": "1", "CRUCIBLE_PRO": pro])
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.signIn", timeout: 30))
        YouNavigation.openRow(app, "onboarding.ownServer")
        XCTAssertTrue(YouNavigation.row(app, "signin.address").waitForExistence(timeout: 15))
        TVTest.settle(2)
        YouNavigation.openRow(app, "signin.address")
        XCTAssertTrue(app.textFields["signin.address"].waitForExistence(timeout: 15))
        TVTest.settle()
        TVTest.remote.press(.select)
        TVTest.settle(2)
        app.typeText(address + "\n")
        XCTAssertTrue(YouNavigation.row(app, "signin.account.Marcus").waitForExistence(timeout: 40), "the server never showed its accounts")
        TVTest.settle(3)
        YouNavigation.openRow(app, "signin.account.Marcus")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "signin.password", timeout: 10), "the name is known, so the password is next")
        typePassword(in: app)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 90), "the app never opened after the sign-in")
        TVTest.settle(4)
        return app
    }

    /// Types into the password field, whose keyboard takes no return: its go key is under the letters.
    private func typePassword(in app: XCUIApplication) {
        TVTest.remote.press(.select)
        TVTest.settle(2)
        app.typeText(password)
        TVTest.settle()
        for _ in 0..<3 { TVTest.remote.press(.down) }
        TVTest.remote.press(.select)
    }

    private func said(_ words: String, _ app: XCUIApplication, timeout: TimeInterval = 15) -> Bool {
        let card = AppNavigation.element(app, "player.together")
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label BEGINSWITH %@", words), object: card)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }

    /// Someone who never bought anything joins from Home, and from then on a pause, a jump and going on are for both, whoever does them.
    func testAnInvitationOnHomeIsJoinedForFreeAndBothPlayersStayInStep() async throws {
        let noor = try await FellowViewer(signingInTo: address, name: "Noor", password: password)
        try await noor.starts(Self.film, at: 600)
        let app = launchSignedIn(pro: "free")
        let invitation = AppNavigation.element(app, "home.invitation")
        XCTAssertTrue(invitation.waitForExistence(timeout: 30), "Home never said that somebody watches")
        YouNavigation.moveFocus(app, to: "home.invitation", limit: 2)
        TVTest.settle(2)
        TVTest.capture("01-invitation", in: self)
        await noor.forgets()
        TVTest.remote.press(.select)
        let came = try await noor.hears(.came("Marcus"))
        XCTAssertTrue(came, "the group never heard of the newcomer")
        let runs = try await noor.hears(.runs, timeout: 40)
        XCTAssertTrue(runs, "the newcomer's player never got ready")
        TVTest.settle(4)
        TVTest.capture("02-watching", in: self)

        let other = try await AnotherDevice(signingInTo: address, password: password, controls: "Apple TV")
        try await noor.pauses()
        let held = try await other.waits(untilPaused: true)
        XCTAssertTrue(held, "a pause elsewhere is no pause here")
        TVTest.capture("03-paused-elsewhere", in: self)
        await noor.forgets()
        TVTest.remote.press(.playPause)
        let goesOn = try await noor.hears(.runs)
        XCTAssertTrue(goesOn, "going on here is not going on for the group")
        await noor.forgets()
        TVTest.settle(2)
        TVTest.remote.press(.playPause)
        let holds = try await noor.hears(.holds)
        XCTAssertTrue(holds, "a pause here is no pause for the group")
        await noor.forgets()
        try await noor.plays()
        try await noor.jumps(to: 1800)
        let together = try await noor.hears(.runs, timeout: 30)
        XCTAssertTrue(together, "the player never said that it followed the jump")
        TVTest.settle(4)
        TVTest.capture("04-jumped", in: self)
        try await noor.leaves()
        XCTAssertTrue(said("Noor left", app), AppNavigation.element(app, "player.together").label)
        TVTest.capture("05-left-alone", in: self)
    }

    /// Closing the player is nobody else's pause: the film goes on for the others, and the group is one person smaller.
    func testClosingThePlayerLeavesTheOthersWatching() async throws {
        let noor = try await FellowViewer(signingInTo: address, name: "Noor", password: password)
        try await noor.starts(Self.film, at: 600)
        let app = launchSignedIn(pro: "free")
        XCTAssertTrue(AppNavigation.element(app, "home.invitation").waitForExistence(timeout: 30), "Home never said that somebody watches")
        YouNavigation.moveFocus(app, to: "home.invitation", limit: 2)
        await noor.forgets()
        TVTest.remote.press(.select)
        let runs = try await noor.hears(.runs, timeout: 40)
        XCTAssertTrue(runs, "the newcomer's player never got ready")
        TVTest.settle(8)
        await noor.forgets()
        TVTest.remote.press(.menu)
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
        XCTAssertTrue(AppNavigation.element(app, "home.invitation").waitForExistence(timeout: 30), "Home never said that somebody watches")
        YouNavigation.moveFocus(app, to: "home.invitation", limit: 2)
        await noor.forgets()
        TVTest.remote.press(.select)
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
        TVTest.settle(4)
        TVTest.capture("20-next-episode", in: self)
        try await noor.leaves()
        XCTAssertTrue(said("Noor left", app), AppNavigation.element(app, "player.together").label)
    }

    /// Somebody with Pro starts a group from the transport bar, and is told when the other comes.
    func testAGroupStartedInThePlayerIsFoundByOthers() async throws {
        let noor = try await FellowViewer(signingInTo: address, name: "Noor", password: password)
        let app = launchSignedIn(pro: "lifetime")
        TVTest.remote.press(.down)
        TVTest.settle(2)
        TVTest.remote.press(.playPause)
        TVTest.settle(8)
        reach("More", app)
        TVTest.remote.press(.select)
        TVTest.settle(1.2)
        move(.down, to: "Watch Together", app)
        TVTest.capture("10-more", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(said("Everyone on this server", app), "nothing says how others join")
        TVTest.capture("11-started", in: self)
        let group = try await noor.joins()
        XCTAssertNotNil(group, "no group was started")
        XCTAssertTrue(said("Noor joined", app), AppNavigation.element(app, "player.together").label)
        TVTest.capture("12-joined", in: self)
        let runs = try await noor.hears(.runs, timeout: 30)
        XCTAssertTrue(runs, "the group never went on with both")
        TVTest.settle(6)
        reach("Watch Together", app)
        TVTest.remote.press(.select)
        TVTest.settle(1.2)
        TVTest.capture("13-with-whom", in: self)
        for _ in 0..<4 where !AppNavigation.focusedElement(app).label.hasPrefix("Leave the Group") {
            TVTest.remote.press(.down)
            TVTest.settle(0.4)
        }
        TVTest.remote.press(.select)
        let went = try await noor.hears(.went("Marcus"))
        XCTAssertTrue(went, "leaving here is not leaving the group")
    }

    /// Pauses, which brings up the transport bar, and moves the focus to `button` in it.
    private func reach(_ button: String, _ app: XCUIApplication) {
        TVTest.remote.press(.playPause)
        TVTest.settle(1.5)
        TVTest.remote.press(.up)
        TVTest.settle(0.8)
        move(.right, to: button, app)
    }

    /// A row of a menu says its picture's name after its own.
    private func move(_ direction: XCUIRemote.Button, to label: String, _ app: XCUIApplication) {
        for _ in 0..<8 where !AppNavigation.focusedElement(app).label.hasPrefix(label) {
            TVTest.remote.press(direction)
            TVTest.settle(0.4)
        }
        let reached = AppNavigation.focusedElement(app).label
        XCTAssertTrue(reached.hasPrefix(label), "nothing is called \(label), only \(reached)")
    }
}
