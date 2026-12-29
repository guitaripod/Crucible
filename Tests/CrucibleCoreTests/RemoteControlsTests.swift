import Foundation
import Testing
@testable import CrucibleCore

@MainActor
struct RemoteControlsTests {
    @Test func aClickLandsTheChosenDistanceAwayInsideTheItem() {
        #expect(SkipRule.target(from: 106, direction: .back, seconds: 30, duration: 2_700) == 76)
        #expect(SkipRule.target(from: 12, direction: .back, seconds: 30, duration: 2_700) == 0)
        #expect(SkipRule.target(from: 2_690, direction: .forward, seconds: 30, duration: 2_700) == 2_699)
        #expect(SkipRule.target(from: 50, direction: .forward, seconds: 45, duration: 0) == 95)
    }

    @Test func skipDistancesReadAsSecondsOrMinutes() {
        #expect(SkipRule.label(for: 10) == "10 Seconds")
        #expect(SkipRule.label(for: 60) == "1 Minute")
    }

    @Test func holdActionsNameTheirSide() {
        #expect(HoldAction.scan.title(forward: false) == "Rewind")
        #expect(HoldAction.scan.title(forward: true) == "Fast Forward")
        #expect(HoldAction.jumpTwoMinutes.title(forward: true) == "Jump Ahead 2 Minutes")
        #expect(HoldAction.jumpOneMinute.title(forward: false) == "Jump Back 1 Minute")
        #expect(HoldAction.edge.title(forward: false) == "Start Over")
        #expect(HoldAction.edge.title(forward: true) == "Next Episode")
        #expect(HoldAction.edge.jumpSeconds == nil)
        #expect(HoldAction.jumpFiveMinutes.jumpSeconds == 300)
    }

    @Test func aTranscodeRestartsOnlyForAJumpAheadOfWhatIsLoaded() {
        let loaded = [0.0...42.0]
        #expect(!TranscodeSeekPolicy.needsRestart(from: 30, to: 20, loaded: loaded))
        #expect(!TranscodeSeekPolicy.needsRestart(from: 30, to: 40, loaded: loaded))
        #expect(TranscodeSeekPolicy.needsRestart(from: 30, to: 75, loaded: loaded))
        #expect(TranscodeSeekPolicy.needsRestart(from: 30, to: 75, loaded: []))
    }

    @Test func onlyAStreamThatDoesNotSpanTheItemIsRebuiltForAMove() {
        func rebuilds(_ clock: TranscodeClock, to target: Double) -> Bool {
            TranscodeSeekPolicy.needsRebuild(clock: clock, target: target, streamStart: 900, from: 950, to: target, loaded: [940...990])
        }
        for target in [100.0, 960, 2_000] { #expect(!rebuilds(.itemTimeline, to: target)) }
        #expect(rebuilds(.fromStreamStart, to: 100))
        #expect(!rebuilds(.fromStreamStart, to: 960))
        #expect(rebuilds(.fromStreamStart, to: 2_000))
    }

    @Test func clicksOnOneSideAddUpUntilTheViewerTurnsOrPauses() {
        var run = SkipRun()
        let totals = [
            run.add(.back, seconds: 5, at: 10),
            run.add(.back, seconds: 5, at: 10.2),
            run.add(.back, seconds: 5, at: 10.9),
            run.add(.forward, seconds: 30, at: 11),
            run.add(.forward, seconds: 30, at: 11 + SkipRun.gap + 0.1),
        ]
        #expect(totals == [-5, -10, -15, 30, 30])
    }

    @Test func aClickMadeWhileTheLastOneIsOnItsWayGoesOnFromWhereThatOneGoes() {
        let tracker = PlayheadTracker()
        tracker.observe(playerSeconds: 1_000, isReady: true)
        for expected in [995.0, 990, 985] {
            let from = tracker.position(playerSeconds: 1_000.2, isReady: true) ?? 0
            tracker.beginSeek(to: SkipRule.target(from: from.rounded(), direction: .back, seconds: 5, duration: 2_700))
            #expect(tracker.position(playerSeconds: 1_000.3, isReady: true) == expected)
        }
        tracker.observe(playerSeconds: 1_000.4, isReady: true)
        #expect(tracker.lastGoodPosition == 985)
        #expect(tracker.hold(playerSeconds: 1_000.4, isReady: true) == 985)
        tracker.release()
        tracker.endSeek()
        #expect(tracker.position(playerSeconds: 985.1, isReady: true) == 985.1)
    }

    @Test func aRunOfClicksSeeksToTheNewestPlaceOnceTheOneOnItsWayLands() {
        func place(_ seconds: Double) -> SeekChase.Place { .init(absolute: seconds, playerTime: seconds, plays: true) }
        var chase = SeekChase()
        let first = [95.0, 90, 85].map { chase.ask(for: place($0)) }
        #expect(first == [true, false, false])
        let landing = chase.token
        let landings = [chase.landed(landing), chase.landed(landing)]
        #expect(landings == [.goOn(place(85)), nil])
        let early = chase.outOfPatience(chase.token)
        let overtaken = chase.ask(for: place(80))
        let late = chase.outOfPatience(chase.token)
        #expect(early == nil && !overtaken && late == place(80))
        let arrival = chase.landed(chase.token)
        #expect(arrival == .arrived(place(80)))
        #expect(chase.newest() == nil)
        let again = chase.ask(for: place(75))
        chase.reset()
        let forgotten = chase.landed(chase.token)
        #expect(again && forgotten == nil)
    }

    @Test func goingBackPastWhatTheServerMadeAsksForAWholeStretchAtOnce() {
        var runway = BackRunway(madeFrom: 1_000)
        let far = [1_100.0, 1_000, 970, 960].map { runway.extend(for: $0) }
        #expect(far == [nil, 940, nil, 900])
        let whileMade = [890.0, 899].map { runway.extend(for: $0, isBeingMade: true) }
        #expect(whileMade == [830, nil])
        var resumed = BackRunway(madeFrom: 1_000)
        let unasked = [1_003.0, 1_020, 930].map { resumed.extendUnasked(behind: $0, loaded: 40, pace: 30) }
        #expect(unasked == [883, nil, 810])
        #expect(resumed.extend(for: 850) == nil)
        var slow = BackRunway(madeFrom: 1_000)
        let paces = [3.0, 4].map { slow.extendUnasked(behind: 1_000, loaded: 40, pace: $0) }
        #expect(paces == [nil, 960])
        #expect(slow.extendUnasked(behind: 965, loaded: 20, pace: 30) == nil)
        var start = BackRunway(madeFrom: 20)
        let near = [15.0, 0].map { start.extend(for: $0) }
        #expect(near == [0, nil])
    }

    @Test func aPlaylistsSegmentsAreFoundByTheirTime() throws {
        let playlist = """
        #EXTM3U
        #EXT-X-TARGETDURATION:11
        #EXTINF:10.5, nodesc
        base/00000.ts
        #EXTINF:9.5,
        base/00001.ts
        #EXTINF:4,
        base/00002.ts
        #EXT-X-ENDLIST
        """
        let timeline = try #require(SegmentTimeline(playlist: playlist))
        #expect(timeline.starts == [0, 10.5, 20])
        #expect(timeline.address(at: 0) == "base/00000.ts")
        #expect(timeline.address(at: 10.5) == "base/00001.ts")
        #expect(timeline.address(at: 19.9) == "base/00001.ts")
        #expect(timeline.address(at: 500) == "base/00002.ts")
        let shown = timeline.segments(showing: 11...22)
        #expect(shown.map(\.address) == ["base/00001.ts", "base/00002.ts"])
        #expect(shown.map(\.end) == [20, .infinity])
        #expect(SegmentTimeline(playlist: "#EXTM3U") == nil)
    }

    @Test func skipAndHoldSettingsKeepToTheirChoices() {
        let keys = ["skipBackSeconds", "skipForwardSeconds", "holdLeftAction", "holdRightAction"]
        let saved = keys.map { UserDefaults.standard.object(forKey: $0) }
        defer { for (key, value) in zip(keys, saved) { UserDefaults.standard.set(value, forKey: key) } }
        keys.forEach { UserDefaults.standard.removeObject(forKey: $0) }
        #expect(Preferences.skipBackSeconds == 10)
        #expect(Preferences.holdRightAction == .scan)
        Preferences.skipForwardSeconds = 45
        #expect(Preferences.skipForwardSeconds == 45)
        Preferences.skipBackSeconds = 7
        #expect(Preferences.skipBackSeconds == 10)
        PreferenceSetting.holdLeft.select(SettingChoice(id: HoldAction.edge.rawValue, title: "Start Over", isSelected: false))
        #expect(Preferences.holdLeftAction == .edge)
        #expect(PreferenceSetting.holdLeft.valueLabel == "Start Over")
        #expect(PreferenceSetting.skipForward.valueLabel == "45 Seconds")
        #expect(PreferenceSetting.skipBack.choices.map(\.id) == SkipRule.choices)
    }
}
