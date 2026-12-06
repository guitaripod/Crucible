import XCTest

/// A fight night's page on Apple TV through the real focus engine: its card as shelves of bouts under the buttons, a
/// bout's tale of the tape on Select, and on a page with no card the invitation to the Crucible Server that would bring
/// one. The card is the mock's invented fight night, read with no server paired.
@MainActor
final class FightCardTests: TVTestCase {
    private static let fightNight = "crucible://item/9100?type=movie"

    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ link: String, environment: [String: String]) -> XCUIApplication {
        let app = TVTest.launch(extraEnvironment: environment.merging(["CRUCIBLE_OPEN_LINK": link]) { _, new in new })
        XCTAssertTrue(element(app, "detail.action.primary").waitForExistence(timeout: 60), "the page never opened")
        TVTest.settle(2)
        for _ in 0..<3 where !element(app, "detail.action.primary").hasFocus {
            TVTest.remote.press(.down)
            TVTest.settle(1)
        }
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.action.primary"), "the focus never reached Play")
        return app
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func focusedIdentifier(_ app: XCUIApplication) -> String {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).allElementsBoundByIndex.map(\.identifier).last { !$0.isEmpty } ?? ""
    }

    func testTheCardSitsUnderTheButtonsAndABoutOpensItsTaleOfTheTape() throws {
        let mock = try XCTUnwrap(ProcessInfo.processInfo.environment["CRUCIBLE_MOCK"], "the mock is not running")
        let app = launch(Self.fightNight, environment: ["CRUCIBLE_FIGHT_CARD": "\(mock)/crucible/card", "CRUCIBLE_SERVER_INVITE": "1"])
        XCTAssertFalse(element(app, "detail.serverInvite").exists, "a page with a card must not also invite")

        TVTest.remote.press(.down)
        TVTest.settle(1.5)
        let headline = focusedIdentifier(app)
        XCTAssertTrue(headline.hasPrefix("detail.fightCard.bout."), "Down from Play should land on the main event, landed on \(headline)")
        TVTest.capture("01-main-event", in: self)

        TVTest.remote.press(.right)
        TVTest.settle(1.5)
        let second = focusedIdentifier(app)
        XCTAssertTrue(second.hasPrefix("detail.fightCard.bout.") && second != headline, "Right should move to the next bout, landed on \(second)")
        TVTest.capture("02-co-main", in: self)

        TVTest.remote.press(.down)
        TVTest.settle(1.5)
        let prelim = focusedIdentifier(app)
        XCTAssertTrue(prelim.hasPrefix("detail.fightCard.bout.") && prelim != second, "Down should reach the next part of the card, landed on \(prelim)")
        TVTest.capture("03-prelims", in: self)

        TVTest.remote.press(.up)
        TVTest.settle(1)
        TVTest.remote.press(.left)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: headline), "the focus should come back to the main event")
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.fightCard.tape.close"), "Select on a bout should open its tale of the tape")
        TVTest.settle(2)
        TVTest.capture("04-tale-of-the-tape", in: self)

        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: headline), "Menu should close the tape and give the bout its focus back")
    }

    func testAnUnnamedVideoInvitesToCrucibleServerAndNotNowPutsItAway() {
        let app = launch(Self.fightNight, environment: ["CRUCIBLE_SERVER_INVITE": "1"])
        XCTAssertTrue(element(app, "detail.serverInvite").waitForExistence(timeout: 10), "the page should invite to Crucible Server")
        XCTAssertFalse(element(app, "detail.traktInvite").exists, "a page asks one thing at a time")

        TVTest.remote.press(.down)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.serverInvite.setUp"), "Down from Play should land on Set Up")
        TVTest.settle(1.5)
        TVTest.capture("01-invitation", in: self)

        TVTest.remote.press(.select)
        XCTAssertTrue(element(app, "settings.crucibleServer.showCode").waitForExistence(timeout: 10), "Set Up should open Crucible Server")
        TVTest.settle(1.5)
        TVTest.capture("02-crucible-server", in: self)
        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.serverInvite.setUp"), "Menu should come back to the invitation")

        TVTest.remote.press(.right)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.serverInvite.notNow"))
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(element(app, "detail.serverInvite")), "Not Now should take the invitation off the page")
        TVTest.settle(1.5)
        XCTAssertFalse(focusedIdentifier(app).isEmpty, "the focus must land somewhere once the invitation is gone")
        TVTest.capture("03-put-away", in: self)
    }

    func testAShowInvitesWhereItsPreviouslyOnIsOffered() {
        let app = launch("crucible://item/2001?type=show", environment: ["CRUCIBLE_SERVER_INVITE": "1"])
        XCTAssertTrue(element(app, "detail.action.previouslyOn").exists, "the show should offer a Previously On")
        for _ in 0..<6 where focusedIdentifier(app) != "detail.serverInvite.setUp" {
            TVTest.remote.press(.down)
            TVTest.settle(1)
        }
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.serverInvite.setUp"), "Down through the page should reach the invitation")
        TVTest.settle(1.5)
        TVTest.capture("01-show-invitation", in: self)
    }
}
