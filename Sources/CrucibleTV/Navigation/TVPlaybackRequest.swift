import CrucibleCore

/// Everything the player needs to start an item: identity, where the show and season sit for Up
/// Next, the resume position and the user's explicit stream picks.
struct TVPlaybackRequest: Sendable, Equatable {
    /// What the info panel and Now Playing show while the stream is still resolving.
    struct Display: Sendable, Equatable {
        let title: String
        let showName: String?
        let seasonNumber: Int?
        let episodeNumber: Int?
        let posterPath: String?
        let durationSeconds: Double?
        var showPosterPath: String? = nil
    }

    let ratingKey: String
    let mediaType: String
    let showRatingKey: String?
    let seasonRatingKey: String?
    let resumeSeconds: Double
    let selectedAudioStreamID: Int?
    let selectedSubtitleStreamID: Int?
    let display: Display?
    let queue: PlaybackQueue?
    /// Set when `resumeSeconds` came from the caller's copy of the title, which the player checks against the server's.
    let serverStart: ServerStart?

    init(
        ratingKey: String,
        mediaType: String,
        showRatingKey: String? = nil,
        seasonRatingKey: String? = nil,
        resumeSeconds: Double = 0,
        selectedAudioStreamID: Int? = nil,
        selectedSubtitleStreamID: Int? = nil,
        display: Display? = nil,
        queue: PlaybackQueue? = nil,
        serverStart: ServerStart? = nil
    ) {
        self.serverStart = serverStart
        self.ratingKey = ratingKey
        self.mediaType = mediaType
        self.showRatingKey = showRatingKey
        self.seasonRatingKey = seasonRatingKey
        self.resumeSeconds = resumeSeconds
        self.selectedAudioStreamID = selectedAudioStreamID
        self.selectedSubtitleStreamID = selectedSubtitleStreamID
        self.display = display
        self.queue = queue
    }

    /// Builds the request for `item`, resuming where the server says it was left unless
    /// `resumeSeconds` overrides it (pass 0 for Play from Beginning). A watched item starts from the
    /// beginning: its offset is where the last watching stopped, not a place to continue from.
    /// `following` says how an overriding `resumeSeconds` that was itself read off `item` follows the server.
    init(
        item: PlexMetadata,
        resumeSeconds: Double? = nil,
        selectedAudioStreamID: Int? = nil,
        selectedSubtitleStreamID: Int? = nil,
        queue: PlaybackQueue? = nil,
        following: ServerStart? = nil
    ) {
        self.init(
            ratingKey: item.id,
            mediaType: item.mediaType,
            showRatingKey: item.grandparentRatingKey,
            seasonRatingKey: item.parentRatingKey,
            resumeSeconds: resumeSeconds ?? item.continueSecs,
            selectedAudioStreamID: selectedAudioStreamID,
            selectedSubtitleStreamID: selectedSubtitleStreamID,
            display: Display(
                title: item.visibleTitle,
                showName: item.grandparentTitle,
                seasonNumber: item.parentIndex,
                episodeNumber: item.index,
                posterPath: item.plainThumb ?? item.grandparentThumb,
                durationSeconds: item.durationSecs,
                showPosterPath: item.grandparentThumb
            ),
            queue: queue,
            serverStart: resumeSeconds == nil ? .continueWatching : following
        )
    }
}
