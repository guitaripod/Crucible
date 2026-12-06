import CrucibleCore
import CrucibleUI
import Foundation

/// Crucible Server's fight card in the design system's terms: the file's own part of the card first and badged, the
/// main and co-main events billed, the tale of the tape in the viewer's units.
@MainActor
enum FightCardMapping {
    static func model(_ answer: SportsCardAnswer) -> FightCardModel {
        let card = answer.card
        let split = card.segments.count > 1
        let segments = card.segments(leading: answer.part).enumerated().map { number, segment in
            FightCardModel.Segment(
                title: split ? SportsCardFormat.segmentTitle(segment.part) : SportsCardFormat.segmentTitle(answer.part ?? segment.part),
                detail: SportsCardFormat.segmentDetail(segment),
                isThisVideo: split && number == 0 && answer.part.map { $0.caseInsensitiveCompare(segment.part) == .orderedSame } == true,
                bouts: segment.bouts.enumerated().map { index, bout in
                    FightCardModel.Bout(
                        id: "\(segment.part).\(index)",
                        billing: SportsCardFormat.billing(index: index, in: segment),
                        line: SportsCardFormat.boutLine(bout),
                        isTitle: bout.title != nil,
                        red: corner(bout.red),
                        blue: corner(bout.blue),
                        tape: SportsCardFormat.tape(bout).map { FightCardModel.Row(label: $0.label, red: $0.red, blue: $0.blue) }
                    )
                }
            )
        }
        let hasRecords = card.allBouts.contains { $0.red.record != nil || $0.blue.record != nil }
        return FightCardModel(heading: SportsCardFormat.cardTitle, place: SportsCardFormat.place(card), note: hasRecords ? SportsCardFormat.recordsNote : nil,
                              thisVideoBadge: SportsCardFormat.thisVideo, segments: segments)
    }

    private static func corner(_ fighter: SportsCard.Fighter) -> FightCardModel.Corner {
        var first = fighter.firstName, last = fighter.lastName
        if first.isEmpty, last.isEmpty {
            let words = fighter.name.split(separator: " ")
            last = words.last.map(String.init) ?? fighter.name
            first = words.dropLast().joined(separator: " ")
        }
        return FightCardModel.Corner(firstName: first, lastName: last, nickname: fighter.nickname, record: fighter.record,
                                     rank: SportsCardFormat.rank(fighter), country: fighter.country, flag: fighter.flagUrl.flatMap(URL.init(string:)),
                                     photo: fighter.imageUrl.flatMap(URL.init(string:)))
    }
}
