import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Pack for a Trip: one choice of how long the viewer will be offline, the titles that fill it in the order they would watch
/// them, and one button that downloads the lot. A title swiped out is replaced by the next in line, a smaller quality packs
/// more into the same space, and what the pack downloads deletes itself once watched unless the viewer turns that off.
@MainActor
final class TripPackViewController: UICollectionViewController {
    private enum Section: Hashable {
        case length
        case summary
        case picks
    }

    private enum Row: Hashable {
        case length
        case summary
        case deleteWhenWatched
        case pick(String)
    }

    private enum Phase {
        case loading
        case ready
        case failed
    }

    private static let lengthKey = "tripPackLength"

    private let api: APIClient
    private var phase = Phase.loading
    private var candidates = TripPack.Candidates()
    private var plan = TripPack.Plan()
    private var length = TripPackViewController.savedLength
    private var quality = Preferences.downloadQuality
    private var leftOut: Set<String> = []
    private var deletesWhenWatched = true
    private var storage = StorageSnapshot()
    private var loadTask: Task<Void, Never>?
    private var dataSource: UICollectionViewDiffableDataSource<Section, Row>!
    private var coverWatch: CoverWatch?
    private let footer = UIView()
    private let packButton = ThemeButton.primary(title: "")
    private lazy var packFootItem: UIBarButtonItem = {
        let item = VerticalBar.item(title: TripPackCopy.title, symbol: "suitcase.rolling") { [weak self] in self?.pack() }
        item.accessibilityIdentifier = "trip.pack.foot"
        return item
    }()
    private lazy var qualityItem = UIBarButtonItem(title: quality.shortLabel, image: nil, primaryAction: nil, menu: qualityMenu())

    init(api: APIClient) {
        self.api = api
        super.init(collectionViewLayout: UICollectionViewLayout())
        collectionView.collectionViewLayout = UICollectionViewCompositionalLayout { [weak self] index, environment in
            var list = Theme.groupedListConfiguration()
            let sections = self?.dataSource?.snapshot().sectionIdentifiers ?? []
            list.headerMode = sections.indices.contains(index) && sections[index] == .picks ? .supplementary : .none
            list.headerTopPadding = 0
            list.separatorConfiguration.color = Theme.Color.separator
            list.trailingSwipeActionsConfigurationProvider = { [weak self] indexPath in self?.swipeActions(at: indexPath) }
            let section = NSCollectionLayoutSection.list(using: list, layoutEnvironment: environment)
            Theme.centerReadable(section, environment)
            return section
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    /// Wraps the screen for presenting: a sheet with a grabber that keeps its height wherever the window goes.
    static func sheet(api: APIClient) -> UINavigationController {
        let navigation = UINavigationController(rootViewController: TripPackViewController(api: api))
        navigation.modalPresentationStyle = .formSheet
        navigation.preferredContentSize = DemoSheetViewController.largeWindowSize
        if let sheet = navigation.sheetPresentationController {
            sheet.detents = [.large()]
            sheet.prefersGrabberVisible = true
        }
        return navigation
    }

    private static var savedLength: TripPack.Length {
        TripPack.Length(rawValue: UserDefaults.standard.integer(forKey: lengthKey)) ?? .six
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = TripPackCopy.title
        view.backgroundColor = Theme.Color.canvas
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "trip.list"
        navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction: UIAction { [weak self] _ in
            self?.dismiss(animated: true)
        })
        qualityItem.accessibilityIdentifier = "trip.quality"
        qualityItem.accessibilityLabel = String(localized: "Quality \(quality.shortLabel)", comment: "Pack for a Trip's quality menu, read aloud")
        navigationItem.rightBarButtonItem = qualityItem
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        buildFooter()
        VerticalBar.observe(self) { (controller: TripPackViewController) in controller.updateBarChrome() }
        updateBarChrome()
        render()
        load()
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        let covered = footer.isHidden ? 0 : max(0, footer.bounds.height - view.safeAreaInsets.bottom)
        if collectionView.contentInset.bottom != covered {
            collectionView.contentInset.bottom = covered
            collectionView.verticalScrollIndicatorInsets.bottom = covered
        }
    }

    // MARK: - Loading

    private func load() {
        phase = .loading
        render()
        let excluded = LibraryVisibility.excluded
        loadTask?.cancel()
        loadTask = Task { [weak self, api] in
            async let storage = StorageSnapshot.capture()
            do {
                let candidates = try await TripPack.candidates(api: api, excluded: excluded)
                let captured = await storage
                guard !Task.isCancelled, let self else { return }
                self.candidates = candidates
                self.storage = captured
                phase = .ready
                replan()
            } catch {
                _ = await storage
                guard !Task.isCancelled, let self else { return }
                MidgarLog.error("Pack for a Trip could not load: \(error.localizedDescription)", category: .networking)
                phase = .failed
                render()
            }
        }
    }

    private func replan() {
        let kept = DownloadManager.shared.items.filter { $0.state != .failed }
        let inDownloads = Set(kept.map(\.ratingKey))
        plan = TripPack.plan(candidates, length: length, quality: quality, freeBytes: freeBytes(after: kept), inDownloads: inDownloads, leftOut: leftOut)
        MidgarLog.info(
            "Pack for a Trip: \(plan.picks.count) titles, \(Int(plan.seconds / 60)) min, \(plan.downloadBytes / 1_000_000) MB for \(length.rawValue) h",
            category: .ui
        )
        render()
    }

    /// The device's free space less what downloads already queued will still write, so a pack never counts on room they take.
    private func freeBytes(after downloads: [DownloadItem]) -> Int64 {
        let pending = downloads.filter { $0.state != .completed }.reduce(Int64(0)) { sum, item in
            sum + max(0, (item.totalBytes > 0 ? item.totalBytes : item.estimatedBytes) - item.downloadedBytes)
        }
        return max(0, storage.freeBytes - pending)
    }

    // MARK: - Choices

    private func choose(_ length: TripPack.Length) {
        guard length != self.length else { return }
        self.length = length
        UserDefaults.standard.set(length.rawValue, forKey: Self.lengthKey)
        leftOut.removeAll()
        replan()
    }

    private func qualityMenu() -> UIMenu {
        UIMenu(title: String(localized: "Download Quality"), options: .singleSelection, children: DownloadQuality.allCases.map { option in
            UIAction(title: option.title, subtitle: option.detail, state: option == quality ? .on : .off) { [weak self] _ in
                self?.choose(option)
            }
        })
    }

    private func choose(_ quality: DownloadQuality) {
        guard quality != self.quality else { return }
        self.quality = quality
        qualityItem.title = quality.shortLabel
        qualityItem.accessibilityLabel = String(localized: "Quality \(quality.shortLabel)", comment: "Pack for a Trip's quality menu, read aloud")
        qualityItem.menu = qualityMenu()
        replan()
    }

    private func leaveOut(_ id: String) {
        leftOut.insert(id)
        Haptics.light()
        replan()
    }

    private func pack() {
        let titles = plan.toDownload
        guard !titles.isEmpty else {
            dismiss(animated: true)
            return
        }
        let keys = titles.map(\.id)
        let deletes = deletesWhenWatched
        let hours = length.rawValue
        DownloadManager.shared.requestDownloads(titles, quality: quality) { [weak self] added in
            guard let added else { return }
            if deletes { DownloadManager.shared.deleteWhenWatched(keys) }
            MidgarLog.notice("Pack for a Trip queued \(added) titles for \(hours) h", category: .persistence)
            Haptics.success()
            self?.dismiss(animated: true)
        }
    }

    #if DEBUG
    /// For `PhoneDebugWalk` on a real device, where nothing can tap a chip.
    func debugChoose(_ length: TripPack.Length) { choose(length) }

    /// For `PhoneDebugWalk`: presses Pack.
    func debugPack() { pack() }
    #endif

    // MARK: - Chrome

    private func buildFooter() {
        footer.backgroundColor = Theme.Color.canvas
        footer.translatesAutoresizingMaskIntoConstraints = false
        packButton.translatesAutoresizingMaskIntoConstraints = false
        packButton.accessibilityIdentifier = "trip.pack"
        packButton.addAction(UIAction { [weak self] _ in self?.pack() }, for: .primaryActionTriggered)
        footer.addSubview(packButton)
        view.addSubview(footer)
        NSLayoutConstraint.activate([
            footer.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            footer.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            footer.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            packButton.topAnchor.constraint(equalTo: footer.topAnchor, constant: Theme.Space.s),
            packButton.centerXAnchor.constraint(equalTo: view.safeAreaLayoutGuide.centerXAnchor),
            packButton.widthAnchor.constraint(lessThanOrEqualToConstant: 440),
            packButton.leadingAnchor.constraint(greaterThanOrEqualTo: view.safeAreaLayoutGuide.leadingAnchor, constant: Theme.Space.m),
            packButton.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -Theme.Space.s),
        ])
        let fill = packButton.widthAnchor.constraint(equalTo: view.safeAreaLayoutGuide.widthAnchor, constant: -2 * Theme.Space.m)
        fill.priority = .defaultHigh
        fill.isActive = true
    }

    /// With a vertical bar the pack button moves to the bar's foot, where the thumb rests, and the footer steps aside.
    private func updateBarChrome() {
        let vertical = VerticalBar.isPresent(in: traitCollection)
        VerticalBar.show(vertical ? [.flexibleSpace(), packFootItem] : nil, on: self)
        footer.isHidden = vertical || phase != .ready || plan.picks.isEmpty
        view.setNeedsLayout()
    }

    private func updatePackButton() {
        let count = plan.toDownload.count
        var config = ThemeButton.primaryConfiguration(title: TripPackCopy.pack(plan), symbol: count > 0 ? "arrow.down.circle.fill" : "checkmark.circle.fill")
        if count > 0 { config.subtitle = Formatters.fileSize(plan.downloadBytes) }
        config.subtitleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = Theme.Font.footnote
            return outgoing
        }
        config.titleAlignment = .center
        packButton.configuration = config
        packButton.isEnabled = count > 0
        packFootItem.isEnabled = count > 0
        packFootItem.title = TripPackCopy.pack(plan)
    }

    // MARK: - Content

    private func render() {
        switch phase {
        case .loading:
            var config = UIContentUnavailableConfiguration.loading()
            config.text = TripPackCopy.loading
            contentUnavailableConfiguration = config
        case .failed:
            var config = UIContentUnavailableConfiguration.empty()
            config.image = UIImage(systemName: "wifi.exclamationmark")
            config.text = TripPackCopy.failed
            config.textProperties.font = Theme.Font.body
            var button = UIButton.Configuration.plain()
            button.title = TripPackCopy.tryAgain
            config.button = button
            config.buttonProperties.primaryAction = UIAction { [weak self] _ in self?.load() }
            contentUnavailableConfiguration = config
        case .ready where candidates.isEmpty:
            var config = UIContentUnavailableConfiguration.empty()
            config.image = UIImage(systemName: "suitcase.rolling")
            config.imageProperties.tintColor = Theme.Color.accentText
            config.text = TripPackCopy.emptyTitle
            config.secondaryText = TripPackCopy.emptyDetail
            contentUnavailableConfiguration = config
        case .ready:
            contentUnavailableConfiguration = nil
        }
        applySnapshot()
        updatePackButton()
        updateBarChrome()
    }

    private func applySnapshot() {
        var snapshot = NSDiffableDataSourceSnapshot<Section, Row>()
        if phase == .ready, !candidates.isEmpty {
            snapshot.appendSections([.length, .summary])
            snapshot.appendItems([.length], toSection: .length)
            snapshot.appendItems([.summary] + (plan.toDownload.isEmpty ? [] : [.deleteWhenWatched]), toSection: .summary)
            if !plan.picks.isEmpty {
                snapshot.appendSections([.picks])
                snapshot.appendItems(plan.picks.map { .pick($0.id) }, toSection: .picks)
            }
        }
        let shown = Set(dataSource.snapshot().itemIdentifiers)
        snapshot.reconfigureItems(snapshot.itemIdentifiers.filter(shown.contains))
        dataSource.apply(snapshot, animatingDifferences: view.window != nil)
    }

    /// The raised surface every row of the sheet sits on, as Downloads' rows do.
    private static func surface(_ cell: UICollectionViewListCell) {
        cell.configurationUpdateHandler = { cell, state in
            var background = UIBackgroundConfiguration.listGroupedCell().updated(for: state)
            background.cornerRadius = 20
            background.backgroundColor = Theme.Color.surface
            cell.backgroundConfiguration = background
        }
    }

    private func configureDataSource() {
        let lengthCell = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = TripLengthConfiguration(selected: length) { [weak self] in self?.choose($0) }
            cell.backgroundConfiguration = .clear()
        }
        let summaryCell = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            var config = UIListContentConfiguration.subtitleCell()
            config.text = TripPackCopy.toWatch(plan.seconds)
            config.textProperties.font = Theme.Font.title2
            config.textProperties.color = Theme.Color.label
            config.secondaryText = [TripPackCopy.summary(plan, freeBytes: storage.freeBytes), TripPackCopy.shortfall(plan, quality: quality)]
                .compactMap { $0 }
                .joined(separator: "\n")
            config.secondaryTextProperties.font = Theme.Font.subheadline
            config.secondaryTextProperties.color = Theme.Color.labelSecondary
            config.textToSecondaryTextVerticalPadding = Theme.Space.xxs
            cell.contentConfiguration = config
            cell.accessibilityIdentifier = "trip.summary"
            Self.surface(cell)
        }
        let deleteCell = UICollectionView.CellRegistration<UICollectionViewListCell, Row> { [weak self] cell, _, _ in
            guard let self else { return }
            var config = UIListContentConfiguration.subtitleCell()
            config.text = TripPackCopy.deleteWhenWatched
            config.secondaryText = TripPackCopy.deleteWhenWatchedDetail
            config.secondaryTextProperties.color = Theme.Color.labelSecondary
            cell.contentConfiguration = config
            let toggle = UISwitch()
            toggle.isOn = deletesWhenWatched
            toggle.onTintColor = Theme.Color.accent
            toggle.accessibilityIdentifier = "trip.delete"
            toggle.addAction(UIAction { [weak self, weak toggle] _ in self?.deletesWhenWatched = toggle?.isOn ?? true }, for: .valueChanged)
            cell.accessories = [.customView(configuration: .init(customView: toggle, placement: .trailing()))]
            Self.surface(cell)
        }
        let pickCell = UICollectionView.CellRegistration<TripPickCell, Row> { [weak self] cell, _, row in
            guard case .pick(let id) = row, let pick = self?.plan.picks.first(where: { $0.id == id }) else { return }
            cell.show(pick) { [weak self] in self?.leaveOut(id) }
            Self.surface(cell)
        }
        let header = UICollectionView.SupplementaryRegistration<UICollectionViewListCell>(elementKind: UICollectionView.elementKindSectionHeader) { cell, _, _ in
            cell.contentConfiguration = SectionHeaderConfiguration(title: String(localized: "In the Pack", comment: "Pack for a Trip's list of titles"))
            cell.backgroundConfiguration = .clear()
        }
        dataSource = UICollectionViewDiffableDataSource<Section, Row>(collectionView: collectionView) { collectionView, indexPath, row in
            switch row {
            case .length: collectionView.dequeueConfiguredReusableCell(using: lengthCell, for: indexPath, item: row)
            case .summary: collectionView.dequeueConfiguredReusableCell(using: summaryCell, for: indexPath, item: row)
            case .deleteWhenWatched: collectionView.dequeueConfiguredReusableCell(using: deleteCell, for: indexPath, item: row)
            case .pick: collectionView.dequeueConfiguredReusableCell(using: pickCell, for: indexPath, item: row)
            }
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: header, for: indexPath)
        }
    }

    private func swipeActions(at indexPath: IndexPath) -> UISwipeActionsConfiguration? {
        guard case .pick(let id) = dataSource.itemIdentifier(for: indexPath) else { return nil }
        let action = UIContextualAction(style: .destructive, title: TripPackCopy.leaveOut) { [weak self] _, _, done in
            self?.leaveOut(id)
            done(true)
        }
        action.image = UIImage(systemName: "minus.circle")
        return UISwipeActionsConfiguration(actions: [action])
    }

    override func collectionView(_ collectionView: UICollectionView, shouldHighlightItemAt indexPath: IndexPath) -> Bool { false }
}

/// A title in the pack: its poster, the show or film's name and why it is there, with Leave Out as its swipe and, for
/// VoiceOver, as its action.
final class TripPickCell: UICollectionViewListCell {
    private static let posterSize = CGSize(width: 40, height: 60)
    private var posterPath: String?
    private var imageTask: Task<Void, Never>?

    func show(_ pick: TripPack.Pick, onLeaveOut: @escaping () -> Void) {
        var config = UIListContentConfiguration.subtitleCell()
        config.text = TripPackCopy.title(pick)
        config.textProperties.font = Theme.Font.headline
        config.textProperties.numberOfLines = 1
        config.secondaryText = pick.item.mediaType == "episode" ? "\(pick.item.visibleTitle)\n\(TripPackCopy.detail(pick))" : TripPackCopy.detail(pick)
        config.secondaryTextProperties.color = Theme.Color.labelSecondary
        config.secondaryTextProperties.font = Theme.Font.subheadline
        config.imageProperties.reservedLayoutSize = Self.posterSize
        config.imageProperties.maximumSize = Self.posterSize
        config.imageProperties.cornerRadius = Theme.Radius.xs
        config.image = posterPath == path(of: pick) ? (contentConfiguration as? UIListContentConfiguration)?.image : nil
        contentConfiguration = config
        accessibilityIdentifier = "trip.pick.\(pick.id)"
        isAccessibilityElement = true
        accessibilityLabel = TripPackCopy.spoken(pick)
        accessories = pick.isInDownloads ? [.customView(configuration: Self.inDownloadsMark())] : []
        accessibilityCustomActions = [UIAccessibilityCustomAction(name: TripPackCopy.leaveOut) { _ in
            onLeaveOut()
            return true
        }]
        loadPoster(path(of: pick))
    }

    private func path(of pick: TripPack.Pick) -> String? {
        pick.item.mediaType == "episode" ? (pick.item.grandparentThumb ?? pick.item.posterPath) : pick.item.posterPath
    }

    private static func inDownloadsMark() -> UICellAccessory.CustomViewConfiguration {
        let mark = UIImageView(image: UIImage(systemName: "checkmark.circle.fill"))
        mark.tintColor = Theme.Color.accentText
        return .init(customView: mark, placement: .trailing())
    }

    private func loadPoster(_ path: String?) {
        guard path != posterPath else { return }
        posterPath = path
        imageTask?.cancel()
        guard let path else { return }
        imageTask = Task { [weak self] in
            let image = await ImageLoader.shared.loadImage(path: path, width: Int(Self.posterSize.width * 3))
            guard !Task.isCancelled, let self, posterPath == path, var config = contentConfiguration as? UIListContentConfiguration else { return }
            config.image = image
            contentConfiguration = config
        }
    }

    override func prepareForReuse() {
        super.prepareForReuse()
        imageTask?.cancel()
        posterPath = nil
    }
}

/// How long the viewer will be offline: the question over one chip per length, in a row of equal chips that stacks at the
/// accessibility text sizes.
struct TripLengthConfiguration: UIContentConfiguration {
    var selected: TripPack.Length
    var onSelect: (TripPack.Length) -> Void

    func makeContentView() -> UIView & UIContentView { TripLengthView(configuration: self) }
    func updated(for state: UIConfigurationState) -> TripLengthConfiguration { self }
}

final class TripLengthView: UIView, UIContentView {
    private let questionLabel = UILabel()
    private let chipRow = UIStackView()
    private var chips: [TripPack.Length: UIButton] = [:]
    private var current: TripLengthConfiguration

    var configuration: UIContentConfiguration {
        get { current }
        set {
            guard let newValue = newValue as? TripLengthConfiguration else { return }
            current = newValue
            apply()
        }
    }

    init(configuration: TripLengthConfiguration) {
        current = configuration
        super.init(frame: .zero)
        questionLabel.text = TripPackCopy.question
        questionLabel.font = Theme.Font.headline
        questionLabel.textColor = Theme.Color.label
        questionLabel.adjustsFontForContentSizeCategory = true
        questionLabel.numberOfLines = 0
        questionLabel.accessibilityTraits = .header
        chipRow.distribution = .fillEqually
        chipRow.spacing = Theme.Space.xs
        for length in TripPack.Length.allCases {
            let chip = UIButton(configuration: .plain())
            chip.isPointerInteractionEnabled = true
            chip.accessibilityIdentifier = "trip.length.\(length.rawValue)"
            chip.heightAnchor.constraint(greaterThanOrEqualToConstant: 36).isActive = true
            chip.addAction(UIAction { [weak self] _ in
                Haptics.selection()
                self?.current.onSelect(length)
            }, for: .primaryActionTriggered)
            chips[length] = chip
            chipRow.addArrangedSubview(chip)
        }
        let stack = UIStackView(arrangedSubviews: [questionLabel, chipRow])
        stack.axis = .vertical
        stack.spacing = Theme.Space.s
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: layoutMarginsGuide.topAnchor),
            stack.leadingAnchor.constraint(equalTo: layoutMarginsGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: layoutMarginsGuide.trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: layoutMarginsGuide.bottomAnchor),
        ])
        directionalLayoutMargins = NSDirectionalEdgeInsets(top: Theme.Space.xs, leading: Theme.Space.xxs, bottom: Theme.Space.xs, trailing: Theme.Space.xxs)
        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: TripLengthView, _) in view.fitTextSize() }
        fitTextSize()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func fitTextSize() {
        chipRow.axis = traitCollection.preferredContentSizeCategory.isAccessibilityCategory ? .vertical : .horizontal
    }

    private func apply() {
        for (length, chip) in chips {
            let isSelected = length == current.selected
            var config = FilterChipsView.chipConfiguration(title: TripPackCopy.length(length), isSelected: isSelected)
            config.titleLineBreakMode = .byTruncatingTail
            chip.configuration = config
            chip.titleLabel?.adjustsFontSizeToFitWidth = true
            chip.titleLabel?.minimumScaleFactor = 0.75
            chip.accessibilityTraits = isSelected ? [.button, .selected] : .button
        }
    }
}
