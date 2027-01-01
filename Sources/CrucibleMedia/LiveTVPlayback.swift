import AVFoundation
import CrucibleCore
import Foundation
import MediaPlayer
import MidgarCore

/// Plays live channels on the iPhone, the iPad and the Apple TV: works out how each channel plays (`LivePlayback`), relays a
/// bare transport stream through `LiveStreamRelay` so AVPlayer can show it, frees a tuner when the viewer moves on, and
/// keeps Now Playing and the remote's next and previous track (channel up and down) in step. Both apps' player screens
/// drive one of these.
///
/// A channel made from the library is played by a `PlaybackSession` for each of its titles, the engine every film and episode
/// plays on, which brings its own player: `onPlayer` tells the screen to show it. When a title ends the next one follows.
@MainActor
package final class LiveTVPlayback {
    /// The player of the channels that are streams.
    private let streamPlayer = AVPlayer()
    /// The player showing the channel now.
    package private(set) var player: AVPlayer
    private let soundLift = SoundLift()
    package private(set) var channel: LiveChannel
    package let guide: LiveTVGuide?
    /// The channel watched before this one, for Previous Channel.
    package private(set) var previous: LiveChannel?
    /// Called on the main thread when a channel starts tuning, with it.
    package var onChannel: ((LiveChannel) -> Void)?
    /// Called when another player shows the channel from now on.
    package var onPlayer: ((AVPlayer) -> Void)?
    /// Called once the picture of the current channel is ready.
    package var onReady: (() -> Void)?
    /// Called with a message when the channel could not be played.
    package var onFailure: ((String) -> Void)?
    /// Called when another of the viewer's devices ended the channel.
    package var onStopped: (() -> Void)?

    private var plan: LivePlaybackPlan?
    private var relay: LiveStreamRelay?
    private var session: PlaybackSession?
    private var sessionTask: Task<Void, Never>?
    private var nextTask: Task<Void, Never>?
    /// What a library channel has on, from the moment it is joined.
    private var join: LiveJoin?
    /// How many titles of the channel failed in a row.
    private var failures = 0
    private var tuneTask: Task<Void, Never>?
    private var statusObservation: NSKeyValueObservation?
    private var clock = LiveChannelClock()
    private var pictureObservation: NSKeyValueObservation?
    private var commandTargets: [(MPRemoteCommand, Any)] = []
    private var orders: UUID?
    private var stopped = false
    private var triedCopies: Set<String> = []

    package init(channel: LiveChannel, guide: LiveTVGuide?) {
        self.channel = channel
        self.guide = guide
        player = streamPlayer
        streamPlayer.automaticallyWaitsToMinimizeStalling = true
        #if os(iOS)
        streamPlayer.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        #endif
    }

    private var api: APIClient? { guide?.context.api }
    private var token: String { guide?.context.token ?? "" }

    package func start() {
        PlaybackAudio.shared.claim(for: self)
        installRemoteCommands()
        orders = PlayerOrders.shared.take { [weak self] in self?.follow($0) }
        press(channel)
    }

    /// Plays `channel` for whoever may watch it, freeing the previous one's tuner and relay first.
    package func tune(_ channel: LiveChannel) {
        ProAccess.shared.requestTuning(to: channel) { [weak self] in self?.press(channel) }
    }

    private func press(_ channel: LiveChannel) {
        triedCopies = [channel.id]
        failures = 0
        clock.press()
        open(channel)
    }

    /// Notes when `player` shows the channel's picture moving, for the log.
    private func awaitPicture(from player: AVPlayer) {
        pictureObservation = player.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            guard player.timeControlStatus == .playing else { return }
            Task { @MainActor in
                guard let self, self.player === player else { return }
                self.pictureObservation = nil
                self.clock.picture(of: self.channel.id)
            }
        }
    }

    /// Plays the next copy of the current channel's station from another source, when the guide merged any.
    private func failOver(_ message: String) {
        guard !stopped, let next = guide?.alternates(of: channel.id).first(where: { !triedCopies.contains($0.id) }) else {
            onFailure?(message)
            return
        }
        MidgarLog.notice("Live channel \(channel.id) failed, trying its copy \(next.id)", category: .liveTV)
        triedCopies.insert(next.id)
        let previous = previous
        open(next)
        self.previous = previous
    }

    private func open(_ channel: LiveChannel, following ended: LiveProgram? = nil) {
        guard !stopped else { return }
        if channel.id != self.channel.id { previous = self.channel }
        self.channel = channel
        onChannel?(channel)
        guide?.watched(channel.id)
        updateNowPlaying()
        let ending = (plan, relay, session)
        plan = nil
        relay = nil
        session = nil
        join = nil
        sessionTask?.cancel()
        nextTask?.cancel()
        ending.1?.stop()
        let api = api
        let token = token
        tuneTask?.cancel()
        tuneTask = Task { [weak self] in
            if let plan = ending.0 { await LivePlayback.stop(plan, api: api) }
            await ending.2?.stop(keepsLastFrame: true)
            do {
                if channel.libraryChannel != nil {
                    try await self?.openTitle(on: channel, following: ended)
                    return
                }
                let plan = try await LivePlayback.plan(for: channel, token: token, api: api)
                guard let self, !Task.isCancelled, !self.stopped else {
                    await LivePlayback.stop(plan, api: api)
                    return
                }
                self.plan = plan
                let url: URL
                var relayed = false
                switch plan.format {
                case .hls, .title:
                    url = plan.url
                case .transportStream:
                    let relay = LiveStreamRelay(source: plan.url, headers: plan.headers)
                    self.relay = relay
                    switch try await relay.start() {
                    case .relayed(let local):
                        url = local
                        relayed = true
                    case .hls(let direct): url = direct
                    }
                }
                guard !Task.isCancelled, !self.stopped, self.channel.id == channel.id else { return }
                self.play(url, headers: relayed ? [:] : plan.headers, relayed: relayed)
            } catch {
                guard let self, !Task.isCancelled, !self.stopped else { return }
                MidgarLog.error("Live channel \(channel.id) failed: \(error)", category: .liveTV)
                self.failOver((error as? LocalizedError)?.errorDescription ?? ConnectionError.message(for: error))
            }
        }
    }

    /// Plays what a library channel has on, or what comes after the title that `ended`, in a session of its own.
    private func openTitle(on channel: LiveChannel, following ended: LiveProgram?) async throws {
        guard let api else { throw LivePlayback.Failure.noServer }
        let join = try await LivePlayback.join(channel, following: ended, api: api)
        let session = PlaybackSession(api: api, request: join.request, listensTo: .nothing)
        session.configureItem = { [weak self] item in
            guard let self else { return }
            item.externalMetadata = self.metadataItems()
        }
        do {
            _ = try await session.prepare()
        } catch {
            session.discard()
            guard !Task.isCancelled, !stopped, !(error is URLError) else { throw error }
            return goOn(after: join, on: channel, because: (error as? LocalizedError)?.errorDescription ?? ConnectionError.message(for: error))
        }
        guard !Task.isCancelled, !stopped, self.channel.id == channel.id else { return session.discard() }
        self.join = join
        guard let player = session.begin() else { return }
        self.session = session
        #if os(iOS)
        player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        #endif
        show(player)
        awaitPicture(from: player)
        streamPlayer.replaceCurrentItem(with: nil)
        updateNowPlaying()
        onChannel?(channel)
        follow(session, on: channel, join: join)
        MidgarLog.notice("Playing library channel \(channel.id)", category: .liveTV)
    }

    /// Goes on with the next title when one ends, and tries again or says so when one cannot be played.
    private func follow(_ session: PlaybackSession, on channel: LiveChannel, join: LiveJoin) {
        sessionTask = Task { [weak self] in
            var isReady = false
            for await event in session.events {
                guard let self, self.session === session else { return }
                switch event {
                case .position:
                    guard !isReady else { continue }
                    isReady = true
                    self.failures = 0
                    self.onReady?()
                case .finished, .upNext:
                    self.open(channel, following: join.program)
                    return
                case .failed(let message):
                    self.goOn(after: join, on: channel, because: message)
                    return
                default:
                    continue
                }
            }
        }
        nextTask = Task { [weak self] in
            let wait = join.program.end.timeIntervalSinceNow - Self.nextLead
            if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
            guard !Task.isCancelled, let api = self?.api else { return }
            await LivePlayback.prepareNext(after: join.program, on: channel, api: api)
        }
    }

    /// A channel does not stop for a title that cannot be played: the next one comes on, and the viewer hears why only when
    /// several in a row fail.
    private func goOn(after join: LiveJoin, on channel: LiveChannel, because message: String) {
        failures += 1
        guard failures < LivePlayback.failuresBeforeGivingUp else {
            failures = 0
            return failOver(message)
        }
        MidgarLog.error("\(join.title.ratingKey) on \(channel.id) cannot be played (\(message)), going on to the next", category: .liveTV)
        open(channel, following: join.program)
    }

    /// How long before a title ends what the next one needs is read.
    private static let nextLead: TimeInterval = 30

    private func show(_ player: AVPlayer) {
        guard player !== self.player else { return }
        self.player = player
        onPlayer?(player)
    }

    private func play(_ url: URL, headers: [String: String], relayed: Bool) {
        var options: [String: Any] = [:]
        if !relayed {
            if let agent = headers["User-Agent"] { options[AVURLAssetHTTPUserAgentKey] = agent }
            let extra = headers.filter { $0.key != "User-Agent" }
            if !extra.isEmpty { options["AVURLAssetHTTPHeaderFieldsKey"] = extra }
        }
        let item = AVPlayerItem(asset: AVURLAsset(url: url, options: options))
        item.externalMetadata = metadataItems()
        show(streamPlayer)
        soundLift.follow(player)
        soundLift.attach(to: item, track: nil, key: "channel:\(channel.id)")
        statusObservation = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            let status = item.status
            let message = item.error.map { ($0 as? LocalizedError)?.errorDescription ?? $0.localizedDescription }
            Task { @MainActor in
                guard let self, self.player.currentItem === item else { return }
                switch status {
                case .readyToPlay: self.onReady?()
                case .failed:
                    MidgarLog.error("Live item failed: \(message ?? "unknown")", category: .liveTV)
                    self.failOver(message ?? LiveStreamRelay.Failure.noPicture.localizedDescription)
                default: break
                }
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
        awaitPicture(from: player)
        MidgarLog.notice("Playing live channel \(channel.id)\(relayed ? " through the relay" : "")", category: .liveTV)
    }

    /// Channel up (`offset` 1) or down (-1) in the guide's list, past the ones that wait for Crucible Pro.
    package func zap(by offset: Int) {
        let access = ProAccess.shared
        guard let next = guide?.channel(from: channel.id, offset: offset, where: { !access.isLocked($0) }), next.id != channel.id else { return }
        tune(next)
    }

    package func previousChannel() {
        guard let previous else { return }
        tune(previous)
    }

    /// Ends playback, the relay and the tuner session.
    package func stop() {
        guard !stopped else { return }
        stopped = true
        tuneTask?.cancel()
        sessionTask?.cancel()
        nextTask?.cancel()
        statusObservation = nil
        pictureObservation = nil
        player.pause()
        streamPlayer.replaceCurrentItem(with: nil)
        if let session { Task { await session.stop() } }
        session = nil
        PlaybackAudio.shared.resign(self)
        relay?.stop()
        relay = nil
        if let plan {
            let api = api
            Task { await LivePlayback.stop(plan, api: api) }
        }
        plan = nil
        removeRemoteCommands()
        orders.map(PlayerOrders.shared.release)
        orders = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    /// What airs now on the channel playing.
    package var nowAiring: LiveProgram? { join?.program ?? guide?.nowAndNext(channel.id).now }

    /// The title of the library on now, for a viewer who wants to see it from its start.
    package var titleOnNow: LiveLibraryTitle? { join?.title }

    private func metadataItems() -> [AVMetadataItem] {
        func item(_ identifier: AVMetadataIdentifier, _ value: String) -> AVMetadataItem {
            let item = AVMutableMetadataItem()
            item.identifier = identifier
            item.value = value as NSString
            item.extendedLanguageTag = "und"
            return item.copy() as! AVMetadataItem
        }
        var items = [item(.commonIdentifierTitle, nowAiring?.title ?? channel.title), item(.iTunesMetadataTrackSubTitle, channel.numberedTitle)]
        if let summary = nowAiring?.summary { items.append(item(.commonIdentifierDescription, summary)) }
        return items
    }

    private func updateNowPlaying() {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: nowAiring?.title ?? channel.title,
            MPMediaItemPropertyArtist: channel.numberedTitle,
            MPNowPlayingInfoPropertyIsLiveStream: true,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.video.rawValue,
        ]
        if let episode = nowAiring?.episodeTitle { info[MPMediaItemPropertyAlbumTitle] = episode }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func installRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func add(_ command: MPRemoteCommand, _ action: @escaping @MainActor (LiveTVPlayback) -> Void) {
            command.isEnabled = true
            let target = command.addTarget { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    action(self)
                }
                return .success
            }
            commandTargets.append((command, target))
        }
        add(center.nextTrackCommand) { $0.zap(by: 1) }
        add(center.previousTrackCommand) { $0.zap(by: -1) }
        add(center.playCommand) { $0.player.play() }
        add(center.pauseCommand) { $0.player.pause() }
        add(center.togglePlayPauseCommand) { $0.togglePause() }
    }

    /// Does what another of the viewer's devices says; a channel is left and not moved in.
    private func follow(_ order: PlayerOrder) {
        switch order {
        case .play: player.play()
        case .pause: player.pause()
        case .togglePause: togglePause()
        case .next: zap(by: 1)
        case .previous: zap(by: -1)
        case .stop: onStopped?()
        case .start, .seek: break
        }
    }

    private func togglePause() {
        if player.timeControlStatus == .paused { player.play() } else { player.pause() }
    }

    private func removeRemoteCommands() {
        for (command, target) in commandTargets { command.removeTarget(target) }
        commandTargets.removeAll()
    }
}
