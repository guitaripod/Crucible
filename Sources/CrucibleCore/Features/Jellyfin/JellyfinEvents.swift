import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MidgarCore
#if canImport(os)
import os
#endif

/// Reads what a Jellyfin or Emby server says on its WebSocket in the words the app hears a Plex server's news in.
enum JellyfinEventDecoder {
    /// A change to more titles than this is told as a change to everything, which is less to compare than their names.
    private static let mostNamed = 200

    /// What `message` says. `playing` is what this device plays: the server tells of its own progress too, with the season and the
    /// show it belongs to, and the player already knows.
    static func events(_ message: [String: Any], playing: Set<String>) -> [ServerEvent] {
        let data = message["Data"] as? [String: Any] ?? [:]
        switch message["MessageType"] as? String {
        case "UserDataChanged":
            let titles = (data["UserDataList"] as? [[String: Any]] ?? []).compactMap { ($0["ItemId"] as? String).map(name) }
            return titles.isEmpty || !playing.isDisjoint(with: titles) ? [] : [.watchState(ratingKeys: titles)]
        case "LibraryChanged": return libraryChange(data)
        case "RefreshProgress":
            guard let progress = (data["Progress"] as? String).flatMap(Double.init) else { return [] }
            return [.activity(type: "library.refresh.items", event: progress >= 100 ? "ended" : "updated", progress: Int(progress))]
        case "ScheduledTaskEnded": return [.activity(type: data["Key"] as? String, event: "ended", progress: 100)]
        case "SyncPlayCommand", "SyncPlayGroupUpdate": return SyncPlayNews.read(message, name: name).map { [.together($0)] } ?? []
        case "Playstate": return order(data).map { [.order($0)] } ?? []
        case "Play":
            let titles = (data["ItemIds"] as? [Any] ?? []).map { "\($0)" }
            let place = data["StartIndex"] as? Int ?? 0
            guard data["PlayCommand"] as? String == "PlayNow", titles.indices.contains(place) else { return [] }
            return [.order(.start(ratingKey: name(titles[place])))]
        default: return []
        }
    }

    private static func libraryChange(_ data: [String: Any]) -> [ServerEvent] {
        func names(_ list: String) -> [String] { (data[list] as? [String] ?? []).map(name) }
        let titles = Set(["ItemsAdded", "ItemsUpdated", "ItemsRemoved", "FoldersAddedTo", "FoldersRemovedFrom"].flatMap(names))
        guard titles.count <= mostNamed else { return [.library(sectionID: nil, ratingKey: nil)] }
        return names("CollectionFolders").map { .library(sectionID: String(JellyfinNumber.of($0)), ratingKey: nil) }
            + titles.sorted().map { .library(sectionID: nil, ratingKey: $0) }
    }

    private static func order(_ data: [String: Any]) -> PlayerOrder? {
        switch data["Command"] as? String {
        case "Stop": .stop
        case "Pause": .pause
        case "Unpause": .play
        case "PlayPause": .togglePause
        case "NextTrack": .next
        case "PreviousTrack": .previous
        case "Seek": JellyfinTime.milliseconds((data["SeekPositionTicks"] as? NSNumber)?.int64Value).map { .seek(to: Double($0) / 1000) }
        default: nil
        }
    }

    /// An id as the rest of the app writes it: Jellyfin puts dashes in some answers and none in others.
    private static func name(_ id: String) -> String { id.replacingOccurrences(of: "-", with: "").lowercased() }
}

/// One connection to a Jellyfin or Emby server's WebSocket, read until it ends. Jellyfin asks for a sign of life when it has heard none
/// for a while, and the answer is all that is ever said on it. Emby says nothing until it has news, so the line is known to stand, and
/// kept from being taken for a dead one, by a ping now and then.
enum JellyfinEventLine {
    private static let largestMessage = 16 << 20
    private static let betweenPings: Duration = .seconds(20)
    private static let betweenKnocks: Duration = .milliseconds(200)
    private static let stillHere = #"{"MessageType":"KeepAlive"}"#

    /// The request that opens the line to the server of `kind` at `address`; nil for an address no line can lead to. Emby looks for the
    /// proof in the address and nowhere else.
    static func request(to kind: ServerKind, at address: URL, token: String, deviceID: String) -> URLRequest? {
        let (path, query) = kind == .emby ? ("/embywebsocket", ["deviceId": deviceID, "api_key": token]) : ("/socket", ["deviceId": deviceID])
        guard let url = JellyfinServer.url(address, path, query), var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        parts.scheme = parts.scheme?.lowercased() == "https" ? "wss" : "ws"
        guard let line = parts.url else { return nil }
        var request = URLRequest(url: line, timeoutInterval: ServerEventStream.idleTimeout)
        request.setValue(JellyfinServer.authorization(token: token, deviceID: deviceID), forHTTPHeaderField: "Authorization")
        return request
    }

    /// Hears what the server says until the line ends. `opened` is run each time the line stands, and told whether that is the first time.
    static func listen(
        _ request: URLRequest,
        playing: @escaping @Sendable () async -> Set<String>,
        opened: @escaping @Sendable (_ isFirst: Bool) async -> Void,
        deliver: @escaping @Sendable (ServerEvent) async -> Void
    ) async -> ServerEventStream.Outcome {
        let started = ContinuousClock.now
        var end = await hold(request, playing: playing, opened: { await opened(true) }, deliver: deliver)
        while end == .overAPong, !Task.isCancelled { end = await hold(request, playing: playing, opened: { await opened(false) }, deliver: deliver) }
        return end == .refused ? .refused : .dropped(lasted: started.duration(to: .now))
    }

    private enum End {
        case refused, dropped
        /// Emby shows every fifty seconds that it is there, with an answer to no question, and Foundation on Linux hangs up at that. The
        /// line is opened again at once and nobody has to know.
        case overAPong
    }

    private static func hold(
        _ request: URLRequest,
        playing: @escaping @Sendable () async -> Set<String>,
        opened: @escaping @Sendable () async -> Void,
        deliver: @escaping @Sendable (ServerEvent) async -> Void
    ) async -> End {
        let line = HTTPSession.current.webSocketTask(with: request)
        line.maximumMessageSize = largestMessage
        let stands = OSAllocatedUnfairLock(initialState: false)
        let open: @Sendable () async -> Void = {
            guard !stands.withLock({ was in defer { was = true }; return was }) else { return }
            MidgarLog.notice("Server events connected", category: .networking)
            await opened()
        }
        await withTaskCancellationHandler {
            line.resume()
            let pulse = Task {
                while !Task.isCancelled {
                    line.sendPing { error in
                        if error == nil { Task { await open() } }
                    }
                    try? await Task.sleep(for: stands.withLock { $0 } ? betweenPings : betweenKnocks)
                }
            }
            defer { pulse.cancel() }
            do {
                var said = MessagePieces()
                while !Task.isCancelled {
                    guard let message = said.adding(try await line.receive()) else { continue }
                    await open()
                    if message["MessageType"] as? String == "ForceKeepAlive" {
                        try await line.send(.string(stillHere))
                        continue
                    }
                    for event in JellyfinEventDecoder.events(message, playing: await playing()) { await deliver(event) }
                }
            } catch {
                if !Task.isCancelled { MidgarLog.notice("Server events dropped: \(error.localizedDescription)", category: .networking) }
            }
        } onCancel: {
            line.cancel(with: .goingAway, reason: nil)
        }
        let isOverAPong = line.closeCode == .protocolError
        line.cancel(with: .goingAway, reason: nil)
        guard !stands.withLock({ $0 }) else { return isOverAPong ? .overAPong : .dropped }
        return (line.response as? HTTPURLResponse).map { ServerEventStream.isRefusal($0.statusCode) } == true ? .refused : .dropped
    }
}

/// Puts a message together again that came in pieces, as Linux hands over anything longer than its buffer.
struct MessagePieces {
    private static let mostKept = 32 << 20
    private var kept = Data()

    /// The message `piece` is or completes; nil while more of it is to come.
    mutating func adding(_ piece: URLSessionWebSocketTask.Message) -> [String: Any]? {
        let new = switch piece {
        case .string(let text): Data(text.utf8)
        case .data(let data): data
        @unknown default: Data()
        }
        if let whole = Self.read(new) {
            kept.removeAll()
            return whole
        }
        kept.append(new)
        guard let whole = Self.read(kept) else {
            if kept.count > Self.mostKept { kept.removeAll() }
            return nil
        }
        kept.removeAll()
        return whole
    }

    private static func read(_ data: Data) -> [String: Any]? {
        guard data.last == UInt8(ascii: "}") else { return nil }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }
}
