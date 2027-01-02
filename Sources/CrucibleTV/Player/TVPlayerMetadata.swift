import AVFoundation
import CrucibleCore
import CrucibleDesign
import MediaPlayer
import UIKit

/// What the system player and the system say about the title: the words in the transport bar, and its picture outside the app.
enum TVPlayerMetadata {
    private static let artworkWidth = 600

    /// What the pre-roll and the transport bar call the item before the server's full record arrives.
    static func headline(for display: PlaybackMetadata?) -> (title: String, subtitle: String?) {
        guard let display else { return ("", nil) }
        return (display.title, subtitle(display: display, detail: nil))
    }

    /// The episode line "Show · S2 · E5" or the movie's "2021 · PG-13".
    static func subtitle(display: PlaybackMetadata, detail: PlexMetadata?) -> String? {
        if let showName = display.showName {
            let code = Formatters.episodeCode(display.seasonNumber, display.episodeNumber)
            return [showName, code].compactMap { $0 }.joined(separator: " · ")
        }
        let parts = [detail?.year.map(String.init), detail?.contentRating]
        let line = parts.compactMap { $0 }.joined(separator: " · ")
        return line.isEmpty ? nil : line
    }

    static func loadPoster(path: String?) async -> UIImage? {
        guard let path else { return nil }
        return await ImageLoader.shared.loadImage(path: path, width: artworkWidth)
    }

    /// What the transport bar says: the title, and over it an episode's show and number or a film's year and rating. Nothing else, since
    /// a description, artwork or anything more brings up the system's own Info tab beside Crucible's.
    static func items(display: PlaybackMetadata, detail: PlexMetadata?) -> [AVMetadataItem] {
        [
            make(.commonIdentifierTitle, display.title),
            make(.iTunesMetadataTrackSubTitle, subtitle(display: display, detail: detail)),
        ].compactMap { $0 }
    }

    /// The artwork for what shows the title outside the app, such as the remote on an iPhone.
    static func nowPlaying(display: PlaybackMetadata, artwork: UIImage?) -> [String: Any] {
        var info: [String: Any] = [MPMediaItemPropertyTitle: display.title]
        if let show = display.showName { info[MPMediaItemPropertyArtist] = show }
        if let artwork { info[MPMediaItemPropertyArtwork] = MPMediaItemArtwork(boundsSize: artwork.size) { @Sendable _ in artwork } }
        return info
    }

    private static func make(_ identifier: AVMetadataIdentifier, _ value: String?) -> AVMetadataItem? {
        guard let value, !value.isEmpty else { return nil }
        let item = AVMutableMetadataItem()
        item.identifier = identifier
        item.value = value as NSString
        item.extendedLanguageTag = "und"
        return item
    }
}

extension TVPlaybackRequest {
    /// The engine's view of this request.
    var playbackRequest: PlaybackRequest {
        PlaybackRequest(
            ratingKey: ratingKey,
            mediaType: mediaType,
            showRatingKey: showRatingKey,
            seasonRatingKey: seasonRatingKey,
            resumePosition: resumeSeconds,
            metadata: display.map {
                PlaybackMetadata(
                    title: $0.title,
                    showName: $0.showName,
                    seasonNumber: $0.seasonNumber,
                    episodeNumber: $0.episodeNumber,
                    posterPath: $0.posterPath,
                    duration: $0.durationSeconds,
                    showPosterPath: $0.showPosterPath
                )
            },
            selectedSubtitleId: selectedSubtitleStreamID,
            selectedAudioStreamId: selectedAudioStreamID,
            queue: queue,
            serverStart: serverStart
        )
    }
}
