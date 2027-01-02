import Foundation
#if canImport(os)
import os
#endif

/// Original Files: this device opens a file the system player cannot play by itself, an MKV, a DTS or TrueHD track, a Blu-ray
/// subtitle, and repackages it here as it plays, with the picture untouched. The server then only hands out the file, so a small
/// server plays what it could never convert, and nothing is lost on the way.
///
/// The engine that does it is part of Crucible Pro and comes with the apps from the App Store (`install`). Without it a title plays
/// as it always did, through the server's converter; where that cannot do it well, the engine opens the file for everybody.
package enum OriginalFiles {
    private struct State {
        var isInstalled = false
        var isUnlocked = false
        var refused: Set<String> = []
    }

    private static let state = OSAllocatedUnfairLock(initialState: State())

    /// The app carries an engine that opens files, for whoever has Crucible Pro in `access`. Called once, before the first screen. A
    /// store that has not answered yet holds nothing back.
    @MainActor
    package static func install(for access: ProAccess = .shared) {
        let follow: @MainActor () -> Void = { [weak access] in
            let isUnlocked = access?.isKnownFree == false
            state.withLock { $0.isUnlocked = isUnlocked }
        }
        state.withLock { $0.isInstalled = true }
        follow()
        access.observe { _ in follow() }
    }

    /// Whether the app could open files here at all.
    package static var isInstalled: Bool { state.withLock { $0.isInstalled } }

    /// Whether Crucible Pro and the setting change anything here: the engine is there, and some server is none of those whose films it
    /// opens for everybody.
    package static var isOffered: Bool {
        isInstalled && ([ServerKind.ofFirst] + ServerRoster().members.filter { !$0.isGuest }.map(\.kind)).contains { $0 != .emby }
    }

    /// Whether files are opened here now: the engine is there, the viewer has Pro and did not switch it off.
    package static var isOn: Bool {
        state.withLock { $0.isInstalled && $0.isUnlocked } && Preferences.opensOriginalFiles
    }

    /// Whether Crucible Pro would have opened the file `stream` is converted from: the engine is there, the viewer has no Pro, and the
    /// file is one it takes at the `quality` chosen.
    package static func wouldOpen(_ stream: ResolvedStream, at quality: Preferences.Quality, capabilities: PlaybackCapabilities = .current) -> Bool {
        guard !stream.isDirectPlay, state.withLock({ $0.isInstalled && !$0.isUnlocked }), let media = stream.media, media.isWithin(quality.ceiling) else { return false }
        var withPro = capabilities
        withPro.opensOriginalFiles = true
        withPro.carriesEngine = true
        return takes(media, capabilities: withPro)
    }

    /// Remembers that the engine could not open `file`, so the title goes to the server's converter until the app starts again.
    package static func refuse(_ file: String) {
        _ = state.withLock { $0.refused.insert(file) }
    }

    package static func hasRefused(_ file: String) -> Bool {
        state.withLock { $0.refused.contains(file) }
    }

    #if DEBUG
    /// Puts everything back to how an app without the engine starts.
    package static func reset() {
        state.withLock { $0 = State() }
    }
    #endif

    private static let containers: Set<String> = ["mkv", "matroska", "webm", "mp4", "mov", "m4v", "mpegts", "ts", "m2ts", "avi"]

    /// Whether `media`, from a server of this `kind`, is a file this device opens itself: one file, in a container the engine reads, with a
    /// picture the chip decodes. The sound and the subtitles never decide it, since the engine takes all of them.
    ///
    /// What an Emby server has is opened here for everybody. It hands Apple's player a picture as it is only in pieces the player loses its
    /// place in (`StreamOrder.Reader`), and encoding every film anew is more than a small server can do.
    package static func takes(_ media: PlexMedia, from kind: ServerKind? = nil, capabilities: PlaybackCapabilities) -> Bool {
        (capabilities.opensOriginalFiles || kind == .emby) && reads(media, capabilities: capabilities)
    }

    /// Whether the engine, where the app carries it, opens `media`, whoever it is for.
    static func reads(_ media: PlexMedia, capabilities: PlaybackCapabilities) -> Bool {
        guard capabilities.carriesEngine, let parts = media.Part, parts.count == 1, let part = parts.first, !hasRefused(part.key),
              let container = media.containerName, containers.contains(container) else { return false }
        return decodes(media, picture: part.Stream?.first { $0.streamType == 1 }, capabilities: capabilities)
    }

    /// The chip decodes H.264 in 8 bits and progressive, HEVC and AV1 in up to 10 bits, all with the colour stored at a quarter of the
    /// picture's size. Only an Apple TV HD decodes no HEVC, and it takes H.264 no larger than 1080p.
    private static func decodes(_ media: PlexMedia, picture: PlexStream?, capabilities: PlaybackCapabilities) -> Bool {
        let profile = media.videoProfile?.lowercased() ?? ""
        guard !profile.contains("4:"), !profile.contains("rext"), picture?.isInterlaced != true else { return false }
        let depth = picture?.bitDepth ?? (profile.contains("10") ? 10 : 8)
        switch media.videoCodec?.lowercased() {
        case "h264": return depth == 8 && (capabilities.decodesHEVC || (media.height ?? 0) <= 1088)
        case "hevc": return depth <= 10 && capabilities.decodesHEVC
        case "av1": return depth <= 10 && capabilities.decodesAV1 && !["high", "professional"].contains(profile)
        default: return false
        }
    }
}

/// A sound track or a subtitle of a file, as the engine finds it: by its number in the file, by its place among the tracks of its kind
/// where the server gives no number, or by the address of a subtitle's own file.
package struct OriginalTrack: Sendable, Equatable {
    /// The server's id of the stream.
    package let id: Int
    package let index: Int?
    package let place: Int
    package let file: URL?
    package let format: String?
    package let language: String?
    package let name: String?
    package let isForced: Bool
    /// Whether the subtitle is made of pictures, which the app draws over the film itself.
    package let isPicture: Bool
}

/// A sound track or a subtitle as the engine lists it once the file is open.
package struct FileTrack: Sendable, Equatable {
    package let id: Int
    package let language: String?

    package init(id: Int, language: String?) {
        self.id = id
        self.language = language
    }
}

extension OriginalTrack {
    /// Which of `tracks`, the file's own of this kind in the file's order, this is. The number the server gives and the place among its
    /// kind name the same track on a tidy server; where they do not, the one in the right language wins, and the number before the place.
    package func find(in tracks: [FileTrack]) -> Int? {
        guard file == nil else { return nil }
        let numbered = tracks.first { $0.id == index }
        let placed = tracks.indices.contains(place) ? tracks[place] : nil
        guard let numbered, let placed, numbered != placed else { return (numbered ?? placed)?.id }
        return speaks(placed) && !speaks(numbered) ? placed.id : numbered.id
    }

    private func speaks(_ track: FileTrack) -> Bool {
        guard let language, let other = track.language else { return language == nil && track.language == nil }
        return StreamResolver.alpha3(language) == StreamResolver.alpha3(other)
    }
}

/// What the engine is asked to open: the file, where to start and the tracks to start with.
package struct OriginalFileRequest: Sendable, Equatable {
    package let url: URL
    package let start: Double
    package let audioTracks: [OriginalTrack]
    package let subtitles: [OriginalTrack]
    package let audio: Int?
    package let subtitle: Int?

    package var chosenSound: OriginalTrack? { audioTracks.first { $0.id == audio } }

    package var chosenSubtitle: OriginalTrack? { subtitles.first { $0.id == subtitle } }

    /// `book` knows where the files of the subtitles beside the film are, unless they came with the `download`. A track the server names by no
    /// id cannot be chosen, and is left out after its place was counted.
    package init(stream: ResolvedStream, start: Double, in book: ServerAddressBook, download: OfflinePlaybackSource? = nil) {
        let file = { (subtitle: PlexStream) in download?.url(of: subtitle) ?? subtitle.key.flatMap { book.file($0) } }
        url = stream.url
        self.start = max(0, start)
        audioTracks = Self.tracks(stream.audioTracks, file: file)
        subtitles = Self.tracks(stream.subtitles, file: file)
        audio = PlaybackTrackMenu.playingAudioId(stream.audioTracks, selectedId: stream.chosenAudioStreamId)
        subtitle = stream.chosenSubtitleId
    }

    private static func tracks(_ streams: [PlexStream], file: (PlexStream) -> URL?) -> [OriginalTrack] {
        let inFile = streams.filter { $0.key == nil }.enumerated().sorted { left, right in
            (left.element.index ?? left.offset, left.offset) < (right.element.index ?? right.offset, right.offset)
        }.map(\.element)
        return streams.compactMap { stream in
            guard let id = stream.id else { return nil }
            return OriginalTrack(
                id: id,
                index: stream.key == nil ? stream.index : nil,
                place: inFile.firstIndex { $0.id == id } ?? 0,
                file: file(stream),
                format: stream.key == nil ? nil : stream.format ?? stream.codec,
                language: stream.bcp47Language,
                name: stream.title ?? stream.displayTitle,
                isForced: stream.forced == true,
                isPicture: stream.isBitmap
            )
        }
    }
}

extension Preferences {
    private static let originalFilesKey = "opensOriginalFiles"

    /// Opens files the system player cannot play on this device instead of having the server convert them (`OriginalFiles`). On by
    /// default.
    package static var opensOriginalFiles: Bool {
        get { UserDefaults.standard.object(forKey: originalFilesKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: originalFilesKey) }
    }
}
