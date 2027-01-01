import Foundation

/// Finds the copies of one title a server lists as separate items: the same film matched twice, or, in a library without an
/// agent, the same video kept as an `.avi` and its `.mp4` remux or in two folders. Copies share a matched guid, or else a
/// title, a year when both have one and a running time within two seconds (half a percent for long ones), so two different
/// videos that only share a name stay apart. The copy shown is the one that plays best: the larger picture, then a
/// container every client plays directly, then the higher bitrate, then the one already started or watched.
package enum LibraryDuplicates {
    /// What a copy is grouped by before running times are compared.
    package static func key(of item: PlexMetadata) -> String? {
        guard !item.id.isEmpty, ["movie", "clip", "video"].contains(item.mediaType) else { return nil }
        if let match = match(of: item) { return "g|\(match)" }
        let title = item.title.lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !title.isEmpty else { return nil }
        return "t|\(item.mediaType)|\(title)"
    }

    /// Whether two items with the same key are copies of one title.
    package static func areCopies(_ lhs: PlexMetadata, _ rhs: PlexMetadata) -> Bool {
        guard lhs.id != rhs.id, let key = key(of: lhs), key == self.key(of: rhs) else { return false }
        if key.hasPrefix("g|") { return true }
        if let a = lhs.year, let b = rhs.year, a != b { return false }
        guard let a = lhs.duration, let b = rhs.duration, a > 0, b > 0 else { return false }
        let tolerance = max(2000, Double(max(a, b)) * 0.005)
        return Double(abs(a - b)) <= tolerance
    }

    /// Whether `candidate` should be shown instead of `current`.
    package static func outranks(_ candidate: PlexMetadata, _ current: PlexMetadata) -> Bool {
        rank(candidate) > rank(current)
    }

    /// `items` with each title once, in the order its first copy came, showing its best copy.
    package static func folded(_ items: [PlexMetadata]) -> [PlexMetadata] {
        var result: [PlexMetadata] = []
        var slots: [String: [Int]] = [:]
        for item in items {
            guard let key = key(of: item) else {
                result.append(item)
                continue
            }
            if let slot = slots[key]?.first(where: { areCopies(result[$0], item) }) {
                if outranks(item, result[slot]) { result[slot] = item }
            } else {
                slots[key, default: []].append(result.count)
                result.append(item)
            }
        }
        return result
    }

    /// The other copies of `item` in its library, the best first, read from the server so a detail screen opened from
    /// anywhere offers them. Empty when merging is off or the item has none.
    package static func copies(of item: PlexMetadata, api: APIClient) async -> [PlexMetadata] {
        guard Preferences.mergesDuplicateTitles, key(of: item) != nil, let section = item.librarySectionID else { return [] }
        let endpoint = PlexEndpoint.sectionItems(sectionId: String(section), size: 50, filters: ["title": item.title])
        guard let found = try? await api.requestContainer(endpoint).Metadata else { return [] }
        return found.filter { areCopies($0, item) }.sorted { outranks($0, $1) }
    }

    package static let otherCopiesTitle = String(localized: "Other Copies", comment: "Menu listing the other copies of a title the server has, such as the same video in another format or folder")

    /// What tells a copy apart in a menu: its format, picture size and folder ("MP4 · 1080p · 2001").
    package static func label(of item: PlexMetadata) -> String {
        label(of: item.Media?.first) ?? item.title
    }

    /// What tells one version of a title apart: its format, picture size and folder, or nil when the server says none of them.
    package static func label(of media: PlexMedia?) -> String? {
        var parts: [String] = []
        if let container = media?.container, !container.isEmpty { parts.append(container == "mpeg" ? "MPG" : container.uppercased()) }
        if let height = media?.height, height > 0 { parts.append(height >= 2000 ? "4K" : "\(height)p") }
        if let file = media?.Part?.first?.file {
            let folder = URL(fileURLWithPath: file).deletingLastPathComponent().lastPathComponent
            if !folder.isEmpty, folder != "/" { parts.append(folder) }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// How well a version plays anywhere: the larger picture, then a container every client plays directly, then the higher
    /// bitrate.
    package static func quality(of media: PlexMedia?) -> (Int, Int, Int) {
        let container = switch media?.containerName {
        case "mp4", "m4v", "mov": 3
        case "mkv": 2
        case "ts", "webm": 1
        default: 0
        }
        return (media?.height ?? 0, container, media?.bitrate ?? 0)
    }

    /// Whether the server knows which title `item` is, rather than only having the file.
    package static func isMatched(_ item: PlexMetadata) -> Bool { match(of: item) != nil }

    /// What every copy of the title is called: the match an agent made, or a site's number for it on a server whose own names are one to
    /// a file.
    private static func match(of item: PlexMetadata) -> String? {
        guard let guid = item.guid, !guid.hasPrefix("local://"), !guid.contains("agents.none") else { return nil }
        return WatchlistService.ownKey(fromGuid: guid) == nil ? guid : item.externalGuids?.map(\.id).min()
    }

    private static func rank(_ item: PlexMetadata) -> (Int, Int, Int, Int) {
        let (height, container, bitrate) = quality(of: item.Media?.first)
        let watched = (item.viewOffset ?? 0) > 0 || (item.viewCount ?? 0) > 0 ? 1 : 0
        return (height, container, bitrate, watched)
    }
}
