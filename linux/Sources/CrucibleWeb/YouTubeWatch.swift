import Foundation

/// One of the two reports the site's own player sends while a video plays, which is how the account's history learns what
/// was watched and where the viewer stopped.
package enum YouTubeWatchPing: Codable, Sendable, Equatable {
    /// A stretch of the video, in seconds from its start.
    package struct Span: Codable, Sendable, Equatable {
        package var start: Double
        package var end: Double

        package init(start: Double, end: Double) {
            self.start = start
            self.end = end
        }

        package var length: Double { max(end - start, 0) }
    }

    /// The video began playing at `at`, which puts it in the account's history.
    case playback(at: Double)
    /// The stretches played since the last report and where the playhead is, which the account keeps as where to resume.
    case watchtime(spans: [Span], at: Double)
}

/// The addresses the site's player reports to for one video, and when it does.
package struct YouTubeWatchTracking: Sendable, Equatable {
    /// When the player reports a watch's progress: seconds after the video began for the first reports, then every
    /// `interval` seconds.
    package struct Schedule: Sendable, Equatable {
        package var times: [TimeInterval]
        package var interval: TimeInterval

        package static let standard = Schedule(times: [10, 20, 30], interval: 40)
    }

    package let playback: URL
    package let watchtime: URL
    package let schedule: Schedule

    /// Reads the tracking out of a `player` answer for a video: a signed-out account has none to give, and nor does a
    /// video the site will not play for it.
    package init(player data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw YouTubeError.unreadable }
        let context = (root["responseContext"] as? [String: Any])?["mainAppWebResponseContext"] as? [String: Any]
        if context?["loggedOut"] as? Bool == true { throw YouTubeError.signedOut }
        guard let tracking = root["playbackTracking"] as? [String: Any],
              let playback = Self.address(tracking["videostatsPlaybackUrl"]), let watchtime = Self.address(tracking["videostatsWatchtimeUrl"]) else {
            throw YouTubeError.unavailable
        }
        self.playback = playback
        self.watchtime = watchtime
        let times = (tracking["videostatsScheduledFlushWalltimeSeconds"] as? [Any])?.compactMap(Self.number).filter { $0 > 0 }
        schedule = Schedule(times: times.flatMap { $0.isEmpty ? nil : $0 } ?? Schedule.standard.times,
                            interval: Self.number(tracking["videostatsDefaultFlushIntervalSeconds"]).flatMap { $0 > 0 ? $0 : nil } ?? Schedule.standard.interval)
    }

    private static func address(_ value: Any?) -> URL? {
        ((value as? [String: Any])?["baseUrl"] as? String).flatMap(URL.init(string:))
    }

    private static func number(_ value: Any?) -> Double? {
        if let number = value as? Double { return number }
        if let text = value as? String { return Double(text) }
        return nil
    }

    /// The address that sends `ping` for the playback named `cpn`: the player's own address with what the report says put
    /// in place of whatever the address held of it, and everything else of it kept as it was given.
    package func url(for ping: YouTubeWatchPing, cpn: String) -> URL {
        var fields = [("ver", "2"), ("cpn", cpn), ("el", "detailpage")]
        let base: URL
        switch ping {
        case .playback(let position):
            base = playback
            fields.append(("cmt", Self.seconds(position)))
        case .watchtime(let spans, let position):
            base = watchtime
            fields.append(("cmt", Self.seconds(position)))
            fields.append(("st", spans.map { Self.seconds($0.start) }.joined(separator: ",")))
            fields.append(("et", spans.map { Self.seconds($0.end) }.joined(separator: ",")))
        }
        guard var components = URLComponents(url: base, resolvingAgainstBaseURL: false) else { return base }
        let replaced = Set(fields.map(\.0))
        components.percentEncodedQueryItems = (components.percentEncodedQueryItems ?? []).filter { !replaced.contains($0.name) }
            + fields.map { URLQueryItem(name: $0.0, value: $0.1) }
        return components.url ?? base
    }

    private static func seconds(_ value: Double) -> String {
        String(format: "%.3f", max(value, 0))
    }
}

/// What one viewing of a video has to report: the stretches watched, kept until the player's schedule says to send them,
/// and when it does, the pings that say so. It works on the playhead alone, so a pause says nothing and a seek begins a new
/// stretch.
package struct YouTubeWatchSession: Sendable {
    /// The most the playhead may move between two looks and still be playing on rather than seeking.
    private static let jump: Double = 3
    /// Less than this watched is not worth a report.
    private static let least: Double = 1
    /// The least time between two reports a pause may make.
    private static let settle: TimeInterval = 3

    /// The playback's nonce: every report of one viewing carries it.
    package let cpn: String
    private let began: Date
    private let origin: Double
    private var lastPing: Date
    private var sent = 0
    private var earlier: [YouTubeWatchPing.Span] = []
    private var current: YouTubeWatchPing.Span

    package init(startingAt position: Double = 0, now: Date = Date(), cpn: String = YouTubeWatchSession.makeNonce()) {
        self.cpn = cpn
        began = now
        lastPing = now
        origin = max(position, 0)
        current = YouTubeWatchPing.Span(start: max(position, 0), end: max(position, 0))
    }

    /// A sixteen character nonce from the alphabet the site's player draws on.
    package static func makeNonce() -> String {
        let alphabet = Array("abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_")
        return String((0..<16).map { _ in alphabet.randomElement()! })
    }

    /// Where a finished video's playhead is reported: just short of its end, as the site counts it fully watched there.
    package static func endPosition(duration: Double) -> Double {
        max(duration.rounded() - 1, 0)
    }

    /// The reports of a video taken as watched from its start to its end, for a clip that is judged watched without a viewing
    /// to follow, as a Short is.
    package static func completed(duration: Double, cpn: String = makeNonce()) -> (cpn: String, pings: [YouTubeWatchPing]) {
        let end = endPosition(duration: duration)
        return (cpn, [.playback(at: 0), .watchtime(spans: [.init(start: 0, end: end)], at: end)])
    }

    /// Takes where the playhead is.
    package mutating func observe(position: Double) {
        guard position >= 0 else { return }
        if abs(position - current.end) > Self.jump {
            if current.length > 0 { earlier.append(current) }
            current = YouTubeWatchPing.Span(start: position, end: position)
        } else {
            current.end = max(current.end, position)
        }
    }

    /// What is to be sent at `now`, if anything. `closing` is the viewer leaving, which sends what is left unreported even
    /// off the schedule, `pausing` the viewer stopping the picture, which does the same once a video has begun to be reported,
    /// so another device sees where they stopped at once, and `endsAt` the place a finished video's last stretch runs to.
    package mutating func pings(now: Date, closing: Bool, pausing: Bool = false, endsAt end: Double? = nil,
                                schedule: YouTubeWatchTracking.Schedule = .standard) -> [YouTubeWatchPing] {
        if let end { current.end = max(current.end, end) }
        let spans = (earlier + [current]).filter { $0.length > 0 }
        guard spans.reduce(0, { $0 + $1.length }) >= Self.least else { return [] }
        let first = schedule.times.first ?? Self.least
        let due: Bool
        if closing {
            due = sent > 0 || end != nil || now.timeIntervalSince(began) >= first
        } else if pausing, sent > 0, now.timeIntervalSince(lastPing) >= Self.settle {
            due = true
        } else if sent < schedule.times.count {
            due = now.timeIntervalSince(began) >= schedule.times[sent]
        } else {
            due = now.timeIntervalSince(lastPing) >= schedule.interval
        }
        guard due else { return [] }
        var report: [YouTubeWatchPing] = sent == 0 ? [.playback(at: origin)] : []
        report.append(.watchtime(spans: spans, at: current.end))
        sent += 1
        lastPing = now
        earlier = []
        current = YouTubeWatchPing.Span(start: current.end, end: current.end)
        return report
    }
}

/// The reports of one viewing that could not be sent, kept on disk until they can.
package struct YouTubeWatchBatch: Codable, Sendable, Equatable, Identifiable {
    package let id: String
    package let videoID: String
    package let cpn: String
    package var pings: [YouTubeWatchPing]
    package let queuedAt: Date

    package init(id: String = UUID().uuidString, videoID: String, cpn: String, pings: [YouTubeWatchPing], queuedAt: Date = Date()) {
        self.id = id
        self.videoID = videoID
        self.cpn = cpn
        self.pings = pings
        self.queuedAt = queuedAt
    }
}

/// The reports of finished viewings that have not reached the site yet, in a file of their own: a viewing is written down
/// before it is sent and struck out once the site took it, so a quit, a crash or a network that was down loses none of it. A
/// viewing older than a week is let go, since the site would put it in the history as watched now.
package final class YouTubeWatchOutbox: @unchecked Sendable {
    private static let life: TimeInterval = 7 * 24 * 3600
    private static let capacity = 200

    private let file: URL
    private let lock = NSLock()
    private var stored: [YouTubeWatchBatch]

    package init(file: URL, now: Date = Date()) {
        self.file = file
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let kept = (try? Data(contentsOf: file)).flatMap { try? decoder.decode([YouTubeWatchBatch].self, from: $0) } ?? []
        stored = kept.filter { now.timeIntervalSince($0.queuedAt) < Self.life }.suffix(Self.capacity)
    }

    package var batches: [YouTubeWatchBatch] { lock.withLock { stored } }

    package func add(_ batch: YouTubeWatchBatch) {
        lock.withLock {
            stored.removeAll { $0.id == batch.id }
            stored.append(batch)
            if stored.count > Self.capacity { stored.removeFirst(stored.count - Self.capacity) }
            write()
        }
    }

    package func remove(_ id: String) {
        lock.withLock {
            guard stored.contains(where: { $0.id == id }) else { return }
            stored.removeAll { $0.id == id }
            write()
        }
    }

    private func write() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(stored) else { return }
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: file, options: .atomic)
    }
}

/// The account's history, as the site's own player keeps it.
package struct YouTubeHistory: Sendable {
    private let client: YouTubeClient

    package init(cookies: YouTubeCookies) {
        client = YouTubeClient(cookies: cookies)
    }

    /// Where the site's player would report a watch of `videoID` to, as the signed-in account.
    package func tracking(videoID: String) async throws -> YouTubeWatchTracking {
        let data = try await client.call("player", ["videoId": videoID, "contentCheckOk": true, "racyCheckOk": true])
        return try YouTubeWatchTracking(player: data)
    }

    package func send(_ url: URL) async throws {
        try await client.ping(url)
    }

    /// A page of the account's watch history: the first, or the one `continuation` names.
    package func feed(continuation: String? = nil) async throws -> YouTubeHistoryFeed {
        let data = try await client.call("browse", continuation.map { ["continuation": $0] } ?? ["browseId": "FEhistory"])
        return try YouTubeHistoryFeed(data: data)
    }
}
