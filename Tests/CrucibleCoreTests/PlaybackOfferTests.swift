import Foundation
import Testing
@testable import CrucibleCore

private let day: TimeInterval = 86_400

@MainActor
@Suite(.serialized)
struct PlaybackOfferTests {
    private final class Clock {
        var now = Date(timeIntervalSince1970: 1_800_000_000)
    }

    private final class Paywall {
        var requests: [PaywallRequest] = []
        var answer = false
    }

    private func settle(until condition: @MainActor () -> Bool) async {
        for _ in 0..<200 where !condition() {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func started(_ status: ProStatus = .free, clock: Clock = Clock(), isEarlyCopy: Bool = false, paywall: Paywall = Paywall()) async -> ProAccess {
        let provider = ScriptedProAccess(status: status, isEarlyCopy: isEarlyCopy, delay: .milliseconds(1))
        let access = ProAccess(provider: provider, now: { clock.now })
        access.paywallPresenter = { request, completion in
            paywall.requests.append(request)
            completion(paywall.answer)
        }
        access.start()
        await settle { access.status == status }
        return access
    }

    private func demo(active: Bool, access: ProAccess) -> DemoMode {
        let name = "PlaybackOfferTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: name)!
        defaults.set(active, forKey: DemoMode.activeKey)
        return DemoMode(defaults: defaults, access: access)
    }

    private func plays(_ access: ProAccess) -> Bool {
        var played = false
        access.requestPlayback { played = true }
        return played
    }

    private func afterPlaying(_ access: ProAccess) -> PlaybackOffer.Outcome {
        PlaybackOffer.afterPlaying(access: access, demo: demo(active: false, access: access))
    }

    @Test func theFirstPlayStartsTheWeekAndPlaysWithoutAsking() async {
        let clock = Clock(), paywall = Paywall()
        let access = await started(clock: clock, paywall: paywall)
        #expect(plays(access))
        #expect(paywall.requests.isEmpty)
        #expect(access.hasFullAccess && !access.isPro)
        #expect(access.proWeekEndsAt == clock.now.addingTimeInterval(ProWeek.length))
    }

    @Test func everythingPlaysForTheWholeWeekAndAsksForProAfterIt() async {
        let clock = Clock(), paywall = Paywall()
        let access = await started(clock: clock, paywall: paywall)
        #expect(plays(access))
        clock.now += ProWeek.length - 1
        #expect(plays(access))
        #expect(!access.isPlaybackLocked)
        clock.now += 1
        #expect(!plays(access))
        #expect(access.isPlaybackLocked)
        #expect(paywall.requests == [PaywallRequest(feature: .playback)])
        #expect(paywall.requests.first?.placement == .limit)
    }

    @Test func aTitleAskedForAfterTheWeekPlaysOnceProIsOn() async {
        let clock = Clock(), paywall = Paywall()
        let access = await started(clock: clock, paywall: paywall)
        #expect(plays(access))
        clock.now += ProWeek.length
        paywall.answer = true
        #expect(plays(access))
        #expect(paywall.requests.count == 1)
    }

    @Test func nobodyIsLockedButAFreeViewerPastTheWeek() async {
        let lifetime = ProStatus.pro(ProEntitlement(kind: .lifetime, productIdentifier: ProProduct.earlyLifetime))
        let clock = Clock()
        let owner = await started(lifetime, clock: clock)
        let unanswered = ProAccess(provider: ScriptedProAccess(status: .free, delay: .seconds(30)), now: { clock.now })
        let source = ProAccess(provider: UnlockedProAccess(), now: { clock.now })
        let inDemo = await started(clock: clock)
        #expect(plays(inDemo))
        inDemo.setDemoUnlocked(true)
        clock.now += ProWeek.length * 2
        for access in [owner, unanswered, source, inDemo] {
            #expect(plays(access))
            #expect(!access.isPlaybackLocked)
        }
        #expect(owner.proWeekPhase == .notStarted && unanswered.proWeekPhase == .notStarted && source.proWeekPhase == .notStarted)
    }

    @Test func theWeekIsAnnouncedAfterTheFirstPlayUntilAScreenShowsIt() async {
        let access = await started()
        #expect(afterPlaying(access) == .nothing)
        #expect(plays(access))
        guard let endsAt = access.proWeekEndsAt else { return #expect(Bool(false)) }
        #expect(afterPlaying(access) == .proWeekStarted(endsAt: endsAt))
        #expect(afterPlaying(access) == .proWeekStarted(endsAt: endsAt))
        access.markProWeekAnnounced()
        #expect(afterPlaying(access) == .nothing)
    }

    @Test func theLastDayIsToldOnceAndNothingAfterTheWeek() async {
        let clock = Clock()
        let access = await started(clock: clock)
        #expect(plays(access))
        access.markProWeekAnnounced()
        guard let endsAt = access.proWeekEndsAt else { return #expect(Bool(false)) }
        clock.now = endsAt.addingTimeInterval(-day - 1)
        #expect(afterPlaying(access) == .nothing)
        clock.now = endsAt.addingTimeInterval(-day)
        #expect(afterPlaying(access) == .proWeekLastDay(endsAt: endsAt))
        access.markProWeekLastDayNoticeShown()
        #expect(afterPlaying(access) == .nothing)
        clock.now = endsAt
        access.refreshProWeek()
        #expect(afterPlaying(access) == .nothing)
    }

    @Test func aBuyerDuringTheWeekHearsNoMoreOfIt() async {
        let clock = Clock()
        let access = await started(clock: clock)
        #expect(plays(access))
        access.apply(.pro(ProEntitlement(kind: .lifetime, productIdentifier: ProProduct.lifetime)))
        #expect(afterPlaying(access) == .nothing)
        clock.now += ProWeek.length - 60
        #expect(afterPlaying(access) == .nothing)
        clock.now += ProWeek.length
        access.refreshProWeek()
        #expect(plays(access))
    }

    @Test func theAnnouncementKnowsTheEarlyPriceOfAnEarlyCopyOnly() async {
        let early = await started(isEarlyCopy: true)
        #expect(early.earlyPrice == nil)
        #expect(plays(early))
        await settle { early.earlyPrice != nil }
        #expect(early.earlyPrice == "$14.99")

        let usual = await started()
        #expect(plays(usual))
        try? await Task.sleep(for: .milliseconds(100))
        #expect(usual.earlyPrice == nil)
    }

    @Test func theDemoIsSilentUnlessItPreviewsTheFreeVersionOnAWeekOfItsOwn() async {
        let access = await started()
        let mode = demo(active: true, access: access)
        #expect(access.startProWeekIfEligible())
        #expect(PlaybackOffer.afterPlaying(access: access, demo: mode) == .nothing)

        let previewing = await started()
        let preview = demo(active: true, access: previewing)
        preview.setPreviewsFreeVersion(true)
        previewing.useDemoProWeek(true)
        #expect(plays(previewing))
        #expect(PlaybackOffer.afterPlaying(access: previewing, demo: preview) != .nothing)
        previewing.useDemoProWeek(false)
        #expect(previewing.proWeekPhase == .notStarted)
        previewing.useDemoProWeek(true)
        #expect(previewing.proWeekPhase == .notStarted, "leaving the demo forgets its week")
    }
}
