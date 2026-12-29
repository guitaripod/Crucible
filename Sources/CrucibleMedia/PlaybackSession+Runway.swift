import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

extension PlaybackSession {
    /// Has the server make the stretch before `target` when the viewer goes back towards the edge of what it has (`BackRunway`).
    func layRunway(before target: Double) {
        guard let playlist = runwayPlaylist() else { return }
        guard let place = runway.extend(for: target, isBeingMade: runwayTask != nil) else { return }
        lay { await $0.makeRunway(from: place, to: target, playlist: playlist) }
    }

    /// Has the stretch before the viewer made ahead of a first click back, once the picture has enough loaded to never notice.
    func keepRunway(behind absolute: Double) {
        guard runwayTask == nil, let player, player.timeControlStatus == .playing, let item = player.currentItem,
              lastLanding.map({ $0.duration(to: now()) > BackRunway.rest }) ?? true, let playlist = runwayPlaylist() else { return }
        let clock = item.currentTime().seconds
        guard let loaded = item.loadedRanges.first(where: { $0.contains(clock) }), let pace = item.deliveryPace,
              let place = runway.extendUnasked(behind: absolute, loaded: loaded.upperBound - clock, pace: pace) else { return }
        MidgarLog.info("Runway unasked from \(Int(place)) s: \(Int(loaded.upperBound - clock)) s loaded, arriving at \(Int(pace))x", category: .playback)
        lay { await $0.walkRunway(from: place, to: loaded.upperBound, playlist: playlist) }
    }

    /// The playlist of a stream a stretch can be made of, with `runway` counting for its item. Only for a picture the server
    /// repackages: one it has to encode is made too slowly to begin further away than asked.
    private func runwayPlaylist() -> URL? {
        guard let stream, !stream.isDirectPlay, request.offline == nil, !stream.isEncoded, tracker.clock == .itemTimeline,
              let item = player?.currentItem, let playlist = item.accessLog()?.events.last?.uri.flatMap(URL.init(string:)) else { return nil }
        if runwayItem != ObjectIdentifier(item) {
            runwayItem = ObjectIdentifier(item)
            runway = BackRunway(madeFrom: streamStart)
            segments = nil
        }
        return playlist
    }

    private func lay(_ make: @escaping @MainActor (PlaybackSession) async -> Void) {
        runwayTask?.cancel()
        runwayTask = Task { [weak self] in
            guard let self else { return }
            await make(self)
            guard !Task.isCancelled else { return }
            runwayTask = nil
            releaseHeldSeek()
        }
        if isSeekHeld { holdSeek() }
    }

    /// Asks for the segment at `place`, then for the one the viewer is going to until the server has it. The player waits for that
    /// (`holdSeek`): asked too early the server refuses it, and the player only tries again a second later.
    private func makeRunway(from place: Double, to target: Double, playlist: URL) async {
        let began = now()
        guard let timeline = await segmentTimeline(at: playlist), await Self.hasSegment(timeline.address(at: place), of: playlist) else { return }
        var ready = false
        while !ready, !Task.isCancelled, began.duration(to: now()) < BackRunway.patience {
            ready = await Self.hasSegment(timeline.address(at: seekChase.wanted?.playerTime ?? target), of: playlist)
            if !ready { try? await Task.sleep(for: .milliseconds(30)) }
        }
        guard ready else { return }
        MidgarLog.info("Runway from \(Int(place)) s before \(Int(target)) s in \(Int(began.duration(to: now()).seconds * 1000)) ms", category: .playback)
    }

    /// Asks for every segment from `place` to `end`, which the player has loaded, one after another. The server's converter stops a
    /// minute past the last segment asked for; left behind the viewer it would keep the player waiting for the next one ahead.
    /// Ends as soon as it has made where a click meanwhile goes to, for the player to take it from there.
    private func walkRunway(from place: Double, to end: Double, playlist: URL) async {
        let began = now()
        guard let timeline = await segmentTimeline(at: playlist), place < end else { return }
        for segment in timeline.segments(showing: place...end) {
            guard !Task.isCancelled, await Self.hasSegment(segment.address, of: playlist) else { return }
            if let wanted = seekChase.wanted, wanted.playerTime < segment.end || wanted.playerTime > end { return }
        }
        MidgarLog.info("Runway from \(Int(place)) s to \(Int(end)) s in \(Int(began.duration(to: now()).seconds * 1000)) ms", category: .playback)
    }

    private func segmentTimeline(at playlist: URL) async -> SegmentTimeline? {
        if let segments { return segments }
        guard let (data, _) = try? await HTTPSession.current.data(from: playlist) else { return nil }
        segments = SegmentTimeline(playlist: String(decoding: data, as: UTF8.self))
        return segments
    }

    /// Asks for the first byte of a segment, which the server answers once it has made it: the player fetches what it shows itself.
    /// A server that answers with the whole of it is hung up on.
    private static func hasSegment(_ address: String, of playlist: URL) async -> Bool {
        guard let url = URL(string: address, relativeTo: playlist) else { return false }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        guard let (bytes, response) = try? await HTTPSession.current.bytes(for: request) else { return false }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 206 else {
            bytes.task.cancel()
            return (200..<300).contains(status)
        }
        var first = bytes.makeAsyncIterator()
        return (try? await first.next()) != nil
    }
}

private extension AVPlayerItem {
    /// How many seconds of the title have arrived for each second spent fetching them; nil before anything has.
    var deliveryPace: Double? {
        let events = accessLog()?.events ?? []
        let spent = events.map(\.transferDuration).filter { $0 > 0 }.reduce(0, +)
        let arrived = events.map(\.segmentsDownloadedDuration).filter { $0 > 0 }.reduce(0, +)
        return spent > 0 ? arrived / spent : nil
    }
}
