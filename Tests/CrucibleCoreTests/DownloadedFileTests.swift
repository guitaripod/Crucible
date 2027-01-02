import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CrucibleCore

@Suite struct DownloadedFileTests {
    private static let phone = PlaybackCapabilities(decodesHEVC: true, decodesAV1: false, showsHDR: true, opensOriginalFiles: true)
    private static let freePhone = PlaybackCapabilities(decodesHEVC: true, decodesAV1: false, showsHDR: true, carriesEngine: true)
    private static let bare = PlaybackCapabilities(decodesHEVC: true, decodesAV1: false, showsHDR: true)

    private static let sound = #"{"id":2,"streamType":2,"index":1,"codec":"aac","languageTag":"en","default":true}"#

    private func title(_ container: String = "mkv", codec: String = "hevc", size: Int64 = 9_000_000_001, bitrate: Int = 12000, parts: Int = 1, streams: [String] = []) throws -> (PlexMetadata, PlexMedia) {
        let listed = ([#"{"id":1,"streamType":1,"index":0,"codec":"\#(codec)","bitDepth":8}"#, Self.sound] + streams).joined(separator: ",")
        let part = #"{"id":7,"key":"/library/parts/7/1690000000/file.\#(container)","size":\#(size),"duration":7200000,"Stream":[\#(listed)]}"#
        let media = #"{"id":3,"videoCodec":"\#(codec)","audioCodec":"aac","container":"\#(container)","bitrate":\#(bitrate),"height":1080,"Part":[\#(Array(repeating: part, count: parts).joined(separator: ","))]}"#
        let title = #"{"ratingKey":"42","type":"movie","title":"Ember","Media":[\#(media)],"Chapter":[{"index":1,"startTimeOffset":0,"endTimeOffset":60000},{"index":2,"startTimeOffset":60000,"endTimeOffset":90000}]}"#
        let found = try JSONDecoder().decode(PlexMetadata.self, from: Data(title.utf8))
        return (found, try #require(found.Media?.first))
    }

    private func file(_ found: (PlexMetadata, PlexMedia), from kind: ServerKind = .plex, ceiling: Int? = nil, on capabilities: PlaybackCapabilities = phone) -> DownloadedFile? {
        DownloadedFile(found.1, of: found.0, from: kind, ceiling: ceiling, capabilities: capabilities)
    }

    @Test func aFileThisDevicePlaysIsDownloadedAsItIs() throws {
        let matroska = try title()
        #expect(try #require(file(matroska)).isOpenedHere)
        #expect(file(matroska, on: Self.freePhone) == nil, "Opening a Plex server's films here is Pro's")
        #expect(file(matroska, from: .emby, on: Self.freePhone)?.isOpenedHere == true, "Emby's are opened here for everybody")
        #expect(file(matroska, from: .emby, on: Self.bare) == nil)
        for capabilities in [Self.phone, Self.freePhone, Self.bare] {
            let plain = try #require(try file(title("mp4"), on: capabilities))
            #expect(!plain.isOpenedHere && plain.name == "film.mp4")
        }
        #expect(try file(title("mp4", codec: "vp9")) == nil)
        #expect(try file(title(parts: 2)) == nil)
        #expect(try file(title(size: 0)) == nil)
    }

    @Test func theQualityChosenIsKeptTo() throws {
        let matroska = try title(bitrate: 12000)
        #expect(file(matroska, ceiling: 20000) != nil)
        #expect(file(matroska, ceiling: 8000) == nil)
    }

    /// The system's player would leave these tracks out, so the engine opens the file wherever the app carries it.
    @Test(arguments: [
        #"{"id":3,"streamType":2,"index":2,"codec":"ac3"}"#,
        #"{"id":3,"streamType":3,"index":2,"codec":"pgs"}"#,
        #"{"id":3,"streamType":3,"codec":"srt","format":"srt","key":"/library/streams/3"}"#,
    ])
    func aFileWithMoreTracksThanTheSystemOffersIsOpenedHere(_ track: String) throws {
        let found = try title("mp4", streams: [track])
        #expect(file(found, on: Self.freePhone)?.isOpenedHere == true)
        #expect(file(found, on: Self.bare)?.isOpenedHere == false)
    }

    @Test func aPlainSubtitleNeedsNoEngine() throws {
        #expect(try file(title("mp4", streams: [#"{"id":3,"streamType":3,"index":2,"codec":"mov_text"}"#]))?.isOpenedHere == false)
    }

    /// Every size of file comes apart into pieces that make the file again, and any part of it is found in them.
    @Test(arguments: [1, 4_194_304, 4_194_305, 900_000_000, 9_000_000_001, 68_719_476_736] as [Int64])
    func itsPiecesAreTheFile(_ size: Int64) throws {
        let file = try #require(file(title(size: size)))
        let book = ServerAddressBook(baseURL: try #require(URL(string: "http://10.0.0.2:32400")), token: "t")
        var end: Int64 = 0
        for name in file.names {
            let request = try #require(file.request(for: name, in: book))
            #expect(request.url?.path == "/library/parts/7/1690000000/file.mkv")
            let range = try #require(request.value(forHTTPHeaderField: "Range")).dropFirst("bytes=".count).split(separator: "-").compactMap { Int64($0) }
            #expect(range[0] == end && range[1] >= range[0])
            end = range[1] + 1
            #expect(DownloadedFile.isAnswer(range[1] - range[0] + 1, status: 206, to: request))
            #expect(!DownloadedFile.isAnswer(range[1] - range[0], status: 206, to: request))
            #expect(!DownloadedFile.isAnswer(size, status: 200, to: request))
        }
        #expect(end == size && file.names.count <= 1100)
        #expect(file.stretches(of: 0..<size).map(\.piece) == file.names)
        for _ in 0..<200 {
            let start = Int64.random(in: 0..<size)
            let range = start..<Int64.random(in: start + 1...size)
            let stretches = file.stretches(of: range)
            #expect(stretches.reduce(0) { $0 + Int64($1.bytes.count) } == Int64(range.count))
            let first = try #require(stretches.first), number = try #require(Int64(first.piece.split(separator: ".").last ?? ""))
            let asked = try #require(file.request(for: first.piece, in: book)?.value(forHTTPHeaderField: "Range"))
            #expect(asked.hasPrefix("bytes=\(start - first.bytes.lowerBound)-"), "piece \(number) begins where the file's own count says")
            #expect(stretches.dropFirst().allSatisfy { $0.bytes.lowerBound == 0 })
        }
        #expect(file.stretches(of: size..<size + 10).isEmpty)
    }

    @Test func whatIsKeptSaysAllOfIt() throws {
        let subtitles = [#"{"id":5,"streamType":3,"codec":"srt","format":"srt","key":"/library/streams/5","languageTag":"fi"}"#, #"{"id":6,"streamType":3,"index":3,"codec":"pgs","languageTag":"de"}"#]
        let found = try title(streams: subtitles)
        let file = try #require(file(found))
        let kept = try JSONDecoder().decode(DownloadedFile.self, from: JSONEncoder().encode(file))
        #expect(kept.names == file.names && kept.name == "film.mkv" && kept.names.first == "subtitle-5.srt")
        #expect(kept.chapters == file.chapters && kept.chapters.count == 2)
        #expect(kept.isOf(found.1))
        #expect(try !kept.isOf(title(size: 9_000_000_002).1), "the server has another file by now")
        let streams = try #require(kept.media.Part?.first?.Stream)
        #expect(streams.compactMap(\.bcp47Language) == ["en", "fi", "de"])
    }

    /// A library keeps the size it read when it scanned the film, and the film may have been replaced since.
    @Test func theServersAnswerSaysHowLongTheFileIs() throws {
        let found = try title(size: 9_000_000_001)
        let file = try #require(file(found))
        let book = ServerAddressBook(baseURL: try #require(URL(string: "http://10.0.0.2:32400")), token: "t")
        let question = try #require(file.lengthRequest(in: book))
        #expect(question.value(forHTTPHeaderField: "Range") == "bytes=0-0" && question.url?.path == "/library/parts/7/1690000000/file.mkv")
        let real = try #require(file.measured(status: 206, contentRange: "bytes 0-0/5000000"))
        #expect(real.bytes == 5_000_000 && real.names == ["film.mkv.0", "film.mkv.1"] && real.name == file.name)
        #expect(real.request(for: "film.mkv.1", in: book)?.value(forHTTPHeaderField: "Range") == "bytes=4194304-4999999")
        #expect(real.isOf(found.1), "the library still says what it said")
        #expect(real.goesOn(as: real) && !file.goesOn(as: real) && !real.goesOn(as: file))
        let same = try #require(file.measured(status: 206, contentRange: "bytes 0-0/9000000001"))
        #expect(file.goesOn(as: same) && same.names == file.names)
        #expect(file.measured(status: 200, contentRange: nil) == nil)
        #expect(file.measured(status: 206, contentRange: "bytes 0-0/*") == nil)
        #expect(file.measured(status: 404, contentRange: nil) == nil)
    }

    @Test func aSubtitleTheServerDoesNotGiveStopsNothing() {
        #expect(DownloadedFile.isSpare("subtitle-5.srt") && !DownloadedFile.isSpare("film.mkv.0"))
        #expect(!DownloadedFile.isAnswer(88, status: 404, to: nil) && DownloadedFile.isAnswer(88, status: 200, to: nil))
    }

    @Test func aDownloadedFilePlaysWithItsTracks() throws {
        let subtitles = [
            #"{"id":5,"streamType":3,"codec":"srt","format":"srt","key":"/library/streams/5"}"#,
            #"{"id":6,"streamType":3,"index":3,"codec":"pgs"}"#,
            #"{"id":8,"streamType":3,"codec":"srt","format":"srt","key":"/library/streams/8"}"#,
        ]
        let file = try #require(file(title(streams: subtitles)))
        let address = try #require(URL(string: "http://127.0.0.1:5000/42/film.mkv"))
        let source = OfflinePlaybackSource(fileURL: address, markers: [], durationSecs: 7200, file: file, subtitleFiles: ["subtitle-5.srt"])
        let stream = source.stream { subtitles, sounds in
            #expect(subtitles.map(\.id) == [5, 6] && sounds.map(\.id) == [2])
            return StreamChoice(subtitleId: 6, audioStreamId: 2)
        }
        #expect(stream.isOriginal && stream.isDirectPlay && stream.subtitleDelivery == .drawn && stream.chosenSubtitleId == 6 && stream.chapters.count == 2)
        let book = ServerAddressBook(baseURL: try #require(URL(string: "http://10.0.0.2:32400")), token: "t")
        let asked = OriginalFileRequest(stream: stream, start: 9, in: book, download: source)
        #expect(asked.subtitles.map(\.file) == [URL(string: "http://127.0.0.1:5000/42/subtitle-5.srt"), nil])
        let request = PlaybackRequest(ratingKey: "42", mediaType: "movie", showRatingKey: nil, seasonRatingKey: nil, resumePosition: 0, offline: source)
        #expect(!request.playsConvertedCopy && request.withoutDownload.offline == nil)
    }

    @Test func aConvertedCopyHasNoTracksToChooseFrom() throws {
        let source = OfflinePlaybackSource(fileURL: try #require(URL(string: "http://127.0.0.1:5000/42/index.m3u8")), markers: [], durationSecs: 7200)
        let stream = source.stream { _, _ in StreamChoice(subtitleId: 1, audioStreamId: 1) }
        #expect(!stream.isOriginal && stream.subtitles.isEmpty && stream.audioTracks.isEmpty && stream.chosenSubtitleId == nil)
        #expect(PlaybackRequest(ratingKey: "42", mediaType: "movie", showRatingKey: nil, seasonRatingKey: nil, resumePosition: 0, offline: source).playsConvertedCopy)
    }
}
