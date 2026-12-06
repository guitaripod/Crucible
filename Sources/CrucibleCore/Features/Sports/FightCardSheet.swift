import Foundation

/// A fight card as a screen shows it, the same on every platform: the part of the card the open video holds first and
/// badged, the main and co-main events billed, each fighter's name split for a two-line lockup, and every bout's tale
/// of the tape in the viewer's units. Everything is text ready to draw; nothing in it is a result.
package struct FightCardSheet: Equatable, Sendable {
    package struct Corner: Hashable, Sendable {
        package var firstName: String
        package var lastName: String
        package var nickname: String?
        package var record: String?
        /// "#9", or "C" for the champion.
        package var rank: String?
        package var country: String?
        package var flag: URL?
        package var photo: URL?

        package init(firstName: String, lastName: String, nickname: String? = nil, record: String? = nil, rank: String? = nil, country: String? = nil,
                     flag: URL? = nil, photo: URL? = nil) {
            self.firstName = firstName
            self.lastName = lastName
            self.nickname = nickname
            self.record = record
            self.rank = rank
            self.country = country
            self.flag = flag
            self.photo = photo
        }

        package init(_ fighter: SportsCard.Fighter) {
            var first = fighter.firstName, last = fighter.lastName
            if first.isEmpty, last.isEmpty {
                let words = fighter.name.split(separator: " ")
                last = words.last.map(String.init) ?? fighter.name
                first = words.dropLast().joined(separator: " ")
            }
            self.init(firstName: first, lastName: last, nickname: fighter.nickname, record: fighter.record, rank: SportsCardFormat.rank(fighter),
                      country: fighter.country, flag: fighter.flagUrl.flatMap(URL.init(string:)), photo: fighter.imageUrl.flatMap(URL.init(string:)))
        }

        package var fullName: String { [firstName, lastName].filter { !$0.isEmpty }.joined(separator: " ") }
        package var isChampion: Bool { rank?.uppercased() == "C" }

        /// "Champion Ilia Torres, 18-2-0, Spain", as a screen reader says a corner.
        package var spoken: String {
            let rankWords = isChampion ? SportsCardFormat.champion : rank
            return [rankWords, fullName, record, country].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
        }
    }

    package struct Row: Hashable, Sendable {
        package var label: String
        package var red: String
        package var blue: String

        package init(label: String, red: String, blue: String) {
            self.label = label
            self.red = red
            self.blue = blue
        }
    }

    package struct Bout: Hashable, Sendable, Identifiable {
        package var id: String
        /// "Main Event", "Co-Main Event".
        package var billing: String?
        /// "UFC Middleweight Title · 5 Rounds".
        package var line: String
        package var isTitle: Bool
        /// Whether the bout tops the card and is drawn larger.
        package var isHeadline: Bool
        package var red: Corner
        package var blue: Corner
        package var tape: [Row]

        package init(id: String, billing: String? = nil, line: String, isTitle: Bool = false, isHeadline: Bool = false, red: Corner, blue: Corner, tape: [Row] = []) {
            self.id = id
            self.billing = billing
            self.line = line
            self.isTitle = isTitle
            self.isHeadline = isHeadline
            self.red = red
            self.blue = blue
            self.tape = tape
        }

        /// "Main Event, UFC Middleweight Title, 5 Rounds. Ilia Torres against Max Hale", as a screen reader says a bout.
        package var spoken: String {
            let head = [billing, line].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: ", ")
            let corners = String(localized: "\(red.spoken) against \(blue.spoken)", comment: "A bout read aloud: the red corner's fighter against the blue corner's")
            return head.isEmpty ? corners : "\(head). \(corners)"
        }
    }

    package struct Segment: Hashable, Sendable {
        package var title: String
        /// When and where it airs.
        package var detail: String?
        /// Whether this is the part of the card the open video shows.
        package var isThisVideo: Bool
        package var bouts: [Bout]

        package init(title: String, detail: String? = nil, isThisVideo: Bool = false, bouts: [Bout]) {
            self.title = title
            self.detail = detail
            self.isThisVideo = isThisVideo
            self.bouts = bouts
        }
    }

    package var heading: String
    package var event: String
    package var place: String?
    package var note: String?
    package var thisVideoBadge: String
    package var segments: [Segment]

    package init(heading: String, event: String = "", place: String? = nil, note: String? = nil, thisVideoBadge: String, segments: [Segment]) {
        self.heading = heading
        self.event = event
        self.place = place
        self.note = note
        self.thisVideoBadge = thisVideoBadge
        self.segments = segments
    }

    package init(_ answer: SportsCardAnswer, locale: Locale = Formatters.displayLocale, timeZone: TimeZone = .current) {
        let card = answer.card
        let split = card.segments.count > 1
        let segments = card.segments(leading: answer.part).enumerated().map { number, segment in
            Segment(
                title: split ? SportsCardFormat.segmentTitle(segment.part) : SportsCardFormat.segmentTitle(answer.part ?? segment.part),
                detail: SportsCardFormat.segmentDetail(segment, locale: locale, timeZone: timeZone),
                isThisVideo: split && number == 0 && answer.part.map { $0.caseInsensitiveCompare(segment.part) == .orderedSame } == true,
                bouts: segment.bouts.enumerated().map { index, bout in
                    let billing = SportsCardFormat.billing(index: index, in: segment)
                    return Bout(id: "\(segment.part).\(index)", billing: billing, line: SportsCardFormat.boutLine(bout), isTitle: bout.title != nil,
                                isHeadline: billing == SportsCardFormat.mainEvent, red: Corner(bout.red), blue: Corner(bout.blue),
                                tape: SportsCardFormat.tape(bout, locale: locale).map { Row(label: $0.label, red: $0.red, blue: $0.blue) })
                }
            )
        }
        let hasRecords = card.allBouts.contains { $0.red.record != nil || $0.blue.record != nil }
        self.init(heading: SportsCardFormat.cardTitle, event: card.event, place: SportsCardFormat.place(card), note: hasRecords ? SportsCardFormat.recordsNote : nil,
                  thisVideoBadge: SportsCardFormat.thisVideo, segments: segments)
    }

    /// Every bout in the order the sheet shows them.
    package var bouts: [Bout] { segments.flatMap(\.bouts) }

    /// The bout that tops the card, which a teaser of the card shows.
    package var headline: Bout? { bouts.first { $0.isHeadline } ?? bouts.first }
}
