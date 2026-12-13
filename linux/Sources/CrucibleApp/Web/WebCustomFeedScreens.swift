import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The words and chip ids of custom feeds on YouTube.
enum WebFeedCopy {
    static let title = String(localized: "Custom Feed", comment: "YouTube: a feed the viewer describes in a sentence; the name of its chip and of its screen")
    static let explanation = String(localized: "Describe what you want to see and Crucible searches YouTube for it. Your words and what the search finds (titles, channels, lengths, views and descriptions) go to your own model, which chooses among them. Only the search words go to YouTube.", comment: "Custom feed on Linux: what is sent and where")
    static let placeholder = String(localized: "Describe what you want to see", comment: "Placeholder of the custom feed's sentence field")
    static let create = String(localized: "Create Feed", comment: "Button that makes a custom feed from the sentence the viewer typed")
    static let examples = [
        String(localized: "High-energy heavy metal drumming and live concert clips, under 12 minutes", comment: "Custom feed example: a sentence the viewer can press to make a feed"),
        String(localized: "I want to explore weird internet subcultures beyond my usual gaming feed", comment: "Custom feed example: a sentence the viewer can press to make a feed"),
        String(localized: "Help me wind down at dawn with ambient space docs under 15 minutes", comment: "Custom feed example: a sentence the viewer can press to make a feed"),
        String(localized: "I want a dark cyber-goth vibe: industrial beats, neon, and tech", comment: "Custom feed example: a sentence the viewer can press to make a feed"),
    ]
    static let understanding = String(localized: "Understanding your request…", comment: "Custom feed: the first step, while the person's model reads the sentence")
    static let searching = String(localized: "Searching YouTube…", comment: "Custom feed: while YouTube's search runs")
    static let choosing = String(localized: "Choosing videos…", comment: "Custom feed: while the person's model chooses among the results")
    static let notConfigured = String(localized: "Set up Your Own Model in Settings to make custom feeds. They run on your model, never on Midgar's.", comment: "Custom feed on Linux before the person's own model is set up")
    static let setUp = String(localized: "Open Your Own Model", comment: "Button that opens the settings of the person's own model")
    static let nothingFound = String(localized: "YouTube's search found no video of that length or kind. Try other words or another length.", comment: "Custom feed: the searches found nothing inside the limits")
    static let nothingFits = String(localized: "None of the videos YouTube found fits that yet. Try other words or another length.", comment: "Custom feed: the model found nothing that fits the request")
    static let tryAgain = String(localized: "Try Again", comment: "Button that returns to the sentence to try it again")
    static let refresh = String(localized: "Refresh", comment: "Button that asks the person's model for a custom feed's videos again")
    static let refreshing = String(localized: "Refreshing…", comment: "Under a custom feed's title while its videos are asked for again")
    static let remove = String(localized: "Remove Feed", comment: "Button that deletes a custom feed from the viewer's library")
    static let emptyFeed = String(localized: "No Videos Fit This Feed", comment: "Empty custom feed")
    static let emptyFeedMessage = String(localized: "Refresh it, or make a new feed with other words.", comment: "Empty custom feed: what to do next")
    static let missing = String(localized: "This feed is no longer in your library.", comment: "A custom feed that was removed while it was open")

    static func step(_ step: WebFeedStep) -> String {
        switch step {
        case .understanding: understanding
        case .searching: searching
        case .choosing: choosing
        }
    }
}

/// The chip ids the YouTube page uses for custom feeds: one that makes a feed, and one per saved feed.
enum WebFeedChip {
    static let new = "customFeed.new"
    static let prefix = "customFeed."
}

/// Makes a custom feed from a sentence: the sentence field, Create, and four examples one click away. The feed opens over
/// this screen once it is made, so Back comes here to ask for another.
@MainActor
final class WebFeedAskScreen: ScreenView {
    private let page = PageView()
    private let column = FeedAskColumn()
    private let state = StateView()
    private var askTask: Task<Void, Never>?

    override init(frame: Rect = .zero) {
        super.init(frame: frame)
        [page, state].forEach(addSubview)
        state.isHidden = true
        page.setSections([ScreenTitleView(title: WebFeedCopy.title), column])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        column.onCreate = { [weak self] text in self?.create(text) }
    }

    override var preferredFocusView: View? { state.isHidden ? column : state }
    override var remembersFocus: Bool { true }

    private func create(_ text: String) {
        let sentence = WebFeedText.cleaned(text, limit: WebFeedPrompts.requestLimit)
        guard !sentence.isEmpty, askTask == nil else { return }
        show(.loading(title: WebFeedCopy.understanding))
        askTask = Task { [weak self] in
            do {
                let feed = try await WebFeedMaker.create(request: sentence) { step in self?.showStep(step) }
                guard !Task.isCancelled, let self else { return }
                self.askTask = nil
                self.idle()
                self.navigation?.push(WebFeedScreen(feedID: feed.id))
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.askTask = nil
                self.fail(error)
            }
        }
    }

    private func showStep(_ step: WebFeedStep) {
        guard !state.isHidden else { return }
        state.show(.loading(title: WebFeedCopy.step(step)))
    }

    private func idle() {
        state.isHidden = true
        page.isHidden = false
        setNeedsLayout()
    }

    private func fail(_ error: any Error) {
        let failure = error as? WebFeedFailure ?? .searchFailed(WebService.message(for: error))
        MidgarLog.notice("A custom feed failed: \(failure)", category: .networking)
        switch failure {
        case .notConfigured, .brain(.unavailable):
            let setUp = StateView.Action(title: WebFeedCopy.setUp) { [weak self] in
                self?.navigation?.push(OwnModelSettingsScreen())
            }
            show(.empty(title: WebFeedCopy.title, message: WebFeedCopy.notConfigured, symbol: "wand.and.stars", action: setUp))
        default:
            show(.error(title: WebFeedCopy.title, message: failure.message, retryTitle: WebFeedCopy.tryAgain, retry: { [weak self] in self?.idle() }))
        }
    }

    private func show(_ newState: StateView.State) {
        let hadFocus = containsFocus
        state.show(newState)
        state.isHidden = false
        page.isHidden = true
        if hadFocus || window?.focusedView == nil { window?.focus.focus(state, animated: false) }
    }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
        page.setNeedsLayout()
        state.frame = bounds
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

/// The ask screen's column: the explanation, the sentence field with Create, and the examples.
@MainActor
private final class FeedAskColumn: View {
    var onCreate: ((String) -> Void)?
    private let field = TextFieldView(placeholder: WebFeedCopy.placeholder, symbol: "wand.and.stars")
    private let create = ButtonView(style: .primary, title: WebFeedCopy.create)
    private let examples: [ButtonView]

    override init(frame: Rect = .zero) {
        examples = WebFeedCopy.examples.map { ButtonView(style: .glass, title: $0) }
        super.init(frame: frame)
        [field, create].forEach(addSubview)
        field.onSubmit = { [weak self] text in self?.onCreate?(text) }
        create.onPress = { [weak self] in
            guard let self else { return }
            self.onCreate?(self.field.text)
        }
        for (index, button) in examples.enumerated() {
            button.onPress = { [weak self] in self?.onCreate?(WebFeedCopy.examples[index]) }
            addSubview(button)
        }
    }

    override var preferredFocusView: View? { field }
    override var remembersFocus: Bool { true }

    private var metrics: Metrics { Theme.current.metrics }

    private func column(_ width: Float) -> (x: Float, width: Float) {
        (metrics.sideMargin, min(metrics.wideColumn, width - metrics.sideMargin * 2))
    }

    private func explanationLayout(width: Float) -> TextLayout {
        TextLayout(WebFeedCopy.explanation, font: Theme.current.type.body, maxWidth: width, maxLines: 0, scale: window?.scale ?? 1)
    }

    override func sizeThatFits(_ size: Size) -> Size {
        let (_, width) = column(size.width)
        let control = metrics.primaryControlHeight
        var height = explanationLayout(width: width).size.height + metrics.tv(48) + control + metrics.tv(40)
        height += Float(examples.count) * (control + metrics.tv(20))
        return Size(width: size.width, height: height + metrics.tv(60))
    }

    override func layoutSubviews() {
        let (x, width) = column(frame.width)
        let control = metrics.primaryControlHeight
        var y = explanationLayout(width: width).size.height + metrics.tv(48)
        let createWidth = create.sizeThatFits(Size(width: width, height: control)).width
        field.frame = Rect(x: x, y: y, width: width - createWidth - metrics.tv(20), height: control)
        create.frame = Rect(x: x + width - createWidth, y: y, width: createWidth, height: control)
        y += control + metrics.tv(40)
        for button in examples {
            let size = button.sizeThatFits(Size(width: width, height: control))
            button.frame = Rect(x: x, y: y, width: min(size.width, width), height: control)
            y += control + metrics.tv(20)
        }
    }

    override func draw(_ context: inout DrawContext) {
        let (x, width) = column(frame.width)
        context.text(explanationLayout(width: width), at: Point(x: x, y: 0), color: Theme.current.palette.labelSecondary)
    }
}

/// One custom feed: its videos as cards with the sentence the person's model wrote about why each fits, and the
/// controls to ask again or remove it. It asks again by itself when its picks are six hours old.
@MainActor
final class WebFeedScreen: ScreenView {
    private let feedID: String
    private let page = PageView()
    private let heading: ScreenTitleView
    private let actions: FeedActions
    private let grid = CardGridView()
    private let state = StateView()
    private var picks: [WebFeedPick] = []
    private var refreshTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    init(feedID: String) {
        self.feedID = feedID
        let feed = WebService.shared.library.customFeed(feedID)
        heading = ScreenTitleView(title: feed?.title ?? WebFeedCopy.title)
        actions = FeedActions(onRefresh: {}, onRemove: {})
        super.init()
        actions.onRefresh = { [weak self] in self?.refresh() }
        actions.onRemove = { [weak self] in self?.remove() }
        [page, state].forEach(addSubview)
        page.setSections([heading, actions, grid])
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        grid.aspect = 9.0 / 16.0
        grid.titleLines = 2
        grid.onActivate = { [weak self] card in
            guard let self, let pick = self.pick(for: card) else { return }
            WebActions.open(pick.entry, queue: [], from: self)
        }
        grid.onPlay = { [weak self] card in
            guard let self, let pick = self.pick(for: card), pick.entry.kind == .video else { return false }
            WebActions.play(pick.entry, from: self)
            return true
        }
        grid.onContextMenu = { [weak self] card, point in
            guard let self, let pick = self.pick(for: card) else { return }
            WebActions.presentMenu(for: pick.entry, at: point, in: self, showsChannel: true) { [weak self] in self?.refreshCards() }
        }
        observer = NotificationCenter.default.addObserver(forName: WebLibrary.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshCards() }
        }
        if let feed {
            display(feed)
        } else {
            showMissing()
        }
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        refreshTask?.cancel()
    }

    override var preferredFocusView: View? { state.isHidden ? grid : state }
    override var remembersFocus: Bool { true }

    override func screenDidAppear() {
        guard let feed = WebService.shared.library.customFeed(feedID), feed.isStale() else { return }
        refresh()
    }

    override func screenWillDisappear() {
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func pick(for card: CardItem) -> WebFeedPick? {
        picks.first { WebCards.prefix + $0.entry.id == card.id }
    }

    private func display(_ feed: WebCustomFeed) {
        picks = feed.picks
        heading.detail = feed.request
        refreshCards()
        state.isHidden = !picks.isEmpty
        if picks.isEmpty {
            state.show(.empty(title: WebFeedCopy.emptyFeed, message: WebFeedCopy.emptyFeedMessage, symbol: "play.rectangle", action: nil))
        }
        page.setNeedsLayout()
    }

    private func showMissing() {
        state.isHidden = false
        state.show(.empty(title: WebFeedCopy.title, message: WebFeedCopy.missing, symbol: "wand.and.stars", action: nil))
    }

    private func refreshCards() {
        grid.setItems(picks.map { pick in
            var card = WebCards.card(pick.entry, showsChannel: true, inGrid: true)
            card.subtitle = pick.why
            return card
        })
    }

    private func refresh() {
        guard refreshTask == nil, let feed = WebService.shared.library.customFeed(feedID) else { return }
        heading.summary = WebFeedCopy.refreshing
        refreshTask = Task { [weak self] in
            do {
                let updated = try await WebFeedMaker.refresh(feed) { step in self?.heading.summary = WebFeedCopy.step(step) }
                guard !Task.isCancelled, let self else { return }
                self.refreshTask = nil
                self.heading.summary = nil
                self.display(updated)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.refreshTask = nil
                self.heading.summary = nil
                let failure = error as? WebFeedFailure ?? .searchFailed(WebService.message(for: error))
                if self.picks.isEmpty {
                    self.state.isHidden = false
                    self.state.show(.error(title: WebFeedCopy.title, message: failure.message, retryTitle: WebFeedCopy.tryAgain, retry: { [weak self] in self?.refresh() }))
                } else {
                    self.heading.summary = failure.message
                }
            }
        }
    }

    private func remove() {
        refreshTask?.cancel()
        refreshTask = nil
        WebService.shared.library.removeCustomFeed(feedID)
        _ = navigation?.pop()
    }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
        page.setNeedsLayout()
        state.frame = bounds
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

/// The feed's two controls, side by side under its title.
@MainActor
private final class FeedActions: View {
    var onRefresh: () -> Void
    var onRemove: () -> Void
    private let refresh = ButtonView(style: .glass, title: WebFeedCopy.refresh)
    private let remove = ButtonView(style: .glass, title: WebFeedCopy.remove)

    init(onRefresh: @escaping () -> Void, onRemove: @escaping () -> Void) {
        self.onRefresh = onRefresh
        self.onRemove = onRemove
        super.init(frame: .zero)
        refresh.onPress = { [weak self] in self?.onRefresh() }
        remove.onPress = { [weak self] in self?.onRemove() }
        [refresh, remove].forEach(addSubview)
    }

    override var preferredFocusView: View? { refresh }
    override var remembersFocus: Bool { true }

    private var metrics: Metrics { Theme.current.metrics }

    override func sizeThatFits(_ size: Size) -> Size {
        Size(width: size.width, height: metrics.primaryControlHeight + metrics.tv(40))
    }

    override func layoutSubviews() {
        let control = metrics.primaryControlHeight
        let refreshWidth = refresh.sizeThatFits(Size(width: frame.width, height: control)).width
        refresh.frame = Rect(x: metrics.sideMargin, y: metrics.tv(20), width: refreshWidth, height: control)
        let removeWidth = remove.sizeThatFits(Size(width: frame.width, height: control)).width
        remove.frame = Rect(x: metrics.sideMargin + refreshWidth + metrics.gutter, y: metrics.tv(20), width: removeWidth, height: control)
    }
}
