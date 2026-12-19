import Foundation
import Testing

@testable import CrucibleCore

@Suite("Picture First: the glide")
struct ScrubGlideTests {
    private static let film = 7200.0
    private static let episode = 1320.0

    /// Slides `points` across a surface in `steps` equal moves, each `seconds` long.
    private static func slide(_ glide: inout ScrubGlide, points: Double, steps: Int, seconds: Double) {
        for _ in 0..<steps { glide.move(by: points / Double(steps), over: seconds / Double(steps)) }
    }

    @Test func aCrawlAcrossTheWholeWidthMovesAMinuteAndAHalfAtMost() {
        for width in [320.0, 700.0, 1366.0, 1920.0] {
            var glide = ScrubGlide(from: 3000, duration: Self.film, width: width)
            Self.slide(&glide, points: width, steps: 240, seconds: width / (width * 0.1))
            #expect(glide.target - 3000 <= 90.0001)
            #expect(glide.target - 3000 >= 89)
        }
    }

    @Test func twoFlicksCrossAFilmAndAnEpisode() {
        for duration in [Self.film, Self.episode] {
            var glide = ScrubGlide(from: 0, duration: duration, width: 700)
            for _ in 0..<2 {
                Self.slide(&glide, points: 700, steps: 12, seconds: 0.1)
                glide.rest()
            }
            #expect(glide.target >= ScrubGlide.upperBound(duration) - 1)
        }
    }

    @Test func aPhoneAndATelevisionFeelTheSame() {
        var phone = ScrubGlide(from: 1000, duration: Self.film, width: 390)
        var television = ScrubGlide(from: 1000, duration: Self.film, width: 1920)
        Self.slide(&phone, points: 195, steps: 30, seconds: 0.5)
        Self.slide(&television, points: 960, steps: 30, seconds: 0.5)
        #expect(abs(phone.target - television.target) < 0.0001)
    }

    @Test func movesTheWayTheHandMovesAndMirrorsExactly() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let moves = (0..<Int.random(in: 1...60, using: &rng)).map { _ in
                (Double.random(in: 0.5...40, using: &rng), Double.random(in: 0.004...0.05, using: &rng))
            }
            var ahead = ScrubGlide(from: 3600, duration: Self.film, width: 800)
            var back = ScrubGlide(from: 3600, duration: Self.film, width: 800)
            var previous = ahead.target
            for (points, seconds) in moves {
                ahead.move(by: points, over: seconds)
                back.move(by: -points, over: seconds)
                #expect(ahead.target >= previous)
                previous = ahead.target
            }
            guard ahead.target < ScrubGlide.upperBound(Self.film), back.target > 0 else { continue }
            #expect(abs((ahead.target - 3600) + (back.target - 3600)) < 0.0001)
        }
    }

    @Test func neverLeavesTheTitleAndComesStraightBackFromItsEdge() {
        var glide = ScrubGlide(from: 10, duration: Self.episode, width: 400)
        Self.slide(&glide, points: -4000, steps: 50, seconds: 0.2)
        #expect(glide.target == 0)
        glide.rest()
        glide.move(by: 4, over: 0.05)
        #expect(glide.target > 0)
        Self.slide(&glide, points: 40_000, steps: 50, seconds: 0.2)
        #expect(glide.target == ScrubGlide.upperBound(Self.episode))
    }

    @Test func aTitleWithNoLengthStaysPut() {
        var glide = ScrubGlide(from: 50, duration: 0, width: 400)
        glide.move(by: 300, over: 0.1)
        #expect(glide.target == 0)
    }

    @Test func aShortClipCrossesInOneSlowWidth() {
        var glide = ScrubGlide(from: 0, duration: 30, width: 400)
        Self.slide(&glide, points: 400, steps: 100, seconds: 10)
        #expect(glide.target == ScrubGlide.upperBound(30))
    }
}

@Suite("Picture First: detents")
struct ScrubDetentsTests {
    private static let chapters = [
        PlexChapter(index: 1, tag: "Cold Open", startTimeOffset: 0, endTimeOffset: 90_000, thumb: nil),
        PlexChapter(index: 2, tag: "Night Shift", startTimeOffset: 600_000, endTimeOffset: 1_200_000, thumb: nil),
        PlexChapter(index: 3, tag: nil, startTimeOffset: 1_200_400, endTimeOffset: 1_300_000, thumb: nil),
    ]
    private static let segments = [
        SkipMarker(kind: .intro, startSecs: 60, endSecs: 92),
        SkipMarker(kind: .credits, startSecs: 1_200, endSecs: 1_300),
    ]

    @Test func aTitleCatchesWhereItBeganItsChaptersAndItsSkips() {
        let detents = ScrubDetents(origin: 300, chapters: Self.chapters, segments: Self.segments)
        #expect(detents.detents.map(\.seconds) == [92, 300, 600, 1_200])
        #expect(detents.detents.map(\.kind) == [.afterIntro, .origin, .chapter("Night Shift"), .credits])
    }

    @Test func catchesWithinReachAndLetsGoOnlyWellPastIt() {
        var detents = ScrubDetents(origin: 300, chapters: Self.chapters, segments: Self.segments)
        #expect(detents.resolve(590, reach: 5) == 590)
        #expect(detents.resolve(596, reach: 5) == 600)
        #expect(detents.held?.kind == .chapter("Night Shift"))
        #expect(detents.resolve(607.9, reach: 5) == 600)
        #expect(detents.resolve(608.1, reach: 5) == 608.1)
        #expect(detents.held == nil)
    }

    @Test func anyScrubComesBackToWhereItBegan() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<200 {
            let origin = Double.random(in: 0...1300, using: &rng)
            var detents = ScrubDetents(origin: origin, chapters: [], segments: [])
            let reach = Double.random(in: 0.5...30, using: &rng)
            let near = origin + Double.random(in: -reach...reach, using: &rng)
            #expect(detents.resolve(near, reach: reach) == origin)
        }
    }

    @Test func neverMovesAScrubFurtherThanHoldReaches() {
        var rng = SystemRandomNumberGenerator()
        var detents = ScrubDetents(origin: 300, chapters: Self.chapters, segments: Self.segments)
        var raw = 0.0
        for _ in 0..<5_000 {
            raw = min(max(raw + Double.random(in: -6...8, using: &rng), 0), 1_320)
            let reach = Double.random(in: 1...10, using: &rng)
            let shown = detents.resolve(raw, reach: reach)
            #expect(abs(shown - raw) <= reach * ScrubDetents.hold + 0.0001)
        }
    }
}

@Suite("Picture First: taps")
struct PictureTapsTests {
    @Test func theMiddlePlaysAndPausesAtOnce() {
        var taps = PictureTaps()
        #expect(taps.tap(.middle, at: 0) == .togglePlayback)
        #expect(taps.decidesAt == nil)
    }

    @Test func aSingleSideTapWaitsThenPlaysAndPauses() {
        var taps = PictureTaps()
        #expect(taps.tap(.ahead, at: 1) == .waiting)
        #expect(taps.settle(at: 1.1) == nil)
        #expect(taps.settle(at: 1.3) == .togglePlayback)
        #expect(taps.settle(at: 1.5) == nil)
    }

    @Test func aDoubleTapSkipsAndEveryTapAfterSkipsAgain() {
        var taps = PictureTaps()
        #expect(taps.tap(.back, at: 0) == .waiting)
        #expect(taps.tap(.back, at: 0.2) == .skip(.back, run: 1))
        #expect(taps.settle(at: 0.6) == nil)
        #expect(taps.tap(.back, at: 0.7) == .skip(.back, run: 2))
        #expect(taps.tap(.back, at: 1.3) == .skip(.back, run: 3))
        #expect(taps.tap(.back, at: 3) == .waiting)
    }

    @Test func turningToTheOtherSideOrTheMiddleEndsTheRun() {
        var taps = PictureTaps()
        _ = taps.tap(.ahead, at: 0)
        #expect(taps.tap(.ahead, at: 0.1) == .skip(.forward, run: 1))
        #expect(taps.tap(.back, at: 0.3) == .waiting)
        #expect(taps.tap(.back, at: 0.4) == .skip(.back, run: 1))
        #expect(taps.tap(.middle, at: 0.5) == .togglePlayback)
        #expect(!taps.isRunning(.back, at: 0.6))
    }

    @Test func slowTapsOnASideNeverSkip() {
        var taps = PictureTaps()
        #expect(taps.tap(.ahead, at: 0) == .waiting)
        #expect(taps.settle(at: 0.31) == .togglePlayback)
        #expect(taps.tap(.ahead, at: 0.45) == .waiting)
    }

    @Test func zonesAreThirds() {
        #expect(PictureTaps.zone(x: 10, width: 300) == .back)
        #expect(PictureTaps.zone(x: 150, width: 300) == .middle)
        #expect(PictureTaps.zone(x: 290, width: 300) == .ahead)
        #expect(PictureTaps.zone(x: 5, width: 0) == .middle)
    }
}

@Suite("Picture First: where the readout goes")
struct QuietReadoutTests {
    private typealias Box = QuietReadout.Box
    /// An iPhone's readout at the default text size: a 15-point time 8 points under a 2-point line, and up to "1:23:45".
    private let phone = QuietReadout.Reach(beneath: 27, aside: 72)
    /// The Apple TV's: a 34-point time 16 points under a 5-point line.
    private let television = QuietReadout.Reach(beneath: 59, aside: 160)

    @Test func anUprightPhoneKeepsItInTheBlackUnderThePicture() {
        let room = Box(x: 0, y: 0, width: 393, height: 852)
        let picture = Box(x: 0, y: 315, width: 393, height: 221)
        #expect(QuietReadout.spot(room: room, picture: picture, bottomInset: 34, reach: phone) == .under(line: 548))
    }

    @Test func aPhoneHeldFlatPutsTheTimesInTheBarsBesideAWidescreenPicture() {
        let room = Box(x: 0, y: 0, width: 852, height: 393)
        let picture = Box(x: 77, y: 0, width: 698, height: 393)
        #expect(QuietReadout.spot(room: room, picture: picture, bottomInset: 21, reach: phone) == .beside(line: 358, bar: 77))
    }

    @Test func aPictureThatFillsTheRoomTakesItOnItsFoot() {
        let room = Box(x: 0, y: 0, width: 1920, height: 1080)
        #expect(QuietReadout.spot(room: room, picture: room, bottomInset: 0, reach: television) == .over(line: 1066))
    }

    @Test func theLineIsAlwaysOnScreenAndNeverInsideAPictureWithBlackBelowIt() {
        var rng = SystemRandomNumberGenerator()
        for _ in 0..<500 {
            let room = Box(x: 0, y: 0, width: .random(in: 200...2000, using: &rng), height: .random(in: 200...2000, using: &rng))
            let aspect = Double.random(in: 1.2...2.6, using: &rng)
            let width = min(room.width, room.height * aspect)
            let height = width / aspect
            let picture = Box(x: (room.width - width) / 2, y: (room.height - height) / 2, width: width, height: height)
            let inset = Double.random(in: 0...40, using: &rng)
            let reach = QuietReadout.Reach(beneath: .random(in: 20...90, using: &rng), aside: .random(in: 50...200, using: &rng))
            let spot = QuietReadout.spot(room: room, picture: picture, bottomInset: inset, reach: reach)
            #expect(spot.line > 0 && spot.line < room.maxY - inset)
            switch spot {
            case .under(let line):
                #expect(line > picture.maxY)
                #expect(line + reach.beneath <= room.maxY - inset)
            case .beside(_, let bar):
                #expect(bar >= reach.aside)
            case .over:
                break
            }
        }
    }

    @Test func aBandTooShortForTheTimePutsItOnThePicturesFoot() {
        let deck = Box(x: 0, y: 0, width: 1280, height: 800)
        let widescreen = Box(x: 0, y: 40, width: 1280, height: 720)
        #expect(QuietReadout.spot(room: deck, picture: widescreen, bottomInset: 0, reach: phone) == .under(line: 772))
        #expect(QuietReadout.spot(room: deck, picture: widescreen, bottomInset: 0, reach: television) == .over(line: 746))
    }

    @Test func barsTooNarrowForTheLongestTimeLeaveItOnThePicture() {
        let room = Box(x: 0, y: 0, width: 1920, height: 1080)
        let threeByTwo = Box(x: 150, y: 0, width: 1620, height: 1080)
        #expect(QuietReadout.spot(room: room, picture: threeByTwo, bottomInset: 60, reach: phone) == .beside(line: 1006, bar: 150))
        #expect(QuietReadout.spot(room: room, picture: threeByTwo, bottomInset: 60, reach: television) == .over(line: 1006))
    }
}

@Suite("Picture First: the jog wheel")
struct JogDialTests {
    /// Turns the dial `laps` times round at `radius`, in `steps` readings a lap, `seconds` per lap; clockwise when `laps` > 0.
    private static func circle(_ dial: inout JogDial, laps: Double, steps: Int = 48, radius: Double = 0.9, seconds: Double = 1) -> Double {
        var total = 0.0
        let count = Int(abs(laps) * Double(steps))
        for step in 0...count {
            let angle = Double(step) / Double(steps) * 2 * .pi * (laps < 0 ? -1 : 1)
            total += dial.turns(x: cos(angle) * radius, y: sin(angle) * radius, over: seconds / Double(steps))
        }
        return total
    }

    @Test func aClockwiseLapIsOneTurnAndAnticlockwiseIsMinusOne() {
        var dial = JogDial()
        #expect(abs(Self.circle(&dial, laps: 1) - 1) < 0.0001)
        var back = JogDial()
        #expect(abs(Self.circle(&back, laps: -2) + 2) < 0.0001)
    }

    @Test func aStickAtRestOrNudgedTurnsNothing() {
        var dial = JogDial()
        #expect(Self.circle(&dial, laps: 3, radius: 0.3) == 0)
        #expect(!dial.isEngaged)
    }

    @Test func aFlickThroughTheMiddleTurnsNothing() {
        var dial = JogDial()
        #expect(dial.turns(x: 1, y: 0, over: 0.016) == 0)
        #expect(dial.turns(x: -1, y: 0.05, over: 0.016) == 0)
        #expect(dial.turns(x: 1, y: 0, over: 0.016) == 0)
    }

    @Test func aSlowTurnIsFineAndAQuickOneCoarse() {
        var slow = JogDial()
        let slowTurns = Self.circle(&slow, laps: 1, seconds: 4)
        #expect(abs(slow.seconds(for: slowTurns) - JogDial.fineTurn) < 0.5)
        var quick = JogDial()
        let quickTurns = Self.circle(&quick, laps: 4, seconds: 0.2)
        #expect(quick.seconds(for: quickTurns / 4) > JogDial.coarseTurn * 0.9)
    }
}

@Suite("Picture First: words")
struct PictureFirstCopyTests {
    @Test func shiftsAndSkipsReadWithTheirSign() {
        #expect(PictureFirst.shift(150) == "+2:30")
        #expect(PictureFirst.shift(-45) == "−0:45")
        #expect(PictureFirst.skipped(30) == "+30 s")
        #expect(PictureFirst.skipped(-120) == "−2 min")
        #expect(PictureFirst.skipped(-90) == "−90 s")
    }

    @Test func isOfferedInPlaybackOnEveryPlatform() {
        for platform in [SettingsPlatform.phone, .tv, .linux] {
            #expect(SettingsCatalog.entries(on: platform).contains { $0.item == .preference(.pictureFirst) && $0.category == .playback })
        }
    }
}
