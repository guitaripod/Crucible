@testable import CrucibleCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CrucibleDemo

struct DemoCollectionsAndPlaylistsTests {
    @Test func theMoviesLibraryListsItsCollections() async throws {
        try await withDemo { demo in
            let collections = try await CollectionsFeed.collections(inSection: "1", api: demo.api)
            #expect(collections.map(\.title) == ["Salvage Stories", "After Dark"])
            #expect(collections.allSatisfy { $0.mediaType == "collection" && $0.thumb?.isEmpty == false && ($0.childCount ?? 0) > 0 })
            #expect(try await CollectionsFeed.collections(inSection: "3", api: demo.api).map(\.title) == ["Ice and Silence"])
            #expect(try await CollectionsFeed.collections(inSection: "2", api: demo.api).isEmpty)
        }
    }

    @Test func aCollectionHoldsItsMembersAndTheirsTagsPointBack() async throws {
        try await withDemo { demo in
            let collection = try #require(try await CollectionsFeed.collection(named: "salvage stories", inSection: "1", api: demo.api))
            let items = try await CollectionsFeed.items(inCollection: collection.id, api: demo.api)
            #expect(items.map(\.title) == ["Halcyon", "Deep Field", "Tidewater", "Saltwater Kings"])
            let halcyon = try await demo.metadata("1001")
            #expect(halcyon.collectionNames == ["Salvage Stories"])
            #expect(try await demo.metadata("1003").collectionNames.isEmpty)
        }
    }

    @Test func theDemoStartsWithPlaylistsTheViewerCanEdit() async throws {
        try await withDemo { demo in
            let playlists = try await PlaylistsFeed.playlists(api: demo.api)
            #expect(playlists.map(\.title) == ["Friday Night", "Sci-Fi Marathon"])
            #expect(playlists.allSatisfy { !$0.isSmart && $0.posterPath?.isEmpty == false })
            let entries = try await PlaylistsFeed.items(inPlaylist: playlists[0].id, api: demo.api)
            #expect(entries.map(\.title) == ["Cold Meridian", "Undertow", "Night Ferry"])
            #expect(entries.allSatisfy { $0.playlistItemID != nil })
        }
    }

    @Test func aPlaylistCanBeMadeAddedToTrimmedMovedAndDeleted() async throws {
        try await withDemo { demo in
            let made = try #require(try await PlaylistService.create(title: "Rainy Day", adding: ["1003"], api: demo.api))
            try await PlaylistService.add(["1005", "1027"], toPlaylist: made.id, api: demo.api)
            var entries = try await PlaylistsFeed.items(inPlaylist: made.id, api: demo.api)
            #expect(entries.map(\.title) == ["Low Tide", "Glass Harbour", "Moth Season"])

            let anchor = PlaylistService.anchor(movingFrom: 2, to: 0, in: entries)
            try await PlaylistService.move(playlistItemID: try #require(entries[2].playlistItemID), after: anchor, inPlaylist: made.id, api: demo.api)
            entries = try await PlaylistsFeed.items(inPlaylist: made.id, api: demo.api)
            #expect(entries.map(\.title) == ["Moth Season", "Low Tide", "Glass Harbour"])

            try await PlaylistService.remove(playlistItemID: try #require(entries[1].playlistItemID), fromPlaylist: made.id, api: demo.api)
            #expect(try await PlaylistsFeed.items(inPlaylist: made.id, api: demo.api).map(\.title) == ["Moth Season", "Glass Harbour"])

            try await PlaylistService.delete(playlist: made.id, api: demo.api)
            #expect(try await PlaylistsFeed.playlists(api: demo.api).map(\.title) == ["Friday Night", "Sci-Fi Marathon"])
        }
    }

    @Test func playlistsSurviveARestart() async throws {
        let file = DemoHarness.temporaryStateFile()
        let first = try await DemoHarness.start(stateFile: file)
        _ = try await PlaylistService.create(title: "Kept", adding: ["1003"], api: first.api)
        try await Task.sleep(for: .seconds(1.5))
        await first.stop()

        try await withDemo(stateFile: file) { demo in
            let titles = try await PlaylistsFeed.playlists(api: demo.api).map(\.title)
            #expect(titles == ["Friday Night", "Sci-Fi Marathon", "Kept"])
        }
    }

    @Test func ratingsAreKeptAndSortable() async throws {
        try await withDemo { demo in
            try await RatingService.setRating(UserRating(halfStars: 9), ratingKey: "1003", api: demo.api)
            try await RatingService.setRating(UserRating(halfStars: 4), ratingKey: "1005", api: demo.api)
            #expect(try await demo.metadata("1003").userRating == 9)
            let page = try await demo.api.requestContainer(.sectionItems(sectionId: "1", sort: "userRating:desc", size: 3))
            #expect((page.Metadata ?? []).prefix(2).map(\.id) == ["1003", "1005"])
            try await RatingService.setRating(nil, ratingKey: "1003", api: demo.api)
            #expect(try await demo.metadata("1003").userRating == nil)
        }
    }
}

struct DemoPeopleTests {
    @Test func aCastMembersTitlesComeFromTheActorFilter() async throws {
        try await withDemo { demo in
            let halcyon = try await demo.metadata("1001")
            let pilot = try #require(halcyon.cast.first)
            #expect(PersonFilmography.canOpen(pilot))
            let titles = try await PersonFilmography.titles(of: pilot, api: demo.api)
            #expect(titles.contains { $0.id == "1001" })
            #expect(titles.allSatisfy { ["movie", "show"].contains($0.mediaType) })
            let everyone = try await demo.api.requestContainer(.sectionItems(sectionId: "1", size: 100)).totalSize ?? 0
            #expect(titles.count < everyone)
        }
    }
}

/// Plex's person record for the demo's fictional cast and crew, through the stand-in plex.tv.
@Suite(.serialized)
@MainActor
struct DemoPersonProfileTests {
    /// A store that asks this demo's plex.tv stand-in directly, since other suites move the shared host override.
    private func store(_ demo: DemoHarness) -> PersonProfileStore {
        let plexTV = demo.endpoint.plexTVURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return PersonProfileStore(fetch: { endpoint, token in
            var components = try #require(URLComponents(string: plexTV + endpoint.path))
            components.queryItems = endpoint.queryItems
            var request = URLRequest(url: try #require(components.url))
            request.setValue(token, forHTTPHeaderField: "X-Plex-Token")
            let (data, response) = try await URLSession.shared.data(for: request)
            #expect((response as? HTTPURLResponse)?.statusCode == 200)
            return data
        }, token: { demo.endpoint.token }, directory: nil)
    }

    /// A demo on the main actor the person store lives on.
    private func withPersonDemo(_ body: (DemoHarness) async throws -> Void) async throws {
        let demo = try await DemoHarness.start()
        do {
            try await body(demo)
        } catch {
            await demo.stop()
            throw error
        }
        await demo.stop()
    }

    @Test func castAndCrewCarryTheKeysAndFiltersAPersonPageOpensWith() async throws {
        try await withPersonDemo { demo in
            let halcyon = try await demo.metadata("1001")
            let pilot = try #require(halcyon.cast.first)
            #expect(pilot.tagKey == "demo-maren-vale")
            #expect(pilot.filter == "actor=\(pilot.id ?? 0)")
            let director = try #require(halcyon.Director?.first)
            #expect(director.tagKey == "demo-ana-reyes")
            let crew = try #require(MovieDetailModel(item: halcyon).crew.first { $0.tag == "Ana Reyes" })
            #expect(PersonSeed(role: crew).canOpen)
            let titles = try await PersonFilmography.titles(of: crew, api: demo.api)
            #expect(titles.contains { $0.id == "1001" })
            for title in titles {
                let full = try await demo.metadata(title.id)
                #expect(full.Director?.contains { $0.tag == "Ana Reyes" } == true || full.Writer?.contains { $0.tag == "Ana Reyes" } == true)
            }
        }
    }

    @Test func aPersonHasAProfileCreditsAndKnownFor() async throws {
        try await withPersonDemo { demo in
            let store = store(demo)
            let profile = try #require(try await store.profile("demo-maren-vale"))
            #expect(profile.name == "Maren Vale")
            #expect(profile.portrait == "/actors/maren-vale.jpg")
            #expect(profile.bornAt?.count == 10)
            #expect(profile.birthplace?.isEmpty == false)
            #expect(profile.biography?.contains("Maren Vale") == true)
            let groups = try await store.credits("demo-maren-vale")
            let acting = try #require(groups.first { $0.type == "actor" })
            #expect(acting.credits.contains { $0.key == "1001" && $0.role == "Pilot" })
            #expect(try await store.knownFor("demo-maren-vale").isEmpty == false)
            #expect(try await store.profile("demo-nobody") == nil)
            let crew = try await store.credits("demo-ana-reyes")
            #expect(Set(crew.map(\.type)) == ["director", "writer"])
        }
    }

    @Test func thePageJoinsTheCreditsToTheServer() async throws {
        try await withPersonDemo { demo in
            let halcyon = try await demo.metadata("1001")
            let seed = PersonSeed(role: try #require(halcyon.cast.first), castmates: halcyon.cast, fromTitle: halcyon.title)
            var last: PersonPage?
            for await page in PersonPageLoader.pages(seed, api: demo.api, store: store(demo)) { last = page }
            let page = try #require(last)
            #expect(!page.isFallback && !page.isLoading)
            #expect(page.knownFor.contains { $0.id == "plex://movie/1001" && $0.isOnServer })
            #expect(page.filmography.first?.type == "actor")
            #expect(page.libraryTitles.contains { $0.id == "1001" })
            #expect(page.castmates.count == halcyon.cast.count - 1)
            #expect(page.facts.isEmpty == false)

            let director = try #require(halcyon.Director?.first)
            let crewSeed = PersonSeed(role: PlexRole(id: director.id, tag: director.tag, role: nil, thumb: nil, tagKey: director.tagKey, filter: director.filter))
            var crewPage: PersonPage?
            for await next in PersonPageLoader.pages(crewSeed, api: demo.api, store: store(demo)) { crewPage = next }
            #expect(crewPage?.filmography.first?.type == "director")
        }
    }
}

struct DemoActivityTests {
    @Test func theDemoServerHasTwoPeopleWatching() async throws {
        try await withDemo { demo in
            let sessions = try await ServerActivity.sessions(api: demo.api)
            #expect(sessions.count == 2)
            #expect(sessions.compactMap { ServerActivity.subtitle($0) }.count == 2)
            #expect(sessions.contains { ServerActivity.isTranscoding($0) })
            #expect(sessions.allSatisfy { $0.progressPercent > 0 })
        }
    }
}

struct DemoExtrasTests {
    @Test func aMovieListsItsTrailersAndTheyPlay() async throws {
        try await withDemo { demo in
            let halcyon = try await demo.metadata("1001")
            let extras = DetailExtras.items(in: halcyon)
            #expect(extras.map(\.subtype) == ["trailer", "behindTheScenes"])
            let trailer = try #require(extras.first)
            let loaded = try await demo.metadata(trailer.id)
            #expect(loaded.mediaType == "clip")
            #expect(loaded.Media?.first?.Part?.first?.key.hasPrefix("/library/parts/") == true)
            let listed = try await demo.api.requestContainer(.sectionItems(sectionId: "1", size: 100)).Metadata ?? []
            #expect(!listed.contains { $0.mediaType == "clip" })
            #expect(try await demo.metadata("1003").extras.isEmpty)
        }
    }
}

struct DemoFacetTests {
    @Test func aLibraryListsAndFiltersByDecadeRatingAndResolution() async throws {
        try await withDemo { demo in
            for facet in LibraryFacet.allCases {
                let container = try await demo.api.requestContainer(.sectionFacet(sectionId: "1", facet: facet.queryName))
                let values = (container.Directory ?? []).compactMap(\.key)
                #expect(values.count > 1, "\(facet) lists \(values)")
                let first = try #require(values.first)
                let page = try await demo.api.requestContainer(.sectionItems(sectionId: "1", size: 100, filters: [facet.queryName: first]))
                let total = try await demo.api.requestContainer(.sectionItems(sectionId: "1", size: 100)).totalSize ?? 0
                #expect((page.totalSize ?? 0) > 0)
                #expect((page.totalSize ?? 0) < total)
            }
            let decades = try await demo.api.requestContainer(.sectionFacet(sectionId: "1", facet: "decade")).Directory ?? []
            #expect(decades.allSatisfy { $0.title?.hasSuffix("s") == true })
        }
    }
}

struct DemoSubtitleSearchTests {
    @Test func aSearchFindsMatchesAndADownloadAddsATrack() async throws {
        try await withDemo { demo in
            let found = try await SubtitleSearch.search(ratingKey: "1003", language: "fi", api: demo.api)
            #expect(found.count == 3)
            #expect(found.first?.perfectMatch == true)
            let before = try await demo.metadata("1003").subtitleStreams.count
            try await SubtitleSearch.download(try #require(found.first), ratingKey: "1003", language: "fi", api: demo.api)
            let after = try await demo.metadata("1003").subtitleStreams
            #expect(after.count == before + 1)
            #expect(after.last?.language == "Finnish")
            let path = try #require(after.last?.key)
            let (data, _) = try await demo.get(path)
            #expect(String(decoding: data, as: UTF8.self).contains("Meidän ei pitäisi olla täällä."), "a Finnish download reads in Finnish")
        }
    }
}

struct DemoWatchlistTests {
    private func titles(_ demo: DemoHarness) async throws -> [String] {
        let json = try await demo.json("/library/sections/watchlist/all")
        let rows = try #require((json["MediaContainer"] as? [String: Any])?["Metadata"] as? [[String: Any]])
        return rows.compactMap { $0["title"] as? String }
    }

    @Test func theWatchlistHoldsTitlesOnTheServerAndTitlesNot() async throws {
        try await withDemo { demo in
            let listed = try await titles(demo)
            #expect(listed.count == 4)
            #expect(listed.contains("Halcyon"))
            #expect(listed.contains("Night Train to Nowhere"))
        }
    }

    @Test func glassOrchardsNewSeasonIsOutOnTheWatchlist() async throws {
        try await withDemo { demo in
            let api = demo.api
            let check = WatchlistReleaseCheck(
                fetchChildren: { try await api.requestContainer(.folderPath("/library/metadata/\($0)/children")).Metadata ?? [] },
                isOnServer: { try await WatchlistService.localMatch(for: $0, api: api) != nil }
            )
            let watchlist = try await api.requestContainer(.folderPath("/library/sections/watchlist/all")).Metadata ?? []
            let found = await check.run(watchlist: watchlist, now: Date())
            #expect(found.map(\.title) == ["Glass Orchard"])
            let release = try #require(found.first)
            #expect(release.season == 3)
            #expect(release.premiered)
            #expect(release.episodeCount == 2)
            #expect(release.posterPath == DemoLibrary.remotePoster(980_002))
        }
    }

    @Test func theCatalogueListsTheSeasonsLibraryShowsLackBehindThePlexTVPrefix() async throws {
        try await withDemo { demo in
            let api = demo.api
            let prefix = "/\(DemoRouter.plexTVPrefix)"
            let check = ShowGapsCheck(fetchChildren: { try await api.requestContainer(.folderPath("\(prefix)/library/metadata/\($0)/children")).Metadata ?? [] })
            let show = try await demo.metadata("2003")
            let leaves = try await api.requestContainer(.folderPath("/library/metadata/2003/allLeaves")).Metadata ?? []
            let gaps = try await check.run(show: show, serverEpisodes: leaves, now: Date())
            #expect(gaps.seasons.map(\.index) == [5])
            let season = try #require(gaps.seasons.first)
            #expect(try await check.episodes(of: season, now: Date()).map(\.episode) == Array(1...8))
            let server = try await api.requestContainer(.folderPath("/library/metadata/2003/children")).Metadata ?? []
            #expect(!server.contains { $0.index == 5 }, "the server itself still answers without the catalogue's season")
            let complete = try await check.run(show: try await demo.metadata("2001"), serverEpisodes: try await api.requestContainer(.folderPath("/library/metadata/2001/allLeaves")).Metadata ?? [], now: Date())
            #expect(complete.isEmpty)
            let (_, watchlist) = try await demo.get("\(prefix)/library/sections/watchlist/all")
            #expect(watchlist.statusCode == 200, "every other plex.tv route answers behind the prefix as before")
        }
    }

    @Test func drySeasonWatchedToTheEndHasItsNextEpisodeOutButNotOnTheServer() async throws {
        try await withDemo { demo in
            let api = demo.api
            let prefix = "/\(DemoRouter.plexTVPrefix)"
            let check = MissingNextCheck(
                fetchLeaves: { try await api.requestContainer(.folderPath("/library/metadata/\($0)/allLeaves")).Metadata ?? [] },
                fetchChildren: { try await api.requestContainer(.folderPath("\(prefix)/library/metadata/\($0)/children")).Metadata ?? [] },
                fetchShow: { try await api.requestContainer(.metadata(ratingKey: $0)).Metadata?.first }
            )
            let result = await check.run(shows: ["2006"], now: Date())
            let next = try #require(result.found.first)
            #expect(next.season == 2)
            #expect(next.episode == 1)
            #expect(next.showTitle == "Dry Season")
            #expect(next.initialSeasonKey == MissingSeason.id(2))
        }
    }

    @Test func addingAndRemovingChangeTheList() async throws {
        try await withDemo { demo in
            let (_, removed) = try await demo.get("/actions/removeFromWatchlist?ratingKey=1001", method: "PUT")
            #expect(removed.statusCode == 200)
            #expect(!(try await titles(demo)).contains("Halcyon"))
            let (_, added) = try await demo.get("/actions/addToWatchlist?ratingKey=1001", method: "PUT")
            #expect(added.statusCode == 200)
            #expect(try await titles(demo).first == "Halcyon")
        }
    }
}
