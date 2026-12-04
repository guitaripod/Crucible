import CrucibleCore
import CrucibleDesign
import CrucibleStats
import MidgarCore
import UIKit

extension TVHomeViewController {
    func makeWeekTile() -> UIView {
        let tile = TVHomeWeekSurface()
        tile.accessibilityIdentifier = "home.week"
        if let model = weekSummary?.cardModel { tile.configure(with: model) }
        tile.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            actions.openStatistics(from: self)
        }, for: .primaryActionTriggered)
        return tile
    }

    /// The Surprise Me tile at poster height, so it lines up with the posters beside it.
    func makeSurpriseTile() -> UIView {
        let tile = TVHomeSurpriseSurface()
        tile.accessibilityIdentifier = "home.surprise"
        tile.addAction(UIAction { [weak self] _ in self?.presentSurpriseMenu() }, for: .primaryActionTriggered)
        return atPosterHeight(tile)
    }

    /// The Clips tile, first after the posters: Select opens the reel of scenes from the library.
    func makeClipsTile() -> UIView {
        let tile = TVHomeSurpriseSurface(symbol: "play.rectangle.on.rectangle", title: ClipsCopy.title, subtitle: ClipsCopy.subtitle, hint: ClipsCopy.subtitle)
        tile.accessibilityIdentifier = "home.clips"
        tile.addAction(UIAction { [weak self] _ in self?.openClips() }, for: .primaryActionTriggered)
        return atPosterHeight(tile)
    }

    /// Opens the reel over Home. The reel closes itself before Home plays a title or opens its page, so the player never
    /// rises over a reel still holding its own streams.
    func openClips() {
        let feed = feed
        let clips = TVClipsViewController(
            env: env,
            load: { await feed.clips() },
            onPlay: { [weak self] item, position in
                guard let self else { return }
                actions.play(item, at: position, from: self)
            },
            onDetails: { [weak self] item in
                guard let self else { return }
                actions.openDetail(item, from: self)
            }
        )
        clips.modalPresentationStyle = .fullScreen
        present(clips, animated: TVMotion.animationsEnabled)
    }

    /// The tiles that end Recently Added: Clips outside the demo, What to Watch where the hosted brain answers, Surprise Me.
    var recentTiles: [TVHomeItem] {
        (DemoMode.shared.isActive ? [] : [.clips]) + (HostedBrain.isAvailable ? [.whatToWatch, .surprise] : [.surprise])
    }

    /// The What to Watch tile beside it: Select asks what the person feels like and picks from their library.
    func makeWhatToWatchTile() -> UIView {
        let tile = TVHomeSurpriseSurface(symbol: "wand.and.stars", title: WatchCopy.title, subtitle: WatchCopy.tileSubtitle, hint: WatchCopy.tileSubtitle)
        tile.accessibilityIdentifier = "home.whatToWatch"
        tile.addAction(UIAction { [weak self] _ in
            guard let self else { return }
            TVNavigation.push(TVScreens.whatToWatchAsk(env), from: self)
        }, for: .primaryActionTriggered)
        return atPosterHeight(tile)
    }

    /// The wide tile under "Nothing Here Fits": how many titles need longer, and Select drops the budget.
    func makeShowEverythingTile() -> UIView {
        let tile = TVHomeSurpriseSurface(
            symbol: "moon.zzz",
            title: TonightCopy.showEverything,
            subtitle: TonightCopy.hint(.any),
            hint: TonightCopy.hint(.any)
        )
        tile.accessibilityIdentifier = "home.showEverything"
        tile.addAction(UIAction { _ in TonightBudgetStore.set(.any) }, for: .primaryActionTriggered)
        return tile
    }

    private func atPosterHeight(_ tile: UIView) -> UIView {
        let captionHeight = TVCardStyle.poster.itemSize.height - TVMetrics.Card.posterSize.height
        let host = UIView()
        host.addSubview(tile)
        tile.translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            tile.topAnchor.constraint(equalTo: host.topAnchor),
            tile.leadingAnchor.constraint(equalTo: host.leadingAnchor),
            tile.trailingAnchor.constraint(equalTo: host.trailingAnchor),
            tile.bottomAnchor.constraint(equalTo: host.bottomAnchor, constant: -captionHeight),
        ])
        return host
    }
}
