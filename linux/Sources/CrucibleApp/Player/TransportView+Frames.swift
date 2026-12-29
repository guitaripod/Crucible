import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

extension TransportView {
    var playButton: Rect {
        if isDesk { return deskFrame(of: .play) }
        let metrics = Theme.current.metrics
        let side = metrics.tv(64)
        return Rect(x: metrics.tv(48), y: bar.midY - side / 2, width: side, height: side)
    }

    var deskInset: Float { Theme.current.metrics.tv(56) }
    var deskStart: Float { deskInset - Theme.current.metrics.tv(22) }
    var deskGap: Float { Theme.current.metrics.tv(12) }
    var deskBarMidY: Float { Theme.current.metrics.tv(146) + (isCompact ? Theme.current.metrics.tv(60) : 0) + liveHeaderExtra }

    /// The room a live channel's header takes beyond a title's one line: the channel above what airs, and the episode
    /// and what airs next below it.
    var liveHeaderExtra: Float { live == nil ? 0 : Theme.current.metrics.tv(isDesk ? 96 : 52) }

    var isBehindLive: Bool { live != nil && behindLive > Self.liveSlack }

    /// The band a press or hover scrubs in: the track's row from end to end, tall enough to hit without aiming.
    var scrubBand: Rect {
        let metrics = Theme.current.metrics
        let track = bar
        return Rect(x: track.minX - metrics.tv(16), y: deskBarMidY - metrics.tv(46), width: track.width + metrics.tv(32), height: metrics.tv(92))
    }

    /// Room for the longest time either end of the desk's track shows, so the track does not shift as the digits change.
    var clockWidth: Float {
        let sample = live != nil ? Self.liveTime(Date(timeIntervalSince1970: 82_800)) + "0" : (duration >= 3600 ? "-00:00:00" : "-00:00")
        return (TextLayout(sample, font: Theme.current.type.control, scale: window?.scale ?? 1).size.width + 2).rounded(.up)
    }

    var deskButtonSide: Float { Theme.current.metrics.tv(116) }
    var deskRowMidY: Float { frame.height - Theme.current.metrics.tv(34) - Theme.current.metrics.tv(66) }

    /// Whether the window is too narrow for the desk's one row, so the menus, Mini Player and Full Screen move to a row
    /// of their own above the bar, beside the title, and the row below keeps the transport and the volume.
    var isCompact: Bool { isCompact(width: frame.width) }

    func isCompact(width: Float) -> Bool { width < deskOneRowWidth }

    /// The width the desk's one row needs: the transport buttons, the gap after them, then the menus and the row's end.
    var deskOneRowWidth: Float {
        let metrics = Theme.current.metrics
        let side = deskButtonSide
        let gap = deskGap
        let transportEnd = deskStart + side * 3 + gap * 2 + metrics.tv(132) + metrics.tv(44)
        let menus = side * 8 + gap * 7 + metrics.tv(40) + deskStart
        return transportEnd + metrics.tv(40) + menus
    }

    /// The menus, Mini Player and Full Screen, left to right, in the compact layout's own row.
    var deskTopOrder: [Button] {
        [.control(.audio), .control(.subtitles), .control(.speed), .control(.sleep), .control(.eyeComfort), .control(.info), .mini, .fullscreen]
    }

    var deskTopRowMidY: Float { Theme.current.metrics.tv(70) }

    /// The compact row's button side: the desk's own while the row and the title both fit, smaller as the window narrows
    /// so the title keeps its room, and never below 40 on the tvOS canvas.
    var deskTopSide: Float {
        let metrics = Theme.current.metrics
        let room = frame.width - deskInset * 2 - deskGap * Float(deskTopOrder.count - 1) - metrics.tv(240)
        return min(deskButtonSide, max(metrics.tv(40), (room / Float(deskTopOrder.count)).rounded(.down)))
    }

    /// Where the leftmost button of the compact row sits, for the title to end before it.
    var deskTopRowX: Float {
        frame.width - deskInset - Float(deskTopOrder.count) * (deskTopSide + deskGap) + deskGap
    }

    /// Where a button of the compact row sits: right-aligned above the bar.
    func deskTopFrame(of button: Button) -> Rect {
        let side = deskTopSide
        let gap = deskGap
        let index = Float(deskTopOrder.firstIndex(of: button) ?? 0)
        let x = frame.width - deskInset - (Float(deskTopOrder.count) - index) * (side + gap) + gap
        return Rect(x: x, y: deskTopRowMidY - side / 2, width: side, height: side)
    }

    /// Where each button of the desk's row sits: back, play, ahead and mute from the start, the menus, Mini Player and
    /// Full Screen from the end, or in the compact layout's row above the bar.
    func deskFrame(of button: Button) -> Rect {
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
    var goLiveFrame: Rect {
        guard isBehindLive, let scale = window?.scale else { return .zero }
        let metrics = Theme.current.metrics
        let text = TextLayout(Self.goLiveText, font: Theme.current.type.control, maxLines: 1, scale: scale)
        let width = text.size.width + metrics.tv(96)
        let height = metrics.tv(72)
        let midY = isCompact ? deskTopRowMidY + metrics.tv(96) : metrics.tv(40) + metrics.tv(48)
        return Rect(x: frame.width - deskInset - width, y: midY - height / 2, width: width, height: height)
    }

    static let goLiveText = String(localized: "Go Live", comment: "Player button: jump back to what airs now on a live channel after a pause or a seek back")

    /// Where a button at the end of the desk's one row sits.
    func deskEndFrame(of button: Button) -> Rect {
        let metrics = Theme.current.metrics
        let side = deskButtonSide
        let gap = deskGap
        func at(_ x: Float) -> Rect { Rect(x: x, y: deskRowMidY - side / 2, width: side, height: side) }
        switch button {
        case .fullscreen: return at(frame.width - deskStart - side)
        case .mini: return at(frame.width - deskStart - side * 2 - gap)
        case .control(let control):
            let order: [Control] = [.info, .eyeComfort, .sleep, .speed, .subtitles, .audio]
            let index = Float(order.firstIndex(of: control) ?? 0)
            return at(frame.width - deskStart - side * (index + 3) - gap * (index + 2) - metrics.tv(40))
        default: return at(deskStart)
        }
    }

    var deskButtons: [Button] {
        [.back, .play, .ahead, .mute, .mini, .fullscreen] + Control.allCases.map { .control($0) } + (isBehindLive ? [.goLive] : [])
    }

    /// Where the volume slider must stop: at the menus on a wide window, at the transport's own end in the compact
    /// layout, whose menus are above the bar.
    var volumeLimit: Float {
        isCompact ? frame.width - deskInset : deskFrame(of: .control(.audio)).minX - Theme.current.metrics.tv(48)
    }

    /// The volume slider beside the mute button, as wide as the room before the menu buttons allows (none in a narrow
    /// window), and the wider band that takes presses and the wheel, never over a button. The track takes that room rather
    /// than a fixed share of the row: it runs to 300%, and the longer it is the finer a drag or a wheel notch sets it,
    /// which is what a viewer reaches for when a quiet film needs more of the boost. The limit only stops an ultrawide
    /// window turning it into a ruler.
    var volumeTrack: Rect {
        let metrics = Theme.current.metrics
        let mute = deskFrame(of: .mute)
        let room = volumeLimit - (mute.maxX + metrics.tv(14)) - volumeLabelRoom
        let width = min(metrics.tv(1100), room)
        let height = metrics.tv(12) + metrics.tv(8) * volumeHover.value
        return Rect(x: mute.maxX + metrics.tv(14), y: deskRowMidY - height / 2, width: width >= metrics.tv(90) ? width : 0, height: height)
    }

    /// Room after the slider for its level ("85%", "150%", "Muted").
    var volumeLabelRoom: Float { Theme.current.metrics.tv(150) }

    /// The level the slider names: muted, or the volume in percent.
    var volumeText: String {
        muted ? String(localized: "Muted", comment: "Player: the sound is muted") : "\(Int(volume.rounded()))%"
    }

    var hasVolumeSlider: Bool { volumeTrack.width > 0 }

    /// Whether the desk draws its master meter above the volume slider: the row has the room, and the player meters a bus
    /// it decodes rather than one a receiver decodes from a bitstream.
    var isMeterShown: Bool { isDesk && hasVolumeSlider && showsMasterMeter }

    /// The volume band, widened around the track, takes the wheel and a press anywhere over the slider.
    var volumeBand: Rect {
        guard hasVolumeSlider else { return .zero }
        let metrics = Theme.current.metrics
        let band = volumeTrack.insetBy(-metrics.tv(18), -metrics.tv(44))
        let start = deskFrame(of: .mute).maxX + 1
        return Rect(x: max(band.minX, start), y: band.minY, width: band.maxX - max(band.minX, start), height: band.height)
    }

    // MARK: Master meter

    /// One bar's values, in dBFS.
    struct MeterReading {
        var level: Float
        var peak: Float
        var demand: Float
    }

    var meterBarHeight: Float { Theme.current.metrics.tv(10) }

    /// The meter's bottom edge, far enough above the slider's resting track that the two read as an instrument over a
    /// control rather than one pair: fixed against the row's middle, which does not move while the slider thickens under
    /// the pointer, so the meter never bobs as the pointer crosses the slider.
    var meterBottom: Float {
        let metrics = Theme.current.metrics
        return volumeTrack.midY - metrics.tv(12) / 2 - metrics.tv(16)
    }

    /// The master bus's loudest values, one bar for all its channels.
    var meterReading: MeterReading {
        let channels = meter.channels
        guard !channels.isEmpty else {
            return MeterReading(level: MasterMeter.floor, peak: MasterMeter.floor, demand: MasterMeter.floor)
        }
        return MeterReading(level: channels.map(\.level).max() ?? MasterMeter.floor,
                            peak: channels.map(\.peak).max() ?? MasterMeter.floor,
                            demand: channels.map(\.demand).max() ?? MasterMeter.floor)
    }

    var meterBar: Rect {
        Rect(x: volumeTrack.minX, y: meterBottom - meterBarHeight, width: volumeTrack.width, height: meterBarHeight)
    }
}
