import XCTest

/// What Info says of a Matroska film that the app opens itself. A simulator cannot, so the run poses as a device that did (`StreamPose`). The
/// mock lends the film to Halcyon; started with `MOCK_ORIGINAL_DISC=1` it describes it as a whole 4K disc, as the store's picture shows it.
@MainActor
final class OriginalFilesTests: PlayerTestCase {
    override func setUp() {
        super.setUp()
        setFlags("original=\(Self.movie)")
    }

    override func tearDown() {
        setFlags("original=0")
        super.tearDown()
    }

    func testInfoSaysThatTheFileIsOpenedHere() {
        setProgress(Self.movie, seconds: 30)
        let app = launch(playing: Self.movie, environment: ["CRUCIBLE_PRO": "lifetime", "CRUCIBLE_POSE_ORIGINAL": "1", "CRUCIBLE_MOCK_NAME": "Nimbus"])
        XCTAssertTrue(waitForPlayback(in: app))
        TVTest.settle(6)
        TVTest.remote.press(.select)
        TVTest.remote.press(.down)
        TVTest.settle(1.5)
        TVTest.capture("01-info", in: self)
        TVTest.remote.press(.down)
        TVTest.settle(1)
        TVTest.remote.press(.down)
        TVTest.settle(1.5)
        TVTest.capture("02-how-it-streams", in: self)
        let says = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Original file, opened here'")).firstMatch
        XCTAssertTrue(says.exists, "Info does not say that the file is opened here")
    }
}
