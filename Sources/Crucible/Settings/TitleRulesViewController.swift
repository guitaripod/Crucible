import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// One show's or movie's Playback Settings: how it skips each kind of stretch and, for a show, whether the next episode
/// plays on its own and how long Up Next counts down, each a menu right on its row with Settings' choice first, then going
/// back to Settings for everything. Opened from the title's page and from Settings' Shows & Movies; a change made in the
/// player shows here at once.
final class TitleRulesViewController: UICollectionViewController {
    private enum Section: Int, Hashable {
        case skipping, upNext, reset
    }

    private enum Item: Hashable {
        case rule(TitleRule.ID)
        case reset
    }

    private let key: String
    private let name: String
    private let isShow: Bool
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var rules: [TitleRule] = []
    private var hasRules = false
    /// Set once on the main actor and removed in deinit, which runs off it; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private var observer: (any NSObjectProtocol)?

    init(ratingKey: String, name: String, isShow: Bool) {
        key = TitleRulesStore.key(ratingKey: ratingKey)
        self.name = name
        self.isShow = isShow
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = name
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.accessibilityIdentifier = "titleRules.page"
        collectionView.collectionViewLayout = makeLayout()
        configureDataSource()
        observer = NotificationCenter.default.addObserver(forName: TitleRulesStore.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.render() }
        }
        render()
    }

    private func render() {
        let kept = TitleRulesStore.rules(for: key)
        rules = TitleRule.all(for: kept, isShow: isShow)
        hasRules = kept.hasRules
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.skipping])
        snapshot.appendItems(rules.filter { Self.section(of: $0.id) == .skipping }.map { .rule($0.id) }, toSection: .skipping)
        let upNext = rules.filter { Self.section(of: $0.id) == .upNext }
        if !upNext.isEmpty {
            snapshot.appendSections([.upNext])
            snapshot.appendItems(upNext.map { .rule($0.id) }, toSection: .upNext)
        }
        snapshot.appendSections([.reset])
        snapshot.appendItems([.reset], toSection: .reset)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter { dataSource.snapshot().indexOfItem($0) != nil })
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private static func section(of id: TitleRule.ID) -> Section {
        if case .skip = id { return .skipping }
        return .upNext
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            var config = UICollectionLayoutListConfiguration.wellRows()
            let section = self?.dataSource?.sectionIdentifier(for: index)
            config.headerMode = section == .reset ? .none : .supplementary
            let layout = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            Theme.centerReadable(layout, environment)
            return layout
        }
    }

    private func configureDataSource() {
        let ruleRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, TitleRule.ID> { [weak self] cell, _, id in
            guard let self, let rule = rules.first(where: { $0.id == id }) else { return }
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
            cell.accessibilityIdentifier = "titleRules.\(id.identifier)"
            var content = IconRowContentConfiguration(
                symbol: rule.symbol,
                title: rule.title,
                subtitle: rule.explanation,
                value: rule.value,
                menu: UIMenu(title: rule.title, children: TitleRulesMenu.actions(for: rule) { [weak self] edit in self?.change(edit) })
            )
            content.iconTint = rule.isOwn ? Theme.Color.accent : nil
            cell.contentConfiguration = content
        }
        let resetRegistration = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, _ in
            let enabled = self?.hasRules == true
            var content = UIListContentConfiguration.cell().textSized()
            content.text = TitleRulesCopy.useSettingsForAll
            content.textProperties.color = enabled ? Theme.Color.accentText : Theme.Color.labelSecondary
            content.textProperties.font = Theme.Font.body
            content.textProperties.alignment = .center
            content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 16, bottom: 12, trailing: 16)
            cell.contentConfiguration = content
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
            cell.accessibilityIdentifier = "titleRules.reset"
            cell.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .rule(let id):
                return collectionView.dequeueConfiguredReusableCell(using: ruleRegistration, for: indexPath, item: id)
            case .reset:
                return collectionView.dequeueConfiguredReusableCell(using: resetRegistration, for: indexPath, item: item)
            }
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            var content = UIListContentConfiguration.groupedHeader().textSized()
            content.text = self?.dataSource.sectionIdentifier(for: indexPath.section) == .upNext ? TitleRulesCopy.upNextSection : TitleRulesCopy.skippingSection
            content.textProperties.transform = .uppercase
            content.textProperties.font = Theme.Font.footnoteSemibold
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
            cell.accessibilityTraits = .header
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool {
        dataSource.itemIdentifier(for: indexPath) == .reset && hasRules
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard dataSource.itemIdentifier(for: indexPath) == .reset, hasRules else { return }
        change { $0 = TitlePlaybackRules() }
    }

    private func change(_ edit: (inout TitlePlaybackRules) -> Void) {
        Haptics.selection()
        TitleRulesStore.update(key, name: name, isShow: isShow, edit)
    }
}

extension TitleRulesViewController {
    /// Playback Settings in a title page's menu: opens the page of the show or movie whose rules the page's title follows.
    static func action(for owner: TitleRulesStore.Owner, host: UIViewController) -> UIAction {
        UIAction(title: TitleRulesCopy.pageTitle, image: UIImage(systemName: "slider.horizontal.3")) { [weak host] _ in
            let page = TitleRulesViewController(ratingKey: owner.ratingKey, name: owner.name, isShow: owner.isShow)
            host?.navigationController?.pushViewController(page, animated: true)
        }
    }
}
