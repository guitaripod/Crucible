import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The screens of a library's collections: the list of them and what is inside one.
@MainActor
enum CollectionScreens {
    static func collections(api: APIClient, sectionId: String, title: String) -> MediaGridViewController {
        let grid = MediaGridViewController(
            title: String(localized: "Collections"),
            empty: .init(
                symbol: "rectangle.stack",
                title: String(localized: "No Collections"),
                text: String(localized: "Collections you make on your server appear here.")
            )
        ) {
            try await CollectionsFeed.collections(inSection: sectionId, api: api)
        }
        grid.sortable = .collections
        grid.configuration = { collection in
            PosterContentConfiguration(
                posterPath: collection.posterPath,
                title: collection.title,
                subtitle: CollectionFormat.countText(collection),
                placeholderIcon: "rectangle.stack"
            )
        }
        grid.onSelect = { [weak grid] collection in
            grid?.navigationController?.pushViewController(items(api: api, collection: collection), animated: true)
        }
        grid.contextMenu = { [weak grid] collection in
            let actions = [LibraryChannelActions.makeAction(for: collection, host: grid), shareAction(collection, api: api, host: grid)].compactMap { $0 }
            return actions.isEmpty ? nil : UIMenu(children: actions)
        }
        return grid
    }

    static func items(api: APIClient, collection: PlexMetadata) -> MediaGridViewController {
        let grid = MediaGridViewController(
            title: collection.title,
            empty: .init(symbol: "rectangle.stack", title: String(localized: "Empty Collection"), text: String(localized: "This collection has no titles."))
        ) {
            try await CollectionsFeed.items(inCollection: collection.id, api: api)
        }
        grid.sortable = .collection(collection.id)
        MediaGridActions.install(on: grid, api: api)
        if let share = shareAction(collection, api: api, host: grid) {
            let item = UIBarButtonItem(primaryAction: share)
            item.title = SharingCopy.shareList
            item.accessibilityLabel = SharingCopy.shareList
            grid.navigationItem.rightBarButtonItem = item
        }
        if let channel = LibraryChannelActions.barButton(for: collection, host: grid) {
            grid.navigationItem.rightBarButtonItems = (grid.navigationItem.rightBarButtonItems ?? []) + [channel]
        }
        return grid
    }

    private static func shareAction(_ collection: PlexMetadata, api: APIClient, host: UIViewController?) -> UIAction? {
        ShareActions.listElement(.collection, name: collection.title, api: api, host: host) {
            try await CollectionsFeed.items(inCollection: collection.id, api: api)
        }
    }

    /// Opens the collection a title's tag names, found by name in the title's library; says so when it cannot be found.
    static func open(named name: String, sectionId: String?, api: APIClient, from host: UIViewController) {
        guard let sectionId else { return }
        Task { @MainActor [weak host] in
            do {
                guard let collection = try await CollectionsFeed.collection(named: name, inSection: sectionId, api: api) else {
                    host?.presentSimpleAlert(title: name, message: String(localized: "This collection is no longer on the server."))
                    return
                }
                host?.navigationController?.pushViewController(items(api: api, collection: collection), animated: true)
            } catch {
                host?.presentSimpleAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }
}

extension UIViewController {
    func presentSimpleAlert(title: String, message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
        present(alert, animated: true)
    }
}

/// What a tap and a long press do on a grid of titles: open the detail, and the menu every poster shares.
@MainActor
enum MediaGridActions {
    /// Installs the shared menu. `titles` is false on a grid whose rows are not library titles — a live session, say — where
    /// playing, saving or marking the row would act on the wrong thing.
    static func install(
        on grid: MediaGridViewController,
        api: APIClient,
        titles: Bool = true,
        extra: ((PlexMetadata) -> [UIMenuElement])? = nil
    ) {
        grid.onSelect = { [weak grid] item in
            HomeMediaActions.openDetail(item, api: api, from: grid?.navigationController)
        }
        grid.contextMenu = { [weak grid] item in
            guard let grid else { return UIMenu(children: extra?(item) ?? []) }
            var plays = [UIMenuElement]()
            if titles, PlaybackQueue.isPlayable(item) {
                plays.append(UIAction(title: item.isResumable ? String(localized: "Resume") : String(localized: "Play"), image: UIImage(systemName: "play.fill")) { [weak grid] _ in
                    guard let grid else { return }
                    Haptics.light()
                    grid.retainedPlayer = Theme.quickPlay(api: api, item: item, from: grid)
                })
                if item.isResumable {
                    plays.append(UIAction(title: String(localized: "Play from Beginning"), image: UIImage(systemName: "gobackward")) { [weak grid] _ in
                        guard let grid else { return }
                        Haptics.light()
                        grid.retainedPlayer = Theme.quickPlay(api: api, item: item, from: grid, resumePosition: 0)
                    })
                }
            }
            var saves = [UIMenuElement]()
            if titles, let watchlist = WatchlistMenu.element(for: item, api: api, host: grid) {
                saves.append(watchlist)
            }
            if titles, item.isPlaylistable {
                saves.append(PlaylistMenu.addMenu(for: [item], api: api, host: grid))
            }
            if titles, ["movie", "episode"].contains(item.mediaType) {
                saves.append(DownloadMenu.action(for: item))
            }
            var marks = [UIMenuElement]()
            if titles, ["movie", "episode"].contains(item.mediaType) {
                marks.append(UIAction(
                    title: WatchedService.title(isWatched: item.isWatched),
                    image: UIImage(systemName: item.isWatched ? "eye.slash" : "checkmark.circle")
                ) { [weak grid] _ in
                    guard let grid else { return }
                    Haptics.light()
                    Task { @MainActor in
                        do {
                            try await WatchedService.setWatched(!item.isWatched, ratingKey: item.id, api: api)
                        } catch {
                            Haptics.error()
                        }
                        grid.reload()
                    }
                })
            }
            if titles {
                marks.append(contentsOf: CoverMenu.elements(for: item))
                marks.append(contentsOf: ArtworkMenu.elements(for: item, api: api, host: grid) { [weak grid] in grid?.reload() })
            }
            var goes: [UIMenuElement] = [
                UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { [weak grid] _ in
                    HomeMediaActions.openDetail(item, api: api, from: grid?.navigationController)
                },
            ]
            if titles {
                goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: item), api: api, host: grid))
            }
            return MenuSections.menu([plays, saves, marks, goes, extra?(item) ?? []]).addingNewWindow(for: item)
        }
    }
}
