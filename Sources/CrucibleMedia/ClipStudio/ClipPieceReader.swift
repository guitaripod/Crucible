import CrucibleCore
import Foundation

/// Reads the pieces of a stretch of a title one after another, each with the header that belongs in front of it.
///
/// A Plex server and a download list every piece there is. Jellyfin's list grows while the pieces are made, and Emby starts over at a
/// piece that is asked for before it is made, with a header that says where (`ClipStream.Pieces`). What either of those two says of time
/// is the title's own, so their pieces need nothing added to it.
struct ClipPieceReader: Sendable {
    struct Piece: Sendable {
        let number: Int
        let data: Data
        let header: Data
        let opening: PieceOpening
        /// Nil for data without a picture in it.
        let start: PieceStart?
        /// Where the list says the piece begins.
        let listed: Double
        let length: Double
    }

    private static let patience = Duration.seconds(30)
    private static let pause = Duration.milliseconds(200)
    /// How long Emby is given to get ahead once it has started over, since it does so again for every piece it is asked for too early.
    private static let headStart = Duration.milliseconds(250)

    private(set) var list: ClipPlaylist
    /// What is added to the time of a stream that does not know where in the title it began.
    let shift: Double
    private let pieces: ClipStream.Pieces
    private let address: URL
    private let headers: [String: String]
    private let headerURL: URL
    private var header: Header?
    private var index: Int

    /// The pieces `list`, which lies at `address`, names from `moment` on. `clipEnd` is where the clip ends at the earliest, for a stream that
    /// says nothing of its place.
    init(_ list: ClipPlaylist, at address: URL, headers: [String: String] = [:], pieces: ClipStream.Pieces = .listed, from moment: Double,
         clipEnd: Double, isDownload: Bool = false, playerStart: Double) async throws {
        guard let name = list.opening, let headerURL = URL(string: name, relativeTo: address)?.absoluteURL else { throw ClipSourceError.olderDownload }
        self.list = list
        self.address = address
        self.headers = headers
        self.pieces = pieces
        self.headerURL = headerURL
        if pieces == .restarting {
            (shift, index) = (0, list.index(at: moment))
            return
        }
        let header = try Header(try await Self.bytes(headerURL, headers: headers), isPlaced: pieces == .growing)
        self.header = header
        let linesUpItself = header.opening.linesUpItself && pieces == .listed
        shift = linesUpItself && !isDownload ? PieceClock.start(ofUnplaced: list.length, playerStart: playerStart, clipEnd: clipEnd) : 0
        switch pieces {
        case .growing: index = 0
        default: index = linesUpItself ? 0 : list.index(at: moment - shift)
        }
        if isDownload { index = max(index - 1, 0) }
    }

    /// The pieces of `stream`, whose address gave `answer`: the picture's own list, or one that says where that is.
    init(_ stream: ClipStream, answering answer: String, from moment: Double, clipEnd: Double, playerStart: Double) async throws {
        var (text, address) = (answer, stream.url)
        if !answer.contains("#EXTINF:") {
            guard let name = ClipPlaylist.pictureList(in: answer), let pictures = URL(string: name, relativeTo: stream.url)?.absoluteURL else { throw ClipSourceError.unreadable }
            address = pictures
            text = String(decoding: try await Self.bytes(pictures, headers: stream.headers), as: UTF8.self)
        }
        if stream.pieces == .restarting { text = CutPlaylist.withoutLast(text) }
        try await self.init(ClipPlaylist(text), at: address, headers: stream.headers, pieces: stream.pieces, from: moment, clipEnd: clipEnd, playerStart: playerStart)
    }

    /// What the clock of a stream reads at the title's first moment, from the first of its pieces.
    func lead(of first: PieceStart, listed: Double) -> Double {
        pieces == .listed ? PieceClock.lead(first: first.picture, listed: listed, beginsMidway: list.beginsMidway) : 0
    }

    /// The next piece, once the server has made it; nil after the last.
    mutating func next() async throws -> Piece? {
        try await waitForList()
        guard index < list.pieces.count else { return nil }
        let listed = list.pieces[index]
        guard let url = URL(string: listed.name, relativeTo: address)?.absoluteURL else { throw ClipSourceError.unreadable }
        let data = try await Self.bytes(url, headers: headers)
        if pieces == .restarting { try await readHeaderAgain() }
        guard let header else { throw ClipSourceError.unreadable }
        index += 1
        let start = header.start(of: data)
        return Piece(
            number: index, data: data, header: header.read, opening: header.opening, start: start, listed: listed.start,
            length: pieces == .listed ? listed.length : start.map(\.length) ?? listed.length
        )
    }

    /// Reads a list that grows again until it has the next piece or is complete.
    private mutating func waitForList() async throws {
        guard pieces == .growing else { return }
        let started = ContinuousClock.now
        while index >= list.pieces.count, !list.isComplete {
            guard ContinuousClock.now - started < Self.patience else { throw ClipSourceError.unreadable }
            try await Task.sleep(for: Self.pause)
            list = ClipPlaylist(String(decoding: try await Self.bytes(address, headers: headers), as: UTF8.self))
        }
    }

    private mutating func readHeaderAgain() async throws {
        let written = try await Self.bytes(headerURL, headers: headers)
        guard written != header?.written else { return }
        header = try Header(written, isPlaced: true)
        try await Task.sleep(for: Self.headStart)
    }

    /// What stands in front of a piece: as the server wrote it, and as AVFoundation gets it.
    private struct Header: Sendable {
        let written: Data
        let read: Data
        let opening: PieceOpening
        /// Where the header says its tracks belong on the title, when that is for this reader to go by and not for AVFoundation.
        let places: PieceOpening?

        init(_ written: Data, isPlaced: Bool) throws {
            self.written = written
            read = isPlaced ? PieceOpening.withoutEdits(written) : written
            guard let opening = PieceOpening(read) else { throw ClipSourceError.unreadable }
            self.opening = opening
            places = isPlaced ? PieceOpening(written) : nil
        }

        func start(of piece: Data) -> PieceStart? {
            let start = PieceStart(piece, opening: opening)
            return places.flatMap { start?.placed(by: $0) } ?? start
        }
    }

    static func bytes(_ url: URL, headers: [String: String]) async throws -> Data {
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 60)
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let (data, response) = try await HTTPSession.current.data(for: request)
        guard let status = (response as? HTTPURLResponse)?.statusCode, (200...299).contains(status) else { throw ClipSourceError.unreadable }
        return data
    }
}

/// The file the pieces under one header are joined in as they come.
final class ClipJoint {
    let header: Data
    let times: PieceTimes
    let file: URL
    private let writer: FileHandle

    init(header: Data, times: PieceTimes, at file: URL) throws {
        self.header = header
        self.times = times
        self.file = file
        try header.write(to: file)
        writer = try FileHandle(forWritingTo: file)
        try writer.seekToEnd()
    }

    func add(_ data: Data) throws { try writer.write(contentsOf: data) }

    func settle() throws { try? writer.synchronize() }

    func close() { try? writer.close() }
}
