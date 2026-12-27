import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// The Request sheet for a Discover title: what it is, where it stands in Seerr, the seasons a show is missing, the request
/// itself, and the Trakt watchlist the viewer may add it to on the way. It reads the title's Seerr state, looks the title up
/// when Trakt sends no TMDB id, and never leaves a spinner behind.
final class DiscoveryRequestSheet: UIViewController, UICollectionViewDelegate {
    private enum Section: Hashable {
        case header, seasons, decision, notice, watchlist
    }

    private enum Row: Hashable {
        case header
        case loading
        case message(String)
        case retry
        case season(Int)
        case selectAll
        case partialNote
        case request
        case withdraw
        case report
        case watchlistSwitch
        case watchlistButton
        case setUp
    }

    private let item: DiscoveryItem
    private let api: APIClient
    private let onChange: (() -> Void)?

    private var collectionView: UICollectionView!
    private var dataSource: UICollectionViewDiffableDataSource<Section, Row>!
    private var state: SeerrTitleState?
    private var failure: String?
    private var isWorking = false
    private var isReporting = false
    private var hasReported = false
    private var missingEpisodes: [SeerrMissingEpisode] = []
    private var missingTask: Task<Void, Never>?
    private var selected = Set<Int>()
    private var addToWatchlist = false
    private var watchlisted = false
    private var poster: UIImage?
    private var posterURL: URL?
    private var loadTask: Task<Void, Never>?
    private var posterTask: Task<Void, Never>?
    private var accountObserver: UUID?

    init(item: DiscoveryItem, api: APIClient, onChange: (() -> Void)? = nil) {
        self.item = item
        self.api = api
        self.onChange = onChange
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        loadTask?.cancel()
        posterTask?.cancel()
        missingTask?.cancel()
        if let accountObserver {
            Task { @MainActor in SeerrAccount.shared.stopObserving(accountObserver) }
        }
    }

    static func present(for item: DiscoveryItem, api: APIClient, from host: UIViewController, onChange: (() -> Void)? = nil) {
        let sheet = DiscoveryRequestSheet(item: item, api: api, onChange: onChange)
        let navigation = UINavigationController(rootViewController: sheet)
        navigation.modalPresentationStyle = .pageSheet
        if let controller = navigation.sheetPresentationController {
            controller.detents = [
                .custom(identifier: fittedDetent) { [weak sheet] context in
                    sheet?.fittedHeight(maximum: context.maximumDetentValue) ?? context.maximumDetentValue
                },
                .large(),
            ]
            controller.selectedDetentIdentifier = fittedDetent
            controller.prefersGrabberVisible = true
        }
        host.present(navigation, animated: true)
    }

    private static let fittedDetent = UISheetPresentationController.Detent.Identifier("discover.request.fitted")

    /// The least a loading sheet asks for, so it opens at a steady height instead of growing from a sliver.
    private static let loadingHeight: CGFloat = 360

    private var fittedContentHeight: CGFloat = 0
    private var contentSizeObservation: NSKeyValueObservation?

    /// The sheet's height for what it holds: the bar, every row and the bottom margin, up to the window's tallest sheet, so a
    /// movie's short request does not open over half a screen of empty canvas and a long season list still scrolls.
    private func fittedHeight(maximum: CGFloat) -> CGFloat {
        guard isViewLoaded, fittedContentHeight > 0 else { return min(Self.loadingHeight, maximum) }
        let height = collectionView.adjustedContentInset.top + fittedContentHeight + collectionView.contentInset.bottom
        return min(max(height, Self.loadingHeight), maximum)
    }

    /// Lets the sheet follow its content as the state, the seasons and the notices arrive.
    private func refitSheet(to height: CGFloat) {
        guard abs(height - fittedContentHeight) > 0.5 else { return }
        fittedContentHeight = height
        guard let controller = navigationController?.sheetPresentationController else { return }
        controller.animateChanges { controller.invalidateDetents() }
    }

    /// Refits the sheet whenever the list's content grows or shrinks, which a new snapshot does without laying the view out.
    private func observeContentSize() {
        contentSizeObservation = collectionView.observe(\.contentSize, options: [.new]) { [weak self] _, change in
            guard let height = change.newValue?.height else { return }
            MainActor.assumeIsolated { self?.refitSheet(to: height) }
        }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = SeerrCopy.requestTitle
        navigationItem.largeTitleDisplayMode = .never
        let close = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        close.accessibilityIdentifier = "discover.request.close"
        navigationItem.rightBarButtonItem = close
        view.backgroundColor = Theme.Color.canvas

        collectionView = UICollectionView(frame: .zero, collectionViewLayout: makeLayout())
        collectionView.translatesAutoresizingMaskIntoConstraints = false
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "discover.request"
        collectionView.contentInset.bottom = Theme.Space.l
        collectionView.delegate = self
        view.addSubview(collectionView)
        let column = collectionView.widthAnchor.constraint(lessThanOrEqualToConstant: 760)
        column.priority = .defaultHigh
        let full = collectionView.widthAnchor.constraint(equalTo: view.widthAnchor)
        full.priority = .defaultLow
        NSLayoutConstraint.activate([
            collectionView.topAnchor.constraint(equalTo: view.topAnchor),
            collectionView.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            full,
            column,
            collectionView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])

        configureDataSource()
        observeContentSize()
        accountObserver = SeerrAccount.shared.observe { [weak self] in self?.accountChanged() }
        addToWatchlist = false
        loadPoster()
        applySnapshot()
        load(refresh: true)
    }

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            var configuration = UICollectionLayoutListConfiguration(appearance: .insetGrouped)
            configuration.backgroundColor = Theme.Color.canvas
            configuration.headerMode = self?.dataSource?.sectionIdentifier(for: index) == .seasons ? .supplementary : .none
            let section = NSCollectionLayoutSection.list(using: configuration, layoutEnvironment: environment)
            Theme.centerReadable(section, environment)
            return section
        }
    }

    // MARK: - Loading

    private func load(refresh: Bool) {
        loadTask?.cancel()
        failure = nil
        applySnapshot()
        loadTask = Task { [weak self] in
            guard let self else { return }
            await self.refreshWatchlist()
            guard SeerrAccount.shared.isConnected else {
                guard !Task.isCancelled else { return }
                self.state = nil
                self.applySnapshot()
                return
            }
            do {
                guard let tmdbID = await self.tmdbID() else {
                    guard !Task.isCancelled else { return }
                    self.state = nil
                    self.failure = SeerrCopy.notIdentified
                    self.applySnapshot()
                    return
                }
                let state = try await SeerrTitles.shared.state(tmdbID: tmdbID, kind: self.item.seerrKind, refresh: refresh)
                guard !Task.isCancelled else { return }
                self.state = state
                self.selected = Set(state.requestableSeasons)
                self.failure = nil
                self.loadPoster()
                self.applySnapshot()
                self.check(state)
            } catch {
                guard !Task.isCancelled else { return }
                self.failure = error.localizedDescription
                self.applySnapshot()
            }
        }
    }

    /// The TMDB id Seerr is asked about: the title's own, or the one hit a lookup by name and year finds.
    private func tmdbID() async -> Int? {
        if let tmdb = item.ids.tmdb { return tmdb }
        let hits = await SeerrTitles.shared.search(item.title, limit: 12)
        return hits.first { hit in
            hit.kind == item.seerrKind && (item.year == nil || hit.year == item.year)
        }?.tmdbID
    }

    private func refreshWatchlist() async {
        guard TraktAccount.shared.isConnected else {
            watchlisted = false
            return
        }
        watchlisted = await DiscoveryStore.shared.watchlistContains(item)
    }

    private func loadPoster() {
        let base = SeerrAccount.shared.connection?.address
        let seerrURL = state?.posterPath.flatMap { path in base.flatMap { SeerrImage.poster(path, base: $0) } }
        let url = item.posterURL ?? seerrURL
        guard url != posterURL else { return }
        posterURL = url
        poster = nil
        posterTask?.cancel()
        guard let url else { return }
        posterTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.poster = image
            self.reconfigure([.header])
        }
    }

    /// Checks the show against what the server really has: its seasons then say so, and a report names the aired episodes it
    /// lacks.
    private func check(_ asked: SeerrTitleState) {
        guard asked.kind == .tv, asked.ratingKey != nil else { return }
        missingTask?.cancel()
        let api = api
        missingTask = Task { [weak self] in
            let (checked, episodes) = await SeerrTitles.shared.checked(asked, api: api)
            guard !Task.isCancelled, let self, self.state?.seerrAvailability == asked.seerrAvailability,
                  self.state?.requestableSeasons == asked.requestableSeasons,
                  checked != self.state || episodes != self.missingEpisodes else { return }
            self.state = checked
            self.missingEpisodes = episodes
            self.applySnapshot()
        }
    }

    /// Whether the sheet offers Report Missing Episodes, for what the server lacks that Seerr takes no request for.
    private func offersReport(_ state: SeerrTitleState) -> Bool {
        state.offersReport(missing: missingEpisodes, permissions: permissions)
    }

    private func accountChanged() {
        if SeerrAccount.shared.isConnected {
            load(refresh: true)
        } else {
            state = nil
            failure = nil
            applySnapshot()
        }
    }

    // MARK: - Snapshot

    private var isPartial: Bool {
        SeerrAccount.shared.connection?.partialRequests ?? true
    }

    private var permissions: SeerrPermissions {
        SeerrAccount.shared.permissions
    }

    private func applySnapshot() {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Row>()
        snapshot.appendSections([.header])
        snapshot.appendItems([.header], toSection: .header)
        defer {
            snapshot.reconfigureItems(snapshot.itemIdentifiers)
            dataSource.apply(snapshot, animatingDifferences: false)
        }

        var seasons: [Row] = []
        var notices: [Row] = []
        var decisions: [Row] = []
        var watchlistRows: [Row] = []

        if !SeerrAccount.shared.isConnected {
            notices.append(.message(SeerrCopy.notConnectedMessage))
            notices.append(.setUp)
            if TraktAccount.shared.isConnected {
                watchlistRows.append(.watchlistButton)
            } else {
                notices.append(.message(DiscoveryCopy.noTraktWatchlist))
            }
        } else if let failure {
            notices.append(.message(failure))
            notices.append(.retry)
            watchlistRows.append(.watchlistSwitch)
        } else if let state {
            if state.kind == .tv, !state.seasons.isEmpty {
                if isPartial, !state.requestableSeasons.isEmpty {
                    seasons.append(.selectAll)
                }
                seasons.append(contentsOf: state.seasons.map { .season($0.number) })
                if !isPartial, !state.requestableSeasons.isEmpty {
                    seasons.append(.partialNote)
                }
            }
            if !permissions.canRequest(state.kind), needsRequest(state) {
                notices.append(.message(SeerrError.notAllowed.localizedDescription))
            }
            if state.availability == .blocklisted {
                notices.append(.message(SeerrError.blocklisted.localizedDescription))
            }
            if state.canRequest(with: permissions) {
                decisions.append(.request)
            }
            if state.ownPendingRequest != nil {
                decisions.append(.withdraw)
            }
            if hasReported || offersReport(state) {
                decisions.append(.report)
            }
            watchlistRows.append(.watchlistSwitch)
        } else {
            notices.append(.loading)
        }

        if !seasons.isEmpty {
            snapshot.appendSections([.seasons])
            snapshot.appendItems(seasons, toSection: .seasons)
        }
        if !decisions.isEmpty {
            snapshot.appendSections([.decision])
            snapshot.appendItems(decisions, toSection: .decision)
        }
        if !notices.isEmpty {
            snapshot.appendSections([.notice])
            snapshot.appendItems(notices, toSection: .notice)
        }
        if !watchlistRows.isEmpty {
            snapshot.appendSections([.watchlist])
            snapshot.appendItems(watchlistRows, toSection: .watchlist)
        }
    }

    private func needsRequest(_ state: SeerrTitleState) -> Bool {
        switch state.kind {
        case .movie: return state.availability == .notRequested || state.availability == .declined
        case .tv: return !state.requestableSeasons.isEmpty
        }
    }

    private func reconfigure(_ rows: [Row]) {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        let present = rows.filter { snapshot.indexOfItem($0) != nil }
        guard !present.isEmpty else { return }
        snapshot.reconfigureItems(present)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - Cells

    private func configureDataSource() {
        let header = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = SeerrTitleHeaderConfiguration(
                title: self.state?.title ?? self.item.title,
                year: self.state?.year ?? self.item.year,
                availability: self.state?.availability,
                overview: CoverableText(self.state?.overview ?? self.item.overview, isCovered: CoverBook.shared.covers(.synopses, of: CoverSubject(self.item))),
                poster: self.poster,
                stateTint: DiscoveryPalette.accent,
                stateTextColor: DiscoveryPalette.accentText
            )
            cell.backgroundConfiguration = .clear()
            cell.accessories = []
        }
        let loading = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { cell, _, _ in
            var configuration = IconRowContentConfiguration(symbol: "tray.and.arrow.down", title: String(localized: "Loading"))
            configuration.exposesToAccessibility = true
            cell.contentConfiguration = configuration
            cell.applyThemedBackground()
            let spinner = UIActivityIndicatorView(style: .medium)
            spinner.startAnimating()
            cell.accessories = [.customView(configuration: .init(customView: spinner, placement: .trailing()))]
        }
        let message = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { cell, _, row in
            guard case .message(let text) = row else { return }
            var configuration = IconRowContentConfiguration(symbol: "info.circle", title: text)
            configuration.subtitleLines = 0
            cell.contentConfiguration = configuration
            cell.applyThemedBackground()
            cell.accessories = []
            cell.accessibilityIdentifier = "discover.request.message"
        }
        let retry = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { cell, _, _ in
            let configuration = Self.actionContent(
                String(localized: "Retry", comment: "Button that asks Seerr for a Discover title again"),
                color: DiscoveryPalette.accentText,
                bold: true
            )
            cell.contentConfiguration = configuration
            cell.applyThemedBackground()
            cell.accessories = []
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = configuration.text
            cell.accessibilityTraits = .button
            cell.accessibilityIdentifier = "discover.request.retry"
        }
        let season = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, row in
            guard let self, case .season(let number) = row,
                  let season = self.state?.seasons.first(where: { $0.number == number }) else { return }
            var configuration = UIListContentConfiguration.subtitleCell().textSized()
            configuration.text = SeerrCopy.seasonName(season)
            let count = season.episodeCount.map {
                String(localized: "\($0) episodes", comment: "Number of episodes in a season")
            }
            configuration.secondaryText = [SeerrCopy.seasonStatus(season.status), count].compactMap { $0 }.joined(separator: " · ")
            configuration.secondaryTextProperties.color = Theme.Color.labelSecondary
            let requestable = season.status == .missing
            configuration.textProperties.color = requestable ? Theme.Color.label : Theme.Color.labelSecondary
            cell.contentConfiguration = configuration
            cell.applyThemedBackground()
            cell.accessibilityIdentifier = "discover.request.season.\(number)"
            guard requestable else {
                cell.accessories = [.customView(configuration: .init(customView: Self.statusIcon(season.status), placement: .trailing()))]
                cell.accessibilityTraits = .staticText
                return
            }
            let chosen = self.isPartial ? self.selected.contains(number) : true
            let mark = UIImageView(image: UIImage(systemName: chosen ? "checkmark.circle.fill" : "circle"))
            mark.tintColor = chosen ? DiscoveryPalette.accentText : Theme.Color.labelTertiary
            cell.accessories = [.customView(configuration: .init(customView: mark, placement: .trailing()))]
            cell.accessibilityTraits = chosen ? [.button, .selected] : .button
        }
        let selectAll = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            var configuration = UIListContentConfiguration.cell().textSized()
            configuration.text = Self.selectAllTitle
            configuration.textProperties.font = Theme.Font.subheadlineSemibold
            configuration.textProperties.color = DiscoveryPalette.accentText
            configuration.image = UIImage(systemName: self.allMissingSelected ? "checkmark.circle.fill" : "circle")
            configuration.imageProperties.tintColor = self.allMissingSelected ? DiscoveryPalette.accentText : Theme.Color.labelTertiary
            cell.contentConfiguration = configuration
            cell.applyThemedBackground()
            cell.accessories = []
            cell.accessibilityTraits = self.allMissingSelected ? [.button, .selected] : .button
            cell.accessibilityIdentifier = "discover.request.selectAll"
        }
        let partialNote = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { cell, _, _ in
            cell.contentConfiguration = IconRowContentConfiguration(symbol: "info.circle", title: SeerrCopy.onlyAllSeasons)
            cell.applyThemedBackground()
            cell.accessories = []
        }
        let request = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            let enabled = self.canSubmit
            cell.contentConfiguration = Self.actionContent(
                self.isWorking ? SeerrCopy.requesting : self.requestTitle,
                color: enabled || self.isWorking ? UIColor.white : Theme.Color.labelTertiary,
                bold: true
            )
            let fill = enabled || self.isWorking
            cell.configurationUpdateHandler = { cell, state in
                var background = Theme.groupedCellBackground(cornerRadius: Theme.Radius.m)
                background.backgroundColor = fill
                    ? (state.isHighlighted || state.isSelected ? DiscoveryPalette.accentDeep : DiscoveryPalette.accent)
                    : Theme.Color.surfaceRaised
                cell.backgroundConfiguration = background
            }
            var background = Theme.groupedCellBackground(cornerRadius: Theme.Radius.m)
            background.backgroundColor = fill ? DiscoveryPalette.accent : Theme.Color.surfaceRaised
            cell.backgroundConfiguration = background
            cell.accessories = self.isWorking
                ? [.customView(configuration: .init(customView: Self.spinner(), placement: .trailing()))]
                : []
            cell.accessibilityIdentifier = "discover.request.submit"
            cell.accessibilityTraits = enabled ? .button : [.button, .notEnabled]
        }
        let withdraw = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = Self.actionContent(SeerrCopy.withdraw, color: Theme.Color.destructive, bold: false)
            cell.applyThemedBackground()
            cell.accessories = self.isWorking
                ? [.customView(configuration: .init(customView: Self.spinner(), placement: .trailing()))]
                : []
            cell.accessibilityIdentifier = "discover.request.withdraw"
            cell.accessibilityTraits = .button
        }
        let report = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            let title = self.hasReported ? SeerrCopy.reported : self.isReporting ? SeerrCopy.reporting : SeerrCopy.reportMissing
            var configuration = IconRowContentConfiguration(
                symbol: self.hasReported ? "checkmark.circle" : "exclamationmark.bubble",
                symbolColor: .white,
                iconTint: DiscoveryPalette.accent,
                title: title,
                subtitle: self.hasReported ? nil : SeerrCopy.missingNote
            )
            configuration.subtitleLines = 0
            configuration.exposesToAccessibility = false
            cell.contentConfiguration = configuration
            cell.applyThemedBackground()
            cell.accessories = self.isReporting
                ? [.customView(configuration: .init(customView: Self.spinner(), placement: .trailing()))]
                : []
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = title
            cell.accessibilityHint = self.hasReported ? nil : SeerrCopy.missingNote
            cell.accessibilityTraits = self.hasReported ? .staticText : self.isReporting ? [.button, .notEnabled] : .button
            cell.accessibilityIdentifier = "discover.request.report"
        }
        let watchlistSwitch = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            var configuration = IconRowContentConfiguration(
                symbol: "bookmark",
                symbolColor: .white,
                iconTint: DiscoveryPalette.accent,
                title: DiscoveryCopy.addToTraktWatchlist,
                subtitle: TraktAccount.shared.isConnected ? DiscoveryCopy.traktWatchlistNote : DiscoveryCopy.noTraktWatchlist
            )
            configuration.subtitleLines = 0
            configuration.toggle = IconRowContentConfiguration.Toggle(
                isOn: self.addToWatchlist,
                isEnabled: TraktAccount.shared.isConnected,
                onChange: { [weak self] isOn in self?.addToWatchlist = isOn }
            )
            cell.contentConfiguration = configuration
            cell.applyThemedBackground()
            cell.accessories = []
            cell.accessibilityIdentifier = "discover.request.watchlist"
        }
        let watchlistButton = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            let title = self.watchlisted ? Self.removeWatchlistTitle : DiscoveryCopy.addToTraktWatchlist
            var configuration = IconRowContentConfiguration(
                symbol: self.watchlisted ? "bookmark.fill" : "bookmark",
                symbolColor: .white,
                iconTint: DiscoveryPalette.accent,
                title: title
            )
            configuration.exposesToAccessibility = false
            cell.contentConfiguration = configuration
            cell.applyThemedBackground()
            cell.accessories = []
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = title
            cell.accessibilityTraits = .button
            cell.accessibilityIdentifier = "discover.request.watchlist"
        }
        let setUp = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { cell, _, _ in
            var configuration = IconRowContentConfiguration(symbol: "gearshape", title: SeerrGuide.title)
            configuration.exposesToAccessibility = false
            cell.contentConfiguration = configuration
            cell.applyThemedBackground()
            cell.accessories = []
            cell.isAccessibilityElement = true
            cell.accessibilityLabel = SeerrGuide.title
            cell.accessibilityTraits = .button
            cell.accessibilityIdentifier = "discover.request.setup"
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, row in
            switch row {
            case .header:
                return collectionView.dequeueConfiguredReusableCell(using: header, for: indexPath, item: row)
            case .loading:
                return collectionView.dequeueConfiguredReusableCell(using: loading, for: indexPath, item: row)
            case .message:
                return collectionView.dequeueConfiguredReusableCell(using: message, for: indexPath, item: row)
            case .retry:
                return collectionView.dequeueConfiguredReusableCell(using: retry, for: indexPath, item: row)
            case .season:
                return collectionView.dequeueConfiguredReusableCell(using: season, for: indexPath, item: row)
            case .selectAll:
                return collectionView.dequeueConfiguredReusableCell(using: selectAll, for: indexPath, item: row)
            case .partialNote:
                return collectionView.dequeueConfiguredReusableCell(using: partialNote, for: indexPath, item: row)
            case .request:
                return collectionView.dequeueConfiguredReusableCell(using: request, for: indexPath, item: row)
            case .withdraw:
                return collectionView.dequeueConfiguredReusableCell(using: withdraw, for: indexPath, item: row)
            case .report:
                return collectionView.dequeueConfiguredReusableCell(using: report, for: indexPath, item: row)
            case .watchlistSwitch:
                return collectionView.dequeueConfiguredReusableCell(using: watchlistSwitch, for: indexPath, item: row)
            case .watchlistButton:
                return collectionView.dequeueConfiguredReusableCell(using: watchlistButton, for: indexPath, item: row)
            case .setUp:
                return collectionView.dequeueConfiguredReusableCell(using: setUp, for: indexPath, item: row)
            }
        }
        let headerView = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(
            elementKind: UICollectionView.elementKindSectionHeader
        ) { cell, _, _ in
            var content = UIListContentConfiguration.groupedHeader().textSized()
            content.text = SeerrCopy.chooseSeasons
            cell.contentConfiguration = content
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: headerView, for: indexPath)
        }
    }

    private static func actionContent(_ title: String, color: UIColor, bold: Bool) -> UIListContentConfiguration {
        var content = UIListContentConfiguration.cell().textSized()
        content.text = title
        content.textProperties.font = bold ? Theme.Font.headline : Theme.Font.body
        content.textProperties.color = color
        content.textProperties.alignment = .center
        content.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 15, leading: 16, bottom: 15, trailing: 16)
        return content
    }

    private static func spinner() -> UIActivityIndicatorView {
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        return spinner
    }

    private static func statusIcon(_ status: SeerrSeasonState.Status) -> UIImageView {
        let symbol: String
        switch status {
        case .available: symbol = "play.circle"
        case .partiallyAvailable: symbol = "circle.lefthalf.filled"
        case .processing: symbol = "arrow.down.circle"
        case .requested: symbol = "hourglass"
        case .missing: symbol = "circle"
        }
        let view = UIImageView(image: UIImage(systemName: symbol))
        view.tintColor = Theme.Color.labelSecondary
        return view
    }

    private var requestTitle: String {
        guard let state else { return SeerrCopy.request }
        guard state.kind == .tv else {
            return String(localized: "Request Movie", comment: "Button in the Discover request sheet that asks Seerr for a film")
        }
        let count = isPartial ? selected.count : state.requestableSeasons.count
        guard count > 0 else { return SeerrCopy.request }
        return SeerrCopy.requestSeasons(count)
    }

    private var canSubmit: Bool {
        guard let state, !isWorking, state.canRequest(with: permissions) else { return false }
        if state.kind == .tv, isPartial { return !selected.isEmpty }
        return true
    }

    private var allMissingSelected: Bool {
        guard let state else { return false }
        let missing = Set(state.requestableSeasons)
        return !missing.isEmpty && missing.isSubset(of: selected)
    }

    private static var selectAllTitle: String {
        String(localized: "Select All Missing", comment: "Row in the Discover request sheet that picks every season the server lacks")
    }

    private static var removeWatchlistTitle: String {
        String(localized: "Remove from Trakt Watchlist", comment: "Action that takes a Discover title off the viewer's Trakt watchlist")
    }

    private static var withdrawnTitle: String {
        String(localized: "Request Withdrawn", comment: "Confirmation after a Seerr request was withdrawn from the Discover request sheet")
    }

    // MARK: - Selection

    func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .season(let number):
            guard isPartial, let state else { return false }
            return state.requestableSeasons.contains(number)
        case .selectAll:
            return isPartial && !(state?.requestableSeasons.isEmpty ?? true)
        case .request:
            return canSubmit
        case .withdraw:
            return !isWorking && state?.ownPendingRequest != nil
        case .report:
            return !isReporting && !hasReported
        case .retry:
            return true
        case .watchlistButton:
            return !isWorking && TraktAccount.shared.isConnected
        case .setUp:
            return true
        default:
            return false
        }
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        collectionView.deselectItem(at: indexPath, animated: true)
        switch dataSource.itemIdentifier(for: indexPath) {
        case .season(let number):
            toggleSeason(number)
        case .selectAll:
            toggleAllMissing()
        case .request:
            submit()
        case .withdraw:
            withdraw()
        case .report:
            reportMissing()
        case .retry:
            load(refresh: true)
        case .watchlistButton:
            toggleWatchlist()
        case .setUp:
            openSetup()
        default:
            break
        }
    }

    private func toggleSeason(_ number: Int) {
        guard isPartial, let state, state.requestableSeasons.contains(number) else { return }
        Haptics.selection()
        if selected.contains(number) {
            selected.remove(number)
        } else {
            selected.insert(number)
        }
        reconfigure([.season(number), .selectAll, .request])
    }

    private func toggleAllMissing() {
        guard isPartial, let state else { return }
        Haptics.selection()
        let missing = Set(state.requestableSeasons)
        if missing.isSubset(of: selected) {
            selected.subtract(missing)
        } else {
            selected.formUnion(missing)
        }
        reconfigure([.selectAll, .request] + state.requestableSeasons.map { .season($0) })
    }

    // MARK: - Actions

    private func submit() {
        guard let state, canSubmit else { return }
        isWorking = true
        applySnapshot()
        let seasons = state.kind == .tv ? Array(selected).sorted() : nil
        let wantsWatchlist = addToWatchlist
        Task { [weak self] in
            guard let self else { return }
            do {
                let updated = try await SeerrTitles.shared.request(state, seasons: seasons)
                self.state = updated
                self.selected = Set(updated.requestableSeasons)
                self.isWorking = false
                self.applySnapshot()
                Haptics.success()
                var watchlistAdded = false
                if wantsWatchlist, TraktAccount.shared.isConnected {
                    do {
                        try await DiscoveryStore.shared.setWatchlist(true, for: self.item)
                        watchlistAdded = true
                    } catch {
                        self.presentTraktMessage(error.localizedDescription)
                    }
                }
                self.showToast(
                    SeerrCopy.requested,
                    detail: watchlistAdded ? DiscoveryCopy.traktWatchlistAdded : nil,
                    symbol: "checkmark"
                )
                NotificationCenter.default.post(name: .seerrRequestsChanged, object: nil)
                await DiscoveryAvailabilityBook.shared.refresh()
                self.onChange?()
            } catch SeerrError.alreadyRequested {
                self.isWorking = false
                self.applySnapshot()
                Haptics.error()
                self.showToast(SeerrError.alreadyRequested.localizedDescription, symbol: "exclamationmark.triangle")
                if let fresh = try? await SeerrTitles.shared.state(tmdbID: state.tmdbID, kind: state.kind, refresh: true) {
                    self.state = fresh
                    self.selected = Set(fresh.requestableSeasons)
                    self.applySnapshot()
                    self.onChange?()
                }
            } catch {
                self.isWorking = false
                self.applySnapshot()
                Haptics.error()
                self.presentSimpleAlert(title: DiscoveryCopy.requestFailed, message: error.localizedDescription)
            }
        }
    }

    private func withdraw() {
        guard let state, let request = state.ownPendingRequest, !isWorking else { return }
        isWorking = true
        applySnapshot()
        Task { [weak self] in
            guard let self else { return }
            do {
                let updated = try await SeerrTitles.shared.withdraw(request, of: state)
                self.state = updated
                self.selected = Set(updated.requestableSeasons)
                Haptics.success()
                self.showToast(Self.withdrawnTitle, symbol: "xmark")
                NotificationCenter.default.post(name: .seerrRequestsChanged, object: nil)
                self.onChange?()
            } catch {
                Haptics.error()
                self.presentSimpleAlert(title: DiscoveryCopy.requestFailed, message: error.localizedDescription)
            }
            self.isWorking = false
            self.applySnapshot()
        }
    }

    /// Files a Seerr issue for each season Seerr has only in part, naming the aired episodes the server lacks when they
    /// are known.
    private func reportMissing() {
        guard let state, !isReporting, !hasReported, offersReport(state) else { return }
        let episodes = state.reportable(missingEpisodes)
        isReporting = true
        reconfigure([.report])
        Task { [weak self] in
            guard let self else { return }
            do {
                try await SeerrTitles.shared.reportMissing(state, episodes: episodes)
                self.hasReported = true
                Haptics.success()
                self.showToast(SeerrCopy.reported, symbol: "checkmark")
                NotificationCenter.default.post(name: .seerrRequestsChanged, object: nil)
            } catch {
                Haptics.error()
                self.presentSimpleAlert(title: DiscoveryCopy.requestFailed, message: error.localizedDescription)
            }
            self.isReporting = false
            self.applySnapshot()
        }
    }

    private func toggleWatchlist() {
        guard !isWorking, TraktAccount.shared.isConnected else { return }
        let adding = !watchlisted
        watchlisted = adding
        applySnapshot()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await DiscoveryStore.shared.setWatchlist(adding, for: self.item)
                Haptics.success()
                self.showToast(
                    adding ? DiscoveryCopy.traktWatchlistAdded : DiscoveryCopy.traktWatchlistRemoved,
                    symbol: adding ? "bookmark.fill" : "bookmark.slash"
                )
                self.onChange?()
            } catch {
                self.watchlisted = !adding
                self.applySnapshot()
                Haptics.error()
                self.presentTraktMessage(error.localizedDescription)
            }
        }
    }

    private func openSetup() {
        let settings = SeerrSettingsViewController(api: api)
        if let navigationController {
            navigationController.pushViewController(settings, animated: true)
        } else {
            present(UINavigationController(rootViewController: settings), animated: true)
        }
    }

    private func showToast(_ text: String, detail: String? = nil, symbol: String) {
        let container = navigationController?.view ?? view!
        TraktToast.show(text, detail: detail, symbol: symbol, in: container, belowBar: navigationController != nil)
    }
}
