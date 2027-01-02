import CrucibleCore
import CrucibleDesign
import UIKit

/// The host every collection-based tvOS screen is built on: a `TVCollectionView` and a `TVStateView`
/// pinned to the screen's edges, with the focus rules written once.
///
/// - `show(state:)` and `showContent()` swap the two views. While a state without a button is
///   showing, focus sits on the state view's anchor, so Menu pops the screen instead of leaving the
///   app; when the content returns, focus moves back to the collection.
/// - Focus is remembered by item identifier (`adopt(_:)` wires the diffable data source), so a
///   refresh that shifts positions still restores the right card. `initialFocusIndexPath()` is the
///   only focus hook a screen normally overrides.
/// - Play/Pause on a focused item goes to `playFocused(at:)`; a screen that does not handle it
///   returns false and the press continues up the responder chain.
/// - `makeTaskSlot()` returns a `TVTaskSlot` that is cancelled when the screen disappears.
///
/// A screen with its own layout (Detail, Settings) overrides `installViews()`.
class TVScreenViewController: UIViewController, UICollectionViewDelegate {
    final let collectionView: TVCollectionView
    final let stateView = TVStateView()
    final let focusMemory = TVFocusMemory()

    /// Where focus goes when the viewer comes back to the screen, in place of where it was (`landFocus`).
    private var landing: AnyHashable?
    private let hostAnchor = TVFocusAnchorView()
    private var slots: [TVTaskSlot] = []
    private var identifierForIndexPath: ((IndexPath) -> AnyHashable?)?
    private var indexPathForIdentifier: ((AnyHashable) -> IndexPath?)?
    private var hasItems: (() -> Bool)?
    private var coverWatch: CoverWatch?
    private var tileSizeWatch: TileSizeWatch?
    private var redrawItems: (() -> Void)?

    /// A screen that has to constrain its scrolling passes its own `TVCollectionView` subclass,
    /// created with the same `layout`.
    init(layout: UICollectionViewLayout, collectionView: TVCollectionView? = nil) {
        self.collectionView = collectionView ?? TVCollectionView(frame: .zero, collectionViewLayout: layout)
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    final var isShowingState: Bool { !stateView.isHidden }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.Color.canvas
        collectionView.delegate = self
        hostAnchor.isNeeded = { [weak self] in
            guard let self else { return false }
            return !isShowingState && !(hasItems?() ?? true)
        }
        collectionView.playPauseHandler = { [weak self] indexPath in self?.playFocused(at: indexPath) ?? false }
        installViews()
        stateView.isHidden = true
        if hidesBarsWhileScrolling { setContentScrollView(collectionView, for: .top) }
    }

    /// Whether the tab bar slides away as the collection scrolls, the way every tvOS app's content pushes the bar off the top
    /// of the screen. Search answers no: the search controller collapses its own field over its results.
    var hidesBarsWhileScrolling: Bool { true }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        navigationController?.setNavigationBarHidden(true, animated: false)
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        slots.forEach { $0.cancelUnlessKeptAlive() }
    }

    /// Adds the collection view, the state view and the focus fallback, pinned to the view's edges.
    /// Override to place them differently; call `super` for the default layout.
    func installViews() {
        [collectionView, stateView, hostAnchor].forEach {
            $0.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview($0)
        }
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            stateView.topAnchor.constraint(equalTo: view.topAnchor),
            stateView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            stateView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            stateView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            hostAnchor.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hostAnchor.centerYAnchor.constraint(equalTo: view.centerYAnchor),
            hostAnchor.widthAnchor.constraint(equalToConstant: 2),
            hostAnchor.heightAnchor.constraint(equalToConstant: 2),
        ])
    }

    /// Wires the diffable data source so focus can be remembered and restored by item identifier.
    final func adopt<Section: Hashable & Sendable, Item: Hashable & Sendable>(_ dataSource: UICollectionViewDiffableDataSource<Section, Item>) {
        identifierForIndexPath = { [weak dataSource] in dataSource?.itemIdentifier(for: $0).map { AnyHashable($0) } }
        indexPathForIdentifier = { [weak dataSource] identifier in
            (identifier.base as? Item).flatMap { dataSource?.indexPath(for: $0) }
        }
        hasItems = { [weak dataSource] in (dataSource?.snapshot().numberOfItems ?? 0) > 0 }
        redrawItems = { [weak dataSource] in
            guard let dataSource else { return }
            dataSource.applyReconfiguringExisting(dataSource.snapshot())
        }
        coverWatch = CoverWatch { [weak self] in self?.coversChanged() }
        tileSizeWatch = TileSizeWatch { [weak self] in self?.tileSizeChanged() }
    }

    /// What the viewer has blurred changed: every item is drawn again where it stands. A screen that keeps what it drew makes it
    /// again first.
    func coversChanged() {
        redrawItems?()
    }

    /// The viewer picked another tile size: the shelves and grids are laid out again and every card is drawn at its new size.
    func tileSizeChanged() {
        collectionView.collectionViewLayout.invalidateLayout()
        redrawItems?()
    }

    final func makeTaskSlot() -> TVTaskSlot {
        let slot = TVTaskSlot()
        slots.append(slot)
        return slot
    }

    /// Replaces the content with a state. Focus moves to the state's button, or to the anchor when it
    /// has none, whenever it was inside the screen's content or state.
    final func show(state: TVStateView.State) {
        let hadFocus = ownsFocus
        swapContent(animated: !isShowingState) {
            self.collectionView.isHidden = true
            self.stateView.isHidden = false
            self.stateView.show(state)
        }
        if hadFocus { requestFocusUpdate() }
    }

    /// Shows the collection again. If focus was on the state view's button or anchor, or a reload took the item it was on, it
    /// moves to `item` when there is one, else to the collection's preferred item.
    final func showContent(landingOn item: AnyHashable? = nil) {
        let hadFocus = ownsFocus || hasLostFocus
        if hadFocus, let item { landFocus(on: item) }
        swapContent(animated: isShowingState) {
            self.stateView.isHidden = true
            self.collectionView.isHidden = false
        }
        if hadFocus { requestFocusUpdate() }
        if item != nil { endLanding() }
    }

    /// Applies a swap between the content and a state as a cross-dissolve while the screen is on display, the way tvOS
    /// fades between loading and loaded, and at once before it appears or under Reduce Motion.
    private func swapContent(animated: Bool, _ changes: @escaping () -> Void) {
        guard animated, view.window != nil else {
            changes()
            return
        }
        TVMotion.dissolve(view, animations: changes)
    }

    /// Which item gets focus when nothing was remembered. Nil lets the focus engine choose.
    func initialFocusIndexPath() -> IndexPath? { nil }

    /// Handles Play/Pause on the focused item; return false to decline.
    func playFocused(at indexPath: IndexPath) -> Bool { false }

    /// Puts the cursor on `item` when the screen next takes focus, for a viewer who comes back from a player that moved on
    /// without it. The card is brought into view now, while something still covers the screen, so what is uncovered is
    /// already where it stays. An item that is not on the screen changes nothing.
    final func landFocus(on item: AnyHashable) {
        guard let path = indexPathForIdentifier?(item) else { return }
        landing = item
        focusMemory.move(to: item, at: path)
        restoresFocusAfterTransition = false
        reveal(path)
    }

    /// Whether focus is on its way to a card of this screen (`landFocus`).
    final var isLandingFocus: Bool { landing != nil }

    /// Takes focus to the landing card if the transition did not.
    private func settleLanding() {
        guard landing != nil else { return }
        requestFocusUpdate()
        endLanding()
    }

    private func endLanding() {
        landing = nil
        restoresFocusAfterTransition = true
    }

    /// The card focus lands on, once it is on the screen.
    private var landingCard: UICollectionViewCell? {
        guard !isShowingState, let landing, let path = indexPathForIdentifier?(landing) else { return nil }
        return collectionView.cellForItem(at: path)
    }

    /// Scrolls the page and the shelf `path` is on until its card is in view, without moving focus.
    func reveal(_ path: IndexPath) {
        collectionView.layoutIfNeeded()
        collectionView.scrollToItem(at: path, at: .centeredVertically, animated: false)
        collectionView.layoutIfNeeded()
        revealInShelf(path)
        collectionView.layoutIfNeeded()
    }

    /// Scrolls the shelf `target` is on until the card stands where the shelf's first card rests, leaving the page where it is.
    final func revealInShelf(_ target: IndexPath) {
        let visible = collectionView.indexPathsForVisibleItems.first { $0.section == target.section }
        guard let shelf = visible.flatMap({ collectionView.cellForItem(at: $0) }).flatMap(Self.enclosingShelf),
              let start = collectionView.layoutAttributesForItem(at: IndexPath(item: 0, section: target.section))?.frame.minX,
              let end = collectionView.layoutAttributesForItem(at: target)?.frame.minX
        else { return }
        let rest = -shelf.adjustedContentInset.left
        let farthest = max(shelf.contentSize.width - shelf.bounds.width + shelf.adjustedContentInset.right, rest)
        shelf.setContentOffset(CGPoint(x: min(rest + end - start, farthest), y: shelf.contentOffset.y), animated: false)
    }

    /// The horizontal scroller a shelf's cell sits in, inside the page's own collection view.
    private static func enclosingShelf(of cell: UICollectionViewCell) -> UIScrollView? {
        var view = cell.superview
        while let candidate = view, !(candidate is UICollectionView) {
            if let scroller = candidate as? UIScrollView { return scroller }
            view = candidate.superview
        }
        return nil
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        settleLanding()
        if hasLostFocus { requestFocusUpdate() }
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if let landingCard { return [landingCard] }
        if isShowingState { return [stateView] }
        if hasItems?() ?? true { return [collectionView] }
        return [hostAnchor]
    }

    func indexPathForPreferredFocusedView(in collectionView: UICollectionView) -> IndexPath? {
        focusMemory.preferredIndexPath(resolving: { [indexPathForIdentifier] in indexPathForIdentifier?($0) }) ?? initialFocusIndexPath()
    }

    func collectionView(
        _ collectionView: UICollectionView,
        didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
        with coordinator: UIFocusAnimationCoordinator
    ) {
        focusMemory.record(context, identifier: context.nextFocusedIndexPath.flatMap { identifierForIndexPath?($0) })
        if let landing, let next = context.nextFocusedIndexPath, identifierForIndexPath?(next) == landing { endLanding() }
    }

    private var ownsFocus: Bool {
        guard let focused = UIFocusSystem.focusSystem(for: view)?.focusedItem as? UIView else { return false }
        return focused.isDescendant(of: view)
    }

    /// Whether this screen is on display with the focus nowhere at all. A list that reloads while a player closes over it can
    /// take away the very item the system was about to give the focus back to, and the remote then moves nothing.
    private var hasLostFocus: Bool {
        guard view.window != nil, presentedViewController == nil, let system = UIFocusSystem.focusSystem(for: view) else { return false }
        guard let focused = system.focusedItem else { return true }
        return (focused as? UIView).map { $0.window == nil } ?? false
    }

    private func requestFocusUpdate() {
        view.layoutIfNeeded()
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
    }
}
