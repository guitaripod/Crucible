import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

/// Gives the player the playlists and the subtitle text of a stream as `SubtitledPlaylist` puts them right. The player takes a playlist from
/// here as it is, and text only as an address, so text is handed over as one that holds it whole. A playlist the server does not give is
/// left to the player to ask for itself, so it meets the failure as it does on any other stream.
///
/// The player shows no picture while it waits for text, and a server that has yet to read a subtitle out of a large file takes minutes. Text
/// that is long in coming is left out, and the server goes on reading, so the next piece finds it ready.
final class SubtitledStreamLoader: NSObject, AVAssetResourceLoaderDelegate, @unchecked Sendable {
    private static let shared = SubtitledStreamLoader()
    private static let patience: TimeInterval = 1.5

    private let queue = DispatchQueue(label: "com.guitaripod.crucible.subtitled-stream")
    /// What is being asked of the server, by the player's own request; touched on `queue` alone.
    private var tasks: [ObjectIdentifier: URLSessionDataTask] = [:]

    /// The stream at `url`, its playlists and subtitles led through here, and the list of its pieces too where that has a `fault`.
    static func asset(_ url: URL, fault: PieceFault? = nil) -> AVURLAsset {
        guard let address = SubtitledPlaylist.address(of: url, fault: fault) else { return AVURLAsset(url: url) }
        let asset = AVURLAsset(url: address)
        asset.resourceLoader.setDelegate(shared, queue: shared.queue)
        return asset
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, shouldWaitForLoadingOfRequestedResource request: AVAssetResourceLoadingRequest) -> Bool {
        guard let address = request.request.url, let url = SubtitledPlaylist.server(of: address) else { return false }
        let fault = SubtitledPlaylist.fault(of: address)
        let key = ObjectIdentifier(request)
        nonisolated(unsafe) let request = request
        let task = HTTPSession.current.dataTask(with: url) { [weak self] data, response, error in
            self?.queue.async {
                guard self?.tasks.removeValue(forKey: key) != nil, !request.isCancelled else { return }
                let status = (response as? HTTPURLResponse)?.statusCode ?? 0
                guard let data, status == 200 else {
                    MidgarLog.error("Subtitled stream: \(url.lastPathComponent) answered \(status) \(error?.localizedDescription ?? "")", category: .playback)
                    return Self.send(request, to: url)
                }
                guard let fault, url.lastPathComponent == "main.m3u8" else { return Self.answer(request, with: SubtitledPlaylist.answer(data, from: url, fault: fault)) }
                self?.mend(fault, in: data, from: url, for: request)
            }
        }
        tasks[key] = task
        task.resume()
        if url.pathExtension == "vtt" {
            queue.asyncAfter(deadline: .now() + Self.patience) { [weak self] in
                guard self?.tasks[key] === task, !request.isCancelled else { return }
                self?.tasks.removeValue(forKey: key)
                MidgarLog.notice("Subtitled stream: text is long in coming, the picture goes on", category: .playback)
                Self.answer(request, with: SubtitledPlaylist.silence)
            }
        }
        return true
    }

    func resourceLoader(_ loader: AVAssetResourceLoader, didCancel request: AVAssetResourceLoadingRequest) {
        tasks.removeValue(forKey: ObjectIdentifier(request))?.cancel()
    }

    private func mend(_ fault: PieceFault, in data: Data, from url: URL, for request: AVAssetResourceLoadingRequest) {
        nonisolated(unsafe) let request = request
        Task { [queue] in
            let playlist = await PieceMender.mended(fault, in: String(decoding: data, as: UTF8.self), from: url)
            queue.async {
                guard !request.isCancelled else { return }
                Self.answer(request, with: SubtitledPlaylist.answer(Data(playlist.utf8), from: url, fault: fault))
            }
        }
    }

    private static func answer(_ request: AVAssetResourceLoadingRequest, with answer: SubtitledPlaylist.Answer) {
        switch answer {
        case .text(let text):
            guard let address = URL(string: "data:text/vtt;base64,\(Data(text.utf8).base64EncodedString())") else { return request.finishLoading() }
            send(request, to: address)
        case .playlist(let playlist):
            let data = Data(playlist.utf8)
            request.contentInformationRequest?.contentType = "application/x-mpegURL"
            request.contentInformationRequest?.contentLength = Int64(data.count)
            if let asked = request.dataRequest {
                let start = min(Int(asked.requestedOffset), data.count)
                asked.respond(with: asked.requestsAllDataToEndOfResource ? data[start...] : data[start..<min(start + asked.requestedLength, data.count)])
            }
            request.finishLoading()
        }
    }

    private static func send(_ request: AVAssetResourceLoadingRequest, to address: URL) {
        request.redirect = URLRequest(url: address)
        request.response = request.request.url.flatMap { HTTPURLResponse(url: $0, statusCode: 302, httpVersion: nil, headerFields: ["Location": address.absoluteString]) }
        request.finishLoading()
    }
}
