import Foundation
import Testing
@testable import CrucibleCore

struct DiscoveryDetailModelTests {
    private func item(kind: DiscoveryKind = .movie) -> DiscoveryItem {
        DiscoveryItem(
            kind: kind,
            ids: TraktIDs(trakt: 42, slug: "glass-orchard"),
            title: "Glass Orchard",
            year: 2023,
            overview: "An orchard grows glass.",
            runtime: 121,
            certification: "PG-13",
            country: "us",
            language: "en",
            status: "returning series",
            network: "Lumen",
            genres: ["drama"],
            firstAired: DiscoveryDate.day("2023-03-14"),
            released: DiscoveryDate.day("2023-03-14")
        )
    }

    private func state(
        _ status: SeerrMediaStatus,
        ratingKey: String? = nil,
        request: SeerrRequestStatus? = nil
    ) -> SeerrTitleState {
        let requests = request.map { [SeerrRequest(id: 1, status: $0.rawValue)] }
        let info = SeerrMediaInfo(status: status.rawValue, requests: requests, ratingKey: ratingKey)
        let details = SeerrTitleDetails(id: 1, title: "Glass Orchard", mediaInfo: info)
        return SeerrTitleState(details: details, kind: .movie, viewerID: 7)
    }

    @Test func theHeroCarriesTheYearRuntimeTraktScoreAndCertification() {
        let scores = [TraktScore(source: .trakt, value: 7.8, votes: 4200, link: nil)]
        let model = DiscoveryDetailModel(detail: DiscoveryDetail(item: item(), scores: scores))
        #expect(model.heroInfo.eyebrow == "MOVIE")
        #expect(model.heroInfo.title == "Glass Orchard")
        #expect(model.heroInfo.meta.leading == ["2023", "2 h 1 m"])
        #expect(model.heroInfo.meta.ratings.map(\.scoreSource) == [.trakt])
        #expect(model.heroInfo.badges == ["PG-13"])
        #expect(model.heroInfo.accessibilityText.contains("Glass Orchard"))
        #expect(model.heroInfo.accessibilityText.contains("movie"))
        #expect(model.heroInfo.accessibilityText.contains("2023"))
    }

    @Test func aShowNamesItsKindInTheEyebrowAndTheSpokenSummary() {
        let model = DiscoveryDetailModel(detail: DiscoveryDetail(item: item(kind: .show)))
        #expect(model.heroInfo.eyebrow == "SHOW")
        #expect(model.heroInfo.accessibilityText.contains("show"))
    }

    @Test func theFactsMirrorTheDiscoveryPage() {
        let show = DiscoveryItem(
            kind: .show,
            ids: TraktIDs(trakt: 7),
            title: "Glass Orchard",
            year: 2023,
            runtime: 50,
            certification: "TV-14",
            country: "us",
            language: "en",
            status: "returning series",
            network: "Lumen",
            firstAired: DiscoveryDate.day("2023-03-14"),
            airsDay: "Tuesday",
            airsTime: "20:00"
        )
        let detail = DiscoveryDetail(item: show, studios: [DiscoveryStudio(name: "Northlight")])
        let facts = DiscoveryDetailModel(detail: detail).facts
        #expect(facts.map(\.key) == [
            DiscoveryCopy.runtime, DiscoveryCopy.certification, DiscoveryCopy.country, DiscoveryCopy.language,
            DiscoveryCopy.network, DiscoveryCopy.firstAired, DiscoveryCopy.airs, DiscoveryCopy.status, DiscoveryCopy.studios,
        ])
        let byKey = Dictionary(facts.map { ($0.key, $0.value) }, uniquingKeysWith: { first, _ in first })
        #expect(byKey[DiscoveryCopy.certification] == "TV-14")
        #expect(byKey[DiscoveryCopy.country]?.isEmpty == false)
        #expect(byKey[DiscoveryCopy.language]?.isEmpty == false)
        #expect(byKey[DiscoveryCopy.network] == "Lumen")
        #expect(byKey[DiscoveryCopy.airs] == "Tuesday 20:00")
        #expect(byKey[DiscoveryCopy.status] == "Returning series")
        #expect(byKey[DiscoveryCopy.studios] == "Northlight")
    }

    @Test func aMovieNamesItsReleaseAndLeavesTheAirsOut() {
        let facts = DiscoveryDetailModel(detail: DiscoveryDetail(item: item())).facts
        #expect(facts.map(\.key).contains(DiscoveryCopy.released))
        #expect(!facts.map(\.key).contains(DiscoveryCopy.airs))
    }

    @Test func aTitleWithNothingToSayHasNoFacts() {
        let bare = DiscoveryItem(kind: .movie, ids: TraktIDs(trakt: 1), title: "Nebula")
        #expect(DiscoveryDetailModel(detail: DiscoveryDetail(item: bare)).facts.isEmpty)
    }

    @Test func aTranslationShowsOnlyTheFieldsThatDiffer() {
        let identical = DiscoveryTranslation(language: "fi", title: "Glass Orchard", overview: "An orchard grows glass.")
        #expect(DiscoveryDetailModel(detail: DiscoveryDetail(item: item(), translation: identical)).translation == nil)

        let overview = DiscoveryTranslation(language: "fi", title: "Glass Orchard", overview: "A different orchard.")
        let model = DiscoveryDetailModel(detail: DiscoveryDetail(item: item(), translation: overview))
        #expect(model.translation?.title == nil)
        #expect(model.translation?.overview == "A different orchard.")
        #expect(model.translation?.language == "fi")
    }

    @Test func aTitleDiffersEnoughToShowItsTranslation() {
        let translation = DiscoveryTranslation(language: "fi", title: "Lasipuutarha", overview: "An orchard grows glass.")
        let model = DiscoveryDetailModel(detail: DiscoveryDetail(item: item(), translation: translation))
        #expect(model.translation?.title == "Lasipuutarha")
        #expect(model.translation?.overview == nil)
    }

    @Test func theTrailerKindWinsOverTheFirstVideo() {
        let teaser = DiscoveryVideo(id: "1", title: "Teaser", url: URL(string: "https://youtu.be/teaser")!, kind: "teaser")
        let trailer = DiscoveryVideo(id: "2", title: "Trailer", url: URL(string: "https://youtu.be/trailer")!, kind: "trailer")
        let chosen = DiscoveryDetailModel(detail: DiscoveryDetail(item: item(), videos: [teaser, trailer]))
        #expect(chosen.trailerURL?.absoluteString == "https://youtu.be/trailer")

        let fallback = DiscoveryDetailModel(detail: DiscoveryDetail(item: item(), videos: [teaser]))
        #expect(fallback.trailerURL?.absoluteString == "https://youtu.be/teaser")

        #expect(DiscoveryDetailModel(detail: DiscoveryDetail(item: item())).trailerURL == nil)
    }

    @Test func aBookThatFoundTheTitleKeepsItOverSeerrsNotRequested() {
        #expect(DiscoveryAvailability.merging(.onServer(ratingKey: "42"), seerr: state(.unknown)) == .onServer(ratingKey: "42"))
        #expect(DiscoveryAvailability.merging(.onServer(ratingKey: "42"), seerr: nil) == .onServer(ratingKey: "42"))
    }

    @Test func seerrAvailabilityWithARatingKeyBecomesOnServer() {
        #expect(DiscoveryAvailability.merging(.notAvailable, seerr: state(.available, ratingKey: "55")) == .onServer(ratingKey: "55"))
        #expect(
            DiscoveryAvailability.merging(.unknown, seerr: state(.partiallyAvailable, ratingKey: "56")) == .onServer(ratingKey: "56")
        )
    }

    @Test func seerrArrivingWithoutARatingKeyKeepsTheBooksKey() {
        #expect(DiscoveryAvailability.merging(.onServer(ratingKey: "42"), seerr: state(.available)) == .onServer(ratingKey: "42"))
        #expect(
            DiscoveryAvailability.merging(.onServer(ratingKey: "42"), seerr: state(.partiallyAvailable)) == .onServer(ratingKey: "42")
        )
    }

    @Test func aSeerrKeySupersedesTheBooks() {
        #expect(DiscoveryAvailability.merging(.onServer(ratingKey: "42"), seerr: state(.available, ratingKey: "55")) == .onServer(ratingKey: "55"))
    }

    @Test func seerrStatesNameWhatItsSays() {
        #expect(DiscoveryAvailability.merging(.notAvailable, seerr: state(.pending)) == .inSeerr(.pending))
        #expect(DiscoveryAvailability.merging(.unknown, seerr: state(.unknown, request: .declined)) == .inSeerr(.declined))
        #expect(DiscoveryAvailability.merging(.inSeerr(.approved), seerr: nil) == .inSeerr(.approved))
    }

    @Test func theCommunitySubjectNeedsATraktIdAndFollowsTheKind() {
        #expect(item(kind: .movie).communitySubject == .movie(id: 42, slug: "glass-orchard"))
        #expect(item(kind: .show).communitySubject == .show(id: 42, slug: "glass-orchard"))
        let untracked = DiscoveryItem(kind: .movie, ids: TraktIDs(tmdb: 900), title: "Nebula")
        #expect(untracked.communitySubject == nil)
    }

    @Test func aPersonsLineSaysWhenAndWhereTheyWereBorn() {
        let born = DiscoveryDate.day("1982-04-03")
        #expect(DiscoveryPerson(id: 1, name: "Bram Mbeki", birthday: born, birthplace: "Johannesburg").bornLine == "Born April 3, 1982 · Johannesburg")
        #expect(DiscoveryPerson(id: 1, name: "Bram Mbeki", birthday: born).bornLine == "Born April 3, 1982")
        #expect(DiscoveryPerson(id: 1, name: "Bram Mbeki", birthplace: "Johannesburg").bornLine == "Born In Johannesburg")
        #expect(DiscoveryPerson(id: 1, name: "Bram Mbeki").bornLine == nil)
    }

    @Test func aDayAloneIsThatDayInTheReadersOwnZone() {
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day, .hour], from: DiscoveryDate.day("2023-03-14") ?? .distantPast)
        #expect(parts.year == 2023 && parts.month == 3 && parts.day == 14 && parts.hour == 0)
        #expect(DiscoveryDate.day("2023-03-14T01:00:00.000Z") == TraktDate.parse("2023-03-14T01:00:00.000Z"))
        #expect(DiscoveryDate.day("soon") == nil)
    }
}
