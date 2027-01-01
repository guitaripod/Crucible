import Foundation
import Testing
@testable import CrucibleCore

struct ForYouReportTests {
    private static func record(picks: Int, own: Bool, weights: ForYouVector = .usualFilms) -> ForYouRecord {
        var record = ForYouRecord()
        record.order = ["1"]
        record.weights = weights.values
        record.rankedAt = Date(timeIntervalSinceNow: -7200)
        record.learning = ForYouLearner.Learning(picks: picks, own: own)
        return record
    }

    private static func report(picks: Int, own: Bool, weights: ForYouVector = .usualFilms) -> ForYouReport {
        ForYouReport(record: record(picks: picks, own: own, weights: weights), kind: .movie)
    }

    @Test func theHeadlineSaysWhoseOrderItIs() {
        let headlines = [
            ForYouReport(record: ForYouRecord(), kind: .movie).headline,
            Self.report(picks: 3, own: false).headline,
            Self.report(picks: 300, own: false).headline,
            Self.report(picks: 300, own: true).headline,
        ]
        #expect(Set(headlines).count == 4)
        #expect(headlines[1].contains("3") && headlines[1].contains("\(ForYouLearner.fewest)"))
        #expect(headlines[3].contains("300"))
    }

    @Test func theSameTraitOverDaysAndWeeksIsOneToTheViewer() {
        var weights = ForYouVector.usualFilms
        weights[.genre] += 0.3
        weights[.mood] -= 0.28
        weights[.fresh] += 0.1
        weights[.arrival] += 0.2
        weights[.seen] -= 0.5
        let leanings = Self.report(picks: 300, own: true, weights: weights).leanings
        #expect(leanings.more == [.added])
        #expect(leanings.less == [.again])
    }

    @Test func everySignalBelongsToOneTrait() {
        #expect(ForYouReport.Trait.allCases.flatMap(\.signals).map(\.rawValue).sorted() == ForYouSignal.allCases.map(\.rawValue))
    }

    @Test func aSharedOrderNamesNoDifferencesAndNoDashes() {
        let shared = Self.report(picks: 300, own: false)
        #expect(shared.sections.count == 2)
        #expect(shared.text.hasPrefix(shared.headline))
        #expect(!shared.text.contains("\u{2014}"))
    }
}
