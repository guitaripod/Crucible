import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The floating glass transport. On a couch, the tvOS layout: the title, the menu buttons at the end of its row, a slim
/// scrubber with play/pause before it and the times beneath. On a desk, a control bar made for the pointer: the title, a
/// tall scrubbing band whose track thickens under the pointer with the times at either end, and a row of large buttons
/// (skip back, play/pause, skip ahead, mute with a volume slider; Audio, Subtitles, Speed, Sleep Timer, Info and Full
/// Screen at the far end), each lit under the pointer and named with its shortcut in a tooltip; a window too narrow for
/// that one row gives the menus, Mini Player and Full Screen a row of their own above the bar, beside the title. Either
/// way the scrubber shows what is buffered and a tick at each chapter, and hovering it shows the time there, the chapter
/// and a still.
@MainActor
final class TransportView: View {
    enum Control: String, CaseIterable {
        case info, speed, sleep, audio, subtitles

        var title: String {
            switch self {
            case .info: String(localized: "Info")
            case .speed: String(localized: "Playback Speed")
            case .sleep: String(localized: "Sleep Timer")
            case .audio: String(localized: "Audio")
            case .subtitles: String(localized: "Subtitles")
            }
        }

        var symbol: Symbol {
            switch self {
            case .info: "info.circle"
            case .speed: "gauge.with.dots.needle.33percent"
            case .sleep: "moon.zzz"
            case .audio: "waveform"
            case .subtitles: "captions.bubble"
            }
        }

        /// The key that does the same, for the button's tooltip.
        var shortcut: String {
            switch self {
            case .info: "I"
            case .speed: "[ ]"
            case .sleep: "T"
            case .audio: "A"
            case .subtitles: "C"
            }
        }
    }

    /// A button of the desk's control row.
    enum Button: Hashable {
        case play, back, ahead, mute, fullscreen, mini, goLive
        case control(Control)
    }

    /// What a live channel airs, which takes the place of the title's timeline while a channel plays.
    struct LiveAiring: Equatable {
        /// The channel's number and name, as the guide shows them.
        var channel: String
        /// The channel's region and quality tags.
        var tags: [String] = []
        /// What airs now, or the channel's name when the guide lists nothing.
        var title: String
        /// The episode, the rating and the genre, in one line.
        var detail: String?
        var start: Date?
        var end: Date?
        /// What airs next, with its start.
        var next: String?
    }

    var title = "" { didSet { setNeedsDisplay() } }
    /// The airing of the live channel playing, nil for a title.
    var live: LiveAiring? {
        didSet {
            guard live != oldValue else { return }
            if (live == nil) != (oldValue == nil) { superview?.setNeedsLayout() }
            setNeedsDisplay()
        }
    }

    /// How far playback trails the live edge, in seconds, after a pause or a seek back.
    var behindLive: Double = 0 { didSet { if (behindLive > Self.liveSlack) != (oldValue > Self.liveSlack) { setNeedsDisplay() } } }
    /// Behind the live edge by less than this counts as live; a pause or a seek back beyond it shows the Go Live pill.
    static let liveSlack: Double = 2
    var onGoLive: (() -> Void)?
    /// Channel up (1) or down (-1), from the buttons a live channel puts where the skip buttons are.
    var onZap: ((Int) -> Void)?
    /// Whether the live stream is one of a list of channels, which turns the skip buttons into channel up and down; a
    /// broadcast keeps Skip Back and Skip Ahead.
    var isChannelLive = false
    /// Chapter starts in seconds on the title's timeline, ticked on the scrubber.
    var chapterMarks: [Double] = [] { didSet { setNeedsDisplay() } }
    /// The name of the chapter a time falls in, for the scrubber's hover preview.
    var chapterTitle: ((Double) -> String?)?
    /// The preview still at a time, shown above the scrubber where the pointer is.
    var still: ((Double) -> Texture?)?
    /// A sleep timer is set, so its button is lit.
    var isSleepTimerSet = false { didSet { setNeedsDisplay() } }
    /// Playback runs at another speed than normal, so its button is lit.
    var isSpeedChanged = false { didSet { setNeedsDisplay() } }
    /// The window fills the screen, so the desk's Full Screen button offers to leave it.
    var isFullscreen = false { didSet { setNeedsDisplay() } }
    /// How far the desk's skip buttons go, for their tooltips.
    var skipSeconds = (back: 10, ahead: 10) { didSet { setNeedsDisplay() } }
    /// Where a drag along the scrubber is: begun, moving, or let go, with the fraction of the title it points at.
    enum ScrubPhase {
        case began, moved, ended
    }

    var onScrub: ((Float, ScrubPhase) -> Void)?
    var onTogglePause: (() -> Void)?
    /// A menu button was pressed, with where it sits in the window.
    var onControl: ((Control, Rect) -> Void)?
    /// The desk's skip buttons: false back, true ahead.
    var onSkip: ((Bool) -> Void)?
    var onToggleMute: (() -> Void)?
    /// The desk's volume slider or the wheel over it asks for this volume.
    var onVolume: ((Double) -> Void)?
    var onToggleFullscreen: (() -> Void)?
    /// The desk's Mini Player button.
    var onMini: (() -> Void)?
    /// The pointer moved over the transport (true), which keeps it up for another rest, or left it (false).
    var onPointerActivity: ((Bool) -> Void)?
    /// A press began on the transport, which must show while it is used, even when it was fading out.
    var onInteractionBegan: (() -> Void)?
    /// A press, scrub or volume drag ended, with whether the pointer is still over the transport, for the rest to start
    /// over from the release.
    var onInteractionEnded: ((Bool) -> Void)?
    /// The master bus's latest measurement, polled while the meter animates; nil when the chain measures nothing.
    var audioLevels: (() -> AudioLevels?)?
    /// Whether the player meters its master bus at all: a bitstream a receiver decodes runs through no filter, so there is
    /// nothing to draw and the desk's volume row stays exactly as it was without a meter.
    var showsMasterMeter = false {
        didSet {
            guard showsMasterMeter != oldValue else { return }
            if !showsMasterMeter { meter.clear() }
            setNeedsDisplay()
            if showsMasterMeter { startAnimating() }
        }
    }
    private var meter = MasterMeter()

    /// Whether a button is held down or the scrubber or volume is being dragged, so the transport must not hide; a pointer
    /// merely resting on it only lengthens the rest.
    var holdsChrome: Bool { pressed != nil || scrubbing || draggingVolume }

    private var position: Double = 0
    private var duration: Double = 0
    private var buffered: Double = 0
    private var paused = true
    private(set) var buffering = false
    private var volume: Double = 100
    /// The volume the wheel is turning toward, unrounded, so a touchpad's small steps add up.
    private var wheelVolume: Double?
    /// When the viewer last set the volume here, before the player has reported it back.
    private var volumeSetAt: Double = 0
    private var muted = false
    private var maximumVolume: Double = 100
    var hoverFraction: Float?
    private var scrubbing = false
    private var draggingVolume = false
    /// The fraction a drag points at, which the knob, the time and the still follow rather than the player, whose picture
    /// trails a drag by a seek.
    private var scrubFraction: Float = 0
    private var lastScrubX: Float = 0
    private var hovered: Button?
    private var pressed: Button?
    /// How far the volume slider has grown under the pointer or a drag, 0 to 1.
    private var volumeHover = Animated(0)
    /// How far the desk's track has thickened under the pointer, 0 to 1.
    private var thicken = Animated(0)
    private var tone = GlassTone()
    /// Each label's own tone over the picture right under it: dark over glare there while the glass as a whole reads dark.
    private var labelTones: [Label: GlassTone] = [:]

    enum Label: Hashable {
        case title, play, elapsed, remaining, buffering, preview, detail
        case button(Button)
    }

    var isDesk: Bool { Theme.current.density == .desk }

    func update(position: Double, duration: Double, buffered: Double, paused: Bool, buffering: Bool) {
        let wasPaused = self.paused
        self.position = position
        self.duration = duration
        self.buffered = buffered
        self.paused = paused
        self.buffering = buffering
        if isMeterShown, (paused && !wasPaused) || (!paused && alpha > 0.01) { startAnimating() }
        setNeedsDisplay()
    }

    /// The sound's state, for the desk's mute button and volume slider.
    func updateSound(volume: Double, muted: Bool, maximum: Double) {
        guard volume != self.volume || muted != self.muted || maximum != maximumVolume else { return }
        if !draggingVolume && Window.now() - volumeSetAt > 0.6 {
            self.volume = volume
            wheelVolume = nil
        }
        self.muted = muted
        maximumVolume = max(maximum, 1)
        setNeedsDisplay()
    }

    /// Where a control's button sits, in this view's points.
    func frame(of control: Control) -> Rect {
        if isDesk { return deskFrame(of: .control(control)) }
        let metrics = Theme.current.metrics
        let side = metrics.tv(56)
        let order: [Control] = Control.allCases.reversed()
        let index = Float(order.firstIndex(of: control) ?? 0)
        return Rect(x: frame.width - metrics.tv(48) - side - index * (side + metrics.tv(16)), y: metrics.tv(20), width: side, height: side)
    }

    override var isPointerInteractive: Bool { true }
    /// While the chrome fades out the pointer hides with it, even over the fading transport.
    var hidesPointer = false

    override var cursor: Cursor { hidesPointer ? .hidden : .default }

    /// The name of the button under the pointer, with its key on a desk.
    override func tooltip(at point: Point) -> String? {
        if isDesk {
            guard let button = deskButton(at: point) else { return nil }
            return "\(name(of: button)) (\(shortcut(of: button)))"
        }
        if playButton.insetBy(-8, -8).contains(point) { return paused ? String(localized: "Play") : String(localized: "Pause") }
        return Control.allCases.first { frame(of: $0).insetBy(-6, -6).contains(point) }?.title
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let metrics = Theme.current.metrics
        guard isDesk else { return Size(width: size.width, height: metrics.tv(150) + liveHeaderExtra) }
        return Size(width: size.width, height: metrics.tv(isCompact(width: size.width) ? 432 : 372) + liveHeaderExtra)
    }

    // MARK: Geometry

    /// The track the scrubber draws: on a desk, between the two times, thickening under the pointer.
    var bar: Rect {
        let metrics = Theme.current.metrics
        if isDesk {
            let clock = clockWidth
            let x = deskInset + clock + metrics.tv(32)
            let height = metrics.tv(12) + metrics.tv(14) * thicken.value
            return Rect(x: x, y: (deskBarMidY - height / 2), width: frame.width - x * 2, height: height)
        }
        let inset = metrics.tv(48)
        let playSize = metrics.tv(64)
        return Rect(x: inset + playSize + metrics.tv(32), y: frame.height - metrics.tv(52), width: frame.width - inset * 2 - playSize - metrics.tv(32),
                    height: metrics.tv(10))
    }

    private var playButton: Rect {
        if isDesk { return deskFrame(of: .play) }
        let metrics = Theme.current.metrics
        let side = metrics.tv(64)
        return Rect(x: metrics.tv(48), y: bar.midY - side / 2, width: side, height: side)
    }

    var deskInset: Float { Theme.current.metrics.tv(56) }
    private var deskStart: Float { deskInset - Theme.current.metrics.tv(22) }
    private var deskGap: Float { Theme.current.metrics.tv(12) }
    private var deskBarMidY: Float { Theme.current.metrics.tv(146) + (isCompact ? Theme.current.metrics.tv(60) : 0) + liveHeaderExtra }

    /// The room a live channel's header takes beyond a title's one line: the channel above what airs, and the episode
    /// and what airs next below it.
    private var liveHeaderExtra: Float { live == nil ? 0 : Theme.current.metrics.tv(isDesk ? 96 : 52) }

    var isBehindLive: Bool { live != nil && behindLive > Self.liveSlack }

    /// The band a press or hover scrubs in: the track's row from end to end, tall enough to hit without aiming.
    private var scrubBand: Rect {
        let metrics = Theme.current.metrics
        let track = bar
        return Rect(x: track.minX - metrics.tv(16), y: deskBarMidY - metrics.tv(46), width: track.width + metrics.tv(32), height: metrics.tv(92))
    }

    /// Room for the longest time either end of the desk's track shows, so the track does not shift as the digits change.
    private var clockWidth: Float {
        let sample = live != nil ? Self.liveTime(Date(timeIntervalSince1970: 82_800)) + "0" : (duration >= 3600 ? "-00:00:00" : "-00:00")
        return (TextLayout(sample, font: Theme.current.type.control, scale: window?.scale ?? 1).size.width + 2).rounded(.up)
    }

    private var deskButtonSide: Float { Theme.current.metrics.tv(116) }
    private var deskRowMidY: Float { frame.height - Theme.current.metrics.tv(34) - Theme.current.metrics.tv(66) }

    /// Whether the window is too narrow for the desk's one row, so the menus, Mini Player and Full Screen move to a row
    /// of their own above the bar, beside the title, and the row below keeps the transport and the volume.
    var isCompact: Bool { isCompact(width: frame.width) }

    private func isCompact(width: Float) -> Bool { width < deskOneRowWidth }

    /// The width the desk's one row needs: the transport buttons, the gap after them, then the menus and the row's end.
    private var deskOneRowWidth: Float {
        let metrics = Theme.current.metrics
        let side = deskButtonSide
        let gap = deskGap
        let transportEnd = deskStart + side * 3 + gap * 2 + metrics.tv(132) + metrics.tv(44)
        let menus = side * 7 + gap * 6 + metrics.tv(40) + deskStart
        return transportEnd + metrics.tv(40) + menus
    }

    /// The menus, Mini Player and Full Screen, left to right, in the compact layout's own row.
    private var deskTopOrder: [Button] {
        [.control(.audio), .control(.subtitles), .control(.speed), .control(.sleep), .control(.info), .mini, .fullscreen]
    }

    var deskTopRowMidY: Float { Theme.current.metrics.tv(70) }

    /// The compact row's button side: the desk's own while the row and the title both fit, smaller as the window narrows
    /// so the title keeps its room, and never below 40 on the tvOS canvas.
    private var deskTopSide: Float {
        let metrics = Theme.current.metrics
        let room = frame.width - deskInset * 2 - deskGap * 6 - metrics.tv(240)
        return min(deskButtonSide, max(metrics.tv(40), (room / Float(deskTopOrder.count)).rounded(.down)))
    }

    /// Where the leftmost button of the compact row sits, for the title to end before it.
    var deskTopRowX: Float {
        frame.width - deskInset - Float(deskTopOrder.count) * (deskTopSide + deskGap) + deskGap
    }

    /// Where a button of the compact row sits: right-aligned above the bar.
    private func deskTopFrame(of button: Button) -> Rect {
        let side = deskTopSide
        let gap = deskGap
        let index = Float(deskTopOrder.firstIndex(of: button) ?? 0)
        let x = frame.width - deskInset - (Float(deskTopOrder.count) - index) * (side + gap) + gap
        return Rect(x: x, y: deskTopRowMidY - side / 2, width: side, height: side)
    }

    /// Where each button of the desk's row sits: back, play, ahead and mute from the start, the menus, Mini Player and
    /// Full Screen from the end, or in the compact layout's row above the bar.
    private func deskFrame(of button: Button) -> Rect {
        let metrics = Theme.current.metrics
        let side = deskButtonSide
        let gap = deskGap
        func at(_ x: Float, _ size: Float = side) -> Rect { Rect(x: x, y: deskRowMidY - size / 2, width: size, height: size) }
        let start = deskStart
        let playSide = metrics.tv(132)
        switch button {
        case .back: return at(start)
        case .play: return at(start + side + gap, playSide)
        case .ahead: return at(start + side + gap * 2 + playSide)
        case .mute: return at(start + side * 2 + gap * 2 + playSide + metrics.tv(44))
        case .fullscreen, .mini, .control:
            return isCompact ? deskTopFrame(of: button) : deskEndFrame(of: button)
        case .goLive:
            return goLiveFrame
        }
    }

    /// The Go Live pill at the end of a live channel's header, once playback trails the live edge.
    private var goLiveFrame: Rect {
        guard isBehindLive, let scale = window?.scale else { return .zero }
        let metrics = Theme.current.metrics
        let text = TextLayout(Self.goLiveText, font: Theme.current.type.control, maxLines: 1, scale: scale)
        let width = text.size.width + metrics.tv(96)
        let height = metrics.tv(72)
        let midY = isCompact ? deskTopRowMidY + metrics.tv(96) : metrics.tv(40) + metrics.tv(48)
        return Rect(x: frame.width - deskInset - width, y: midY - height / 2, width: width, height: height)
    }

    private static let goLiveText = String(localized: "Go Live", comment: "Player button: jump back to what airs now on a live channel after a pause or a seek back")

    /// Where a button at the end of the desk's one row sits.
    private func deskEndFrame(of button: Button) -> Rect {
        let metrics = Theme.current.metrics
        let side = deskButtonSide
        let gap = deskGap
        func at(_ x: Float) -> Rect { Rect(x: x, y: deskRowMidY - side / 2, width: side, height: side) }
        switch button {
        case .fullscreen: return at(frame.width - deskStart - side)
        case .mini: return at(frame.width - deskStart - side * 2 - gap)
        case .control(let control):
            let order: [Control] = [.info, .sleep, .speed, .subtitles, .audio]
            let index = Float(order.firstIndex(of: control) ?? 0)
            return at(frame.width - deskStart - side * (index + 3) - gap * (index + 2) - metrics.tv(40))
        default: return at(deskStart)
        }
    }

    private var deskButtons: [Button] {
        [.back, .play, .ahead, .mute, .mini, .fullscreen] + Control.allCases.map { .control($0) } + (isBehindLive ? [.goLive] : [])
    }

    /// Where the volume slider must stop: at the menus on a wide window, at the transport's own end in the compact
    /// layout, whose menus are above the bar.
    private var volumeLimit: Float {
        isCompact ? frame.width - deskInset : deskFrame(of: .control(.audio)).minX - Theme.current.metrics.tv(48)
    }

    /// The volume slider beside the mute button, as wide as the room before the menu buttons allows (none in a narrow
    /// window), and the wider band that takes presses and the wheel, never over a button. The track takes that room rather
    /// than a fixed share of the row: it runs to 300%, and the longer it is the finer a drag or a wheel notch sets it,
    /// which is what a viewer reaches for when a quiet film needs more of the boost. The limit only stops an ultrawide
    /// window turning it into a ruler.
    private var volumeTrack: Rect {
        let metrics = Theme.current.metrics
        let mute = deskFrame(of: .mute)
        let room = volumeLimit - (mute.maxX + metrics.tv(14)) - volumeLabelRoom
        let width = min(metrics.tv(1100), room)
        let height = metrics.tv(12) + metrics.tv(8) * volumeHover.value
        return Rect(x: mute.maxX + metrics.tv(14), y: deskRowMidY - height / 2, width: width >= metrics.tv(90) ? width : 0, height: height)
    }

    /// Room after the slider for its level ("85%", "150%", "Muted").
    private var volumeLabelRoom: Float { Theme.current.metrics.tv(150) }

    /// The level the slider names: muted, or the volume in percent.
    private var volumeText: String {
        muted ? String(localized: "Muted", comment: "Player: the sound is muted") : "\(Int(volume.rounded()))%"
    }

    private var hasVolumeSlider: Bool { volumeTrack.width > 0 }

    /// Whether the desk draws its master meter above the volume slider: the row has the room, and the player meters a bus
    /// it decodes rather than one a receiver decodes from a bitstream.
    private var isMeterShown: Bool { isDesk && hasVolumeSlider && showsMasterMeter }

    /// The volume band, widened around the track, takes the wheel and a press anywhere over the slider.
    private var volumeBand: Rect {
        guard hasVolumeSlider else { return .zero }
        let metrics = Theme.current.metrics
        let band = volumeTrack.insetBy(-metrics.tv(18), -metrics.tv(44))
        let start = deskFrame(of: .mute).maxX + 1
        return Rect(x: max(band.minX, start), y: band.minY, width: band.maxX - max(band.minX, start), height: band.height)
    }

    // MARK: Master meter

    /// One bar's values, in dBFS.
    private struct MeterReading {
        var level: Float
        var peak: Float
        var demand: Float
    }

    private var meterBarHeight: Float { Theme.current.metrics.tv(10) }

    /// The meter's bottom edge, far enough above the slider's resting track that the two read as an instrument over a
    /// control rather than one pair: fixed against the row's middle, which does not move while the slider thickens under
    /// the pointer, so the meter never bobs as the pointer crosses the slider.
    private var meterBottom: Float {
        let metrics = Theme.current.metrics
        return volumeTrack.midY - metrics.tv(12) / 2 - metrics.tv(16)
    }

    /// The master bus's loudest values, one bar for all its channels.
    private var meterReading: MeterReading {
        let channels = meter.channels
        guard !channels.isEmpty else {
            return MeterReading(level: MasterMeter.floor, peak: MasterMeter.floor, demand: MasterMeter.floor)
        }
        return MeterReading(level: channels.map(\.level).max() ?? MasterMeter.floor,
                            peak: channels.map(\.peak).max() ?? MasterMeter.floor,
                            demand: channels.map(\.demand).max() ?? MasterMeter.floor)
    }

    private var meterBar: Rect {
        Rect(x: volumeTrack.minX, y: meterBottom - meterBarHeight, width: volumeTrack.width, height: meterBarHeight)
    }

    private func deskButton(at point: Point) -> Button? {
        deskButtons.first { deskFrame(of: $0).contains(point) }
    }

    private func name(of button: Button) -> String {
        switch button {
        case .play: paused ? String(localized: "Play") : String(localized: "Pause")
        case .back where isChannelLive: LiveTVCopy.channelDown
        case .ahead where isChannelLive: LiveTVCopy.channelUp
        case .back: String(localized: "Skip Back \(skipSeconds.back) s", comment: "Player menu, with the skip distance")
        case .ahead: String(localized: "Skip Ahead \(skipSeconds.ahead) s", comment: "Player menu, with the skip distance")
        case .goLive: Self.goLiveText
        case .mute: muted ? String(localized: "Unmute", comment: "Player button") : String(localized: "Mute", comment: "Player button")
        case .fullscreen: isFullscreen ? String(localized: "Exit Full Screen", comment: "Player button") : String(localized: "Full Screen", comment: "Player menu")
        case .mini: String(localized: "Mini Player", comment: "Player button: keeps playing in a corner while you browse")
        case .control(let control): control.title
        }
    }

    private func shortcut(of button: Button) -> String {
        switch button {
        case .play: KeyName.space
        case .back where isChannelLive: KeyName.pageDown
        case .ahead where isChannelLive: KeyName.pageUp
        case .back: KeyName.left
        case .ahead: KeyName.right
        case .goLive: "G"
        case .mute: "M"
        case .fullscreen: "F"
        case .mini: "P"
        case .control(let control): control.shortcut
        }
    }

    private func symbol(of button: Button) -> Symbol {
        switch button {
        case .play: paused ? "play.fill" : "pause.fill"
        case .back where isChannelLive: "chevron.down"
        case .ahead where isChannelLive: "chevron.up"
        case .back: "gobackward.10"
        case .ahead: "goforward.10"
        case .goLive: "forward.end.fill"
        case .mute: muted || volume <= 0 ? "speaker.slash" : (volume < 50 ? "speaker.wave.2" : "speaker.wave.3")
        case .fullscreen: isFullscreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
        case .mini: "pip"
        case .control(let control): control == .sleep && isSleepTimerSet ? "moon.zzz.fill" : control.symbol
        }
    }

    private func fraction(at point: Point) -> Float {
        min(max((point.x - bar.x) / max(bar.width, 1), 0), 1)
    }

    // MARK: Pointer

    override func pointerMoved(to point: Point) {
        onPointerActivity?(true)
        guard !scrubbing, !draggingVolume else { return }
        if isDesk {
            let inBand = scrubBand.contains(point)
            hoverFraction = inBand ? fraction(at: point) : nil
            setHovered(deskButton(at: point))
            setVolumeHovered(volumeBand.contains(point) || deskFrame(of: .mute).contains(point))
            thicken.set(inBand ? 1 : 0, animation: .timed(duration: 0.12, curve: .easeOut))
            startAnimating()
        } else {
            hoverFraction = point.y > bar.y - Theme.current.metrics.tv(40) && point.x >= bar.x ? fraction(at: point) : nil
        }
        setNeedsDisplay()
    }

    private func setVolumeHovered(_ on: Bool) {
        let target: Float = on || draggingVolume ? 1 : 0
        guard volumeHover.target != target else { return }
        volumeHover.set(target, animation: .timed(duration: 0.12, curve: .easeOut))
        startAnimating()
    }

    private func setHovered(_ button: Button?) {
        guard button != hovered else { return }
        hovered = button
        setNeedsDisplay()
    }

    /// A drag keeps scrubbing (or setting the volume) wherever the pointer goes once it pressed the bar, off the transport
    /// included.
    override func pointerDragged(to point: Point) {
        if draggingVolume {
            setVolume(at: point)
            return
        }
        guard scrubbing else { return }
        scrubFraction = scrubTarget(at: point)
        lastScrubX = point.x
        hoverFraction = scrubFraction
        onScrub?(scrubFraction, .moved)
        setNeedsDisplay()
    }

    /// Where a drag moving to `point` points: with Shift held the knob moves a tenth as far as the pointer, for a precise
    /// spot in a long title; otherwise it follows the pointer and settles on a chapter start it passes within a few points of.
    private func scrubTarget(at point: Point) -> Float {
        if window?.modifiers.contains(.shift) == true {
            return min(max(scrubFraction + (point.x - lastScrubX) / max(bar.width, 1) / 10, 0), 1)
        }
        let target = fraction(at: point)
        guard duration > 0 else { return target }
        let reach = Theme.current.metrics.tv(8) / max(bar.width, 1)
        let snapped = chapterMarks.map { Float($0 / duration) }.filter { abs($0 - target) <= reach }.min { abs($0 - target) < abs($1 - target) }
        return snapped ?? target
    }

    override func pointerExited() {
        hoverFraction = nil
        if !draggingVolume { setVolumeHovered(false) }
        onPointerActivity?(false)
        setHovered(nil)
        if !scrubbing {
            thicken.set(0, animation: .timed(duration: 0.18, curve: .easeOut))
            startAnimating()
        }
        setNeedsDisplay()
    }

    override func pointerPressed(_ button: MouseButton, at point: Point) -> Bool {
        guard button == .primary else { return false }
        onInteractionBegan?()
        if isDesk {
            if let hit = deskButton(at: point) {
                pressed = hit
                setNeedsDisplay()
                return true
            }
            if volumeBand.contains(point) {
                draggingVolume = true
                setVolumeHovered(true)
                setVolume(at: point)
                return true
            }
            if scrubBand.contains(point), live == nil { beginScrub(at: point) }
            return true
        }
        if playButton.insetBy(-8, -8).contains(point) {
            onTogglePause?()
            return true
        }
        if let control = Control.allCases.first(where: { frame(of: $0).insetBy(-6, -6).contains(point) }) {
            onControl?(control, transformToWindow.apply(frame(of: control)))
            return true
        }
        if point.x >= bar.x - 8, live == nil { beginScrub(at: point) }
        return true
    }

    /// Shows the playhead, the time and the preview still at `fraction` while a scan from the d-pad, the triggers or the
    /// wheel moves it, as a drag of the knob shows them; nil ends the scan and gives the bar back to the player.
    func showScan(at fraction: Float?) {
        guard let fraction else {
            guard scrubbing else { return }
            scrubbing = false
            hoverFraction = nil
            setNeedsDisplay()
            return
        }
        scrubbing = true
        scrubFraction = min(max(fraction, 0), 1)
        hoverFraction = scrubFraction
        setNeedsDisplay()
    }

    private func beginScrub(at point: Point) {
        scrubbing = true
        scrubFraction = fraction(at: point)
        lastScrubX = point.x
        hoverFraction = scrubFraction
        onScrub?(scrubFraction, .began)
        setNeedsDisplay()
    }

    override func pointerReleased(_ button: MouseButton, at point: Point, inside: Bool) {
        if draggingVolume {
            draggingVolume = false
            setVolumeHovered(volumeBand.contains(point))
            onInteractionEnded?(bounds.contains(point))
            return
        }
        if let hit = pressed {
            pressed = nil
            setNeedsDisplay()
            onInteractionEnded?(bounds.contains(point))
            if deskButton(at: point) == hit { run(hit) }
            return
        }
        guard scrubbing else {
            onInteractionEnded?(bounds.contains(point))
            return
        }
        scrubbing = false
        onScrub?(scrubFraction, .ended)
        onInteractionEnded?(bounds.contains(point))
        if !scrubBand.contains(point) {
            thicken.set(0, animation: .timed(duration: 0.18, curve: .easeOut))
            startAnimating()
        }
        setNeedsDisplay()
    }

    private func run(_ button: Button) {
        switch button {
        case .play: onTogglePause?()
        case .back where isChannelLive: onZap?(-1)
        case .ahead where isChannelLive: onZap?(1)
        case .back: onSkip?(false)
        case .ahead: onSkip?(true)
        case .goLive: onGoLive?()
        case .mute: onToggleMute?()
        case .fullscreen: onToggleFullscreen?()
        case .mini: onMini?()
        case .control(let control): onControl?(control, transformToWindow.apply(deskFrame(of: button)))
        }
    }

    private func setVolume(at point: Point) {
        let track = volumeTrack
        let fraction = Float(min(max((point.x - track.x) / max(track.width, 1), 0), 1))
        volume = volumeScale.volume(at: fraction).rounded()
        wheelVolume = nil
        volumeSetAt = Window.now()
        onVolume?(volume)
        setNeedsDisplay()
    }

    /// The slider's two ranges: the sound's own level up to half the track, the boost above it.
    private var volumeScale: VolumeScale { VolumeScale(ceiling: maximumVolume) }

    /// Whether the wheel at `point` turns the volume: over the desk's mute button or volume slider. The player decides
    /// where each run of the wheel goes, since one may start on the picture and carry on over the transport it brings up.
    func turnsVolume(at point: Point) -> Bool {
        isDesk && (volumeBand.contains(point) || deskFrame(of: .mute).contains(point))
    }

    /// The controls a message about a change can sit above.
    enum Near {
        case volume, speed, audio, subtitles
    }

    /// Where a message about `near` goes, in this view's points: the volume slider (or the mute button in a window too
    /// narrow for one) or the menu button, on the desk only.
    func toastAnchor(_ near: Near) -> Rect? {
        guard isDesk else { return nil }
        switch near {
        case .volume: return hasVolumeSlider ? volumeTrack : deskFrame(of: .mute)
        case .speed: return deskFrame(of: .control(.speed))
        case .audio: return deskFrame(of: .control(.audio))
        case .subtitles: return deskFrame(of: .control(.subtitles))
        }
    }

    /// Whether the wheel at `point` steps the speed: over the desk's speed button.
    func turnsSpeed(at point: Point) -> Bool {
        isDesk && deskFrame(of: .control(.speed)).contains(point)
    }

    /// Turns the volume by a wheel's notches (5% each) or a touchpad's glide.
    func turnVolume(_ event: ScrollEvent) {
        let step = event.isDiscrete ? Double(-event.notchesY + event.notchesX) * 5 : Double(-event.dy + event.dx) * 0.2
        guard step != 0 else { return }
        let exact = min(max((wheelVolume ?? volume) + step, 0), maximumVolume)
        wheelVolume = exact
        volumeSetAt = Window.now()
        guard exact.rounded() != volume else { return }
        volume = exact.rounded()
        onVolume?(volume)
        setNeedsDisplay()
    }

    static func clock(_ seconds: Double) -> String {
        let total = Int(max(seconds, 0).rounded(.down))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let secs = total % 60
        return hours > 0 ? String(format: "%d:%02d:%02d", hours, minutes, secs) : String(format: "%d:%02d", minutes, secs)
    }

    // MARK: Drawing

    override func draw(_ context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        guard let scale = window?.scale else { return }
        if isDesk {
            GlassStyle.frostedSheet(in: bounds, radius: metrics.radiusL, scale: scale, dark: true, veil: 0.62, context: &context)
            drawDesk(label: GlassStyle.label(tone: 0), scale: scale, context: &context)
            return
        }
        if tone.update(context, rect: bounds) { startAnimating() }
        GlassStyle.capsule(in: bounds, radius: metrics.radiusL, light: Point(x: bounds.midX, y: bounds.minY - bounds.height), floating: true,
                           tone: tone.value, context: &context)
        let label = GlassStyle.label(tone: tone.value)
        let firstControl = Control.allCases.map(frame(of:)).map(\.minX).min() ?? frame.width
        let shownTitle = live.map { [$0.channel, $0.title].joined(separator: "  ·  ") } ?? title
        let titleLayout = TextLayout(shownTitle, font: theme.type.headline, maxWidth: firstControl - metrics.tv(72), maxLines: 1, scale: scale)
        let titleOrigin = Point(x: metrics.tv(48), y: metrics.tv(28))
        context.text(titleLayout, at: titleOrigin,
                     color: GlassStyle.label(tone: labelTone(.title, over: Rect(origin: titleOrigin, size: titleLayout.size), context)))
        if let live {
            drawLiveCouchDetail(live, below: titleOrigin.y + titleLayout.size.height, maxWidth: firstControl - metrics.tv(72), scale: scale, context: &context)
        }
        drawControls(context: &context)
        let symbol: Symbol = paused ? "play.fill" : "pause.fill"
        let play = playButton
        context.symbol(symbol, in: play.insetBy(play.width * 0.22, play.height * 0.22), color: GlassStyle.label(tone: labelTone(.play, over: play, context)))
        drawBar(label: label, scale: scale, context: &context)
    }

    /// The desk's layout: the title, the band with its times, and the row of buttons with the volume slider.
    private func drawDesk(label: Color, scale: Float, context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        let titleWidth = isCompact ? deskTopRowX - deskInset - metrics.tv(24) : frame.width - deskInset * 2
        if let live {
            drawLiveHeader(live, label: label, scale: scale, context: &context)
        } else if titleWidth >= metrics.tv(80) {
            let titleLayout = TextLayout(title, font: theme.type.headline, maxWidth: titleWidth, maxLines: 1, scale: scale)
            let titleOrigin = isCompact
                ? Point(x: deskInset, y: (deskTopRowMidY - titleLayout.size.height / 2).rounded())
                : Point(x: deskInset, y: metrics.tv(40))
            context.text(titleLayout, at: titleOrigin, color: label)
        }
        let accent = theme.palette.accent
        for button in deskButtons {
            let rect = deskFrame(of: button)
            if button == .goLive {
                drawGoLive(in: rect, scale: scale, context: &context)
                continue
            }
            if hovered == button || pressed == button {
                context.fill(rect, radius: rect.height / 2, color: label.withAlpha(pressed == button ? 0.24 : 0.14))
            }
            let lit = (button == .control(.sleep) && isSleepTimerSet) || (button == .control(.speed) && isSpeedChanged)
            let inset = button == .play ? rect.width * 0.28 : rect.width * 0.29
            context.symbol(symbol(of: button), in: rect.insetBy(inset, inset), color: lit ? accent : label)
        }
        if hasVolumeSlider { drawVolume(label: label, context: &context) }
        if isMeterShown { drawMeter(label: label, context: &context) }
        drawBar(label: label, scale: scale, context: &context)
    }

    /// The volume slider: the level filled in white up to 100% and in the accent past it (Volume Boost), a tick at 100%
    /// when the slider goes further, a knob that grows under the pointer, and the level named beside it, also in a bubble
    /// over the knob while it is dragged.
    private func drawVolume(label: Color, context: inout DrawContext) {
        let theme = Theme.current
        let metrics = theme.metrics
        guard let scale = window?.scale else { return }
        let track = volumeTrack
        let level = volumeScale.fraction(of: volume)
        let unity = volumeScale.unity
        context.fill(track, radius: track.height / 2, color: label.withAlpha(0.22))
        let filled = max(track.width * level, track.height)
        let base = muted ? label.withAlpha(0.35) : label
        context.fill(Rect(x: track.x, y: track.y, width: min(filled, track.width * unity), height: track.height), radius: track.height / 2, color: base)
        if level > unity {
            let start = track.x + track.width * unity
            context.fill(Rect(x: start - track.height / 2, y: track.y, width: track.x + filled - start + track.height / 2, height: track.height),
                         radius: track.height / 2, color: muted ? theme.palette.accent.withAlpha(0.35) : theme.palette.accent)
        }
        if maximumVolume > 100 {
            let x = track.x + track.width * unity
            context.fill(Rect(x: x - 0.5, y: track.y - metrics.tv(6), width: 1, height: track.height + metrics.tv(12)), color: label.withAlpha(0.5))
        }
        let knob = metrics.tv(24) + metrics.tv(10) * volumeHover.value
        let knobX = track.x + track.width * level
        context.fill(Rect(x: knobX - knob / 2, y: track.midY - knob / 2, width: knob, height: knob), radius: knob / 2,
                     color: muted ? Color.white.withAlpha(0.6) : .white)
        let boosted = volume > 100 && !muted
        let text = TextLayout(volumeText, font: theme.type.control, maxLines: 1, scale: scale)
        context.text(text, at: Point(x: track.maxX + metrics.tv(28), y: (track.midY - text.size.height / 2).rounded()),
                     color: boosted ? theme.palette.accent : label.withAlpha(muted ? 0.6 : 0.9))
        guard draggingVolume else { return }
        let bubble = Rect(x: (knobX - text.size.width / 2 - metrics.tv(16)).rounded(), y: (track.minY - metrics.tv(30) - text.size.height - metrics.tv(12)).rounded(),
                          width: text.size.width + metrics.tv(32), height: text.size.height + metrics.tv(12))
        context.fill(bubble, radius: bubble.height / 2, color: Color.black.withSRGBAlpha(0.75))
        context.text(text, at: Point(x: bubble.x + metrics.tv(16), y: bubble.y + metrics.tv(6)), color: .white)
    }

    /// The master meter above the volume slider: one bar for the loudest values across the master bus's channels, its
    /// peak held inside it, and the orange demand Volume Boost's limiter holds back. It is decorative: drawn here rather
    /// than as a view, with no hit area, tooltip or accessible value of its own.
    private func drawMeter(label: Color, context: inout DrawContext) {
        drawMeterBar(meterBar, reading: meterReading, label: label, accent: Theme.current.palette.accent, context: &context)
    }

    /// One bar: the baseline under it, then the level in white, then the peak hold and the demand over it.
    private func drawMeterBar(_ bar: Rect, reading: MeterReading, label: Color, accent: Color, context: inout DrawContext) {
        let radius = bar.height / 2
        let baseline = Theme.current.metrics.tv(1)
        context.fill(Rect(x: bar.minX, y: bar.maxY - baseline, width: bar.width, height: baseline), color: label.withAlpha(0.12))
        let fill = MasterMeter.fraction(reading.level)
        if fill > 0 {
            let width = bar.width * fill
            context.fill(Rect(x: bar.minX, y: bar.minY, width: width, height: bar.height), radius: radius,
                         color: label.withAlpha(0.85))
        }
        drawMeterClip(reading.level, in: bar, radius: radius, context: &context)
        drawMeterPeak(reading, in: bar, label: label, context: &context)
        drawMeterDemand(reading.demand, in: bar, radius: radius, accent: accent, context: &context)
    }

    /// The part of the level past digital full scale, in red: samples there have nowhere to go in the sound output and are
    /// flattened, so this is the one state the bar calls a fault. Volume Boost's limiter holds the bus below it, so only a
    /// file whose own samples pass full scale, played without the boost, ever reaches it.
    private func drawMeterClip(_ level: Float, in bar: Rect, radius: Float, context: inout DrawContext) {
        let clip = MasterMeter.fraction(MasterMeter.clip)
        let fill = MasterMeter.fraction(level)
        guard fill > clip else { return }
        let start = bar.minX + bar.width * clip
        let end = bar.minX + bar.width * fill
        let red = Theme.current.palette.destructive
        context.fill(Rect(x: start, y: bar.minY, width: end - start, height: bar.height), radius: radius, color: red)
        context.fill(Rect(x: start, y: bar.minY, width: radius, height: bar.height), color: red)
    }

    /// The peak hold: a line inside the bar where the last peak stands, drawn only once it clears the bar by enough to
    /// read as a peak rather than as the bar's own edge, and in red when that peak passed full scale, so a clip is still
    /// on screen after the sound has left it.
    private func drawMeterPeak(_ reading: MeterReading, in bar: Rect, label: Color, context: inout DrawContext) {
        guard reading.peak > reading.level + 1.5 else { return }
        let width = Theme.current.metrics.tv(3)
        let x = bar.minX + bar.width * MasterMeter.fraction(reading.peak) - width / 2
        let color = reading.peak > MasterMeter.clip ? Theme.current.palette.destructive : label.withAlpha(0.5)
        context.fill(Rect(x: min(max(x, bar.minX), bar.maxX - width), y: bar.minY, width: width, height: bar.height),
                     radius: width / 2, color: color)
    }

    /// What Volume Boost asked for beyond the limiter's ceiling: a solid segment from the ceiling to the demand, drawn
    /// over the fill and only when there is at least a point of it to see. Its left edge is square and laps the fill's
    /// rounded nose by its own radius, so the bar continues into it without a dark pinch; only the far end is rounded.
    private func drawMeterDemand(_ demand: Float, in bar: Rect, radius: Float, accent: Color, context: inout DrawContext) {
        guard maximumVolume > 100 else { return }
        let ceiling = bar.minX + bar.width * MasterMeter.fraction(MasterMeter.ceiling)
        let end = bar.minX + bar.width * MasterMeter.fraction(demand)
        guard end - ceiling >= 1 else { return }
        let start = ceiling - radius
        context.fill(Rect(x: start, y: bar.minY, width: end - start, height: bar.height), radius: radius, color: accent)
        context.fill(Rect(x: start, y: bar.minY, width: radius, height: bar.height), color: accent)
    }

    /// The tone of `label` at `rect`, read from the picture under it, beside the glass's own.
    func labelTone(_ label: Label, over rect: Rect, _ context: DrawContext) -> Float {
        var each = labelTones[label] ?? GlassTone()
        if each.update(context, rect: rect, on: tone) { startAnimating() }
        labelTones[label] = each
        return each.value
    }

    /// The couch's menu buttons; a set sleep timer or a changed speed lights its button in the accent.
    private func drawControls(context: inout DrawContext) {
        let accent = Theme.current.palette.accent
        for control in Control.allCases {
            let button = frame(of: control)
            let lit = (control == .sleep && isSleepTimerSet) || (control == .speed && isSpeedChanged)
            let symbol: Symbol = control == .sleep && isSleepTimerSet ? "moon.zzz.fill" : control.symbol
            let label = GlassStyle.label(tone: labelTone(.button(.control(control)), over: button, context))
            context.symbol(symbol, in: button.insetBy(button.width * 0.22, button.height * 0.22), color: lit ? accent : label)
        }
    }

    private func drawBar(label: Color, scale: Float, context: inout DrawContext) {
        if let live {
            drawLiveBar(live, label: label, scale: scale, context: &context)
            return
        }
        let theme = Theme.current
        let metrics = theme.metrics
        let track = bar
        let timeFont = isDesk ? theme.type.control : theme.type.caption1
        context.fill(track, radius: track.height / 2, color: label.withAlpha(0.22))
        if duration > 0 {
            let bufferedEnd = min((position + buffered) / duration, 1)
            context.fill(Rect(x: track.x, y: track.y, width: track.width * Float(bufferedEnd), height: track.height), radius: track.height / 2,
                         color: label.withAlpha(0.18))
            let played = scrubbing ? scrubFraction : Float(min(max(position / duration, 0), 1))
            context.fill(Rect(x: track.x, y: track.y, width: max(track.width * played, track.height), height: track.height), radius: track.height / 2,
                         color: theme.palette.accent)
            for mark in chapterMarks where mark > 0 && mark < duration {
                let x = track.x + track.width * Float(mark / duration)
                context.fill(Rect(x: x - metrics.tv(2), y: track.y, width: metrics.tv(4), height: track.height), color: Color.shade(0.55))
            }
            let knob = isDesk ? metrics.tv(26) + metrics.tv(14) * thicken.value : metrics.tv(22)
            context.fill(Rect(x: track.x + track.width * played - knob / 2, y: track.midY - knob / 2, width: knob, height: knob), radius: knob / 2,
                         color: .white)
            if let hoverFraction {
                let time = Double(hoverFraction) * duration
                let text = [chapterTitle?(time), Self.clock(time)].compactMap { $0 }.joined(separator: " · ")
                let preview = TextLayout(text, font: isDesk ? theme.type.callout : theme.type.caption1, scale: scale)
                let anchor = track.x + track.width * hoverFraction
                let tick = metrics.tv(4)
                context.fill(Rect(x: (anchor - tick / 2).rounded(), y: track.y - metrics.tv(6), width: tick, height: track.height + metrics.tv(12)),
                             radius: tick / 2, color: label.withAlpha(0.85))
                if let texture = still?(time) {
                    drawStill(texture, caption: preview, centeredAt: anchor, context: &context)
                } else {
                    let origin = Point(x: min(max(anchor - preview.size.width / 2, track.x), track.maxX - preview.size.width),
                                       y: track.y - preview.size.height - metrics.tv(14))
                    context.text(preview, at: origin, color: isDesk ? label : GlassStyle.label(tone: labelTone(.preview, over: Rect(origin: origin, size: preview.size), context)))
                }
            }
        }
        let shown = scrubbing ? Double(scrubFraction) * duration : position
        let elapsed = TextLayout(Self.clock(shown), font: timeFont, scale: scale)
        let remaining = TextLayout("-" + Self.clock(max(duration - shown, 0)), font: timeFont, scale: scale)
        let elapsedOrigin: Point
        let remainingOrigin: Point
        if isDesk {
            elapsedOrigin = Point(x: deskInset, y: (track.midY - elapsed.size.height / 2).rounded())
            remainingOrigin = Point(x: frame.width - deskInset - remaining.size.width, y: (track.midY - remaining.size.height / 2).rounded())
        } else {
            elapsedOrigin = Point(x: track.x, y: track.maxY + metrics.tv(8))
            remainingOrigin = Point(x: track.maxX - remaining.size.width, y: track.maxY + metrics.tv(8))
        }
        let timeColor = { (tone: Float) in self.isDesk ? label : GlassStyle.secondaryLabel(tone: tone) }
        context.text(elapsed, at: elapsedOrigin, color: timeColor(labelTone(.elapsed, over: Rect(origin: elapsedOrigin, size: elapsed.size), context)))
        context.text(remaining, at: remainingOrigin, color: timeColor(labelTone(.remaining, over: Rect(origin: remainingOrigin, size: remaining.size), context)))
        if buffering {
            let note = TextLayout(String(localized: "Buffering…"), font: theme.type.caption1, scale: scale)
            let origin = isDesk
                ? Point(x: track.midX - note.size.width / 2, y: track.maxY + metrics.tv(12))
                : Point(x: track.midX - note.size.width / 2, y: track.maxY + metrics.tv(8))
            context.text(note, at: origin, color: GlassStyle.secondaryLabel(tone: labelTone(.buffering, over: Rect(origin: origin, size: note.size), context)))
        }
    }

    /// The preview still as a card floating above the glass over where the pointer is, kept inside the transport's width,
    /// with the time and chapter there on a dark pill at its foot.
    private func drawStill(_ texture: Texture, caption: TextLayout, centeredAt anchor: Float, context: inout DrawContext) {
        let metrics = Theme.current.metrics
        let width = metrics.tv(scrubbing ? 620 : 440)
        let height = (width * Float(texture.height) / Float(max(texture.width, 1))).rounded()
        let inset = metrics.tv(24)
        let x = min(max(anchor - width / 2, inset), bounds.width - inset - width).rounded()
        let card = Rect(x: x, y: (-metrics.tv(20) - height).rounded(), width: width, height: height)
        context.shadow(card, radius: metrics.radiusS, blur: metrics.tv(28), offsetY: metrics.tv(10), opacity: 0.5)
        context.image(texture, in: card, radius: metrics.radiusS)
        context.stroke(card, radius: metrics.radiusS, width: 1, color: Color.white.withAlpha(0.22))
        let pillHeight = caption.size.height + metrics.tv(12)
        let pillWidth = min(caption.size.width + metrics.tv(28), card.width - metrics.tv(16))
        let pill = Rect(x: (card.midX - pillWidth / 2).rounded(), y: (card.maxY - metrics.tv(10) - pillHeight).rounded(), width: pillWidth, height: pillHeight)
        context.fill(pill, radius: pillHeight / 2, color: Color.black.withAlpha(0.6))
        context.text(caption, at: Point(x: (pill.midX - caption.size.width / 2).rounded(), y: (pill.midY - caption.size.height / 2).rounded()), color: .white)
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        var moving = tone.advance(dt)
        moving = thicken.advance(dt) || moving
        moving = volumeHover.advance(dt) || moving
        for (label, var each) in labelTones {
            moving = each.advance(dt) || moving
            labelTones[label] = each
        }
        if isMeterShown, paused || alpha > 0.01 {
            meter.isPaused = paused
            let live = meter.advance(dt: dt, levels: audioLevels?())
            moving = live || (paused && !meter.isSilent) || moving
        }
        setNeedsDisplay()
        return moving
    }
}
