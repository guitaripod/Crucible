import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// A title's own file, downloaded as it lies on the server instead of converted on the way: its picture as it was made, every sound track
/// and every subtitle. The server only hands it out.
///
/// It is fetched and kept in pieces of its bytes, so a download that was interrupted goes on with the piece it had come to. Nothing puts
/// them together at the end, which would take the room twice: whoever reads the file reads it through `stretches(of:)`.
package struct DownloadedFile: Codable, Sendable {
    /// Some of one piece's bytes, in the piece's own count.
    package struct Stretch: Equatable, Sendable {
        package let piece: String
        package let bytes: Range<Int64>

        package init(piece: String, bytes: Range<Int64>) {
            self.piece = piece
            self.bytes = bytes
        }
    }

    /// The name this record goes by, next to the pieces.
    package static let recordName = "file.json"
    /// What the name of every such file begins with.
    package static let stem = "film."

    private static let pieceSizes: ClosedRange<Int64> = (4 << 20)...(64 << 20)
    private static let usualPieces: Int64 = 200

    /// The file's name on this device, which ends as its kind of file does.
    package let name: String
    package private(set) var bytes: Int64
    package let media: PlexMedia
    package let chapters: [PlexChapter]
    /// Whether the engine opens it (`OriginalFiles`), since the system's player does not play it or would not offer all of its tracks.
    package let isOpenedHere: Bool
    private var pieceBytes: Int64

    /// Nil where `media` has to be converted: it is over `ceiling`, lies in several files, or nothing here plays it as it is.
    package init?(_ media: PlexMedia, of title: PlexMetadata, from kind: ServerKind?, ceiling: Int?, capabilities: PlaybackCapabilities) {
        guard media.isWithin(ceiling), let parts = media.Part, parts.count == 1, let part = parts.first, let size = part.size, size > 0 else { return nil }
        let isPlain = StreamResolver.systemPlays(media, capabilities: capabilities)
        guard isPlain || OriginalFiles.takes(media, from: kind, capabilities: capabilities) else { return nil }
        self.media = media
        bytes = size
        chapters = ChapterList.playable(title.Chapter ?? [])
        isOpenedHere = !isPlain || Self.hidesTracks(part) && OriginalFiles.reads(media, capabilities: capabilities)
        name = Self.stem + (media.containerName.flatMap { $0.allSatisfy { $0.isLetter || $0.isNumber } ? $0 : nil } ?? "mkv")
        pieceBytes = Self.pieceBytes(of: size)
    }

    private static func pieceBytes(of size: Int64) -> Int64 {
        min(max(size / usualPieces, pieceSizes.lowerBound), pieceSizes.upperBound)
    }

    /// Whether the system's player would leave a track of `part` out, which the server's converter otherwise gives: a second sound track or
    /// a subtitle of a kind it does not show.
    private static func hidesTracks(_ part: PlexPart) -> Bool {
        let streams = part.Stream ?? []
        return streams.count { $0.streamType == 2 } > 1 || streams.contains { $0.streamType == 3 && !StreamResolver.isFileTrack($0) }
    }

    /// Asks the server in `book` for the file's first byte: its answer says how long the file is.
    package func lengthRequest(in book: ServerAddressBook) -> URLRequest? {
        source.flatMap { book.file($0) }.map { url in
            var request = URLRequest(url: url)
            request.setValue("bytes=0-0", forHTTPHeaderField: "Range")
            return request
        }
    }

    /// This file as long as the server says it is in its answer to `lengthRequest(in:)`, as what its library has on a size can be older than
    /// the file. Nil where the server does not hand out parts of files, which a download is made of.
    package func measured(status: Int, contentRange: String?) -> DownloadedFile? {
        guard status == 206, let length = contentRange?.split(separator: "/").last.flatMap({ Int64($0) }), length > 0 else { return nil }
        var file = self
        file.bytes = length
        file.pieceBytes = Self.pieceBytes(of: length)
        return file
    }

    /// Whether `version` is still this file, as far as the server's library knows.
    package func isOf(_ version: PlexMedia) -> Bool {
        version.Part?.first.map { $0.key == source && $0.size == media.Part?.first?.size } ?? false
    }

    /// Whether what is here of this file can be gone on with to have `file`.
    package func goesOn(as file: DownloadedFile) -> Bool { isOf(file.media) && bytes == file.bytes }

    private var source: String? { media.Part?.first?.key }

    private var pieceCount: Int64 { (bytes + pieceBytes - 1) / pieceBytes }

    private var subtitlesBeside: [PlexStream] {
        (media.Part?.first?.Stream ?? []).filter { $0.streamType == 3 && $0.key != nil && $0.id != nil }
    }

    /// Everything to fetch, by the name it is kept under: the subtitles that lie beside the film, then the film's pieces in order.
    package var names: [String] {
        subtitlesBeside.compactMap(Self.name(ofSubtitle:)) + (0..<pieceCount).map { "\(name).\($0)" }
    }

    /// The name a subtitle in a file of its own is kept under.
    package static func name(ofSubtitle stream: PlexStream) -> String? {
        guard stream.key != nil, let id = stream.id else { return nil }
        return "subtitle-\(id).\(stream.format ?? stream.codec ?? "srt")"
    }

    /// Whether the film plays without the file of that `name`, so a server that does not give it stops nothing.
    package static func isSpare(_ name: String) -> Bool { name.hasPrefix("subtitle-") }

    /// What to ask the server in `book` for to get the file of that `name`.
    package func request(for name: String, in book: ServerAddressBook) -> URLRequest? {
        if let subtitle = subtitlesBeside.first(where: { Self.name(ofSubtitle: $0) == name }) {
            return subtitle.key.flatMap { book.file($0) }.map { URLRequest(url: $0) }
        }
        guard let bytes = self.bytes(ofPiece: name), let url = source.flatMap({ book.file($0) }) else { return nil }
        var request = URLRequest(url: url)
        request.setValue("bytes=\(bytes.lowerBound)-\(bytes.upperBound - 1)", forHTTPHeaderField: "Range")
        return request
    }

    private func bytes(ofPiece name: String) -> Range<Int64>? {
        guard name.hasPrefix(self.name + "."), let number = Int64(name.dropFirst(self.name.count + 1)), (0..<pieceCount).contains(number) else { return nil }
        return number * pieceBytes..<min((number + 1) * pieceBytes, bytes)
    }

    /// Whether `size` bytes with this `status` are what `request` asked for. A server that does not know parts of files sends the whole.
    package static func isAnswer(_ size: Int64, status: Int, to request: URLRequest?) -> Bool {
        guard let range = request?.value(forHTTPHeaderField: "Range") else { return (200...299).contains(status) && size > 0 }
        let ends = range.drop { $0 != "=" }.dropFirst().split(separator: "-").compactMap { Int64($0) }
        return status == 206 && ends.count == 2 && size == ends[1] - ends[0] + 1
    }

    /// Where `range` of the file lies in its pieces, in order.
    package func stretches(of range: Range<Int64>) -> [Stretch] {
        let range = range.clamped(to: 0..<bytes)
        guard !range.isEmpty else { return [] }
        return (range.lowerBound / pieceBytes...(range.upperBound - 1) / pieceBytes).map { number in
            let start = number * pieceBytes
            return Stretch(piece: "\(name).\(number)", bytes: max(range.lowerBound - start, 0)..<min(range.upperBound - start, pieceBytes))
        }
    }
}
