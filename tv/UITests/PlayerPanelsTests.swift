import XCTest

/// The tabs under the player's scrubber and the grouped menus of its transport bar, through the mock server. Each test pauses first:
/// with the picture held the system keeps the bar and the tabs up for as long as the test looks at them.
@MainActor
final class PlayerPanelsTests: PlayerTestCase {
    func testEveryTabOfAnEpisodeSaysWhatItIsFor() {
        let app = openTabs(of: Self.episode)
        TVTest.remote.press(.right)
        XCTAssertTrue(app.collectionViews["player.episodes"].waitForExistence(timeout: 10))
        XCTAssertTrue(text(in: app, containing: "Now Playing").waitForExistence(timeout: 10), "the episode playing is marked")
        TVTest.capture("01-episodes", in: self)
        TVTest.remote.press(.right)
        XCTAssertTrue(app.collectionViews["player.people"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10))
        TVTest.capture("02-cast", in: self)
        TVTest.remote.press(.right)
        XCTAssertTrue(app.staticTexts["player.endsAt"].waitForExistence(timeout: 10), "Details says when the title ends")
        XCTAssertTrue(text(in: app, containing: "Buffered").exists, "Details says how far ahead the title is loaded")
        TVTest.capture("03-details", in: self)
    }

    func testPickingAnEpisodePlaysItAndClosesTheTabs() {
        let mark = timelineMark()
        let app = openTabs(of: Self.episode)
        TVTest.remote.press(.right)
        XCTAssertTrue(text(in: app, containing: "Now Playing").waitForExistence(timeout: 10))
        TVTest.settle(1)
        TVTest.remote.press(.down)
        for _ in 0..<3 { TVTest.remote.press(.right) }
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(text(in: app, containing: "Now Playing"), timeout: 15), "the tabs close over the new picture")
        XCTAssertTrue(waitForPlaying(otherThan: Self.episode, since: mark, timeout: 20), "the picked episode reports its own playing")
        TVTest.capture("01-picked", in: self)
    }

    /// The film has chapters, which the system puts in a tab of its own right after Info.
    func testAMovieHasTitlesLikeItInsteadOfEpisodes() {
        let app = openTabs(of: Self.movie)
        for _ in 0..<2 { TVTest.remote.press(.right) }
        XCTAssertTrue(app.collectionViews["player.related"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "titles like it stand where an episode has its season")
        TVTest.capture("01-more-like-this", in: self)
    }

    func testGoToShowOpensTheShowFromTheMoreMenu() {
        setProgress(Self.episode, seconds: 62)
        let app = launch(playing: Self.episode)
        XCTAssertTrue(waitForPlayback(in: app))
        TVTest.settle(3)
        TVTest.remote.press(.select)
        TVTest.remote.press(.up)
        for _ in 0..<5 { TVTest.remote.press(.right) }
        TVTest.remote.press(.select)
        TVTest.settle(1.5)
        TVTest.capture("01-more", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(app.otherElements["player.view"].waitForNonExistence(timeout: 15), "the player makes room for the page")
        XCTAssertTrue(text(in: app, containing: "Season 2").waitForExistence(timeout: 15), "the show opens on the season that was playing")
        TVTest.capture("02-show", in: self)
    }

    /// Plays `title` past its intro, pauses it and moves down to the tabs, standing on Info.
    private func openTabs(of title: String) -> XCUIApplication {
        setProgress(title, seconds: 62)
        let app = launch(playing: title)
        XCTAssertTrue(waitForPlayback(in: app))
        TVTest.settle(3)
        TVTest.remote.press(.select)
        TVTest.settle(1)
        TVTest.remote.press(.down)
        TVTest.settle(1.5)
        return app
    }

    private func text(in app: XCUIApplication, containing words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", words)).firstMatch
    }
}
