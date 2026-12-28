import XCTest

/// Tonight I have on Home, against the mock Plex server named in `CRUCIBLE_PHONE_MOCK` (`tv.sh mock-up` prints it), whose
/// Continue Watching leaves 17, 72, 7 and 47 minutes and whose Up Next episodes run 45, 52, 56 and 26 minutes. Every launch puts
/// the mock's library back as seeded first: a player test before it leaves its titles elsewhere, and the minutes then differ.
@MainActor
final class TonightTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    /// A failed test stops where it stands, so the screen is turned back here and not at the end of the one that turned it.
    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        if let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"], let url = URL(string: mock + "/mock/env?reset=1") {
            _ = Self.fetch(url)
        }
    }

    private func launch(mockSettings: String = "", tonight: String = "any") throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        if let url = URL(string: mock + "/mock/reset") { _ = Self.fetch(url) }
        if let url = URL(string: mock + "/mock/env?reset=1" + mockSettings) { _ = Self.fetch(url) }
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_TONIGHT": tonight])
        if !IOSTest.element(app, "home.tonight").waitForExistence(timeout: 90) { IOSTest.capture("launch", in: self) }
        XCTAssertTrue(IOSTest.element(app, "home.tonight").exists, "Home never showed Tonight I have")
        return app
    }

    private func card(_ app: XCUIApplication, _ bucket: String, _ id: String) -> XCUIElement {
        IOSTest.element(app, "home.card.\(bucket).\(id)")
    }

    func testTonightIHaveKeepsOnlyWhatFinishesInTime() throws {
        let app = try launch()
        XCTAssertTrue(card(app, "hero", "4012").waitForExistence(timeout: 30), "the episode with 17 minutes left leads Home")
        XCTAssertTrue(card(app, "continueWatching", "1002").waitForExistence(timeout: 10), "the film with 72 minutes left is on Home")
        IOSTest.settle(1)
        IOSTest.capture("01-any-length", in: self)

        IOSTest.element(app, "chip.halfHour").tap()
        XCTAssertTrue(card(app, "continueWatching", "1002").waitForNonExistence(timeout: 5), "72 minutes left does not fit half an hour")
        XCTAssertFalse(card(app, "continueWatching", "4087").exists, "47 minutes left does not fit half an hour")
        XCTAssertTrue(card(app, "continueWatching", "4095").exists, "7 minutes left fits")
        XCTAssertTrue(card(app, "hero", "4012").exists, "the hero still fits")
        XCTAssertTrue(
            app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Everything here ends by'")).firstMatch.exists,
            "the row says when everything left ends"
        )
        XCTAssertTrue(IOSTest.element(app, "chip.halfHour").isSelected, "the chosen time reads as selected")
        IOSTest.settle(1)
        IOSTest.capture("02-half-hour", in: self)

        app.swipeUp()
        XCTAssertTrue(card(app, "upNext", "4096").waitForExistence(timeout: 5), "a 26-minute episode fits")
        XCTAssertFalse(card(app, "upNext", "4038").exists, "a 45-minute episode does not fit")
        IOSTest.capture("03-half-hour-up-next", in: self)
        app.swipeDown()

        let relaunched = try launch(tonight: "halfHour")
        XCTAssertTrue(card(relaunched, "hero", "4012").waitForExistence(timeout: 30))
        XCTAssertFalse(card(relaunched, "continueWatching", "1002").exists, "the budget holds for the rest of the night")
        IOSTest.element(relaunched, "chip.any").tap()
        XCTAssertTrue(card(relaunched, "continueWatching", "1002").waitForExistence(timeout: 5), "Any length brings every title back")
    }

    func testABudgetThatLeavesNothingOffersEverythingBack() throws {
        let app = try launch(mockSettings: "&MOCK_HOME_LONG_ONLY=1", tonight: "hour")
        let message = IOSTest.element(app, "home.nothingFits")
        XCTAssertTrue(message.waitForExistence(timeout: 30), "an hour fits nothing on a Home of long films")
        XCTAssertTrue(app.staticTexts["Nothing Here Fits in 1 hour"].exists)
        XCTAssertFalse(app.staticTexts["Nothing Here Yet"].exists, "Home is not called empty when the budget set everything aside")
        IOSTest.settle(1)
        IOSTest.capture("04-nothing-fits", in: self)

        IOSTest.element(app, "chip.twoHours").tap()
        XCTAssertTrue(message.waitForNonExistence(timeout: 5), "two hours fits the 72 minutes left of Deep Field")
        XCTAssertTrue(card(app, "hero", "1002").waitForExistence(timeout: 5))
        IOSTest.capture("05-two-hours", in: self)

        IOSTest.element(app, "chip.halfHour").tap()
        XCTAssertTrue(message.waitForExistence(timeout: 5))
        app.buttons["Show Everything"].tap()
        XCTAssertTrue(card(app, "hero", "1002").waitForExistence(timeout: 5), "Show Everything drops the budget")
        XCTAssertTrue(IOSTest.element(app, "chip.any").isSelected)
    }

    func testEveryChoiceShowsWholeInBothOrientations() throws {
        let app = try launch(tonight: "halfHour")
        XCTAssertTrue(card(app, "hero", "4012").waitForExistence(timeout: 30))
        for (name, orientation) in [("portrait", UIDeviceOrientation.portrait), ("landscape", .landscapeLeft)] {
            XCUIDevice.shared.orientation = orientation
            IOSTest.settle(2)
            assertChipsFit(app, name)
            IOSTest.capture("06-\(name)", in: self)
        }
    }

    /// Every chip sits inside the window, beside the next one rather than over it, and can be tapped.
    private func assertChipsFit(_ app: XCUIApplication, _ orientation: String, file: StaticString = #filePath, line: UInt = #line) {
        let window = app.windows.firstMatch.frame
        let frames = ["any", "halfHour", "hour", "twoHours"].map { IOSTest.element(app, "chip.\($0)") }.map { chip in
            XCTAssertTrue(chip.isHittable, "\(chip.identifier) can be tapped in \(orientation)", file: file, line: line)
            return chip.frame
        }
        for frame in frames {
            XCTAssertTrue(window.contains(frame), "\(frame) lies inside \(window) in \(orientation)", file: file, line: line)
            XCTAssertGreaterThanOrEqual(frame.height, 34, "chips keep a tappable height in \(orientation)", file: file, line: line)
        }
        for (left, right) in zip(frames, frames.dropFirst()) {
            XCTAssertLessThanOrEqual(left.maxX, right.minX + 0.5, "chips do not overlap in \(orientation)", file: file, line: line)
        }
    }

    /// Reads `url` off the main thread, which a synchronous load on it would block.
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
