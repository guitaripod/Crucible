import XCTest

/// The clip editor over the built-in demo's player: opened with the scissors beside the player's More, cut with its handles, changed
/// with its tools, and handed to the share sheet. Nothing is saved to the photo library.
@MainActor
final class ClipStudioTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    override func tearDown() {
        XCUIDevice.shared.orientation = .portrait
        XCUIApplication().terminate()
    }

    func testAPausedSceneIsCutDressedAndShared() {
        let app = openEditor()
        let (start, end, whole) = (element(app, "clip.start"), element(app, "clip.end"), element(app, "clip.whole"))
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        IOSTest.capture("01-opened", in: self)

        let before = length(whole)
        drag(end, by: 70)
        XCTAssertGreaterThan(abs(length(whole) - before), 0.5, "dragging an end changes the clip's length")
        let cut = length(whole)
        drag(whole, by: 60)
        XCTAssertEqual(length(whole), cut, accuracy: 0.05, "moving the clip keeps its length")

        drag(start, by: 400)
        XCTAssertEqual(length(whole), 1, accuracy: 0.05, "an end stops a second before the other")
        drag(start, by: -160)
        IOSTest.capture("02-cut", in: self)

        tap(app, "clip.shape.tall")
        tap(app, "clip.fits")
        IOSTest.settle(1)
        IOSTest.capture("03-upright", in: self)
        tap(app, "clip.tab.look")
        tap(app, "clip.look.golden")
        tap(app, "clip.tab.motion")
        tap(app, "clip.zoom")
        tap(app, "clip.tab.text")
        tap(app, "clip.title")
        tap(app, "clip.play")
        IOSTest.settle(2)
        IOSTest.capture("04-playing", in: self)

        tap(app, "clip.share")
        let sheet = app.otherElements["ActivityListView"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 60), "the finished clip opens the share sheet")
        IOSTest.settle(2)
        IOSTest.capture("05-share-sheet", in: self)
    }

    /// An editor with work in it asks before it goes, and one without closes at once onto the player.
    func testClosingAsksOnlyWhenSomethingWouldBeLost() {
        let app = openEditor()
        tap(app, "clip.tab.look")
        tap(app, "clip.look.noir")
        tap(app, "clip.close")
        let discard = app.buttons["Discard"]
        XCTAssertTrue(discard.waitForExistence(timeout: 5), "a changed clip is not thrown away unasked")
        discard.firstMatch.tap()
        XCTAssertTrue(element(app, "clip.close").waitForNonExistence(timeout: 10))

        openFromThePlayer(app)
        tap(app, "clip.close")
        XCTAssertTrue(element(app, "clip.close").waitForNonExistence(timeout: 10), "an untouched clip closes without a question")
    }

    /// The clip comes along to the stretch before this one, which loads in its place and can be cut and played like the first.
    func testAnEarlierSceneTakesTheClipAlong() {
        let app = openEditor()
        let (whole, share) = (element(app, "clip.whole"), element(app, "clip.share"))
        let before = length(whole)
        tap(app, "clip.earlier")
        XCTAssertTrue(IOSTest.wait(for: share, "enabled == true", timeout: 60), "the earlier scene never arrived")
        XCTAssertEqual(length(whole), before, accuracy: 0.05)
        drag(element(app, "clip.start"), by: -40)
        XCTAssertGreaterThan(length(whole), before)
        tap(app, "clip.play")
        IOSTest.settle(2)
        IOSTest.capture("01-earlier", in: self)
        XCTAssertTrue(showsAPicture(element(app, "clip.stage")), "the earlier scene stays black")
    }

    /// Every format is one tap away from the start, the picture is pinched into place under the fingers, and the whole screen shows the
    /// clip as it will fill a phone.
    func testAClipIsPlacedInEveryFormat() {
        let app = openEditor()
        for shape in ["tall", "phone", "feed", "square", "original", "tall"] {
            let tile = element(app, "clip.shape.\(shape)")
            XCTAssertTrue(tile.waitForExistence(timeout: 10), "\(shape) is not offered")
            if !tile.isHittable { element(app, "clip.shape.square").swipeLeft() }
            tile.tap()
            XCTAssertTrue(IOSTest.wait(for: tile, "selected == true", timeout: 5), "\(shape) was not taken")
        }
        IOSTest.capture("01-tall", in: self)
        element(app, "clip.stage").pinch(withScale: 1.8, velocity: 2)
        IOSTest.settle(0.5)
        IOSTest.capture("02-closer", in: self)
        tap(app, "clip.expand")
        XCTAssertTrue(element(app, "clip.share").waitForNonExistence(timeout: 5), "the whole screen still shows the tools")
        IOSTest.settle(1)
        IOSTest.capture("03-whole-screen", in: self)
        tap(app, "clip.expand")
        XCTAssertTrue(element(app, "clip.share").waitForExistence(timeout: 5))
    }

    func testTheEditorFitsAPhoneOnItsSide() {
        let app = openEditor()
        XCUIDevice.shared.orientation = .landscapeLeft
        IOSTest.settle(2)
        for name in ["clip.close", "clip.play", "clip.start", "clip.end", "clip.shape.original", "clip.save", "clip.share"] {
            let part = element(app, name)
            XCTAssertTrue(part.exists && app.frame.contains(part.frame), "\(name) is not whole on the screen")
        }
        IOSTest.capture("01-on-its-side", in: self)
    }

    // MARK: - Steps

    private func openEditor() -> XCUIApplication {
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_DEMO": "pro", "CRUCIBLE_WALK": "12:playlead", "CRUCIBLE_WALK_MUTE": "1", "CRUCIBLE_NO_PROMPTS": "1"])
        XCTAssertTrue(app.buttons["Home"].firstMatch.waitForExistence(timeout: 60))
        XCTAssertTrue(app.buttons["Home"].firstMatch.waitForNonExistence(timeout: 60), "the title never began to play")
        openFromThePlayer(app)
        return app
    }

    /// Shows the player's buttons with a tap on the picture and presses the scissors, which are there only while the buttons are.
    private func openFromThePlayer(_ app: XCUIApplication) {
        let scissors = app.buttons["player.clip"]
        for _ in 0..<8 where !(scissors.exists && scissors.isHittable) {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.25)).tap()
            _ = IOSTest.wait(for: scissors, "exists == true AND hittable == true", timeout: 3)
        }
        XCTAssertTrue(scissors.exists, "the player has no clip button")
        scissors.tap()
        XCTAssertTrue(IOSTest.wait(for: element(app, "clip.share"), "exists == true AND enabled == true", timeout: 60), "the scene never arrived")
    }

    /// Whether the middle of the stage holds more than black.
    private func showsAPicture(_ stage: XCUIElement) -> Bool {
        guard let image = stage.screenshot().image.cgImage,
              let middle = image.cropping(to: CGRect(x: image.width * 2 / 5, y: image.height * 2 / 5, width: image.width / 5, height: image.height / 5)),
              let canvas = CGContext(data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 8, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return false }
        canvas.draw(middle, in: CGRect(x: 0, y: 0, width: 8, height: 8))
        guard let pixels = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return false }
        return (0..<64).contains { pixels[$0] > 24 }
    }

    private func element(_ app: XCUIApplication, _ identifier: String) -> XCUIElement { IOSTest.element(app, identifier) }

    private func tap(_ app: XCUIApplication, _ identifier: String) {
        let element = element(app, identifier)
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(identifier) is missing")
        element.tap()
    }

    private func drag(_ element: XCUIElement, by points: CGFloat) {
        let middle = element.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        middle.press(forDuration: 0.05, thenDragTo: middle.withOffset(CGVector(dx: points, dy: 0)))
        IOSTest.settle(0.5)
    }

    /// The clip's length in seconds, which VoiceOver reads from the grip as "0:15.0".
    private func length(_ grip: XCUIElement) -> Double {
        let parts = (grip.value as? String ?? "").split(separator: ":").compactMap { Double($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : -1
    }
}
