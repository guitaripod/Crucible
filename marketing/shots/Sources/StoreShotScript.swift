import AVKit
import UIKit
@testable import Crucible
@testable import CrucibleCore
import CrucibleDesign
@testable import CrucibleStats

/// The screens the store images are made from and nothing else, in one launch: Home, a library, a title and its Trakt
/// community, the Essentials offer, a search that finds what the server lacks, Downloads, What to Watch, Previously On,
/// Statistics and its poster, and the player's Skip buttons. A third of the whole tour's time, which matters when every
/// app language is shot on every Duo display.
@MainActor
enum StoreShotScript {
    static func run() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await ShotHarness.settle(4)
        await ShotHarness.capture("01-home")

        if wants("02b-library-settled") {
            tabBar.select(.library)
            await ShotHarness.settle(8.5)
            await ShotHarness.capture("02b-library-settled")
        }

        tabBar.select(.home)
        await ShotHarness.settle(1)
        let home = ShotScript.navigation(tabBar)
        if wants("03-detail", "17-community") { await title(api: api, home: home) }
        if wants("19-fight-card") { await fightCard(api: api, home: home) }
        if wants("04c-essentials-offer") { await essentialsOffer(api: api, home: home) }
        if wants("05b-search-request") { await missingTitle(tabBar: tabBar) }
        if wants("20-own-words") { await ownWords(tabBar: tabBar) }
        if wants("21-covered", "21b-covered-episodes") { await covered(api: api, tabBar: tabBar) }

        if wants("06-downloads") {
            await ShotScript.openDownloads(on: tabBar, api: api)
            await ShotHarness.capture("06-downloads")
            ShotScript.navigation(tabBar)?.popToRootViewController(animated: false)
        }

        if wants("15-what-to-watch", "16-previously-on") { await WatchShotScript.scenes(tabBar: tabBar, api: api) }
        if wants("07-stats", "07c-share-preview") { await statistics(tabBar: tabBar, api: api) }
        if wants("09b-skip-recap", "09c-scrub-preview") { await ShotScript.playRecap(api: api, tabBar: tabBar) }
        if wants("18-livetv") { await liveTV(tabBar: tabBar, api: api) }
        if wants("22-eye-comfort", "23-film") { await eyeComfort(api: api, tabBar: tabBar) }
        await ShotHarness.capture("done")
    }

    /// The screens of 3.0's store pictures (SHOT_SCRIPT=three): Home from a Plex and a Jellyfin server, a Matroska film played as it is with
    /// what its stream is made of, a film found by one of its scenes, the channels made from the library, and a film watched with
    /// somebody else, for which `marketing/shots/noor.mjs` is the somebody. Then what its store pictures keep from before.
    static func runThree() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        let held = isSideways(tabBar)
        await ShotHarness.settle(8)
        if wants("01-home") { await ShotHarness.capture("01-home") }
        if wants("24-sidebar") { await sidebar(tabBar: tabBar) }
        if wants("24c-servers") { await servers(tabBar: tabBar, api: api) }
        if wants("20-own-words") { await ownWords(tabBar: tabBar) }
        if wants("26-library-channels") { await libraryChannels(tabBar: tabBar, api: api) }
        if wants("25-original") { await original(tabBar: tabBar, api: api) }
        if wants("27-together") { await together(tabBar: tabBar) }
        if !held { await standUpright(tabBar) }
        let home = ShotScript.navigation(tabBar)
        if wants("04c-essentials-offer") { await essentialsOffer(api: api, home: home) }
        if wants("17-community") { await title(api: api, home: home) }
        if wants("15-what-to-watch") { await WatchShotScript.scenes(tabBar: tabBar, api: api) }
        if wants("06-downloads") {
            await ShotScript.openDownloads(on: tabBar, api: api)
            await ShotHarness.capture("06-downloads")
        }
        if wants("23-film") { await eyeComfort(api: api, tabBar: tabBar) }
        await ShotHarness.capture("done")
    }

    /// Home pushed aside, with the libraries of every server in the panel.
    private static func sidebar(tabBar: TabBarController) async {
        tabBar.homeSidebar.open()
        await ShotHarness.settle(3)
        await ShotHarness.capture("24-sidebar")
        _ = tabBar.homeSidebar.debugScrollToEnd()
        await ShotHarness.settle(2)
        await ShotHarness.capture("24b-sidebar-end")
        tabBar.homeSidebar.close()
        await ShotHarness.settle(1)
    }

    /// The page of the servers: each with its own name, what keeps them in step, and the way to move from one to another.
    private static func servers(tabBar: TabBarController, api: APIClient) async {
        tabBar.select(.you)
        await ShotHarness.settle(1)
        let you = ShotScript.navigation(tabBar)
        you?.popToRootViewController(animated: false)
        you?.pushViewController(ServerDetailViewController(api: api), animated: false)
        InStep.shared.setOn(true)
        await ShotHarness.settle(6)
        await ShotHarness.capture("24c-servers")
        you?.popToRootViewController(animated: false)
        tabBar.select(.home)
        await ShotHarness.settle(1)
    }

    /// The film fills the phone, over what it is and how it reaches the screen. The simulator has no hardware decoder, so the server's
    /// converter plays it there (docs/ORIGINAL_FILES.md); the panel says what it says on a device, where the file is opened as it is.
    /// Needs the mock started with `MOCK_ORIGINAL=1003 MOCK_ORIGINAL_DISC=1`.
    private static func original(tabBar: TabBarController, api: APIClient) async {
        guard let item = try? await api.requestContainer(.metadata(ratingKey: "1003")).Metadata?.first else { return }
        let coordinator = Theme.quickPlay(api: api, item: item, from: tabBar)
        await ShotHarness.settle(8)
        guard let playing = PlayerCoordinator.current, let player = tabBar.presentedViewController as? AVPlayerViewController,
              let stream = playing.session.stream else { return }
        player.videoGravity = .resizeAspectFill
        let sections = TitleInfo.sections(
            stream: openedHere(stream), route: .local, quality: .original, audioId: stream.audioTracks.first?.id,
            subtitleId: stream.subtitles.first?.id, detail: nil, durationSecs: nil
        )
        let panel = TitleInfoViewController(sections: sections, from: playing.moreButton?.anchor)
        player.present(panel, animated: false)
        await ShotHarness.settle(3)
        await ShotHarness.capture("25-original")
        playing.close()
        await ShotHarness.settle(3)
        withExtendedLifetime(coordinator) {}
    }

    private static func openedHere(_ stream: ResolvedStream) -> ResolvedStream {
        ResolvedStream(
            url: stream.url, isDirectPlay: true, sessionId: stream.sessionId, subtitles: stream.subtitles, audioTracks: stream.audioTracks,
            markers: stream.markers, media: stream.media, chosenSubtitleId: stream.subtitles.first?.id,
            chosenAudioStreamId: stream.audioTracks.first?.id, subtitleDelivery: .drawn, isOriginal: true
        )
    }

    private static func libraryChannels(tabBar: TabBarController, api: APIClient) async {
        LiveTVPreferences.showsLibraryChannels = true
        tabBar.select(.home)
        await ShotHarness.settle(1)
        let home = ShotScript.navigation(tabBar)
        home?.popToRootViewController(animated: false)
        let guide = UIDevice.current.userInterfaceIdiom == .pad ? tabBar.openLiveTV() : pushedGuide(on: home, api: api)
        await ShotHarness.settle(10)
        _ = guide?.debugShowLibraryChannels()
        await ShotHarness.settle(4)
        await ShotHarness.capture("26-library-channels")
        home?.popToRootViewController(animated: false)
    }

    private static func pushedGuide(on home: UINavigationController?, api: APIClient) -> LiveTVViewController {
        let guide = LiveTVViewController(context: LiveTVGuide.Context.current(api: api), api: api)
        home?.pushViewController(guide, animated: false)
        return guide
    }

    /// The invitation on Home, then both players in landscape at the second the other viewer paused: this one still says who joined, the
    /// other viewer's says nothing, as nobody is told of their own coming.
    private static func together(tabBar: TabBarController) async {
        tabBar.select(.home)
        for _ in 0..<40 where tabBar.homeScreen?.invitations.isEmpty != false { await ShotHarness.settle(1) }
        await ShotHarness.capture("27-invited")
        guard let home = tabBar.homeScreen, let group = home.invitations.first else { return }
        home.join(group.id)
        await ShotHarness.settle(4)
        if !isSideways(tabBar) { DemoShotScript.rotate(to: .landscapeRight) }
        guard let player = tabBar.presentedViewController as? AVPlayerViewController else { return }
        player.videoGravity = .resizeAspectFill
        for _ in 0..<60 where card(over: player)?.accessibilityLabel != TogetherCopy.joined("Noor") { await ShotHarness.settle(0.5) }
        await standsStill(player)
        await ShotHarness.capture("tap-center-together")
        await ShotHarness.settle(3)
        let held = hold(card(over: player))
        await ShotHarness.capture("27-together")
        held.cancel()
        card(over: player)?.alpha = 0
        await ShotHarness.capture("27b-together")
        PlayerCoordinator.current?.close()
        for _ in 0..<20 where tabBar.presentedViewController != nil { await ShotHarness.settle(0.5) }
    }

    /// Whether the app stands wider than it is high, as on an iPad or an iPhone Duo somebody has turned.
    private static func isSideways(_ tabBar: UIViewController) -> Bool { tabBar.view.bounds.width > tabBar.view.bounds.height }

    /// Back to portrait once the player has left: asked for while it still covers the screen, the turn is refused.
    private static func standUpright(_ tabBar: UIViewController) async {
        for _ in 0..<10 where isSideways(tabBar) {
            DemoShotScript.rotate(to: .portrait)
            await ShotHarness.settle(1.5)
        }
    }

    /// Waits until the film has been paused for five seconds: it also stops for a moment whenever the group waits for somebody's player.
    private static func standsStill(_ player: AVPlayerViewController) async {
        var still = 0
        for _ in 0..<100 where still < 10 {
            await ShotHarness.settle(0.5)
            still = player.player?.timeControlStatus == .paused ? still + 1 : 0
        }
    }

    /// Keeps the line up until the picture is taken, whatever the group says in the meantime.
    private static func hold(_ card: UIView?) -> Task<Void, Never> {
        Task {
            while !Task.isCancelled {
                card?.layer.removeAllAnimations()
                card?.alpha = 1
                try? await Task.sleep(for: .milliseconds(30))
            }
        }
    }

    private static func card(over player: AVPlayerViewController) -> UIView? {
        var left: [UIView] = player.view.window.map { [$0] } ?? [player.view]
        while let view = left.popLast() {
            if view is TogetherCard { return view }
            left += view.subviews
        }
        return nil
    }

    /// The screens `CRUCIBLE_ONLY` names, comma separated, or nil for all of them. A Duo state's pictures come from three or
    /// four screens, so each state is shot in every language in a fraction of the whole run's time.
    private static let only: Set<String>? = ProcessInfo.processInfo.environment["CRUCIBLE_ONLY"]
        .map { Set($0.split(separator: ",").map(String.init)) }

    private static func wants(_ screens: String...) -> Bool {
        guard let only else { return true }
        return !only.isDisjoint(with: screens)
    }

    /// A film's page, then its Trakt community further down the same page.
    private static func title(api: APIClient, home: UINavigationController?) async {
        let detail = MediaDetailViewController(api: api, ratingKey: "1001", mediaType: "movie")
        home?.pushViewController(detail, animated: false)
        await ShotHarness.settle(4)
        await ShotHarness.capture("03-detail")
        await community(on: detail)
        home?.popToRootViewController(animated: false)
    }

    /// A search that finds what the server lacks and offers to request it.
    private static func missingTitle(tabBar: TabBarController) async {
        tabBar.select(.search)
        await ShotHarness.settle(1.5)
        guard let search = ShotScript.navigation(tabBar)?.topViewController as? SearchViewController else { return }
        await look(for: "orchard", in: search)
        await ShotHarness.capture("05b-search-request")
        search.navigationItem.searchController?.isActive = false
    }

    /// Only Eye Comfort, for adding its two lights to a set without the whole store run (SHOT_SCRIPT=eyecomfort).
    static func runEyeComfort() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await ShotHarness.settle(3)
        await eyeComfort(api: api, tabBar: tabBar)
        await ShotHarness.capture("done")
    }

    /// Eye Comfort's page in both lights, then one still moment of a film without a light, in Evening and in Bedtime. The film
    /// fills the screen in landscape with nothing over it, so its three pictures hold no words and serve every language.
    private static func eyeComfort(api: APIClient, tabBar: TabBarController) async {
        tabBar.presentedViewController?.dismiss(animated: false)
        await ShotHarness.settle(1)
        EyeComfort.forget()
        tabBar.select(.you)
        await ShotHarness.settle(1.5)
        let you = ShotScript.navigation(tabBar)
        you?.popToRootViewController(animated: false)
        you?.pushViewController(EyeComfortViewController(), animated: false)
        for (level, name) in [(EyeComfort.Level.evening, "22-eye-comfort"), (.bedtime, "22b-eye-comfort-bedtime")] {
            EyeComfort.set(level)
            await ShotHarness.settle(2)
            await ShotHarness.capture(name)
        }
        you?.popToRootViewController(animated: false)
        await filmInBothLights(api: api, tabBar: tabBar)
        EyeComfort.forget()
    }

    private static func filmInBothLights(api: APIClient, tabBar: TabBarController) async {
        EyeComfort.set(.off)
        guard let item = try? await api.requestContainer(.metadata(ratingKey: "1001")).Metadata?.first else { return }
        let coordinator = Theme.quickPlay(api: api, item: item, from: tabBar)
        await ShotHarness.settle(6)
        DemoShotScript.rotate(to: .landscapeRight)
        await ShotHarness.settle(3)
        if let player = tabBar.presentedViewController as? AVPlayerViewController {
            player.videoGravity = .resizeAspectFill
            await player.player?.seek(to: CMTime(seconds: 30, preferredTimescale: 600))
            await ShotHarness.settle(4)
            player.player?.pause()
            player.showsPlaybackControls = false
            for (level, name) in [(EyeComfort.Level.off, "23-film"), (.evening, "23b-film-evening"), (.bedtime, "23c-film-bedtime")] {
                EyeComfort.set(level)
                await ShotHarness.settle(1.5)
                await ShotHarness.capture(name)
            }
        }
        DemoShotScript.rotate(to: .portrait)
        tabBar.presentedViewController?.dismiss(animated: false)
        await ShotHarness.settle(1)
        withExtendedLifetime(coordinator) {}
    }

    /// Only the screens 2.22.0 brings, a search in the viewer's own words and a show with Spoilers & Scores on, for adding
    /// them to a set without the whole store run (SHOT_SCRIPT=words).
    static func runWords() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await ShotHarness.settle(3)
        await ownWords(tabBar: tabBar)
        await covered(api: api, tabBar: tabBar)
        await ShotHarness.capture("done")
    }

    /// What somebody would type to find the scene with the map in the lighthouse, in the language the app is shown in.
    private static let rememberedScene = [
        "da": "kort gemt i et fyrtårn", "de": "Karte im Leuchtturm versteckt", "es": "mapa escondido en un faro",
        "fi": "majakkaan piilotettu kartta", "fr": "carte cachée dans un phare", "is": "kort falið í vita",
        "it": "mappa nascosta in un faro", "ja": "灯台に隠された地図", "ko": "등대에 숨겨진 지도", "nb": "kart gjemt i et fyrtårn",
        "pl": "mapa ukryta w latarni", "pt-BR": "mapa escondido em um farol", "sv": "karta gömd i en fyr",
        "zh-Hans": "藏在灯塔里的地图", "zh-Hant": "藏在燈塔裡的地圖",
    ]

    /// A search no title answers, with the answer Crucible Server would give scripted by `CRUCIBLE_FIND=picture`: the
    /// episode it means, why, and the button that plays the scene. Without that switch the search stays empty.
    private static func ownWords(tabBar: TabBarController) async {
        guard ProcessInfo.processInfo.environment["CRUCIBLE_FIND"] != nil else { return }
        tabBar.select(.search)
        await ShotHarness.settle(1.5)
        guard let search = ShotScript.navigation(tabBar)?.topViewController as? SearchViewController else { return }
        await look(for: rememberedScene[Bundle.main.preferredLocalizations.first ?? "en"] ?? "map hidden in a lighthouse", in: search)
        await ShotHarness.settle(4)
        await ShotHarness.capture("20-own-words")
        search.navigationItem.searchController?.isActive = false
        await ShotHarness.settle(1)
    }

    /// Ironwood's third season, not watched yet, with its scores, synopsis and episodes covered.
    private static func covered(api: APIClient, tabBar: TabBarController) async {
        tabBar.select(.home)
        await ShotHarness.settle(1)
        CoverBook.shared.apply(.everythingCovered)
        let home = ShotScript.navigation(tabBar)
        home?.pushViewController(ShowDetailViewController(api: api, showRatingKey: "2004"), animated: false)
        await ShotHarness.settle(4)
        await ShotHarness.capture("21-covered")
        ShotScript.scroll(home?.topViewController, to: 210)
        await ShotHarness.settle(1.5)
        await ShotHarness.capture("21b-covered-episodes")
        home?.popToRootViewController(animated: false)
        CoverBook.shared.apply(.everythingShown)
    }

    /// Only Live TV's guide, for adding its screen to a set in every language without the whole run (SHOT_SCRIPT=livetv).
    static func runLiveTV() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await ShotHarness.settle(3)
        await liveTV(tabBar: tabBar, api: api)
        await ShotHarness.capture("done")
    }

    /// The guide with the mock's antenna and Plex's free channels, the airing on now shown above it. The player the
    /// recap shots leave up is closed first, or it covers the guide.
    private static func liveTV(tabBar: TabBarController, api: APIClient) async {
        tabBar.presentedViewController?.dismiss(animated: false)
        await ShotHarness.settle(2)
        tabBar.select(.home)
        await ShotHarness.settle(1)
        let home = ShotScript.navigation(tabBar)
        home?.popToRootViewController(animated: false)
        home?.pushViewController(LiveTVViewController(context: LiveTVGuide.Context.current(api: api), api: api), animated: false)
        await ShotHarness.settle(9)
        await ShotHarness.capture("18-livetv")
        home?.popToRootViewController(animated: false)
    }

    /// Only the library and the player, the screens 2.14.0 changed (the folder button, the scrubber's preview), for
    /// shooting them again on every display and in every language without the whole store run.
    static func runFresh() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await ShotHarness.settle(3)
        tabBar.select(.library)
        await ShotHarness.settle(8.5)
        await ShotHarness.capture("02b-library-settled")
        tabBar.select(.home)
        await ShotHarness.settle(1)
        await ShotScript.playRecap(api: api, tabBar: tabBar)
        await ShotHarness.capture("done")
    }

    /// Only the title's Trakt community, for adding its screen to a set, on every Duo display and in every language, without
    /// the whole store run.
    static func runCommunity() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await ShotHarness.settle(3)
        let detail = MediaDetailViewController(api: api, ratingKey: "1001", mediaType: "movie")
        ShotScript.navigation(tabBar)?.pushViewController(detail, animated: false)
        await ShotHarness.settle(4)
        await community(on: detail)
        await ShotHarness.capture("done")
    }

    /// Only the fight card, for adding its screen to a set in every language without the whole store run
    /// (SHOT_SCRIPT=fightcard).
    static func runFightCard() async {
        guard let tabBar = await ShotHarness.waitForTabBar() else { return }
        let api = APIClient(baseURL: ServerBootstrap.connection()!.serverURI, token: "mock-token")
        await ShotHarness.settle(3)
        await fightCard(api: api, home: ShotScript.navigation(tabBar))
        await ShotHarness.capture("done")
    }

    /// The mock's invented fight night with its card read from the mock in place of a paired Crucible Server: the main
    /// event with both fighters in their corners under the page's heading, the rest of the main card below it.
    private static func fightCard(api: APIClient, home: UINavigationController?) async {
        SportsCards.stagedSource = await api.baseURL.appendingPathComponent("crucible/card")
        let detail = MediaDetailViewController(api: api, ratingKey: "9100", mediaType: "movie")
        home?.pushViewController(detail, animated: false)
        await ShotHarness.settle(5)
        await bring(headerTitled: SportsCardFormat.cardTitle, toTheTopOf: detail, gap: 0)
        await ShotHarness.settle(4)
        await ShotHarness.capture("19-fight-card")
        home?.popToRootViewController(animated: false)
    }

    /// The title's Trakt community with its header just under the navigation bar: Trakt's score and how the votes spread,
    /// who is watching, what people say and the first comments.
    private static func community(on detail: MediaDetailViewController) async {
        await bring(headerTitled: TraktCommunityCopy.title, toTheTopOf: detail)
        await ShotHarness.settle(3)
        await ShotHarness.capture("17-community")
    }

    /// Scrolls `detail` until the section headed `title` sits `gap` points under the navigation bar. The page is walked
    /// down until the header is laid out, because the sections below the fold have no views until then.
    private static func bring(headerTitled title: String, toTheTopOf detail: MediaDetailViewController, gap: CGFloat = 12) async {
        guard let collection = detail.collectionView else { return }
        var found = header(titled: title, in: collection)
        for _ in 0..<40 where found == nil {
            let next = min(collection.contentOffset.y + collection.bounds.height * 0.5, lowestOffset(of: collection))
            collection.setContentOffset(CGPoint(x: 0, y: next), animated: false)
            collection.layoutIfNeeded()
            await ShotHarness.settle(0.4)
            found = header(titled: title, in: collection)
        }
        guard let found else { return }
        let top = found.frame.minY - collection.adjustedContentInset.top - gap
        collection.setContentOffset(CGPoint(x: 0, y: min(top, lowestOffset(of: collection))), animated: false)
    }

    private static func header(titled title: String, in collection: UICollectionView) -> UIView? {
        collection.visibleSupplementaryViews(ofKind: UICollectionView.elementKindSectionHeader)
            .filter { (($0 as? UICollectionViewCell)?.contentConfiguration as? SectionHeaderConfiguration)?.title == title }
            .min { $0.frame.minY < $1.frame.minY }
    }

    private static func lowestOffset(of collection: UICollectionView) -> CGFloat {
        max(-collection.adjustedContentInset.top, collection.contentSize.height - collection.bounds.height + collection.adjustedContentInset.bottom)
    }

    /// Searches the way a person does, through an active search field, so the bar lays out its scope buttons above
    /// the results. Text set on an idle bar shows the buttons over the first result instead, which no one ever sees.
    private static func look(for query: String, in search: SearchViewController) async {
        search.activateSearchField()
        await ShotHarness.settle(1.5)
        guard let controller = search.navigationItem.searchController else { return }
        controller.searchBar.text = query
        search.updateSearchResults(for: controller)
        await ShotHarness.settle(3)
        controller.searchBar.resignFirstResponder()
        await ShotHarness.settle(1)
    }

    /// Statistics and its poster once the counting has settled, so the hours are the same on every display and in
    /// every language instead of an estimate caught partway.
    private static func statistics(tabBar: TabBarController, api: APIClient) async {
        tabBar.select(.you)
        await ShotHarness.settle(2)
        let you = ShotScript.navigation(tabBar)
        await countedAsFarAsALaunchGoes()
        let statistics = StatisticsViewController(api: api)
        you?.pushViewController(statistics, animated: false)
        await ShotHarness.settle(8)
        await ShotHarness.capture("07-stats")
        statistics.shareWrapped(from: nil)
        await ShotHarness.settle(3)
        await ShotHarness.capture("07c-share-preview")
        statistics.dismiss(animated: false)
        await ShotHarness.settle(1)
        you?.popToRootViewController(animated: false)
    }

    /// Waits until Statistics has counted every play, or as many as one launch counts: the share that is counted
    /// stops rising when the launch's allowance of titles is used up, at the same point on every run.
    private static func countedAsFarAsALaunchGoes() async {
        var last = -1.0
        var unchanged = 0
        for _ in 0..<120 {
            let snapshot = try? await StatsManager.shared.store?.snapshot(range: .year, source: .everything)
            let counted = snapshot?.overview.coverage ?? 0
            if counted >= 1, snapshot?.traktImportPending == false { return }
            unchanged = counted == last && counted > 0.5 ? unchanged + 1 : 0
            if unchanged >= 6 { return }
            last = counted
            await ShotHarness.settle(2)
        }
    }

    /// Paper Lanterns with its demo guide, showing the one-time offer to skip its anime-only episodes.
    private static func essentialsOffer(api: APIClient, home: UINavigationController?) async {
        UserDefaults.standard.set(true, forKey: DemoMode.activeKey)
        home?.pushViewController(ShowDetailViewController(api: api, showRatingKey: "2005"), animated: false)
        await ShotHarness.settle(4)
        await ShotHarness.capture("04c-essentials-offer")
        home?.popToRootViewController(animated: false)
        UserDefaults.standard.set(false, forKey: DemoMode.activeKey)
    }
}
