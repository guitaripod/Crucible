import CrucibleDesign
import CrucibleStats
import MidgarStage
import UIKit

/// The stage over the plans on the Apple TV paywall, on the hero every Midgar app shares (`MidgarHeroView`) and with the look
/// the iPhone's Crucible Pro sheet has: the posters of the titles the viewer watched last, fanned in front of the crucible's
/// molten light with embers rising from it, and the crystal alone until a poster is known.
@MainActor
enum TVPaywallStage {
    static let look = MidgarHeroLook(
        atmosphere: .sun,
        palette: CrystalGlyphView.molten.map(MidgarHeroColor.init(hex:)),
        paletteOnLight: CrystalGlyphView.moltenOnLight.map(MidgarHeroColor.init(hex:)),
        motes: .embers,
        moteCount: 60,
        arrangement: .fan,
        cardHeight: 0.88
    )

    /// How tall the stage is. It is taller than the room it takes over the plans, because it also stands in the margin the
    /// paywall leaves at the top of the screen.
    static let height: CGFloat = 208
    /// How much of the stage's height pushes the plans down. The rest rises into the top margin, so the plans, both buttons,
    /// the renewal terms and the status line still fit one screen without scrolling.
    static let room: CGFloat = 124
    /// How far the light reaches past the stage, up to the screen's top and right edges.
    static let bleed = UIEdgeInsets(top: 16, left: 90, bottom: 56, right: 80)

    private static let posterCount = 5
    private static let posterCorner = 0.05
    /// How long the stage waits for the posters before the crystal steps in.
    private static let patience: Duration = .milliseconds(350)

    /// Hangs the viewer's posters on `hero` when they are known and the crystal when they are not. The crystal also steps in
    /// when the posters take longer than a moment, and gives way to them when they arrive.
    static func raise(on hero: MidgarHeroView, scale: CGFloat) -> Task<Void, Never> {
        Task {
            let understudy = Task {
                try? await Task.sleep(for: patience)
                guard !Task.isCancelled else { return }
                hero.show(crystal)
            }
            let posters = await posters(scale: scale)
            understudy.cancel()
            guard !Task.isCancelled else { return }
            hero.show(posters.isEmpty ? crystal : posters)
        }
    }

    private static var crystal: [MidgarHeroCard] {
        CrystalGlyphView.picture().map { [MidgarHeroCard(id: "crystal", image: $0, corner: 0, isCutout: true)] } ?? []
    }

    /// The posters of the titles watched last, the newest first, without the ones that could not be loaded. They are asked for
    /// at the width of Home's poster cards, so a poster the viewer has seen comes from the disk.
    private static func posters(scale: CGFloat) async -> [MidgarHeroCard] {
        guard let store = StatsManager.shared.store else { return [] }
        let paths = await store.lastWatchedPostersOrEmpty(limit: posterCount)
        let width = TVMetrics.Card.posterSize.width
        var images = [Int: CGImage]()
        await withTaskGroup(of: (Int, CGImage?).self) { group in
            for (index, path) in paths.enumerated() {
                group.addTask { (index, await TVImagePipeline.load(path: path, pointWidth: width, scale: scale, kind: .poster)?.cgImage) }
            }
            for await (index, image) in group {
                if let image { images[index] = image }
            }
        }
        return paths.enumerated().compactMap { index, path in
            images[index].map { MidgarHeroCard(id: path, image: $0, corner: posterCorner) }
        }
    }
}
