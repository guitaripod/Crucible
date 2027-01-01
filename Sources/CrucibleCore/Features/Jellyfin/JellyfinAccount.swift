import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A viewer's account on a server that has accounts of its own.
package struct JellyfinAccount: Decodable, Sendable, Hashable, Identifiable {
    package let id: String
    package let name: String
    /// Whether it may scan, edit and delete.
    package let isOwner: Bool
    package let hasPassword: Bool
    private let pictureTag: String?

    private enum CodingKeys: String, CodingKey { case id, name, policy, hasPassword, primaryImageTag }
    private struct Policy: Decodable { let isAdministrator: Bool? }

    package init(id: String, name: String, isOwner: Bool = false, hasPassword: Bool = true, pictureTag: String? = nil) {
        self.id = id
        self.name = name
        self.isOwner = isOwner
        self.hasPassword = hasPassword
        self.pictureTag = pictureTag
    }

    package init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        try self.init(
            id: values.decode(String.self, forKey: .id),
            name: values.decode(String.self, forKey: .name),
            isOwner: values.decodeIfPresent(Policy.self, forKey: .policy)?.isAdministrator ?? false,
            hasPassword: values.decodeIfPresent(Bool.self, forKey: .hasPassword) ?? true,
            pictureTag: values.decodeIfPresent(String.self, forKey: .primaryImageTag)
        )
    }

    /// Where the server of `kind` at `address` keeps the account's picture; nil for an account without one.
    package func picture(on kind: ServerKind, at address: URL) -> URL? {
        pictureTag.flatMap { JellyfinServer.url(address, kind == .emby ? "/Users/\(id)/Images/Primary" : "/UserImage", kind == .emby ? ["tag": $0] : ["userId": id, "tag": $0]) }
    }

    /// The viewer's own account on the first server.
    static func ofViewer() async throws -> JellyfinAccount {
        guard let first = ServerBootstrap.connection(), let id = first.userID else { throw APIError.noServerConfigured }
        return try await read(id, at: ServerAddressBook(kind: first.kind, baseURL: first.serverURI, token: first.authToken))
    }

    /// The account `id` as the server in `book` has it now.
    static func read(_ id: String, at book: ServerAddressBook) async throws -> JellyfinAccount {
        try await JellyfinServer(kind: book.kind, address: book.baseURL, token: book.token, userID: id, deviceID: PlexHeaders.clientIdentifier) { request in
            let (data, response) = try await APIClient.send(request)
            return (data, response.statusCode)
        }.ask(JellyfinAccount.self, "/Users/\(id)")
    }
}
