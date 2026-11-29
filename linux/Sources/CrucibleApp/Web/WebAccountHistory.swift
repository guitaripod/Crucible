import CrucibleWeb
import Foundation
import MidgarCore

/// Keeps the signed-in account's own watch history on its site up to date with what the viewer watches here, when they
/// asked for that: every video they watch is reported as the site's own player would, a few seconds in, then as it goes and
/// when they leave, so it shows in the history with the place they stopped at. What could not be sent stays on disk and goes
/// when it can.
@MainActor
final class WebAccountHistory {
    private let outbox: YouTubeWatchOutbox
    private let cookies: (Bool) async throws -> YouTubeCookies
    private var active: Set<String> = []
    private var waitingUntil: Date?
    private var retryTask: Task<Void, Never>?

    /// How long a send waits after one failed, and after the account was found signed out.
    private static let pause: TimeInterval = 90
    private static let signedOutPause: TimeInterval = 30 * 60

    init(outbox: YouTubeWatchOutbox, cookies: @escaping (Bool) async throws -> YouTubeCookies) {
        self.outbox = outbox
        self.cookies = cookies
    }

    /// Whether the viewer asked for their watching to be noted on the site and a browser signed in to it is set.
    var isEnabled: Bool { WebSettings.marksWatched && WebSettings.cookiesBrowser != nil && WebService.shared.isAvailable }

    /// Whether a send may be tried now: after one failed, the next waits a while, so a network that is down or cookies that
    /// cannot be read are not asked again every few seconds.
    var isReady: Bool { waitingUntil.map { Date() >= $0 } ?? true }

    /// Holds sends back for `delay`, and sends what was kept once it has passed.
    func backOff(for delay: TimeInterval = pause) {
        waitingUntil = Date().addingTimeInterval(delay)
        retryTask?.cancel()
        retryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.sendKept()
        }
    }

    /// The report of a viewing of `entry` that begins at `position`, or nil when it is not a YouTube video, is live, or the
    /// viewer did not ask for it.
    func report(of entry: WebEntry, startingAt position: Double) -> WebWatchReport? {
        guard isEnabled, !entry.isLive, let id = WebLink.youTubeVideoID(in: entry.url) else { return nil }
        return WebWatchReport(history: self, videoID: id, session: YouTubeWatchSession(startingAt: position))
    }

    /// Notes a clip as watched from its start to its end, as for a Short that was watched most of the way.
    func noteWatched(_ entry: WebEntry, duration: Double) {
        guard isEnabled, !entry.isLive, duration > 0, let id = WebLink.youTubeVideoID(in: entry.url) else { return }
        let completed = YouTubeWatchSession.completed(duration: duration)
        submit(YouTubeWatchBatch(videoID: id, cpn: completed.cpn, pings: completed.pings))
    }

    /// Writes a viewing down, and sends it unless a send is held back, in which case it goes when that ends.
    func submit(_ batch: YouTubeWatchBatch) {
        outbox.add(batch)
        send(batch)
    }

    /// Takes a viewing off the disk once the site has it or will never take it, and lets the ones that waited go.
    func settle(_ id: String, sent: Bool) {
        active.remove(id)
        guard sent else { return }
        outbox.remove(id)
        sendKept()
    }

    /// Sends the viewings kept from before, a little after the app opened.
    func resume() {
        guard !outbox.batches.isEmpty else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            self?.sendKept()
        }
    }

    private func sendKept() {
        guard isEnabled else { return }
        for batch in outbox.batches { send(batch) }
    }

    private func send(_ batch: YouTubeWatchBatch) {
        guard isReady, !active.contains(batch.id) else { return }
        active.insert(batch.id)
        WebWatchReport(history: self, batch: batch).run()
    }

    func tracking(for videoID: String) async throws -> YouTubeWatchTracking {
        guard isEnabled else { throw YouTubeError.unavailable }
        do {
            return try await YouTubeHistory(cookies: cookies(false)).tracking(videoID: videoID)
        } catch YouTubeError.signedOut {
            return try await YouTubeHistory(cookies: cookies(true)).tracking(videoID: videoID)
        }
    }

    func send(_ url: URL) async throws {
        guard isEnabled else { throw YouTubeError.unavailable }
        try await YouTubeHistory(cookies: cookies(false)).send(url)
    }
}

/// The reports of one viewing of a video, sent in order as they fall due. A failed send stays at the head of the line for
/// the next try; the site refusing the video (private, removed, behind an age check) ends it.
@MainActor
final class WebWatchReport {
    private let history: WebAccountHistory
    private let videoID: String
    private let cpn: String
    private var session: YouTubeWatchSession?
    private var tracking: YouTubeWatchTracking?
    private var queue: [YouTubeWatchPing] = []
    private let batchID: String?
    private var isSending = false

    /// A viewing in progress.
    init(history: WebAccountHistory, videoID: String, session: YouTubeWatchSession) {
        self.history = history
        self.videoID = videoID
        self.session = session
        cpn = session.cpn
        batchID = nil
    }

    /// A viewing that is over, whose reports were written down.
    init(history: WebAccountHistory, batch: YouTubeWatchBatch) {
        self.history = history
        videoID = batch.videoID
        cpn = batch.cpn
        queue = batch.pings
        batchID = batch.id
    }

    /// Takes where the playhead is, and sends what the player's schedule says is due, and what is left when the viewer pauses.
    func observe(position: Double, isPaused: Bool = false) {
        guard session != nil else { return }
        session?.observe(position: position)
        queue += session?.pings(now: Date(), closing: false, pausing: isPaused, schedule: tracking?.schedule ?? .standard) ?? []
        if history.isReady { run() }
    }

    /// The viewer leaves: what is left is written down and sent, and a video watched to its end is reported as watched
    /// whole.
    func finish(position: Double, duration: Double) {
        guard var closing = session else { return }
        session = nil
        closing.observe(position: position)
        let finished = WebLibrary.isFinished(position: position, duration: duration)
        queue += closing.pings(now: Date(), closing: true, endsAt: finished ? YouTubeWatchSession.endPosition(duration: duration) : nil,
                               schedule: tracking?.schedule ?? .standard)
        guard !queue.isEmpty else { return }
        history.submit(YouTubeWatchBatch(videoID: videoID, cpn: cpn, pings: queue))
        queue = []
    }

    /// Sends the line until it is empty, unless it is being sent already.
    func run() {
        guard !isSending, !queue.isEmpty else { return }
        isSending = true
        Task {
            let sent = await drain()
            isSending = false
            if let batchID { history.settle(batchID, sent: sent) }
        }
    }

    /// False when a send failed and the rest waits.
    private func drain() async -> Bool {
        while let ping = queue.first {
            do {
                let tracking = try await currentTracking()
                try await history.send(tracking.url(for: ping, cpn: cpn))
                if !queue.isEmpty { queue.removeFirst() }
            } catch YouTubeError.unavailable {
                MidgarLog.notice("A web video cannot be noted in the account's history: the site gave it no tracking", category: .playback)
                queue = []
            } catch YouTubeError.signedOut {
                MidgarLog.notice("The account's history cannot be reached: the browser is not signed in", category: .playback)
                tracking = nil
                history.backOff(for: 30 * 60)
                return false
            } catch {
                MidgarLog.notice("Noting a web video in the account's history failed: \(error)", category: .playback)
                tracking = nil
                history.backOff()
                return false
            }
        }
        return true
    }

    private func currentTracking() async throws -> YouTubeWatchTracking {
        if let tracking { return tracking }
        let fetched = try await history.tracking(for: videoID)
        tracking = fetched
        return fetched
    }
}
