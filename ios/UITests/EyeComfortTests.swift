import XCTest

/// Eye Comfort from where a viewer reaches it: You's control and page, the You tab held, and the player's buttons. The light lies over everything the window
/// shows, the video and the player's own controls included, so each test reads the picture itself: how much blue the screen gives for
/// its red falls when the light comes on and returns when it goes.
@MainActor
final class EyeComfortTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private func enterDemo() -> XCUIApplication {
        let app = IOSTest.launch()
        let demo = IOSTest.element(app, "onboarding.demo")
        XCTAssertTrue(demo.waitForExistence(timeout: 120), "Welcome never showed Try the demo")
        demo.tap()
        let start = IOSTest.element(app, "demo.intro.start")
        XCTAssertTrue(start.waitForExistence(timeout: 180), "the demo intro never appeared")
        start.tap()
        XCTAssertTrue(IOSTest.wait(for: start, "exists == false OR hittable == false", timeout: 30), "the intro never closed")
        IOSTest.settle(2)
        return app
    }

    private func openTitle(_ app: XCUIApplication, _ title: String) {
        let search = IOSTest.tab(app, "Search")
        XCTAssertTrue(search.waitForExistence(timeout: 30))
        let field = app.searchFields.firstMatch
        for _ in 0..<3 where !field.exists {
            search.tap()
            _ = field.waitForExistence(timeout: 10)
        }
        field.tap()
        field.typeText(title)
        let result = app.cells.containing(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(result.waitForExistence(timeout: 60), "search found no \(title)")
        result.tap()
    }

    /// The screen's blue for each part of red, over the whole picture.
    private func blueness() throws -> Double {
        let image = try XCTUnwrap(XCUIScreen.main.screenshot().image.cgImage)
        let side = 32
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let context = try XCTUnwrap(CGContext(
            data: &pixels, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        let red = stride(from: 0, to: pixels.count, by: 4).reduce(0.0) { $0 + Double(pixels[$1]) }
        let blue = stride(from: 2, to: pixels.count, by: 4).reduce(0.0) { $0 + Double(pixels[$1]) }
        return blue / max(red, 1)
    }

    private func openYouRow(_ app: XCUIApplication) -> XCUIElement {
        IOSTest.tab(app, "You").tap()
        let row = IOSTest.element(app, "you.eyeComfort")
        for _ in 0..<6 where !row.waitForExistence(timeout: 2) || !row.isHittable { app.swipeUp() }
        IOSTest.settle(1)
        return row
    }

    func testTheControlOnYouGoesFromEveningToBedtimeAndOff() throws {
        let app = enterDemo()
        let row = openYouRow(app)
        XCTAssertTrue(row.exists, "You has no Eye Comfort row")
        let before = try blueness()
        IOSTest.capture("01-off", in: self)
        app.buttons["Evening"].firstMatch.tap()
        IOSTest.settle(1.5)
        let evening = try blueness()
        IOSTest.capture("02-evening", in: self)
        app.buttons["Bedtime"].firstMatch.tap()
        IOSTest.settle(1.5)
        let bedtime = try blueness()
        IOSTest.capture("03-bedtime", in: self)
        XCTAssertLessThan(evening, before * 0.85, "Evening left the screen as blue as it was")
        XCTAssertLessThan(bedtime, evening * 0.4, "Bedtime is not much heavier than Evening")
        app.buttons["Off"].firstMatch.tap()
        IOSTest.settle(1.5)
        XCTAssertEqual(try blueness(), before, accuracy: 0.03, "Off left some of the light behind")
    }

    func testThePagesSlidersChangeTheirLight() throws {
        let app = enterDemo()
        let row = openYouRow(app)
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.15, dy: 0.5)).tap()
        let slider = app.sliders["Bedtime Warmth"].firstMatch
        XCTAssertTrue(slider.waitForExistence(timeout: 10), "the page has no Bedtime Warmth slider")
        IOSTest.settle(1)
        IOSTest.capture("01-page", in: self)
        app.buttons["Bedtime"].firstMatch.tap()
        IOSTest.settle(1.5)
        let heavy = try blueness()
        IOSTest.capture("02-bedtime", in: self)
        slider.adjust(toNormalizedSliderPosition: 0.1)
        IOSTest.settle(1)
        IOSTest.capture("03-cooler", in: self)
        XCTAssertGreaterThan(try blueness(), heavy * 2, "the slider left the light as warm as it was")
    }

    func testHoldingTheYouTabOffersTheLights() throws {
        let app = enterDemo()
        let before = try blueness()
        IOSTest.tab(app, "You").press(forDuration: 1.2)
        let bedtime = app.buttons["Bedtime"].firstMatch
        XCTAssertTrue(bedtime.waitForExistence(timeout: 10), "holding You opened no menu")
        IOSTest.capture("01-menu", in: self)
        bedtime.tap()
        IOSTest.settle(2)
        IOSTest.capture("02-bedtime", in: self)
        XCTAssertLessThan(try blueness(), before * 0.4)
    }

    /// The deck beside a folded player and the menu over a flat one carry the same switch, and the light lies over the video.
    func testThePlayersMenuPutsTheLightOverTheVideo() throws {
        let app = enterDemo()
        openTitle(app, "Afterglow")
        let play = app.buttons.matching(NSPredicate(format: "label == 'Play' OR label == 'Play Afterglow' OR label BEGINSWITH 'Resume'")).firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 30), "Afterglow has no Play button")
        play.tap()
        XCTAssertTrue(IOSTest.wait(for: play, "hittable == false", timeout: 40), "Play did not open the player")
        IOSTest.settle(2)
        let more = IOSTest.element(app, "player.more")
        for _ in 0..<4 where !more.isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
            _ = IOSTest.wait(for: more, "hittable == true", timeout: 2)
        }
        IOSTest.capture("01-off", in: self)
        more.tap()
        let bedtime = app.buttons["Bedtime"].firstMatch
        XCTAssertTrue(bedtime.waitForExistence(timeout: 10), "the player's menu has no Eye Comfort")
        IOSTest.settle(1)
        IOSTest.capture("02-menu", in: self)
        XCTAssertFalse(app.keyboards.firstMatch.exists, "the keyboard came up under the player's menu")
        bedtime.tap()
        IOSTest.settle(1.5)
        IOSTest.capture("03-on", in: self)
        XCTAssertLessThan(try blueness(), 0.4, "the video stayed as blue as it was")
    }
}
