import XCTest

/// Moving from the Plex server the app knows to a real Jellyfin server on Apple TV, without Crucible Pro. Takes the same
/// `CRUCIBLE_JELLYFIN` and `CRUCIBLE_JELLYFIN_PASSWORD` as `ServerSignInTests`, and is skipped without them.
@MainActor
final class MoveHouseTests: TVTestCase {
    override func setUp() { continueAfterFailure = false }

    func testWhatWasWatchedGoesToAnotherServerAndTheAppOpensWithIt() async throws {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["CRUCIBLE_JELLYFIN"] else { throw XCTSkip("no Jellyfin server to move to") }
        let owner = try await AnotherDevice(signingInTo: address, password: environment["CRUCIBLE_JELLYFIN_PASSWORD"] ?? "", controls: "Apple TV")
        let account = try await owner.newcomer()

        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "pro"])
        YouNavigation.openYouTab(app)
        YouNavigation.openRow(app, "you.server")
        YouNavigation.openRow(app, "server.moveHouse")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "moveHouse.action", timeout: 15), "what to do next has the focus")
        TVTest.settle(2)
        TVTest.capture("01-move-house", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "onboarding.signIn", timeout: 15))
        TVTest.settle()
        TVTest.capture("02-what-kind-of-server", in: self)
        YouNavigation.openRow(app, "onboarding.ownServer")
        XCTAssertTrue(YouNavigation.row(app, "signin.address").waitForExistence(timeout: 15))
        TVTest.settle(2)
        YouNavigation.openRow(app, "signin.address")
        XCTAssertTrue(app.textFields["signin.address"].waitForExistence(timeout: 15))
        TVTest.settle()
        TVTest.remote.press(.select)
        TVTest.settle(2)
        app.typeText(address + "\n")
        XCTAssertTrue(YouNavigation.row(app, "signin.account.\(account.Name)").waitForExistence(timeout: 40), "the server never showed its accounts")
        TVTest.settle(3)
        YouNavigation.openRow(app, "signin.account.\(account.Name)")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "signin.password", timeout: 10), "Jellyfin does not say who has no password")
        YouNavigation.openRow(app, "signin.submit")

        let watched = YouNavigation.row(app, "moveHouse.watched")
        XCTAssertTrue(watched.waitForExistence(timeout: 60), "there is something to take along")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "moveHouse.action", timeout: 10), "Move has the focus")
        TVTest.settle(2)
        TVTest.capture("03-ready", in: self)
        let before = try await owner.watched(by: account)
        XCTAssertEqual(before, 0, "nothing is written before Move")
        TVTest.remote.press(.select)
        let open = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'moveHouse.action' AND label BEGINSWITH 'Open Crucible'")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 120), "the move never ended")
        TVTest.settle(2)
        TVTest.capture("04-moved", in: self)
        let after = try await owner.watched(by: account)
        XCTAssertGreaterThan(after, 0, "the new server knows what was watched")
        let behind = YouNavigation.row(app, "moveHouse.behind")
        if behind.exists {
            YouNavigation.openRow(app, "moveHouse.behind")
            TVTest.settle(2)
            TVTest.capture("05-stays-behind", in: self)
            TVTest.remote.press(.menu)
            TVTest.settle()
            YouNavigation.moveFocusUp(app, to: "moveHouse.action", limit: 12)
        }
        TVTest.remote.press(.select)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 90), "the app never opened with the new server")
        TVTest.settle(5)
        TVTest.capture("06-home-of-the-new-server", in: self)
    }
}
