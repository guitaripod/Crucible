import XCTest

/// Channels made from the library, on the Apple TV against the mock server: the guide fills with them, one plays from the minute
/// it is at, its title is watched from the start through the transport bar, and a channel is removed from its airing's menu.
@MainActor
final class LibraryChannelsTests: TVTestCase {
    private func labelled(_ app: XCUIApplication, _ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", text)).firstMatch
    }

    private func focused(_ app: XCUIApplication) -> String { AppNavigation.focusedElement(app).label }

    /// Opens the guide and moves down it to the first channel of the library, whose films carry their year.
    private func openLibraryChannel(_ store: [String: String] = [:]) -> XCUIApplication {
        let mock = ProcessInfo.processInfo.environment["CRUCIBLE_MOCK"] ?? ""
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_STYLE": "dark", "CRUCIBLE_PLEXTV": mock].merging(store) { _, new in new })
        AppNavigation.selectTab("Live TV", in: app)
        XCTAssertTrue(AppNavigation.element(app, "livetv.guide").waitForExistence(timeout: 30), "the guide opens")
        for _ in 0..<30 where AppNavigation.focusedIdentifier(app) != "livetv.program" { TVTest.settle(1) }
        XCTAssertEqual(AppNavigation.focusedIdentifier(app), "livetv.program", "the focus lands in the guide")
        TVTest.settle(2)
        for _ in 0..<12 where !isOnLibraryChannel(app) {
            XCTAssertTrue(isOnNow(app), "walking the channels stays at what is on now, not at \(focusedAiring(app))")
            TVTest.remote.press(.down)
            TVTest.settle(0.5)
        }
        XCTAssertTrue(isOnNow(app), "walking the channels stays at what is on now, not at \(focusedAiring(app))")
        XCTAssertTrue(isOnLibraryChannel(app), "the focus reaches a library channel")
        return app
    }

    private func focusedAiring(_ app: XCUIApplication) -> String { AppNavigation.element(app, "livetv.focused").label }

    private func isOnNow(_ app: XCUIApplication) -> Bool { focusedAiring(app).hasPrefix("LIVE") }

    /// The strip over the guide names the channel of the airing in focus.
    private func isOnLibraryChannel(_ app: XCUIApplication) -> Bool {
        focusedAiring(app).contains("Movies, ")
    }

    /// Down through the channels and up again, past the edges of the screen and faster than the guide scrolls, the airing in focus is one that is on.
    func testUpAndDownStayAtWhatIsOnNow() {
        let app = openLibraryChannel()
        for pause in [0.6, 0.05] {
            for button in [XCUIRemote.Button.down, .up] {
                for _ in 0..<7 {
                    TVTest.remote.press(button)
                    TVTest.settle(pause)
                }
                TVTest.settle(1)
                TVTest.capture("22-on-now", in: self)
                XCTAssertTrue(isOnNow(app), "walking the channels stays at what is on now, not at \(focusedAiring(app))")
            }
        }
    }

    /// From a later airing, Down and Up keep to its time and come back to it.
    func testALaterTimeIsKeptFromChannelToChannel() {
        let app = openLibraryChannel()
        for _ in 0..<2 {
            TVTest.remote.press(.right)
            TVTest.settle(0.6)
        }
        let later = focusedAiring(app)
        XCTAssertFalse(isOnNow(app), "Right goes to a later airing")
        TVTest.capture("20-later", in: self)
        for button in [XCUIRemote.Button.down, .down, .up, .up] {
            TVTest.remote.press(button)
            TVTest.settle(0.6)
            TVTest.capture("21-walked", in: self)
        }
        XCTAssertEqual(focusedAiring(app), later, "two channels down and up again is where the viewer was")
    }

    func testAChannelPlaysFromWhereItIsAndItsTitleFromTheStart() {
        let app = openLibraryChannel()
        TVTest.capture("01-library-channels", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(AppNavigation.element(app, "livetv.player").waitForExistence(timeout: 30), "the player opens")
        TVTest.settle(5)
        TVTest.capture("02-playing", in: self)
        TVTest.settle(4)
        TVTest.capture("02-playing-on", in: self)
        TVTest.remote.press(.down)
        TVTest.settle(2)
        TVTest.capture("03-transport", in: self)
        TVTest.remote.press(.up)
        TVTest.settle(0.8)
        TVTest.remote.press(.playPause)
        TVTest.settle(1.5)
        TVTest.remote.press(.up)
        TVTest.settle(0.8)
        for _ in 0..<8 where focused(app) != "Watch from the Start" {
            TVTest.remote.press(.right)
            TVTest.settle(0.4)
        }
        TVTest.capture("04-from-the-start-focused", in: self)
        XCTAssertEqual(focused(app), "Watch from the Start", "the transport bar offers the title from its start")
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(AppNavigation.element(app, "livetv.player"), timeout: 20), "the channel gives way to the title")
        TVTest.settle(8)
        TVTest.capture("05-from-the-start", in: self)
    }

    /// Once the Pro week is over a free viewer still sees the channels, each with a lock, and one plays as soon as Pro is bought.
    func testAChannelAsksForProAfterTheWeekAndPlaysOnceBought() {
        let app = openLibraryChannel(["CRUCIBLE_FRESH": "1", "CRUCIBLE_PRO": "free", "CRUCIBLE_PRO_WEEK": "8"])
        TVTest.capture("10-locked-channel", in: self)
        TVTest.remote.press(.select)
        let buy = app.buttons["paywall.buy"]
        XCTAssertTrue(buy.waitForExistence(timeout: 30), "a library channel never asked for Crucible Pro after the week")
        XCTAssertTrue(TVTest.waitForFocus(buy))
        XCTAssertFalse(AppNavigation.element(app, "livetv.player").exists, "the channel played behind the paywall")
        TVTest.settle(1)
        TVTest.capture("11-asked-for-pro", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(AppNavigation.element(app, "livetv.player").waitForExistence(timeout: 40), "the channel never played once Crucible Pro was bought")
        TVTest.settle(6)
        TVTest.capture("12-playing-once-bought", in: self)
    }

    func testAChannelIsRemovedFromItsAiringsMenu() {
        let app = openLibraryChannel()
        TVTest.remote.press(.right)
        TVTest.settle(0.8)
        TVTest.remote.press(.select)
        let remove = app.buttons["Remove Channel"].firstMatch
        XCTAssertTrue(remove.waitForExistence(timeout: 10), "an airing to come offers to remove the channel")
        XCTAssertTrue(app.buttons["Play Now"].firstMatch.exists, "a title that airs later can be played now")
        TVTest.settle(0.8)
        TVTest.capture("06-airing-actions", in: self)
        for _ in 0..<6 where !remove.hasFocus {
            TVTest.remote.press(.down)
            TVTest.settle(0.4)
        }
        TVTest.remote.press(.select)
        TVTest.settle(3)
        TVTest.capture("07-removed", in: self)
        AppNavigation.move(app, .up, untilFocusHasPrefix: "tv.chip.")
        for _ in 0..<9 where AppNavigation.focusedIdentifier(app) != "tv.chip.playlists" {
            TVTest.remote.press(.right)
            TVTest.settle(0.4)
        }
        TVTest.remote.press(.select)
        let restore = labelled(app, "Bring Back Removed Channels")
        XCTAssertTrue(restore.waitForExistence(timeout: 15), "a removed channel can come back")
        TVTest.settle(1)
        TVTest.capture("08-settings", in: self)
        for _ in 0..<6 where !focused(app).contains("Bring Back Removed Channels") {
            TVTest.remote.press(.down)
            TVTest.settle(0.4)
        }
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(restore, timeout: 10), "nothing is left to bring back")
    }
}
