import CrucibleCore
import CrucibleDesign
import UIKit

/// What a Recently Watched card shows and does, shared by the rail in the library grid and its
/// "See All" grid. A show library's cards stand for the series but carry the episode last played.
@MainActor
enum RecentlyWatchedActions {
    static func posterConfiguration(for item: PlexMetadata, kind: LibraryGridKind) -> PosterContentConfiguration {
        LibraryPoster(recent: item, kind: kind).configuration
    }

    static func destination(for item: PlexMetadata, kind: LibraryGridKind, api: APIClient) -> UIViewController {
        LibraryDestination(recent: item, kind: kind).viewController(api: api)
    }

    /// The card's menu in sections: what plays it again, what saves it, what marks it and where it goes.
    static func contextMenu(
        for item: PlexMetadata,
        kind: LibraryGridKind,
        api: APIClient,
        host: UIViewController?,
        open: @escaping (UIViewController) -> Void,
        play: @escaping (PlexMetadata, Bool) -> Void,
        setWatched: @escaping (PlexMetadata, Bool) -> Void,
        changed: @escaping @MainActor () -> Void
    ) -> UIMenu {
        var plays = [UIMenuElement]()
        var marks = [UIMenuElement]()
        var goes = [UIMenuElement]()
        for action in LibraryItemAction.recent(for: item, kind: kind) {
            let element = action.menuAction {
                switch action.kind {
                case .goToShow(let showKey):
                    open(LibraryDestination.show(ratingKey: showKey).viewController(api: api))
                case .play:
                    play(item, false)
                case .playFromBeginning:
                    play(item, true)
                case .viewDetails:
                    open(LibraryDestination.media(item).viewController(api: api))
                case .setWatched(let watched):
                    setWatched(item, watched)
                }
            }
            switch action.kind {
            case .play, .playFromBeginning: plays.append(element)
            case .setWatched: marks.append(element)
            default: goes.append(element)
            }
        }
        marks.append(contentsOf: CoverMenu.elements(for: item))
        marks.append(contentsOf: ArtworkMenu.elements(for: item, asPoster: true, api: api, host: host, onChange: changed))
        var saves = [UIMenuElement]()
        if let watchlist = WatchlistMenu.element(for: item, api: api, host: host) {
            saves.append(watchlist)
        }
        goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: item), api: api, host: host))
        return MenuSections.menu([plays, saves, marks, goes])
    }
}
