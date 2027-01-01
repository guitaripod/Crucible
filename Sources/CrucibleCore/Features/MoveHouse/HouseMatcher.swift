import Foundation

/// Finds on one server the titles of another.
///
/// The sites' names for a title are asked first, since they are the same everywhere. Without them a film or a show is found by what
/// its file is called and then by its name and year, and an episode by its place in its show or the day it aired. A title kept more
/// than once is found as often, since the viewer has watched every copy of it.
struct HouseMatcher: Sendable {
    /// How a title was found: by the sites' names for it, by its file, or by nothing but its own name.
    enum Basis: Sendable { case sites, file, name }

    struct Found: Sendable, Equatable {
        let ids: [String]
        let basis: Basis
    }

    private static let tellingName = 12
    private static let sameLength = 2000

    private var bySite: [String: [String]] = [:]
    private var byName: [String: [HouseTitle]] = [:]
    private var byPlace: [String: [String]] = [:]
    private var byFile: [String: HouseTitle] = [:]

    /// - Parameter others: The titles that will be looked for. A file's name that two of them have tells neither.
    init(_ titles: [HouseTitle], for others: [HouseTitle]) {
        let telling = Self.byFile(others)
        byFile = Self.byFile(titles).filter { telling[$0.key] != nil }
        for title in titles {
            for site in title.sites { bySite["\(title.kind.rawValue) \(site)", default: []].append(title.id) }
            switch title.kind {
            case .film, .show:
                for name in Self.names(title) { byName["\(title.kind.rawValue) \(name)", default: []].append(title) }
            case .episode:
                guard let show = title.show else { continue }
                for place in Self.places(title, in: show) { byPlace[place, default: []].append(title.id) }
            }
        }
    }

    /// Where `title` is here; nil for a title that is not. `show` is where its show is, for an episode.
    func find(_ title: HouseTitle, show: Found? = nil) -> Found? {
        let sites = ids(title.sites.sorted().flatMap { bySite["\(title.kind.rawValue) \($0)"] ?? [] })
        if !sites.isEmpty, title.last == nil { return Found(ids: sites, basis: .sites) }
        if title.kind == .film, let filed = filed(title) { return filed }
        switch title.kind {
        case .film, .show:
            let named = named(title)
            return named.isEmpty ? nil : Found(ids: named, basis: .name)
        case .episode:
            let here = ids(sites + (show?.ids ?? []).flatMap { home in Self.places(title, in: home).flatMap { byPlace[$0] ?? [] } })
            return here.isEmpty ? filed(title) : Found(ids: here, basis: sites.isEmpty ? show?.basis ?? .name : .sites)
        }
    }

    /// The titles by what only their own files are called.
    private static func byFile(_ titles: [HouseTitle]) -> [String: HouseTitle] {
        var found: [String: [HouseTitle]] = [:]
        for title in titles {
            for file in title.files { found[file, default: []].append(title) }
        }
        return found.compactMapValues { $0.count == 1 ? $0[0] : nil }
    }

    /// The title with the same file. One as long as here is the same file even if a server took it for something else; without that
    /// its name has to say more than what a disc calls its files (`title_t00`), and the sites must not know the two as two.
    private func filed(_ title: HouseTitle) -> Found? {
        let same = title.files.sorted().lazy.compactMap { file -> HouseTitle? in
            guard let here = byFile[file], here.kind == title.kind else { return nil }
            if let one = title.length, let other = here.length, abs(one - other) <= Self.sameLength { return here }
            return file.count >= Self.tellingName && !title.isOther(than: here) ? here : nil
        }
        return same.first.map { Found(ids: [$0.id], basis: .file) }
    }

    /// The titles of the same name from the same year, or from a year beside it, as a film is often dated by one site at its first
    /// showing and by another at its release. Without a year on one side, a name that only one title has is enough. What a site knows as
    /// something else is something else, whatever it is called.
    private func named(_ title: HouseTitle) -> [String] {
        Self.names(title).lazy.map { named($0, title) }.first { !$0.isEmpty } ?? []
    }

    private func named(_ name: String, _ title: HouseTitle) -> [String] {
        guard let known = byName["\(title.kind.rawValue) \(name)"]?.filter({ !title.isOther(than: $0) }) else { return [] }
        guard let year = title.year else { return known.count == 1 ? known.map(\.id) : [] }
        let same = known.filter { $0.year == year }
        if !same.isEmpty { return same.map(\.id) }
        let beside = known.filter { $0.year.map { abs($0 - year) == 1 } ?? (known.count == 1) }
        return Set(beside.map(\.year)).count == 1 ? beside.map(\.id) : []
    }

    /// What a film or a show can be called: its name, and the one it was made under.
    private static func names(_ title: HouseTitle) -> [String] {
        let names = [title.name, title.original].map(CommonTitle.plain).filter { !$0.isEmpty }
        return names.count == 2 && names[0] == names[1] ? [names[0]] : names
    }

    /// The names of an episode's places in a show: season and number, one for each episode its file holds, and for one without them the
    /// day it aired.
    private static func places(_ title: HouseTitle, in show: String) -> [String] {
        guard let season = title.season, let number = title.number else { return title.aired.map { ["\(show) \($0)"] } ?? [] }
        return (number...max(number, title.last ?? number)).map { "\(show) s\(season)e\($0)" }
    }

    private func ids(_ found: [String]) -> [String] {
        var seen: Set<String> = []
        return found.filter { seen.insert($0).inserted }
    }
}
