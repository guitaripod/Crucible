import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// A live channel handed to the player, with the guide it came from for changing channel.
@MainActor
final class LiveSession {
    var channel: LiveChannel
    let guide: LiveTVGuide?
    var plan: LivePlaybackPlan?
    /// The channel watched before this one, for Previous Channel.
    var previous: LiveChannel?
    /// Digits typed to go to a channel by its number.
    var typed = ""
    /// The copies of the station tried since the viewer chose it, so a failing one falls over to each other copy once.
    var triedCopies: Set<String> = []
    var typingTask: Task<Void, Never>?
    /// How far playback trails the live edge from pauses since the stream last opened, and when the pause going on began.
    var behind: Double = 0
    var pausedAt: Date?
    /// How many titles of a library channel failed in a row.
    var failures = 0
    /// Reads what a library channel's next title needs shortly before this one ends.
    var nextTask: Task<Void, Never>?
    /// How long the change to the channel on took.
    var clock = LiveChannelClock()

    init(channel: LiveChannel, guide: LiveTVGuide?) {
        self.channel = channel
        self.guide = guide
    }

    var api: APIClient? { guide?.context.api }
    var token: String { guide?.context.token ?? "" }
}

/// The player playing a live channel: the stream the channel's source names (an HLS playlist, a bare transport stream mpv
/// opens as it is, or a tuner the server tunes first), with channel up and down (Page Up and Page Down, N, the media keys'
/// Next and Previous), Previous Channel (Backspace) and a channel's number typed on the digits. A banner says which channel
/// and what is on whenever the channel changes.
///
/// A channel made from the library plays the file of each title as the library would, in the viewer's languages, from where
/// the channel has got to, and the next one when it ends. It keeps no place and cannot be skipped through: Home leaves the
/// channel for the title's start.
extension PlayerScreen {
    func startLive() {
        guard let live else { return }
        transport.isChannelLive = true
        transport.onZap = { [weak self] offset in
            self?.viewerActed()
            self?.zap(by: offset)
        }
        transport.onGoLive = { [weak self] in
            self?.viewerActed()
            self?.goLive()
        }
        tune(live.channel)
    }

    /// Goes back to what airs now: a broadcast seeks to its live edge and plays on, and a channel opens its stream again.
    func goLive() {
        if web?.video?.isLive == true, let web, let player {
            let behind = web.liveRewind.shownBehind(at: Date())
            web.liveRewind.returnedLive()
            transport.behindLive = 0
            if liveCanSeek, behind > 0.5 { player.seek(by: 3600) }
            player.setPaused(false)
            transport.setNeedsDisplay()
            MidgarLog.notice("A live web video goes back to its live edge, \(String(format: "%.1f", behind)) s behind",
                             category: .playback)
            return
        }
        guard let live, let plan = live.plan else { return }
        open(plan, for: live.channel)
    }

    /// Keeps the live transport current on each player tick: for a broadcast, how far behind the live edge pauses and seeks
    /// have left playback; otherwise, what airs on the channel now and how far behind it pauses have left playback.
    func liveTick(paused: Bool) {
        if web?.video?.isLive == true {
            tickWebLive(paused: paused)
            return
        }
        guard let live else { return }
        let now = Date()
        if paused {
            if live.pausedAt == nil { live.pausedAt = now }
        } else if let pausedAt = live.pausedAt {
            live.behind += now.timeIntervalSince(pausedAt)
            live.pausedAt = nil
        }
        transport.behindLive = live.behind + (live.pausedAt.map { now.timeIntervalSince($0) } ?? 0)
        let moment = live.plan?.title?.join.program.start.addingTimeInterval(1) ?? now.addingTimeInterval(-transport.behindLive)
        let airing = Self.airing(of: live.channel, guide: live.guide, at: moment)
        if transport.live != airing {
            transport.live = airing
            transport.title = [airing.channel, airing.start == nil ? nil : airing.title].compactMap { $0 }.joined(separator: " · ")
        }
    }

    /// Whether a live broadcast can seek back: mpv reports its rewind window as a duration, or the chosen picture or sound
    /// carries the DVR manifest parts YouTube's live streams put in their addresses. A plain live stream keeps neither,
    /// and only plays on.
    var liveCanSeek: Bool {
        guard web?.video?.isLive == true else { return false }
        if let reported = player?.state.duration, reported.isFinite, reported > 1 { return true }
        let addresses = [web?.selection?.video?.url, web?.selection?.audio?.url].compactMap { $0 }
        for address in addresses {
            if address.contains("playlist_type/DVR") || address.contains("playlist_duration/") || address.contains("manifest_duration/") {
                return true
            }
        }
        return false
    }

    /// Counts how far a broadcast's playback trails its live edge: a pause adds the time it lasts, a seek moves the count,
    /// and a stream that keeps no rewind window never trails.
    private func tickWebLive(paused: Bool) {
        guard let web else { return }
        let now = Date()
        guard liveCanSeek else {
            web.liveRewind = WebLiveRewind()
            transport.behindLive = 0
            return
        }
        web.liveRewind.tick(paused: paused, at: now)
        transport.behindLive = web.liveRewind.shownBehind(at: now)
    }

    /// Info for a live channel: what airs, on which channel and when, the listing's description, and what follows.
    func liveInfoContent(_ live: LiveSession) -> PlayerInfoPanel.Content {
        let label = LiveChannelLabel(live.channel)
        let channel = [label.number, label.name].compactMap { $0 }.joined(separator: "  ")
        let (now, next) = live.guide?.nowAndNext(live.channel.id) ?? (nil, nil)
        let when = now.map { "\(LiveGuideMath.slotLabel($0.start)) – \(LiveGuideMath.slotLabel($0.end))" }
        let facts = ([now?.episodeCode, now?.contentRating] + (now?.genres.prefix(3).map { Optional($0) } ?? []) + label.tags.map { Optional($0) })
            .compactMap { $0 }.filter { !$0.isEmpty }
        var summary = [now?.episodeTitle, now?.summary].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n\n")
        if let next { summary += (summary.isEmpty ? "" : "\n\n") + "\(LiveTVCopy.upNext): \(LiveGuideMath.slotLabel(next.start))  \(next.title)" }
        return PlayerInfoPanel.Content(title: now?.title ?? label.name, subtitle: [channel, when].compactMap { $0 }.joined(separator: "  ·  "),
                                       summary: summary.isEmpty ? nil : summary, facts: facts,
                                       chapters: [], streamLines: [], liveLines: livePlaybackLines, deliveryLines: liveDeliveryLines, bitrates: bitrateHistory)
    }

    /// The transport's view of `channel` at `moment`: its number and name, what airs, the episode and what follows.
    static func airing(of channel: LiveChannel, guide: LiveTVGuide?, at moment: Date) -> TransportView.LiveAiring {
        let label = LiveChannelLabel(channel)
        let name = [label.number, label.name].compactMap { $0 }.joined(separator: "  ")
        let (now, next) = guide?.nowAndNext(channel.id, at: moment) ?? (nil, nil)
        guard let now else { return TransportView.LiveAiring(channel: name, tags: label.tags, title: label.name) }
        let detail = [now.episodeCode, now.episodeTitle, now.contentRating, now.genres.first].compactMap { $0 }.filter { !$0.isEmpty }
        let following = next.map { "\(LiveTVCopy.upNext): \(LiveGuideMath.slotLabel($0.start))  \($0.title)" }
        return TransportView.LiveAiring(channel: name, tags: label.tags, title: now.title, detail: detail.isEmpty ? nil : detail.joined(separator: " · "),
                                        start: now.start, end: now.end, next: following)
    }

    /// Plays `channel`, ending the previous one's tuner session first; when it fails, a copy of its station from another
    /// source plays instead, if the guide merged any.
    /// On a library channel, `ended` is the title whose end brings the next.
    func tune(_ channel: LiveChannel, failingOver: Bool = false, following ended: LiveProgram? = nil) {
        guard let live else { return }
        live.nextTask?.cancel()
        pingTask?.cancel()
        if failingOver { live.triedCopies.insert(channel.id) } else { live.triedCopies = [channel.id] }
        if !failingOver, ended == nil { live.clock.press() }
        let ending = live.plan
        let api = live.api
        let token = live.token
        live.channel = channel
        live.plan = nil
        transport.title = channel.numberedTitle
        transport.live = Self.airing(of: channel, guide: live.guide, at: Date())
        resolveTask?.cancel()
        resolveTask = Task { [weak self] in
            if let ending { await LivePlayback.stop(ending, api: api) }
            do {
                let plan = try await LivePlayback.plan(for: channel, token: token, api: api, following: ended)
                guard let self, !Task.isCancelled, !self.closed else {
                    await LivePlayback.stop(plan, api: api)
                    return
                }
                self.open(plan, for: channel)
            } catch {
                guard let self, !Task.isCancelled, !self.closed else { return }
                MidgarLog.error("Live channel \(channel.id) failed: \(error)", category: .liveTV)
                if let live = self.live, let next = live.guide?.alternates(of: channel.id).first(where: { !live.triedCopies.contains($0.id) }) {
                    MidgarLog.notice("Trying its copy \(next.id)", category: .liveTV)
                    self.tune(next, failingOver: true)
                    return
                }
                self.presentFailure((error as? LocalizedError)?.errorDescription ?? ConnectionError.message(for: error), retry: { [weak self] in self?.tune(channel) })
            }
        }
    }

    private func open(_ plan: LivePlaybackPlan, for channel: LiveChannel) {
        guard let live, let player else { return }
        live.plan = plan
        live.behind = 0
        live.pausedAt = nil
        transport.behindLive = 0
        let title = plan.title
        let start = title.map { Self.streamStart(of: $0.stream, at: $0.join.at) } ?? 0
        let isFile = title?.stream.isDirectPlay ?? true
        stream = title?.stream ?? ResolvedStream(url: plan.url, isDirectPlay: true, sessionId: "", subtitles: [], audioTracks: [], markers: [])
        segments = []
        streamOffset = isFile ? 0 : start
        var headers = plan.headers
        if let agent = headers.removeValue(forKey: "User-Agent") { player.set("user-agent", agent) }
        player.set("speed", "1")
        if title == nil { player.set("sid", "no") } else { player.set("sub-scale", String(format: "%.2f", Double(Preferences.subtitleSize.rawValue) / 100)) }
        loadTweaks()
        applyDisplay()
        player.load(plan.url, start: isFile ? start : 0, headers: headers, options: Self.liveOptions(for: plan))
        player.setPaused(false)
        ScreenAwake.hold(true, in: window)
        live.guide?.watched(channel.id)
        infoPanel?.update(infoContent)
        if let title { follow(title, of: plan, on: channel, in: live) }
        showBanner(channel)
        MidgarLog.notice("Playing live channel \(channel.id) (\(plan.format))", category: .liveTV)
    }

    /// Whether the channel playing is one made from the library, whose titles have a start to go to and no timeline to skip in.
    var isOnLibraryChannel: Bool { live?.channel.libraryChannel != nil }

    /// Keeps the server converting the title while it plays, and reads the next one just before it is due.
    private func follow(_ title: LivePlaybackPlan.Title, of plan: LivePlaybackPlan, on channel: LiveChannel, in live: LiveSession) {
        let api = live.api
        let program = title.join.program
        pingTask = Task { await LivePlayback.keepAlive(plan, api: api) }
        live.nextTask = Task {
            try? await Task.sleep(for: .seconds(max(program.end.timeIntervalSinceNow - 30, 0)))
            guard !Task.isCancelled else { return }
            await LivePlayback.prepareNext(after: program, on: channel, api: api)
        }
    }

    /// The title of a library channel ended: what comes after it plays, or, when the server stopped converting before the end,
    /// what is on now.
    func liveTitleEnded() {
        guard let live, let title = live.plan?.title else { return }
        let isWhole = title.stream.isDirectPlay || position > title.join.title.length - 60
        tune(live.channel, following: isWhole ? title.join.program : nil)
    }

    /// A channel stopped playing: a copy of its station from another source plays instead, or the viewer hears why.
    func recoverLive(from message: String) {
        guard let live else { return }
        let channel = live.channel
        if let title = live.plan?.title, live.failures + 1 < LivePlayback.failuresBeforeGivingUp {
            live.failures += 1
            MidgarLog.error("\(title.join.title.ratingKey) on \(channel.id) cannot be played (\(message)), going on to the next", category: .liveTV)
            tune(channel, following: title.join.program)
            return
        }
        live.failures = 0
        if let next = live.guide?.alternates(of: channel.id).first(where: { !live.triedCopies.contains($0.id) }) {
            MidgarLog.notice("Live channel \(channel.id) failed, trying its copy \(next.id)", category: .liveTV)
            tune(next, failingOver: true)
            return
        }
        presentFailure(message, retry: { [weak self] in self?.tune(channel) })
    }

    /// Leaves a library channel for the title it has on, played from its start like any other title.
    func watchFromStart() {
        guard let live, let title = live.plan?.title?.join.title, let api = live.api, let root = rootView else { return }
        Task { [weak self] in
            do {
                let item = try await title.item(api: api)
                guard let self, !self.closed else { return }
                self.close()
                root.play(item: item, api: api, from: 0)
            } catch {
                self?.say(ConnectionError.message(for: error), symbol: "exclamationmark.circle.fill")
            }
        }
    }

    /// What mpv is told for a live stream: reconnect when a transport stream drops, as IPTV streams do now and then.
    private static func liveOptions(for plan: LivePlaybackPlan) -> KeyValuePairs<String, String> {
        switch plan.format {
        case .transportStream:
            return ["stream-lavf-o": "reconnect=1,reconnect_streamed=1,reconnect_on_network_error=1,reconnect_delay_max=4", "cache": "yes"]
        case .hls:
            return ["cache": "yes"]
        case .title:
            guard let stream = plan.title?.stream, stream.isDirectPlay else { return [:] }
            return FileTracks(stream).joinOptions
        }
    }

    /// Says which channel is on and what airs now.
    private func showBanner(_ channel: LiveChannel) {
        let program = live?.guide?.nowAndNext(channel.id).now
        let line = [channel.numberedTitle, program?.title].compactMap { $0 }.joined(separator: "  ·  ")
        say(line, symbol: "antenna.radiowaves.left.and.right")
    }

    /// Channel up (`offset` 1) or down (-1) in the guide's list.
    func zap(by offset: Int) {
        guard let live, let next = live.guide?.channel(from: live.channel.id, offset: offset), next.id != live.channel.id else { return }
        live.previous = live.channel
        tune(next)
    }

    /// Back to the channel watched before.
    private func previousChannel() {
        guard let live, let previous = live.previous else { return }
        live.previous = live.channel
        tune(previous)
    }

    /// The keys a live channel takes before the player's own: channel up and down, Previous Channel and typed numbers.
    func liveKey(_ event: KeyEvent) -> Bool {
        guard let live else { return false }
        switch event.key {
        case .pageUp, Key.character("n"):
            zap(by: 1)
        case .pageDown:
            zap(by: -1)
        case .backspace:
            previousChannel()
        case .return, .keypadEnter:
            guard !live.typed.isEmpty else { return false }
            goToTypedChannel()
        default:
            guard let digit = event.text.first, digit.isNumber, event.text.count == 1 else { return false }
            live.typed.append(digit)
            say(live.typed)
            live.typingTask?.cancel()
            live.typingTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(1500))
                guard !Task.isCancelled else { return }
                self?.goToTypedChannel()
            }
        }
        return true
    }

    private func goToTypedChannel() {
        guard let live else { return }
        let number = live.typed
        live.typed = ""
        live.typingTask?.cancel()
        guard let channel = live.guide?.channels.first(where: { $0.number == number }) else {
            say(String(localized: "No channel \(number)", comment: "Player message when a typed live TV channel number does not exist"), symbol: "exclamationmark.circle.fill")
            return
        }
        guard channel.id != live.channel.id else { return }
        live.previous = live.channel
        tune(channel)
    }

    /// Ends the tuner session behind the channel, if any.
    func closeLive() {
        guard let live else { return }
        live.typingTask?.cancel()
        live.nextTask?.cancel()
        guard let plan = live.plan else { return }
        let api = live.api
        live.plan = nil
        Task { await LivePlayback.stop(plan, api: api) }
    }
}
