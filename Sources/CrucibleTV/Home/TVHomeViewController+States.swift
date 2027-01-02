import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

extension TVHomeViewController {
    func showEmpty() {
        let copy = HomeStateCopy.empty(librariesAreFiltered: LibraryVisibility.isCustomized, rowsAreHidden: HomeLayout.contentRowsAreOff)
        skeleton.isHidden = true
        applySnapshot(animated: false)
        backdrop.hasHero = false
        backdrop.show(nil)
        show(state: .empty(
            title: copy.title,
            message: copy.message,
            symbol: "play.rectangle",
            action: TVStateView.Action(title: String(localized: "Refresh", comment: "Button that retries loading the home screen")) { [weak self] in self?.retry() }
        ))
    }

    func showLoadError(_ error: Error) {
        let copy = HomeStateCopy.loadFailed(error)
        skeleton.isHidden = true
        backdrop.hasHero = false
        backdrop.show(nil)
        show(state: .error(title: copy.title, message: copy.message, retryTitle: String(localized: "Retry")) { [weak self] in self?.retry() })
    }

    /// The skeleton stands in for the content while a refresh from the empty or error state runs;
    /// focus waits on the host's anchor, so Menu still pops and the content takes focus back.
    private func showLoading() {
        let hadFocus = holdsFocus
        collectionView.isHidden = true
        stateView.isHidden = true
        skeleton.isHidden = false
        if hadFocus {
            view.layoutIfNeeded()
            setNeedsFocusUpdate()
            updateFocusIfNeeded()
        }
    }

    private var holdsFocus: Bool {
        guard let focused = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView else { return false }
        return focused.isDescendant(of: view)
    }

    private func retry() {
        showLoading()
        reload()
    }

    /// The hero follows the focused card, or the arrangement's hero when focus is elsewhere.
    func syncHero(animated: Bool) {
        let remembered = focusMemory.preferredIndexPath { [dataSource] identifier in
            (identifier.base as? TVHomeItem).flatMap { dataSource?.indexPath(for: $0) }
        }
        if let remembered, let target = cardTarget(at: remembered) {
            showHero(for: target.media, bucket: target.bucket, animated: animated)
        } else if let hero = feed.arrangement.hero {
            showHero(for: hero, bucket: .hero, animated: animated)
        } else {
            showNothingFitsHero(animated: animated)
        }
    }

    /// With every title set aside the hero says so, over a bare backdrop, and the shelf under it offers everything back.
    private func showNothingFitsHero(animated: Bool) {
        let arrangement = feed.arrangement
        currentHero = arrangement.nothingFits ? TVHeroInfo(
            eyebrow: TonightCopy.prompt,
            title: TonightCopy.nothingFitsTitle(arrangement.budget),
            synopsis: CoverableText(TonightCopy.nothingFitsMessage(hidden: arrangement.setAside))
        ) : nil
        backdrop.show(nil)
        guard let currentHero, let sectionIndex = dataSource.snapshot().indexOfSection(.hero),
              let cell = collectionView.cellForItem(at: IndexPath(item: 0, section: sectionIndex)) as? TVHeroCell else { return }
        cell.infoView.configure(currentHero, animated: animated)
    }

    func showHero(for media: PlexMetadata, bucket: HomeBucket, animated: Bool) {
        let continuing = bucket == .continueWatching || (bucket == .hero && feed.arrangement.heroIsContinue)
        let model = feed.heroModel(for: media, bucket: bucket, continuing: continuing)
        let info = TVHomeContent.heroInfo(for: media, model: model)
        currentHero = info
        backdrop.show(TVStageBackdrop.Subject(path: model.backdropPath, light: model.light))
        guard let sectionIndex = dataSource.snapshot().indexOfSection(.hero),
              let cell = collectionView.cellForItem(at: IndexPath(item: 0, section: sectionIndex)) as? TVHeroCell else { return }
        cell.infoView.configure(info, animated: animated)
    }
}
