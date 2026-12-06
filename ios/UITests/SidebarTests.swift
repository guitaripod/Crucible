import XCTest

/// The phone's sidebar over Home, with real swipes, against the built-in demo: which swipes open it and which stay with
/// what is under the finger, how it shuts, where its rows go and that a folded heading stays folded.
@MainActor
final class SidebarTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func enterDemo() -> XCUIApplication {
        let app = IOSTest.launch()
        let demo = IOSTest.element(app, "onboarding.demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 60), "Welcome never showed Try the demo")
        demo.tap()
        let start = IOSTest.element(app, "demo.intro.start")
        XCTAssertTrue(start.waitForExistence(timeout: 120), "the demo intro never appeared")
        start.tap()
        XCTAssertTrue(app.tabBars.buttons["Search"].waitForExistence(timeout: 30), "the tab bar never appeared")
        XCTAssertTrue(IOSTest.wait(for: start, "exists == false", timeout: 20), "the intro never closed")
        XCTAssertTrue(card(app, "hero").waitForExistence(timeout: 30), "Home never showed what it leads with")
        IOSTest.settle(2)
        return app
    }

    private func card(_ app: XCUIApplication, _ bucket: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.card.\(bucket).")).firstMatch
    }

    private func head(_ app: XCUIApplication) -> XCUIElement {
        IOSTest.element(app, "sidebar.profile")
    }

    private func isOpen(_ app: XCUIApplication) -> Bool {
        head(app).waitForExistence(timeout: 3) && IOSTest.wait(for: head(app), "isHittable == true", timeout: 3)
    }

    private func isShut(_ app: XCUIApplication) -> Bool {
        head(app).waitForNonExistence(timeout: 3)
    }

    /// Drags a finger across the screen at `height`, both ends as shares of the screen.
    private func drag(_ app: XCUIApplication, from start: CGFloat, to end: CGFloat, height: CGFloat) {
        let window = app.windows.firstMatch
        let from = window.coordinate(withNormalizedOffset: CGVector(dx: start, dy: height))
        let to = window.coordinate(withNormalizedOffset: CGVector(dx: end, dy: height))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .fast, thenHoldForDuration: 0)
    }

    private func height(of element: XCUIElement, in app: XCUIApplication) -> CGFloat {
        element.frame.midY / app.windows.firstMatch.frame.height
    }

    func testASwipeFromTheEdgeOpensItAndASwipeBackShutsIt() {
        let app = enterDemo()
        XCTAssertTrue(isShut(app), "the sidebar starts out of sight")

        drag(app, from: 0.005, to: 0.7, height: 0.5)
        XCTAssertTrue(isOpen(app), "a swipe from the left edge opens the sidebar")
        XCTAssertTrue(IOSTest.element(app, "sidebar.home").isSelected, "Home is marked as where the viewer is")
        IOSTest.settle(1)
        IOSTest.capture("01-open", in: self)

        drag(app, from: 0.6, to: 0.05, height: 0.5)
        XCTAssertTrue(isShut(app), "a swipe back shuts it")
        XCTAssertTrue(card(app, "hero").isHittable, "Home is in reach again")

        drag(app, from: 0.005, to: 0.7, height: 0.5)
        XCTAssertTrue(isOpen(app), "it opens again")
        IOSTest.element(app, "sidebar.close").coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.5)).tap()
        XCTAssertTrue(isShut(app), "a tap beside it shuts it")

        IOSTest.element(app, "home.sidebar").tap()
        XCTAssertTrue(isOpen(app), "Home's sidebar button opens it")
        IOSTest.element(app, "sidebar.home").tap()
        XCTAssertTrue(isShut(app), "its Home row shuts it")
    }

    func testASwipeAcrossHomeOpensItUnlessSomethingThereScrollsBack() {
        let app = enterDemo()
        let hero = card(app, "hero")
        drag(app, from: 0.3, to: 0.9, height: height(of: hero, in: app))
        XCTAssertTrue(isOpen(app), "a swipe to the right across the hero opens the sidebar")
        drag(app, from: 0.6, to: 0.05, height: 0.5)
        XCTAssertTrue(isShut(app))

        let rail = card(app, "continueWatching")
        XCTAssertTrue(rail.waitForExistence(timeout: 10), "the demo has a Continue Watching rail")
        let railHeight = height(of: rail, in: app)
        let first = rail.identifier
        drag(app, from: 0.3, to: 0.9, height: railHeight)
        XCTAssertTrue(isOpen(app), "a rail at its start has nowhere to scroll back to, so the swipe is the sidebar's")
        drag(app, from: 0.6, to: 0.05, height: 0.5)
        XCTAssertTrue(isShut(app))

        drag(app, from: 0.9, to: 0.2, height: railHeight)
        IOSTest.settle(1)
        XCTAssertTrue(isShut(app), "a swipe to the left scrolls the rail and nothing else")
        XCTAssertFalse(IOSTest.element(app, first).isHittable, "the rail scrolled on from its first card")

        drag(app, from: 0.3, to: 0.9, height: railHeight)
        IOSTest.settle(1)
        XCTAssertTrue(isShut(app), "a rail that can scroll back keeps the swipe")
        XCTAssertTrue(IOSTest.wait(for: IOSTest.element(app, first), "isHittable == true", timeout: 5), "and scrolls back to its first card")

        app.swipeUp()
        IOSTest.settle(1)
        XCTAssertTrue(isShut(app), "scrolling Home never opens it")
    }

    func testItsRowsGoPlacesAndAFoldedHeadingStaysFolded() {
        let app = enterDemo()
        let button = IOSTest.element(app, "home.sidebar")
        button.tap()
        XCTAssertTrue(isOpen(app))
        IOSTest.element(app, "sidebar.you.watchlist").tap()
        XCTAssertTrue(app.navigationBars["Watchlist"].waitForExistence(timeout: 10), "the Watchlist row opens the watchlist")
        XCTAssertTrue(isShut(app), "following a row shuts the sidebar")

        drag(app, from: 0.3, to: 0.9, height: 0.6)
        IOSTest.settle(1)
        XCTAssertTrue(isShut(app), "only Home itself has the sidebar")
        app.navigationBars["Watchlist"].buttons.firstMatch.tap()
        XCTAssertTrue(button.waitForExistence(timeout: 10), "going back lands on Home")

        button.tap()
        XCTAssertTrue(isOpen(app))
        IOSTest.element(app, "sidebar.section.you").tap()
        XCTAssertTrue(IOSTest.element(app, "sidebar.you.watchlist").waitForNonExistence(timeout: 5), "the You heading folds its rows away")
        IOSTest.capture("02-folded", in: self)
        drag(app, from: 0.6, to: 0.05, height: 0.5)
        XCTAssertTrue(isShut(app))
        button.tap()
        XCTAssertTrue(isOpen(app))
        XCTAssertFalse(IOSTest.element(app, "sidebar.you.watchlist").exists, "a folded heading stays folded")
        IOSTest.element(app, "sidebar.section.you").tap()
        XCTAssertTrue(IOSTest.element(app, "sidebar.you.watchlist").waitForExistence(timeout: 5), "and unfolds again")

        IOSTest.element(app, "sidebar.downloads").tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: 10), "the Downloads row shows the Downloads tab")
        XCTAssertTrue(isShut(app))
    }
}
