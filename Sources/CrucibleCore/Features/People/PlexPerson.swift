import Foundation

/// A person as Plex's catalogue keeps them (`discover.provider.plex.tv/library/people/{tagKey}`): who they are, their life,
/// the two portraits Plex holds and the departments they are credited in. The catalogue is the one Plex Web and the Plex apps
/// show; an id it does not know answers with an empty container, which reads as no profile rather than a failure.
package struct PlexPersonProfile: Sendable, Hashable, Codable {
    package var tagKey: String
    package var name: String
    package var biography: String?
    /// A Gregorian day, `yyyy-MM-dd`, as Plex gives it.
    package var bornAt: String?
    package var diedAt: String?
    package var birthplace: String?
    /// The department Plex says the person is known for, such as Acting or Directing.
    package var knownFor: String?
    package var thumb: String?
    package var avatar: String?
    /// A second, larger picture of the person; not a film's poster.
    package var coverPoster: String?
    package var slug: String?
    package var links: [PlexPersonLink]
    package var creditTypes: [PlexCreditType]

    package init(
        tagKey: String,
        name: String,
        biography: String? = nil,
        bornAt: String? = nil,
        diedAt: String? = nil,
        birthplace: String? = nil,
        knownFor: String? = nil,
        thumb: String? = nil,
        avatar: String? = nil,
        coverPoster: String? = nil,
        slug: String? = nil,
        links: [PlexPersonLink] = [],
        creditTypes: [PlexCreditType] = []
    ) {
        self.tagKey = tagKey
        self.name = name
        self.biography = biography
        self.bornAt = bornAt
        self.diedAt = diedAt
        self.birthplace = birthplace
        self.knownFor = knownFor
        self.thumb = thumb
        self.avatar = avatar
        self.coverPoster = coverPoster
        self.slug = slug
        self.links = links
        self.creditTypes = creditTypes
    }

    /// The portrait the page leads with: the avatar, else the thumbnail.
    package var portrait: String? { avatar ?? thumb }

    /// Every distinct picture of the person, portrait first.
    package var portraits: [String] {
        var seen = Set<String>()
        return [avatar, coverPoster, thumb].compactMap { $0 }.filter { seen.insert($0).inserted }
    }
}

/// One of a person's own pages elsewhere: a social account or their site.
package struct PlexPersonLink: Sendable, Hashable, Codable, Identifiable {
    package enum Kind: String, Sendable, Hashable, Codable, CaseIterable {
        case instagram, x, facebook, tiktok, youtube, imdb, tmdb, grokipedia, wikipedia, website
    }

    package var kind: Kind
    package var url: URL

    package init(kind: Kind, url: URL) {
        self.kind = kind
        self.url = url
    }

    package var id: String { kind.rawValue }
}

/// How many credits Plex holds for a person in one department.
package struct PlexCreditType: Sendable, Hashable, Codable {
    package var type: String
    package var title: String
    package var count: Int

    package init(type: String, title: String, count: Int) {
        self.type = type
        self.title = title
        self.count = count
    }
}

/// One title of a person's filmography in Plex's catalogue. It carries no guid of its own: the catalogue id is the tail of
/// the `plex://movie/…` or `plex://show/…` guid a server's copy of the title has.
package struct PlexPersonCredit: Sendable, Hashable, Codable, Identifiable {
    package var key: String
    package var kind: String
    package var title: String
    package var year: Int?
    package var role: String?
    package var thumb: String?
    package var art: String?
    /// The release day, `yyyy-MM-dd`.
    package var released: String?
    package var summary: String?

    package init(
        key: String,
        kind: String,
        title: String,
        year: Int? = nil,
        role: String? = nil,
        thumb: String? = nil,
        art: String? = nil,
        released: String? = nil,
        summary: String? = nil
    ) {
        self.key = key
        self.kind = kind
        self.title = title
        self.year = year
        self.role = role
        self.thumb = thumb
        self.art = art
        self.released = released
        self.summary = summary
    }

    package var guid: String { "plex://\(kind)/\(key)" }
    package var id: String { guid }
    package var isShow: Bool { kind == "show" }

    /// The title as the watchlist and the request sheet know a catalogue title, for opening one the server may not hold.
    package var asMetadata: PlexMetadata {
        PlexMetadata(
            ratingKey: key, key: "/library/metadata/\(key)", type: kind, title: title,
            grandparentTitle: nil, grandparentRatingKey: nil, grandparentThumb: nil, grandparentArt: nil, parentTitle: nil,
            parentRatingKey: nil, parentThumb: nil, parentIndex: nil, index: nil, year: year, summary: summary, tagline: nil,
            contentRating: nil, studio: nil, rating: nil, audienceRating: nil, duration: nil, viewOffset: nil, viewCount: nil,
            lastViewedAt: nil, viewedAt: nil, accountID: nil, deviceID: nil, addedAt: nil, originallyAvailableAt: released, thumb: thumb,
            art: art, leafCount: nil, viewedLeafCount: nil, childCount: nil, librarySectionID: nil, librarySectionTitle: nil,
            Genre: nil, Role: nil, Director: nil, Writer: nil, Media: nil, Marker: nil, Related: nil,
            guid: guid
        )
    }
}

/// The credits of one department, in the order Plex lists them.
package struct PlexPersonCreditGroup: Sendable, Hashable, Codable {
    package var type: String
    package var title: String
    package var credits: [PlexPersonCredit]

    package init(type: String, title: String, credits: [PlexPersonCredit]) {
        self.type = type
        self.title = title
        self.credits = credits
    }
}

/// Reads Plex's person answers field by field, so a field of an unexpected type costs that field and never the page. The
/// endpoints are undocumented, so every shape seen in Plex Web's own traffic is accepted.
package enum PlexPersonDecoder {
    /// The profile in a `/library/people/{tagKey}` answer; nil for the empty container Plex sends for an id it does not know.
    package static func profile(from data: Data, tagKey: String) -> PlexPersonProfile? {
        guard let metadata = Self.metadata(in: data).first else { return nil }
        let name = string(metadata["title"]) ?? string(metadata["tag"]) ?? ""
        guard !name.isEmpty else { return nil }
        var avatar: String?
        var cover: String?
        for image in maps(metadata["Image"]) {
            guard let url = string(image["url"]) else { continue }
            switch string(image["type"])?.lowercased() {
            case "avatar": avatar = avatar ?? url
            case "coverposter": cover = cover ?? url
            default: break
            }
        }
        let creditTypes = maps(metadata["CreditType"]).compactMap { entry -> PlexCreditType? in
            guard let type = string(entry["type"]), let count = int(entry["count"]), count > 0 else { return nil }
            return PlexCreditType(type: type.lowercased(), title: string(entry["title"]) ?? type.capitalized, count: count)
        }
        return PlexPersonProfile(
            tagKey: tagKey,
            name: name,
            biography: string(metadata["summary"]),
            bornAt: day(metadata["bornAt"] ?? metadata["birthday"]),
            diedAt: day(metadata["diedAt"] ?? metadata["deathday"]),
            birthplace: string(metadata["birthPlace"] ?? metadata["birthplace"]),
            knownFor: string(metadata["knownFor"]) ?? (metadata["knownFor"] as? [String: Any]).flatMap { string($0["title"]) },
            thumb: string(metadata["thumb"]),
            avatar: avatar,
            coverPoster: cover,
            slug: string(metadata["slug"]),
            links: links(maps(metadata["External"]) + maps(metadata["Link"])),
            creditTypes: creditTypes
        )
    }

    /// The departments of a `/credits` answer, each with its titles once, in Plex's order.
    package static func creditGroups(from data: Data) -> [PlexPersonCreditGroup] {
        guard let container = container(in: data) else { return [] }
        return maps(container["CreditGroup"]).compactMap { group in
            let type = (string(group["type"]) ?? string(group["title"]) ?? "").lowercased()
            let title = string(group["title"]) ?? type.capitalized
            guard !type.isEmpty else { return nil }
            var seen = Set<String>()
            let credits = maps(group["Credit"]).compactMap { entry -> PlexPersonCredit? in
                guard let metadata = maps(entry["Metadata"]).first else { return nil }
                return credit(metadata, role: string(entry["role"]) ?? string(metadata["role"]))
            }
            .filter { seen.insert($0.guid).inserted }
            return credits.isEmpty ? nil : PlexPersonCreditGroup(type: type, title: title, credits: credits)
        }
    }

    /// The titles of a `/person_known_for` answer, once each, in Plex's order.
    package static func knownFor(from data: Data) -> [PlexPersonCredit] {
        var seen = Set<String>()
        return metadata(in: data).compactMap { credit($0, role: string($0["role"])) }.filter { seen.insert($0.guid).inserted }
    }

    static func credit(_ metadata: [String: Any], role: String?) -> PlexPersonCredit? {
        let kind = (string(metadata["type"]) ?? "").lowercased()
        guard kind == "movie" || kind == "show", let title = string(metadata["title"]) else { return nil }
        let guidTail = string(metadata["guid"]).flatMap(WatchlistService.discoverKey(fromGuid:))
        guard let key = string(metadata["ratingKey"]) ?? guidTail else { return nil }
        let released = day(metadata["originallyAvailableAt"])
        return PlexPersonCredit(
            key: key,
            kind: kind,
            title: title,
            year: int(metadata["year"]) ?? released.flatMap { Int($0.prefix(4)) },
            role: role,
            thumb: string(metadata["thumb"]),
            art: string(metadata["art"]),
            released: released,
            summary: string(metadata["summary"])
        )
    }

    /// The person's own pages, in the order Plex sends them, once each per kind and only over https.
    static func links(_ entries: [[String: Any]]) -> [PlexPersonLink] {
        var seen = Set<PlexPersonLink.Kind>()
        return entries.compactMap { entry -> PlexPersonLink? in
            let name = [entry["type"], entry["id"], entry["key"], entry["source"], entry["title"], entry["tag"]]
                .compactMap(string).first { linkKind($0) != nil }
            let explicit = [entry["url"], entry["href"], entry["link"], entry["web"]].compactMap(string).first.flatMap(URL.init(string:))
            let kind = name.flatMap(linkKind) ?? explicit.flatMap { linkKind($0.host ?? "") }
            guard let kind else { return nil }
            let handle = [entry["value"], entry["handle"], entry["username"], entry["identifier"], entry["id"]].compactMap(string)
                .first { linkKind($0) == nil }
            guard let url = explicit ?? handle.flatMap({ profileURL(kind, handle: $0) }), url.scheme == "https" else { return nil }
            return seen.insert(kind).inserted ? PlexPersonLink(kind: kind, url: url) : nil
        }
    }

    private static func linkKind(_ text: String) -> PlexPersonLink.Kind? {
        let name = text.lowercased()
        if name.contains("instagram") { return .instagram }
        if name.contains("twitter") || name == "x" || name.hasSuffix("x.com") { return .x }
        if name.contains("facebook") { return .facebook }
        if name.contains("tiktok") { return .tiktok }
        if name.contains("youtube") { return .youtube }
        if name.contains("imdb") { return .imdb }
        if name.contains("tmdb") || name.contains("themoviedb") { return .tmdb }
        if name.contains("grokipedia") { return .grokipedia }
        if name.contains("wikipedia") { return .wikipedia }
        if ["homepage", "website", "official", "site", "web"].contains(name) { return .website }
        return nil
    }

    private static func profileURL(_ kind: PlexPersonLink.Kind, handle: String) -> URL? {
        let handle = handle.trimmingCharacters(in: CharacterSet(charactersIn: "@ /"))
        guard !handle.isEmpty, let segment = handle.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else { return nil }
        let base: String
        switch kind {
        case .instagram: base = "https://www.instagram.com/"
        case .x: base = "https://x.com/"
        case .facebook: base = "https://www.facebook.com/"
        case .tiktok: base = "https://www.tiktok.com/@"
        case .youtube: base = "https://www.youtube.com/@"
        case .imdb: base = "https://www.imdb.com/name/"
        case .tmdb: base = "https://www.themoviedb.org/person/"
        case .grokipedia: base = "https://grokipedia.com/page/"
        case .wikipedia: base = "https://en.wikipedia.org/wiki/"
        case .website: return handle.hasPrefix("https://") ? URL(string: handle) : nil
        }
        return URL(string: base + segment)
    }

    private static func container(in data: Data) -> [String: Any]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        return root["MediaContainer"] as? [String: Any] ?? root
    }

    private static func metadata(in data: Data) -> [[String: Any]] {
        container(in: data).map { maps($0["Metadata"]) } ?? []
    }

    /// An object or a list of objects, as Plex sends either for one entry.
    static func maps(_ value: Any?) -> [[String: Any]] {
        if let list = value as? [[String: Any]] { return list }
        if let single = value as? [String: Any] { return [single] }
        return []
    }

    static func string(_ value: Any?) -> String? {
        let text: String?
        switch value {
        case let value as String: text = value
        case let value as NSNumber: text = value.stringValue
        default: text = nil
        }
        let trimmed = text?.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed?.isEmpty == false ? trimmed : nil
    }

    static func int(_ value: Any?) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        return (value as? String).flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
    }

    /// A `yyyy-MM-dd` day from a date or a timestamp-shaped string; anything else is no day.
    static func day(_ value: Any?) -> String? {
        guard let text = string(value), text.count >= 10 else { return nil }
        let day = String(text.prefix(10))
        let parts = day.split(separator: "-")
        guard parts.count == 3, parts.allSatisfy({ Int($0) != nil }) else { return nil }
        return day
    }
}
