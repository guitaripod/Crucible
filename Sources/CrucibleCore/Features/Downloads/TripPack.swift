import Foundation
import MidgarCore

/// Pack for a Trip: the hours someone will be offline, filled with what they would watch next and sized to the space the
/// device has left. What they are in the middle of comes first, then each show's next episodes taken in turns, one round of
/// shows at a time with a film or a new show between rounds, so a long flight is not one series start to finish.
package enum TripPack {
    /// How long the viewer will be away from a connection.
    package enum Length: Int, CaseIterable, Sendable {
        case three = 3
        case six = 6
        case twelve = 12
        case day = 24

        package var seconds: Double { Double(rawValue) * 3600 }
    }

    /// Why a title is in the pack.
    package enum Reason: Sendable, Equatable {
        case continuing
        case nextEpisode
        case firstWatch
    }

    package struct Pick: Sendable, Identifiable {
        package let item: PlexMetadata
        package let reason: Reason
        /// The watching it brings: what is left of a started title, the whole of any other.
        package let seconds: Double
        package let bytes: Int64
        /// Already downloaded or downloading, so packing adds nothing for it.
        package let isInDownloads: Bool

        package var id: String { item.id }
    }

    package struct Plan: Sendable {
        package var picks: [Pick]
        package var length: Length
        /// Titles that would have filled the time but not the space left.
        package var leftForSpace: Int

        package init(picks: [Pick] = [], length: Length = .six, leftForSpace: Int = 0) {
            self.picks = picks
            self.length = length
            self.leftForSpace = leftForSpace
        }

        package var seconds: Double { picks.reduce(0) { $0 + $1.seconds } }
        package var downloadBytes: Int64 { picks.filter { !$0.isInDownloads }.reduce(0) { $0 + $1.bytes } }
        package var toDownload: [PlexMetadata] { picks.filter { !$0.isInDownloads }.map(\.item) }
        package var reachesLength: Bool { seconds >= length.seconds }
    }

    /// What a pack is chosen from, each list in the order the viewer would reach it.
    package struct Candidates: Sendable {
        /// Started movies and episodes, the most recent first.
        package var continuing: [PlexMetadata]
        /// Each show's next unwatched episodes in order, the show watched most recently first.
        package var shows: [[PlexMetadata]]
        /// Films and shows' first episodes nobody here has started, newest first.
        package var fresh: [PlexMetadata]

        package init(continuing: [PlexMetadata] = [], shows: [[PlexMetadata]] = [], fresh: [PlexMetadata] = []) {
            self.continuing = continuing
            self.shows = shows
            self.fresh = fresh
        }

        package var isEmpty: Bool { continuing.isEmpty && shows.allSatisfy(\.isEmpty) && fresh.isEmpty }
    }

    /// Space a pack leaves free on the device, so the system and the rest of the phone keep room to work.
    package static let reserveBytes: Int64 = 1_000_000_000
    /// How many shows in progress a pack takes episodes from.
    package static let showLimit = 6
    /// How far ahead a pack reads into each show.
    package static let episodesPerShow = 12
    /// How many unstarted titles a pack considers.
    package static let freshLimit = 30
    /// The rate a source file is assumed to run at when the server names none, for the space it takes.
    private static let unknownSourceKbps = 20_000

    /// The pack for `length`: titles in the order the viewer would reach them until the time is filled, every one already in
    /// Downloads counting toward it without taking space, and a title left out when what it would download does not fit in
    /// `freeBytes` less the reserve. `leftOut` holds titles the viewer took out of the pack; the next in line takes the place.
    package static func plan(
        _ candidates: Candidates,
        length: Length,
        quality: DownloadQuality,
        freeBytes: Int64,
        inDownloads: Set<String>,
        leftOut: Set<String> = []
    ) -> Plan {
        var plan = Plan(length: length)
        var room = max(0, freeBytes - reserveBytes)
        var seen = Set<String>()
        for (item, reason) in order(candidates) {
            guard plan.seconds < length.seconds else { break }
            guard !item.id.isEmpty, !leftOut.contains(item.id), seen.insert(item.id).inserted else { continue }
            let seconds = reason == .continuing ? max(0, item.durationSecs - item.positionSecs) : item.durationSecs
            guard seconds > 0 else { continue }
            let packed = inDownloads.contains(item.id)
            let size = bytes(of: item, quality: quality)
            if !packed {
                guard size <= room else {
                    plan.leftForSpace += 1
                    continue
                }
                room -= size
            }
            plan.picks.append(Pick(item: item, reason: reason, seconds: seconds, bytes: size, isInDownloads: packed))
        }
        return plan
    }

    /// Every candidate in the order a pack takes them: what is in progress, then a round of each show's next episode with one
    /// unstarted title after it, round after round, then the unstarted titles left.
    static func order(_ candidates: Candidates) -> [(PlexMetadata, Reason)] {
        var order = candidates.continuing.map { ($0, Reason.continuing) }
        var fresh = candidates.fresh[...]
        let deepest = candidates.shows.map(\.count).max() ?? 0
        for round in 0..<deepest {
            for show in candidates.shows where round < show.count {
                order.append((show[round], .nextEpisode))
            }
            if let next = fresh.popFirst() { order.append((next, .firstWatch)) }
        }
        order += fresh.map { ($0, Reason.firstWatch) }
        return order
    }

    /// The space a title takes downloaded at `quality`: the transcoder's ceiling for a converted copy, the file's own size for
    /// the original, or its bitrate when the server names no size.
    package static func bytes(of item: PlexMetadata, quality: DownloadQuality) -> Int64 {
        let durationMs = item.duration ?? 0
        guard quality == .original else { return quality.estimatedBytes(durationMs: durationMs) }
        let media = item.Media?.first
        if let size = media?.Part?.compactMap(\.size).reduce(0, +), size > 0 { return size }
        let kbps = media?.bitrate ?? unknownSourceKbps
        return Int64(Double(kbps) * 1000 / 8 * Double(durationMs) / 1000)
    }

    /// Reads what a pack is chosen from: Home's hubs for what is in progress and next, each of those shows' following episodes,
    /// and the newest titles for what has not been started, all outside the libraries Home leaves out.
    package static func candidates(api: APIClient, excluded: Set<Int>) async throws -> Candidates {
        let buckets = HomeBuckets(hubs: try await EssentialsCenter.hubs(api: api).Hub)
        let continuing = HomeBuckets.visible(buckets.continueWatching, excluding: excluded).filter(\.isResumable)
        let next = HomeBuckets.visible(buckets.onDeck, excluding: excluded)
        var showKeys: [String] = []
        for item in continuing + next where item.mediaType == "episode" {
            guard let show = item.grandparentRatingKey, !showKeys.contains(show) else { continue }
            showKeys.append(show)
        }
        var shows: [[PlexMetadata]] = []
        for show in showKeys.prefix(showLimit) {
            do {
                shows.append(try await UpcomingEpisodes.load(show: show, count: episodesPerShow, api: api))
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                MidgarLog.error("Pack for a Trip could not read show \(show): \(error.localizedDescription)", category: .networking)
                shows.append(next.filter { $0.grandparentRatingKey == show })
            }
        }
        let recent = (try? await api.requestContainer(.recentlyAdded(start: 0, size: SurpriseMe.recentlyAddedPoolSize)).Metadata) ?? []
        let fresh = HomeBuckets.deduped(HomeBuckets.visible(buckets.recent + recent, excluding: excluded))
            .filter(LibraryClips.isFirstWatch)
            .prefix(freshLimit)
        MidgarLog.notice(
            "Pack for a Trip: \(continuing.count) in progress, \(shows.count) shows, \(fresh.count) unstarted",
            category: .networking
        )
        return Candidates(continuing: continuing, shows: shows, fresh: Array(fresh))
    }
}

/// The words of Pack for a Trip.
package enum TripPackCopy {
    package static var title: String { String(localized: "Pack for a Trip") }
    package static var question: String { String(localized: "How long will you be offline?") }
    package static var loading: String { String(localized: "Choosing what to pack…") }
    package static var emptyTitle: String { String(localized: "Nothing to Pack Yet") }
    package static var emptyDetail: String {
        String(localized: "Start a show or add films to your server, and Pack for a Trip fills your time offline with them.")
    }
    package static var failed: String {
        String(localized: "Your server could not be reached. Pack for a Trip needs it to choose and download.")
    }
    package static var inDownloads: String { String(localized: "In Downloads") }
    package static var nextEpisode: String { String(localized: "Next episode") }
    package static var firstWatch: String { String(localized: "New to you") }
    package static var leaveOut: String { String(localized: "Leave Out") }
    package static var deleteWhenWatched: String { String(localized: "Delete Each Once Watched") }
    package static var deleteWhenWatchedDetail: String { String(localized: "Frees the space as you go.") }
    package static var allPacked: String { String(localized: "All Packed") }
    package static var tryAgain: String { String(localized: "Try Again") }

    package static func length(_ length: TripPack.Length) -> String {
        String(localized: "\(length.rawValue) hours", comment: "A trip length on Pack for a Trip's chips")
    }

    /// "3 h 40 m to watch" for the time a pack fills.
    package static func toWatch(_ seconds: Double) -> String {
        String(localized: "\(DetailFormat.runtime(seconds) ?? "") to watch", comment: "Pack for a Trip's total, the time is like 3 h 40 m")
    }

    /// "9 titles · about 7.8 GB of 41 GB free".
    package static func summary(_ plan: TripPack.Plan, freeBytes: Int64) -> String {
        let titles = String(localized: "\(plan.picks.count) titles")
        guard plan.downloadBytes > 0 else { return titles }
        let size = String(
            localized: "about \(Formatters.fileSize(plan.downloadBytes)) of \(Formatters.fileSize(freeBytes)) free",
            comment: "Pack for a Trip's download size against the free space"
        )
        return "\(titles) · \(size)"
    }

    /// Why the pack is short of the time, or nil when it fills it. Titles left out for space come with the way to fit them,
    /// a lower quality, unless `quality` is already the lowest.
    package static func shortfall(_ plan: TripPack.Plan, quality: DownloadQuality) -> String? {
        if plan.leftForSpace > 0 {
            let left = String(localized: "\(plan.leftForSpace) more would not fit in the space left.", comment: "Pack for a Trip, titles left out for space")
            guard quality != .saver else { return left }
            return left + " " + String(localized: "A lower quality fits more.", comment: "Pack for a Trip, after the titles left out for space, pointing at the quality button")
        }
        guard !plan.reachesLength, !plan.picks.isEmpty else { return nil }
        return String(localized: "That is everything up next on your server.", comment: "Pack for a Trip when the titles run out before the time")
    }

    /// The button that downloads the pack: "Pack 9 Titles", or All Packed when every title is already in Downloads.
    package static func pack(_ plan: TripPack.Plan) -> String {
        let count = plan.toDownload.count
        return count == 0 ? allPacked : String(localized: "Pack \(count) Titles", comment: "Pack for a Trip's button")
    }

    /// The line under a title: why it is in the pack and what it brings.
    package static func detail(_ pick: TripPack.Pick) -> String {
        var parts: [String] = []
        switch pick.reason {
        case .continuing: parts.append(String(localized: "\(DetailFormat.runtime(pick.seconds) ?? "") left", comment: "Time left in a started title"))
        case .nextEpisode: parts.append(Formatters.episodeCode(pick.item.parentIndex, pick.item.index) ?? nextEpisode)
        case .firstWatch: parts.append(firstWatch)
        }
        if pick.reason != .continuing, let runtime = DetailFormat.runtime(pick.seconds) { parts.append(runtime) }
        parts.append(pick.isInDownloads ? inDownloads : Formatters.fileSize(pick.bytes))
        return parts.joined(separator: " · ")
    }

    /// The title a row shows: the show's name for an episode, with the episode's own name in the detail line.
    package static func title(_ pick: TripPack.Pick) -> String {
        guard pick.item.mediaType == "episode", let show = pick.item.grandparentTitle else { return pick.item.visibleTitle }
        return show
    }

    /// What VoiceOver reads for a title in the pack.
    package static func spoken(_ pick: TripPack.Pick) -> String {
        let name = pick.item.mediaType == "episode" ? "\(title(pick)), \(pick.item.visibleTitle)" : pick.item.title
        return "\(name), \(detail(pick))"
    }
}
