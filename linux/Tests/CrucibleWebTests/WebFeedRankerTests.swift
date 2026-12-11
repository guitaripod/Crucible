import Foundation
import Testing
@testable import CrucibleWeb

@Suite struct WebFeedRankerTests {
    private static let now = ISO8601DateFormatter().date(from: "2026-12-11T12:00:00Z")!

    private func hours(_ value: Double) -> Date { Self.now.addingTimeInterval(-value * 3600) }

    private func video(_ id: String, _ channel: String, channelID: String? = nil, hoursAgo: Double, short: Bool = false, live: Bool = false,
                       upcoming: Bool = false) -> WebEntry {
        WebEntry(id: id, url: "https://www.youtube.com/watch?v=\(id)", title: id, channel: channel, channelID: channelID ?? "UC" + channel,
                 published: hours(hoursAgo), isLive: live, isUpcoming: upcoming, isShort: short)
    }

    private func watch(_ id: String, _ channel: String, channelID: String? = nil, daysAgo: Double = 2, finished: Bool = true,
                       position: Double = 600, duration: Double = 600) -> WebWatch {
        WebWatch(entry: WebEntry(id: id, url: "https://www.youtube.com/watch?v=\(id)", title: id, channel: channel, channelID: channelID),
                 position: position, duration: duration, watchedAt: hours(daysAgo * 24), isFinished: finished)
    }

    private func channel(_ name: String) -> WebChannel {
        WebChannel(id: "UC" + name, title: name, url: "https://www.youtube.com/channel/UC\(name)", subscribedAt: hours(1000))
    }

    @Test func aChannelTheViewerWatchesLeadsOverOneThatPostedMoreAndLater() {
        let history = (0..<6).map { watch("w\($0)", "Loved") }
        let feed = (0..<15).map { video("flood\($0)", "Flood", hoursAgo: 1) } + [video("loved", "Loved", hoursAgo: 20)]
        let ranker = WebFeedRanker(history: history, subscriptions: [channel("Loved"), channel("Flood")], now: Self.now)
        let picks = ranker.rank(feed, limit: 6)
        #expect(picks.first?.entry.id == "loved")
        #expect(picks.first?.reason == .favorite(watched: 6))
    }

    @Test func noChannelFillsTheTopWhenOthersHaveVideos() {
        let feed = (0..<15).map { video("flood\($0)", "Flood", hoursAgo: 0.5) } + (0..<8).map { video("other\($0)", "Other\($0)", hoursAgo: 30) }
        let picks = WebFeedRanker(history: [], subscriptions: [], now: Self.now).rank(feed, limit: 10)
        #expect(picks.filter { $0.entry.channel == "Flood" }.count <= 3)
        #expect(Set(picks.map(\.entry.id)).count == picks.count)
        #expect(picks.count == 10)
    }

    @Test func historyWithoutChannelIDsFindsTheFollowedChannelByName() {
        let history = (0..<4).map { watch("w\($0)", "  Linus  Tech Tips ", channelID: nil) }
        let ranker = WebFeedRanker(history: history, subscriptions: [channel("Linus Tech Tips")], now: Self.now)
        let entry = video("v", "Linus Tech Tips", channelID: "UCLinus Tech Tips", hoursAgo: 5)
        #expect(ranker.channelKey(of: entry) == "UCLinus Tech Tips")
        #expect(ranker.affinity(of: entry) > 0.5)
        #expect(ranker.watchCounts["UCLinus Tech Tips"] == 4)
    }

    @Test func watchedBegunShortsUpcomingAndHiddenVideosStayOut() {
        let history = [watch("seen", "A"), watch("begun", "A", finished: false, position: 200)]
        let feed = [video("seen", "A", hoursAgo: 1), video("begun", "A", hoursAgo: 1), video("short", "A", hoursAgo: 1, short: true),
                    video("soon", "A", hoursAgo: 1, upcoming: true), video("hidden", "A", hoursAgo: 1), video("fresh", "A", hoursAgo: 1),
                    video("fresh", "A", hoursAgo: 1)]
        let picks = WebFeedRanker(history: history, subscriptions: [channel("A")], now: Self.now).rank(feed, hidden: ["hidden"])
        #expect(picks.map(\.entry.id) == ["fresh"])
    }

    @Test func aBroadcastNowLeadsAndSaysSo() {
        let history = (0..<3).map { watch("w\($0)", "Streamer") } + (0..<3).map { watch("x\($0)", "Daily") }
        let feed = [video("daily", "Daily", hoursAgo: 0.2), video("stream", "Streamer", hoursAgo: 3)]
        let picks = WebFeedRanker(history: history, subscriptions: [channel("Streamer"), channel("Daily")], now: Self.now)
            .rank(feed) { $0.id == "stream" }
        #expect(picks.map(\.entry.id) == ["stream", "daily"])
        #expect(picks.first?.reason == .live)
    }

    @Test func oldWatchesAndBareOpeningsPullLess() {
        let recent = WebFeedRanker(history: [watch("a", "A", channelID: "UCA", daysAgo: 1)], subscriptions: [], now: Self.now)
        let old = WebFeedRanker(history: [watch("a", "A", channelID: "UCA", daysAgo: 90)], subscriptions: [], now: Self.now)
        let opened = WebFeedRanker(history: [watch("a", "A", channelID: "UCA", daysAgo: 1, finished: false, position: 0, duration: 0)],
                                   subscriptions: [], now: Self.now)
        let entry = video("v", "A", hoursAgo: 1)
        #expect(recent.affinity(of: entry) > old.affinity(of: entry))
        #expect(recent.affinity(of: entry) > opened.affinity(of: entry))
        #expect(opened.affinity(of: entry) > 0)
    }

    @Test func savedVideosAddToTheirChannelsPull() {
        let saved = WebFeedRanker(history: [], subscriptions: [], watchLater: [video("later", "A", hoursAgo: 100)], now: Self.now)
        #expect(saved.affinity(of: video("v", "A", hoursAgo: 1)) > 0)
        #expect(saved.affinity(of: video("v", "B", hoursAgo: 1)) == 0)
    }

    @Test func freshnessBreaksTiesBetweenEquallyLovedChannels() {
        let history = [watch("a1", "A"), watch("b1", "B")]
        let picks = WebFeedRanker(history: history, subscriptions: [], now: Self.now)
            .rank([video("old", "A", hoursAgo: 96), video("new", "B", hoursAgo: 2)])
        #expect(picks.map(\.entry.id) == ["new", "old"])
    }

    /// Measures the ranking on a real library and feed (`CRUCIBLE_FEED_EVAL=library.json:feed.json`): how many of the
    /// first row's 24 cards come from channels the viewer has watched twice or more, and the most cards one channel takes,
    /// against the newest-first row it replaces.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["CRUCIBLE_FEED_EVAL"] != nil))
    func measuresTheFirstRowOnARealLibrary() throws {
        let paths = try #require(ProcessInfo.processInfo.environment["CRUCIBLE_FEED_EVAL"]).split(separator: ":").map(String.init)
        let library = WebLibrary(file: URL(fileURLWithPath: paths[0]))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let feed = try decoder.decode([WebEntry].self, from: Data(contentsOf: URL(fileURLWithPath: paths[1])))
        let ranker = WebFeedRanker(history: library.history, subscriptions: library.subscriptions, watchLater: library.watchLater)
        let watched = Set(library.history.map(\.entry.id))
        let newest = Array(feed.filter { !$0.isShort && !watched.contains($0.id) }.sorted { ($0.published ?? .distantPast) > ($1.published ?? .distantPast) }.prefix(24))
        let ranked = ranker.rank(feed, limit: 24).map(\.entry)
        func report(_ name: String, _ row: [WebEntry]) {
            let loved = row.filter { (ranker.channelKey(of: $0).flatMap { ranker.watchCounts[$0] } ?? 0) >= 2 }.count
            let most = Dictionary(grouping: row) { ranker.channelKey(of: $0) ?? $0.id }.values.map(\.count).max() ?? 0
            print("feed-eval \(name): \(loved)/\(row.count) from channels watched twice or more, at most \(most) from one channel")
            let once = row.filter { (ranker.channelKey(of: $0).flatMap { ranker.watchCounts[$0] } ?? 0) >= 1 }.count
            print("feed-eval \(name): \(once)/\(row.count) from channels watched at all")
            for entry in row {
                let count = ranker.channelKey(of: entry).flatMap { ranker.watchCounts[$0] } ?? 0
                print("feed-eval \(name):   \(count) \(String(format: "%.2f", ranker.affinity(of: entry))) \(entry.channel ?? "?") | \(entry.title.prefix(50))")
            }
        }
        report("newest", newest)
        report("ranked", ranked)
    }
}

@Suite struct YouTubeVideoFactsTests {
    private static let now = ISO8601DateFormatter().date(from: "2026-12-11T12:00:00Z")!

    @Test func readsALengthAndAnEndedBroadcastAsAVideo() throws {
        let facts = try #require(YouTubeVideoFacts(player: Fixture.data("player-video", "json"), readAt: Self.now))
        #expect(facts.duration == 11084)
        #expect(!facts.isLive)
        #expect(!facts.isUpcoming)
        #expect(facts.summary?.hasPrefix("Made with Restream") == true)
        #expect(facts.isCurrent(at: Self.now.addingTimeInterval(86_400 * 30)))
    }

    @Test func readsABroadcastNowWithoutALengthAndAsksAgainSoon() throws {
        let facts = try #require(YouTubeVideoFacts(player: Fixture.data("player-live", "json"), readAt: Self.now))
        #expect(facts.isLive)
        #expect(facts.duration == nil)
        #expect(facts.startsAt == ISO8601DateFormatter().date(from: "2026-11-03T18:00:39Z"))
        #expect(facts.isCurrent(at: Self.now.addingTimeInterval(60)))
        #expect(!facts.isCurrent(at: Self.now.addingTimeInterval(YouTubeVideoFacts.liveLife + 1)))
        let entry = WebEntry(id: "4t4AQ15yj1M", url: "https://www.youtube.com/watch?v=4t4AQ15yj1M", title: "lofi")
        let applied = facts.applied(to: entry)
        #expect(applied.isLive)
        #expect(applied.summary != nil)
    }

    @Test func anEntryKeepsALengthItAlreadyHad() throws {
        let facts = YouTubeVideoFacts(duration: 300, isLive: false, isUpcoming: false, summary: "Theirs", readAt: Self.now)
        let entry = WebEntry(id: "a", url: "https://www.youtube.com/watch?v=a", title: "a", duration: 120, summary: "Ours")
        #expect(facts.applied(to: entry).duration == 120)
        #expect(facts.applied(to: entry).summary == "Ours")
        #expect(YouTubeVideoFacts(player: Data("{}".utf8), readAt: Self.now) == nil)
    }

    @Test func readsAFeedEntrysDescription() throws {
        let feed = try #require(WebFeed(atom: Fixture.data("feed", "xml")))
        #expect(feed.entries.allSatisfy { ($0.summary?.count ?? 0) <= YouTubeVideoFacts.summaryLimit })
        #expect(feed.entries.contains { $0.summary != nil })
    }
}

@Suite struct WebPreviewMomentTests {
    private func video(duration: Double?, live: Bool = false, heat: [(Double, Double, Double)] = []) throws -> WebVideo {
        var fields: [String: Any] = ["id": "abc", "title": "t", "webpage_url": "https://www.youtube.com/watch?v=abc", "formats": [],
                                     "live_status": live ? "is_live" : "not_live"]
        if let duration { fields["duration"] = duration }
        fields["heatmap"] = heat.map { ["start_time": $0.0, "end_time": $0.1, "value": $0.2] }
        return try JSONDecoder().decode(WebVideo.self, from: JSONSerialization.data(withJSONObject: fields))
    }

    @Test func startsJustBeforeTheMostReplayedMomentPastTheOpening() throws {
        let heat = [(0.0, 10.0, 1.0), (300.0, 310.0, 0.8), (500.0, 510.0, 0.4), (990.0, 1000.0, 0.95)]
        #expect(WebPreviewMoment.start(of: try video(duration: 1000, heat: heat)) == 298)
    }

    @Test func withoutAHeatmapStartsALittleWayIn() throws {
        #expect(WebPreviewMoment.start(of: try video(duration: 600)) == 90)
        #expect(WebPreviewMoment.start(of: try video(duration: 100)) == 20)
        #expect(WebPreviewMoment.start(of: try video(duration: 3600)) == 120)
    }

    @Test func aBroadcastsTitleLeavesOutTheTimeYtDlpAddsToIt() throws {
        let fields: [String: Any] = ["id": "abc", "title": "lofi radio 2026-12-11 09:45", "fulltitle": "lofi radio", "live_status": "is_live",
                                     "webpage_url": "https://www.youtube.com/watch?v=abc", "formats": []]
        #expect(try JSONDecoder().decode(WebVideo.self, from: JSONSerialization.data(withJSONObject: fields)).title == "lofi radio")
    }

    @Test func aClipStartsAtItsStartAndABroadcastAtItsLiveEdge() throws {
        #expect(WebPreviewMoment.start(of: try video(duration: 45)) == 0)
        #expect(WebPreviewMoment.start(of: try video(duration: nil, live: true)) == nil)
    }
}
