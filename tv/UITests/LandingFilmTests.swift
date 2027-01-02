import XCTest

/// The walks filmed for Crucible's page on midgarcorp.cc (`marketing/video/scene-search.sh take <take.mov> LandingFilmTests/<walk>`),
/// each at the pace of somebody on a sofa. They prove nothing and are skipped unless the script films them.
@MainActor
final class LandingFilmTests: PlayerTestCase {
    private func rest(_ seconds: TimeInterval) { TVTest.settle(seconds) }

    private func press(_ buttons: XCUIRemote.Button..., every seconds: TimeInterval) {
        for button in buttons {
            TVTest.remote.press(button)
            rest(seconds)
        }
    }

    /// Home, its backdrop following the focus along Continue Watching and into Up Next.
    func testFilmHome() {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_STYLE": "dark"])
        XCTAssertTrue(TVTest.waitForFocus(app.cells.firstMatch, timeout: 30) || app.tabBars.firstMatch.exists)
        rest(5)
        press(.right, .right, .right, every: 1.9)
        press(.down, .right, every: 1.7)
        press(.up, .left, .left, .left, every: 1.1)
        rest(2)
    }

    /// Play on a card and the picture is there, then the preview over the scrubber, then back into the film.
    func testFilmPlay() {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_STYLE": "dark"])
        rest(7)
        TVTest.remote.press(.playPause)
        XCTAssertTrue(waitForPlayback(in: app))
        rest(4)
        TVTest.remote.press(.select)
        rest(0.9)
        TVTest.remote.longPress(.right, duration: 1.6)
        rest(1.2)
        TVTest.remote.press(.select)
        rest(5)
    }

    /// The button that skips the intro comes up over the picture and is pressed.
    func testFilmSkipIntro() {
        setProgress(Self.episode, seconds: 7)
        let app = launch(playing: Self.episode, arguments: ["-skipIntroMode", "0"])
        XCTAssertTrue(waitForPlayback(in: app))
        rest(8)
        TVTest.remote.press(.down)
        rest(1.2)
        TVTest.remote.press(.select)
        rest(5)
    }

    /// The guide: along the evening, down the channels, and one of them plays.
    func testFilmGuide() {
        let mock = ProcessInfo.processInfo.environment["CRUCIBLE_MOCK"] ?? ""
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_STYLE": "dark", "CRUCIBLE_PLEXTV": mock])
        AppNavigation.selectTab("Live TV", in: app)
        XCTAssertTrue(TVTest.waitForFocus(app.cells.matching(identifier: "livetv.program").firstMatch, timeout: 30))
        rest(4)
        press(.down, .down, .right, .down, .left, .up, every: 1.2)
        TVTest.remote.press(.select)
        XCTAssertTrue(AppNavigation.element(app, "livetv.player").waitForExistence(timeout: 30))
        rest(8)
    }
}
