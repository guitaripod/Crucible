import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import os
@preconcurrency import UIKit

extension HomeViewController {
    func showAllAsks() {
        navigationController?.pushViewController(RateWatchedViewController(api: api), animated: true)
    }

    func showAll(_ bucket: HomeBucket) {
        let grid = HomeSectionGridViewController(
            api: api,
            title: feed.arrangement.title(for: bucket),
            bucket: bucket,
            items: feed.arrangement.items(for: bucket),
            onChange: { [weak self] in self?.loadData() }
        )
        grid.onAppear = { [weak self] in
            guard let self, serverState?.takeStale() == true else { return }
            loadData()
        }
        sectionGrid = grid
        navigationController?.pushViewController(grid, animated: true)
    }

    func openDetail(id: String) {
        guard let media = feed.item(id: id) else { return }
        HomeMediaActions.openDetail(media, api: api, from: navigationController)
    }

    /// The title the Home hero offers to resume or start, for the demo tour's "Show me".
    /// Opens What to Watch on top of Home, as its bar button does.
    func openWhatToWatch() {
        guard !(navigationController?.topViewController is WhatToWatchViewController) else { return }
        navigationController?.pushViewController(WhatToWatchViewController(api: api), animated: true)
    }

    /// Opens Clips over Home, cut from what Home holds now and what was just added to the server. A clip's title plays, or
    /// its page opens, here once the feed has closed.
    func openClips() {
        guard presentedViewController == nil else { return }
        leadRest.moved(onto: nil)
        let feed = feed
        let clips = ClipsViewController(
            api: api,
            load: { await feed.clips() },
            onPlay: { [weak self] item, position in
                guard let self else { return }
                playerCoordinator = Theme.quickPlay(api: api, item: item, from: self, resumePosition: position)
            },
            onDetails: { [weak self] item in
                guard let self else { return }
                HomeMediaActions.openDetail(item, api: api, from: navigationController)
            },
            onClose: { [weak self] in
                Task { @MainActor in self?.clipsDidClose() }
            }
        )
        present(clips, animated: true)
    }

    /// Clips covers Home without taking it off the screen, so Home is never told it appeared again: its close counts the visit,
    /// reads a change the server announced meanwhile and warms the title Home leads with, as an appearance does. It runs once
    /// the presentation has ended, so a clip's title starting to play finds Home covered and warms nothing.
    private func clipsDidClose() {
        MidgarSignals.noteScreen("home")
        if serverState?.takeStale() == true {
            loadData()
            loadWeek()
        }
        hasWarmedLead = false
        warmLead()
    }

    /// The rating key of the title Home leads with.
    var leadingKey: String? { stagedID ?? feed.arrangement.continueRail.first?.id }

    func playHighlightedTitle() {
        guard let id = leadingKey else { return }
        play(id: id)
    }

    /// What Home leads with, as the sidebar offers it: nil until Home has loaded something to play.
    var sidebarLead: SidebarOutline.Lead? {
        guard !isShowingSkeleton, let item = feed.arrangement.hero ?? feed.arrangement.continueRail.first else { return nil }
        return SidebarOutline.Lead(item: item, hero: feed.heroModel(for: item))
    }

    /// The titles of Continue Watching as the sidebar's posters show them, one more than fit in case the lead is among
    /// them; none until Home has loaded.
    var sidebarContinuing: [SidebarOutline.Poster] {
        guard !isShowingSkeleton else { return [] }
        return feed.arrangement.continueRail.prefix(SidebarOutline.postersAcross + 1).map(SidebarOutline.Poster.init)
    }

    /// Plays the title the sidebar offered as Home's lead, or what Home leads with now when that one has since left it.
    func playLead(_ id: String) {
        feed.item(id: id) == nil ? playHighlightedTitle() : play(id: id)
    }

    /// Tells the sidebar that what Home leads with may have changed.
    func leadChanged() {
        (tabBarController as? TabBarController)?.homeSidebar.reload()
    }

    /// Names from the library on screen, show names first, for a search the demo tour can type.
    var sampleTitles: [String] {
        let arrangement = feed.arrangement
        let items = (arrangement.hero.map { [$0] } ?? []) + arrangement.continueRail + arrangement.upNext + arrangement.recent
        return items.map { $0.grandparentTitle ?? $0.title }
    }

    /// An episode or film on Home that is not downloaded yet, for the demo tour's download step.
    var downloadCandidate: PlexMetadata? {
        let arrangement = feed.arrangement
        let items = (arrangement.hero.map { [$0] } ?? []) + arrangement.upNext + arrangement.continueRail + arrangement.recent
        return items.first { HomeMediaRules.isDownloadable($0) && DownloadManager.shared.item(for: $0.id) == nil }
    }

    func play(id: String) {
        guard let media = feed.item(id: id) else { return }
        play(media)
    }

    func play(_ media: PlexMetadata, fromBeginning: Bool = false) {
        guard HomeTapPolicy.playOrDetail(for: media) == .play else {
            HomeMediaActions.openDetail(media, api: api, from: navigationController)
            return
        }
        Haptics.light()
        Theme.playTitle(api: api, item: media, from: self, resumePosition: fromBeginning ? 0 : nil) { [weak self] in self?.playerCoordinator = $0 }
    }
}

extension HomeViewController: CommandHandling {
    func canPerform(_ command: AppCommand) -> Bool {
        switch command {
        case .refresh: return !isShowingSkeleton
        case .play: return feed.arrangement.hero ?? feed.arrangement.continueRail.first != nil
        default: return false
        }
    }

    func perform(_ command: AppCommand) {
        switch command {
        case .refresh:
            loadData()
            loadWeek()
        case .play: playHighlightedTitle()
        default: break
        }
    }

    /// Space resumes what the Home hero offers, named in the menu bar.
    func title(for command: AppCommand) -> String? {
        guard command == .play, let item = feed.arrangement.hero ?? feed.arrangement.continueRail.first else { return nil }
        return String(localized: "\(feed.heroModel(for: item).actionTitle) \u{201C}\(item.grandparentTitle ?? item.title)\u{201D}")
    }
}
