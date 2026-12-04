import Foundation

/// A scene from the viewer's own library, for the Clips feed. It never shows past where the viewer is in a title they
/// started, whose clip is the stretch that ends where they stopped; any other title gives a scene from its first act.
package struct LibraryClip: Sendable, Identifiable {
    package enum Origin: Sendable, Equatable {
        /// The last of what the viewer saw before they stopped.
        case leftOff
        /// The first act of the next episode of a show the viewer is watching.
        case nextEpisode
        /// The first act of a film, or of a show's first episode, that the viewer has not seen.
        case unwatched
    }

    package let item: PlexMetadata
    package let origin: Origin
    /// Where the clip begins, in seconds into the title.
    package let start: Double
    /// Where it loops back: never past the viewer's saved place in the title.
    package let end: Double

    package var id: String { item.id }
    package var length: Double { end - start }
}

/// Picks the scenes the Clips feed plays and where each one sits in its title.
package enum LibraryClips {
    /// How long a clip plays before it starts over.
    package static let length: Double = 45
    /// The most clips one feed holds.
    package static let feedLimit = 30
    /// Titles shorter than this are not cut from: a short or an extra is better watched whole.
    static let shortestTitle: Double = 10 * 60
    /// The stretch of an unstarted title a scene comes from, as fractions of its runtime: the first act, after the opening
    /// and before the story turns.
    static let firstAct: ClosedRange<Double> = 0.08 ... 0.18
    /// No scene of an unstarted title begins before this many seconds, so opening logos and credits stay out.
    static let pastTheOpening: Double = 120
    /// A started title shows its last stretch only when the viewer saw at least this much of it.
    static let shortestLeftOff: Double = 15

    /// The clip `item` gives as `origin` on `day`, or nil when it gives none: no runtime, too short, or (for a started title)
    /// too little seen. An unstarted title's scene moves within its first act from day to day and holds still within one.
    package static func clip(for item: PlexMetadata, origin: LibraryClip.Origin, day: Int) -> LibraryClip? {
        let duration = item.durationSecs
        guard ["movie", "episode"].contains(item.mediaType), duration >= shortestTitle else { return nil }
        switch origin {
        case .leftOff:
            let stopped = item.continueSecs
            guard stopped >= shortestLeftOff, stopped < duration else { return nil }
            return LibraryClip(item: item, origin: origin, start: max(0, stopped - length), end: stopped)
        case .nextEpisode, .unwatched:
            guard item.continueSecs == 0 else { return nil }
            let start = firstActStart(of: item, duration: duration, day: day)
            return LibraryClip(item: item, origin: origin, start: start, end: min(start + length, duration))
        }
    }

    /// Where an unstarted title's scene begins on `day`: a point in its first act past any intro the server marked.
    static func firstActStart(of item: PlexMetadata, duration: Double, day: Int) -> Double {
        let introEnd = (item.Marker ?? []).filter { $0.type == "intro" }.compactMap(\.endTimeOffset).map { Double($0) / 1000 }.max() ?? 0
        let earliest = max(pastTheOpening, duration * firstAct.lowerBound, introEnd)
        let latest = max(earliest, duration * firstAct.upperBound - length)
        let start = earliest + (latest - earliest) * unit("\(item.id)/\(day)")
        return min(start, max(0, duration - length)).rounded(.down)
    }

    /// The Clips feed: where the viewer left off, unwatched titles and next episodes taken in turn, so no kind runs on
    /// for long. Unwatched titles are dealt in an order that changes daily, an episode counts only as a show's first, every
    /// title appears once, and only clips that can be played to the end from where they begin inside tonight's budget stay.
    package static func feed(
        continueWatching: [PlexMetadata],
        upNext: [PlexMetadata],
        unwatched: [PlexMetadata],
        budget: TonightBudget = .any,
        day: Int,
        limit: Int = feedLimit
    ) -> [LibraryClip] {
        let fits: (LibraryClip) -> Bool = { budget.fits($0.item, position: $0.start) }
        let leftOff = continueWatching.compactMap { clip(for: $0, origin: .leftOff, day: day) }.filter(fits)
        let next = upNext.compactMap { clip(for: $0, origin: .nextEpisode, day: day) }.filter(fits)
        let fresh = unwatched
            .filter(isFirstWatch)
            .sorted { unit("\($0.id)/\(day)/order") < unit("\($1.id)/\(day)/order") }
            .compactMap { clip(for: $0, origin: .unwatched, day: day) }
            .filter(fits)
        var queues: [LibraryClip.Origin: ArraySlice<LibraryClip>] = [.leftOff: leftOff[...], .nextEpisode: next[...], .unwatched: fresh[...]]
        let turns: [LibraryClip.Origin] = [.leftOff, .unwatched, .nextEpisode, .unwatched]
        var seen = Set<String>()
        var clips: [LibraryClip] = []
        var turn = 0
        while clips.count < limit, queues.values.contains(where: { !$0.isEmpty }) {
            let origin = turns[turn % turns.count]
            turn += 1
            guard let candidate = queues[origin]?.popFirst(), seen.insert(candidate.id).inserted else { continue }
            clips.append(candidate)
        }
        return clips
    }

    /// Whether `item` can start someone on a title without giving anything away: a film, or a show's very first episode,
    /// that nobody on this account has watched or started.
    static func isFirstWatch(_ item: PlexMetadata) -> Bool {
        guard !item.isWatched, item.positionSecs == 0 else { return false }
        switch item.mediaType {
        case "movie": return true
        case "episode": return item.parentIndex == 1 && item.index == 1
        default: return false
        }
    }

    /// The day number the feed's daily order is keyed to; a new day begins when tonight ends, at five in the morning.
    package static func day(of date: Date, calendar: Calendar = .current) -> Int {
        let night = TonightBudgetStore.nightStart(before: date, calendar: calendar)
        return calendar.ordinality(of: .day, in: .era, for: night) ?? 0
    }

    /// The HLS stream that plays `clip`: the player's own transcode request from the scene's whole second, without subtitles,
    /// carrying the same client profile, so the server copies only the picture and sound this device can play and converts
    /// the rest. `session` names the transcode so it can be ended.
    package static func stream(for clip: LibraryClip, source: TopShelfBuilder.Source, session: String) -> URL? {
        StreamResolver.transcodeURL(
            baseURL: source.serverURL,
            token: source.token,
            ratingKey: clip.item.id,
            session: session,
            startSecs: clip.start,
            subtitlesMode: "none"
        )
    }

    /// Where the stream for `clip` begins on the title's timeline: the server starts a transcode on a whole second.
    package static func streamStart(of clip: LibraryClip) -> Double {
        StreamPosition.transcodeStart(clip.start)
    }

    /// Mixes every bit of `hash` into the high ones, which texts differing only at the end leave nearly alike (MurmurHash3's
    /// finaliser).
    private static func spread(_ hash: UInt64) -> UInt64 {
        var value = hash
        value ^= value >> 33
        value = value &* 0xff51_afd7_ed55_8ccd
        value ^= value >> 33
        value = value &* 0xc4ce_b9fe_1a85_ec53
        value ^= value >> 33
        return value
    }

    /// A number in 0..<1 that `text` always gives, unlike `hashValue`, which changes with every launch.
    static func unit(_ text: String) -> Double {
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* 0x0000_0100_0000_01b3
        }
        return Double(spread(hash) >> 11) / Double(UInt64(1) << 53)
    }
}

/// The words of the Clips feed, shared by every platform.
package enum ClipsCopy {
    package static var title: String {
        String(localized: "Clips", comment: "Name of the feed of short scenes from the viewer's own Plex library")
    }

    package static var subtitle: String {
        String(localized: "Scenes from your library", comment: "Under the Clips name on Home: short scenes cut from the viewer's own Plex library")
    }

    package static var playFromHere: String {
        String(localized: "Play from This Scene", comment: "Button in Clips that starts the whole title at the moment the clip is showing")
    }

    package static func origin(_ origin: LibraryClip.Origin) -> String {
        switch origin {
        case .leftOff: String(localized: "Where You Left Off", comment: "Clips label: this scene is the last stretch the viewer watched before stopping")
        case .nextEpisode: String(localized: "Your Next Episode", comment: "Clips label: this scene opens the next episode of a show the viewer is watching")
        case .unwatched: String(localized: "Not Seen Yet", comment: "Clips label: a scene from early in a title the viewer has never watched")
        }
    }

    package static var emptyTitle: String {
        String(localized: "No Clips Yet", comment: "Clips when the library gave no scenes to show")
    }

    package static var emptyMessage: String {
        String(localized: "Clips come from what you are watching and what you have not seen yet. Add films or start a show, and they appear here.", comment: "Clips when the library gave no scenes to show")
    }

    package static var spoilerNote: String {
        String(localized: "Only first acts and scenes you have seen", comment: "Short promise in Clips: a scene is either from early in a title or from what the viewer already watched, so it spoils nothing")
    }

    package static var mute: String {
        String(localized: "Mute", comment: "Button in Clips that silences the scene")
    }

    package static var unmute: String {
        String(localized: "Unmute", comment: "Button in Clips that turns the scene's sound on")
    }
}
