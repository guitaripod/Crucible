import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// What a library card does when chosen, played or right-clicked (`TVLibraryItemActions`), shared by the library grid, its
/// Recently Watched shelf and See All, and the folder browser, so Select, Play and the menu agree. A Recently Watched card
/// opens its film or series and always plays from the start.
@MainActor
final class LibraryActions {
    private let api: APIClient
    private let kind: LibraryGridKind
    private weak var host: View?
    private let setWatched: (PlexMetadata, Bool) -> Void
    /// Starts picking titles with this one; the menu offers Select when it is set.
    var onSelect: ((PlexMetadata) -> Void)?
    /// Whether Library Research has seen a title, so its Manage menu offers research's own tools.
    var isResearched: (PlexMetadata) -> Bool = { _ in false }
    /// Shows what an owner's tool changed.
    var reload: () -> Void = {}

    init(api: APIClient, kind: LibraryGridKind, host: View, setWatched: @escaping (PlexMetadata, Bool) -> Void) {
        self.api = api
        self.kind = kind
        self.host = host
        self.setWatched = setWatched
    }

    /// Starts a title, a show or season at the episode its page offers; false for anything with nothing to play (a
    /// collection), so the Play key can pass the press on.
    @discardableResult
    func play(_ item: PlexMetadata, isRecent: Bool) -> Bool {
        guard StartEpisode.canPlay(item), let host else { return false }
        ItemActions.playTitle(item, from: isRecent ? 0 : nil, api: api, in: host)
        return true
    }

    /// The card's hover watched toggle: watched when the card is not, unwatched when it is.
    func toggleWatched(_ item: PlexMetadata, card: CardItem) {
        setWatched(item, !card.isWatched)
    }

    func select(_ item: PlexMetadata, isRecent: Bool) {
        open(isRecent ? LibraryDestination(recent: item, kind: kind) : LibraryDestination(browsing: item))
    }

    /// The card's menu: Core's library actions for a grid poster or a Recently Watched card, then Select, Add to Playlist,
    /// Copy Link and, for the server's owner, Manage, which opens the title's owner tools.
    func presentMenu(for item: PlexMetadata, isRecent: Bool, at point: Point?) {
        guard let host, let window = host.window else { return }
        let actions = isRecent ? LibraryItemAction.recent(for: item, kind: kind) : LibraryItemAction.grid(for: item, kind: kind)
        var items = actions.enumerated().map { index, action in
            MenuView.Item(id: String(index), title: action.title, symbol: Symbol(action.symbol))
        }
        if onSelect != nil, !isRecent {
            items.append(MenuView.Item(id: Extra.select, title: SelectionCopy.select, symbol: Symbol(SelectionCopy.symbol)))
        }
        if item.isPlaylistable {
            items.append(MenuView.Item(id: Extra.playlist, title: PlaylistFormat.addToPlaylist, symbol: "text.badge.plus"))
        }
        let origin = ShareLinks.origin(of: item)
        if origin != nil { items.append(ShareLinks.item) }
        if ArtworkPanel.offers(item) { items.append(ArtworkPanel.menuItem) }
        if ManageTools.offers(item) {
            items.append(MenuView.Item(id: Extra.manage, title: ManageCopy.menuTitle, symbol: "wrench.and.screwdriver"))
        }
        let frame = window.focusedView?.frameInWindow ?? host.frameInWindow
        let anchor = Rect(x: point.map { $0.x } ?? frame.minX, y: point.map { $0.y } ?? frame.maxY, width: 1, height: 1)
        let menu = MenuView(title: isRecent ? (LibraryPoster(recent: item, kind: kind).title) : item.visibleTitle, items: items, anchor: anchor)
        menu.onSelect = { [weak self] chosen in
            guard let self else { return }
            switch chosen.id {
            case Extra.select:
                self.onSelect?(item)
            case Extra.playlist:
                PlaylistPicker.present(adding: [item], api: self.api, in: window)
            case ShareLinks.item.id:
                if let origin, let host = self.host { ShareLinks.copy(origin, api: self.api, from: host) }
            case ArtworkPanel.menuItem.id:
                ArtworkPanel.present(for: item, asPoster: isRecent, api: self.api, in: window, onChange: self.reload)
            case Extra.manage:
                guard let host = self.host else { return }
                ManageTools.presentItemMenu(for: item, api: self.api, host: host, anchor: anchor, researched: self.isResearched(item), reload: self.reload)
            default:
                guard let index = Int(chosen.id), actions.indices.contains(index) else { return }
                self.perform(actions[index], on: item, isRecent: isRecent)
            }
        }
        menu.present(in: window)
    }

    private enum Extra {
        static let select = "select"
        static let playlist = "playlist"
        static let manage = "manage"
    }

    private func perform(_ action: LibraryItemAction, on item: PlexMetadata, isRecent: Bool) {
        switch action.kind {
        case .play:
            play(item, isRecent: isRecent)
        case .playFromBeginning:
            guard HomeMediaRules.isPlayable(item) else { return }
            host?.rootView?.play(item: item, api: api, from: 0)
        case .setWatched(let watched):
            setWatched(item, watched)
        case .goToShow(let showKey):
            open(.show(ratingKey: showKey))
        case .viewDetails:
            open(isRecent ? .media(item) : LibraryDestination(browsing: item))
        }
    }

    private func open(_ destination: LibraryDestination?) {
        guard let destination, let host else { return }
        switch destination {
        case .show(let ratingKey):
            host.rootView?.push(DetailScreen.make(api: api, route: .show(ratingKey: ratingKey, initialSeasonKey: nil)))
        case .media(let item):
            host.rootView?.push(DetailScreen.make(api: api, item: item))
        }
    }
}

/// The cards library screens draw (`TVLibraryMapping`).
@MainActor
enum LibraryCards {
    /// A poster of the library grid. Movies carry progress, the unwatched dot or the watched check; shows the count of
    /// unwatched episodes.
    static func grid(_ item: PlexMetadata, kind: LibraryGridKind) -> CardItem {
        let poster = LibraryPoster(grid: item, kind: kind)
        var card = CardItem(id: item.id, artwork: poster.posterPath.map { .path($0, .poster) }, title: poster.title, subtitle: poster.subtitle,
                            progress: poster.progress, isUnwatched: poster.isUnwatched, isWatched: kind == .movie && item.isWatched,
                            badgeText: poster.unwatchedCount.map { String(localized: "\($0) unwatched") }, placeholderSymbol: Symbol(poster.placeholderIcon))
        card.canToggleWatched = kind == .movie
        return card.linked(to: item)
    }

    static func recent(_ item: PlexMetadata, kind: LibraryGridKind) -> CardItem {
        let poster = LibraryPoster(recent: item, kind: kind)
        var card = CardItem(id: item.id, artwork: poster.posterPath.map { .path($0, .poster) }, title: poster.title, subtitle: poster.subtitle,
                            isWatched: HomeMediaRules.isPlayable(item) && item.isWatched, placeholderSymbol: Symbol(poster.placeholderIcon))
        card.canToggleWatched = HomeMediaRules.isPlayable(item)
        return card.linked(to: item)
    }

    /// A folder entry. Movies and episodes carry progress, the unwatched dot or the watched check.
    static func folder(_ item: PlexMetadata) -> CardItem {
        let poster = LibraryPoster(folderItem: item)
        let tracksWatched = HomeMediaRules.isPlayable(item)
        let progress = item.progressFraction
        return CardItem(id: item.id, artwork: poster.posterPath.map { .path($0, .poster) }, title: poster.title, subtitle: poster.subtitle,
                        progress: tracksWatched && progress > 0 ? progress : nil, isUnwatched: tracksWatched && !item.isWatched && progress <= 0,
                        isWatched: tracksWatched && item.isWatched, placeholderSymbol: Symbol(poster.placeholderIcon)).linked(to: item)
    }

    /// The samples a grid's shape is read from: each card's image and the shape its kind of item has.
    static func samples(_ posters: [LibraryPoster]) -> [ArtworkAspect.Sample] {
        posters.map { ArtworkAspect.Sample(path: $0.posterPath, guess: $0.aspect) }
    }
}
