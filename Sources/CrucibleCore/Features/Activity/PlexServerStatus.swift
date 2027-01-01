import Foundation

/// The Plex Media Server as every client's sidebar shows it: whether it answers, what it is busy with, how many are
/// watching, whether a newer version waits, and the last thing that changed, for a while after it did.
package struct PlexServerStatus: Equatable, Sendable {
    package enum Reach: Equatable, Sendable {
        /// Not asked yet since the app came up.
        case asking
        case online
        /// Two looks in a row found no server behind the route in use.
        case unreachable
    }

    /// A background job of the server: a scan, a refresh, an analysis.
    package struct Job: Equatable, Sendable {
        package var id: String
        package var title: String
        /// What the job works on: "Movies", or a title's name.
        package var subject: String?
        package var progress: Int?

        package init(id: String, title: String, subject: String? = nil, progress: Int? = nil) {
            self.id = id
            self.title = title
            self.subject = subject
            self.progress = progress
        }

        package init?(_ activity: PlexActivity) {
            guard let title = activity.title, !title.isEmpty else { return nil }
            self.init(id: activity.uuid, title: title, subject: activity.subtitle.flatMap { $0.isEmpty ? nil : $0 }, progress: activity.progress)
        }
    }

    /// Something that happened to the server that is worth a line of its own for a while.
    package enum Change: Equatable, Sendable {
        case cameBack
        case updated(to: String)
        case updateArrived(String)
        case finished(String)
    }

    /// What only the server's owner may ask: its jobs, its streams and its updater.
    package struct OwnerFacts: Equatable, Sendable {
        package var jobs: [Job]
        package var streams: Int
        package var transcodes: Int
        package var update: String?
        package var isInstalling: Bool

        package init(jobs: [Job] = [], streams: Int = 0, transcodes: Int = 0, update: String? = nil, isInstalling: Bool = false) {
            self.jobs = jobs
            self.streams = streams
            self.transcodes = transcodes
            self.update = update
            self.isInstalling = isInstalling
        }
    }

    package var name: String
    package var reach: Reach
    package var version: String?
    /// What the owner sees; nil for a viewer the server is shared with, or before it was asked.
    package var owner: OwnerFacts?
    package var change: Change?
    package var changedAt: Date?

    package init(name: String, reach: Reach = .asking, version: String? = nil, owner: OwnerFacts? = nil, change: Change? = nil, changedAt: Date? = nil) {
        self.name = name
        self.reach = reach
        self.version = version
        self.owner = owner
        self.change = change
        self.changedAt = changedAt
    }

    /// How long a change keeps its line on the card.
    package static let changeShown: TimeInterval = 10 * 60

    /// What changed from `old` to this status worth telling, if anything: the server coming back (updated meanwhile, when it
    /// came back on a newer version), an update arriving, or a job finishing. Going away needs no line: the card says so.
    package func change(since old: PlexServerStatus) -> Change? {
        switch (old.reach, reach) {
        case (.unreachable, .online):
            if let version, let before = old.version, version != before { return .updated(to: version) }
            return .cameBack
        case (.online, .online): break
        default: return nil
        }
        if let version, let before = old.version, version != before { return .updated(to: version) }
        if let update = owner?.update, update != old.owner?.update { return .updateArrived(update) }
        guard let before = old.owner?.jobs, let now = owner?.jobs else { return nil }
        let running = Set(now.map(\.id))
        guard let ended = before.last(where: { !running.contains($0.id) }) else { return nil }
        return .finished([ended.title, ended.subject].compactMap { $0 }.joined(separator: " "))
    }

    /// This status with what changed since `old` remembered at `now`, and an older change dropped once it has been shown long
    /// enough.
    package func noting(since old: PlexServerStatus, at now: Date) -> PlexServerStatus {
        var noted = self
        if let change = change(since: old) {
            noted.change = change
            noted.changedAt = now
        } else if let at = old.changedAt, now.timeIntervalSince(at) < Self.changeShown {
            noted.change = old.change
            noted.changedAt = at
        } else {
            noted.change = nil
            noted.changedAt = nil
        }
        return noted
    }
}

/// The Plex Media Server's card in a sidebar: a dot for how it is, one line on what matters most now and up to two
/// short facts, plus the short badge a sidebar without room for a card puts beside the server's name.
package struct PlexServerCard: Equatable, Sendable {
    package var title: String
    package var health: ServerCard.Health
    package var status: String
    package var isAlarming: Bool
    package var tallies: [String]
    /// "!" while it does not answer, "Update" while one waits, a running job's progress; nil when all is quiet.
    package var badge: String?
    /// The server does not answer or has an update waiting: worth a badge even where a job's progress is not.
    package var needsAttention: Bool

    package init(_ server: PlexServerStatus) {
        title = server.name.isEmpty ? PlexServerCopy.title : server.name
        let owner = server.owner
        let job = owner?.jobs.first
        var tallies: [String] = []
        badge = nil
        isAlarming = false
        needsAttention = false
        switch server.reach {
        case .asking:
            health = .asking
            status = CompanionCopy.checking
        case .unreachable:
            health = .trouble
            status = ServerCardCopy.notAnswering
            isAlarming = true
            needsAttention = true
            badge = "!"
        case .online:
            health = .ready
            if owner?.isInstalling == true {
                status = PlexServerCopy.installing
            } else if let job {
                status = job.title
                tallies += [job.subject, job.progress.map { PlexServerCopy.percent($0) }].compactMap { $0 }
                if let count = owner?.jobs.count, count > 1 { tallies.append(PlexServerCopy.moreTasks(count - 1)) }
                badge = job.progress.map { PlexServerCopy.percent($0) } ?? "…"
            } else if let update = owner?.update {
                status = PlexServerCopy.updateAvailable(update)
                badge = PlexServerCopy.updateBadge
                needsAttention = true
            } else if let change = server.change {
                status = PlexServerCopy.line(change)
            } else {
                status = PlexServerCopy.online
            }
        }
        if let owner, server.reach == .online {
            if owner.streams > 0 { tallies.append(PlexServerCopy.streaming(owner.streams)) }
            if owner.transcodes > 0 { tallies.append(PlexServerCopy.transcoding(owner.transcodes)) }
        }
        if server.reach == .online, job == nil, let version = server.version { tallies.append(PlexServerCopy.version(version)) }
        self.tallies = Array(tallies.prefix(2))
    }

    /// What VoiceOver reads for the whole card.
    package var spokenLabel: String {
        ([title, status] + tallies).joined(separator: ", ")
    }
}

/// The words of the Plex Media Server's card.
package enum PlexServerCopy {
    package static let title = String(localized: "Plex Media Server", comment: "Server dashboard row showing the server version")
    package static let section = String(localized: "Media Server")
    package static let online = ServerOverviewCopy.online
    package static let installing = String(localized: "Installing update", comment: "Plex server card status while the server installs a new version")
    package static let cameBack = String(localized: "Back online", comment: "Plex server card status for a while after the server answers again")
    package static let updateBadge = String(localized: "Update", comment: "Short badge beside the Plex server in a sidebar when a server update is waiting")

    package static func updateAvailable(_ version: String) -> String {
        String(localized: "Update available: \(short(version))", comment: "Plex server card status when a newer Plex Media Server waits to be installed; the argument is its version")
    }

    package static func updated(_ version: String) -> String {
        String(localized: "Updated to \(short(version))", comment: "Plex server card status for a while after the server came back on a newer version")
    }

    package static func finished(_ job: String) -> String {
        String(localized: "Finished: \(job)", comment: "Plex server card status for a while after a background task such as a scan ended; the argument names the task")
    }

    package static func version(_ version: String) -> String {
        String(localized: "Version \(short(version))")
    }

    /// The release a person reads, without the build and its hash Plex appends: 1.41.4.9463-630c9f557 is 1.41.4.
    package static func short(_ version: String) -> String {
        let release = version.split(separator: "-").first.map(String.init) ?? version
        let parts = release.split(separator: ".")
        return parts.count > 3 ? parts.prefix(3).joined(separator: ".") : release
    }

    package static func percent(_ progress: Int) -> String {
        (Double(min(max(progress, 0), 100)) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    package static func moreTasks(_ count: Int) -> String {
        String(localized: "+\(count) more", comment: "Plex server card fact: how many further background tasks run beside the one shown")
    }

    package static func streaming(_ count: Int) -> String {
        String(localized: "\(count) streaming", comment: "Plex server card fact: how many people watch from the server right now")
    }

    package static func transcoding(_ count: Int) -> String {
        String(localized: "\(count) transcoding", comment: "Plex server card fact: how many of the streams the server converts")
    }

    package static func line(_ change: PlexServerStatus.Change) -> String {
        switch change {
        case .cameBack: cameBack
        case .updated(let version): updated(version)
        case .updateArrived(let version): updateAvailable(version)
        case .finished(let job): finished(job)
        }
    }
}
