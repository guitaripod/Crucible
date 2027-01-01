import Foundation
import MidgarCore

/// How a channel plays: the address the player opens, the headers it sends and what format waits there.
package struct LivePlaybackPlan: Sendable, Equatable {
    package enum Format: Sendable, Equatable {
        /// An HLS playlist, which AVPlayer and mpv both open as is.
        case hls
        /// A bare MPEG transport stream: mpv opens it, AVPlayer needs it cut into HLS first (`TransportStreamSegmenter`).
        case transportStream
        /// A title of the library, played the way any title is (`LivePlaybackPlan.title`).
        case title
    }

    /// The title a library channel shows, resolved for playing.
    package struct Title: Sendable {
        package let join: LiveJoin
        package let stream: ResolvedStream
    }

    package let url: URL
    package let headers: [String: String]
    package let format: Format
    /// The server's conversion session behind a tuner's channel, stopped when the viewer leaves it.
    package let transcodeSession: String?
    package let title: Title?

    package init(url: URL, headers: [String: String], format: Format, transcodeSession: String? = nil, title: Title? = nil) {
        self.title = title
        self.url = url
        self.headers = headers
        self.format = format
        self.transcodeSession = transcodeSession
    }
}

extension LivePlaybackPlan {
    package static func == (lhs: LivePlaybackPlan, rhs: LivePlaybackPlan) -> Bool {
        lhs.url == rhs.url && lhs.headers == rhs.headers && lhs.format == rhs.format && lhs.transcodeSession == rhs.transcodeSession
            && lhs.title?.join == rhs.title?.join
    }
}

/// What a library channel has on, and where in it a viewer who turns the channel on now comes in.
package struct LiveJoin: Sendable, Equatable {
    package let program: LiveProgram
    package let title: LiveLibraryTitle
    /// Where the channel has got to in the title, in seconds.
    package let at: Double

    package init(program: LiveProgram, title: LiveLibraryTitle, at: Double) {
        self.program = program
        self.title = title
        self.at = at
    }

    /// The title as a player asks for it: from the joined place on, in the languages the viewer last had for the show, and
    /// without a trace on the server.
    package var request: PlaybackRequest {
        PlaybackRequest(
            ratingKey: title.ratingKey,
            mediaType: PlaybackRequest.channelMediaType,
            showRatingKey: title.showRatingKey,
            seasonRatingKey: nil,
            resumePosition: at,
            metadata: PlaybackMetadata(title: program.episodeTitle.flatMap { title.showRatingKey == nil ? nil : $0 } ?? program.title,
                                       showName: title.showRatingKey == nil ? nil : program.title, seasonNumber: program.season,
                                       episodeNumber: program.episode, posterPath: nil, duration: title.length),
            trackLanguages: languages
        )
    }

    var languages: TrackLanguages? {
        ShowTrackMemory.languages(forShow: title.showRatingKey, server: ServerBootstrap.savedMachineIdentifier)
    }
}

package enum LivePlayback {
    package enum Failure: Error, LocalizedError, Equatable {
        case noServer
        case tunerRefused
        case tunerBusy
        case nothingOn

        package var errorDescription: String? {
            switch self {
            case .noServer: return String(localized: "This channel plays through your Plex server, which isn’t connected.", comment: "Error when a tuner channel is chosen without a server")
            case .tunerRefused: return String(localized: "Your Plex server couldn’t tune this channel.", comment: "Error when the Plex server failed to tune a live TV channel")
            case .nothingOn: return String(localized: "There is nothing left in your library for this channel.", comment: "Error when a channel made from the viewer's library has no playable titles any more")
            case .tunerBusy: return String(localized: "Every tuner is busy recording or playing. Stop something else and try again.", comment: "Error when no tuner is free")
            }
        }
    }

    /// A title joined this close to its start is shown from its start, and one this close to its end gives way to the next.
    private static let joinSlack: Double = 90
    private static let endSlack: Double = 15

    /// The plan for `channel`. A tuner's channel is tuned on the server first, which can take a few seconds. A library channel
    /// joins what is on, or goes on with what comes after the title it is `following`. `captionLanguage` is the
    /// language of the device's always-on captions, for a title's subtitles.
    package static func plan(for channel: LiveChannel, token: String, api: APIClient?, following ended: LiveProgram? = nil,
                             captionLanguage: String? = nil) async throws -> LivePlaybackPlan {
        switch channel.stream {
        case .address(let url, let userAgent, let referrer):
            return LivePlaybackPlan(url: url, headers: LiveStreamRequest.headers(userAgent: userAgent, referrer: referrer), format: format(of: url))
        case .plexFree(let partKey):
            guard let url = PlexFreeChannelSource.streamURL(partKey: partKey, token: token) else { throw APIError.invalidURL }
            return LivePlaybackPlan(url: url, headers: PlexHeaders.allHeaders(token: HomeProfiles.activePlexTVToken ?? token), format: .hls)
        case .plexDVR(let dvrKey, let identifier):
            guard let api else { throw Failure.noServer }
            return try await tune(dvrKey: dvrKey, channel: identifier, api: api)
        case .library:
            guard let api else { throw Failure.noServer }
            return try await titlePlan(for: channel, following: ended, captionLanguage: captionLanguage, api: api)
        }
    }

    /// What `channel` has on now, or, `following` a title that just ended, what comes after it.
    package static func join(_ channel: LiveChannel, following ended: LiveProgram? = nil, api: APIClient?) async throws -> LiveJoin {
        guard let api, let own = channel.libraryChannel else { throw Failure.noServer }
        let now = Date()
        func program(at date: Date) async throws -> LiveProgram? {
            try await LibraryChannelShelf.shared.program(on: own, channelID: channel.id, at: date, api: api)
        }
        var on = try await program(at: joinDate(at: now, following: ended))
        if let current = on, let title = current.libraryTitle, now.timeIntervalSince(current.start) > title.length - endSlack {
            on = try await program(at: current.end.addingTimeInterval(0.5)) ?? current
        }
        guard let on, let title = on.libraryTitle else { throw Failure.nothingOn }
        let join = LiveJoin(program: on, title: title, at: joinPlace(in: on, at: now))
        MidgarLog.notice("Channel \(channel.id) joins \(title.ratingKey) at \(Int(join.at)) s", category: .liveTV)
        return join
    }

    /// The title `channel` has on, resolved like any other title: the file itself where the device plays it, else the server's
    /// conversion from the joined place on. It is not reported to the server as being watched, so a channel never moves a
    /// place in a series or marks anything as seen.
    private static func titlePlan(for channel: LiveChannel, following ended: LiveProgram?, captionLanguage: String?, api: APIClient) async throws -> LivePlaybackPlan {
        let join = try await join(channel, following: ended, api: api)
        let languages = join.languages
        let stream = try await StreamResolver.resolve(api: api, ratingKey: join.title.ratingKey, startSecs: join.at > 0 ? join.at : nil, selectedSubtitleId: nil,
                                                      selectedAudioStreamId: nil, languages: languages, honorsServerSelection: languages == nil,
                                                      captionLanguage: captionLanguage)
        return LivePlaybackPlan(url: stream.url, headers: PlexHeaders.allHeaders(token: api.token), format: .title,
                                transcodeSession: stream.isDirectPlay ? nil : stream.sessionId, title: LivePlaybackPlan.Title(join: join, stream: stream))
    }

    /// How many titles in a row may fail to play before a library channel says so instead of going on to the next.
    package static let failuresBeforeGivingUp = 3

    /// The moment to look a channel up at: now, or just past the title that ended when the next one is still to begin or has
    /// only begun, so one title follows another without a gap and without losing its opening. A title that ended long before
    /// its time, as one whose file is gone does, gives way to the next all the same.
    static func joinDate(at now: Date, following ended: LiveProgram?) -> Date {
        guard let ended, now.timeIntervalSince(ended.end) <= joinSlack else { return now }
        return ended.end.addingTimeInterval(0.5)
    }

    /// Where a channel has got to in `program`, from its start when that has only just gone by.
    static func joinPlace(in program: LiveProgram, at now: Date) -> Double {
        let gone = now.timeIntervalSince(program.start)
        return gone <= joinSlack ? 0 : gone
    }

    /// Reads what the title after `program` needs before it is asked for, so the change from one to the next takes no longer
    /// than opening it. Nothing is started on the server.
    package static func prepareNext(after program: LiveProgram, on channel: LiveChannel, api: APIClient?) async {
        guard let api, let own = channel.libraryChannel,
              let next = try? await LibraryChannelShelf.shared.program(on: own, channelID: channel.id, at: program.end.addingTimeInterval(0.5), api: api),
              let key = next.libraryTitle?.ratingKey else { return }
        _ = try? await api.requestContainer(.metadata(ratingKey: key))
    }

    /// Keeps the server's conversion behind a channel alive while it plays or stands paused.
    package static func keepAlive(_ plan: LivePlaybackPlan, api: APIClient?) async {
        guard plan.format == .title, let session = plan.transcodeSession, let api else { return }
        while !Task.isCancelled {
            try? await Task.sleep(for: PlaybackTiming.transcodePingInterval)
            guard !Task.isCancelled else { return }
            try? await api.requestVoid(.pingTranscode(session: session))
        }
    }

    /// Whether an address names an HLS playlist; anything else from a playlist is taken for a transport stream, which is
    /// what IPTV services send when the address has no extension.
    package static func format(of url: URL) -> LivePlaybackPlan.Format {
        let path = url.path.lowercased()
        if path.hasSuffix(".m3u8") || path.hasSuffix(".m3u") { return .hls }
        let query = url.query?.lowercased() ?? ""
        if query.contains("m3u8") || query.contains("output=hls") || query.contains("type=hls") { return .hls }
        return .transportStream
    }

    private static func tune(dvrKey: String, channel: String, api: APIClient) async throws -> LivePlaybackPlan {
        let body: PlexLiveContainer<TuneBody>
        do {
            body = try await api.request(.tuneChannel(dvrKey: dvrKey, channel: channel))
        } catch APIError.serverUnavailable {
            throw Failure.tunerBusy
        } catch APIError.httpError(let status, _) where status == 409 {
            throw Failure.tunerBusy
        }
        guard let metadata = body.MediaContainer.Metadata?.first else { throw Failure.tunerRefused }
        let session = metadata.Media?.first?.uuid
        guard let key = metadata.key ?? session.map({ "/livetv/sessions/\($0)" }) else { throw Failure.tunerRefused }
        let transcodeSession = UUID().uuidString
        guard let url = transcodeURL(base: await api.baseURL, token: api.token, path: key, session: transcodeSession) else { throw APIError.invalidURL }
        MidgarLog.notice("Tuned channel \(channel) on DVR \(dvrKey)", category: .liveTV)
        return LivePlaybackPlan(url: url, headers: PlexHeaders.allHeaders(token: api.token), format: .hls, transcodeSession: transcodeSession)
    }

    /// The server's universal transcoder on a live session, copying the picture and sound when the player takes them.
    static func transcodeURL(base: URL, token: String, path: String, session: String) -> URL? {
        var components = URLComponents(url: base, resolvingAgainstBaseURL: false)
        components?.path = "/video/:/transcode/universal/start.m3u8"
        components?.queryItems = [
            URLQueryItem(name: "path", value: path),
            URLQueryItem(name: "mediaIndex", value: "0"),
            URLQueryItem(name: "partIndex", value: "0"),
            URLQueryItem(name: "protocol", value: "hls"),
            URLQueryItem(name: "directPlay", value: "0"),
            URLQueryItem(name: "directStream", value: "1"),
            URLQueryItem(name: "directStreamAudio", value: "1"),
            URLQueryItem(name: "fastSeek", value: "1"),
            URLQueryItem(name: "location", value: "lan"),
            URLQueryItem(name: "session", value: session),
            URLQueryItem(name: "X-Plex-Session-Identifier", value: session),
            URLQueryItem(name: "X-Plex-Token", value: token),
            URLQueryItem(name: "X-Plex-Client-Identifier", value: PlexHeaders.clientIdentifier),
            URLQueryItem(name: "X-Plex-Product", value: "Crucible"),
            URLQueryItem(name: "X-Plex-Platform", value: AppPlatform.plexName),
        ]
        return components?.url
    }

    /// Ends the server's conversion of a tuner's channel, which frees the tuner.
    package static func stop(_ plan: LivePlaybackPlan, api: APIClient?) async {
        guard let session = plan.transcodeSession, let api else { return }
        try? await api.requestVoid(.stopTranscode(session: session))
    }

    struct TuneBody: Decodable, Sendable {
        struct Item: Decodable, Sendable {
            struct MediaEntry: Decodable, Sendable {
                let uuid: String?
            }

            let key: String?
            let Media: [MediaEntry]?
        }

        let Metadata: [Item]?
    }
}
