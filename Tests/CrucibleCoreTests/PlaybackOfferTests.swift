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

    private func tunes(_ access: ProAccess, to channel: LiveChannel) -> Bool {
        var tuned = false
        access.requestTuning(to: channel) { tuned = true }
        return tuned
    }

    private let owned = LiveChannel(id: "library.decade.1980", source: LiveSourceID(kind: .library, key: "server"), title: "1980s Movies",
                                    stream: .library(LibraryChannel(reel: .decade(1980), title: "1980s Movies")))
    private let tuner = LiveChannel(id: "news", source: LiveSourceID(kind: .playlist, key: "list"), title: "News",
                                    stream: .address(URL(string: "http://192.168.1.5/news")!, userAgent: nil, referrer: nil))

    private func afterPlaying(_ access: ProAccess) -> PlaybackOffer.Outcome {
        PlaybackOffer.afterPlaying(access: access, demo: demo(active: false, access: access))
    }

    @Test func theFirstPlayStartsTheWeekWithoutAsking() async {
        let clock = Clock(), paywall = Paywall()
        let access = await started(clock: clock, paywall: paywall)
        access.notePlay()
        #expect(paywall.requests.isEmpty)
        #expect(access.hasFullAccess && !access.isPro)
        #expect(access.proWeekEndsAt == clock.now.addingTimeInterval(ProWeek.length))
    }

    @Test func aTunersChannelIsFreeForGoodAndTheLibrarysOwnWaitForProAfterTheWeek() async {
        let clock = Clock(), paywall = Paywall()
        let access = await started(clock: clock, paywall: paywall)
        #expect(tunes(access, to: owned))
        clock.now += ProWeek.length - 1
        #expect(tunes(access, to: owned) && !access.isLocked(owned))
        clock.now += 1
        #expect(tunes(access, to: tuner) && !access.isLocked(tuner))
        #expect(paywall.requests.isEmpty)
        #expect(!tunes(access, to: owned))
        #expect(access.isLocked(owned))
        #expect(paywall.requests == [PaywallRequest(feature: .libraryChannels)])
        paywall.answer = true
        #expect(tunes(access, to: owned))
    }

    @Test func channelUpPassesTheChannelsThatWaitForProBy() async {
        let clock = Clock()
        let access = await started(clock: clock)
        access.notePlay()
        let sport = LiveChannel(id: "sport", source: tuner.source, title: "Sport", stream: tuner.stream)
        let guide = [tuner, owned, sport]
        #expect(guide.neighbour(of: tuner.id, offset: 1) { !access.isLocked($0) } == owned)
        clock.now += ProWeek.length
        access.refreshProWeek()
        #expect(guide.neighbour(of: tuner.id, offset: 1) { !access.isLocked($0) } == sport)
        #expect(guide.neighbour(of: sport.id, offset: 1) { !access.isLocked($0) } == tuner)
        #expect(guide.neighbour(of: owned.id, offset: -1) { !access.isLocked($0) } == tuner)
        #expect([LiveChannel]([owned]).neighbour(of: "gone", offset: 1) { !access.isLocked($0) } == nil)
    }

    @Test func makingAChannelWaitsForProAfterTheWeekAndTakingOneAwayNever() async throws {
        let clock = Clock(), paywall = Paywall()
        let access = await started(clock: clock, paywall: paywall)
        access.notePlay()
        clock.now += ProWeek.length
        let show = try JSONDecoder().decode(PlexMetadata.self, from: Data(#"{"ratingKey":"4711","title":"The Salt Road","type":"show","leafCount":20}"#.utf8))
        let server = "PlaybackOfferTests.\(UUID().uuidString)"
        guard let maker = LibraryChannelMaker(show, server: server) else { return #expect(Bool(false)) }
        var told: [String?] = []
        maker.press(access: access) { told.append($0) }
        #expect(!maker.isMade && told.isEmpty && paywall.requests == [PaywallRequest(feature: .libraryChannels)])
        paywall.answer = true
        maker.press(access: access) { told.append($0) }
        #expect(maker.isMade && told == [LibraryChannelCopy.added("The Salt Road")])
        paywall.answer = false
        maker.press(access: access) { told.append($0) }
        #expect(!maker.isMade && told.count == 2 && told.last == .some(nil) && paywall.requests.count == 2)
    }

    @Test func nothingIsLockedButForAFreeViewerPastTheWeek() async {
        let lifetime = ProStatus.pro(ProEntitlement(kind: .lifetime, productIdentifier: ProProduct.earlyLifetime))
        let clock = Clock()
        let owner = await started(lifetime, clock: clock)
        let unanswered = ProAccess(provider: ScriptedProAccess(status: .free, delay: .seconds(30)), now: { clock.now })
        let source = ProAccess(provider: UnlockedProAccess(), now: { clock.now })
        let inDemo = await started(clock: clock)
        inDemo.notePlay()
        inDemo.setDemoUnlocked(true)
        clock.now += ProWeek.length * 2
        for access in [owner, unanswered, source, inDemo] {
            #expect(tunes(access, to: owned))
            #expect(!access.isKnownFree)
        }
        #expect(owner.proWeekPhase == .notStarted && unanswered.proWeekPhase == .notStarted && source.proWeekPhase == .notStarted)
    }

    @Test func theWeekIsAnnouncedAfterTheFirstPlayUntilAScreenShowsIt() async {
        let access = await started()
        #expect(afterPlaying(access) == .nothing)
        access.notePlay()
        guard let endsAt = access.proWeekEndsAt else { return #expect(Bool(false)) }
        #expect(afterPlaying(access) == .proWeekStarted(endsAt: endsAt))
        #expect(afterPlaying(access) == .proWeekStarted(endsAt: endsAt))
        access.markProWeekAnnounced()
        #expect(afterPlaying(access) == .nothing)
    }

    @Test func theLastDayIsToldOnceAndNothingAfterTheWeek() async {
        let clock = Clock()
        let access = await started(clock: clock)
        access.notePlay()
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
        access.notePlay()
        access.apply(.pro(ProEntitlement(kind: .lifetime, productIdentifier: ProProduct.lifetime)))
        #expect(afterPlaying(access) == .nothing)
        clock.now += ProWeek.length - 60
        #expect(afterPlaying(access) == .nothing)
        clock.now += ProWeek.length
        access.refreshProWeek()
        access.notePlay()
    }

    @Test func theAnnouncementKnowsTheEarlyPriceOfAnEarlyCopyOnly() async {
        let early = await started(isEarlyCopy: true)
        #expect(early.earlyPrice == nil)
        early.notePlay()
        await settle { early.earlyPrice != nil }
        #expect(early.earlyPrice == "$14.99")

        let usual = await started()
        usual.notePlay()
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
        previewing.notePlay()
        #expect(PlaybackOffer.afterPlaying(access: previewing, demo: preview) != .nothing)
        previewing.useDemoProWeek(false)
        #expect(previewing.proWeekPhase == .notStarted)
        previewing.useDemoProWeek(true)
        #expect(previewing.proWeekPhase == .notStarted, "leaving the demo forgets its week")
    }
}
