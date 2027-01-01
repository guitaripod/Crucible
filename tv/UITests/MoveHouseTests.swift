import XCTest

/// Moving from the Plex server the app knows to a real Jellyfin server on Apple TV, without Crucible Pro. Takes the same
/// `CRUCIBLE_JELLYFIN` and `CRUCIBLE_JELLYFIN_PASSWORD` as `ServerSignInTests`, and is skipped without them.
@MainActor
final class MoveHouseTests: TVTestCase {
    override func setUp() { continueAfterFailure = false }

    /// The server to move to, its owner's way in, and somebody new there.
    private struct NewHouse {
        let address: String
        let owner: AnotherDevice
        let account: AnotherDevice.Title
    }

    private func newHouse() async throws -> NewHouse {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["CRUCIBLE_JELLYFIN"] else { throw XCTSkip("no Jellyfin server to move to") }
        let owner = try await AnotherDevice(signingInTo: address, password: environment["CRUCIBLE_JELLYFIN_PASSWORD"] ?? "", controls: "Apple TV")
        return NewHouse(address: address, owner: owner, account: try await owner.newcomer())
    }

    /// Opens Move House from the server's page, signs in to the new server and moves everything there.
    private func move(_ app: XCUIApplication, to house: NewHouse) async throws {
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
        app.typeText(house.address + "\n")
        XCTAssertTrue(YouNavigation.row(app, "signin.account.\(house.account.Name)").waitForExistence(timeout: 40), "the server never showed its accounts")
        TVTest.settle(3)
        YouNavigation.openRow(app, "signin.account.\(house.account.Name)")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "signin.password", timeout: 10), "Jellyfin does not say who has no password")
        YouNavigation.openRow(app, "signin.submit")

        let watched = YouNavigation.row(app, "moveHouse.watched")
        XCTAssertTrue(watched.waitForExistence(timeout: 60), "there is something to take along")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "moveHouse.action", timeout: 10), "Move has the focus")
        TVTest.settle(2)
        TVTest.capture("03-ready", in: self)
        let before = try await house.owner.watched(by: house.account)
        XCTAssertEqual(before, 0, "nothing is written before Move")
        TVTest.remote.press(.select)
        let open = app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'moveHouse.action' AND label BEGINSWITH 'Open Crucible'")).firstMatch
        XCTAssertTrue(open.waitForExistence(timeout: 120), "the move never ended")
        TVTest.settle(2)
        TVTest.capture("04-moved", in: self)
        let after = try await house.owner.watched(by: house.account)
        XCTAssertGreaterThan(after, 0, "the new server knows what was watched")
    }

    func testWhatWasWatchedGoesToAnotherServerAndTheAppOpensWithIt() async throws {
        let house = try await newHouse()
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "pro"])
        try await move(app, to: house)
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

    /// After the move both servers stay, and what is watched on one is soon watched on the other, whichever it was.
    func testBothServersAreKeptInStepAfterTheMove() async throws {
        let house = try await newHouse()
        let old = try XCTUnwrap(MockPlex(), "the test needs the mock Plex server")
        try await old.startsAnew()
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        try await move(app, to: house)
        YouNavigation.openRow(app, "moveHouse.inStep")
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "identifier == 'moveHouse.inStep' AND (label CONTAINS 'On' OR value CONTAINS 'On')")).firstMatch.waitForExistence(timeout: 20), "the switch turned on")
        TVTest.settle(2)
        TVTest.capture("05-both-in-step", in: self)
        YouNavigation.moveFocusUp(app, to: "moveHouse.action", limit: 12)
        TVTest.remote.press(.select)
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 90), "the app never opened with the new server")
        TVTest.settle(8)
        TVTest.capture("06-home-of-both", in: self)

        try await house.owner.watches("Afterglow", as: house.account)
        let isToldToTheOld = try await old.waits(untilAsked: "/:/scrobble", "key=1008")
        XCTAssertTrue(isToldToTheOld, "the old server never heard of a film watched on the new one")
        let known = try await house.owner.watched(by: house.account)
        try await old.watches("1017")
        let isToldToTheNew = try await house.owner.waits(untilWatched: known + 1, by: house.account)
        XCTAssertTrue(isToldToTheNew, "the new server never heard of a film watched on the old one")

        YouNavigation.openYouTab(app)
        YouNavigation.openRow(app, "you.server")
        XCTAssertTrue(YouNavigation.row(app, "server.inStep").waitForExistence(timeout: 20), "two servers can be kept in step from their page")
        TVTest.settle(2)
        TVTest.capture("07-the-servers-page", in: self)
    }
}
