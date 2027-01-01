import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The owner's Clean Up of one library (`CleanupViewController` on iOS): every title read once, then a chip for each kind of
/// trouble `LibraryCleanup` found, with how many: duplicates (each title once, opening its copies side by side), titles kept in
/// several files, titles the agent could not match, files Library Research could not identify or left alone, and videos
/// under a minute. Merge All and Keep Best of Each fix a whole kind at once, with their progress in the header; the other
/// kinds are picked with Select and acted on from the selection bar, and every card's menu carries the owner's tools.
@MainActor
final class CleanupScreen: ScreenView {
    private enum Control {
        static let mergeAll = "mergeAll"
        static let keepBestAll = "keepBestAll"
        static let select = "select"
        static let sort = "sort"
    }

    private let api: APIClient
    private let directory: PlexDirectory
    private let kind: LibraryGridKind
    private let onChanged: () -> Void
    private let page = PageView()
    private let heading: ScreenTitleView
    private let kinds = ChipRowView()
    /// What the kind shown is and what fixes it, under the chips so they stay put as it changes.
    private let explanation = ScreenTitleView(title: "")
    private let tools = ChipRowView()
    private let grid = CardGridView()
    private let state = StateView()
    private var report: LibraryCleanupReport?
    private var shown = CleanupKind.duplicates
    private var itemsById: [String: PlexMetadata] = [:]
    private var groupsById: [String: DuplicateGroup] = [:]
    /// Every finding of the kind shown, in order; the grid holds the first `shownCount` of them and grows as the page
    /// scrolls near its end, so a kind with thousands opens as fast as one with a few.
    private var kindIds: [String] = []
    private var shownCount = CleanupScreen.cardsPerPage
    private static let cardsPerPage = 120
    private var progress: String?
    /// What each step of the run under way did, applied to the report together when it ends.
    private var doneChanges: [CleanupChange] = []
    private var loadTask: Task<Void, Never>?
    private var workTask: Task<Void, Never>?
    private lazy var selection = GridSelection(api: api, host: self)
    private lazy var actions = LibraryActions(api: api, kind: kind, host: self) { [weak self] item, watched in
        self?.setWatched(item, watched)
    }

    init(api: APIClient, directory: PlexDirectory, kind: LibraryGridKind, onChanged: @escaping () -> Void) {
        self.api = api
        self.directory = directory
        self.kind = kind
        self.onChanged = onChanged
        heading = ScreenTitleView(title: CleanupCopy.title, summary: directory.title)
        super.init()
        [page, state].forEach(addSubview)
        page.setSections([heading, kinds, explanation, tools, grid])
        page.onScroll = { [weak self] offset in
            self?.rootView?.contentScrolled(offset: offset)
            self?.growIfNearEnd()
        }
        page.isHidden = true
        kinds.onSelect = { [weak self] chip in self?.show(CleanupKind(rawValue: chip.id)) }
        tools.onSelect = { [weak self] chip in self?.tool(chip.id) }
        installGrid()
        installSelection()
        state.show(.loading(title: CleanupCopy.reading))
    }

    override var preferredFocusView: View? { state.isHidden ? (grid.items.isEmpty ? kinds : grid) : state }

    override var remembersFocus: Bool { true }

    override func screenDidAppear() {
        guard report == nil else { return }
        if let kept = CleanupReports.shared.report(sectionId: section, api: api) {
            let clock = ContinuousClock()
            let start = clock.now
            apply(kept)
            MidgarLog.notice("Clean Up section=\(section) opened on the kept report titles=\(kept.total) apply=\((clock.now - start).milliseconds)ms", category: .ui)
        }
        load()
    }

    private var section: String { directory.key ?? "" }

    override func screenWillDisappear() {
        loadTask?.cancel()
    }

    override func handleBack() -> Bool {
        guard selection.isActive else { return false }
        selection.end()
        return true
    }

    override func keyPressed(_ event: KeyEvent) -> Bool {
        (shown != .duplicates && selection.keyPressed(event)) || super.keyPressed(event)
    }

    private func installGrid() {
        grid.onActivate = { [weak self] card in self?.activate(card.id) }
        grid.onPlay = { [weak self] card in
            guard let self, !self.selection.isActive, let item = self.itemsById[card.id] else { return false }
            return self.actions.play(item, isRecent: false)
        }
        grid.onContextMenu = { [weak self] card, point in self?.presentMenu(for: card.id, at: point) }
        actions.onSelect = { [weak self] item in
            guard self?.shown != .duplicates else { return }
            self?.selection.begin(with: item.id)
        }
        actions.isResearched = { [weak self] item in
            guard let self, let report = self.report, report.hasResearch else { return false }
            return report.notes[item.id] != nil || self.shown == .needsLook || self.shown == .refused
        }
        actions.reload = { [weak self] in self?.changed() }
    }

    private func installSelection() {
        addSubview(selection.bar)
        selection.ids = { [weak self] in self?.kindIds ?? [] }
        selection.item = { [weak self] id in self?.itemsById[id] }
        selection.hasResearch = { [weak self] in self?.report?.hasResearch ?? false }
        selection.onChange = { [weak self] in self?.selectionChanged() }
        selection.onFinished = { [weak self] action, items in self?.changed(action.cleanupChange(for: items)) }
    }

    private func selectionChanged() {
        grid.setItems(grid.items.map(selection.card))
        applyTools()
        setNeedsLayout()
    }

    // MARK: Loading

    private func load() {
        loadTask?.cancel()
        let api = api
        let section = directory.key ?? ""
        let matchesTitles = directory.matchesTitles
        let research = ServerOwnership.allows(.crucibleServer, on: section) ? CompanionClient.paired() : nil
        loadTask = Task { [weak self] in
            do {
                let clock = ContinuousClock()
                let start = clock.now
                let report = try await CleanupReports.shared.read(sectionId: section, matchesTitles: matchesTitles, api: api, research: research)
                guard !Task.isCancelled, let self else { return }
                let loaded = clock.now
                self.apply(report)
                MidgarLog.notice("Clean Up section=\(section) titles=\(report.total) duplicates=\(report.duplicates.count) versions=\(report.versions.count) needsLook=\(report.needsLook.count) refused=\(report.refused.count) short=\(report.short.count) load=\((loaded - start).milliseconds)ms apply=\((clock.now - loaded).milliseconds)ms", category: .ui)
            } catch {
                guard !Task.isCancelled, let self else { return }
                guard self.report == nil else {
                    MidgarLog.error("Clean Up section=\(section) could not be read again: \(error)", category: .networking)
                    return
                }
                self.showState(.error(title: ManageCopy.failed, message: ConnectionError.message(for: error), retryTitle: String(localized: "Try Again"),
                                      retry: { [weak self] in
                                          self?.showState(.loading(title: CleanupCopy.reading))
                                          self?.load()
                                      }))
            }
        }
    }

    /// Something changed on the server: `change`, when known, shows at once, the library screen behind updates, and the
    /// report is read again without a loading state.
    private func changed(_ change: CleanupChange? = nil) {
        let kept = CleanupReports.shared.changed(sectionId: section, api: api, by: change)
        if change != nil, let kept { apply(kept) }
        onChanged()
        load()
    }

    private func apply(_ report: LibraryCleanupReport) {
        self.report = report
        guard !report.isClean else {
            heading.summary = [directory.title, CleanupCopy.summary(report)].compactMap { $0 }.joined(separator: " · ")
            showState(.empty(title: CleanupCopy.nothing, message: CleanupCopy.nothingMessage, symbol: "sparkles", action: nil))
            return
        }
        if !report.kinds.contains(shown) { shown = report.kinds[0] }
        applyKind()
        showContent()
    }

    private func show(_ kind: CleanupKind?) {
        guard let kind, kind != shown else { return }
        selection.end()
        shown = kind
        shownCount = Self.cardsPerPage
        applyKind()
        page.setOffset(0, animated: false)
    }

    // MARK: Drawing the kind shown

    private func applyKind() {
        guard let report else { return }
        heading.summary = [directory.title, progress ?? CleanupCopy.summary(report)].compactMap { $0 }.joined(separator: " · ")
        explanation.detail = shown.explanation
        kinds.setChips(report.kinds.map { kind in
            ChipRowView.Chip(id: kind.rawValue, title: "\(kind.title)  \(report.count(kind).formatted())", symbol: Symbol(kind.symbol), isSelected: kind == shown)
        })
        applyTools()
        if shown == .duplicates {
            groupsById = Dictionary(report.duplicates.map { ($0.id, $0) }) { first, _ in first }
            itemsById = Dictionary(report.duplicates.map { ($0.id, $0.keeper) }) { first, _ in first }
            kindIds = SortableList.cleanup.sorted(report.duplicates).map(\.id)
        } else {
            let items = report.items(shown)
            groupsById = [:]
            itemsById = Dictionary(items.map { ($0.id, $0) }) { first, _ in first }
            kindIds = SortableList.cleanup.sorted(items).map(\.id)
        }
        applyCards()
    }

    /// Puts the first `shownCount` findings of the kind in the grid.
    private func applyCards() {
        guard let report else { return }
        grid.setItems(kindIds.prefix(shownCount).compactMap { id in
            if let group = groupsById[id] { return card(for: group) }
            return itemsById[id].map { selection.card(card(for: $0, report: report)) }
        })
        page.setNeedsLayout()
        setNeedsLayout()
    }

    /// Adds the next page of cards once the page scrolls within a screen and a half of its end.
    private func growIfNearEnd() {
        guard shownCount < kindIds.count, page.offset >= page.maximumOffset - page.frame.height * 1.5 else { return }
        shownCount += Self.cardsPerPage
        applyCards()
    }

    private func applyTools() {
        var chips: [ChipRowView.Chip] = []
        let busy = workTask != nil
        switch shown {
        case .duplicates:
            chips.append(.init(id: Control.mergeAll, title: CleanupCopy.mergeAll, symbol: "arrow.triangle.merge", isDimmed: busy))
        case .versions:
            chips.append(.init(id: Control.keepBestAll, title: CleanupCopy.keepBestAll, symbol: "square.stack.3d.down.right", isDimmed: busy))
            chips.append(.init(id: Control.select, title: SelectionCopy.select, symbol: Symbol(SelectionCopy.symbol), isSelected: selection.isActive))
        default:
            chips.append(.init(id: Control.select, title: SelectionCopy.select, symbol: Symbol(SelectionCopy.symbol), isSelected: selection.isActive))
        }
        if let menu = sortMenu, menu.isWorthShowing { chips.append(.init(id: Control.sort, title: SortMenu.title(menu), opensMenu: true)) }
        tools.setChips(chips)
    }

    private var sortMenu: ListSortMenu? {
        report.map { shown == .duplicates ? SortableList.cleanup.menu(for: $0.duplicates) : SortableList.cleanup.menu(for: $0.items(shown)) }
    }

    private func presentSort() {
        guard let menu = sortMenu else { return }
        SortMenu.present(menu, from: tools.frameInWindow(of: Control.sort) ?? tools.frameInWindow, in: window) { [weak self] key in
            SortableList.cleanup.select(key: key)
            self?.applyKind()
        }
    }

    /// A duplicate as one card: its best copy's poster, with how many copies there are and what the spare ones take.
    private func card(for group: DuplicateGroup) -> CardItem {
        var card = LibraryCards.grid(group.keeper, kind: kind)
        card.subtitle = CleanupCopy.toFree(group.spareBytes)
        card.isUnwatched = false
        card.isWatched = false
        card.progress = nil
        card.canToggleWatched = false
        card.badgeText = "×\(group.copies.count)"
        return card
    }

    /// A title of another kind: what is wrong with it under its title.
    private func card(for item: PlexMetadata, report: LibraryCleanupReport) -> CardItem {
        var card = LibraryCards.grid(item, kind: kind)
        switch shown {
        case .versions:
            card.subtitle = CleanupCopy.toFree(LibraryCleanup.spareVersions(of: item).reduce(Int64(0)) { $0 + $1.size })
            card.badgeText = "×\(item.Media?.count ?? 0)"
        case .needsLook, .refused: card.subtitle = report.notes[item.id].map(Self.reason) ?? card.subtitle
        case .short: card.subtitle = [CleanupCopy.shortLength(item), LibraryDuplicates.label(of: item.Media?.first)].compactMap { $0 }.joined(separator: " · ")
        case .unmatched: card.subtitle = LibraryDuplicates.label(of: item.Media?.first) ?? card.subtitle
        case .duplicates: break
        }
        return card
    }

    /// Research's note without the sentence that only repeats the state ("Not researched, since …: its name says x" keeps
    /// what follows the colon).
    private static func reason(_ note: String) -> String {
        guard let colon = note.firstIndex(of: ":") else { return note }
        let rest = note[note.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? note : rest
    }

    // MARK: Acting

    private func setWatched(_ item: PlexMetadata, _ watched: Bool) {
        let api = api
        Task { [weak self] in
            try? await WatchedService.setWatched(watched, ratingKey: item.id, api: api)
            self?.changed()
        }
    }

    private func activate(_ id: String) {
        if shown != .duplicates, selection.activate(id) { return }
        if let group = groupsById[id] {
            rootView?.push(CleanupGroupScreen(api: api, group: group, kind: kind) { [weak self] change in self?.changed(change) })
            return
        }
        guard let item = itemsById[id] else { return }
        rootView?.push(DetailScreen.make(api: api, item: item))
    }

    private func presentMenu(for id: String, at point: Point?) {
        guard let group = groupsById[id] else {
            if let item = itemsById[id] { actions.presentMenu(for: item, isRecent: false, at: point) }
            return
        }
        guard let window else { return }
        let frame = window.focusedView?.frameInWindow ?? frameInWindow
        let anchor = Rect(x: point?.x ?? frame.minX, y: point?.y ?? frame.maxY, width: 1, height: 1)
        let menu = MenuView(title: group.keeper.title, items: [
            MenuView.Item(id: "merge", title: CleanupCopy.merge, symbol: "arrow.triangle.merge"),
            MenuView.Item(id: "copies", title: CleanupCopy.showCopies, symbol: "square.on.square"),
            MenuView.Item(id: "keepBest", title: CleanupCopy.keepOnlyBest, symbol: "trash", isDestructive: true),
        ], anchor: anchor)
        menu.onSelect = { [weak self] chosen in
            guard let self else { return }
            switch chosen.id {
            case "merge": self.work([group], change: LibraryCleanup.mergeChange) { try await LibraryCleanup.merge($0, api: $1) }
            case "copies": self.activate(id)
            case "keepBest": self.confirmKeepBest(group)
            default: break
            }
        }
        menu.present(in: window)
    }

    private func confirmKeepBest(_ group: DuplicateGroup) {
        guard let window else { return }
        AlertView.confirm(title: CleanupCopy.keepOnlyBest, message: CleanupCopy.keepOnlyMessage(group.keeper, group),
                          confirm: String(localized: "Delete", comment: "Button that confirms deleting a title from the server"), in: window) { [weak self] in
            self?.work([group], change: { .gone(Set($0.spares.map(\.id))) }) { try await LibraryCleanup.keepOnly($0.keeper, of: $0, api: $1) }
        }
    }

    private func tool(_ id: String) {
        guard let report, let window else { return }
        switch id {
        case Control.sort: presentSort()
        case Control.select:
            if selection.isActive { selection.end() } else { selection.begin() }
        case Control.mergeAll:
            guard workTask == nil, !report.duplicates.isEmpty else { return }
            AlertView.confirm(title: CleanupCopy.mergeAll, message: CleanupCopy.mergeAllMessage(report.duplicates.count), confirm: CleanupCopy.mergeAll,
                              role: .normal, in: window) { [weak self] in
                self?.work(report.duplicates, change: LibraryCleanup.mergeChange) { try await LibraryCleanup.merge($0, api: $1) }
            }
        case Control.keepBestAll:
            guard workTask == nil, !report.versions.isEmpty else { return }
            AlertView.confirm(title: CleanupCopy.keepBestAll, message: CleanupCopy.keepBestAllMessage(report),
                              confirm: String(localized: "Delete", comment: "Button that confirms deleting a title from the server"), in: window) { [weak self] in
                self?.work(report.versions, change: { .oneVersion([$0.id]) }) { try await LibraryCleanup.keepBestVersion(of: $0, api: $1) }
            }
        default:
            break
        }
    }

    /// Runs `step` on each of `targets` a few at a time, the progress in the header; then what went through shows at once,
    /// an alert says what failed, and the library is read again.
    private func work<Target: Sendable>(_ targets: [Target], change: (Target) -> CleanupChange,
                                        _ step: @escaping @Sendable (Target, APIClient) async throws -> Void) {
        guard workTask == nil else { return }
        let api = api
        let total = targets.count
        let jobs = targets.map { (target: $0, change: change($0)) }
        progress = SelectionCopy.working(0, of: total)
        applyKind()
        let report: @Sendable (Int) async -> Void = { [weak self] done in await self?.showProgress(done, of: total) }
        let record: @Sendable (CleanupChange) async -> Void = { [weak self] change in await self?.wentThrough(change) }
        workTask = Task { [weak self] in
            let outcome = await LibraryBatch.each(jobs, progress: report) { job in
                try await step(job.target, api)
                await record(job.change)
            }
            await api.invalidateCache()
            guard let self else { return }
            self.workTask = nil
            self.progress = nil
            if outcome.failed > 0, let window = self.window {
                AlertView.notice(title: outcome.title, message: outcome.firstError, in: window)
            }
            let changes = self.doneChanges
            self.doneChanges = []
            for change in changes { CleanupReports.shared.changed(sectionId: self.section, api: api, by: change) }
            self.changed()
            if let kept = CleanupReports.shared.report(sectionId: self.section, api: api) { self.apply(kept) }
        }
    }

    private func wentThrough(_ change: CleanupChange) {
        doneChanges.append(change)
    }

    private func showProgress(_ done: Int, of total: Int) {
        progress = SelectionCopy.working(done, of: total)
        applyHeading()
    }

    private func applyHeading() {
        guard let report else { return }
        heading.summary = [directory.title, progress ?? CleanupCopy.summary(report)].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: State and layout

    private func showState(_ newState: StateView.State) {
        let hadFocus = containsFocus
        state.show(newState)
        state.isHidden = false
        page.isHidden = true
        if hadFocus { window?.focus.focus(state, animated: false) }
    }

    private func showContent() {
        let hadFocus = state.containsFocus
        if !state.isHidden { page.fadeIn() }
        state.isHidden = true
        page.isHidden = false
        if hadFocus, let target = preferredFocusView { window?.focus.focus(target, animated: false) }
    }

    override func layoutSubviews() {
        let metrics = Theme.current.metrics
        page.topInset = metrics.tabBarClearance
        page.frame = bounds
        state.frame = bounds
        guard selection.isActive else {
            page.bottomInset = 0
            return
        }
        let size = selection.bar.sizeThatFits(Size(width: frame.width - metrics.sideMargin * 2, height: frame.height))
        let margin = metrics.tv(28)
        selection.bar.frame = Rect(x: ((frame.width - size.width) / 2).rounded(), y: frame.height - size.height - margin, width: size.width, height: size.height)
        page.bottomInset = size.height + margin * 2
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

/// The copies of one title as a list, the best first and tagged so, each row with its format, picture and folder, its size,
/// length and whether it was watched, and its whole path. Merge folds them into one title; a copy's menu keeps only it,
/// deleting the others' files, plays it or opens it.
@MainActor
final class CleanupGroupScreen: ScreenView {
    private let api: APIClient
    private let group: DuplicateGroup
    private let kind: LibraryGridKind
    private let onChanged: (CleanupChange?) -> Void
    private let page = PageView()
    private let heading: ScreenTitleView
    private let tools = ChipRowView()
    private let list = EpisodeListView()
    private var isWorking = false

    init(api: APIClient, group: DuplicateGroup, kind: LibraryGridKind, onChanged: @escaping (CleanupChange?) -> Void) {
        self.api = api
        self.group = group
        self.kind = kind
        self.onChanged = onChanged
        heading = ScreenTitleView(title: group.keeper.title, summary: CleanupCopy.groupDetail(group), detail: CleanupCopy.copiesExplanation)
        super.init()
        addSubview(page)
        page.setSections([heading, tools, list])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        tools.setChips([ChipRowView.Chip(id: "merge", title: CleanupCopy.merge, symbol: "arrow.triangle.merge")])
        tools.onSelect = { [weak self] _ in self?.merge() }
        list.setItems(group.copies.enumerated().map { index, copy in row(for: copy, isBest: index == 0) })
        list.onActivate = { [weak self] card in self?.presentMenu(for: card.id, at: nil) }
        list.onContextMenu = { [weak self] card, point in self?.presentMenu(for: card.id, at: point) }
        list.onPlay = { [weak self] card in
            guard let self, let copy = self.group.copies.first(where: { $0.id == card.id }) else { return false }
            self.rootView?.play(item: copy, api: self.api)
            return true
        }
    }

    override var preferredFocusView: View? { list }

    private func row(for copy: PlexMetadata, isBest: Bool) -> CardItem {
        var row = LibraryCards.grid(copy, kind: kind)
        let media = copy.Media?.first
        row.eyebrow = isBest ? CleanupCopy.best : nil
        row.title = LibraryDuplicates.label(of: media) ?? copy.shownTitle
        row.subtitle = [media.map { CleanupCopy.bytesText($0.size) }, CleanupCopy.shortLength(copy),
                        (copy.viewCount ?? 0) > 0 || (copy.viewOffset ?? 0) > 0 ? CleanupCopy.watchedHere : nil].compactMap { $0 }.joined(separator: " · ")
        row.summary = media?.Part?.first?.file
        row.canToggleWatched = false
        return row
    }

    private func presentMenu(for id: String, at point: Point?) {
        guard let copy = group.copies.first(where: { $0.id == id }), let window else { return }
        let frame = window.focusedView?.frameInWindow ?? frameInWindow
        let anchor = Rect(x: point?.x ?? frame.minX, y: point?.y ?? frame.maxY, width: 1, height: 1)
        let menu = MenuView(title: LibraryDuplicates.label(of: copy), items: [
            MenuView.Item(id: "play", title: String(localized: "Play"), symbol: "play.fill"),
            MenuView.Item(id: "details", title: String(localized: "View Details"), symbol: "info.circle"),
            MenuView.Item(id: "keep", title: CleanupCopy.keepOnly, symbol: "trash", isDestructive: true),
        ], anchor: anchor)
        menu.onSelect = { [weak self] chosen in
            guard let self else { return }
            switch chosen.id {
            case "play": self.rootView?.play(item: copy, api: self.api)
            case "details": self.rootView?.push(DetailScreen.make(api: self.api, item: copy))
            case "keep": self.confirmKeep(copy)
            default: break
            }
        }
        menu.present(in: window)
    }

    private func confirmKeep(_ copy: PlexMetadata) {
        guard let window else { return }
        AlertView.confirm(title: CleanupCopy.keepOnly, message: CleanupCopy.keepOnlyMessage(copy, group),
                          confirm: String(localized: "Delete", comment: "Button that confirms deleting a title from the server"), in: window) { [weak self] in
            guard let self else { return }
            let group = self.group
            let others = Set(group.copies.map(\.id)).subtracting([copy.id])
            self.finish(.gone(others)) { try await LibraryCleanup.keepOnly(copy, of: group, api: $0) }
        }
    }

    private func merge() {
        let group = group
        finish(LibraryCleanup.mergeChange(group)) { try await LibraryCleanup.merge(group, api: $0) }
    }

    /// Does `work`, then goes back to Clean Up, which shows `change` and reads the library again; a refusal stays here with the
    /// server's reason.
    private func finish(_ change: CleanupChange, _ work: @escaping @Sendable (APIClient) async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        let api = api
        Task { [weak self] in
            do {
                try await work(api)
                guard let self else { return }
                self.isWorking = false
                _ = self.navigation?.pop()
                self.onChanged(change)
            } catch {
                guard let self else { return }
                self.isWorking = false
                if let window = self.window { AlertView.notice(title: ManageCopy.failed, message: ConnectionError.message(for: error), in: window) }
            }
        }
    }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}
