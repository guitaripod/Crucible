import XCTest

/// Shared launch, waiting and capture helpers for the iPhone UI tests.
@MainActor
enum IOSTest {
    private static let servers: Set = ["CRUCIBLE_PHONE_MOCK", "CRUCIBLE_PLEXTV"]

    /// The mock Plex server `ios.sh test` was told of, for a launch that begins signed in there.
    static var mock: [String: String] { ProcessInfo.processInfo.environment.filter { servers.contains($0.key) } }

    /// A viewer without Pro who has one answer of Crucible's AI to spend, given by a scripted model.
    static let aTasteOfSceneSearch = ["CRUCIBLE_PRO": "free", "CRUCIBLE_TASTE": "fresh", "CRUCIBLE_BRAIN": "ok", "CRUCIBLE_BRAIN_DELAY_MS": "500"]

    /// Launches the app signed in to the mock Plex server, which starts anew, and waits for Home.
    static func launchAtHome(_ extraEnvironment: [String: String] = [:], opening link: URL? = nil) async throws -> (app: XCUIApplication, mock: MockPlex) {
        guard let server = MockPlex() else { throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK") }
        try await server.startsAnew()
        let app = launch(extraEnvironment: mock.merging(["CRUCIBLE_PRO": "lifetime"]) { _, own in own }.merging(extraEnvironment) { _, own in own }, opening: link)
        if link == nil {
            XCTAssertTrue(tab(app, "Home").waitForExistence(timeout: 90), "the main UI never appeared")
            settle(3)
        }
        return (app, server)
    }

    /// Launches the app as a new install with the scripted free store: `CRUCIBLE_UITEST=1`, `CRUCIBLE_FRESH=1` and `CRUCIBLE_PRO=free`, plus every `CRUCIBLE_*` variable `ios.sh test` handed over as a `TEST_RUNNER_*` variable, except the mock servers: an app that is told of one is signed in there and shows no welcome, so a test names it itself in `extraEnvironment`, which wins over all of them. With a `link`, that link is what starts the app.
    static func launch(fresh: Bool = true, extraEnvironment: [String: String] = [:], arguments: [String] = [], opening link: URL? = nil) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments += arguments
        app.launchEnvironment["CRUCIBLE_UITEST"] = "1"
        app.launchEnvironment["CRUCIBLE_PRO"] = "free"
        if fresh { app.launchEnvironment["CRUCIBLE_FRESH"] = "1" }
        for (key, value) in ProcessInfo.processInfo.environment where (key.hasPrefix("CRUCIBLE_") && !servers.contains(key)) || key == "TZ" {
            app.launchEnvironment[key] = value
        }
        app.launchEnvironment.merge(extraEnvironment) { _, new in new }
        standThePhoneUp()
        if let link { app.open(link) } else { app.launch() }
        return app
    }

    /// Turns an iPhone upright before a launch: a test that played a film leaves it on its side for the next one, where a large phone has a sidebar in place of the tab bar.
    private static func standThePhoneUp() {
        guard UIDevice.current.userInterfaceIdiom == .phone, XCUIDevice.shared.orientation != .portrait else { return }
        XCUIDevice.shared.orientation = .portrait
    }

    /// The tab bar button named `name`. After a scroll iOS 26 collapses the tab bar to the selected tab, whose button then reads
    /// "Collapsed"; tapping it brings the other tabs back.
    static func tab(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        let button = app.tabBars.buttons[name]
        if button.waitForExistence(timeout: 5) { return button }
        if UIDevice.current.userInterfaceIdiom == .phone, !app.tabBars.firstMatch.exists { unfoldBar(app) }
        if button.exists { return button }
        let collapsed = app.tabBars.buttons.matching(NSPredicate(format: "value CONTAINS 'Collapsed'")).firstMatch
        if collapsed.exists {
            collapsed.tap()
            if button.waitForExistence(timeout: 5) { return button }
        }
        if let row = sidebarRow(app, name) { return row }
        let anywhere = app.buttons.matching(identifier: name).firstMatch
        turnPages(app, toward: anywhere)
        return anywhere
    }

    /// Scrolls the page up. A bar that folded on the way down is missing from what a test reads once a sheet has been over it
    /// (iOS 27.2), and unfolds again on the way up.
    private static func unfoldBar(_ app: XCUIApplication) {
        app.swipeDown()
        settle(1)
    }

    /// The tab's row in the sidebar of an iPad or an open iPhone Duo while that is open, where You goes by the name of its page.
    private static func sidebarRow(_ app: XCUIApplication, _ name: String) -> XCUIElement? {
        let label = name == "You" ? "Profile & Settings" : name
        let row = app.cells.containing(NSPredicate(format: "label == %@", label)).firstMatch
        return row.exists && row.isHittable ? row : nil
    }

    /// A top tab bar too narrow for every tab shows them a page at a time, and a tab on the next page sits under or past the Next Page
    /// chevron, so a tap there turns the page instead of choosing the tab.
    private static func turnPages(_ app: XCUIApplication, toward button: XCUIElement) {
        let next = app.buttons["Next Page"]
        for _ in 0..<3 where !button.exists && next.exists {
            next.tap()
            settle(0.5)
        }
        for _ in 0..<3 where button.exists && next.exists && button.frame.maxX > next.frame.minX {
            next.tap()
            settle(0.5)
        }
    }

    static func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    /// How far up from the screen's bottom the tab bar and its floating Search button reach; a press there lands on them.
    private static let barHeight: CGFloat = 130

    /// Swipes the screen in front until `element` can be touched, for a row further along than a screen shows at first; returns whether it got there.
    /// A list keeps no row it does not show, so one that was scrolled past is looked for `upward`.
    static func reach(_ element: XCUIElement, in app: XCUIApplication, upward: Bool = false, limit: Int = 10) -> Bool {
        _ = element.waitForExistence(timeout: 5)
        for _ in 0..<limit where !(element.exists && element.isHittable && element.frame.midY < app.frame.maxY - barHeight) {
            if upward { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
            settle(0.6)
        }
        return element.exists && element.isHittable
    }

    /// Attaches a full-screen screenshot named `name` that `ios.sh test` exports to `ios/out/ui/<test>/<name>.png`.
    static func capture(_ name: String, in test: XCTestCase) {
        let attachment = XCTAttachment(image: upright(activeScreen.screenshot().image))
        attachment.name = name
        attachment.lifetime = .keepAlways
        test.add(attachment)
    }

    /// The screen the app is on: an iPhone Duo's main screen is its outer one, and asking for a picture of it while the phone is open ends the test.
    private static var activeScreen: XCUIScreen {
        guard UIDevice.current.userInterfaceIdiom == .phone, XCUIScreen.screens.count > 1 else { return .main }
        let window = XCUIApplication().windows.firstMatch.frame
        return min(window.width, window.height) > 600 ? XCUIScreen.screens[1] : .main
    }

    /// The simulator's screenshot is always in the panel's portrait orientation; a rotated iPad is turned back so the capture reads the way
    /// the screen did.
    private static func upright(_ image: UIImage) -> UIImage {
        let orientation: UIImage.Orientation
        switch XCUIDevice.shared.orientation {
        case .landscapeLeft: orientation = .left
        case .landscapeRight: orientation = .right
        case .portraitUpsideDown: orientation = .down
        default: return image
        }
        guard let cgImage = image.cgImage else { return image }
        let turned = UIImage(cgImage: cgImage, scale: image.scale, orientation: orientation)
        let format = UIGraphicsImageRendererFormat()
        format.scale = image.scale
        return UIGraphicsImageRenderer(size: turned.size, format: format).image { _ in turned.draw(at: .zero) }
    }

    /// Gives the screen `seconds` to come to rest. The pause ends on another queue, because a test that is `async` holds the main
    /// one while it waits, and would sit out the whole timeout.
    static func settle(_ seconds: TimeInterval = 1.0) {
        let pause = XCTestExpectation(description: "settle \(seconds)s")
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) { pause.fulfill() }
        XCTWaiter().wait(for: [pause], timeout: seconds + 5)
    }

    /// Waits until `predicate` holds for `element`; returns whether it did within `timeout`.
    @discardableResult
    static func wait(for element: XCUIElement, _ predicate: String, timeout: TimeInterval = 20) -> Bool {
        let expectation = XCTNSPredicateExpectation(predicate: NSPredicate(format: predicate), object: element)
        return XCTWaiter().wait(for: [expectation], timeout: timeout) == .completed
    }
}

/// Opening a show's page on the mock server, playing from it and leaving the player, on iPhone and iPad.
@MainActor
enum PhonePlayer {
    /// Searches for the show named `show` and opens its page.
    static func openShow(_ app: XCUIApplication, _ show: String) {
        open(app, show, until: primary(app))
    }

    /// Searches for the film named `film` and opens its page, whose button plays it or goes on with it.
    static func openFilm(_ app: XCUIApplication, _ film: String) {
        open(app, film, until: playFilm(app))
    }

    static func playFilm(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == 'Play' OR label BEGINSWITH 'Play ' OR label BEGINSWITH 'Resume' OR label BEGINSWITH 'Continue'")).firstMatch
    }

    /// An upright iPad folds the search field into a button of the bar. The result is tapped at its picture, as the best one has buttons of
    /// its own in the middle.
    private static func open(_ app: XCUIApplication, _ title: String, until opened: XCUIElement) {
        let search = IOSTest.tab(app, "Search")
        XCTAssertTrue(search.waitForExistence(timeout: 90))
        let field = app.searchFields.firstMatch
        for _ in 0..<3 where !field.exists {
            search.tap()
            guard !field.waitForExistence(timeout: 5) else { break }
            let folded = app.navigationBars["Search"].buttons["Search"]
            if folded.exists { folded.tap() }
            _ = field.waitForExistence(timeout: 5)
        }
        field.tap()
        field.typeText(title)
        let result = app.cells.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "search found no \(title)")
        result.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).tap()
        XCTAssertTrue(opened.waitForExistence(timeout: 60), "the page of \(title) never opened")
        IOSTest.settle(2)
    }

    static func primary(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Continue' OR label BEGINSWITH 'Resume' OR label BEGINSWITH 'Play S'")).firstMatch
    }

    static func playFromThePage(_ app: XCUIApplication) {
        pressPlay(app)
        XCTAssertTrue(IOSTest.wait(for: primary(app), "hittable == false", timeout: 40), "the player never opened")
    }

    static func pressPlay(_ app: XCUIApplication) {
        let play = primary(app)
        XCTAssertTrue(play.waitForExistence(timeout: 30), "the page has nothing to play")
        for _ in 0..<6 where !play.isHittable { app.swipeDown() }
        play.tap()
    }

    /// Shows the player's controls with a tap clear of its buttons and taps its close button where it stands, until it has gone.
    static func close(_ app: XCUIApplication) {
        let close = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'Done', 'Dismiss'} OR identifier IN {'Close', 'Done'}")).firstMatch
        for _ in 0..<4 {
            if !close.isHittable {
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
                _ = IOSTest.wait(for: close, "hittable == true", timeout: 2)
            }
            guard close.exists else { continue }
            let frame = close.frame
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
            if IOSTest.wait(for: close, "exists == false", timeout: 3) { return }
        }
        XCTFail("the player's close button never closed it")
    }

    /// Scrolls the player's open menu towards its top from a heading in it, which unlike a row opens nothing under the finger. On an iPhone
    /// held sideways the menu opens at its lower end.
    static func scrollMenuUp(_ app: XCUIApplication) {
        let heading = app.staticTexts["Eye Comfort"].firstMatch
        guard heading.exists, heading.isHittable else { return }
        let start = heading.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.02, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 45)), withVelocity: .fast, thenHoldForDuration: 0)
        IOSTest.settle(0.5)
    }
}

extension MockPlex {
    func assertPlays(_ ratingKey: String, file: StaticString = #filePath, line: UInt = #line) async throws {
        let plays = try await waits(untilAsked: "/:/timeline", "ratingKey=\(ratingKey)")
        XCTAssertTrue(plays, "\(ratingKey) never played", file: file, line: line)
    }
}
