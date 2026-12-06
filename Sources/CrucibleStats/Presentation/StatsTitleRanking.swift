import Foundation

/// The most-played titles across shows and movies, ranked once so the One View, the journey and the
/// share poster all name the same film or series in the same order.
package enum StatsTitleRanking {
    package struct Entry: Hashable, Sendable {
        package let name: String
        package let thumb: String?
        package let count: Int
        package let watchedEpisodes: Int?
        package let isShow: Bool

        package var placeholderSymbol: String { isShow ? "tv" : "film" }

        /// Episodes the viewer actually watched when the server knows them, else the play count.
        package var displayCount: Int { isShow ? (watchedEpisodes ?? count) : count }

        package var caption: String {
            if isShow {
                return displayCount == 1 ? String(localized: "1 episode") : String(localized: "\(displayCount) episodes")
            }
            return count == 1 ? String(localized: "Movie") : String(localized: "Movie · \(count) plays")
        }
    }

    package static func top(_ snapshot: StatsSnapshot, limit: Int = 3) -> [Entry] {
        struct Ranked {
            let element: Entry
            let offset: Int
        }
        let shows = snapshot.topShows.enumerated().map { offset, show in
            Ranked(element: Entry(name: show.title, thumb: show.thumb, count: show.count, watchedEpisodes: show.watchedEpisodes, isShow: true), offset: offset)
        }
        let movies = snapshot.topMovies.enumerated().map { offset, movie in
            Ranked(element: Entry(name: movie.title, thumb: movie.thumb, count: movie.count, watchedEpisodes: nil, isShow: false), offset: shows.count + offset)
        }
        return (shows + movies)
            .sorted { ($0.element.count, $1.offset) > ($1.element.count, $0.offset) }
            .prefix(limit)
            .map(\.element)
    }
}
