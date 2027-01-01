import Foundation

/// How tall a card's artwork is for its width, read from what the artwork is instead of assuming a poster: films, shows, seasons
/// and collections have 2:3 posters, episodes and extras 16:9 stills, playlists and music square covers, and a video Plex has no
/// poster for (an Other Videos library, a home movie no agent matched) a frame Plex grabbed from the file, so its thumbnail has
/// the shape of the video itself. These are guesses; the shapes of images measured as they load outrank them.
package enum ArtworkAspect {
    package static let poster = 1.5
    package static let still = 9.0 / 16.0
    package static let square = 1.0

    /// One card of a grid: the image it shows and the shape its kind of item has, the guess until the image itself is measured.
    package struct Sample: Sendable {
        package let path: String?
        package let guess: Double

        package init(path: String?, guess: Double) {
            self.path = path
            self.guess = guess
        }
    }

    /// The flattest and tallest shapes a grid is laid out in, so a malformed size cannot make a sliver or a tower of a card.
    private static let range = 0.4...1.8

    /// How many of a grid's first cards decide its shape. The rest follow them, so a library keeps the shape it opened in however
    /// far it is scrolled, and deciding costs the same for fifty titles as for fifty thousand.
    package static let deciding = 120

    /// How much of the leading shape's share another shape must have to keep the grid it already has: a library of mixed
    /// artwork whose two commonest shapes are about even would otherwise change back and forth as its pictures load.
    private static let loyalty = 0.6

    /// How many of a grid's cards need a measured shape before only measurements count.
    private static let measuredQuorum = 4

    /// The shape of `path` drawn for `item`: the item's own thumb or composite has the item's shape, and a parent's or
    /// grandparent's thumb (the show's poster on an episode) is a poster.
    package static func of(_ item: PlexMetadata, path: String?) -> Double {
        guard let path, path == item.thumb || path == item.composite else { return poster }
        return own(item)
    }

    /// The shape most of `aspects` share, so a grid of mixed artwork is laid out in the shape it mostly shows. Shapes within a
    /// hundredth count as one (1280×720 and 1920×1080 frames); a tie goes to the shape seen first, and no artwork is a poster.
    /// `current` is the shape the grid has now, kept while it is still common enough (`loyalty`).
    package static func dominant(_ aspects: some Sequence<Double>, keeping current: Double? = nil) -> Double {
        var counts: [Int: (count: Int, aspect: Double)] = [:]
        var order: [Int] = []
        for aspect in aspects {
            let key = Int((aspect * 100).rounded())
            if counts[key] == nil { order.append(key) }
            counts[key, default: (0, aspect)].count += 1
        }
        var best: (count: Int, aspect: Double)?
        for key in order {
            guard let entry = counts[key], entry.count > best?.count ?? 0 else { continue }
            best = entry
        }
        if let current, let kept = counts[Int((current * 100).rounded())], Double(kept.count) >= Double(best?.count ?? 0) * loyalty {
            return current
        }
        return best.map { min(max($0.aspect, range.lowerBound), range.upperBound) } ?? poster
    }

    /// The grid's shape from what is known of its cards' artwork. A shape measured from the image itself (`measured`, remembered
    /// from any earlier load) outranks the guess read from what the item is, and once a few cards (or every card of a short grid)
    /// are measured only measurements count: a library whose items have no posters, only frames Plex grabbed from the files, lays
    /// out at the frames' shape whatever kind of item they are, and a library with posters stays a poster grid. Until then each
    /// card counts its measurement or its guess.
    /// `current`, the shape a grid already on screen has, is kept unless another is clearly commoner.
    package static func dominant(_ samples: [Sample], measured: (String) -> Double?, keeping current: Double? = nil) -> Double {
        let shapes = samples.map { sample in (measured: sample.path.flatMap(measured).map(snapped), guess: snapped(sample.guess)) }
        let measuredShapes = shapes.compactMap(\.measured)
        if !measuredShapes.isEmpty, measuredShapes.count >= min(measuredQuorum, samples.count) {
            return dominant(measuredShapes, keeping: current)
        }
        return dominant(shapes.map { $0.measured ?? $0.guess }, keeping: current)
    }

    /// A shape moved onto the standard one it is within cropping distance of (a 27×40 poster is a poster, a 1.85:1 frame a 16:9
    /// still), so a grid of measured images lays out exactly like one of guessed shapes.
    package static func snapped(_ aspect: Double) -> Double {
        [poster, still, square].first { abs(aspect - $0) <= $0 * snapTolerance } ?? aspect
    }

    /// How far a shape may be from a standard one to count as it, as a fraction of the standard shape.
    private static let snapTolerance = 0.1

    private static func own(_ item: PlexMetadata) -> Double {
        switch item.mediaType {
        case "playlist", "artist", "album", "track", "photoalbum":
            return square
        case "photo":
            return frame(of: item) ?? square
        case "episode", "clip":
            return item.hasFrameArtwork ? frame(of: item) ?? still : still
        case "movie":
            return item.hasFrameArtwork ? frame(of: item) ?? still : poster
        default:
            return poster
        }
    }

    /// The video's or picture's own shape, from the first media's pixel size.
    private static func frame(of item: PlexMetadata) -> Double? {
        guard let width = item.Media?.first?.width, let height = item.Media?.first?.height, width > 0, height > 0 else { return nil }
        return Double(height) / Double(width)
    }
}

extension PlexMetadata {
    /// Whether the server most likely drew the item's artwork from a frame of its file: items of a library without a metadata agent
    /// (Plex's Personal Media agent, new or legacy), items an agent never matched (`local://`) and Jellyfin's and Emby's home videos,
    /// unless a poster sits beside the file, which the measured image then shows.
    package var hasFrameArtwork: Bool {
        guard let guid else { return false }
        return guid.hasPrefix("tv.plex.agents.none://") || guid.hasPrefix("com.plexapp.agents.none://") || guid.hasPrefix("local://")
            || guid.hasPrefix("jellyfin://video/") || guid.hasPrefix("emby://video/")
    }
}
