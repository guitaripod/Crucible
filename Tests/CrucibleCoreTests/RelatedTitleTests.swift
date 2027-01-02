import Foundation
import Testing
@testable import CrucibleCore

struct RelatedTitleTests {
    private func plex(
        _ key: String,
        title: String? = nil,
        year: Int? = nil,
        guids: [String] = []
    ) -> PlexMetadata {
        var fields: [String: Any] = ["ratingKey": key, "type": "movie", "title": title ?? "Server \(key)"]
        if let year { fields["year"] = year }
        if !guids.isEmpty { fields["Guid"] = guids.map { ["id": $0] } }
        return DetailFixtures.item(fields)
    }

    private func page(type: String = "movie") -> PlexMetadata {
        DetailFixtures.item([
            "ratingKey": "1", "type": type, "title": "Halcyon", "year": 2019,
            "Guid": [["id": "imdb://tt500"], ["id": "tmdb://5"]],
        ])
    }

    private func trakt(
        _ id: Int,
        title: String,
        year: Int? = nil,
        kind: DiscoveryKind = .movie,
        tmdb: Int? = nil,
        imdb: String? = nil,
        tvdb: Int? = nil,
        runtime: Int? = nil,
        genres: [String] = [],
        poster: String? = nil,
        thumb: String? = nil
    ) -> DiscoveryItem {
        DiscoveryItem(
            kind: kind,
            ids: TraktIDs(trakt: id, imdb: imdb, tmdb: tmdb, tvdb: tvdb),
            title: title,
            year: year,
            runtime: runtime,
            genres: genres,
            posterURL: poster.flatMap(URL.init(string:)),
            thumbURL: thumb.flatMap(URL.init(string:))
        )
    }

    private func merged(
        server: [PlexMetadata] = [],
        trakt: [DiscoveryItem],
        kind: DiscoveryKind = .movie
    ) -> [RelatedTitle] {
        DetailRelated.merged(server: server, trakt: trakt, page: page(), kind: kind)
    }

    @Test func theServerListComesBackInItsOwnOrderAndCards() {
        let first = plex("2", title: "Heat", year: 1995, guids: ["tmdb://7"])
        let second = plex("3", title: "Sorcerer", year: 1977)
        let titles = DetailRelated.merged(server: [first, second], trakt: [], page: page(), kind: .movie)
        #expect(titles.map(\.id) == ["plex.2", "plex.3"])
        #expect(titles.map(\.card) == [DetailRelatedCard(item: first), DetailRelatedCard(item: second)])
        #expect(titles.map(\.availability) == [.onServer(ratingKey: "2"), .onServer(ratingKey: "3")])
    }

    @Test func traktOnlyTitlesKeepTraktOrder() {
        let titles = merged(trakt: [
            trakt(11, title: "Copper Sky", year: 2019),
            trakt(12, title: "Nebula", year: 2024),
        ])
        #expect(titles.map(\.id) == ["trakt.movie.11", "trakt.movie.12"])
        #expect(titles.map(\.cardID) == ["related.trakt.movie.11", "related.trakt.movie.12"])
    }

    @Test func aTraktTitleFollowsEveryThirdServerTitle() {
        let server = (2...7).map { plex("\($0)") }
        let titles = merged(server: server, trakt: [
            trakt(11, title: "Copper Sky", year: 2019),
            trakt(12, title: "Nebula", year: 2024),
        ])
        #expect(titles.map(\.id) == [
            "plex.2", "plex.3", "plex.4", "trakt.movie.11", "plex.5", "plex.6", "plex.7", "trakt.movie.12",
        ])
    }

    @Test func aTraktTitleAlreadyRelatedByTMDBIsDropped() {
        let server = [plex("2", title: "Heat", year: 1995, guids: ["tmdb://7"])]
        #expect(merged(server: server, trakt: [trakt(11, title: "Heat", year: 1995, tmdb: 7)]).map(\.id) == ["plex.2"])
    }

    @Test func aTraktTitleAlreadyRelatedByIMDbIsDropped() {
        let server = [plex("2", title: "Heat", year: 1995, guids: ["imdb://tt1"])]
        let related = trakt(11, title: "Heat", year: 1995, imdb: "TT1")
        #expect(merged(server: server, trakt: [related]).map(\.id) == ["plex.2"])
    }

    @Test func aLegacyAgentGuidIsAnIdentityToo() {
        let server = [DetailFixtures.item([
            "ratingKey": "2", "type": "movie", "title": "Heat", "year": 1995,
            "guid": "com.plexapp.agents.imdb://tt1?lang=en",
        ])]
        let related = trakt(11, title: "Heat", year: 1995, imdb: "tt1")
        #expect(merged(server: server, trakt: [related]).map(\.id) == ["plex.2"])
    }

    @Test func aTraktTitleAlreadyRelatedByTVDBIsDropped() {
        let server = [plex("2", title: "The Salt Road", year: 2019, guids: ["tvdb://81"])]
        #expect(merged(server: server, trakt: [trakt(11, title: "The Salt Road", year: 2019, tvdb: 81)]).map(\.id) == ["plex.2"])
    }

    @Test func conflictingKnownIDsPreventATitleAndYearMatch() {
        let server = [plex("2", title: "Halcyon", year: 2019, guids: ["tmdb://7"])]
        let titles = merged(server: server, trakt: [trakt(11, title: "Halcyon", year: 2019, tmdb: 8)])
        #expect(titles.map(\.id) == ["plex.2", "trakt.movie.11"])
    }

    @Test func aRemakeStaysATitleOfItsOwn() {
        let server = [plex("2", title: "Halcyon", year: 2019)]
        let titles = merged(server: server, trakt: [
            trakt(11, title: "Halcyon", year: nil),
            trakt(12, title: "Halcyon", year: 1999),
        ])
        #expect(titles.map(\.id) == ["plex.2", "trakt.movie.11", "trakt.movie.12"])
    }

    @Test func caseDiacriticsWidthAndSpacingDoNotSplitATitle() {
        let server = [plex("2", title: "Amélie", year: 2001)]
        #expect(merged(server: server, trakt: [trakt(11, title: "  AMELIE ", year: 2001)]).map(\.id) == ["plex.2"])
        #expect(TitleIdentity.normalized("Ａｍｅｌｉｅ\t Poulain") == "amelie poulain")
    }

    @Test func thePageItselfIsDroppedFromTrakt() {
        let titles = merged(trakt: [trakt(11, title: "Halcyon", year: 2019, tmdb: 5)])
        #expect(titles.isEmpty)
    }

    @Test func aDuplicateTraktTitleAppearsOnce() {
        let sameID = [trakt(11, title: "Copper Sky", year: 2019), trakt(11, title: "Nebula", year: 2024)]
        let sameTMDB = [trakt(11, title: "Copper Sky", year: 2019, tmdb: 40), trakt(12, title: "Nebula", year: 2024, tmdb: 40)]
        let sameTitle = [trakt(11, title: "Copper Sky", year: 2019), trakt(12, title: "copper   SKY", year: 2019)]
        for items in [sameID, sameTMDB, sameTitle] {
            #expect(merged(trakt: items).count == 1)
        }
    }

    @Test func theRailKeepsEighteenServerTitlesAndEightTraktTitles() {
        let server = (2...21).map { plex("\($0)") }
        let related = (100..<112).map { trakt($0, title: "Trakt \($0)", year: 2000 + $0) }
        let titles = merged(server: server, trakt: related)
        #expect(titles.count == 26)
        #expect(titles.filter { $0.server != nil }.count == 18)
        #expect(titles.filter { $0.trakt != nil }.count == 8)
    }

    @Test func aTraktTitleOfAnotherKindIsDropped() {
        let show = trakt(11, title: "Glass Orchard", year: 2023, kind: .show)
        #expect(merged(trakt: [show]).isEmpty)
    }

    @Test func aPageThatIsNotAMovieOrShowKeepsItsServerTitles() {
        let server = [plex("2")]
        let titles = DetailRelated.merged(
            server: server,
            trakt: [trakt(11, title: "Copper Sky", year: 2019)],
            page: page(type: "episode"),
            kind: .movie
        )
        #expect(titles.map(\.id) == ["plex.2"])
    }

    @Test func idsNameTheSourceAndCardIDsStayStable() {
        let titles = merged(server: [plex("2")], trakt: [trakt(11, title: "Copper Sky", year: 2019)])
        #expect(titles.map(\.id) == ["plex.2", "trakt.movie.11"])
        #expect(titles.map(\.cardID) == ["related.2", "related.trakt.movie.11"])
        #expect(titles.first?.server?.id == "2")
        #expect(titles.first?.trakt == nil)
        #expect(titles.last?.trakt?.ids.trakt == 11)
        #expect(titles.last?.server == nil)
        #expect(titles.map(\.kind) == [.movie, .movie])
    }

    @Test func aTraktCardCarriesItsPosterAndMetaLineWithNoProgress() throws {
        let poster = "https://walter.trakt.tv/poster.jpg"
        let item = trakt(
            11, title: "Copper Sky", year: 2019, runtime: 121, genres: ["Western"], poster: poster
        )
        let card = RelatedTitle(trakt: item).card
        let expected = try #require(URL(string: poster))
        #expect(card.id == "movie.11")
        #expect(card.posterPath == nil)
        #expect(card.posterURL == expected)
        #expect(card.title == "Copper Sky")
        #expect(card.subtitle == "2019 · 2 h 1 m · Western")
        #expect(card.progress == nil)
        #expect(!card.isUnwatched)
        #expect(!card.isShow)
    }

    @Test func aTraktCardFallsBackToTheStillWhenThereIsNoPoster() throws {
        let thumb = "https://walter.trakt.tv/still.jpg"
        let card = RelatedTitle(trakt: trakt(11, title: "Nebula", thumb: thumb)).card
        let expected = try #require(URL(string: thumb))
        #expect(card.posterURL == expected)
    }

    @Test func availabilityStartsOnTheServerForPlexAndUnknownForTrakt() {
        let titles = merged(server: [plex("2")], trakt: [trakt(11, title: "Copper Sky", year: 2019)])
        #expect(titles.map(\.availability) == [.onServer(ratingKey: "2"), .unknown])
    }
}
