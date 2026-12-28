import Foundation

/// How far back a converted stream has been made on the server, and when to have more of it made.
///
/// A Plex server converts from the place playback started, so nothing lies before a resume point. It makes a place before that
/// when the player asks for one, by starting its converter again there; a run of clicks back would start it again for every few
/// seconds. One request well before the first of them has the server make the whole stretch in one go, in less than a second for a
/// stream it only repackages, and the clicks that follow find it there.
package struct BackRunway: Sendable, Equatable {
    /// How far before a target the stretch begins, in seconds.
    package static let length = 60.0
    /// How near to the edge of what is made a target may come before more is asked for.
    package static let margin = 25.0

    /// How long a seek waits for the stretch before it goes on without it.
    package static let patience: Duration = .seconds(2)

    /// The earliest place the server has made, on the item's timeline.
    package private(set) var madeFrom: Double

    package init(madeFrom: Double) {
        self.madeFrom = madeFrom
    }

    /// Where the server should start again for a viewer going back to `target`, or nil when it has enough before it. While a stretch
    /// `isBeingMade` only a target before it is worth starting again for: the server drops what it is making each time.
    package mutating func extend(for target: Double, isBeingMade: Bool = false) -> Double? {
        guard madeFrom > 0, target - (isBeingMade ? 0 : Self.margin) < madeFrom else { return nil }
        madeFrom = max(0, target - Self.length)
        return madeFrom
    }
}

/// The segments of an HLS media playlist and where each begins on the playlist's timeline.
package struct SegmentTimeline: Sendable, Equatable {
    package let starts: [Double]
    package let addresses: [String]

    /// Nil for a text that lists no segments.
    package init?(playlist: String) {
        var starts: [Double] = []
        var addresses: [String] = []
        var clock = 0.0
        var duration: Double?
        for line in playlist.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("#EXTINF:") {
                duration = Double(line.dropFirst(8).prefix { $0 != "," })
            } else if !line.hasPrefix("#"), let length = duration {
                starts.append(clock)
                addresses.append(String(line))
                clock += length
                duration = nil
            }
        }
        guard !starts.isEmpty else { return nil }
        self.starts = starts
        self.addresses = addresses
    }

    /// The address of the segment that shows `seconds`.
    package func address(at seconds: Double) -> String {
        addresses[max(0, (starts.firstIndex { $0 > seconds } ?? starts.count) - 1)]
    }
}
