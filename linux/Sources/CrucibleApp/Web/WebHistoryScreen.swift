import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln
import MidgarCore

/// The History as a guide to the viewer's days: what they watched today, yesterday, each day of the week before and then a
/// month at a time, the latest first, every card saying when it was watched and how much of it is left. Chips pick what
/// is shown (everything, what is half watched, what is finished, the Shorts), search it by a title or a channel, and clear
/// a day, a month or all of it with an Undo; Resume carries on with what was left half way, one video after another. With
/// a browser signed in, the account's own history on its site can be read beside it.
@MainActor
final class WebHistoryScreen: ScreenView, Reloadable {
    /// Where the watches come from: this machine's own history, or the signed-in account's on YouTube, which this app can
    /// read but not change.
    enum Source {
        case library, account
    }

    private enum ChipID {
        static let resume = "resume"
        static let filter = "filter."
        static let search = "search"
        static let clear = "clear"
        static let undo = "undo"
        static let account = "account"
    }

    private let page = PageView()
    private let heading = ScreenTitleView(title: WebHistoryCopy.title)
    private let chips = ChipRowView()
    private let status = MarginedStatusView()
    private let state = StateView()
    private let source: Source
    private var shelves: [String: ShelfView] = [:]
    private var guide = WebHistoryGuide(history: [])
    private var accountEntries: [WebEntry] = []
    private var entries: [String: WebEntry] = [:]
    private var filter = WebHistoryFilter.all
    private var query = ""
    private var undo: [WebWatch] = []
    private var hasLoaded = false
    private var hasRendered = false
    private var loadTask: Task<Void, Never>?
    private var observer: NSObjectProtocol?

    init(source: Source = .library) {
        self.source = source
        super.init(frame: .zero)
        heading.title = source == .library ? WebHistoryCopy.title : WebHistoryCopy.accountTitle
        [page, state].forEach(addSubview)
        state.isHidden = true
        page.onScroll = { [weak self] offset in self?.rootView?.contentScrolled(offset: offset) }
        chips.onSelect = { [weak self] chip in self?.choose(chip.id) }
        observer = NotificationCenter.default.addObserver(forName: WebLibrary.didChange, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.libraryChanged() }
        }
        if source == .library { hasLoaded = true }
        render()
    }

    isolated deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
        loadTask?.cancel()
    }

    override var preferredFocusView: View? {
        if !state.isHidden { return state }
        return page.sections.compactMap { $0 as? ShelfView }.first { !$0.items.isEmpty } ?? chips
    }

    override func screenDidAppear() {
        if source == .account { load(fresh: false) } else { render() }
    }

    override func screenWillDisappear() {
        undo = []
        loadTask?.cancel()
    }

    func reload() {
        if source == .account { load(fresh: true) } else { render() }
    }

    /// Asks what to look for in the History (Ctrl+F), starting from what is typed already.
    func beginSearch(with text: String = "") {
        guard let window else { return }
        weak var alert: AlertView?
        let shown = AlertView(title: WebHistoryCopy.searchTitle, message: WebHistoryCopy.searchMessage, actions: [
            AlertView.Action(String(localized: "Search")) { [weak self] in self?.search(alert?.text ?? "") },
            AlertView.Action(String(localized: "Cancel"), role: .cancel),
        ], fieldPlaceholder: WebHistoryCopy.searchPlaceholder, fieldText: text.isEmpty ? query : text)
        alert = shown
        shown.present(in: window)
    }

    private func search(_ words: String) {
        query = words.trimmingCharacters(in: .whitespacesAndNewlines)
        render()
        page.setOffset(0, animated: false)
    }

    private func load(fresh: Bool) {
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            guard let self else { return }
            do {
                let listed = try await WebService.shared.listing(":ythistory", limit: 240, fresh: fresh).entries
                guard !Task.isCancelled else { return }
                var seen = Set<String>()
                self.accountEntries = listed.filter { seen.insert($0.id).inserted }
                self.hasLoaded = true
                self.hasRendered = false
                self.render()
            } catch {
                guard !Task.isCancelled, !self.hasLoaded else { return }
                MidgarLog.error("The account's history failed to load: \(error)", category: .networking)
                self.state.isHidden = false
                self.state.show(.error(title: String(localized: "Couldn’t Load"), message: WebService.message(for: error),
                                       retryTitle: String(localized: "Retry"), retry: { [weak self] in
                                           self?.state.show(.loading(title: nil))
                                           self?.load(fresh: true)
                                       }))
            }
        }
    }

    private func libraryChanged() {
        guard rootView?.isCovered != true else { return }
        render()
    }

    private func shelf(id: String, collapsedLines: Int) -> ShelfView {
        if let shelf = shelves[id] { return shelf }
        let shelf = ShelfView(header: nil, style: .episode)
        shelf.wraps = true
        shelf.collapsedLines = collapsedLines
        shelf.onActivate = { [weak self] card in
            guard let self, let entry = self.entries[card.id] else { return }
            WebActions.open(entry, from: self)
        }
        shelf.onPlay = { [weak self] card in
            guard let self, let entry = self.entries[card.id], entry.kind == .video else { return false }
            WebActions.play(entry, from: self)
            return true
        }
        shelf.onContextMenu = { [weak self] card, point in
            guard let self, let entry = self.entries[card.id] else { return }
            WebActions.presentMenu(for: entry, at: point, in: self)
        }
        shelves[id] = shelf
        return shelf
    }

    private func render() {
        switch source {
        case .library: renderLibrary()
        case .account: renderAccount()
        }
        renderChrome()
        page.setNeedsLayout()
    }

    private func renderLibrary() {
        let fresh = WebHistoryGuide(history: WebService.shared.library.history, filter: filter, query: query)
        let changed = fresh.sections != guide.sections
        guide = fresh
        entries = Dictionary(fresh.sections.flatMap(\.items).map { (WebCards.prefix + $0.entry.id, $0.entry) }, uniquingKeysWith: { first, _ in first })
        guard changed || !hasRendered else { return }
        hasRendered = true
        if fresh.isEmpty {
            showEmpty(hasHistory: !WebService.shared.library.history.isEmpty)
            return
        }
        state.isHidden = true
        var visible: [View] = [heading, chips, status]
        for section in fresh.sections {
            let shelf = shelf(id: section.id, collapsedLines: Self.collapsedLines(of: section.bucket))
            shelf.header = SectionHeader(title: WebHistoryCopy.title(of: section.bucket), secondaryText: Self.detail(of: section))
            shelf.setItems(section.items.map { card($0, in: section.bucket) })
            visible.append(shelf)
        }
        page.setSections(visible)
        let live = Set(fresh.sections.map(\.id))
        for id in shelves.keys where !live.contains(id) { shelves[id] = nil }
    }

    private func renderAccount() {
        guard hasLoaded else {
            state.isHidden = false
            state.show(.loading(title: nil))
            return
        }
        let shown = WebHistoryGuide.filtered(accountEntries, query: query)
        entries = Dictionary(shown.map { (WebCards.prefix + $0.id, $0) }, uniquingKeysWith: { first, _ in first })
        guard !shown.isEmpty else {
            showEmpty(hasHistory: !accountEntries.isEmpty)
            return
        }
        state.isHidden = true
        let shelf = shelf(id: "account", collapsedLines: 6)
        shelf.header = SectionHeader(title: WebHistoryCopy.accountSection, secondaryText: Self.count(shown.count))
        shelf.setItems(shown.map { WebCards.card($0) })
        page.setSections([heading, chips, status, shelf])
        hasRendered = true
    }

    private func showEmpty(hasHistory: Bool) {
        shelves = [:]
        page.setSections([heading, chips, status])
        state.isHidden = false
        if !hasHistory {
            state.show(.empty(title: WebHistoryCopy.emptyTitle, message: WebHistoryCopy.emptyMessage, symbol: "clock.arrow.circlepath", action: nil))
        } else {
            let message = query.isEmpty ? WebHistoryCopy.noneInFilter : WebHistoryCopy.noMatches(for: query)
            state.show(.empty(title: WebHistoryCopy.noMatchesTitle, message: message, symbol: "magnifyingglass",
                              action: .init(title: WebHistoryCopy.showAll) { [weak self] in
                                  self?.filter = .all
                                  self?.query = ""
                                  self?.render()
                              }))
        }
    }

    private func card(_ watch: WebWatch, in bucket: WebHistoryGuide.Bucket) -> CardItem {
        var card = WebCards.card(watch.entry)
        card.canToggleWatched = false
        var parts = [WebHistoryCopy.when(watch.watchedAt, in: bucket)]
        if !watch.isFinished, watch.position >= WebLibrary.worthResuming, let left = DetailFormat.remaining(position: watch.position, duration: watch.duration) {
            parts.append(left)
        }
        card.detail = parts.joined(separator: " · ")
        return card
    }

    private func renderChrome() {
        let library = WebService.shared.library
        var listed: [ChipRowView.Chip] = []
        if source == .library {
            let unfinished = WebHistoryGuide.unfinished(in: library.history)
            listed.append(.init(id: ChipID.resume, title: String(localized: "Resume", comment: "History: plays the videos left half way, one after another"),
                                symbol: "play.fill", isDimmed: unfinished.isEmpty))
            for option in WebHistoryFilter.allCases {
                listed.append(.init(id: ChipID.filter + option.rawValue, title: WebHistoryCopy.title(of: option), isSelected: filter == option))
            }
        }
        listed.append(.init(id: ChipID.search, title: query.isEmpty ? String(localized: "Search", comment: "History: opens the search of the history")
                                                                    : "“\(query)”", symbol: "magnifyingglass", isSelected: !query.isEmpty))
        if source == .library {
            listed.append(.init(id: ChipID.clear, title: String(localized: "Clear", comment: "History: opens a menu of ways to take watches out"),
                                isDimmed: library.history.isEmpty, opensMenu: true))
            if !undo.isEmpty {
                listed.append(.init(id: ChipID.undo, title: String(localized: "Undo Clear (\(undo.count))", comment: "History: puts back the watches just cleared"),
                                    symbol: "arrow.uturn.backward"))
            }
            if WebSettings.cookiesBrowser != nil {
                listed.append(.init(id: ChipID.account, title: String(localized: "On Your Account", comment: "History: opens the signed-in account's own history on the site"),
                                    symbol: "person.crop.circle"))
            }
        }
        chips.setChips(listed)
        heading.summary = summary()
        if source == .library, !query.isEmpty || filter != .all, !guide.isEmpty {
            status.show(WebHistoryCopy.showing(count: guide.count, of: library.history.count), busy: false)
        } else {
            status.show(nil, busy: false)
        }
    }

    private func summary() -> String? {
        switch source {
        case .library:
            let all = WebHistoryGuide(history: WebService.shared.library.history)
            guard !all.isEmpty else { return nil }
            guard let time = HomeFormat.runtime(all.watchedSeconds) else { return Self.count(all.count) }
            return String(localized: "\(Self.count(all.count)) · \(time) watched", comment: "Under the History's title: how many videos and how long they were watched")
        case .account:
            return accountEntries.isEmpty ? nil : Self.count(accountEntries.count)
        }
    }

    private func choose(_ id: String) {
        if id.hasPrefix(ChipID.filter), let option = WebHistoryFilter(rawValue: String(id.dropFirst(ChipID.filter.count))) {
            filter = option
            hasRendered = false
            render()
            page.setOffset(0, animated: false)
            return
        }
        switch id {
        case ChipID.resume: resume()
        case ChipID.search: beginSearch()
        case ChipID.clear: presentClearMenu()
        case ChipID.undo:
            WebService.shared.library.restoreToHistory(undo)
            undo = []
            hasRendered = false
            render()
        case ChipID.account: rootView?.push(WebHistoryScreen(source: .account))
        default: break
        }
    }

    private func resume() {
        let unfinished = WebHistoryGuide.unfinished(in: WebService.shared.library.history).map(\.entry)
        guard let first = unfinished.first else { return }
        WebActions.play(first, queue: Array(unfinished.dropFirst()), from: self)
    }

    private func presentClearMenu() {
        guard let window else { return }
        let history = WebService.shared.library.history
        let calendar = Calendar.current
        let today = history.filter { calendar.isDateInToday($0.watchedAt) }.count
        let cutoff = calendar.date(byAdding: .day, value: -30, to: Date()) ?? Date()
        let older = history.filter { $0.watchedAt < cutoff }.count
        var items: [MenuView.Item] = []
        if today > 0 {
            items.append(.init(id: "today", title: String(localized: "Clear Today (\(today))", comment: "History: takes out what was watched today"), symbol: "clock"))
        }
        if older > 0 {
            items.append(.init(id: "older", title: String(localized: "Clear Older Than 30 Days (\(older))", comment: "History: takes out what was watched more than thirty days ago"),
                               symbol: "calendar"))
        }
        items.append(.init(id: "all", title: String(localized: "Clear All (\(history.count))…", comment: "History: takes out everything, after asking"), symbol: "trash"))
        let menu = MenuView(title: String(localized: "Clear", comment: "History: menu of ways to take watches out"), items: items,
                            anchor: chips.frameInWindow(of: ChipID.clear) ?? frameInWindow)
        menu.onSelect = { [weak self] item in
            switch item.id {
            case "today": self?.clear { calendar.isDateInToday($0.watchedAt) }
            case "older": self?.clear { $0.watchedAt < cutoff }
            case "all": self?.confirmClearAll()
            default: break
            }
        }
        menu.present(in: window)
    }

    private func confirmClearAll() {
        guard let window else { return }
        AlertView.confirm(title: WebHistoryCopy.clearAllTitle, message: WebHistoryCopy.clearAllMessage, confirm: WebHistoryCopy.clearAllConfirm, in: window) { [weak self] in
            self?.clear { _ in true }
        }
    }

    /// Takes out the watches `isIncluded` names, keeping them for Undo.
    private func clear(_ isIncluded: (WebWatch) -> Bool) {
        let removed = WebService.shared.library.removeFromHistory(where: isIncluded)
        guard !removed.isEmpty else { return }
        undo = removed
        hasRendered = false
        render()
    }

    override func layoutSubviews() {
        page.topInset = Theme.current.metrics.tabBarClearance
        page.frame = bounds
        state.frame = bounds
    }

    override func draw(_ context: inout DrawContext) {
        context.fill(bounds, color: Theme.current.palette.canvas)
    }
}

private extension WebHistoryScreen {
    /// A day shows three lines of cards until it is opened, a month two.
    static func collapsedLines(of bucket: WebHistoryGuide.Bucket) -> Int {
        if case .month = bucket { return 2 }
        return 3
    }

    static func count(_ videos: Int) -> String {
        videos == 1 ? String(localized: "1 video", comment: "Count under a web list's title")
                    : String(localized: "\(videos) videos", comment: "Count under a web list's title")
    }

    static func detail(of section: WebHistoryGuide.Section) -> String {
        guard let time = HomeFormat.runtime(section.watchedSeconds) else { return count(section.items.count) }
        return String(localized: "\(count(section.items.count)) · \(time) watched", comment: "A History day or month: how many videos and how long they were watched")
    }
}

/// The words of the History.
enum WebHistoryCopy {
    static let title = String(localized: "History")
    static let recent = String(localized: "Recently Watched", comment: "YouTube row: the videos watched last")
    static let accountTitle = String(localized: "Account History", comment: "Title of the signed-in account's own watch history on the site")
    static let accountSection = String(localized: "Watched on Your Account", comment: "History: the heading over the videos of the signed-in account's own history")
    static let searchTitle = String(localized: "Search History", comment: "Title of the panel that asks what to look for in the history")
    static let searchMessage = String(localized: "Words from a title or a channel’s name.", comment: "Explains what the History search takes")
    static let searchPlaceholder = String(localized: "Search your history", comment: "Placeholder of the History search")
    static let emptyTitle = String(localized: "No History Yet", comment: "Empty History")
    static let emptyMessage = String(localized: "Videos you watch show up here.", comment: "Empty web history")
    static let noMatchesTitle = String(localized: "No Matches", comment: "The History search or filter found nothing")
    static let noneInFilter = String(localized: "Nothing in your history fits this filter yet.", comment: "The History filter shows nothing")
    static let showAll = String(localized: "Show All", comment: "History: clears the filter and the search")
    static let clearAllTitle = String(localized: "Clear Your History?", comment: "History: asks before taking out everything")
    static let clearAllMessage = String(localized: "This forgets every web video you watched and where you stopped in it. You can undo it until you leave the page.",
                                        comment: "History: what clearing everything does")
    static let clearAllConfirm = String(localized: "Clear All", comment: "History: button that confirms taking out everything")

    static func noMatches(for query: String) -> String {
        String(localized: "Nothing in your history matches “\(query)”.", comment: "The History search found nothing")
    }

    static func showing(count: Int, of total: Int) -> String {
        String(localized: "Showing \(count) of \(total) videos.", comment: "History: how many of the watches a filter or search shows")
    }

    static func title(of filter: WebHistoryFilter) -> String {
        switch filter {
        case .all: String(localized: "All", comment: "History filter: every video")
        case .inProgress: String(localized: "In Progress", comment: "History filter: videos left half way")
        case .watched: String(localized: "Watched", comment: "History filter: videos watched to the end")
        case .shorts: String(localized: "Shorts", comment: "History filter: vertical clips")
        }
    }

    static func title(of bucket: WebHistoryGuide.Bucket) -> String {
        switch bucket {
        case .today: String(localized: "Today", comment: "History: what was watched today")
        case .yesterday: String(localized: "Yesterday", comment: "History: what was watched yesterday")
        case .day(let date): date.formatted(Date.FormatStyle().weekday(.wide).locale(Formatters.displayLocale)).localizedCapitalized
        case .month(let date): date.formatted(Date.FormatStyle().month(.wide).year().locale(Formatters.displayLocale)).localizedCapitalized
        }
    }

    /// When a watch happened, as its section says it: the time of day within a week, the date beyond.
    static func when(_ date: Date, in bucket: WebHistoryGuide.Bucket) -> String {
        if case .month = bucket {
            return date.formatted(Date.FormatStyle().month(.abbreviated).day().locale(Formatters.displayLocale))
        }
        return date.formatted(Date.FormatStyle(date: .omitted, time: .shortened).locale(Formatters.displayLocale))
    }
}
