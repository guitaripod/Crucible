import XCTest

/// The phone's sidebar over Home, with real swipes, against the built-in demo: which swipes open it and which stay with
/// what is under the finger, how it shuts, where its rows go and that a folded heading stays folded; the card that
/// resumes what Home leads with, the first look, the shortcuts a free install finds locked, Crucible Server's card and
/// the guided setup behind it, and a phone on its side.
@MainActor
final class SidebarTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func enterDemo(_ extraEnvironment: [String: String] = [:], settles: Bool = true) -> XCUIApplication {
        let app = IOSTest.launch(extraEnvironment: extraEnvironment)
        let demo = IOSTest.element(app, "onboarding.demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 60), "Welcome never showed Try the demo")
        demo.tap()
        let start = IOSTest.element(app, "demo.intro.start")
        XCTAssertTrue(start.waitForExistence(timeout: 120), "the demo intro never appeared")
        start.tap()
        XCTAssertTrue(app.tabBars.buttons["Search"].waitForExistence(timeout: 30), "the tab bar never appeared")
        XCTAssertTrue(IOSTest.wait(for: start, "exists == false", timeout: 20), "the intro never closed")
        XCTAssertTrue(card(app, "hero").waitForExistence(timeout: 30), "Home never showed what it leads with")
        if settles { IOSTest.settle(2) }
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

    /// The sidebar's row `identifier`, with the list scrolled until it is on screen: a phone's panel holds Continue
    /// Watching and Crucible Pro above You, so You starts below the fold.
    private func reveal(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        let row = IOSTest.element(app, identifier)
        let list = IOSTest.element(app, "sidebar.list")
        for _ in 0..<6 where !(row.exists && row.isHittable) { list.swipeUp(velocity: .slow) }
        for _ in 0..<6 where !(row.exists && row.isHittable) { list.swipeDown(velocity: .slow) }
        return row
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
        reveal(app, "sidebar.you.watchlist").tap()
        XCTAssertTrue(app.navigationBars["Watchlist"].waitForExistence(timeout: 10), "the Watchlist row opens the watchlist")
        XCTAssertTrue(isShut(app), "following a row shuts the sidebar")

        drag(app, from: 0.3, to: 0.9, height: 0.6)
        IOSTest.settle(1)
        XCTAssertTrue(isShut(app), "a page behind the first has no sidebar")
        XCTAssertFalse(app.navigationBars["Watchlist"].buttons["sidebar.button"].exists, "nor its button")
        app.navigationBars["Watchlist"].buttons.firstMatch.tap()
        XCTAssertTrue(button.waitForExistence(timeout: 10), "going back lands on Home")

        button.tap()
        XCTAssertTrue(isOpen(app))
        reveal(app, "sidebar.section.you").tap()
        XCTAssertTrue(IOSTest.element(app, "sidebar.you.watchlist").waitForNonExistence(timeout: 5), "the You heading folds its rows away")
        IOSTest.capture("02-folded", in: self)
        drag(app, from: 0.6, to: 0.05, height: 0.5)
        XCTAssertTrue(isShut(app))
        button.tap()
        XCTAssertTrue(isOpen(app))
        XCTAssertFalse(IOSTest.element(app, "sidebar.you.watchlist").exists, "a folded heading stays folded")
        reveal(app, "sidebar.section.you").tap()
        XCTAssertTrue(IOSTest.element(app, "sidebar.you.watchlist").waitForExistence(timeout: 5), "and unfolds again")

        reveal(app, "sidebar.downloads").tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: 10), "the Downloads row shows the Downloads tab")
        XCTAssertTrue(isShut(app))
    }

    func testItOpensOverTheFirstScreenOfAnyTabAndMarksWhereTheViewerIs() {
        let app = enterDemo()
        app.tabBars.buttons["Library"].tap()
        IOSTest.settle(2)
        drag(app, from: 0.005, to: 0.7, height: 0.5)
        XCTAssertTrue(isOpen(app), "a swipe from the left edge opens the sidebar over Library")
        XCTAssertFalse(IOSTest.element(app, "sidebar.home").isSelected, "Home is not where the viewer is")
        IOSTest.settle(1)
        IOSTest.capture("12-over-library", in: self)
        drag(app, from: 0.6, to: 0.05, height: 0.5)
        XCTAssertTrue(isShut(app), "a swipe back shuts it")

        IOSTest.tab(app, "You").tap()
        let downloads = IOSTest.element(app, "you.downloads")
        for _ in 0..<6 where !downloads.isHittable { app.collectionViews.firstMatch.swipeUp() }
        downloads.tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: 10))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.navigationBars["You"].waitForExistence(timeout: 10))
        drag(app, from: 0.005, to: 0.7, height: 0.5)
        XCTAssertTrue(isOpen(app), "and over You")
        IOSTest.capture("13-over-you", in: self)
        reveal(app, "sidebar.you.watchlist").tap()
        XCTAssertTrue(app.navigationBars["Watchlist"].waitForExistence(timeout: 10), "a row opens its page on the tab in front")
        XCTAssertTrue(isShut(app))
        drag(app, from: 0.3, to: 0.9, height: 0.6)
        IOSTest.settle(1)
        XCTAssertTrue(isShut(app), "a page behind the first has no sidebar")
        XCTAssertFalse(app.navigationBars["Watchlist"].buttons["sidebar.button"].exists, "nor its button")
        app.navigationBars["Watchlist"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["You"].waitForExistence(timeout: 10), "going back lands on You")

        drag(app, from: 0.005, to: 0.7, height: 0.5)
        XCTAssertTrue(isOpen(app))
        reveal(app, "sidebar.home").tap()
        XCTAssertTrue(card(app, "hero").waitForExistence(timeout: 10), "its Home row goes Home")
        XCTAssertTrue(isShut(app))

        IOSTest.tab(app, "Search").tap()
        IOSTest.settle(2)
        drag(app, from: 0.005, to: 0.7, height: 0.5)
        XCTAssertTrue(isOpen(app), "and over Search")
        XCTAssertTrue(IOSTest.element(app, "sidebar.search").isSelected, "Search is marked as where the viewer is")
    }

    func testEveryTabsFirstScreenHasTheSidebarsButton() {
        let app = enterDemo()
        for title in ["Library", "Discover", "You", "Search"] {
            IOSTest.tab(app, title).tap()
            let button = app.navigationBars.buttons["sidebar.button"]
            XCTAssertTrue(button.waitForExistence(timeout: 10), "\(title) has the sidebar's button")
            XCTAssertTrue(button.isHittable, "where it can be pressed")
            IOSTest.settle(1)
            IOSTest.capture("14-bar-\(title.lowercased())", in: self)
            button.tap()
            XCTAssertTrue(isOpen(app), "and it opens the sidebar over \(title)")
            IOSTest.capture("14-button-\(title.lowercased())", in: self)
            drag(app, from: 0.6, to: 0.05, height: 0.5)
            XCTAssertTrue(isShut(app))
        }
    }

    func testTheCardOnTopResumesWhatHomeLeadsWith() {
        let app = enterDemo()
        IOSTest.element(app, "home.sidebar").tap()
        XCTAssertTrue(isOpen(app))
        let resume = IOSTest.element(app, "sidebar.resume")
        XCTAssertTrue(resume.waitForExistence(timeout: 5), "the sidebar leads with what Home leads with")
        XCTAssertFalse(resume.label.isEmpty, "the card says what it plays")
        IOSTest.settle(1.5)
        IOSTest.capture("03-resume", in: self)
        resume.tap()
        XCTAssertTrue(isShut(app), "following the card shuts the sidebar")
        XCTAssertTrue(card(app, "hero").waitForNonExistence(timeout: 20), "and plays the title over Home")
    }

    func testTheFirstLookShowsTheSidebarOnceAndLeavesHomeInReach() {
        let app = enterDemo(["CRUCIBLE_SIDEBAR_PEEK": "5"], settles: false)
        XCTAssertTrue(head(app).waitForExistence(timeout: 12), "Home's first rest shows the sidebar's edge")
        IOSTest.capture("04-peek", in: self)
        XCTAssertTrue(head(app).waitForNonExistence(timeout: 12), "and takes it away again by itself")
        XCTAssertTrue(card(app, "hero").isHittable, "Home is in reach after the look")
        IOSTest.tab(app, "Search").tap()
        IOSTest.tab(app, "Home").tap()
        IOSTest.settle(4)
        XCTAssertFalse(head(app).exists, "the look comes once")
    }

    func testAFreeInstallFindsTheShortcutsLockedAndProBehindThem() {
        let app = enterDemo()
        IOSTest.tab(app, "You").tap()
        let preview = IOSTest.element(app, "you.demoFreePreview")
        XCTAssertTrue(preview.waitForExistence(timeout: 20), "the demo offers Preview Free Version")
        preview.tap()
        IOSTest.tab(app, "Home").tap()
        let button = IOSTest.element(app, "home.sidebar")
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        XCTAssertTrue(isOpen(app))
        let watchlist = reveal(app, "sidebar.you.watchlist")
        XCTAssertTrue(watchlist.waitForExistence(timeout: 5))
        XCTAssertTrue(watchlist.label.contains("Crucible Pro"), "a locked shortcut says what unlocks it, and read \(watchlist.label)")
        IOSTest.settle(1)
        IOSTest.capture("05-locked", in: self)

        reveal(app, "sidebar.downloads").tap()
        XCTAssertTrue(app.navigationBars["Downloads"].waitForExistence(timeout: 10), "the places a tab already reaches stay free")
        IOSTest.tab(app, "Home").tap()
        button.tap()
        XCTAssertTrue(isOpen(app))
        reveal(app, "sidebar.you.watchlist").tap()
        XCTAssertTrue(IOSTest.element(app, "paywall.offer.annual").waitForExistence(timeout: 30), "a locked shortcut offers Crucible Pro")
        IOSTest.settle(1.5)
        IOSTest.capture("06-paywall", in: self)
        let named = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Sidebar Shortcuts'")).firstMatch
        XCTAssertTrue(named.waitForExistence(timeout: 5), "and the paywall names what was reached for")
        XCTAssertFalse(app.navigationBars["Watchlist"].exists, "without going where the row leads")
    }

    func testAFreeInstallFindsCrucibleProOnItsStageAndItOpensTheOffer() {
        let app = enterDemo()
        let button = IOSTest.element(app, "home.sidebar")
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        XCTAssertTrue(isOpen(app))
        XCTAssertFalse(IOSTest.element(app, "sidebar.crucible.pro").exists, "the demo has everything, so nothing is offered")
        drag(app, from: 0.6, to: 0.02, height: 0.5)
        XCTAssertTrue(isShut(app))

        IOSTest.tab(app, "You").tap()
        let preview = IOSTest.element(app, "you.demoFreePreview")
        XCTAssertTrue(preview.waitForExistence(timeout: 20), "the demo offers Preview Free Version")
        preview.tap()
        IOSTest.tab(app, "Home").tap()
        XCTAssertTrue(button.waitForExistence(timeout: 10))
        button.tap()
        XCTAssertTrue(isOpen(app))
        let stage = IOSTest.element(app, "sidebar.crucible.pro")
        XCTAssertTrue(stage.waitForExistence(timeout: 5), "a free install finds Crucible Pro on its stage under the places")
        XCTAssertTrue(stage.label.contains("Crucible Pro"), "the stage says what it sells, and read \(stage.label)")
        IOSTest.settle(2)
        IOSTest.capture("07-pro-stage", in: self)
        stage.tap()
        XCTAssertTrue(IOSTest.element(app, "paywall.offer.annual").waitForExistence(timeout: 30), "the stage opens the Crucible Pro sheet")
    }

    func testCrucibleServersCardInvitesAndOpensTheGuidedSetup() {
        let app = enterDemo(["CRUCIBLE_SIDEBAR_SERVER": "invite"])
        IOSTest.element(app, "home.sidebar").tap()
        XCTAssertTrue(isOpen(app))
        let invitation = IOSTest.element(app, "sidebar.crucibleServer.setup")
        for _ in 0..<4 where !(invitation.exists && invitation.isHittable) {
            IOSTest.element(app, "sidebar.list").swipeUp(velocity: .slow)
            IOSTest.settle(0.5)
        }
        IOSTest.element(app, "sidebar.list").swipeUp(velocity: .slow)
        XCTAssertTrue(invitation.isHittable, "the sidebar invites the Plex server's owner to set Crucible Server up")
        IOSTest.settle(1)
        IOSTest.capture("07-invitation", in: self)
        invitation.tap()
        XCTAssertTrue(isShut(app))

        let copy = IOSTest.element(app, "companionSetup.copy")
        XCTAssertTrue(copy.waitForExistence(timeout: 10), "the invitation opens the guided setup")
        IOSTest.settle(1)
        IOSTest.capture("08-setup", in: self)
        copy.tap()
        XCTAssertTrue(IOSTest.wait(for: copy, "label == 'Copied'", timeout: 3), "Copy says it copied")

        let code = IOSTest.element(app, "companionSetup.code")
        for _ in 0..<4 where !(code.exists && code.isHittable) {
            app.swipeUp(velocity: .slow)
            IOSTest.settle(0.5)
        }
        code.tap()
        code.typeText("kq7m2xrd1")
        XCTAssertEqual(code.value as? String, "KQ7M-2XRD-I", "the code reads as the terminal prints it, with a 1 taken for the I it is")
        code.typeText("abcdefghijklmnopq")
        let status = IOSTest.element(app, "companionSetup.pairStatus")
        XCTAssertTrue(status.waitForExistence(timeout: 15), "a whole code pairs by itself and says how it went")
        IOSTest.settle(6)
        XCTAssertTrue(status.isHittable, "the line that says so comes into view")
        XCTAssertFalse(status.label.isEmpty)
        IOSTest.capture("09-refused", in: self)
        XCTAssertTrue(IOSTest.element(app, "companionSetup.stuck").exists, "there is a way to say where it stopped")
    }

    func testSetupEndsByAskingHowItWent() {
        let app = enterDemo(["CRUCIBLE_WALK": "8:companionsetup=paired"])
        let hard = IOSTest.element(app, "companionSetup.feedback.hard")
        XCTAssertTrue(hard.waitForExistence(timeout: 30), "a paired setup asks how it went")
        XCTAssertFalse(IOSTest.element(app, "companionSetup.copy").exists, "the steps behind keep only their ticks")
        IOSTest.settle(1.5)
        IOSTest.capture("10-done", in: self)
        hard.tap()
        XCTAssertTrue(IOSTest.element(app, "companionSetup.feedback.more").waitForExistence(timeout: 5), "Hard offers a way to say what went wrong")
        XCTAssertFalse(hard.isHittable, "the answer takes the buttons' place")
        IOSTest.settle(1)
        IOSTest.capture("11-answered", in: self)
        XCTAssertTrue(IOSTest.element(app, "companionSetup.done").isHittable)
    }

    func testAPhoneOnItsSideKeepsTheSidebarAndTheServersCard() {
        let app = enterDemo(["CRUCIBLE_SIDEBAR_SERVER": "ready"])
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        let button = IOSTest.element(app, "home.sidebar")
        guard button.waitForExistence(timeout: 5) else {
            IOSTest.capture("12-landscape-system", in: self)
            return
        }
        XCTAssertFalse(app.tabBars.buttons["More"].exists, "a wide phone has no sixth tab to fold into More")
        button.tap()
        XCTAssertTrue(isOpen(app), "a phone on its side opens the same sidebar")
        XCTAssertTrue(IOSTest.element(app, "sidebar.resume").waitForExistence(timeout: 5))
        IOSTest.settle(1)
        IOSTest.capture("12-landscape", in: self)
        let server = IOSTest.element(app, "sidebar.crucibleServer")
        for _ in 0..<6 where !(server.exists && server.isHittable) {
            IOSTest.element(app, "sidebar.list").swipeUp(velocity: .slow)
            IOSTest.settle(0.5)
        }
        XCTAssertTrue(server.isHittable, "the paired server's card closes the list")
        IOSTest.element(app, "sidebar.list").swipeUp(velocity: .slow)
        IOSTest.settle(1)
        IOSTest.capture("13-landscape-server", in: self)
        drag(app, from: 0.4, to: 0.02, height: 0.5)
        XCTAssertTrue(isShut(app))
    }
}
