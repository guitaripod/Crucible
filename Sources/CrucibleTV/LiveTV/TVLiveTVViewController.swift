import CrucibleCore
import CrucibleDesign
import CrucibleMedia
import MidgarCore
import UIKit

/// The Live TV tab on the Apple TV: the title with its Beta tag, filter chips (all channels, favourites, recent, each
/// source, Categories), Now, Recordings and Playlists, what the focused airing is, and the guide grid underneath, through
/// which the focus moves airing by airing. Select on an airing that is on plays its channel; on one still to come it
/// offers Record and Watch Live. A long press opens the channel's menu, Play/Pause plays the focused channel.
final class TVLiveTVViewController: TVScreenViewController {
    private let env: TVAppEnvironment
    let guide: LiveTVGuide
    private let layout: LiveGuideLayout
    private var dataSource: UICollectionViewDiffableDataSource<String, String>!
    private let header = UIStackView()
    private let titleLabel = UILabel()
    private weak var searchResults: LiveSearchResultsController?
    private lazy var betaTag = BetaTag.button(title: LiveTVCopy.beta, action: UIAction { [weak self] _ in self?.presentBetaNote() })
    private let chips = TVChipRow()
    private let sortButton = UIButton(type: .system)
    private let info = TVLiveProgramPanel()
    private var programByItem: [String: LiveProgram] = [:]
    private var channelByItem: [String: LiveChannel] = [:]
    private var scheduledKeys: Set<String> = []
    private lazy var clockSlot = makeTaskSlot()
    private static let clockStep = 30.0
    private var hasFocusedGuide = false
    /// The airing that takes the focus over from one that ended (`successor`).
    private var heir: String?
    private lazy var column = TVGuideColumn(collectionView: collectionView) { [weak self] in self?.layout.rows ?? [] }
    nonisolated(unsafe) private var recordingsObserver: (any NSObjectProtocol)?
    private var proObserver: UUID?

    init(env: TVAppEnvironment) {
        self.env = env
        guide = LiveTVGuide(context: LiveTVGuide.Context(payload: env.payload))
        let layout = LiveGuideLayout()
        self.layout = layout
        super.init(layout: layout)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let recordingsObserver { NotificationCenter.default.removeObserver(recordingsObserver) }
        if let proObserver {
            Task { @MainActor in ProAccess.shared.stopObserving(proObserver) }
        }
    }

    override var hidesBarsWhileScrolling: Bool { false }

    override func viewDidLoad() {
        super.viewDidLoad()
        collectionView.accessibilityIdentifier = "livetv.guide"
        collectionView.remembersLastFocusedIndexPath = true
        configureDataSource()
        chips.onSelect = { [weak self] item in self?.choose(item.id) }
        guide.onChange = { [weak self] in self?.render() }
        guide.onPrograms = { [weak self] _ in
            self?.applySnapshot()
            self?.searchResults?.refresh()
        }
        recordingsObserver = NotificationCenter.default.addObserver(forName: .liveRecordingsChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.loadScheduled() }
        }
        proObserver = ProAccess.shared.observe { [weak self] _ in self?.refreshLocks() }
        guide.load()
    }

    private func refreshLocks() {
        LiveChannelHeaderView.refreshLocks(in: collectionView) { dataSource.sectionIdentifier(for: $0.section).flatMap(guide.channel(id:)) }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("live_tv", feature: true)
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        updateBetaInvitation()
        clockSlot.run { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(self?.untilNextLook ?? Self.clockStep))
                guard let self, !Task.isCancelled else { return }
                self.applySnapshot()
            }
        }
    }

    /// The seconds until the guide is drawn again: as soon as an airing ends, and every half minute for the line at now.
    private var untilNextLook: Double {
        let now = Date()
        let end = LiveGuideMath.nextEnd(in: layout.rows, after: now)?.timeIntervalSince(now) ?? Self.clockStep
        return min(end + 0.1, Self.clockStep)
    }

    override func installViews() {
        titleLabel.text = LiveTVCopy.title
        titleLabel.font = TVFont.screenTitle
        titleLabel.textColor = Theme.Color.label
        titleLabel.accessibilityTraits = .header
        betaTag.accessibilityIdentifier = "livetv.beta"
        let titleRow = UIStackView(arrangedSubviews: [titleLabel, betaTag, UIView()])
        titleRow.axis = .horizontal
        titleRow.spacing = Theme.Space.s
        titleRow.alignment = .center
        header.axis = .vertical
        header.spacing = Theme.Space.s
        header.alignment = .fill
        sortButton.accessibilityIdentifier = "tv.sort"
        sortButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        [titleRow, chipLine(), info].forEach(header.addArrangedSubview)
        header.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(header)
        let betaGuide = UIFocusGuide()
        view.addLayoutGuide(betaGuide)
        betaGuide.preferredFocusEnvironments = [betaTag]
        NSLayoutConstraint.activate([
            betaGuide.leadingAnchor.constraint(equalTo: titleRow.leadingAnchor),
            betaGuide.trailingAnchor.constraint(equalTo: titleRow.trailingAnchor),
            betaGuide.topAnchor.constraint(equalTo: titleRow.topAnchor),
            betaGuide.bottomAnchor.constraint(equalTo: titleRow.bottomAnchor),
        ])
        super.installViews()
        for constraint in view.constraints where constraint.firstItem === collectionView && [.top, .leading].contains(constraint.firstAttribute) {
            constraint.isActive = false
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.topAnchor, constant: TVMetrics.tabBarClearance),
            header.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
            header.trailingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.trailingAnchor),
            collectionView.topAnchor.constraint(equalTo: header.bottomAnchor, constant: Theme.Space.m),
            collectionView.leadingAnchor.constraint(equalTo: view.safeAreaLayoutGuide.leadingAnchor),
        ])
        collectionView.clipsToBounds = true
        collectionView.contentInsetAdjustmentBehavior = .never
        collectionView.contentInset = UIEdgeInsets(top: 0, left: 0, bottom: TVMetrics.topInset, right: 0)
    }

    override var preferredFocusEnvironments: [UIFocusEnvironment] {
        if isShowingState { return super.preferredFocusEnvironments }
        if let heir, let path = dataSource?.indexPath(for: heir), let cell = collectionView.cellForItem(at: path) { return [cell] }
        return (dataSource?.snapshot().numberOfItems ?? 0) > 0 ? [collectionView] : [chips]
    }

    // MARK: Header

    /// The filters and Sort on one line that moves with the focus when a language, or a guide with favorites and recents, asks
    /// for more than the screen's width.
    private func chipLine() -> UIView {
        let line = UIStackView(arrangedSubviews: [chips, sortButton])
        line.axis = .horizontal
        line.spacing = Theme.Space.xs
        line.translatesAutoresizingMaskIntoConstraints = false
        let scroller = UIScrollView()
        scroller.clipsToBounds = false
        scroller.showsHorizontalScrollIndicator = false
        scroller.contentInsetAdjustmentBehavior = .never
        scroller.addSubview(line)
        NSLayoutConstraint.activate([
            line.leadingAnchor.constraint(equalTo: scroller.contentLayoutGuide.leadingAnchor),
            line.trailingAnchor.constraint(equalTo: scroller.contentLayoutGuide.trailingAnchor),
            line.topAnchor.constraint(equalTo: scroller.contentLayoutGuide.topAnchor),
            line.bottomAnchor.constraint(equalTo: scroller.contentLayoutGuide.bottomAnchor),
            line.heightAnchor.constraint(equalTo: scroller.frameLayoutGuide.heightAnchor),
        ])
        return scroller
    }

    private func updateBetaInvitation() {
        betaTag.layer.removeAllAnimations()
        guard !LiveTVPreferences.hasSeenBetaNote, TVMotion.animationsEnabled else { return }
        let pulse = CABasicAnimation(keyPath: "opacity")
        pulse.preferredFrameRateRange = MidgarFrameRate.ambient.range()
        pulse.fromValue = 1
        pulse.toValue = 0.55
        pulse.duration = 1.2
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        betaTag.layer.add(pulse, forKey: "invite")
    }

    private func presentBetaNote() {
        LiveTVPreferences.hasSeenBetaNote = true
        updateBetaInvitation()
        present(TVLiveBetaNoteViewController(), animated: TVMotion.animationsEnabled)
    }

    private func renderChips() {
        var items: [TVChipItem] = guide.filters().filter { filter in
            switch filter {
            case .group, .source: false
            default: true
            }
        }.map { filter in
            TVChipItem(id: Self.chipID(filter), title: guide.title(of: filter), symbol: Self.symbol(of: filter), isSelected: filter == guide.filter)
        }
        if guide.summaries.count > 1 {
            let current: LiveSourceID? = if case .source(let id) = guide.filter { id } else { nil }
            items.append(TVChipItem(id: "sources", title: current.map { guide.title(of: .source($0)) } ?? LiveTVCopy.sources,
                                    symbol: "antenna.radiowaves.left.and.right", isSelected: current != nil))
        }
        if !guide.groups().isEmpty {
            let current: String? = if case .group(let name) = guide.filter { name } else { nil }
            items.append(TVChipItem(id: "categories", title: current ?? LiveTVCopy.categories, symbol: "square.grid.2x2", isSelected: current != nil))
        }
        if guide.canRecord { items.append(TVChipItem(id: "recordings", title: LiveTVCopy.recordings, symbol: "record.circle", isSelected: false)) }
        items.append(TVChipItem(id: "playlists", title: LiveTVCopy.playlists, symbol: "list.bullet", isSelected: false))
        items.insert(TVChipItem(id: "search", title: String(localized: "Search"), symbol: "magnifyingglass", isSelected: false), at: 0)
        chips.setItems(items)
        showSort()
    }

    private func showSort() {
        let menu = guide.sortMenu
        let choice = TVSortChoice(menu: menu) { [weak self] in self?.guide.setSort(key: $0) }
        sortButton.isHidden = !menu.isWorthShowing
        TVButton.configure(menu: SortMenu.menu(menu, onSelect: choice.onSelect), title: choice.chipTitle, style: .chip(selected: false), on: sortButton)
        sortButton.accessibilityValue = menu.selectedDirection
    }

    private static func chipID(_ filter: LiveTVGuide.Filter) -> String {
        switch filter {
        case .all: "f.all"
        case .favorites: "f.favorites"
        case .recent: "f.recent"
        case .source(let id): "f.source.\(id)"
        case .group(let name): "f.group.\(name)"
        }
    }

    private static func symbol(of filter: LiveTVGuide.Filter) -> String? {
        switch filter {
        case .all: "square.grid.2x2"
        case .favorites: "star"
        case .recent: "clock.arrow.circlepath"
        case .source: "antenna.radiowaves.left.and.right"
        case .group: nil
        }
    }

    private func choose(_ id: String) {
        switch id {
        case "recordings": _ = TVNavigation.push(TVLiveRecordingsViewController(api: env.api), from: self)
        case "playlists": _ = TVNavigation.push(TVLivePlaylistsViewController(showsDestinationSwitch: false), from: self)
        case "categories": presentCategories()
        case "sources": presentSources()
        case "search": presentSearch()
        default:
            if let filter = guide.filters().first(where: { Self.chipID($0) == id }) { guide.filter = filter }
        }
    }

    /// Live TV search on the system's search screen: the keyboard above, the results below; choosing one closes it to
    /// play the channel or offer the airing's actions.
    private func presentSearch() {
        let results = LiveSearchResultsController(guide: guide)
        results.onPlay = { [weak self] channel in
            self?.dismiss(animated: TVMotion.animationsEnabled) { self?.play(channel) }
        }
        results.onAiring = { [weak self] channel, program, _ in
            self?.dismiss(animated: TVMotion.animationsEnabled) { self?.presentActions(for: channel, program: program) }
        }
        let search = UISearchController(searchResultsController: results)
        search.searchResultsUpdater = results
        search.searchBar.placeholder = LiveTVCopy.searchPlaceholder
        searchResults = results
        let container = UISearchContainerViewController(searchController: search)
        container.view.backgroundColor = Theme.Color.canvas
        present(container, animated: TVMotion.animationsEnabled)
    }

    private func presentSources() {
        let sheet = UIAlertController(title: LiveTVCopy.sources, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: LiveTVCopy.allChannels, style: .default) { [weak self] _ in self?.guide.filter = .all })
        for source in guide.summaries {
            sheet.addAction(UIAlertAction(title: "\(source.title) (\(source.channelCount))", style: .default) { [weak self] _ in
                self?.guide.filter = .source(source.id)
            })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(sheet, animated: TVMotion.animationsEnabled)
    }

    private func presentCategories() {
        let sheet = UIAlertController(title: LiveTVCopy.categories, message: nil, preferredStyle: .actionSheet)
        sheet.addAction(UIAlertAction(title: LiveTVCopy.allChannels, style: .default) { [weak self] _ in self?.guide.filter = .all })
        for group in guide.groups() {
            sheet.addAction(UIAlertAction(title: "\(group.name) (\(group.count))", style: .default) { [weak self] _ in self?.guide.filter = .group(group.name) })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(sheet, animated: TVMotion.animationsEnabled)
    }

    // MARK: Data

    private func configureDataSource() {
        let cell = UICollectionView.CellRegistration<LiveProgramCell, String> { [weak self] cell, _, item in
            cell.program = self?.configuration(for: item)
            cell.accessibilityIdentifier = "livetv.program"
        }
        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            collectionView.dequeueConfiguredReusableCell(using: cell, for: indexPath, item: item)
        }
        let channel = UICollectionView.SupplementaryRegistration<LiveChannelHeaderView>(elementKind: LiveGuideLayout.channelKind) { [weak self] view, _, indexPath in
            guard let self, let id = self.dataSource.sectionIdentifier(for: indexPath.section), let channel = self.guide.channel(id: id) else { return }
            let label = LiveChannelLabel(channel)
            view.configure(number: label.number, title: label.name, logoURL: channel.logo, library: channel.libraryChannel, isFavorite: self.guide.isFavorite(id), tags: label.tags)
            view.isLocked = ProAccess.shared.isLocked(channel)
        }
        let time = UICollectionView.SupplementaryRegistration<LiveTimeHeaderView>(elementKind: LiveGuideLayout.timeKind) { [weak self] view, _, indexPath in
            guard let self else { return }
            view.configure(LiveGuideMath.slotLabel(self.layout.slotStart(indexPath.item)))
        }
        let corner = UICollectionView.SupplementaryRegistration<LiveCornerView>(elementKind: LiveGuideLayout.cornerKind) { _, _, _ in }
        let now = UICollectionView.SupplementaryRegistration<LiveNowLineView>(elementKind: LiveGuideLayout.nowKind) { _, _, _ in }
        dataSource.supplementaryViewProvider = { collectionView, kind, indexPath in
            switch kind {
            case LiveGuideLayout.channelKind: collectionView.dequeueConfiguredReusableSupplementary(using: channel, for: indexPath)
            case LiveGuideLayout.timeKind: collectionView.dequeueConfiguredReusableSupplementary(using: time, for: indexPath)
            case LiveGuideLayout.cornerKind: collectionView.dequeueConfiguredReusableSupplementary(using: corner, for: indexPath)
            default: collectionView.dequeueConfiguredReusableSupplementary(using: now, for: indexPath)
            }
        }
        adopt(dataSource)
    }

    private func configuration(for item: String) -> LiveProgramContentConfiguration {
        let now = Date()
        guard let program = programByItem[item] else {
            let loading = channelByItem[item].map { guide.programs[$0.id] == nil } ?? true
            return LiveProgramContentConfiguration(title: loading ? LiveTVCopy.loadingGuide : LiveTVCopy.noGuide, isPlaceholder: true)
        }
        let detail = [program.episodeCode, program.episodeTitle].compactMap { $0 }.joined(separator: " · ")
        return LiveProgramContentConfiguration(title: program.title, detail: detail.isEmpty ? LiveGuideMath.timeRange(program) : detail,
                                               progress: program.isOn(at: now) ? program.progress(at: now) : nil, isPast: program.end <= now,
                                               isNew: program.isNew || program.isPremiere,
                                               isRecording: scheduledKeys.contains(Self.scheduleKey(program.title, program.start)))
    }

    private func render() {
        renderChips()
        switch guide.state {
        case .loading:
            show(state: .loading(title: nil))
        case .empty:
            show(state: .empty(title: LiveTVCopy.emptyTitle, message: LiveTVCopy.emptyText, symbol: "antenna.radiowaves.left.and.right",
                               action: .init(title: LiveTVCopy.addPlaylist) { [weak self] in
                                   guard let self else { return }
                                   _ = TVNavigation.push(TVLivePlaylistsViewController(showsDestinationSwitch: false), from: self)
                               }))
        case .failed(let message):
            show(state: .error(title: LiveTVCopy.failedTitle, message: message, retryTitle: LiveTVCopy.tryAgain, retry: { [weak self] in self?.guide.load(force: true) }))
        case .ready:
            if guide.visibleChannels.isEmpty, guide.filter == .favorites {
                show(state: .empty(title: LiveTVCopy.favorites, message: LiveTVCopy.noFavoritesText, symbol: "star",
                                   action: .init(title: LiveTVCopy.allChannels) { [weak self] in self?.guide.filter = .all }))
            } else {
                showContent()
            }
        }
        applySnapshot()
        loadScheduled()
    }

    private func applySnapshot() {
        let now = Date()
        let lastLook = layout.now
        layout.origin = LiveGuideMath.slotStart(now)
        layout.hours = LiveTVGuide.guideHours
        layout.now = now
        var snapshot = NSDiffableDataSourceSnapshot<String, String>()
        var rows: [[DateInterval]] = []
        let focused = TVPlayPauseShortcut.focusedIndexPath(in: collectionView).flatMap(dataSource.itemIdentifier(for:))
        let focusedChannel = focused.flatMap { channelByItem[$0]?.id }
        programByItem = [:]
        channelByItem = [:]
        let window = DateInterval(start: layout.origin, duration: LiveTVGuide.guideHours * 3600)
        for channel in guide.visibleChannels {
            snapshot.appendSections([channel.id])
            let programs = guide.programs(of: channel.id).filter { $0.end > window.start && $0.start < window.end }
            if programs.isEmpty {
                let item = "\(channel.id)#none"
                snapshot.appendItems([item], toSection: channel.id)
                channelByItem[item] = channel
                rows.append([window])
            } else {
                var spans: [DateInterval] = []
                for program in programs {
                    snapshot.appendItems([program.id], toSection: channel.id)
                    programByItem[program.id] = program
                    channelByItem[program.id] = channel
                    spans.append(DateInterval(start: max(program.start, window.start), end: min(program.end, window.end)))
                }
                rows.append(spans)
            }
        }
        layout.rows = rows
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        let next = focused.flatMap { item in focusedChannel.flatMap { successor(of: item, on: $0, since: lastLook, in: snapshot, rows: rows) } }
        dataSource.apply(snapshot, animatingDifferences: false) { [weak self] in
            guard let self else { return }
            self.layout.writeHours()
            self.requestVisiblePrograms()
            if let next { self.passFocus(to: next) } else if let focused { self.describe(focused) }
            if !self.hasFocusedGuide, !rows.isEmpty {
                self.hasFocusedGuide = true
                self.setNeedsFocusUpdate()
                self.updateFocusIfNeeded()
            }
        }
    }

    /// What the focus moves to when `item` has ended since `lastLook` or left the guide: what its channel shows at the time the
    /// viewer is at. Nil while `item` can keep it, as one can that was already over when the viewer went to it.
    private func successor(of item: String, on channel: String, since lastLook: Date, in snapshot: NSDiffableDataSourceSnapshot<String, String>,
                           rows: [[DateInterval]]) -> String? {
        guard let section = snapshot.indexOfSection(channel), rows.indices.contains(section) else { return nil }
        let isOver = programByItem[item].map { lastLook < $0.end && $0.end <= layout.now } ?? (snapshot.indexOfItem(item) == nil)
        guard isOver, let index = column.index(in: rows[section]) else { return nil }
        return snapshot.itemIdentifiers(inSection: channel)[index]
    }

    private func passFocus(to item: String) {
        collectionView.layoutIfNeeded()
        bringIntoView(item)
        heir = item
        setNeedsFocusUpdate()
        updateFocusIfNeeded()
        heir = nil
    }

    /// Scrolls the row of `item` in from beyond the edge, as far as it takes for it to have a cell the focus can go to.
    private func bringIntoView(_ item: String) {
        guard let path = dataSource.indexPath(for: item), collectionView.cellForItem(at: path) == nil,
              let frame = layout.layoutAttributesForItem(at: path)?.frame else { return }
        let bounds = collectionView.bounds
        let top = frame.minY - Theme.LiveGuide.headerHeight
        let y = top < bounds.minY ? top : max(bounds.minY, frame.maxY - bounds.height)
        collectionView.contentOffset = layout.targetContentOffset(forProposedContentOffset: CGPoint(x: bounds.minX, y: y))
        collectionView.layoutIfNeeded()
    }

    /// Turns down a move that would leave the time the viewer is at, and makes the one that keeps it.
    func collectionView(_ collectionView: UICollectionView, shouldUpdateFocusIn context: UICollectionViewFocusUpdateContext) -> Bool {
        guard let item = column.heir(of: context).flatMap(dataSource.itemIdentifier(for:)) else { return true }
        Task { self.passFocus(to: item) }
        return false
    }

    override func initialFocusIndexPath() -> IndexPath? {
        let snapshot = dataSource.snapshot()
        let preferred = LiveTVPreferences.recentChannels.first.flatMap { id in snapshot.sectionIdentifiers.firstIndex(of: id) } ?? 0
        guard snapshot.sectionIdentifiers.indices.contains(preferred) else { return nil }
        let items = snapshot.itemIdentifiers(inSection: snapshot.sectionIdentifiers[preferred])
        let now = Date()
        let index = items.firstIndex { programByItem[$0]?.isOn(at: now) == true } ?? 0
        return IndexPath(item: index, section: preferred)
    }

    private func requestVisiblePrograms() {
        let sections = Set(collectionView.indexPathsForVisibleItems.map(\.section))
        let ids = sections.sorted().compactMap { dataSource.sectionIdentifier(for: $0) }
        guide.loadPrograms(for: ids.isEmpty ? Array(guide.visibleChannels.prefix(10).map(\.id)) : ids)
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        requestVisiblePrograms()
    }

    private func scrollToNow(animated: Bool) {
        collectionView.setContentOffset(CGPoint(x: layout.offset(showing: LiveGuideMath.slotStart(Date())), y: collectionView.contentOffset.y), animated: animated)
    }

    override func collectionView(_ collectionView: UICollectionView, didUpdateFocusIn context: UICollectionViewFocusUpdateContext,
                                 with coordinator: UIFocusAnimationCoordinator) {
        super.collectionView(collectionView, didUpdateFocusIn: context, with: coordinator)
        column.follow(context)
        if let item = context.nextFocusedIndexPath.flatMap(dataSource.itemIdentifier(for:)) { describe(item) }
    }

    /// Says over the guide what `item` is and how much of it is left.
    private func describe(_ item: String) {
        guard let channel = channelByItem[item] else { return }
        let program = programByItem[item] ?? guide.nowAndNext(channel.id).now
        info.show(channel: channel, program: program, next: program.flatMap { program in guide.programs(of: channel.id).first { $0.start >= program.end } })
    }

    func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath), let channel = channelByItem[item] else { return }
        if let program = programByItem[item], program.start > Date() {
            presentActions(for: channel, program: program)
        } else {
            play(channel)
        }
    }

    override func playFocused(at indexPath: IndexPath) -> Bool {
        guard let item = dataSource.itemIdentifier(for: indexPath), let channel = channelByItem[item] else { return false }
        play(channel)
        return true
    }

    func collectionView(_ collectionView: UICollectionView, contextMenuConfigurationForItemsAt indexPaths: [IndexPath], point: CGPoint) -> UIContextMenuConfiguration? {
        guard let indexPath = indexPaths.first, let item = dataSource.itemIdentifier(for: indexPath), let channel = channelByItem[item] else { return nil }
        let program = programByItem[item]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { [weak self] _ in
            UIMenu(title: program?.title ?? channel.numberedTitle, children: self?.actions(for: channel, program: program) ?? [])
        }
    }

    private func actions(for channel: LiveChannel, program: LiveProgram?) -> [UIAction] {
        var items = [UIAction(title: program.map { $0.start > Date() ? LiveTVCopy.watchLive : LiveTVCopy.watch } ?? LiveTVCopy.watch,
                              image: UIImage(systemName: "play.fill")) { [weak self] _ in self?.play(channel) }]
        if let program, program.end > Date(), program.record != nil, guide.source(of: channel)?.records == true {
            items.append(UIAction(title: LiveTVCopy.record, image: UIImage(systemName: "record.circle")) { [weak self] _ in self?.record(program) })
        }
        let library = TVLibraryChannelActions.actions(for: channel, program: program, guide: guide, env: env, host: self)
        items.append(contentsOf: library.dropLast())
        let favorite = guide.isFavorite(channel.id)
        items.append(UIAction(title: favorite ? LiveTVCopy.removeFavorite : LiveTVCopy.addFavorite, image: UIImage(systemName: favorite ? "star.slash" : "star")) { [weak self] _ in
            self?.guide.toggleFavorite(channel.id)
            if var snapshot = self?.dataSource.snapshot() {
                snapshot.reloadSections([channel.id].filter { snapshot.sectionIdentifiers.contains($0) })
                self?.dataSource.apply(snapshot, animatingDifferences: false)
            }
        })
        items.append(contentsOf: library.suffix(1))
        return items
    }

    private func presentActions(for channel: LiveChannel, program: LiveProgram) {
        let sheet = UIAlertController(title: program.title, message: "\(channel.numberedTitle) · \(LiveGuideMath.timeRange(program))", preferredStyle: .actionSheet)
        for action in actions(for: channel, program: program) {
            sheet.addAction(UIAlertAction(title: action.title, style: .default) { _ in action.performWithSender(nil, target: nil) })
        }
        sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(sheet, animated: TVMotion.animationsEnabled)
    }

    func play(_ channel: LiveChannel) {
        TVLiveTVPlayer.present(channel: channel, guide: guide, env: env, from: self)
    }

    // MARK: Recording

    private static func scheduleKey(_ title: String, _ start: Date?) -> String {
        "\(title.lowercased())|\(Int(start?.timeIntervalSince1970 ?? 0) / 60)"
    }

    private func loadScheduled() {
        guard guide.canRecord else { return }
        let api = env.api
        Task { [weak self] in
            guard let recordings = try? await LiveRecordings.scheduled(api: api), let self else { return }
            let keys = Set(recordings.filter { $0.status == .scheduled || $0.status == .recording }.map { Self.scheduleKey($0.title, $0.start) })
            guard keys != self.scheduledKeys else { return }
            self.scheduledKeys = keys
            self.applySnapshot()
        }
    }

    private func record(_ program: LiveProgram) {
        guard let hint = program.record else { return }
        let api = env.api
        Task { [weak self] in
            do {
                let options = try await LiveRecordings.options(for: hint, api: api)
                guard let self else { return }
                let sheet = UIAlertController(title: LiveTVCopy.record, message: program.title, preferredStyle: .actionSheet)
                for option in options {
                    sheet.addAction(UIAlertAction(title: option.isSeries ? LiveTVCopy.recordSeries : LiveTVCopy.recordEpisode, style: .default) { [weak self] _ in
                        self?.schedule(option)
                    })
                }
                sheet.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
                self.present(sheet, animated: TVMotion.animationsEnabled)
            } catch {
                self?.presentAlert(title: LiveTVCopy.recordingError(error))
            }
        }
    }

    private func schedule(_ option: RecordingOption) {
        let api = env.api
        Task { [weak self] in
            do {
                try await LiveRecordings.record(option, api: api)
                self?.presentAlert(title: LiveTVCopy.recordingScheduled, message: option.title)
            } catch {
                self?.presentAlert(title: LiveTVCopy.recordingError(error))
            }
        }
    }
}

/// What the focused airing is, above the guide: the channel, the title, when it airs and what is left, the episode, and
/// what follows.
final class TVLiveProgramPanel: UIStackView {
    private let eyebrow = UILabel()
    private let titleLabel = UILabel()
    private let meta = UILabel()
    private let summary = UILabel()

    init() {
        super.init(frame: .zero)
        axis = .vertical
        spacing = Theme.Space.xxs
        alignment = .leading
        eyebrow.font = TVFont.eyebrow
        eyebrow.textColor = Theme.Color.accentText
        titleLabel.font = Theme.Font.title3
        titleLabel.textColor = Theme.Color.label
        meta.font = TVFont.cardSubtitle
        meta.textColor = Theme.Color.labelSecondary
        summary.font = TVFont.screenDetail
        summary.textColor = Theme.Color.labelSecondary
        summary.numberOfLines = 2
        [eyebrow, titleLabel, meta, summary].forEach(addArrangedSubview)
        summary.widthAnchor.constraint(lessThanOrEqualToConstant: TVMetrics.gridWidth * 0.75).isActive = true
        heightAnchor.constraint(greaterThanOrEqualToConstant: 190).isActive = true
        isAccessibilityElement = true
        accessibilityIdentifier = "livetv.focused"
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError() }

    func show(channel: LiveChannel, program: LiveProgram?, next: LiveProgram?) {
        let now = Date()
        eyebrow.text = (program?.isOn(at: now) == true ? "\(LiveTVCopy.live) · " : "") + channel.numberedTitle
        titleLabel.text = program?.title ?? LiveTVCopy.noGuide
        var parts: [String] = []
        if let program {
            parts.append(LiveGuideMath.timeRange(program))
            if program.isOn(at: now) { parts.append(LiveGuideMath.remaining(program, at: now)) }
            if let code = program.episodeCode { parts.append(code) }
            if let episode = program.episodeTitle { parts.append(episode) }
        }
        if let next { parts.append("\(LiveTVCopy.upNext): \(next.title)") }
        meta.text = parts.joined(separator: "  ·  ")
        summary.text = program?.summary
        accessibilityLabel = [eyebrow.text, titleLabel.text, meta.text].compactMap { $0 }.joined(separator: ", ")
    }
}
