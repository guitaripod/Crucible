import Foundation

/// A server's or a download's playlist, read for the pieces that hold a stretch of the title.
package struct ClipPlaylist: Equatable, Sendable {
    package struct Piece: Equatable, Sendable {
        package let name: String
        /// Where the list says the piece begins, which a stream copied from its file keeps to within its keyframes.
        package let start: Double
        package let length: Double
    }

    /// What every piece needs in front of it. A list without one is made of MPEG-TS, which nothing here can open.
    package let opening: String?
    package let pieces: [Piece]
    /// Whether the server began making the stream somewhere in the title rather than at its start.
    package let beginsMidway: Bool

    package init(_ text: String) {
        var opening: String?
        var pieces: [Piece] = []
        var midway = false
        var clock = 0.0
        var length = 0.0
        for line in Self.lines(text) {
            if line.hasPrefix("#EXTINF:") {
                length = Double(line.dropFirst(8).prefix { $0 != "," }) ?? 0
            } else if line.hasPrefix("#EXT-X-MAP:") {
                opening = Self.address(in: line)
            } else if line.hasPrefix("#EXT-X-START:") {
                midway = true
            } else if !line.hasPrefix("#") {
                pieces.append(Piece(name: line, start: clock, length: length))
                clock += length
                length = 0
            }
        }
        self.opening = opening
        self.pieces = pieces
        beginsMidway = midway
    }

    /// How long all of it lasts.
    package var length: Double { pieces.last.map { $0.start + $0.length } ?? 0 }

    /// The first piece to read for what happens at `seconds`.
    package func index(at seconds: Double) -> Int {
        pieces.lastIndex { $0.start <= seconds } ?? 0
    }

    /// The picture's own list in a master list, which may also be one already.
    package static func pictureList(in master: String) -> String? {
        lines(master).first { !$0.hasPrefix("#") }
    }

    package static func subtitleList(in master: String) -> String? {
        lines(master).first { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=SUBTITLES") }.flatMap(address)
    }

    private static func lines(_ text: String) -> [String] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }

    private static func address(in line: String) -> String? {
        line.range(of: "URI=\"").map { String(line[$0.upperBound...].prefix { $0 != "\"" }) }
    }
}

/// What the head of an MP4 cut in pieces says of its tracks.
package struct PieceOpening: Equatable, Sendable {
    package struct Track: Equatable, Sendable {
        package let number: UInt32
        package let isPicture: Bool
        package let timescale: Double
    }

    package let tracks: [Track]
    /// Whether the file says itself how its tracks line up (an edit list), which Plex's never does.
    package let linesUpItself: Bool

    package var picture: Track? { tracks.first(where: \.isPicture) }
    package var sound: Track? { tracks.first { !$0.isPicture } }

    package init?(_ data: Data) {
        var tracks: [Track] = []
        var linesUp = false
        for movie in MP4Box.all("moov", in: data) {
            for track in movie.children(named: "trak") {
                linesUp = linesUp || track.children(named: "edts").isEmpty == false
                guard let header = track.children(named: "tkhd").first, let media = track.children(named: "mdia").first,
                      let clock = media.children(named: "mdhd").first, let handler = media.children(named: "hdlr").first,
                      let number = header.word(header.byte(0) == 1 ? 20 : 12), let timescale = clock.word(clock.byte(0) == 1 ? 20 : 12), timescale > 0,
                      let kind = handler.text(8, count: 4), kind == "vide" || kind == "soun" else { continue }
                tracks.append(Track(number: number, isPicture: kind == "vide", timescale: Double(timescale)))
            }
        }
        guard tracks.contains(where: \.isPicture) else { return nil }
        self.tracks = tracks
        linesUpItself = linesUp
    }
}

/// When a piece's tracks begin, in seconds on the stream's own clock.
package struct PieceStart: Equatable, Sendable {
    /// When the first frame is due, read from the time it is decoded at: Plex writes no edit list and so shifts every frame by as
    /// long as its frames are reordered, which is `reordering`.
    package let picture: Double
    package let reordering: Double
    package let sound: Double?

    package init?(_ data: Data, opening: PieceOpening) {
        var picture: Double?
        var reordering = 0.0
        var sound: Double?
        for fragment in MP4Box.all("moof", in: data).prefix(1) {
            for run in fragment.children(named: "traf") {
                guard let number = run.children(named: "tfhd").first?.word(4), let track = opening.tracks.first(where: { $0.number == number }),
                      let clock = run.children(named: "tfdt").first, let ticks = clock.byte(0) == 1 ? clock.long(4) : clock.word(4).map(UInt64.init) else { continue }
                if track.isPicture {
                    picture = Double(ticks) / track.timescale
                    reordering = Double(Self.firstDelay(run.children(named: "trun").first)) / track.timescale
                } else if sound == nil {
                    sound = Double(ticks) / track.timescale
                }
            }
        }
        guard let picture else { return nil }
        self.picture = picture
        self.reordering = reordering
        self.sound = sound
    }

    /// How long after it is decoded the first frame of a run is shown.
    private static func firstDelay(_ run: MP4Box?) -> Int32 {
        guard let run, let flags = run.word(0), flags & 0x800 != 0 else { return 0 }
        var offset = 8
        for flag: UInt32 in [0x1, 0x4, 0x100, 0x200, 0x400] where flags & flag != 0 { offset += 4 }
        return run.word(offset).map { Int32(bitPattern: $0) } ?? 0
    }
}

/// Places a stream's pieces on the title. Plex starts the clock of every stream it makes at ten seconds.
package enum PieceClock {
    package static let plexLead = 10.0

    /// What the stream's clock reads at the title's first moment, from when `first`, the piece the list puts at `listed`, begins.
    package static func lead(first: Double, listed: Double, beginsMidway: Bool) -> Double {
        beginsMidway || first - listed >= plexLead / 2 ? plexLead : 0
    }

    /// Where a stream that says nothing of its place, as the demo's `length` seconds of footage does, is taken to begin: where the player
    /// has it, or, when a clip that ends at `end` lies outside that, so that the footage ends with the clip.
    package static func start(ofUnplaced length: Double, playerStart: Double, clipEnd end: Double) -> Double {
        playerStart + 1 <= end && end <= playerStart + length + 1 ? playerStart : max(end - length, 0)
    }
}

/// One box of an MP4 file, which is a length, a four-letter name and what it holds.
struct MP4Box {
    let name: String
    private let data: Data
    private let body: Range<Int>

    static func all(_ name: String, in data: Data) -> [MP4Box] {
        boxes(in: data, range: data.startIndex..<data.endIndex).filter { $0.name == name }
    }

    func children(named name: String) -> [MP4Box] {
        Self.boxes(in: data, range: body).filter { $0.name == name }
    }

    func byte(_ offset: Int) -> UInt8 {
        body.lowerBound + offset < body.upperBound ? data[body.lowerBound + offset] : 0
    }

    func word(_ offset: Int) -> UInt32? { Self.word(data, body.lowerBound + offset, before: body.upperBound) }

    func long(_ offset: Int) -> UInt64? {
        guard let high = word(offset), let low = word(offset + 4) else { return nil }
        return UInt64(high) << 32 | UInt64(low)
    }

    func text(_ offset: Int, count: Int) -> String? {
        let start = body.lowerBound + offset
        guard start + count <= body.upperBound else { return nil }
        return String(data: data[start..<start + count], encoding: .ascii)
    }

    private static func boxes(in data: Data, range: Range<Int>) -> [MP4Box] {
        var boxes: [MP4Box] = []
        var offset = range.lowerBound
        while let size = word(data, offset, before: range.upperBound), let name = String(data: data[(offset + 4)..<min(offset + 8, range.upperBound)], encoding: .isoLatin1) {
            var header = 8
            var length = Int(size)
            if size == 1 {
                guard let high = word(data, offset + 8, before: range.upperBound), let low = word(data, offset + 12, before: range.upperBound), high == 0 else { break }
                header = 16
                length = Int(low)
            } else if size == 0 {
                length = range.upperBound - offset
            }
            guard length >= header, offset + length <= range.upperBound else { break }
            boxes.append(MP4Box(name: name, data: data, body: offset + header..<offset + length))
            offset += length
        }
        return boxes
    }

    private static func word(_ data: Data, _ offset: Int, before end: Int) -> UInt32? {
        guard offset >= data.startIndex, offset + 4 <= end else { return nil }
        return data[offset..<offset + 4].reduce(0) { $0 << 8 | UInt32($1) }
    }
}
