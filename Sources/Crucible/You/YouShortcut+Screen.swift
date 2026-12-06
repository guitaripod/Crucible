import CrucibleCore
import UIKit

extension YouShortcut {
    @MainActor
    func makeScreen(api: APIClient) -> UIViewController {
        switch self {
        case .watchlist: WatchlistScreen.watchlist(api: api)
        case .history: ActivityHistoryViewController(api: api)
        case .statistics: StatisticsViewController(api: api)
        case .playlists: PlaylistScreens.playlists(api: api)
        }
    }
}
