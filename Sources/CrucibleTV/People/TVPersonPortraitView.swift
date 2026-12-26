import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The person's face as the screen behind their page: a tall portrait down the right of the screen, fading into the canvas
/// towards the words on the left and the shelves below, pushed in very slowly while the viewer reads. Reduce Motion holds
/// it still. A blurred wash of their second picture sits behind the portrait, a monogram or placeholder stands in when
/// there is no picture or its load fails, and a failed load is retried the next time the page asks for it.
final class TVPersonPortraitView: UIView {
    private static let monogramDiameter: CGFloat = 560
    private static let placeholderSide: CGFloat = 280

    private let coverContainer = UIView()
    private let coverImageView = UIImageView()
    private let coverBlur = UIVisualEffectView(effect: UIBlurEffect(style: .regular))
    private let coverMask = CAGradientLayer()
    private let monogramView = UIImageView()
    private let placeholderView = UIImageView()
    private let imageView = UIImageView()
    private let bottomFade = CAGradientLayer()
    private let featherMask = CAGradientLayer()
    private var task: Task<Void, Never>?
    private var coverTask: Task<Void, Never>?
    private var requestedPath: String?
    private var isInitialPath = true
    private var requestedCoverPath: String?
    private var isInitialCover = true
    private var personName = ""
    private var monogramSide: CGFloat = TVPersonPortraitView.monogramDiameter
    private var hasPortrait = false

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        isAccessibilityElement = false
        clipsToBounds = true
        backgroundColor = .clear

        coverContainer.clipsToBounds = true
        coverContainer.alpha = 0
        coverMask.startPoint = CGPoint(x: 0, y: 0.5)
        coverMask.endPoint = CGPoint(x: 1, y: 0.5)
        coverMask.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor]
        coverMask.locations = [0, 0.42, 1]
        coverContainer.layer.mask = coverMask
        coverImageView.contentMode = .scaleAspectFill
        coverImageView.clipsToBounds = true
        coverBlur.isUserInteractionEnabled = false
        [coverImageView, coverBlur].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            coverContainer.addSubview($0)
        }
        NSLayoutConstraint.activate([
            coverImageView.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            coverImageView.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),
            coverImageView.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            coverImageView.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
            coverBlur.topAnchor.constraint(equalTo: coverContainer.topAnchor),
            coverBlur.bottomAnchor.constraint(equalTo: coverContainer.bottomAnchor),
            coverBlur.leadingAnchor.constraint(equalTo: coverContainer.leadingAnchor),
            coverBlur.trailingAnchor.constraint(equalTo: coverContainer.trailingAnchor),
        ])
        addSubview(coverContainer)

        monogramView.contentMode = .scaleAspectFit
        addSubview(monogramView)

        placeholderView.contentMode = .center
        placeholderView.tintColor = Theme.Color.labelTertiary
        placeholderView.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 180, weight: .light)
        placeholderView.image = UIImage(systemName: "person.fill")
        addSubview(placeholderView)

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
        updateFallback(animated: false)
        registerForTraitChanges([UITraitUserInterfaceStyle.self]) { (view: TVPersonPortraitView, _: UITraitCollection) in
            view.updateColors()
            view.updateMonogram()
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        task?.cancel()
        coverTask?.cancel()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let width = bounds.width * 0.52
        imageView.layer.removeAnimation(forKey: "kenBurns")
        imageView.transform = .identity
        imageView.frame = CGRect(x: bounds.width - width, y: 0, width: width, height: bounds.height)
        let side = min(Self.monogramDiameter, min(width * 0.82, bounds.height * 0.62))
        if abs(side - monogramSide) > 0.5 {
            monogramSide = side
            updateMonogram()
        }
        let center = CGPoint(x: bounds.width - width / 2, y: bounds.height * 0.44)
        monogramView.frame = CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
        let placeholder = Self.placeholderSide
        placeholderView.frame = CGRect(x: center.x - placeholder / 2, y: center.y - placeholder / 2, width: placeholder, height: placeholder)
        coverContainer.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        featherMask.frame = imageView.bounds
        bottomFade.frame = bounds
        coverMask.frame = bounds
        CATransaction.commit()
        startKenBurns()
    }

    /// Sets the person's name for the monogram fallback.
    func setName(_ name: String) {
        guard name != personName else { return }
        personName = name
        updateMonogram()
        updateFallback(animated: false)
    }

    /// Shows the portrait at `path`. A load that returns nil clears the request so the next call tries the same path again.
    func show(path: String?) {
        if !isInitialPath, path == requestedPath { return }
        isInitialPath = false
        requestedPath = path
        task?.cancel()
        guard let path else {
            imageView.image = nil
            imageView.alpha = 0
            hasPortrait = false
            updateFallback(animated: false)
            return
        }
        task = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: path, width: 1400)
            guard !Task.isCancelled, let self else { return }
            guard self.requestedPath == path else { return }
            guard let image else {
                self.requestedPath = nil
                if !self.hasPortrait { self.updateFallback(animated: false) }
                return
            }
            let wasHidden = !self.hasPortrait
            self.imageView.image = image
            self.hasPortrait = true
            self.updateFallback(animated: true)
            if wasHidden { self.imageView.alpha = 0 }
            TVMotion.animate(TVMetrics.Duration.backdropFade, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.imageView.alpha = 1
            }
            self.startKenBurns()
        }
    }

    /// Shows a blurred wash of the person's second picture behind the portrait; nil fades it away.
    func showCover(path: String?) {
        if !isInitialCover, path == requestedCoverPath { return }
        isInitialCover = false
        requestedCoverPath = path
        coverTask?.cancel()
        guard let path else {
            coverImageView.image = nil
            TVMotion.animate(TVMetrics.Duration.backdropFade, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.coverContainer.alpha = 0
            }
            return
        }
        coverTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: path, width: 480)
            guard !Task.isCancelled, let self else { return }
            guard self.requestedCoverPath == path else { return }
            guard let image else {
                self.requestedCoverPath = nil
                return
            }
            self.coverImageView.image = image
            TVMotion.animate(TVMetrics.Duration.backdropFade, options: [.allowUserInteraction]) {
                self.coverContainer.alpha = 0.55
            }
        }
    }

    /// Fades the portrait back while a title's own still takes the screen, and up again when focus returns to the person.
    func setReceded(_ receded: Bool) {
        TVMotion.animate(TVMetrics.Duration.backdropFade, options: [.beginFromCurrentState, .allowUserInteraction]) {
            self.alpha = receded ? 0 : 1
        }
    }

    private func updateFallback(animated: Bool) {
        let showFallback = !hasPortrait
        let hasName = !personName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let showMonogram = showFallback && hasName
        let apply = {
            self.monogramView.isHidden = !showMonogram
            self.placeholderView.isHidden = !(showFallback && !hasName)
            self.monogramView.alpha = showMonogram ? 1 : 0
            self.placeholderView.alpha = showFallback && !hasName ? 1 : 0
        }
        guard animated, TVMotion.animationsEnabled else {
            apply()
            return
        }
        TVMotion.animate(TVMetrics.Duration.backdropFade, options: [.beginFromCurrentState, .allowUserInteraction], animations: apply)
    }

    private func updateMonogram() {
        let trimmed = personName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            monogramView.image = nil
            return
        }
        monogramView.image = TVMonogramImage.image(
            name: trimmed,
            diameter: max(1, monogramSide.rounded()),
            traits: traitCollection
        )
    }

    private func startKenBurns() {
        guard !UIAccessibility.isReduceMotionEnabled, imageView.bounds.width > 0 else { return }
        let push = CABasicAnimation(keyPath: "transform.scale")
        push.preferredFrameRateRange = MidgarFrameRate.ambient.range()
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
