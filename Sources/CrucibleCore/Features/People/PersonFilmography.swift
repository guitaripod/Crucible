import Foundation
import MidgarCore

/// What a cast member has done in the viewer's libraries: every movie and show of every library whose cast lists them, newest first.
package enum PersonFilmography {
    private static let pageSize = 200

    /// Whether the server gave the person an id to look them up by; crew rows built from names alone have none.
    package static func canOpen(_ person: PlexRole) -> Bool {
        person.id != nil
    }

    package static func titles(of person: PlexRole, api: APIClient) async throws -> [PlexMetadata] {
        guard let filter = filter(for: person) else { return [] }
        let sections = (try await api.requestContainer(.sections).Directory ?? []).filter { ["movie", "show"].contains($0.type) }
        var found: [PlexMetadata] = []
        for section in sections {
            guard let key = section.key else { continue }
            found += try await pages(sectionId: key, filter: filter, api: api)
        }
        var seen = Set<String>()
        return found
            .filter { seen.insert($0.id).inserted }
            .sorted { ($0.year ?? 0, $1.title.lowercased()) > ($1.year ?? 0, $0.title.lowercased()) }
    }

    /// The library filter the server names the person by (`director=12` for a director), else an actor filter by their id.
    static func filter(for person: PlexRole) -> (field: String, value: String)? {
        guard let id = person.id else { return nil }
        if let filter = person.filter, let separator = filter.firstIndex(of: "=") {
            let field = String(filter[..<separator])
            let value = String(filter[filter.index(after: separator)...])
            if ["actor", "director", "writer", "producer"].contains(field), !value.isEmpty { return (field, value) }
        }
        return ("actor", String(id))
    }

    private static func pages(sectionId: String, filter: (field: String, value: String), api: APIClient) async throws -> [PlexMetadata] {
        var all: [PlexMetadata] = []
        var start = 0
        let actor = filter.field == "actor" ? filter.value : nil
        let filters = filter.field == "actor" ? [:] : [filter.field: filter.value]
        while true {
            let container = try await api.requestContainer(.sectionItems(sectionId: sectionId, start: start, size: pageSize, actor: actor, filters: filters))
            try Task.checkCancellation()
            let page = container.Metadata ?? []
            all.append(contentsOf: page)
            start += page.count
            let total = container.totalSize ?? container.size ?? start
            guard !page.isEmpty, start < total else { return all }
        }
    }
}
