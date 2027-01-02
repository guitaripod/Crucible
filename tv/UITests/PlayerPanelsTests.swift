import XCTest

/// The tabs under the player's scrubber and the grouped menus of its transport bar, through the mock server. Each test pauses first:
/// with the picture held the system keeps the bar and the tabs up for as long as the test looks at them.
@MainActor
final class PlayerPanelsTests: PlayerTestCase {
    func testInfoSaysEverythingAboutTheEpisodeInTwoRows() {
        let app = openTabs(of: Self.episode)
        XCTAssertTrue(app.staticTexts["player.endsAt"].waitForExistence(timeout: 10), "Info says when the title ends")
        TVTest.remote.press(.down)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "player.info.startOver"), "the focus lands on the first button")
        XCTAssertTrue(app.buttons["player.info.next"].exists && app.buttons["player.info.show"].exists)
        TVTest.capture("01-title", in: self)
        TVTest.remote.press(.down)
        XCTAssertTrue(text(in: app, containing: "Buffered").waitForExistence(timeout: 10), "the second row says how far ahead the title is loaded")
        XCTAssertTrue(text(in: app, containing: "Your Library").exists, "and what the library says about it")
        TVTest.settle(1)
        TVTest.capture("02-details", in: self)
        for _ in 0..<3 { TVTest.remote.press(.right) }
        TVTest.remote.press(.up)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "player.info.startOver"), "up from the far end finds the buttons")
    }

    /// A show with spoilers blurred: the synopsis takes the focus, and Select on it shows the words where they stand.
    func testABlurredSynopsisShowsItselfWhenPressed() {
        let app = openTabs(of: Self.episode, arguments: ["-spoiler_shield.account", "(2001)"])
        TVTest.remote.press(.down)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "player.info.startOver"))
        let synopsis = app.descendants(matching: .any).matching(identifier: "player.info.synopsis").firstMatch
        XCTAssertEqual(synopsis.label, "Synopsis is blurred")
        TVTest.remote.press(.up)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "player.info.synopsis"), "a blurred synopsis takes the focus")
        TVTest.capture("01-blurred", in: self)
        TVTest.remote.press(.select)
        TVTest.settle(1)
        XCTAssertTrue(synopsis.label.contains("cargo hold"), "the words show themselves: \(synopsis.label)")
        TVTest.capture("02-shown", in: self)
    }

    func testEveryTabOfAnEpisodeSaysWhatItIsFor() {
        let app = openTabs(of: Self.episode)
        TVTest.remote.press(.right)
        XCTAssertTrue(app.collectionViews["player.episodes"].waitForExistence(timeout: 10))
        XCTAssertTrue(text(in: app, containing: "Now Playing").waitForExistence(timeout: 10), "the episode playing is marked")
        TVTest.capture("01-episodes", in: self)
        TVTest.remote.press(.right)
        XCTAssertTrue(app.collectionViews["player.related"].waitForExistence(timeout: 10), "titles like the show")
        TVTest.capture("02-more-like-this", in: self)
        TVTest.remote.press(.right)
        XCTAssertTrue(app.collectionViews["player.people"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10))
        TVTest.capture("03-cast", in: self)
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

    /// The row ends in a card for the season after it, which puts that season in the row with the focus on its first episode.
    func testTheEpisodesGoOnIntoTheNextSeason() {
        let app = openTabs(of: Self.episode)
        TVTest.remote.press(.right)
        XCTAssertTrue(text(in: app, containing: "Now Playing").waitForExistence(timeout: 10))
        TVTest.settle(1)
        TVTest.remote.press(.down)
        for _ in 0..<8 where !focusedLabel(in: app).contains("Season 3") { TVTest.remote.press(.right); TVTest.settle(0.4) }
        XCTAssertTrue(focusedLabel(in: app).contains("Season 3"), "the row never reached the next season: \(focusedLabel(in: app))")
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(text(in: app, containing: "Now Playing"), timeout: 10), "the next season takes the row")
        TVTest.settle(1)
        TVTest.capture("01-next-season", in: self)
        XCTAssertTrue(app.collectionViews["player.episodes"].cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch.exists, "the focus stays in the row")
    }

    func testAMovieHasItsChaptersAndTitlesLikeItInsteadOfEpisodes() {
        let app = openTabs(of: Self.movie)
        TVTest.remote.press(.right)
        XCTAssertTrue(app.collectionViews["player.chapters"].waitForExistence(timeout: 10))
        XCTAssertTrue(text(in: app, containing: "Now Playing").waitForExistence(timeout: 10), "the chapter playing is marked")
        TVTest.capture("01-chapters", in: self)
        TVTest.remote.press(.right)
        XCTAssertTrue(app.collectionViews["player.related"].waitForExistence(timeout: 10))
        XCTAssertTrue(app.cells.firstMatch.waitForExistence(timeout: 10), "titles like it stand where an episode has its season")
        TVTest.capture("02-more-like-this", in: self)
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
    private func openTabs(of title: String, arguments: [String] = []) -> XCUIApplication {
        setProgress(title, seconds: 62)
        let app = launch(playing: title, arguments: arguments)
        XCTAssertTrue(waitForPlayback(in: app))
        TVTest.settle(3)
        TVTest.remote.press(.select)
        TVTest.settle(1)
        TVTest.remote.press(.down)
        TVTest.settle(1.5)
        return app
    }

    private func focusedLabel(in app: XCUIApplication) -> String {
        let focused = app.cells.matching(NSPredicate(format: "hasFocus == true")).firstMatch
        return focused.exists ? focused.label + focused.staticTexts.allElementsBoundByIndex.map(\.label).joined(separator: " ") : ""
    }

    private func text(in app: XCUIApplication, containing words: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", words)).firstMatch
    }
}
