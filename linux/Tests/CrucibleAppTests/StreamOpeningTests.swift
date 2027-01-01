@testable import CrucibleApp
import CrucibleCore
import Foundation
import Testing

@Suite("Where a stream opens")
struct StreamOpeningTests {
    private static func stream(direct: Bool, opensWhereAsked: Bool = true) -> ResolvedStream {
        ResolvedStream(url: URL(string: "http://server/stream")!, isDirectPlay: direct, sessionId: "s", subtitles: [], audioTracks: [], markers: [],
                       opensWhereAsked: opensWhereAsked)
    }

    @Test func aFileOpensRightWhereTheViewerWas() {
        #expect(Self.stream(direct: true).opening(at: 61.7) == StreamOpening(offset: 0, opensAt: 61.7))
    }

    @Test func aStreamConvertedFromAPlaceOnHasItsZeroThere() {
        let opening = Self.stream(direct: false).opening(at: 61.7)
        #expect(opening == StreamOpening(offset: 61, opensAt: 0))
        #expect(opening.start == 61)
    }

    @Test func aConvertedStreamThatIsTheWholeTitleIsOpenedLikeAFile() {
        #expect(Self.stream(direct: false, opensWhereAsked: false).opening(at: 61.7) == StreamOpening(offset: 0, opensAt: 61.7))
    }

    @Test(arguments: [-1, 0, Double.nan, .infinity])
    func aPlaceThatIsNoneIsTheStart(position: Double) {
        #expect(Self.stream(direct: true).opening(at: position) == StreamOpening())
        #expect(Self.stream(direct: false).opening(at: position) == StreamOpening())
    }
}
