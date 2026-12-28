import CrucibleCore
import CrucibleDesign
import UIKit

/// The stage at the top of Home: the titles worth opening Crucible for, one to a page.
struct HomeStageConfiguration: UIContentConfiguration {
    struct Actions {
        var onPrimary: (String) -> Void
        /// Runs when a finger goes down on the primary button, before it is known to be a tap.
        var onPrimaryTouch: (String) -> Void
        var onDetails: (String) -> Void
        var menu: (String) -> UIContextMenuConfiguration?
        /// Where the stage is between its pages, at every frame of a turn.
        var onTurn: (CGFloat) -> Void
        /// The page the stage came to rest on.
        var onRest: (String) -> Void
    }

    var pages: [HomeHeroModel]
    var index: Int
    var geometry: HomeStageGeometry
    /// The height the words get, under the bars and down to the foot of the stage.
    var minimumHeight: CGFloat
    var actions: Actions

    func makeContentView() -> UIView & UIContentView { HomeStageView(configuration: self) }

    func updated(for state: UIConfigurationState) -> HomeStageConfiguration { self }
}

final class HomeStageView: UIView, UIContentView {
    private var current: HomeStageConfiguration
    private let scrollView = UIScrollView()
    private let row = UIStackView()
    private let pageControl = UIPageControl()
    private var pageViews: [HomeStagePageView] = []
    private var minimumHeight: NSLayoutConstraint!
    private var controlSides: [NSLayoutConstraint] = []
    private var controlLeading: NSLayoutConstraint!
    private var settledWidth: CGFloat = 0
    private var restingID: String?

    var configuration: UIContentConfiguration {
        get { current }
        set {
            guard let newValue = newValue as? HomeStageConfiguration else { return }
            current = newValue
            apply()
        }
    }

    init(configuration: HomeStageConfiguration) {
        current = configuration
        super.init(frame: .zero)
        preferContentHeight()
        build()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func build() {
        scrollView.isPagingEnabled = true
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.clipsToBounds = false
        scrollView.scrollsToTop = false
        scrollView.contentInsetAdjustmentBehavior = .never
        scrollView.delegate = self
        row.alignment = .fill
        pageControl.hidesForSinglePage = true
        pageControl.currentPageIndicatorTintColor = Theme.Color.onArt
        pageControl.pageIndicatorTintColor = Theme.Color.onArt.withAlphaComponent(0.35)
        pageControl.overrideUserInterfaceStyle = .dark
        pageControl.accessibilityIdentifier = "home.stage.pages"
        pageControl.addAction(UIAction { [weak self] _ in self?.turnToChosenPage() }, for: .valueChanged)
        [scrollView, row, pageControl].forEach { $0.translatesAutoresizingMaskIntoConstraints = false }
        addSubview(scrollView)
        addSubview(pageControl)
        scrollView.addSubview(row)
        minimumHeight = heightAnchor.constraint(greaterThanOrEqualToConstant: 0)
        controlLeading = pageControl.leadingAnchor.constraint(equalTo: leadingAnchor)
        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: pageControl.topAnchor, constant: -Theme.Space.xxs),
            row.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            row.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            row.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            row.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            row.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            pageControl.bottomAnchor.constraint(equalTo: bottomAnchor),
            minimumHeight,
        ])
    }

    private func apply() {
        minimumHeight.constant = current.minimumHeight
        let gutter = Theme.Room(width: current.geometry.window.width, height: current.geometry.window.height).gutter
        while pageViews.count < current.pages.count { addPage() }
        while pageViews.count > current.pages.count { pageViews.removeLast().removeFromSuperview() }
        for (view, model) in zip(pageViews, current.pages) {
            view.show(model, geometry: current.geometry, gutter: gutter, actions: current.actions)
        }
        pageControl.numberOfPages = current.pages.count
        NSLayoutConstraint.deactivate(controlSides)
        controlLeading.constant = gutter - 8
        controlSides = [current.geometry.isUpright ? pageControl.centerXAnchor.constraint(equalTo: centerXAnchor) : controlLeading]
        NSLayoutConstraint.activate(controlSides)
        guard !scrollView.isTracking, !scrollView.isDecelerating else { return }
        settledWidth = 0
        setNeedsLayout()
    }

    private func addPage() {
        let view = HomeStagePageView()
        row.addArrangedSubview(view)
        view.widthAnchor.constraint(equalTo: scrollView.frameLayoutGuide.widthAnchor).isActive = true
        pageViews.append(view)
    }

    /// Keeps the stage on its page when its width or its pages change.
    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.width != settledWidth else { return }
        settledWidth = bounds.width
        scrollView.layoutIfNeeded()
        scrollView.contentOffset.x = CGFloat(current.index) * bounds.width
        pageControl.currentPage = current.index
        restingID = current.pages[safe: current.index]?.id
        turned()
    }

    private func turnToChosenPage() {
        let x = CGFloat(pageControl.currentPage) * scrollView.bounds.width
        guard !UIAccessibility.isReduceMotionEnabled else {
            scrollView.contentOffset.x = x
            return rested()
        }
        scrollView.setContentOffset(CGPoint(x: x, y: 0), animated: true)
    }

    private func turned() {
        guard scrollView.bounds.width > 0 else { return }
        let position = scrollView.contentOffset.x / scrollView.bounds.width
        for (index, view) in pageViews.enumerated() {
            view.alpha = max(0, 1 - abs(CGFloat(index) - position) * 1.8)
        }
        current.actions.onTurn(position)
    }

    private func rested() {
        guard scrollView.bounds.width > 0 else { return }
        let index = min(max(Int((scrollView.contentOffset.x / scrollView.bounds.width).rounded()), 0), max(current.pages.count - 1, 0))
        current.index = index
        pageControl.currentPage = index
        guard let id = current.pages[safe: index]?.id, id != restingID else { return }
        restingID = id
        Haptics.selection()
        current.actions.onRest(id)
    }
}

extension HomeStageView: UIScrollViewDelegate {
    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard settledWidth > 0 else { return }
        turned()
        guard scrollView.isTracking || scrollView.isDecelerating else { return }
        pageControl.currentPage = Int((scrollView.contentOffset.x / max(scrollView.bounds.width, 1)).rounded())
    }

    func scrollViewDidEndDecelerating(_ scrollView: UIScrollView) { rested() }
    func scrollViewDidEndScrollingAnimation(_ scrollView: UIScrollView) { rested() }
    func scrollViewDidEndDragging(_ scrollView: UIScrollView, willDecelerate decelerate: Bool) {
        if !decelerate { rested() }
    }
}
