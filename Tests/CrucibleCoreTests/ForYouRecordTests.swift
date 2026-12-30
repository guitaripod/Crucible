import Foundation
import Testing
@testable import CrucibleCore

/// The kept order's record decodes the ones kept before it learned to describe itself.
struct ForYouRecordTests {
    @Test func aRecordKeptBeforeTheLearningFieldDecodesWithoutOne() throws {
        var kept = ForYouRecord()
        kept.order = ["3", "1"]
        kept.weights = ForYouVector.usualFilms.values
        kept.learnedFrom = "12|1790000000"
        var object = try JSONSerialization.jsonObject(with: JSONEncoder().encode(kept)) as! [String: Any]
        object.removeValue(forKey: "learning")
        let decoded = try JSONDecoder().decode(ForYouRecord.self, from: try JSONSerialization.data(withJSONObject: object))
        #expect(decoded.order == ["3", "1"])
        #expect(decoded.learning == nil)
    }

    @Test func aLearningSurvivesTheKeptRecord() throws {
        var kept = ForYouRecord()
        kept.learning = ForYouLearner.Learning(picks: 42, loss: 1.5, usualLoss: 1.8, own: true)
        let decoded = try JSONDecoder().decode(ForYouRecord.self, from: try JSONEncoder().encode(kept))
        #expect(decoded.learning == kept.learning)
    }
}