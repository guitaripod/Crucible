import CrucibleCore
import Foundation
import MidgarCore
import os

/// Puts a server's list of pieces right, reading where the film's key pictures are when that takes them.
package enum PieceMender {
    /// A start waits for the key pictures, so a server that is slow to answer is not waited for.
    private static let patience: TimeInterval = 6
    /// The film read last. The player asks for a list more than once, and again after every change of its tracks.
    private static let last = OSAllocatedUnfairLock<(file: URL, keys: [Double])?>(initialState: nil)

    /// `playlist`, the server's list of pieces at `url`, without its `fault`.
    package static func mended(_ fault: PieceFault, in playlist: String, from url: URL) async -> String {
        switch fault {
        case .even: await exact(playlist, from: url)
        case .drifting: await steady(playlist, from: url)
        }
    }

    /// Stays as it is when the film's file does not say where its key pictures are.
    private static func exact(_ playlist: String, from url: URL) async -> String {
        guard let file = CutPlaylist.file(behind: url) else { return playlist }
        if let known = last.withLock({ $0 }), known.file == file { return CutPlaylist.exact(playlist, keys: known.keys) }
        let began = ContinuousClock.now
        do {
            guard let keys = try await KeyPictures.times(reader(of: file)) else { return playlist }
            last.withLock { $0 = (file, keys) }
            MidgarLog.info("Cut by \(keys.count) key pictures, found in \(Int((ContinuousClock.now - began) / .milliseconds(1))) ms", category: .playback)
            return CutPlaylist.exact(playlist, keys: keys)
        } catch {
            MidgarLog.error("No key pictures to cut by: \(error.localizedDescription)", category: .playback)
            return playlist
        }
    }

    /// Stays as it is when the server does not say in time, or knows of no key pictures.
    private static func steady(_ playlist: String, from url: URL) async -> String {
        guard let file = CutPlaylist.file(behind: url), let finest = CutPlaylist.finest(url) else { return playlist }
        if let known = last.withLock({ $0 }), known.file == file { return CutPlaylist.exact(playlist, keys: known.keys) }
        do {
            let (data, _) = try await HTTPSession.current.data(for: URLRequest(url: finest, timeoutInterval: patience))
            guard let keys = CutPlaylist.starts(of: String(decoding: data, as: UTF8.self)) else { return playlist }
            last.withLock { $0 = (file, keys) }
            return CutPlaylist.exact(playlist, keys: keys)
        } catch {
            MidgarLog.error("No list of the key pictures: \(error.localizedDescription)", category: .playback)
            return playlist
        }
    }

    /// A server that answers with the whole film is not listened to.
    private static func reader(of file: URL) -> KeyPictures.Reader {
        { place, count in
            var request = URLRequest(url: file, timeoutInterval: patience)
            request.setValue("bytes=\(place)-\(place + Int64(count) - 1)", forHTTPHeaderField: "Range")
            let (bytes, response) = try await HTTPSession.current.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 206 else {
                bytes.task.cancel()
                throw URLError(.badServerResponse)
            }
            var data = Data(capacity: count)
            for try await byte in bytes.prefix(count) { data.append(byte) }
            return data
        }
    }
}
