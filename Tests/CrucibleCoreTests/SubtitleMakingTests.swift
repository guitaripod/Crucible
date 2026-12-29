import Foundation
import Testing
@testable import CrucibleCore

@MainActor
struct SubtitleMakingTests {
    private static let made = CompanionSubtitles(language: "en", origin: "speech", cues: 312, file: "Episode.en.ass", streamId: 88, seconds: 70)

    /// A making the test moves by hand.
    @MainActor
    private final class Server {
        var asked = 0
        var onStep: (@Sendable @MainActor (SubtitleStep) -> Void)?
        private var ending: CheckedContinuation<Result<CompanionSubtitles, CompanionError>, Never>?

        func make(onStep: @escaping @Sendable @MainActor (SubtitleStep) -> Void) async throws(CompanionError) -> CompanionSubtitles {
            asked += 1
            self.onStep = onStep
            return try await withCheckedContinuation { ending = $0 }.get()
        }

        func end(_ result: Result<CompanionSubtitles, CompanionError>) async {
            while ending == nil { await Task.yield() }
            ending?.resume(returning: result)
            ending = nil
        }

        func started() async {
            while onStep == nil { await Task.yield() }
        }
    }

    private func settle(_ making: SubtitleMaking, _ key: String) async {
        while making.step(of: key) != nil { await Task.yield() }
    }

    @Test func aStepDecodesWhatTheServerSaysAndSurvivesOneItDoesNotKnow() throws {
        let decoder = JSONDecoder()
        #expect(try decoder.decode(SubtitleStep.self, from: Data(#"{"stage":"translating","fraction":0.42}"#.utf8)) == SubtitleStep(stage: .translating, fraction: 0.42))
        #expect(try decoder.decode(SubtitleStep.self, from: Data(#"{"stage":"listening"}"#.utf8)) == SubtitleStep(stage: .listening))
        #expect(try decoder.decode(SubtitleStep.self, from: Data(#"{"stage":"polishing","fraction":7}"#.utf8)) == SubtitleStep(stage: nil, fraction: 1))
    }

    @Test func onlyAMeasuredStepShowsAPercentage() {
        #expect(SubtitleMakingStatus.working(SubtitleStep(stage: .translating, fraction: 0.42)).percent?.contains("42") == true)
        #expect(SubtitleMakingStatus.working(SubtitleStep(stage: .listening)).percent == nil)
        #expect(SubtitleMakingStatus.ready.percent == nil)
        #expect(SubtitleMakingStatus.ready.fraction == 1)
        #expect(SubtitleMakingCopy.menuDetail(SubtitleStep(stage: .adding)) == SubtitleMakingCopy.detail(.adding))
    }

    @Test func aPlayerSeesItsTitleFromAskingToTheStreamToTurnOn() async {
        let server = Server()
        let making = SubtitleMaking { _, onStep async throws(CompanionError) in try await server.make(onStep: onStep) }
        var changes = [SubtitleMakingWatch.Change]()
        let watch = SubtitleMakingWatch(making: making, ratingKey: { "7" }, onChange: { changes.append($0) })
        making.start(ratingKey: "7")
        making.start(ratingKey: "7")
        await server.started()
        server.onStep?(SubtitleStep(stage: .listening))
        server.onStep?(SubtitleStep(stage: .listening))
        await server.end(.success(Self.made))
        await settle(making, "7")
        #expect(server.asked == 1)
        #expect(changes == [.show(.working(.asking)), .show(.working(SubtitleStep(stage: .listening))), .turnOn(streamId: 88)])
        withExtendedLifetime(watch) {}
    }

    @Test func aPlayerOpenedMeanwhileJoinsAndAnotherTitleHearsNothing() async {
        let server = Server()
        let making = SubtitleMaking { _, onStep async throws(CompanionError) in try await server.make(onStep: onStep) }
        making.start(ratingKey: "7")
        await server.started()
        server.onStep?(SubtitleStep(stage: .checking, fraction: 0.8))
        var key = "7"
        var changes = [SubtitleMakingWatch.Change]()
        let watch = SubtitleMakingWatch(making: making, ratingKey: { key }, onChange: { changes.append($0) })
        watch.titleChanged()
        key = "8"
        watch.titleChanged()
        await server.end(.failure(.unreachable))
        await settle(making, "7")
        #expect(changes == [.show(.working(SubtitleStep(stage: .checking, fraction: 0.8))), .clear])
    }

    @Test func aFailureAndAFilePlexNeverListedAreBothSaid() async {
        let server = Server()
        let making = SubtitleMaking { _, onStep async throws(CompanionError) in try await server.make(onStep: onStep) }
        var changes = [SubtitleMakingWatch.Change]()
        let watch = SubtitleMakingWatch(making: making, ratingKey: { "7" }, onChange: { changes.append($0) })
        making.start(ratingKey: "7")
        await server.end(.failure(.failed("No words")))
        await settle(making, "7")
        #expect(changes.last == .show(.failed("No words")))
        making.start(ratingKey: "7")
        await server.end(.success(CompanionSubtitles(language: "en", origin: "speech", cues: 1, file: "a", streamId: nil, seconds: 1)))
        await settle(making, "7")
        #expect(changes.last == .show(.unlisted))
        withExtendedLifetime(watch) {}
    }
}
