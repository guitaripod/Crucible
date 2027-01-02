import XCTest

/// Clips to Make on Home, against the mock Plex server named in `CRUCIBLE_PHONE_MOCK`. The test stands in for the TV: it puts the mark
/// on the server while the phone is on Home.
@MainActor
final class ClipMarksTests: XCTestCase {
    private static let episode = "4012"
    private static let mark = "home.clipMark.\(episode)@65.0"

    private var mock = ""

    override func setUp() async throws {
        continueAfterFailure = false
        guard let named = ProcessInfo.processInfo.environment["CRUCIBLE_PHONE_MOCK"] else { throw XCTSkip("Needs the mock server named in CRUCIBLE_PHONE_MOCK") }
        mock = named
        _ = try await ask("/mock/reset")
    }

    override func tearDown() async throws {
        XCUIApplication().terminate()
        if !mock.isEmpty { _ = try await ask("/mock/reset") }
    }

    func testAMomentMarkedOnTheTVOpensTheEditorAndLeavesWhenRemoved() async throws {
        try await markOnTheTV()
        let app = IOSTest.launch(extraEnvironment: ["CRUCIBLE_PHONE_MOCK": mock, "CRUCIBLE_PLEXTV": mock, "CRUCIBLE_PRO": "pro", "CRUCIBLE_NO_PROMPTS": "1"])
        XCTAssertTrue(IOSTest.element(app, "home.tonight").waitForExistence(timeout: 90), "Home never came")
        let card = IOSTest.element(app, Self.mark)
        XCTAssertTrue(IOSTest.reach(card, in: app), "the mark is not on Home")
        IOSTest.capture("01-on-home", in: self)

        card.tap()
        let close = IOSTest.element(app, "clip.close")
        XCTAssertTrue(close.waitForExistence(timeout: 20), "the mark did not open the editor")
        IOSTest.capture("02-editor", in: self)
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 10))
        XCTAssertTrue(card.exists, "a clip that was not made still waits")

        card.press(forDuration: 1)
        let remove = app.buttons["Remove"]
        XCTAssertTrue(remove.waitForExistence(timeout: 5))
        remove.tap()
        XCTAssertTrue(card.waitForNonExistence(timeout: 10), "the mark stays on Home")
        IOSTest.settle(2)
        let left = String(decoding: try await ask("/playlists"), as: UTF8.self)
        XCTAssertFalse(left.contains("crucible-clips"), "the mark stays on the server")
    }

    // MARK: - The TV's side

    private func markOnTheTV() async throws {
        let identity = try JSONSerialization.jsonObject(with: try await ask("/identity")) as? [String: [String: Any]]
        let machine = try XCTUnwrap(identity?["MediaContainer"]?["machineIdentifier"] as? String)
        let uri = "server://\(machine)/com.plexapp.plugins.library/library/metadata/\(Self.episode)"
        let made = try JSONSerialization.jsonObject(with: try await ask("/playlists", "POST", ["type": "video", "title": "Clips to Make", "smart": "0", "uri": uri])) as? [String: [String: Any]]
        let playlist = try XCTUnwrap((made?["MediaContainer"]?["Metadata"] as? [[String: Any]])?.first?["ratingKey"] as? String)
        _ = try await ask("/playlists/\(playlist)", "PUT", ["summary": "crucible-clips: \(Self.episode)@65.0@\(Int(Date.now.timeIntervalSince1970))"])
    }

    private func ask(_ path: String, _ method: String = "GET", _ query: [String: String] = [:]) async throws -> Data {
        var parts = try XCTUnwrap(URLComponents(string: mock + path))
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var request = URLRequest(url: try XCTUnwrap(parts.url))
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return try await URLSession.shared.data(for: request).0
    }
}
