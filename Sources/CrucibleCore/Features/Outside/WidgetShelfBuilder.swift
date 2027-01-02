import CrucibleShelf
import Foundation

/// Turns the rows of Home into what the widget shows: what is under way first, then what comes next. A server with neither
/// offers what was added last, so a widget placed on the first day is not empty.
package enum WidgetShelfBuilder {
    /// The largest widget shows this many.
    package static let maxTitles = 8
    package static let pictureWidth = 800

    /// A title with the place of its picture on the server.
    package struct Entry: Equatable, Sendable {
        package let title: WidgetShelf.Title
        package let picturePath: String?
    }

    /// `home` as the viewer sees it, without the libraries left out.
    package static func entries(home: HomeBuckets, now: Date = Date()) -> [Entry] {
        var shows = Set<String>()
        let goingOn = home.continueWatching.map { ($0, TopShelfBuilder.Kind.continueWatching) } + home.onDeck.map { ($0, .upNext) }
        let first = goingOn.filter { shows.insert($0.0.grandparentRatingKey ?? $0.0.id).inserted }
        let rows = first.isEmpty ? home.recent.map { ($0, TopShelfBuilder.Kind.recentlyAdded) } : first
        return rows.prefix(maxTitles).map { entry(for: $0, kind: $1, now: now) }
    }

    private static func entry(for item: PlexMetadata, kind: TopShelfBuilder.Kind, now: Date) -> Entry {
        let path = TopShelfBuilder.imagePath(for: item)
        let plays = kind != .recentlyAdded && DeepLink.isPlayableType(item.mediaType)
        let news = kind == .upNext ? HomeFormat.episodeNews(item, now: now)?.eyebrow : nil
        let title = WidgetShelf.Title(
            id: item.id,
            link: (plays ? DeepLink.play(ratingKey: item.id) : page(of: item)).url,
            eyebrow: news ?? kind.title,
            name: HomeFormat.title(for: item),
            detail: detail(of: item),
            time: kind == .recentlyAdded ? nil : HomeFormat.remaining(item, position: item.continueSecs) ?? DetailFormat.runtime(item.durationSecs),
            progress: progress(of: item),
            picture: path.map(pictureName(for:))
        )
        return Entry(title: title, picturePath: path)
    }

    /// A season has no page of its own; its show has.
    private static func page(of item: PlexMetadata) -> DeepLink {
        if item.mediaType == "season", let show = item.parentRatingKey { return .item(ratingKey: show, mediaType: "show") }
        return .item(ratingKey: item.id, mediaType: DeepLink.isItemType(item.mediaType) ? item.mediaType : nil)
    }

    private static func detail(of item: PlexMetadata) -> String? {
        item.mediaType == "episode" ? HomeFormat.heroSubtitle(for: item) : HomeFormat.recentSubtitle(for: item)
    }

    private static func progress(of item: PlexMetadata) -> Double? {
        guard item.continueSecs > 0, item.durationSecs > 0 else { return nil }
        return min(item.continueSecs / item.durationSecs, 1)
    }

    /// The same picture has the same name every time, so one the store holds is not fetched again, and another never takes its place.
    static func pictureName(for path: String) -> String {
        let hash = path.utf8.reduce(UInt64(0xcbf2_9ce4_8422_2325)) { ($0 ^ UInt64($1)) &* 0x100_0000_01b3 }
        return String(hash, radix: 16) + ".jpg"
    }
}
