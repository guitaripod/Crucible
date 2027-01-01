import Foundation
import Testing
@testable import CrucibleCore

private func json(_ object: Any) -> Data {
    try! JSONSerialization.data(withJSONObject: object)
}

struct PlexPersonDecoderTests {
    private let profileAnswer: [String: Any] = ["MediaContainer": ["size": 1, "Metadata": [[
        "type": "person", "title": "Harrison Ford", "slug": "harrison-ford",
        "summary": "An American actor.\n\nDescription above from the Wikipedia article Harrison Ford, licensed under CC-BY-SA, full list of contributors on Wikipedia.",
        "thumb": "https://metadata-static.plex.tv/9/people/thumb.jpg",
        "bornAt": "1942-07-13", "birthPlace": "Chicago, Illinois, USA", "knownFor": "Acting",
        "Image": [
            ["type": "avatar", "url": "https://metadata-static.plex.tv/avatar.jpg", "alt": "Harrison Ford"],
            ["type": "coverPoster", "url": "https://metadata-static.plex.tv/cover.jpg"],
            ["type": "avatar", "url": "https://metadata-static.plex.tv/second-avatar.jpg"],
        ],
        "CreditType": [["type": "actor", "count": 239, "title": "Actor"], ["type": "producer", "count": "3", "title": "Producer"], ["type": "writer", "count": 0]],
        "External": [
            ["type": "instagram", "url": "https://www.instagram.com/harrisonford"],
            ["id": "twitter", "value": "@harrisonford"],
            ["type": "instagram", "url": "https://www.instagram.com/duplicate"],
            ["type": "facebook", "url": "http://facebook.com/insecure"],
            ["type": "myspace", "url": "https://myspace.com/x"],
        ],
    ]]]]

    @Test func theProfileKeepsItsFactsPortraitsLinksAndDepartments() throws {
        let profile = try #require(PlexPersonDecoder.profile(from: json(profileAnswer), tagKey: "5d77"))
        #expect(profile.tagKey == "5d77")
        #expect(profile.name == "Harrison Ford")
        #expect(profile.bornAt == "1942-07-13")
        #expect(profile.diedAt == nil)
        #expect(profile.birthplace == "Chicago, Illinois, USA")
        #expect(profile.knownFor == "Acting")
        #expect(profile.avatar == "https://metadata-static.plex.tv/avatar.jpg")
        #expect(profile.coverPoster == "https://metadata-static.plex.tv/cover.jpg")
        #expect(profile.portrait == profile.avatar)
        #expect(profile.portraits.count == 3)
        #expect(profile.creditTypes == [PlexCreditType(type: "actor", title: "Actor", count: 239), PlexCreditType(type: "producer", title: "Producer", count: 3)])
        #expect(profile.links.map(\.kind) == [.instagram, .x])
        #expect(profile.links.map(\.url.absoluteString) == ["https://www.instagram.com/harrisonford", "https://x.com/harrisonford"])
    }

    @Test func anUnknownPersonIsAnEmptyContainerNotAFailure() {
        #expect(PlexPersonDecoder.profile(from: json(["MediaContainer": ["size": 0, "totalSize": 0]]), tagKey: "x") == nil)
        #expect(PlexPersonDecoder.profile(from: Data("not json".utf8), tagKey: "x") == nil)
        #expect(PlexPersonDecoder.creditGroups(from: json(["MediaContainer": ["size": 0]])).isEmpty)
    }

    @Test func creditsGroupByDepartmentOnceEachAndAcceptEitherMetadataShape() {
        let answer: [String: Any] = ["MediaContainer": ["CreditGroup": [
            ["title": "Actor", "type": "actor", "Credit": [
                ["order": 1, "role": "Han Solo", "Metadata": ["title": "Star Wars", "year": 1977, "type": "movie", "ratingKey": "5d7768295af944001f1f7477",
                                                              "thumb": "https://image.tmdb.org/p.jpg", "art": "https://image.tmdb.org/a.jpg",
                                                              "originallyAvailableAt": "1977-05-25"]],
                ["role": "Han Solo", "Metadata": [["title": "Star Wars", "year": 1977, "type": "movie", "ratingKey": "5d7768295af944001f1f7477"]]],
                ["role": "Himself", "Metadata": ["title": "A Clip", "type": "clip", "ratingKey": "c1"]],
                ["role": "Jack Ryan", "Metadata": ["title": "Shrinking", "type": "show", "guid": "plex://show/abc"]],
            ]],
            ["title": "Producer", "type": "producer", "Credit": [["Metadata": ["title": "Unknown", "type": "movie"]]]],
        ]]]
        let groups = PlexPersonDecoder.creditGroups(from: json(answer))
        #expect(groups.count == 1)
        let credits = groups[0].credits
        #expect(credits.map(\.title) == ["Star Wars", "Shrinking"])
        #expect(credits[0].guid == "plex://movie/5d7768295af944001f1f7477")
        #expect(credits[0].role == "Han Solo")
        #expect(credits[0].released == "1977-05-25")
        #expect(credits[1].key == "abc")
        #expect(credits[1].isShow)
        #expect(credits[1].asMetadata.guid == "plex://show/abc")
    }

    @Test func knownForReadsThePlainMetadataList() {
        let answer: [String: Any] = ["MediaContainer": ["totalSize": 2, "Metadata": [
            ["title": "Blade Runner", "type": "movie", "ratingKey": "br", "originallyAvailableAt": "1982-06-25"],
            ["title": "Blade Runner", "type": "movie", "ratingKey": "br"],
        ]]]
        let titles = PlexPersonDecoder.knownFor(from: json(answer))
        #expect(titles.map(\.key) == ["br"])
        #expect(titles[0].year == 1982)
    }

    @Test func personEndpointsLiveOnDiscoverWithAnEscapedKey() throws {
        let profile = try PlexEndpoint.catalogPerson(key: "5d77").urlRequest(baseURL: URL(string: "http://h:32400")!, token: "t")
        #expect(profile.url?.absoluteString == "https://discover.provider.plex.tv/library/people/5d77")
        let credits = try PlexEndpoint.catalogPersonCredits(key: "../x").urlRequest(baseURL: URL(string: "http://h:32400")!, token: "t")
        #expect(credits.url?.path.hasSuffix("/library/people/..%2Fx/credits") == true || credits.url?.absoluteString.contains("%2E%2E%2Fx") == true)
        let known = try PlexEndpoint.catalogPersonKnownFor(key: "5d77").urlRequest(baseURL: URL(string: "http://h:32400")!, token: "t")
        #expect(known.url?.query == "includeMeta=1")
        #expect(known.value(forHTTPHeaderField: "X-Plex-Container-Size") == "20")
        #expect(known.value(forHTTPHeaderField: "Accept") == "application/json")
    }

    @Test func castAndCrewKeepTheirPlexIdsAndFilters() throws {
        let item = DetailFixtures.item([
            "Director": [["id": 12, "tag": "Ann", "tagKey": "aa", "thumb": "/a.jpg", "filter": "director=12"]],
            "Writer": [["tag": "Ann", "id": 40, "filter": "writer=40"], ["tag": "Bob", "id": "41"]],
            "Role": [["id": "465", "tag": "Harrison Ford", "tagKey": "5d77", "role": "Han Solo", "filter": "actor=465"], ["tag": "No Id", "tagKey": ""]],
        ])
        let model = MovieDetailModel(item: item)
        #expect(model.crew.map(\.tag) == ["Ann", "Bob"])
        #expect(model.crew[0].id == 12)
        #expect(model.crew[0].tagKey == "aa")
        #expect(model.crew[0].filter == "director=12")
        #expect(model.crew[1].id == 41)
        #expect(item.cast[0].id == 465)
        #expect(item.cast[0].tagKey == "5d77")
        #expect(item.cast[1].tagKey == nil)
        #expect(PersonFilmography.filter(for: model.crew[0])! == ("director", "12"))
        #expect(PersonFilmography.filter(for: item.cast[0])! == ("actor", "465"))
        #expect(PersonFilmography.filter(for: PlexRole(id: 3, tag: "x", role: nil, thumb: nil, filter: "genre=1"))! == ("actor", "3"))
    }
}

@MainActor
struct PersonProfileStoreTests {
    private final class Calls: @unchecked Sendable {
        private let lock = NSLock()
        private var paths: [String] = []
        var failing = false
        func add(_ path: String) { lock.withLock { paths.append(path) } }
        var all: [String] { lock.withLock { paths } }
    }

    private final class Clock {
        var now = Date(timeIntervalSince1970: 2_000_000)
    }

    private struct Failure: Error {}

    private func store(_ calls: Calls, clock: Clock, token: String? = "tok", directory: URL? = nil) -> PersonProfileStore {
        PersonProfileStore(
            fetch: { endpoint, _ in
                let path = try endpoint.urlRequest(baseURL: URL(string: "http://h")!, token: nil).url!.path
                calls.add(path)
                try await Task.sleep(nanoseconds: 20_000_000)
                if calls.failing { throw Failure() }
                if path.hasSuffix("/credits") {
                    return json(["MediaContainer": ["CreditGroup": [["type": "actor", "title": "Actor", "Credit": [["role": "R", "Metadata": ["title": "T", "type": "movie", "ratingKey": "k"]]]]]]])
                }
                if path.hasSuffix("/nobody") { return json(["MediaContainer": ["size": 0]]) }
                return json(["MediaContainer": ["Metadata": [["title": "Maren Vale", "bornAt": "1980-01-02"]]]])
            },
            token: { token },
            now: { clock.now },
            directory: directory
        )
    }

    @Test func onePersonIsAskedOnceHoweverManyPagesWaitAndIsKeptForAWeek() async throws {
        let calls = Calls()
        let clock = Clock()
        let store = store(calls, clock: clock)
        async let first = store.profile("p1")
        async let second = store.profile("p1")
        let (a, b) = try await (first, second)
        #expect(a?.name == "Maren Vale")
        #expect(b?.name == "Maren Vale")
        #expect(calls.all == ["/library/people/p1"])
        clock.now = clock.now.addingTimeInterval(PersonProfileStore.profileLifetime - 60)
        _ = try await store.profile("p1")
        #expect(calls.all.count == 1)
        clock.now = clock.now.addingTimeInterval(120)
        _ = try await store.profile("p1")
        #expect(calls.all.count == 2)
    }

    @Test func anEmptyAnswerIsKeptButAFailureIsNot() async throws {
        let calls = Calls()
        let store = store(calls, clock: Clock())
        #expect(try await store.profile("nobody") == nil)
        #expect(store.cachedProfile("nobody") != nil)
        #expect(try await store.profile("nobody") == nil)
        #expect(calls.all.count == 1)
        calls.failing = true
        await #expect(throws: Failure.self) { try await store.credits("p2") }
        calls.failing = false
        #expect(try await store.credits("p2").first?.credits.first?.title == "T")
        #expect(calls.all.filter { $0.hasSuffix("p2/credits") }.count == 2)
    }

    /// A Jellyfin server's own people are asked of that server, which takes no Plex account, and plex.tv never hears of them.
    @Test func aServersOwnPersonIsAskedOfTheServerAlone() async throws {
        let person = "2~708f997a05026d978a7c590dabc0d19a"
        let store = PersonProfileStore(
            fetch: { _, _ in Issue.record("asked Plex"); return Data() },
            ask: { Data(#"{"MediaContainer":{"Metadata":[{"title":"\#($0)","summary":"Born by the sea."}]}}"#.utf8) },
            token: { nil }, directory: nil
        )
        #expect(store.canAsk(person))
        let profile = try await store.profile(person)
        #expect(profile?.name == person && profile?.biography == "Born by the sea.")
        #expect(try await store.credits(person).isEmpty)
        #expect(PersonPage(seed: PersonSeed(role: PlexRole(id: 1, tag: "Ana Dahl", role: nil, thumb: nil)), profile: profile).sourceLine == nil)
    }

    @Test func noAccountAsksNothing() async {
        let calls = Calls()
        let store = store(calls, clock: Clock(), token: nil)
        #expect(!store.canAsk("5d776825880197001ec90d4e"))
        await #expect(throws: PersonProfileError.self) { try await store.profile("p1") }
        #expect(calls.all.isEmpty)
    }

    @Test func diskKeepsAPersonAcrossLaunchesUntilForgotten() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("people-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: directory) }
        let calls = Calls()
        let clock = Clock()
        _ = try await store(calls, clock: clock, directory: directory).profile("p1")
        let relaunched = store(calls, clock: clock, directory: directory)
        #expect(try await relaunched.profile("p1")?.name == "Maren Vale")
        #expect(calls.all.count == 1)
        relaunched.forgetAll()
        _ = try await relaunched.profile("p1")
        #expect(calls.all.count == 2)
        relaunched.invalidate("p1")
        _ = try await relaunched.profile("p1")
        #expect(calls.all.count == 3)
    }
}

struct PersonPageTests {
    private let now = PersonDates.date("2026-12-11")!

    private func credit(_ key: String, _ title: String, year: Int, role: String? = nil, kind: String = "movie", released: String? = nil) -> PlexPersonCredit {
        PlexPersonCredit(key: key, kind: kind, title: title, year: year, role: role, thumb: "https://img/\(key).jpg", art: "https://img/\(key)-art.jpg", released: released)
    }

    private func seed(castmates: [PlexRole] = []) -> PersonSeed {
        PersonSeed(role: PlexRole(id: 465, tag: "Harrison Ford", role: "Han Solo", thumb: "/people/hf.jpg", tagKey: "5d77", filter: "actor=465"),
                   castmates: castmates, fromTitle: "Star Wars")
    }

    @Test func theHeroLeadsWithDepartmentCreditsAndAge() {
        let profile = PlexPersonProfile(tagKey: "5d77", name: "Harrison Ford", bornAt: "1942-07-13", knownFor: "Acting", avatar: "https://a.jpg",
                                        coverPoster: "https://c.jpg", creditTypes: [PlexCreditType(type: "actor", title: "Actor", count: 239)])
        let groups = [PlexPersonCreditGroup(type: "actor", title: "Actor", credits: [credit("a", "Star Wars", year: 1977), credit("b", "Witness", year: 1985)])]
        let page = PersonPage(seed: seed(), profile: profile, groups: groups, now: now)
        #expect(page.department == "Actor")
        #expect(page.eyebrow == "Actor · 2 credits")
        #expect(page.lifeLine?.hasPrefix("Born ") == true)
        #expect(page.lifeLine?.hasSuffix("(age 84)") == true)
        #expect(page.portraitPath == "https://a.jpg")
        #expect(page.coverPath == "https://c.jpg")
        #expect(page.accessibilityLabel.hasPrefix("Harrison Ford, Actor, Born"))
        #expect(page.facts.map(\.label) == ["Born", "Known for", "Credits"])
        #expect(page.facts.last?.value == "Acting 2", "the credits fact counts the shelves the page shows")
        #expect(PersonPage(seed: seed(), profile: profile, now: now).facts.last?.value == "Acting 239", "Plex's tally until the credits arrive")
    }

    @Test func departmentsLeadWithTheirOwnAndShelvesLeadWithRolesThatHavePosters() {
        let profile = PlexPersonProfile(tagKey: "5d77", name: "John Krasinski", knownFor: "Acting")
        var artless = credit("n", "Unannounced", year: 2027)
        artless.thumb = nil
        let groups = [
            PlexPersonCreditGroup(type: "self", title: "Self", credits: [credit("s1", "Talk Show", year: 2024, role: "Self"), credit("s2", "Awards", year: 2025, role: "Self"), credit("s3", "News", year: 2023, role: "Self")]),
            PlexPersonCreditGroup(type: "misc", title: "Additional Credits", credits: [credit("m", "Story", year: 2024)]),
            PlexPersonCreditGroup(type: "director", title: "Director", credits: [credit("d", "A Quiet Place", year: 2018)]),
            PlexPersonCreditGroup(type: "actor", title: "Actor", credits: [
                artless, credit("h", "Late Night", year: 2026, role: "Himself - Guest"), credit("o", "The Office", year: 2005, role: "Jim Halpert"),
                credit("q", "A Quiet Place", year: 2018, role: "Lee Abbott"),
            ]),
        ]
        let page = PersonPage(seed: seed(), profile: profile, groups: groups, now: now)
        #expect(page.filmography.map(\.type) == ["actor", "director", "self", "misc"])
        #expect(page.filmography.first?.cards.map(\.id) == groups[3].credits.map(\.guid).reorder([3, 2, 1, 0]))
        #expect(page.facts.last?.value == "Acting 4 · Appearances 3 · Directing 1 · Additional Credits 1")
    }

    @Test func aLifeThatEndedShowsItsYearsAndTheAgeAtDeath() {
        let profile = PlexPersonProfile(tagKey: "x", name: "Old Star", bornAt: "1920-03-01", diedAt: "2000-02-28")
        let page = PersonPage(seed: seed(), profile: profile, now: now)
        #expect(page.lifeLine?.hasSuffix(", aged 79") == true)
        #expect(page.facts.map(\.label) == ["Born", "Died"])
        #expect(page.facts[1].value.hasSuffix("(age 79)"))
    }

    @Test func beforePlexAnswersThePageIsTheBubble() {
        let page = PersonPage(seed: seed(), isLoadingProfile: true, isLoadingCredits: true, now: now)
        #expect(page.name == "Harrison Ford")
        #expect(page.portraitPath == "/people/hf.jpg")
        #expect(page.portraits == ["/people/hf.jpg"])
        #expect(page.lifeLine == "as Han Solo")
        #expect(page.eyebrow == nil)
        #expect(!page.isEmpty)
        #expect(page.sourceLine == nil)
    }

    @Test func theEarliestTitleOnTheServerShowsThePersonStartingOut() {
        let library = [
            DetailFixtures.item(["ratingKey": "1", "title": "Late", "year": 2012, "originallyAvailableAt": "2012-03-01", "thumb": "/late/thumb", "art": "/late/art"]),
            DetailFixtures.item(["ratingKey": "2", "title": "Undated", "thumb": "/undated/thumb"]),
            DetailFixtures.item(["ratingKey": "3", "title": "Blank", "year": 1990]),
            DetailFixtures.item(["ratingKey": "4", "title": "Year Only", "year": 2008, "thumb": "/year/thumb"]),
            DetailFixtures.item(["ratingKey": "5", "title": "First", "year": 2008, "originallyAvailableAt": "2008-06-14", "thumb": "/first/thumb", "art": "/first/art"]),
        ]
        let faceless = PersonSeed(role: PlexRole(id: 9, tag: "Maren Vale", role: nil, thumb: nil))
        let page = PersonPage(seed: faceless, library: library, now: now)
        #expect(page.debutTitle?.ratingKey == "5")
        #expect(page.portraitPath == "/first/thumb")
        #expect(page.portraits == ["/first/thumb", "/first/art"])

        let known = PersonPage(seed: seed(), library: library, now: now)
        #expect(known.portraitPath == "/people/hf.jpg")
        #expect(known.portraits == ["/people/hf.jpg", "/first/thumb", "/first/art"])

        #expect(PersonPage(seed: faceless, library: [library[2]], now: now).portraits.isEmpty)
    }

    @Test func creditsMatchTheServerByGuidOrByNameAndYear() {
        let library = [
            DetailFixtures.item(["ratingKey": "101", "title": "Star Wars", "type": "movie", "year": 1977, "guid": "plex://movie/a", "viewOffset": 600, "duration": 1200, "thumb": "/library/metadata/101/thumb"]),
            DetailFixtures.item(["ratingKey": "102", "title": "witness", "type": "movie", "year": 1985, "guid": "local://9"]),
            DetailFixtures.item(["ratingKey": "103", "title": "Witness", "type": "show", "year": 1985, "guid": "com.plexapp.agents.none://x"]),
        ]
        let groups = [PlexPersonCreditGroup(type: "actor", title: "Actor", credits: [
            credit("a", "Star Wars", year: 1977, role: "Han Solo", released: "1977-05-25"),
            credit("b", "Witness", year: 1985, released: "1985-02-08"),
            credit("c", "Indiana Jones", year: 1981),
        ])]
        let page = PersonPage(seed: seed(), groups: groups, library: library, now: now)
        let cards = page.filmography[0].cards
        #expect(page.filmography[0].title == "Acting")
        #expect(cards.map(\.title) == ["witness", "Indiana Jones", "Star Wars"])
        #expect(cards.map(\.isOnServer) == [true, false, true])
        #expect(cards[2].local?.ratingKey == "101")
        #expect(cards[2].progress == 0.5)
        #expect(cards[2].caption == "1977 · Han Solo")
        #expect(cards[2].posterPath == "/library/metadata/101/thumb")
        #expect(cards[1].posterPath == "https://img/c.jpg")
        #expect(cards[1].target.guid == "plex://movie/c")
        #expect(cards[2].spokenText == "Star Wars, 1977, as Han Solo, On Your Server")
        #expect(page.facts.last?.value == "3 titles")
    }

    @Test func knownForFollowsPlexThenFallsBackToTheMainDepartmentWithRoles() {
        let acting = PlexPersonCreditGroup(type: "actor", title: "Actor", credits: (1...14).map { credit("k\($0)", "Film \($0)", year: 1990 + $0, role: "Part \($0)") })
        let producing = PlexPersonCreditGroup(type: "producer", title: "Producer", credits: [credit("p", "Produced", year: 2000)])
        var page = PersonPage(seed: seed(), groups: [producing, acting], now: now)
        #expect(page.knownFor.count == PersonPage.knownForLimit)
        #expect(page.knownFor.first?.title == "Film 1")
        page.knownForCredits = [credit("k5", "Film 5", year: 1995)]
        #expect(page.knownFor.map(\.title) == ["Film 5"])
        #expect(page.knownFor.first?.role == "Part 5")
    }

    @Test func theBiographyKeepsItsWikipediaCreditApart() {
        let text = "An American actor.\n\nDescription above from the Wikipedia article Harrison Ford, licensed under CC-BY-SA."
        let split = PersonBiography.split(text)
        #expect(split.body == "An American actor.")
        #expect(split.credit == "Description above from the Wikipedia article Harrison Ford, licensed under CC-BY-SA.")
        #expect(PersonBiography.split("Just a bio.").credit == nil)
        #expect(PersonBiography.split("  ").body == nil)
    }

    @Test func castmatesLeaveOutThePersonAndRepeats() {
        let mates = [
            PlexRole(id: 465, tag: "Harrison Ford", role: "Han", thumb: nil, tagKey: "5d77"),
            PlexRole(id: 1, tag: "Carrie Fisher", role: "Leia", thumb: nil, tagKey: "cf"),
            PlexRole(id: 1, tag: "Carrie Fisher", role: "Leia", thumb: nil, tagKey: "cf"),
            PlexRole(id: nil, tag: "", role: nil, thumb: nil),
            PlexRole(id: 2, tag: "Mark Hamill", role: "Luke", thumb: nil),
        ]
        #expect(seed(castmates: mates).otherCastmates.map(\.tag) == ["Carrie Fisher", "Mark Hamill"])
    }

    @Test func aPersonPlexDoesNotKnowWithNoTitlesIsEmpty() {
        let page = PersonPage(seed: seed(), now: now)
        #expect(page.isEmpty)
        #expect(!PersonPage(seed: seed(), library: [DetailFixtures.item()], now: now).isEmpty)
    }
}

@MainActor
struct PersonPageLoaderTests {
    @Test func thePageGrowsAsEachPartArrivesAndSurvivesAFailedProfile() async throws {
        let store = PersonProfileStore(
            fetch: { endpoint, _ in
                let path = try endpoint.urlRequest(baseURL: URL(string: "http://h")!, token: nil).url!.path
                if path.hasSuffix("/credits") {
                    return json(["MediaContainer": ["CreditGroup": [["type": "actor", "title": "Actor", "Credit": [["Metadata": ["title": "Halcyon", "type": "movie", "ratingKey": "1001"]]]]]]])
                }
                if path.hasSuffix("/person_known_for") { return json(["MediaContainer": ["size": 0]]) }
                throw APIError.serverUnavailable
            },
            token: { "tok" },
            directory: nil
        )
        let seed = PersonSeed(role: PlexRole(id: 7, tag: "Maren Vale", role: "Pilot", thumb: nil, tagKey: "mv"))
        let local = DetailFixtures.item(["ratingKey": "1001", "title": "Halcyon", "guid": "plex://movie/1001", "year": 2021])
        var pages: [PersonPage] = []
        for await page in PersonPageLoader.pages(seed, api: APIClient(baseURL: URL(string: "http://h")!, token: "t"), store: store,
                                                library: { _, _ in [local] }) {
            pages.append(page)
        }
        #expect(pages.first?.isLoading == true)
        let last = try #require(pages.last)
        #expect(!last.isLoading)
        #expect(last.profile == nil)
        #expect(!last.isFallback)
        #expect(last.filmography.first?.cards.first?.isOnServer == true)
        #expect(last.libraryTitles.count == 1)
    }

    @Test func withoutAnAccountThePageIsTheServersTitles() async {
        let store = PersonProfileStore(fetch: { _, _ in Issue.record("asked Plex"); return Data() }, token: { nil }, directory: nil)
        let seed = PersonSeed(role: PlexRole(id: 7, tag: "Maren Vale", role: nil, thumb: nil, tagKey: "mv"))
        var last: PersonPage?
        for await page in PersonPageLoader.pages(seed, api: APIClient(baseURL: URL(string: "http://h")!, token: "t"), store: store,
                                                library: { _, _ in [] }) {
            last = page
        }
        #expect(last?.isFallback == true)
        #expect(last?.isEmpty == true)
    }
}

private extension Array {
    /// The elements at `indices`, in that order.
    func reorder(_ indices: [Int]) -> [Element] { indices.map { self[$0] } }
}
