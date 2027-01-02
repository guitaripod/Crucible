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
        #expect(labels == ["Director", "Writers", "Runtime", "Rating"])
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
}
