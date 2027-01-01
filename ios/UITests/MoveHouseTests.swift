import XCTest

/// Moving from the Plex server the app knows to a real Jellyfin server on iPhone and iPad, without Crucible Pro. Takes the same
/// `CRUCIBLE_JELLYFIN` and `CRUCIBLE_JELLYFIN_PASSWORD` as `ServerSignInTests`, and is skipped without them.
@MainActor
final class MoveHouseTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { IOSTest.element(app, identifier) }

    /// The server to move to, its owner's way in, and somebody new there.
    private struct NewHouse {
        let address: String
        let owner: AnotherDevice
        let account: AnotherDevice.Title
    }

    private func newHouse() async throws -> NewHouse {
        let environment = ProcessInfo.processInfo.environment
        guard let address = environment["CRUCIBLE_JELLYFIN"] else { throw XCTSkip("no Jellyfin server to move to") }
        let owner = try await AnotherDevice(signingInTo: address, password: environment["CRUCIBLE_JELLYFIN_PASSWORD"] ?? "", controls: UIDevice.current.userInterfaceIdiom == .pad ? "iPad" : "iPhone")
        return NewHouse(address: address, owner: owner, account: try await owner.newcomer())
    }

    /// Opens Move House from the server's page, signs in to the new server and moves everything there.
    private func move(_ app: XCUIApplication, to house: NewHouse) async throws {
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
        field.typeText(house.address + "\n")
        let newcomer = element(app, "signin.account.\(house.account.Name)")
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
        let before = try await house.owner.watched(by: house.account)
        XCTAssertEqual(before, 0, "nothing is written before Move")
        move.tap()
        XCTAssertTrue(element(app, "moveHouse.action.open").waitForExistence(timeout: 120), "the move never ended")
        IOSTest.settle(1)
        IOSTest.capture("03-moved", in: self)
        let after = try await house.owner.watched(by: house.account)
        XCTAssertGreaterThan(after, 0, "the new server knows what was watched")
    }

    func testWhatWasWatchedGoesToAnotherServerAndTheAppOpensWithIt() async throws {
        let house = try await newHouse()
        let app = IOSTest.launch(extraEnvironment: IOSTest.mock.merging(["CRUCIBLE_PRO": "pro", "CRUCIBLE_WALK": "2:serverDetail"]) { _, own in own })
        try await move(app, to: house)
        let open = element(app, "moveHouse.action.open")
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

    /// After the move both servers stay, and what is watched on one is soon watched on the other, whichever it was.
    func testBothServersAreKeptInStepAfterTheMove() async throws {
        let house = try await newHouse()
        let old = try XCTUnwrap(MockPlex(), "the test needs the mock Plex server")
        try await old.startsAnew()
        let app = IOSTest.launch(extraEnvironment: IOSTest.mock.merging(["CRUCIBLE_PRO": "lifetime", "CRUCIBLE_WALK": "2:serverDetail"]) { _, own in own })
        try await move(app, to: house)
        let both = element(app, "moveHouse.inStep")
        XCTAssertTrue(both.waitForExistence(timeout: 10), "a finished move offers to keep both")
        both.switches.firstMatch.tap()
        XCTAssertTrue(IOSTest.wait(for: both.switches.firstMatch, "value == '1'", timeout: 20), "the switch turned on")
        IOSTest.settle(2)
        IOSTest.capture("04-both-in-step", in: self)
        element(app, "moveHouse.action.open").tap()
        XCTAssertTrue(IOSTest.tab(app, "Home").waitForExistence(timeout: 90), "the app never opened with the new server")
        IOSTest.settle(8)
        IOSTest.capture("05-home-of-both", in: self)

        try await house.owner.watches("Afterglow", as: house.account)
        let isToldToTheOld = try await old.waits(untilAsked: "/:/scrobble", "key=1008")
        XCTAssertTrue(isToldToTheOld, "the old server never heard of a film watched on the new one")
        let known = try await house.owner.watched(by: house.account)
        try await old.watches("1017")
        let isToldToTheNew = try await house.owner.waits(untilWatched: known + 1, by: house.account)
        XCTAssertTrue(isToldToTheNew, "the new server never heard of a film watched on the old one")

        app.terminate()
        let again = IOSTest.launch(fresh: false, extraEnvironment: ["CRUCIBLE_PRO": "lifetime", "CRUCIBLE_WALK": "2:serverDetail"])
        let step = element(again, "server.inStep")
        XCTAssertTrue(step.waitForExistence(timeout: 90), "two servers can be kept in step from their page")
        XCTAssertEqual(step.switches.firstMatch.value as? String, "1", "the choice is kept")
        XCTAssertTrue(again.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'The same everywhere'")).firstMatch.waitForExistence(timeout: 60), "the servers never said the same")
        IOSTest.settle(2)
        IOSTest.capture("06-the-servers-page", in: self)
    }

    /// What was downloaded from the old server stays and plays once the app opens with the new one.
    func testDownloadsStayWhenTheAppOpensWithTheNewServer() async throws {
        let house = try await newHouse()
        let old = try XCTUnwrap(MockPlex(), "the test needs the mock Plex server")
        try await old.startsAnew()
        try await old.stops("1002", after: 30)
        let app = IOSTest.launch(extraEnvironment: IOSTest.mock.merging(["CRUCIBLE_PRO": "lifetime", "CRUCIBLE_WALK": "2:unpack,120:serverDetail"]) { _, own in own })
        openDownloads(app)
        element(app, "downloads.pack").tap()
        let length = element(app, "trip.length.3")
        XCTAssertTrue(length.waitForExistence(timeout: 30), "the trip lengths never appeared")
        length.tap()
        let pack = element(app, "trip.pack")
        XCTAssertTrue(IOSTest.wait(for: pack, "isEnabled == true", timeout: 10), "no Pack button")
        pack.tap()
        XCTAssertTrue(app.staticTexts["Ready to Watch"].waitForExistence(timeout: 60), "nothing was downloaded")
        XCTAssertTrue(app.staticTexts["Downloading"].waitForNonExistence(timeout: 60), "the downloads never ended")
        let names = downloads(app)
        XCTAssertFalse(names.isEmpty)
        IOSTest.capture("00-downloads-before", in: self)
        try await playsTheFile(names[0], in: app, without: old, name: "00-plays-before")
        try await move(app, to: house)
        element(app, "moveHouse.action.open").tap()
        XCTAssertTrue(IOSTest.tab(app, "Home").waitForExistence(timeout: 90), "the app never opened with the new server")
        openDownloads(app)
        XCTAssertTrue(app.staticTexts["Ready to Watch"].waitForExistence(timeout: 20), "the downloads went with the old server")
        IOSTest.settle(2)
        XCTAssertEqual(downloads(app), names)
        IOSTest.capture("04-downloads-after", in: self)
        try await playsTheFile(names[0], in: app, without: old, name: "05-plays-after")
    }

    /// Opens a download's page and plays it: the file on the device does, and the server is asked for no stream.
    private func playsTheFile(_ title: String, in app: XCUIApplication, without server: MockPlex, name: String) async throws {
        app.cells.containing(NSPredicate(format: "label == %@", title)).firstMatch.tap()
        XCTAssertTrue(PhonePlayer.primary(app).waitForExistence(timeout: 30), "the page of a download never opened")
        IOSTest.settle(3)
        let streams = try await server.asked("start.m3u8").count
        PhonePlayer.playFromThePage(app)
        IOSTest.settle(6)
        IOSTest.capture(name, in: self)
        XCTAssertFalse(app.alerts.firstMatch.exists, "the download does not play")
        let now = try await server.asked("start.m3u8").count
        XCTAssertEqual(now, streams, "the file on the device is not what played")
        PhonePlayer.close(app)
    }

    private func openDownloads(_ app: XCUIApplication) {
        let you = IOSTest.tab(app, "You")
        XCTAssertTrue(you.waitForExistence(timeout: 90))
        IOSTest.settle(3)
        you.tap()
        let row = element(app, "you.downloads")
        for _ in 0..<6 where !row.isHittable { app.collectionViews.firstMatch.swipeUp() }
        row.tap()
    }

    /// The names of the rows that are on screen.
    private func downloads(_ app: XCUIApplication) -> [String] {
        app.cells.allElementsBoundByIndex.filter { $0.images.count > 0 }.compactMap { $0.staticTexts.allElementsBoundByIndex.first?.label }
    }
}
