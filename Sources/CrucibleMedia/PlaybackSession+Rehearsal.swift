#if DEBUG
import AVFoundation
import CrucibleCore
import Foundation
import MidgarCore

extension PlaybackSession {
    /// Clicks a side of the remote as a walk asks (`back*6@0.17`: which side, how often, seconds apart) through `click`, and logs where
    /// the playhead stood once the picture ran on, where the clicks should have put it, and how long after the last one that was.
    /// False when `script` does not read or nothing plays.
    package func rehearseClicks(_ script: String, click: @escaping @MainActor (SkipRule.Direction) -> Void) -> Bool {
        let parts = script.split(whereSeparator: { "*@".contains($0) }).map(String.init)
        guard parts.count == 3, let count = Int(parts[1]), let gap = Double(parts[2]), let start = absolutePosition else { return false }
        let direction: SkipRule.Direction = parts[0] == "forward" ? .forward : .back
        let step = Double(direction == .forward ? Preferences.skipForwardSeconds : -Preferences.skipBackSeconds)
        Task {
            for index in 0..<count {
                if index > 0 { try? await Task.sleep(for: .seconds(gap)) }
                click(direction)
            }
            await logLanding(expected: start + step * Double(count), clicks: count)
        }
        return true
    }

    /// Waits for the picture to run where the clicks put it: the old place may play on until the server has the new one.
    private func logLanding(expected: Double, clicks: Int) async {
        let began = ContinuousClock.now
        var last = -1.0
        var moving = 0
        while began.duration(to: .now) < .seconds(8), moving < 4 {
            try? await Task.sleep(for: .milliseconds(10))
            let clock = (player?.currentTime().seconds ?? -1) + streamOffset
            let runs = player?.timeControlStatus == .playing && clock > last && clock - last < 0.1
            moving = runs && abs(clock - expected) < 3 ? moving + 1 : 0
            last = clock
        }
        let waited = Int(began.duration(to: .now).seconds * 1000)
        MidgarLog.notice("Clicks clicks=\(clicks) expected=\(Int(expected)) landed=\(Int(absolutePosition ?? -1)) after=\(waited) ms", category: .playback)
        try? await Task.sleep(for: .seconds(1.5))
        MidgarLog.notice("Clicks a moment later at=\(Int(absolutePosition ?? -1)) clock=\(Int(player?.currentTime().seconds ?? -1))", category: .playback)
    }
}
#endif
