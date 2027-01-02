@testable import CrucibleApp
import CrucibleCore
import Foundation
import Testing

@Suite("Where a stream opens")
struct StreamOpeningTests {
    private static func stream(direct: Bool, opensWhereAsked: Bool = true, delivery: SubtitleDelivery = .none, subtitles: [PlexStream] = [],
                               chosen: Int? = nil) -> ResolvedStream {
        ResolvedStream(url: URL(string: "http://server/stream")!, isDirectPlay: direct, sessionId: "s", subtitles: subtitles, audioTracks: [], markers: [],
                       chosenSubtitleId: chosen, subtitleDelivery: delivery, opensWhereAsked: opensWhereAsked)
    }

    private static let subtitles = ["srt", "ass", "hdmv_pgs_subtitle"].enumerated().compactMap { index, codec in
        try? JSONDecoder().decode(PlexStream.self, from: Data(#"{"id":\#(index + 1),"streamType":3,"codec":"\#(codec)"}"#.utf8))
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

    /// mpv goes on telling the last file's place, and then 0, until the new file plays.
    @Test func aFileHasArrivedOnceItIsOpenAndTellsAPlaceOfItsOwn() {
        var file = ArrivingFile(place: 61)
        #expect(!file.hasArrived(at: 1200), "the place in the last file")
        file.isOpen = true
        #expect(!file.hasArrived(at: 0))
        #expect(file.hasArrived(at: 61.2))
    }

    /// A group begins an episode at its first moment and paused, and waits until everyone has it open.
    @Test func aFilePausedAtItsFirstMomentHasArrivedWithItsFirstPicture() {
        var file = ArrivingFile(place: 0, opensAtItsStart: true)
        file.isOpen = true
        #expect(!file.hasArrived(at: 0))
        file.hasPicture = true
        #expect(file.hasArrived(at: 0))
    }

    /// Emby marks none of the texts it sends as the one to show, so the player is told to show what came.
    @Test func aConvertedStreamShowsTheSubtitleItBringsAndNoOther() {
        let brought = FileTracks.openingOptions(of: Self.stream(direct: false, delivery: .track))
        #expect(brought.map { "\($0.key)=\($0.value)" } == ["sid=auto", "subs-fallback=yes"])
        for delivery in [SubtitleDelivery.none, .burned, .beside] {
            #expect(FileTracks.openingOptions(of: Self.stream(direct: false, delivery: delivery)).map { "\($0.key)=\($0.value)" } == ["sid=no"])
        }
    }

    @Test func aSubtitleThatComesAsAFileIsFetchedOnceTheStreamIsOpen() {
        let converted = { Self.stream(direct: false, opensWhereAsked: false, delivery: $0, subtitles: Self.subtitles, chosen: $1) }
        #expect(FileTracks.subtitleToFetch(for: converted(.beside, 2))?.id == 2)
        #expect(FileTracks.subtitleToFetch(for: converted(.none, nil)) == nil)
        #expect(FileTracks.subtitleToFetch(for: converted(.burned, 3)) == nil)
        #expect(FileTracks.subtitleToFetch(for: Self.stream(direct: true, delivery: .track, subtitles: Self.subtitles, chosen: 1)) == nil, "the file has it")
    }

    /// The picture goes on while the words change, unless they are drawn into it or the server keeps them to itself.
    @Test func wordsChangeWithoutAnotherStreamWhereverTheyCan() {
        #expect(Self.subtitles.count == 3)
        let converted = { Self.stream(direct: false, opensWhereAsked: $0, delivery: $1, subtitles: Self.subtitles, chosen: nil) }
        for subtitle in [nil, 1, 2] {
            #expect(FileTracks.switchesInPlace(toSubtitle: subtitle, of: converted(false, .none)))
            #expect(FileTracks.switchesInPlace(toSubtitle: subtitle, of: converted(false, .beside)))
            #expect(!FileTracks.switchesInPlace(toSubtitle: subtitle, of: converted(false, .burned)), "it stays in the picture")
            #expect(!FileTracks.switchesInPlace(toSubtitle: subtitle, of: converted(true, .track)), "a Plex server sends its own")
        }
        #expect(!FileTracks.switchesInPlace(toSubtitle: 3, of: converted(false, .beside)), "pictures of words have to be drawn in")
        #expect(!FileTracks.switchesInPlace(toSubtitle: 9, of: converted(false, .beside)))
        #expect(FileTracks.switchesInPlace(toSubtitle: 3, of: Self.stream(direct: true)))
    }

    @Test func aStreamSwitchedInPlaceIsTheSameStream() {
        let converted = Self.stream(direct: false, opensWhereAsked: false, subtitles: Self.subtitles)
        let shown = converted.playing(audio: nil, subtitle: 2)
        #expect(shown.subtitleDelivery == .beside && shown.chosenSubtitleId == 2 && !shown.isDirectPlay && !shown.opensWhereAsked)
        #expect(shown.playing(audio: nil, subtitle: nil).subtitleDelivery == SubtitleDelivery.none)
        #expect(Self.stream(direct: true).playing(audio: 4, subtitle: 1).subtitleDelivery == .track)
    }
}
