import XCTest

/// Channels made from the library, on the iPhone and the iPad against the mock server: the guide fills with them, one plays from
/// the minute it is at, its title is watched from the start, a channel is removed and brought back, and a show becomes one.
/// It runs only when `CRUCIBLE_PHONE_MOCK` names the running mock (`tv.sh mock-up` prints it).
@MainActor
final class LibraryChannelsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func launch(_ store: [String: String] = ["CRUCIBLE_PRO": "lifetime"]) throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        _ = URL(string: mock + "/mock/reset").flatMap { try? Data(contentsOf: $0) }
        return IOSTest.launch(extraEnvironment: ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock].merging(store) { _, new in new })
    }

    private func labelled(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    /// The channel called `name` at the left of its row, locked or not, and not the strip over the guide, which names one too.
    private func channel(_ app: XCUIApplication, _ name: String) -> XCUIElement {
        IOSTest.element(app, "livetv.guide").descendants(matching: .any).matching(NSPredicate(format: "label IN %@", [name, "\(name), locked"])).firstMatch
    }

    private func programs(_ app: XCUIApplication) -> XCUIElementQuery {
        app.descendants(matching: .any).matching(identifier: "livetv.program")
    }

    /// Opens the guide from You and narrows it to the library's channels.
    private func openLibraryChannels(_ app: XCUIApplication) {
        let you = IOSTest.tab(app, "You")
        XCTAssertTrue(you.waitForExistence(timeout: 60), "the tab bar never appeared")
        you.tap()
        let row = IOSTest.element(app, "you.liveTV")
        XCTAssertTrue(row.waitForExistence(timeout: 20), "You offers Live TV")
        row.tap()
        let filter = IOSTest.element(app, "livetv.filter")
        XCTAssertTrue(filter.waitForExistence(timeout: 20), "the guide opens")
        filter.tap()
        let source = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Your Library'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 20), "the library is a source to filter by")
        source.tap()
        XCTAssertTrue(channel(app, "2010s Movies").waitForExistence(timeout: 30), "a decade is a channel")
        XCTAssertTrue(IOSTest.wait(for: programs(app).firstMatch, "exists == true", timeout: 30), "the channels have airings")
        IOSTest.settle(2)
    }

    private func showControls(_ app: XCUIApplication, reaching button: XCUIElement) {
        for _ in 0..<4 where !button.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            IOSTest.settle(0.8)
        }
    }

    func testAChannelPlaysFromWhereItIsAndItsTitleFromTheStart() throws {
        let app = try launch()
        openLibraryChannels(app)
        IOSTest.capture("01-library-channels", in: self)
        IOSTest.element(app, "livetv.info").tap()
        XCTAssertTrue(IOSTest.element(app, "livetv.player").waitForExistence(timeout: 20), "the player opens")
        IOSTest.settle(7)
        IOSTest.capture("02-playing", in: self)
        let up = IOSTest.element(app, "livetv.channelUp")
        showControls(app, reaching: up)
        up.tap()
        IOSTest.settle(6)
        IOSTest.capture("03-channel-up", in: self)
        XCTAssertFalse(app.alerts.firstMatch.exists, "the next channel plays without an error")
        let channels = IOSTest.element(app, "livetv.channels")
        showControls(app, reaching: channels)
        channels.tap()
        let start = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Watch from the Start'")).firstMatch
        XCTAssertTrue(start.waitForExistence(timeout: 10), "the channel's title can be watched from its start")
        IOSTest.capture("04-channel-menu", in: self)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the menu of a player brings no keyboard")
        start.tap()
        XCTAssertTrue(IOSTest.wait(for: up, "exists == false", timeout: 20), "the channel gives way to the title")
        IOSTest.settle(7)
        IOSTest.capture("05-from-the-start", in: self)
        XCTAssertFalse(app.alerts.firstMatch.exists, "the title plays without an error")
    }

    /// Once the Pro week is over a free viewer still sees the channels, each with a lock, and one plays as soon as Pro is bought.
    func testAChannelAsksForProAfterTheWeekAndPlaysOnceBought() throws {
        let app = try launch(["CRUCIBLE_PRO": "free", "CRUCIBLE_PRO_WEEK": "8"])
        openLibraryChannels(app)
        IOSTest.capture("10-locked-channels", in: self)
        IOSTest.element(app, "livetv.info").tap()
        let buy = IOSTest.element(app, "paywall.buy")
        XCTAssertTrue(buy.waitForExistence(timeout: 30), "a library channel never asked for Crucible Pro after the week")
        XCTAssertFalse(IOSTest.element(app, "livetv.player").exists, "the channel played behind the paywall")
        IOSTest.settle(1)
        IOSTest.capture("11-asked-for-pro", in: self)
        buy.tap()
        XCTAssertTrue(IOSTest.element(app, "livetv.player").waitForExistence(timeout: 40), "the channel never played once Crucible Pro was bought")
        IOSTest.settle(6)
        IOSTest.capture("12-playing-once-bought", in: self)
    }

    /// An iPhone simulator can lose the first key, which connects its keyboard. Escape, which closes a channel like any player, never
    /// arrives from XCUITest and is checked on a real keyboard.
    func testTheKeyboardChangesChannel() throws {
        let app = try launch()
        openLibraryChannels(app)
        IOSTest.element(app, "livetv.info").tap()
        XCTAssertTrue(IOSTest.element(app, "livetv.player").waitForExistence(timeout: 20), "the player opens")
        let banner = IOSTest.element(app, "livetv.banner")
        XCTAssertTrue(IOSTest.wait(for: banner, "exists == false", timeout: 20), "the banner goes once the channel plays")
        for _ in 0..<2 where !banner.exists {
            app.typeKey(.upArrow, modifierFlags: .command)
            _ = banner.waitForExistence(timeout: 5)
        }
        XCTAssertTrue(banner.exists, "Command and the up arrow go one channel up")
        let above = banner.label
        XCTAssertTrue(IOSTest.wait(for: banner, "exists == false", timeout: 20), "the banner goes again")
        app.typeKey(.downArrow, modifierFlags: .command)
        XCTAssertTrue(banner.waitForExistence(timeout: 5), "Command and the down arrow go one channel down")
        XCTAssertNotEqual(banner.label, above, "down is not where up went")
    }

    func testAChannelIsRemovedAndBroughtBack() throws {
        let app = try launch()
        openLibraryChannels(app)
        let decade = channel(app, "2010s Movies")
        let row = decade.frame
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: row.maxX + 60, dy: row.midY)).press(forDuration: 1)
        let remove = app.buttons["Remove Channel"]
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "an airing of a library channel offers to remove the channel")
        IOSTest.capture("06-airing-menu", in: self)
        remove.tap()
        XCTAssertTrue(IOSTest.wait(for: decade, "exists == false", timeout: 20), "the channel leaves the guide")
        IOSTest.element(app, "livetv.actions").tap()
        app.buttons["Channel Playlists"].tap()
        let restore = labelled(app, "Bring Back Removed Channels")
        XCTAssertTrue(restore.waitForExistence(timeout: 15), "a removed channel can come back")
        XCTAssertTrue(labelled(app, "Channels from Your Library").exists, "the library's channels can be turned off")
        IOSTest.settle(1)
        IOSTest.capture("07-settings", in: self)
        restore.tap()
        XCTAssertTrue(IOSTest.wait(for: restore, "exists == false", timeout: 10), "nothing is left to bring back")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(channel(app, "2010s Movies").waitForExistence(timeout: 30), "the channel is in the guide again")
    }

    func testAShowBecomesAChannel() throws {
        let app = try launch()
        PhonePlayer.openShow(app, "Northbound")
        let more = app.navigationBars.buttons["More"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        more.tap()
        let make = app.buttons["Make a Channel"]
        XCTAssertTrue(make.waitForExistence(timeout: 20), "a show's menu makes a channel of it")
        IOSTest.capture("08-make-a-channel", in: self)
        make.tap()
        let note = app.alerts.firstMatch
        XCTAssertTrue(note.waitForExistence(timeout: 10), "the viewer hears where the channel is")
        IOSTest.capture("09-made", in: self)
        note.buttons.firstMatch.tap()
        openLibraryChannels(app)
        XCTAssertTrue(channel(app, "Northbound").waitForExistence(timeout: 20), "the show is a channel in the guide, before the others")
        IOSTest.capture("10-in-the-guide", in: self)
    }
}
