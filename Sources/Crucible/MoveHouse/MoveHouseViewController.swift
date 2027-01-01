import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// Move House: the two servers and how far the move between them is, what comes along, what does not, and the one thing to do next.
final class MoveHouseViewController: UICollectionViewController {
    private enum Section: Hashable {
        case hero, actions, inStep, ends, belongings, notes
    }

    private enum Item: Hashable {
        case hero
        case action(MoveHouseModel.Action)
        case from, to, turnAround
        case belonging(Belonging)
        case behind, guesses
        case inStep
    }

    private let model: MoveHouseModel
    private weak var scene: SceneDelegate?
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!

    init(api: APIClient) {
        model = MoveHouseModel.underWay ?? MoveHouseModel(api: api)
        super.init(collectionViewLayout: UICollectionViewLayout())
        title = MoveHouseCopy.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsKeyboardFocus()
        collectionView.showsVerticalScrollIndicator = false
        collectionView.accessibilityIdentifier = "moveHouse.list"
        collectionView.collectionViewLayout = makeLayout()
        configureDataSource()
        model.onChange = { [weak self] in self?.render() }
        model.onStep = { [weak self, weak model] in
            model?.step.map(MoveHouseKeeper.shared.reached)
            self?.showStep()
        }
        model.onMoving = { [weak model] in Self.moving($0, model) }
        if !model.isMoving { model.start() }
        render()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        scene = view.window?.windowScene?.delegate as? SceneDelegate
    }

    override func viewDidDisappear(_ animated: Bool) {
        super.viewDidDisappear(animated)
        guard isMovingFromParent else { return }
        if !model.isMoving { model.stop() }
        if model.isHomeNew { reconnect() }
    }

    /// The move goes on after the viewer left this screen, so nothing here may need it.
    private static func moving(_ isMoving: Bool, _ model: MoveHouseModel?) {
        guard let model, isMoving else {
            if case .done = model?.stage { Haptics.success() }
            return MoveHouseKeeper.shared.end(isDone: model?.stage == .done(refused: 0))
        }
        MoveHouseKeeper.shared.begin(title: MoveHouseCopy.status(of: model).title) { [weak model] in model?.stop() }
    }

    // MARK: - List

    private var content: [(section: Section, items: [Item])] {
        let isIdle = !model.isMoving
        var content: [(Section, [Item])] = [(.hero, [.hero]), (.actions, model.actions.map(Item.action))]
        if model.isInStep != nil { content.append((.inStep, [.inStep])) }
        if model.new != nil { content.append((.ends, [.from, .to] + (isIdle ? [.turnAround] : []))) }
        content.append((.belongings, model.belongings.map { .belonging($0.what) }))
        if let plan = model.plan { content.append((.notes, (model.behind.isEmpty ? [] : [.behind]) + (plan.guesses.isEmpty ? [] : [.guesses]))) }
        return content.filter { !$0.1.isEmpty }
    }

    private func render() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        for (section, items) in content {
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
        }
        let known = Set(dataSource.snapshot().itemIdentifiers)
        let isSame = dataSource.snapshot().itemIdentifiers == snapshot.itemIdentifiers
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(known.contains))
        dataSource.apply(snapshot, animatingDifferences: !isSame && view.window != nil)
    }

    private func showStep() {
        var snapshot = dataSource.snapshot()
        guard snapshot.itemIdentifiers.contains(.hero) else { return }
        snapshot.reconfigureItems([.hero])
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func makeLayout() -> UICollectionViewLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            let section = self?.dataSource?.sectionIdentifier(for: index)
            var config = UICollectionLayoutListConfiguration.wellRows()
            config.headerMode = section == .belongings ? .supplementary : .none
            config.showsSeparators = section != .hero && section != .actions
            let layout = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            if section == .actions { layout.interGroupSpacing = Theme.Space.s }
            Theme.centerReadable(layout, environment)
            return layout
        }
    }

    private func configureDataSource() {
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, Item> { [weak self] cell, _, item in
            self?.configure(cell, for: item)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: row, for: indexPath, item: item)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { cell, _, _ in
            var content = UIListContentConfiguration.groupedHeader().textSized()
            content.text = MoveHouseCopy.comingAlong
            content.textProperties.transform = .uppercase
            content.textProperties.font = Theme.Font.footnoteSemibold
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
            cell.accessibilityTraits = .header
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath) }
    }

    private func configure(_ cell: UICollectionViewListCell, for item: Item) {
        cell.accessories = []
        cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
        switch item {
        case .hero:
            cell.contentConfiguration = MoveHouseHeroConfiguration(old: model.old, new: model.new, status: MoveHouseCopy.status(of: model))
        case .action(let action):
            cell.backgroundConfiguration = .clear()
            cell.contentConfiguration = MoveHouseActionConfiguration(
                title: MoveHouseCopy.title(of: action, in: model), isFirst: action == model.actions.first && action != .stop, isEnabled: action != .move || model.isReady
            ) { [weak self] in self?.perform(action) }
            cell.accessibilityIdentifier = "moveHouse.action.\(action.rawValue)"
        case .inStep:
            var content = IconRowContentConfiguration(symbol: InStepCopy.symbol, iconTint: .systemTeal, title: InStepCopy.afterMove, subtitle: InStepCopy.afterMoveDetail)
            content.toggle = .init(isOn: model.isInStep == true) { [weak self] in self?.setInStep($0) }
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "moveHouse.inStep"
        case .from: configure(cell, title: MoveHouseCopy.from, home: model.old, symbol: "house") { [weak self] in self?.model.choose(old: $0) }
        case .to: configure(cell, title: MoveHouseCopy.to, home: model.new, symbol: "house.fill") { [weak self] in self?.model.choose(new: $0) }
        case .turnAround:
            var content = IconRowContentConfiguration(symbol: "arrow.up.arrow.down", iconTint: .systemGray, title: MoveHouseCopy.turnAround)
            content.isActionable = true
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "moveHouse.turnAround"
        case .belonging(let what):
            guard let belonging = model.belongings.first(where: { $0.what == what }) else { return }
            var content = IconRowContentConfiguration(symbol: MoveHouseCopy.symbol(of: what), iconTint: Self.tint(of: what), title: MoveHouseCopy.name(of: what), value: belonging.count.formatted())
            content.toggle = .init(isOn: belonging.isTaken, isEnabled: model.stage == .ready) { [weak self] in self?.model.setTaken($0, what) }
            cell.contentConfiguration = content
            cell.accessibilityIdentifier = "moveHouse.\(what.rawValue)"
        case .behind: configure(cell, title: MoveHouseCopy.staysBehind, count: model.behind.count, symbol: "minus.circle")
        case .guesses: configure(cell, title: MoveHouseCopy.foundByName, count: model.plan?.guesses.count ?? 0, symbol: "character.magnify")
        }
    }

    private static func tint(of belonging: Belonging) -> UIColor {
        switch belonging {
        case .watched: .systemGreen
        case .places: .systemBlue
        case .stars: .systemYellow
        case .playlists: .systemIndigo
        case .collections: .systemPurple
        }
    }

    /// One end of the move, a menu of every server while nothing is under way.
    private func configure(_ cell: UICollectionViewListCell, title: String, home: Home?, symbol: String, choose: @escaping (Home) -> Void) {
        var content = IconRowContentConfiguration(symbol: symbol, iconTint: symbol == "house" ? .systemGray : .systemOrange, title: title, value: home?.name)
        if !model.isMoving {
            let servers = UIMenu(options: [.displayInline, .singleSelection], children: model.homes.map { other in
                UIAction(title: other.name, subtitle: other.kind.name, state: other == home ? .on : .off) { _ in
                    Haptics.selection()
                    choose(other)
                }
            })
            content.menu = UIMenu(children: [servers, UIAction(title: MoveHouseCopy.anotherServer, image: UIImage(systemName: "plus")) { [weak self] _ in self?.signIn() }])
        }
        cell.contentConfiguration = content
        cell.accessibilityIdentifier = symbol == "house" ? "moveHouse.from" : "moveHouse.to"
    }

    private func configure(_ cell: UICollectionViewListCell, title: String, count: Int, symbol: String) {
        var content = IconRowContentConfiguration(symbol: symbol, iconTint: .systemGray, title: title, value: count.formatted())
        content.isActionable = true
        cell.contentConfiguration = content
        cell.accessories = [.disclosureIndicator()]
        cell.accessibilityIdentifier = symbol == "minus.circle" ? "moveHouse.behind" : "moveHouse.guesses"
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .turnAround, .behind, .guesses: true
        default: false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        switch item {
        case .turnAround:
            Haptics.selection()
            model.turnAround()
        case .behind: show(MoveHouseCopy.staysBehind, lines: model.behind)
        case .guesses:
            guard let plan = model.plan else { return }
            show(MoveHouseCopy.foundByName, lines: MoveHouseCopy.guesses(plan), footer: MoveHouseCopy.foundByNameBody)
        default: break
        }
    }

    private func show(_ title: String, lines: [MoveHouseCopy.Line], footer: String? = nil) {
        navigationController?.pushViewController(MoveHouseLinesViewController(title: title, lines: lines, footer: footer), animated: true)
    }

    // MARK: - Actions

    private func perform(_ action: MoveHouseModel.Action) {
        switch action {
        case .signIn: signIn()
        case .move: model.move()
        case .stop: model.stop()
        case .again: model.again()
        case .open: open()
        }
    }

    /// The server to move to takes part in the move and stands nowhere else, so this needs no Pro.
    private func signIn() {
        let setup = ServerSetupViewController(purpose: .moving, allowsCancel: true)
        setup.onConnected = { [weak self] _ in
            guard let self else { return }
            guard presentedViewController != nil else { return model.welcome() }
            dismiss(animated: true) { [weak self] in self?.model.welcome() }
        }
        let navigation = UINavigationController(rootViewController: setup)
        navigation.modalPresentationStyle = .fullScreen
        present(navigation, animated: true)
    }

    private func open() {
        guard let change = model.open() else { return Haptics.error() }
        DownloadManager.shared.rename(change)
        scene = nil
        (view.window?.windowScene?.delegate as? SceneDelegate)?.reconfigureRoot()
    }

    /// Both servers stand in Home from now on, which is part of Crucible Pro.
    private func setInStep(_ isOn: Bool) {
        guard isOn else { return model.setInStep(false) }
        ProAccess.shared.requestUnlock(.severalServers) { [weak self] isUnlocked in
            if isUnlocked { self?.model.setInStep(true) } else { self?.render() }
        }
    }

    /// The viewer left the screen after a server joined Home.
    private func reconnect() { scene?.reconfigureRoot() }
}

/// What stays behind, or what was recognised by its name alone: a line for each.
private final class MoveHouseLinesViewController: UICollectionViewController {
    private let lines: [MoveHouseCopy.Line]
    private let footer: String?
    private var dataSource: UICollectionViewDiffableDataSource<Int, MoveHouseCopy.Line>!

    init(title: String, lines: [MoveHouseCopy.Line], footer: String?) {
        self.lines = lines
        self.footer = footer
        super.init(collectionViewLayout: UICollectionViewCompositionalLayout { _, environment in
            var config = Theme.groupedListConfiguration()
            config.footerMode = footer == nil ? .none : .supplementary
            let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            Theme.centerReadable(section, environment)
            return section
        })
        self.title = title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.allowsSelection = false
        let row = UICollectionView.CellRegistration<UICollectionViewListCell, MoveHouseCopy.Line> { cell, _, line in
            var content = UIListContentConfiguration.subtitleCell().textSized()
            content.text = line.title
            content.secondaryText = line.detail
            content.textProperties.color = Theme.Color.label
            content.secondaryTextProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
            cell.applyThemedBackground(cornerRadius: Theme.Radius.s)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, line in
            collectionView.dequeueConfiguredReusableCell(using: row, for: indexPath, item: line)
        }
        let footerCell = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionFooter) { [footer] cell, _, _ in
            var content = UIListContentConfiguration.groupedFooter().textSized()
            content.text = footer
            content.textProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in collectionView.dequeueConfiguredReusableSupplementary(using: footerCell, for: indexPath) }
        var snapshot = NSDiffableDataSourceSnapshot<Int, MoveHouseCopy.Line>()
        snapshot.appendSections([0])
        snapshot.appendItems(lines.uniqued(by: \.id))
        dataSource.apply(snapshot, animatingDifferences: false)
    }
}
