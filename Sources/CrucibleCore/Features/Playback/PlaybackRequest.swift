import Foundation

/// Display metadata a playback surface needs for its title card, Now Playing entry and Up Next hand-off.
package struct PlaybackMetadata: Sendable, Equatable {
    package let title: String
    package let showName: String?
    package let seasonNumber: Int?
    package let episodeNumber: Int?
    package let posterPath: String?
    package let duration: Double?
    /// The show's own poster for an episode, which is what asking to rate the show shows.
    package let showPosterPath: String?
    /// The library the item belongs to, so what follows from watching it keeps to the libraries the viewer shows.
    package let librarySectionID: Int?

    package init(
        title: String,
        showName: String?,
        seasonNumber: Int?,
        episodeNumber: Int?,
        posterPath: String?,
        duration: Double?,
        showPosterPath: String? = nil,
        librarySectionID: Int? = nil
    ) {
        self.title = title
        self.showName = showName
        self.seasonNumber = seasonNumber
        self.episodeNumber = episodeNumber
        self.posterPath = posterPath
        self.duration = duration
        self.showPosterPath = showPosterPath
        self.librarySectionID = librarySectionID
    }

    package init(item: PlexMetadata) {
        self.init(
            title: item.visibleTitle,
            showName: item.grandparentTitle,
            seasonNumber: item.parentIndex,
            episodeNumber: item.index,
            posterPath: item.plainThumb ?? item.grandparentThumb,
            duration: item.durationSecs,
            showPosterPath: item.grandparentThumb,
            librarySectionID: item.librarySectionID
        )
    }
}

/// A downloaded copy of an item served from disk instead of the Plex server.
package struct OfflinePlaybackSource: Sendable {
    package let fileURL: URL
    package let markers: [PlexMarker]
    package let durationSecs: Double
    /// Where the downloaded copy itself was left, for an episode played before it is offered as Up Next.
    package let resumeSecs: Double
    /// The title's own file, when that is what was downloaded and not a converted copy.
    package let file: DownloadedFile?
    /// The subtitles beside the film that came with it.
    package let subtitleFiles: Set<String>

    package init(fileURL: URL, markers: [PlexMarker], durationSecs: Double, resumeSecs: Double = 0, file: DownloadedFile? = nil, subtitleFiles: Set<String> = []) {
        self.file = file
        self.subtitleFiles = subtitleFiles
        self.fileURL = fileURL
        self.markers = markers
        self.durationSecs = durationSecs
        self.resumeSecs = resumeSecs
    }

    /// The stream the download plays as. The title's own file has all of its tracks, and starts with those `choose` takes from its subtitles
    /// and its sounds; a converted copy has none to choose from.
    package func stream(choosing choose: (_ subtitles: [PlexStream], _ sounds: [PlexStream]) -> StreamChoice) -> ResolvedStream {
        guard let file else {
            return ResolvedStream(url: fileURL, isDirectPlay: true, sessionId: "offline", subtitles: [], audioTracks: [], markers: markers)
        }
        let streams = file.media.Part?.first?.Stream ?? []
        let subtitles = streams.filter { $0.streamType == 3 && ($0.key == nil || url(of: $0) != nil) }
        let sounds = streams.filter { $0.streamType == 2 }
        let chosen = choose(subtitles, sounds)
        let isPicture = subtitles.first { $0.id == chosen.subtitleId }?.isBitmap == true
        return ResolvedStream(
            url: fileURL, isDirectPlay: true, sessionId: "offline", subtitles: subtitles, audioTracks: sounds, markers: markers,
            media: file.media, chapters: file.chapters, chosenSubtitleId: chosen.subtitleId, chosenAudioStreamId: chosen.audioStreamId,
            subtitleDelivery: chosen.subtitleId == nil ? .none : file.isOpenedHere && isPicture ? .drawn : .track, isOriginal: file.isOpenedHere
        )
    }

    /// Where the file of a subtitle that came with the film is; nil for one the film carries, or that the server did not give.
    package func url(of subtitle: PlexStream) -> URL? {
        guard let name = DownloadedFile.name(ofSubtitle: subtitle), subtitleFiles.contains(name) else { return nil }
        return fileURL.deletingLastPathComponent().appendingPathComponent(name)
    }
}

/// How a start read off a screen's copy of a title follows the server's own record of it.
package enum ServerStart: Sendable, Equatable {
    /// Where the title was left, or the beginning for one already watched.
    case resume
    /// Where Continue Watching would pick it up: the beginning too for one past the watched threshold.
    case continueWatching

    package func seconds(for item: PlexMetadata) -> Double {
        switch self {
        case .resume: item.resumeSecs
        case .continueWatching: item.continueSecs
        }
    }
}

/// Everything needed to start playing one item: identity, where to resume, which streams the user
/// already chose, and the offline copy to prefer.
package struct PlaybackRequest: Sendable {
    package let ratingKey: String
    package let mediaType: String
    package let showRatingKey: String?
    package let seasonRatingKey: String?
    package let resumePosition: Double
    package let metadata: PlaybackMetadata?
    package let selectedSubtitleId: Int?
    package let selectedAudioStreamId: Int?
    /// The languages to start in when no stream is chosen by id: the ones the viewer had on the episode before.
    package let trackLanguages: TrackLanguages?
    package private(set) var offline: OfflinePlaybackSource?
    package let queue: PlaybackQueue?
    /// Set when `resumePosition` is only what the caller's copy of the title said: the session reads the title again before
    /// it starts and begins where the server has it now, so a title another device moved on since starts in the right place.
    package let serverStart: ServerStart?
    /// How many titles of the sitting played before this one (0 for the one the viewer started), for After the First Episode.
    package let titlesBefore: Int

    package init(
        ratingKey: String,
        mediaType: String,
        showRatingKey: String?,
        seasonRatingKey: String?,
        resumePosition: Double,
        metadata: PlaybackMetadata? = nil,
        selectedSubtitleId: Int? = nil,
        selectedAudioStreamId: Int? = nil,
        trackLanguages: TrackLanguages? = nil,
        offline: OfflinePlaybackSource? = nil,
        queue: PlaybackQueue? = nil,
        serverStart: ServerStart? = nil,
        titlesBefore: Int = 0
    ) {
        self.serverStart = serverStart
        self.titlesBefore = titlesBefore
        self.trackLanguages = trackLanguages
        self.ratingKey = ratingKey
        self.mediaType = mediaType
        self.showRatingKey = showRatingKey
        self.seasonRatingKey = seasonRatingKey
        self.resumePosition = resumePosition
        self.metadata = metadata
        self.selectedSubtitleId = selectedSubtitleId
        self.selectedAudioStreamId = selectedAudioStreamId
        self.offline = offline
        self.queue = queue
    }

    /// Plays `item` from the position the server last stored for it unless `resumePosition` says otherwise.
    /// A watched item starts from the beginning: whatever offset the server still holds is not a place to
    /// resume, it is where the last watching stopped.
    package init(
        item: PlexMetadata,
        resumePosition: Double? = nil,
        selectedSubtitleId: Int? = nil,
        selectedAudioStreamId: Int? = nil,
        offline: OfflinePlaybackSource? = nil,
        queue: PlaybackQueue? = nil
    ) {
        self.init(
            ratingKey: item.id,
            mediaType: item.mediaType,
            showRatingKey: item.grandparentRatingKey,
            seasonRatingKey: item.parentRatingKey,
            resumePosition: resumePosition ?? item.resumeSecs,
            metadata: PlaybackMetadata(item: item),
            selectedSubtitleId: selectedSubtitleId,
            selectedAudioStreamId: selectedAudioStreamId,
            offline: offline,
            queue: queue,
            serverStart: resumePosition == nil && offline == nil ? .resume : nil
        )
    }

    /// `item` picked by hand inside a player: where the viewer left it, in the languages playing now, as the start of a new sitting.
    package init(picked item: PlexMetadata, trackLanguages: TrackLanguages?) {
        self.init(
            ratingKey: item.id,
            mediaType: item.mediaType,
            showRatingKey: item.grandparentRatingKey,
            seasonRatingKey: item.parentRatingKey,
            resumePosition: item.resumeSecs,
            metadata: PlaybackMetadata(item: item),
            trackLanguages: trackLanguages,
            serverStart: .resume
        )
    }

    /// The same request starting at `position`, for a retry that should continue where playback
    /// stopped. The audio and subtitle streams default to the ones this request chose; pass the ones
    /// the viewer switched to since.
    package func resuming(
        at position: Double,
        selectedSubtitleId: Int?? = nil,
        selectedAudioStreamId: Int?? = nil
    ) -> PlaybackRequest {
        PlaybackRequest(
            ratingKey: ratingKey,
            mediaType: mediaType,
            showRatingKey: showRatingKey,
            seasonRatingKey: seasonRatingKey,
            resumePosition: position,
            metadata: metadata,
            selectedSubtitleId: selectedSubtitleId ?? self.selectedSubtitleId,
            selectedAudioStreamId: selectedAudioStreamId ?? self.selectedAudioStreamId,
            trackLanguages: trackLanguages,
            offline: offline,
            queue: queue,
            titlesBefore: titlesBefore
        )
    }

    /// The same request played from the server, for a download that turned out not to play.
    package var withoutDownload: PlaybackRequest {
        var request = self
        request.offline = nil
        return request
    }

    /// Whether what plays is a download the server converted, whose pieces a seek cannot land inside of exactly.
    package var playsConvertedCopy: Bool { offline.map { $0.file == nil } ?? false }

    package var isEpisode: Bool { mediaType == "episode" }

    /// A trailer or other clip, or a title shown on a channel: it plays, but leaves no trace on the server (no timeline, no
    /// place to resume from).
    package var isExtra: Bool { mediaType == Self.extraMediaType || isOnChannel }

    package static let extraMediaType = "clip"

    /// A title of the library shown on a channel made from it, which runs through as it airs: nothing in it is skipped.
    package var isOnChannel: Bool { mediaType == Self.channelMediaType }

    package static let channelMediaType = "channel"

    /// Plays `extra` (a trailer, a featurette) of `title`.
    package static func extra(_ extra: PlexMetadata, of title: PlexMetadata) -> PlaybackRequest {
        PlaybackRequest(
            ratingKey: extra.id,
            mediaType: extraMediaType,
            showRatingKey: nil,
            seasonRatingKey: nil,
            resumePosition: 0,
            metadata: PlaybackMetadata(
                title: extra.title,
                showName: title.title,
                seasonNumber: nil,
                episodeNumber: nil,
                posterPath: title.posterPath ?? extra.posterPath,
                duration: extra.durationSecs
            )
        )
    }

    /// The same request starting where the title really is now, which it was built from an older copy of; nil when the
    /// start was the caller's own choice or already matches. That is where the server has `item`, unless `devicePoint`, this
    /// device's own record of the title, holds a run the server has not heard of yet: a player closed a moment ago whose
    /// last report is still on its way, or never arrived.
    package func followingServer(_ item: PlexMetadata, devicePoint: ResumePoint? = nil) -> PlaybackRequest? {
        guard let serverStart, offline == nil else { return nil }
        let seconds = Self.startSeconds(serverStart, item: item, devicePoint: devicePoint.flatMap { $0.ratingKey == ratingKey ? $0 : nil })
        guard abs(seconds - resumePosition) > ResumePoint.reportTolerance else { return nil }
        return PlaybackRequest(
            ratingKey: ratingKey,
            mediaType: mediaType,
            showRatingKey: showRatingKey,
            seasonRatingKey: seasonRatingKey,
            resumePosition: seconds,
            metadata: metadata,
            selectedSubtitleId: selectedSubtitleId,
            selectedAudioStreamId: selectedAudioStreamId,
            trackLanguages: trackLanguages,
            offline: offline,
            queue: queue
        )
    }

    /// The device's run when it is one the server should still be told of (the rule the launch report follows), else the
    /// server's place. A run that finished the title starts it over, as a watched title does.
    private static func startSeconds(_ rule: ServerStart, item: PlexMetadata, devicePoint: ResumePoint?) -> Double {
        guard let point = devicePoint, point.needsReport, ResumeFlushRule.shouldSend(
            point: point,
            serverOffsetSecs: item.positionSecs,
            serverViewedAt: item.lastViewedAt.map { Date(timeIntervalSince1970: TimeInterval($0)) },
            serverWatched: item.isWatched
        ) else { return rule.seconds(for: item) }
        return point.finished || point.isWatched ? 0 : point.positionSecs
    }

    /// The URL offset the transcoder is asked to start at, or nil when playback starts at the beginning.
    package var transcodeStartSecs: Double? { resumePosition > 0 ? resumePosition : nil }

    package var durationSecs: Double {
        if let offline, offline.durationSecs > 0 { return offline.durationSecs }
        return metadata?.duration ?? 0
    }
}
