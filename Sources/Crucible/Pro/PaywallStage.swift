import CrucibleDesign
import CrucibleStats
import MidgarStage
@preconcurrency import UIKit

/// The stage at the top of the Crucible Pro sheet, on the hero every Midgar app shares (`MidgarHeroView`): the posters of the
/// titles the viewer watched last, fanned in front of the crucible's molten light with embers rising from it. Until a poster is
/// known, as on a new install, the crystal hangs there alone.
@MainActor
enum PaywallStage {
    static let look = MidgarHeroLook(
        atmosphere: .sun,
        palette: CrystalGlyphView.molten.map(MidgarHeroColor.init(hex:)),
        paletteOnLight: CrystalGlyphView.moltenOnLight.map(MidgarHeroColor.init(hex:)),
        motes: .embers,
        moteCount: 40,
        arrangement: .fan,
        cardHeight: 0.86
    )

    /// How far the stage's light reaches past it: up to the sheet's top edge, out to its sides and down behind the title.
    static let bleed = UIEdgeInsets(top: 28, left: 20, bottom: 44, right: 20)

    private static let posterCount = 5
    /// The width the poster grids ask for, so a poster the viewer has seen comes from the disk.
    private static let posterWidth = 360
    private static let posterCorner = 0.05
    /// How long the stage waits for the posters before the crystal steps in.
    private static let patience: Duration = .milliseconds(350)

    /// The stage's height in a sheet `sheetHeight` tall: about a quarter of it, never so short that the fan cannot be read nor
    /// so tall that the plans leave the screen.
    static func height(inSheet sheetHeight: CGFloat) -> CGFloat {
        min(200, max(148, (sheetHeight * 0.24).rounded()))
    }

    /// Hangs the viewer's posters on `hero` when they are known and the crystal when they are not. The crystal also steps in
    /// when the posters take longer than a moment, and gives way to them when they arrive.
    static func raise(on hero: MidgarHeroView) -> Task<Void, Never> {
        Task {
            let understudy = Task {
                try? await Task.sleep(for: patience)
                guard !Task.isCancelled else { return }
                hero.show(crystal)
            }
            let posters = await posters()
            understudy.cancel()
            guard !Task.isCancelled else { return }
            hero.show(posters.isEmpty ? crystal : posters)
        }
    }

    private static var crystal: [MidgarHeroCard] {
        CrystalGlyphView.picture().map { [MidgarHeroCard(id: "crystal", image: $0, corner: 0, isCutout: true)] } ?? []
    }

    /// The posters of the titles watched last, the newest first, without the ones that could not be loaded.
    private static func posters() async -> [MidgarHeroCard] {
        guard let store = StatsManager.shared.store else { return [] }
        let paths = await store.lastWatchedPostersOrEmpty(limit: posterCount)
        let width = posterWidth
        var images = [Int: CGImage]()
        await withTaskGroup(of: (Int, CGImage?).self) { group in
            for (index, path) in paths.enumerated() {
                group.addTask { (index, await ImageLoader.shared.loadImage(path: path, width: width)?.cgImage) }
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

/// The sheet's own colour over its top edge, fading out downwards. The paywall brings it in once its content has scrolled up
/// under the close button, so nothing is read through the button or the grabber; at the top it is gone and the stage's light
/// reaches the edge of the sheet.
final class PaywallLid: UIView {
    /// How far the content scrolls before the lid is fully there.
    private static let reach: CGFloat = 36

    private let fade = CAGradientLayer()

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = Theme.Color.canvas
        alpha = 0
        fade.colors = [UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
        fade.locations = [0, 0.6, 1]
        layer.mask = fade
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func layoutSubviews() {
        super.layoutSubviews()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        fade.frame = bounds
        CATransaction.commit()
    }

    /// Brings the lid in as the content scrolls `distance` points up under it.
    func cover(scrolled distance: CGFloat) {
        alpha = min(max(distance / Self.reach, 0), 1)
    }
}
