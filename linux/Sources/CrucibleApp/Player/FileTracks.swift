import CrucibleCore

/// The server's streams of a file playing directly, as mpv's tracks: mpv numbers each kind from 1 in the order the file carries
/// them, the order the server lists the file's own streams in. A subtitle with a key sits beside the file and is fetched and
/// added instead.
struct FileTracks {
    /// The audio track to open with: the one chosen, else the file's default, else its first.
    let audio: Int?
    /// The subtitle in the file to open with; nil when subtitles are off or the chosen one sits beside the file.
    let subtitle: Int?
    /// The chosen subtitle when it sits beside the file.
    let sidecar: PlexStream?

    init(_ stream: ResolvedStream) {
        let audioId = stream.chosenAudioStreamId
            ?? stream.audioTracks.first { $0.isDefault == true }?.id
            ?? stream.audioTracks.first?.id
        audio = Self.audioTrack(audioId, among: stream.audioTracks)
        let chosen = stream.subtitles.first { $0.id != nil && $0.id == stream.chosenSubtitleId }
        subtitle = chosen.flatMap { Self.subtitleTrack($0.id, among: stream.subtitles) }
        sidecar = chosen?.key == nil ? nil : chosen
    }

    /// mpv options that open `stream` in the language chosen. A converted one brings the chosen subtitle as text of its own, or has it in
    /// its picture already, or gets it as a file once it is open.
    static func openingOptions(of stream: ResolvedStream) -> KeyValuePairs<String, String> {
        if stream.isDirectPlay { return FileTracks(stream).loadOptions }
        return stream.subtitleDelivery == .track ? ["sid": "auto", "subs-fallback": "yes"] : ["sid": "no"]
    }

    /// The subtitle to fetch as a file once `stream` is open.
    static func subtitleToFetch(for stream: ResolvedStream) -> PlexStream? {
        if stream.isDirectPlay { return FileTracks(stream).sidecar }
        guard stream.subtitleDelivery == .beside else { return nil }
        return stream.subtitles.first { $0.id != nil && $0.id == stream.chosenSubtitleId }
    }

    /// Whether mpv can go over to the subtitle `id`, or to none, without another stream: in a file it has every track of, and over a
    /// converted picture with nothing drawn in from a server that gives the text as a file.
    static func switchesInPlace(toSubtitle id: Int?, of stream: ResolvedStream) -> Bool {
        if stream.isDirectPlay { return true }
        guard !stream.opensWhereAsked, stream.subtitleDelivery == .none || stream.subtitleDelivery == .beside else { return false }
        return id == nil || stream.subtitles.contains { $0.id == id && !$0.isBitmap }
    }

    /// mpv options that open the file on these tracks, so it starts in the right language instead of switching once open.
    var loadOptions: KeyValuePairs<String, String> {
        ["aid": audioOption, "sid": subtitleOption]
    }

    /// The same for a title joined in the middle of a channel: at the nearest whole picture, since decoding on to the exact
    /// second would only make the viewer wait for it.
    var joinOptions: KeyValuePairs<String, String> {
        ["aid": audioOption, "sid": subtitleOption, "hr-seek": "no"]
    }

    private var audioOption: String { audio.map(String.init) ?? "auto" }
    private var subtitleOption: String { subtitle.map(String.init) ?? "no" }

    /// mpv's number for the audio stream `id`.
    static func audioTrack(_ id: Int?, among tracks: [PlexStream]) -> Int? {
        guard let id else { return nil }
        return tracks.firstIndex { $0.id == id }.map { $0 + 1 }
    }

    /// mpv's number for the subtitle stream `id` when the file carries it; nil for one beside the file.
    static func subtitleTrack(_ id: Int?, among subtitles: [PlexStream]) -> Int? {
        guard let id else { return nil }
        return subtitles.filter { $0.key == nil }.firstIndex { $0.id == id }.map { $0 + 1 }
    }
}
