import Foundation

/// What Crucible Server made of a search in the viewer's own words: the titles of their libraries that fit, others like
/// them, and what they mean when the libraries do not have it.
package struct CompanionFound: Decodable, Equatable, Sendable {
    package struct Match: Decodable, Equatable, Sendable {
        package let ratingKey: String
        /// "yes", "likely" or "maybe".
        package let sure: String
        package let reason: String
        package var moment: Moment?
    }

    /// Where in the best match the thing described happens, a little before it.
    package struct Moment: Decodable, Equatable, Sendable {
        package let startMs: Int
    }

    package struct Similar: Decodable, Equatable, Sendable {
        package let ratingKey: String
    }

    package struct Outside: Decodable, Equatable, Sendable {
        package let title: String
        package let year: Int?
        /// "movie" or "show".
        package let kind: String
    }

    package let matches: [Match]
    package let similar: [Similar]
    package let outside: [Outside]
}

extension CompanionClient {
    private struct FindRequest: Encodable {
        let query: String
        let language: String?
        let hidden: [String]
    }

    /// The most a search may hold for the server to read it.
    private static let longestSearch = 300

    /// What `query` means in the libraries this person may see, outside the `hidden` ones. Cancelling it ends the work on
    /// the server too.
    package func find(_ query: String, hidden: Set<Int>) async throws(CompanionError) -> CompanionFound {
        let body = FindRequest(
            query: String(query.prefix(Self.longestSearch)),
            language: Bundle.main.preferredLocalizations.first,
            hidden: hidden.sorted().map(String.init)
        )
        return try await ask("POST", "find", body: body, timeout: 90)
    }
}
