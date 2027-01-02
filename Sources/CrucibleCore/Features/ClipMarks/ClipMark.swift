import Foundation

/// A moment somebody wants a clip of, put down on a device that cannot make one, such as an Apple TV.
package struct ClipMark: Hashable, Identifiable, Sendable {
    package let ratingKey: String
    /// How far into the title it is, to a tenth of a second.
    package let seconds: Double
    /// When it was put down, in seconds since 1970.
    package let made: Int

    package init(ratingKey: String, seconds: Double, made: Int = Int(Date().timeIntervalSince1970)) {
        self.ratingKey = ratingKey
        self.seconds = (max(seconds, 0) * 10).rounded() / 10
        self.made = made
    }

    package var id: String { "\(ratingKey)@\(seconds)" }
}

/// The moments a person has marked, as the summary of a playlist of theirs on the server carries them: a sentence for whoever opens
/// the playlist in another app, then one word for each. A title stands there as its own server names it, since another device may have
/// that server in another seat.
package struct ClipMarkList: Equatable, Sendable {
    package private(set) var marks: [ClipMark]

    private static let sign = "crucible-clips:"
    package static let most = 40
    package static let lifetime = 90 * 86_400
    /// Two presses this close together are one moment.
    private static let apart = 3.0

    package init(marks: [ClipMark] = []) { self.marks = marks }

    /// The list `summary` carries on the server in `seat`; nil for a playlist that is none of Crucible's.
    package init?(summary: String?, on seat: ServerSeat = .first) {
        guard let summary, let start = summary.range(of: Self.sign) else { return nil }
        marks = summary[start.upperBound...].split(whereSeparator: \.isWhitespace).compactMap { Self.mark($0, on: seat) }
    }

    package init?(playlist: PlexMetadata) {
        self.init(summary: playlist.summary, on: .of(playlist.id))
    }

    private static func mark(_ word: Substring, on seat: ServerSeat) -> ClipMark? {
        let parts = word.split(separator: "@")
        guard parts.count == 3, !parts[0].isEmpty, parts[0].allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber) }),
              let seconds = Double(parts[1]), seconds.isFinite, let made = Int(parts[2]) else { return nil }
        return ClipMark(ratingKey: seat.marked(id: String(parts[0])), seconds: seconds, made: made)
    }

    package var summary: String {
        let words = marks.map { "\(ServerSeat.bare($0.ratingKey))@\($0.seconds)@\($0.made)" }
        return "\(ClipMarkCopy.playlistSummary)\n\n" + ([Self.sign] + words).joined(separator: " ")
    }

    /// Puts `mark` first, in place of one at the same moment, and lets go of what is too old or too much.
    package mutating func add(_ mark: ClipMark) {
        marks.removeAll { ($0.ratingKey == mark.ratingKey && abs($0.seconds - mark.seconds) < Self.apart) || mark.made - $0.made > Self.lifetime }
        marks.insert(mark, at: 0)
        marks = Array(marks.prefix(Self.most))
    }

    package mutating func remove(_ id: ClipMark.ID) { marks.removeAll { $0.id == id } }

    package func holds(_ ratingKey: String) -> Bool { marks.contains { $0.ratingKey == ratingKey } }
}

/// A marked moment with the title it is in.
package struct WaitingClip: Identifiable, Sendable {
    package let mark: ClipMark
    package let item: PlexMetadata

    package init(mark: ClipMark, item: PlexMetadata) {
        self.mark = mark
        self.item = item
    }

    package var id: String { mark.id }

    /// The name of the film, or of the show an episode is of.
    package var title: String { item.showName ?? item.title }

    /// The episode and the moment, or the moment alone.
    package var detail: String {
        [item.showName == nil ? nil : Formatters.episodeCode(item.seasonNumber, item.episodeNumber), ClipMarkCopy.clock(mark.seconds)]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    /// The frame at the moment, for a title the server keeps preview thumbnails of one by one.
    package var still: String? {
        ScrubStills.part(of: item.Media?.first).flatMap { $0.Stills == nil ? ScrubStills.path(in: $0.stillsPath, second: Int(mark.seconds)) : nil }
    }

    /// The title's own picture.
    package var artwork: String? { (item.showName == nil ? item.art : item.thumb) ?? item.art ?? item.thumb }
}
