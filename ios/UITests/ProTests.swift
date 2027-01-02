import XCTest

/// Drives the Crucible Pro paywall of the iPhone app with the scripted store (`CRUCIBLE_PRO=free`): the demo is the way in that needs
/// no server, and its tour offers the paywall one tap away.
@MainActor
final class ProTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        IOSTest.element(app, identifier)
    }

    private func openPaywall() -> XCUIApplication {
        let app = openTourProRow(extraEnvironment: [:])
        element(app, "demo.pro").tap()
        XCTAssertTrue(element(app, "paywall.offer.annual").waitForExistence(timeout: 30), "the paywall never showed its plans")
        IOSTest.settle(1)
        return app
    }

    /// Enters the demo and navigates to the tour's Crucible Pro row, leaving it untapped.
    private func openTourProRow(extraEnvironment: [String: String]) -> XCUIApplication {
        let app = IOSTest.launch(extraEnvironment: extraEnvironment)
        let demo = element(app, "onboarding.demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 60), "Welcome never showed Try the demo")
        demo.tap()
        let start = element(app, "demo.intro.start")
        XCTAssertTrue(start.waitForExistence(timeout: 120), "the demo intro never appeared")
        start.tap()
        let you = app.tabBars.buttons["You"]
        XCTAssertTrue(you.waitForExistence(timeout: 30), "the tab bar never appeared")
        you.tap()
        let tour = element(app, "you.demo")
        XCTAssertTrue(tour.waitForExistence(timeout: 20), "the You tab has no Demo row")
        tour.tap()
        XCTAssertTrue(app.navigationBars["Demo tour"].waitForExistence(timeout: 20), "the Demo row opens the tour")
        let pro = element(app, "demo.pro")
        scrollTo(pro, in: app)
        XCTAssertTrue(pro.exists, "the tour has no Crucible Pro row")
        return app
    }

    /// The tour's Crucible Pro row stands under every step, so it is not on screen until the list is scrolled down.
    private func scrollTo(_ row: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<6 where !row.exists || !row.isHittable {
            app.collectionViews.firstMatch.swipeUp()
            IOSTest.settle(0.5)
        }
    }

    func testSelectingAnOfferCardChangesTheSelectionTheButtonAndTheDisclosure() {
        let app = openPaywall()
        let lifetime = element(app, "paywall.offer.lifetime")
        let annual = element(app, "paywall.offer.annual")
        let buy = element(app, "paywall.buy")
        let disclosure = element(app, "paywall.disclosure")
        IOSTest.capture("01-lifetime-preselected", in: self)

        XCTAssertTrue(lifetime.isSelected, "the lifetime offer starts selected")
        XCTAssertFalse(annual.isSelected)
        XCTAssertEqual(buy.label, "Unlock for $39.99")
        XCTAssertFalse(disclosure.exists, "a lifetime purchase has no renewal terms")

        annual.tap()
        XCTAssertTrue(IOSTest.wait(for: annual, "isSelected == true", timeout: 5), "tapping the annual card must select it")
        IOSTest.capture("02-annual-selected", in: self)
        XCTAssertFalse(lifetime.isSelected, "selecting annual deselects lifetime")
        XCTAssertEqual(buy.label, "Start 14-day free trial")
        XCTAssertTrue(disclosure.waitForExistence(timeout: 5), "the annual offer shows its renewal terms")
        XCTAssertTrue(disclosure.label.contains("14-day free trial"), disclosure.label)
        XCTAssertTrue(disclosure.label.contains("renews automatically"), disclosure.label)

        let monthly = element(app, "paywall.offer.monthly")
        monthly.tap()
        XCTAssertTrue(IOSTest.wait(for: monthly, "isSelected == true", timeout: 5), "tapping the monthly card must select it")
        XCTAssertEqual(buy.label, "Subscribe for $2.99 a month")
        XCTAssertTrue(disclosure.label.contains("charged $2.99 per month"), disclosure.label)
        IOSTest.capture("03-monthly-selected", in: self)

        lifetime.tap()
        XCTAssertTrue(IOSTest.wait(for: lifetime, "isSelected == true", timeout: 5), "tapping the lifetime card must select it again")
        XCTAssertFalse(annual.isSelected)
        XCTAssertEqual(buy.label, "Unlock for $39.99")
        XCTAssertTrue(IOSTest.wait(for: disclosure, "exists == false", timeout: 5), "the renewal terms go away with the subscriptions")
        IOSTest.capture("04-lifetime-selected-again", in: self)
    }

    func testAProOwnerSeesTheProStatusScreenInsteadOfThePaywallFromTheDemoTour() {
        let app = openTourProRow(extraEnvironment: ["CRUCIBLE_PRO": "lifetime"])
        element(app, "demo.pro").tap()

        let status = app.navigationBars["Crucible Pro"]
        XCTAssertTrue(status.waitForExistence(timeout: 20), "a Pro owner tapping See Crucible Pro must land on the Crucible Pro screen")
        let restore = app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "Restore Purchases")).firstMatch
        XCTAssertTrue(IOSTest.reach(restore, in: app), "the Crucible Pro screen has no Restore Purchases row")
        IOSTest.settle(3)
        XCTAssertFalse(element(app, "paywall.offer.annual").exists, "a Pro owner must not see the paywall")
        XCTAssertFalse(element(app, "paywall.offer.lifetime").exists, "a Pro owner must not see the paywall")
        XCTAssertTrue(status.exists, "the Crucible Pro screen must stay up")
        IOSTest.capture("01-pro-status-from-the-tour", in: self)
    }
}
