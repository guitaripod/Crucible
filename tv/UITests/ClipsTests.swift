import XCTest

/// Clips on Apple TV through the real focus engine against the mock Plex server, where The Salt Road (4012) was left at
/// 24:21 of 42:00: its clip is the 45 seconds before that place, streamed from 23:36, and Play/Pause starts the episode
/// inside it.
@MainActor
final class ClipsTests: TVTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
        TVTest.resetMock()
    }

    private var focusedIdentifier: String {
        app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch.identifier
    }

    private func element(_ identifier: String) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: identifier).firstMatch
    }

    private func press(_ button: XCUIRemote.Button, settle: TimeInterval = 0.5) {
        TVTest.remote.press(button)
        TVTest.settle(settle)
    }

    /// Moves focus from the top of Home to the Clips tile after the posters of Recently Added.
    private func openClips() {
        app = TVTest.launch(extraEnvironment: ["CRUCIBLE_TONIGHT": "any"], arguments: ["-streamingQuality", "8000"])
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 60))
        TVTest.settle(2)
        for _ in 0..<10 where !focusedIdentifier.hasPrefix("home.card.recentlyAdded.") {
            press(.down)
        }
        XCTAssertTrue(focusedIdentifier.hasPrefix("home.card.recentlyAdded."), "focus never reached Recently Added, it is on \(focusedIdentifier)")
        for _ in 0..<40 where focusedIdentifier != "home.clips" {
            press(.right, settle: 0.25)
        }
        TVTest.settle(0.8)
        XCTAssertEqual(focusedIdentifier, "home.clips", "Recently Added has no Clips tile")
        TVTest.capture("01-tile-focused", in: self)
        press(.select)
        XCTAssertTrue(element("clips").waitForExistence(timeout: 10), "Select on the tile opens nothing")
    }

    /// Whether the mock logs, after the first `skipping` of them, a request holding `needle` that `matches` within ten seconds.
    private func waitForLog(_ needle: String, skipping: Int = 0, _ matches: (String) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if Mock.log(needle).dropFirst(skipping).contains(where: { matches($0.removingPercentEncoding ?? $0) }) { return true }
            TVTest.settle(0.5)
        } while Date() < deadline
        return false
    }

    /// Whether The Salt Road's own stream starts inside its clip, between 23:36 and 24:21 and a little after: not where it was
    /// left, nor from the top.
    private func startsInsideTheClip(skipping: Int) -> Bool {
        waitForLog("start.m3u8", skipping: skipping) { line in
            guard line.contains("metadata/4012"), !line.contains("crucible-clip-"), let offset = Self.number(after: "offset=", in: line) else { return false }
            return (1416 ... 1470).contains(offset)
        }
    }

    /// The whole number following `key` in a logged request.
    private static func number(after key: String, in line: String) -> Int? {
        guard let range = line.range(of: key) else { return nil }
        return Int(line[range.upperBound...].prefix { $0.isNumber })
    }

    private var playButton: XCUIElement { element("clips.play") }

    func testClipsPlayScenesAndStartTheTitleThere() {
        let clipMark = Mock.log("crucible-clip-").count
        openClips()
        XCTAssertTrue(app.staticTexts["Where You Left Off"].waitForExistence(timeout: 15), "Clips opens on where a title was left")
        XCTAssertTrue(title("4012").exists, "the first clip is The Salt Road")
        XCTAssertTrue(waitForLog("crucible-clip-", skipping: clipMark) { $0.contains("4012") && $0.contains("offset=1416") },
                      "the clip streams from 45 seconds before the place it was left")
        XCTAssertTrue(TVTest.waitForFocus(playButton), "Play from This Scene holds focus")
        TVTest.settle(4)
        TVTest.capture("02-where-you-left-off", in: self)

        TVTest.remote.press(.down)
        XCTAssertTrue(TVTest.waitForNoElement(title("4012"), timeout: 8), "Down moves to the next clip")
        XCTAssertTrue(anyTitle.waitForExistence(timeout: 5), "a second clip follows")
        TVTest.settle(3)
        TVTest.capture("03-next-clip", in: self)

        TVTest.remote.press(.up)
        XCTAssertTrue(title("4012").waitForExistence(timeout: 8), "Up comes back to the first clip")
        TVTest.settle(2)
        let startMark = Mock.log("start.m3u8").count
        let stopMark = Mock.log("transcode/universal/stop").count
        TVTest.remote.press(.playPause)
        XCTAssertTrue(TVTest.waitForNoElement(element("clips"), timeout: 10), "Clips closes for the player")
        XCTAssertTrue(startsInsideTheClip(skipping: startMark), "the episode starts inside the clip, not where it was left or from the top")
        XCTAssertTrue(waitForLog("transcode/universal/stop", skipping: stopMark) { $0.contains("crucible-clip-") }, "the clip's transcode ended")
        TVTest.settle(3)
        TVTest.capture("04-playing-from-the-scene", in: self)
    }

    func testMenuClosesClipsBackToHome() {
        openClips()
        let stopMark = Mock.log("transcode/universal/stop").count
        XCTAssertTrue(TVTest.waitForFocus(playButton), "Play from This Scene holds focus")
        press(.menu, settle: 1.5)
        XCTAssertTrue(TVTest.waitForNoElement(element("clips"), timeout: 10), "Menu closes Clips")
        XCTAssertEqual(focusedIdentifier, "home.clips", "focus comes back to the tile")
        XCTAssertTrue(waitForLog("transcode/universal/stop", skipping: stopMark) { $0.contains("crucible-clip-") }, "closing Clips ended its transcodes")
    }

    private func title(_ id: String) -> XCUIElement {
        element("clips.title.\(id)")
    }

    private var anyTitle: XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'clips.title.'")).firstMatch
    }
}
