import XCTest

/// Sharing from an Apple TV: the code a phone scans to open a title's or a list's page on the web.
@MainActor
final class SharingTests: TVTestCase {
    private func step(_ app: XCUIApplication, _ button: XCUIRemote.Button, until identifier: String, limit: Int = 14) {
        for _ in 0 ..< limit {
            if AppNavigation.focusedIdentifier(app).hasPrefix(identifier) { return }
            TVTest.remote.press(button)
            TVTest.settle(0.45)
        }
        XCTAssertTrue(AppNavigation.focusedIdentifier(app).hasPrefix(identifier), "focus never reached \(identifier), stopped on \(AppNavigation.focusedIdentifier(app))")
    }

    private func expectCode(_ app: XCUIApplication, address: String) {
        let code = AppNavigation.element(app, "share.code")
        XCTAssertTrue(code.waitForExistence(timeout: 20), "the code screen never opened")
        let shown = AppNavigation.element(app, "share.address")
        XCTAssertTrue(shown.waitForExistence(timeout: 30), "no address appeared beside the code")
        XCTAssertTrue(shown.label.hasPrefix(address), shown.label)
        TVTest.settle(1.0)
    }

    func testATitleOpensItsCode() {
        let app = TVTest.launch(extraEnvironment: ["CRUCIBLE_STYLE": "dark", "CRUCIBLE_OPEN_LINK": "crucible://item/1003?type=movie"])
        XCTAssertTrue(app.buttons["detail.action.primary"].waitForExistence(timeout: 40), "detail never appeared")
        TVTest.settle(1.5)
        step(app, .down, until: "detail.action.primary", limit: 4)
        step(app, .right, until: "detail.action.share")
        TVTest.capture("01-share-focused", in: self)
        TVTest.remote.press(.select)
        expectCode(app, address: "crucible.midgarcorp.cc/movie/901003")
        TVTest.capture("02-code", in: self)
        TVTest.remote.press(.menu)
        XCTAssertTrue(TVTest.waitForFocus(on: app, identifier: "detail.action.share"), "Menu must return to Share")
    }

    func testACollectionOpensItsCode() {
        let app = AppNavigation.launchHome(extraEnvironment: ["CRUCIBLE_STYLE": "dark"])
        AppNavigation.selectTab("Movies", in: app)
        XCTAssertTrue(AppNavigation.element(app, "tv.library.collections").waitForExistence(timeout: 30), "the library header has no Collections button")
        TVTest.settle(1.5)
        TVTest.remote.press(.down)
        TVTest.settle(0.8)
        step(app, .up, until: "tv.chip.all", limit: 4)
        step(app, .right, until: "tv.library.collections", limit: 10)
        TVTest.remote.press(.select)
        XCTAssertTrue(AppNavigation.element(app, "grid.9101").waitForExistence(timeout: 20), "the Collections screen lists no Salvage Stories")
        TVTest.settle(1.5)
        TVTest.remote.longPress(.select, duration: 1.6)
        XCTAssertTrue(app.descendants(matching: .any)["Share List"].firstMatch.waitForExistence(timeout: 10), "a collection's menu has no Share List")
        TVTest.settle(0.8)
        TVTest.remote.press(.down)
        TVTest.settle(0.6)
        TVTest.capture("01-collection-menu", in: self)
        TVTest.remote.press(.select)
        expectCode(app, address: "crucible.midgarcorp.cc/list/")
        TVTest.capture("02-code", in: self)
    }
}
