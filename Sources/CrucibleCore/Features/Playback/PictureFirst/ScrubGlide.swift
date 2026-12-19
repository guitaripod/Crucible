import Foundation

/// Turns travel across the picture into a place in the title the way a pointer's acceleration turns a mouse's travel into
/// travel on screen: a slow slide moves finely, about a minute and a half across the whole width, and a flick moves coarsely,
/// up to half the title across the width, so two flicks cross a film and a crawl finds a line of dialogue. Travel is measured
/// in widths of the surface, so a phone and a television feel the same.
package struct ScrubGlide: Sendable {
    package let duration: Double
    package let width: Double
    /// Where the scrub began on the title's timeline.
    package let origin: Double
    /// Where the scrub points now on the title's timeline.
    package private(set) var target: Double
    /// How fast the hand is moving, in widths a second, smoothed over the last few moves.
    package private(set) var speed: Double = 0

    /// Below this speed the scrub moves at its finest; above `flick` at its coarsest.
    package static let crawl = 0.25
    package static let flick = 2.5
    /// How much of each new move's speed the smoothed speed takes up.
    private static let smoothing = 0.35

    package init(from origin: Double, duration: Double, width: Double) {
        self.duration = max(duration, 0)
        self.width = max(width, 1)
        self.origin = min(max(origin, 0), Self.upperBound(duration))
        target = self.origin
    }

    /// The last place a scrub may land: a second before the end, so landing never reads as the title having finished.
    package static func upperBound(_ duration: Double) -> Double {
        max(duration - 1, 0)
    }

    /// How much of the title one width covers at a crawl.
    package static func fineSpan(duration: Double) -> Double {
        min(duration, 90)
    }

    /// How much of the title one width covers at a flick.
    package static func coarseSpan(duration: Double) -> Double {
        max(fineSpan(duration: duration), min(duration, max(duration * 0.5, 600)))
    }

    /// How much of the title one width covers at the speed the hand moves now.
    package var span: Double {
        let fine = Self.fineSpan(duration: duration)
        let coarse = Self.coarseSpan(duration: duration)
        return fine + (coarse - fine) * Self.ease((speed - Self.crawl) / (Self.flick - Self.crawl))
    }

    /// How much of the title `points` of travel cover at the speed the hand moves now: the reach of a detent.
    package func reach(points: Double) -> Double {
        points / width * span
    }

    /// The hand moved `points` along the surface (positive towards the end) over `seconds`.
    package mutating func move(by points: Double, over seconds: Double) {
        guard duration > 0, points != 0 else { return }
        let elapsed = seconds > 0 ? seconds : 1.0 / 120
        let now = abs(points) / width / elapsed
        speed += (now - speed) * Self.smoothing
        target = min(max(target + points / width * span, 0), Self.upperBound(duration))
    }

    /// Puts the scrub at `seconds` outright, for a surface where a place along it is a place in the title (the base under a
    /// fold, a pointer on the hairline).
    package mutating func place(at seconds: Double) {
        target = min(max(seconds, 0), Self.upperBound(duration))
    }

    /// How fast a held key or d-pad moves through a title of `duration` after being held `held` seconds, in seconds of the
    /// title a second: ten at first, then speeding up over three seconds to a fortieth of the title (at least a minute), so a
    /// short hold finds a moment and a long one crosses a film.
    package static func holdSpeed(held: Double, duration: Double) -> Double {
        let fastest = max(60, duration / 40)
        let ramp = min(max((held - 0.4) / 2.6, 0), 1)
        return 10 + (fastest - 10) * ramp * ramp
    }

    /// The hand stopped: the next move starts from a crawl.
    package mutating func rest() {
        speed = 0
    }

    /// Smoothstep on 0...1, flat at both ends so the change from fine to coarse is never felt as a step.
    private static func ease(_ value: Double) -> Double {
        let clamped = min(max(value, 0), 1)
        return clamped * clamped * (3 - 2 * clamped)
    }
}

/// The places a scrub catches on: where it began, each chapter, the end of an intro or a recap, and the start of the
/// credits. A scrub passing within reach of one stops there until the hand has moved well past it, so the picture comes to
/// rest on the cut instead of a second either side, and coming back to where it began is one slide.
package struct ScrubDetents: Sendable {
    package enum Kind: Equatable, Sendable {
        case origin
        case chapter(String)
        case afterIntro
        case afterRecap
        case credits

        package var label: String {
            switch self {
            case .origin: return String(localized: "Where You Were", comment: "Picture First: the scrub came back to where it began")
            case .chapter(let title): return title
            case .afterIntro: return String(localized: "After the Intro", comment: "Picture First: the scrub rests where the intro ends")
            case .afterRecap: return String(localized: "After the Recap", comment: "Picture First: the scrub rests where the recap ends")
            case .credits: return String(localized: "Credits", comment: "Picture First: the scrub rests where the credits begin")
            }
        }
    }

    package struct Detent: Equatable, Sendable {
        package let seconds: Double
        package let kind: Kind

        package init(seconds: Double, kind: Kind) {
            self.seconds = seconds
            self.kind = kind
        }
    }

    /// How much further than its reach the hand has to move before a detent lets go.
    package static let hold = 1.6

    package let detents: [Detent]
    /// The detent the scrub rests on now.
    package private(set) var held: Detent?

    package init(detents: [Detent]) {
        self.detents = detents.sorted { $0.seconds < $1.seconds }
    }

    /// The detents of a title: where the scrub began, its chapters after the first, where its intro and recap end, and where
    /// its credits begin. Two closer than a second are one, the more telling kept.
    package init(origin: Double, chapters: [PlexChapter], segments: [SkipMarker]) {
        var all = [Detent(seconds: origin, kind: .origin)]
        for segment in segments {
            switch segment.kind {
            case .intro: all.append(Detent(seconds: segment.endSecs, kind: .afterIntro))
            case .recap: all.append(Detent(seconds: segment.endSecs, kind: .afterRecap))
            case .credits: all.append(Detent(seconds: segment.startSecs, kind: .credits))
            case .preview, .ending, .commercial: break
            }
        }
        for chapter in ChapterList.playable(chapters) where chapter.startSecs > 1 {
            all.append(Detent(seconds: chapter.startSecs, kind: .chapter(chapter.title)))
        }
        var kept: [Detent] = []
        for detent in all.sorted(by: { $0.seconds < $1.seconds }) {
            if let last = kept.last, detent.seconds - last.seconds < 1 {
                if Self.rank(detent.kind) > Self.rank(last.kind) { kept[kept.count - 1] = detent }
                continue
            }
            kept.append(detent)
        }
        self.init(detents: kept)
    }

    /// Where a scrub whose hand points at `raw` shows, given how much of the title the detent's reach is at the hand's speed.
    /// A detent caught on stays until the hand is `hold` reaches past it.
    package mutating func resolve(_ raw: Double, reach: Double) -> Double {
        if let held, abs(raw - held.seconds) <= reach * Self.hold { return held.seconds }
        held = detents
            .filter { abs($0.seconds - raw) <= reach }
            .min { abs($0.seconds - raw) < abs($1.seconds - raw) }
        return held?.seconds ?? raw
    }

    /// Lets go of whatever detent is held, for a scrub put somewhere outright.
    package mutating func release() {
        held = nil
    }

    /// Which of two detents a second apart says more: a skip's edge over a chapter's start, both over where the scrub began.
    private static func rank(_ kind: Kind) -> Int {
        switch kind {
        case .origin: return 0
        case .chapter: return 1
        case .afterIntro, .afterRecap, .credits: return 2
        }
    }
}

/// Taps on the picture where no control is drawn. The middle plays and pauses at once. A side waits a moment for a second tap,
/// which skips back on the left and ahead on the right; every tap after that on the same side skips again at once while the
/// run goes on, so three taps skip twice and five skip four times. A single tap on a side that gets no second plays and pauses.
package struct PictureTaps: Sendable {
    package enum Zone: Equatable, Sendable {
        case back
        case middle
        case ahead
    }

    package enum Outcome: Equatable, Sendable {
        /// Nothing yet: a side tap waits for its second until `decidesAt`.
        case waiting
        case togglePlayback
        /// A skip in `direction`, the `run`-th of the run.
        case skip(SkipRule.Direction, run: Int)
    }

    /// How soon a second tap must come to make a skip of the first.
    package static let doubleTap = 0.3
    /// How soon each further tap must come to keep a run of skips going.
    package static let runGap = 0.8

    private var pending: (zone: Zone, at: Double)?
    private var run: (direction: SkipRule.Direction, count: Int, at: Double)?

    package init() {}

    /// The zone of a tap `x` points along a surface `width` points wide: the outer thirds are the sides.
    package static func zone(x: Double, width: Double) -> Zone {
        guard width > 0 else { return .middle }
        let along = x / width
        if along < 1.0 / 3 { return .back }
        if along > 2.0 / 3 { return .ahead }
        return .middle
    }

    /// When a waiting side tap turns into play and pause if no second tap comes.
    package var decidesAt: Double? {
        pending.map { $0.at + Self.doubleTap }
    }

    /// Whether a run of skips is going in `direction` at `time`.
    package func isRunning(_ direction: SkipRule.Direction, at time: Double) -> Bool {
        guard let run else { return false }
        return run.direction == direction && time - run.at <= Self.runGap
    }

    package mutating func tap(_ zone: Zone, at time: Double) -> Outcome {
        guard zone != .middle else {
            pending = nil
            run = nil
            return .togglePlayback
        }
        let direction: SkipRule.Direction = zone == .back ? .back : .forward
        if let current = run, isRunning(direction, at: time) {
            run = (direction, current.count + 1, time)
            return .skip(direction, run: current.count + 1)
        }
        run = nil
        if let waiting = pending, waiting.zone == zone, time - waiting.at <= Self.doubleTap {
            pending = nil
            run = (direction, 1, time)
            return .skip(direction, run: 1)
        }
        pending = (zone, time)
        return .waiting
    }

    /// Time has passed to `time`: a side tap whose second never came plays or pauses.
    package mutating func settle(at time: Double) -> Outcome? {
        guard let waiting = pending, time - waiting.at >= Self.doubleTap - 0.001 else { return nil }
        pending = nil
        return .togglePlayback
    }
}
