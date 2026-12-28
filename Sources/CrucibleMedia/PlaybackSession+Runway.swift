import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

extension PlaybackSession {
    /// Has the server make the stretch before `target` when the viewer goes back towards the edge of what it has (`BackRunway`).
    /// Only for a picture the server repackages: one it has to encode is made too slowly to begin further away than asked.
    func layRunway(before target: Double) {
        guard let stream, !stream.isDirectPlay, request.offline == nil, !stream.isEncoded, tracker.clock == .itemTimeline,
              let item = player?.currentItem, let playlist = item.accessLog()?.events.last?.uri.flatMap(URL.init(string:)) else { return }
        if runwayItem != ObjectIdentifier(item) {
            runwayItem = ObjectIdentifier(item)
            runway = BackRunway(madeFrom: streamStart)
            segments = nil
        }
        guard let place = runway.extend(for: target, isBeingMade: runwayTask != nil) else { return }
        runwayTask?.cancel()
        runwayTask = Task { [weak self] in
            await self?.makeRunway(from: place, to: target, playlist: playlist)
            guard !Task.isCancelled, let self else { return }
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
            ready = await Self.hasSegment(timeline.address(at: seekChase.waiting?.playerTime ?? target), of: playlist)
            if !ready { try? await Task.sleep(for: .milliseconds(30)) }
        }
        guard ready else { return }
        MidgarLog.info("Runway from \(Int(place)) s for a move back to \(Int(target)) s in \(Int(began.duration(to: now()).seconds * 1000)) ms", category: .playback)
    }

    private func segmentTimeline(at playlist: URL) async -> SegmentTimeline? {
        if let segments { return segments }
        guard let (data, _) = try? await HTTPSession.current.data(from: playlist) else { return nil }
        segments = SegmentTimeline(playlist: String(decoding: data, as: UTF8.self))
        return segments
    }

    /// Asks for a segment and lets go of it once the server has it: the player fetches what it shows itself.
    private static func hasSegment(_ address: String, of playlist: URL) async -> Bool {
        guard let url = URL(string: address, relativeTo: playlist) else { return false }
        var request = URLRequest(url: url, timeoutInterval: 5)
        request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
        guard let (bytes, response) = try? await HTTPSession.current.bytes(for: request) else { return false }
        bytes.task.cancel()
        return (response as? HTTPURLResponse).map { (200..<300).contains($0.statusCode) } ?? false
    }
}
