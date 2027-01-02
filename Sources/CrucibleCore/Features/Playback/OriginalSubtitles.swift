import Foundation

/// Which of a file's subtitles each line of the system player's own subtitle menu is. The engine lists text before pictures there, and
/// puts the one in the language asked for first.
package struct OriginalSubtitleMenu: Sendable, Equatable {
    package struct Line: Sendable {
        /// The engine's number for the subtitle; a line of the menu has none.
        package let id: Int?
        package let language: String?
        package let name: String

        package init(id: Int? = nil, language: String?, name: String) {
            self.id = id
            self.language = language
            self.name = name
        }
    }

    private let tracks: [Int?]

    package init(lines: [Line], text: [Line], pictures: [Line]) {
        var left = text
        tracks = lines.enumerated().map { place, line in
            let picture = place - (lines.count - pictures.count)
            if picture >= 0 { return pictures[picture].id }
            let spoken = left.indices.filter { left[$0].language == line.language }
            guard let found = spoken.first(where: { left[$0].name == line.name }) ?? spoken.first else { return nil }
            return left.remove(at: found).id
        }
    }

    /// The line of the menu that `track` is.
    package func place(of track: Int) -> Int? { tracks.firstIndex(of: track) }

    package func track(at place: Int) -> Int? { tracks.indices.contains(place) ? tracks[place] : nil }
}

/// The picture a disc drew its subtitles on: as wide as the film and often taller, since a film's black bars are usually cut away.
package enum DiscCanvas {
    /// Where something at `place`, in parts of the canvas, belongs in parts of the film's own picture. What stood in a black bar comes out
    /// above 0 or below 1.
    package static func place(_ place: CGRect, on canvas: CGSize, over film: CGSize) -> CGRect {
        guard canvas.width > 0, canvas.height > 0, film.width > 0, film.height > 0 else { return place }
        let height = canvas.height * film.width / canvas.width / film.height
        return CGRect(x: place.minX, y: (1 - height) / 2 + place.minY * height, width: place.width, height: place.height * height)
    }

    /// The whole of a film of which `shown` is on the screen: the same where all of it is, and reaching past it where the film was made to
    /// fill a screen of another shape.
    package static func whole(_ film: CGSize, showing shown: CGRect) -> CGRect {
        guard film.width > 0, film.height > 0, shown.width > 0, shown.height > 0 else { return shown }
        let scale = max(shown.width / film.width, shown.height / film.height)
        let (wider, taller) = (film.width * scale - shown.width, film.height * scale - shown.height)
        return max(wider, taller) < 2 ? shown : shown.insetBy(dx: -wider / 2, dy: -taller / 2)
    }

    /// `frame` moved as little as it takes to stand inside `room`, when it is not larger than that.
    package static func kept(_ frame: CGRect, in room: CGRect) -> CGRect {
        var frame = frame
        frame.origin.y = max(room.minY, min(frame.minY, room.maxY - frame.height))
        frame.origin.x = max(room.minX, min(frame.minX, room.maxX - frame.width))
        return frame
    }
}
