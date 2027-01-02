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
    /// What a server's list says of the stream, and where a piece of it says it belongs.
    package enum Pieces: Sendable {
        /// The list knows every piece, and the clock of the pieces is one Plex's are read by (`PieceClock`).
        case listed
        /// The list begins where it was asked to and grows as the pieces are made, as Jellyfin's does; they carry the title's own time.
        case growing
        /// The list is the whole title's. A piece asked for before it is made has the server start over there, and the header it writes
        /// then is all that says where: Emby counts every start from zero.
        case restarting
    }

    /// Which file of the title to cut from, for a server that knows its files and their tracks by name and keeps no choice of its own.
    package struct File: Sendable, Hashable {
        package let key: String
        package let sound: Int?

        package init(key: String, sound: Int?) {
            self.key = key
            self.sound = sound
        }
    }

    package let pieces: Pieces
    package let url: URL
    package let session: String
    package let headers: [String: String]
    private let token: String

    private static var device: ServerAddressBook.Device {
        var device = ServerAddressBook.Device.player
        device.identifier += "-clip"
        return device
    }

    /// `carriesSubtitles` asks a Plex server for the subtitle the viewer is watching with, as a list of its own beside the picture.
    package init?(of ratingKey: String, mediaIndex: Int, file: File? = nil, from start: Double, carriesSubtitles: Bool, book: ServerAddressBook,
                  capabilities: PlaybackCapabilities = .current) {
        guard let kind = book.kind(of: ratingKey) else { return nil }
        pieces = switch kind {
        case .plex: .listed
        case .jellyfin: .growing
        case .emby: .restarting
        }
        let session = ServerSeat.of(ratingKey).marked(id: "crucible-cut-\(UUID().uuidString.prefix(12).lowercased())")
        var order = StreamOrder(title: ratingKey, session: session, device: Self.device)
        order.mediaIndex = mediaIndex
        order.file = file?.key
        order.audioStream = file?.sound
        order.reader = .cutter
        order.beginsAtStart = kind == .jellyfin
        order.start = start
        order.subtitles = carriesSubtitles ? "auto" : "none"
        order.profile = StreamProfile.clipExtra(for: capabilities)
        order.maxBitrate = QualityPolicy.current(for: book.baseURL).ceiling
        guard let url = book.stream(order) else { return nil }
        self.url = url
        self.session = session
        token = book.token
        var headers = ServerAddressBook.headers(for: url, token: book.token)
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
