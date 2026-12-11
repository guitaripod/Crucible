import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The person's photographs full screen on black: swipe between them, pinch or double-tap to zoom, swipe down or Close
/// to put them away.
final class PersonPortraitViewer: UIViewController, UIScrollViewDelegate {
    private let paths: [String]
    private let name: String
    private let startIndex: Int
    private let pager = UIScrollView()
    private let pages = UIStackView()
    private let counter = UILabel()
    private var zoomViews: [UIScrollView] = []
    private var imageViews: [UIImageView] = []
    private var tasks: [Task<Void, Never>] = []
    private var dragStart: CGPoint = .zero

    init(paths: [String], name: String, startIndex: Int = 0) {
        self.paths = paths
        self.name = name
        self.startIndex = min(max(0, startIndex), max(0, paths.count - 1))
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { tasks.forEach { $0.cancel() } }

    override var prefersStatusBarHidden: Bool { true }
    override var prefersHomeIndicatorAutoHidden: Bool { true }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityViewIsModal = true
        pager.isPagingEnabled = true
        pager.showsHorizontalScrollIndicator = false
        pager.delegate = self
        pager.contentInsetAdjustmentBehavior = .never
        pager.translatesAutoresizingMaskIntoConstraints = false
        pages.axis = .horizontal
        pages.distribution = .fillEqually
        pages.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(pager)
        pager.addSubview(pages)
        NSLayoutConstraint.activate([
            pager.topAnchor.constraint(equalTo: view.topAnchor),
            pager.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            pager.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            pager.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            pages.topAnchor.constraint(equalTo: pager.contentLayoutGuide.topAnchor),
            pages.bottomAnchor.constraint(equalTo: pager.contentLayoutGuide.bottomAnchor),
            pages.leadingAnchor.constraint(equalTo: pager.contentLayoutGuide.leadingAnchor),
            pages.trailingAnchor.constraint(equalTo: pager.contentLayoutGuide.trailingAnchor),
            pages.heightAnchor.constraint(equalTo: pager.frameLayoutGuide.heightAnchor),
            pages.widthAnchor.constraint(equalTo: pager.frameLayoutGuide.widthAnchor, multiplier: CGFloat(max(paths.count, 1))),
        ])
        for (index, path) in paths.enumerated() { pages.addArrangedSubview(makePage(path: path, index: index)) }
        installChrome()
        let pan = UIPanGestureRecognizer(target: nil, action: nil)
        pan.addTarget(self, action: #selector(dragToDismiss(_:)))
        view.addGestureRecognizer(pan)
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        guard startIndex > 0, pager.contentOffset.x == 0, pager.bounds.width > 0 else { return }
        pager.contentOffset.x = CGFloat(startIndex) * pager.bounds.width
        updateCounter()
    }

    private func makePage(path: String, index: Int) -> UIView {
        let zoom = UIScrollView()
        zoom.delegate = self
        zoom.minimumZoomScale = 1
        zoom.maximumZoomScale = 4
        zoom.showsVerticalScrollIndicator = false
        zoom.showsHorizontalScrollIndicator = false
        zoom.contentInsetAdjustmentBehavior = .never
        let image = UIImageView()
        image.contentMode = .scaleAspectFit
        image.translatesAutoresizingMaskIntoConstraints = false
        image.isAccessibilityElement = true
        image.accessibilityTraits = .image
        image.accessibilityLabel = paths.count > 1 ? "\(name), \(index + 1) / \(paths.count)" : name
        zoom.addSubview(image)
        NSLayoutConstraint.activate([
            image.topAnchor.constraint(equalTo: zoom.contentLayoutGuide.topAnchor),
            image.bottomAnchor.constraint(equalTo: zoom.contentLayoutGuide.bottomAnchor),
            image.leadingAnchor.constraint(equalTo: zoom.contentLayoutGuide.leadingAnchor),
            image.trailingAnchor.constraint(equalTo: zoom.contentLayoutGuide.trailingAnchor),
            image.widthAnchor.constraint(equalTo: zoom.frameLayoutGuide.widthAnchor),
            image.heightAnchor.constraint(equalTo: zoom.frameLayoutGuide.heightAnchor),
        ])
        let doubleTap = UITapGestureRecognizer(target: nil, action: nil)
        doubleTap.numberOfTapsRequired = 2
        doubleTap.addTarget(self, action: #selector(toggleZoom(_:)))
        zoom.addGestureRecognizer(doubleTap)
        zoomViews.append(zoom)
        imageViews.append(image)
        tasks.append(Task { [weak image] in
            let loaded = await ImageLoader.shared.loadImage(path: path, width: 2000)
            guard !Task.isCancelled else { return }
            image?.image = loaded
        })
        return zoom
    }

    private func installChrome() {
        var close = Glass.clearGlassButton {
            var plain = UIButton.Configuration.gray()
            plain.cornerStyle = .capsule
            return plain
        }
        close.image = UIImage(systemName: "xmark", withConfiguration: UIImage.SymbolConfiguration(pointSize: 16, weight: .bold))
        close.baseForegroundColor = .white
        close.contentInsets = NSDirectionalEdgeInsets(top: 12, leading: 12, bottom: 12, trailing: 12)
        let button = UIButton(configuration: close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        button.accessibilityLabel = PersonCopy.closePortrait
        button.translatesAutoresizingMaskIntoConstraints = false
        counter.font = Theme.Font.footnoteSemibold
        counter.textColor = .white.withAlphaComponent(0.8)
        counter.translatesAutoresizingMaskIntoConstraints = false
        counter.isHidden = paths.count < 2
        view.addSubview(button)
        view.addSubview(counter)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: Theme.Space.s),
            button.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor, constant: -Theme.Space.m),
            button.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            counter.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            counter.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Theme.Space.m),
        ])
        updateCounter()
    }

    private func updateCounter() {
        guard pager.bounds.width > 0 else {
            counter.text = "\(startIndex + 1) / \(paths.count)"
            return
        }
        let page = Int((pager.contentOffset.x / pager.bounds.width).rounded())
        counter.text = "\(min(max(page, 0), paths.count - 1) + 1) / \(paths.count)"
    }

    /// A double tap zooms into the point tapped, or back out.
    @objc private func toggleZoom(_ gesture: UITapGestureRecognizer) {
        guard let zoom = gesture.view as? UIScrollView, let index = zoomViews.firstIndex(of: zoom) else { return }
        if zoom.zoomScale > 1 {
            zoom.setZoomScale(1, animated: true)
            return
        }
        let point = gesture.location(in: imageViews[index])
        let size = CGSize(width: zoom.bounds.width / 2.5, height: zoom.bounds.height / 2.5)
        zoom.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2, width: size.width, height: size.height), animated: true)
    }

    /// A downward drag carries the photo with the finger and fades the black; let go far or fast enough and it closes.
    @objc private func dragToDismiss(_ pan: UIPanGestureRecognizer) {
        guard zoomViews.allSatisfy({ $0.zoomScale <= 1 }) else { return }
        let translation = pan.translation(in: view)
        switch pan.state {
        case .changed:
            let down = max(0, translation.y)
            pager.transform = CGAffineTransform(translationX: 0, y: down)
            view.backgroundColor = UIColor.black.withAlphaComponent(1 - min(down / 400, 0.7))
        case .ended, .cancelled:
            if translation.y > 140 || pan.velocity(in: view).y > 900 {
                dismiss(animated: true)
            } else {
                UIView.animate(withDuration: 0.25, delay: 0, usingSpringWithDamping: 0.9, initialSpringVelocity: 0) {
                    self.pager.transform = .identity
                    self.view.backgroundColor = .black
                }
            }
        default:
            break
        }
    }

    func viewForZooming(in scrollView: UIScrollView) -> UIView? {
        guard let index = zoomViews.firstIndex(of: scrollView) else { return nil }
        return imageViews[index]
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        if scrollView === pager { updateCounter() }
    }
}
