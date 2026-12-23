import CrucibleCore
import CrucibleDesign
import MidgarCore
@preconcurrency import UIKit

/// A person Trakt knows: their headshot, their life, and the movies and shows they are known for, each opening its own
/// Discover page and marked where it stands on the viewer's server.
final class DiscoveryPersonViewController: UICollectionViewController {
    private enum Section: Hashable {
        case header, loading, heading, movies, shows
    }

    private enum Item: Hashable {
        case header
        case loading(Int)
        case heading
        case movie(String)
        case show(String)
    }

    private let api: APIClient
    private let person: DiscoveryPerson
    private var loaded: DiscoveryPerson?
    private var isLoading = false
    private var failure: String?
    private var availability: [String: DiscoveryAvailability] = [:]
    private var dataSource: UICollectionViewDiffableDataSource<Section, Item>!
    private var coverWatch: CoverWatch?
    private var sections: [Section] = []
    private var loadTask: Task<Void, Never>?

    init(api: APIClient, person: DiscoveryPerson) {
        self.api = api
        self.person = person
        super.init(collectionViewLayout: UICollectionViewLayout())
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { loadTask?.cancel() }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = person.name
        navigationItem.largeTitleDisplayMode = .never
        collectionView.backgroundColor = Theme.Color.canvas
        collectionView.accessibilityIdentifier = "discover.person"
        collectionView.collectionViewLayout = makeLayout()
        configureDataSource()
        coverWatch = .redrawing { [weak self] in self?.dataSource }
        load()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("discover", feature: true)
    }

    // MARK: - Loading

    private func load() {
        loadTask?.cancel()
        isLoading = true
        failure = nil
        applySnapshot()
        guard person.id > 0 else {
            isLoading = false
            applySnapshot()
            return
        }
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let loaded = try await DiscoveryStore.shared.person(id: self.person.id)
                guard !Task.isCancelled else { return }
                self.loaded = loaded
                self.isLoading = false
                self.applySnapshot()
            } catch {
                guard !Task.isCancelled else { return }
                self.isLoading = false
                self.failure = error.localizedDescription
                self.applySnapshot()
                self.presentFailure(error)
            }
        }
    }

    private func presentFailure(_ error: Error) {
        guard view.window != nil else { return }
        let alert = UIAlertController(title: DiscoveryCopy.loadFailed, message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: String(localized: "Retry", comment: "Button that tries loading a person's films and shows again"), style: .default) { [weak self] _ in
            self?.load()
        })
        alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
        present(alert, animated: true)
    }

    private var credits: DiscoveryPerson { loaded ?? person }

    private func credit(_ id: String) -> DiscoveryItem? {
        let films = credits.movies.first { $0.id == id }
        let series = credits.shows.first { $0.id == id }
        return films ?? series
    }

    // MARK: - Layout

    private func makeLayout() -> UICollectionViewCompositionalLayout {
        UICollectionViewCompositionalLayout { [weak self] index, environment in
            guard let self, index < self.sections.count else { return Self.rowsSection(environment) }
            return self.layout(for: self.sections[index], environment: environment)
        }
    }

    private func layout(for section: Section, environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        switch section {
        case .header:
            return Self.rowsSection(environment, top: 0, bottom: Theme.Space.m, estimated: 340)
        case .heading:
            return Self.rowsSection(environment, top: Theme.Space.l, bottom: 0, estimated: 52)
        case .loading:
            return loadingSection(environment)
        case .movies, .shows:
            return DetailLayout.posterRail(environment)
        }
    }

    private static func rowsSection(
        _ environment: NSCollectionLayoutEnvironment,
        top: CGFloat = 0,
        bottom: CGFloat = 0,
        estimated: CGFloat = 60
    ) -> NSCollectionLayoutSection {
        let size = NSCollectionLayoutSize(widthDimension: .fractionalWidth(1), heightDimension: .estimated(estimated))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.vertical(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        var insets = Theme.sideInsets(environment, maxWidth: Theme.readableWidth)
        insets.top = top
        insets.bottom = bottom
        section.contentInsets = insets
        return section
    }

    private func loadingSection(_ environment: NSCollectionLayoutEnvironment) -> NSCollectionLayoutSection {
        let room = Theme.Room(environment)
        let width = room.posterRailWidth
        let height = DiscoveryPosterCell.size(width: width, aspect: Theme.Size.posterAspect).height
        let size = NSCollectionLayoutSize(widthDimension: .absolute(width), heightDimension: .absolute(height))
        let item = NSCollectionLayoutItem(layoutSize: size)
        let group = NSCollectionLayoutGroup.horizontal(layoutSize: size, subitems: [item])
        let section = NSCollectionLayoutSection(group: group)
        section.orthogonalScrollingBehavior = .continuous
        section.interGroupSpacing = Theme.Space.s
        section.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: room.gutter, bottom: 0, trailing: room.gutter)
        return section
    }

    // MARK: - Snapshot

    private func applySnapshot() {
        guard let dataSource else { return }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        var built: [Section] = []

        func add(_ section: Section, _ items: [Item]) {
            guard !items.isEmpty else { return }
            snapshot.appendSections([section])
            snapshot.appendItems(items, toSection: section)
            built.append(section)
        }

        add(.header, [.header])
        let movies = credits.movies
        let shows = credits.shows
        if isLoading, movies.isEmpty, shows.isEmpty, failure == nil {
            add(.loading, (0..<4).map { .loading($0) })
        } else if !movies.isEmpty || !shows.isEmpty {
            var seenMovies = Set<String>()
            var seenShows = Set<String>()
            let movieItems = movies.compactMap { entry -> Item? in
                seenMovies.insert(entry.id).inserted ? .movie(entry.id) : nil
            }
            let showItems = shows.compactMap { entry -> Item? in
                seenShows.insert(entry.id).inserted ? .show(entry.id) : nil
            }
            add(.heading, [.heading])
            add(.movies, movieItems)
            add(.shows, showItems)
        }
        sections = built
        snapshot.reconfigureItems(snapshot.itemIdentifiers)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    private func reconfigure(_ id: String) {
        guard let dataSource else { return }
        var snapshot = dataSource.snapshot()
        let items: [Item] = [.movie(id), .show(id)].filter { snapshot.indexOfItem($0) != nil }
        guard !items.isEmpty else { return }
        snapshot.reconfigureItems(items)
        dataSource.apply(snapshot, animatingDifferences: false)
    }

    // MARK: - Cells

    private func configureDataSource() {
        let header = UICollectionView.CellRegistration<UICollectionViewCell, Item> { [weak self] cell, _, _ in
            guard let self else { return }
            cell.contentConfiguration = DiscoveryPersonHeaderConfiguration(person: self.credits)
        }
        let loading = UICollectionView.CellRegistration<DiscoverySkeletonCell, Item> { _, _, _ in }
        let heading = UICollectionView.CellRegistration<UICollectionViewCell, Item> { cell, _, _ in
            cell.contentConfiguration = DiscoveryPersonHeadingConfiguration(title: DiscoveryCopy.knownFor)
        }
        let credit = UICollectionView.CellRegistration<DiscoveryPosterCell, Item> { [weak self] cell, _, item in
            guard let self else { return }
            let id: String
            switch item {
            case .movie(let value), .show(let value): id = value
            default: return
            }
            guard let entry = self.credit(id) else { return }
            let answer = self.availability[id] ?? DiscoveryAvailabilityBook.shared.cached(for: entry) ?? .unknown
            cell.configure(DiscoveryCardConfiguration(
                item: entry,
                availability: Self.cardAvailability(answer),
                width: Theme.Size.posterRailWidth,
                onQuickRequest: { [weak self] in self?.request(entry) }
            ))
        }

        dataSource = UICollectionViewDiffableDataSource(collectionView: collectionView) { collectionView, indexPath, item in
            switch item {
            case .header:
                return collectionView.dequeueConfiguredReusableCell(using: header, for: indexPath, item: item)
            case .loading:
                return collectionView.dequeueConfiguredReusableCell(using: loading, for: indexPath, item: item)
            case .heading:
                return collectionView.dequeueConfiguredReusableCell(using: heading, for: indexPath, item: item)
            case .movie, .show:
                return collectionView.dequeueConfiguredReusableCell(using: credit, for: indexPath, item: item)
            }
        }

        let sectionHeader = UICollectionView.SupplementaryRegistration<UICollectionViewCell>(elementKind: UICollectionView.elementKindSectionHeader) { [weak self] cell, _, indexPath in
            var configuration = SectionHeaderConfiguration()
            configuration.title = self?.headerTitle(at: indexPath.section) ?? ""
            cell.contentConfiguration = configuration
        }
        dataSource.supplementaryViewProvider = { collectionView, _, indexPath in
            collectionView.dequeueConfiguredReusableSupplementary(using: sectionHeader, for: indexPath)
        }
    }

    private func headerTitle(at index: Int) -> String {
        guard sections.indices.contains(index) else { return "" }
        switch sections[index] {
        case .movies: return DiscoveryCopy.movies
        case .shows: return DiscoveryCopy.shows
        default: return ""
        }
    }

    private func request(_ entry: DiscoveryItem) {
        DiscoveryActions.request(entry, api: api, from: self) { [weak self] in
            guard let self else { return }
            self.availability[entry.id] = nil
            self.reconfigure(entry.id)
            self.loadAvailability(entry.id)
        }
    }

    /// A card's badge says nothing while nobody has asked: Seerr's "Not Requested" is the absence of a state, not a state.
    private static func cardAvailability(_ availability: DiscoveryAvailability) -> DiscoveryAvailability {
        if case .inSeerr(.notRequested) = availability { return .notAvailable }
        return availability
    }

    // MARK: - Selection

    override func collectionView(_ collectionView: UICollectionView, shouldSelectItemAt indexPath: IndexPath) -> Bool {
        switch dataSource.itemIdentifier(for: indexPath) {
        case .movie, .show: return true
        default: return false
        }
    }

    override func collectionView(_ collectionView: UICollectionView, didSelectItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        collectionView.deselectItem(at: indexPath, animated: true)
        switch item {
        case .movie(let id), .show(let id):
            guard let entry = credit(id) else { return }
            Haptics.selection()
            DiscoveryActions.open(entry, api: api, from: self)
        default:
            break
        }
    }

    override func collectionView(_ collectionView: UICollectionView, willDisplay cell: UICollectionViewCell, forItemAt indexPath: IndexPath) {
        guard let item = dataSource.itemIdentifier(for: indexPath) else { return }
        let id: String
        switch item {
        case .movie(let value), .show(let value): id = value
        default: return
        }
        loadAvailability(id)
    }

    private func loadAvailability(_ id: String) {
        guard availability[id] == nil, let entry = credit(id),
              DiscoveryAvailabilityBook.shared.cached(for: entry) == nil else { return }
        availability[id] = .unknown
        Task { [weak self] in
            guard let self else { return }
            let answer = await DiscoveryAvailabilityBook.shared.availability(for: entry, api: self.api)
            guard answer != .unknown else { return }
            self.availability[id] = answer
            self.reconfigure(id)
        }
    }
}

// MARK: - Header and heading

/// A person's headshot, their name, when and where they were born, and their life.
struct DiscoveryPersonHeaderConfiguration: UIContentConfiguration {
    var person: DiscoveryPerson

    func makeContentView() -> UIView & UIContentView {
        DiscoveryPersonHeaderContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryPersonHeaderConfiguration {
        self
    }
}

final class DiscoveryPersonHeaderContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let headshot = UIImageView()
    private let placeholder = UIImageView()
    private let nameLabel = UILabel()
    private let bornLabel = UILabel()
    private let biographyEyebrow = UILabel()
    private let biographyLabel = UILabel()
    private let topRow = UIStackView()
    private let stack = UIStackView()
    private var imageTask: Task<Void, Never>?
    private var currentURL: URL?

    init(configuration: DiscoveryPersonHeaderConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()

        headshot.contentMode = .scaleAspectFill
        headshot.clipsToBounds = true
        headshot.layer.cornerRadius = Theme.Radius.m
        headshot.layer.cornerCurve = .continuous
        headshot.layer.borderWidth = 1
        headshot.layer.borderColor = Theme.Color.artHairline.cgColor
        headshot.backgroundColor = Theme.Color.surfaceRaised
        headshot.translatesAutoresizingMaskIntoConstraints = false

        placeholder.image = UIImage(systemName: "person.fill")
        placeholder.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 30, weight: .light)
        placeholder.tintColor = Theme.Color.labelTertiary
        placeholder.contentMode = .center
        placeholder.translatesAutoresizingMaskIntoConstraints = false

        nameLabel.font = Theme.Font.scaled(.title1, 28, .bold, maximum: 42)
        nameLabel.adjustsFontForContentSizeCategory = true
        nameLabel.textColor = Theme.Color.label
        nameLabel.numberOfLines = 2
        nameLabel.accessibilityTraits = .header

        bornLabel.font = Theme.Font.subheadline
        bornLabel.adjustsFontForContentSizeCategory = true
        bornLabel.textColor = Theme.Color.labelSecondary
        bornLabel.numberOfLines = 0

        biographyEyebrow.font = DiscoveryType.eyebrow
        biographyEyebrow.adjustsFontForContentSizeCategory = true
        biographyEyebrow.textColor = Theme.Color.labelTertiary
        biographyEyebrow.text = DiscoveryCopy.biography.uppercased()

        biographyLabel.font = Theme.Font.body
        biographyLabel.adjustsFontForContentSizeCategory = true
        biographyLabel.textColor = Theme.Color.labelSecondary
        biographyLabel.numberOfLines = 0

        let names = UIStackView(arrangedSubviews: [nameLabel, bornLabel])
        names.axis = .vertical
        names.spacing = Theme.Space.xs
        names.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        topRow.axis = .horizontal
        topRow.alignment = .top
        topRow.spacing = Theme.Space.m
        topRow.addArrangedSubview(headshot)
        topRow.addArrangedSubview(names)

        stack.axis = .vertical
        stack.alignment = .fill
        stack.spacing = Theme.Space.m
        stack.addArrangedSubview(topRow)
        stack.addArrangedSubview(biographyEyebrow)
        stack.addArrangedSubview(biographyLabel)
        stack.setCustomSpacing(Theme.Space.xs, after: biographyEyebrow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        headshot.addSubview(placeholder)

        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.s),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.s),
            headshot.widthAnchor.constraint(equalToConstant: 108),
            headshot.heightAnchor.constraint(equalToConstant: 162),
            placeholder.centerXAnchor.constraint(equalTo: headshot.centerXAnchor),
            placeholder.centerYAnchor.constraint(equalTo: headshot.centerYAnchor),
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DiscoveryPersonHeaderContentView, _: UITraitCollection) in
            view.updateLayout()
        }
        updateLayout()
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit { imageTask?.cancel() }

    private func updateLayout() {
        let large = traitCollection.preferredContentSizeCategory.isAccessibilityCategory
        topRow.axis = large ? .vertical : .horizontal
    }

    private func apply() {
        guard let configuration = configuration as? DiscoveryPersonHeaderConfiguration else { return }
        let person = configuration.person
        nameLabel.text = person.name
        bornLabel.text = Self.bornLine(person)
        bornLabel.isHidden = bornLabel.text == nil
        biographyLabel.text = person.biography
        biographyLabel.isHidden = (person.biography ?? "").isEmpty
        biographyEyebrow.isHidden = (person.biography ?? "").isEmpty
        loadHeadshot(person.headshotURL)
    }

    private func loadHeadshot(_ url: URL?) {
        guard url != currentURL else { return }
        currentURL = url
        imageTask?.cancel()
        headshot.image = nil
        placeholder.isHidden = false
        guard let url else { return }
        imageTask = Task { [weak self] in
            let image = await RemoteImageLoader.shared.image(at: url)
            guard !Task.isCancelled, let self, let image else { return }
            self.placeholder.isHidden = true
            self.headshot.image = image
        }
    }

    private static func bornLine(_ person: DiscoveryPerson) -> String? {
        var parts: [String] = []
        if let birthday = person.birthday {
            parts.append("\(DiscoveryCopy.born) \(birthday.formatted(date: .long, time: .omitted))")
        }
        if let birthplace = person.birthplace, !birthplace.isEmpty {
            parts.append("\(DiscoveryCopy.birthplace) \(birthplace)")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

/// The heading over a person's films and shows.
struct DiscoveryPersonHeadingConfiguration: UIContentConfiguration {
    var title: String

    func makeContentView() -> UIView & UIContentView {
        DiscoveryPersonHeadingContentView(configuration: self)
    }

    func updated(for state: UIConfigurationState) -> DiscoveryPersonHeadingConfiguration {
        self
    }
}

final class DiscoveryPersonHeadingContentView: UIView, UIContentView {
    var configuration: UIContentConfiguration {
        didSet { apply() }
    }

    private let label = UILabel()

    init(configuration: DiscoveryPersonHeadingConfiguration) {
        self.configuration = configuration
        super.init(frame: .zero)
        preferContentHeight()
        label.font = Theme.Font.title2
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.label
        label.numberOfLines = 0
        label.accessibilityTraits = .header
        label.translatesAutoresizingMaskIntoConstraints = false
        addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: topAnchor),
            label.leadingAnchor.constraint(equalTo: leadingAnchor),
            label.trailingAnchor.constraint(equalTo: trailingAnchor),
            label.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        apply()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private func apply() {
        guard let configuration = configuration as? DiscoveryPersonHeadingConfiguration else { return }
        label.text = configuration.title
    }
}
