import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

extension PlaybackSession {
    /// Has the server make the stretch before `target` when the viewer goes back towards the edge of what it has (`BackRunway`).
    func layRunway(before target: Double) {
        guard let playlist = runwayPlaylist(), let item = player?.currentItem else { return }
        let offset = streamOffset
        let loaded = item.loadedRanges.map { $0.lowerBound + offset...$0.upperBound + offset }
        guard let place = runway.extend(for: target, loaded: loaded, isBeingMade: runwayTask != nil) else { return }
        bufferOutdatedBy = target
        lay { await $0.makeRunway(from: place, to: target, playlist: playlist) }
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
            bufferOutdatedBy = nil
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
