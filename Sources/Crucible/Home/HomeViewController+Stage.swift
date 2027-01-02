import CrucibleCore
import CrucibleDesign
import UIKit

extension HomeViewController {
    // MARK: - Stage

    /// The page the stage is on, by its title, so a redraw that moves the titles around leaves the viewer where they were.
    var stagedID: String? {
        feed.stage.pages[safe: feed.stage.index(of: stageRest)]?.id
    }

    func installStage() {
        collectionView.backgroundColor = .clear
        collectionView.backgroundView = stageBackdrop
        if #available(iOS 26.0, *) { collectionView.topEdgeEffect.style = .soft }
        homeTitle.text = title
        homeTitle.font = .preferredFont(forTextStyle: .headline)
        homeTitle.accessibilityTraits = .header
        navigationItem.titleView = titleHolder()
        navigationItem.largeTitleDisplayMode = .never
    }

    /// The stage's height under the bars.
    var stageRoom: CGFloat { max(stageGeometry.height - collectionView.adjustedContentInset.top, stageGeometry.isShort ? 120 : 200) }

    func stageConfiguration() -> HomeStageConfiguration {
        HomeStageConfiguration(
            pages: feed.stage.pages.compactMap { page in
                feed.item(id: page.id).map { feed.heroModel(for: $0, bucket: page.isLead ? .hero : page.bucket) }
            },
            index: feed.stage.index(of: stageRest),
            geometry: stageGeometry,
            minimumHeight: stageRoom,
            actions: HomeStageConfiguration.Actions(
                onPrimary: { [weak self] in self?.play(id: $0) },
                onPrimaryTouch: { [weak self] in self?.warm(id: $0, intent: .poised) },
                onDetails: { [weak self] in self?.openDetail(id: $0) },
                menu: { [weak self] in self?.stageMenu(id: $0) },
                onTurn: { [weak self] in self?.stageBackdrop.turn(to: $0) },
                onRest: { [weak self] in self?.stageRested(on: $0) }
            )
        )
    }

    /// Hands the backdrop the stage's pictures; a Home without a stage is lit by nothing and leaves the canvas plain.
    func refreshBackdrop() {
        stageBackdrop.show(
            feed.stage.pages.compactMap { page in
                feed.item(id: page.id).map { item in
                    let model = feed.heroModel(for: item)
                    return HomeStageBackdrop.Page(id: page.id, picturePath: stageGeometry.isUpright ? model.uprightPath : model.backdropPath, light: model.light)
                }
            },
            geometry: stageGeometry
        )
        stageScrolled()
    }

    /// The bar sets its title view's alpha back to 1 when its appearance changes, so the one that fades is inside it.
    private func titleHolder() -> UIView {
        UIStackView(arrangedSubviews: [homeTitle])
    }

    /// The picture follows the rows, and Home's name comes into the bar once the picture has gone from under it.
    func stageScrolled() {
        let scrolled = collectionView.contentOffset.y + collectionView.adjustedContentInset.top
        stageBackdrop.scroll(to: scrolled)
        let shown = feed.stage.pages.isEmpty ? 1 : min(max((scrolled - pictureLeavesTitle) / 44, 0), 1)
        guard homeTitle.alpha != shown else { return }
        homeTitle.alpha = shown
        setNeedsStatusBarAppearanceUpdate()
        homeTitle.accessibilityElementsHidden = shown < 0.5
        navigationItem.showsBarMaterial(shown > 0.5)
    }

    /// How far the rows scroll before nothing of the picture stands behind Home's name: on a dark page it has faded well
    /// before its foot arrives, on a light one it has an edge that goes up with the rows.
    private var pictureLeavesTitle: CGFloat {
        let foot = stageGeometry.height - collectionView.adjustedContentInset.top
        return traitCollection.userInterfaceStyle == .dark ? foot * 0.55 : foot
    }

    /// The stage grows with the window, so a resize or a rotation measures it again; a bar that shrinks while the rows scroll
    /// does not move it. The pass can run inside a snapshot apply, so the stage is reconfigured once it is over rather than
    /// reentrantly.
    func measureStage() {
        let insets = collectionView.adjustedContentInset
        if collectionView.contentOffset.y + insets.top <= 1 || stageGeometry.window != collectionView.bounds.size { stageBar = insets.bottom }
        let geometry = HomeStageGeometry(window: collectionView.bounds.size, bottomBar: stageBar)
        let top = insets.top
        guard geometry != stageGeometry || abs(top - stageTop) > 0.5 else { return }
        stageGeometry = geometry
        stageTop = top
        refreshBackdrop()
        Task { @MainActor [weak self] in self?.reconfigureStage() }
    }

    private func reconfigureStage() {
        var snapshot = dataSource.snapshot()
        let measured = snapshot.itemIdentifiers.filter { $0 == .stage || $0 == .skeleton }
        guard !measured.isEmpty else { return }
        snapshot.reconfigureItems(measured)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    /// Instant Start: the title the viewer turned to is the one they may play next.
    private func stageRested(on id: String) {
        stageRest = id
        guard let item = feed.item(id: id), HomeMediaRules.isPlayable(item) else { return leadRest.moved(onto: nil) }
        let api = api
        leadRest.moved(onto: id) { intent in InstantStart.warm(api: api, item: item, intent: intent) }
    }

    private func stageMenu(id: String) -> UIContextMenuConfiguration? {
        guard let media = feed.item(id: id) else { return nil }
        return UIContextMenuConfiguration(identifier: id as NSString, actionProvider: { [weak self] _ in
            self?.cardMenu(for: media, in: .hero)
        })
    }
}

extension UINavigationItem {
    /// Before iOS 26 a bar draws its own material: none while a picture runs under it, and its usual one once rows do.
    func showsBarMaterial(_ shown: Bool) {
        if #available(iOS 26.0, *) { return }
        let appearance = UINavigationBarAppearance()
        if shown { appearance.configureWithDefaultBackground() } else { appearance.configureWithTransparentBackground() }
        standardAppearance = appearance
        scrollEdgeAppearance = appearance
        compactAppearance = appearance
        compactScrollEdgeAppearance = appearance
    }
}
