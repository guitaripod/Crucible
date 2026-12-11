import CrucibleCore
import CrucibleDesign
import UIKit

/// The person's face as the screen behind their page: a tall portrait down the right of the screen, fading into the canvas
/// towards the words on the left and the shelves below, pushed in very slowly while the viewer reads. Reduce Motion holds
/// it still.
final class TVPersonPortraitView: UIView {
    private let imageView = UIImageView()
    private let bottomFade = CAGradientLayer()
    private let featherMask = CAGradientLayer()
    private var task: Task<Void, Never>?
    private var shownPath: String?

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.alpha = 0
        addSubview(imageView)
        featherMask.startPoint = CGPoint(x: 0, y: 0.5)
        featherMask.endPoint = CGPoint(x: 1, y: 0.5)
        featherMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
        featherMask.locations = [0, 0.35, 1]
        imageView.layer.mask = featherMask
        bottomFade.startPoint = CGPoint(x: 0.5, y: 0)
        bottomFade.endPoint = CGPoint(x: 0.5, y: 1)
        bottomFade.locations = [0.45, 1]
        layer.addSublayer(bottomFade)
        updateColors()
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TVPersonPortraitView, _: UITraitCollection) in
            view.updateColors()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { task?.cancel() }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width * 0.52
        imageView.layer.removeAnimation(forKey: "kenBurns")
        imageView.transform = .identity
        imageView.frame = CGRect(x: bounds.width - width, y: 0, width: width, height: bounds.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        featherMask.frame = imageView.bounds
        bottomFade.frame = bounds
        CATransaction.commit()
        startKenBurns()
    }

    func show(path: String?) {
        guard path != shownPath else { return }
        shownPath = path
        task?.cancel()
        guard let path else {
            imageView.image = nil
            imageView.alpha = 0
            return
        }
        task = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: path, width: 1400)
            guard !Task.isCancelled, let self, let image else { return }
            self.imageView.image = image
            TVMotion.animate(TVMetrics.Duration.backdropFade, options: [.allowUserInteraction]) { self.imageView.alpha = 1 }
        }
    }

    /// Fades the portrait back while a title's own still takes the screen, and up again when focus returns to the person.
    func setReceded(_ receded: Bool) {
        TVMotion.animate(TVMetrics.Duration.backdropFade, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = receded ? 0 : 1
        }
    }

    private func startKenBurns() {
        guard !UIAccessibility.isReduceMotionEnabled, imageView.bounds.width > 0 else { return }
        let push = CABasicAnimation(keyPath: "transform.scale")
        push.fromValue = 1.0
        push.toValue = 1.09
        push.duration = 40
        push.autoreverses = true
        push.repeatCount = .infinity
        push.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        imageView.layer.add(push, forKey: "kenBurns")
    }

    private func updateColors() {
        let canvas = Theme.Color.canvas.resolvedColor(with: traitCollection)
        bottomFade.colors = [canvas.withAlphaComponent(0).cgColor, canvas.cgColor]
    }
}
