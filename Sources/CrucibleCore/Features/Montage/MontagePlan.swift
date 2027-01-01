import Foundation

/// A title whose card can play a montage while the viewer rests on it.
package struct MontageSubject: Hashable, Sendable {
    package enum Kind: Sendable {
        /// A film, an episode or a clip: one file.
        case single
        /// A show or a season, whose scenes come from its episodes.
        case series
    }

    package let id: String
    package let kind: Kind

    package init(id: String, kind: Kind) {
        self.id = id
        self.kind = kind
    }

    /// Nil for what has no picture of its own, and for an episode whose picture the viewer keeps covered.
    package init?(_ item: PlexMetadata) {
        guard let kind = Self.kind(of: item.mediaType), ServerSeat.isTitle(item.id), !MontagePlan.isCovered(item) else { return nil }
        self.init(id: item.id, kind: kind)
    }

    /// The title a Plex `type` and rating key name; nil for a type without a picture of its own.
    package init?(ratingKey: String?, type: String?) {
        guard let ratingKey, ServerSeat.isTitle(ratingKey), let type, let kind = Self.kind(of: type) else { return nil }
        self.init(id: ratingKey, kind: kind)
    }

    /// A title found outside the server, once it is known to be on it.
    package init?(_ item: DiscoveryItem, availability: DiscoveryAvailability) {
        self.init(ratingKey: availability.ratingKey, type: item.kind == .movie ? "movie" : "show")
    }

    private static func kind(of type: String) -> Kind? {
        switch type {
        case "movie", "episode", "clip": .single
        case "show", "season": .series
        default: nil
        }
    }
}

/// One moment of a montage: the title it is from and where in it.
package struct MontageScene: Hashable, Sendable {
    /// Where the server keeps a scene's still.
    package enum Still: Hashable, Sendable {
        /// These bytes of the preview index at this path.
        case bytes(Range<Int>, of: String)
        /// This place on one of the part's sheets.
        case place(StillSheets.Place, on: StillSheets)
    }

    package let item: String
    package let part: Int
    package let seconds: Double
    /// Nil where the server has made no stills.
    package let still: Still?
}

/// Which moments of a title its montage shows. They are spread over the stretch the viewer may see of it: all of what they
/// watched, up to where they stopped in what they started, and the opening of what they have not, so a montage gives away no
/// more than the back of the box. Openings and closing credits stay out.
package enum MontagePlan {
    package static let sceneCount = 8
    /// The most episodes a show's scenes come from.
    static let mostEpisodes = 4
    /// How far into an unseen title its scenes reach. A film nobody matched to a catalogue is a recording or a home video,
    /// with no story to give away but perhaps a result, so its last part alone stays out.
    static let unseenReach = 0.3
    static let unmatchedReach = 0.7
    /// Black, logos and titles lie before this share of a title, and before this many seconds of a long one.
    private static let openingShare = 0.04
    private static let longestOpening = 120.0
    /// Where a watched title without a credits marker is taken to have ended.
    private static let closingShare = 0.94
    private static let shortestTitle = 20.0
    /// The most sheets one title's stills are cut from. A sheet of a film is a megabyte and a hundred stills.
    static let mostSheets = 2

    package static func isCovered(_ item: PlexMetadata) -> Bool {
        item.mediaType == "episode" && CoverBook.shared.covers(.episodePictures, of: CoverSubject(item))
    }

    /// The stretch of `item` its scenes may come from, in seconds; nil when it is too short to have scenes.
    static func reach(into item: PlexMetadata) -> ClosedRange<Double>? {
        let duration = item.durationSecs
        guard duration >= shortestTitle else { return nil }
        let start = min(duration * openingShare, longestOpening)
        let credits = PlexMarker.firstCreditsStart(in: item.Marker ?? []) ?? duration
        let close = min(duration * closingShare, credits)
        let end: Double
        if item.isWatched || item.mediaType == "clip" {
            end = close
        } else {
            let isMatched = item.guid == nil || LibraryDuplicates.isMatched(item)
            end = min(max(duration * (isMatched ? unseenReach : unmatchedReach), item.continueSecs), close)
        }
        return end > start ? start...end : nil
    }

    /// The episodes a show's or season's scenes come from, in order: some of those watched, spread over them, and the one
    /// to watch next; the first episode when none is watched. Specials count only when there is nothing else.
    static func episodes(of leaves: [PlexMetadata]) -> [PlexMetadata] {
        let playable = leaves.filter { $0.mediaType == "episode" && !isCovered($0) }
        let regular = playable.filter { ($0.parentIndex ?? 1) > 0 }
        let listed = regular.isEmpty ? playable : regular
        let seen = listed.filter(\.isWatched)
        guard let last = listed.lastIndex(where: \.isWatched) else { return Array(listed.prefix(1)) }
        let offered = seen + listed[(last + 1)...].prefix(1)
        guard offered.count > mostEpisodes else { return offered }
        return (0..<mostEpisodes).map { offered[$0 * (offered.count - 1) / (mostEpisodes - 1)] }
    }

    /// `count` scenes of `item`, one from each equal stretch of its reach. With a preview index each is the stretch's still
    /// that takes the most bytes, which is the one with the most in it: black, fades and empty walls compress to nothing. Two
    /// stills of the very same size are the same picture come round again, which is shown once.
    static func scenes(of item: PlexMetadata, index: BIFIndex?, count: Int) -> [MontageScene] {
        guard count > 0, let part = item.Media?.first?.Part?.first, let reach = reach(into: item) else { return [] }
        let intros = (item.Marker ?? []).filter(\.isIntro).map { $0.startSecs...max($0.startSecs, $0.endSecs) }
        if let sheets = part.Stills, sheets.isUsable {
            return stills(of: sheets, in: reach, outside: intros, count: count).map { still in
                MontageScene(item: item.id, part: part.id, seconds: Double(still) * sheets.seconds, still: .place(sheets.place(of: still), on: sheets))
            }
        }
        let length = (reach.upperBound - reach.lowerBound) / Double(count)
        var shown = Set<Int>()
        return (0..<count).compactMap { number in
            let start = reach.lowerBound + length * Double(number)
            guard let index else {
                let middle = start + length / 2
                let moment = intros.first { $0.contains(middle) }.map { min($0.upperBound + 1, reach.upperBound) } ?? middle
                return MontageScene(item: item.id, part: part.id, seconds: moment, still: nil)
            }
            let fitting = index.frames.filter { frame in
                frame.seconds >= start && frame.seconds <= start + length * 0.8 && !intros.contains { $0.contains(frame.seconds) }
            }
            let fresh = fitting.filter { !shown.contains($0.bytes.count) }
            let best = (fresh.isEmpty ? fitting : fresh).max { $0.bytes.count < $1.bytes.count }
            if let best { shown.insert(best.bytes.count) }
            return best.map { MontageScene(item: item.id, part: part.id, seconds: $0.seconds, still: .bytes($0.bytes, of: part.stillsPath)) }
        }
    }

    /// `count` stills of `reach`, evenly apart on no more than `mostSheets` sheets, which lie evenly in it themselves.
    private static func stills(of sheets: StillSheets, in reach: ClosedRange<Double>, outside intros: [ClosedRange<Double>], count: Int) -> [Int] {
        let first = sheets.still(at: reach.lowerBound) + 1, last = sheets.still(at: reach.upperBound)
        guard first <= last else { return [] }
        let fitting = (first...last).filter { still in !intros.contains { $0.contains(Double(still) * sheets.seconds) } }
        let touched = Set(fitting.map { sheets.place(of: $0).sheet }).sorted()
        let fetched = Set((0..<min(mostSheets, touched.count)).map { touched[(2 * $0 + 1) * touched.count / (2 * min(mostSheets, touched.count))] })
        let offered = fitting.filter { fetched.contains(sheets.place(of: $0).sheet) }
        let given = min(count, offered.count)
        return (0..<given).map { offered[(2 * $0 + 1) * offered.count / (2 * given)] }
    }

    /// How many scenes each of `count` titles gives, as even as they divide, the first ones giving the odd ones.
    static func share(among count: Int) -> [Int] {
        guard count > 0 else { return [] }
        return (0..<count).map { sceneCount / count + ($0 < sceneCount % count ? 1 : 0) }
    }
}

/// How a montage of stills moves: each one holds the frame for a moment, drifting, and the next fades in over it, round and
/// round.
package enum MontageMotion {
    /// How long the viewer rests on a card before its montage starts.
    package static let rest = Duration.milliseconds(450)
    package static let hold = 1.4
    package static let fade = 0.35
    /// How much a still grows while it shows.
    package static let growth = 0.07
    /// How long the montage takes to come in over the artwork, and to give it back.
    package static let entrance = 0.35
    package static let exit = 0.2
    /// How long a montage goes round before it gives the artwork back, so a screen left alone comes to rest.
    package static let longest = 180.0

    package struct Pose: Equatable, Sendable {
        package let still: Int
        /// The one after it, and how far that has faded in.
        package let next: Int
        package let blend: Double
        /// How far the still and the next one are through their time in the frame, from 0 to 1.
        package let progress: Double
        package let nextProgress: Double
    }

    /// Which of `count` stills shows `elapsed` seconds in.
    package static func pose(at elapsed: Double, count: Int) -> Pose {
        guard count > 0, elapsed.isFinite else { return Pose(still: 0, next: 0, blend: 0, progress: 0, nextProgress: 0) }
        let turn = Int(max(elapsed, 0) / hold)
        let into = max(elapsed, 0) - Double(turn) * hold
        let coming = max(into - (hold - fade), 0)
        let life = hold + fade
        return Pose(still: turn % count, next: (turn + 1) % count, blend: smooth(coming / fade), progress: (into + (turn == 0 ? 0 : fade)) / life,
                    nextProgress: coming / life)
    }

    private static func smooth(_ value: Double) -> Double {
        let bounded = min(max(value, 0), 1)
        return bounded * bounded * (3 - 2 * bounded)
    }

    /// Where a wide picture sits in a narrower card, from 0 (its left edge) to 1: near the middle, where the subject is, and
    /// drifting the other way with every still.
    package static func pan(still: Int, progress: Double) -> Double {
        let travelled = 0.4 + 0.2 * min(max(progress, 0), 1)
        return still.isMultiple(of: 2) ? travelled : 1 - travelled
    }
}

/// The black bars every still of a title carries, so its montage fills the card with the picture alone.
package enum MontageBars {
    /// One still's brightness, a byte a pixel, row by row.
    package struct Still: Sendable {
        let width: Int
        let height: Int
        let brightness: [UInt8]

        package init(width: Int, height: Int, brightness: [UInt8]) {
            self.width = width
            self.height = height
            self.brightness = brightness
        }
    }

    /// The most of a side taken for a bar: a 2.76:1 film in a 16:9 frame has 18% at the top and at the bottom, and a 4:3 one
    /// 12.5% at either side.
    private static let widestBar = 0.2
    /// A bar's pixels stay under this, with room for what JPEG leaves around its edge.
    private static let black: UInt8 = 30

    /// How much larger the picture is drawn so that the bars all the stills share fall outside the card; 1 without bars.
    package static func zoom(for stills: [Still]) -> Double {
        let measured = stills.filter { $0.width > 0 && $0.height > 0 && $0.brightness.count == $0.width * $0.height }
        guard !measured.isEmpty else { return 1 }
        let level = measured.map { still in
            bar(length: still.height) { row in (0..<still.width).allSatisfy { still.brightness[row * still.width + $0] < black } }
        }.min() ?? 0
        let upright = measured.map { still in
            bar(length: still.width) { column in (0..<still.height).allSatisfy { still.brightness[$0 * still.width + column] < black } }
        }.min() ?? 0
        return 1 / (1 - 2 * max(level, upright))
    }

    /// The share of `length` that is dark at both ends alike, with a hair more to hide the edge; 0 for less than a real bar.
    private static func bar(length: Int, isDark: (Int) -> Bool) -> Double {
        let most = Int(Double(length) * widestBar)
        let before = (0..<most).first { !isDark($0) } ?? most
        let after = (0..<most).first { !isDark(length - 1 - $0) } ?? most
        let shared = min(before, after)
        guard Double(shared) / Double(length) >= 0.015 else { return 0 }
        return Double(shared + 1) / Double(length)
    }
}

extension Preferences {
    private static let montagesKey = "cards.montages"

    /// Whether a card the viewer rests on plays scenes of its title.
    package static var playsMontages: Bool {
        get { UserDefaults.standard.object(forKey: montagesKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: montagesKey) }
    }
}

/// The words of the montage setting, shared by every platform.
package enum MontageCopy {
    package static var title: String {
        String(localized: "Montage Previews", comment: "Setting: a card plays a silent loop of scenes from its title while the viewer rests on it")
    }

    /// A pointer hovers, a remote's focus rests and a finger holds, so each platform says its own.
    package static var explanation: String {
        #if os(tvOS)
        String(localized: "Rest on a title to see scenes from it, without spoilers.", comment: "Explains Montage Previews on Apple TV; the scenes never show the part of the story the viewer has not reached")
        #elseif os(iOS)
        String(localized: "Hold a title, or hover over it, to see scenes from it, without spoilers.", comment: "Explains Montage Previews on iPhone and iPad; the scenes never show the part of the story the viewer has not reached")
        #else
        String(localized: "Hover over a title to see scenes from it, without spoilers.", comment: "Explains Montage Previews where there is a pointer; the scenes never show the part of the story the viewer has not reached")
        #endif
    }
}
