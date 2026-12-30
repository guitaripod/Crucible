import Foundation

/// A poster or background as a file to keep or send: the bytes the server or the agent has, untouched.
package struct ArtworkOriginal: Sendable {
    package enum Format: String, Sendable {
        case jpeg = "jpg"
        case png
        case webp
        case heic

        package var typeIdentifier: String {
            switch self {
            case .jpeg: "public.jpeg"
            case .png: "public.png"
            case .webp: "org.webmproject.webp"
            case .heic: "public.heic"
            }
        }

        /// What `data` is, told by how it begins, since a server may name any picture a JPEG; nil for what is no picture.
        init?(_ data: Data) {
            let head = [UInt8](data.prefix(12))
            if head.starts(with: [0xFF, 0xD8, 0xFF]) {
                self = .jpeg
            } else if head.starts(with: [0x89, 0x50, 0x4E, 0x47]) {
                self = .png
            } else if head.count == 12, head[0..<4].elementsEqual("RIFF".utf8), head[8..<12].elementsEqual("WEBP".utf8) {
                self = .webp
            } else if head.count == 12, head[4..<8].elementsEqual("ftyp".utf8), ["heic", "heix", "mif1"].contains(where: { head[8..<12].elementsEqual($0.utf8) }) {
                self = .heic
            } else {
                return nil
            }
        }
    }

    package let data: Data
    package let format: Format

    package init(data: Data) throws {
        guard let format = Format(data) else { throw APIError.decodingError("not a picture") }
        self.data = data
        self.format = format
    }

    /// Where the file of `choice` is. A picture the server keeps under a name of its own (`upload://`, `metadata://`) is
    /// asked for through its title.
    static func address(of choice: PlexArtworkChoice, ratingKey: String) -> String? {
        guard let path = choice.fullPath, !path.isEmpty else { return nil }
        if path.hasPrefix("/") || path.lowercased().hasPrefix("http://") || path.lowercased().hasPrefix("https://") { return path }
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        return path.addingPercentEncoding(withAllowedCharacters: plain).map { "/library/metadata/\(ratingKey)/file?url=\($0)" }
    }

    /// "Pokémon Background 3.jpg": what a file is called where it lands, with nothing a file system reads as a folder.
    package func fileName(title: String, place: ArtworkPlace, number: Int) -> String {
        let words = "\(title) \(place.title) \(number)".components(separatedBy: CharacterSet(charactersIn: "/\\:").union(.controlCharacters))
        let name = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ". "))
        return "\(name.prefix(80)).\(format.rawValue)"
    }
}
