import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Settings › Playback › Shows & Movies: every show and movie that skips or plays on its own way, the last changed first,
/// each summing up what it does. A row opens the title's Playback Settings; a swipe or a long press lets it follow Settings
/// again. Titles kept without a name (a show's Up Next countdown from before) get theirs from the server.
final class TitleRulesListViewController: UICollectionViewController {
    private let api: APIClient
    private var dataSource: UICollectionViewDiffableDataSource<Int, String>!
    private var entries: [TitleRulesStore.Entry] = []
    private var namingTask: Task<Void, Never>?
    /// Set once on the main actor and removed in deinit, which runs off it; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    init(api: APIClient) {
        self.api = api
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = TitleRulesCopy.listTitle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        namingTask?.cancel()
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.showsVerticalScrollIndicator = false
        collectionView.accessibilityIdentifier = "titleRules.list"
        collectionView.collectionViewLayout = makeLayout()
        navigationItem.rightBarButtonItem = SortMenu.barButtonItem(.titleRules, items: { TitleRulesStore.all() }, onChange: { [weak self] in
            self?.render()
        })
        configureDataSource()
        observer = NotificationCenter.default.addObserver(forName: TitleRulesStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
        render()
    }

    override func viewIsAppearing(_ animated: Bool) {
        super.viewIsAppearing(animated)
        render()
        nameUnnamed()
    }

    private func nameUnnamed() {
        guard entries.contains(where: { $0.rules.name == nil }) else { return }
        namingTask?.cancel()
        namingTask = Task { [weak self, api] in
            await TitleRulesStore.nameUnnamed(api: api)
            guard !Task.isCancelled else { return }
            self?.render()
        }
    }

    private func render() {
        entries = SortableList.titleRules.sorted(TitleRulesStore.all())
        var snapshot = NSDiffableDataSourceSnapshot<Int, String>()
        if !entries.isEmpty {
            snapshot.appendSections([0])
            snapshot.appendItems(entries.map(\.key), toSection: 0)
        }
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: view.window != nil && !UIAccessibility.isReduceMotionEnabled)
        updateEmptyState()
    }

    private func updateEmptyState() {
        guard entries.isEmpty else {
            contentUnavailableConfiguration = nil
            return
        }
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "slider.horizontal.3")
        config.text = TitleRulesCopy.noneYet
        config.secondaryText = TitleRulesCopy.listExplanation
        contentUnavailableConfiguration = config
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] _, environment in
            var config = UICollectionLayoutListConfiguration.wellRows()
            config.footerMode = .supplementary
            config.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in
                self?.swipeActions(at: indexPath)
            }
            let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            Theme.centerReadable(section, environment)
            return section
        }
    }

    private func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard let key = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let action = UIContextualAction(style: .destructive, title: TitleRulesCopy.useSettingsForAll) { _, _, done in
            Haptics.light()
            TitleRulesStore.forget(key)
            done(true)
        }
        action.image = UIImage(systemName: "arrow.counterclockwise")
        return UISwipeActionsConfiguration(actions: [action])
    }

    private func configureDataSource() {
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, String> { [weak self] cell, _, key in
            guard let entry = self?.entries.first(where: { $0.key == key }) else { return }
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
            cell.accessibilityIdentifier = "titleRules.entry.\(entry.ratingKey ?? key)"
            var content = IconRowContentConfiguration(
                symbol: entry.rules.isShow == false ? "film" : "tv",
                title: entry.rules.name ?? "…",
                subtitle: TitleRulesCopy.summaryParts(of: entry.rules).joined(separator: " · ")
            )
            content.isActionable = true
            cell.contentConfiguration = content
            cell.accessories = [.disclosureIndicator()]
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, key in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: key)
        }
        let footer = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { cell, _, _ in
            var content = UIListContentConfiguration.groupedFooter().textSized()
            content.text = TitleRulesCopy.listExplanation
            content.textProperties.font = Theme.Font.caption1Regular
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: footer, for: indexPath)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let key = dataSource.itemIdentifier(for: indexPath), let entry = entries.first(where: { $0.key == key }),
              let ratingKey = entry.ratingKey else { return }
        let page = TitleRulesViewController(ratingKey: ratingKey, name: entry.rules.name ?? "…", isShow: entry.rules.isShow ?? true)
        navigationController?.pushViewController(page, animated: true)
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let key = dataSource.itemIdentifier(for: indexPath) else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in
            let forget = UIAction(title: TitleRulesCopy.useSettingsForAll, image: UIImage(systemName: "arrow.counterclockwise"), attributes: .destructive) { _ in
                TitleRulesStore.forget(key)
            }
            return UIMenu(children: [forget])
        })
    }
}
