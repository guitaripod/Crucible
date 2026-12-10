import Foundation
import Testing
@testable import CrucibleCore

struct DiscoveryPlexItemTests {
    private func movie() -> DiscoveryItem {
        DiscoveryItem(
            kind: .movie,
            ids: TraktIDs(trakt: 42, slug: "copper-sky", imdb: "tt1234567", tmdb: 900, tvdb: 55),
            title: "Copper Sky",
            year: 2019,
            overview: "A retired marshal.",
            tagline: "A map, a mule and a very bad idea.",
            runtime: 120,
            certification: "PG-13",
            country: "us",
            language: "en",
            status: "released",
            network: "Lumen",
            genres: ["western", "science-fiction"]
        )
    }

    @Test func theSyntheticKeyAndTypeNameTheDiscoveryTitle() {
        let plex = PlexMetadata.discovery(movie())
        #expect(plex.ratingKey == "discover.movie.42")
        #expect(plex.type == "movie")
        #expect(plex.mediaType == "movie")
        #expect(plex.title == "Copper Sky")
        #expect(plex.year == 2019)
        #expect(plex.summary == "A retired marshal.")
        #expect(plex.tagline == "A map, a mule and a very bad idea.")
        #expect(plex.contentRating == "PG-13")
        #expect(plex.studio == "Lumen")
    }

    @Test func aShowKeepsItsOwnType() {
        var show = movie()
        show.kind = .show
        #expect(PlexMetadata.discovery(show).type == "show")
        #expect(PlexMetadata.discovery(show).mediaType == "show")
    }

    @Test func runtimeMinutesBecomeMilliseconds() {
        let plex = PlexMetadata.discovery(movie())
        #expect(plex.duration == 7_200_000)
        #expect(plex.durationSecs == 7200)
    }

    @Test func genresBecomeTheWordsATitleIsListedBy() {
        #expect(PlexMetadata.discovery(movie()).genres == ["Western", "Science Fiction"])
    }

    @Test func thePlexOnlyPartsStayEmpty() {
        let plex = PlexMetadata.discovery(movie())
        #expect(plex.key == nil)
        #expect(plex.guid == nil)
        #expect(plex.Media == nil)
        #expect(plex.Role == nil)
        #expect(plex.Director == nil)
        #expect(plex.Writer == nil)
        #expect(plex.Related == nil)
        #expect(plex.thumb == nil)
        #expect(plex.art == nil)
        #expect(plex.rating == nil)
        #expect(plex.audienceRating == nil)
        #expect(plex.userRating == nil)
        #expect(plex.viewCount == nil)
        #expect(plex.viewOffset == nil)
    }

    @Test func theExternalGuidStringsParseBackToTheirIDs() {
        let ids = PlexMetadata.discovery(movie()).externalIDs
        #expect(ids.tmdb == 900)
        #expect(ids.imdb == "tt1234567")
        #expect(ids.tvdb == 55)
    }

    @Test func theTitleCarriesNoWatchStateNoTracksAndNoLinks() {
        let plex = PlexMetadata.discovery(movie())
        let model = MovieDetailModel(item: plex)
        #expect(!plex.isWatched)
        #expect(!model.hasTracks)
        #expect(!model.hasLinks)
    }
}
