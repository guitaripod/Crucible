import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MidgarCore

/// How the stream carries the subtitle it was resolved with.
package enum SubtitleDelivery: String, Sendable {
    /// No subtitle travels with the stream.
    case none
    /// A text track the player shows and hides itself: a WebVTT rendition of the transcode, or a track of the file that
    /// plays directly.
    case track
    /// Drawn into the picture by the transcoder; only image-based subtitles come this way.
    case burned
    /// A file of its own that the player fetches and draws over a converted picture, in the look the subtitle was made with.
    case beside
    /// Pictures of the file's own, which this device reads out of it and draws over the film (`OriginalFiles`).
    case drawn

    /// The transcoder's `subtitles` parameter for this delivery.
    var transcodeParameter: String {
        switch self {
        case .none, .beside, .drawn: "none"
        case .track: "auto"
        case .burned: "burn"
        }
    }
}

package struct ResolvedStream: Sendable {
    package let url: URL
    package let isDirectPlay: Bool
    /// Whether the file is one this device opens and repackages itself (`OriginalFiles`), which the system player alone cannot play.
    package let isOriginal: Bool
    package let sessionId: String
    package let subtitles: [PlexStream]
    package let audioTracks: [PlexStream]
    package let markers: [PlexMarker]
    /// Every skippable stretch: Plex's markers, then what the file's chapter names mark.
    package let segments: [SkipMarker]
    /// The file being played, for Stream Info.
    package let media: PlexMedia?
    /// What the server decided about a converted stream, when it said.
    package let decision: PlaybackDecision?
    /// The title's chapters in order, when the file has more than one.
    package let chapters: [PlexChapter]
    /// The subtitle and audio stream this stream was resolved with, including ones picked from remembered languages.
    package let chosenSubtitleId: Int?
    package let chosenAudioStreamId: Int?
    /// How the chosen subtitle reaches the screen.
    package let subtitleDelivery: SubtitleDelivery
    /// Which of the title's versions plays, for a title the server keeps in more than one file.
    package let mediaIndex: Int

    /// Whether the player starts where the stream was asked from by itself, as a Plex server's playlist makes it. Another server's
    /// playlist is the whole title, which plays from its beginning unless the player is sent on.
    package let opensWhereAsked: Bool
    /// What has to be put right in the list of the picture's pieces on its way to the player.
    package let pieceFault: PieceFault?
    /// Whether the player has to be sent to the place to start from.
    package var needsSeek: Bool { isDirectPlay || !opensWhereAsked }
    /// How the player's clock reads on this stream, when that is known before it plays.
    package var clock: TranscodeClock? { opensWhereAsked ? nil : .itemTimeline }
    /// Whether the playlists and the text of the subtitle have to go through `SubtitledPlaylist`, as another server's do.
    package var needsSubtitlePutRight: Bool { !isDirectPlay && !opensWhereAsked && subtitleDelivery == .track }

    /// Whether the server encodes the picture for this stream, rather than sending the file's own or only repackaging it. Counts as
    /// so when the server did not say.
    package var isEncoded: Bool { !isDirectPlay && decision?.videoDecision != "copy" }

    package init(
        url: URL,
        isDirectPlay: Bool,
        sessionId: String,
        subtitles: [PlexStream],
        audioTracks: [PlexStream],
        markers: [PlexMarker],
        media: PlexMedia? = nil,
        decision: PlaybackDecision? = nil,
        chapters: [PlexChapter] = [],
        chosenSubtitleId: Int? = nil,
        chosenAudioStreamId: Int? = nil,
        segments: [SkipMarker]? = nil,
        subtitleDelivery: SubtitleDelivery = .none,
        mediaIndex: Int = 0,
        opensWhereAsked: Bool = true,
        pieceFault: PieceFault? = nil,
        isOriginal: Bool = false
    ) {
        self.isOriginal = isOriginal
        self.pieceFault = pieceFault
        self.opensWhereAsked = opensWhereAsked
        self.mediaIndex = mediaIndex
        self.segments = segments ?? markers.compactMap(SkipMarker.init)
        self.subtitleDelivery = subtitleDelivery
        self.chosenSubtitleId = chosenSubtitleId
        self.chosenAudioStreamId = chosenAudioStreamId
        self.url = url
        self.isDirectPlay = isDirectPlay
        self.sessionId = sessionId
        self.subtitles = subtitles
        self.audioTracks = audioTracks
        self.markers = markers
        self.media = media
        self.decision = decision
        self.chapters = chapters
    }

    /// The same stream restarted under another server session.
    package func restarted(url: URL, sessionId: String) -> ResolvedStream {
        ResolvedStream(
            url: url, isDirectPlay: isDirectPlay, sessionId: sessionId, subtitles: subtitles, audioTracks: audioTracks, markers: markers,
            media: media, decision: decision, chapters: chapters, chosenSubtitleId: chosenSubtitleId, chosenAudioStreamId: chosenAudioStreamId,
            segments: segments,
            subtitleDelivery: subtitleDelivery,
            mediaIndex: mediaIndex,
            opensWhereAsked: opensWhereAsked,
            pieceFault: pieceFault,
            isOriginal: isOriginal
        )
    }

    /// How the player shows `id` from what it already has.
    private func delivery(ofTrack id: Int?) -> SubtitleDelivery {
        guard let id else { return .none }
        guard isDirectPlay else { return .beside }
        return isOriginal && subtitles.first { $0.id == id }?.isBitmap == true ? .drawn : .track
    }

    /// The same stream with these of its tracks playing, switched by the player itself.
    package func playing(audio: Int?, subtitle: Int?) -> ResolvedStream {
        ResolvedStream(
            url: url, isDirectPlay: isDirectPlay, sessionId: sessionId, subtitles: subtitles, audioTracks: audioTracks, markers: markers,
            media: media, decision: decision, chapters: chapters, chosenSubtitleId: subtitle, chosenAudioStreamId: audio,
            segments: segments,
            subtitleDelivery: delivery(ofTrack: subtitle),
            mediaIndex: mediaIndex,
            opensWhereAsked: opensWhereAsked,
            pieceFault: pieceFault,
            isOriginal: isOriginal
        )
    }
}

/// Which of a title's versions to play when the server keeps it in more than one file, as it does once copies are merged: one
/// this device plays as it is first, then the larger picture, then the higher bitrate, the server's first on a tie. A player
/// that takes every file picks by picture and bitrate alone.
package enum MediaVersions {
    package static func preferredIndex(_ media: [PlexMedia], capabilities: PlaybackCapabilities = .current) -> Int? {
        media.indices
            .filter { media[$0].Part?.first != nil }
            .max { rank(media[$0], capabilities) < rank(media[$1], capabilities) }
    }

    /// The version `preferredIndex` picks, or the first when none has a file.
    package static func preferred(_ media: [PlexMedia]?, capabilities: PlaybackCapabilities = .current) -> PlexMedia? {
        guard let media else { return nil }
        return preferredIndex(media, capabilities: capabilities).map { media[$0] } ?? media.first
    }

    private static func rank(_ media: PlexMedia, _ capabilities: PlaybackCapabilities) -> (Int, Int, Int) {
        let plays = capabilities.playsEveryFile
            || StreamResolver.isDirectPlayable(container: media.containerName, videoCodec: media.videoCodec, audioCodec: media.audioCodec,
                                               capabilities: capabilities)
            || OriginalFiles.takes(media, capabilities: capabilities)
        return (plays ? 1 : 0, media.height ?? 0, media.bitrate ?? 0)
    }
}

package enum StreamResolverError: Error, LocalizedError {
    case noMediaFound
    case noConnectionURL
    /// The server's decision refused the stream; the message says why.
    case refused(String)

    package var errorDescription: String? {
        switch self {
        case .noMediaFound: return String(localized: "No playable media found")
        case .noConnectionURL: return String(localized: "Could not build stream URL")
        case .refused(let message): return message
        }
    }
}

package enum StreamResolver {
    private static let directPlayContainers: Set<String> = ["mp4", "mov", "m4v"]
    private static let directPlayVideoCodecs: Set<String> = ["h264", "hevc"]
    private static let directPlayAudioCodecs: Set<String> = ["aac", "ac3", "eac3", "mp3", "alac", "flac"]

    /// Subtitle codecs a file carries that the player shows from the file itself when it plays directly.
    private static let fileTrackSubtitleCodecs: Set<String> = ["mov_text", "tx3g"]

    /// Resolves how to play `ratingKey`. Streams chosen by id win; with none chosen, `languages` picks this file's streams in
    /// the languages the viewer had before, and with neither, `honorsServerSelection` takes the subtitle the server selected for
    /// the viewer (their Plex account's subtitle preferences), else one in `captionLanguage`, the language of the device's
    /// always-on captions. The server is told the choice, so a converted stream carries exactly that subtitle, or none. A text
    /// subtitle travels as a WebVTT track; an image subtitle, or a text one on a server that answers it will burn it in, is burned.
    /// A player that takes every file (`PlaybackCapabilities.playsEveryFile`) plays it as it is at full quality, whatever it
    /// carries and whichever streams are chosen; so does one that is opened here (`OriginalFiles`). A file that already is within the quality chosen counts as full quality: the server
    /// has nothing to gain on it.
    package static func resolve(
        api: APIClient,
        ratingKey: String,
        startSecs: Double?,
        selectedSubtitleId: Int?,
        selectedAudioStreamId: Int?,
        languages: TrackLanguages? = nil,
        honorsServerSelection: Bool = false,
        captionLanguage: String? = nil,
        forceTranscode: Bool = false,
        capabilities: PlaybackCapabilities = .current
    ) async throws -> ResolvedStream {
        let container = try await api.requestContainer(.metadata(ratingKey: ratingKey))
        guard let metadata = container.Metadata?.first,
              let versions = metadata.Media,
              let mediaIndex = MediaVersions.preferredIndex(versions, capabilities: capabilities),
              let part = versions[mediaIndex].Part?.first else {
            throw StreamResolverError.noMediaFound
        }
        let media = versions[mediaIndex]

        let sessionId = ServerSeat.of(ratingKey).marked(id: UUID().uuidString)
        let book = await api.addresses
        let token = api.token

        let subtitles = part.Stream?.filter { $0.streamType == 3 } ?? []
        let audioTracks = part.Stream?.filter { $0.streamType == 2 } ?? []
        let markers = metadata.Marker ?? []
        let chapters = ChapterList.playable(metadata.Chapter ?? [])
        let segments = SkipSegments.make(markers: markers, chapters: metadata.Chapter ?? [], durationSecs: Double(part.duration ?? metadata.duration ?? 0) / 1000)

        let starting = startingStreams(
            StreamChoice(subtitleId: selectedSubtitleId, audioStreamId: selectedAudioStreamId), subtitles: subtitles, audioTracks: audioTracks,
            languages: languages, honorsServerSelection: honorsServerSelection, captionLanguage: captionLanguage
        )
        let selectedSubtitleId = starting.subtitleId
        let selectedAudioStreamId = starting.audioStreamId
        let subtitle = subtitles.first { $0.id != nil && $0.id == selectedSubtitleId }
        let defaultAudioId = audioTracks.first(where: { $0.isDefault == true })?.id ?? audioTracks.first?.id
        let wantsNonDefaultAudio = selectedAudioStreamId != nil && selectedAudioStreamId != defaultAudioId
        let subtitleIsInFile = subtitle.map(isFileTrack) ?? true

        await applyStreamSelection(
            api: api,
            ratingKey: ratingKey,
            partId: part.id,
            audioStreamId: selectedAudioStreamId ?? defaultAudioId,
            subtitleStreamId: selectedSubtitleId
        )

        let source = DynamicRange(file: part.Stream)
        let playsAsItIs = capabilities.playsEveryFile || (
            subtitleIsInFile && !wantsNonDefaultAudio && systemPlays(media, capabilities: capabilities)
        )
        let isWithinLimit = media.isWithin(QualityPolicy.current(for: book.baseURL).ceiling)
        let isOriginal = !playsAsItIs && OriginalFiles.takes(media, from: book.kind(of: ratingKey), capabilities: capabilities)
        if !forceTranscode,
           isWithinLimit,
           playsAsItIs || isOriginal,
           let directURL = book.file(part.key) {
            MidgarLog.notice("Direct play ratingKey=\(ratingKey) source=\(source.name) opened=\(isOriginal ? "here" : "by the player")", category: .playback)
            return ResolvedStream(
                url: directURL,
                isDirectPlay: true,
                sessionId: sessionId,
                subtitles: subtitles,
                audioTracks: audioTracks,
                markers: markers,
                media: media,
                chapters: chapters,
                chosenSubtitleId: selectedSubtitleId,
                chosenAudioStreamId: selectedAudioStreamId,
                segments: segments,
                subtitleDelivery: subtitle.map { isOriginal && $0.isBitmap ? .drawn : .track } ?? .none,
                mediaIndex: mediaIndex,
                isOriginal: isOriginal
            )
        }

        var delivery = subtitle.map { book.delivery(of: $0, in: ratingKey, to: capabilities) } ?? .none
        guard let url = transcodeURL(
            from: book,
            ratingKey: ratingKey,
            mediaIndex: mediaIndex,
            file: part.key,
            session: sessionId,
            startSecs: startSecs,
            subtitlesMode: delivery.transcodeParameter,
            audioStream: selectedAudioStreamId ?? defaultAudioId,
            subtitleStream: selectedSubtitleId,
            isWithinLimit: isWithinLimit,
            capabilities: capabilities
        ) else {
            throw StreamResolverError.noConnectionURL
        }

        let decision = await fetchDecision(startURL: url, token: token)
        if let decision, decision.isRefusal {
            MidgarLog.error("Server refused the stream code=\(decision.generalCode ?? 0) text=\(decision.generalText ?? "")", category: .playback)
            throw StreamResolverError.refused(PlaybackDecisionCopy.refusalMessage(decision))
        }
        if delivery == .track, decision?.subtitleDecision == "burn" {
            delivery = .burned
        }
        logDecision(decision, ratingKey: ratingKey, source: source, capabilities: capabilities)

        return ResolvedStream(
            url: url,
            isDirectPlay: false,
            sessionId: sessionId,
            subtitles: subtitles,
            audioTracks: audioTracks,
            markers: markers,
            media: media,
            decision: decision,
            chapters: chapters,
            chosenSubtitleId: selectedSubtitleId,
            chosenAudioStreamId: selectedAudioStreamId,
            segments: segments,
            subtitleDelivery: delivery,
            mediaIndex: mediaIndex,
            opensWhereAsked: book.isPlex(ratingKey),
            pieceFault: book.pieceFault(of: media, in: ratingKey, isCopied: isWithinLimit && delivery != .burned)
        )
    }

    /// The streams a title starts with: those chosen by id, else the ones in the `languages` the viewer had before, else the subtitle the server
    /// selected for the viewer or the one their device always shows captions in.
    package static func startingStreams(
        _ chosen: StreamChoice, subtitles: [PlexStream], audioTracks: [PlexStream],
        languages: TrackLanguages?, honorsServerSelection: Bool, captionLanguage: String?
    ) -> StreamChoice {
        var (subtitle, audio) = (chosen.subtitleId, chosen.audioStreamId)
        if subtitle == nil, audio == nil {
            if let languages {
                (subtitle, audio) = languages.streamIds(subtitles: subtitles, audioTracks: audioTracks)
            } else if honorsServerSelection {
                subtitle = subtitles.first { $0.selected == true }?.id ?? captionLanguage.flatMap { captionSubtitle(in: $0, among: subtitles)?.id }
            }
        }
        return StreamChoice(subtitleId: subtitles.first { $0.id != nil && $0.id == subtitle }?.id, audioStreamId: audio)
    }

    /// Whether the system's player shows and sounds `media` as it lies on the server.
    static func systemPlays(_ media: PlexMedia, capabilities: PlaybackCapabilities) -> Bool {
        !DynamicRange(file: media.Part?.first?.Stream).isDualLayerDolbyVision
            && !isBeyondTheChip(media)
            && isDirectPlayable(container: media.containerName, videoCodec: media.videoCodec, audioCodec: media.audioCodec, capabilities: capabilities)
    }

    /// Whether `media` is H.264 in more than eight bits or with more colour than usual, as many an anime is, which plays as a black picture.
    private static func isBeyondTheChip(_ media: PlexMedia) -> Bool {
        guard media.videoCodec?.lowercased() == "h264", let profile = media.videoProfile else { return false }
        return profile.contains("10") || profile.contains("4:")
    }

    /// The full (not forced) text subtitle in `language`, a BCP 47 tag such as "en-US", for a viewer who keeps captions on.
    package static func captionSubtitle(in language: String, among subtitles: [PlexStream]) -> PlexStream? {
        let wanted = alpha3(language)
        return subtitles.first { stream in
            guard !stream.isBitmap, stream.forced != true, let tag = stream.bcp47Language else { return false }
            return alpha3(tag) == wanted
        }
    }

    /// The ISO 639 alpha-3 code of a language however it is written ("en", "en-US", "eng"). Norwegian Bokmål, Nynorsk
    /// and the macrolanguage all read as "nor", and Icelandic's bibliographic "ice" as "isl", so a viewer in nb-NO
    /// finds the tracks Plex tags "nor".
    package static func alpha3(_ language: String) -> String {
        let code = Locale.Language(identifier: language).languageCode
        let found = code?.identifier(.alpha3) ?? code?.identifier ?? language.lowercased()
        switch found {
        case "nob", "nno", "nb", "nn", "no": return "nor"
        case "ice": return "isl"
        default: return found
        }
    }

    /// Whether `subtitle` is a track of the file the player can show when the file plays directly; any other subtitle needs the
    /// transcoder, which hands it over as a WebVTT rendition.
    package static func isFileTrack(_ subtitle: PlexStream) -> Bool {
        subtitle.key == nil && fileTrackSubtitleCodecs.contains(subtitle.codec?.lowercased() ?? "")
    }

    /// What the server makes of the stream next to what the device asked for, the first thing to read when a picture arrives
    /// converted or in SDR.
    private static func logDecision(_ decision: PlaybackDecision?, ratingKey: String, source: DynamicRange, capabilities: PlaybackCapabilities) {
        MidgarLog.notice(
            "Transcode ratingKey=\(ratingKey) video=\(decision?.videoDecision ?? "unknown") transfer=\(decision?.videoTransfer ?? "none") "
                + "audio=\(decision?.audioDecision ?? "unknown") hevc=\(capabilities.decodesHEVC) av1=\(capabilities.decodesAV1) hdr=\(capabilities.showsHDR) "
                + "source=\(source.name)",
            category: .playback
        )
    }

    /// Asks the server what it would do with the stream about to start, with the very query the stream uses. A server that
    /// does not answer is not a refusal: the stream starts as it always did.
    /// What the server decided for the transcode `startURL` asks for: asked before the stream is opened, as the player does,
    /// so the server sets the session up for this device and says why when it refuses.
    /// `device` is who asks, when that is not this device itself.
    package static func fetchDecision(startURL: URL, token: String, device: String? = nil) async -> PlaybackDecision? {
        guard let url = decisionURL(for: startURL) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 8
        for (key, value) in ServerAddressBook.headers(for: url, token: token) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let device { request.setValue(device, forHTTPHeaderField: "X-Plex-Client-Identifier") }
        guard let (data, response) = try? await HTTPSession.current.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return PlaybackDecision.parse(data)
    }

    static func decisionURL(for startURL: URL) -> URL? {
        guard var components = URLComponents(url: startURL, resolvingAgainstBaseURL: false),
              components.path.hasSuffix("/start.m3u8") else { return nil }
        components.path = components.path.replacingOccurrences(of: "/start.m3u8", with: "/decision")
        return components.url
    }

    /// Rebuilds the universal-transcoder URL at a new absolute offset, reusing the session (the server re-keys the encode).
    package static func transcodeRestartURL(
        api: APIClient,
        ratingKey: String,
        offsetSecs: Double,
        sessionId: String,
        stream: ResolvedStream
    ) async -> URL? {
        transcodeURL(
            from: await api.addresses,
            ratingKey: ratingKey,
            mediaIndex: stream.mediaIndex,
            file: stream.media?.Part?.first?.key,
            session: sessionId,
            startSecs: offsetSecs,
            subtitlesMode: stream.subtitleDelivery.transcodeParameter,
            audioStream: stream.chosenAudioStreamId,
            subtitleStream: stream.chosenSubtitleId
        )
    }

    /// Whether the system player plays the file as it is: MP4 or QuickTime with H.264 or HEVC, or AV1 where the chip decodes it.
    static func isDirectPlayable(
        container: String?,
        videoCodec: String?,
        audioCodec: String?,
        capabilities: PlaybackCapabilities = .current
    ) -> Bool {
        guard let container, directPlayContainers.contains(container) else { return false }
        guard let videoCodec = videoCodec?.lowercased(),
              directPlayVideoCodecs.contains(videoCodec) || (videoCodec == "av1" && capabilities.decodesAV1) else { return false }
        guard let audioCodec = audioCodec?.lowercased(), directPlayAudioCodecs.contains(audioCodec) else { return false }
        return true
    }

    /// Tells the server which audio and subtitle stream of the part to play. The transcoder only ever takes them from the part,
    /// and keeps a subtitle selected there until it is told otherwise, so no subtitle is sent as stream 0. The metadata cached for
    /// the item is dropped afterwards, so the next read shows the server's new selection. A refused or failed update is logged;
    /// the stream still starts.
    package static func applyStreamSelection(
        api: APIClient,
        ratingKey: String,
        partId: Int,
        audioStreamId: Int?,
        subtitleStreamId: Int?
    ) async {
        do {
            try await api.requestOnce(.selectStreams(partID: partId, audio: audioStreamId, subtitle: subtitleStreamId ?? 0))
        } catch {
            MidgarLog.error("Stream selection failed for part \(partId): \(error.localizedDescription)", category: .playback)
        }
        await api.invalidate(ratingKey: ratingKey)
    }

    /// The title converted or repacked for this device, at the quality the viewer chose for the way to this server.
    static func transcodeURL(
        from book: ServerAddressBook,
        ratingKey: String,
        mediaIndex: Int = 0,
        file: String? = nil,
        session: String,
        startSecs: Double?,
        subtitlesMode: String,
        audioStream: Int? = nil,
        subtitleStream: Int? = nil,
        isWithinLimit: Bool = false,
        capabilities: PlaybackCapabilities = .current
    ) -> URL? {
        var order = StreamOrder(title: ratingKey, session: session)
        order.mediaIndex = mediaIndex
        order.file = file
        order.start = startSecs
        order.subtitles = subtitlesMode
        order.audioStream = audioStream
        order.subtitleStream = subtitleStream
        order.subtitleSize = Preferences.subtitleSize.rawValue
        order.profile = StreamProfile.extra(for: capabilities)
        order.reader = capabilities.playsEveryFile ? .everyKind : .player
        order.maxBitrate = isWithinLimit && !book.isPlex(ratingKey) ? nil : QualityPolicy.current(for: book.baseURL).ceiling
        return book.stream(order)
    }
}
