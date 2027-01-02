import Foundation

/// What a viewer can do with a channel made from the library and with the title an airing on it is, offered in the same order
/// by every client's guide.
package enum LibraryChannelAction: String, CaseIterable, Sendable {
    case fromStart
    case playNow
    case goToTitle
    case removeChannel

    /// Nothing for a channel that comes from anywhere else. A title that is on can be seen from its start, one that airs later
    /// or has aired can be played right away.
    package static func offered(on channel: LiveChannel, program: LiveProgram?, at now: Date = Date()) -> [LibraryChannelAction] {
        guard channel.libraryChannel != nil else { return [] }
        guard let program, program.libraryTitle != nil else { return [.removeChannel] }
        return [program.start <= now && program.end > now ? .fromStart : .playNow, .goToTitle, .removeChannel]
    }

    package var title: String {
        switch self {
        case .fromStart: LibraryChannelCopy.playFromStart
        case .playNow: LibraryChannelCopy.playNow
        case .goToTitle: LibraryChannelCopy.goToTitle
        case .removeChannel: LibraryChannelCopy.removeChannel
        }
    }

    package var symbol: String {
        switch self {
        case .fromStart: "gobackward"
        case .playNow: "play.circle"
        case .goToTitle: "info.circle"
        case .removeChannel: "minus.circle"
        }
    }
}

extension LiveLibraryTitle {
    /// The page of the film, or of the show the episode belongs to.
    package var route: DetailRoute {
        showRatingKey.map { .show(ratingKey: $0, initialSeasonKey: nil) } ?? .item(ratingKey: ratingKey, mediaType: "movie", showRatingKey: nil, seasonRatingKey: nil)
    }

    /// The title as the server lists it, for playing it outside the channel.
    package func item(api: APIClient) async throws -> PlexMetadata {
        guard let item = try await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else { throw LivePlayback.Failure.nothingOn }
        return item
    }
}

/// Makes a channel of a show or a collection from its own page, and takes it away again.
package struct LibraryChannelMaker: Sendable {
    package let channel: LibraryChannel
    private let server: String

    /// Nil for a title no channel can be made of, and for a viewer who keeps Live TV or the library's channels out of the app.
    package init?(
        _ item: PlexMetadata, server: String? = ServerBootstrap.savedMachineIdentifier,
        isWanted: Bool = LiveTVPreferences.showsDestination && LiveTVPreferences.showsLibraryChannels
    ) {
        guard let server, isWanted, let key = item.ratingKey else { return nil }
        switch item.type {
        case "show":
            guard (item.leafCount ?? 0) > 1 else { return nil }
            channel = LibraryChannel(reel: .show(ratingKey: key), title: item.title)
        case "collection":
            channel = LibraryChannel(reel: .collection(ratingKey: key), title: item.title)
        default:
            return nil
        }
        self.server = server
    }

    package var isMade: Bool { LibraryChannelChoices.on(server: server).made.contains { $0.id == channel.id } }
    package var title: String { isMade ? LibraryChannelCopy.removeChannel : LibraryChannelCopy.makeChannel }
    package var symbol: String { isMade ? "minus.circle" : "antenna.radiowaves.left.and.right" }

    /// The press on the button: takes the channel away at once, and makes it for whoever may have one (`ProAccess`). `done` hears what to
    /// tell the viewer, if anything.
    @MainActor
    package func press(access: ProAccess = .shared, done: @escaping @MainActor (String?) -> Void) {
        guard !isMade else { return done(toggle()) }
        access.requestLibraryChannels { done(toggle()) }
    }

    /// Makes the channel, or takes it away when it is there, and answers what to tell the viewer, if anything.
    package func toggle() -> String? {
        var choices = LibraryChannelChoices.on(server: server)
        let wasMade = isMade
        if wasMade { choices.remove(channel) } else { choices.add(channel) }
        choices.save(server: server)
        return wasMade ? nil : LibraryChannelCopy.added(channel.title)
    }
}

extension LibraryChannelChoices {
    /// How many channels the viewer took out of the guide of the server they are on.
    package static var removedCount: Int {
        ServerBootstrap.savedMachineIdentifier.map { on(server: $0).removed.count } ?? 0
    }

    /// Brings every one of them back.
    package static func restoreRemoved() {
        guard let server = ServerBootstrap.savedMachineIdentifier else { return }
        var choices = on(server: server)
        choices.restore()
        choices.save(server: server)
    }
}
