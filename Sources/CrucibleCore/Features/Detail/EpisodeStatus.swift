import Foundation

/// Everything an episode row shows about the state of one episode: the eyebrow, the meta line, the
/// thumbnail progress, the dimming of watched rows and the spoken description. Download state is
/// injected as a `DownloadBadge` so only iOS ever supplies one.
package struct EpisodeStatus: Equatable, Sendable {
    /// The eyebrow's state, in precedence order: watched, continue, downloading, up next, plain.
    package enum Marker: Equatable, Sendable {
        case watched
        case inProgress
        case downloading
        case upNext
        case plain
        /// Aired, but the server does not have it.
        case missing

        /// Whether the eyebrow is drawn in the accent colour rather than the tertiary label colour.
        package var isEmphasised: Bool {
            self == .inProgress || self == .upNext
        }
    }

    package let episodeNumber: Int?
    package var title: String
    /// The title is covered, so the episode goes by its number.
    package let isTitleCovered: Bool
    package let isWatched: Bool
    package let isInProgress: Bool
    package let progress: Double?
    package let marker: Marker
    package let eyebrow: String
    package var metaParts: [String]
    /// Hidden by the person's Essentials choice and listed only because they asked to see skipped episodes.
    package var isSkipped = false
    /// Aired, as Plex's catalogue lists it, but not on the server: listed dimmed, with nothing to play.
    package private(set) var isMissing = false
    package let spokenText: String
    package let download: DownloadBadge
    package let playTitle: String
    package let canPlayFromBeginning: Bool
    package let watchedToggleTitle: String

    package init(episode: PlexMetadata, isUpNext: Bool, download: DownloadBadge = .idle) {
        let duration = episode.durationSecs
        let position = episode.positionSecs
        let isWatched = episode.isWatched
        let progress: Double? = !isWatched && position > 0 && duration > 0 ? position / duration : nil
        let inProgress = !isWatched && (progress ?? 0) > 0

        let number = episode.index.map { "E\($0)" } ?? String(localized: "EPISODE")
        let marker: Marker
        let eyebrow: String
        if isWatched {
            marker = .watched
            eyebrow = String(localized: "\(number) · WATCHED")
        } else if inProgress {
            marker = .inProgress
            eyebrow = String(localized: "\(number) · CONTINUE")
        } else if download.isDownloading {
            marker = .downloading
            eyebrow = String(localized: "\(number) · DOWNLOADING")
        } else if isUpNext {
            marker = .upNext
            eyebrow = String(localized: "\(number) · UP NEXT")
        } else {
            marker = .plain
            eyebrow = number
        }

        var meta: [String] = []
        if let runtime = DetailFormat.runtime(duration) { meta.append(runtime) }
        if inProgress, let left = DetailFormat.remaining(position: position, duration: duration) {
            meta.append(left)
        }
        if let downloadText = download.metaText { meta.append(downloadText) }

        self.episodeNumber = episode.index
        self.title = episode.visibleTitle
        self.isTitleCovered = CoverBook.shared.covers(.episodeTitles, of: episode.coverSubject)
        self.isWatched = isWatched
        self.isInProgress = inProgress
        self.progress = progress
        self.marker = marker
        self.eyebrow = eyebrow
        self.metaParts = meta
        self.spokenText = Self.spokenDescription(episode: episode, inProgress: inProgress, download: download)
        self.download = download
        self.playTitle = inProgress ? String(localized: "Resume", comment: "Button or menu label that resumes playback from the saved position") : String(localized: "Play", comment: "Button or menu label that starts playback")
        self.canPlayFromBeginning = inProgress
        self.watchedToggleTitle = WatchedService.title(isWatched: isWatched)
    }

    /// An episode of the show `showKey` the server lacks: its number and title (only its number while titles are covered), when
    /// it aired, and that it is not on the server.
    package init(missing: MissingEpisode, showKey: String) {
        let aired = ShowGapsCopy.aired(missing.airDate)
        episodeNumber = missing.episode
        title = missing.visibleTitle(showKey: showKey)
        isTitleCovered = CoverBook.shared.covers(.episodeTitles, of: CoverSubject(missing, showKey: showKey))
        isWatched = false
        isInProgress = false
        progress = nil
        marker = .missing
        eyebrow = ShowGapsCopy.eyebrow(episode: missing.episode)
        metaParts = [aired].compactMap { $0 }
        spokenText = [String(localized: "Episode \(missing.episode)"), isTitleCovered ? nil : missing.title, ShowGapsCopy.notOnServer, aired].compactMap { $0 }.joined(separator: ", ")
        download = .idle
        playTitle = String(localized: "Play", comment: "Button or menu label that starts playback")
        canPlayFromBeginning = false
        watchedToggleTitle = WatchedService.title(isWatched: false)
        isMissing = true
    }

    package var metaText: String {
        metaParts.joined(separator: " · ")
    }

    /// Watched rows are dimmed so the unwatched ones stand out.
    package var contentAlpha: Double {
        if isMissing { return 0.38 }
        return isSkipped ? 0.45 : (isWatched ? 0.55 : 1)
    }

    private static func spokenDescription(episode: PlexMetadata, inProgress: Bool, download: DownloadBadge) -> String {
        var parts: [String] = []
        if let number = episode.index { parts.append(String(localized: "Episode \(number)")) }
        if episode.index == nil || !CoverBook.shared.covers(.episodeTitles, of: episode.coverSubject) { parts.append(episode.visibleTitle) }
        if episode.isWatched {
            parts.append(String(localized: "watched"))
        } else if inProgress, let left = DetailFormat.spokenDuration(episode.durationSecs - episode.positionSecs) {
            parts.append(String(localized: "\(left) left"))
        } else if let duration = DetailFormat.spokenDuration(episode.durationSecs) {
            parts.append(duration)
        }
        if let downloadText = download.spokenText { parts.append(downloadText) }
        return parts.joined(separator: ", ")
    }
}
