import CrucibleCore
import CrucibleUI
import Foundation

/// Keeps one grid in the shape most of its artwork has (`ArtworkShapeTracker` on the Apple TV): `samples` names the image of each
/// of the grid's first cards, as many as it is asked for, and the shape its kind of item has, `aspect` is the shape
/// `ArtworkAspect` settles on with every measurement known so far, and `onChange` runs when images that load later change it, so
/// the grid can lay itself out again. A new shape moves every card, so it never comes while the viewer is down in the grid
/// (`isScrolled`): they keep the shape they are browsing in.
@MainActor
final class ArtworkShapeTracker {
    private(set) var aspect = ArtworkAspect.poster
    private let samples: (_ limit: Int) -> [ArtworkAspect.Sample]
    private let isScrolled: () -> Bool
    private let onChange: () -> Void
    private var hasShape = false

    init(samples: @escaping (_ limit: Int) -> [ArtworkAspect.Sample], isScrolled: @escaping () -> Bool, onChange: @escaping () -> Void) {
        self.samples = samples
        self.isScrolled = isScrolled
        self.onChange = onChange
        ArtworkShapes.shared.observe(self) { [weak self] in self?.shapesDidChange() }
    }

    /// Recomputes the shape from the grid's first cards; true when it changed.
    @discardableResult
    func update() -> Bool {
        if hasShape, isScrolled() { return false }
        let shapes = ArtworkShapes.shared
        let deciding = samples(ArtworkAspect.deciding)
        let next = ArtworkAspect.dominant(deciding, measured: { shapes.shape(of: $0) }, keeping: hasShape ? aspect : nil)
        hasShape = !deciding.isEmpty
        guard next != aspect else { return false }
        aspect = next
        return true
    }

    private func shapesDidChange() {
        if update() { onChange() }
    }
}
