import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The viewer's Seerr requests and where each stands; whoever approves requests also sees everyone's and decides on them,
/// which is part of Crucible Pro. Each show is checked against what the server really has, and a list once loaded stays on
/// screen while it is read again or when that fails.
final class SeerrRequestsViewController: UICollectionViewController {
    private enum Filter: Int, CaseIterable {
        case mine, everyone, awaiting

        var title: String {
            switch self {
            case .mine: return SeerrCopy.myRequests
            case .everyone: return SeerrCopy.everyone
            case .awaiting: return SeerrCopy.awaitingShort
            }
        }
    }

    private enum Row: Hashable {
        case entry(Int)
        case report(String)
        case refreshFailed
    }

    private let api: APIClient
    private var dataSource: UICollectionViewDiffableDataSource<Int, Row>!
    private var filter = Filter.mine
    /// The last list read for each filter, so switching back shows it at once.
    private var boards: [Filter: SeerrRequestBoard] = [:]
    private var failure: String?
    private var loadedAt: Date?
    private var loadTask: Task<Void, Never>?
    /// Requests with a decision on its way to Seerr, which take no other until the list has been read again.
    private var working = Set<Int>()
    /// Those of `working` Seerr has taken, released once a list read afterwards is in.
    private var decided = Set<Int>()
    private var posters: [String: UIImage] = [:]
    private var askedPosters = Set<String>()
    private var arrivedPosters = Set<String>()
    private var posterFlush: Task<Void, Never>?
    private static let staleAfter: TimeInterval = 30
    nonisolated(unsafe) private var activeObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var changeObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var arrivalsObserver: (any NSObjectProtocol)?

    init(api: APIClient) {
        self.api = api
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        for observer in [changeObserver, arrivalsObserver, activeObserver].compactMap({ $0 }) { NotificationCenter.default.removeObserver(observer) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = SeerrCopy.requests
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "seerr.requests"
        if SeerrAccount.shared.managesRequests {
            let control = UISegmentedControl(items: Filter.allCases.map(\.title))
            control.selectedSegmentIndex = filter.rawValue
            control.accessibilityIdentifier = "seerr.requests.filter"
            control.addAction(UIAction { [weak self, weak control] _ in
                guard let self, let control, let chosen = Filter(rawValue: control.selectedSegmentIndex) else { return }
                Haptics.selection()
                filter = chosen
                failure = nil
                applySnapshot()
                reload()
            }, for: .valueChanged)
            navigationItem.titleView = control
        }
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { [weak self] _, environment in
            var config = UICollectionLayoutListConfiguration.wellRows()
            config.trailingSwipeActionsConfigurationProvider = { indexPath in self?.swipeActions(at: indexPath) }
            let section = NSCollectionLayoutSection.list(using: config, layoutEnvironment: environment)
            Theme.centerReadable(section, environment)
            return section
        }
        collectionView.refreshControl = UIRefreshControl(frame: .zero, primaryAction: UIAction { [weak self] _ in self?.reload() })
        navigationItem.rightBarButtonItem = SortMenu.barButtonItem(.requests, items: { [weak self] in self?.board?.entries ?? [] }, onChange: { [weak self] in
            self?.applySnapshot()
        })
        configureDataSource()
        applySnapshot()
        reload()
        changeObserver = NotificationCenter.default.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        arrivalsObserver = NotificationCenter.default.addObserver(forName: .seerrArrivalsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.downloadsMoved() }
        }
        activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.viewIfLoaded?.window != nil else { return }
                self.reloadIfStale()
            }
        }
    }

    private var board: SeerrRequestBoard? { boards[filter] }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        reloadIfStale()
    }

    /// Reads the list again when the viewer comes back to it after a while: from a show's page, or to the app.
    private func reloadIfStale() {
        guard let loadedAt, Date().timeIntervalSince(loadedAt) >= Self.staleAfter else { return }
        reload()
    }

    /// Redraws the list with each request's downloads as the torrent client says now, while the list is on screen.
    private func downloadsMoved() {
        guard viewIfLoaded?.window != nil, var board else { return }
        board.fuse()
        guard board != boards[filter] else { return }
        boards[filter] = board
        applySnapshot()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("seerr", feature: true)
    }

    /// Loads the list for the current filter; a newer load cancels an older one, so a slow answer never replaces a newer list.
    private func reload() {
        let filter = filter
        let scope: SeerrRequests.Scope = filter == .mine ? .mine : .everyone
        let settled = decided
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let api = self?.api else { return }
            do {
                try await SeerrRequests.shared.board(scope: scope, pendingOnly: filter == .awaiting, api: api) { board in
                    self?.release(settled)
                    self?.show(board, for: filter)
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                failure = error.localizedDescription
                release(settled)
                applySnapshot()
            }
            guard !Task.isCancelled, let self else { return }
            collectionView.refreshControl?.endRefreshing()
        }
    }

    private func release(_ settled: Set<Int>) {
        working.subtract(settled)
        decided.subtract(settled)
    }

    private func show(_ board: SeerrRequestBoard, for filter: Filter) {
        boards[filter] = board
        failure = nil
        loadedAt = Date()
        applySnapshot()
        loadPosters()
    }

    private func loadPosters() {
        guard let base = SeerrAccount.shared.connection?.address, let board else { return }
        for path in Set((board.entries.map(\.posterPath) + board.reports.map(\.posterPath)).compactMap { $0 }) where !askedPosters.contains(path) {
            guard let url = SeerrImage.poster(path, base: base) else { continue }
            askedPosters.insert(path)
            Task { [weak self] in
                let image = await RemoteImageLoader.shared.image(at: url)
                guard let self else { return }
                guard let image else {
                    askedPosters.remove(path)
                    return
                }
                posters[path] = image
                arrivedPosters.insert(path)
                schedulePosterFlush()
            }
        }
    }

    /// Posters that arrive together are shown in one pass instead of one list update each.
    private func schedulePosterFlush() {
        guard posterFlush == nil else { return }
        posterFlush = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard let self else { return }
            posterFlush = nil
            var snapshot = dataSource.snapshot()
            let rows = snapshot.itemIdentifiers.filter { self.posterPath(of: $0).map(self.arrivedPosters.contains) ?? false }
            arrivedPosters = []
            guard !rows.isEmpty else { return }
            snapshot.reconfigureItems(rows)
            await dataSource.apply(snapshot, animatingDifferences: false)
        }
    }

    private func posterPath(of row: Row) -> String? {
        switch row {
        case .entry(let id): return entry(id)?.posterPath
        case .report(let id): return report(id)?.posterPath
        case .refreshFailed: return nil
        }
    }

    /// Lists what is known for the filter. With nothing to list, the whole screen says why: still loading, failed with a way
    /// to try again, or no requests.
    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Int, Row>()
        snapshot.appendSections([0])
        if let board, !board.isEmpty {
            if failure != nil { snapshot.appendItems([.refreshFailed]) }
            snapshot.appendItems(SortableList.requests.sorted(board.entries).map { .entry($0.id) } + board.reports.map { .report($0.id) })
        }
        let shown = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(shown.contains))
        dataSource.apply(snapshot, animatingDifferences: !shown.isEmpty && viewIfLoaded?.window != nil)
        contentUnavailableConfiguration = unavailableConfiguration()
    }

    private func unavailableConfiguration() -> UIContentUnavailableConfiguration? {
        if let board, !board.isEmpty { return nil }
        if let failure {
            var config = UIContentUnavailableConfiguration.empty()
            config.image = UIImage(systemName: "exclamationmark.triangle")
            config.text = String(localized: "Couldn\u{2019}t Load")
            config.secondaryText = failure
            var button = UIButton.Configuration.filled()
            button.title = String(localized: "Try Again")
            button.baseBackgroundColor = Theme.Color.accent
            button.baseForegroundColor = Theme.Color.onAccent
            button.cornerStyle = .capsule
            config.button = button
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.retryLoading() }
            return config
        }
        guard let board, !board.isChecking else { return .loading() }
        var config = UIContentUnavailableConfiguration.empty()
        config.image = UIImage(systemName: "tray")
        config.text = SeerrCopy.noRequestsTitle
        config.secondaryText = SeerrCopy.noRequestsText
        return config
    }

    private func retryLoading() {
        failure = nil
        applySnapshot()
        reload()
    }

    private func configureDataSource() {
        let registration = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, row in
            self?.configure(cell, row: row)
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, row in
            collectionView.dequeueConfiguredReusableCell(using: registration, for: indexPath, item: row)
        }
    }

    private func entry(_ id: Int) -> SeerrRequestEntry? {
        board?.entries.first { $0.id == id }
    }

    private func report(_ id: String) -> SeerrMissingReportEntry? {
        board?.reports.first { $0.id == id }
    }

    private func configure(_ cell: UICollectionViewListCell, row: Row) {
        cell.applyThemedBackground()
        cell.accessories = []
        switch row {
        case .entry(let id):
            guard let entry = entry(id) else { return }
            let warns = entry.unfetchedSince() != nil
            cell.contentConfiguration = content(
                title: entry.title, year: entry.year, lines: entry.statusLines(), posterPath: entry.posterPath,
                placeholder: entry.request.kind == .tv ? "tv" : "film"
            )
            cell.accessories = [entry.isChecking || working.contains(id) ? Self.spinnerAccessory() : Self.symbolAccessory(
                warns ? "exclamationmark.triangle.fill" : SeerrCopy.symbol(entry.availability),
                color: warns ? .systemOrange : entry.availability == .available ? Theme.Color.accent : Theme.Color.labelSecondary
            )]
            cell.accessibilityIdentifier = "seerr.requests.\(id)"
            cell.accessibilityTraits = entry.ratingKey != nil ? .button : .staticText
        case .report(let id):
            guard let report = report(id) else { return }
            let warns = report.unfetchedSince() != nil
            cell.contentConfiguration = content(title: report.title, year: report.year, lines: report.statusLines(), posterPath: report.posterPath, placeholder: "tv")
            cell.accessories = [Self.symbolAccessory(
                warns ? "exclamationmark.triangle.fill" : report.arriving.map(SeerrCopy.symbol) ?? "exclamationmark.bubble",
                color: warns ? .systemOrange : Theme.Color.labelSecondary
            )]
            cell.accessibilityIdentifier = "seerr.reports.\(id)"
            cell.accessibilityTraits = report.ratingKey != nil ? .button : .staticText
        case .refreshFailed:
            var content = IconRowContentConfiguration(symbol: "exclamationmark.triangle", title: String(localized: "Couldn\u{2019}t Load"), subtitle: failure)
            content.exposesToAccessibility = true
            cell.contentConfiguration = content
            cell.accessories = [Self.symbolAccessory("arrow.clockwise", color: Theme.Color.accent)]
            cell.accessibilityIdentifier = "seerr.requests.retry"
            cell.accessibilityTraits = .button
        }
    }

    /// A title's row: its poster, or a symbol until it loads, its name and the lines that say where it stands.
    private func content(title: String, year: Int?, lines: [String], posterPath: String?, placeholder: String) -> UIListContentConfiguration {
        var content = UIListContentConfiguration.subtitleCell().textSized()
        content.image = posterPath.flatMap { posters[$0] } ?? UIImage(systemName: placeholder)
        content.imageProperties.maximumSize = CGSize(width: 46, height: 69)
        content.imageProperties.reservedLayoutSize = CGSize(width: 46, height: 69)
        content.imageProperties.cornerRadius = Theme.Radius.xs
        content.imageProperties.tintColor = Theme.Color.labelTertiary
        content.text = [title, year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
        content.textProperties.font = Theme.Font.headline
        content.secondaryText = lines.joined(separator: "\n")
        content.secondaryTextProperties.color = Theme.Color.labelSecondary
        content.secondaryTextProperties.font = Theme.Font.footnote
        return content
    }

    private static func symbolAccessory(_ symbol: String, color: UIColor) -> UICellAccessory {
        let icon = UIImageView(image: UIImage(systemName: symbol))
        icon.tintColor = color
        return .customView(configuration: .init(customView: icon, placement: .trailing()))
    }

    private static func spinnerAccessory() -> UICellAccessory {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        return .customView(configuration: .init(customView: spinner, placement: .trailing()))
    }

    // MARK: - Actions

    /// One thing the viewer can do to a request, shown both as a swipe action and in the long-press menu.
    private struct RequestAction {
        let title: String
        let symbol: String
        let isDestructive: Bool
        let run: () -> Void
    }

    private func actions(for entry: SeerrRequestEntry) -> [RequestAction] {
        guard !working.contains(entry.id) else { return [] }
        var actions: [RequestAction] = []
        let manages = SeerrAccount.shared.managesRequests
        if manages, entry.request.requestStatus == .pending {
            actions.append(RequestAction(title: SeerrCopy.approve, symbol: "checkmark", isDestructive: false) { [weak self] in self?.decide(entry, approve: true) })
            actions.append(RequestAction(title: SeerrCopy.decline, symbol: "xmark", isDestructive: true) { [weak self] in self?.decide(entry, approve: false) })
        } else if manages, entry.request.requestStatus == .failed {
            actions.append(RequestAction(title: SeerrCopy.retry, symbol: "arrow.clockwise", isDestructive: false) { [weak self] in self?.retry(entry) })
        }
        if (entry.isMine && entry.request.requestStatus == .pending) || manages {
            let title = entry.isMine && entry.request.requestStatus == .pending ? SeerrCopy.withdraw : SeerrCopy.remove
            actions.append(RequestAction(title: title, symbol: "trash", isDestructive: true) { [weak self] in self?.remove(entry) })
        }
        return actions
    }

    private func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .entry(let id) = dataSource.itemIdentifier(for: indexPath), let entry = entry(id) else { return nil }
        let actions = actions(for: entry).map { action in
            let contextual = UIContextualAction(style: action.isDestructive ? .destructive : .normal, title: action.title) { _, _, done in
                action.run()
                done(true)
            }
            contextual.image = UIImage(systemName: action.symbol)
            if !action.isDestructive { contextual.backgroundColor = Theme.Color.accent }
            return contextual
        }
        guard !actions.isEmpty else { return nil }
        let configuration = UISwipeActionsConfiguration(actions: actions)
        configuration.performsFirstActionWithFullSwipe = false
        return configuration
    }

    override func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, case .entry(let id) = dataSource.itemIdentifier(for: indexPath), let entry = entry(id) else { return nil }
        let menu = actions(for: entry).map { action in
            UIAction(title: action.title, image: UIImage(systemName: action.symbol), attributes: action.isDestructive ? .destructive : []) { _ in action.run() }
        }
        guard !menu.isEmpty else { return nil }
        return UIContextMenuConfiguration(actionProvider: { _ in UIMenu(children: menu) })
    }

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .entry(let id): return entry(id)?.ratingKey != nil
        case .report(let id): return report(id)?.ratingKey != nil
        case .refreshFailed: return true
        default: return false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        let ratingKey: String?
        switch dataSource.itemIdentifier(for: indexPath) {
        case .entry(let id): ratingKey = entry(id)?.ratingKey
        case .report(let id): ratingKey = report(id)?.ratingKey
        case .refreshFailed: return retryLoading()
        default: ratingKey = nil
        }
        guard let ratingKey else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                guard let item = try await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else { return }
                HomeMediaActions.openDetail(item, api: api, from: navigationController)
            } catch {
                presentSimpleAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }

    /// Approving and declining is Pro; the paywall opens first when it is not unlocked.
    private func decide(_ entry: SeerrRequestEntry, approve: Bool) {
        ProAccess.shared.requestUnlock(.manageRequests) { [weak self] unlocked in
            guard unlocked else { return }
            self?.run(on: entry) { try await SeerrRequests.shared.decide(entry, approve: approve) }
        }
    }

    private func retry(_ entry: SeerrRequestEntry) {
        ProAccess.shared.requestUnlock(.manageRequests) { [weak self] unlocked in
            guard unlocked else { return }
            self?.run(on: entry) { try await SeerrRequests.shared.retry(entry) }
        }
    }

    private func remove(_ entry: SeerrRequestEntry) {
        run(on: entry) { try await SeerrRequests.shared.remove(entry) }
    }

    /// Sends one decision on `entry`, which shows a spinner and takes no other until the list says how it stands now.
    private func run(on entry: SeerrRequestEntry, _ work: @escaping @MainActor () async throws -> Void) {
        guard working.insert(entry.id).inserted else { return }
        applySnapshot()
        Task { [weak self] in
            do {
                try await work()
                Haptics.success()
                self?.decided.insert(entry.id)
                self?.reload()
            } catch {
                Haptics.error()
                self?.working.remove(entry.id)
                self?.applySnapshot()
                self?.presentSimpleAlert(title: SeerrCopy.connectFailed, message: error.localizedDescription)
            }
        }
    }
}
