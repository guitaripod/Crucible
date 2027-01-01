import Foundation

/// When the key pictures of an MP4 file are shown, in seconds, read from the file's index alone. The index lies at either end of a file
/// that may hold many gigabytes, so it is gone through by its headers, a stretch at a time.
package struct KeyPictures {
    /// Reads at most so many bytes of the file from a place in it.
    package typealias Reader = @Sendable (_ place: Int64, _ count: Int) async throws -> Data

    private struct Box {
        let name: String
        let inside: Range<Int64>
    }

    /// How much is read at once: most indexes say all that is wanted in one or two such stretches.
    private static let stretch = 1 << 16
    private static let mostBoxes = 256
    /// More than the longest film has; a file that claims more is not read on.
    private static let mostEntries = 4_000_000

    private let read: Reader
    private var start: Int64 = 0
    private var bytes: [UInt8] = []

    /// Nil for a file without a list of them: one of another kind, one written in fragments, or one in which every picture is a key picture.
    package static func times(_ read: @escaping Reader) async throws -> [Double]? {
        var file = KeyPictures(read: read)
        guard let index = try await file.box("moov", in: 0..<Int64.max) else { return nil }
        for track in try await file.boxes(in: index) where track.name == "trak" {
            guard let media = try await file.box("mdia", in: track.inside), try await file.isPicture(media) else { continue }
            return try await file.times(in: media)
        }
        return nil
    }

    private init(read: @escaping Reader) { self.read = read }

    private mutating func isPicture(_ media: Range<Int64>) async throws -> Bool {
        guard let handler = try await box("hdlr", in: media) else { return false }
        return try await name(at: handler.lowerBound + 8) == "vide"
    }

    private mutating func times(in media: Range<Int64>) async throws -> [Double]? {
        guard let header = try await box("mdhd", in: media),
              let table = try await box("stbl", in: media, through: ["minf"]),
              let keys = try await box("stss", in: table), let lengths = try await box("stts", in: table) else { return nil }
        let isLong = try await number(at: header.lowerBound) >> 24 == 1
        let perSecond = Double(try await number(at: header.lowerBound + (isLong ? 20 : 12)))
        guard perSecond > 0 else { return nil }
        let runs = try await numbers(of: lengths, each: 2)
        var times: [Double] = []
        var (run, first, began) = (0, 1, 0)
        for key in try await numbers(of: keys, each: 1).map(Int.init) {
            while run + 1 < runs.count, key >= first + Int(runs[run]) {
                began += Int(runs[run]) * Int(runs[run + 1])
                first += Int(runs[run])
                run += 2
            }
            guard run + 1 < runs.count, key >= first else { return nil }
            times.append(Double(began + (key - first) * Int(runs[run + 1])) / perSecond)
        }
        return times.isEmpty ? nil : times
    }

    /// The entries of a table that says how many there are, `each` numbers long.
    private mutating func numbers(of table: Range<Int64>, each: Int) async throws -> [UInt32] {
        let count = Int(try await number(at: table.lowerBound + 4)) * each
        guard count <= Self.mostEntries, table.lowerBound + 8 + Int64(count) * 4 <= table.upperBound else { return [] }
        try await load(table.lowerBound + 8, count * 4)
        return (0..<count).compactMap { value(at: table.lowerBound + 8 + Int64($0) * 4) }
    }

    private mutating func box(_ name: String, in parent: Range<Int64>, through way: [String] = []) async throws -> Range<Int64>? {
        var parent = parent
        for step in way {
            guard let next = try await boxes(in: parent, upTo: step).last, next.name == step else { return nil }
            parent = next.inside
        }
        guard let found = try await boxes(in: parent, upTo: name).last, found.name == name else { return nil }
        return found.inside
    }

    /// The boxes that lie in `parent` one after another, as far as the first of the name `last`.
    private mutating func boxes(in parent: Range<Int64>, upTo last: String? = nil) async throws -> [Box] {
        var found: [Box] = []
        var place = parent.lowerBound
        while place < parent.upperBound - 8, found.count < Self.mostBoxes {
            try await load(place, 16)
            guard let short = value(at: place), let name = name(here: place + 4) else { break }
            var (size, header) = (Int64(short), Int64(8))
            if short == 1, let high = value(at: place + 8), let low = value(at: place + 12) { (size, header) = (Int64(high) << 32 | Int64(low), 16) }
            if short == 0 { size = parent.upperBound - place }
            guard size >= header, size <= parent.upperBound - place else { break }
            found.append(Box(name: name, inside: (place + header)..<(place + size)))
            if name == last { break }
            place += size
        }
        return found
    }

    private mutating func number(at place: Int64) async throws -> UInt32 {
        try await load(place, 4)
        return value(at: place) ?? 0
    }

    private mutating func name(at place: Int64) async throws -> String? {
        try await load(place, 4)
        return name(here: place)
    }

    private func value(at place: Int64) -> UInt32? {
        let at = Int(place - start)
        guard place >= start, at + 4 <= bytes.count else { return nil }
        return bytes[at..<(at + 4)].reduce(0) { $0 << 8 | UInt32($1) }
    }

    private func name(here place: Int64) -> String? {
        value(at: place).flatMap { String(bytes: [UInt8($0 >> 24), UInt8($0 >> 16 & 255), UInt8($0 >> 8 & 255), UInt8($0 & 255)], encoding: .isoLatin1) }
    }

    private mutating func load(_ place: Int64, _ count: Int) async throws {
        guard place < start || place + Int64(count) > start + Int64(bytes.count) else { return }
        bytes = [UInt8](try await read(place, max(count, Self.stretch)))
        start = place
    }
}
