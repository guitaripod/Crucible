import AVKit
import UIKit
@testable import Crucible
@testable import CrucibleCore
import CrucibleDesign
@testable import CrucibleStats

@MainActor
enum ShotScript {
    static func run() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await ShotHarness.settle(4)
        await ShotHarness.capture("01-home")
        await reuseHero(tabBar)

        tabBar.select(.library)
        await ShotHarness.settle(3.5)
        await ShotHarness.capture("02-library")
        await ShotHarness.settle(5)
        await ShotHarness.capture("02b-library-settled")
        let library = navigation(tabBar)
        library?.pushViewController(RecentlyWatchedGridViewController(api: api, sectionId: "1", kind: .movie, items: [], artworkAspect: Theme.Size.posterAspect), animated: false)
        await ShotHarness.settle(3)
        await ShotHarness.capture("02c-library-recent-all")
        library?.popViewController(animated: false)

        tabBar.select(.home)
        await ShotHarness.settle(1)
        let home = navigation(tabBar)
        home?.pushViewController(MediaDetailViewController(api: api, ratingKey: "1001", mediaType: "movie"), animated: false)
        await ShotHarness.settle(4)
        await ShotHarness.capture("03-detail")
        scroll(home?.topViewController, to: 560)
        await ShotHarness.settle(1)
        await ShotHarness.capture("03b-detail-scrolled")
        home?.popToRootViewController(animated: false)

        home?.pushViewController(ShowDetailViewController(api: api, showRatingKey: "2001"), animated: false)
        await ShotHarness.settle(4)
        await ShotHarness.capture("04-show")
        scroll(home?.topViewController, to: 470)
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("04b-show-episodes")
        home?.popToRootViewController(animated: false)
        await captureEssentials(api: api, home: home)

        tabBar.select(.search)
        await ShotHarness.settle(1.5)
        if let search = navigation(tabBar)?.topViewController as? SearchViewController {
            await ShotHarness.capture("05a-search-idle")
            let controller = search.navigationItem.searchController
            controller?.searchBar.text = "hal"
            if let controller { search.updateSearchResults(for: controller) }
            await ShotHarness.settle(2.5)
            await ShotHarness.capture("05-search")
            controller?.searchBar.text = "orchard"
            if let controller { search.updateSearchResults(for: controller) }
            await ShotHarness.settle(3)
            await ShotHarness.capture("05b-search-request")
        }

        await openDownloads(on: tabBar, api: api)
        await ShotHarness.capture("06-downloads")
        navigation(tabBar)?.popToRootViewController(animated: false)

        tabBar.select(.you)
        await ShotHarness.settle(2)
        let you = navigation(tabBar)
        await ShotHarness.capture("08-you")

        you?.pushViewController(StatisticsViewController(api: api), animated: false)
        await ShotHarness.settle(14)
        await ShotHarness.capture("07-stats")
        await captureShare(from: you?.topViewController as? StatisticsViewController)
        scroll(you?.topViewController, to: 620)
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("07b-stats-scrolled")
        you?.popToRootViewController(animated: false)

        you?.pushViewController(ActivityHistoryViewController(api: api), animated: false)
        await ShotHarness.settle(3.5)
        await ShotHarness.capture("10-history")
        you?.popToRootViewController(animated: false)

        you?.pushViewController(SettingsViewController(api: api), animated: false)
        await ShotHarness.settle(2.5)
        await ShotHarness.capture("11-settings")
        scroll(you?.topViewController, to: 760)
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("11b-settings-home")
        you?.pushViewController(LibrariesViewController(api: api), animated: false)
        await ShotHarness.settle(3)
        await ShotHarness.capture("11c-libraries")
        you?.popToRootViewController(animated: false)

        you?.pushViewController(ServerDetailViewController(api: api), animated: false)
        await ShotHarness.settle(3)
        await ShotHarness.capture("12-server")
        you?.popToRootViewController(animated: false)

        await playEpisode(api: api, tabBar: tabBar)
        await playRecap(api: api, tabBar: tabBar)

        await ShotHarness.capture("done")
    }

    /// Crucible Server's screens against a running server: Settings before pairing, pairing with the code in
    /// `CRUCIBLE_COMPANION_CODE` at `CRUCIBLE_COMPANION_HOST`, Settings after, and Paper Lanterns' Previously On.
    static func runCompanion() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let environment = ProcessInfo.processInfo.environment
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        CompanionStore.forget()
        await ShotHarness.settle(3)
        let settings = UINavigationController(rootViewController: CompanionViewController())
        settings.modalPresentationStyle = .fullScreen
        tabBar.present(settings, animated: false)
        await ShotHarness.settle(2)
        await ShotHarness.capture("13-companion-setup")
        if let code = environment["CRUCIBLE_COMPANION_CODE"], let host = environment["CRUCIBLE_COMPANION_HOST"],
           let invite = CompanionInvite(code: code, hosts: [host]) {
            _ = try? await PreviouslyOnRequest.pair(invite, deviceName: "Shot Harness", platform: "ios")
        }
        settings.setViewControllers([CompanionViewController()], animated: false)
        await ShotHarness.settle(6)
        await ShotHarness.capture("13b-companion-paired")
        settings.dismiss(animated: false)
        await ShotHarness.settle(1)
        let model = try? await ShowDetailLoader.load(api: api, showRatingKey: "2005", initialSeasonKey: nil, selectedSeasonKey: { nil }, onShow: { _ in })
        if let model {
            PreviouslyOnViewController.present(for: model, from: tabBar)
            await ShotHarness.settle(2)
            await ShotHarness.capture("13c-previously-on-writing")
            await ShotHarness.settle(40)
            await ShotHarness.capture("13d-previously-on")
        }
        await ShotHarness.capture("done")
    }

    /// Only the Essentials and Skip Recap scenes, for capturing them in every app language without the whole tour.
    static func runEssentials() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await ShotHarness.settle(3)
        tabBar.select(.home)
        await ShotHarness.settle(1)
        await captureEssentials(api: api, home: navigation(tabBar))
        await playRecap(api: api, tabBar: tabBar)
        await ShotHarness.capture("done")
    }

    /// Only the screens Trakt and Seerr change (a title's page, Search and Statistics with its share preview), for capturing them
    /// in every app language without the whole tour.
    static func runIntegrations() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await settleStatistics()
        tabBar.select(.home)
        await ShotHarness.settle(1)
        let home = navigation(tabBar)
        home?.pushViewController(MediaDetailViewController(api: api, ratingKey: "1001", mediaType: "movie"), animated: false)
        await ShotHarness.settle(4)
        await ShotHarness.capture("03-detail")
        home?.popToRootViewController(animated: false)

        tabBar.select(.search)
        await ShotHarness.settle(1.5)
        if let search = navigation(tabBar)?.topViewController as? SearchViewController, let controller = search.navigationItem.searchController {
            for (query, name) in [("hal", "05-search"), ("orchard", "05b-search-request")] {
                controller.searchBar.text = query
                search.updateSearchResults(for: controller)
                await ShotHarness.settle(3)
                await ShotHarness.capture(name)
            }
        }

        tabBar.select(.you)
        await ShotHarness.settle(2)
        let you = navigation(tabBar)
        await ShotHarness.capture("08-you")
        you?.pushViewController(StatisticsViewController(api: api), animated: false)
        await ShotHarness.settle(14)
        await ShotHarness.capture("07-stats")
        await captureShare(from: you?.topViewController as? StatisticsViewController)
        await ShotHarness.capture("done")
    }

    /// Waits until Statistics has read every play's length from the server (up to six minutes), as it has by the time the whole
    /// tour reaches it, so the hero counts every play instead of estimating.
    private static func settleStatistics() async {
        for _ in 0..<180 {
            if let snapshot = try? await StatsManager.shared.store?.snapshot(range: .year, source: .everything),
               snapshot.overview.coverage >= 0.99, !snapshot.traktImportPending { break }
            await ShotHarness.settle(2)
        }
    }

    /// Paper Lanterns with its demo guide: the one-time offer, then the list with the anime-only episodes skipped.
    private static func captureEssentials(api: APIClient, home: UINavigationController?) async {
        UserDefaults.standard.set(true, forKey: DemoMode.activeKey)
        home?.pushViewController(ShowDetailViewController(api: api, showRatingKey: "2005"), animated: false)
        await ShotHarness.settle(4)
        await ShotHarness.capture("04c-essentials-offer")
        await EssentialsCenter.shared.save(EssentialsChoice(level: .skipAnimeOnly, offered: true), showRatingKey: "2005")
        home?.popToRootViewController(animated: false)
        home?.pushViewController(ShowDetailViewController(api: api, showRatingKey: "2005"), animated: false)
        await ShotHarness.settle(4)
        await ShotHarness.capture("04d-essentials-on")
        scroll(home?.topViewController, to: 470)
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("04e-essentials-list")
        await EssentialsCenter.shared.save(EssentialsChoice(offered: true), showRatingKey: "2005")
        home?.popToRootViewController(animated: false)
        UserDefaults.standard.set(false, forKey: DemoMode.activeKey)
    }

    /// An anime episode of Paper Lanterns in landscape, filling the screen, paused inside its Opening chapter and then its
    /// Recap chapter, so the player shows Skip Intro and Skip Recap from the file's own chapter names.
    static func playRecap(api: APIClient, tabBar: TabBarController) async {
        tabBar.presentedViewController?.dismiss(animated: false)
        await ShotHarness.settle(2)
        guard let season = try? await api.requestContainer(.children(ratingKey: "2005")).Metadata?.first,
              let episodes = try? await api.requestContainer(.children(ratingKey: season.id)).Metadata,
              let item = episodes.first(where: { $0.index == 7 }) else { return }
        let coordinator = Theme.quickPlay(api: api, item: item, from: tabBar)
        await ShotHarness.settle(6)
        DemoShotScript.rotate(to: .landscapeRight)
        await ShotHarness.settle(3)
        for (seconds, name) in [(40.0, "09b-skip-intro"), (100.0, "09b-skip-recap")] {
            guard let player = tabBar.presentedViewController as? AVPlayerViewController else { break }
            player.videoGravity = .resizeAspectFill
            player.player?.play()
            await player.player?.seek(to: CMTime(seconds: seconds, preferredTimescale: 600))
            await ShotHarness.settle(4)
            player.player?.pause()
            await ShotHarness.settle(1)
            await ShotHarness.capture(name)
        }
        await scrubPreview(on: tabBar)
        DemoShotScript.rotate(to: .portrait)
        withExtendedLifetime(coordinator) {}
    }

    /// The player paused past the middle of the episode with its controls up and the scrubber's preview standing over
    /// the thumb under a finger: the picture, the time and the chapter of that moment. The system player shows its
    /// controls and its scrubbing state only for a touch, so the runner is asked to bring the scrubber up, put a finger on
    /// it and hold it through the capture, again until the preview says the scrub took: a finger that comes down after
    /// the controls have faded only brings them back.
    private static func scrubPreview(on tabBar: TabBarController) async {
        guard let player = tabBar.presentedViewController as? AVPlayerViewController, let item = player.player?.currentItem,
              item.duration.seconds.isFinite else { return }
        let place = 0.62
        await player.player?.seek(to: CMTime(seconds: item.duration.seconds * place, preferredTimescale: 600))
        player.player?.pause()
        await ShotHarness.settle(1.5)
        for _ in 0..<8 {
            await ShotHarness.capture("press-scrubber")
            await ShotHarness.settle(0.9)
            if PlayerCoordinator.current?.scrubPreview?.debugIsScrubbing == true { break }
            await ShotHarness.capture("release-scrubber")
            await ShotHarness.settle(0.5)
        }
        await ShotHarness.settle(0.5)
        await ShotHarness.capture("09c-scrub-preview")
        await ShotHarness.capture("release-scrubber")
    }

    /// Downloads the way a phone reaches it, from its row on You: it has a tab only where a sidebar can hold one.
    static func openDownloads(on tabBar: TabBarController, api: APIClient) async {
        tabBar.select(.you)
        await ShotHarness.settle(1.5)
        navigation(tabBar)?.pushViewController(DownloadsViewController(api: api), animated: false)
        await ShotHarness.settle(2.5)
    }

    static func navigation(_ tabBar: TabBarController) -> UINavigationController? {
        tabBar.selectedViewController as? UINavigationController
    }

    /// Saves both share posters at full resolution, then opens the preview sheet for a screenshot.
    private static func captureShare(from stats: StatisticsViewController?) async {
        guard let stats else { return }
        let content = await stats.shareContent()
        let renderer = WrappedShareCardRenderer()
        for format in WrappedShareCardRenderer.Format.allCases {
            let png = renderer.render(content, format: format).pngData()
            try? png?.write(to: URL(fileURLWithPath: "\(ShotHarness.signalDirectory)/share-\(format.title.lowercased()).png"))
        }
        stats.shareWrapped(from: nil)
        await ShotHarness.settle(3)
        await ShotHarness.capture("07c-share-preview")
        let preview = (stats.presentedViewController as? UINavigationController)?.viewControllers.first as? WrappedSharePreviewViewController
        preview?.select(.square)
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("07d-share-square")
        stats.dismiss(animated: false)
        await ShotHarness.settle(1)
        stats.selectRange(.week)
        await ShotHarness.settle(3)
        if let collection = firstCollectionView(in: stats.view) {
            collection.setContentOffset(CGPoint(x: 0, y: 1500), animated: false)
        }
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("07e-stats-week")
        stats.selectRange(.year)
        await ShotHarness.settle(2)
    }

    /// Scrolls Home far enough that the hero cell is recycled, then back, so the capture shows the
    /// card as it measures when it is dequeued again with its artwork already cached.
    private static func reuseHero(_ tabBar: TabBarController) async {
        guard let collection = firstCollectionView(in: navigation(tabBar)?.topViewController?.view) else { return }
        let bottom = collection.contentSize.height - collection.bounds.height + collection.adjustedContentInset.bottom
        collection.setContentOffset(CGPoint(x: 0, y: max(-collection.adjustedContentInset.top, bottom)), animated: false)
        await ShotHarness.settle(1.5)
        collection.setContentOffset(CGPoint(x: 0, y: -collection.adjustedContentInset.top), animated: false)
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("01b-home-reuse")
    }

    private static func firstCollectionView(in view: UIView?) -> UICollectionView? {
        guard let view else { return nil }
        if let collection = view as? UICollectionView { return collection }
        return view.subviews.lazy.compactMap { firstCollectionView(in: $0) }.first
    }

    static func scroll(_ viewController: UIViewController?, to offset: CGFloat) {
        guard let collection = (viewController as? UICollectionViewController)?.collectionView else { return }
        collection.setContentOffset(CGPoint(x: 0, y: offset - collection.adjustedContentInset.top), animated: false)
    }

    private static func playEpisode(api: APIClient, tabBar: TabBarController) async {
        guard let container = try? await api.requestContainer(.metadata(ratingKey: "4013")),
              let item = container.Metadata?.first else { return }
        tabBar.select(.home)
        await ShotHarness.settle(1)
        let coordinator = Theme.quickPlay(api: api, item: item, from: tabBar)
        _ = coordinator
        await ShotHarness.settle(5)
        let debugPath = "\(ShotHarness.signalDirectory)/player-debug.txt"
        var debug = "presented: \(String(describing: tabBar.presentedViewController))\n"
        if let scene = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight)) { error in
                try? "geometry error: \(error)".write(toFile: debugPath + ".err", atomically: true, encoding: .utf8)
            }
            debug += "scene orientation: \(scene.interfaceOrientation.rawValue)\n"
        }
        tabBar.presentedViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        tabBar.setNeedsUpdateOfSupportedInterfaceOrientations()
        await ShotHarness.settle(26)
        if let player = tabBar.presentedViewController as? AVPlayerViewController {
            player.player?.pause()
            player.showsPlaybackControls = false
            player.showsPlaybackControls = true
        }
        debug += "after: \(ShotHarness.rootWindow?.windowScene?.interfaceOrientation.rawValue ?? -1) bounds \(ShotHarness.rootWindow?.bounds ?? .zero)\n"
        try? debug.write(toFile: debugPath, atomically: true, encoding: .utf8)
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("09-player")
        withExtendedLifetime(coordinator) {}
    }
}
