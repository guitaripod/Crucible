import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The owner's Clean Up of one library (`CleanupScreen` on Linux): every title read once, then a chip for each kind of trouble
/// `LibraryCleanup` found, with how many, above a poster grid of it: duplicates (each title once, opening its copies), titles
/// kept in several files, titles the agent could not match, files Library Research could not identify or left alone, and
/// videos under a minute. The last report read opens at once while a fresh one is read; Merge All and Keep Best of Each fix
/// a whole kind from the bar's menu, the other kinds are picked with Select, and every poster's menu has the owner's tools.
@MainActor
final class CleanupViewController: UIViewController {
    private enum Section: Hashable {
        case header, grid
    }

    private enum Item: Hashable {
        case header
        case finding(String)
    }

    private let api: APIClient
    private let sectionId: String
    private let libraryTitle: String
    private let kind: LibraryGridKind
    private let matchesTitles: Bool
    private let onChanged: () -> Void
    private let collectionView = UICollectionView(frame: .zero, collectionViewLayout: UICollectionViewFlowLayout())
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var report: LibraryCleanupReport?
    private var shown = CleanupKind.duplicates
    private var itemsById: [String: PlexMetadata] = [:]
    private var groupsById: [String: DuplicateGroup] = [:]
    private var kindIds: [String] = []
    private var progress: String?
    private var loadTask: Task<Void, Never>?
    private var workTask: Task<Void, Never>?
    private var doneChanges: [CleanupChange] = []
    private var playerCoordinator: PlayerCoordinator?
    private lazy var selection = LibrarySelection(api: api, host: self)
    private lazy var artworkShape = ArtworkShapeTracker { [weak self] limit in
        self?.artworkSamples(limit) ?? []
    } isScrolled: { [weak self] in
        self?.collectionView.isScrolledDown ?? false
    } onChange: { [weak self] in
        self?.artworkShapeDidChange()
    }
    private lazy var toolsItem: UIBarButtonItem = {
        let menu = UIMenu(children: [UIDeferredMenuElement.uncached { [weak self] completion in
            completion(self?.toolElements() ?? [])
        }])
        let item = UIBarButtonItem(image: UIImage(systemName: "ellipsis.circle"), menu: menu)
        item.accessibilityLabel = String(localized: "Actions", comment: "Button that opens what can be done to the titles picked in a grid")
        return item
    }()

    init(api: APIClient, sectionId: String, title: String, kind: LibraryGridKind, matchesTitles: Bool, onChanged: @escaping () -> Void) {
        self.api = api
        self.sectionId = sectionId
        libraryTitle = title
        self.kind = kind
        self.matchesTitles = matchesTitles
        self.onChanged = onChanged
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = CleanupCopy.title
        view.backgroundColor = Theme.Color.canvas
        navigationItem.largeTitleDisplayMode = .always
        navigationItem.rightBarButtonItems = [toolsItem, SortMenu.barButtonItem({ [weak self] in
            guard let self, let report else { return ListSortMenu(fields: [], directions: []) }
            return shown == .duplicates ? SortableList.cleanup.menu(for: report.duplicates) : SortableList.cleanup.menu(for: report.items(shown))
        }, onSelect: { [weak self] key in
            SortableList.cleanup.select(key: key)
            self?.applyKind()
        })]
        collectionView.collectionViewLayout = makeLayout()
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.alwaysBounceVertical = true
        collectionView.delegate = self
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(collectionView)
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            collectionView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
        configureDataSource()
        if let kept = CleanupReports.shared.report(sectionId: sectionId, api: api) {
            apply(kept)
            MidgarLog.notice("Clean Up section=\(sectionId) opened on the kept report titles=\(kept.total)", category: .ui)
        } else {
            contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
        }
        load()
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        selection.end()
    }

    // MARK: Loading

    private func load() {
        loadTask?.cancel()
        let api = api
        let section = sectionId
        let matchesTitles = matchesTitles
        let research = ServerOwnership.allows(.crucibleServer, on: sectionId) ? CompanionClient.paired() : nil
        loadTask = Task { [weak self] in
            do {
                let clock = ContinuousClock()
                let start = clock.now
                let report = try await CleanupReports.shared.read(sectionId: section, matchesTitles: matchesTitles, api: api, research: research)
                guard !Task.isCancelled, let self else { return }
                apply(report)
                MidgarLog.notice("Clean Up section=\(section) titles=\(report.total) duplicates=\(report.duplicates.count) needsLook=\(report.needsLook.count) refused=\(report.refused.count) short=\(report.short.count) load=\((clock.now - start).milliseconds)ms", category: .ui)
            } catch {
                guard !Task.isCancelled, let self else { return }
                MidgarLog.error("Clean Up section=\(section) could not be read: \(error)", category: .networking)
                guard report == nil else { return }
                showError(error)
            }
        }
    }

    private func showError(_ error: Error) {
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "exclamationmark.triangle")
        config.text = ManageCopy.failed
        config.secondaryText = ConnectionError.message(for: error)
        config.button = ThemeButton.primaryConfiguration(title: String(localized: "Retry"))
        config.buttonProperties.primaryAction = UIAction { [weak self] _ in
            self?.contentUnavailableConfiguration = UIContentUnavailableConfiguration.loading()
            self?.load()
        }
        contentUnavailableConfiguration = config
    }

    /// Something changed on the server: `change`, when known, shows at once, the library behind updates, and the report
    /// is read again without a loading state.
    private func changed(_ change: CleanupChange? = nil) {
        let kept = CleanupReports.shared.changed(sectionId: sectionId, api: api, by: change)
        if change != nil, let kept { apply(kept) }
        onChanged()
        load()
    }

    private func apply(_ report: LibraryCleanupReport) {
        self.report = report
        guard !report.isClean else {
            var config = UIContentUnavailableConfiguration.empty()
            config.image = UIImage(systemName: "sparkles")
            config.text = CleanupCopy.nothing
            config.secondaryText = CleanupCopy.nothingMessage
            contentUnavailableConfiguration = config
            applySnapshot(ids: [])
            return
        }
        contentUnavailableConfiguration = nil
        if !report.kinds.contains(shown) { shown = report.kinds[0] }
        applyKind()
    }

    private func show(_ kind: CleanupKind) {
        guard kind != shown else { return }
        selection.end()
        shown = kind
        collectionView.setContentOffset(CGPoint(x: 0, y: -collectionView.adjustedContentInset.top), animated: false)
        applyKind()
    }

    private func applyKind() {
        guard let report else { return }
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
        if artworkShape.update() { collectionView.collectionViewLayout.invalidateLayout() }
        applySnapshot(ids: kindIds)
    }

    private func applySnapshot(ids: [String]) {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.header, .grid])
        snapshot.appendItems([.header], toSection: .header)
        snapshot.appendItems(ids.map(Item.finding), toSection: .grid)
        snapshot.reconfigureItems([.header] + ids.map(Item.finding).filter { dataSource.indexPath(for: $0) != nil })
        dataSource.apply(snapshot, animatingDifferences: view.window != nil && !UIAccessibility.isReduceMotionEnabled)
    }

    // MARK: Layout and cells

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self else { return nil }
            if index == 0 {
                let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(140))
                let section = NSCollectionLayoutSection(group: .vertical(layoutSize: size, subitems: [NSCollectionLayoutItem(layoutSize: size)]))
                let gutter = Theme.Room(environment).gutter
                section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: gutter, bottom: Theme.Space.s, trailing: gutter)
                return section
            }
            return Theme.gridLayout(environment: environment, aspect: aspect)
        }
    }

    /// The shape of the cards: the shape most of the shown artwork really has, as in the library grid.
    private var aspect: CGFloat { CGFloat(artworkShape.aspect) }

    private func artworkSamples(_ limit: Int) -> [ArtworkAspect.Sample] {
        let kind = kind
        return kindIds.prefix(limit).compactMap { itemsById[$0] }.map { item in
            let poster = LibraryPoster(grid: item, kind: kind)
            return ArtworkAspect.Sample(path: poster.posterPath, guess: poster.aspect)
        }
    }

    private func artworkShapeDidChange() {
        guard isViewLoaded else { return }
        collectionView.collectionViewLayout.invalidateLayout()
        var snapshot = dataSource.snapshot()
        snapshot.reconfigureItems(snapshot.itemIdentifiers(inSection: .grid))
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func configureDataSource() {
        let header = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = headerConfiguration()
        }
        let poster = UICollectionView.CellRegistration<UICollectionViewCell, String> { [weak self] cell, _, id in
            guard let self else { return }
            cell.contentConfiguration = posterConfiguration(for: id)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .header: collectionView.dequeueConfiguredReusableCell(using: header, for: indexPath, item: item)
            case .finding(let id): collectionView.dequeueConfiguredReusableCell(using: poster, for: indexPath, item: id)
            }
        }
    }

    private func headerConfiguration() -> CleanupHeaderConfiguration {
        var config = CleanupHeaderConfiguration()
        guard let report else { return config }
        config.summary = [libraryTitle, progress ?? CleanupCopy.summary(report)].filter { !$0.isEmpty }.joined(separator: " · ")
        guard !report.isClean else { return config }
        config.explanation = shown.explanation
        config.chips = report.kinds.map { kind in
            FilterChipsView.Chip(id: kind.rawValue, title: "\(kind.title) \(report.count(kind).formatted())", isSelected: kind == shown)
        }
        config.onChipSelect = { [weak self] id in
            guard let kind = CleanupKind(rawValue: id) else { return }
            Haptics.selection()
            self?.show(kind)
        }
        return config
    }

    private func posterConfiguration(for id: String) -> PosterContentConfiguration {
        guard let item = itemsById[id] else { return PosterContentConfiguration() }
        var config = LibraryPoster(grid: item, kind: kind).configuration
        config.artworkAspect = aspect
        if let group = groupsById[id] {
            config.subtitle = CleanupCopy.toFree(group.spareBytes)
            config.badgeText = "×\(group.copies.count)"
            config.isUnwatched = false
            config.progress = nil
            return config
        }
        switch shown {
        case .versions:
            config.subtitle = CleanupCopy.toFree(LibraryCleanup.spareVersions(of: item).reduce(Int64(0)) { $0 + $1.size })
            config.badgeText = "×\(item.Media?.count ?? 0)"
        case .needsLook, .refused:
            config.subtitle = report?.notes[id].map(Self.reason) ?? config.subtitle
        case .short:
            config.subtitle = [CleanupCopy.shortLength(item), LibraryDuplicates.label(of: item.Media?.first)].compactMap { $0 }.joined(separator: " · ")
        case .unmatched:
            config.subtitle = LibraryDuplicates.label(of: item.Media?.first) ?? config.subtitle
        case .duplicates:
            break
        }
        return config
    }

    /// Research's note without the sentence that only repeats the state.
    private static func reason(_ note: String) -> String {
        guard let colon = note.firstIndex(of: ":") else { return note }
        let rest = note[note.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? note : rest
    }

    private func reconfigureHeader() {
        var snapshot = dataSource.snapshot()
        guard snapshot.indexOfItem(.header) != nil else { return }
        snapshot.reconfigureItems([.header])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: Acting

    /// The bar's menu: Select for the kinds picked one by one, and the fix for a whole kind.
    private func toolElements() -> [UIMenuElement] {
        guard let report, workTask == nil else { return [] }
        var elements: [UIMenuElement] = []
        if shown != .duplicates {
            elements.append(UIAction(title: SelectionCopy.select, image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in self?.selection.begin() })
        }
        switch shown {
        case .duplicates:
            elements.append(UIAction(title: CleanupCopy.mergeAll, image: UIImage(systemName: "arrow.triangle.merge")) { [weak self] _ in
                guard let self else { return }
                ManageMenus.confirm(title: CleanupCopy.mergeAll, message: CleanupCopy.mergeAllMessage(report.duplicates.count), action: CleanupCopy.mergeAll,
                                    destructive: false, host: self) { [weak self] in
                    self?.work(report.duplicates, change: LibraryCleanup.mergeChange) { try await LibraryCleanup.merge($0, api: $1) }
                }
            })
        case .versions:
            elements.append(UIAction(title: CleanupCopy.keepBestAll, image: UIImage(systemName: "square.stack.3d.down.right"), attributes: .destructive) { [weak self] _ in
                guard let self else { return }
                ManageMenus.confirm(title: CleanupCopy.keepBestAll, message: CleanupCopy.keepBestAllMessage(report),
                                    action: String(localized: "Delete", comment: "Button that confirms deleting a title from the server"), host: self) { [weak self] in
                    self?.work(report.versions, change: { .oneVersion([$0.id]) }) { try await LibraryCleanup.keepBestVersion(of: $0, api: $1) }
                }
            })
        default:
            break
        }
        return elements
    }

    private func groupMenu(_ group: DuplicateGroup) -> UIMenu {
        UIMenu(title: group.keeper.shownTitle, children: [
            UIAction(title: CleanupCopy.merge, image: UIImage(systemName: "arrow.triangle.merge")) { [weak self] _ in
                self?.work([group], change: LibraryCleanup.mergeChange) { try await LibraryCleanup.merge($0, api: $1) }
            },
            UIAction(title: CleanupCopy.showCopies, image: UIImage(systemName: "square.on.square")) { [weak self] _ in self?.openCopies(group) },
            UIMenu(options: .displayInline, children: [
                UIAction(title: CleanupCopy.keepOnlyBest, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in
                    guard let self else { return }
                    ManageMenus.confirm(title: CleanupCopy.keepOnlyBest, message: CleanupCopy.keepOnlyMessage(group.keeper, group),
                                        action: String(localized: "Delete", comment: "Button that confirms deleting a title from the server"), host: self) { [weak self] in
                        self?.work([group], change: { .gone(Set($0.spares.map(\.id))) }) { try await LibraryCleanup.keepOnly($0.keeper, of: $0, api: $1) }
                    }
                },
            ]),
        ])
    }

    private func itemMenu(_ item: PlexMetadata, at indexPath: IndexPath) -> UIMenu {
        var elements: [UIMenuElement] = [
            UIAction(title: String(localized: "Play", comment: "Button or menu label that starts playback"), image: UIImage(systemName: "play.fill")) { [weak self] _ in
                self?.play(item)
            },
            UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in self?.openDetail(item) },
            UIAction(title: SelectionCopy.select, image: UIImage(systemName: "checkmark.circle")) { [weak self] _ in self?.selection.begin(with: indexPath) },
        ]
        elements += ArtworkMenu.elements(for: item, api: api, host: self) { [weak self] in self?.changed() }
        let researched = report?.hasResearch == true && (report?.notes[item.id] != nil || [.needsLook, .refused].contains(shown))
        if let manage = ManageMenus.itemMenu(for: item, api: api, host: self, researched: researched, leavesScreenWhenDeleted: false,
                                             reload: { [weak self] in self?.changed() }) {
            elements.append(manage)
        }
        return UIMenu(title: item.shownTitle, children: elements)
    }

    private func play(_ item: PlexMetadata) {
        playerCoordinator = Theme.quickPlay(api: api, item: item, from: self)
    }

    private func openDetail(_ item: PlexMetadata) {
        guard let destination = LibraryDestination(browsing: item) else { return }
        navigationController?.pushViewController(destination.viewController(api: api), animated: true)
    }

    private func openCopies(_ group: DuplicateGroup) {
        navigationController?.pushViewController(CleanupCopiesViewController(api: api, group: group) { [weak self] change in
            self?.changed(change)
        }, animated: true)
    }

    /// Runs `step` on each of `targets` a few at a time, the progress in the header; then what went through shows at once,
    /// an alert says what failed, and the library is read again.
    private func work<Target: Sendable>(_ targets: [Target], change: (Target) -> CleanupChange,
                                        _ step: @escaping @Sendable (Target, APIClient) async throws -> Void) {
        guard workTask == nil else { return }
        let api = api
        let total = targets.count
        let jobs = targets.map { (target: $0, change: change($0)) }
        showProgress(0, of: total)
        let report: @Sendable (Int) async -> Void = { [weak self] done in await self?.showProgress(done, of: total) }
        let record: @Sendable (CleanupChange) async -> Void = { [weak self] change in await self?.wentThrough(change) }
        MidgarLog.notice("Clean Up section=\(sectionId) runs on \(total)", category: .ui)
        workTask = Task { [weak self] in
            let outcome = await LibraryBatch.each(jobs, progress: report) { job in
                try await step(job.target, api)
                await record(job.change)
            }
            await api.invalidateCache()
            guard let self else { return }
            workTask = nil
            progress = nil
            let changes = doneChanges
            doneChanges = []
            for change in changes { CleanupReports.shared.changed(sectionId: sectionId, api: api, by: change) }
            if let kept = CleanupReports.shared.report(sectionId: sectionId, api: api) { apply(kept) }
            changed()
            if outcome.failed > 0 {
                Haptics.error()
                presentSimpleAlert(title: outcome.title, message: outcome.firstError ?? "")
            } else {
                Haptics.success()
            }
        }
    }

    private func wentThrough(_ change: CleanupChange) {
        doneChanges.append(change)
    }

    private func showProgress(_ done: Int, of total: Int) {
        progress = SelectionCopy.working(done, of: total)
        reconfigureHeader()
    }
}

extension CleanupViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, willDisplayContextMenu configuration: UIContextMenuConfiguration,
                        animator: (any UIContextMenuInteractionAnimating)?) {
        MontageHold.began(in: collectionView)
    }

    func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
                        animator: (any UIContextMenuInteractionAnimating)?) {
        MontageHold.ended()
    }

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        guard case .finding = dataSource.itemIdentifier(for: indexPath) else { return false }
        return !collectionView.isEditing || selectableItem(at: indexPath) != nil
    }

    func collectionView(_ collectionView: UICollectionView, shouldBeginMultipleSelectionInteractionAt indexPath: IndexPath) -> Bool {
        selectableItem(at: indexPath) != nil
    }

    func collectionView(_ collectionView: UICollectionView, didBeginMultipleSelectionInteractionAt indexPath: IndexPath) {
        selection.begin()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        if selection.isActive {
            Haptics.selection()
            selection.update()
            return
        }
        collectionView.deselectItem(at: indexPath, animated: true)
        guard case .finding(let id) = dataSource.itemIdentifier(for: indexPath) else { return }
        if let group = groupsById[id] {
            openCopies(group)
        } else if let item = itemsById[id] {
            openDetail(item)
        }
    }

    func collectionView(_ collectionView: UICollectionView, didDeselectItemAt indexPath: IndexPath) {
        if selection.isActive { selection.update() }
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard !selection.isActive, let indexPath = indexPaths.first, case .finding(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        if let group = groupsById[id] {
            return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.groupMenu(group) })
        }
        guard let item = itemsById[id] else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.itemMenu(item, at: indexPath) })
    }
}

extension CleanupViewController: LibrarySelectionHosting {
    var selectionCollectionView: UICollectionView { collectionView }

    func selectableItem(at indexPath: IndexPath) -> PlexMetadata? {
        guard shown != .duplicates, case .finding(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return itemsById[id]
    }

    var selectableTotal: Int { shown == .duplicates ? 0 : kindIds.count }

    func loadAllSelectable(_ done: @escaping @MainActor ([IndexPath]) -> Void) {
        done(kindIds.compactMap { dataSource.indexPath(for: .finding($0)) })
    }

    var selectionHasResearch: Bool { report?.hasResearch ?? false }

    var selectionBarHost: UIViewController { self }

    func selectionDidFinish(_ action: LibraryBatchAction, items: [PlexMetadata]) {
        changed(action.cleanupChange(for: items))
    }
}

/// The block above Clean Up's grid: what was read, a chip for each kind of trouble and what the kind shown is.
struct CleanupHeaderConfiguration: UIContentConfiguration {
    var summary = ""
    var explanation = ""
    var chips: [FilterChipsView.Chip] = []
    var onChipSelect: ((String) -> Void)?

    func makeContentView() -> UIView & UIContentView {
        CleanupHeaderContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> CleanupHeaderConfiguration {
        self
    }
}

final class CleanupHeaderContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let summaryLabel = UILabel()
    private let chipsView = FilterChipsView()
    private let explanationLabel = UILabel()

    init(configuration: CleanupHeaderConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        summaryLabel.font = .preferredFont(forTextStyle: .subheadline)
        summaryLabel.textColor = .secondaryLabel
        summaryLabel.adjustsFontForContentSizeCategory = true
        summaryLabel.numberOfLines = 0
        explanationLabel.font = .preferredFont(forTextStyle: .footnote)
        explanationLabel.textColor = .secondaryLabel
        explanationLabel.adjustsFontForContentSizeCategory = true
        explanationLabel.numberOfLines = 0
        let stack = UIStackView(arrangedSubviews: [summaryLabel, chipsView, explanationLabel])
        stack.axis = .vertical
        stack.spacing = Theme.Space.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        let bottom = stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.xxs)
        bottom.priority = UILayoutPriority(999)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.xxs),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            bottom,
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let config = configuration as? CleanupHeaderConfiguration else { return }
        summaryLabel.text = config.summary
        explanationLabel.text = config.explanation
        explanationLabel.isHidden = config.explanation.isEmpty
        chipsView.isHidden = config.chips.isEmpty
        chipsView.setChips(config.chips)
        chipsView.onSelect = config.onChipSelect
    }
}

/// The copies of one title as a list, the best first and marked so, each with its format, picture and folder, its size,
/// length and whether it was watched, and its whole path. Merge folds them into one title; a copy's menu keeps only it,
/// deleting the others' files, plays it or opens it.
@MainActor
final class CleanupCopiesViewController: UIViewController {
    private let api: APIClient
    private let group: DuplicateGroup
    private let onChanged: (CleanupChange) -> Void
    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var playerCoordinator: PlayerCoordinator?
    private var isWorking = false

    init(api: APIClient, group: DuplicateGroup, onChanged: @escaping (CleanupChange) -> Void) {
        self.api = api
        self.group = group
        self.onChanged = onChanged
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = group.keeper.shownTitle
        navigationItem.largeTitleDisplayMode = .never
        navigationItem.rightBarButtonItem = UIBarButtonItem(title: CleanupCopy.merge, image: UIImage(systemName: "arrow.triangle.merge"),
                                                            primaryAction: UIAction { [weak self] _ in self?.merge() })
        var list = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
        list.headerMode = .supplementary
        list.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
            guard let self, let copy = copy(at: indexPath) else { return nil }
            let keep = UIContextualAction(style: .destructive, title: CleanupCopy.keepOnly) { [weak self] _, _, done in
                self?.confirmKeep(copy)
                done(true)
            }
            return UISwipeActionsConfiguration(actions: [keep])
        }
        collectionView = UICollectionView(frame: view.bounds, collectionViewLayout: UICollectionViewCompositionalLayout.list(using: list))
        collectionView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        collectionView.delegate = self
        view.addSubview(collectionView)
        let cell = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, id in
            guard let self, let copy = group.copies.first(where: { $0.id == id }) else { return }
            cell.contentConfiguration = rowConfiguration(for: copy)
            cell.accessories = copy.id == group.keeper.id ? [.label(text: CleanupCopy.best), .disclosureIndicator()] : [.disclosureIndicator()]
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] view, _, _ in
            guard let self else { return }
            var config = UIListContentConfiguration.groupedHeader()
            config.text = CleanupCopy.groupDetail(group)
            config.secondaryText = CleanupCopy.copiesExplanation
            view.contentConfiguration = config
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, id in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: id)
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        snapshot.appendSections([0])
        snapshot.appendItems(group.copies.map(\.id))
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func copy(at indexPath: IndexPath) -> PlexMetadata? {
        dataSource.itemIdentifier(for: indexPath).flatMap { id in group.copies.first { $0.id == id } }
    }

    private func rowConfiguration(for copy: PlexMetadata) -> UIListContentConfiguration {
        var config = UIListContentConfiguration.subtitleCell()
        let media = copy.Media?.first
        config.text = LibraryDuplicates.label(of: media) ?? copy.shownTitle
        let watched = (copy.viewCount ?? 0) > 0 || (copy.viewOffset ?? 0) > 0
        let facts = [media.map { CleanupCopy.bytesText($0.size) }, CleanupCopy.shortLength(copy), watched ? CleanupCopy.watchedHere : nil]
        config.secondaryText = [facts.compactMap { $0 }.joined(separator: " · "), media?.Part?.first?.file].compactMap { $0 }.joined(separator: "\n")
        config.secondaryTextProperties.color = .secondaryLabel
        config.secondaryTextProperties.lineBreakMode = .byTruncatingMiddle
        config.secondaryTextProperties.numberOfLines = 3
        return config
    }

    private func copyMenu(_ copy: PlexMetadata) -> UIMenu {
        UIMenu(title: LibraryDuplicates.label(of: copy.Media?.first) ?? copy.shownTitle, children: [
            UIAction(title: String(localized: "Play", comment: "Button or menu label that starts playback"), image: UIImage(systemName: "play.fill")) { [weak self] _ in
                guard let self else { return }
                playerCoordinator = Theme.quickPlay(api: api, item: copy, from: self)
            },
            UIAction(title: String(localized: "View Details"), image: UIImage(systemName: "info.circle")) { [weak self] _ in
                guard let self, let destination = LibraryDestination(browsing: copy) else { return }
                navigationController?.pushViewController(destination.viewController(api: api), animated: true)
            },
            UIMenu(options: .displayInline, children: [
                UIAction(title: CleanupCopy.keepOnly, image: UIImage(systemName: "trash"), attributes: .destructive) { [weak self] _ in self?.confirmKeep(copy) },
            ]),
        ])
    }

    private func confirmKeep(_ copy: PlexMetadata) {
        ManageMenus.confirm(title: CleanupCopy.keepOnly, message: CleanupCopy.keepOnlyMessage(copy, group),
                            action: String(localized: "Delete", comment: "Button that confirms deleting a title from the server"), host: self) { [weak self] in
            guard let self else { return }
            let group = group
            let others = Set(group.copies.map(\.id)).subtracting([copy.id])
            finish(.gone(others)) { try await LibraryCleanup.keepOnly(copy, of: group, api: $0) }
        }
    }

    private func merge() {
        let group = group
        finish(LibraryCleanup.mergeChange(group)) { try await LibraryCleanup.merge(group, api: $0) }
    }

    /// Does `work`, then goes back to Clean Up, which shows `change` and reads the library again; a refusal stays here with
    /// the server's reason.
    private func finish(_ change: CleanupChange, _ work: @escaping @Sendable (APIClient) async throws -> Void) {
        guard !isWorking else { return }
        isWorking = true
        let api = api
        Task { [weak self] in
            do {
                try await work(api)
                guard let self else { return }
                isWorking = false
                Haptics.success()
                navigationController?.popViewController(animated: true)
                onChanged(change)
            } catch {
                guard let self else { return }
                isWorking = false
                Haptics.error()
                presentSimpleAlert(title: ManageCopy.failed, message: ConnectionError.message(for: error))
            }
        }
    }
}

extension CleanupCopiesViewController: UICollectionViewDelegate {
    func collectionView(_ collectionView: UICollectionView, willDisplayContextMenu configuration: UIContextMenuConfiguration,
                        animator: (any UIContextMenuInteractionAnimating)?) {
        MontageHold.began(in: collectionView)
    }

    func collectionView(_ collectionView: UICollectionView, willEndContextMenuInteraction configuration: UIContextMenuConfiguration,
                        animator: (any UIContextMenuInteractionAnimating)?) {
        MontageHold.ended()
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let copy = copy(at: indexPath), let destination = LibraryDestination(browsing: copy) else { return }
        navigationController?.pushViewController(destination.viewController(api: api), animated: true)
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let copy = copy(at: indexPath) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { [weak self] _ in self?.copyMenu(copy) })
    }
}
