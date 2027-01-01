import Foundation

/// A title an online catalogue offers for a file, kept as the server said it, since the server wants it back whole to take it.
struct JellyfinMatch: Codable, Sendable {
    let name: String?
    let providerIds: [String: String?]?
    let productionYear: Int?
    let premiereDate: String?
    let imageUrl: String?
    let searchProviderName: String?
    let overview: String?

    /// What the match is called wherever titles are compared: the first catalogue that knows it and its number there.
    var guid: String? {
        JellyfinSites(providerIds).guids.first
    }
}

private struct JellyfinPictures: Decodable {
    struct Picture: Decodable {
        let url: String
        let thumbnailUrl: String?
        let providerName: String?
    }

    let images: [Picture]
}

/// What the owner of a Jellyfin server does to its titles: read them again, match, edit, give them other pictures, fold and split
/// their versions, and delete them.
extension JellyfinTranslator {
    func manage(_ id: String, _ tool: String, _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        switch (question.method, tool) {
        case ("PUT", "refresh"): try await refresh(id, thoroughly: true)
        case ("GET", "matches"): return try await matches(of: id, question)
        case ("PUT", "match"): return try await match(id, as: question.query["guid"] ?? "")
        case ("GET", "posters"): return try await pictures(of: id, "Primary")
        case ("GET", "arts"): return try await pictures(of: id, "Backdrop")
        case ("PUT", "poster"): try await show(question.query["url"] ?? "", on: id, as: "Primary")
        case ("PUT", "art"): try await show(question.query["url"] ?? "", on: id, as: "Backdrop")
        case ("PUT", "merge"):
            try await server.send("POST", "/Videos/MergeVersions", ["ids": ([id] + question.list("ids")).joined(separator: ",")])
        case ("PUT", "split"): try await server.send("DELETE", "/Videos/\(id)/AlternateSources")
        default: return .unavailable
        }
        return .done
    }

    func delete(_ id: String) async throws {
        try await server.send("DELETE", "/Items/\(id)")
    }

    /// Looks a title or a library up again. A whole library is only looked through for new files unless it is to be `thoroughly`; either
    /// way nothing the owner wrote is replaced.
    func refresh(_ id: String, thoroughly: Bool) async throws {
        let mode = thoroughly ? "FullRefresh" : "Default"
        try await server.send("POST", "/Items/\(id)/Refresh", [
            "recursive": "true", "metadataRefreshMode": mode, "imageRefreshMode": mode, "replaceAllMetadata": "false", "replaceAllImages": "false",
        ])
    }

    // MARK: Matching

    private func matches(of id: String, _ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        let item = try await server.ask(JellyfinItem.self, "/Items/\(id)", ["userId": server.userID])
        guard let type = ["Movie": "Movie", "Series": "Series"][item.type] else { return .unavailable }
        var asked: [String: Any] = ["Name": question.query["title"] ?? item.name ?? ""]
        asked["Year"] = question.query["title"] == nil ? item.productionYear : question.int("year")
        let found = try JellyfinServer.read([JellyfinMatch].self, from: try await server.send(
            "POST", "/Items/RemoteSearch/\(type)", body: ["SearchInfo": asked, "ItemId": id, "IncludeDisabledProviders": true]
        ))
        let known = Set(JellyfinSites(item.providerIds).guids)
        let named = found.compactMap { match in match.guid.map { ($0, match) } }
        offered = Dictionary(named) { first, _ in first }
        return .container(["size": named.count, "SearchResult": named.enumerated().map { place, match in
            var fields: Fields = ["guid": match.0, "name": match.1.name ?? "", "score": 100 - min(place, 100), "matched": known.contains(match.0)]
            fields["year"] = match.1.productionYear
            fields["thumb"] = match.1.imageUrl
            return fields
        }])
    }

    private func match(_ id: String, as guid: String) async throws -> JellyfinAnswer {
        guard let match = offered[guid], let body = try JSONSerialization.jsonObject(with: JSONEncoder().encode(match)) as? [String: Any] else { return .unavailable }
        try await server.send("POST", "/Items/RemoteSearch/Apply/\(id)", ["replaceAllImages": "true"], body: body)
        return .done
    }

    // MARK: Editing

    /// Writes the fields and the labels of `question` into the title and locks those the server can lock. The server takes a title
    /// only whole, so it is read as it stands first. What it says about the files goes back to no server, and a title with stills
    /// for seeking is refused whole when they are in it.
    func edit(_ question: JellyfinQuestion) async throws -> JellyfinAnswer {
        guard let id = question.query["id"],
              var title = try JSONSerialization.jsonObject(with: try await server.send("GET", "/Items/\(id)", ["userId": server.userID])) as? [String: Any]
        else { return .unavailable }
        for name in ["trickplay", "mediaSources", "mediaStreams", "chapters"] { title[name] = nil }
        var locked = title["lockedFields"] as? [String] ?? []
        for (field, name, lock) in Self.editable {
            guard let value = question.query["\(field).value"] else { continue }
            title[name] = field == "year" ? Int(value).map { $0 as Any } ?? NSNull() : value
            if let lock, !locked.contains(lock) { locked.append(lock) }
        }
        if let labels = question.labels {
            title["tags"] = labels
            if !locked.contains("Tags") { locked.append("Tags") }
        }
        title["lockedFields"] = locked
        title["tagItems"] = question.labels?.map { ["name": $0] } ?? title["tagItems"]
        try await server.send("POST", "/Items/\(id)", body: title)
        return .done
    }

    private static let editable: [(field: String, name: String, lock: String?)] = [
        ("title", "name", "Name"), ("summary", "overview", "Overview"), ("titleSort", "forcedSortName", nil),
        ("originalTitle", "originalTitle", nil), ("year", "productionYear", nil),
    ]

    // MARK: Pictures

    /// The picture a title has, then those the catalogues offer for it.
    private func pictures(of id: String, _ type: String) async throws -> JellyfinAnswer {
        let server = server
        async let itemRead = server.ask(JellyfinItem.self, "/Items/\(id)", ["userId": server.userID])
        let offered = try await server.ask(JellyfinPictures.self, "/Items/\(id)/RemoteImages", ["type": type, "limit": "60"]).images
        let item = try await itemRead
        let own = type == "Primary" ? item.imageTags?["Primary"].map { "\(JellyfinWriting.key(id))/thumb/\($0)" } : item.backdropImageTags?.first.map { "\(JellyfinWriting.key(id))/art/\($0)" }
        let current = own.map { ["key": $0, "ratingKey": $0, "thumb": $0, "selected": true] as Fields }
        return .container(["size": offered.count, "Metadata": (current.map { [$0] } ?? []) + offered.map { picture in
            var fields: Fields = ["key": picture.url, "ratingKey": picture.url, "thumb": picture.thumbnailUrl ?? picture.url]
            fields["provider"] = picture.providerName
            return fields
        }])
    }

    /// Gives a title the picture at `address`. One it has already stays. A new background joins those the title has, at their end, and
    /// only the first is shown, so it goes to the front. The server can swap only pictures it holds as files, and fetches one it
    /// knows by its address when it is asked for.
    private func show(_ address: String, on id: String, as type: String) async throws {
        guard URL(string: address)?.scheme?.hasPrefix("http") == true else { return }
        try await server.send("POST", "/Items/\(id)/RemoteImages/Download", ["type": type, "imageUrl": address])
        guard type == "Backdrop" else { return }
        let count = try await server.ask(JellyfinItem.self, "/Items/\(id)", ["userId": server.userID]).backdropImageTags?.count ?? 0
        guard count > 1 else { return }
        _ = try? await server.send("GET", "/Items/\(id)/Images/Backdrop/0", ["maxWidth": "32"])
        try await server.send("POST", "/Items/\(id)/Images/Backdrop/\(count - 1)/Index", ["newIndex": "0"])
    }

    // MARK: Streams

    /// Tells whoever watches why, then stops what they watch.
    func stop(_ session: String, saying reason: String) async throws {
        if !reason.isEmpty { _ = try? await server.send("POST", "/Sessions/\(session)/Message", body: ["Header": "Crucible", "Text": reason, "TimeoutMs": 10_000]) }
        try await server.send("POST", "/Sessions/\(session)/Playing/Stop")
    }
}
