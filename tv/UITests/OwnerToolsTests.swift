import XCTest

/// The server owner's tools on Apple TV, against the mock, whose plex.tv says the account owns the server: Stop Stream in Server
/// Activity's long-press menu, the Server Dashboard under You, Manage (Refresh, Fix Match, Edit Details) and Change Artwork in a title's
/// long-press menu on Home, and Manage on a library's header.
@MainActor
final class OwnerToolsTests: TVTestCase {
    private var mockURL: String { ProcessInfo.processInfo.environment["CRUCIBLE_MOCK"] ?? "" }

    /// Presses Down until the open menu's item labelled `label` has focus; returns whether it got there.
    private func focusMenuItem(_ app: XCUIApplication, _ label: String, limit: Int = 12) -> Bool {
        for _ in 0..<limit {
            if focusIsOn(app, label) { return true }
            TVTest.remote.press(.down)
            TVTest.settle(0.5)
        }
        return focusIsOn(app, label)
    }

    /// A menu item takes focus as an unlabelled cell whose child carries the title.
    private func focusIsOn(_ app: XCUIApplication, _ label: String) -> Bool {
        let focused = AppNavigation.focusedElement(app)
        return focused.label == label || focused.descendants(matching: .any).matching(NSPredicate(format: "label == %@", label)).count > 0
    }

    private func mockJSON(_ path: String) -> [String: Any]? {
        guard let url = URL(string: mockURL + path), let data = TVTest.fetch(url) else { return nil }
        return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
    }

    private func mockItem(_ ratingKey: String) -> [String: Any]? {
        let container = mockJSON("/library/metadata/\(ratingKey)")?["MediaContainer"] as? [String: Any]
        return (container?["Metadata"] as? [[String: Any]])?.first
    }

    /// Moves focus within an alert until its button labelled `label` has it. tvOS 26 lays the buttons out side by side and older
    /// systems stack them, so both axes are tried.
    private func focusAlertButton(_ app: XCUIApplication, _ label: String) -> Bool {
        for direction in [XCUIRemote.Button.down, .right, .left, .up] {
            if AppNavigation.focusedElement(app).label == label { return true }
            TVTest.remote.press(direction)
            TVTest.settle(0.5)
        }
        return AppNavigation.focusedElement(app).label == label
    }

    /// Opens the long-press menu of a Continue Watching card on Home (the first, or the one with rating key `card`) and its
    /// Manage submenu; returns the card's rating key.
    private func openManageMenu(_ app: XCUIApplication, card: String? = nil) -> String {
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "home.card.continueWatching.", limit: 6), "focus never reached Continue Watching")
        if let card {
            XCTAssertTrue(AppNavigation.move(app, .right, untilFocusHasPrefix: "home.card.continueWatching.\(card)", limit: 6), "focus never reached card \(card)")
        }
        let key = AppNavigation.focusedIdentifier(app).replacingOccurrences(of: "home.card.continueWatching.", with: "")
        TVTest.remote.longPress(.select, duration: 1.6)
        TVTest.settle(1.0)
        XCTAssertTrue(focusMenuItem(app, "Manage"), "the owner's title menu has no Manage")
        TVTest.remote.press(.select)
        TVTest.settle(1.0)
        return key
    }

    func testTheDashboardShowsLoadTasksAndTheUpdate() {
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_PLEXTV": mockURL])
        YouNavigation.openYouTab(app)
        YouNavigation.openRow(app, "you.dashboard")
        let load = AppNavigation.element(app, "dashboard.load")
        XCTAssertTrue(load.waitForExistence(timeout: 20), "the dashboard shows no load")
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "dashboard.update", timeout: 20) || AppNavigation.element(app, "dashboard.update").waitForExistence(timeout: 20), "the dashboard offers no server update")
        XCTAssertTrue((load.value as? String ?? load.label).contains("CPU"), "the load row reads \(load.label)")
        TVTest.capture("05-dashboard", in: self)
        YouNavigation.moveFocus(app, to: "dashboard.update")
        TVTest.remote.press(.select)
        let notes = app.alerts.firstMatch
        XCTAssertTrue(notes.waitForExistence(timeout: 10), "the update showed no release notes")
        XCTAssertTrue(notes.buttons["Install Now"].exists)
        TVTest.capture("06-release-notes", in: self)
        TVTest.remote.press(.menu)
    }

    func testFixMatchListsCandidatesAndMatchesOne() {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_PLEXTV": mockURL])
        _ = openManageMenu(app, card: "1002")
        XCTAssertTrue(focusMenuItem(app, "Fix Match…"), "Manage offers no Fix Match")
        TVTest.remote.press(.select)
        let first = AppNavigation.firstElement(app, prefix: "fixMatch.result.")
        XCTAssertTrue(first.waitForExistence(timeout: 20), "Fix Match listed no candidates")
        TVTest.settle(1)
        TVTest.capture("07-fix-match", in: self)
        XCTAssertEqual(app.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'fixMatch.result.'")).count, 3)
        YouNavigation.moveFocus(app, to: "fixMatch.search")
        TVTest.remote.press(.down)
        TVTest.remote.press(.down)
        TVTest.remote.press(.select)
        let confirm = app.alerts.firstMatch
        XCTAssertTrue(confirm.waitForExistence(timeout: 10), "picking a candidate asked for no confirmation")
        TVTest.capture("08-fix-match-confirm", in: self)
        XCTAssertTrue(confirm.buttons["Match"].exists)
        XCTAssertTrue(focusAlertButton(app, "Match"), "focus never reached Match")
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(AppNavigation.element(app, "fixMatch.search"), timeout: 20), "Fix Match stayed open after matching")
    }

    func testEditDetailsOpensTheKeyboardAndSavesWhatChanged() {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_PLEXTV": mockURL])
        let key = openManageMenu(app)
        XCTAssertTrue(focusMenuItem(app, "Edit Details…"), "Manage offers no Edit Details")
        TVTest.remote.press(.select)
        let title = AppNavigation.element(app, "editDetails.title")
        XCTAssertTrue(title.waitForExistence(timeout: 20), "Edit Details shows no Title row")
        XCTAssertFalse(AppNavigation.element(app, "editDetails.save").isEnabled, "Save is on before anything changed")
        let original = mockItem(key)?["title"] as? String ?? ""
        TVTest.settle(1)
        TVTest.remote.press(.select)
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "Select on Title opened no text field")
        TVTest.remote.press(.select)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "Select on the text field opened no keyboard")
        TVTest.settle(1.5)
        app.typeText("!")
        TVTest.settle(1)
        TVTest.capture("09-edit-title", in: self)
        for _ in 0..<6 where AppNavigation.focusedElement(app).label.lowercased() != "done" {
            TVTest.remote.press(.down)
            TVTest.settle(0.4)
        }
        XCTAssertEqual(AppNavigation.focusedElement(app).label.lowercased(), "done", "focus never reached the keyboard's done button")
        TVTest.remote.press(.select)
        TVTest.settle(1)
        XCTAssertTrue(app.alerts.firstMatch.buttons["Done"].exists, "the alert has no Done button")
        XCTAssertTrue(focusAlertButton(app, "Done"), "focus never reached Done")
        TVTest.remote.press(.select)
        TVTest.settle(1)
        XCTAssertTrue(AppNavigation.element(app, "editDetails.save").isEnabled, "Save stayed off after editing the title")
        YouNavigation.moveFocus(app, to: "editDetails.save")
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(AppNavigation.element(app, "editDetails.save"), timeout: 20), "Edit Details stayed open after saving")
        TVTest.settle(1)
        XCTAssertEqual(mockItem(key)?["title"] as? String, original + "!", "the server never got the new title")
    }

    /// Change Artwork in a card's own menu: Select opens a picture over the whole screen, right goes to the next, Menu comes
    /// back to the grid on the picture last seen, another place opens its own, and Use This Picture makes it the title's.
    func testChangingTheArtworkFromACardsMenu() {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_PLEXTV": mockURL])
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "home.card.continueWatching.", limit: 6), "focus never reached Continue Watching")
        let key = AppNavigation.focusedIdentifier(app).replacingOccurrences(of: "home.card.continueWatching.", with: "")
        TVTest.remote.longPress(.select, duration: 1.6)
        TVTest.settle(1.0)
        XCTAssertTrue(focusMenuItem(app, "Change Artwork…"), "the card's menu offers no Change Artwork")
        TVTest.capture("10-artwork-menu", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(AppNavigation.element(app, "tv.chip.episode").waitForExistence(timeout: 20), "the episode's pictures never opened")
        TVTest.settle(2.5)
        TVTest.capture("11-artwork-grid", in: self)
        let first = AppNavigation.focusedIdentifier(app)
        XCTAssertTrue(first.hasPrefix("artwork."), "the focus is not on the picture in use")
        let show = mockItem(key)?["grandparentRatingKey"] as? String ?? ""
        let before = mockItem(show)?["thumb"] as? String
        TVTest.remote.press(.select)
        let caption = app.staticTexts["artwork.caption"]
        XCTAssertTrue(caption.waitForExistence(timeout: 10), "Select did not open the picture")
        TVTest.settle(1.5)
        TVTest.capture("12-artwork-viewer-in-use", in: self)
        XCTAssertTrue(caption.label.hasPrefix("1 / "), "the viewer opened on \(caption.label)")
        XCTAssertFalse(app.buttons["Save to Photos"].exists || app.buttons["Share"].exists, "Apple TV offers to save or share")
        TVTest.remote.press(.right)
        TVTest.settle(1.5)
        XCTAssertTrue(caption.label.hasPrefix("2 / "), "right did not go to the second picture: \(caption.label)")
        TVTest.capture("13-artwork-viewer-next", in: self)
        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForNoElement(caption, timeout: 10), "Menu did not close the viewer")
        TVTest.settle(1)
        let second = AppNavigation.focusedIdentifier(app)
        XCTAssertTrue(second.hasPrefix("artwork.") && second != first, "the focus did not come back on the picture last seen: \(second)")
        TVTest.capture("14-artwork-back-in-grid", in: self)
        XCTAssertTrue(AppNavigation.move(app, .up, untilFocusHasPrefix: "tv.chip.", limit: 3), "focus never reached the places")
        XCTAssertTrue(AppNavigation.move(app, .right, untilFocusHasPrefix: "tv.chip.show", limit: 3) || AppNavigation.move(app, .left, untilFocusHasPrefix: "tv.chip.show", limit: 3),
                      "focus never reached Show")
        TVTest.remote.press(.select)
        TVTest.settle(2)
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "artwork.", limit: 2), "focus never reached the show's posters")
        TVTest.settle(1.5)
        TVTest.capture("15-artwork-posters", in: self)
        TVTest.remote.press(.right)
        TVTest.settle(0.5)
        TVTest.remote.longPress(.select, duration: 1.6)
        TVTest.settle(1)
        XCTAssertTrue(focusMenuItem(app, "Use This Picture"), "holding Select on a poster does not offer it")
        TVTest.capture("15-artwork-poster-menu", in: self)
        TVTest.remote.press(.menu)
        TVTest.settle(1)
        TVTest.remote.press(.select)
        XCTAssertTrue(caption.waitForExistence(timeout: 10), "Select did not open the poster")
        TVTest.settle(1)
        TVTest.remote.press(.right)
        TVTest.settle(1.5)
        TVTest.capture("16-artwork-poster-viewer", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(TVTest.waitForNoElement(caption, timeout: 15), "the viewer stayed open after choosing")
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "home.card.continueWatching.", limit: 1), "the screen stayed open after choosing")
        TVTest.settle(2)
        TVTest.capture("17-artwork-changed", in: self)
        XCTAssertNotEqual(mockItem(show)?["thumb"] as? String, before, "the show kept its poster")
    }

    func testALibraryHeaderOffersManageAndScans() {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_PLEXTV": mockURL])
        AppNavigation.selectTab("Movies", in: app)
        let manage = AppNavigation.element(app, "tv.library.manage")
        XCTAssertTrue(manage.waitForExistence(timeout: 30), "the library header has no Manage button for the owner")
        TVTest.settle(1.5)
        TVTest.remote.press(.down)
        TVTest.settle(0.8)
        XCTAssertTrue(AppNavigation.move(app, .up, untilFocusHasPrefix: "tv.chip.all", limit: 4))
        XCTAssertTrue(AppNavigation.move(app, .right, untilFocusHasPrefix: "tv.library.manage", limit: 12), "focus never reached Manage")
        TVTest.remote.press(.select)
        TVTest.settle(1)
        XCTAssertTrue(focusMenuItem(app, "Scan Library Files"), "Manage offers no Scan Library Files")
        TVTest.capture("11-library-manage", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(app.alerts["Sent to Your Server"].waitForExistence(timeout: 15), "scanning gave no word that the server took it")
        let activities = (mockJSON("/activities")?["MediaContainer"] as? [String: Any])?["Activity"] as? [[String: Any]]
        XCTAssertEqual(activities?.count, 1, "the mock never saw the scan")
    }

    /// Manage ▸ Clean Up lists the kinds of trouble with how many, and the first opens its grid; start the mock with
    /// `MOCK_DUPLICATES=1` for a duplicate to open, else it says the library is clean.
    func testALibrarysManageMenuOpensCleanUp() {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_PLEXTV": mockURL])
        AppNavigation.selectTab("Movies", in: app)
        XCTAssertTrue(AppNavigation.element(app, "tv.library.manage").waitForExistence(timeout: 30), "the library header has no Manage button for the owner")
        TVTest.settle(1.5)
        TVTest.remote.press(.down)
        TVTest.settle(0.8)
        XCTAssertTrue(AppNavigation.move(app, .up, untilFocusHasPrefix: "tv.chip.all", limit: 4))
        XCTAssertTrue(AppNavigation.move(app, .right, untilFocusHasPrefix: "tv.library.manage", limit: 12), "focus never reached Manage")
        TVTest.remote.press(.select)
        TVTest.settle(1)
        XCTAssertTrue(focusMenuItem(app, "Clean Up"), "Manage offers no Clean Up")
        TVTest.remote.press(.select)
        let kinds = ["Duplicates", "Several Versions", "Not Matched", "Needs a Look", "Left Alone", "Under a Minute", "Nothing to Clean Up"]
        var shown: String?
        for _ in 0..<40 where shown == nil {
            shown = kinds.first { app.descendants(matching: .any).matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", $0, "\($0),")).count > 0 }
            if shown == nil { TVTest.settle(0.5) }
        }
        XCTAssertNotNil(shown, "Clean Up listed no kind of trouble and did not say the library is clean")
        TVTest.capture("14-clean-up-kinds", in: self)
        guard let kind = shown, kind != "Nothing to Clean Up" else { return }
        TVTest.remote.press(.select)
        let screenTitle = app.descendants(matching: .any).matching(NSPredicate(format: "label BEGINSWITH %@", "\(kind). ")).firstMatch
        XCTAssertTrue(screenTitle.waitForExistence(timeout: 20), "\(kind) never opened its grid")
        TVTest.settle(2)
        TVTest.capture("15-clean-up-grid", in: self)
    }

    func testEveryControlOfAnOwnersLibraryHeaderTakesTheFocusOnScreen() {
        walkMoviesHeader(arguments: [], capture: "12-library-header")
    }

    func testEveryControlOfAnOwnersLibraryHeaderTakesTheFocusOnScreenInGerman() {
        walkMoviesHeader(arguments: ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"], capture: "13-library-header-german")
    }

    private func walkMoviesHeader(arguments: [String], capture: String) {
        continueAfterFailure = false
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_PLEXTV": mockURL], arguments: arguments)
        AppNavigation.selectTab("Movies", in: app)
        LibraryHeaderWalk.walk(app, capture: capture, in: self)
    }

    func testStoppingAStreamTakesItOffServerActivity() {
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_PLEXTV": mockURL])
        YouNavigation.openYouTab(app)
        YouNavigation.openRow(app, "you.activity")
        let stream = AppNavigation.element(app, "grid.1001")
        XCTAssertTrue(stream.waitForExistence(timeout: 30), "Server Activity shows no stream of Halcyon")
        XCTAssertTrue(AppNavigation.move(app, .left, untilFocusHasPrefix: "grid.1001", limit: 3), "focus never reached the Halcyon stream")
        TVTest.remote.longPress(.select, duration: 1.6)
        TVTest.settle(1.0)
        XCTAssertTrue(focusMenuItem(app, "Stop Stream…"), "the owner's stream menu has no Stop Stream")
        TVTest.capture("01-stop-stream", in: self)
        TVTest.remote.press(.select)
        TVTest.settle(1.0)
        XCTAssertTrue(focusMenuItem(app, "Maintenance, back soon."), "Stop Stream offers no reasons")
        TVTest.capture("02-reasons", in: self)
        TVTest.remote.press(.select)
        let gone = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: stream)
        XCTAssertEqual(XCTWaiter().wait(for: [gone], timeout: 20), .completed, "the stopped stream stayed in Server Activity")
        XCTAssertTrue(AppNavigation.element(app, "grid.4012").exists, "the other stream went too")
    }

    func testATitlesMenuOffersManageAndRefreshesItsMetadata() {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_PLEXTV": mockURL])
        XCTAssertTrue(AppNavigation.move(app, .down, untilFocusHasPrefix: "home.card.continueWatching.", limit: 6), "focus never reached Continue Watching")
        TVTest.remote.longPress(.select, duration: 1.6)
        TVTest.settle(1.0)
        XCTAssertTrue(focusMenuItem(app, "Manage"), "the owner's title menu has no Manage")
        TVTest.remote.press(.select)
        TVTest.settle(1.0)
        XCTAssertTrue(focusMenuItem(app, "Refresh Metadata"), "Manage offers no Refresh Metadata")
        TVTest.capture("03-manage", in: self)
        TVTest.remote.press(.select)
        XCTAssertTrue(app.alerts["Sent to Your Server"].waitForExistence(timeout: 15), "refreshing gave no word that the server took it")
        TVTest.capture("04-sent", in: self)
    }
}
