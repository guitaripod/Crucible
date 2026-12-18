import Foundation
import Testing
@testable import CrucibleCore

struct PlaybackMarkerTrackerTests {
    private static let intro = PlexMarker(type: "intro", startTimeOffset: 12_000, endTimeOffset: 58_000, final: nil)
    private static let credits = PlexMarker(type: "credits", startTimeOffset: 2_000_000, endTimeOffset: 2_100_000, final: true)

    private func makeTracker(_ markers: [PlexMarker] = [PlaybackMarkerTrackerTests.intro, PlaybackMarkerTrackerTests.credits]) -> MarkerTracker {
        MarkerTracker(markers: markers)
    }

    private func introMarker() -> SkipMarker {
        SkipMarker(kind: .intro, startSecs: 12, endSecs: 58)
    }

    @Test func markerIsActiveFromItsStartUntilOneSecondBeforeItsEnd() {
        var tracker = makeTracker()
        #expect(tracker.evaluate(absolute: 11.99, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false) == .none)
        #expect(tracker.evaluate(absolute: 12, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false) == .showSkip(introMarker(), progress: 0))
        #expect(tracker.evaluate(absolute: 56.99, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false) != .hideSkip)
        #expect(tracker.evaluate(absolute: 57, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false) == .hideSkip)
    }

    @Test func buttonModeReportsProgressThroughTheMarker() {
        var tracker = makeTracker()
        let action = tracker.evaluate(absolute: 35, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(action == .showSkip(introMarker(), progress: 0.5))
    }

    @Test func leavingTheWindowHidesTheControlExactlyOnce() {
        var tracker = makeTracker()
        _ = tracker.evaluate(absolute: 20, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(tracker.evaluate(absolute: 90, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false) == .hideSkip)
        #expect(tracker.evaluate(absolute: 91, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false) == .none)
    }

    @Test func offModeNeverOffersAnything() {
        var tracker = makeTracker()
        #expect(tracker.evaluate(absolute: 20, mode: .off, outroMode: .button, upNextVisible: false, undoVisible: false) == .none)
    }

    @Test func switchingToOffHidesAControlThatWasShown() {
        var tracker = makeTracker()
        _ = tracker.evaluate(absolute: 20, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(tracker.evaluate(absolute: 21, mode: .off, outroMode: .button, upNextVisible: false, undoVisible: false) == .hideSkip)
    }

    @Test func automaticModeSkipsAnIntroOncePerMarkerStart() {
        var tracker = makeTracker()
        #expect(tracker.evaluate(absolute: 13, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false) == .autoSkip(introMarker()))
        #expect(tracker.evaluate(absolute: 14, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false) == .showSkip(introMarker(), progress: 2.0 / 46.0))
    }

    @Test func skipIntroOffStillOffersTheCreditsControl() {
        var tracker = makeTracker()
        let action = tracker.evaluate(absolute: 2_010, mode: .off, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(action == .showSkip(SkipMarker(kind: .credits, startSecs: 2_000, endSecs: 2_100), progress: 0.1))
    }

    @Test func outroOffNeverOffersTheCreditsControl() {
        var tracker = makeTracker()
        #expect(tracker.evaluate(absolute: 2_010, mode: .button, outroMode: .off, upNextVisible: false, undoVisible: false) == .none)
    }

    @Test func switchingOutroOffHidesACreditsControlThatWasShown() {
        var tracker = makeTracker()
        _ = tracker.evaluate(absolute: 2_010, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(tracker.evaluate(absolute: 2_011, mode: .button, outroMode: .off, upNextVisible: false, undoVisible: false) == .hideSkip)
    }

    @Test func outroOffLeavesTheIntroControlAlone() {
        var tracker = makeTracker()
        #expect(tracker.evaluate(absolute: 13, mode: .button, outroMode: .off, upNextVisible: false, undoVisible: false) == .showSkip(introMarker(), progress: 1.0 / 46.0))
    }

    @Test func automaticModeNeverSkipsCredits() {
        var tracker = makeTracker()
        let action = tracker.evaluate(absolute: 2_010, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(action == .showSkip(SkipMarker(kind: .credits, startSecs: 2_000, endSecs: 2_100), progress: 0.1))
    }

    @Test func theUndoConfirmationSuppressesTheControlButNotTheSkipItself() {
        var tracker = makeTracker()
        #expect(tracker.evaluate(absolute: 13, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: true) == .autoSkip(introMarker()))
        #expect(tracker.evaluate(absolute: 14, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: true) == .none)
        #expect(tracker.evaluate(absolute: 15, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false) != .none)
    }

    @Test func theUndoConfirmationHidesAControlAlreadyShown() {
        var tracker = makeTracker()
        _ = tracker.evaluate(absolute: 20, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(tracker.evaluate(absolute: 21, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: true) == .hideSkip)
    }

    @Test func theUpNextCardHidesTheControlAndHoldsBackAutomaticSkips() {
        var tracker = makeTracker()
        _ = tracker.evaluate(absolute: 12, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(tracker.evaluate(absolute: 13, mode: .automatic, outroMode: .button, upNextVisible: true, undoVisible: false) == .hideSkip)
        #expect(tracker.evaluate(absolute: 14, mode: .automatic, outroMode: .button, upNextVisible: true, undoVisible: false) == .none)
        #expect(tracker.evaluate(absolute: 15, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false) == .autoSkip(introMarker()))
    }

    @Test func aSeekBackIntoAnAlreadySkippedIntroOnlyOffersTheControl() {
        var tracker = makeTracker()
        _ = tracker.evaluate(absolute: 13, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false)
        _ = tracker.evaluate(absolute: 60, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false)
        let action = tracker.evaluate(absolute: 13, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(action == .showSkip(introMarker(), progress: 1.0 / 46.0))
    }

    @Test func unknownMarkerTypesBehaveLikeIntros() {
        var tracker = makeTracker([PlexMarker(type: "bookmark", startTimeOffset: 10_000, endTimeOffset: 40_000, final: nil)])
        let action = tracker.evaluate(absolute: 10, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(action == .showSkip(SkipMarker(kind: .intro, startSecs: 10, endSecs: 40), progress: 0))
    }

    @Test func commercialBreaksAreOfferedUnderTheirOwnName() {
        var tracker = makeTracker([PlexMarker(type: "commercial", startTimeOffset: 10_000, endTimeOffset: 40_000, final: nil)])
        let action = tracker.evaluate(absolute: 10, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false)
        #expect(action == .showSkip(SkipMarker(kind: .commercial, startSecs: 10, endSecs: 40), progress: 0))
        #expect(SkipMarker(kind: .commercial, startSecs: 0, endSecs: 1).title == "Skip Commercial")
    }

    @Test func chapterSegmentsAreOfferedButNeverSkippedAutomatically() {
        let recap = SkipMarker(kind: .recap, startSecs: 85, endSecs: 134, fromChapter: true)
        let intro = SkipMarker(kind: .intro, startSecs: 0, endSecs: 85, fromChapter: true)
        var tracker = MarkerTracker(segments: [intro, recap])
        #expect(tracker.evaluate(absolute: 1, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false) == .showSkip(intro, progress: 1.0 / 85.0))
        #expect(tracker.evaluate(absolute: 90, mode: .automatic, outroMode: .button, upNextVisible: false, undoVisible: false) == .showSkip(recap, progress: 5.0 / 49.0))
        #expect(tracker.evaluate(absolute: 90, mode: .off, outroMode: .button, upNextVisible: false, undoVisible: false) == .hideSkip)
        #expect(recap.title == "Skip Recap")
    }

    @Test func aShowsOwnOffLeavesAServerIntroThatSettingsWouldSkip() {
        var tracker = makeTracker()
        let own = tracker.evaluate(absolute: 20, upNextVisible: false, undoVisible: false) { kind in
            kind == .intro ? MarkerTracker.Rule(.off, isTitlesOwn: true) : MarkerTracker.Rule(.automatic)
        }
        #expect(own == .none)
        var following = makeTracker()
        #expect(following.evaluate(absolute: 20, upNextVisible: false, undoVisible: false) { _ in MarkerTracker.Rule(.automatic) } == .autoSkip(introMarker()))
    }

    @Test func aShowsOwnSkipAutomaticallyTakesChapterStretchesSettingsOnlyOffer() {
        let recap = SkipMarker(kind: .recap, startSecs: 85, endSecs: 134, fromChapter: true)
        var tracker = MarkerTracker(segments: [recap])
        #expect(tracker.evaluate(absolute: 90, upNextVisible: false, undoVisible: false) { _ in MarkerTracker.Rule(.automatic) } == .showSkip(recap, progress: 5.0 / 49.0))
        #expect(tracker.evaluate(absolute: 90, upNextVisible: false, undoVisible: false) { _ in MarkerTracker.Rule(.automatic, isTitlesOwn: true) } == .autoSkip(recap))
        #expect(tracker.evaluate(absolute: 91, upNextVisible: false, undoVisible: false) { _ in MarkerTracker.Rule(.automatic, isTitlesOwn: true) } == .showSkip(recap, progress: 6.0 / 49.0))
    }

    @Test func creditsAreOfferedUnderEveryOwnModeButOff() {
        let credits = SkipMarker(kind: .credits, startSecs: 2000, endSecs: 2100)
        for mode in SkipMode.allCases {
            var tracker = MarkerTracker(segments: [credits])
            let action = tracker.evaluate(absolute: 2010, upNextVisible: false, undoVisible: false) { _ in MarkerTracker.Rule(mode, isTitlesOwn: true) }
            #expect(action == (mode == .off ? .none : .showSkip(credits, progress: 0.1)))
        }
    }

    @Test func afterTheFirstEpisodeOffersTheIntroInTheEpisodeStartedAndSkipsItInTheOnesThatPlayOn() {
        let rule: (SkipKind) -> MarkerTracker.Rule = { _ in MarkerTracker.Rule(.afterFirstEpisode, isTitlesOwn: true) }
        var first = makeTracker()
        #expect(first.evaluate(absolute: 12, upNextVisible: false, undoVisible: false, titlesBefore: 0, rule: rule) == .showSkip(introMarker(), progress: 0))
        var second = makeTracker()
        #expect(second.evaluate(absolute: 12, upNextVisible: false, undoVisible: false, titlesBefore: 1, rule: rule) == .autoSkip(introMarker()))
        let credits = SkipMarker(kind: .credits, startSecs: 2000, endSecs: 2100)
        var closing = MarkerTracker(segments: [credits])
        #expect(closing.evaluate(absolute: 2010, upNextVisible: false, undoVisible: false, titlesBefore: 3, rule: rule) == .showSkip(credits, progress: 0.1))
    }

    @Test func afterTheFirstEpisodeUnderSettingsAloneOffersARecapEvenInALaterEpisode() {
        let recap = SkipMarker(kind: .recap, startSecs: 85, endSecs: 134, fromChapter: true)
        var tracker = MarkerTracker(segments: [recap])
        #expect(tracker.evaluate(absolute: 90, upNextVisible: false, undoVisible: false, titlesBefore: 2) { _ in MarkerTracker.Rule(.afterFirstEpisode) }
            == .showSkip(recap, progress: 5.0 / 49.0))
    }

    @Test func storedTypesRoundTripThroughADownload() {
        for segment in [SkipMarker(kind: .preview, startSecs: 1, endSecs: 2, fromChapter: true), SkipMarker(kind: .credits, startSecs: 3, endSecs: 4)] {
            let stored = PlexMarker(type: segment.storedType, startTimeOffset: 1000 * Int(segment.startSecs), endTimeOffset: 1000 * Int(segment.endSecs), final: nil)
            #expect(SkipMarker(stored) == segment)
        }
    }

    @Test func titlesNameTheKindOfMarker() {
        #expect(SkipMarker(kind: .intro, startSecs: 0, endSecs: 10).title == "Skip Intro")
        #expect(SkipMarker(kind: .credits, startSecs: 0, endSecs: 10).title == "Skip Credits")
    }

    @Test func emptyAndDegenerateMarkersNeverActivate() {
        var empty = makeTracker([])
        #expect(empty.evaluate(absolute: 5, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false) == .none)
        var collapsed = makeTracker([PlexMarker(type: "intro", startTimeOffset: 10_000, endTimeOffset: 10_500, final: nil)])
        #expect(collapsed.evaluate(absolute: 10, mode: .button, outroMode: .button, upNextVisible: false, undoVisible: false) == .none)
        #expect(SkipMarker(kind: .intro, startSecs: 5, endSecs: 5).progress(at: 5) == 0)
    }
}
