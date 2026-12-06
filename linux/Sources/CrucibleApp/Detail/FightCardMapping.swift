import CrucibleCore
import CrucibleUI
import Foundation

/// Crucible Server's fight card in the design system's terms, from the sheet every platform shows (`FightCardSheet`).
@MainActor
enum FightCardMapping {
    static func model(_ answer: SportsCardAnswer) -> FightCardModel {
        let sheet = FightCardSheet(answer)
        let segments = sheet.segments.map { segment in
            FightCardModel.Segment(title: segment.title, detail: segment.detail, isThisVideo: segment.isThisVideo, bouts: segment.bouts.map { bout in
                FightCardModel.Bout(id: bout.id, billing: bout.billing, line: bout.line, isTitle: bout.isTitle, red: corner(bout.red), blue: corner(bout.blue),
                                    tape: bout.tape.map { FightCardModel.Row(label: $0.label, red: $0.red, blue: $0.blue) })
            })
        }
        return FightCardModel(heading: sheet.heading, place: sheet.place, note: sheet.note, thisVideoBadge: sheet.thisVideoBadge, segments: segments)
    }

    private static func corner(_ corner: FightCardSheet.Corner) -> FightCardModel.Corner {
        FightCardModel.Corner(firstName: corner.firstName, lastName: corner.lastName, nickname: corner.nickname, record: corner.record, rank: corner.rank,
                              country: corner.country, flag: corner.flag, photo: corner.photo)
    }
}
