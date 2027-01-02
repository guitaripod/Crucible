import Foundation
import MidgarCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The stream a clip is cut from: the title from a little before the clip, copied from its file wherever the device can read it.
///
/// A Plex server keeps one stream for each device and ends it when the device asks for another, which would take away the film
/// paused under the editor. So the clip's stream is asked for by a device of its own, named after this one.
package struct ClipStream: Sendable {
    package let url: URL
    package let session: String
    package let headers: [String: String]
    private let token: String

    private static var device: ServerAddressBook.Device {
        var device = ServerAddressBook.Device.player
        device.identifier += "-clip"
        return device
    }

    /// `carriesSubtitles` asks for the subtitle the viewer is watching with, as a list of its own beside the picture.
    package init?(of ratingKey: String, mediaIndex: Int, from start: Double, carriesSubtitles: Bool, book: ServerAddressBook,
                  capabilities: PlaybackCapabilities = .current) {
        let session = "crucible-cut-\(UUID().uuidString.prefix(12).lowercased())"
        var order = StreamOrder(title: ratingKey, session: session, device: Self.device)
        order.mediaIndex = mediaIndex
        order.start = start
        order.subtitles = carriesSubtitles ? "auto" : "none"
        order.profile = StreamProfile.clipExtra(for: capabilities)
        order.maxBitrate = QualityPolicy.current(for: book.baseURL).ceiling
        guard let url = book.stream(order) else { return nil }
        self.url = url
        self.session = session
        token = book.token
        var headers = book.headers
        headers["X-Plex-Client-Identifier"] = Self.device.identifier
        headers["Accept"] = "*/*"
        self.headers = headers
    }

    /// Has the server decide on the stream, without which it starts none beside another. Throws what it said when it refuses.
    package func settle() async throws {
        guard let decision = await StreamResolver.fetchDecision(startURL: url, token: token, device: Self.device.identifier), decision.isRefusal else { return }
        throw StreamResolverError.refused(PlaybackDecisionCopy.refusalMessage(decision))
    }
}
