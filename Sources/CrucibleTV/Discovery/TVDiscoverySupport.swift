import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The numbers the Discover feed uses while it loads and resolves availability.
enum TVDiscoveryFeedTuning {
    static let skeletonShelves = 2
    static var skeletonCards: Int { TVCardStyle.poster.gridColumns }
    static let feedLifetime: TimeInterval = 5 * 60
    static let featuredGenres = [
        "drama", "comedy", "action", "thriller", "science-fiction",
        "horror", "romance", "documentary", "animation", "crime",
    ]
}

/// A feed kept for a kind and the filters it was built with.
struct TVDiscoveryCachedFeed {
    let feed: DiscoveryFeed
    let filters: DiscoveryFilters
    let at: Date
}

/// A card's place: the shelf it belongs to and the title it shows.
struct TVDiscoveryCardKey: Hashable, Sendable {
    let shelf: String
    let item: String
}

/// Where a title stands for the viewer's server, resolved a few titles at a time and kept for the screen's lifetime.
@MainActor
final class TVDiscoveryAvailabilityLoader {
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

/// Where a title's request stands, in the words and marks the Discover screens show for it. A state that Seerr can still be
/// asked about opens the request sheet; a title the server already plays plays instead.
enum TVDiscoveryRequestState: Equatable {
    case request
    case pending
    case approved
    case downloading(progress: Double?, transfer: SeerrTransfer?)
    case onServer
    case partiallyAvailable
    case declined
    case failed
    case blocklisted

    init(_ availability: DiscoveryAvailability) {
        switch availability {
        case .onServer:
            self = .onServer
        case .notAvailable, .unknown:
            self = .request
        case .inSeerr(let state):
            switch state {
            case .notRequested: self = .request
            case .pending: self = .pending
            case .approved: self = .approved
            case .downloading(let progress, _, let transfer): self = .downloading(progress: progress, transfer: transfer)
            case .partiallyAvailable: self = .partiallyAvailable
            case .available: self = .onServer
            case .declined: self = .declined
            case .failed: self = .failed
            case .blocklisted: self = .blocklisted
            }
        }
    }

    var title: String {
        switch self {
        case .request: return SeerrCopy.request
        case .pending: return SeerrCopy.label(.pending)
        case .approved: return SeerrCopy.label(.approved)
        case .downloading(let progress, let transfer): return SeerrCopy.label(.downloading(progress: progress, eta: nil, transfer: transfer))
        case .onServer: return DiscoveryCopy.openInCrucible
        case .partiallyAvailable: return SeerrCopy.label(.partiallyAvailable)
        case .declined: return SeerrCopy.label(.declined)
        case .failed: return SeerrCopy.label(.failed)
        case .blocklisted: return SeerrCopy.label(.blocklisted)
        }
    }

    var symbol: String {
        switch self {
        case .request: return "plus"
        case .pending: return "hourglass"
        case .approved: return "checkmark.circle"
        case .downloading: return "arrow.down.circle"
        case .onServer: return "play.circle"
        case .partiallyAvailable: return "circle.lefthalf.filled"
        case .declined: return "xmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .blocklisted: return "nosign"
        }
    }

    var opensSheet: Bool {
        self != .onServer
    }

    var isOnServer: Bool {
        self == .onServer
    }

    var tint: TVBadgeTint? {
        switch self {
        case .onServer: return .gold
        case .declined, .failed, .blocklisted: return .neutral
        case .request, .pending, .approved, .downloading, .partiallyAvailable: return .trakt
        }
    }
}

/// A menu's change callback held across the deferred menu's sendable boundary, which only ever runs on the main actor.
private final class TVDiscoveryCallback: @unchecked Sendable {
    private let body: @MainActor () -> Void

    init(_ body: @escaping @MainActor () -> Void) {
        self.body = body
    }

    @MainActor
    func call() {
        body()
    }
}

/// The one place the Discover tab's menus and actions live: asking Seerr for a title, the Trakt watchlist, the title's page on
/// Trakt, and playing one the server already has.
@MainActor
enum TVDiscoveryActions {
    /// Opens a Discover title where it belongs: a title the library has goes straight to Crucible's own detail page,
    /// while a title the library lacks opens the Discover title page, which asks Seerr for it.
    static func open(_ item: DiscoveryItem, env: TVAppEnvironment, from host: UIViewController) {
        guard let navigation = host.navigationController else { return }
        let stack = ObjectIdentifier(navigation)
        guard !opening.contains(stack) else { return }
        opening.insert(stack)
        let operation = TVDiscoveryOpenOperation(item: item, env: env, host: host, stack: stack)
        Task { @MainActor in
            await operation.run()
        }
    }

    static func request(
        _ item: DiscoveryItem,
        env: TVAppEnvironment,
        from host: UIViewController,
        onChange: (@MainActor () -> Void)? = nil
    ) {
        TVSeerrRequestViewController.openDiscovery(item, env: env, from: host, onChange: onChange)
    }

    static func menu(
        for item: DiscoveryItem,
        env: TVAppEnvironment,
        host: UIViewController,
        extra: [UIMenuElement] = [],
        onChange: (@MainActor () -> Void)? = nil
    ) -> UIMenu {
        let cached = DiscoveryAvailabilityBook.shared.cached(for: item)
        let state = TVDiscoveryRequestState(cached ?? .unknown)
        let primary: UIMenuElement
        if state.opensSheet {
            primary = UIAction(title: state.title, image: UIImage(systemName: state.symbol)) { [weak host] _ in
                guard let host else { return }
                request(item, env: env, from: host, onChange: onChange)
            }
        } else {
            primary = UIAction(title: DiscoveryCopy.openInCrucible, image: UIImage(systemName: "play.fill")) { [weak host] _ in
                guard let host else { return }
                open(item, env: env, from: host)
            }
        }
        let saves: [UIMenuElement] = [
            traktWatchlistElement(for: item, host: host, onChange: onChange),
            plexWatchlistElement(for: item, env: env, host: host, onChange: onChange),
        ]
        var goes: [UIMenuElement] = [
            UIAction(title: DiscoveryCopy.openOnTrakt, image: UIImage(systemName: "safari")) { [weak host] _ in
                guard let host else { return }
                openOnTrakt(item, from: host)
            },
        ]
        if let share = TVShareActions.element(for: item, host: host) { goes.append(share) }
        goes.append(contentsOf: extra)
        return UIMenu(children: [
            UIMenu(options: .displayInline, children: [primary]),
            UIMenu(options: .displayInline, children: saves),
            UIMenu(options: .displayInline, children: [CoverMenu.menu(for: item)]),
            UIMenu(options: .displayInline, children: goes),
        ])
    }

    static func toggleWatchlist(
        _ item: DiscoveryItem,
        env: TVAppEnvironment,
        from host: UIViewController,
        onChange: (@MainActor () -> Void)? = nil
    ) {
        toggleWatchlist(item, from: host, onChange: onChange)
    }

    static func openOnTrakt(_ item: DiscoveryItem, from host: UIViewController) {
        TVNavigation.push(TVWebViewController(url: item.webURL, title: item.title), from: host)
    }

    fileprivate static var opening = Set<ObjectIdentifier>()

    fileprivate static let openPatience = Duration.milliseconds(1500)

    fileprivate static func destination(for item: DiscoveryItem, api: APIClient) async -> DiscoveryAvailability {
        let cached = DiscoveryAvailabilityBook.shared.cached(for: item)
        if let cached, cached.ratingKey != nil { return cached }
        let race = TVDiscoveryOpenRace()
        return await withCheckedContinuation { continuation in
            race.continuation = continuation
            race.timer = Task { @MainActor in
                try? await Task.sleep(for: openPatience)
                guard !Task.isCancelled else { return }
                race.finish(cached ?? .unknown)
            }
            Task { @MainActor in
                race.finish(await DiscoveryAvailabilityBook.shared.availability(for: item, api: api, fresh: true))
            }
        }
    }

    fileprivate static func isFrontmost(_ host: UIViewController) -> Bool {
        guard host.viewIfLoaded?.window != nil, let navigation = host.navigationController else { return false }
        var screen: UIViewController? = host
        while let current = screen, current.parent !== navigation {
            screen = current.parent
        }
        guard screen != nil, screen === navigation.topViewController else { return false }
        if let presented = navigation.presentedViewController, !(presented is UISearchController) { return false }
        if let presented = host.presentedViewController, !(presented is UISearchController) { return false }
        return true
    }

    fileprivate static func finishOpening(_ stack: ObjectIdentifier) {
        opening.remove(stack)
    }

    fileprivate static func openInCrucible(
        _ item: DiscoveryItem,
        ratingKey: String,
        env: TVAppEnvironment,
        from host: UIViewController
    ) async {
        guard let local = try? await env.api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else {
            TVNavigation.push(TVDiscoveryDetailViewController(env: env, item: item), from: host)
            return
        }
        TVHomeActions(env: env, onChange: {}).openDetail(local, from: host)
    }

    private static func toggleWatchlist(
        _ item: DiscoveryItem,
        from host: UIViewController,
        onChange: (@MainActor () -> Void)?
    ) {
        let callback = onChange.map(TVDiscoveryCallback.init)
        Task { @MainActor [weak host] in
            let listed = await DiscoveryStore.shared.watchlistContains(item)
            do {
                try await DiscoveryStore.shared.setWatchlist(!listed, for: item)
                Haptics.success()
                callback?.call()
            } catch {
                Haptics.error()
                if let host { TVDiscoveryActions.presentAlert(title: TraktCopy.name, message: error.localizedDescription, from: host) }
            }
        }
    }

    private static func presentAlert(title: String, message: String, from host: UIViewController) {
        let presenter = (host.presentedViewController as? UISearchController) ?? host
        presenter.presentAlert(title: title, message: message)
    }

    private static func traktWatchlistElement(
        for item: DiscoveryItem,
        host: UIViewController,
        onChange: (@MainActor () -> Void)?
    ) -> UIMenuElement {
        let callback = onChange.map(TVDiscoveryCallback.init)
        return UIDeferredMenuElement.uncached { [weak host] completion in
            Task { @MainActor in
                let listed = await DiscoveryStore.shared.watchlistContains(item)
                let title = listed ? removeFromWatchlistTitle : DiscoveryCopy.addToTraktWatchlist
                completion([
                    UIAction(
                        title: title,
                        image: UIImage(systemName: listed ? "bookmark.slash" : "bookmark"),
                        state: listed ? .on : .off
                    ) { [weak host] _ in
                        guard let host else { return }
                        toggleWatchlist(item, from: host) { callback?.call() }
                    },
                ])
            }
        }
    }

    private static var removeFromWatchlistTitle: String {
        String(localized: "Remove from Trakt Watchlist", comment: "Action that takes a Discover title off the viewer's Trakt watchlist")
    }

    /// The title's Add to Watchlist when the server already has it, resolved when the menu opens: a Discover title no
    /// server holds has no Plex guid to save.
    private static func plexWatchlistElement(
        for item: DiscoveryItem,
        env: TVAppEnvironment,
        host: UIViewController,
        onChange: (@MainActor () -> Void)?
    ) -> UIMenuElement {
        let api = env.api
        let callback = onChange.map(TVDiscoveryCallback.init)
        return UIDeferredMenuElement.uncached { [weak host] completion in
            Task { @MainActor in
                let availability: DiscoveryAvailability
                if let cached = DiscoveryAvailabilityBook.shared.cached(for: item) {
                    availability = cached
                } else {
                    availability = await DiscoveryAvailabilityBook.shared.availability(for: item, api: api)
                }
                guard let ratingKey = availability.ratingKey,
                      let local = try? await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first,
                      let guid = local.guid else {
                    completion([])
                    return
                }
                let listed = await WatchlistBook.shared.contains(guid, token: api.token) ?? false
                let action = UIAction(
                    title: listed ? WatchlistService.remove : WatchlistService.add,
                    image: UIImage(systemName: listed ? "bookmark.slash" : "bookmark")
                ) { [weak host] _ in
                    Task { @MainActor in
                        do {
                            if listed {
                                try await WatchlistService.remove(guid: guid, token: api.token)
                            } else {
                                try await WatchlistService.add(guid: guid, token: api.token)
                            }
                            Haptics.success()
                            callback?.call()
                        } catch {
                            Haptics.error()
                            if let host {
                                TVDiscoveryActions.presentAlert(title: String(localized: "Couldn\u{2019}t Update"), message: error.localizedDescription, from: host)
                            }
                        }
                    }
                }
                completion([action])
            }
        }
    }
}

/// The first of two answers to where a tapped title stands, Seerr's or the patience running out; the later one is dropped.
@MainActor
private final class TVDiscoveryOpenRace {
    var continuation: CheckedContinuation<DiscoveryAvailability, Never>?
    var timer: Task<Void, Never>?

    func finish(_ answer: DiscoveryAvailability) {
        timer?.cancel()
        timer = nil
        continuation?.resume(returning: answer)
        continuation = nil
    }
}

@MainActor
private final class TVDiscoveryOpenOperation {
    private let item: DiscoveryItem
    private let env: TVAppEnvironment
    private let stack: ObjectIdentifier
    private weak var host: UIViewController?

    init(item: DiscoveryItem, env: TVAppEnvironment, host: UIViewController, stack: ObjectIdentifier) {
        self.item = item
        self.env = env
        self.host = host
        self.stack = stack
    }

    func run() async {
        defer { TVDiscoveryActions.finishOpening(stack) }
        let answer = await TVDiscoveryActions.destination(for: item, api: env.api)
        guard let host, TVDiscoveryActions.isFrontmost(host) else { return }
        if let ratingKey = answer.ratingKey {
            await TVDiscoveryActions.openInCrucible(item, ratingKey: ratingKey, env: env, from: host)
        } else {
            TVNavigation.push(TVDiscoveryDetailViewController(env: env, item: item), from: host)
        }
    }
}

/// Maps Discover models onto the tvOS card and hero data.
@MainActor
enum TVDiscoverCards {
    static func card(
        for item: DiscoveryItem,
        availability: DiscoveryAvailability,
        rank: Int? = nil,
        delta: Int? = nil,
        showsMovement: Bool = false
    ) -> TVCardItem {
        var card = TVCardItem(
            id: item.id,
            title: item.title,
            subtitle: item.metaLine,
            badgeText: DiscoveryCopy.badge(availability),
            placeholderSymbol: item.kind == .show ? "tv" : "film",
            accessibilityHint: accessibilityHint(delta: delta, showsMovement: showsMovement)
        )
        card.artworkURL = item.posterURL ?? item.thumbURL
        card.badgeTint = availability.isOnServer ? .gold : .trakt
        card.badgeTrailing = true
        card.rankText = rank.map { DiscoveryCopy.rank($0) }
        card.rating = item.visibleRating
        card.montage = MontageSubject(item, availability: availability)
        return card
    }

    static func heroInfo(
        for item: DiscoveryItem,
        rank: Int?,
        availability: DiscoveryAvailability,
        watchlisted: Bool
    ) -> TVHeroInfo {
        var meta: [String] = []
        if let year = item.year { meta.append(String(year)) }
        if let format = item.formatText { meta.append(format) }
        if let certification = item.certification { meta.append(certification) }
        if let genre = item.displayGenres.first { meta.append(genre) }
        if let rank { meta.append(DiscoveryCopy.rank(rank)) }
        var badges: [String] = []
        if let badge = DiscoveryCopy.badge(availability) { badges.append(badge) }
        if watchlisted { badges.append(String(localized: "On your watchlist")) }
        return TVHeroInfo(
            eyebrow: DiscoveryCopy.heroEyebrow,
            title: item.title,
            metaParts: meta,
            ratings: ratings(of: item),
            badges: badges,
            synopsis: item.visibleOverview,
            titleStyle: .title1,
            accent: .trakt
        )
    }

    /// Trakt's score beside its mark, out of focus while the viewer has scores blurred.
    private static func ratings(of item: DiscoveryItem) -> [DetailRating] {
        guard let rating = item.rating, rating > 0 else { return [] }
        let score = TraktScore(source: .trakt, value: rating, votes: item.votes, link: nil)
        return DetailFormat.ratings(audience: nil, audienceImage: nil, critic: nil, criticImage: nil, trakt: [score]).covered(for: CoverSubject(item))
    }

    private static func accessibilityHint(delta: Int?, showsMovement: Bool) -> String {
        let opens = String(localized: "Opens details")
        guard showsMovement, let delta else { return opens }
        let movement: String
        if delta > 0 {
            movement = DiscoveryCopy.movementUp(delta)
        } else if delta < 0 {
            movement = DiscoveryCopy.movementDown(-delta)
        } else {
            movement = DiscoveryCopy.movementFlat
        }
        return "\(movement), \(opens)"
    }
}

/// A Discover hero or context action button, a real button inside a non-focusable cell.
final class TVDiscoverHeroActionCell: UICollectionViewCell {
    private let button = TVTraktButton(type: .system)
    private var actionIdentifier: UIAction.Identifier?

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundConfiguration = .clear()
        clipsToBounds = false
        contentView.clipsToBounds = false
        button.translatesAutoresizingMaskIntoConstraints = false
        button.setContentCompressionResistancePriority(.required, for: .horizontal)
        contentView.addSubview(button)
        NSLayoutConstraint.activate([
            button.topAnchor.constraint(equalTo: contentView.topAnchor),
            button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor),
            button.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
            button.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var canBecomeFocused: Bool { false }

    override var preferredFocusEnvironments: [UIFocusEnvironment] { [button] }

    override func prepareForReuse() {
        super.prepareForReuse()
        clear()
    }

    func clear() {
        if let actionIdentifier {
            button.removeAction(identifiedBy: actionIdentifier, for: .primaryActionTriggered)
            self.actionIdentifier = nil
        }
        TVButton.clearTraktHighlight(on: button)
        button.menu = nil
        button.showsMenuAsPrimaryAction = false
        button.configuration = nil
        button.accessibilityLabel = nil
        button.accessibilityIdentifier = nil
        button.isHidden = true
    }

    func configure(
        id: String,
        title: String,
        symbol: String,
        style: TVButton.Style,
        accessibilityLabel: String? = nil,
        action: @escaping @MainActor () -> Void
    ) {
        button.isHidden = false
        button.configuration = TVButton.configuration(style, title: title, symbol: symbol)
        if style == .traktPrimary { TVButton.applyTraktHighlight(to: button) } else { TVButton.clearTraktHighlight(on: button) }
        button.accessibilityLabel = accessibilityLabel ?? title
        button.accessibilityIdentifier = "discover.action.\(id)"
        if let actionIdentifier {
            button.removeAction(identifiedBy: actionIdentifier, for: .primaryActionTriggered)
        }
        let primary = UIAction { _ in action() }
        actionIdentifier = primary.identifier
        button.addAction(primary, for: .primaryActionTriggered)
    }
}

/// A quiet line of icon and/or text, hosted by a cell for a hint, notice or inline message.
final class TVDiscoverMessageView: UIView {
    init(text: String, symbol: String? = nil) {
        super.init(frame: .zero)
        let label = UILabel()
        label.text = text
        label.font = Theme.Font.callout
        label.textColor = Theme.Color.labelSecondary
        label.numberOfLines = 0
        label.adjustsFontForContentSizeCategory = true
        let stack = UIStackView()
        stack.axis = .horizontal
        stack.alignment = .center
        stack.spacing = Theme.Space.xs
        if let symbol, let image = UIImage(systemName: symbol) {
            let iconView = UIImageView(image: image)
            iconView.tintColor = Theme.Color.labelSecondary
            iconView.contentMode = .scaleAspectFit
            iconView.setContentHuggingPriority(.required, for: .horizontal)
            iconView.setContentCompressionResistancePriority(.required, for: .horizontal)
            iconView.translatesAutoresizingMaskIntoConstraints = false
            NSLayoutConstraint.activate([
                iconView.widthAnchor.constraint(equalToConstant: 22),
                iconView.heightAnchor.constraint(equalToConstant: 22),
            ])
            stack.addArrangedSubview(iconView)
        }
        stack.addArrangedSubview(label)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.topAnchor.constraint(equalTo: topAnchor, constant: Theme.Space.s),
            stack.bottomAnchor.constraint(equalTo: bottomAnchor, constant: -Theme.Space.s),
            stack.leadingAnchor.constraint(equalTo: leadingAnchor),
            stack.trailingAnchor.constraint(equalTo: trailingAnchor),
        ])
        isAccessibilityElement = true
        accessibilityLabel = text
        accessibilityTraits = .staticText
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }
}

/// A pulsing poster placeholder for Discover grids while results load.
final class TVDiscoverSkeletonCardView: TVPulsingView {
    override init(frame: CGRect) {
        super.init(frame: frame)
        let artwork = TVSkeletonLayout.block(radius: TVMetrics.Card.cornerRadius)
        let captionRow = UIView()
        let caption = TVSkeletonLayout.block(radius: Theme.Radius.xs)
        captionRow.translatesAutoresizingMaskIntoConstraints = false
        addSubview(artwork)
        addSubview(captionRow)
        captionRow.addSubview(caption)
        NSLayoutConstraint.activate([
            artwork.topAnchor.constraint(equalTo: topAnchor),
            artwork.leadingAnchor.constraint(equalTo: leadingAnchor),
            artwork.trailingAnchor.constraint(equalTo: trailingAnchor),
            artwork.heightAnchor.constraint(
                equalTo: artwork.widthAnchor,
                multiplier: TVMetrics.Card.posterSize.height / TVMetrics.Card.posterSize.width
            ),
            captionRow.topAnchor.constraint(equalTo: artwork.bottomAnchor, constant: TVMetrics.Card.captionSpacing),
            captionRow.leadingAnchor.constraint(equalTo: leadingAnchor),
            captionRow.trailingAnchor.constraint(equalTo: trailingAnchor),
            captionRow.heightAnchor.constraint(equalToConstant: 24),
            caption.leadingAnchor.constraint(equalTo: captionRow.leadingAnchor),
            caption.topAnchor.constraint(equalTo: captionRow.topAnchor),
            caption.bottomAnchor.constraint(equalTo: captionRow.bottomAnchor),
            caption.widthAnchor.constraint(equalTo: captionRow.widthAnchor, multiplier: 0.7),
        ])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var pulsingLayer: CALayer { layer }
}
