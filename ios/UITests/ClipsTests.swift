import XCTest

/// Clips against the mock Plex server named in `CRUCIBLE_PHONE_MOCK`, where The Salt Road (4012) was left at 24:21 of 42:00:
/// its clip is the 45 seconds before that place, streamed from 23:36, and Play from This Scene starts the episode inside it.
@MainActor
final class ClipsTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
    }

    private func launch() throws -> XCUIApplication {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else {
            throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK")
        }
        if let url = URL(string: mock + "/mock/reset") { _ = Self.fetch(url) }
        let app = IOSTest.launch(
            extraEnvironment: ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_TONIGHT": "any"],
            arguments: ["-streamingQuality", "8000"]
        )
        XCTAssertTrue(IOSTest.element(app, "home.card.hero.4012").waitForExistence(timeout: 90), "Home never led with The Salt Road")
        return app
    }

    private func page(_ app: XCUIApplication, _ id: String) -> XCUIElement {
        IOSTest.element(app, "clips.page.\(id)")
    }

    func testClipsPlayScenesFromTheLibraryAndStartTheTitleThere() throws {
        let app = try launch()
        let clipMark = log("crucible-clip-").count
        IOSTest.element(app, "home.clips").tap()
        XCTAssertTrue(page(app, "4012").waitForExistence(timeout: 30), "Clips opens on where The Salt Road was left")
        XCTAssertTrue(app.staticTexts["Where You Left Off"].exists)
        XCTAssertTrue(waitForLog("crucible-clip-", skipping: clipMark) { $0.contains("4012") && $0.contains("offset=1416") },
                      "the clip streams from 45 seconds before the place it was left")
        IOSTest.settle(4)
        IOSTest.capture("01-where-you-left-off", in: self)

        app.swipeUp()
        let next = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'clips.page.' AND identifier != 'clips.page.4012'")).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 10), "a second clip follows")
        IOSTest.settle(3)
        IOSTest.capture("02-next-clip", in: self)

        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        XCTAssertTrue(next.exists, "turning the phone keeps the same clip")
        IOSTest.capture("03-landscape", in: self)
        XCUIDevice.shared.orientation = .portrait
        IOSTest.settle(2)

        app.swipeDown()
        IOSTest.settle(2)
        let play = app.buttons.matching(identifier: "clips.play").allElementsBoundByIndex.first { $0.isHittable }
        XCTAssertNotNil(play, "the clip on screen offers Play from This Scene")
        let startMark = log("start.m3u8").count
        let stopMark = log("transcode/universal/stop").count
        play?.tap()
        XCTAssertTrue(page(app, "4012").waitForNonExistence(timeout: 10), "Clips closes for the player")
        XCTAssertTrue(startsInsideTheClip(skipping: startMark), "the episode starts inside the clip, not where it was left or from the top")
        XCTAssertTrue(waitForLog("transcode/universal/stop", skipping: stopMark) { $0.contains("crucible-clip-") }, "the clip's transcode ended")
        IOSTest.settle(2)
        IOSTest.capture("04-playing-from-the-scene", in: self)
    }

    func testClipsCloseBackToHome() throws {
        let app = try launch()
        IOSTest.element(app, "home.clips").tap()
        XCTAssertTrue(page(app, "4012").waitForExistence(timeout: 30))
        XCTAssertFalse(IOSTest.element(app, "home.card.hero.4012").exists, "Home stays under Clips but out of VoiceOver's reach")
        let stopMark = log("transcode/universal/stop").count
        IOSTest.element(app, "clips.close").tap()
        XCTAssertTrue(page(app, "4012").waitForNonExistence(timeout: 10))
        XCTAssertTrue(IOSTest.element(app, "home.card.hero.4012").exists)
        XCTAssertTrue(waitForLog("transcode/universal/stop", skipping: stopMark) { $0.contains("crucible-clip-") }, "closing Clips ended its transcodes")
    }

    /// The requests the mock logged that hold `needle`, oldest first.
    private func log(_ needle: String) -> [String] {
        guard let mock = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"],
              let query = needle.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed),
              let url = URL(string: mock + "/mock/log?q=" + query),
              let data = Self.fetch(url) else { return [] }
        return ((try? JSONDecoder().decode([String].self, from: data)) ?? []).map { $0.removingPercentEncoding ?? $0 }
    }

    /// Whether the mock logs, after the first `skipping` of them, a request holding `needle` that `matches` within ten seconds.
    private func waitForLog(_ needle: String, skipping: Int = 0, _ matches: (String) -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if log(needle).dropFirst(skipping).contains(where: matches) { return true }
            IOSTest.settle(0.5)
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
