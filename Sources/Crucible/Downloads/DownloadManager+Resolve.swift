import CrucibleCore
import Foundation
import MidgarCore
import UIKit

extension DownloadManager {
    /// Resolving fetches the Plex plan + playlists over a foreground URLSession, which is suspended
    /// while the app is backgrounded. A background-task assertion buys ~30s so a hand-off between
    /// episodes (the resolve) can finish even when iOS woke us only for a background segment event.
    func performResolve(_ ratingKey: String, quality: DownloadQuality, refreshes: Int) async {
        var bgTask: UIBackgroundTaskIdentifier = .invalid
        let endAssertion = { if bgTask != .invalid { UIApplication.shared.endBackgroundTask(bgTask); bgTask = .invalid } }
        bgTask = UIApplication.shared.beginBackgroundTask(withName: "crucible.resolve.\(ratingKey)") { endAssertion() }
        defer { resolving.remove(ratingKey); endAssertion(); pumpQueue() }
        guard let cfg = config else { return }
        let api = APIClient(baseURL: cfg.baseURL, token: cfg.token)
        var plannedSessionID: String?
        do {
            let plan = try await DownloadResolver.plan(api: api, ratingKey: ratingKey, quality: quality)
            guard let idx = index(ratingKey), items[idx].state == .downloading else { return }
            plannedSessionID = plan.sessionID
            transcodeSessions[ratingKey] = plan.sessionID
            applyPlanMetadata(at: idx, plan: plan)
            if let posterPath = plan.posterPath ?? items[idx].plexThumbPath {
                fetchPoster(path: posterPath, ratingKey: ratingKey, baseURL: cfg.baseURL, token: cfg.token)
            }
            let (source, names) = try await open(plan, ratingKey: ratingKey)
            let onDisk = await HLSDownloader.segmentsOnDisk(names, ratingKey: ratingKey)
            guard let liveIdx = index(ratingKey), items[liveIdx].state == .downloading else {
                if let plannedSessionID { abandonTranscodeSession(plannedSessionID, ratingKey: ratingKey) }
                return
            }
            let token = UUID().uuidString
            jobs[ratingKey] = SegmentJob(source: source, names: names, onDisk: onDisk, token: token, refreshes: refreshes, leadIn: leadIn(plan, to: names, onDisk: onDisk))
            cancelInflight(ratingKey, scope: .excluding(token))
            resolveRetries[ratingKey] = nil
            MidgarLog.notice("Download \(refreshes == 0 ? "started" : "resumed") key=\(ratingKey) quality=\(quality.shortLabel) pieces=\(names.count) onDisk=\(onDisk.count)", category: .persistence)
            enqueueAllSegments(ratingKey)
        } catch {
            guard index(ratingKey) != nil else {
                if let plannedSessionID { abandonTranscodeSession(plannedSessionID, ratingKey: ratingKey) }
                return
            }
            handleResolveFailure(ratingKey, error: error)
        }
    }

    /// The piece to ask for and throw away before the first that is missing of `names`, where that is in the middle of a film Jellyfin passes
    /// on as it is: it begins such a stream with half a second that has no sound.
    private func leadIn(_ plan: DownloadResolver.Plan, to names: [String], onDisk: Set<String>) -> String? {
        guard case .converted(_, .some) = plan.source,
              let first = names.firstIndex(where: { !onDisk.contains(HLSDownloader.localName(for: $0)) }), first > 1 else { return nil }
        return names[first - 1]
    }

    /// Makes the title's folder ready and says what goes in it, and from where.
    private func open(_ plan: DownloadResolver.Plan, ratingKey: String) async throws -> (SegmentJob.Source, names: [String]) {
        switch plan.source {
        case .file(let file, let book):
            try DownloadPaths.begin(file, ratingKey: ratingKey)
            return (.file(file, book), file.names)
        case .converted(let url, let pieceFault):
            DownloadPaths.forgetFile(ratingKey: ratingKey)
            let resolved = try await HLSDownloader.resolve(masterURL: url, ratingKey: ratingKey, pieceFault: pieceFault)
            return (.stream(resolved.base), resolved.segments)
        }
    }

    /// A timeout/connectivity error during resolve is almost always the app being suspended mid
    /// hand-off, not a dead download — re-queue it rather than failing terminally. While backgrounded
    /// we simply wait for the next foreground entry; while active we retry a bounded number of times.
    private func handleResolveFailure(_ ratingKey: String, error: Error) {
        guard let idx = index(ratingKey), items[idx].state == .downloading else { return }
        jobs[ratingKey] = nil
        stopTranscodeSession(ratingKey)
        if isTransientNetworkError(error) {
            let backgrounded = UIApplication.shared.applicationState == .background
            if backgrounded {
                items[idx].state = .queued
                persist()
                emit(.changed)
                MidgarLog.notice("Resolve deferred (app backgrounded) key=\(ratingKey)", category: .persistence)
                return
            }
            let retries = (resolveRetries[ratingKey] ?? 0) + 1
            if retries <= Self.maxResolveRetries {
                resolveRetries[ratingKey] = retries
                items[idx].state = .queued
                persist()
                emit(.changed)
                MidgarLog.notice("Resolve retry \(retries)/\(Self.maxResolveRetries) key=\(ratingKey)", category: .persistence)
                scheduleResolveRetry()
                return
            }
        }
        resolveRetries[ratingKey] = nil
        failItem(ratingKey, message: error.localizedDescription)
    }

    private func isTransientNetworkError(_ error: Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        let transient: Set<URLError.Code> = [
            .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed,
            .networkConnectionLost, .notConnectedToInternet, .resourceUnavailable,
            .secureConnectionFailed, .internationalRoamingOff, .callIsActive, .dataNotAllowed,
        ]
        return transient.contains(urlError.code)
    }

    private func scheduleResolveRetry() {
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(3))
            self?.pumpQueue()
        }
    }

    private func applyPlanMetadata(at idx: Int, plan: DownloadResolver.Plan) {
        items[idx].estimatedBytes = plan.estimatedBytes
        items[idx].durationMs = plan.durationMs > 0 ? plan.durationMs : items[idx].durationMs
        items[idx].markers = plan.markers
        if items[idx].summary == nil { items[idx].summary = plan.summary }
        if items[idx].viewOffsetMs == 0 { items[idx].viewOffsetMs = plan.initialViewOffsetMs }
        persist()
    }
}
