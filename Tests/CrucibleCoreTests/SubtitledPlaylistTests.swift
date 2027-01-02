@testable import CrucibleCore
import Foundation
import Testing

@Suite("Subtitles of a stream another server converts")
struct SubtitledPlaylistTests {
    private let jellyfin = URL(string: "https://films.test:8920/base/Videos/1a/master.m3u8?subtitleStreamIndex=3&ApiKey=secret")!

    private let listing = """
    #EXTM3U
    #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="English",DEFAULT=NO,FORCED=NO,AUTOSELECT=YES,URI="1a/Subtitles/2/subtitles.m3u8?SegmentLength=30&ApiKey=secret",LANGUAGE="eng"
    #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",NAME="Finnish",DEFAULT=YES,FORCED=NO,AUTOSELECT=YES,URI="1a/Subtitles/3/subtitles.m3u8?SegmentLength=30&ApiKey=secret",LANGUAGE="fin"
    #EXT-X-STREAM-INF:BANDWIDTH=256000,CODECS="hvc1.2.4.L150.B0",SUBTITLES="subs"
    main.m3u8?mediaSourceId=1a&ApiKey=secret
    #EXT-X-IMAGE-STREAM-INF:BANDWIDTH=1149,RESOLUTION=320x180,CODECS="jpeg",URI="Trickplay/320/tiles.m3u8?ApiKey=secret"

    """

    private func playlist(_ text: String, from url: URL) -> [String] {
        guard case .playlist(let playlist) = SubtitledPlaylist.answer(Data(text.utf8), from: url) else { return [] }
        return playlist.components(separatedBy: "\n")
    }

    @Test func onlyTheChosenSubtitleIsListedAndThePictureStaysWithTheServer() {
        let lines = playlist(listing, from: jellyfin)
        #expect(lines.filter { $0.contains("TYPE=SUBTITLES") }.count == 1)
        #expect(lines[1].contains(#"NAME="Finnish""#) && lines[1].hasSuffix(#",LANGUAGE="fin""#))
        #expect(lines[1].contains(#"URI="crucible-https://films.test:8920/base/Videos/1a/1a/Subtitles/3/subtitles.m3u8?SegmentLength=30&ApiKey=secret""#))
        #expect(lines[3] == "https://films.test:8920/base/Videos/1a/main.m3u8?mediaSourceId=1a&ApiKey=secret")
        #expect(lines[4].contains(#"URI="https://films.test:8920/base/Videos/1a/Trickplay/320/tiles.m3u8?ApiKey=secret""#))
    }

    @Test func theOnlySubtitleIsTheChosenOneThoughTheServerDoesNotSaySo() {
        let emby = "#EXTM3U\r\n#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID=\"subs\",DEFAULT=NO,URI=\"subtitles.m3u8?a=1\",LANGUAGE=\"fi\"\r\n#EXT-X-STREAM-INF:BANDWIDTH=1\r\nmain.m3u8"
        let lines = playlist(emby, from: URL(string: "http://emby.test:8096/Videos/7/master.m3u8")!)
        #expect(lines == [
            "#EXTM3U", #"#EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="subs",DEFAULT=NO,URI="crucible-http://emby.test:8096/Videos/7/subtitles.m3u8?a=1",LANGUAGE="fi""#,
            "#EXT-X-STREAM-INF:BANDWIDTH=1", "http://emby.test:8096/Videos/7/main.m3u8",
        ])
    }

    @Test func everyPieceOfASubtitleComesThroughHere() {
        let pieces = "#EXTM3U\n#EXTINF:30,\nstream.vtt?StartPositionTicks=0\n#EXT-X-ENDLIST\n"
        #expect(playlist(pieces, from: URL(string: "http://films.test/Videos/1a/Subtitles/3/subtitles.m3u8")!) == [
            "#EXTM3U", "#EXTINF:30,", "crucible-http://films.test/Videos/1a/Subtitles/3/stream.vtt?StartPositionTicks=0", "#EXT-X-ENDLIST", "",
        ])
    }

    @Test(arguments: ["900000", "0", "126000"])
    func theTextCountsFromTheStartOfThePicture(stamp: String) {
        let text = "WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:\(stamp),LOCAL:00:00:00.000\n\n00:01.000 --> 00:05.000\nÄänet vaimenevat.\n"
        for page in [jellyfin, URL(string: "https://films.test/Videos/1a/1a/Subtitles/3/stream.vtt?CopyTimestamps=true&AddVttTimeMap=true&StartPositionTicks=0&EndPositionTicks=300000000&ApiKey=s")!] {
            #expect(SubtitledPlaylist.answer(Data(text.utf8), from: page) == .text("WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:0,LOCAL:00:00:00.000\n\n00:01.000 --> 00:05.000\nÄänet vaimenevat.\n"))
        }
    }

    @Test func textWithoutAStampIsLeftAsItIs() {
        let text = "WEBVTT\n\n00:01.000 --> 00:05.000\nThe tide keeps its own hours.\n"
        #expect(SubtitledPlaylist.answer(Data(text.utf8), from: jellyfin) == .text(text))
    }

    @Test func anAddressLeadsHereAndBack() {
        #expect(SubtitledPlaylist.address(of: jellyfin).flatMap(SubtitledPlaylist.server) == jellyfin)
        #expect(SubtitledPlaylist.address(of: URL(fileURLWithPath: "/tmp/film.mp4")) == nil)
        #expect(SubtitledPlaylist.server(of: jellyfin) == nil)
    }

    private func stream(_ kind: ServerKind, subtitle: Int?, _ mode: String) -> String {
        var order = StreamOrder(title: "7", session: "s")
        order.subtitleStream = subtitle
        order.subtitles = mode
        return JellyfinFiles.stream(order, from: kind)
    }

    @Test func embyIsAskedForTheOneSubtitleByName() {
        let third = JellyfinNumber.track(3, of: "7")
        #expect(stream(.emby, subtitle: third, "auto").contains("&subtitleMethod=Hls&subtitleStreamIndex=3&subtitleStreamIndexes=3"))
        #expect(stream(.emby, subtitle: third, "auto").contains("manifestSubtitles=vtt"))
        #expect(stream(.emby, subtitle: third, "burn").contains("subtitleMethod=Encode") && !stream(.emby, subtitle: third, "burn").contains("manifestSubtitles"))
        #expect(!stream(.emby, subtitle: nil, "none").contains("ubtitle"))
        #expect(!stream(.jellyfin, subtitle: third, "auto").contains("manifestSubtitles"))
    }

    private func track(_ codec: String, number: Int = 1, key: String = "null") throws -> PlexStream {
        try JSONDecoder().decode(PlexStream.self, from: Data(#"{"id":\#(number),"streamType":3,"codec":"\#(codec)","key":\#(key)}"#.utf8))
    }

    private func book(_ kind: ServerKind) throws -> ServerAddressBook {
        ServerAddressBook(kind: kind, baseURL: try #require(URL(string: "http://films.test")), token: "t")
    }

    @Test(arguments: [(ServerKind.emby, "ass", SubtitleDelivery.burned), (.emby, "ssa", .burned), (.emby, "srt", .track), (.jellyfin, "ass", .track), (.plex, "ass", .track),
                      (.jellyfin, "hdmv_pgs_subtitle", .burned)])
    func aStyledSubtitleIsDrawnInByEmbyAlone(kind: ServerKind, codec: String, delivery: SubtitleDelivery) throws {
        let phone = PlaybackCapabilities(decodesHEVC: true, decodesAV1: true, showsHDR: true)
        #expect(try book(kind).delivery(of: track(codec), in: "7", to: phone) == delivery)
    }

    /// Only pictures of words are drawn in for a player that draws every text itself.
    @Test(arguments: [(ServerKind.emby, "ass", SubtitleDelivery.beside), (.emby, "srt", .beside), (.jellyfin, "ass", .beside), (.plex, "ass", .track),
                      (.jellyfin, "hdmv_pgs_subtitle", .burned), (.emby, "dvd_subtitle", .burned)])
    func aPlayerThatDrawsEveryTextGetsItsFile(kind: ServerKind, codec: String, delivery: SubtitleDelivery) throws {
        let desktop = PlaybackCapabilities(decodesHEVC: true, decodesAV1: true, showsHDR: true, playsEveryFile: true)
        #expect(try book(kind).delivery(of: track(codec), in: "7", to: desktop) == delivery)
    }

    @Test func theFileOfASubtitleKeepsItsLook() throws {
        let number = JellyfinNumber.track(4, of: "2b")
        let film = "/library/parts/1a/2b/film.mkv"
        let jellyfin = try book(.jellyfin)
        #expect(jellyfin.subtitle(try track("srt", number: number), of: film)?.absoluteString == "http://films.test/Videos/1a/2b/Subtitles/4/Stream.srt?copyTimestamps=true&ApiKey=t")
        #expect(jellyfin.subtitle(try track("ass", number: number), of: film)?.path() == "/Videos/1a/2b/Subtitles/4/Stream.ass")
        #expect(jellyfin.subtitle(try track("ass", number: number, key: #""/library/streams/1a/2b/5.ass""#), of: nil)?.path() == "/Videos/1a/2b/Subtitles/5/Stream.ass")
        #expect(jellyfin.subtitle(try track("srt", number: number), of: nil) == nil)
        #expect(try book(.plex).subtitle(track("srt", number: number), of: film) == nil)
        let ofAnotherServer = ServerSeat(rawValue: 2).marked(number: number)
        #expect(jellyfin.subtitle(try track("srt", number: ofAnotherServer), of: film)?.path() == "/Videos/1a/2b/Subtitles/4/Stream.srt")
    }

    private let emby = URL(string: "http://emby.test:8096/emby/Videos/7/master.m3u8?manifestSubtitles=vtt&mediaSourceId=m7&subtitleStreamIndex=5&api_key=secret")!

    /// Emby has the picture wait for the text it reads along with it, so it makes the picture alone.
    @Test func embysPictureIsAskedForWithoutTheText() {
        let text = "#EXTM3U\n#EXT-X-MEDIA:TYPE=SUBTITLES,URI=\"subtitles.m3u8?manifestSubtitles=vtt&x=1\"\n#EXT-X-STREAM-INF:BANDWIDTH=1\n"
            + "main.m3u8?deviceId=d&manifestSubtitles=vtt&playSessionId=s&subtitleMethod=Hls&subtitleStreamIndex=5&subtitleStreamIndexes=5&api_key=secret"
        let lines = playlist(text, from: emby)
        #expect(lines[1].contains("crucible-http://emby.test:8096/emby/Videos/7/subtitles.m3u8?manifestSubtitles=vtt&x=1"))
        #expect(lines[3] == "http://emby.test:8096/emby/Videos/7/main.m3u8?deviceId=d&playSessionId=s&api_key=secret")
    }

    @Test func embysTextIsAskedForByItsTime() throws {
        let list = try #require(URL(string: "http://emby.test:8096/emby/Videos/7/subtitles.m3u8?manifestSubtitles=vtt&mediaSourceId=m7&subtitleStreamIndex=5&api_key=secret&CurrentSubtitleStreamIndex=5"))
        let pieces = (0..<25).map { "#EXTINF:\($0 == 24 ? 1.5 : 3.0),\nhls1/subs/\($0).vtt?PlaySessionId=s" }.joined(separator: "\n")
        let lines = playlist("#EXTM3U\n\(pieces)\n#EXT-X-ENDLIST", from: list)
        #expect(lines.filter { $0.hasPrefix("#EXTINF:") } == ["#EXTINF:30.000,", "#EXTINF:30.000,", "#EXTINF:13.500,"])
        #expect(lines.contains("crucible-http://emby.test:8096/emby/Videos/7/m7/Subtitles/5/600000000/Stream.vtt?CopyTimestamps=true&EndPositionTicks=735000000&api_key=secret"))
        let span = try #require(lines.last { $0.hasPrefix("crucible-") }.flatMap(URL.init(string:)).flatMap(SubtitledPlaylist.server))
        #expect(SubtitledPlaylist.answer(Data("WEBVTT\n\n01:00.000 --> 01:01.800\nSekunti".utf8), from: span)
            == .text("WEBVTT\nX-TIMESTAMP-MAP=MPEGTS:900000,LOCAL:00:00:00.000\n\n01:00.000 --> 01:01.800\nSekunti"))
    }

    @Test(arguments: [ServerKind.jellyfin, .emby])
    func aSubtitleFetchedAsAFileIsNotAskedForInTheStream(kind: ServerKind) {
        #expect(!stream(kind, subtitle: JellyfinNumber.track(3, of: "7"), SubtitleDelivery.beside.transcodeParameter).contains("ubtitle"))
    }
}
