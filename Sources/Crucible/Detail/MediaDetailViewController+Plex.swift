import CrucibleCore
import CrucibleMedia
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The server title's own actions: its state follower, its hand-off to the system, the menu of the copies and collections it
/// belongs to, watched and rated marks, the next episode and the show, and Instant Start's warm-up.
extension MediaDetailViewController {
    func moreMenu() -> UIMenu {
        discovery == nil ? plexMoreMenu() : discoveryMenu()
    }

    /// The title, its season or its show finished, paused or marked on any device reads the page again while it is on screen.
    func followServerState() {
        serverState = ServerStateFollower(matching: { [weak self] change in
            guard let self else { return false }
            let item = model?.item
            return change.touches([ratingKey, showRatingKey, seasonRatingKey, item?.parentRatingKey, item?.grandparentRatingKey].compactMap { $0 })
        }, isOnScreen: { [weak self] in
            self?.viewIfLoaded?.window != nil
        }, refresh: { [weak self] in
            self?.loadData()
        })
    }

    func donateActivity(_ meta: PlexMetadata) {
        guard !DemoMode.shared.isActive else { return }
        let activity = MediaActivity.make(
            ratingKey: ratingKey,
            mediaType: mediaType,
            title: meta.visibleTitle,
            subtitle: meta.grandparentTitle,
            summary: meta.plainSynopsis,
            thumbPath: meta.plainThumb ?? meta.grandparentThumb
        )
        userActivity = activity
        activity.becomeCurrent()
    }

    func toggleWatched() {
        guard discovery == nil, let model else { return }
        let wasWatched = model.item.isWatched
        Task { [weak self] in
            guard let self else { return }
            do {
                try await WatchedService.setWatched(!wasWatched, ratingKey: ratingKey, api: api)
                loadData()
            } catch {
                Haptics.error()
            }
        }
    }

    func rate(from source: UIView? = nil) {
        guard discovery == nil, let model, loadedFromServer else { return }
        rating.present(
            from: self,
            source: source ?? view,
            title: model.item.visibleTitle,
            served: model.userRating
        )
    }

    func openCollection(named name: String) {
        CollectionScreens.open(named: name, sectionId: model?.item.librarySectionID.map(String.init), api: api, from: self)
    }

    func goToNextEpisode() {
        guard let parentKey = model?.seasonKey else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                guard let next = try await MovieDetailLoader.nextEpisode(after: ratingKey, inSeason: parentKey, api: api),
                      let route = model?.nextEpisodeRoute(next) else { return }
                navigationController?.pushViewController(DetailRouter.viewController(for: route, api: api), animated: true)
            } catch {
                MidgarLog.error("Next episode lookup failed ratingKey=\(ratingKey): \(error.localizedDescription)", category: .networking)
            }
        }
    }

    func navigateToShow() {
        guard let route = model?.showRoute else { return }
        navigationController?.pushViewController(DetailRouter.viewController(for: route, api: api), animated: true)
    }

    /// Instant Start: with the page open and Play on it, the title is made ready in the tracks chosen here, the way `play()`
    /// will ask for it. Not for a downloaded title, a page shown from a download, or once the viewer has already played from
    /// this page and come back. A discovery title has nothing on the server to make ready.
    func warmPlay() {
        guard discovery == nil, loadedFromServer, playerCoordinator == nil, viewIfLoaded?.window != nil, let model,
              DownloadManager.shared.offlineAsset(for: ratingKey) == nil else { return }
        PlaybackWarmUp.shared.warm(api: api, request: PlaybackRequest(
            ratingKey: ratingKey,
            mediaType: mediaType,
            showRatingKey: model.showKey,
            seasonRatingKey: model.seasonKey,
            resumePosition: model.resumePosition(offlineResumeSecs: nil),
            metadata: playbackMetadata(model),
            selectedSubtitleId: selectedSubtitleId,
            selectedAudioStreamId: selectedAudioTrackId,
            serverStart: .resume
        ), intent: .poised)
    }

    private func plexMoreMenu() -> UIMenu {
        UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            guard let self, loadedFromServer, let item = model?.item, item.isPlaylistable else {
                completion([])
                return
            }
            Task { @MainActor in
                var goes = [UIMenuElement]()
                goes.append(contentsOf: ShareActions.elements(WatchCardOrigin(item: item), api: api, host: self))
                var saves = [UIMenuElement]()
                saves.append(PlaylistMenu.addMenu(for: [item], api: api, host: self))
                if let watchlist = WatchlistMenu.element(for: item, api: api, host: self) {
                    saves.append(watchlist)
                }
                var watches = [UIMenuElement]()
                if let together = TogetherMenu.title(item, api: api, alerting: { [weak self] in self }) { watches.append(together) }
                if let checkIn = TraktPhoneActions.checkInAction(ratingKey: ratingKey, mediaType: mediaType, durationSecs: item.durationSecs, api: api, host: self) {
                    watches.append(checkIn)
                }
                watches.append(CoverMenu.menu(for: item.coverSubject, isShow: item.mediaType == "episode"))
                if let owner = TitleRulesStore.owner(of: item) { watches.append(TitleRulesViewController.action(for: owner, host: self)) }
                var manage = [UIMenuElement]()
                manage.append(IncompatibleMenuAction.action(for: item, api: api, host: self) { [weak self] in self?.loadData() })
                manage += ArtworkMenu.elements(for: item, api: api, host: self) { [weak self] in self?.loadData() }
                if let menu = ManageMenus.itemMenu(for: item, api: api, host: self, reload: { [weak self] in self?.loadData() }) {
                    manage.append(menu)
                }
                if let copies = await copiesMenu(for: item) {
                    manage.append(copies)
                }
                completion(MenuSections.sections([goes, saves, watches, manage]))
            }
        }])
    }

    /// The other copies of this title on the server, each opening its own page.
    private func copiesMenu(for item: PlexMetadata) async -> UIMenu? {
        let copies = await LibraryDuplicates.copies(of: item, api: api)
        guard !copies.isEmpty else { return nil }
        let actions = copies.map { copy in
            UIAction(title: LibraryDuplicates.label(of: copy), image: UIImage(systemName: "square.on.square")) { [weak self] _ in
                guard let self, let key = copy.ratingKey else { return }
                let route = DetailRoute.item(ratingKey: key, mediaType: copy.mediaType, showRatingKey: nil, seasonRatingKey: nil)
                navigationController?.pushViewController(DetailRouter.viewController(for: route, api: api), animated: true)
            }
        }
        return UIMenu(title: LibraryDuplicates.otherCopiesTitle, image: UIImage(systemName: "square.on.square"), children: actions)
    }
}
