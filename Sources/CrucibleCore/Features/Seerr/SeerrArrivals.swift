import Foundation
import MidgarCore

/// How the downloads bringing a requested title are moving, as the owner's torrent client tells Crucible Server.
package struct SeerrTransfer: Hashable, Sendable {
    package enum Phase: String, Decodable, Hashable, Sendable {
        case moving
        case checking
        case metadata
        case queued
        case stalled
        case paused
        case error
        case done

        /// Still fetching, or about to: not finished, paused or broken.
        package var isUnderWay: Bool {
            switch self {
            case .moving, .checking, .metadata, .queued, .stalled: return true
            case .paused, .error, .done: return false
            }
        }
    }

    package let phase: Phase
    /// Bytes a second, all the title's torrents together.
    package let speed: Int64
    package let torrents: Int

    package init(phase: Phase, speed: Int64, torrents: Int = 1) {
        self.phase = phase
        self.speed = speed
        self.torrents = torrents
    }
}

/// What Crucible Server says of one title's downloads.
package struct CompanionArrival: Decodable, Equatable, Sendable {
    package let progress: Double
    package let size: Int64
    package let left: Int64
    package let speed: Int64
    /// Seconds until done, while the downloads move.
    package let eta: Int?
    package let phase: SeerrTransfer.Phase
    package let torrents: Int

    package init(progress: Double, size: Int64, left: Int64, speed: Int64, eta: Int?, phase: SeerrTransfer.Phase, torrents: Int) {
        self.progress = progress
        self.size = size
        self.left = left
        self.speed = speed
        self.eta = eta
        self.phase = phase
        self.torrents = torrents
    }

    /// Where the title stands with these downloads laid over what Seerr said: the torrent client's live progress, speed and
    /// ETA, read against `now`.
    package func availability(now: Date) -> SeerrAvailability {
        .downloading(
            progress: max(0, min(1, progress)),
            eta: eta.map { now.addingTimeInterval(TimeInterval($0)) },
            transfer: SeerrTransfer(phase: phase, speed: speed, torrents: torrents)
        )
    }
}

/// A requested title, as Crucible Server is asked about it.
package struct SeerrArrivalTitle: Encodable, Equatable, Sendable {
    package let id: String
    package let title: String
    package let alternates: [String]
    package let year: Int?
    package let kind: SeerrMediaKind
    package let seasons: [Int]

    /// `part` tells an ask about some seasons of a show apart from the one about the show as a whole.
    package init(kind: SeerrMediaKind, tmdbID: Int, title: String, alternates: [String] = [], year: Int?, seasons: [Int] = [], part: String? = nil) {
        id = [SeerrArrivals.id(kind: kind, tmdbID: tmdbID), part].compactMap { $0 }.joined(separator: "/")
        self.title = title
        self.alternates = alternates.filter { $0 != title }
        self.year = year
        self.kind = kind
        self.seasons = seasons
    }
}

extension Notification.Name {
    /// Posted on the main thread when the downloads of titles on screen moved; `userInfo["ids"]` holds the `kind/tmdb` ids.
    package static let seerrArrivalsChanged = Notification.Name("crucible.seerrArrivalsChanged")
}

/// Lays the owner's torrent client over Seerr: a title Seerr calls approved, or downloading as Sonarr or Radarr last said, reads
/// with the live progress, speed and ETA of the torrents that bring it. Screens read through `fuse`, which also notes the title
/// as one on screen; the titles noted lately are asked about together, again every few seconds while any of them is moving and
/// a screen keeps reading them, and `seerrArrivalsChanged` names the ones whose downloads moved. Without a paired Crucible
/// Server that reads a torrent client, Seerr's own word stands.
@MainActor
package final class SeerrArrivals {
    package static let shared = SeerrArrivals()

    package typealias Fetch = @Sendable ([SeerrArrivalTitle]) async throws -> [String: CompanionArrival]

    static let freshFor: TimeInterval = 8
    static let onScreenFor: TimeInterval = 60
    static let gather: Duration = .milliseconds(250)
    static let mostTitles = 200

    private let fetch: Fetch?
    private let clock: @MainActor () -> Date
    private var wanted: [String: (title: SeerrArrivalTitle, asked: Date)] = [:]
    private var arrivals: [String: CompanionArrival] = [:]
    private var readAt: Date?
    private var reading: Task<Void, Never>?
    private var restingUntil: Date?
    nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    /// Without a `fetch` of its own it asks the paired Crucible Server, and so starts afresh when the pairing changes.
    package init(fetch: Fetch? = nil, clock: @escaping @MainActor () -> Date = { Date() }) {
        self.fetch = fetch
        self.clock = clock
        guard fetch == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: .companionChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.forgetAll() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    nonisolated package static func id(kind: SeerrMediaKind, tmdbID: Int) -> String {
        "\(kind.rawValue)/\(tmdbID)"
    }

    /// `availability` with the torrents that bring the title laid over it, when it is a title still on its way. Notes the title
    /// as on screen, so its downloads are asked about.
    package func fuse(_ availability: SeerrAvailability, title: SeerrArrivalTitle) -> SeerrAvailability {
        guard availability.awaitsDownload else { return availability }
        let now = clock()
        note(title, at: now)
        guard let arrival = arrivals[title.id] else { return availability.transfer == nil ? availability : .approved }
        return arrival.availability(now: now)
    }

    /// The download that brings `seasons` of a show the server already has some of, while one runs, or nil. Its percent is left
    /// out: the season's finished episodes count in it.
    package func underWay(tmdbID: Int, title: String, year: Int?, seasons: [Int]) -> SeerrAvailability? {
        let part = "s" + seasons.map(String.init).joined(separator: ".")
        let asked = SeerrArrivalTitle(kind: .tv, tmdbID: tmdbID, title: title, year: year, seasons: seasons, part: part)
        let now = clock()
        note(asked, at: now)
        guard let arrival = arrivals[asked.id], arrival.phase.isUnderWay,
              case .downloading(_, let eta, let transfer) = arrival.availability(now: now) else { return nil }
        return .downloading(progress: nil, eta: eta, transfer: transfer)
    }

    /// Notes `title` as on screen, so its downloads are asked about.
    private func note(_ title: SeerrArrivalTitle, at now: Date) {
        let isNew = wanted[title.id] == nil
        wanted[title.id] = (title, now)
        if isNew || readAt.map({ now.timeIntervalSince($0) >= Self.freshFor }) ?? true { read(after: Self.gather) }
    }

    package func fuse(_ availability: SeerrAvailability, kind: SeerrMediaKind, tmdbID: Int, title: String, year: Int?, seasons: [Int] = []) -> SeerrAvailability {
        fuse(availability, title: SeerrArrivalTitle(kind: kind, tmdbID: tmdbID, title: title, year: year, seasons: seasons))
    }

    /// What a discovery card shows: a title Seerr has on its way, with its downloads laid over it.
    package func fuse(_ availability: DiscoveryAvailability, for item: DiscoveryItem) -> DiscoveryAvailability {
        guard case .inSeerr(let state) = availability, let tmdb = item.ids.tmdb else { return availability }
        return .inSeerr(fuse(state, kind: item.kind.seerrKind, tmdbID: tmdb, title: item.title, year: item.year))
    }

    /// Forgets every download and starts asking afresh, for another server or account.
    package func forgetAll() {
        reading?.cancel()
        reading = nil
        restingUntil = nil
        readAt = nil
        let had = Array(arrivals.keys)
        arrivals = [:]
        wanted = [:]
        announce(had)
    }

    private func read(after delay: Duration) {
        guard reading == nil else { return }
        if let restingUntil, clock() < restingUntil { return }
        reading = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled, let self else { return }
            await self.readNow()
        }
    }

    private func readNow() async {
        let now = clock()
        wanted = wanted.filter { now.timeIntervalSince($0.value.asked) < Self.onScreenFor }
        let titles = wanted.values.sorted { $0.asked > $1.asked }.prefix(Self.mostTitles).map(\.title)
        guard !titles.isEmpty, let fetch = fetch ?? Self.pairedFetch() else {
            reading = nil
            if !titles.isEmpty { rest(for: 600) }
            return
        }
        do {
            let found = try await fetch(titles)
            guard !Task.isCancelled else { return }
            readAt = clock()
            let asked = Set(titles.map(\.id))
            let moved = asked.filter { arrivals[$0] != found[$0] }
            for id in asked { arrivals[id] = found[id] }
            reading = nil
            announce(Array(moved))
            if found.values.contains(where: { $0.phase != .done }) { read(after: .seconds(Self.freshFor)) }
        } catch {
            guard !Task.isCancelled else { return }
            reading = nil
            let long = (error as? CompanionError).map(Self.isLasting) ?? false
            MidgarLog.notice("Request downloads not read from Crucible Server: \(error.localizedDescription)", category: .seerr)
            rest(for: long ? 600 : 60)
            let had = Array(arrivals.keys)
            arrivals = [:]
            announce(had)
        }
    }

    private func rest(for seconds: TimeInterval) {
        restingUntil = clock().addingTimeInterval(seconds)
    }

    private func announce(_ ids: [String]) {
        guard !ids.isEmpty else { return }
        NotificationCenter.default.post(name: .seerrArrivalsChanged, object: nil, userInfo: ["ids": Set(ids)])
    }

    /// An answer that will not change for a while: no torrent client behind the server, a server from before arrivals, or a
    /// device it no longer knows.
    private static func isLasting(_ error: CompanionError) -> Bool {
        switch error {
        case .refused, .notPaired, .otherPlexServer, .wrongServer: return true
        default: return false
        }
    }

    private struct Ask: Encodable {
        let titles: [SeerrArrivalTitle]
    }

    /// Crucible Server's answer for the device's pairing, or the demo's stand-in, or nil without either.
    private static func pairedFetch() -> Fetch? {
        if DemoMode.shared.isActive { return DemoCrucibleServer.arrivals }
        guard let client = CompanionClient.paired() else { return nil }
        return { titles in try await client.arrivals(for: titles) }
    }
}

extension SeerrArrivals {
    /// The ids of the titles whose downloads moved, from a `seerrArrivalsChanged` notification.
    nonisolated package static func ids(in notification: Notification) -> Set<String> {
        notification.userInfo?["ids"] as? Set<String> ?? []
    }
}

extension SeerrAvailability {
    /// Asked for and approved, with no file on the server yet: what a torrent client's downloads speak to.
    package var awaitsDownload: Bool {
        switch self {
        case .approved, .downloading: return true
        default: return false
        }
    }

    /// How the downloads move, when the torrent client said.
    package var transfer: SeerrTransfer? {
        if case .downloading(_, _, let transfer) = self { return transfer }
        return nil
    }
}
