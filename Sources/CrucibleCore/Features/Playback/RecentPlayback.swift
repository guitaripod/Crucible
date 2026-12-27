import Foundation

/// Where the viewer left one title on this device: how far they got, whether that finished it, and what comes after it when the
/// player knew.
package struct LeftTitle: Sendable, Equatable {
    package let ratingKey: String
    package let seasonRatingKey: String?
    package let showRatingKey: String?
    package let positionSecs: Double
    package let durationSecs: Double
    /// The credits or the end were reached (`WatchedRule`), so the cursor belongs on what comes next.
    package let finished: Bool
    package let at: Date
    /// The title itself as a card shows it, when it was offered as Up Next before it played.
    package fileprivate(set) var item: PlexMetadata?
    package let next: PlexMetadata?
    /// Nothing comes after it: a film, or the last episode there is.
    package let isLast: Bool

    package init(
        ratingKey: String,
        seasonRatingKey: String? = nil,
        showRatingKey: String? = nil,
        positionSecs: Double,
        durationSecs: Double,
        finished: Bool,
        at: Date = Date(),
        item: PlexMetadata? = nil,
        next: PlexMetadata? = nil,
        isLast: Bool = false
    ) {
        self.ratingKey = ratingKey
        self.seasonRatingKey = seasonRatingKey
        self.showRatingKey = showRatingKey
        self.positionSecs = positionSecs
        self.durationSecs = durationSecs
        self.finished = finished
        self.at = at
        self.item = item
        self.next = next
        self.isLast = isLast
    }

    /// The least of a title that has to be seen before it reads as started: a minute, or a twentieth of something short. Under
    /// that the title is left as it was, so an episode only passed through on the way to the next does not read as begun.
    private static let startedAfterSecs = 60.0
    private static let startedAfterShare = 0.05

    package var isStarted: Bool {
        guard !finished, positionSecs.isFinite, positionSecs > 0 else { return false }
        return positionSecs >= (durationSecs > 0 ? min(Self.startedAfterSecs, durationSecs * Self.startedAfterShare) : Self.startedAfterSecs)
    }

    /// The episode the cursor belongs on for a viewer who left the player here, out of `known`, the episodes a screen holds:
    /// this one, or, when they were done with it, the one after it. The one the player offered counts first, so a page agrees
    /// with the card in the credits; an episode in `hidden` is passed over; the last episode there is keeps the cursor. Nil when
    /// nothing is known of the title.
    package func target(among known: [PlexMetadata], hidden: Set<String> = []) -> PlexMetadata? {
        guard let own = known.first(where: { $0.id == ratingKey }) ?? item else { return nil }
        guard finished else { return own }
        if let next, showRatingKey == nil || next.grandparentRatingKey == nil || next.grandparentRatingKey == showRatingKey {
            return known.first { $0.id == next.id } ?? next
        }
        return EpisodeOrder.next(after: ratingKey, in: known.filter { $0.id == ratingKey || !hidden.contains($0.id) }) ?? own
    }

    /// Whether `item` is this title as it was before it was left. One viewed well after that was moved on by another device,
    /// which the server then knows better.
    fileprivate func precedes(_ item: PlexMetadata) -> Bool {
        guard item.id == ratingKey else { return false }
        guard let seen = item.lastViewedAt else { return true }
        return Date(timeIntervalSince1970: TimeInterval(seen)).timeIntervalSince(at) <= ResumeFlushRule.clockSkewAllowance
    }
}

extension PlexMetadata {
    /// The title as the server lists it once it has heard where the viewer left it: watched with no place kept, or in progress
    /// at the place the server is told (`CompletionReporting`). Any other title is returned as it is.
    package func applying(_ left: LeftTitle) -> PlexMetadata {
        guard left.finished || left.isStarted, left.precedes(self) else { return self }
        var item = self
        item.lastViewedAt = max(item.lastViewedAt ?? 0, Int(left.at.timeIntervalSince1970))
        if left.finished {
            item.viewCount = max(item.viewCount ?? 0, 1)
            item.viewOffset = nil
        } else {
            let place = CompletionReporting.capped(left.positionSecs, durationSecs: left.durationSecs, creditsStartSecs: nil)
            item.viewOffset = Int(place * 1000)
        }
        return item
    }

    package func applying(_ left: [LeftTitle]) -> PlexMetadata {
        left.reduce(self) { $0.applying($1) }
    }
}

/// What the viewer watched on this device since the app opened, kept in memory so the screens under a player are right the
/// moment it closes. The server only learns where a title was left from a report that takes as long as the network takes, and
/// a page that waited for it showed the episode the evening started with. Three things read this:
///
/// - a page the viewer comes back to asks `PlaybackBookmark` for what happened since it last looked, draws it at once and
///   puts the cursor where the viewer left off;
/// - a loader lays `owed` over what the server answers, so an answer that predates the report cannot undo that;
/// - `landed` ends the overlay for a title once the server has it, after which the server's word counts alone.
@MainActor
package final class RecentPlayback {
    package static let shared = RecentPlayback()

    /// How long an unconfirmed place is laid over the server's answers: a report that never got through is sent again by
    /// `PlaybackResumeSync`, and past this the screens show what the server says.
    package static let owedLifetime: TimeInterval = 600
    private static let capacity = 60

    private struct Entry {
        let serial: Int
        let left: LeftTitle
        var isOwed: Bool
    }

    private struct Landing {
        let serial: Int
        var left: LeftTitle
    }

    private var entries: [Entry] = []
    /// Where the cursor belongs in each show, and in whatever was watched last.
    private var landings: [String: Landing] = [:]
    private var latest: Landing?
    private var session: String?
    /// What an observer hears: a title was left (or its player shrank), or the server confirmed the last one it was owed.
    enum Change { case left, confirmed }
    private var observers: [UUID: @MainActor (Change) -> Void] = [:]
    /// Counts what was left so far; a bookmark is a place in this count.
    package private(set) var serial = 0
    /// When a title was last left; nil until one was.
    package private(set) var lastLeftAt: Date?

    package init() {}

    /// The viewer left a title: its player closed, or went on to the next one. `landsCursor` is false when no player covered
    /// the screens: closing the bar of a shrunken one never moves a page the viewer is reading, and only corrects where the
    /// pages they have not been back to yet will land.
    package func left(_ title: LeftTitle, landsCursor: Bool = true) {
        let title = named(title)
        serial += 1
        lastLeftAt = title.at
        entries.removeAll { $0.left.ratingKey == title.ratingKey }
        entries.append(Entry(serial: serial, left: title, isOwed: title.finished || title.isStarted))
        if entries.count > Self.capacity { entries.removeFirst(entries.count - Self.capacity) }
        if landsCursor { land(title) } else { moveLanding(to: title) }
        announce(.left)
    }

    /// The player shrank and plays on: the pages under it move the cursor to where it is, and nothing is known to have ended.
    package func shrank(_ title: LeftTitle) {
        serial += 1
        land(named(title))
        announce(.left)
    }

    /// Calls `handler` for each `Change`, until the token is removed.
    func addObserver(_ handler: @escaping @MainActor (Change) -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    private func announce(_ change: Change) {
        for handler in Array(observers.values) { handler(change) }
    }

    /// The server now has where `ratingKey` was left.
    package func landed(_ ratingKey: String) {
        let wasOwed = owed().contains { $0.ratingKey == ratingKey }
        for index in entries.indices where entries[index].left.ratingKey == ratingKey { entries[index].isOwed = false }
        if wasOwed, owed().isEmpty { announce(.confirmed) }
    }

    /// The viewer marked a title, a season or a show watched or unwatched, which overrules how it was left.
    package func forget(_ ratingKey: String) {
        entries.removeAll { [$0.left.ratingKey, $0.left.seasonRatingKey, $0.left.showRatingKey].contains(ratingKey) }
    }

    /// The screens now belong to `session`, a viewer on a server; nothing carries over from another.
    package func follow(session: String) {
        guard session != self.session else { return }
        self.session = session
        entries = []
        landings = [:]
        latest = nil
        lastLeftAt = nil
    }

    /// Whether the server has still to confirm one of `titles`. It announces that itself once it has, so a screen that already
    /// drew them has nothing to ask it until then.
    package func isOwed(_ titles: [LeftTitle]) -> Bool {
        let owed = Set(owed().map(\.ratingKey))
        return titles.contains { owed.contains($0.ratingKey) }
    }

    /// What the server has not confirmed yet, oldest first.
    package func owed(now: Date = Date()) -> [LeftTitle] {
        entries.filter { $0.isOwed && now.timeIntervalSince($0.left.at) <= Self.owedLifetime }.map(\.left)
    }

    /// Everything left after `serial`, oldest first.
    package func titles(since serial: Int) -> [LeftTitle] {
        entries.filter { $0.serial > serial }.map(\.left)
    }

    /// Where the cursor belongs in `showRatingKey`, when that changed after `serial`.
    package func landing(inShow showRatingKey: String, since serial: Int) -> LeftTitle? {
        landings[showRatingKey].flatMap { $0.serial > serial ? $0.left : nil }
    }

    /// The last title a player covering the screens was left on, when that was after `serial`.
    package func landing(since serial: Int) -> LeftTitle? {
        latest.flatMap { $0.serial > serial ? $0.left : nil }
    }

    /// `title` with its own card, which is the one offered as Up Next when the title before it was left.
    private func named(_ title: LeftTitle) -> LeftTitle {
        guard title.item == nil else { return title }
        var title = title
        title.item = entries.last { $0.left.next?.id == title.ratingKey }?.left.next
            ?? entries.last { $0.left.ratingKey == title.ratingKey }?.left.item
        return title
    }

    private func land(_ title: LeftTitle) {
        latest = Landing(serial: serial, left: title)
        guard let show = title.showRatingKey else { return }
        landings[show] = Landing(serial: serial, left: title)
        guard landings.count > Self.capacity, let oldest = landings.min(by: { $0.value.serial < $1.value.serial }) else { return }
        landings[oldest.key] = nil
    }

    private func moveLanding(to title: LeftTitle) {
        guard let show = title.showRatingKey else { return }
        landings[show]?.left = title
        if latest?.left.showRatingKey == show { latest?.left = title }
    }
}

/// A screen's place in `RecentPlayback`: `take` answers what happened on this device since the screen last asked.
@MainActor
package struct PlaybackBookmark {
    package struct News: Sendable {
        /// What was watched, oldest first.
        package let titles: [LeftTitle]
        /// Where the cursor belongs, when a player that covered the screens was left.
        package let landing: LeftTitle?

        package var isEmpty: Bool { titles.isEmpty && landing == nil }

        /// Whether a screen that drew this should wait for the server to have it before reading again (`isOwed`).
        @MainActor package func awaitsServer(_ center: RecentPlayback = .shared) -> Bool { center.isOwed(titles) }

        /// Whether the viewer is at another title than the one they started from, so a page a finger scrolls has to move too.
        package func movedOn(to target: String) -> Bool {
            guard let landing else { return false }
            return target != (titles.first?.ratingKey ?? landing.ratingKey)
        }
    }

    private var serial: Int
    private let center: RecentPlayback

    package init(center: RecentPlayback = .shared) {
        self.center = center
        serial = center.serial
    }

    /// What happened since the last call. A page of a show names it, so the cursor follows that show alone.
    package mutating func take(inShow showRatingKey: String? = nil) -> News {
        defer { serial = center.serial }
        return peek(inShow: showRatingKey)
    }

    /// What `take` would answer, for a screen that has to know before it is seen.
    package func peek(inShow showRatingKey: String? = nil) -> News {
        let landing = showRatingKey.map { center.landing(inShow: $0, since: serial) } ?? center.landing(since: serial)
        return News(titles: center.titles(since: serial), landing: landing)
    }
}

/// The places the server has not confirmed when an answer is asked of it, laid over that answer when it arrives: a report may
/// land in between, and an answer from before it is still from before it.
package struct PlaybackOverlay: Sendable {
    private let asked: [LeftTitle]

    package static func begin() async -> PlaybackOverlay {
        PlaybackOverlay(asked: await RecentPlayback.shared.owed())
    }

    private init(asked: [LeftTitle]) {
        self.asked = asked
    }

    /// Everything owed when the answer was asked for or since, oldest first.
    package func titles() async -> [LeftTitle] {
        let now = await RecentPlayback.shared.owed()
        return (asked.filter { left in !now.contains { $0.ratingKey == left.ratingKey } } + now).sorted { $0.at < $1.at }
    }
}
