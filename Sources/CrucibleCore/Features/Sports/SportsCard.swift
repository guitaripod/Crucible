import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// The fight card Crucible Server serves for a researched sports file (`GET /sports/items/{key}/card`): every bout in
/// its part of the card and order, each fighter as they came into the event. It never carries a result.
package struct SportsCard: Decodable, Equatable, Sendable {
    package struct Fighter: Decodable, Equatable, Hashable, Sendable {
        package var name: String
        package var firstName: String
        package var lastName: String
        package var nickname: String?
        /// Wins, losses and draws going into the event, "24-6-0".
        package var record: String?
        /// "#9", or "C" for the champion.
        package var rank: String?
        package var country: String?
        package var flagUrl: String?
        package var born: String?
        package var fightingOutOf: String?
        package var age: Int?
        /// Inches.
        package var height: Double?
        /// Inches.
        package var reach: Double?
        package var stance: String?
        package var imageUrl: String?

        package init(name: String, firstName: String = "", lastName: String = "", nickname: String? = nil, record: String? = nil, rank: String? = nil,
                     country: String? = nil, flagUrl: String? = nil, born: String? = nil, fightingOutOf: String? = nil, age: Int? = nil,
                     height: Double? = nil, reach: Double? = nil, stance: String? = nil, imageUrl: String? = nil) {
            self.name = name
            self.firstName = firstName
            self.lastName = lastName
            self.nickname = nickname
            self.record = record
            self.rank = rank
            self.country = country
            self.flagUrl = flagUrl
            self.born = born
            self.fightingOutOf = fightingOutOf
            self.age = age
            self.height = height
            self.reach = reach
            self.stance = stance
            self.imageUrl = imageUrl
        }

        enum CodingKeys: String, CodingKey {
            case name, firstName, lastName, nickname, record, rank, country, flagUrl, born, fightingOutOf, age, height, reach, stance, imageUrl
        }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func text(_ key: CodingKeys) throws -> String? {
                try container.decodeIfPresent(String.self, forKey: key).map { $0.trimmingCharacters(in: .whitespaces) }.flatMap { $0.isEmpty ? nil : $0 }
            }
            name = try text(.name) ?? ""
            firstName = try text(.firstName) ?? ""
            lastName = try text(.lastName) ?? ""
            nickname = try text(.nickname)
            record = try text(.record)
            rank = try text(.rank)
            country = try text(.country)
            flagUrl = try text(.flagUrl)
            born = try text(.born)
            fightingOutOf = try text(.fightingOutOf)
            age = try container.decodeIfPresent(Int.self, forKey: .age)
            height = try container.decodeIfPresent(Double.self, forKey: .height)
            reach = try container.decodeIfPresent(Double.self, forKey: .reach)
            stance = try text(.stance)
            imageUrl = try text(.imageUrl)
        }

        /// Whether the fighter holds the belt in their division.
        package var isChampion: Bool { rank?.uppercased() == "C" }
    }

    package struct Bout: Decodable, Equatable, Hashable, Sendable {
        package var weightClass: String
        /// The belt at stake, "UFC Middleweight Title".
        package var title: String?
        package var rounds: Int?
        package var red: Fighter
        package var blue: Fighter

        package init(weightClass: String, title: String? = nil, rounds: Int? = nil, red: Fighter, blue: Fighter) {
            self.weightClass = weightClass
            self.title = title
            self.rounds = rounds
            self.red = red
            self.blue = blue
        }
    }

    package struct Segment: Decodable, Equatable, Hashable, Sendable {
        /// "Main card", "Prelims", "Early prelims", or "Full event".
        package var part: String
        package var start: Date?
        package var broadcaster: String?
        package var bouts: [Bout]

        package init(part: String, start: Date? = nil, broadcaster: String? = nil, bouts: [Bout]) {
            self.part = part
            self.start = start
            self.broadcaster = broadcaster
            self.bouts = bouts
        }

        enum CodingKeys: String, CodingKey { case part, start, broadcaster, bouts }

        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            part = try container.decodeIfPresent(String.self, forKey: .part) ?? ""
            start = try container.decodeIfPresent(String.self, forKey: .start).flatMap(SportsCard.date(from:))
            broadcaster = try container.decodeIfPresent(String.self, forKey: .broadcaster).flatMap { $0.isEmpty ? nil : $0 }
            bouts = try container.decodeIfPresent([Bout].self, forKey: .bouts) ?? []
        }
    }

    /// `ufc` when the promotion's own feed filled the card, `research` when it is the lineup research found.
    package var source: String
    package var event: String
    package var league: String
    package var venue: String
    package var city: String
    package var country: String
    package var start: Date?
    package var segments: [Segment]

    package init(source: String = "ufc", event: String, league: String = "", venue: String = "", city: String = "", country: String = "", start: Date? = nil,
                 segments: [Segment]) {
        self.source = source
        self.event = event
        self.league = league
        self.venue = venue
        self.city = city
        self.country = country
        self.start = start
        self.segments = segments
    }

    enum CodingKeys: String, CodingKey { case source, event, league, venue, city, country, start, segments }

    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        source = try container.decodeIfPresent(String.self, forKey: .source) ?? ""
        event = try container.decodeIfPresent(String.self, forKey: .event) ?? ""
        league = try container.decodeIfPresent(String.self, forKey: .league) ?? ""
        venue = try container.decodeIfPresent(String.self, forKey: .venue) ?? ""
        city = try container.decodeIfPresent(String.self, forKey: .city) ?? ""
        country = try container.decodeIfPresent(String.self, forKey: .country) ?? ""
        start = try container.decodeIfPresent(String.self, forKey: .start).flatMap(SportsCard.date(from:))
        segments = try container.decodeIfPresent([Segment].self, forKey: .segments) ?? []
    }

    /// "2026-12-05T18:00Z" and "2026-12-05T18:00:00Z" as dates.
    static func date(from text: String) -> Date? {
        var trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasSuffix("Z"), trimmed.count == 17 { trimmed.insert(contentsOf: ":00", at: trimmed.index(before: trimmed.endIndex)) }
        return try? Date(trimmed, strategy: .iso8601)
    }

    /// Whether the card came from the promotion itself, with photos, ranks and records.
    package var isOfficial: Bool { source == "ufc" }

    /// The segments with the one this file holds first, then the rest of the card in its order. A file of the whole
    /// event, or one whose part the card does not name, keeps the card's order.
    package func segments(leading part: String?) -> [Segment] {
        guard let part, let index = segments.firstIndex(where: { $0.part.caseInsensitiveCompare(part) == .orderedSame }) else { return segments }
        var ordered = segments
        let leading = ordered.remove(at: index)
        return [leading] + ordered
    }

    /// Every bout on the card, main event first.
    package var allBouts: [Bout] { segments.flatMap(\.bouts) }
}

/// What the server answers for one file: its card, and the part of the card the file holds.
package struct SportsCardAnswer: Decodable, Equatable, Sendable {
    package var part: String?
    package var card: SportsCard
}

/// The words and numbers a fight card shows.
package enum SportsCardFormat {
    package static let cardTitle = String(localized: "Fight Card", comment: "Heading of the bouts of a sports event on its page")
    package static let thisVideo = String(localized: "In This Video", comment: "Badge on the part of a fight card the open video shows")
    package static let mainEvent = String(localized: "Main Event", comment: "Label of the first bout of a fight card")
    package static let coMainEvent = String(localized: "Co-Main Event", comment: "Label of the second bout of a fight card")
    package static let taleOfTheTape = String(localized: "Tale of the Tape", comment: "Title of the side-by-side comparison of two fighters")
    package static let record = String(localized: "sports.card.record", defaultValue: "Record", comment: "Fighter's tally of wins, losses and draws, as in 20-3-0; a noun, not the verb")
    package static let age = String(localized: "Age", comment: "Fighter's age")
    package static let height = String(localized: "Height", comment: "Fighter's height")
    package static let reach = String(localized: "Reach", comment: "Fighter's arm reach")
    package static let stance = String(localized: "Stance", comment: "Fighter's stance: orthodox, southpaw or switch")
    package static let born = String(localized: "Born", comment: "Where a fighter was born")
    package static let fightsOutOf = String(localized: "Fights Out Of", comment: "Where a fighter trains and is billed from")
    package static let rank = String(localized: "Rank", comment: "Fighter's place in the division rankings")
    package static let champion = String(localized: "Champion", comment: "Rank of the fighter who holds the division title")
    package static let versus = String(localized: "VS", comment: "Between the two fighters of a bout: versus, in two or three capital letters")
    package static let recordsNote = String(localized: "Records as they stood going into the event.", comment: "Note under a fight card")

    /// "Main Card", "Prelims", "Early Prelims", or "Fight Card" for a card that is not split.
    package static func segmentTitle(_ part: String) -> String {
        switch part.lowercased() {
        case "main card": String(localized: "Main Card", comment: "Part of a fight card")
        case "prelims": String(localized: "Prelims", comment: "Part of a fight card")
        case "early prelims": String(localized: "Early Prelims", comment: "Part of a fight card")
        default: cardTitle
        }
    }

    /// "Sat 5 Dec, 20:00 · Paramount+" for when and where a part of the card airs, in the viewer's time zone.
    package static func segmentDetail(_ segment: SportsCard.Segment, locale: Locale = Formatters.displayLocale, timeZone: TimeZone = .current) -> String? {
        var parts: [String] = []
        if let start = segment.start {
            var style = Date.FormatStyle(timeZone: timeZone).locale(locale).weekday(.abbreviated).day().month(.abbreviated).hour().minute()
            style.timeZone = timeZone
            parts.append(start.formatted(style))
        }
        if let broadcaster = segment.broadcaster { parts.append(broadcaster) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "Main Event", "Co-Main Event", or nothing, for the bout at `index` of the main card.
    package static func billing(index: Int, in segment: SportsCard.Segment) -> String? {
        guard segment.part.lowercased() == "main card" || segment.part.lowercased() == "full event" else { return nil }
        switch index {
        case 0: return mainEvent
        case 1 where segment.bouts.count > 2: return coMainEvent
        default: return nil
        }
    }

    /// "Middleweight · 5 Rounds", with the belt in place of the weight class for a title bout.
    package static func boutLine(_ bout: SportsCard.Bout) -> String {
        var parts = [bout.title ?? bout.weightClass].filter { !$0.isEmpty }
        if let rounds = bout.rounds, rounds > 0 { parts.append(String(localized: "\(rounds) Rounds", comment: "How many rounds a bout is scheduled for")) }
        return parts.joined(separator: " · ")
    }

    /// The rank as shown beside a name: "#9", or "C" for a champion.
    package static func rank(_ fighter: SportsCard.Fighter) -> String? {
        guard let rank = fighter.rank else { return nil }
        return fighter.isChampion ? "C" : rank
    }

    /// Whether `locale` measures people in feet and inches.
    package static func usesFeetAndInches(_ locale: Locale) -> Bool {
        ["US", "LR", "MM", "GB"].contains(locale.region?.identifier ?? "")
    }

    /// "6′4″" or "193 cm".
    package static func height(_ inches: Double?, locale: Locale = Formatters.displayLocale) -> String? {
        guard let inches, inches > 0 else { return nil }
        if usesFeetAndInches(locale) {
            let whole = Int(inches.rounded())
            return "\(whole / 12)′\(whole % 12)″"
        }
        return "\(Int((inches * 2.54).rounded())) cm"
    }

    /// "80″" or "203 cm".
    package static func reach(_ inches: Double?, locale: Locale = Formatters.displayLocale) -> String? {
        guard let inches, inches > 0 else { return nil }
        if usesFeetAndInches(locale) {
            let shown = inches.rounded() == inches ? "\(Int(inches))" : String(format: "%.1f", inches)
            return "\(shown)″"
        }
        return "\(Int((inches * 2.54).rounded())) cm"
    }

    /// The rows of a tale of the tape that either fighter has a value for: label, red's value, blue's value.
    package static func tape(_ bout: SportsCard.Bout, locale: Locale = Formatters.displayLocale) -> [(label: String, red: String, blue: String)] {
        let rows: [(String, (SportsCard.Fighter) -> String?)] = [
            (record, { $0.record }),
            (rank, { $0.isChampion ? champion : $0.rank }),
            (age, { $0.age.map(String.init) }),
            (height, { Self.height($0.height, locale: locale) }),
            (reach, { Self.reach($0.reach, locale: locale) }),
            (stance, { $0.stance }),
            (born, { $0.born }),
            (fightsOutOf, { $0.fightingOutOf }),
        ]
        return rows.compactMap { label, value in
            let red = value(bout.red), blue = value(bout.blue)
            guard red != nil || blue != nil else { return nil }
            return (label, red ?? "–", blue ?? "–")
        }
    }

    /// A researched summary without the list of bouts research appends after it, once the card shows them.
    package static func synopsis(_ summary: String) -> String {
        var paragraphs = summary.components(separatedBy: "\n\n")
        guard paragraphs.count > 1, let last = paragraphs.last else { return summary }
        let lines = last.components(separatedBy: "\n").filter { !$0.isEmpty }
        guard lines.count >= 2, lines.dropFirst().allSatisfy({ $0.contains(" vs. ") }) else { return summary }
        paragraphs.removeLast()
        return paragraphs.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "Riyadh, Saudi Arabia · The Venue" for where the event is held.
    package static func place(_ card: SportsCard) -> String? {
        let town = [card.city, card.country].filter { !$0.isEmpty }
        var parts: [String] = []
        if !town.isEmpty {
            var seen = Set<String>()
            parts.append(town.flatMap { $0.components(separatedBy: ", ") }.filter { seen.insert($0).inserted }.joined(separator: ", "))
        }
        if !card.venue.isEmpty { parts.append(card.venue) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// Fight cards from the paired Crucible Server, kept for the app's life so a page opened again shows its card at once.
@MainActor
package enum SportsCards {
    private static var kept: [String: SportsCardAnswer] = [:]
    private static var missing: Set<String> = []
    #if DEBUG
    /// Where a staged session reads every card from, in place of a paired Crucible Server.
    package static var stagedSource: URL?
    #endif

    /// Whether `item` can have a card: a video in an Other Videos library, while a Crucible Server is paired or the demo
    /// stands in for one.
    package static func mayHaveCard(_ item: PlexMetadata) -> Bool {
        guard item.mediaType == "movie", let guid = item.guid else { return false }
        let personal = guid.hasPrefix("tv.plex.agents.none://") || guid.hasPrefix("com.plexapp.agents.none://") || guid.hasPrefix("local://")
        #if DEBUG
        if stagedSource != nil { return personal }
        #endif
        return personal && (CompanionStore.current() != nil || DemoCrucibleServer.isShown)
    }

    /// The card already fetched for `ratingKey`, if any.
    package static func cached(ratingKey: String) -> SportsCardAnswer? {
        kept[ratingKey]
    }

    /// The card for `ratingKey`, or nil when the server has none, is not paired or cannot be reached.
    package static func card(ratingKey: String) async -> SportsCardAnswer? {
        if let answer = kept[ratingKey] { return answer }
        #if DEBUG
        if let stagedSource {
            let answer = try? await JSONDecoder().decode(SportsCardAnswer.self, from: URLSession.shared.data(from: stagedSource).0)
            kept[ratingKey] = answer
            return answer
        }
        #endif
        if DemoCrucibleServer.isShown { return await demoCard(ratingKey: ratingKey) }
        guard !missing.contains(ratingKey), let client = PreviouslyOnRequest.client() else { return nil }
        do {
            let answer = try await client.sportsCard(ratingKey: ratingKey)
            kept[ratingKey] = answer
            return answer
        } catch let error as CompanionError {
            if case .refused = error { missing.insert(ratingKey) }
            return nil
        } catch {
            return nil
        }
    }

    /// The demo's card for `ratingKey`; reading one is the tour's fight card step.
    private static func demoCard(ratingKey: String) async -> SportsCardAnswer? {
        guard let answer = await DemoCrucibleServer.card(ratingKey: ratingKey) else { return nil }
        kept[ratingKey] = answer
        DemoTour.shared.record(.fightCard)
        return answer
    }

    /// Forgets every card, after research changed a file.
    package static func forget() {
        kept.removeAll()
        missing.removeAll()
    }
}
