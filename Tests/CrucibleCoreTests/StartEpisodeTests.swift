import Foundation
import Testing
@testable import CrucibleCore

/// A Play button on a show or season plays the episode the page's own Play button offers instead of opening the page.
struct StartEpisodeTests {
    private let server = DetailStubServer()

    @Test func aShowResumesTheEpisodeInProgress() async throws {
        server.reply(path: "/library/metadata/show/allLeaves", items: [
            DetailFixtures.episode(1, watched: true),
            DetailFixtures.episode(2, offsetMs: 600_000),
            DetailFixtures.episode(3),
        ])
        let show = DetailFixtures.item(["ratingKey": "show", "type": "show"])
        let found = try #require(try await StartEpisode.resolve(show, api: server.client))
        #expect(found.episode.id == "e12" && found.kind == .resume)
        #expect(StartEpisode.position(for: found) == nil)
    }

    @Test func aShowContinuesAfterTheLastWatchedEpisodeFromItsStart() async throws {
        server.reply(path: "/library/metadata/show/allLeaves", items: [
            DetailFixtures.episode(1, watched: true),
            DetailFixtures.episode(2, watched: true),
            DetailFixtures.episode(1, season: 2),
        ])
        let show = DetailFixtures.item(["ratingKey": "show", "type": "show"])
        let found = try #require(try await StartEpisode.resolve(show, api: server.client))
        #expect(found.episode.id == "e21" && found.kind == .next)
        #expect(StartEpisode.position(for: found) == 0)
    }

    @Test func aSeasonStartsItsFirstEpisodeWhenNothingIsWatched() async throws {
        server.reply(path: "/library/metadata/s2/children", items: [DetailFixtures.episode(2, season: 2), DetailFixtures.episode(1, season: 2)])
        let found = try #require(try await StartEpisode.resolve(DetailFixtures.season(2, watched: 0, total: 2), api: server.client))
        #expect(found.episode.id == "e21" && found.kind == .start)
    }

    @Test func anEmptyShowOrAFailedRequestFindsNothing() async {
        server.reply(path: "/library/metadata/show/allLeaves")
        server.reply(path: "/library/metadata/broken/allLeaves", status: 500)
        #expect(await StartEpisode.find(DetailFixtures.item(["ratingKey": "show", "type": "show"]), api: server.client) == nil)
        #expect(await StartEpisode.find(DetailFixtures.item(["ratingKey": "broken", "type": "show"]), api: server.client) == nil)
    }

    @Test func onlyShowsAndSeasonsResolveAndCollectionsCannotPlay() async throws {
        #expect(try await StartEpisode.resolve(DetailFixtures.item(["type": "movie"]), api: server.client) == nil)
        #expect(server.requestedURLs.isEmpty)
        #expect(StartEpisode.canPlay(DetailFixtures.item(["type": "show"])))
        #expect(StartEpisode.canPlay(DetailFixtures.item(["type": "episode"])))
        #expect(!StartEpisode.canPlay(DetailFixtures.item(["type": "collection"])))
    }
}
