import Foundation

/// Everything the movie and episode detail screens derive from one `PlexMetadata`: copy, progress,
/// tracks, cast, facts and related titles. Pure value logic; screens render it.
package struct MovieDetailModel: Sendable {
    /// How far through an item the viewer is, as a fraction and in words.
    package struct PlaybackProgress: Equatable, Sendable {
        package let fraction: Double
        package let text: String
        package let accessibilityText: String
    }

    private static let crewLimit = 2
    private static let castLimit = 20

    package let item: PlexMetadata
    package let showRatingKey: String?
    package let seasonRatingKey: String?

    package init(item: PlexMetadata, showRatingKey: String? = nil, seasonRatingKey: String? = nil) {
        self.item = item
        self.showRatingKey = showRatingKey
        self.seasonRatingKey = seasonRatingKey
    }

    package var isEpisode: Bool {
        item.mediaType == "episode"
    }

    package var showKey: String? {
        showRatingKey ?? item.grandparentRatingKey
    }

    package var seasonKey: String? {
        seasonRatingKey ?? item.parentRatingKey
    }

    package var extras: [PlexMetadata] {
        DetailExtras.items(in: item)
    }

    package var collectionNames: [String] {
        item.collectionNames
    }

    /// Episodes link to their show and, within a season, to the next episode; a title in collections links to each of them.
    package var hasLinks: Bool {
        (isEpisode && (showKey != nil || seasonKey != nil)) || !collectionNames.isEmpty
    }

    package var showRoute: DetailRoute? {
        showKey.map { .show(ratingKey: $0, initialSeasonKey: seasonKey) }
    }

    package func nextEpisodeRoute(_ next: PlexMetadata) -> DetailRoute? {
        seasonKey.map { .episode(next, showRatingKey: showKey, seasonRatingKey: $0) }
    }

    package var playTitle: String {
        hasResumePosition ? String(localized: "Resume", comment: "Button or menu label that resumes playback from the saved position") : String(localized: "Play", comment: "Button or menu label that starts playback")
    }

    package var playAccessibilityLabel: String {
        guard hasResumePosition else { return String(localized: "Play \(item.visibleTitle)") }
        if let left = DetailFormat.spokenDuration(item.durationSecs - item.positionSecs), item.durationSecs > item.positionSecs {
            return String(localized: "Resume \(item.visibleTitle), \(left) left")
        }
        return String(localized: "Resume \(item.visibleTitle)")
    }

    package var watchedToggleTitle: String {
        WatchedService.title(isWatched: item.isWatched)
    }

    package var userRating: UserRating? {
        UserRating(plexValue: item.userRating)
    }

    /// The position playback starts from: the beginning for an episode already watched, otherwise the
    /// downloaded copy's own resume point when playing offline, else the server's.
    package func resumePosition(offlineResumeSecs: Double?) -> Double {
        guard !item.isWatched else { return 0 }
        return offlineResumeSecs ?? item.positionSecs
    }

    /// Whether there is somewhere to resume: a watched item has nothing left to resume, whatever offset
    /// the server or a download still carries.
    package var hasProgress: Bool {
        !item.isWatched && item.positionSecs > 0 && item.durationSecs > item.positionSecs
    }

    package var hasResumePosition: Bool {
        !item.isWatched && item.positionSecs > 0
    }

    package var progress: PlaybackProgress {
        let fraction = item.durationSecs > 0 ? item.positionSecs / item.durationSecs : 0
        let text = DetailFormat.remaining(position: item.positionSecs, duration: item.durationSecs) ?? ""
        let spokenLeft = DetailFormat.spokenDuration(item.durationSecs - item.positionSecs).map { String(localized: "\($0) left") } ?? ""
        return PlaybackProgress(
            fraction: fraction,
            text: text,
            accessibilityText: String(localized: "\(Int((fraction * 100).rounded())) percent watched, \(spokenLeft)")
        )
    }

    package var heroInfo: DetailHeroInfo {
        heroInfo(trakt: [])
    }

    /// The hero's text, with what Trakt scores the title beside Plex's own rating once it is known.
    package func heroInfo(trakt: [TraktScore]) -> DetailHeroInfo {
        let eyebrow = self.eyebrow
        let dateText: String? = isEpisode
            ? (Formatters.plexDate(item.originallyAvailableAt) ?? item.year.map(String.init))
            : item.year.map(String.init)
        var leading: [String] = dateText.map { [$0] } ?? []
        if let runtime = DetailFormat.runtime(item.durationSecs) { leading.append(runtime) }
        let ratings = DetailFormat.ratings(
            audience: item.audienceRating,
            audienceImage: item.audienceRatingImage,
            critic: item.rating,
            criticImage: item.ratingImage,
            trakt: trakt
        ).covered(for: item.coverSubject)
        let meta = DetailMeta(leading: leading, ratings: ratings)

        let audio = DetailFormat.primaryAudioStream(item)
        let badges = DetailFormat.technicalBadges(for: item, contentRating: item.contentRating, audio: audio)

        var spoken = [item.visibleTitle]
        if isEpisode {
            if let show = item.grandparentTitle { spoken.append(show) }
            if let season = item.parentIndex, let episode = item.index { spoken.append(String(localized: "season \(season) episode \(episode)")) }
        } else if !eyebrow.isEmpty {
            spoken.append(eyebrow.lowercased())
        }
        if let dateText { spoken.append(dateText) }
        if let duration = DetailFormat.spokenDuration(item.durationSecs) { spoken.append(duration) }
        spoken.append(contentsOf: ratings.spoken)
        spoken.append(contentsOf: badges)

        return DetailHeroInfo(
            eyebrow: eyebrow,
            title: item.visibleTitle,
            meta: meta,
            badges: badges,
            accessibilityText: spoken.joined(separator: ", ")
        )
    }

    private var eyebrow: String {
        switch item.mediaType {
        case "episode":
            return [String(localized: "EPISODE"), DetailFormat.episodeCode(season: item.parentIndex, episode: item.index)]
                .compactMap { $0 }
                .joined(separator: " · ")
        case "movie": return String(localized: "MOVIE")
        default: return item.mediaType == "unknown" ? "" : item.mediaType.uppercased()
        }
    }

    /// Episodes show their still (or the season or show art behind it), everything else its backdrop or poster.
    package var heroArtwork: DetailArtwork {
        if isEpisode {
            return DetailArtwork(path: item.visibleThumb ?? item.art ?? item.grandparentArt, isBackdrop: item.thumb != nil || item.art != nil)
        }
        return DetailArtwork(path: item.art ?? item.thumb, isBackdrop: item.art != nil)
    }

    package var hasSummary: Bool {
        !(item.summary ?? "").isEmpty
    }

    package var hasTracks: Bool {
        !item.audioStreams.isEmpty || !item.subtitleStreams.isEmpty
    }

    /// Keeps the viewer's audio and subtitle picks when the new metadata still has them. Until the viewer picks, the tracks are
    /// the ones playback would start with: the languages remembered for the show (`remembered`), else the streams the server
    /// selected for the viewer, which follow their Plex account's language and subtitle preferences, else a subtitle in
    /// `captionLanguage` for a viewer who keeps captions always on; audio falls back to the file's default track.
    package func reconciledTracks(
        audioId: Int?,
        subtitleId: Int?,
        viewerPicked: Bool = true,
        remembered: TrackLanguages? = nil,
        captionLanguage: String? = nil
    ) -> TrackSelection {
        let audioStreams = item.audioStreams
        let subtitleStreams = item.subtitleStreams
        var audio = audioId
        var subtitle = subtitleId
        if !viewerPicked {
            if let remembered {
                (subtitle, audio) = remembered.streamIds(subtitles: subtitleStreams, audioTracks: audioStreams)
            } else {
                subtitle = subtitleStreams.first { $0.selected == true }?.id
                    ?? captionLanguage.flatMap { StreamResolver.captionSubtitle(in: $0, among: subtitleStreams)?.id }
                audio = audioStreams.first { $0.selected == true }?.id
            }
        }
        if audio == nil || !audioStreams.contains(where: { $0.id == audio }) {
            audio = (audioStreams.first(where: { $0.isDefault == true }) ?? audioStreams.first)?.id
        }
        if let current = subtitle, !subtitleStreams.contains(where: { $0.id == current }) {
            subtitle = nil
        }
        return TrackSelection(audioId: audio, subtitleId: subtitle)
    }

    /// The Audio button's value, or nil when the item has no audio tracks.
    package func audioButtonValue(selectedId: Int?) -> String? {
        guard !item.audioStreams.isEmpty else { return nil }
        return DetailFormat.primaryAudioStream(item, selectedId: selectedId).map(DetailFormat.audioValue) ?? String(localized: "Default", comment: "Audio or subtitle track that is selected by default")
    }

    /// The Subtitles button's value, or nil when the item has no subtitle tracks.
    package func subtitleButtonValue(selectedId: Int?) -> String? {
        let subtitles = item.subtitleStreams
        guard !subtitles.isEmpty else { return nil }
        return subtitles.first { $0.id != nil && $0.id == selectedId }.map(DetailFormat.subtitleValue) ?? String(localized: "Off", comment: "Subtitle track setting: subtitles are turned off")
    }

    package func audioOptions(selectedId: Int?) -> [TrackOption] {
        item.audioStreams.map { stream in
            let detail = DetailFormat.audioDetail(stream)
            return TrackOption(
                id: stream.id,
                title: stream.displayTitle ?? DetailFormat.languageName(stream),
                detail: detail.isEmpty ? nil : detail,
                isSelected: stream.id == selectedId,
                isEnabled: true
            )
        }
    }

    /// Image-based subtitles cannot be picked, because the player cannot render them: they are listed but disabled, and ticked
    /// only when the server selected one for the viewer, which it burns into the picture.
    package func subtitleOptions(selectedId: Int?) -> [TrackOption] {
        item.subtitleStreams.map { stream in
            let detail = DetailFormat.subtitleDetail(stream)
            return TrackOption(
                id: stream.id,
                title: stream.displayTitle ?? DetailFormat.languageName(stream),
                detail: detail.isEmpty ? nil : detail,
                isSelected: stream.id != nil && stream.id == selectedId,
                isEnabled: !stream.isBitmap
            )
        }
    }

    /// Up to two directors and two writers as cast-rail entries; a person who does both appears once with both roles, opening
    /// the titles of the first credit the server names them by.
    package var crew: [PlexRole] {
        var order = [String]()
        var roles = [String: [String]]()
        var tags = [String: PlexTag]()
        let directors = (item.Director ?? []).prefix(Self.crewLimit).map { ($0, String(localized: "Director", comment: "Crew role label for a film or episode director")) }
        let writers = (item.Writer ?? []).prefix(Self.crewLimit).map { ($0, String(localized: "Writer", comment: "Crew role label for a writer")) }
        for (tag, role) in directors + writers {
            if roles[tag.tag] == nil {
                order.append(tag.tag)
                tags[tag.tag] = tag
            }
            roles[tag.tag, default: []].append(role)
        }
        return order.map { name in
            let tag = tags[name]
            return PlexRole(id: tag?.id, tag: name, role: roles[name]?.joined(separator: ", "), thumb: tag?.thumb, tagKey: tag?.tagKey, filter: tag?.filter)
        }
    }

    /// The title a person's page names the cast it came from after: an episode's show, else the title itself.
    package var personContextTitle: String {
        isEpisode ? item.grandparentTitle ?? item.visibleTitle : item.visibleTitle
    }

    /// Crew first, then up to twenty cast, without the same person twice.
    package var castAndCrew: [PlexRole] {
        var seen = Set<PlexRole>()
        return (crew + item.cast.prefix(Self.castLimit)).filter { seen.insert($0).inserted }
    }

    /// The rows of the Details grid, in display order, without repeats.
    package var facts: [DetailFact] {
        var facts: [DetailFact] = []
        func add(_ key: String, _ value: String?) {
            guard let value, !value.isEmpty else { return }
            facts.append(DetailFact(key: key, value: value))
        }
        add(UserRatingCopy.title, item.visibleRating.map(UserRatingCopy.detail))
        let directors = item.directors.prefix(Self.crewLimit)
        add(directors.count > 1 ? String(localized: "Directors") : String(localized: "Director", comment: "Crew role label for a film or episode director"), directors.isEmpty ? nil : directors.joined(separator: ", "))
        let writers = item.writers.prefix(Self.crewLimit)
        add(writers.count > 1 ? String(localized: "Writers") : String(localized: "Writer", comment: "Crew role label for a writer"), writers.isEmpty ? nil : writers.joined(separator: ", "))
        add(String(localized: "Studio", comment: "Details row label for the studio"), item.studio)
        if isEpisode {
            add(String(localized: "Aired", comment: "Details row label for the original air date"), Formatters.plexDate(item.originallyAvailableAt))
        }
        add(String(localized: "Added", comment: "Details row label for when the item was added"), DetailFormat.addedDate(item.addedAt))
        add(String(localized: "File", comment: "Details row label for the media file"), DetailFormat.fileFact(item))
        add(String(localized: "Audio", comment: "Details row label for the audio tracks"), DetailFormat.audioFact(DetailFormat.primaryAudioStream(item)))
        var seen = Set<DetailFact>()
        return facts.filter { seen.insert($0).inserted }
    }

    package var related: [PlexMetadata] {
        DetailRelated.items(in: item)
    }

    /// The episode after `ratingKey` within `episodes`, which are one season's episodes: the last
    /// episode of a season has no next episode, the following season is never entered.
    package static func nextEpisode(after ratingKey: String, in episodes: [PlexMetadata]) -> PlexMetadata? {
        EpisodeOrder.next(after: ratingKey, in: episodes)
    }
}

/// The "More Like This" shelf shared by movie and show screens.
package enum DetailRelated {
    package static let limit = 18

    /// Titles from every related hub, the screen's own item and the libraries left out excluded, without repeats, capped
    /// at eighteen.
    package static func items(in item: PlexMetadata, excluding excluded: Set<Int> = LibraryVisibility.excluded) -> [PlexMetadata] {
        var seen = Set<String>()
        return Array(
            LibraryVisibility.shown(item.relatedHubs.flatMap { $0.Metadata ?? [] }, excluding: excluded)
                .filter { $0.id != item.id && seen.insert($0.id).inserted }
                .prefix(limit)
        )
    }
}
