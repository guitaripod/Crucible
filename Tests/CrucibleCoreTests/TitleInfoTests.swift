import Foundation
import Testing
@testable import CrucibleCore

@Suite(.serialized)
struct TitleInfoTests {
    private func item(_ fields: [String: Any]) throws -> PlexMetadata {
        try JSONDecoder().decode(PlexMetadata.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    private func episode() throws -> PlexMetadata {
        try item([
            "ratingKey": "title-info-5", "type": "episode", "title": "Undertow", "grandparentTitle": "The Salt Road", "grandparentRatingKey": "title-info-show",
            "parentRatingKey": "title-info-season", "parentIndex": 2, "index": 5, "summary": "A cargo hold.", "viewOffset": 61_000, "duration": 2_700_000,
            "audienceRating": 8.1, "audienceRatingImage": "imdb://image.rating", "rating": 9.3, "ratingImage": "rottentomatoes://image.rating.ripe",
            "Director": [["tag": "Ana Dahl"]], "Writer": [["tag": "Idris Kemp"], ["tag": "Mara Lind"]], "Role": [["tag": "Teo Brandt", "role": "Archivist"]],
        ])
    }

    @Test func aTitleOnItsOwnSaysEverythingAboutItself() throws {
        let values = Dictionary(uniqueKeysWithValues: TitleInfo.contentLines(detail: try episode(), durationSecs: 2_700).map { ($0.label, $0.value) })
        #expect(values["Show"] == "The Salt Road")
        #expect(values["Director"] == "Ana Dahl")
        #expect(values["Writers"] == "Idris Kemp, Mara Lind")
        #expect(values["Cast"] == "Teo Brandt (Archivist)")
        #expect(values["Summary"] == "A cargo hold.")
        #expect(values["Runtime"] == "45 min")
    }

    @Test func aGenreIsNeverBrokenOverTwoLines() throws {
        let film = try item(["ratingKey": "title-info-film", "type": "movie", "title": "Halcyon", "Genre": [["tag": "Thriller"], ["tag": "Sci-Fi"]]])
        let genres = TitleInfo.contentLines(detail: film, durationSecs: nil).first { $0.label == "Genres" }
        #expect(genres?.value == "Thriller, Sci\u{2011}Fi")
    }

    @Test func scoresNameTheSiteTheyComeFrom() throws {
        let rating = try #require(TitleInfo.contentLines(detail: try episode(), durationSecs: nil).first { $0.label == "Rating" })
        #expect(rating.value == "IMDb 8.1 · Rotten Tomatoes 93%")
    }

    @Test func coveredScoresAndSynopsesAreLeftOut() throws {
        let show = CoverSubject(plexKey: "title-info-show", isWatched: false)
        let rule = CoverBook.shared.rule(for: .scores)
        CoverBook.shared.set(.shield, for: show)
        CoverBook.shared.set(.always, for: .scores)
        defer {
            CoverBook.shared.set(nil, for: show)
            CoverBook.shared.set(rule, for: .scores)
        }
        let labels = TitleInfo.contentLines(detail: try episode(), durationSecs: nil).map(\.label)
        #expect(!labels.contains("Rating") && !labels.contains("Summary"))
    }

    @Test func insideThePlayerTheLinesLeaveOutWhatStandsBesideThem() throws {
        let labels = TitleInfo.contentLines(detail: try episode(), durationSecs: 2_700, for: .inThePlayer).map(\.label)
        #expect(labels == ["Director", "Writers"])
    }

    @Test func theFileSaysHowManyChaptersItHasAndWhenItsCreditsStart() throws {
        let chapters = try JSONDecoder().decode([PlexChapter].self, from: Data(#"[{"tag":"One","startTimeOffset":0,"endTimeOffset":9000},{"tag":"Two","startTimeOffset":9000,"endTimeOffset":20000}]"#.utf8))
        func stream(_ chapters: [PlexChapter], _ segments: [SkipMarker]) throws -> ResolvedStream {
            ResolvedStream(url: try #require(URL(string: "http://server/a.mkv")), isDirectPlay: true, sessionId: "s", subtitles: [], audioTracks: [], markers: [], chapters: chapters, segments: segments)
        }
        let marked = TitleInfo.partLines(try stream(chapters, [SkipMarker(kind: .intro, startSecs: 5, endSecs: 60), SkipMarker(kind: .credits, startSecs: 2_480, endSecs: 2_700)]))
        #expect(marked.map(\.label) == ["Chapters", "Credits"] && marked.map(\.value) == ["2", "41:20"])
        #expect(TitleInfo.partLines(try stream([], [])).isEmpty)
    }

    @Test func aPickedTitleStartsWhereItWasLeftInTheLanguagesPlayingNow() throws {
        let languages = TrackLanguages(audio: nil, subtitle: nil)
        let request = PlaybackRequest(picked: try episode(), trackLanguages: languages)
        #expect(request.ratingKey == "title-info-5")
        #expect(request.resumePosition == 61)
        #expect(request.showRatingKey == "title-info-show")
        #expect(request.seasonRatingKey == "title-info-season")
        #expect(request.trackLanguages != nil)
        #expect(request.serverStart != nil)
        #expect(request.titlesBefore == 0)
    }

    @Test func somethingWithNothingLeftHasNoEnd() {
        #expect(HomeFormat.endsAt(secondsLeft: 0) == nil)
        #expect(HomeFormat.endsAt(secondsLeft: -4) == nil)
        #expect(HomeFormat.endsAt(secondsLeft: .nan) == nil)
        #expect(HomeFormat.endsAt(secondsLeft: 60) != nil)
    }

    @Test func theLibrarySaysWhereTheTitleIsKeptAndHowOftenItWasWatched() throws {
        let film = try item([
            "ratingKey": "title-info-film", "type": "movie", "title": "Halcyon", "originalTitle": "Alkyoni", "librarySectionTitle": "Films", "addedAt": 1_700_000_000,
            "viewCount": 3, "lastViewedAt": 1_710_000_000, "userRating": 9, "Collection": [["tag": "Sea"]], "Media": [["id": 1], ["id": 2]],
        ])
        let values = Dictionary(uniqueKeysWithValues: TitleInfo.libraryLines(detail: film, serverName: "Attic", versionIndex: 1).map { ($0.label, $0.value) })
        #expect(values["Library"] == "Films" && values["Server"] == "Attic" && values["Collections"] == "Sea")
        #expect(values["Version"] == "2 / 2" && values["Plays"] == "3")
        #expect(values["Added"] != nil && values["Last Watched"] != nil && values["Your Rating"] != nil)
        #expect(TitleInfo.contentLines(detail: film, durationSecs: nil).first { $0.label == "Original Title" }?.value == "Alkyoni")
    }

    @Test func aTitleNeverWatchedSaysNothingAboutWatching() throws {
        let labels = TitleInfo.libraryLines(detail: try episode(), serverName: nil, versionIndex: 0).map(\.label)
        #expect(!labels.contains("Plays") && !labels.contains("Last Watched") && !labels.contains("Version") && !labels.contains("Server"))
        #expect(TitleInfo.libraryLines(detail: nil, serverName: "Attic", versionIndex: 0).isEmpty)
    }
}
