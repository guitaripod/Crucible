import XCTest

/// Eye Comfort on Apple TV: Play/Pause held anywhere, the page under You, and the button in the player's
/// transport bar, through the mock server. The light lies over
/// everything the window shows, the video included, so each test reads the picture itself: how much blue the screen gives for its
/// red falls when the light comes on and returns when it goes.
@MainActor
final class EyeComfortTests: PlayerTestCase {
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

    private func card(_ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(identifier: "eyeComfort.card").firstMatch
    }

    func testHoldingPlayPauseSwitchesTheLightAndTheRemoteGoesOnFromThere() throws {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_FRESH": "1"])
        TVTest.settle(2)
        let before = try blueness()
        TVTest.remote.longPress(.playPause, duration: 0.9)
        XCTAssertTrue(card(app).waitForExistence(timeout: 5), "holding Play/Pause brought no switch up")
        TVTest.settle(0.8)
        let evening = try blueness()
        TVTest.capture("01-evening", in: self)
        XCTAssertLessThan(evening, before * 0.85, "the hold left the screen as blue as it was")
        TVTest.remote.press(.right)
        TVTest.settle(1)
        let bedtime = try blueness()
        TVTest.capture("02-bedtime", in: self)
        XCTAssertLessThan(bedtime, evening * 0.5, "Right did not go on to Bedtime")
        let spoken = card(app).value as? String
        TVTest.remote.press(.up)
        TVTest.settle(0.5)
        XCTAssertNotEqual(card(app).value as? String, spoken, "Up did not make the light brighter")
        TVTest.capture("03-brighter", in: self)
        XCTAssertTrue(TVTest.waitForNoElement(card(app), timeout: 10), "the switch never left")
        TVTest.capture("04-left", in: self)
        TVTest.remote.longPress(.playPause, duration: 0.9)
        TVTest.settle(1)
        XCTAssertGreaterThan(try blueness(), bedtime * 1.5, "another hold did not go back to Evening")
        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForNoElement(card(app), timeout: 3), "Back did not close the switch")
        XCTAssertTrue(app.tabBars.firstMatch.exists, "Back went further than the switch")
    }

    func testAClickOfPlayPauseStillPausesAndAHoldDoesNot() throws {
        setProgress(Self.movie, seconds: 20)
        let app = launch(playing: Self.movie, environment: ["CRUCIBLE_FRESH": "1"])
        XCTAssertTrue(waitForPlayback(in: app))
        TVTest.settle(3)
        TVTest.remote.longPress(.playPause, duration: 0.9)
        XCTAssertTrue(card(app).waitForExistence(timeout: 5), "holding Play/Pause over a film brought no switch up")
        TVTest.capture("01-over-the-film", in: self)
        XCTAssertTrue(TVTest.waitForNoElement(card(app), timeout: 10), "the switch never left")
        XCTAssertTrue(waitForPlayback(in: app), "the hold paused the film")
        TVTest.remote.press(.playPause)
        TVTest.settle(2)
        TVTest.capture("02-paused", in: self)
        XCTAssertFalse(card(app).exists, "a click brought the switch up")
    }

    func testThePageKeepsEachLightAcrossALaunch() throws {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_FRESH": "1"])
        YouNavigation.openYouTab(app)
        YouNavigation.openRow(app, "you.eyeComfort")
        TVTest.settle(1)
        TVTest.capture("01-page", in: self)
        YouNavigation.moveFocus(app, to: "eyeComfort.setting.eyeComfortBedtimeBrightness")
        let slider = YouNavigation.row(app, "eyeComfort.setting.eyeComfortBedtimeBrightness")
        let before = slider.value as? String
        TVTest.remote.press(.left)
        TVTest.settle(0.3)
        TVTest.remote.press(.left)
        TVTest.settle(0.8)
        TVTest.capture("02-stepped", in: self)
        XCTAssertTrue(slider.hasFocus, "stepping a slider moved the focus")
        let after = slider.value as? String
        XCTAssertNotEqual(after, before, "Left did not move the slider")
        app.terminate()
        let again = AppNavigation.launchHome()
        YouNavigation.openYouTab(again)
        YouNavigation.openRow(again, "you.eyeComfort")
        YouNavigation.moveFocus(again, to: "eyeComfort.setting.eyeComfortBedtimeBrightness")
        XCTAssertEqual(YouNavigation.row(again, "eyeComfort.setting.eyeComfortBedtimeBrightness").value as? String, after, "the light was forgotten")
    }

    func testTheTransportBarPutsTheLightOverTheVideo() throws {
        setProgress(Self.movie, seconds: 20)
        let app = launch(playing: Self.movie, environment: ["CRUCIBLE_FRESH": "1"])
        XCTAssertTrue(waitForPlayback(in: app))
        TVTest.settle(3)
        TVTest.remote.press(.playPause)
        TVTest.settle(1.5)
        TVTest.remote.press(.up)
        TVTest.settle(0.8)
        TVTest.capture("01-off", in: self)
        let before = try blueness()
        for _ in 0..<8 where AppNavigation.focusedElement(app).label != "Picture" {
            TVTest.remote.press(.right)
            TVTest.settle(0.4)
        }
        XCTAssertEqual(AppNavigation.focusedElement(app).label, "Picture", "the transport bar has no Picture menu")
        TVTest.remote.press(.select)
        TVTest.settle(1)
        TVTest.remote.press(.down)
        TVTest.settle(0.5)
        TVTest.remote.press(.select)
        TVTest.settle(1.5)
        TVTest.capture("02-on", in: self)
        XCTAssertLessThan(try blueness(), before * 0.85, "the video stayed as blue as it was")
    }

    /// The pictures the store set and the site show: a film with the switch up, in Bedtime, in Evening and with no light.
    func testPicturesOfBothLightsOverAFilm() throws {
        setProgress(Self.movie, seconds: 20)
        let app = launch(playing: Self.movie, environment: ["CRUCIBLE_FRESH": "1"])
        XCTAssertTrue(waitForPlayback(in: app))
        TVTest.settle(8)
        TVTest.remote.longPress(.playPause, duration: 0.9)
        XCTAssertTrue(card(app).waitForExistence(timeout: 5), "holding Play/Pause over a film brought no switch up")
        TVTest.settle(1)
        TVTest.capture("evening", in: self)
        TVTest.remote.press(.right)
        TVTest.settle(1)
        TVTest.capture("bedtime", in: self)
        TVTest.remote.press(.left)
        TVTest.settle(0.4)
        TVTest.remote.press(.left)
        TVTest.settle(1)
        TVTest.capture("off", in: self)
        XCTAssertTrue(card(app).exists, "the switch left before its last picture")
    }
}
