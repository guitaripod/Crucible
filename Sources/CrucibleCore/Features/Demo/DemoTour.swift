import Foundation

/// One thing worth trying in the demo. Completing steps is how a new user learns what Crucible does; the first few unlock the soft paywall.
package enum DemoTourStep: String, CaseIterable, Sendable {
    case play
    case browse
    case sidebar
    case search
    case scene
    case fightCard
    case whatToWatch
    case statistics
    case poster
    case download

    package var title: String {
        switch self {
        case .play: return String(localized: "Play something")
        case .browse: return String(localized: "Browse a library")
        case .sidebar: return String(localized: "Open the sidebar", comment: "Demo tour step: open the iPhone's sidebar")
        case .search: return String(localized: "Search the library")
        case .scene: return ProFeature.sceneSearch.title
        case .fightCard: return String(localized: "See a fight card", comment: "Demo tour step: open the fight night and look at its fight card")
        case .whatToWatch: return WatchCopy.title
        case .statistics: return String(localized: "Open Statistics")
        case .poster: return String(localized: "Preview your Year in Review")
        case .download: return String(localized: "Download an episode")
        }
    }

    package var detail: String {
        switch self {
        case .play: return String(localized: "Resume the highlighted title and try Skip Intro.")
        case .browse: return Self.keepingRangesWhole(String(localized: "Filter by genre and watch state, sort, and jump with the A–Z index."))
        case .sidebar: return String(localized: "Swipe in from the left edge on any tab: every library, your shortcuts and Crucible Server.", comment: "Demo tour step detail for opening the iPhone's sidebar")
        case .search: return String(localized: "Results group by type, with a top result.")
        case .scene: return ProFeature.sceneSearch.summary
        case .fightCard: return String(localized: "Fight night with every bout and its tale of the tape, from the free Crucible Server.", comment: "Demo tour step detail for the fight night's fight card")
        case .whatToWatch: return ProFeature.whatToWatch.summary
        case .statistics: return String(localized: "Your viewing, drawn from your watch history.")
        case .poster: return String(localized: "A poster of your year, ready to share.")
        case .download: return String(localized: "Save it to watch offline, with progress on the Lock Screen.")
        }
    }

    /// The text with word joiners around its en dashes, so a range such as A–Z never breaks across lines.
    private static func keepingRangesWhole(_ text: String) -> String {
        text.replacingOccurrences(of: "–", with: "\u{2060}–\u{2060}")
    }

    package var symbol: String {
        switch self {
        case .play: return "play.circle"
        case .browse: return "square.grid.2x2"
        case .sidebar: return "sidebar.left"
        case .search: return "magnifyingglass"
        case .scene: return ProFeature.sceneSearch.symbol
        case .fightCard: return "figure.boxing"
        case .whatToWatch: return ProFeature.whatToWatch.symbol
        case .statistics: return "chart.bar.xaxis"
        case .poster: return "sparkles.rectangle.stack"
        case .download: return "arrow.down.circle"
        }
    }

    /// The steps that exist on the current platform: downloads and the poster are iPhone and iPad features (Linux has
    /// neither, as the Apple TV has neither), the sidebar that slides over the tabs is the iPhone's, and What to Watch and
    /// the search for a scene are there where the demo has its prepared answers.
    package static func listed(isTV: Bool = AppPlatform.isTV || AppPlatform.isLinux, includingHosted: Bool = HostedBrain.isAvailable,
                               hasSidebar: Bool = false) -> [DemoTourStep] {
        allCases.filter { step in
            switch step {
            case .download, .poster: return !isTV
            case .sidebar: return hasSidebar && !isTV
            case .whatToWatch, .scene: return includingHosted
            case .play, .browse, .search, .fightCard, .statistics: return true
            }
        }
    }
}

/// Words the demo says on both platforms, in one place so the iPhone and Apple TV never drift apart.
package enum DemoCopy {
    package static let welcomeButton = String(localized: "Try the demo")
    package static let welcomeCaption = String(localized: "No server needed. Explore a fictional library.")
    package static let introTitle = String(localized: "Welcome to the demo")
    package static let introBody = String(localized: "Everything here is fictional: the titles, the artwork and the viewing history. All of Crucible is unlocked so you can try it.")
    package static let introStart = String(localized: "Start exploring")
    package static let bannerTitle = String(localized: "Demo library")
    package static let connectTitle = String(localized: "Connect your own server")
    package static let connectBody = String(localized: "Leave the demo and sign in to your server to use Crucible with your own library.")
    package static let tourTitle = String(localized: "Demo tour")
    package static let finaleTitle = String(localized: "Enjoying the demo?")
    package static let finaleBody = String(localized: "Connect your own server and play for free, for good. Crucible Pro adds several servers in one Home, channels from your library and unlimited downloads on every device: by the month, by the year or once for good.")
    package static let finaleKeepExploring = String(localized: "Keep exploring")
    package static let finalePro = String(localized: "See Crucible Pro")
    package static let freePreviewTitle = String(localized: "Preview Free Version", comment: "Demo switch that locks Crucible Pro's features the way a free install has them")
    package static let freePreviewDetail = String(localized: "Locks Crucible Pro’s features as on a free install. A purchase made here is real.", comment: "Under the demo's Preview Free Version switch")
}

/// The demo's guided tour: which steps the user has done, saved per demo session. When enough are done the soft paywall appears once.
@MainActor
package final class DemoTour {
    package static let shared = DemoTour()

    /// How many steps open the finale: enough to have seen playback, browsing and the headline features.
    package static let finaleThreshold = 4

    package typealias Observer = @MainActor () -> Void

    private static let completedKey = "crucible_demo_tour_completed"
    private static let finaleKey = "crucible_demo_tour_finale_shown"

    package var onFinale: (@MainActor () -> Void)?

    private let defaults: UserDefaults
    private let isTV: Bool
    private var observers: [UUID: Observer] = [:]

    /// Whether this device has the sidebar that slides over the tabs, which only the app knows: an iPhone does.
    package var hasSidebar: Bool

    package init(defaults: UserDefaults = .standard, isTV: Bool = AppPlatform.isTV || AppPlatform.isLinux, hasSidebar: Bool = false) {
        self.defaults = defaults
        self.isTV = isTV
        self.hasSidebar = hasSidebar
    }

    package var steps: [DemoTourStep] { DemoTourStep.listed(isTV: isTV, hasSidebar: hasSidebar) }

    package var completed: Set<DemoTourStep> {
        let raw = defaults.stringArray(forKey: Self.completedKey) ?? []
        return Set(raw.compactMap(DemoTourStep.init(rawValue:))).intersection(steps)
    }

    package var completedCount: Int { completed.count }

    package var isComplete: Bool { completedCount == steps.count }

    package var finaleShown: Bool { defaults.bool(forKey: Self.finaleKey) }

    /// Starts a fresh tour, for a new demo session.
    package func begin() {
        defaults.removeObject(forKey: Self.completedKey)
        defaults.removeObject(forKey: Self.finaleKey)
        notify()
    }

    package func reset() {
        begin()
    }

    /// Notes that the user did something the tour asks for. Does nothing outside the demo or for a step already done; the finale fires once.
    package func record(_ step: DemoTourStep, demoActive: Bool = DemoMode.shared.isActive) {
        guard demoActive, steps.contains(step) else { return }
        var done = completed
        guard done.insert(step).inserted else { return }
        defaults.set(done.map(\.rawValue).sorted(), forKey: Self.completedKey)
        notify()
        if done.count >= min(Self.finaleThreshold, steps.count), !finaleShown {
            defaults.set(true, forKey: Self.finaleKey)
            onFinale?()
        }
    }

    @discardableResult
    package func observe(_ observer: @escaping Observer) -> UUID {
        let token = UUID()
        observers[token] = observer
        return token
    }

    package func stopObserving(_ token: UUID) {
        observers[token] = nil
    }

    private func notify() {
        for observer in observers.values { observer() }
    }
}
