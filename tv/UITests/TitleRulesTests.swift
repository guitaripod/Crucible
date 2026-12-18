import XCTest

/// A show's own Playback Settings on the Apple TV: the page the show's actions open, the rule it keeps there listed in
/// Settings › Playback › Shows & Movies, and the same page reached from that list giving it back to Settings.
@MainActor
final class TitleRulesTests: TVTestCase {
    private static let saltRoad = "2001"

    override func setUp() {
        continueAfterFailure = false
    }

    func testAShowsPlaybackSettingsKeepItsIntrosOffWhichSettingsListsAndTakesBack() {
        let app = TVTest.launch()
        XCTAssertTrue(app.tabBars.firstMatch.waitForExistence(timeout: 30))
        TVTest.settle()
        openShowPage(app)

        XCTAssertTrue(AppNavigation.move(app, .right, untilFocusHasPrefix: "detail.action.titleRules"), "the show's page has no Playback Settings")
        TVTest.remote.press(.select)
        let intros = YouNavigation.row(app, "titleRules.skip.intro")
        XCTAssertTrue(intros.waitForExistence(timeout: 15), "Playback Settings has no Intros")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "titleRules.skip.intro"), "Intros does not take focus")
        XCTAssertTrue(YouNavigation.row(app, "titleRules.autoplay").exists, "a show's page has no Autoplay Next Episode")
        XCTAssertTrue(YouNavigation.row(app, "titleRules.countdown").exists, "a show's page has no Up Next countdown")
        XCTAssertFalse(YouNavigation.row(app, "titleRules.reset").isEnabled, "a show with nothing of its own has nothing to give back")
        TVTest.settle()
        TVTest.capture("01-show-playback-settings", in: self)

        TVTest.remote.press(.select)
        let off = app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'choice.' AND label BEGINSWITH 'Off'")).firstMatch
        XCTAssertTrue(off.waitForExistence(timeout: 10), "Intros offers no Off")
        YouNavigation.moveFocus(app, to: off.identifier)
        TVTest.remote.press(.select)
        TVTest.settle()
        TVTest.capture("02-intros-off", in: self)
        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "titleRules.skip.intro"), "Back does not return to Intros")
        XCTAssertEqual(value(of: intros), "Off", "Intros does not show the show's own Off")

        TVTest.remote.press(.menu)
        TVTest.settle()
        YouNavigation.openYouTab(app)
        YouNavigation.openRow(app, "you.playback")
        let list = YouNavigation.row(app, "playback.dest.titleRules")
        YouNavigation.moveFocus(app, to: "playback.dest.titleRules")
        XCTAssertEqual(value(of: list), "1 Title", "Shows & Movies does not count the show")
        TVTest.capture("03-playback-shows-and-movies", in: self)
        TVTest.remote.press(.select)

        let show = app.descendants(matching: .any).matching(NSPredicate(format: "identifier ENDSWITH %@", "/\(Self.saltRoad)")).firstMatch
        XCTAssertTrue(show.waitForExistence(timeout: 15), "Shows & Movies does not list the show")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: show.identifier), "the show's row does not take focus")
        XCTAssertTrue(show.label.contains("Intros: Off"), "the row does not say what the show does: \(show.label)")
        TVTest.settle()
        TVTest.capture("04-shows-and-movies", in: self)
        TVTest.remote.press(.select)

        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "titleRules.skip.intro", timeout: 15), "the list does not open the show's page")
        XCTAssertEqual(value(of: intros), "Off", "the page from the list does not show the show's own Off")
        YouNavigation.openRow(app, "titleRules.reset")
        XCTAssertTrue(value(of: intros).hasPrefix("Default ("), "Use Settings for Everything left Intros at \(value(of: intros))")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "titleRules.skip.intro"), "focus stayed on Use Settings for Everything, now greyed out")
        TVTest.capture("05-given-back", in: self)

        TVTest.remote.press(.menu)
        let empty = app.staticTexts["No show or movie has settings of its own yet."]
        XCTAssertTrue(empty.waitForExistence(timeout: 10), "Shows & Movies still lists a show that follows Settings again")
        TVTest.settle()
        TVTest.capture("06-shows-and-movies-empty", in: self)
    }

    /// Opens the show's page from outside, the way Top Shelf does, and brings focus down from the tab bar to its Play.
    private func openShowPage(_ app: XCUIApplication) {
        AppNavigation.openFromOutside("crucible://item/\(Self.saltRoad)?type=show", in: self)
        XCTAssertTrue(app.buttons["detail.action.primary"].waitForExistence(timeout: 30), "the show's page never appeared")
        TVTest.settle()
        if !TVTest.waitForFocus(on: app, identifier: "detail.action.primary", timeout: 2) {
            TVTest.remote.press(.down)
        }
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.action.primary", timeout: 10), "Play never took focus")
    }

    private func value(of element: XCUIElement) -> String {
        (element.value as? String) ?? ""
    }
}
