import CrucibleCore
import Foundation
import Network
import os

/// A tiny loopback HTTP server that serves downloaded HLS assets to AVPlayer. AVPlayer does not
/// reliably play a local `file://` HLS playlist (Apple's only sanctioned offline-HLS path is
/// `.movpkg`, which Plex's on-demand transcode breaks), but it plays HTTP HLS perfectly — so offline
/// playback points at `http://127.0.0.1:<port>/<ratingKey>/index.m3u8`, served from the on-disk
/// segment folder. A title's own file (`DownloadedFile`) is served the same way under its name, read
/// out of its pieces. Bound to the loopback interface, so nothing off-device can reach it.
final class LocalMediaServer: @unchecked Sendable {
    static let shared = LocalMediaServer()
    private static let log = Logger(subsystem: "com.guitaripod.crucible", category: "downloads")

    private let queue = DispatchQueue(label: "com.guitaripod.crucible.mediaserver")
    private var listener: NWListener?
    private let portValue = OSAllocatedUnfairLock<UInt16>(initialState: 0)

    var port: UInt16 { portValue.withLock { $0 } }

    func start() {
        queue.async { [weak self] in self?.startOnQueue() }
    }

    private func startOnQueue() {
        guard listener == nil else { return }
        let parameters = NWParameters.tcp
        parameters.requiredInterfaceType = .loopback
        parameters.allowLocalEndpointReuse = true
        guard let listener = try? NWListener(using: parameters) else {
            Self.log.error("Local media server failed to create listener")
            return
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if let port = listener.port?.rawValue {
                    self.portValue.withLock { $0 = port }
                    Self.log.notice("Local media server ready on port \(port)")
                }
            case .failed, .cancelled:
                Self.log.error("Local media server \(String(describing: state), privacy: .public); resetting")
                self.listener?.cancel()
                self.listener = nil
                self.portValue.withLock { $0 = 0 }
            default:
                break
            }
        }
        listener.start(queue: queue)
        self.listener = listener
    }

    /// Briefly blocks until the listener is bound (it usually already is — started at app launch).
    @discardableResult
    func awaitReady(timeout: TimeInterval) -> Bool {
        if port != 0 { return true }
        start()
        let deadline = Date().addingTimeInterval(timeout)
        while port == 0, Date() < deadline {
            Thread.sleep(forTimeInterval: 0.02)
        }
        return port != 0
    }

    /// Where the file of that `name` in the title's folder is served.
    func address(of name: String, ratingKey: String) -> URL? {
        let port = port
        guard port != 0 else { return nil }
        return URL(string: "http://127.0.0.1:\(port)/\(ratingKey)/\(name)")
    }

    // MARK: - Connection handling

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { connection.cancel(); return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if let headerEnd = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let headerData = buffer.subdata(in: buffer.startIndex..<headerEnd.lowerBound)
                self.respond(connection, header: String(decoding: headerData, as: UTF8.self))
            } else if error != nil || isComplete || buffer.count > 64 * 1024 {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    private func respond(_ connection: NWConnection, header: String) {
        let lines = header.components(separatedBy: "\r\n")
        let requestLine = lines.first?.split(separator: " ") ?? []
        guard requestLine.count >= 2, requestLine[0] == "GET",
              let path = String(requestLine[1]).removingPercentEncoding else {
            send(connection, status: 400)
            return
        }
        let components = path.split(separator: "/").map(String.init)
        guard components.count == 2, !components.contains(".."), !components.contains("") else {
            send(connection, status: 404)
            return
        }
        let rangeLine = lines.first { $0.lowercased().hasPrefix("range:") }
        if components[1].hasPrefix(DownloadedFile.stem), let file = DownloadPaths.file(ratingKey: components[0]), file.name == components[1] {
            send(connection, file, in: components[0], range: rangeLine.flatMap { parseRange($0, total: Int(file.bytes)) })
            return
        }
        let fileURL = DownloadPaths.directory
            .appendingPathComponent(components[0])
            .appendingPathComponent(components[1])
        guard let file = try? Data(contentsOf: fileURL, options: .mappedIfSafe) else {
            send(connection, status: 404)
            return
        }
        let data = components[1].hasSuffix(".m3u8") ? HLSDownloader.repaired(file) : file

        let contentType: String
        if components[1].hasSuffix(".m3u8") { contentType = "application/vnd.apple.mpegurl" }
        else if components[1].hasSuffix(".ts") { contentType = "video/mp2t" }
        else if components[1].hasSuffix(".mp4") || components[1].hasSuffix(".m4s") { contentType = "video/mp4" }
        else { contentType = "application/octet-stream" }

        if let rangeLine, let range = parseRange(rangeLine, total: data.count) {
            var headers = "HTTP/1.1 206 Partial Content\r\n"
            headers += "Content-Type: \(contentType)\r\n"
            headers += "Content-Range: bytes \(range.lowerBound)-\(range.upperBound - 1)/\(data.count)\r\n"
            headers += "Content-Length: \(range.count)\r\n"
            headers += "Accept-Ranges: bytes\r\nConnection: close\r\n\r\n"
            send(connection, headers: headers, body: data.subdata(in: range))
        } else {
            var headers = "HTTP/1.1 200 OK\r\n"
            headers += "Content-Type: \(contentType)\r\n"
            headers += "Content-Length: \(data.count)\r\n"
            headers += "Accept-Ranges: bytes\r\nConnection: close\r\n\r\n"
            send(connection, headers: headers, body: data)
        }
    }

    private func parseRange(_ line: String, total: Int) -> Range<Int>? {
        guard let eq = line.firstIndex(of: "="), total > 0 else { return nil }
        let spec = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
        let bounds = spec.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard let first = bounds.first else { return nil }
        let start = Int(first) ?? 0
        let end = (bounds.count > 1 ? Int(bounds[1]) : nil) ?? (total - 1)
        let lower = max(0, start)
        let upper = min(total - 1, end)
        guard lower <= upper else { return nil }
        return lower..<(upper + 1)
    }

    private static let handful: Int64 = 1 << 20

    /// Sends a title's own file, or a part of it, out of its pieces, a handful of bytes each time the reader has taken the last. A player
    /// asks for all there is from a place on and hangs up when it has enough.
    private func send(_ connection: NWConnection, _ file: DownloadedFile, in folder: String, range: Range<Int>?) {
        let wanted = range.map { Int64($0.lowerBound)..<Int64($0.upperBound) } ?? 0..<file.bytes
        var headers = range == nil ? "HTTP/1.1 200 OK\r\n" : "HTTP/1.1 206 Partial Content\r\nContent-Range: bytes \(wanted.lowerBound)-\(wanted.upperBound - 1)/\(file.bytes)\r\n"
        headers += "Content-Type: \(Self.kind(of: file.name))\r\nContent-Length: \(wanted.count)\r\nAccept-Ranges: bytes\r\nConnection: close\r\n\r\n"
        let folder = DownloadPaths.assetDir(ratingKey: folder)
        connection.send(content: Data(headers.utf8), completion: .contentProcessed { [weak self] error in
            guard error == nil else { return connection.cancel() }
            self?.sendOn(connection, file.stretches(of: wanted)[...], in: folder, reading: nil)
        })
    }

    private func sendOn(_ connection: NWConnection, _ stretches: ArraySlice<DownloadedFile.Stretch>, in folder: URL, reading: FileHandle?) {
        guard let next = stretches.first, let piece = reading ?? (try? FileHandle(forReadingFrom: folder.appendingPathComponent(next.piece))),
              (try? piece.seek(toOffset: UInt64(next.bytes.lowerBound))) != nil,
              let data = try? piece.read(upToCount: Int(min(Int64(next.bytes.count), Self.handful))), !data.isEmpty else { return connection.cancel() }
        let reached = next.bytes.lowerBound + Int64(data.count)
        let isThrough = reached >= next.bytes.upperBound
        let rest = stretches.dropFirst()
        let left = isThrough ? rest : [DownloadedFile.Stretch(piece: next.piece, bytes: reached..<next.bytes.upperBound)] + rest
        connection.send(content: data, completion: .contentProcessed { [weak self] error in
            guard error == nil, !left.isEmpty else { return connection.cancel() }
            self?.sendOn(connection, left, in: folder, reading: isThrough ? nil : piece)
        })
    }

    private static func kind(of name: String) -> String {
        switch name.split(separator: ".").last {
        case "mp4", "m4v": "video/mp4"
        case "mov": "video/quicktime"
        case "ts", "mpegts", "m2ts": "video/mp2t"
        default: "application/octet-stream"
        }
    }

    private func send(_ connection: NWConnection, status: Int) {
        let message = "HTTP/1.1 \(status) \r\nContent-Length: 0\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(message.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    private func send(_ connection: NWConnection, headers: String, body: Data) {
        connection.send(content: Data(headers.utf8), completion: .contentProcessed { _ in
            connection.send(content: body, completion: .contentProcessed { _ in connection.cancel() })
        })
    }
}
