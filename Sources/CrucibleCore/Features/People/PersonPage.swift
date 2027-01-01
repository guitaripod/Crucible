import Foundation

/// What a cast or crew bubble knew when it was tapped: enough to open the page at once and to find the rest.
package struct PersonSeed: Sendable, Hashable {
    package var role: PlexRole
    /// The rest of the cast of the title the bubble was on, for the page's More From row.
    package var castmates: [PlexRole]
    /// The title the bubble was on, which the page names its castmates after.
    package var fromTitle: String?

    package init(role: PlexRole, castmates: [PlexRole] = [], fromTitle: String? = nil) {
        self.role = role
        self.castmates = castmates
        self.fromTitle = fromTitle
    }

    package var name: String { role.tag ?? "" }
    package var tagKey: String? { role.tagKey }

    /// Whether the person can be opened at all: Plex knows them, or the server can list their titles.
    package var canOpen: Bool { tagKey != nil || PersonFilmography.canOpen(role) }

    /// The other people of the title, once each, without this one.
    package var otherCastmates: [PlexRole] {
        var seen = Set<String>()
        return castmates.filter { mate in
            guard !mate.isSamePerson(as: role), let name = mate.tag, !name.isEmpty else { return false }
            return seen.insert(mate.tagKey ?? mate.id.map(String.init) ?? name).inserted
        }
    }
}

extension PlexRole {
    /// Whether two entries name one person: by Plex's id when both have one, by the server's id, else by name.
    package func isSamePerson(as other: PlexRole) -> Bool {
        if let tagKey, let otherKey = other.tagKey { return tagKey == otherKey }
        if let id, let otherID = other.id { return id == otherID }
        return tag == other.tag
    }
}

/// One title on a person's page: Plex's credit and, when the server holds it, the server's copy.
package struct PersonCreditCard: Sendable, Hashable, Identifiable {
    package var credit: PlexPersonCredit
    package var local: PlexMetadata?

    package init(credit: PlexPersonCredit, local: PlexMetadata?) {
        self.credit = credit
        self.local = local
    }

    package var id: String { credit.guid }
    package var title: String { local?.title ?? credit.title }
    package var year: Int? { credit.year ?? local?.year }
    package var role: String? { credit.role }
    package var isOnServer: Bool { local != nil }
    /// Whether the person plays themselves, as on a talk show or in a documentary ("Self", "Himself", "Self - Guest").
    package var isAppearance: Bool {
        guard let role = credit.role?.lowercased() else { return false }
        let lead = role.split(whereSeparator: { $0 == " " || $0 == "-" || $0 == "(" || $0 == "," }).first.map(String.init) ?? ""
        return ["self", "himself", "herself", "themselves", "themself"].contains(lead)
    }
    package var isShow: Bool { credit.isShow }
    /// The 2:3 poster: the server's when it holds the title, so it loads from the server's own artwork.
    package var posterPath: String? { local?.thumb ?? credit.thumb }
    /// The 16:9 still, falling back to the poster for a title with no backdrop.
    package var backdropPath: String? { local?.art ?? credit.art ?? posterPath }
    package var progress: Double? {
        guard let local, local.progressPercent > 0, local.progressPercent < 1 else { return nil }
        return local.progressPercent
    }

    /// The year and the character or job, such as "1977 · Han Solo".
    package var caption: String? {
        let parts = [year.map(String.init), role].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// What the title opens: the server's page when it has the title, else the catalogue's entry for the request sheet.
    package var target: PlexMetadata { local ?? credit.asMetadata }

    /// The row read as one sentence.
    package var spokenText: String {
        var parts = [title]
        if let year { parts.append(String(year)) }
        if let role, !role.isEmpty { parts.append(PersonCopy.spokenRole(role)) }
        if isOnServer { parts.append(PersonCopy.onServer) }
        return parts.joined(separator: ", ")
    }
}

/// One department of a filmography: Acting, Directing, Writing…, newest first.
package struct PersonFilmographySection: Sendable, Hashable, Identifiable {
    package var type: String
    package var title: String
    package var cards: [PersonCreditCard]

    package init(type: String, title: String, cards: [PersonCreditCard]) {
        self.type = type
        self.title = title
        self.cards = cards
    }

    package var id: String { type }
}

/// One quiet line of the facts block.
package struct PersonFact: Sendable, Hashable {
    package var label: String
    package var value: String

    package init(label: String, value: String) {
        self.label = label
        self.value = value
    }
}

/// Everything a person's page shows, worked out once for iPhone, iPad, Apple TV and Linux alike. A page opens with the
/// bubble's own name and face and fills as Plex's profile, credits and the server's titles arrive.
package struct PersonPage: Sendable {
    package var seed: PersonSeed
    package var profile: PlexPersonProfile?
    package var groups: [PlexPersonCreditGroup]
    package var knownForCredits: [PlexPersonCredit]
    package var library: [PlexMetadata]
    package var isLoadingProfile: Bool
    package var isLoadingCredits: Bool
    package var isLoadingLibrary: Bool
    /// Whether Plex could not be asked or did not answer, so the page is the server's titles alone.
    package var isFallback: Bool
    /// Grokipedia's page for the person, once Grokipedia has answered that it holds the one `grokipediaCandidate` names.
    package var grokipedia: URL?
    package var now: Date

    package init(
        seed: PersonSeed,
        profile: PlexPersonProfile? = nil,
        groups: [PlexPersonCreditGroup] = [],
        knownForCredits: [PlexPersonCredit] = [],
        library: [PlexMetadata] = [],
        isLoadingProfile: Bool = false,
        isLoadingCredits: Bool = false,
        isLoadingLibrary: Bool = false,
        isFallback: Bool = false,
        now: Date = Date()
    ) {
        self.seed = seed
        self.profile = profile
        self.groups = groups
        self.knownForCredits = knownForCredits
        self.library = library
        self.isLoadingProfile = isLoadingProfile
        self.isLoadingCredits = isLoadingCredits
        self.isLoadingLibrary = isLoadingLibrary
        self.isFallback = isFallback
        self.now = now
    }

    package static let knownForLimit = 10
    package static let filmographyPreview = 30

    package var isLoading: Bool { isLoadingProfile || isLoadingCredits || isLoadingLibrary }

    package var name: String { profile?.name ?? seed.name }

    /// The portrait the hero leads with: Plex's avatar, else the bubble's own face, else the poster of the person's
    /// earliest title on the server.
    package var portraitPath: String? { profile?.portrait ?? seed.role.thumb ?? debutPictures.first }

    /// The second picture, which sits blurred behind the portrait; the portrait itself when Plex has only one.
    package var coverPath: String? { profile?.coverPoster ?? portraitPath }

    /// Every picture of the person the viewer can open full screen: Plex's portraits, else the bubble's face, then the
    /// poster and still of their earliest title on the server, which shows them as they were when they started out.
    package var portraits: [String] {
        let known = profile?.portraits ?? []
        var seen = Set<String>()
        return ((known.isEmpty ? [seed.role.thumb].compactMap { $0 } : known) + debutPictures).filter { seen.insert($0).inserted }
    }

    /// The person's earliest title on the server that has a picture: by release day, else by year, titles with neither last.
    package var debutTitle: PlexMetadata? {
        library.filter { $0.thumb != nil || $0.art != nil }.min { Self.debutOrder($0) < Self.debutOrder($1) }
    }

    /// The poster and the still of the earliest title, poster first.
    private var debutPictures: [String] {
        guard let debutTitle else { return [] }
        return [debutTitle.thumb, debutTitle.art].compactMap { $0 }
    }

    /// The sort key that puts an older title first: its release day, else its year, and a title with neither after all others.
    private static func debutOrder(_ title: PlexMetadata) -> String {
        if let day = title.originallyAvailableAt, day.count >= 10 { return String(day.prefix(10)) }
        if let year = title.year { return String(format: "%04d-99-99", year) }
        return "9999"
    }

    /// The department the person is known for, such as Actor.
    package var department: String? {
        if let known = profile?.knownFor { return PersonCopy.department(known) }
        if let type = mainCreditType { return PersonCopy.department(type) }
        return nil
    }

    private var mainCreditType: String? {
        profile?.creditTypes.max { $0.count < $1.count }?.type ?? groups.max { $0.credits.count < $1.credits.count }?.type
    }

    /// The amber line over the name: "Actor · 239 credits".
    package var eyebrow: String? {
        let total = creditCount
        let parts = [department, total > 0 ? PersonCopy.credits(total) : nil].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// How many titles Plex lists for the person, each once.
    package var creditCount: Int {
        let titles = Set(groups.flatMap { $0.credits.map(\.guid) })
        if !titles.isEmpty { return titles.count }
        return profile?.creditTypes.map(\.count).max() ?? 0
    }

    /// The line under the name: born, or the years of a life that has ended, with the age.
    package var lifeLine: String? {
        let born = profile?.bornAt.flatMap(PersonDates.date)
        let died = profile?.diedAt.flatMap(PersonDates.date)
        switch (born, died) {
        case let (born?, died?):
            let age = PersonDates.age(from: born, to: died)
            return PersonCopy.lifespan(PersonDates.format(born), PersonDates.format(died), age: age)
        case let (born?, nil):
            return PersonCopy.born(PersonDates.format(born), age: PersonDates.age(from: born, to: now))
        case let (nil, died?):
            return PersonCopy.died(PersonDates.format(died))
        case (nil, nil):
            return seed.role.role.flatMap { $0.isEmpty ? nil : PersonCopy.spokenRole($0) }
        }
    }

    /// The biography without the source sentence Plex ends it with.
    package var biography: String? { PersonBiography.split(profile?.biography).body }

    /// The sentence that credits the biography's source (Wikipedia's article and licence), kept whenever the biography is shown.
    package var biographyCredit: String? { PersonBiography.split(profile?.biography).credit }

    /// The facts block: born, died, birthplace, known for and the credits by department, only what Plex says.
    package var facts: [PersonFact] {
        var facts: [PersonFact] = []
        if let born = profile?.bornAt.flatMap(PersonDates.date) {
            let died = profile?.diedAt.flatMap(PersonDates.date)
            let value = died == nil ? PersonCopy.dateWithAge(PersonDates.format(born), age: PersonDates.age(from: born, to: now)) : PersonDates.format(born)
            facts.append(PersonFact(label: PersonCopy.bornLabel, value: value))
        }
        if let died = profile?.diedAt.flatMap(PersonDates.date) {
            let age = profile?.bornAt.flatMap(PersonDates.date).map { PersonDates.age(from: $0, to: died) }
            facts.append(PersonFact(label: PersonCopy.diedLabel, value: age.map { PersonCopy.dateWithAge(PersonDates.format(died), age: $0) } ?? PersonDates.format(died)))
        }
        if let place = profile?.birthplace { facts.append(PersonFact(label: PersonCopy.birthplaceLabel, value: place)) }
        if let department { facts.append(PersonFact(label: PersonCopy.knownForLabel, value: department)) }
        let counts = departmentCounts
        if !counts.isEmpty {
            let value = counts.map { "\($0.title) \($0.count)" }.joined(separator: " · ")
            facts.append(PersonFact(label: PersonCopy.creditsLabel, value: value))
        }
        if !library.isEmpty { facts.append(PersonFact(label: PersonCopy.onServerLabel, value: PersonCopy.titles(library.count))) }
        return facts
    }

    /// Titles per department, most first: the filmography's own shelves once the credits are in, so the facts agree with
    /// them, else the profile's tallies, which count a series once per episode.
    private var departmentCounts: [(title: String, count: Int)] {
        if !groups.isEmpty {
            return filmography.map { ($0.title, $0.cards.count) }.filter { $0.1 > 0 }.sorted { $0.1 > $1.1 }
        }
        return (profile?.creditTypes ?? []).sorted { $0.count > $1.count }.map { (PersonCopy.departmentPlural($0.type, fallback: $0.title), $0.count) }
    }

    /// The person's pages. Grokipedia's takes the place of Wikipedia's once Grokipedia is known to hold it, so Wikipedia
    /// shows only where Grokipedia has no page.
    package var links: [PlexPersonLink] {
        let links = profile?.links ?? []
        if links.contains(where: { $0.kind == .grokipedia }) { return links.filter { $0.kind != .wikipedia } }
        guard let grokipedia, grokipedia == grokipediaCandidate else { return links }
        return links.map { $0.kind == .wikipedia ? PlexPersonLink(kind: .grokipedia, url: grokipedia) : $0 }
    }

    /// The Wikipedia article the biography is from, which its credit leads to.
    package var biographyArticle: URL? {
        profile?.links.first { $0.kind == .wikipedia }?.url
    }

    /// The Grokipedia page to ask about: the one named after the English Wikipedia article Plex links the person to.
    package var grokipediaCandidate: URL? {
        profile?.links.first { $0.kind == .wikipedia }.flatMap { Grokipedia.pageURL(forWikipedia: $0.url) }
    }

    /// The titles Plex leads with, as wide cards, each matched to the server's copy.
    package var knownFor: [PersonCreditCard] {
        let pool = knownForCredits.isEmpty ? (groups.first { $0.type == mainCreditType }?.credits ?? groups.first?.credits ?? []) : knownForCredits
        let roles = Dictionary(groups.flatMap(\.credits).compactMap { credit in credit.role.map { (credit.guid, $0) } }, uniquingKeysWith: { first, _ in first })
        return pool.prefix(Self.knownForLimit).map { credit in
            var credit = credit
            if credit.role == nil { credit.role = roles[credit.guid] }
            return card(credit)
        }
    }

    /// The filmography by department: the one the person is known for first, then the rest by size, with appearances as
    /// themselves and Plex's catch-all groups last; each newest first, appearances after the roles and titles without a
    /// poster at the end.
    package var filmography: [PersonFilmographySection] {
        let main = department
        let ordered = groups.enumerated().sorted { lhs, rhs in
            let left = Self.departmentRank(lhs.element, main: main)
            let right = Self.departmentRank(rhs.element, main: main)
            if left != right { return left < right }
            if lhs.element.credits.count != rhs.element.credits.count { return lhs.element.credits.count > rhs.element.credits.count }
            return lhs.offset < rhs.offset
        }.map(\.element)
        return ordered.map { group in
            let cards = group.credits.map(card).sorted { lhs, rhs in
                let left = Self.shelfRank(lhs)
                let right = Self.shelfRank(rhs)
                return left != right ? left < right : Self.newestFirst(lhs, rhs)
            }
            return PersonFilmographySection(type: group.type, title: PersonCopy.departmentPlural(group.type, fallback: group.title), cards: cards)
        }
    }

    /// The server's titles of the person, as the In Your Library rail shows them.
    package var libraryTitles: [PlexMetadata] { library }

    /// The cast of the title the page was opened from.
    package var castmates: [PlexRole] { seed.otherCastmates }

    /// The footer that names where the page's facts come from, unless they are the server's own.
    package var sourceLine: String? { profile.map { PersonProfileStore.isServersOwn($0.tagKey) } == false ? PersonCopy.sourcePlex : nil }

    /// What the page says when Plex knows nothing of the person and the server has none of their titles.
    package var isEmpty: Bool { !isLoading && profile == nil && groups.isEmpty && library.isEmpty }

    /// The hero read as one sentence: "Harrison Ford, Actor, born 13 July 1942".
    package var accessibilityLabel: String {
        [name, department, lifeLine].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
    }

    private func card(_ credit: PlexPersonCredit) -> PersonCreditCard {
        PersonCreditCard(credit: credit, local: PersonLibraryMatch.match(credit, in: library))
    }

    /// Where a department falls on the page: the person's own first, the crafts next, then appearances as themselves and
    /// whatever Plex files under neither.
    private static func departmentRank(_ group: PlexPersonCreditGroup, main: String?) -> Int {
        if PersonCopy.department(group.type) == main { return 0 }
        switch group.type.lowercased() {
        case "appeared", "appearances", "self": return 2
        case "actor", "acting", "cast", "director", "directing", "writer", "writing", "producer", "production", "creator",
             "composer", "sound", "music":
            return 1
        default: return 3
        }
    }

    /// Where a credit falls in its shelf: a role first, an appearance as themselves (a talk show, a documentary) next, and a
    /// title with no poster to show last.
    private static func shelfRank(_ card: PersonCreditCard) -> Int {
        if card.posterPath == nil { return 2 }
        return card.isAppearance ? 1 : 0
    }

    private static func newestFirst(_ lhs: PersonCreditCard, _ rhs: PersonCreditCard) -> Bool {
        let left = lhs.credit.released ?? lhs.year.map { String(format: "%04d", $0) } ?? ""
        let right = rhs.credit.released ?? rhs.year.map { String(format: "%04d", $0) } ?? ""
        if left != right { return left > right }
        return lhs.title.localizedCaseInsensitiveCompare(rhs.title) == .orderedAscending
    }
}

/// Which of the server's titles a catalogue credit is.
package enum PersonLibraryMatch {
    /// The server's title with the credit's Plex guid, else one of the same kind, name and year that an older agent matched
    /// without a Plex guid.
    package static func match(_ credit: PlexPersonCredit, in library: [PlexMetadata]) -> PlexMetadata? {
        if let exact = library.first(where: { $0.guid.flatMap(WatchlistService.discoverKey(fromGuid:)) == credit.key }) { return exact }
        return library.first {
            $0.guid?.hasPrefix("plex://") != true && $0.mediaType == credit.kind
                && $0.title.lowercased() == credit.title.lowercased() && ($0.year == nil || credit.year == nil || $0.year == credit.year)
        }
    }
}

/// A biography as Plex writes it: the text, then a sentence naming the Wikipedia article it came from and its licence.
package enum PersonBiography {
    private static let markers = ["Description above from the Wikipedia article", "Description above from", "From Wikipedia, the free encyclopedia"]

    package static func split(_ text: String?) -> (body: String?, credit: String?) {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return (nil, nil) }
        guard let range = markers.lazy.compactMap({ text.range(of: $0) }).first else { return (text, nil) }
        let body = text[..<range.lowerBound].trimmingCharacters(in: .whitespacesAndNewlines)
        let credit = text[range.lowerBound...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (body.isEmpty ? nil : body, credit.isEmpty ? nil : credit)
    }
}

/// Plex's days, read as Gregorian days in the viewer's zone, as air dates are.
package enum PersonDates {
    package static func date(_ text: String) -> Date? {
        let parts = text.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    package static func age(from start: Date, to end: Date) -> Int {
        max(0, calendar.dateComponents([.year], from: start, to: end).year ?? 0)
    }

    package static func format(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Formatters.displayLocale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateStyle = .long
        formatter.timeStyle = .none
        return formatter.string(from: date)
    }

    private static var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }
}
