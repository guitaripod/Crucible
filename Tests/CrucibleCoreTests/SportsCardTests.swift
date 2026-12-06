import Foundation
import Testing
@testable import CrucibleCore

struct SportsCardTests {
    private let served = """
    {"ratingKey": "22049", "part": "Prelims", "card": {
      "source": "ufc", "event": "UFC Fight Night: Adesanya vs. Kopylov", "league": "UFC", "date": "2026-12-05", "start": "2026-12-05T14:50Z",
      "venue": "The Venue", "city": "Riyadh", "country": "Saudi Arabia", "fetched": 1, "sourceUrl": "https://www.ufc.com/event/x",
      "segments": [
        {"part": "Main card", "start": "2026-12-05T18:00Z", "broadcaster": "Paramount+", "bouts": [
          {"weightClass": "Middleweight", "title": "UFC Middleweight Title", "rounds": 5,
           "red": {"name": "Israel Adesanya", "firstName": "Israel", "lastName": "Adesanya", "nickname": "The Last Stylebender", "record": "24-7-0",
                   "rank": "C", "country": "Nigeria", "age": 37, "height": 76.0, "reach": 80.0, "stance": "Switch", "born": "Lagos, Nigeria"},
           "blue": {"name": "Roman Kopylov", "firstName": "Roman", "lastName": "Kopylov", "nickname": "", "record": null, "rank": "#14", "height": 72.0}},
          {"weightClass": "Welterweight", "rounds": 5, "red": {"name": "A"}, "blue": {"name": "B"}},
          {"weightClass": "Featherweight", "rounds": 3, "red": {"name": "C"}, "blue": {"name": "D"}}]},
        {"part": "Prelims", "start": "2026-12-05T14:50Z", "broadcaster": "", "bouts": [
          {"weightClass": "Bantamweight", "rounds": 3, "red": {"name": "Abdul Hussein"}, "blue": {"name": "Hecher Sosa"}}]}
      ]}}
    """

    private func answer() throws -> SportsCardAnswer {
        try JSONDecoder().decode(SportsCardAnswer.self, from: Data(served.utf8))
    }

    @Test func decodesTheServedCard() throws {
        let answer = try answer()
        #expect(answer.part == "Prelims")
        #expect(answer.card.isOfficial)
        #expect(answer.card.start == Date(timeIntervalSince1970: 1_796_482_200))
        let main = answer.card.segments[0]
        #expect(main.start == Date(timeIntervalSince1970: 1_796_493_600))
        #expect(main.broadcaster == "Paramount+")
        #expect(answer.card.segments[1].broadcaster == nil)
        let bout = main.bouts[0]
        #expect(bout.red.isChampion)
        #expect(bout.blue.nickname == nil)
        #expect(bout.blue.record == nil)
    }

    @Test func putsTheFilesPartFirstAndKeepsTheRestInOrder() throws {
        let card = try answer().card
        #expect(card.segments(leading: "Prelims").map(\.part) == ["Prelims", "Main card"])
        #expect(card.segments(leading: "prelims").map(\.part) == ["Prelims", "Main card"])
        #expect(card.segments(leading: "Full event").map(\.part) == ["Main card", "Prelims"])
        #expect(card.segments(leading: nil).map(\.part) == ["Main card", "Prelims"])
    }

    @Test func billsTheMainAndCoMainEventsOfTheMainCardOnly() throws {
        let card = try answer().card
        #expect(SportsCardFormat.billing(index: 0, in: card.segments[0]) == SportsCardFormat.mainEvent)
        #expect(SportsCardFormat.billing(index: 1, in: card.segments[0]) == SportsCardFormat.coMainEvent)
        #expect(SportsCardFormat.billing(index: 2, in: card.segments[0]) == nil)
        #expect(SportsCardFormat.billing(index: 0, in: card.segments[1]) == nil)
        let twoBouts = SportsCard.Segment(part: "Main card", bouts: Array(card.segments[0].bouts.prefix(2)))
        #expect(SportsCardFormat.billing(index: 1, in: twoBouts) == nil)
    }

    @Test func describesABoutByItsBeltOrWeightAndRounds() throws {
        let bouts = try answer().card.segments[0].bouts
        #expect(SportsCardFormat.boutLine(bouts[0]) == "UFC Middleweight Title · 5 Rounds")
        #expect(SportsCardFormat.boutLine(bouts[1]) == "Welterweight · 5 Rounds")
        #expect(SportsCardFormat.boutLine(SportsCard.Bout(weightClass: "Flyweight", red: .init(name: "A"), blue: .init(name: "B"))) == "Flyweight")
    }

    @Test func measuresInTheViewersUnits() {
        let finland = Locale(identifier: "fi_FI"), states = Locale(identifier: "en_US")
        #expect(SportsCardFormat.height(76, locale: finland) == "193 cm")
        #expect(SportsCardFormat.height(76, locale: states) == "6′4″")
        #expect(SportsCardFormat.reach(80, locale: states) == "80″")
        #expect(SportsCardFormat.reach(77.5, locale: states) == "77.5″")
        #expect(SportsCardFormat.reach(80, locale: finland) == "203 cm")
        #expect(SportsCardFormat.height(nil, locale: finland) == nil)
        #expect(SportsCardFormat.height(0, locale: finland) == nil)
    }

    @Test func tapeKeepsOnlyRowsEitherFighterHas() throws {
        let bout = try answer().card.segments[0].bouts[0]
        let tape = SportsCardFormat.tape(bout, locale: Locale(identifier: "fi_FI"))
        #expect(tape.map(\.label) == [SportsCardFormat.record, SportsCardFormat.rank, SportsCardFormat.age, SportsCardFormat.height,
                                      SportsCardFormat.reach, SportsCardFormat.stance, SportsCardFormat.born])
        #expect(tape[0].red == "24-7-0" && tape[0].blue == "–")
        #expect(tape[1].red == SportsCardFormat.champion && tape[1].blue == "#14")
        #expect(tape[3].blue == "183 cm")
    }

    @Test func placesTheEventWithoutRepeatingTheCity() throws {
        #expect(SportsCardFormat.place(try answer().card) == "Riyadh, Saudi Arabia · The Venue")
        let repeated = SportsCard(event: "E", venue: "", city: "Las Vegas, Nevada", country: "United States", segments: [])
        #expect(SportsCardFormat.place(repeated) == "Las Vegas, Nevada, United States")
        #expect(SportsCardFormat.place(SportsCard(event: "E", segments: [])) == nil)
    }

    @Test func dropsTheAppendedBoutsFromTheSynopsisOnly() {
        let researched = "UFC Fight Night 295 took place in Riyadh.\n\nPrelims\nLight Heavyweight · Uran Satybaldiev vs. Ivan Gnizditskiy\nBantamweight · A vs. B"
        #expect(SportsCardFormat.synopsis(researched) == "UFC Fight Night 295 took place in Riyadh.")
        let prose = "First paragraph.\n\nSecond paragraph about the night.\nIt went on."
        #expect(SportsCardFormat.synopsis(prose) == prose)
        #expect(SportsCardFormat.synopsis("Only one paragraph.") == "Only one paragraph.")
    }
}

extension SportsCardTests {
    @Test func saysWhenAPartAirsWithoutTheYear() throws {
        let segment = try answer().card.segments[0]
        let text = SportsCardFormat.segmentDetail(segment, locale: Locale(identifier: "en_GB"), timeZone: TimeZone(identifier: "Europe/Helsinki")!)
        #expect(text?.contains("2026") == false)
        #expect(text?.contains("20:00") == true)
        #expect(text?.hasSuffix(" · Paramount+") == true)
    }
}
