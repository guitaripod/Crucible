import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebCustomFeedTests {
    private static let now = ISO8601DateFormatter().date(from: "2026-12-13T09:00:00Z")!

    private func video(_ id: String, channel: String = "Channel", minutes: Double? = 5, live: Bool = false, upcoming: Bool = false,
                       short: Bool = false, views: Int? = nil) -> WebEntry {
        WebEntry(id: id, url: "https://www.youtube.com/watch?v=\(id)", title: "Title \(id)", channel: channel, channelID: "UC" + channel,
                 duration: minutes.map { $0 * 60 }, viewCount: views, isLive: live, isUpcoming: upcoming, isShort: short,
                 summary: "About \(id) | with a pipe\nand a line")
    }

    private func plan(_ queries: [String] = ["calm space"], max: Double? = nil, min: Double? = nil, shorts: Bool = false, live: Bool = false) -> WebFeedPlan {
        WebFeedPlan(queries: queries, maxMinutes: max, minMinutes: min, shorts: shorts, live: live, title: "Feed")
    }

    @Test func aLengthLimitSearchesInsideItsYouTubeBand() {
        #expect(WebFeedLength.band(minMinutes: nil, maxMinutes: 4) == .underFour)
        #expect(WebFeedLength.band(minMinutes: nil, maxMinutes: 12) == .fourToTwenty)
        #expect(WebFeedLength.band(minMinutes: nil, maxMinutes: 20) == .fourToTwenty)
        #expect(WebFeedLength.band(minMinutes: 20, maxMinutes: nil) == .overTwenty)
        #expect(WebFeedLength.band(minMinutes: 10, maxMinutes: nil) == nil)
        #expect(WebFeedLength.band(minMinutes: nil, maxMinutes: 60) == nil)
        #expect(WebFeedLength.band(minMinutes: nil, maxMinutes: nil) == nil)
    }

    @Test func aBandedSearchAddressesTheResultsPageWithItsFilter() throws {
        let address = plan(max: 12).searchAddress(for: "heavy metal drumming")
        let components = try #require(URLComponents(string: address))
        #expect(components.host == "www.youtube.com")
        #expect(components.path == "/results")
        #expect(components.queryItems?.first { $0.name == "search_query" }?.value == "heavy metal drumming")
        #expect(components.queryItems?.first { $0.name == "sp" }?.value == "EgIYAw==")
    }

    @Test func anUnbandedSearchAsksForTheFirstResultsOfAPlainSearch() {
        #expect(plan().searchAddress(for: "weird internet cults") == "ytsearch40:weird internet cults")
    }

    @Test func aPlanReadsTheModelsJSONLeniently() {
        let reply = """
        <think>which filter?</think>
        ```json
        {"queries": ["  calm space visuals ", "Calm Space Visuals", "dawn ambience", "", 7, "a", "b", "c"], "max_minutes": "15",
         "min_minutes": null, "shorts": false, "live": false, "title": "Dawn | Space \\"Calm\\" Feed for the morning and evening"}
        ```
        """
        let read = WebFeedPlan.parse(reply)
        #expect(read?.queries == ["calm space visuals", "dawn ambience", "a", "b"])
        #expect(read?.maxMinutes == 15)
        #expect(read?.minMinutes == nil)
        #expect((read?.title.count ?? 0) <= 40)
        #expect(read?.title.contains("|") == false && read?.title.contains("\"") == false)
    }

    @Test func aPlanWithoutASearchOrWithANonsensicalLimitIsRefusedOrCleared() {
        #expect(WebFeedPlan.parse("I cannot help with that.") == nil)
        #expect(WebFeedPlan.parse(#"{"queries": [], "title": "x"}"#) == nil)
        let cleared = WebFeedPlan.parse(#"{"queries": ["x"], "max_minutes": -3, "min_minutes": 40}"#)
        #expect(cleared?.maxMinutes == nil)
        #expect(cleared?.minMinutes == 40)
        let contradicting = WebFeedPlan.parse(#"{"queries": ["x"], "max_minutes": 10, "min_minutes": 40}"#)
        #expect(contradicting?.minMinutes == nil)
        #expect(contradicting?.maxMinutes == 10)
    }

    @Test func thePoolKeepsOnlyVideosInsideTheLimitsAndNoBroadcastsOrShorts() {
        let results = [[
            video("short", minutes: 0.5),
            video("long", minutes: 30),
            video("ok", minutes: 9),
            video("unknown", minutes: nil),
            video("broadcast", minutes: nil, live: true),
            video("upcoming", minutes: nil, upcoming: true),
            video("mix", minutes: 700),
        ]]
        let kept = WebFeedPool.candidates(results, plan: plan(max: 12)).map(\.id)
        #expect(kept == ["ok"])
    }

    @Test func aPlanWithoutALengthStillLeavesOutTenHourMixes() {
        let results = [[video("mix", minutes: 600), video("film", minutes: 95)]]
        #expect(WebFeedPool.candidates(results, plan: plan()).map(\.id) == ["film"])
    }

    @Test func aLivePlanKeepsBroadcastsAndAShortsPlanKeepsOnlyShorts() {
        let results = [[video("broadcast", minutes: nil, live: true), video("video", minutes: 10), video("clip", minutes: 0.5, short: true)]]
        #expect(WebFeedPool.candidates(results, plan: plan(live: true)).map(\.id) == ["broadcast"])
        #expect(WebFeedPool.candidates(results, plan: plan(shorts: true)).map(\.id) == ["clip"])
    }

    @Test func theSearchesAreMergedRoundByRoundWithEachVideoOnce() {
        let first = [video("a1", channel: "A"), video("a2", channel: "B"), video("a3", channel: "C")]
        let second = [video("b1", channel: "D"), video("a2", channel: "B"), video("b3", channel: "E")]
        #expect(WebFeedPool.candidates([first, second], plan: plan()).map(\.id) == ["a1", "b1", "a2", "a3", "b3"])
    }

    @Test func noChannelFillsThePoolPastItsShare() {
        let flood = (0..<12).map { video("flood\($0)", channel: "Flood") }
        let others = (0..<3).map { video("other\($0)", channel: "Other\($0)") }
        let kept = WebFeedPool.candidates([flood + others], plan: plan())
        #expect(kept.filter { $0.channel == "Flood" }.count == WebFeedPool.channelLimit)
        #expect(kept.count == WebFeedPool.channelLimit + others.count)
    }

    @Test func thePoolStopsAtItsLimit() {
        let many = (0..<100).map { video("v\($0)", channel: "C\($0)") }
        #expect(WebFeedPool.candidates([many], plan: plan()).count == WebFeedPool.limit)
    }

    @Test func thePicksFollowTheModelsOrderAndSkipWhatDoesNotExist() {
        let candidates = [video("one", channel: "A"), video("two", channel: "B"), video("three", channel: "C")]
        let reply = #"{"picks":[{"n":3,"why":"Slow and quiet."},{"n":9,"why":"Not a number here."},{"n":1.0,"why":"Fits well."},{"n":3,"why":"Again."}],"note":""}"#
        let answer = WebFeedChoice.read(reply, candidates: candidates)
        #expect(answer?.picks.map(\.entry.id) == ["three", "one"])
        #expect(answer?.picks.first?.why == "Slow and quiet.")
    }

    @Test func noMoreThanTwoPicksComeFromOneChannel() {
        let candidates = (0..<6).map { video("v\($0)", channel: "Same") }
        let reply = #"{"picks":[{"n":1,"why":"a"},{"n":2,"why":"b"},{"n":3,"why":"c"},{"n":4,"why":"d"}],"note":""}"#
        #expect(WebFeedChoice.read(reply, candidates: candidates)?.picks.count == WebFeedChoice.channelLimit)
    }

    @Test func aNoteComesThroughWhenFewerThanThreeFit() {
        let candidates = [video("one", channel: "A")]
        let answer = WebFeedChoice.read(#"{"picks":[{"n":1,"why":"Fits."}],"note":"The search found little for this."}"#, candidates: candidates)
        #expect(answer?.picks.count == 1)
        #expect(answer?.note == "The search found little for this.")
    }

    @Test func aPickReplyWithoutAPicksListIsRefused() {
        #expect(WebFeedChoice.read(#"{"note":"nothing"}"#, candidates: [video("one")]) == nil)
        #expect(WebFeedChoice.read("no json at all", candidates: [video("one")]) == nil)
    }

    @Test func theChoosingInputNumbersEachResultAndKeepsItsFieldsWhole() {
        let candidates = [video("one", channel: "A|B", minutes: 12.4, views: 1200), video("two", minutes: nil, live: true)]
        let input = WebFeedPrompts.pickInput("calm | space", candidates: candidates)
        let lines = input.split(separator: "\n").map(String.init)
        #expect(lines[0] == "Request: calm / space")
        #expect(lines[1] == "Most to choose: 12")
        #expect(lines[2] == "Results:")
        #expect(lines[3] == "1|Title one|A/B|12 min|1200 views|About one / with a pipe and a line")
        #expect(lines[4] == "2|Title two|Channel|live|unknown views|About two / with a pipe and a line")
    }

    @Test func aFeedIsStaleAfterSixHoursAndRefreshKeepsItsIdentity() {
        let feed = WebCustomFeed(id: "F", request: "calm", title: "Calm", plan: plan(), picks: [], createdAt: Self.now, refreshedAt: Self.now)
        #expect(!feed.isStale(at: Self.now.addingTimeInterval(5 * 3600)))
        #expect(feed.isStale(at: Self.now.addingTimeInterval(6 * 3600)))
        let later = Self.now.addingTimeInterval(7 * 3600)
        let refreshed = feed.refreshed(picks: [WebFeedPick(entry: video("one"), why: "Fits.")], at: later)
        #expect(refreshed.id == "F")
        #expect(refreshed.refreshedAt == later)
        #expect(refreshed.picks.map(\.why) == ["Fits."])
    }

    @Test func aSavedFeedRoundTripsThroughTheLibrariesDateFormat() throws {
        let feed = WebCustomFeed(id: "F", request: "calm", title: "Calm", plan: plan(max: 12), picks: [WebFeedPick(entry: video("one", views: 9), why: "Fits.")],
                           createdAt: Self.now, refreshedAt: Self.now)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(WebCustomFeed.self, from: encoder.encode(feed))
        #expect(decoded == feed)
    }

    private static let libraryFile = """
    {
      "subscriptions": [],
      "watchLater": [],
      "history": [],
      "customFeeds": [
        {
          "id": "seed-metal",
          "request": "High-energy heavy metal drumming and live concert clips, under 12 min",
          "title": "Metal Drumming Live",
          "plan": {"queries": ["heavy metal drumming live"], "maxMinutes": 12, "minMinutes": null, "shorts": false, "live": false, "title": "Metal Drumming Live"},
          "picks": [
            {"entry": {"id": "5jyGhAbudgw", "url": "https://www.youtube.com/watch?v=5jyGhAbudgw", "kind": "video", "title": "Live drumcam", "channel": "Evgeny Novikov", "channel_id": "UCseedchannel1", "duration": 240, "view_count": 1165896, "isLive": false, "isUpcoming": false, "isShort": false}, "why": "High-energy live drumcam."}
          ],
          "createdAt": "2026-12-13T09:00:00Z",
          "refreshedAt": "2026-12-13T09:00:00Z"
        }
      ]
    }
    """

    @Test func aLibraryFileWrittenWithCustomFeedsLoadsThem() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("crucible-feeds-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("library.json")
        try Self.libraryFile.write(to: file, atomically: true, encoding: .utf8)
        let library = WebLibrary(file: file)
        #expect(library.customFeeds.map(\.title) == ["Metal Drumming Live"])
        #expect(library.customFeed("seed-metal")?.picks.map(\.entry.id) == ["5jyGhAbudgw"])
    }
}
