import Foundation
import Testing

@testable import CrucibleCore

private enum Recorded {
    static let views = """
    {"items":[{"id":"f137a2dd21bbc1b99aa5c0f6bf02a805","name":"Movies","collectionType":"movies"},
              {"id":"767bffe4f11c93ef34b805451a696a4e","name":"TV Shows","collectionType":"tvshows"},
              {"id":"0000000000000000000000000000000a","name":"Books","collectionType":"books"}]}
    """
    static let movies = JellyfinNumber.of("f137a2dd21bbc1b99aa5c0f6bf02a805")
    static let episode = """
    {"id":"708f997a05026d978a7c590dabc0d19a","name":"Low Tide","type":"Episode","seriesId":"a03d891d4731773a2ff1b341f6a749be","seriesName":"The Salt Road",
     "seasonId":"fe02178f3397eba772dfd5e450871b54","seasonName":"Season 2","indexNumber":4,"parentIndexNumber":2,"runTimeTicks":25206986080,
     "premiereDate":"2020-05-07T00:00:00.0000000Z","dateCreated":"2027-01-01T05:21:55.3261696Z","imageTags":{"Primary":"f892"},
     "parentBackdropItemId":"a03d891d4731773a2ff1b341f6a749be","parentBackdropImageTags":["120a"],"seriesPrimaryImageTag":"3fb8","genres":["Drama"],
     "providerIds":{"Imdb":"tt994012","Tvdb":null},"people":[{"name":"Ana Dahl","id":"505cbb37019d10b57f5f908ebf82e059","type":"Director"}],
     "userData":{"playbackPositionTicks":14616000000,"playCount":3,"lastPlayedDate":"2027-01-01T05:00:43.0000000Z","played":false},
     "mediaSources":[{"id":"708f997a05026d978a7c590dabc0d19a","path":"/media/Low Tide.mkv","container":"mov,mp4,m4a","size":3225406,"bitrate":10236000,"defaultAudioStreamIndex":1,
       "mediaStreams":[{"index":0,"type":"Video","codec":"hevc","width":3840,"height":1600,"bitDepth":10,"videoRangeType":"DOVIWithHDR10","dvProfile":8,"dvBlSignalCompatibilityId":1},
                       {"index":1,"type":"Audio","codec":"dts","language":"eng","channels":6,"isDefault":true},
                       {"index":2,"type":"Subtitle","codec":"subrip","language":"fin","isExternal":true,"isTextSubtitleStream":true}]}]}
    """
}

@Suite("A Jellyfin server read as a Plex one")
struct JellyfinTranslatorTests {
    private func read(_ translator: JellyfinTranslator, _ path: String, _ query: [String: String] = [:], method: String = "GET") async throws -> PlexMediaContainer {
        try JSONDecoder().decode(PlexResponse.self, from: try await json(translator, path, query, method: method)).MediaContainer
    }

    private func json(_ translator: JellyfinTranslator, _ path: String, _ query: [String: String] = [:], method: String = "GET") async throws -> Data {
        guard case .json(let data) = try await translator.answer(JellyfinQuestion(method: method, path: path, query: query)) else { throw APIError.noServerConfigured }
        return data
    }

    private struct AlphabetAnswer: Decodable {
        struct Container: Decodable { let Directory: [Letter] }
        struct Letter: Decodable { let title: String; let size: Int }
        let MediaContainer: Container
    }

    private func file(_ translator: JellyfinTranslator, _ path: String, _ query: [String: String] = [:]) async throws -> String? {
        guard case .file(let address) = try await translator.answer(JellyfinQuestion(path: path, query: query)) else { return nil }
        return address
    }

    @Test(arguments: [ServerKind.jellyfin, .emby]) func whatIsSaidOfAPlaylistIsKeptWithTheViewer(kind: ServerKind) async throws {
        let list = "aa37a2dd21bbc1b99aa5c0f6bf02a805"
        let settings = #"{"id":"s","sortBy":"Name","customPrefs":{"about.old":"Rainy days","theme":null,"about.\#(list)":"Clips to come"}}"#
        let place = "/base/DisplayPreferences/crucible"
        let server = RecordedJellyfin([
            place: settings, "/base/\(kind == .emby ? "Users/u/" : "")Items": #"{"items":[{"id":"\#(list)","name":"Later","type":"Playlist","isFolder":true},{"id":"b","name":"Other","type":"Playlist","isFolder":true}]}"#,
        ], kind: kind)
        let found = try await read(server.translator, "/playlists")
        #expect(found.Metadata?.map(\.summary) == ["Clips to come", nil])
        #expect(server.query(of: place)["userId"] == "u")
        _ = try await server.translator.answer(JellyfinQuestion(method: "PUT", path: "/playlists/\(list)", query: ["summary": "One more"]))
        let kept = server.body(of: place)
        #expect(kept["sortBy"] as? String == "Name", "the rest stays as it was")
        #expect((kept["customPrefs"] as? [String: Any])?["about.\(list)"] as? String == "One more")
        #expect((kept["customPrefs"] as? [String: Any])?["about.old"] as? String == "Rainy days")
        _ = try await server.translator.answer(JellyfinQuestion(method: "DELETE", path: "/playlists/\(list)"))
        #expect((server.body(of: place)["customPrefs"] as? [String: Any])?.keys.contains("about.\(list)") == false)
    }

    @Test func anEpisodeIsReadWholeByTheScreens() async throws {
        let jellyfin = RecordedJellyfin(["/base/UserViews": Recorded.views, "/base/Items/708f997a05026d978a7c590dabc0d19a": Recorded.episode])
        let found = try await read(jellyfin.translator, "/library/metadata/708f997a05026d978a7c590dabc0d19a")
        let episode = try #require(found.Metadata?.first)
        #expect(episode.ratingKey == "708f997a05026d978a7c590dabc0d19a" && episode.type == "episode" && episode.title == "Low Tide")
        #expect(episode.grandparentTitle == "The Salt Road" && episode.parentIndex == 2 && episode.index == 4)
        #expect(episode.duration == 2_520_698 && episode.viewOffset == 1_461_600)
        #expect(episode.viewCount ?? 0 == 0, "a start is no play")
        #expect(episode.originallyAvailableAt == "2020-05-07" && episode.addedAt == 1_798_780_915 && episode.lastViewedAt == 1_798_779_643)
        #expect(episode.librarySectionTitle == "TV Shows")
        #expect(episode.Director?.first?.tag == "Ana Dahl" && episode.Genre?.first?.tag == "Drama")
        #expect(episode.externalGuids?.map(\.id) == ["imdb://tt994012"])
        let part = try #require(episode.Media?.first?.Part?.first)
        #expect(part.key == "/library/parts/708f997a05026d978a7c590dabc0d19a/708f997a05026d978a7c590dabc0d19a/file.mp4")
        #expect(episode.Media?.first?.videoResolution == "4k")
        let streams = try #require(part.Stream)
        #expect(streams.map(\.streamType) == [1, 2, 3])
        #expect(streams[0].doviPresent && streams[0].colorTrc == "smpte2084")
        #expect(streams[1].codec == "dca" && streams[1].selected == true)
        #expect(streams[2].key == "/library/streams/708f997a05026d978a7c590dabc0d19a/708f997a05026d978a7c590dabc0d19a/2")
    }

    @Test func onlyLibrariesThatPlayAreListed() async throws {
        let sections = try await read(RecordedJellyfin(["/base/UserViews": Recorded.views]).translator, "/library/sections")
        #expect(sections.Directory?.map(\.title) == ["Movies", "TV Shows"])
        #expect(sections.Directory?.compactMap(\.key) == [String(Recorded.movies), String(JellyfinNumber.of("767bffe4f11c93ef34b805451a696a4e"))])
    }

    @Test func aListingAsksForItsPageInItsOrder() async throws {
        let jellyfin = RecordedJellyfin(["/base/UserViews": Recorded.views, "/base/Items": #"{"items":[{"id":"1a","name":"Afterglow","type":"Movie"}],"totalRecordCount":28}"#])
        let page = try await read(jellyfin.translator, "/library/sections/\(Recorded.movies)/all", [
            "type": "1", "sort": "addedAt:desc", "unwatched": "1", "decade": "2010", "X-Plex-Container-Start": "20", "X-Plex-Container-Size": "5",
        ])
        #expect(page.totalSize == 28 && page.Metadata?.first?.title == "Afterglow")
        let asked = jellyfin.query(of: "/base/Items")
        #expect(asked["startIndex"] == "20" && asked["limit"] == "5" && asked["parentId"] == "f137a2dd21bbc1b99aa5c0f6bf02a805")
        #expect(asked["sortBy"] == "DateCreated,SortName" && asked["sortOrder"] == "Descending,Ascending")
        #expect(asked["filters"] == "IsUnplayed" && asked["years"] == (2010...2019).map(String.init).joined(separator: ","))
    }

    @Test func aGenreIsAskedForByItsWord() async throws {
        let jellyfin = RecordedJellyfin([
            "/base/UserViews": Recorded.views, "/base/Items/Filters": #"{"genres":["Action","Sci-Fi & Fantasy"]}"#, "/base/Items": #"{"items":[],"totalRecordCount":0}"#,
        ])
        _ = try await read(jellyfin.translator, "/library/sections/\(Recorded.movies)/all", ["type": "1", "genre": String(JellyfinNumber.word("Sci-Fi & Fantasy"))])
        #expect(jellyfin.query(of: "/base/Items")["genres"] == "Sci-Fi & Fantasy")
    }

    @Test func aLetterHasWhatLiesBeforeTheNext() async throws {
        let jellyfin = RecordedJellyfin([
            "/base/UserViews": Recorded.views, "/base/Items": #"{"items":[],"totalRecordCount":9}"#,
            "/base/Items?nameLessThan=A": #"{"items":[],"totalRecordCount":2}"#, "/base/Items?nameLessThan=B": #"{"items":[],"totalRecordCount":5}"#,
        ])
        let index = try JSONDecoder().decode(AlphabetAnswer.self, from: try await json(jellyfin.translator, "/library/sections/\(Recorded.movies)/firstCharacter"))
        #expect(index.MediaContainer.Directory.map(\.title) == ["#", "A", "B"] && index.MediaContainer.Directory.map(\.size) == [2, 3, 4])
    }

    @Test func continueWatchingKeepsOneEpisodeOfAShowAndTheLastWatchedFirst() async throws {
        func episode(_ id: String, _ show: String, _ watched: String?) -> String {
            let data = watched.map { #","userData":{"playbackPositionTicks":600000000,"lastPlayedDate":"\#($0)"}"# } ?? ""
            return #"{"id":"\#(id)","name":"\#(id)","type":"Episode","seriesId":"\#(show)"\#(data)}"#
        }
        let jellyfin = RecordedJellyfin([
            "/base/UserViews": Recorded.views,
            "/base/UserItems/Resume?parentId=767": #"{"items":[\#(episode("e1", "s1", "2026-12-30T10:00:00.0000000Z"))]}"#,
            "/base/UserItems/Resume?parentId=f137": #"{"items":[{"id":"m1","name":"m1","type":"Movie","userData":{"playbackPositionTicks":600000000,"lastPlayedDate":"2026-12-28T10:00:00.0000000Z"}}]}"#,
            "/base/Shows/NextUp": #"{"items":[\#(episode("e2", "s1", nil)),\#(episode("e3", "s2", nil))]}"#,
            "/base/Items?parentId=s2": #"{"items":[\#(episode("e0", "s2", "2026-12-31T10:00:00.0000000Z"))]}"#,
        ])
        let deck = try await read(jellyfin.translator, "/library/onDeck").Metadata
        #expect(deck?.compactMap(\.ratingKey) == ["e3", "e1", "m1"])
    }

    @Test func aPlayingIsToldAsItsStartItsMiddleAndItsEnd() async throws {
        let jellyfin = RecordedJellyfin([:])
        let translator = jellyfin.translator
        for (state, time) in [("playing", "0"), ("paused", "60000"), ("stopped", "61000")] {
            _ = try await translator.answer(JellyfinQuestion(path: "/:/timeline", query: ["ratingKey": "1a", "key": "/library/metadata/1a", "state": state, "time": time]))
        }
        #expect(jellyfin.asked == ["POST /base/Sessions/Playing", "POST /base/Sessions/Playing/Progress", "POST /base/Sessions/Playing/Stopped"])
        #expect(jellyfin.body(of: "/base/Sessions/Playing/Progress")["IsPaused"] as? Bool == true)
        #expect(jellyfin.body(of: "/base/Sessions/Playing/Stopped")["PositionTicks"] as? Int == 610_000_000)
        #expect(jellyfin.body(of: "/base/Sessions/Playing")["PlaySessionId"] as? String == jellyfin.body(of: "/base/Sessions/Playing/Stopped")["PlaySessionId"] as? String)
    }

    @Test func chosenTracksReachTheTitleAndItsConvertedStream() async throws {
        let id = "708f997a05026d978a7c590dabc0d19a"
        let translator = RecordedJellyfin(["/base/UserViews": Recorded.views, "/base/Items/\(id)": Recorded.episode]).translator
        let part = try #require(try await read(translator, "/library/metadata/\(id)").Metadata?.first?.Media?.first?.Part?.first)
        let subtitle = try #require(part.Stream?.last?.id)
        _ = try await translator.answer(JellyfinQuestion(method: "PUT", path: "/library/parts/\(part.id ?? 0)", query: ["subtitleStreamID": String(subtitle)]))
        let again = try await read(translator, "/library/metadata/\(id)").Metadata?.first?.Media?.first?.Part?.first?.Stream
        #expect(again?.last?.selected == true)
        var order = StreamOrder(title: id, session: "s")
        order.file = part.key
        order.subtitleStream = subtitle
        order.subtitles = "burn"
        let stream = JellyfinFiles.stream(order)
        #expect(stream.contains("subtitleStreamIndex=2") && stream.contains("subtitleMethod=Encode") && stream.contains("mediaSourceId=\(id)"))
    }

    /// A server told nothing of the subtitles goes on with those it knows, so turning them off is told as well.
    @Test func subtitlesTurnedOffAreToldToTheServer() async throws {
        let jellyfin = RecordedJellyfin([:])
        let translator = jellyfin.translator
        let timeline = JellyfinQuestion(path: "/:/timeline", query: ["ratingKey": "1a", "key": "/library/metadata/1a", "state": "playing", "time": "0"])
        _ = try await translator.answer(timeline)
        #expect(jellyfin.body(of: "/base/Sessions/Playing")["SubtitleStreamIndex"] == nil)
        _ = try await translator.answer(JellyfinQuestion(method: "PUT", path: "/library/parts/\(JellyfinNumber.of("1a"))", query: ["subtitleStreamID": "0"]))
        _ = try await translator.answer(timeline)
        #expect(jellyfin.body(of: "/base/Sessions/Playing/Progress")["SubtitleStreamIndex"] as? Int == -1)
    }

    /// Jellyfin plays the version its id names, and the title's own id names only the first.
    @Test func aConvertedStreamIsMadeOfTheVersionThatWasChosen() {
        var order = StreamOrder(title: "1a", session: "s")
        #expect(JellyfinFiles.stream(order).contains("mediaSourceId=1a&"))
        order.file = "/library/parts/1a/2b/file.mkv"
        #expect(JellyfinFiles.stream(order).contains("mediaSourceId=2b&"))
        #expect(JellyfinFiles.stream(order).hasPrefix("/Videos/1a/master.m3u8?"))
        order.start = 90.6
        #expect(!JellyfinFiles.stream(order).contains("startTimeTicks"), "the player finds its place in a playlist of the whole title")
        order.beginsAtStart = true
        #expect(JellyfinFiles.stream(order).hasPrefix("/Videos/1a/live.m3u8?"))
        #expect(JellyfinFiles.stream(order).contains("startTimeTicks=900000000"))
        order.start = 0
        #expect(JellyfinFiles.stream(order).hasPrefix("/Videos/1a/master.m3u8?"))
    }

    /// What Home shows right after the start was read on another day, so a title can be played before this translator ever wrote it.
    @Test func tracksChosenBeforeTheTitleWasReadAreKeptToo() async throws {
        let id = "708f997a05026d978a7c590dabc0d19a"
        let translator = RecordedJellyfin(["/base/UserViews": Recorded.views, "/base/Items/\(id)": Recorded.episode]).translator
        let question = JellyfinQuestion(method: "PUT", path: "/library/parts/\(JellyfinNumber.of(id))", query: ["subtitleStreamID": String(JellyfinNumber.track(2, of: id))])
        guard case .done = try await translator.answer(question) else { return #expect(Bool(false), "the choice was refused") }
        let streams = try await read(translator, "/library/metadata/\(id)").Metadata?.first?.Media?.first?.Part?.first?.Stream
        #expect(streams?.last?.selected == true)
    }

    /// A Plex server calls what is in such a library films too, so they can be rated and gone on with, and lays them out as frames.
    @Test func aHomeVideoIsAFilmWithAFrameForAPoster() async throws {
        let jellyfin = RecordedJellyfin(["/base/UserViews": Recorded.views, "/base/Items": #"{"items":[{"id":"1a","name":"Ebb","type":"Video","path":"/v/Ebb.mkv"},{"id":"2b","name":"Dune","type":"Movie"}]}"#])
        let titles = try #require(try await read(jellyfin.translator, "/library/sections/\(Recorded.movies)/all").Metadata)
        #expect(titles.map(\.mediaType) == ["movie", "movie"])
        #expect(titles.map(\.hasFrameArtwork) == [true, false])
    }

    @Test func aFolderLeadsIntoTheFoldersInIt() async throws {
        let jellyfin = RecordedJellyfin(["/base/UserViews": Recorded.views, "/base/Items": #"{"items":[{"id":"f1","name":"Trips","type":"Folder","isFolder":true},{"id":"1a","name":"Ebb","type":"Video"}]}"#])
        let translator = jellyfin.translator
        let listing = LibraryFolderListing(container: try await read(translator, "/library/sections/\(Recorded.movies)/folder"))
        #expect(listing.folders.map(\.title) == ["Trips"] && listing.media.map(\.id) == ["1a"])
        _ = try await read(translator, try #require(listing.folders.first?.key))
        #expect(jellyfin.query(of: "/base/Items")["parentId"] == "f1")
    }

    @Test func aPersonIsReadAsPlexsCatalogueTellsOfOne() async throws {
        let id = "708f997a05026d978a7c590dabc0d19a"
        let jellyfin = RecordedJellyfin(["/base/Items/\(id)": ##"{"id":"\##(id)","name":"Ana Dahl","type":"Person","overview":"Born by the sea.","premiereDate":"1942-07-13T00:00:00.0000000Z","endDate":"2020-01-02T00:00:00.0000000Z","productionLocations":["Bergen, Norway"],"providerIds":{"Imdb":"nm0000148","Tmdb":"3"},"imageTags":{"Primary":"f00d"}}"##])
        let answer = try await json(jellyfin.translator, "/library/people/\(id)")
        let person = try #require(PlexPersonDecoder.profile(from: answer, tagKey: id))
        #expect(person.name == "Ana Dahl" && person.biography == "Born by the sea." && person.birthplace == "Bergen, Norway")
        #expect(person.bornAt == "1942-07-13" && person.diedAt == "2020-01-02")
        #expect(person.portrait == "/library/metadata/\(id)/thumb/f00d")
        #expect(person.links.map(\.url.absoluteString) == ["https://www.imdb.com/name/nm0000148", "https://www.themoviedb.org/person/3"])
    }

    /// The owner's tools change the server, so each must be the one request meant and never pass for the title's own page.
    @Test(arguments: [
        (PlexEndpoint.deleteItem(ratingKey: "1a"), ["GET /base/Items/1a", "DELETE /base/Items/1a"]),
        (.refreshItem(ratingKey: "1a"), ["POST /base/Items/1a/Refresh"]),
        (.mergeItems(ratingKey: "1a", others: ["2b"]), ["POST /base/Videos/MergeVersions"]),
        (.splitItem(ratingKey: "1a"), ["DELETE /base/Videos/1a/AlternateSources"]),
        (.terminateSession(sessionId: "s1", reason: "Back soon."), ["POST /base/Sessions/s1/Message", "POST /base/Sessions/s1/Playing/Stop"]),
        (.scanSection(sectionId: String(Recorded.movies), force: false), ["GET /base/UserViews", "POST /base/Items/f137a2dd21bbc1b99aa5c0f6bf02a805/Refresh"]),
    ])
    func anOwnersToolIsTheOneRequestMeant(endpoint: PlexEndpoint, asked: [String]) async throws {
        let jellyfin = RecordedJellyfin(["/base/UserViews": Recorded.views, "/base/Items/1a": #"{"id":"1a","type":"Series"}"#])
        guard case .done = try await jellyfin.translator.answer(Self.question(endpoint)) else { Issue.record("not done: \(endpoint.path)"); return }
        #expect(jellyfin.asked == asked)
    }

    @Test func whatJellyfinHasNothingLikeIsSaidSoAndAsksNothing() async throws {
        for endpoint in [PlexEndpoint.analyzeItem(ratingKey: "1a"), .unmatch(ratingKey: "1a"), .deleteMedia(ratingKey: "1a", mediaId: 7), .activities, .updaterStatus] {
            let jellyfin = RecordedJellyfin(["/base/Items/1a": Recorded.episode])
            guard case .unavailable = try await jellyfin.translator.answer(Self.question(endpoint)) else { Issue.record("answered: \(endpoint.path)"); return }
            #expect(jellyfin.asked.isEmpty)
        }
    }

    @Test func anEditSendsTheWholeTitleBackWithWhatTheOwnerWroteLocked() async throws {
        let jellyfin = RecordedJellyfin(["/base/UserViews": Recorded.views, "/base/Items/1a": #"{"id":"1a","name":"Old","overview":"As it was","lockedFields":["Genres"],"tags":["kept"]}"#])
        let endpoint = PlexEndpoint.editFields(sectionId: String(Recorded.movies), ratingKey: "1a", type: 1, values: ["title": "New", "year": "1999"])
        guard case .done = try await jellyfin.translator.answer(Self.question(endpoint)) else { Issue.record("not edited"); return }
        let sent = jellyfin.body(of: "/base/Items/1a")
        #expect(sent["name"] as? String == "New" && sent["overview"] as? String == "As it was" && sent["productionYear"] as? Int == 1999)
        #expect(sent["tags"] as? [String] == ["kept"] && sent["lockedFields"] as? [String] == ["Genres", "Name"])
    }

    @Test func labelsAreTheTitlesTagsAndWhatItSaysOfItsFilesStaysHome() async throws {
        let jellyfin = RecordedJellyfin([
            "/base/UserViews": Recorded.views,
            "/base/Items/1a": #"{"id":"1a","name":"Old","type":"Movie","tags":["Holiday"],"lockedFields":[],"trickplay":{"1a":{}},"mediaSources":[],"chapters":[]}"#,
        ])
        let translator = jellyfin.translator
        let title = try #require(try await read(translator, "/library/metadata/1a").Metadata?.first)
        #expect(title.Label?.map(\.tag) == ["Holiday"])
        let section = String(Recorded.movies)
        for labels in [["Holiday", IncompatibleTitles.label], []] {
            let endpoint = PlexEndpoint.setLabels(sectionId: section, ratingKey: "1a", type: 1, labels: labels)
            guard case .done = try await translator.answer(Self.question(endpoint)) else { Issue.record("not labelled"); return }
            let sent = jellyfin.body(of: "/base/Items/1a")
            #expect(sent["tags"] as? [String] == labels && sent["lockedFields"] as? [String] == ["Tags"] && sent["name"] as? String == "Old")
            #expect(sent["trickplay"] == nil && sent["mediaSources"] == nil && sent["chapters"] == nil)
        }
    }

    @Test func aLabelIsLookedForOnEpisodesToo() {
        #expect(JellyfinWords.types(ofPlex: ["1", "2", "3", "4"], in: .show) == "Series,Season,Episode")
        #expect(JellyfinWords.types(ofPlex: ["1", "2", "3", "4"], in: .movie) == "Movie,Video,MusicVideo")
        #expect(JellyfinWords.types(ofPlex: ["4"], in: .show) == "Episode" && JellyfinWords.types(ofPlex: [], in: .show) == "Series")
    }

    @Test func aMatchIsTakenAsTheCatalogueSaidItAndOnlyOnceItWasOffered() async throws {
        let jellyfin = RecordedJellyfin([
            "/base/Items/1a": #"{"id":"1a","name":"Dune","type":"Movie","providerIds":{"Tmdb":"841"}}"#,
            "/base/Items/RemoteSearch/Movie": #"[{"Name":"Dune","ProviderIds":{"Tmdb":"438631"},"ProductionYear":2021,"SearchProviderName":"TheMovieDb"},{"Name":"Dune","ProviderIds":{"Tmdb":"841"},"ProductionYear":1984}]"#,
        ])
        let translator = jellyfin.translator
        let take = Self.question(.match(ratingKey: "1a", guid: "tmdb://438631", name: "Dune", year: 2021))
        guard case .unavailable = try await translator.answer(take) else { Issue.record("taken unseen"); return }
        struct Found: Decodable { struct Body: Decodable { let SearchResult: [PlexMatchResult] }; let MediaContainer: Body }
        guard case .json(let data) = try await translator.answer(Self.question(.matches(ratingKey: "1a", title: "Dune", year: nil))) else { Issue.record("nothing found"); return }
        let found = try JSONDecoder().decode(Found.self, from: data).MediaContainer.SearchResult
        #expect(found.map(\.guid) == ["tmdb://438631", "tmdb://841"] && found.map(\.matched) == [false, true])
        guard case .done = try await translator.answer(take) else { Issue.record("not taken"); return }
        #expect(jellyfin.body(of: "/base/Items/RemoteSearch/Apply/1a")["productionYear"] as? Int == 2021)
    }

    private static func question(_ endpoint: PlexEndpoint) -> JellyfinQuestion {
        let asked = ServerQuestion(endpoint)
        return JellyfinQuestion(method: asked.method, path: asked.path, query: Dictionary(asked.query.map { ($0.name, $0.value ?? "") }) { $1 })
    }

    @Test func picturesAndFilesAreNamedWhereTheyAre() async throws {
        let translator = RecordedJellyfin([:]).translator
        #expect(try await file(translator, "/photo/:/transcode", ["url": "/library/metadata/1a/thumb/f892", "width": "300", "height": "450"])
            == "/Items/1a/Images/Primary?tag=f892&fillWidth=300&fillHeight=450&quality=90")
        #expect(try await file(translator, "/photo/:/transcode", ["url": "/library/metadata/1a/clearLogo/9c", "width": "300"]) == "/Items/1a/Images/Logo?tag=9c&maxWidth=300&quality=90")
        #expect(try await file(translator, "/library/parts/1a/2b/file.mkv") == "/Videos/1a/stream.mkv?static=true&mediaSourceId=2b")
        #expect(try await file(translator, "/library/streams/1a/2b/4")?.hasPrefix("/Videos/1a/2b/Subtitles/4/Stream.srt") == true)
        #expect(try await file(translator, "/library/streams/1a/2b/4.ass")?.hasPrefix("/Videos/1a/2b/Subtitles/4/Stream.ass") == true)
    }

    @Test func numbersStayWholeInJSONAndTheSameEveryTime() {
        #expect(Recorded.movies == 4_243_540_126_342_076 && Recorded.movies < 1 << 53)
        #expect(JellyfinNumber.word("Drama") == JellyfinNumber.word("drama") && JellyfinNumber.word("Drama") < 1 << 53)
        let track = JellyfinNumber.track(7, of: "ffffffffffffffffffffffffffffffff")
        #expect(track < 1 << 53 && JellyfinNumber.trackIndex(track) == 7)
        #expect(JellyfinNumber.trackIndex(0) == nil)
    }

    @Test(arguments: [("2027-01-01T05:21:49.7549026Z", 1_798_780_909), ("2024-02-29T23:59:59Z", 1_709_251_199), ("1969-12-31T00:00:00Z", -86_400)])
    func datesAreReadToTheSecond(date: String, seconds: Int) {
        #expect(JellyfinTime.epoch(date) == seconds)
        #expect(JellyfinTime.epoch("0001-01-01T00:00:00.0000000Z") == nil)
    }
}
