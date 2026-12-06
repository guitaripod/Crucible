import CrucibleCore
import CrucibleUI
import Foundation

extension YouShortcut {
    @MainActor
    func makeScreen(api: APIClient) -> ScreenView {
        switch self {
        case .watchlist: WatchlistScreens.watchlist(api: api)
        case .history: HistoryScreen(api: api)
        case .statistics: StatisticsScreen(api: api)
        case .playlists: PlaylistScreens.playlists(api: api)
        }
    }
}
