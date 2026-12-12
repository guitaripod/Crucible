import CrucibleCore
import CrucibleDesign
@preconcurrency import UIKit

/// The Movies, Shows and Both chips above search results, drawn in Trakt's red with the app's chip look.
final class DiscoveryScopeChipsView: UIView {
    var onSelect: ((DiscoverySearchScope) -> Void)?

    private let scrollView = UIScrollView()
    private let stack = UIStackView()
    private var buttons: [DiscoverySearchScope: UIButton] = [:]
    private var selectedScope: DiscoverySearchScope = .both

    override init(frame: CGRect) {
        super.init(frame: frame)
        setupViews()
        installButtons()
        applySelection()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func select(_ scope: DiscoverySearchScope) {
        selectedScope = scope
        applySelection()
    }

    /// Keeps the first and last chip short of the system's side bar, as the app's filter rows do.
    override func layoutSubviews() {
        super.layoutSubviews()
        let bar = Theme.barInsets(of: self)
        scrollView.contentInset = UIEdgeInsets(
            top: 0,
            left: Theme.Space.m + bar.leading,
            bottom: 0,
            right: Theme.Space.m + bar.trailing
        )
    }

    private func setupViews() {
        scrollView.showsHorizontalScrollIndicator = false
        scrollView.alwaysBounceHorizontal = true
        scrollView.contentInset = UIEdgeInsets(top: 0, left: Theme.Space.m, bottom: 0, right: Theme.Space.m)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        addSubview(scrollView)

        stack.axis = .horizontal
        stack.spacing = Theme.Space.xs
        stack.alignment = .center
        stack.translatesAutoresizingMaskIntoConstraints = false
        scrollView.addSubview(stack)

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: bottomAnchor),
            stack.topAnchor.constraint(equalTo: scrollView.contentLayoutGuide.topAnchor),
            stack.bottomAnchor.constraint(equalTo: scrollView.contentLayoutGuide.bottomAnchor),
            stack.leadingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: scrollView.contentLayoutGuide.trailingAnchor),
            stack.heightAnchor.constraint(equalTo: scrollView.frameLayoutGuide.heightAnchor),
            heightAnchor.constraint(equalToConstant: FilterChipsView.height),
        ])

        registerForTraitChanges([UITraitPreferredContentSizeCategory.self]) { (view: DiscoveryScopeChipsView, _: UITraitCollection) in
            view.applySelection()
        }
    }

    private func installButtons() {
        for scope in DiscoverySearchScope.allCases {
            let button = UIButton(configuration: .plain())
            button.isPointerInteractionEnabled = true
            button.accessibilityIdentifier = scope.accessibilityIdentifier
            button.addAction(UIAction { [weak self] _ in
                Haptics.selection()
                self?.selectedScope = scope
                self?.applySelection()
                self?.onSelect?(scope)
            }, for: .primaryActionTriggered)
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: FilterChipsView.height).isActive = true
            buttons[scope] = button
            stack.addArrangedSubview(button)
        }
    }

    private func applySelection() {
        for (scope, button) in buttons {
            button.configuration = FilterChipsView.chipConfiguration(
                title: scope.title,
                isSelected: scope == selectedScope,
                tint: DiscoveryPalette.accent
            )
            button.accessibilityTraits = scope == selectedScope ? [.button, .selected] : .button
        }
    }
}

/// The hint above the trending rail, in the app's running text.
final class DiscoverySearchHintCell: UICollectionViewCell {
    private let label = UILabel()

    override init(frame: CGRect) {
        super.init(frame: frame)
        label.font = DiscoveryType.body
        label.adjustsFontForContentSizeCategory = true
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = 0
        label.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(label)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
            label.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            label.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            label.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func configure(_ text: String) {
        label.text = text
    }
}

/// One recent search as a tappable capsule.
final class DiscoveryRecentChipCell: UICollectionViewCell {
    private let button = UIButton(configuration: .plain())
    private var onTap: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        button.isPointerInteractionEnabled = true
        button.translatesAutoresizingMaskIntoConstraints = false
        button.addAction(UIAction { [weak self] _ in
            Haptics.selection()
            self?.onTap?()
        }, for: .primaryActionTriggered)
        contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: contentView.topAnchor),
            button.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            button.heightAnchor.constraint(greaterThanOrEqualToConstant: FilterChipsView.height),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        onTap = nil
    }

    func configure(title: String, onTap: @escaping () -> Void) {
        self.onTap = onTap
        button.configuration = FilterChipsView.chipConfiguration(title: title, isSelected: false)
        button.accessibilityLabel = title
    }
}

/// The name of a section of the empty search state, with the way to clear the recent searches.
final class DiscoverySearchSectionHeaderView: UICollectionReusableView {
    private let titleLabel = UILabel()
    private let actionButton = UIButton(configuration: .plain())
    private var onAction: (() -> Void)?

    override init(frame: CGRect) {
        super.init(frame: frame)
        titleLabel.font = DiscoveryType.shelfTitle
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.textColor = Theme.Color.label
        titleLabel.numberOfLines = 1
        titleLabel.accessibilityTraits = .header
        titleLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

        actionButton.setContentHuggingPriority(.required, for: .horizontal)
        actionButton.setContentCompressionResistancePriority(.required, for: .horizontal)
        actionButton.isPointerInteractionEnabled = true
        actionButton.isHidden = true
        actionButton.heightAnchor.constraint(greaterThanOrEqualToConstant: Theme.Size.minTarget).isActive = true
        actionButton.addAction(UIAction { [weak self] _ in
            Haptics.light()
            self?.onAction?()
        }, for: .primaryActionTriggered)

        let row = UIStackView(arrangedSubviews: [titleLabel, actionButton])
        row.axis = .horizontal
        row.alignment = .center
        row.spacing = 8
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([
            row.topAnchor.constraint(equalTo: topAnchor, constant: 8),
            row.leadingAnchor.constraint(equalTo: leadingAnchor),
            row.trailingAnchor.constraint(equalTo: trailingAnchor),
            row.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -4),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override func prepareForReuse() {
        super.prepareForReuse()
        onAction = nil
        titleLabel.text = nil
        actionButton.isHidden = true
        actionButton.configuration = nil
    }

    func configure(title: String, actionTitle: String?, onAction: (() -> Void)?) {
        titleLabel.text = title
        self.onAction = onAction
        guard let actionTitle, !actionTitle.isEmpty else {
            actionButton.isHidden = true
            actionButton.configuration = nil
            return
        }
        actionButton.isHidden = false
        var config = UIButton.Configuration.plain()
        config.title = actionTitle
        config.baseForegroundColor = DiscoveryPalette.accentText
        config.contentInsets = NSDirectionalEdgeInsets(top: 11, leading: 8, bottom: 11, trailing: 0)
        config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
            var outgoing = incoming
            outgoing.font = DiscoveryType.cardTitle
            return outgoing
        }
        actionButton.configuration = config
        actionButton.accessibilityLabel = "\(actionTitle) \(title)"
    }
}

/// Where a card stands for the viewer's server, resolved a few titles at a time and kept for the screen's lifetime.
@MainActor
final class DiscoveryCardAvailabilityLoader {
    static let concurrentLookups = 4

    var onResolved: ((DiscoveryItem) -> Void)?

    private let api: APIClient
    private var states: [String: DiscoveryAvailability] = [:]
    private var known: [String: DiscoveryItem] = [:]
    private var queued: [DiscoveryItem] = []
    private var inFlight = Set<String>()
    private var staleAgain = Set<String>()
    private var running = 0
    private var generation = 0

    nonisolated(unsafe) private var arrivalsObserver: (any NSObjectProtocol)?

    init(api: APIClient) {
        self.api = api
        arrivalsObserver = NotificationCenter.default.addObserver(forName: .seerrArrivalsChanged, object: nil, queue: .main) { [weak self] note in
            let ids = SeerrArrivals.ids(in: note)
            MainActor.assumeIsolated { self?.downloadsMoved(ids) }
        }
    }

    deinit {
        if let arrivalsObserver { NotificationCenter.default.removeObserver(arrivalsObserver) }
    }

    /// The answer already known, from the availability book when it has one, or unknown while the lookup runs, with the
    /// torrent client's downloads laid over a title on its way.
    func state(for item: DiscoveryItem) -> DiscoveryAvailability {
        known[item.id] = item
        if let state = states[item.id] { return SeerrArrivals.shared.fuse(state, for: item) }
        guard let cached = DiscoveryAvailabilityBook.shared.cached(for: item) else { return .unknown }
        states[item.id] = cached
        return cached
    }

    /// Redraws the cards whose titles' downloads moved.
    private func downloadsMoved(_ ids: Set<String>) {
        for item in known.values where states[item.id] != nil {
            guard let tmdb = item.ids.tmdb, ids.contains(SeerrArrivals.id(kind: item.kind.seerrKind, tmdbID: tmdb)) else { continue }
            onResolved?(item)
        }
    }

    /// Queues the titles whose answer is not known yet, at most a handful being asked at once.
    func resolve(_ items: [DiscoveryItem]) {
        for item in items where states[item.id] == nil && !inFlight.contains(item.id) && !queued.contains(where: { $0.id == item.id }) {
            queued.append(item)
        }
        pump()
    }

    /// Drops the answers kept here, so the next pass reads the availability book again and answers still on their way are left out.
    func forget() {
        generation += 1
        states = [:]
        queued = []
        staleAgain.formUnion(inFlight)
    }

    private func pump() {
        while running < Self.concurrentLookups, !queued.isEmpty {
            let item = queued.removeFirst()
            guard states[item.id] == nil, inFlight.insert(item.id).inserted else { continue }
            staleAgain.remove(item.id)
            running += 1
            let api = self.api
            let generation = self.generation
            Task { [weak self] in
                let value = await DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
                guard let self else { return }
                self.finish(item: item, value: value, generation: generation)
            }
        }
    }

    private func finish(item: DiscoveryItem, value: DiscoveryAvailability, generation: Int) {
        inFlight.remove(item.id)
        running = max(running - 1, 0)
        guard generation == self.generation else {
            if staleAgain.remove(item.id) != nil { queued.append(item) }
            return pump()
        }
        states[item.id] = value
        onResolved?(item)
        pump()
    }
}
