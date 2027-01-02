import Foundation
import Testing
@testable import CrucibleCore

@Suite struct ClipTrimTests {
    @Test func aPauseKeepsWhatWasJustWatched() {
        let window = ClipWindow.around(600, duration: 3000)
        #expect(window == 555...615)
        let trim = ClipTrim(pausedAt: 600, in: window)
        #expect(trim.range == 585...600)
    }

    @Test func aPauseNearEitherEndStillGivesAWholeClip() {
        let opening = ClipTrim(pausedAt: 4, in: ClipWindow.around(4, duration: 3000))
        #expect(opening.range == 0...15)
        let ending = ClipWindow.around(2999, duration: 3000)
        #expect(ending == 2940...3000)
        #expect(ClipTrim(pausedAt: 2999, in: ending).range == 2984...2999)
        let short = ClipWindow.around(3, duration: 8)
        #expect(short == 0...8)
        #expect(ClipTrim(pausedAt: 3, in: short).range == 0...8)
    }

    /// Whatever a finger does, a clip stays inside what is loaded and between the shortest and longest it may be.
    @Test func noRunOfMovesBreaksAClip() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<400 {
            let duration = Double.random(in: 2...9000, using: &random)
            let moment = Double.random(in: 0...duration, using: &random)
            var window = ClipWindow.around(moment, duration: duration)
            var trim = ClipTrim(pausedAt: moment, in: window)
            for _ in 0..<40 {
                let place = Double.random(in: -100...(duration + 100), using: &random)
                switch Int.random(in: 0..<4, using: &random) {
                case 0: trim.moveStart(to: place)
                case 1: trim.moveEnd(to: place)
                case 2: trim.slide(to: place)
                default:
                    window = ClipWindow.moved(window, Bool.random(using: &random) ? .earlier : .later, duration: duration)
                    trim.reach(window)
                }
                #expect(trim.start >= window.lowerBound - 1e-6 && trim.end <= window.upperBound + 1e-6)
                #expect(trim.length >= min(ClipTrim.shortest, window.upperBound - window.lowerBound) - 1e-6)
                #expect(trim.length <= ClipTrim.longest + 1e-6)
            }
        }
    }

    @Test func handlesSayWhatTheyRanInto() {
        var trim = ClipTrim(pausedAt: 100, in: 0...200)
        #expect(trim.moveStart(to: 99.5) == .shortest)
        #expect(trim.moveStart(to: 20) == .longest)
        #expect(trim.start == 40)
        #expect(trim.moveEnd(to: 90) == nil)
        #expect(trim.slide(to: -5) == .edge)
        #expect(trim.range == 0...50)
        #expect(trim.moveStart(to: -1) == .edge)
    }

    @Test func aTitleWithoutALengthGoesOn() {
        #expect(ClipWindow.around(100, duration: 0) == 55...115)
        #expect(ClipWindow.canMove(0...60, .earlier, duration: 0) == false)
        #expect(ClipWindow.canMove(0...60, .later, duration: 0))
        #expect(ClipWindow.canMove(40...100, .later, duration: 100) == false)
    }
}

@Suite struct ClipLayoutTests {
    private func layout(_ change: (inout ClipRecipe) -> Void, width: Double = 1920, height: Double = 1080, picture: ClipPicture = ClipPicture()) -> ClipLayout {
        var recipe = ClipRecipe()
        change(&recipe)
        return ClipLayout(recipe: recipe, frameWidth: width, frameHeight: height, picture: picture)
    }

    @Test func aClipKeepsItsTitlesShapeAndLeavesTheBarsOut() {
        let whole = layout { _ in }
        #expect((whole.width, whole.height) == (1920, 1080))
        let uhd = layout({ _ in }, width: 3840, height: 2160)
        #expect((uhd.width, uhd.height) == (1920, 1080))
        let small = layout({ _ in }, width: 720, height: 404)
        #expect((small.width, small.height) == (720, 404))
        let wide = layout({ _ in }, picture: ClipPicture(left: 0, top: 0.128, width: 1, height: 0.744))
        #expect((wide.width, wide.height) == (1920, 804))
        #expect(wide.crop.y > 138 && wide.crop.height < 805)
    }

    @Test func aTallClipShowsThePartChosen() {
        let left = layout { $0.shape = .tall; $0.placement.x = 0 }
        let right = layout { $0.shape = .tall; $0.placement.x = 1 }
        #expect((left.width, left.height) == (1080, 1920))
        #expect(left.crop.x == 0)
        #expect(abs(right.crop.x + right.crop.width - 1920) < 0.001)
        #expect(abs(left.crop.width / left.crop.height - 9.0 / 16) < 0.001)
        #expect(!left.hasBackdrop)
    }

    @Test func theWholePictureStandsInTheMiddleOfATallClip() {
        let fitted = layout { $0.shape = .tall; $0.placement.zoom = 0 }
        #expect(fitted.hasBackdrop)
        #expect(fitted.place.width == 1080)
        #expect(abs(fitted.place.y * 2 + fitted.place.height - 1920) < 0.001)
    }

    @Test func everyClipIsEvenAndInsideItsFrame() {
        for shape in ClipShape.allCases {
            for zoom in [0, 0.7, 1, 1.9, 9] {
                for (width, height) in [(1920.0, 1080.0), (1918, 802), (3840, 1608), (640, 480), (720, 1280), (853, 479)] {
                    for pan in [0, 0.37, 1] {
                        let layout = layout({ $0.shape = shape; $0.placement = ClipPlacement(zoom: zoom, x: pan, y: 1 - pan) }, width: width, height: height)
                        #expect(layout.width % 2 == 0 && layout.height % 2 == 0)
                        #expect(layout.crop.x >= -0.001 && layout.crop.y >= -0.001)
                        #expect(layout.crop.x + layout.crop.width <= width + 0.001)
                        #expect(layout.crop.y + layout.crop.height <= height + 0.001)
                        #expect(layout.place.x >= 0 && layout.place.y >= 0)
                        #expect(layout.place.x + layout.place.width <= Double(layout.width) + 0.001)
                        #expect(layout.place.y + layout.place.height <= Double(layout.height) + 0.001)
                        #expect(abs((layout.place.width / layout.crop.width) / (layout.place.height / layout.crop.height) - 1) < 0.01, "the picture is never stretched")
                        #expect(layout.hasBackdrop == (layout.place.width < Double(layout.width) || layout.place.height < Double(layout.height)))
                        #expect(zoom < 1 || !layout.hasBackdrop)
                        #expect((3_000_000...20_000_000).contains(layout.bitrate(frameRate: 24)))
                    }
                }
            }
        }
    }

    @Test func everyFormatHasTheSizeItsAppsAskFor() {
        let sizes: [ClipShape: (Int, Int)] = [.tall: (1080, 1920), .phone: (1080, 2340), .feed: (1080, 1350), .square: (1080, 1080), .wide: (1920, 1080)]
        for (shape, size) in sizes {
            let layout = layout { $0.shape = shape }
            #expect((layout.width, layout.height) == size, "\(shape)")
        }
    }

    @Test func aWideFilmFillsATallClipPastItsBlackBars() {
        let layout = layout({ $0.shape = .tall }, picture: ClipPicture(left: 0, top: 0.128, width: 1, height: 0.744))
        #expect(layout.crop.y > 138 && layout.crop.y + layout.crop.height < 943)
        #expect(!layout.hasBackdrop)
    }

    @Test func aFormatThatChangesNothingIsNotOffered() {
        #expect(ClipShape.offered(for: 16.0 / 9) == [.original, .tall, .phone, .feed, .square])
        #expect(ClipShape.offered(for: 2.39) == ClipShape.allCases)
        #expect(ClipShape.offered(for: 9.0 / 16) == [.original, .phone, .feed, .square, .wide])
    }
}

@Suite struct ClipPlacementTests {
    private let tall = 9.0 / 16
    private let film = 16.0 / 9

    /// Where the point `held` of the picture (0 to 1 along each side) is drawn in the clip.
    private func drawn(_ held: CGPoint, _ placement: ClipPlacement, in shape: Double, of aspect: Double) -> CGPoint {
        let zoom = placement.zoom(in: shape, of: aspect)
        let (width, height) = (zoom * max(aspect / shape, 1), zoom * max(shape / aspect, 1))
        let edge = { (size: Double, pan: Double) in size > 1 ? (1 - size) * pan : (1 - size) / 2 }
        return CGPoint(x: edge(width, placement.x) + held.x * width, y: edge(height, placement.y) + held.y * height)
    }

    @Test func aFingerCarriesThePictureWithItAndStopsAtItsEdges() {
        let start = ClipPlacement()
        let moved = start.gripped(at: CGPoint(x: 0.5, y: 0.5), scale: 1, moved: CGSize(width: -0.3, height: 0.4), in: tall, of: film)
        #expect(moved.zoom == 1)
        let middle = CGPoint(x: 0.5, y: 0.5)
        #expect(abs(drawn(middle, moved, in: tall, of: film).x - 0.2) < 1e-9)
        #expect(moved.y == start.y, "a picture exactly as tall as the clip has nowhere to go up or down")
        #expect(start.gripped(at: middle, scale: 1, moved: CGSize(width: 9, height: 0), in: tall, of: film).x == 0)
        #expect(start.gripped(at: middle, scale: 1, moved: CGSize(width: -9, height: 0), in: tall, of: film).x == 1)
    }

    @Test func whatLiesUnderTwoFingersStaysUnderThem() {
        var random = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let (shape, aspect) = (Double.random(in: 0.4...2, using: &random), Double.random(in: 0.5...2.4, using: &random))
            let start = ClipPlacement(zoom: .random(in: 1...2, using: &random), x: .random(in: 0.3...0.7, using: &random), y: .random(in: 0.3...0.7, using: &random))
            let anchor = CGPoint(x: .random(in: 0.3...0.7, using: &random), y: .random(in: 0.3...0.7, using: &random))
            let next = start.gripped(at: anchor, scale: .random(in: 1.2...1.9, using: &random), moved: .zero, in: shape, of: aspect)
            guard next.x > 0, next.x < 1, next.y > 0, next.y < 1 else { continue }
            let before = drawn(.zero, start, in: shape, of: aspect), size = drawn(CGPoint(x: 1, y: 1), start, in: shape, of: aspect)
            let held = CGPoint(x: (anchor.x - before.x) / (size.x - before.x), y: (anchor.y - before.y) / (size.y - before.y))
            let after = drawn(held, next, in: shape, of: aspect)
            #expect(abs(after.x - anchor.x) < 1e-6 && abs(after.y - anchor.y) < 1e-6)
        }
    }

    @Test func aPinchIsHeldWhereItFillsAndWhereAllOfItShows() {
        let middle = CGPoint(x: 0.5, y: 0.5)
        let whole = ClipPlacement.whole(in: tall, of: film)
        let pinch = { (scale: Double) in ClipPlacement().gripped(at: middle, scale: scale, moved: .zero, in: self.tall, of: self.film).zoom }
        #expect(pinch(1.03) == 1)
        #expect(pinch(0.97) == 1)
        #expect(pinch(0.6) == 0.6)
        #expect(pinch(whole * 1.03) == whole)
        #expect(pinch(0.01) == whole)
        #expect(pinch(50) == ClipPlacement.closest)
        #expect(ClipPlacement(zoom: 0).showsWhole(in: tall, of: film))
        #expect(!ClipPlacement().showsWhole(in: tall, of: film))
        #expect(!ClipPlacement(zoom: 0).showsWhole(in: film, of: film), "a clip in the picture's own shape is always full")
    }

    @Test func oneFingerNeverChangesHowCloseThePictureIs() {
        let start = ClipPlacement(zoom: 1.02, x: 0.5, y: 0.5)
        #expect(start.gripped(at: .zero, scale: 1, moved: CGSize(width: 0.1, height: 0), in: tall, of: film).zoom == 1.02)
    }

    @Test func aTallClipOpensOnWhatDrawsTheEye() {
        var columns = [Double](repeating: 0.1, count: 64)
        for index in 48..<58 { columns[index] = 5 }
        let interest = ClipInterest(columns: columns, rows: [Double](repeating: 1, count: 64))
        let placement = interest.placement(in: tall, of: film)
        let shown = tall / film
        let left = (1 - shown) * placement.x
        #expect(left <= 48.0 / 64 + 0.02 && left + shown >= 58.0 / 64 - 0.02)
        #expect(placement.zoom == 1)
        let joined = ClipInterest(joining: [interest, ClipInterest(columns: [Double](repeating: 900, count: 64), rows: interest.rows)])
        #expect((joined?.placement(in: tall, of: film).x ?? 0) > 0.6, "a bright frame does not outweigh the others")
        #expect(ClipInterest(joining: []) == nil)
    }

    @Test func theLastFormatIsWhereTheNextClipBegins() throws {
        let defaults = try #require(UserDefaults(suiteName: "clip-format-test"))
        defaults.removePersistentDomain(forName: "clip-format-test")
        #expect(ClipFormat.last(in: defaults) == ClipFormat())
        ClipFormat(shape: .tall, showsWhole: true).remember(in: defaults)
        #expect(ClipFormat.last(in: defaults) == ClipFormat(shape: .tall, showsWhole: true))
        defaults.removePersistentDomain(forName: "clip-format-test")
    }
}

@Suite struct ClipPiecesTests {
    private static let plex = """
    #EXTM3U
    #EXT-X-VERSION:7
    #EXT-X-MAP:URI="header"
    #EXT-X-TARGETDURATION:10
    #EXT-X-START:TIME-OFFSET=120.000000
    #EXTINF:10, nodesc
    00000.ts
    #EXTINF:10, nodesc
    00001.ts
    #EXTINF:1, nodesc
    00002.ts
    """

    @Test func aPlexListIsRead() {
        let list = ClipPlaylist(Self.plex)
        #expect(list.opening == "header")
        #expect(list.beginsMidway)
        #expect(list.pieces.map(\.name) == ["00000.ts", "00001.ts", "00002.ts"])
        #expect(list.pieces.map(\.start) == [0, 10, 20])
        #expect(list.index(at: 0) == 0)
        #expect(list.index(at: 10) == 1)
        #expect(list.index(at: 500) == 2)
        #expect(ClipPlaylist("#EXTM3U\n#EXTINF:6,\na.ts").opening == nil)
    }

    @Test func aMasterListNamesThePictureAndTheSubtitles() {
        let master = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=8263000,SUBTITLES="vtt-base"
        session/a/base/index.m3u8
        #EXT-X-MEDIA:TYPE=SUBTITLES,GROUP-ID="vtt-base",LANGUAGE="eng",NAME="Default",URI="session/a/vtt-base/index.m3u8"
        """
        #expect(ClipPlaylist.pictureList(in: master) == "session/a/base/index.m3u8")
        #expect(ClipPlaylist.subtitleList(in: master) == "session/a/vtt-base/index.m3u8")
        #expect(ClipPlaylist.subtitleList(in: "#EXTM3U\na.m3u8") == nil)
    }

    private func box(_ name: String, _ body: [UInt8]) -> [UInt8] { word(UInt32(body.count + 8)) + Array(name.utf8) + body }

    private func word(_ value: UInt32) -> [UInt8] { (0..<4).map { UInt8(truncatingIfNeeded: value >> (24 - 8 * $0)) } }

    private func track(_ number: UInt32, _ kind: String, _ timescale: UInt32, edited: Bool = false) -> [UInt8] {
        box("trak", box("tkhd", word(3) + word(0) + word(0) + word(number)) + (edited ? box("edts", []) : [])
            + box("mdia", box("mdhd", word(0) + word(0) + word(0) + word(timescale)) + box("hdlr", word(0) + word(0) + Array(kind.utf8))))
    }

    private func run(_ number: UInt32, at ticks: UInt32, delay: UInt32) -> [UInt8] {
        box("traf", box("tfhd", word(0x20038) + word(number)) + box("tfdt", word(0x0100_0000) + word(0) + word(ticks))
            + box("trun", word(0xF01) + word(1) + word(64) + word(1001) + word(5000) + word(0) + word(delay)))
    }

    /// The numbers are a real server's: a stream asked for at 2:09 whose first piece begins at 1:55.12, its clock ten seconds on.
    @Test func aPiecesTimesPlaceItOnTheTitle() throws {
        let opening = try #require(PieceOpening(Data(box("ftyp", [1, 2]) + box("moov", track(1, "vide", 24000) + track(2, "soun", 48000)))))
        #expect(opening.picture?.number == 1)
        #expect(opening.sound?.timescale == 48000)
        #expect(!opening.linesUpItself)
        let piece = Data(box("sidx", word(0)) + box("moof", box("mfhd", word(0)) + run(1, at: 3_002_880, delay: 1992) + run(2, at: 5_999_376, delay: 0)) + box("mdat", [0, 0]))
        let start = try #require(PieceStart(piece, opening: opening))
        #expect(abs(start.picture - 125.12) < 0.001)
        #expect(abs(start.reordering - 0.083) < 0.001)
        #expect(abs((start.sound ?? 0) - 124.987) < 0.001)
        #expect(PieceClock.lead(first: start.picture, listed: 120, beginsMidway: true) == 10)
    }

    @Test func aFileThatLinesItsTracksUpSaysSo() throws {
        #expect(try #require(PieceOpening(Data(box("moov", track(1, "vide", 12800, edited: true))))).linesUpItself)
        #expect(PieceOpening(Data(box("moov", track(1, "soun", 48000)))) == nil)
        #expect(PieceOpening(Data([0, 0, 0, 200, 1, 2, 3])) == nil)
        #expect(PieceOpening(Data()) == nil)
    }

    /// The header Emby writes when it starts over at 2:00: the picture begins there, its own clock two frames on. Its empty table of samples is
    /// what AVFoundation leaves the whole picture out over.
    private func restarted() -> Data {
        let edits = box("edts", box("elst", word(0) + word(2) + word(120_000) + word(UInt32.max) + word(0x10000) + word(0) + word(2002) + word(0x10000)))
        let tables = box("minf", box("stbl", box("stsd", word(0) + word(0)) + box("sdtp", word(0))))
        let media = box("mdia", box("mdhd", word(0) + word(0) + word(0) + word(24000)) + box("hdlr", word(0) + word(0) + Array("vide".utf8)) + tables)
        let picture = box("trak", box("tkhd", word(3) + word(0) + word(0) + word(1)) + edits + media)
        return Data(box("moov", box("mvhd", word(0) + word(0) + word(0) + word(1000)) + picture + track(2, "soun", 48000)))
    }

    @Test func aStreamThatStartedOverSaysWhereItBelongs() throws {
        let opening = try #require(PieceOpening(restarted()))
        #expect(opening.linesUpItself && opening.picture?.begins == 120)
        let piece = Data(box("moof", run(1, at: 72_000, delay: 2002) + run(2, at: 144_000, delay: 0)))
        let start = try #require(PieceStart(piece, opening: opening))
        #expect(abs(start.length - 1001.0 / 24000) < 0.0001)
        let placed = start.placed(by: opening)
        #expect(abs(placed.picture - 123) < 0.0001)
        #expect(placed.sound == 3)
    }

    @Test func whatAVFoundationStumblesOverIsTakenOut() throws {
        let written = restarted()
        let read = PieceOpening.withoutEdits(written)
        #expect(read.count == written.count)
        for name in ["edts", "sdtp"] { #expect(written.range(of: Data(name.utf8)) != nil && read.range(of: Data(name.utf8)) == nil) }
        #expect(read.range(of: Data("stsd".utf8)) != nil)
        let opening = try #require(PieceOpening(read))
        #expect(!opening.linesUpItself && opening.picture?.begins == 0 && opening.sound?.number == 2)
        #expect(PieceOpening.withoutEdits(Data([0, 0, 0, 9])) == Data([0, 0, 0, 9]))
    }

    /// Jellyfin's stream begins where the clip does and grows; Emby's is the whole title's, whose pieces say where they are.
    @Test(arguments: [(ServerKind.jellyfin, ClipStream.Pieces.growing, "start"), (.emby, .restarting, "whole")])
    func anotherServersStreamIsCutTheSameWay(_ kind: ServerKind, _ pieces: ClipStream.Pieces, _ begins: String) throws {
        let book = ServerAddressBook(kind: kind, baseURL: try #require(URL(string: "http://10.0.0.2:8096")), token: "t")
        let file = ClipStream.File(key: "/library/parts/42/9f/file.mkv", sound: 7)
        let stream = try #require(ClipStream(of: "42", mediaIndex: 0, file: file, from: 555.4, carriesSubtitles: true, book: book, capabilities: PlaybackCapabilities(decodesHEVC: true, decodesAV1: false, showsHDR: false)))
        #expect(stream.pieces == pieces)
        let query = try #require(URLComponents(url: stream.url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) -> String? { query.first { $0.name.lowercased() == name.lowercased() }?.value }
        #expect(value("segmentContainer") == "mp4" && value("audioCodec") == "aac" && value("maxAudioChannels") == "2")
        #expect((value("startTimeTicks") != nil) == (begins == "start"))
        #expect(value("deviceId")?.hasSuffix("-clip") == true, "the film paused under the editor keeps its own")
    }

    /// Cut-off and garbled files give nothing back rather than a crash.
    @Test func noBytesBreakTheReader() throws {
        let opening = try #require(PieceOpening(Data(box("moov", track(1, "vide", 24000)))))
        let whole = box("moof", run(1, at: 90, delay: 3))
        for length in 0..<whole.count { _ = PieceStart(Data(whole.prefix(length)), opening: opening) }
        var random = SystemRandomNumberGenerator()
        for _ in 0..<2000 {
            var garbled = whole
            for _ in 0..<4 { garbled[Int.random(in: 0..<garbled.count, using: &random)] = UInt8.random(in: 0...255, using: &random) }
            _ = PieceStart(Data(garbled), opening: opening)
            _ = PieceOpening(Data(garbled))
        }
    }

    @Test func aListFromTheStartTellsItsClockByItsFirstPiece() {
        #expect(PieceClock.lead(first: 10.005, listed: 0, beginsMidway: false) == 10)
        #expect(PieceClock.lead(first: 0, listed: 0, beginsMidway: false) == 0)
        #expect(PieceClock.lead(first: 612.4, listed: 600, beginsMidway: false) == 10)
    }

    @Test("Footage that says nothing of its place lies where the player has it, and under the clip once that is elsewhere", arguments: [
        (1441.0, 1456.5, 1441.0), (1441.0, 1438.5, 1408.5), (0.0, 1001.0, 971.0), (0.0, 12.0, 0.0), (100.0, 20.0, 0.0),
    ])
    func unplacedFootageCoversTheClip(playerStart: Double, clipEnd: Double, start: Double) {
        #expect(PieceClock.start(ofUnplaced: 30, playerStart: playerStart, clipEnd: clipEnd) == start)
    }

    @Test func aClipsStreamIsAskedForByADeviceOfItsOwn() throws {
        let book = ServerAddressBook(baseURL: try #require(URL(string: "http://10.0.0.2:32400")), token: "t")
        let capabilities = PlaybackCapabilities(decodesHEVC: true, decodesAV1: false, showsHDR: false)
        let stream = try #require(ClipStream(of: "42", mediaIndex: 1, from: 555.4, carriesSubtitles: true, book: book, capabilities: capabilities))
        let query = try #require(URLComponents(url: stream.url, resolvingAgainstBaseURL: false)?.queryItems)
        func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
        #expect(value("X-Plex-Client-Identifier") == PlexHeaders.clientIdentifier + "-clip")
        #expect(stream.headers["X-Plex-Client-Identifier"] == PlexHeaders.clientIdentifier + "-clip")
        #expect(value("offset") == "555")
        #expect(value("mediaIndex") == "1")
        #expect(value("subtitles") == "auto")
        let profile = try #require(value("X-Plex-Client-Profile-Extra"))
        #expect(profile.contains("audioCodec=aac&"))
        #expect(profile.contains("audio.channels&value=2"))
        #expect(!profile.contains("smpte2084"), "HDR is read on any screen, since the clip is made without it")
    }
}

@Suite struct ClipSubtitlesTests {
    @Test func plexSubtitlesAreRead() {
        let text = """
        WEBVTT
        X-TIMESTAMP-MAP=LOCAL:00:00.000,MPEGTS:900000


        01:57.005 --> 01:59.505 line:80%
        <i>Line number 40</i> &amp; more
        {\\an8}second line

        1:02:00.005 --> 1:02:02.505
        - Hello
        """
        let cues = ClipSubtitles.cues(in: text)
        #expect(cues.count == 2)
        #expect(cues.first?.text == "Line number 40 & more\nsecond line")
        #expect(abs((cues.first?.start ?? 0) - 117.005) < 0.0001)
        #expect(abs((cues.last?.end ?? 0) - 3722.505) < 0.0001)
        #expect(ClipSubtitles.cues(in: text, shift: 10).first?.start == 127.005)
    }

    @Test func aLineInTwoFilesIsShownOnce() {
        let line = ClipCue(start: 9, end: 11, text: "a")
        #expect(ClipSubtitles.joined([line, ClipCue(start: 12, end: 13, text: "b"), line]).map(\.text) == ["a", "b"])
        #expect(ClipSubtitles.cues(in: "WEBVTT\n").isEmpty)
    }
}

@Suite struct PictureBarsTests {
    private func frame(top: Int, side: Int = 0, light: UInt8 = 180) -> PictureBars.Frame {
        var values = [UInt8](repeating: 17, count: 160 * 90)
        for row in top..<(90 - top) { for column in side..<(160 - side) { values[row * 160 + column] = light } }
        return PictureBars.Frame(columns: 160, rows: 90, values: values)
    }

    @Test func aWideFilmsBarsAreFound() {
        let picture = PictureBars.picture(in: [frame(top: 30), frame(top: 11)])
        #expect(picture.top > 0.12 && picture.top < 0.135)
        #expect(abs(picture.top * 2 + picture.height - 1) < 0.0001)
        #expect(picture.width == 1)
    }

    @Test func anOldFilmsSidesAreFound() {
        #expect(PictureBars.picture(in: [frame(top: 0, side: 20)]).left > 0.12)
    }

    @Test func darkAndLopsidedScenesKeepTheirWholeFrame() {
        #expect(PictureBars.picture(in: [frame(top: 0)]) == ClipPicture())
        #expect(PictureBars.picture(in: [frame(top: 11, light: 40)]) == ClipPicture(), "a night scene says nothing of bars")
        var values = [UInt8](repeating: 180, count: 160 * 90)
        for index in 0..<160 * 20 { values[index] = 16 }
        #expect(PictureBars.picture(in: [PictureBars.Frame(columns: 160, rows: 90, values: values)]) == ClipPicture())
        #expect(PictureBars.picture(in: []) == ClipPicture())
    }
}

@Suite struct ClipNamingTests {
    @Test func aFileIsCalledAfterItsSceneAndNothingAFileSystemRefuses() {
        #expect(ClipStudioCopy.fileName(title: "Ozymandias", show: "Breaking Bad", season: 5, episode: 14, at: 1864) == "Breaking Bad S05E14 31.04.mp4")
        #expect(ClipStudioCopy.fileName(title: "Face/Off: Redux", show: nil, season: nil, episode: nil, at: 3725) == "Face Off  Redux 1.02.05.mp4")
        #expect(ClipStudioCopy.fileName(title: "//", show: nil, season: nil, episode: nil, at: 0) == "Clip 0.00.mp4")
        #expect(ClipStudioCopy.length(15.04) == "0:15.0")
        #expect(ClipStudioCopy.length(59.96) == "1:00.0")
    }
}
