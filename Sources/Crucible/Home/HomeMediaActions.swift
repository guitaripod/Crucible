import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// Card configuration, navigation and context-menu building shared by Home and its See All grids.
@MainActor
enum HomeMediaActions {
    static func posterConfiguration(for item: PlexMetadata, bucket: HomeBucket) -> PosterContentConfiguration {
        let card = HomeCardModel(item: item, bucket: bucket, layout: .poster)
        var config = PosterContentConfiguration()
        config.title = card.title
        config.posterPath = card.imagePath
        if card.usesSeriesPlaceholder { config.placeholderIcon = "tv" }
        config.subtitle = card.subtitle
        config.progress = card.progress
        config.isUnwatched = card.isUnwatched
        config.badgeText = card.news?.badge
        config.isDownloaded = DownloadManager.shared.isDownloaded(item.id)
        config.montage = MontageSubject(item)
        return config
    }

    /// The dimmed card Up Next ends with for a show the viewer is caught up on whose next episode the server lacks.
    static func posterConfiguration(for entry: MissingNext) -> PosterContentConfiguration {
        var config = PosterContentConfiguration()
        config.title = entry.showTitle
        config.subtitle = entry.caption
        config.posterPath = entry.posterPath
        config.placeholderIcon = "tv"
        config.isDimmed = true
        return config
    }

    static func landscapeConfiguration(for item: PlexMetadata) -> LandscapeContentConfiguration {
        let card = HomeCardModel(item: item, bucket: .continueWatching, layout: .landscape)
        var config = LandscapeContentConfiguration()
        config.title = card.title
        config.subtitle = card.subtitle
        config.imagePath = card.imagePath
        config.placeholderIcon = card.usesSeriesPlaceholder ? "tv" : "film"
        config.progress = card.progress
        config.trailingText = card.trailingText
        config.showsPlayChip = card.showsPlayChip
        config.montage = MontageSubject(item)
        return config
    }

    static func openDetail(_ item: PlexMetadata, api: APIClient, from navigation: UINavigationController?) {
        switch HomeMediaRules.detailRoute(for: item) {
        case .show(let ratingKey, let initialSeasonKey):
            let show = ShowDetailViewController(api: api, showRatingKey: ratingKey, initialSeasonKey: initialSeasonKey)
            navigation?.pushViewController(show, animated: true)
        case .media(let ratingKey, let mediaType, let showRatingKey, let seasonRatingKey):
            let detail = MediaDetailViewController(
                api: api,
                ratingKey: ratingKey,
                mediaType: mediaType,
                showRatingKey: showRatingKey,
                seasonRatingKey: seasonRatingKey
            )
            navigation?.pushViewController(detail, animated: true)
        }
    }

    /// The long-press menu every Home card shares, in sections: what plays it, what saves it, what marks it and where it
    /// goes. Items that do not apply are omitted.
    static func contextMenu(
        for item: PlexMetadata,
        in bucket: HomeBucket? = nil,
        api: APIClient,
        navigation: @escaping @MainActor () -> UINavigationController?,
        play: @escaping @MainActor (PlexMetadata, Bool) -> Void,
        didChange: @escaping @MainActor () -> Void
    ) -> UIMenu {
        let host: UIViewController? = navigation()?.topViewController
        let navigationLookup = navigation

        var plays = [UIMenuElement]()
        if HomeMediaRules.isPlayable(item) {
            plays.append(UIAction(title: HomeMediaRules.playTitle(for: item), image: UIImage(systemName: "play.fill")) { _ in
                play(item, false)
            })
            if item.isResumable {
                plays.append(UIAction(title: String(localized: "Play from Beginning"), image: UIImage(systemName: "gobackward")) { _ in
                    play(item, true)
                })
            }
            if let together = TogetherMenu.title(item, api: api, alerting: { navigationLookup()?.topViewController }) { plays.append(together) }
        }

        var saves = [UIMenuElement]()
        if let watchlist = WatchlistMenu.element(for: item, api: api, host: host, onChange: didChange) {
            saves.append(watchlist)
        }
        if item.isPlaylistable, let host {
            saves.append(PlaylistMenu.addMenu(for: [item], api: api, host: host))
        }
        if HomeMediaRules.isDownloadable(item) {
            saves.append(DownloadMenu.action(for: item))
        }

        var marks = [UIMenuElement]()
        let toggle = HomeMediaRules.watchedToggle(for: item)
        marks.append(UIAction(title: toggle.title, image: UIImage(systemName: toggle.isWatched ? "eye.slash" : "checkmark.circle")) { _ in
            Haptics.light()
            Task { @MainActor in
                do {
                    try await toggle.perform(using: api)
                } catch {
                    MidgarLog.error("Home mark watched failed ratingKey=\(item.id): \(error.localizedDescription)", category: .networking)
                }
                didChange()
            }
        })
        if let bucket, ContinueWatchingRemoval.applies(to: item, in: bucket) {
            marks.append(removalAction(for: item, in: bucket, api: api, navigation: navigation, didChange: didChange))
        }

        marks.append(contentsOf: CoverMenu.elements(for: item))
        marks.append(contentsOf: ArtworkMenu.elements(for: item, asPoster: bucket == .recentlyAdded, api: api, host: host, onChange: didChange))

        var goes = [UIMenuElement]()
        goes.append(UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { _ in
            openDetail(item, api: api, from: navigationLookup())
        })
        if let showKey = HomeMediaRules.showRatingKey(for: item) {
            goes.append(UIAction(title: String(localized: "Go to Show"), image: UIImage(systemName: "tv")) { _ in
                navigationLookup()?.pushViewController(ShowDetailViewController(api: api, showRatingKey: showKey), animated: true)
            })
        }
        goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: item), api: api, host: host))

        return MenuSections.menu([plays, saves, marks, goes])
    }

    private static func removalAction(
        for item: PlexMetadata,
        in bucket: HomeBucket,
        api: APIClient,
        navigation: @escaping @MainActor () -> UINavigationController?,
        didChange: @escaping @MainActor () -> Void
    ) -> UIAction {
        UIAction(title: ContinueWatchingRemoval.title(for: bucket), image: UIImage(systemName: ContinueWatchingRemoval.symbol)) { _ in
            Haptics.light()
            Task { @MainActor in
                do {
                    try await ContinueWatchingRemoval.remove(ratingKey: item.id, api: api)
                } catch {
                    Haptics.error()
                    let alert = UIAlertController(title: ContinueWatchingRemoval.failureTitle, message: ContinueWatchingRemoval.failureMessage, preferredStyle: .alert)
                    alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .default))
                    navigation()?.topViewController?.present(alert, animated: true)
                }
                didChange()
            }
        }
    }
}
