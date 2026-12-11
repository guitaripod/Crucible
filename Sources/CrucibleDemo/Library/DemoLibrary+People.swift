import Foundation

/// Plex's person record for the demo's fictional cast and crew (`PersonProfileStore`): a profile with a made-up life, the
/// titles the library credits them with, grouped by department, plus a title or two the server lacks, and what they are
/// known for. Every person, date and place is invented and the same on every run.
extension DemoLibrary {
    private struct Credit {
        let key: String
        let department: String
        let role: String?
    }

    private struct Remote {
        let guid: String
        let title: String
        let year: Int
        let type: String
        let tmdbID: Int
        let roles: [String]
    }

    private static let remoteCredits = [
        Remote(guid: "plex://movie/demo-night-train", title: "Night Train to Nowhere", year: 2024, type: "movie", tmdbID: 980_001,
               roles: ["Conductor", "Stowaway", "Inspector", "Night Porter"]),
        Remote(guid: "plex://show/demo-glass-orchard", title: "Glass Orchard", year: 2023, type: "show", tmdbID: 980_002,
               roles: ["Orchard Keeper", "Elder Sister", "Surveyor", "The Glazier"]),
    ]

    private static let birthplaces = [
        "Bergen, Norway", "Porto, Portugal", "Lagos, Nigeria", "Aarhus, Denmark", "Valparaíso, Chile", "Kyoto, Japan",
        "Tampere, Finland", "Galway, Ireland", "Montréal, Canada", "Cape Town, South Africa", "Tbilisi, Georgia", "Hobart, Australia",
    ]

    private static let trainings = [
        "trained in repertory theatre before a first screen role",
        "came to film through a university film society",
        "spent a decade on stage before moving to the screen",
        "started out in radio drama and short films",
    ]

    /// The person key the demo gives a cast or crew name, standing in for Plex's tagKey.
    static func personKey(_ name: String) -> String {
        "demo-" + personSlug(name)
    }

    private static func personSlug(_ name: String) -> String {
        let lowered = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US_POSIX")).lowercased()
        return lowered.split { !$0.isLetter && !$0.isNumber }.joined(separator: "-")
    }

    /// A cast entry as the server sends it, with the person's key and the filter that lists their titles.
    static func personRole(_ role: DemoJSON) -> DemoJSON {
        var out = role
        if let name = role.string("tag") { out["tagKey"] = personKey(name) }
        if let id = role.int("id") { out["filter"] = "actor=\(id)" }
        return out
    }

    /// A director or writer tag as the server sends it: an id that is the person's on every title, their key and filter.
    func crewTag(_ name: String, field: String) -> DemoJSON {
        let id = crewID(name)
        return ["id": id, "tag": name, "tagKey": Self.personKey(name), "filter": "\(field)=\(id)"]
    }

    /// A director or writer's id, the same on every title, so their titles filter by it as the server's would.
    func crewID(_ name: String) -> Int {
        7000 + (crewNames.firstIndex(of: name) ?? 0)
    }

    private var crewNames: [String] {
        Array(Set(items.values.flatMap { $0.directors + $0.writers })).sorted()
    }

    /// `/library/people/<key>`, `…/credits` and `…/person_known_for` on the stand-in plex.tv.
    func personResponse(_ parts: [String]) -> DemoResponse {
        guard let key = parts.first, let name = personName(key) else { return .container(["size": 0]) }
        let credits = credits(of: name)
        switch parts.dropFirst().first {
        case nil: return .container(["size": 1, "Metadata": [profile(name, key: key, credits: credits)]])
        case "credits": return .container(["CreditGroup": creditGroups(name, credits: credits)])
        case "person_known_for":
            let known = knownFor(credits).map { creditMetadata($0) }
            return .container(["size": known.count, "totalSize": known.count, "offset": 0, "Metadata": known])
        default: return .notFound()
        }
    }

    private func personName(_ key: String) -> String? {
        let names = items.values.flatMap { item in item.cast.compactMap { $0.string("tag") } + item.directors + item.writers }
        return names.first { Self.personKey($0) == key }
    }

    private func credits(of name: String) -> [Credit] {
        let titles = items.values.filter { $0.kind == .movie || $0.kind == .show }.sorted { $0.ratingKey < $1.ratingKey }
        return titles.flatMap { item -> [Credit] in
            var found: [Credit] = []
            if let role = item.cast.first(where: { $0.string("tag") == name }) {
                found.append(Credit(key: item.ratingKey, department: "actor", role: role.string("role")))
            }
            if item.directors.contains(name) { found.append(Credit(key: item.ratingKey, department: "director", role: nil)) }
            if item.writers.contains(name) { found.append(Credit(key: item.ratingKey, department: "writer", role: nil)) }
            return found
        }
    }

    private func profile(_ name: String, key: String, credits: [Credit]) -> DemoJSON {
        var random = DemoRandom(UInt64(truncatingIfNeeded: Self.stableHash(key)))
        let born = String(format: "%04d-%02d-%02d", random.int(1958...1999), random.int(1...12), random.int(1...28))
        let place = random.pick(Self.birthplaces)
        let department = Self.mainDepartment(credits)
        let slug = Self.personSlug(name)
        let photo = cast(named: name) != nil ? "/actors/\(slug).jpg" : nil
        let images: [DemoJSON] = photo.map { [["type": "avatar", "url": $0]] } ?? []
        let counts = Dictionary(grouping: credits, by: \.department).mapValues(\.count)
        var types = ["actor", "director", "writer"].compactMap { type -> DemoJSON? in
            guard let count = counts[type] else { return nil }
            return ["type": type, "title": type.capitalized, "count": count + (type == "actor" ? remoteCredits(for: key).count : 0)]
        }
        if types.isEmpty { types = [["type": "actor", "title": "Actor", "count": 1]] }
        var profile: DemoJSON = [
            "title": name, "slug": slug, "summary": biography(name, place: place, credits: credits, random: &random),
            "bornAt": born, "birthPlace": place, "knownFor": department == "director" ? "Directing" : department == "writer" ? "Writing" : "Acting",
            "Image": images, "CreditType": types,
        ]
        if let photo { profile["thumb"] = photo }
        return profile
    }

    private func cast(named name: String) -> DemoJSON? {
        items.values.lazy.flatMap(\.cast).first { $0.string("tag") == name }
    }

    private func biography(_ name: String, place: String, credits: [Credit], random: inout DemoRandom) -> String {
        let titles = knownFor(credits).compactMap { items[$0.key] }
        let first = name.split(separator: " ").first.map(String.init) ?? name
        let department = Self.mainDepartment(credits)
        var sentences = ["\(name) was born in \(place) and \(random.pick(Self.trainings))."]
        if let lead = titles.first {
            let year = lead.fields.int("year").map { " (\($0))" } ?? ""
            sentences.append("\(first) is best known for \(Self.verb(department)) \(lead.title)\(year).")
        }
        if titles.count > 1 {
            let others = titles.dropFirst().prefix(2).map(\.title)
            sentences.append("Their other work includes \(others.joined(separator: " and ")).")
        }
        return sentences.joined(separator: " ")
    }

    private static func verb(_ department: String) -> String {
        switch department {
        case "director": "directing"
        case "writer": "writing"
        default: "starring in"
        }
    }

    private static func mainDepartment(_ credits: [Credit]) -> String {
        let counts = Dictionary(grouping: credits, by: \.department).mapValues(\.count)
        return counts.max { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }?.key ?? "actor"
    }

    private func creditGroups(_ name: String, credits: [Credit]) -> [DemoJSON] {
        let key = Self.personKey(name)
        return ["actor", "director", "writer"].compactMap { type -> DemoJSON? in
            var entries = credits.filter { $0.department == type }.map { credit -> DemoJSON in
                var entry: DemoJSON = ["Metadata": creditMetadata(credit)]
                if let role = credit.role { entry["role"] = role }
                return entry
            }
            if type == "actor", !entries.isEmpty { entries += remoteCredits(for: key).map { ["role": $0.role, "Metadata": $0.metadata] } }
            guard !entries.isEmpty else { return nil }
            return ["type": type, "title": type.capitalized, "Credit": entries]
        }
    }

    private func creditMetadata(_ credit: Credit) -> DemoJSON {
        guard let item = items[credit.key] else { return [:] }
        var metadata: DemoJSON = ["ratingKey": credit.key, "type": item.kind == .show ? "show" : "movie", "title": item.title]
        for field in ["guid", "year", "thumb", "art", "summary", "originallyAvailableAt"] { metadata[field] = item.fields[field] }
        if let role = credit.role { metadata["role"] = role }
        return metadata
    }

    /// A title or two Plex credits the person with that this server lacks, so the page shows what a request would add.
    private func remoteCredits(for key: String) -> [(role: String, metadata: DemoJSON)] {
        let hash = Self.stableHash(key)
        return Self.remoteCredits.enumerated().compactMap { index, remote in
            guard (hash >> index) % 3 == 0 else { return nil }
            let discoverKey = remote.guid.split(separator: "/").last.map(String.init) ?? remote.guid
            let role = remote.roles[Int(hash % UInt64(remote.roles.count))]
            return (role, [
                "ratingKey": discoverKey, "guid": remote.guid, "type": remote.type, "title": remote.title, "year": remote.year,
                "thumb": Self.remotePoster(remote.tmdbID), "art": "/remote/fanart/\(remote.tmdbID).jpg",
            ])
        }
    }

    /// The person's best-rated titles on the server, which lead their page.
    private func knownFor(_ credits: [Credit]) -> [Credit] {
        var seen = Set<String>()
        let unique = credits.filter { seen.insert($0.key).inserted }
        return Array(unique.sorted { rating($0.key) > rating($1.key) }.prefix(6))
    }

    private func rating(_ key: String) -> Double {
        items[key]?.fields.double("audienceRating") ?? 0
    }

    private static func stableHash(_ text: String) -> UInt64 {
        text.utf8.reduce(1_469_598_103_934_665_603) { ($0 ^ UInt64($1)) &* 1_099_511_628_211 }
    }
}
