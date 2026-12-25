import CrucibleCore
import UIKit

extension TVScreens {
    static func playlists(_ env: TVAppEnvironment) -> UIViewController {
        let grid = TVMediaGridViewController(
            title: String(localized: "Playlists"),
            empty: .init(
                symbol: "list.bullet.rectangle",
                title: String(localized: "No Playlists"),
                message: String(localized: "Add a title to a playlist from its menu and it appears here.")
            ),
            card: { playlist in
                TVCardItem(
                    id: playlist.entryID,
                    artworkPath: playlist.posterPath,
                    title: playlist.title,
                    subtitle: PlaylistFormat.subtitle(playlist),
                    placeholderSymbol: "list.bullet.rectangle"
                )
            },
            load: { try await PlaylistsFeed.playlists(api: env.api) }
        )
        grid.sortable = .playlists
        grid.summary = { items in items.count == 1 ? String(localized: "1 playlist") : String(localized: "\(items.count) playlists") }
        grid.onSelect = { [weak grid] playlist in
            guard let grid else { return }
            TVNavigation.push(playlistEntries(env, playlist: playlist), from: grid)
        }
        grid.onPlayPause = { [weak grid] playlist in
            guard let grid else { return false }
            playWhole(playlist, shuffled: false, env: env, from: grid)
            return true
        }
        grid.contextMenu = { [weak grid] playlist in
            guard let grid else { return nil }
            return UIMenu(children: [
                UIMenu(options: .displayInline, children: [
                    UIAction(title: PlaylistFormat.play, image: UIImage(systemName: "play.fill")) { _ in
                        playWhole(playlist, shuffled: false, env: env, from: grid)
                    },
                    UIAction(title: PlaylistFormat.shuffle, image: UIImage(systemName: "shuffle")) { _ in
                        playWhole(playlist, shuffled: true, env: env, from: grid)
                    },
                ]),
                UIMenu(options: .displayInline, children: [
                    shareAction(playlist, env: env, host: grid),
                    deleteAction(playlist, env: env, from: grid) { grid.reload() },
                ].compactMap { $0 }),
            ])
        }
        return grid
    }

    /// Plays a playlist from its first entry, or in a random order, in the order it was last put in, fetching the entries when it is chosen.
    private static func playWhole(_ playlist: PlexMetadata, shuffled: Bool, env: TVAppEnvironment, from screen: UIViewController) {
        Task { @MainActor [weak screen] in
            do {
                let entries = SortableList.playlist(playlist.id).sorted(try await PlaylistsFeed.items(inPlaylist: playlist.id, api: env.api))
                guard let queue = shuffled ? PlaybackQueue.shuffled(entries) : PlaybackQueue.starting(in: entries) else {
                    screen?.presentAlert(title: playlist.title, message: String(localized: "This playlist has nothing to play."))
                    return
                }
                guard let screen else { return }
                play(queue, env: env, from: screen)
            } catch {
                screen?.presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }

    private static func play(_ queue: PlaybackQueue, env: TVAppEnvironment, from screen: UIViewController) {
        TVScreens.play(env, request: TVPlaybackRequest(item: queue.current, queue: queue), from: screen)
    }

    static func playlistEntries(_ env: TVAppEnvironment, playlist: PlexMetadata) -> UIViewController {
        let grid = TVMediaGridViewController(
            title: playlist.title,
            empty: .init(
                symbol: "list.bullet.rectangle",
                title: String(localized: "Empty Playlist"),
                message: String(localized: "Add titles to this playlist from their menus.")
            ),
            card: titleCard,
            load: { try await PlaylistsFeed.items(inPlaylist: playlist.id, api: env.api) }
        )
        let sortable = SortableList.playlist(playlist.id)
        grid.sortable = sortable
        let shown: @MainActor () -> [PlexMetadata] = { [weak grid] in grid?.shownItems ?? [] }
        grid.onPlayPause = { [weak grid] entry in
            guard let grid, let queue = PlaybackQueue.starting(at: entry, in: shown()), PlaybackQueue.isPlayable(entry) else { return false }
            play(queue, env: env, from: grid)
            return true
        }
        installTitleActions(on: grid, env: env, extra: { [weak grid] entry in
            let latest = shown()
            let isOwnOrder = sortable.isStandard()
            var actions: [UIMenuElement] = []
            if let grid, PlaybackQueue.isPlayable(entry), let queue = PlaybackQueue.starting(at: entry, in: latest) {
                actions.append(UIAction(title: PlaylistFormat.playFromHere, image: UIImage(systemName: "play.fill")) { _ in
                    play(queue, env: env, from: grid)
                })
                actions.append(UIAction(title: PlaylistFormat.shuffle, image: UIImage(systemName: "shuffle")) { _ in
                    guard let shuffled = PlaybackQueue.shuffled(latest) else { return }
                    play(shuffled, env: env, from: grid)
                })
            }
            guard !playlist.isSmart, let itemID = entry.playlistItemID,
                  let index = latest.firstIndex(where: { $0.playlistItemID == itemID }) else { return actions }
            if isOwnOrder, index > 0 {
                actions.append(moveAction(String(localized: "Move to Top"), symbol: "arrow.up.to.line", from: index, to: 0, entries: latest, playlist: playlist, env: env, grid: grid))
            }
            if isOwnOrder, index < latest.count - 1 {
                actions.append(moveAction(String(localized: "Move to End"), symbol: "arrow.down.to.line", from: index, to: latest.count - 1, entries: latest, playlist: playlist, env: env, grid: grid))
            }
            actions.append(UIAction(title: String(localized: "Remove from Playlist"), image: UIImage(systemName: "minus.circle"), attributes: .destructive) { _ in
                run(grid) { try await PlaylistService.remove(playlistItemID: itemID, fromPlaylist: playlist.id, api: env.api) }
            })
            return actions
        })
        let base = grid.contextMenu
        grid.contextMenu = { [weak grid] entry in
            guard let menu = base?(entry), let grid else { return base?(entry) }
            let delete = deleteAction(playlist, env: env, from: grid) { TVNavigation.pop(from: grid) }
            let whole = [shareAction(playlist, env: env, host: grid), delete].compactMap { $0 }
            return menu.replacingChildren(menu.children + [UIMenu(options: .displayInline, children: whole)])
        }
        return grid
    }

    private static func shareAction(_ playlist: PlexMetadata, env: TVAppEnvironment, host: UIViewController?) -> UIAction? {
        TVShareActions.listElement(.playlist, name: playlist.title, api: env.api, host: host) {
            try await PlaylistsFeed.items(inPlaylist: playlist.id, api: env.api)
        }
    }

    private static func moveAction(
        _ title: String, symbol: String, from: Int, to: Int, entries: [PlexMetadata],
        playlist: PlexMetadata, env: TVAppEnvironment, grid: TVMediaGridViewController?
    ) -> UIAction {
        UIAction(title: title, image: UIImage(systemName: symbol)) { _ in
            guard let itemID = entries[from].playlistItemID else { return }
            let anchor = PlaylistService.anchor(movingFrom: from, to: to, in: entries)
            run(grid) { try await PlaylistService.move(playlistItemID: itemID, after: anchor, inPlaylist: playlist.id, api: env.api) }
        }
    }

    private static func deleteAction(
        _ playlist: PlexMetadata, env: TVAppEnvironment, from screen: UIViewController?, onDeleted: @escaping @MainActor () -> Void
    ) -> UIAction {
        UIAction(title: String(localized: "Delete Playlist"), image: UIImage(systemName: "trash"), attributes: .destructive) { _ in
            screen?.presentConfirmation(
                title: String(localized: "Delete \u{201C}\(playlist.title)\u{201D}?"),
                message: String(localized: "The titles stay in your library."),
                confirmTitle: String(localized: "Delete Playlist")
            ) {
                Task { @MainActor in
                    do {
                        try await PlaylistService.delete(playlist: playlist.id, api: env.api)
                        onDeleted()
                    } catch {
                        screen?.presentAlert(title: String(localized: "Couldn\u{2019}t Delete"), message: error.localizedDescription)
                    }
                }
            }
        }
    }

    private static func run(_ grid: TVMediaGridViewController?, _ edit: @escaping () async throws -> Void) {
        Task { @MainActor in
            do {
                try await edit()
                grid?.reload()
            } catch {
                grid?.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: error.localizedDescription)
            }
        }
    }
}
