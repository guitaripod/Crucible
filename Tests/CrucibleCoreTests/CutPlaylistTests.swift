@testable import CrucibleCore
import Foundation
import Testing

@Suite("Pieces cut where the key pictures are")
struct CutPlaylistTests {
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            let mixed = (state ^ state >> 30) &* 0xBF58_476D_1CE4_E5B9
            return (mixed ^ mixed >> 27) &* 0x94D0_49BB_1331_11EB
        }
    }

    private let page = URL(string: "http://films.test:8096/base/Videos/1a/main.m3u8?mediaSourceId=2b&deviceId=d&playSessionId=s&ApiKey=secret")!

    private func even(_ length: Double, _ count: Int, last: Double) -> String {
        let pieces = (0..<count).flatMap { number in
            ["#EXTINF:\(number == count - 1 ? last : length), nodesc", "hls1/main/\(number).mp4?mediaSourceId=2b&segmentLength=6&ApiKey=secret&runtimeTicks=\(number * 60_000_000)&actualSegmentLengthTicks=60000000"]
        }
        return (["#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:6", #"#EXT-X-MAP:URI="hls1/main/-1.mp4?runtimeTicks=0""#] + pieces + ["#EXT-X-ENDLIST", ""]).joined(separator: "\n")
    }

    @Test func everyPieceIsAskedForByItsOwnKeyPicture() {
        let list = CutPlaylist.exact(even(6, 4, last: 2.5), keys: [0, 9.75, 19.5]).components(separatedBy: "\n")
        #expect(list == [
            "#EXTM3U", "#EXT-X-VERSION:7", "#EXT-X-TARGETDURATION:10", #"#EXT-X-MAP:URI="hls1/main/-1.mp4?runtimeTicks=0&segmentLength=6""#,
            "#EXTINF:9.750000, nodesc", "hls1/main/0.mp4?mediaSourceId=2b&ApiKey=secret&segmentLength=6&runtimeTicks=0&actualSegmentLengthTicks=97500000",
            "#EXTINF:9.750000, nodesc", "hls1/main/1.mp4?mediaSourceId=2b&ApiKey=secret&segmentLength=6&runtimeTicks=97500000&actualSegmentLengthTicks=97500000",
            "#EXTINF:1.000000, nodesc", "hls1/main/2.mp4?mediaSourceId=2b&ApiKey=secret&segmentLength=6&runtimeTicks=195000000&actualSegmentLengthTicks=10000000",
            "#EXT-X-ENDLIST", "",
        ])
    }

    /// What ffmpeg makes of `keys` when it starts at one of them and is told `length`: a cut at the first key picture past each multiple of it.
    private func served(_ keys: [Double], from start: Double, length: Int) -> [Double] {
        keys.filter { $0 >= start }.reduce(into: []) { cuts, key in
            if cuts.isEmpty || key - start >= Double(length * cuts.count) { cuts.append(key) }
        }
    }

    @Test(arguments: 0..<40)
    func whereverTheServerStartsOverItCutsAtTheSamePlaces(seed: UInt64) {
        var chance = Dice(state: seed + 1)
        var keys = [0.0]
        while keys.count < 400 { keys.append(keys.last! + Double.random(in: 1.04...10.4, using: &chance)) }
        let (starts, length) = CutPlaylist.cuts(at: keys, until: keys.last! + 2)
        #expect(starts == keys)
        for start in [0, 3, 57, 398] { #expect(served(keys, from: keys[start], length: length) == Array(keys[start...])) }
    }

    /// A Matroska file writes its times in milliseconds, so the same five seconds are a little shorter here and there.
    @Test func aMillisecondLessMovesNoCut() {
        let keys = (0..<60).map { Double($0) * 5 - ($0 % 3 == 1 ? 0.001 : 0) }
        for start in [0, 3, 21] { #expect(served(keys, from: keys[start], length: CutPlaylist.cuts(at: keys, until: 300).length) == Array(keys[start...])) }
        #expect(CutPlaylist.cuts(at: [0, 1, 2.5], until: 9).length == 1)
    }

    /// The film of five seconds from one key picture to the next that a server lists in pieces of ten and five, which hold only until
    /// somebody jumps.
    @Test func whereAMatroskaFilesKeyPicturesAreIsReadOffTheServersFinestList() throws {
        let asked = try #require(CutPlaylist.finest(page))
        #expect(asked.absoluteString == page.absoluteString + "&segmentLength=1" && CutPlaylist.finest(asked) == asked)
        #expect(CutPlaylist.starts(of: even(5, 4, last: 2.5)) == [0, 5, 10, 15])
        #expect(CutPlaylist.starts(of: even(1, 4, last: 0.4)) == nil && CutPlaylist.starts(of: "") == nil)
        let list = CutPlaylist.exact(even(10, 2, last: 7.5), keys: [0, 5, 10, 15]).components(separatedBy: "\n")
        #expect(list.filter { $0.hasPrefix("#EXTINF:") } == ["#EXTINF:5.000000, nodesc", "#EXTINF:5.000000, nodesc", "#EXTINF:5.000000, nodesc", "#EXTINF:2.500000, nodesc"])
        #expect(list.contains { $0.hasPrefix("hls1/main/3.mp4?") && $0.contains("segmentLength=4&runtimeTicks=150000000&") })
        #expect(list.contains(#"#EXT-X-MAP:URI="hls1/main/-1.mp4?runtimeTicks=0&segmentLength=4""#), "the header comes with the film's first pieces")
    }

    /// Key pictures closer than a second cannot each have a piece: the pieces are the server's usual ones, as it makes them from the start.
    @Test(arguments: 0..<20)
    func closeKeyPicturesShareAPiece(seed: UInt64) {
        var chance = Dice(state: seed + 1)
        var keys = [0.0]
        while keys.count < 900 { keys.append(keys.last! + Double.random(in: 0.2...4, using: &chance)) }
        let (starts, length) = CutPlaylist.cuts(at: keys, until: keys.last! + 1)
        #expect(length == 6 && starts == served(keys, from: 0, length: 6))
    }

    @Test func aFilmOfOneKeyPictureIsOnePiece() {
        let list = CutPlaylist.exact(even(6, 3, last: 1), keys: [0]).components(separatedBy: "\n")
        #expect(list.filter { $0.hasPrefix("#EXTINF:") } == ["#EXTINF:13.000000, nodesc"] && list.contains("#EXT-X-TARGETDURATION:13"))
    }

    @Test func aListItCannotReadStaysAsItIs() {
        for list in ["", "#EXTM3U\n#EXT-X-ENDLIST\n", "#EXTM3U\n#EXTINF:6,\npiece.ts\n"] { #expect(CutPlaylist.exact(list, keys: [0, 7]) == list) }
    }

    @Test func theFilmsFileIsFoundBehindItsList() {
        #expect(CutPlaylist.file(behind: page)?.absoluteString == "http://films.test:8096/base/Videos/1a/stream.mp4?static=true&mediaSourceId=2b&deviceId=d&ApiKey=secret")
        #expect(CutPlaylist.file(behind: URL(string: "http://films.test/Videos/1a/subtitles.m3u8")!) == nil)
    }

    @Test(arguments: [nil, PieceFault.even, .drifting])
    func anAddressSaysWhatIsPutRight(fault: PieceFault?) {
        let address = SubtitledPlaylist.address(of: page, fault: fault)
        #expect(address.flatMap(SubtitledPlaylist.fault) == fault && address.flatMap(SubtitledPlaylist.server) == page)
    }

    @Test func theLastPieceCanBeLeftOut() {
        #expect(CutPlaylist.withoutLast("#EXTM3U\r\n#EXTINF:6,\r\n0.mp4\r\n#EXTINF:6,\r\n1.mp4\r\n#EXT-X-ENDLIST\r\n") == "#EXTM3U\n#EXTINF:6,\n0.mp4\n#EXT-X-ENDLIST\n")
        for list in ["#EXTM3U\n#EXTINF:6,\n0.mp4\n#EXT-X-ENDLIST\n", "", "#EXTM3U"] { #expect(CutPlaylist.withoutLast(list) == list) }
    }

    @Test func eachServerHasItsOwnFault() throws {
        func fault(_ kind: ServerKind, _ media: String, isCopied: Bool = true) throws -> PieceFault? {
            try ServerAddressBook(kind: kind, baseURL: page, token: "t").pieceFault(of: JSONDecoder().decode(PlexMedia.self, from: Data(media.utf8)), in: "7", isCopied: isCopied)
        }
        let (mp4, matroska, old) = (#"{"container":"mp4","videoCodec":"hevc"}"#, #"{"container":"mkv","videoCodec":"h264"}"#, #"{"container":"mp4","videoCodec":"mpeg4"}"#)
        #expect(try fault(.jellyfin, mp4) == .even && fault(.jellyfin, matroska) == .drifting && fault(.jellyfin, matroska, isCopied: false) == nil && fault(.jellyfin, old) == nil && fault(.jellyfin, mp4, isCopied: false) == nil)
        #expect(try fault(.jellyfin, #"{"container":"mp4","videoCodec":"h264","videoProfile":"High 10"}"#) == nil, "encoded, so its pieces are even")
        #expect(try fault(.jellyfin, #"{"container":"mkv","videoCodec":"hevc","videoProfile":"Main 10"}"#) == .drifting)
        for kind in [ServerKind.emby, .plex] { #expect(try fault(kind, mp4) == nil && fault(kind, matroska) == nil) }
    }

    @Test func thePiecesOfACutPictureComeFromTheServerAndTheirListFromHere() {
        let master = URL(string: "http://films.test/Videos/1a/master.m3u8?a=1")!
        #expect(SubtitledPlaylist.answer(Data("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nmain.m3u8?a=1".utf8), from: master, fault: .even)
            == .playlist("#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\ncrucible-even-http://films.test/Videos/1a/main.m3u8?a=1"))
        #expect(SubtitledPlaylist.answer(Data("#EXTM3U\n#EXT-X-MAP:URI=\"hls1/main/-1.mp4?b=2\"\n#EXTINF:6,\nhls1/main/0.mp4?b=2".utf8), from: master, fault: .even)
            == .playlist("#EXTM3U\n#EXT-X-MAP:URI=\"http://films.test/Videos/1a/hls1/main/-1.mp4?b=2\"\n#EXTINF:6,\nhttp://films.test/Videos/1a/hls1/main/0.mp4?b=2"))
    }
}

@Suite("Key pictures of an MP4 file")
struct KeyPicturesTests {
    private func box(_ name: String, _ inside: Data) -> Data { word(UInt32(inside.count + 8)) + Data(name.utf8) + inside }
    private func word(_ value: UInt32) -> Data { withUnsafeBytes(of: value.bigEndian) { Data($0) } }
    private func words(_ values: [UInt32]) -> Data { values.reduce(Data()) { $0 + word($1) } }

    private func track(_ handler: String, perSecond: UInt32, runs: [UInt32], keys: [UInt32]?) -> Data {
        let table = box("stsd", Data(count: 90)) + box("stts", words([0, UInt32(runs.count / 2)] + runs)) + (keys.map { box("stss", words([0, UInt32($0.count)] + $0)) } ?? Data())
        let media = box("mdhd", words([0, 0, 0, perSecond, 0, 0])) + box("hdlr", words([0, 0]) + Data(handler.utf8) + Data(count: 13)) + box("minf", box("vmhd", Data(count: 12)) + box("stbl", table))
        return box("trak", box("tkhd", Data(count: 84)) + box("mdia", media))
    }

    private func film(_ tracks: [Data], picturesFirst: Bool) -> Data {
        let index = box("moov", box("mvhd", Data(count: 100)) + tracks.reduce(Data(), +))
        let pictures = box("mdat", Data(count: 300_000))
        return box("ftyp", Data("isomiso2".utf8)) + (picturesFirst ? pictures + index : index + pictures)
    }

    private final class Reads: @unchecked Sendable { var bytes = 0, count = 0 }

    private func times(_ film: Data, _ reads: Reads = Reads()) async throws -> [Double]? {
        try await KeyPictures.times { place, count in
            guard place < film.count else { throw URLError(.badServerResponse) }
            reads.count += 1
            let found = film[Int(place)..<min(film.count, Int(place) + count)]
            reads.bytes += found.count
            return Data(found)
        }
    }

    @Test(arguments: [true, false])
    func theyAreFoundWhereverTheIndexLies(picturesFirst: Bool) async throws {
        let sound = track("soun", perSecond: 48000, runs: [10, 1024], keys: nil)
        let picture = track("vide", perSecond: 24000, runs: [1000, 1001], keys: [1, 251, 501, 751])
        let reads = Reads()
        let found = try #require(try await times(film([sound, picture], picturesFirst: picturesFirst), reads))
        #expect(found.count == 4 && zip(found, [0, 10.427083, 20.854167, 31.28125]).allSatisfy { abs($0 - $1) < 0.001 })
        #expect(reads.count <= 3 && reads.bytes < 200_000, "the pictures themselves were read")
    }

    @Test func picturesOfUnevenLengthCount() async throws {
        #expect(try await times(film([track("vide", perSecond: 1000, runs: [2, 40, 3, 100], keys: [1, 3, 4, 5])], picturesFirst: false)) == [0, 0.08, 0.18, 0.28])
    }

    @Test func aFileThatDoesNotSayHasNone() async throws {
        #expect(try await times(film([track("vide", perSecond: 1000, runs: [5, 40], keys: nil)], picturesFirst: false)) == nil)
        #expect(try await times(film([track("soun", perSecond: 1000, runs: [5, 40], keys: nil)], picturesFirst: false)) == nil)
        #expect(try await times(film([track("vide", perSecond: 1000, runs: [5, 40], keys: [1, 99])], picturesFirst: false)) == nil)
        #expect(try await times(film([track("vide", perSecond: 0, runs: [5, 40], keys: [1])], picturesFirst: false)) == nil)
        await #expect(throws: URLError.self) { try await times(Data("not a film at all, and not long".utf8)) }
    }
}
