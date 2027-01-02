import Foundation
import Testing
@testable import CrucibleCore

@MainActor
@Suite(.serialized)
struct OriginalFilesTests {
    private let phone = PlaybackCapabilities(decodesHEVC: true, decodesAV1: false, showsHDR: true, opensOriginalFiles: true)
    private let book = ServerAddressBook(baseURL: URL(string: "http://192.168.1.5:32400")!, token: "tok")

    private func media(
        _ container: String = "mkv", video: String = "hevc", audio: String = "truehd", profile: String = "main 10", height: Int = 2160, kbps: Int = 60_000,
        picture: [String: Any] = ["bitDepth": 10], streams: [[String: Any]] = [], parts: Int = 1, key: String = "/library/parts/7/1/film.mkv"
    ) -> [String: Any] {
        let stream = picture.merging(["id": 1, "streamType": 1, "index": 0, "codec": video]) { $1 }
        let part: [String: Any] = ["id": 7, "key": key, "duration": 7_200_000, "Stream": [stream] + streams]
        return ["id": 3, "container": container, "videoCodec": video, "audioCodec": audio, "videoProfile": profile, "height": height, "bitrate": kbps,
                "Part": Array(repeating: part, count: parts)]
    }

    private func decoded(_ json: [String: Any]) throws -> PlexMedia {
        try JSONDecoder().decode(PlexMedia.self, from: JSONSerialization.data(withJSONObject: json))
    }

    private func takes(_ json: [String: Any], on device: PlaybackCapabilities? = nil) throws -> Bool {
        OriginalFiles.takes(try decoded(json), capabilities: device ?? phone)
    }

    /// Emby hands Apple's player nothing it keeps its place in, short of encoding every film anew.
    @Test func whatAnEmbyServerHasIsOpenedForEverybody() throws {
        let free = PlaybackCapabilities(decodesHEVC: true, decodesAV1: false, showsHDR: true, carriesEngine: true)
        for film in try [media(), media(video: "h264", profile: "high", height: 1080, picture: ["bitDepth": 8])].map(decoded) {
            #expect(OriginalFiles.takes(film, from: .emby, capabilities: free))
            for kind in [ServerKind.plex, .jellyfin] { #expect(!OriginalFiles.takes(film, from: kind, capabilities: free) && OriginalFiles.takes(film, from: kind, capabilities: phone)) }
            for without in [free.withoutOriginalFiles, phone.withoutOriginalFiles] { #expect(!OriginalFiles.takes(film, from: .emby, capabilities: without)) }
        }
        #expect(try !OriginalFiles.takes(decoded(media(video: "vc1", profile: "advanced", picture: ["bitDepth": 8])), from: .emby, capabilities: free))
    }

    private let sound: [[String: Any]] = [
        ["id": 12, "streamType": 2, "index": 2, "codec": "ac3", "languageCode": "eng", "title": "Commentary"],
        ["id": 11, "streamType": 2, "index": 1, "codec": "truehd", "languageCode": "eng", "default": true],
    ]
    private let words: [[String: Any]] = [
        ["id": 31, "streamType": 3, "codec": "srt", "key": "/library/streams/31", "languageCode": "fin", "format": "srt"],
        ["id": 21, "streamType": 3, "index": 3, "codec": "pgs", "languageCode": "eng"],
        ["id": 22, "streamType": 3, "index": 4, "codec": "srt", "languageCode": "swe", "forced": true],
    ]

    @Test func aFileIsOpenedHereWheneverTheChipDecodesItsPicture() throws {
        #expect(try takes(media()))
        #expect(try takes(media("mp4", audio: "dca")))
        #expect(try takes(media(video: "h264", profile: "high", height: 1080, picture: ["bitDepth": 8])))
        #expect(try !takes(media(), on: phone.withoutOriginalFiles))
    }

    @Test func aPictureTheChipCannotDecodeIsLeftToTheServer() throws {
        #expect(try !takes(media(video: "vc1", profile: "advanced", picture: ["bitDepth": 8])))
        #expect(try !takes(media(video: "mpeg2video", profile: "main", picture: [:])))
        #expect(try !takes(media(video: "h264", profile: "high 10", height: 1080, picture: [:])))
        #expect(try !takes(media(video: "h264", profile: "high", height: 1080, picture: ["bitDepth": 8, "scanType": "interlaced"])))
        #expect(try !takes(media(profile: "rext", picture: ["bitDepth": 12])))
        #expect(try !takes(media(video: "av1", profile: "main")))
        #expect(try takes(media(video: "av1", profile: "main"), on: PlaybackCapabilities(decodesHEVC: true, decodesAV1: true, showsHDR: true, opensOriginalFiles: true)))
    }

    @Test func anAppleTVHDTakesH264NoLargerThanItsChipDoes() throws {
        let hd = PlaybackCapabilities(decodesHEVC: false, decodesAV1: false, showsHDR: false, opensOriginalFiles: true)
        #expect(try !takes(media(), on: hd))
        #expect(try takes(media(video: "h264", profile: "high", height: 1080, picture: ["bitDepth": 8]), on: hd))
        #expect(try !takes(media(video: "h264", profile: "high", height: 2160, picture: ["bitDepth": 8]), on: hd))
    }

    @Test func aFilmInPiecesADiscImageAndARefusedFileAreLeftToTheServer() throws {
        #expect(try !takes(media(parts: 2)))
        #expect(try !takes(media("iso")))
        defer { OriginalFiles.reset() }
        OriginalFiles.refuse("/library/parts/7/1/film.mkv")
        #expect(try !takes(media()))
        #expect(try takes(media(key: "/library/parts/8/1/other.mkv")))
    }

    private func server(_ versions: [[String: Any]]) -> DetailStubServer {
        let server = DetailStubServer()
        server.reply(path: "/library/metadata/5", body: ["MediaContainer": ["size": 1, "Metadata": [["ratingKey": "5", "type": "movie", "title": "Film", "duration": 7_200_000, "Media": versions]]]])
        server.reply(path: "/library/parts/7", body: [:])
        return server
    }

    private func stream(
        from server: DetailStubServer, subtitle: Int? = nil, audio: Int? = nil, on device: PlaybackCapabilities, converts: Bool = false
    ) async throws -> ResolvedStream {
        try await StreamResolver.resolve(api: server.client, ratingKey: "5", startSecs: nil, selectedSubtitleId: subtitle, selectedAudioStreamId: audio,
                                         forceTranscode: converts, capabilities: device)
    }

    @Test func anMKVPlaysAsTheFileItIsInAnyTrackItCarries() async throws {
        let server = server([media(streams: sound + words)])
        let plain = try await stream(from: server, on: phone)
        #expect(plain.isOriginal && plain.isDirectPlay && plain.subtitleDelivery == .none)
        #expect(plain.url.path == "/library/parts/7/1/film.mkv")
        #expect(StreamCost(plain) == .remux)
        #expect(!server.requests.contains { $0.contains("transcode") })

        let pictures = try await stream(from: server, subtitle: 21, audio: 12, on: phone)
        #expect(pictures.isOriginal && pictures.subtitleDelivery == .drawn && pictures.chosenAudioStreamId == 12)
        let text = try await stream(from: server, subtitle: 31, on: phone)
        #expect(text.isOriginal && text.subtitleDelivery == .track)
        #expect(pictures.playing(audio: 11, subtitle: 22).subtitleDelivery == .track)
        #expect(text.playing(audio: 11, subtitle: 21).subtitleDelivery == .drawn && text.playing(audio: 11, subtitle: 21).isOriginal)
        #expect(text.playing(audio: nil, subtitle: nil).subtitleDelivery == .none)
    }

    @Test func withoutTheEngineOrAfterItFailedTheServerConverts() async throws {
        let server = server([media(streams: sound + words)])
        #expect(try await !stream(from: server, on: phone.withoutOriginalFiles).isDirectPlay)
        #expect(try await !stream(from: server, on: phone, converts: true).isDirectPlay)
    }

    @Test func aFileTheSystemPlaysStaysWithTheSystemPlayer() async throws {
        let server = server([media("mp4", audio: "eac3", profile: "main", height: 1080, picture: ["bitDepth": 8], streams: [["id": 11, "streamType": 2, "index": 1, "codec": "eac3", "default": true]] + words)])
        let plain = try await stream(from: server, on: phone)
        #expect(plain.isDirectPlay && !plain.isOriginal)
        #expect(try await stream(from: server, subtitle: 31, on: phone).isOriginal, "a subtitle beside the film needs the engine")
    }

    @Test func tenBitsOfH264AreLeftToTheConverterThoughTheFileLooksPlayable() async throws {
        let film = { (profile: String) in
            [self.media("mp4", video: "h264", audio: "aac", profile: profile, height: 1080, picture: ["bitDepth": profile == "high" ? 8 : 10])]
        }
        #expect(try await stream(from: server(film("high")), on: phone).isDirectPlay)
        #expect(try await !stream(from: server(film("high 10")), on: phone).isDirectPlay)
    }

    @Test func theBestVersionIsPickedOnceEveryOneOfThemPlays() throws {
        let versions = [try decoded(media("mp4", audio: "aac", profile: "main", height: 1080, kbps: 8000)), try decoded(media())]
        #expect(MediaVersions.preferredIndex(versions, capabilities: phone.withoutOriginalFiles) == 0)
        #expect(MediaVersions.preferredIndex(versions, capabilities: phone) == 1)
    }

    @Test func theEngineIsToldWhereEachTrackIs() async throws {
        let server = server([media(streams: sound + words)])
        let stream = try await stream(from: server, subtitle: 31, on: phone)
        let request = OriginalFileRequest(stream: stream, start: -3, in: book)
        #expect(request.start == 0 && request.audio == 11 && request.subtitle == 31)
        #expect(request.audioTracks.map(\.id) == [12, 11] && request.audioTracks.map(\.place) == [1, 0] && request.audioTracks.map(\.index) == [2, 1])
        let beside = try #require(request.subtitles.first)
        #expect(beside.file?.path == "/library/streams/31" && beside.index == nil && beside.format == "srt" && beside.language == "fin" && !beside.isPicture)
        #expect(request.subtitles.dropFirst().map(\.place) == [0, 1] && request.subtitles.dropFirst().allSatisfy { $0.file == nil })
        #expect(request.subtitles[1].isPicture && request.subtitles[2].isForced)
    }

    @Test func theEngineBelongsToWhoeverHasProAndCanBeSwitchedOff() async {
        let previous = Preferences.opensOriginalFiles
        defer {
            Preferences.opensOriginalFiles = previous
            OriginalFiles.reset()
        }
        #expect(!OriginalFiles.isOn && !ProFeature.listed(isTV: true).contains(.originalFiles))
        #expect(!SettingsCatalog.entries(on: .phone).contains { $0.item == .preference(.originalFiles) })

        let access = ProAccess(provider: ScriptedProAccess(status: .free, delay: .milliseconds(1)))
        OriginalFiles.install(for: access)
        #expect(OriginalFiles.isOn, "a store that has not answered holds nothing back")
        access.apply(.free)
        #expect(!OriginalFiles.isOn && OriginalFiles.isInstalled)
        #expect(ProFeature.listed(isTV: true).first == .originalFiles)
        #expect(SettingsCatalog.entries(on: .tv).contains { $0.item == .preference(.originalFiles) })
        #expect(!SettingsCatalog.entries(on: .linux).contains { $0.item == .preference(.originalFiles) })

        var asked: [ProFeature?] = []
        access.paywallPresenter = { request, done in
            asked.append(request.feature)
            done(false)
        }
        var shown: [Bool] = []
        PreferenceSetting.originalFiles.press(true, with: access) { shown.append(PreferenceSetting.originalFiles.isOn) }
        #expect(asked == [.originalFiles] && shown == [false])

        access.apply(.pro(.included))
        #expect(OriginalFiles.isOn)
        PreferenceSetting.originalFiles.press(false, with: access) { shown.append(PreferenceSetting.originalFiles.isOn) }
        #expect(!OriginalFiles.isOn && shown == [false, false] && asked.count == 1)
    }

    @Test func streamInfoSaysTheFileIsOpenedHereAndWhatProWouldHaveDone() async throws {
        let server = server([media(streams: sound + words)])
        let opened = try await stream(from: server, on: phone)
        #expect(StreamInfo.lines(stream: opened, route: .local, quality: .original, audioId: nil, subtitleId: nil).first?.value == "Original File, Opened Here")
        let converted = try await stream(from: server, on: phone.withoutOriginalFiles)
        let speaksOfPro = { (quality: Preferences.Quality) in
            StreamInfo.lines(stream: converted, route: .local, quality: quality, audioId: nil, subtitleId: nil).contains { $0.label == "Crucible Pro" }
        }
        #expect(!speaksOfPro(.original), "an app without the engine has nothing to offer")
        defer { OriginalFiles.reset() }
        let access = ProAccess(provider: ScriptedProAccess(status: .free, delay: .milliseconds(1)))
        OriginalFiles.install(for: access)
        access.apply(.free)
        #expect(speaksOfPro(.original) && !speaksOfPro(.medium))
        access.apply(.pro(.included))
        #expect(!speaksOfPro(.original))
    }

    private func track(index: Int?, place: Int, language: String?) -> OriginalTrack {
        OriginalTrack(id: 1, index: index, place: place, file: nil, format: nil, language: language, name: nil, isForced: false, isPicture: false)
    }

    @Test func aTrackIsFoundByItsNumberOrItsPlaceWhicheverSpeaksItsLanguage() {
        let file = [FileTrack(id: 1, language: "eng"), FileTrack(id: 2, language: "fin"), FileTrack(id: 3, language: nil)]
        #expect(track(index: 2, place: 1, language: "fi").find(in: file) == 2)
        #expect(track(index: nil, place: 1, language: "fin").find(in: file) == 2)
        #expect(track(index: 9, place: 2, language: nil).find(in: file) == 3, "a number the file does not have leaves the place")
        #expect(track(index: 1, place: 1, language: "fi").find(in: file) == 2, "the one in the right language")
        #expect(track(index: 1, place: 1, language: "sv").find(in: file) == 1, "neither speaks it, so the number")
        #expect(track(index: nil, place: 7, language: "fi").find(in: file) == nil)
        let beside = OriginalTrack(id: 1, index: 1, place: 0, file: URL(string: "http://server/31"), format: "srt", language: "fi", name: nil, isForced: false, isPicture: false)
        #expect(beside.find(in: file) == nil, "a file beside the film is none of its own")
    }

    /// The engine lists text first, the language asked for at the top, and pictures last.
    @Test func aLineOfTheSystemsSubtitleMenuIsTheTrackItNames() {
        let text = [OriginalSubtitleMenu.Line(id: 5, language: "fi", name: "Finnish"), .init(id: 6, language: "es", name: "Spanish"), .init(id: 7, language: "es", name: "Spanish SDH")]
        let menu = OriginalSubtitleMenu(
            lines: [.init(language: "es", name: "Spanish SDH"), .init(language: "fi", name: "suomi"), .init(language: "es", name: "Spanish"), .init(language: "en", name: "Pictures")],
            text: text, pictures: [.init(id: 4, language: "en", name: "English")]
        )
        #expect([0, 1, 2, 3, 4].map(menu.track(at:)) == [7, 5, 6, 4, nil])
        #expect([7, 5, 6, 4, 9].map(menu.place(of:)) == [0, 1, 2, 3, nil])
        #expect(OriginalSubtitleMenu(lines: [], text: text, pictures: []).place(of: 5) == nil)
    }

    @Test func aDiscsSubtitleStandsWhereItStoodOnTheDisc() {
        let film = CGSize(width: 1920, height: 800), disc = CGSize(width: 1920, height: 1080)
        let low = DiscCanvas.place(CGRect(x: 0.25, y: 960 / 1080, width: 0.5, height: 60 / 1080), on: disc, over: film)
        #expect(abs(low.minY - 820 / 800) < 0.0001 && abs(low.height - 60 / 800) < 0.0001 && low.minX == 0.25 && low.width == 0.5)
        let same = CGRect(x: 0.1, y: 0.8, width: 0.8, height: 0.1)
        #expect(abs(DiscCanvas.place(same, on: CGSize(width: 960, height: 400), over: film).minY - 0.8) < 0.0001)
        #expect(DiscCanvas.place(same, on: .zero, over: film) == same && DiscCanvas.place(same, on: disc, over: .zero) == same)
        let room = CGRect(x: 0, y: 100, width: 400, height: 200)
        #expect(DiscCanvas.kept(CGRect(x: 50, y: 290, width: 300, height: 40), in: room) == CGRect(x: 50, y: 260, width: 300, height: 40))
        #expect(DiscCanvas.kept(CGRect(x: -20, y: 80, width: 300, height: 40), in: room) == CGRect(x: 0, y: 100, width: 300, height: 40))
    }

    @Test func aFilmThatFillsTheScreenReachesPastIt() {
        let film = CGSize(width: 2400, height: 1000), screen = CGRect(x: 0, y: 0, width: 1400, height: 1000)
        #expect(DiscCanvas.whole(film, showing: screen) == CGRect(x: -500, y: 0, width: 2400, height: 1000))
        #expect(DiscCanvas.whole(CGSize(width: 1000, height: 1000), showing: screen) == CGRect(x: 0, y: -200, width: 1400, height: 1400))
        let fitted = CGRect(x: 0, y: 208, width: 1400, height: 583)
        #expect(DiscCanvas.whole(film, showing: fitted) == fitted)
        #expect(DiscCanvas.whole(.zero, showing: screen) == screen)
    }
}
