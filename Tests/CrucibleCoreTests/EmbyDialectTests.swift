import Foundation
import Testing

@testable import CrucibleCore

/// The same questions as to a Jellyfin server, put to an Emby one: where it keeps things elsewhere, calls them otherwise or has them in
/// another shape.
@Suite("An Emby server read as a Plex one")
struct EmbyDialectTests {
    private static let views = #"{"Items":[{"Id":"3","Name":"Movies","CollectionType":"movies"},{"Id":"5","Name":"TV Shows","CollectionType":"tvshows"}]}"#

    private func read(_ server: RecordedJellyfin, _ path: String, _ query: [String: String] = [:], method: String = "GET") async throws -> PlexMediaContainer {
        guard case .json(let data) = try await server.translator.answer(JellyfinQuestion(method: method, path: path, query: query)) else { throw APIError.noServerConfigured }
        return try JSONDecoder().decode(PlexResponse.self, from: data).MediaContainer
    }

    private func film(_ id: String, _ more: String = "") -> String {
        #"{"Id":"\#(id)","Name":"Undertow","Type":"Movie","RunTimeTicks":36000000000\#(more.isEmpty ? "" : "," + more)}"#
    }

    private func put(_ method: String, _ path: String, _ query: [String: String] = [:], _ body: [String: Any]? = nil) -> EmbyDialect.Question {
        EmbyDialect.of(EmbyDialect.Question(method: method, path: path, query: query, body: body))
    }

    @Test(arguments: [
        ("GET", "/UserViews", "/Users/u/Views"), ("GET", "/UserItems/Resume", "/Users/u/Items/Resume"), ("POST", "/UserItems/7/UserData", "/Users/u/Items/7/UserData"),
        ("POST", "/UserPlayedItems/7", "/Users/u/PlayedItems/7"), ("DELETE", "/UserFavoriteItems/7", "/Users/u/FavoriteItems/7"),
        ("GET", "/Items", "/Users/u/Items"), ("GET", "/Items/7", "/Users/u/Items/7"), ("GET", "/Items/7/LocalTrailers", "/Users/u/Items/7/LocalTrailers"),
    ])
    func whatIsAViewersOwnIsUnderTheViewer(method: String, path: String, there: String) {
        let question = put(method, path, ["userId": "u"])
        #expect(question.path == there && question.query["userId"] == nil)
    }

    @Test(arguments: [("GET", "/Items/7/Similar"), ("GET", "/Shows/NextUp"), ("GET", "/Genres")])
    func theRestStaysWhereItIsAndNamesTheViewer(method: String, path: String) {
        let question = put(method, path, ["userId": "u"])
        #expect(question.path == path && question.query["userId"] == "u")
    }

    @Test func whatEmbyTellsOnlyWhenAskedIsAskedFor() {
        let plain = put("GET", "/Items", ["userId": "u", "fields": "Overview"]).query["fields"]?.split(separator: ",") ?? []
        #expect(plain.first == "Overview" && plain.contains("ProductionYear") && plain.contains("UserDataLastPlayedDate") && !plain.contains("AlternateMediaSources"))
        #expect(put("GET", "/Items", ["userId": "u", "fields": "MediaSources"]).query["fields"]?.hasSuffix("AlternateMediaSources") == true)
        #expect(put("POST", "/UserPlayedItems/7", ["userId": "u"]).query["fields"] == nil)
    }

    @Test func aPlaylistAndAMessageAreAskedForInTheAddress() {
        let list = put("POST", "/Playlists", [:], ["Name": "Rainy days", "Ids": ["4", "9"]])
        #expect(list.body == nil && list.query == ["Name": "Rainy days", "Ids": "4,9"])
        #expect(put("POST", "/Sessions/s/Message", [:], ["Text": "Hi", "TimeoutMs": 10_000]).query == ["Text": "Hi", "TimeoutMs": "10000"])
        #expect(put("POST", "/Items/7", [:], ["name": "Hi"]).body?["name"] as? String == "Hi")
    }

    @Test(arguments: [
        (#"{"Id":"7","UserData":{"PlayCount":1}}"#, #"{"id":"7","userData":{"playCount":1}}"#),
        (#"{"ImageTags":{"Primary":"a"},"ProviderIds" : { "IMDB":"tt1" },"Name":"X"}"#, #"{"imageTags":{"Primary":"a"},"providerIds" : { "IMDB":"tt1" },"name":"X"}"#),
        (#"["Id","Name: Id",{"Name":"Id\": \"Name","Id":null}]"#, #"["Id","Name: Id",{"name":"Id\": \"Name","id":null}]"#),
        (#"{"ÄRa":"É","":1,"iD":2}"#, #"{"ÄRa":"É","":1,"iD":2}"#), (#"{"Id":"half"#, #"{"id":"half"#), ("", ""), ("\"", "\""),
    ])
    func namesAreReadAsJellyfinWritesThemAndValuesAsTheyAre(said: String, heard: String) {
        #expect(String(decoding: EmbyDialect.lowered(Data(said.utf8)), as: UTF8.self) == heard)
    }

    @Test func aFilmIsReadWholeWithItsVersionsMarkersStillsAndTags() async throws {
        let server = RecordedJellyfin(["/base/Users/u/Views": Self.views, "/base/Users/u/Items/7": film("7", #"""
        "ProviderIds":{"Imdb":"tt1","Tmdb":"2"},"CommunityRating":7.5,"OfficialRating":"PG","ProductionYear":1999,"TagItems":[{"Name":"Sea","Id":"12"}],
        "Chapters":[{"Name":"One","StartPositionTicks":0,"MarkerType":"Chapter","ImageTag":"c0"},{"Name":"","StartPositionTicks":300000000,"MarkerType":"IntroStart"},
                    {"Name":"","StartPositionTicks":900000000,"MarkerType":"IntroEnd"},{"Name":"Two","StartPositionTicks":1200000000,"MarkerType":"Chapter"},
                    {"Name":"","StartPositionTicks":34000000000,"MarkerType":"CreditsStart"}],
        "MediaSources":[{"Id":"mediasource_7","ItemId":"7","Path":"/m/a.mkv","Container":"mkv"},{"Id":"mediasource_8","ItemId":"8","Path":"/m/b.mkv","Container":"mkv"}]
        """#)], kind: .emby)
        let title = try #require(try await read(server, "/library/metadata/7", ["includeMarkers": "1"]).Metadata?.first)
        #expect(title.year == 1999 && title.contentRating == "PG" && title.externalGuids?.map(\.id) == ["imdb://tt1", "tmdb://2"] && title.Label?.map(\.tag) == ["Sea"])
        #expect(title.Chapter?.map(\.tag) == ["One", "Two"] && title.Chapter?.map(\.startTimeOffset) == [0, 120_000])
        #expect(title.Marker?.map(\.type) == ["intro", "credits"] && title.Marker?.map(\.startTimeOffset) == [30_000, 3_400_000] && title.Marker?.map(\.endTimeOffset) == [90_000, 3_600_000])
        let parts = (title.Media ?? []).compactMap { $0.Part?.first }
        #expect(parts.map(\.key) == ["/library/parts/7/mediasource_7/file.mkv", "/library/parts/7/mediasource_8/file.mkv"])
        #expect(parts.map(\.stillsPath) == ["/library/stills/7/index", "/library/stills/8/index"])
        #expect(JellyfinFiles.file("/library/stills/8/index") == "/Videos/8/index.bif?width=320")
    }

    /// Emby puts a chapter every five minutes into a film that has none.
    @Test func chaptersTheServerMadeUpAreNone() async throws {
        func chapters(_ starts: [Int64]) async throws -> Int {
            let list = starts.map { #"{"Name":"Chapter","StartPositionTicks":\#($0 * 10_000_000),"MarkerType":"Chapter"}"# }.joined(separator: ",")
            let server = RecordedJellyfin(["/base/Users/u/Views": Self.views, "/base/Users/u/Items/7": film("7", #""Chapters":[\#(list)]"#)], kind: .emby)
            return try await read(server, "/library/metadata/7").Metadata?.first?.Chapter?.count ?? 0
        }
        #expect(try await chapters([0, 300, 600]) == 0)
        #expect(try await chapters([0, 300, 601]) == 3)
    }

    @Test func whatComesNextArrivesWithWhatWasBegun() async throws {
        let server = RecordedJellyfin([
            "/base/Users/u/Views": Self.views,
            "/base/Users/u/Items/Resume?parentId=3": #"{"Items":[\#(film("7", #""UserData":{"PlaybackPositionTicks":9,"LastPlayedDate":"2027-01-01T10:00:00Z"}"#))]}"#,
            "/base/Users/u/Items/Resume?parentId=5": #"{"Items":[{"Id":"40","Name":"Two","Type":"Episode","SeriesId":"4","SeriesName":"Salt","UserData":{"PlaybackPositionTicks":0}}]}"#,
            "/base/Users/u/Items": #"{"Items":[{"Id":"39","Type":"Episode","SeriesId":"4","UserData":{"LastPlayedDate":"2027-01-01T12:00:00Z"}}]}"#,
        ], kind: .emby)
        #expect(try await read(server, "/library/onDeck").Metadata?.map(\.id) == ["40", "7"])
        #expect(!server.asked.contains { $0.contains("NextUp") })
    }

    @Test func userDataIsSentBackWholeAndATitleLeavesContinueWatchingByItsOwnDoor() async throws {
        let server = RecordedJellyfin(["/base/Users/u/Items/7": film("7", #""UserData":{"PlayCount":3,"IsFavorite":true,"PlaybackPositionTicks":5}"#)], kind: .emby)
        _ = try await server.translator.answer(JellyfinQuestion(method: "GET", path: "/:/progress", query: ["key": "7", "time": "2000"]))
        let kept = server.body(of: "/base/Users/u/Items/7/UserData")
        #expect(kept["playCount"] as? Int == 3 && kept["isFavorite"] as? Bool == true && kept["playbackPositionTicks"] as? Int == 20_000_000)
        _ = try await server.translator.answer(JellyfinQuestion(method: "PUT", path: "/actions/removeFromContinueWatching", query: ["ratingKey": "7"]))
        #expect(server.query(of: "/base/Users/u/Items/7/HideFromResume") == ["hide": "true"])
    }

    @Test func whatHappenedElsewhereIsWrittenInOneGoAndTheStarsStayHere() async throws {
        let server = RecordedJellyfin(["/base/Users/u/Items/7": film("7", #""UserData":{"PlayCount":1,"IsFavorite":true}"#)], kind: .emby)
        let told = ["key": "7", "views": "4", "viewedAt": "1500000000", "time": "61000", "rating": "9"]
        _ = try await server.translator.answer(JellyfinQuestion(method: "PUT", path: "/:/settle", query: told))
        let kept = server.body(of: "/base/Users/u/Items/7/UserData")
        #expect(kept["played"] as? Bool == true && kept["playCount"] as? Int == 4 && kept["lastPlayedDate"] as? String == "2017-07-14T02:40:00Z")
        #expect(kept["playbackPositionTicks"] as? Int == 610_000_000 && kept["isFavorite"] as? Bool == true && kept["rating"] == nil)
        #expect(KeptStars(server: server.server)["7"] == 9)
        KeptStars(server: server.server)["7"] = nil
    }

    @Test func aCollectionIsMadeWithItsTitlesAndFilledLater() async throws {
        let server = RecordedJellyfin(["/base/Collections": #"{"Id":"88"}"#, "/base/Collections/88/Items": ""], kind: .emby)
        let uri = PlexItemURI.make(machineIdentifier: "m", ratingKeys: ["3", "4"])
        let made = try await server.translator.answer(JellyfinQuestion(method: "POST", path: "/library/collections", query: ["title": "Coast", "uri": uri, "type": "1", "sectionId": ""]))
        guard case .json(let data) = made else { return #expect(Bool(false), "no collection") }
        #expect(try JSONDecoder().decode(PlexResponse.self, from: data).MediaContainer.Metadata?.first?.ratingKey == "88")
        #expect(server.query(of: "/base/Collections") == ["name": "Coast", "ids": "3,4"])
        _ = try await server.translator.answer(JellyfinQuestion(method: "PUT", path: "/library/collections/88/items", query: ["uri": uri]))
        #expect(server.query(of: "/base/Collections/88/Items") == ["ids": "3,4"])
    }

    @Test func filtersAreListedFromWhereEmbyKeepsThem() async throws {
        let server = RecordedJellyfin([
            "/base/Users/u/Views": Self.views, "/base/Genres": #"{"Items":[{"Name":"Drama","Id":"1"}]}"#, "/base/Years": #"{"Items":[{"Name":"1994"},{"Name":"1999"},{"Name":"x"}]}"#,
        ], kind: .emby)
        #expect(try await server.server.facets("genre", of: "3", types: "Movie").genres == ["Drama"])
        #expect(try await server.server.facets("decade", of: "3", types: "Movie").years == [1994, 1999])
        #expect(server.query(of: "/base/Genres")["parentId"] == "3")
    }

    @Test func subtitlesAreLookedForToTheTitlesFile() async throws {
        let server = RecordedJellyfin([
            "/base/Users/u/Items/7": film("7", #""MediaSources":[{"Id":"mediasource_7","ItemId":"7"}]"#), "/base/Items/7/RemoteSearch/Subtitles/fin": #"[{"Id":"9","Name":"One","Format":"srt"}]"#,
        ], kind: .emby)
        guard case .json = try await server.translator.answer(JellyfinQuestion(method: "GET", path: "/library/metadata/7/subtitles", query: ["language": "fi"])) else { Issue.record("no answer"); return }
        #expect(server.query(of: "/base/Items/7/RemoteSearch/Subtitles/fin")["mediaSourceId"] == "mediasource_7")
    }

    /// An Emby server's television is a pre-alpha: nobody meets it who did not turn it on, and the server is not even asked.
    @Test func televisionIsThereOnceItIsTurnedOnAndTheServerListsAChannel() async throws {
        func guides(_ channels: String) async throws -> Int {
            let server = RecordedJellyfin(["/base/LiveTv/Info": #"{"IsEnabled":true}"#, "/base/LiveTv/Channels": #"{"Items":[\#(channels)]}"#], kind: .emby)
            guard case .json(let data) = try await server.translator.answer(JellyfinQuestion(method: "GET", path: "/livetv/dvrs", query: [:])) else { return -1 }
            return try #require((JSONSerialization.jsonObject(with: data) as? [String: [String: Any]])?["MediaContainer"]?["size"] as? Int)
        }
        let channel = #"{"Id":"9","Name":"Harbour One"}"#
        #expect(!LiveTVPreferences.showsEmbyChannels)
        #expect(try await guides(channel) == 0)
        LiveTVPreferences.showsEmbyChannels = true
        defer { LiveTVPreferences.showsEmbyChannels = false }
        #expect(try await guides("") == 0)
        #expect(try await guides(channel) == 1)
    }

    @Test func aChannelIsLeftByTheNameTheServerGaveItsPlaying() async throws {
        let server = RecordedJellyfin(["/base/Items/9/PlaybackInfo": #"{"PlaySessionId":"p1","MediaSources":[{"Id":"m9","LiveStreamId":"a_b"}]}"#], kind: .emby)
        let translator = server.translator
        _ = try await translator.answer(JellyfinQuestion(method: "POST", path: "/livetv/dvrs/1/channels/9/tune", query: [:]))
        try await translator.leave(liveStream: "a_b")
        #expect(server.query(of: "/base/LiveStreams/Close") == ["liveStreamId": "a_b", "playSessionId": "p1"])
    }

    /// Emby ignores where a playlist should begin, so it is never asked to begin anywhere.
    @Test func aStreamBeginsAtTheBeginningWhereverItShouldStart() {
        var order = StreamOrder(title: "7", session: "s")
        order.file = "/library/parts/7/mediasource_8/file.mkv"
        order.start = 600
        order.beginsAtStart = true
        let stream = JellyfinFiles.stream(order, from: .emby)
        #expect(stream.hasPrefix("/Videos/7/master.m3u8?") && !stream.contains("startTimeTicks") && stream.contains("mediaSourceId=mediasource_8"))
    }

    /// What was asked of the server for `path`, by name.
    private func asked(_ path: String = "/library/metadata/7", by reader: StreamOrder.Reader, of server: ServerKind = .emby) -> [String: String] {
        var order = StreamOrder(path: path, session: "s")
        order.reader = reader
        let fields = JellyfinFiles.stream(order, from: server).split(separator: "?").last?.split(separator: "&") ?? []
        return Dictionary(fields.map { ($0.split(separator: "=")[0].description, $0.split(separator: "=").last?.description ?? "") }) { $1 }
    }

    /// The pieces of an MP4 are counted from zero whenever Emby starts over, and a picture passed on as it is begins seconds before its place
    /// after a jump, so a player that jumps about gets neither.
    @Test func eachReaderGetsPiecesItKeepsItsPlaceIn() {
        let player = asked(by: .player)
        #expect(player["segmentContainer"] == "ts" && player["videoCodec"] == "h264" && player["allowVideoStreamCopy"] == "false")
        let broadcast = asked("/livetv/sessions/5/m5/l5", by: .player)
        #expect(broadcast["segmentContainer"] == "ts" && broadcast["videoCodec"] == "h264" && broadcast["allowVideoStreamCopy"] == nil)
        let everyKind = asked(by: .everyKind)
        #expect(everyKind["segmentContainer"] == "ts" && everyKind["videoCodec"] == "h264,hevc" && everyKind["allowVideoStreamCopy"] == nil)
        #expect(asked(by: .cutter)["segmentContainer"] == "mp4" && asked(by: .cutter)["videoCodec"] == "h264,hevc")
        #expect(asked(by: .cutter)["breakOnNonKeyFrames"] == "false" && asked(by: .cutter)["audioCodec"] == "aac")
        for server in [ServerKind.emby, .jellyfin] {
            for reader in [StreamOrder.Reader.player, .cutter] { #expect(asked(by: reader, of: server)["h264-profile"] == "high,main,baseline,constrainedbaseline") }
            #expect(asked(by: .everyKind, of: server)["h264-profile"] == nil)
        }
        for reader in [StreamOrder.Reader.player, .everyKind, .cutter] {
            #expect(asked(by: reader, of: .jellyfin)["segmentContainer"] == "mp4" && asked(by: reader, of: .jellyfin)["videoCodec"] == "h264,hevc")
        }
    }

    @Test func anAddressForAReaderWithoutHeadersProvesItselfInEmbysWord() throws {
        let book = ServerAddressBook(kind: .emby, baseURL: try #require(URL(string: "http://emby.test:8096")), token: "secret")
        let url = try #require(book.file("/library/parts/7/mediasource_7/file.mkv"))
        #expect(url.query?.contains("api_key=secret") == true && url.query?.contains("ApiKey") == false)
    }
}

extension SavedSessionSuites {
    @Suite("Stars for a server that keeps none")
    struct KeptStarsTests {
        @Test func starsStayOnTheDeviceAndShowOnTheTitle() async throws {
            let server = RecordedJellyfin(["/base/Users/u/Views": #"{"Items":[]}"#, "/base/Users/u/Items/7": #"{"Id":"7","Name":"Undertow","Type":"Movie"}"#], kind: .emby)
            func rate(_ stars: String) async throws -> Double? {
                _ = try await server.translator.answer(JellyfinQuestion(method: "PUT", path: "/:/rate", query: ["key": "7", "rating": stars]))
                guard case .json(let data) = try await server.translator.answer(JellyfinQuestion(method: "GET", path: "/library/metadata/7", query: [:])) else { return -2 }
                return try JSONDecoder().decode(PlexResponse.self, from: data).MediaContainer.Metadata?.first?.userRating
            }
            #expect(try await rate("7") == 7)
            #expect(KeptStars(server: RecordedJellyfin([:], kind: .jellyfin).server)["7"] == nil, "another server's stars are its own")
            #expect(try await rate("-1") == nil)
            #expect(!server.asked.contains { $0.hasPrefix("POST") })
        }
    }
}
