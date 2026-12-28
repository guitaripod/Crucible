import Foundation

package struct PlexResource: Decodable, Sendable {
    package let name: String
    package let provides: String
    package let clientIdentifier: String
    package let owned: Bool?
    /// The token this account uses on the server, which for a Plex Home profile and for a server somebody shared is not the
    /// plex.tv token.
    package let accessToken: String?
    let presence: Bool?
    let lastSeenAt: String?
    package let connections: [PlexResourceConnection]

    /// The token to keep for a server somebody shared with this account: such a server answers 401 to the account's own. The
    /// owner's server takes the account's, so there is nothing to keep for it.
    var sharedToken: String? {
        owned == true ? nil : accessToken
    }
}

package struct PlexResourceConnection: Decodable, Sendable {
    package let uri: String
    package let address: String?
    package let port: Int?
    let `protocol`: String?
    package let local: Bool?
    package let relay: Bool?
}

package struct PlexPin: Decodable, Sendable {
    package let id: Int
    package let code: String
    package let authToken: String?
    package let expiresIn: Int?
}

/// The server's root (`/`): its name and the operating system it runs on.
package struct PlexServerRoot: Decodable, Sendable {
    package let MediaContainer: Container

    package struct Container: Decodable, Sendable {
        package let friendlyName: String?
        package let platform: String?
    }
}

package struct PlexIdentity: Decodable, Sendable {
    package let MediaContainer: PlexIdentityContainer

    package struct PlexIdentityContainer: Decodable, Sendable {
        package let machineIdentifier: String?
        package let version: String?
    }
}
