@testable import CrucibleCore
import CrucibleShelf
import Foundation
import Testing

@Suite struct OutsideAskTests {
    @Test(arguments: [
        OutsideAsk.resume, .play(named: "The Lighthouse's Edge"), .search("rain & fog?"), .search(nil), .scene("two men on a roof, 100 % rain"),
        .page(.guide), .pro,
    ])
    func everyAskSurvivesItsLink(ask: OutsideAsk) {
        #expect(OutsideAsk(url: ask.url) == ask)
    }

    @Test(arguments: ["crucible://play/1001", "crucible://item/1001?type=movie", "crucible://scene", "crucible://scene?q=%20", "crucible://page/kitchen",
                      "https://resume", "crucible://pair?x=1", "crucible://"])
    func whatIsNotAnAskIsLeftAlone(link: String) throws {
        #expect(OutsideAsk(url: try #require(URL(string: link))) == nil)
    }

    @Test func aTitleByItsNumberIsStillADeepLink() throws {
        #expect(DeepLink(url: try #require(URL(string: "crucible://play/1001"))) == .play(ratingKey: "1001"))
        #expect(DeepLink(url: OutsideAsk.play(named: "Ember Docks").url) == nil)
    }

    @MainActor @Test func theDeskKeepsTheNewestAskUntilAWindowTakesIt() {
        let desk = OutsideDesk()
        desk.open(OutsideAsk.resume.url)
        desk.open(OutsideAsk.search("fog").url)
        #expect(desk.take() == OutsideAsk.search("fog").url)
        #expect(desk.take() == nil)
        var heard = [URL]()
        desk.onOpen = { heard.append($0); return true }
        desk.open(OutsideAsk.resume.url)
        #expect(heard == [OutsideAsk.resume.url])
        #expect(desk.take() == nil)
    }
}

@Suite struct SpokenTitleTests {
    private func film(_ key: String, _ title: String, year: Int? = nil, at place: Int = 0) -> PlexMetadata {
        HomeFixtures.item(key, title: title, fields: ["year": year as Any, "viewOffset": place, "duration": 6_000_000].compactMapValues { ($0 as? Int) })
    }

    @Test(arguments: ["the lighthouses edge", "Lighthouse's Edge", "lighthouse’s edge", "LIGHTHOUSES EDGE"])
    func capitalsArticlesAndApostrophesDoNotMatter(words: String) {
        let found = [film("1", "Edge of the Lighthouse"), film("2", "The Lighthouse's Edge")]
        #expect(SpokenTitle.title(for: words, in: found)?.id == "2")
    }

    @Test func accentsAndAmpersandsAreReadAsSpoken() {
        #expect(SpokenTitle.title(for: "amelie and bruno", in: [film("1", "Amélie & Bruno")])?.id == "1")
    }

    @Test func ofFilmsWithOneNameTheOneUnderWayIsMeantThenTheNewest() {
        let old = film("1", "Dune", year: 1984), new = film("2", "Dune", year: 2021)
        #expect(SpokenTitle.title(for: "dune", in: [old, new])?.id == "2")
        #expect(SpokenTitle.title(for: "dune", in: [film("1", "Dune", year: 1984, at: 600_000), new])?.id == "1")
    }

    @Test func aBeginningIsEnoughWhenOnlyOneTitleHasIt() {
        let found = [film("1", "Ember Docks: The Long Night"), film("2", "Night at Ember Docks")]
        #expect(SpokenTitle.title(for: "ember docks", in: found)?.id == "1")
    }

    @Test func wordsThatCouldMeanSeveralPlayNothing() {
        let found = [film("1", "Glass Harbour"), film("2", "Glass Garden")]
        #expect(SpokenTitle.title(for: "glass", in: found) == nil)
        #expect(SpokenTitle.matches(for: "glass", in: found).map(\.id) == ["1", "2"])
    }

    @Test func anEpisodeIsNotATitleAndNeitherIsSilence() {
        let episode = HomeFixtures.item("9", type: "episode", title: "Pilot")
        #expect(SpokenTitle.title(for: "pilot", in: [episode]) == nil)
        #expect(SpokenTitle.title(for: " ,. ", in: [film("1", "Glass Harbour")]) == nil)
    }

    @Test func titlesWrittenWithoutSpacesAreFoundByAPart() {
        let found = [film("1", "千と千尋の神隠し"), film("2", "ハウルの動く城")]
        #expect(SpokenTitle.title(for: "千と千尋", in: found)?.id == "1")
        #expect(SpokenTitle.title(for: "動く城", in: found)?.id == "2")
    }
}

@Suite struct OutsideLibraryTests {
    private func library(_ hubs: [String: [PlexMetadata]], excluded: Set<Int> = []) -> OutsideLibrary {
        OutsideLibrary(
            fetch: { _ in PlexMediaContainer.holding(hubs) },
            hubs: { PlexMediaContainer.holding(hubs) },
            excluded: { excluded }
        )
    }

    @Test func goingOnMeansWhatIsUnderWayThenWhatIsNext() async throws {
        let film = HomeFixtures.item("1", fields: ["viewOffset": 600_000, "duration": 6_000_000]), episode = HomeFixtures.item("2", type: "episode")
        #expect(try await library(["home.continue": [film], "home.ondeck": [episode]]).goOn()?.id == "1")
        #expect(try await library(["home.ondeck": [episode]]).goOn()?.id == "2")
        #expect(try await library([:]).goOn() == nil)
    }

    @Test func aLibraryLeftOutOfHomeIsNotNamedOutside() async throws {
        let hidden = HomeFixtures.item("1", title: "Glass Harbour", fields: ["librarySectionID": 7])
        #expect(try await library(["movie": [hidden]]).title(named: "glass harbour")?.id == "1")
        #expect(try await library(["movie": [hidden]], excluded: [7]).title(named: "glass harbour") == nil)
    }
}

@Suite struct WidgetShelfTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let underWay = HomeFixtures.item("1", title: "Glass Harbour", fields: ["viewOffset": 1_800_000, "duration": 7_200_000, "year": 2021, "art": "/library/metadata/1/art/5"])

    private func episode(_ key: String, show: String) -> PlexMetadata {
        HomeFixtures.item(key, type: "episode", title: "Low Tide", fields: [
            "grandparentRatingKey": show, "grandparentTitle": "Ember Docks", "parentIndex": 2, "index": 4, "duration": 2_640_000,
        ])
    }

    @Test func whatIsUnderWayComesFirstAndAShowOnce() {
        let home = HomeBuckets(continueWatching: [underWay, episode("20", show: "2")], onDeck: [episode("21", show: "2"), episode("30", show: "3")])
        let entries = WidgetShelfBuilder.entries(home: home, now: now)
        #expect(entries.map(\.title.id) == ["1", "20", "30"])
        #expect(entries[0].title.progress == 0.25)
        #expect(entries[0].title.link.absoluteString == "crucible://play/1")
        #expect(entries[0].picturePath == "/library/metadata/1/art/5")
        #expect(entries[2].title.name == "Ember Docks")
        #expect(entries[2].title.progress == nil)
    }

    @Test func withNothingUnderWayItOffersWhatWasAddedAndOpensItsPage() {
        let season = HomeFixtures.item("5", type: "season", fields: ["parentRatingKey": "4"])
        let entries = WidgetShelfBuilder.entries(home: HomeBuckets(recent: [HomeFixtures.item("9"), season]), now: now)
        #expect(entries.map(\.title.link.absoluteString) == ["crucible://item/9?type=movie", "crucible://item/4?type=show"])
    }

    @Test func itNeverHoldsMoreThanTheLargestWidgetShows() {
        let many = (1...40).map { HomeFixtures.item("\($0)", fields: ["viewOffset": 600_000, "duration": 6_000_000]) }
        #expect(WidgetShelfBuilder.entries(home: HomeBuckets(continueWatching: many), now: now).count == WidgetShelfBuilder.maxTitles)
    }

    @Test func anEndedWeekLocksItWithoutTheApp() {
        let titles = WidgetShelfBuilder.entries(home: HomeBuckets(continueWatching: [underWay]), now: now).map(\.title)
        let week = WidgetShelf(server: "s", titles: titles, availableUntil: now)
        #expect(WidgetShelf.content(of: week, at: now.addingTimeInterval(-1)) == .titles(titles))
        #expect(WidgetShelf.content(of: week, at: now) == .locked)
        #expect(WidgetShelf.content(of: WidgetShelf(server: "s", titles: titles), at: .distantFuture) == .titles(titles))
        #expect(WidgetShelf.content(of: .locked(server: "s"), at: now) == .locked)
        #expect(WidgetShelf.content(of: WidgetShelf(server: "s", titles: []), at: now) == .nothing)
        #expect(WidgetShelf.content(of: nil, at: now) == .unopened)
    }

    @Test func theStoreKeepsOneShelfAndOnlyItsPictures() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = WidgetShelfStore(directory: folder)
        #expect(store.load() == nil)
        let titles = WidgetShelfBuilder.entries(home: HomeBuckets(continueWatching: [underWay]), now: now).map(\.title)
        let picture = try #require(titles.first?.picture)
        store.savePicture(Data([1]), named: picture)
        store.savePicture(Data([2]), named: "old.jpg")
        let shelf = WidgetShelf(server: "s", titles: titles, availableUntil: now)
        #expect(store.save(shelf))
        #expect(store.load() == shelf)
        #expect(store.picture(named: picture) != nil)
        #expect(store.picture(named: "old.jpg") == nil)
        #expect(store.picture(named: "../shelf.json") == nil)
        store.save(.locked(server: "s"))
        #expect(store.picture(named: picture) == nil)
        store.clear()
        #expect(store.load() == nil)
    }

    @MainActor @Test func homeTellsItsRowsWhenTheyComeFromTheServerOnly() async throws {
        let snapshot = HomeSnapshot(schema: HomeSnapshotStore.schemaVersion, machineIdentifier: "s", savedAt: 0, cards: HomeBuckets(continueWatching: [underWay]).snapshotCards())
        let film = underWay
        let feed = HomeFeed(environment: .init(
            fetchHubs: { .holding(["home.continue": [film]]) }, fetchRecentlyAdded: { .holding([:]) }, loadSnapshot: { snapshot }, saveSnapshot: { _ in },
            machineIdentifier: { "s" }, excludedLibraries: { [] }, now: { Date() }
        ))
        var told = [[String]]()
        feed.onRows = { told.append($0.continueWatching.map(\.id)) }
        #expect(feed.hydrateFromSnapshot())
        #expect(told.isEmpty)
        try await feed.refresh()
        #expect(told == [["1"]])
    }
}

private extension PlexMediaContainer {
    static func holding(_ hubs: [String: [PlexMetadata]]) -> PlexMediaContainer {
        let list = hubs.map { name, items in ["hubIdentifier": name, "title": name, "type": "mixed"] as [String: Any] }
        var container = try! JSONDecoder().decode(PlexMediaContainer.self, from: JSONSerialization.data(withJSONObject: ["Hub": list]))
        container.Hub = container.Hub?.map { hub in
            var hub = hub
            hub.Metadata = hub.hubIdentifier.flatMap { hubs[$0] }
            return hub
        }
        return container
    }
}
