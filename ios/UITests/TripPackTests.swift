import XCTest

/// Pack for a Trip from Downloads, against the mock Plex server named in `CRUCIBLE_PHONE_MOCK`, where several films and episodes
/// are started, so a short trip is filled with what is in progress before anything else.
@MainActor
final class TripPackTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch(pro: String) throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        let app = IOSTest.launch(extraEnvironment: [
            "CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_TONIGHT": "any", "CRUCIBLE_PRO": pro,
        ])
        XCTAssertTrue(IOSTest.element(app, "home.tonight").waitForExistence(timeout: 90), "Home never appeared")
        return app
    }

    /// Opens Downloads and Pack for a Trip from wherever the screen puts it: the navigation bar, or the foot of a vertical bar.
    private func openPack(_ app: XCUIApplication) {
        let first = IOSTest.element(app, "downloads.pack")
        if !first.waitForExistence(timeout: 2) {
            IOSTest.tab(app, "You").tap()
            let downloads = IOSTest.element(app, "you.downloads")
            for _ in 0..<6 where !downloads.isHittable { app.collectionViews.firstMatch.swipeUp() }
            downloads.tap()
        }
        let item = IOSTest.element(app, "downloads.pack")
        let foot = IOSTest.element(app, "downloads.pack.foot")
        XCTAssertTrue(IOSTest.wait(for: item, "exists == true", timeout: 10) || foot.exists, "Downloads offers no Pack for a Trip")
        (item.exists ? item : foot).tap()
        XCTAssertTrue(IOSTest.element(app, "trip.length.3").waitForExistence(timeout: 30), "the trip lengths never appeared")
    }

    /// The pack's own button: under the list, or at the foot of a vertical bar while the footer steps aside.
    private func packButton(_ app: XCUIApplication) -> XCUIElement {
        let button = IOSTest.element(app, "trip.pack")
        return button.exists && button.isHittable ? button : IOSTest.element(app, "trip.pack.foot")
    }

    private func picks(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'trip.pick.'"))
    }

    private func summary(_ app: XCUIApplication) -> String {
        let cell = IOSTest.element(app, "trip.summary")
        return ([cell.label] + cell.staticTexts.allElementsBoundByIndex.map(\.label)).joined(separator: " ")
    }

    /// How many titles the summary says are packed, which counts the rows a short sheet has not drawn yet.
    private func packedCount(_ app: XCUIApplication) -> Int {
        let text = summary(app)
        guard let match = text.firstMatch(of: /(\d+) titles?/), let count = Int(match.1) else { return 0 }
        return count
    }

    /// Waits up to `timeout` for the summary's count to pass `count`.
    private func waitForMoreThan(_ count: Int, in app: XCUIApplication, timeout: TimeInterval = 5) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if packedCount(app) > count { return true }
            IOSTest.settle(0.25)
        }
        return false
    }

    func testAShortTripIsFilledWithWhatIsStartedAndPacksInOnePress() throws {
        let app = try launch(pro: "lifetime")
        openPack(app)
        IOSTest.element(app, "trip.length.3").tap()
        let first = picks(app).firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10), "three hours packed nothing")
        XCTAssertTrue(first.label.contains(" left · "), "a started title comes first: \(first.label)")
        let leading = first.label
        let packed = packedCount(app)
        XCTAssertGreaterThan(packed, 0, summary(app))
        XCTAssertTrue(summary(app).contains(" to watch"), summary(app))
        IOSTest.settle(1)
        IOSTest.capture("01-three-hours", in: self)

        first.swipeLeft()
        let leaveOut = app.buttons["Leave Out"]
        XCTAssertTrue(leaveOut.waitForExistence(timeout: 5), "a title has no Leave Out")
        leaveOut.tap()
        let replaced = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label != %@", leading), object: picks(app).firstMatch)
        XCTAssertEqual(XCTWaiter().wait(for: [replaced], timeout: 5), .completed, "the title stayed in the pack")
        XCTAssertGreaterThan(packedCount(app), 0, "the next in line took its place")

        IOSTest.element(app, "trip.length.12").tap()
        XCTAssertTrue(waitForMoreThan(packed, in: app), "twelve hours packed no more than three did: \(summary(app))")
        XCTAssertEqual(picks(app).firstMatch.label, leading, "a new length starts from everything again")
        IOSTest.settle(1)
        IOSTest.capture("02-twelve-hours", in: self)
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        XCTAssertTrue(IOSTest.element(app, "trip.summary").exists, "turning the device keeps the pack open")
        IOSTest.capture("02-twelve-hours-landscape", in: self)
        XCUIDevice.shared.orientation = .portrait
        IOSTest.settle(2)

        let pack = packButton(app)
        XCTAssertTrue(pack.exists, "no Pack button")
        XCTAssertTrue(pack.label.hasPrefix("Pack "), pack.label)
        pack.tap()
        XCTAssertTrue(IOSTest.element(app, "trip.length.3").waitForNonExistence(timeout: 10), "the sheet stayed after packing")
        let downloading = app.staticTexts["Downloading"]
        let ready = app.staticTexts["Ready to Watch"]
        XCTAssertTrue(downloading.waitForExistence(timeout: 10) || ready.exists, "Downloads shows nothing packed")
        IOSTest.settle(1)
        IOSTest.capture("03-packed", in: self)

        openPack(app)
        XCTAssertTrue(picks(app).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(picks(app).firstMatch.label.hasSuffix("In Downloads"), "a packed title shows as packed: \(picks(app).firstMatch.label)")
    }

    func testAFreeInstallIsOfferedProBeforeABatchDownload() throws {
        let app = try launch(pro: "free")
        openPack(app)
        XCTAssertTrue(picks(app).firstMatch.waitForExistence(timeout: 10), "nothing was packed")
        let pack = packButton(app)
        XCTAssertTrue(IOSTest.wait(for: pack, "isEnabled == true", timeout: 5), "no Pack button")
        pack.tap()
        XCTAssertTrue(IOSTest.element(app, "paywall.offer.annual").waitForExistence(timeout: 20), "a batch on a free install never offered Pro")
    }
}
