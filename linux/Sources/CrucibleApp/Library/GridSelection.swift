import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// Picking titles in a grid to act on them together (the library grid and Clean Up's lists, `UICollectionView` editing on
/// iOS). Select, the card menu's Select or a Ctrl-click starts it; then a click picks or drops a title, a Shift-click takes
/// everything between it and the last title clicked, Ctrl+A or Select All takes the whole grid, and Back or Done ends it.
/// The floating bar offers what `LibraryBatchAction` allows for the titles picked and runs it a few titles at a time, its
/// count turning into the progress while it runs.
@MainActor
final class GridSelection {
    let bar = SelectionBarView()
    private(set) var picked: Set<String>?
    private var anchor: String?
    private var progressText: String?
    private var running: Task<Void, Never>?
    private let api: APIClient
    private weak var host: View?

    /// The grid's ids, in order.
    var ids: () -> [String] = { [] }
    var item: (String) -> PlexMetadata? = { _ in nil }
    /// Brings in what of the grid is not loaded yet (a paged library), then calls back; nil when everything is loaded.
    var loadEverything: ((@escaping @MainActor @Sendable () -> Void) -> Void)?
    /// Whether Crucible Server researches this library, so its research can be redone or taken back.
    var hasResearch: () -> Bool = { false }
    /// The picks changed: the screen redraws its cards and makes room for the bar.
    var onChange: () -> Void = {}
    /// An action went to the server for the titles given: the screen shows its effect and reloads what it shows.
    var onFinished: (LibraryBatchAction, [PlexMetadata]) -> Void = { _, _ in }

    init(api: APIClient, host: View) {
        self.api = api
        self.host = host
        bar.isHidden = true
        bar.onDone = { [weak self] in self?.end() }
        bar.onSelectAll = { [weak self] in self?.toggleAll() }
        bar.onAction = { [weak self] id, anchor in self?.choose(id, from: anchor) }
    }

    var isActive: Bool { picked != nil }

    /// Starts picking, with `id` picked when given.
    func begin(with id: String? = nil) {
        picked = id.map { [$0] } ?? []
        anchor = id
        refresh()
        if let window = host?.window { window.focus.focus(bar, animated: true) }
    }

    func end() {
        guard picked != nil else { return }
        picked = nil
        anchor = nil
        refresh()
    }

    /// A card clicked or chosen. While picking, or with Ctrl or Shift held, it is picked or dropped and this returns true;
    /// otherwise false, and the card opens as usual.
    func activate(_ id: String) -> Bool {
        let modifiers = host?.window?.modifiers ?? []
        guard isActive || !modifiers.isDisjoint(with: [.control, .shift]) else { return false }
        var current = picked ?? []
        if modifiers.contains(.shift), let anchor, let span = span(from: anchor, to: id) {
            current.formUnion(span)
        } else if current.contains(id) {
            current.remove(id)
        } else {
            current.insert(id)
        }
        picked = current
        anchor = id
        refresh()
        return true
    }

    /// `card` as it shows while picking: checked or not, or untouched when nothing is being picked.
    func card(_ card: CardItem) -> CardItem {
        var card = card
        card.selection = picked.map { $0.contains(card.id) }
        return card
    }

    /// Ctrl+A picks the whole grid, starting to pick when nothing was.
    func keyPressed(_ event: KeyEvent) -> Bool {
        guard event.key == Key.character("a"), event.modifiers == .control, !ids().isEmpty else { return false }
        if picked == nil { picked = [] }
        selectAll()
        return true
    }

    private func span(from start: String, to end: String) -> [String]? {
        let ids = ids()
        guard let a = ids.firstIndex(of: start), let b = ids.firstIndex(of: end) else { return nil }
        return Array(ids[min(a, b)...max(a, b)])
    }

    private var allPicked: Bool {
        let ids = ids()
        return !ids.isEmpty && (picked?.isSuperset(of: ids) ?? false)
    }

    private func toggleAll() {
        if allPicked {
            picked = []
            refresh()
        } else {
            selectAll()
        }
    }

    private func selectAll() {
        let take: @MainActor @Sendable () -> Void = { [weak self] in
            guard let self, self.picked != nil else { return }
            self.picked = Set(self.ids())
            self.refresh()
        }
        if let loadEverything { loadEverything(take) } else { take() }
    }

    /// The picked titles in the grid's order.
    private var pickedItems: [PlexMetadata] {
        guard let picked else { return [] }
        return ids().filter(picked.contains).compactMap(item)
    }

    private func refresh() {
        bar.isHidden = picked == nil
        if picked != nil { updateBar() }
        onChange()
    }

    private func updateBar() {
        let items = pickedItems
        let actions = running == nil
            ? LibraryBatchAction.offered(for: items, isOwner: ServerOwnership.isOwner(), hasResearch: hasResearch())
            : []
        bar.update(count: progressText ?? SelectionCopy.count(items.count),
                   selectAllTitle: allPicked ? SelectionCopy.selectNone : SelectionCopy.selectAll,
                   doneTitle: SelectionCopy.done,
                   actions: actions.map { SelectionBarView.Action(id: $0.rawValue, title: $0.title, symbol: Symbol($0.symbol), isDestructive: $0.isDestructive) })
    }

    private func choose(_ id: String, from anchor: Rect) {
        guard let action = LibraryBatchAction(rawValue: id), running == nil, let window = host?.window else { return }
        let items = pickedItems
        guard !items.isEmpty else { return }
        if action == .addToPlaylist {
            PlaylistPicker.present(adding: items, api: api, in: window)
            return
        }
        guard let question = action.confirmation(for: items) else {
            start(action, on: items)
            return
        }
        AlertView.confirm(title: question.title, message: question.message, confirm: action.title, role: action.isDestructive ? .destructive : .normal,
                          in: window) { [weak self] in
            self?.start(action, on: items)
        }
    }

    private func start(_ action: LibraryBatchAction, on items: [PlexMetadata]) {
        let total = items.count
        progressText = SelectionCopy.working(0, of: total)
        let api = api
        let report: @Sendable (Int) async -> Void = { [weak self] done in await self?.showProgress(done, of: total) }
        running = Task { [weak self] in
            self?.refresh()
            let outcome = await LibraryBatch.run(action, on: items, api: api, research: CompanionClient.paired(), progress: report)
            guard let self else { return }
            self.finish(action, items, outcome)
        }
    }

    private func showProgress(_ done: Int, of total: Int) {
        progressText = SelectionCopy.working(done, of: total)
        refresh()
    }

    /// Ends the run: the titles a merge or a deletion took away leave the picks with the picking, the screen reloads, and
    /// an alert says what failed, or that the server has an owner's tool.
    private func finish(_ action: LibraryBatchAction, _ items: [PlexMetadata], _ outcome: LibraryBatchOutcome) {
        running = nil
        progressText = nil
        if [.merge, .delete].contains(action) { picked = nil }
        refresh()
        onFinished(action, items)
        guard let window = host?.window else { return }
        if outcome.failed > 0 {
            AlertView.notice(title: outcome.title, message: outcome.firstError, in: window)
        } else if action.isOwnerTool {
            AlertView.notice(title: outcome.title, in: window)
        }
    }
}
