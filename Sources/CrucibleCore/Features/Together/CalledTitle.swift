import Foundation

/// A title as the people in a call hear of it, each of whom has a copy on a server of their own.
package struct CalledTitle: Codable, Sendable, Equatable {
    /// The same for every copy of the title, on whichever server.
    package let identifier: String
    package let name: String
    /// The title's page, which says on any server what it is. Nil for a title nobody knows a number of.
    package let page: URL?
    /// The server of the viewer who turned the group to it, and the title's own number there: friends of one server need nothing else.
    let server: String?
    let ratingKey: String
    /// Where the group begins it.
    let place: Double
    /// Its poster on this device's server, for the invitation. It is of no use to anyone else and stays here.
    package var poster: String?

    private enum CodingKeys: String, CodingKey { case identifier, name, page, server, ratingKey, place }
}

/// Names this device's titles for a call, and finds the ones a call names.
@MainActor
struct CalledTitles {
    private let api: APIClient
    private let pages: SharedTitles

    init(api: APIClient, pages: SharedTitles = .shared) {
        self.api = api
        self.pages = pages
    }

    func title(_ ratingKey: String, at place: Double) async throws -> CalledTitle {
        guard let item = try await item(ratingKey) else { throw Together.Trouble.unanswered }
        let page = await page(of: item)
        let server = ServerFleet.name(of: ServerSeat.of(ratingKey))
        return CalledTitle(
            identifier: page?.shortPath ?? "\(server ?? "")/\(ServerSeat.bare(ratingKey))",
            name: TogetherCopy.name(show: item.grandparentTitle, title: item.title),
            page: page?.url,
            server: server,
            ratingKey: ServerSeat.bare(ratingKey),
            place: place,
            poster: item.grandparentThumb ?? item.thumb
        )
    }

    /// The viewer's own copy of `title`: the very same one where they share a server, and otherwise what one of theirs has of it.
    func copy(of title: CalledTitle) async throws -> String? {
        if let server = title.server, let seat = ServerFleet.seat(named: server) {
            let own = seat.marked(id: title.ratingKey)
            if let item = try? await item(own), DeepLink.isPlayableType(item.mediaType) { return own }
        }
        guard let page = title.page, case .title(let link) = SharedLink(url: page), case .server(let item) = try await pages.destination(of: link, api: api),
              DeepLink.isPlayableType(item.mediaType) else { return nil }
        return item.id
    }

    private func item(_ ratingKey: String) async throws -> PlexMetadata? {
        try await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first
    }

    private func page(of item: PlexMetadata) async -> SharedTitleLink? {
        guard let origin = WatchCardOrigin(item: item) else { return nil }
        return try? await pages.link(for: origin, api: api)
    }
}
