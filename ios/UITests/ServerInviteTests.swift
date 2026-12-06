import XCTest

/// The cards that invite the Plex server's owner to set up Crucible Server, against the mock Plex server named in
/// `CRUCIBLE_PHONE_MOCK` (`tv.sh mock-up` prints it): on Home, on a show's page where its Previously On would be and on
/// an unnamed video's page where its real title and fight card would be. Set Up opens the guided setup and Not Now
/// puts the card away.
@MainActor
final class ServerInviteTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ walk: String? = nil, extra: [String: String] = [:]) throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        var environment = ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_SERVER_INVITE": "1"]
        if let walk { environment["CRUCIBLE_WALK"] = walk }
        let app = IOSTest.launch(extraEnvironment: environment.merging(extra) { _, new in new })
        XCTAssertTrue(app.tabBars.buttons["Search"].waitForExistence(timeout: 90), "the tab bar never appeared")
        return app
    }

    /// Scrolls the page until the card of `place` is whole on screen.
    private func bringUp(_ place: String, in app: XCUIApplication) -> XCUIElement {
        let card = IOSTest.element(app, "serverInvite.\(place)")
        let setUp = IOSTest.element(app, "serverInvite.setUp")
        let window = app.windows.firstMatch
        for _ in 0..<8 where !(setUp.exists && !setUp.frame.isEmpty && window.frame.contains(setUp.frame.insetBy(dx: 0, dy: -90))) {
            app.swipeUp(velocity: .slow)
            IOSTest.settle(0.5)
        }
        XCTAssertTrue(card.exists, "the \(place) page never showed its invitation")
        return card
    }

    func testHomeInvitesAndSetUpOpensTheGuidedSetup() throws {
        let app = try launch()
        IOSTest.settle(3)
        _ = bringUp("home", in: app)
        IOSTest.settle(1)
        IOSTest.capture("home", in: self)
        IOSTest.element(app, "serverInvite.setUp").tap()
        XCTAssertTrue(IOSTest.element(app, "companionSetup").waitForExistence(timeout: 10), "Set Up opens the guided setup")
        IOSTest.settle(1)
        IOSTest.capture("setup", in: self)
    }

    func testAnUnnamedVideoInvitesAndNotNowPutsTheCardAway() throws {
        let app = try launch("8:title=9100")
        IOSTest.settle(3)
        let card = bringUp("video", in: app)
        IOSTest.settle(1)
        IOSTest.capture("video", in: self)
        XCTAssertFalse(app.buttons["Connect Trakt"].exists, "a page asks one thing at a time")
        IOSTest.element(app, "serverInvite.notNow").tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 5), "Not Now puts the card away")
        IOSTest.capture("video-put-away", in: self)
    }

    func testAShowsPageInvitesWhereItsRecapWouldBe() throws {
        let app = try launch("6:dark,8:title=2001:show")
        IOSTest.settle(3)
        _ = bringUp("show", in: app)
        IOSTest.settle(1)
        IOSTest.capture("show-dark", in: self)
    }

    func testNoCardShowsUnlessOneIsDue() throws {
        let app = try launch("8:title=9100", extra: ["CRUCIBLE_SERVER_INVITE": "0"])
        IOSTest.settle(3)
        app.swipeUp()
        IOSTest.settle(1)
        XCTAssertFalse(IOSTest.element(app, "serverInvite.video").exists, "a viewer who is not due an invitation sees none")
    }
}
