import XCTest

/// A film kept on the phone, from the mock Plex server named in `CRUCIBLE_PHONE_MOCK`.
@MainActor
final class DownloadsTests: XCTestCase {
    private static let film = "Afterglow"
    /// Where nothing answers.
    private static let gone = "http://127.0.0.1:9"

    override func setUp() async throws { continueAfterFailure = false }

    /// The mock's library says its films are gigabytes long while each is a short clip, as a library does whose film was replaced: the
    /// download has to go by the file.
    func testAFilmPlaysFromThePhoneWhenItsServerIsGone() async throws {
        let home = try await IOSTest.launchAtHome()
        PhonePlayer.openFilm(home.app, Self.film)
        home.app.buttons["Download"].firstMatch.tap()
        XCTAssertTrue(home.app.buttons["Downloaded"].waitForExistence(timeout: 60), "the film was never downloaded")
        IOSTest.capture("01-downloaded", in: self)
        home.app.terminate()

        let app = IOSTest.launch(fresh: false, extraEnvironment: ["CRUCIBLE_PRO": "free", "CRUCIBLE_PHONE_MOCK": Self.gone, "CRUCIBLE_PLEXTV": Self.gone])
        let offline = app.buttons["Watch Downloads Offline"]
        XCTAssertTrue(offline.waitForExistence(timeout: 60), "nothing leads to the downloads")
        offline.tap()
        let row = app.cells.containing(NSPredicate(format: "label CONTAINS %@", Self.film)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20), "the download is not listed")
        IOSTest.capture("02-listed", in: self)
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.2)).tap()
        let play = app.buttons["Play \(Self.film)"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 4), "the page waits for a server that is gone")
        IOSTest.settle(1)
        IOSTest.capture("03-page", in: self)
        play.tap()
        IOSTest.settle(5)
        IOSTest.capture("04-plays", in: self)
        XCTAssertFalse(app.alerts.firstMatch.exists, "the download does not play")
        XCTAssertFalse(play.isHittable, "the player never opened")
        PhonePlayer.close(app)
    }
}
