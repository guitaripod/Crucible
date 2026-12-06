import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// What a screen that picks titles in its collection view gives `LibrarySelection`.
@MainActor
protocol LibrarySelectionHosting: UIViewController {
    var selectionCollectionView: UICollectionView { get }
    /// The title a cell shows, or nil for a cell that cannot be picked (a header, a rail).
    func selectableItem(at indexPath: IndexPath) -> PlexMetadata?
    /// How many titles the screen lists, including those not loaded yet.
    var selectableTotal: Int { get }
    /// Brings in whatever is not loaded yet, then hands back every title cell's index path.
    func loadAllSelectable(_ done: @escaping @MainActor ([IndexPath]) -> Void)
    /// Whether Crucible Server researches the titles shown, so research can be redone or taken back.
    var selectionHasResearch: Bool { get }
    /// The screen whose navigation bar and toolbar the picking takes over: a hosting library, else the screen itself.
    var selectionBarHost: UIViewController { get }
    /// An action went to the server for `items`: the screen shows its effect and reloads what it shows.
    func selectionDidFinish(_ action: LibraryBatchAction, items: [PlexMetadata])
}

/// Picking titles in a grid to act on them together (`GridSelection` on Linux): the collection view's editing mode with
/// multiple selection, started from Select in a menu or by a two-finger pan across posters. As in Downloads, Done takes the
/// navigation bar's trailing items and a toolbar takes the tab bar's place, with Select All, the count and an Actions menu
/// of what `LibraryBatchAction` allows for the titles picked; an action runs a few titles at a time with its progress in
/// place of the count.
@MainActor
final class LibrarySelection {
    private struct SavedBar {
        let right: [UIBarButtonItem]?
        let titleMenuProvider: (([UIMenuElement]) -> UIMenu?)?
        let tabBarHidden: Bool
    }

    private let api: APIClient
    private weak var host: (any LibrarySelectionHosting)?
    private var saved: SavedBar?
    private var progress: String?
    private var running: Task<Void, Never>?

    private lazy var doneItem = UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak self] _ in self?.end() })
    private lazy var selectAllItem = UIBarButtonItem(title: SelectionCopy.selectAll, primaryAction: UIAction { [weak self] _ in self?.toggleAll() })
    private let countLabel: UILabel = {
        let label = UILabel()
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.adjustsFontForContentSizeCategory = true
        label.textColor = .secondaryLabel
        return label
    }()
    private lazy var actionsItem: UIBarButtonItem = {
        let menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.actionElements() ?? [])
        }])
        let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: menu)
        item.accessibilityLabel = String(localized: "Actions", comment: "Button that opens what can be done to the titles picked in a grid")
        return item
    }()

    init(api: APIClient, host: any LibrarySelectionHosting) {
        self.api = api
        self.host = host
    }

    var isActive: Bool { saved != nil }

    /// Starts picking, with the title at `indexPath` picked when given.
    func begin(with indexPath: IndexPath? = nil) {
        guard let host else { return }
        let collectionView = host.selectionCollectionView
        if !isActive {
            let bar = host.selectionBarHost
            let item = bar.navigationItem
            saved = SavedBar(right: item.rightBarButtonItems, titleMenuProvider: item.titleMenuProvider, tabBarHidden: bar.tabBarController?.tabBar.isHidden ?? false)
            collectionView.allowsMultipleSelectionDuringEditing = true
            collectionView.isEditing = true
            item.titleMenuProvider = nil
            item.setRightBarButtonItems([doneItem], animated: true)
            bar.setToolbarItems([selectAllItem, .flexibleSpace(), UIBarButtonItem(customView: countLabel), .flexibleSpace(), actionsItem], animated: false)
            bar.tabBarController?.tabBar.isHidden = true
            bar.navigationController?.setToolbarHidden(false, animated: true)
            Haptics.selection()
            MidgarLog.info("Selection began", category: .ui)
        }
        if let indexPath, host.selectableItem(at: indexPath) != nil {
            collectionView.selectItem(at: indexPath, animated: false, scrollPosition: [])
        }
        update()
    }

    func end() {
        guard let host, let saved else { return }
        let collectionView = host.selectionCollectionView
        collectionView.indexPathsForSelectedItems?.forEach { collectionView.deselectItem(at: $0, animated: false) }
        collectionView.isEditing = false
        let bar = host.selectionBarHost
        bar.navigationItem.titleMenuProvider = saved.titleMenuProvider
        bar.navigationItem.setRightBarButtonItems(saved.right, animated: true)
        bar.navigationController?.setToolbarHidden(true, animated: true)
        bar.setToolbarItems(nil, animated: false)
        bar.tabBarController?.tabBar.isHidden = saved.tabBarHidden
        self.saved = nil
    }

    /// The picks changed: the count, Select All's title and whether the actions can be opened follow.
    func update() {
        guard isActive else { return }
        let count = pickedItems.count
        countLabel.text = progress ?? SelectionCopy.count(count)
        countLabel.sizeToFit()
        selectAllItem.title = allPicked ? SelectionCopy.selectNone : SelectionCopy.selectAll
        selectAllItem.isEnabled = running == nil
        actionsItem.isEnabled = count > 0 && running == nil
    }

    /// The picked titles in the grid's order.
    private var pickedItems: [PlexMetadata] {
        guard let host else { return [] }
        return (host.selectionCollectionView.indexPathsForSelectedItems ?? []).sorted().compactMap(host.selectableItem(at:))
    }

    private var allPicked: Bool {
        guard let host else { return false }
        let total = host.selectableTotal
        return total > 0 && pickedItems.count >= total
    }

    private func toggleAll() {
        guard let host else { return }
        let collectionView = host.selectionCollectionView
        if allPicked {
            collectionView.indexPathsForSelectedItems?.forEach { collectionView.deselectItem(at: $0, animated: false) }
            update()
            return
        }
        host.loadAllSelectable { [weak self, weak collectionView] paths in
            guard let self, self.isActive, let collectionView else { return }
            paths.forEach { collectionView.selectItem(at: $0, animated: false, scrollPosition: []) }
            Haptics.selection()
            self.update()
        }
    }

    /// The actions for the titles picked: the viewer's own first, the owner's tools next, the destructive last.
    private func actionElements() -> [UIMenuElement] {
        guard let host else { return [] }
        let items = pickedItems
        let offered = LibraryBatchAction.offered(for: items, isOwner: ServerOwnership.isOwner(), hasResearch: host.selectionHasResearch)
        var own: [UIMenuElement] = []
        var owner: [UIMenuElement] = []
        var destructive: [UIMenuElement] = []
        for action in offered {
            if action == .addToPlaylist {
                own.append(PlaylistMenu.addMenu(for: items, api: api, host: host))
                continue
            }
            let element = UIAction(title: action.title, image: UIImage(systemName: action.symbol), attributes: action.isDestructive ? .destructive : []) { [weak self] _ in
                self?.choose(action, on: items)
            }
            if action.isDestructive {
                destructive.append(element)
            } else if action.isOwnerTool {
                owner.append(element)
            } else {
                own.append(element)
            }
        }
        return [own, owner, destructive].filter { !$0.isEmpty }.map { UIMenu(options: .displayInline, children: $0) }
    }

    private func choose(_ action: LibraryBatchAction, on items: [PlexMetadata]) {
        guard let host, running == nil else { return }
        guard let question = action.confirmation(for: items) else {
            start(action, on: items)
            return
        }
        let alert = UIAlertController(title: question.title, message: question.message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: action.title, style: action.isDestructive ? .destructive : .default) { [weak self] _ in
            self?.start(action, on: items)
        })
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        host.present(alert, animated: true)
    }

    private func start(_ action: LibraryBatchAction, on items: [PlexMetadata]) {
        let total = items.count
        let api = api
        progress = SelectionCopy.working(0, of: total)
        update()
        let report: @Sendable (Int) async -> Void = { [weak self] done in await self?.showProgress(done, of: total) }
        MidgarLog.notice("Selection \(action.rawValue) on \(total) titles", category: .ui)
        running = Task { [weak self] in
            let outcome = await LibraryBatch.run(action, on: items, api: api, research: CompanionClient.paired(), progress: report)
            self?.finish(action, items, outcome)
        }
    }

    private func showProgress(_ done: Int, of total: Int) {
        progress = SelectionCopy.working(done, of: total)
        update()
    }

    /// Ends a run: a merge or a deletion ends the picking, since its titles are gone; the screen reloads and a haptic, or an
    /// alert with the server's reason, says how it went.
    private func finish(_ action: LibraryBatchAction, _ items: [PlexMetadata], _ outcome: LibraryBatchOutcome) {
        running = nil
        progress = nil
        if [.merge, .delete].contains(action) { end() }
        update()
        host?.selectionDidFinish(action, items: items)
        guard outcome.failed > 0 else {
            Haptics.success()
            return
        }
        Haptics.error()
        host?.presentSimpleAlert(title: outcome.title, message: outcome.firstError ?? "")
    }
}
