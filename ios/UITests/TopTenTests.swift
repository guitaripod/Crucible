import XCTest

/// Top 10 on Your Server on Home, against the mock Plex server named in `CRUCIBLE_PHONE_MOCK`. With `MOCK_HOUSEHOLD=1` three
/// more people watch: The Salt Road holds first place, Halcyon rises three places to second, Meridian falls one to third, and
/// Low Tide is new at sixth. Without it the server has one viewer, and the row stays off Home.
@MainActor
final class TopTenTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        if let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"], let url = URL(string: mock + "/mock/env?reset=1") {
            _ = Self.fetch(url)
        }
    }

    private func launch(mockSettings: String = "") throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        if let url = URL(string: mock + "/mock/env?reset=1" + mockSettings) { _ = Self.fetch(url) }
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_TONIGHT": "any"])
        if !IOSTest.element(app, "home.tonight").waitForExistence(timeout: 90) { IOSTest.capture("launch", in: self) }
        XCTAssertTrue(IOSTest.element(app, "home.tonight").exists, "Home never showed Tonight I have")
        return app
    }

    /// Where Home's content stops being visible: the top of a tab bar along the bottom of the screen (iPhone), or the bottom of
    /// the window where the tab bar sits at the top (iPad).
    private func visibleBottom(_ app: XCUIApplication) -> CGFloat {
        let window = app.windows.firstMatch.frame
        let bar = app.tabBars.firstMatch
        guard bar.exists, bar.frame.minY > window.midY else { return window.maxY }
        return bar.frame.minY
    }

    /// Scrolls Home a third of the screen at a time until `element` stands whole above the tab bar; whether it got there.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication) -> Bool {
        for _ in 0..<12 {
            if element.exists, element.frame.minY > 0, element.frame.maxY <= visibleBottom(app) { return true }
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.7))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.4)))
        }
        return element.exists && element.frame.maxY <= visibleBottom(app)
    }

    /// The card at `rank`: the element VoiceOver reads, inside the cell that carries the identifier.
    private func card(_ app: XCUIApplication, _ rank: Int) -> XCUIElement {
        IOSTest.element(app, "home.top10.\(rank)").descendants(matching: .button).firstMatch
    }

    func testTheHouseholdsWeekIsRankedWithEachTitlesMove() throws {
        let app = try launch(mockSettings: "&MOCK_HOUSEHOLD=1")
        let first = card(app, 1)
        if !reveal(first, in: app) { IOSTest.capture("not-revealed", in: self) }
        XCTAssertTrue(first.exists && first.frame.maxY <= visibleBottom(app), "Home shows the Top 10 once more than one person watched")
        XCTAssertTrue(app.staticTexts["Top 10 on Marcus-PC"].exists, "the row is named after the server")
        XCTAssertTrue(first.label.hasPrefix("Number 1, The Salt Road"), first.label)
        XCTAssertTrue(first.label.contains("4 people"), first.label)
        XCTAssertTrue(first.label.hasSuffix("Same place as last week"), first.label)
        let second = card(app, 2)
        XCTAssertTrue(second.label.hasPrefix("Number 2, Halcyon") && second.label.hasSuffix("Up 3 places"), second.label)
        IOSTest.settle(1)
        IOSTest.capture("01-top-ten", in: self)

        let third = card(app, 3)
        XCTAssertTrue(third.label.hasPrefix("Number 3, Meridian") && third.label.hasSuffix("Down 1 place"), third.label)
        let sixth = card(app, 6)
        for _ in 0..<4 where !(sixth.exists && sixth.isHittable) { first.swipeLeft() }
        XCTAssertTrue(sixth.label.hasPrefix("Number 6, Low Tide") && sixth.label.hasSuffix("New this week"), sixth.label)
        IOSTest.capture("02-top-ten-scrolled", in: self)

        sixth.tap()
        XCTAssertTrue(sixth.waitForNonExistence(timeout: 10), "the title's page replaced Home")
        IOSTest.settle(1)
        IOSTest.capture("03-opened", in: self)
        let heading = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH 'Low Tide'")).firstMatch
        XCTAssertTrue(heading.waitForExistence(timeout: 10), "the title's own page opened")
    }

    func testAServerWithOneViewerShowsNoTopTen() throws {
        let app = try launch()
        let recent = app.staticTexts["Recently Added"]
        XCTAssertTrue(reveal(recent, in: app), "Home reached the row after which a Top 10 would show")
        app.swipeUp()
        app.swipeUp()
        XCTAssertFalse(IOSTest.element(app, "home.top10.1").exists, "a board of one person's plays is not shown")
        XCTAssertFalse(app.staticTexts["Top 10 on Marcus-PC"].exists)
    }

    private nonisolated static func fetch(_ url: URL) -> Data? {
        final class Box: @unchecked Sendable { var data: Data? }
        let box = Box()
        let done = DispatchSemaphore(value: 0)
        URLSession.shared.dataTask(with: url) { data, _, _ in
            box.data = data
            done.signal()
        }.resume()
        _ = done.wait(timeout: .now() + 10)
        return box.data
    }
}
