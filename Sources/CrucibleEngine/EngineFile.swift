import AetherEngine
import AVFoundation
import Combine
import CrucibleCore
import CrucibleMedia
import MidgarCore
import UIKit

/// One file AetherEngine has open for a playback session.
@MainActor
final class EngineFile: OriginalFile {
    /// What one film may keep on the device while it plays, which goes when it ends, and what it leaves free for everything else.
    private static let keptBytes = 2 << 30
    private static let freeBytes = 1 << 29

    let player: AVPlayer
    var tell: (@MainActor (OriginalFileEvent) -> Void)? {
        didSet { failed.map { tell?(.failed($0)) } }
    }
    var screen = PictureScreen.app {
        didSet { if screen != oldValue { screenChanged() } }
    }

    private let engine: AetherEngine
    private var request: OriginalFileRequest
    private var failed: OriginalFileFailure?
    private var watching = Set<AnyCancellable>()
    private weak var item: AVPlayerItem?
    private var cues: [SubtitleCue] = []
    private var subtitle: Int?
    /// The item whose subtitle menu has shown the subtitle ticked. Until it has, nothing ticked says only that the item is new.
    private weak var ticked: AVPlayerItem?
    private var tickedTrack: Int?

    /// Opens the file and returns once it stands, paused, where playback is to start.
    static func open(_ request: OriginalFileRequest) async throws -> EngineFile {
        let engine = AetherEngine()
        engine.automaticallyRestoresForegroundVideo = true
        do {
            try await load(request, in: engine)
            guard engine.videoRoute == .loopback, let player = engine.currentAVPlayer else {
                throw OriginalFileFailure(message: "the engine would play it by itself (\(engine.videoRoute))", isTheFile: true)
            }
            return EngineFile(engine, player: player, request: request)
        } catch {
            let failure = Self.failure(of: engine, after: error)
            engine.stop()
            guard !(error is CancellationError), !Task.isCancelled else { throw CancellationError() }
            EngineDiary.shared.tell(because: "a file it did not open")
            throw failure
        }
    }

    private init(_ engine: AetherEngine, player: AVPlayer, request: OriginalFileRequest) {
        self.engine = engine
        self.player = player
        self.request = request
        #if os(iOS)
        player.audiovisualBackgroundPlaybackPolicy = .automatic
        #endif
        takeTracks()
        follow()
    }

    private static func load(_ request: OriginalFileRequest, in engine: AetherEngine) async throws {
        EngineDiary.shared.hideKeys(of: request.url)
        request.subtitles.compactMap(\.file).forEach(EngineDiary.shared.hideKeys)
        var options = LoadOptions()
        options.autoplay = false
        options.matchContentEnabled = matchesContent
        options.escalatesToSoftwarePath = false
        options.generatesBackgroundScrubPreviews = false
        options.skipsContainerAttachments = true
        options.sessionCacheByteBudget = keptBytes
        options.sessionCacheFreeReserveBytes = freeBytes
        options.prepareNativeSubtitles = true
        options.nativeSubtitlePreferredLanguages = [request.chosenSubtitle?.language].compactMap { $0 }
        options.externalSubtitles = request.subtitles.compactMap { track in
            track.file.map {
                ExternalSubtitleTrack(url: $0, name: track.name, language: track.language, isForced: track.isForced, formatHint: track.format)
            }
        }
        _ = try await engine.load(url: request.url, startPosition: request.start > 0 ? request.start : nil, options: options,
                                  audioSourceStreamIndex: request.chosenSound?.index.map(Int32.init))
    }

    /// Whether the television may change its picture mode to the film's, which the viewer decides in the system's settings.
    private static var matchesContent: Bool {
        #if os(tvOS)
        let window = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.flatMap(\.windows).first
        return window?.avDisplayManager.isDisplayCriteriaMatchingEnabled ?? true
        #else
        return true
        #endif
    }

    /// Starts the engine on the tracks asked for. The sound went along when the file was opened, and is only changed here when the number
    /// the server gave it named another track.
    private func takeTracks() {
        if let sound = request.chosenSound, let track = sound.find(in: sounds), track != engine.activeAudioTrackIndex {
            engine.selectAudioTrack(index: track)
        }
        _ = choose(subtitle: request.subtitle)
    }

    private var menu: OriginalSubtitleMenu {
        let pictures: Set = ["pgssub", "hdmv_pgs_subtitle", "dvbsub", "dvb_subtitle", "dvdsub", "dvd_subtitle", "xsub"]
        let captions: Set = ["eia_608", "eia_708", "cc_dec"]
        let lines = { (isMeant: (String) -> Bool) in
            self.engine.subtitleTracks.filter { isMeant($0.codec) }.map { OriginalSubtitleMenu.Line(id: $0.id, language: $0.language, name: $0.name) }
        }
        return OriginalSubtitleMenu(
            lines: engine.nativeSubtitleTracks.map { OriginalSubtitleMenu.Line(language: $0.language, name: $0.displayName) },
            text: lines { !pictures.contains($0) && !captions.contains($0) },
            pictures: lines(pictures.contains)
        )
    }

    private var sounds: [FileTrack] { engine.audioTracks.map { FileTrack(id: $0.id, language: $0.language) } }

    private func follow() {
        item = player.currentItem
        engine.$currentAVPlayerItem.sink { [weak self] item in self?.took(item) }.store(in: &watching)
        engine.$currentAVPlayer.dropFirst().sink { [weak self] player in self?.tookPlayer(player) }.store(in: &watching)
        engine.$subtitleCues.sink { [weak self] cues in
            self?.cues = cues
            self?.tell?(.subtitlesChanged)
        }.store(in: &watching)
        engine.$state.removeDuplicates().sink { [weak self] state in self?.stateChanged(to: state) }.store(in: &watching)
        engine.systemCaptionRequest.sink { [weak self] asked in
            self?.systemAsked(for: asked.trackID)
        }.store(in: &watching)
        NotificationCenter.default.publisher(for: AVPlayerItem.mediaSelectionDidChangeNotification).sink { [weak self] note in
            MainActor.assumeIsolated { self?.selectionChanged(on: note.object as? AVPlayerItem) }
        }.store(in: &watching)
    }

    private func took(_ new: AVPlayerItem?) {
        guard let new, new !== item else { return }
        item = new
        mark(subtitle)
        tell?(.itemChanged)
    }

    /// The engine changed over to playing by itself, which leaves its player empty.
    private func tookPlayer(_ new: AVPlayer?) {
        guard new !== player, new != nil || engine.videoRoute == .software else { return }
        fail(OriginalFileFailure(message: "the engine left its player", isTheFile: true))
    }

    private func stateChanged(to state: PlaybackState) {
        switch state {
        case .ended: tell?(.ended)
        case .error: fail(Self.failure(of: engine, after: nil))
        default: break
        }
    }

    private func fail(_ failure: OriginalFileFailure) {
        guard failed == nil else { return }
        failed = failure
        EngineDiary.shared.tell(because: "a failure")
        tell?(.failed(failure))
    }

    /// Failures that say nothing about the file: the server, the network, the other screen or the space on the device.
    private static let outside: Set<PlaybackErrorKind> = [
        .sourceRefused, .sourceCertificateRejected, .vodSourceFailed, .sourceRateLimited, .storageExhausted, .airPlayReceiverRefused,
    ]

    private static func failure(of engine: AetherEngine, after error: (any Error)?) -> OriginalFileFailure {
        if let failure = error as? OriginalFileFailure { return failure }
        let cause = error.map { $0 as NSError }
        guard let info = engine.errorInfo else {
            return OriginalFileFailure(message: cause?.localizedDescription ?? "unknown", isTheFile: cause?.domain != NSURLErrorDomain)
        }
        let isOutside = outside.contains(info.kind) || info.underlyingDomain == NSURLErrorDomain
        return OriginalFileFailure(message: "\(info.kind.rawValue) \(info.underlyingDomain ?? "")#\(info.underlyingCode ?? 0): \(info.message)", isTheFile: !isOutside)
    }

    func play() { engine.play() }

    func seek(to position: Double) async { await engine.seek(to: position) }

    func choose(sound id: Int) -> Bool {
        guard let track = request.audioTracks.first(where: { $0.id == id })?.find(in: sounds) else { return false }
        engine.selectAudioTrack(index: track)
        return true
    }

    func choose(subtitle id: Int?) -> Bool {
        guard let id else {
            subtitle = nil
            engine.clearSubtitle()
            mark(nil)
            return true
        }
        guard let track = track(ofSubtitle: id) else { return false }
        guard subtitle != track else { return true }
        subtitle = track
        engine.selectSubtitleTrack(index: track)
        mark(track)
        return true
    }

    /// Ticks the subtitle in the system player's own menu, which draws nothing: the app draws it. An Apple TV hides that menu.
    private func mark(_ track: Int?) {
        #if os(iOS)
        engine.setNativeSubtitleSelected(track: track.flatMap(menu.place(of:)), markerOnly: true)
        #endif
    }

    /// The engine's number for a subtitle the server knows as `id`. A file beside the film is counted among those handed over with it.
    private func track(ofSubtitle id: Int) -> Int? {
        guard let wanted = request.subtitles.first(where: { $0.id == id }) else { return nil }
        guard wanted.file != nil else {
            return wanted.find(in: engine.subtitleTracks.filter { !$0.isExternal }.map { FileTrack(id: $0.id, language: $0.language) })
        }
        return request.subtitles.filter { $0.file != nil }.firstIndex(of: wanted).map { AetherEngine.externalSubtitleTrackIDBase + $0 }
    }

    private func id(ofTrack track: Int) -> Int? { request.subtitles.first { self.track(ofSubtitle: $0.id) == track }?.id }

    private func systemAsked(for track: Int?) {
        guard let track, let id = id(ofTrack: track) else { return }
        tell?(.subtitleAsked(id))
    }

    /// The viewer picked a subtitle, or none, in the system player's own menu.
    private func selectionChanged(on item: AVPlayerItem?) {
        #if os(iOS)
        guard let item, item === player.currentItem, screen == .app else { return }
        Task { [weak self] in
            guard let group = try? await item.asset.loadMediaSelectionGroup(for: .legible), let self, item === player.currentItem else { return }
            guard let picked = item.currentMediaSelection.selectedMediaOption(in: group) else {
                guard subtitle != nil, ticked === item, engine.nativeSubtitleSelectionState.emptySelectionMeansOff else { return }
                (ticked, tickedTrack) = (nil, nil)
                tell?(.subtitleAsked(nil))
                return
            }
            let track = group.options.firstIndex(of: picked).flatMap(menu.track(at:))
            let isNew = ticked !== item || tickedTrack != track
            (ticked, tickedTrack) = (item, track)
            guard isNew, let track, track != subtitle else { return }
            systemAsked(for: track)
        }
        #endif
    }

    private func screenChanged() {
        engine.pictureInPictureActive = screen == .window
        engine.setNativeSubtitleRendering(screen != .app)
    }

    func subtitles(at position: Double) -> DrawnSubtitles {
        let map = engine.presentationAxisMap
        let place = map.sourceSeconds(forItemSeconds: position) ?? position
        let shown = cues.filter { $0.startTime <= place && place < $0.endTime }
        let changes = shown.map(\.endTime) + [cues.first { $0.startTime > place }?.startTime].compactMap { $0 }
        let next = position + (changes.min().map { max(0.02, $0 - place) } ?? .infinity)
        return DrawnSubtitles(shown: shown.map(drawn), span: position..<next)
    }

    private func drawn(_ cue: SubtitleCue) -> DrawnSubtitle {
        switch cue.body {
        case .text(let text):
            return DrawnSubtitle(id: cue.id, body: .text([.init(text: text)], corner: cue.corner, anchor: cue.placement?.position))
        case .richText(let runs):
            return DrawnSubtitle(id: cue.id, body: .text(runs.map(DrawnSubtitle.Run.init), corner: cue.corner, anchor: cue.placement?.position))
        case .image(let image):
            let film = CGSize(width: Double(engine.sourceVideoWidth), height: Double(engine.sourceVideoHeight))
            return DrawnSubtitle(id: cue.id, body: .picture(image.cgImage, place: DiscCanvas.place(image.position, on: image.canvasSize, over: film)))
        }
    }

    func reopen(_ request: OriginalFileRequest) async throws {
        self.request = request
        failed = nil
        subtitle = nil
        engine.prepareForItemReplacement()
        do {
            try await Self.load(request, in: engine)
        } catch {
            guard !(error is CancellationError) else { throw error }
            throw Self.failure(of: engine, after: error)
        }
        guard engine.videoRoute == .loopback, engine.currentAVPlayer === player else {
            throw OriginalFileFailure(message: "the engine changed its player", isTheFile: true)
        }
        takeTracks()
    }

    func close(resetsDisplay: Bool) {
        watching.removeAll()
        tell = nil
        engine.stop(resetDisplayCriteria: resetsDisplay, finalTeardown: true)
    }
}

private extension SubtitleCue {
    var corner: Int {
        placement?.alignment.flatMap { (1...9).contains($0) ? $0 : nil } ?? 2
    }
}

private extension DrawnSubtitle.Run {
    init(_ run: SubtitleTextRun) {
        self.init(
            text: run.text, isBold: run.isBold, isItalic: run.isItalic, isUnderlined: run.isUnderlined,
            colour: run.color.map { SIMD3(Double($0.r) / 255, Double($0.g) / 255, Double($0.b) / 255) }
        )
    }
}
