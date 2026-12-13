import CrucibleCore
import CrucibleWeb
import Foundation
import MidgarCore

/// What the YouTube page leads with: the followed channels' videos ordered by `WebFeedRanker`, those being broadcast now,
/// and the short ones, each card carrying the length and the broadcast state the channel feeds leave out. Those facts are
/// read from the site's player endpoint (`YouTubeVideoFacts`) for the videos the page is about to show, eight at a time,
/// and kept in `web/facts.json` among the caches, so a length is read once a video and a broadcast's state every few
/// minutes.
@MainActor
final class WebFeedPicks {
    static let shared = WebFeedPicks()

    /// Posted when facts arrived that change what the page shows.
    static let didChange = Notification.Name("org.guitaripod.Crucible.WebFeedPicksDidChange")

    private var facts: [String: YouTubeVideoFacts]
    private var asking: Set<String> = []
    private var refreshTask: Task<Void, Never>?
    private var saveQueued = false
    private var revision = 0
    private var cached: (key: CacheKey, ranker: WebFeedRanker, picks: [WebFeedRanker.Pick], feed: [WebEntry])?

    /// The most videos one refresh asks about, and how many at once.
    private static let probeLimit = 90
    private nonisolated static let concurrency = 8
    /// A video this new may be a broadcast that began since the feed was read, so its state is asked whatever its rank.
    private static let liveWindow: TimeInterval = 12 * 60 * 60
    private static let keptFacts = 4000

    private struct CacheKey: Equatable {
        let feed: Int
        let watch: Int
        let facts: Int
        let later: Int
        let hidden: Int
        let subscriptions: Int
    }

    private init() {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        facts = (try? Data(contentsOf: Self.file)).flatMap { try? decoder.decode([String: YouTubeVideoFacts].self, from: $0) } ?? [:]
    }

    private static var file: URL { AppPlatform.cachesDirectory.appendingPathComponent("web/facts.json") }

    /// The feed's videos with what is known of their lengths and broadcasts, newest first.
    var feed: [WebEntry] { current().feed }

    /// The ranker as of the library now, for a reason's channel counts and a card's affinity.
    var ranker: WebFeedRanker { current().ranker }

    /// Every unwatched video of the followed channels, best first.
    var picks: [WebFeedRanker.Pick] { current().picks }

    /// The followed channels' broadcasts going on now, those the viewer watches most first.
    var liveNow: [WebEntry] {
        let now = Date()
        let (_, ranker, _, feed) = current()
        let live = feed.filter { entry in
            guard entry.isLive, let fact = facts[entry.id] else { return false }
            return fact.isCurrent(at: now)
        }
        return live.sorted { ranker.affinity(of: $0) > ranker.affinity(of: $1) }
    }

    /// Picks that take a few minutes, for a short break: a known length between one and twelve minutes.
    var quickWatches: [WebFeedRanker.Pick] {
        picks.filter { pick in
            guard let duration = pick.entry.duration else { return false }
            return duration >= 60 && duration <= 12 * 60 && !pick.entry.isLive
        }
    }

    /// How many picks from channels the viewer watches arrived in the last day.
    var newToday: Int {
        let since = Date().addingTimeInterval(-86_400)
        return picks.lazy.filter { ($0.entry.published ?? .distantPast) >= since && $0.affinity > 0.15 }.count
    }

    /// The reason a pick is shown, as the hero's eyebrow says it.
    static func eyebrow(for pick: WebFeedRanker.Pick) -> String {
        switch pick.reason {
        case .live:
            String(localized: "Live Now", comment: "YouTube page: eyebrow over a followed channel's broadcast going on now").uppercased()
        case .favorite(let watched):
            String(localized: "For You · You’ve watched \(watched) from \(pick.entry.channel ?? "")",
                   comment: "YouTube page: why a video is picked; the count of the channel's videos the viewer watched, then the channel").uppercased()
        case .new:
            String(localized: "New from Your Channels", comment: "YouTube row: the newest videos of followed channels").uppercased()
        }
    }

    /// The short reason a spotlight card carries above its title, its channel being on the line under it.
    static func cardEyebrow(for pick: WebFeedRanker.Pick) -> String {
        switch pick.reason {
        case .live:
            WebCopy.liveNow
        case .favorite(let watched):
            String(localized: "You’ve watched \(watched) from them", comment: "YouTube card eyebrow: how many of this channel's videos the viewer watched")
        case .new:
            String(localized: "New", comment: "YouTube card eyebrow: a new video from a followed channel")
        }
    }

    /// `entry` with what is known of it.
    func applied(_ entry: WebEntry) -> WebEntry {
        facts[entry.id].map { $0.applied(to: entry) } ?? entry
    }

    /// Takes the video out of the picks, or puts it back.
    func setNotInterested(_ isNotInterested: Bool, in entry: WebEntry) {
        WebService.shared.library.setNotInterested(isNotInterested, in: entry.id)
    }

    /// Asks about the videos the page will show next: the best hundred, anything new enough to be a broadcast, and
    /// broadcasts whose state has gone stale. Nothing is asked for twice at once, and a length known is never asked again.
    func refresh() {
        guard refreshTask == nil else { return }
        let now = Date()
        let (_, _, picks, feed) = current()
        var wanted: [String] = []
        var seen: Set<String> = []
        func want(_ entry: WebEntry) {
            guard entry.kind == .video, !entry.isShort, entry.id.count == 11, seen.insert(entry.id).inserted, !asking.contains(entry.id) else { return }
            if let fact = facts[entry.id], fact.isCurrent(at: now) { return }
            wanted.append(entry.id)
        }
        for entry in feed where now.timeIntervalSince(entry.published ?? .distantPast) < Self.liveWindow { want(entry) }
        for pick in picks.prefix(Self.probeLimit) { want(pick.entry) }
        for entry in feed where entry.isLive || entry.isUpcoming { want(entry) }
        for watch in WebService.shared.library.continueWatching.prefix(12) { want(watch.entry) }
        for entry in WebService.shared.library.watchLater.prefix(30) { want(entry) }
        wanted = Array(wanted.prefix(Self.probeLimit))
        guard !wanted.isEmpty else { return }
        asking.formUnion(wanted)
        refreshTask = Task { [weak self] in
            let read = await Self.read(wanted)
            guard let self else { return }
            self.asking.subtract(wanted)
            self.refreshTask = nil
            guard !read.isEmpty else { return }
            for (id, fact) in read { self.facts[id] = fact }
            self.revision &+= 1
            self.cached = nil
            self.scheduleSave()
            MidgarLog.notice("Web feed facts: read \(read.count) of \(wanted.count), \(read.values.filter(\.isLive).count) live", category: .networking)
            NotificationCenter.default.post(name: Self.didChange, object: self)
        }
    }

    private nonisolated static func read(_ ids: [String]) async -> [String: YouTubeVideoFacts] {
        await withTaskGroup(of: (String, YouTubeVideoFacts?).self, returning: [String: YouTubeVideoFacts].self) { group in
            var index = 0
            func addNext() {
                guard index < ids.count else { return }
                let id = ids[index]
                index += 1
                group.addTask { (id, try? await YouTubeVideoFacts.read(id)) }
            }
            for _ in 0..<min(concurrency, ids.count) { addNext() }
            var results: [String: YouTubeVideoFacts] = [:]
            for await (id, fact) in group {
                if let fact { results[id] = fact }
                addNext()
            }
            return results
        }
    }

    private func current() -> (key: CacheKey, ranker: WebFeedRanker, picks: [WebFeedRanker.Pick], feed: [WebEntry]) {
        let service = WebService.shared
        let library = service.library
        let hidden = library.notInterested
        let later = library.watchLater
        let key = CacheKey(feed: service.feedGeneration, watch: library.watchRevision, facts: revision, later: later.count,
                           hidden: hidden.count, subscriptions: library.subscriptionCount)
        if let cached, cached.key == key { return cached }
        let feed = service.subscriptionsFeedAtHand.map(applied)
        let ranker = WebFeedRanker(history: library.history, subscriptions: library.subscriptions, watchLater: later)
        let now = Date()
        let picks = ranker.rank(feed, hidden: hidden) { [facts] entry in
            guard entry.isLive, let fact = facts[entry.id] else { return false }
            return fact.isCurrent(at: now)
        }
        let made = (key, ranker, picks, feed)
        cached = made
        return made
    }

    private func scheduleSave() {
        guard !saveQueued else { return }
        saveQueued = true
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self else { return }
            self.saveQueued = false
            var kept = self.facts
            if kept.count > Self.keptFacts {
                let newest = kept.sorted { $0.value.readAt > $1.value.readAt }.prefix(Self.keptFacts)
                kept = Dictionary(uniqueKeysWithValues: newest.map { ($0.key, $0.value) })
                self.facts = kept
            }
            let file = Self.file
            Task.detached(priority: .utility) {
                let encoder = JSONEncoder()
                encoder.dateEncodingStrategy = .iso8601
                guard let data = try? encoder.encode(kept) else { return }
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? data.write(to: file, options: .atomic)
            }
        }
    }
}
