import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebLiveCaptionPlaylistTests {
    @Test func readsSegmentsTheirSequenceAndTheirDurations() throws {
        let address = "https://manifest.googlevideo.com/api/manifest/hls_playlist/expire/1/ei/x/ip/1/id/abc.1/itag/0/playlist_type/DVR/source/yt_live_broadcast/file/index.m3u8?sig=abc,def"
        let playlist = try #require(WebLiveCaptionPlaylist("""
        #EXTM3U
        #EXT-X-VERSION:3
        #EXT-X-TARGETDURATION:6
        #EXT-X-MEDIA-SEQUENCE:42
        #EXT-X-PROGRAM-DATE-TIME:2026-12-08T10:00:00.000Z
        # a comment

        #EXTINF:6.000,
        \(address)
        #EXTINF:4.500,
        https://captions.example/second.vtt

        #EXTINF:5.250,
        https://captions.example/third.vtt
        """))
        #expect(playlist.segments.count == 3)
        #expect(playlist.segments.map(\.sequence) == [42, 43, 44])
        #expect(playlist.segments.map(\.duration) == [6, 4.5, 5.25])
        #expect(playlist.segments[0].address == address)
        #expect(playlist.segments[1].address == "https://captions.example/second.vtt")
    }

    @Test func defaultsTheRunningCountAndTheTargetDuration() throws {
        let playlist = try #require(WebLiveCaptionPlaylist("""
        #EXTM3U
        https://captions.example/one.vtt
        """))
        #expect(playlist.segments.map(\.sequence) == [0])
        #expect(playlist.segments.map(\.duration) == [5])
    }

    @Test func aPlaylistWithoutSegmentsIsNil() {
        #expect(WebLiveCaptionPlaylist("""
        #EXTM3U
        #EXT-X-TARGETDURATION:5
        #EXT-X-ENDLIST
        """) == nil)
        #expect(WebLiveCaptionPlaylist("  \n\n") == nil)
    }
}

@Suite struct WebLiveCaptionSegmentTests {
    @Test func movesCuesByTheTimestampMap() throws {
        let segment = try #require(WebLiveCaptionSegment("""
        WEBVTT
        X-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:180000

        00:00:01.000 --> 00:00:03.500
          Hello there
          second line

        00:00:04.000 --> 00:00:06.000
        Next
        """))
        #expect(segment.cues.map(\.start) == [3, 6])
        #expect(segment.cues.map(\.end) == [5.5, 8])
        #expect(segment.cues.map(\.text) == ["Hello there\nsecond line", "Next"])
    }

    @Test func readsShortTimesAndMovesThemByTheMapsLocalTime() throws {
        let segment = try #require(WebLiveCaptionSegment("""
        WEBVTT
        X-TIMESTAMP-MAP=LOCAL:00:05.000,MPEGTS:900000

        00:10.000 --> 00:12.000
        Short
        """))
        let cue = try #require(segment.cues.first)
        #expect(cue.start == 15)
        #expect(cue.end == 17)
        #expect(cue.text == "Short")
    }

    @Test func aSegmentWithoutATimestampMapIsNil() {
        #expect(WebLiveCaptionSegment("""
        WEBVTT

        00:00:01.000 --> 00:00:02.000
        No map
        """) == nil)
    }

    @Test func aWhiteSegmentHoldsNoCues() throws {
        let segment = try #require(WebLiveCaptionSegment("  \n\t\n"))
        #expect(segment.cues.isEmpty)
    }

    @Test func keepsOnlyCuesThatSaySomething() throws {
        let segment = try #require(WebLiveCaptionSegment("""
        WEBVTT
        X-TIMESTAMP-MAP=LOCAL:00:00.000,MPEGTS:0

        00:00:01.000 --> 00:00:02.000

        00:00:03.000 --> 00:00:04.000
        Said
        """))
        #expect(segment.cues.map(\.text) == ["Said"])
    }
}

@Suite struct WebLiveCaptionFeedTests {
    private func playlist(first: Int, count: Int) -> String {
        var lines = ["#EXTM3U", "#EXT-X-TARGETDURATION:4", "#EXT-X-MEDIA-SEQUENCE:\(first)"]
        for index in 0..<count {
            lines.append("#EXTINF:4.000,")
            lines.append("https://captions.example/\(first + index).vtt")
        }
        return lines.joined(separator: "\n")
    }

    private func segmentText(cues: [(start: Double, end: Double, text: String)]) -> String {
        var lines = ["WEBVTT", "X-TIMESTAMP-MAP=LOCAL:00:00:00.000,MPEGTS:0"]
        for cue in cues {
            lines.append("")
            lines.append("\(stamp(cue.start)) --> \(stamp(cue.end))")
            lines.append(contentsOf: cue.text.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
        }
        return lines.joined(separator: "\n")
    }

    private func stamp(_ seconds: Double) -> String {
        let total = max(0, Int((seconds * 1000).rounded()))
        let milliseconds = total % 1000
        let whole = total / 1000
        return String(format: "%02d:%02d:%02d.%03d", whole / 3600, (whole % 3600) / 60, whole % 60, milliseconds)
    }

    @Test func theFirstReadTakesTheLastThreeSegments() {
        var feed = WebLiveCaptionFeed()
        #expect(feed.playlist(playlist(first: 10, count: 11)).map(\.sequence) == [18, 19, 20])
    }

    @Test func laterReadsTakeTheHighestRecordedAndEverythingAfterIt() {
        var feed = WebLiveCaptionFeed()
        _ = feed.playlist(playlist(first: 10, count: 11))
        feed.segment(segmentText(cues: []), sequence: 20)
        #expect(feed.playlist(playlist(first: 10, count: 11)).map(\.sequence) == [20])
        #expect(feed.playlist(playlist(first: 10, count: 14)).map(\.sequence) == [20, 21, 22, 23])
    }

    @Test func aReadNeverTakesMoreThanTheLastTwelveSegments() {
        var feed = WebLiveCaptionFeed()
        _ = feed.playlist(playlist(first: 1, count: 30))
        feed.segment(segmentText(cues: []), sequence: 1)
        #expect(feed.playlist(playlist(first: 1, count: 30)).map(\.sequence) == Array(19...30))
    }

    @Test func aWhiteEdgeSegmentClearsWhatTheSequenceHeld() {
        var feed = WebLiveCaptionFeed()
        feed.segment(segmentText(cues: [(start: 100, end: 101, text: "Gone")]), sequence: 4)
        #expect(feed.document(base: 0, around: 100) != nil)
        feed.segment("  \n\t\n", sequence: 4)
        #expect(feed.document(base: 0, around: 100) == nil)
    }

    @Test func malformedTextNeverStopsTheFeed() {
        var feed = WebLiveCaptionFeed()
        feed.segment("not a caption segment", sequence: 1)
        feed.segment("""
        WEBVTT

        00:00:01.000 --> 00:00:02.000
        No map
        """, sequence: 2)
        #expect(feed.document(base: 0, around: 0) == nil)
    }

    @Test func movesCuesOntoThePlayersTimeline() {
        var feed = WebLiveCaptionFeed()
        feed.segment(segmentText(cues: [(start: 200.5, end: 202.5, text: "Hello")]), sequence: 1)
        #expect(feed.document(base: 200, around: 201) == "WEBVTT\n\n00:00:00.500 --> 00:00:02.500\nHello\n")
    }

    @Test func clampsOnlyAStartBeforeTheBase() {
        var feed = WebLiveCaptionFeed()
        feed.segment(segmentText(cues: [(start: 100, end: 102, text: "Now")]), sequence: 1)
        #expect(feed.document(base: 101, around: 101) == "WEBVTT\n\n00:00:00.001 --> 00:00:01.000\nNow\n")
        var exact = WebLiveCaptionFeed()
        exact.segment(segmentText(cues: [(start: 200, end: 202, text: "At base")]), sequence: 1)
        #expect(exact.document(base: 200, around: 201) == "WEBVTT\n\n00:00:00.000 --> 00:00:02.000\nAt base\n")
    }

    @Test func keepsOnlyCuesInsideTheWindow() throws {
        var feed = WebLiveCaptionFeed()
        feed.segment(segmentText(cues: [
            (start: 400, end: 401, text: "Late"),
            (start: 100, end: 101, text: "Early"),
            (start: 200, end: 201, text: "Here"),
        ]), sequence: 1)
        let found = feed.document(base: 0, around: 200, window: 60)
        let document = try #require(found)
        #expect(document.contains("Here"))
        #expect(!document.contains("Early"))
        #expect(!document.contains("Late"))
        #expect(document.contains("00:03:20.000 --> 00:03:21.000\nHere"))
    }

    @Test func writesARepeatedCueOnce() throws {
        var feed = WebLiveCaptionFeed()
        feed.segment(segmentText(cues: [(start: 100, end: 101, text: "Same")]), sequence: 1)
        feed.segment(segmentText(cues: [(start: 100, end: 101, text: "Same")]), sequence: 2)
        let found = feed.document(base: 0, around: 100)
        let document = try #require(found)
        #expect(document.components(separatedBy: "Same").count == 2)
    }

    @Test func noCuesMakesNoDocument() {
        var feed = WebLiveCaptionFeed()
        #expect(feed.document(base: 0, around: 100) == nil)
        feed.segment(segmentText(cues: [(start: 100, end: 101, text: "Gone")]), sequence: 1)
        #expect(feed.document(base: 0, around: 500) == nil)
    }

    @Test func writesHoursPastAHundred() {
        var feed = WebLiveCaptionFeed()
        feed.segment(segmentText(cues: [(start: 360_000, end: 360_001, text: "Long")]), sequence: 1)
        #expect(feed.document(base: 0, around: 360_000)?.contains("100:00:00.000 --> 100:00:01.000") == true)
    }

    @Test func dropsSegmentsTheDocumentHasOutlived() {
        var feed = WebLiveCaptionFeed()
        feed.segment(segmentText(cues: [(start: 100, end: 101, text: "Old")]), sequence: 1)
        feed.segment(segmentText(cues: [(start: 2000, end: 2001, text: "New")]), sequence: 2)
        #expect(feed.document(base: 0, around: 2000, window: 100) != nil)
        #expect(feed.document(base: 0, around: 100, window: 100) == nil)
    }
}

@Suite struct WebLiveSubtitleTests {
    private let source = WebSubtitle.Source(
        ext: "vtt", url: "https://manifest.googlevideo.com/api/manifest/hls_playlist/index.m3u8?sig=a,b", name: nil,
        transport: "m3u8_native"
    )

    @Test func takesALiveCaptionPlaylistOnlyWhenAskedForIt() throws {
        #expect(WebSubtitle.list(manual: [:], automatic: ["en": [source]], spoken: "en").isEmpty)
        let tracks = WebSubtitle.list(manual: [:], automatic: ["en": [source]], spoken: "en", live: true)
        let track = try #require(tracks.first)
        #expect(track.id == "auto:en")
        #expect(track.format == "vtt")
        #expect(track.isLive)
        #expect(track.isOriginal)
    }

    @Test func aLiveAutomaticTrackWithoutASpokenLanguageIsOriginal() throws {
        let tracks = WebSubtitle.list(manual: [:], automatic: ["en": [source]], spoken: nil, live: true)
        let track = try #require(tracks.first)
        #expect(track.isLive)
        #expect(track.isOriginal)
    }

    @Test func aLiveVideoTakesItsAutomaticHlsCaptions() throws {
        let object = try JSONSerialization.jsonObject(with: Fixture.data("video-live"))
        var json = try #require(object as? [String: Any])
        json["automatic_captions"] = [
            "en": [["ext": "vtt", "protocol": "m3u8_native", "url": "https://manifest.googlevideo.com/api/manifest/hls_playlist/abc/index.m3u8"]],
        ]
        let data = try JSONSerialization.data(withJSONObject: json)
        let video = try JSONDecoder().decode(WebVideo.self, from: data)
        #expect(video.isLive)
        let track = try #require(video.subtitles.first { $0.id == "auto:en" })
        #expect(track.isLive)
        #expect(track.format == "vtt")
        #expect(track.isOriginal)
    }
}
