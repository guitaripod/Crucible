import Foundation
import MidgarCore

/// Where the viewer was in one item, kept on the device so a process the system ended while the app
/// was away still knows, and what the server was last told.
package struct ResumePoint: Codable, Sendable, Equatable {
    package let server: String
    package let ratingKey: String
    package var positionSecs: Double
    package var durationSecs: Double
    package var savedAt: Date
    package var reportedSecs: Double?
    /// Whether the run finished the item: the playhead reached the credits or the end of the timeline. The
    /// server is told the end of the item for one of these, so an episode the viewer finished leaves
    /// Continue Watching even when the app never got to say so.
    package var finished: Bool

    package init(
        server: String,
        ratingKey: String,
        positionSecs: Double,
        durationSecs: Double,
        savedAt: Date,
        reportedSecs: Double? = nil,
        finished: Bool = false
    ) {
        self.server = server
        self.ratingKey = ratingKey
        self.positionSecs = positionSecs
        self.durationSecs = durationSecs
        self.savedAt = savedAt
        self.reportedSecs = reportedSecs
        self.finished = finished
    }

    private enum CodingKeys: String, CodingKey {
        case server, ratingKey, positionSecs, durationSecs, savedAt, reportedSecs, finished
    }

    /// Positions saved by a run that predates `finished` read as unfinished, not as a lost point.
    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        server = try container.decode(String.self, forKey: .server)
        ratingKey = try container.decode(String.self, forKey: .ratingKey)
        positionSecs = try container.decode(Double.self, forKey: .positionSecs)
        durationSecs = try container.decode(Double.self, forKey: .durationSecs)
        savedAt = try container.decode(Date.self, forKey: .savedAt)
        reportedSecs = try container.decodeIfPresent(Double.self, forKey: .reportedSecs)
        finished = try container.decodeIfPresent(Bool.self, forKey: .finished) ?? false
    }

    /// How far the server's copy may differ before the device's position is worth sending.
    package static let reportTolerance = 2.0

    /// How long a position stays worth restoring.
    package static let lifetime: TimeInterval = 7 * 24 * 3600

    /// True while the server has not confirmed (within a couple of seconds) the position kept here.
    package var needsReport: Bool {
        guard let reportedSecs else { return true }
        return abs(reportSecs - reportedSecs) > Self.reportTolerance
    }

    /// The timeline position the server is told: the end of the item for a run that finished it, which ends
    /// it in Continue Watching and counts it as watched whatever the server's completion rule is, and otherwise a
    /// place held under the server's completion point (`CompletionReporting`), so it never finishes an item early.
    package var reportSecs: Double {
        finished ? max(positionSecs, durationSecs) : CompletionReporting.capped(positionSecs, durationSecs: durationSecs, creditsStartSecs: nil)
    }

    fileprivate var storageKey: String { Self.storageKey(server: server, ratingKey: ratingKey) }

    fileprivate static func storageKey(server: String, ratingKey: String) -> String { "\(server)/\(ratingKey)" }

    package var isWatched: Bool {
        WatchedRule.isWatched(positionMs: Int(positionSecs * 1000), durationMs: Int(durationSecs * 1000))
    }
}

/// The positions of the items played most recently, in `UserDefaults` (tvOS keeps no other persistent
/// storage). Every playback writes here as it goes, so the last position survives a suspension, a
/// termination and a server that could not be reached when the app went away. An item the run finished
/// stays here too, marked finished, until the server confirms it: that report is what ends a finished
/// episode in Continue Watching when the app was killed before its last one left.
package struct PlaybackResumeStore: Sendable {
    private static let key = "playbackResumePoints"
    private static let capacity = 20
    private static let startedAfterSecs = 60.0
    private static let lock = NSLock()

    nonisolated(unsafe) private let defaults: UserDefaults

    package static let shared = PlaybackResumeStore()

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    package func point(server: String, ratingKey: String) -> ResumePoint? {
        load()[ResumePoint.storageKey(server: server, ratingKey: ratingKey)]
    }

    /// Keeps `positionSecs` as the position of `ratingKey`, finished when the run reached the credits or the
    /// end of the item. A finished point is kept until the server confirms it rather than dropped, so the
    /// next launch can still end the item; an unfinished one is dropped once the percentage says watched,
    /// which is what a server has already recorded by then.
    package func save(
        server: String,
        ratingKey: String,
        positionSecs: Double,
        durationSecs: Double,
        finished: Bool = false,
        now: Date = Date()
    ) {
        guard positionSecs.isFinite, positionSecs >= 0 else { return }
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var points = load()
        let key = ResumePoint.storageKey(server: server, ratingKey: ratingKey)
        var point = points[key] ?? ResumePoint(server: server, ratingKey: ratingKey, positionSecs: positionSecs, durationSecs: durationSecs, savedAt: now)
        point.positionSecs = positionSecs
        point.durationSecs = durationSecs
        point.savedAt = now
        point.finished = finished || point.isWatched
        points[key] = point
        store(points, now: now)
    }

    /// Drops the position kept for `ratingKey`: the item was finished elsewhere, and the place this device had is no longer true.
    package func forget(server: String, ratingKey: String) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var points = load()
        guard points.removeValue(forKey: ResumePoint.storageKey(server: server, ratingKey: ratingKey)) != nil else { return }
        store(points, now: nil)
    }

    /// Notes that the server now holds `positionSecs` for `ratingKey`.
    package func recordReport(server: String, ratingKey: String, positionSecs: Double) {
        Self.lock.lock()
        defer { Self.lock.unlock() }
        var points = load()
        let key = ResumePoint.storageKey(server: server, ratingKey: ratingKey)
        guard var point = points[key] else { return }
        point.reportedSecs = positionSecs
        points[key] = point
        store(points, now: nil)
    }

    /// The positions of `server` that it has not been told about, newest first, leaving out ones that are too old to matter.
    package func pendingReports(server: String, now: Date = Date()) -> [ResumePoint] {
        load().values
            .filter { $0.server == server && $0.needsReport && now.timeIntervalSince($0.savedAt) <= ResumePoint.lifetime }
            .sorted { $0.savedAt > $1.savedAt }
    }

    /// How many titles the viewer stopped partway through on this device and could still pick up: at least a minute in, not
    /// finished, and saved within the time a position stays worth restoring.
    package func inProgressCount(now: Date = Date()) -> Int {
        load().values.filter { point in
            !point.finished && !point.isWatched && point.positionSecs >= Self.startedAfterSecs
                && now.timeIntervalSince(point.savedAt) <= ResumePoint.lifetime
        }.count
    }

    private func load() -> [String: ResumePoint] {
        guard let data = defaults.data(forKey: Self.key),
              let points = try? JSONDecoder().decode([String: ResumePoint].self, from: data) else { return [:] }
        return points
    }

    private func store(_ points: [String: ResumePoint], now: Date?) {
        var kept = points
        if let now {
            kept = kept.filter { now.timeIntervalSince($0.value.savedAt) <= ResumePoint.lifetime }
        }
        if kept.count > Self.capacity {
            let newest = kept.values.sorted { $0.savedAt > $1.savedAt }.prefix(Self.capacity)
            kept = Dictionary(uniqueKeysWithValues: newest.map { ($0.storageKey, $0) })
        }
        guard let data = try? JSONEncoder().encode(kept) else { return }
        defaults.set(data, forKey: Self.key)
    }
}

/// Whether a position kept on the device should replace what the server holds.
package enum ResumeFlushRule {
    /// How far after the device's save the server may have seen the item before another client is assumed
    /// to have watched it since; the allowance covers the two clocks not agreeing.
    package static let clockSkewAllowance: TimeInterval = 120

    /// Only a position further along than the server's, so a device that was away never puts the server back where it was
    /// before another client carried on; the server is what every client resumes from, and a position it holds past the
    /// device's is the truth even when this device never got to say where it stopped. A position is also not worth sending
    /// when another client has watched the item since the device saved it. An item the server already counts as watched is
    /// never written to, and a finished run is always worth sending: it is what ends the item.
    package static func shouldSend(
        point: ResumePoint,
        serverOffsetSecs: Double,
        serverViewedAt: Date?,
        serverWatched: Bool = false
    ) -> Bool {
        guard !serverWatched else { return false }
        if point.finished {
            return point.durationSecs <= 0 || serverOffsetSecs < point.durationSecs - ResumePoint.reportTolerance
        }
        guard point.positionSecs > 0, point.positionSecs > serverOffsetSecs + ResumePoint.reportTolerance else { return false }
        if let serverViewedAt, serverViewedAt.timeIntervalSince(point.savedAt) > clockSkewAllowance { return false }
        return true
    }
}

/// Tells the server where a previous run of the app left the viewer, for every position it never
/// confirmed: the app was suspended before its last report could leave, or the system ended it.
package enum PlaybackResumeSync {
    package static let launchBudget: Duration = .seconds(3)

    /// The titles a player on this device has open right now, with how many players have each. Their positions are the
    /// player's to report: telling the server one of them stopped would end a session that is still running, in picture in
    /// picture or with the app in the background.
    @MainActor private static var playing: [String: Int] = [:]

    @MainActor package static func began(_ ratingKey: String) {
        playing[ratingKey, default: 0] += 1
    }

    @MainActor package static func ended(_ ratingKey: String) {
        guard let count = playing[ratingKey] else { return }
        playing[ratingKey] = count > 1 ? count - 1 : nil
    }

    /// Hands the server every position this device still owes it, in the order they were saved, and says whether the server
    /// now has them all: a report that could not leave (no network yet, or the budget ran out) stays pending for the caller
    /// to try again rather than being claimed as sent.
    @discardableResult
    package static func flush(
        api: APIClient,
        server: String,
        store: PlaybackResumeStore = .shared,
        within budget: Duration = launchBudget
    ) async -> Bool {
        let open = await MainActor.run { Set(playing.keys) }
        let pending = store.pendingReports(server: server).filter { !open.contains($0.ratingKey) }
        guard !pending.isEmpty else { return true }
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask {
                var landed = true
                for point in pending {
                    guard !Task.isCancelled else { return false }
                    if !(await send(point, api: api, store: store)) { landed = false }
                }
                return landed
            }
            group.addTask {
                try? await Task.sleep(for: budget)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
    }

    /// Tells the server where `point` was, unless the server is already further along. Returns whether the server holds it now.
    @discardableResult
    private static func send(_ point: ResumePoint, api: APIClient, store: PlaybackResumeStore) async -> Bool {
        guard !Task.isCancelled else { return false }
        do {
            let container = try await api.requestContainer(.metadata(ratingKey: point.ratingKey))
            let item = container.Metadata?.first
            let viewedAt = item?.lastViewedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) }
            guard ResumeFlushRule.shouldSend(
                point: point,
                serverOffsetSecs: item?.positionSecs ?? 0,
                serverViewedAt: viewedAt,
                serverWatched: item?.isWatched ?? false
            ) else {
                store.recordReport(server: point.server, ratingKey: point.ratingKey, positionSecs: point.reportSecs)
                return true
            }
            try await api.requestVoid(.timeline(
                ratingKey: point.ratingKey,
                state: "stopped",
                timeMs: Int(point.reportSecs * 1000),
                durationMs: Int(point.durationSecs * 1000)
            ))
            store.recordReport(server: point.server, ratingKey: point.ratingKey, positionSecs: point.reportSecs)
            await RecentPlayback.shared.landed(point.ratingKey)
            await ServerStateSync.shared.post(.titles([point.ratingKey]))
            MidgarLog.notice("Reported the saved position of \(point.ratingKey) to the server: \(Int(point.reportSecs)) s finished=\(point.finished)", category: .playback)
            return true
        } catch {
            MidgarLog.error("Reporting the saved position of \(point.ratingKey) failed: \(error.localizedDescription)", category: .playback)
            return false
        }
    }
}
