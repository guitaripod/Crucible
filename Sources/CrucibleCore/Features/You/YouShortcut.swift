import Foundation

/// The pages of You the sidebar opens directly, under You: the watchlist, watch history, statistics and playlists.
package enum YouShortcut: String, CaseIterable, Sendable {
    case watchlist, history, statistics, playlists

    private static let prefix = "you."

    package init?(identifier: String) {
        guard identifier.hasPrefix(Self.prefix) else { return nil }
        self.init(rawValue: String(identifier.dropFirst(Self.prefix.count)))
    }

    /// The destination's identifier, under You's: `you.watchlist`.
    package var identifier: String { Self.prefix + rawValue }

    package var title: String {
        switch self {
        case .watchlist: WatchlistService.title
        case .history: String(localized: "Watch History")
        case .statistics: String(localized: "Statistics")
        case .playlists: String(localized: "Playlists")
        }
    }

    /// The SF Symbol, as You's own rows show it.
    package var symbol: String {
        switch self {
        case .watchlist: "bookmark"
        case .history: "clock"
        case .statistics: "chart.bar"
        case .playlists: "list.bullet.rectangle"
        }
    }
}
