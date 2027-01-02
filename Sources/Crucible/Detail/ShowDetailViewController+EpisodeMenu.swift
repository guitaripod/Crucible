import CrucibleCore
import CrucibleDesign
import UIKit

/// What an episode's row offers: its context menu, and the same as actions for VoiceOver.
extension ShowDetailViewController {
    func episodeMenu(for episode: PlexMetadata) -> UIContextMenuConfiguration {
        let status = EpisodeStatus(episode: episode, isUpNext: false)
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in
            guard let self else { return nil }
            var plays: [UIMenuElement] = [
                UIAction(title: status.playTitle, image: UIImage(systemName: "play.fill")) { [weak self] _ in
                    Haptics.light()
                    self?.quickPlay(episode)
                },
            ]
            if status.canPlayFromBeginning {
                plays.append(UIAction(title: String(localized: "Play from Beginning"), image: UIImage(systemName: "gobackward")) { [weak self] _ in
                    Haptics.light()
                    self?.playFromBeginning(episode)
                })
            }
            if let together = TogetherMenu.title(episode, api: api, alerting: { [weak self] in self }) { plays.append(together) }
            var saves = [UIMenuElement]()
            if let show = model?.show, let watchlist = WatchlistMenu.element(for: show, api: api, host: self) {
                saves.append(watchlist)
            }
            saves.append(PlaylistMenu.addMenu(for: [episode], api: api, host: self))
            saves.append(DownloadMenu.action(for: episode))
            var marks: [UIMenuElement] = [
                UIAction(
                    title: status.watchedToggleTitle,
                    image: UIImage(systemName: episode.isWatched ? "eye.slash" : "checkmark.circle")
                ) { [weak self] _ in
                    self?.setWatched(!episode.isWatched, ratingKey: episode.id)
                },
            ]
            if let plan = model?.essentials, plan.wouldHide(episode.id) {
                let kept = !plan.hides(episode.id)
                marks.append(UIAction(title: kept ? EssentialsCopy.hideAgain : EssentialsCopy.keep, image: UIImage(systemName: kept ? "minus.circle" : "plus.circle")) { [weak self] _ in
                    self?.setKept(!kept, episode: episode)
                })
            }
            marks += CoverMenu.momentActions(for: episode.coverSubject)
            marks += ArtworkMenu.elements(for: episode, api: api, host: self) { [weak self] in self?.loadData() }
            var goes: [UIMenuElement] = [
                UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                    guard let self else { return }
                    let detail = MediaDetailViewController(
                        api: api,
                        ratingKey: episode.id,
                        mediaType: episode.mediaType,
                        showRatingKey: episode.grandparentRatingKey ?? showRatingKey,
                        seasonRatingKey: episode.parentRatingKey
                    )
                    navigationController?.pushViewController(detail, animated: true)
                },
            ]
            goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: episode), api: api, host: self, card: episode.isWatched))
            return MenuSections.menu([plays, saves, marks, goes]).addingNewWindow(for: episode)
        })
    }

    func episodeAccessibilityActions(_ episode: PlexMetadata, status: EpisodeStatus) -> [UIAccessibilityCustomAction] {
        let play = UIAccessibilityCustomAction(name: status.playTitle) { [weak self] _ in
            self?.quickPlay(episode)
            return true
        }
        let watched = UIAccessibilityCustomAction(name: status.watchedToggleTitle) { [weak self] _ in
            self?.setWatched(!episode.isWatched, ratingKey: episode.id)
            return true
        }
        let downloadName: String
        switch DownloadManager.shared.item(for: episode.id)?.state {
        case nil: downloadName = String(localized: "Download")
        case .queued?, .waitingForWiFi?: downloadName = String(localized: "Cancel Download")
        case .downloading?: downloadName = String(localized: "Pause Download")
        case .paused?: downloadName = String(localized: "Resume Download")
        case .failed?: downloadName = String(localized: "Retry Download")
        case .completed?: downloadName = String(localized: "Remove Download")
        }
        let download = UIAccessibilityCustomAction(name: downloadName) { [weak self] _ in
            guard let self else { return false }
            DetailDownload.performTap(for: episode, from: self, sourceView: nil)
            return true
        }
        let covers = CoverMenu.momentActions(for: episode.coverSubject).map { action in
            UIAccessibilityCustomAction(name: action.title) { _ in
                action.performWithSender(nil, target: nil)
                return true
            }
        }
        return [play, watched, download] + covers
    }
}
