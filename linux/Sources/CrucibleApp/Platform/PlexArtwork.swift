import CrucibleCore
import CrucibleUI
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Kiln
import MidgarCore

/// Artwork from the servers, sized by them for where it is drawn: posters up to 720 pixels wide and backdrops up to the screen,
/// as `TVImagePipeline` caps them.
@MainActor
final class PlexArtworkPipeline: ArtworkPipeline {
    private let book: ServerAddressBook

    init(baseURL: URL) {
        book = ServerAddressBook(baseURL: baseURL, token: "")
    }

    func isCovered(path: String) -> Bool { CoveredPicture.resolve(path).isCovered }

    func url(path marked: String, kind: CrucibleUI.ArtworkKind, pixelWidth: Int) -> URL? {
        let path = CoveredPicture.resolve(marked).path
        if path.hasPrefix("http://") || path.hasPrefix("https://") { return URL(string: path) }
        let ceiling = switch kind {
        case .poster: 720
        case .icon: 256
        case .backdrop, .logo: 3840
        }
        let width = max(64, min(pixelWidth, ceiling))
        let height = switch kind {
        case .poster: Int(Double(width) * 1.5)
        case .icon: width
        case .backdrop: Int(Double(width) * 0.5625)
        case .logo: width / 2
        }
        return book.picture(path, width: width, height: height, keepsClear: kind == .logo)
    }

    /// Fetches artwork, with the headers of the server it is on (the token travels as a header, never in the cached URL).
    /// A picture from the web (`WebArtwork`) is fetched apart, without them.
    static func fetcher(token: String) -> ImageStore.Fetch {
        { url in
            if WebArtwork.isWeb(url) { return try await WebArtwork.fetch(url) }
            var request = URLRequest(url: url)
            request.timeoutInterval = 12
            if isServerArtwork(url) {
                for (key, value) in ServerAddressBook.headers(for: url, token: token) { request.setValue(value, forHTTPHeaderField: key) }
            }
            let (data, response) = try await HTTPSession.current.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else { throw URLError(.badServerResponse) }
            return data
        }
    }

    /// Whether `url` is a Plex server's own artwork (its photo transcoder or a library image), the only images that carry a
    /// token: a Jellyfin server asks for none, and Seerr's image proxy, TMDB, plex.tv and every other host never see one.
    nonisolated static func isServerArtwork(_ url: URL) -> Bool {
        guard let host = url.host, !host.hasSuffix("plex.tv"), !host.hasSuffix("image.tmdb.org") else { return false }
        return url.path.hasPrefix("/photo/") || url.path.hasPrefix("/library/")
    }
}
