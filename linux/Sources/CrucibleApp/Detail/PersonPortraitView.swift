import CrucibleUI
import Foundation
import Kiln

/// The person's portrait down the right of their page (`TVPersonPortraitView`), feathered into the canvas on its left and
/// bottom edges. It recedes while a title's backdrop is up, so the focused card's art reads behind the hero.
@MainActor
final class PersonPortraitView: View {
    private let image = ArtworkView()
    private let feather = PortraitFeather()
    private var visibility = Animated(1)

    /// How far the page has scrolled the portrait up with the hero.
    var scrollOffset: Float = 0 { didSet { if scrollOffset != oldValue { setNeedsLayout() } } }

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        image.fillsUntilLoaded = false
        addSubview(image)
        addSubview(feather)
    }

    var source: ArtworkSource? {
        get { image.source }
        set { image.source = newValue }
    }

    /// Fades the portrait back while something else owns the backdrop, and up again once the hero is the subject.
    func setReceded(_ receded: Bool) {
        let target: Float = receded ? 0.18 : 1
        guard visibility.target != target else { return }
        visibility.set(target, animation: .backdrop)
        startAnimating()
    }

    override func advanceAnimations(_ dt: Float) -> Bool {
        let moving = visibility.advance(dt)
        alpha = visibility.value
        return moving
    }

    override func layoutSubviews() {
        let width = (bounds.width * 0.46).rounded()
        let height = min((width * 4 / 3).rounded(), bounds.height)
        let frame = Rect(x: bounds.width - width, y: -scrollOffset, width: width, height: height)
        image.frame = frame
        feather.frame = frame
    }
}

/// The canvas-tinted fades that dissolve the portrait's left and bottom edges and keep the top bar legible over it.
@MainActor
private final class PortraitFeather: View {
    override func draw(_ context: inout DrawContext) {
        let canvas = Theme.current.palette.canvas
        context.gradient(Rect(x: 0, y: 0, width: bounds.width * 0.55, height: bounds.height), vertical: false, stops: [
            (0, canvas.overlay(1)), (0.45, canvas.overlay(0.55)), (1, canvas.overlay(0)),
        ])
        context.gradient(Rect(x: 0, y: bounds.height * 0.55, width: bounds.width, height: bounds.height * 0.45), vertical: true, stops: [
            (0, canvas.overlay(0)), (0.6, canvas.overlay(0.7)), (1, canvas.overlay(1)),
        ])
        let top = Theme.current.metrics.backdropTopScrim
        context.gradient(Rect(x: 0, y: 0, width: bounds.width, height: top), vertical: true, stops: [
            (0, canvas.overlay(0.7)), (1, canvas.overlay(0)),
        ])
    }
}
