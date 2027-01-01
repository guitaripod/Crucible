import Foundation

/// The server would have deleted more than was asked for, so it was not asked.
package enum DeletingError: Error, LocalizedError, Equatable {
    case sharedFolder

    package var errorDescription: String? {
        String(localized: "The server keeps these files in one folder and can only delete them together. Nothing was deleted.", comment: "Error when deleting one version of a film on a Jellyfin or Emby server would delete the other versions too")
    }
}

/// Deleting from the disk. A server told to delete a film that has a folder to itself deletes the folder, and every other version in it,
/// so what it would take is found out first.
extension JellyfinTranslator {
    private struct File {
        let id: String
        let path: String
    }

    /// Deletes a title and every file it has. The server deletes only the version it is asked for and lists the rest as titles again,
    /// so each is asked for, the one the title goes by last.
    func delete(_ id: String) async throws {
        let title = try await whole(id)
        let files = Self.files(of: title)
        if title.type == "Movie" {
            let others = try await namesakes(of: title).filter { other in !files.contains { $0.path == other } }
            for file in files where !others.isEmpty { try await refuse(file, ifItTakes: others) }
        }
        for file in files.map(\.id).filter({ $0 != id }) + [id] {
            do { try await server.send("DELETE", "/Items/\(file)") } catch APIError.httpError(statusCode: 404, _) where file != id || files.count > 1 {}
        }
    }

    /// Deletes the file of one version and leaves the others.
    func delete(version id: String) async throws {
        let files = Self.files(of: try await whole(id))
        guard let file = files.first(where: { $0.id == id }) else { throw DeletingError.sharedFolder }
        try await refuse(file, ifItTakes: files.filter { $0.id != id }.map(\.path))
        try await server.send("DELETE", "/Items/\(id)")
    }

    private func whole(_ id: String) async throws -> JellyfinItem {
        try await server.ask(JellyfinItem.self, "/Items/\(id)", ["userId": server.userID, "fields": "MediaSources,Path,ParentId"])
    }

    private static func files(of title: JellyfinItem) -> [File] {
        (title.mediaSources ?? []).compactMap { source in
            guard let id = source.itemId ?? source.id, let path = source.path else { return nil }
            return File(id: id, path: path)
        }
    }

    private func refuse(_ file: File, ifItTakes others: [String]) async throws {
        let taken = try await taken(with: file)
        if others.contains(where: { other in taken.contains { FilePlace.holds($0, other) } }) { throw DeletingError.sharedFolder }
    }

    /// What goes from the disk with `file`. Emby says it. Jellyfin takes the file alone where the folder is a place of its own, and the
    /// folder where that is the film.
    private func taken(with file: File) async throws -> [String] {
        if server.kind == .emby {
            struct Told: Decodable { let paths: [String] }
            return try await server.ask(Told.self, "/Items/\(file.id)/DeleteInfo").paths
        }
        let folder = FilePlace.folder(of: file.path)
        var above = try await whole(file.id).parentId
        for _ in 0..<3 {
            guard let id = above, let place = try? await whole(id) else { break }
            if place.path == folder { return [file.path] }
            above = place.parentId
        }
        return [folder]
    }

    /// The files of the films with the same name: two versions in one folder that were split apart are two films and still one folder.
    private func namesakes(of title: JellyfinItem) async throws -> [String] {
        try await server.ask(JellyfinPage.self, "/Items", [
            "userId": server.userID, "recursive": "true", "includeItemTypes": "Movie", "searchTerm": title.name ?? "", "fields": "MediaSources,Path", "limit": "50",
        ]).items.flatMap { Self.files(of: $0).map(\.path) }
    }
}

/// Places in a server's own file system, whichever way its strokes lean.
enum FilePlace {
    static func folder(of path: String) -> String {
        path.lastIndex { $0 == "/" || $0 == "\\" }.map { String(path[..<$0]) } ?? ""
    }

    static func name(of path: String) -> String {
        path.lastIndex { $0 == "/" || $0 == "\\" }.map { String(path[path.index(after: $0)...]) } ?? path
    }

    /// Whether `path` is `place` or lies in it.
    static func holds(_ place: String, _ path: String) -> Bool {
        path == place || path.hasPrefix(place + "/") || path.hasPrefix(place + "\\")
    }
}
