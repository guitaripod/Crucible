import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MidgarCore
import Testing
@testable import CrucibleCore

@MainActor
@Suite(.serialized)
struct ReviewMomentsTests {
    private final class Screen {}

    private func demo(active: Bool) -> DemoMode {
        let defaults = UserDefaults(suiteName: "review-demo-\(UUID().uuidString)")!
        defaults.set(active, forKey: DemoMode.activeKey)
        return DemoMode(defaults: defaults)
    }

    /// Records what reaches the installed policy for the length of `body`, then puts the previous closure back.
    private func recording(_ body: () -> Void) -> [(ReviewMoments.Moment, AnyObject?)] {
        var noted: [(ReviewMoments.Moment, AnyObject?)] = []
        let saved = ReviewMoments.note
        defer { ReviewMoments.note = saved }
        ReviewMoments.note = { moment, screen in noted.append((moment, screen)) }
        body()
        return noted
    }

    @Test func nothingIsNotedWithoutAPolicy() {
        ReviewMoments.finishedTitle(over: Screen(), demo: demo(active: false))
        ReviewMoments.ratedTitle(over: Screen(), demo: demo(active: false))
        ReviewMoments.paywallShown(.feature)
    }

    @Test func aFinishedTitleIsNotedOverTheScreenThePlayerClosedOnto() {
        let screen = Screen()
        let noted = recording { ReviewMoments.finishedTitle(over: screen, demo: demo(active: false)) }
        #expect(noted.map(\.0) == [.finishedTitle])
        #expect(noted.first?.1 === screen)
    }

    @Test func aRatingIsNotedOverTheScreenTheSheetClosesOnto() {
        let screen = Screen()
        let noted = recording { ReviewMoments.ratedTitle(over: screen, demo: demo(active: false)) }
        #expect(noted.map(\.0) == [.ratedTitle])
        #expect(noted.first?.1 === screen)
    }

    @Test func theDemoNeverCounts() {
        let noted = recording {
            ReviewMoments.finishedTitle(over: Screen(), demo: demo(active: true))
            ReviewMoments.ratedTitle(over: Screen(), demo: demo(active: true))
        }
        #expect(noted.isEmpty)
    }

    @Test func aPaywallReachesThePolicyWithWhatBroughtItUp() {
        var placements: [MidgarSignal.Placement] = []
        let saved = ReviewMoments.notePaywallShown
        defer { ReviewMoments.notePaywallShown = saved }
        ReviewMoments.notePaywallShown = { placements.append($0) }
        ReviewMoments.paywallShown(PaywallRequest(feature: .topShelf).placement)
        ReviewMoments.paywallShown(PaywallRequest(followsProWeek: true).placement)
        ReviewMoments.paywallShown(PaywallRequest().placement)
        ReviewMoments.paywallShown(PaywallRequest(placement: .settings).placement)
        #expect(placements == [.feature, .moment, .paywall, .settings])
    }

    @Test func onlyAFailureThatBlamesSomeoneIsFriction() {
        #expect(MidgarSignal.FaultCode.of(CancellationError()) == nil)
        #expect(MidgarSignal.FaultCode.of(URLError(.cancelled)) == nil)
        #expect(MidgarSignal.FaultCode.of(URLError(.notConnectedToInternet)) == .offline)
        #expect(MidgarSignal.FaultCode.of(URLError(.timedOut)) == .timeout)
        #expect(MidgarSignal.FaultCode.of(APIError.httpError(statusCode: 503, message: "")) == .server)
        #expect(MidgarSignal.FaultCode.of(APIError.httpError(statusCode: 404, message: "")) == .notFound)
        #expect(MidgarSignal.FaultCode.of(APIError.httpError(statusCode: 401, message: "")) == .denied)
        #expect(MidgarSignal.FaultCode.of(APIError.unauthorized) == .denied)
        #expect(MidgarSignal.FaultCode.of(APIError.decodingError("")) == .corrupt)
        #expect(MidgarSignal.FaultCode.of(APIError.timedOut) == .timeout)
    }
}
