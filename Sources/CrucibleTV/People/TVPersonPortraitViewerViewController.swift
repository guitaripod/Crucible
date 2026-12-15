import CrucibleCore
import CrucibleDesign
import UIKit

/// The person's photographs full screen on black: left and right on the remote (or a swipe) change page, Close or Menu
/// puts the viewer away, and the current place is shown under the picture.
@MainActor
final class TVPersonPortraitViewerViewController: UIViewController {
    private let paths: [String]
    private let name: String
    private var index: Int
    private let pager = UIScrollView()
    private let pages = UIStackView()
    private let nameLabel = UILabel()
    private let counterLabel = UILabel()
    private var imageViews: [UIImageView] = []
    private var tasks: [Task<Void, Never>] = []
    private var didPosition = false
    private var lastPagerWidth: CGFloat = 0
    private lazy var closeButton: UIButton = TVButton.make(.glass, title: PersonCopy.closePortrait, symbol: "xmark") { [weak self] in
        self?.close()
    }

    init(paths: [String], name: String, startIndex: Int = 0) {
        self.paths = paths
        self.name = name
        index = min(max(0, startIndex), max(0, paths.count - 1))
        super.init(nibName: nil, bundle: nil)
        modalPresentationStyle = .overFullScreen
        modalTransitionStyle = .crossDissolve
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        tasks.forEach { $0.cancel() }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        view.accessibilityIdentifier = "person.portrait.viewer"
        view.accessibilityViewIsModal = true

        pager.isScrollEnabled = false
        pager.showsHorizontalScrollIndicator = false
        pager.showsVerticalScrollIndicator = false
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
        for (pageIndex, path) in paths.enumerated() {
            pages.addArrangedSubview(makePage(path: path, index: pageIndex))
        }
        installChrome()
        installRemoteGestures()
        updateChrome()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let width = pager.bounds.width
        guard width > 0 else { return }
        if !didPosition || abs(width - lastPagerWidth) > 0.5 {
            didPosition = true
            lastPagerWidth = width
            pager.layoutIfNeeded()
            pager.setContentOffset(CGPoint(x: CGFloat(index) * width, y: 0), animated: false)
        }
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [closeButton] }

    override func pressesBegan(_ presses: Set<UIPress>, with event: UIPressesEvent?) {
        guard presses.contains(where: { $0.type == .menu }) else {
            super.pressesBegan(presses, with: event)
            return
        }
        close()
    }

    private func makePage(path: String, index pageIndex: Int) -> UIView {
        let page = UIView()
        let image = UIImageView()
        image.contentMode = .scaleAspectFit
        image.translatesAutoresizingMaskIntoConstraints = false
        image.isAccessibilityElement = true
        image.accessibilityTraits = .image
        image.accessibilityLabel = label(at: pageIndex)
        page.addSubview(image)
        NSLayoutConstraint.activate([
            image.topAnchor.constraint(equalTo: page.topAnchor),
            image.bottomAnchor.constraint(equalTo: page.bottomAnchor),
            image.leadingAnchor.constraint(equalTo: page.leadingAnchor),
            image.trailingAnchor.constraint(equalTo: page.trailingAnchor),
        ])
        imageViews.append(image)
        tasks.append(Task { [weak image] in
            let loaded = await ImageLoader.shared.loadImage(path: path, width: 1920)
            guard !Task.isCancelled, let loaded else { return }
            image?.image = loaded
        })
        return page
    }

    private func installChrome() {
        closeButton.accessibilityIdentifier = "person.portrait.close"
        closeButton.accessibilityLabel = PersonCopy.closePortrait
        closeButton.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = TVFont.control
        nameLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        nameLabel.numberOfLines = 1
        nameLabel.text = name
        nameLabel.accessibilityTraits = .header
        nameLabel.translatesAutoresizingMaskIntoConstraints = false

        counterLabel.font = TVFont.control
        counterLabel.textColor = UIColor.white.withAlphaComponent(0.85)
        counterLabel.textAlignment = .center
        counterLabel.isHidden = paths.count < 2
        counterLabel.translatesAutoresizingMaskIntoConstraints = false

        view.addSubview(nameLabel)
        view.addSubview(closeButton)
        view.addSubview(counterLabel)
        NSLayoutConstraint.activate([
            nameLabel.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            nameLabel.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            nameLabel.trailingAnchor.constraint(lessThanOrEqualTo: closeButton.leadingAnchor, constant: -Theme.Space.m),
            closeButton.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            closeButton.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            closeButton.widthAnchor.constraint(greaterThanOrEqualToConstant: 44),
            closeButton.heightAnchor.constraint(greaterThanOrEqualToConstant: 44),
            counterLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            counterLabel.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor),
        ])
    }

    private func installRemoteGestures() {
        for (direction, action) in [(UISwipeGestureRecognizer.Direction.left, #selector(nextPage)), (.right, #selector(previousPage))] {
            let swipe = UISwipeGestureRecognizer(target: self, action: action)
            swipe.direction = direction
            view.addGestureRecognizer(swipe)
        }
        for (press, action) in [(UIPress.PressType.leftArrow, #selector(previousPage)), (.rightArrow, #selector(nextPage))] {
            let tap = UITapGestureRecognizer(target: self, action: action)
            tap.allowedPressTypes = [NSNumber(value: press.rawValue)]
            view.addGestureRecognizer(tap)
        }
    }

    @objc private func nextPage() {
        go(to: index + 1)
    }

    @objc private func previousPage() {
        go(to: index - 1)
    }

    private func go(to newIndex: Int) {
        let clamped = min(max(newIndex, 0), max(paths.count - 1, 0))
        guard clamped != index, pager.bounds.width > 0 else { return }
        index = clamped
        pager.setContentOffset(CGPoint(x: CGFloat(index) * pager.bounds.width, y: 0), animated: TVMotion.animationsEnabled)
        updateChrome()
    }

    private func updateChrome() {
        counterLabel.text = paths.isEmpty ? "" : "\(index + 1) / \(paths.count)"
        counterLabel.accessibilityLabel = paths.isEmpty ? name : label(at: index)
        counterLabel.isHidden = paths.count < 2
        if paths.indices.contains(index) {
            UIAccessibility.post(notification: .announcement, argument: label(at: index))
        }
    }

    private func label(at pageIndex: Int) -> String {
        paths.count > 1 ? "\(name), \(pageIndex + 1) / \(paths.count)" : name
    }

    private func close() {
        dismiss(animated: TVMotion.animationsEnabled)
    }
}
