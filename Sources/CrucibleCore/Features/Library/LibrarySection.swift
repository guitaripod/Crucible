import Foundation

/// A movie or show library of the server, in the order the server lists them. Libraries of other
/// types are not browsable and never appear. This list does not apply `LibraryVisibility`: the
/// Library screens show every browsable library, as the iPhone always has.
package struct LibrarySection: Equatable, Sendable {
    package let id: String
    package let title: String
    package let kind: LibraryGridKind
    /// Whether an agent matches the library's titles, so Clean Up lists those it could not.
    package let matchesTitles: Bool
    /// The library's own picture, which a sidebar draws as its row's icon in place of the film or television symbol.
    package let artPath: String?

    package init(id: String, title: String, kind: LibraryGridKind, matchesTitles: Bool = true, artPath: String? = nil) {
        self.id = id
        self.title = title
        self.kind = kind
        self.matchesTitles = matchesTitles
        self.artPath = artPath
    }

    package static func sections(in container: PlexMediaContainer) -> [LibrarySection] {
        (container.Directory ?? []).compactMap { directory in
            guard let key = directory.key, let kind = LibraryGridKind(sectionType: directory.type) else { return nil }
            return LibrarySection(id: key, title: directory.title ?? kind.defaultTitle, kind: kind, matchesTitles: directory.matchesTitles, artPath: directory.iconPath)
        }
    }

    package static func load(api: APIClient) async throws -> [LibrarySection] {
        sections(in: try await api.requestContainer(.sections))
    }
}
