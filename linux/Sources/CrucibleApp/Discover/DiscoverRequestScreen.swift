import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The request sheet for a Discover title (`DiscoveryRequestSheet`): the title's poster, year and where it stands in Seerr,
/// the seasons a show is missing, the request itself and the Trakt watchlist it may join. A title is asked about by its
/// TMDB id and looked up by name and year when Trakt sends none; without Seerr the sheet says so and points at its
/// settings, and without Trakt the watchlist is explained rather than hidden. A request that lands leaves the sheet open
/// on the state it produced, and no path leaves a spinner behind.
@MainActor
final class DiscoverRequestScreen: SettingsScaffold {
    private enum RowID {
        static let submit = "discover.request.submit"
        static let withdraw = "discover.request.withdraw"
        static let selectAll = "discover.request.selectAll"
        static let watchlist = "discover.request.watchlist"
        static let setup = "discover.request.setup"
        static let retry = "discover.request.retry"
        static let message = "discover.request.message"
        static let state = "discover.request.state"
        static let onlyAllSeasons = "discover.request.onlyAllSeasons"
        static let missingNote = "discover.request.missingNote"
        static let seasonPrefix = "discover.request.season."
    }

    private let item: DiscoveryItem
    private let api: APIClient
    private let panel = ContextPanel(content: .init(symbol: "plus.circle", title: ""))
    private let poster: DiscoverRequestPoster
    private var state: SeerrTitleState?
    private var failure: String?
    private var selected = Set<Int>()
    private var watchlisted = false
    private var isWorking = false
    private var isTogglingWatchlist = false
    private var loadTask: Task<Void, Never>?
    private var submitTask: Task<Void, Never>?
    private var watchlistTask: Task<Void, Never>?
    private var toggleTask: Task<Void, Never>?
    private var observers: [NSObjectProtocol] = []
    private var seerrObserver: UUID?
    private var traktObserver: UUID?

    init(_ item: DiscoveryItem, api: APIClient) {
        self.item = item
        self.api = api
        poster = DiscoverRequestPoster(source: DiscoverArt.poster(item))
        super.init(title: SeerrCopy.request)
        panel.wellView = poster
        installContext(panel)
        render()
    }

    isolated deinit {
        loadTask?.cancel()
        submitTask?.cancel()
        watchlistTask?.cancel()
        toggleTask?.cancel()
        observers.forEach(NotificationCenter.default.removeObserver)
        if let seerrObserver { SeerrAccount.shared.stopObserving(seerrObserver) }
        if let traktObserver { TraktAccount.shared.stopObserving(traktObserver) }
    }

    /// Pushes the sheet for `item`, which is the one home for its request state whether or not Seerr is connected.
    static func open(item: DiscoveryItem, api: APIClient, from screen: ScreenView) {
        screen.navigation?.push(DiscoverRequestScreen(item, api: api))
    }

    override var preferredFocusView: View? {
        guard !rows.isHidden else { return super.preferredFocusView }
        guard let id = primaryRowID, let row = rows.row(id: id), let item = rows.items.first(where: { $0.id == id }),
              item.isEnabled, !item.isStatic else { return super.preferredFocusView }
        return row
    }

    // MARK: - Appearing

    override func screenDidAppear() {
        startObserving()
        observeAccounts()
        refreshWatchlist()
        guard SeerrAccount.shared.isConnected else {
            state = nil
            failure = nil
            isTogglingWatchlist = false
            render()
            presentState(nil)
            restoreFocus()
            return
        }
        load(refresh: true)
    }

    override func screenWillDisappear() {
        isWorking = false
        loadTask?.cancel()
        loadTask = nil
        submitTask?.cancel()
        submitTask = nil
        watchlistTask?.cancel()
        watchlistTask = nil
        toggleTask?.cancel()
        toggleTask = nil
        isTogglingWatchlist = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers.removeAll()
        if let seerrObserver { SeerrAccount.shared.stopObserving(seerrObserver) }
        seerrObserver = nil
        if let traktObserver { TraktAccount.shared.stopObserving(traktObserver) }
        traktObserver = nil
    }

    // MARK: - Loading

    /// Reads where the title stands, or where it would be asked about: the TMDB id from Trakt, else the one hit a lookup
    /// by name and year finds, never a guess. A refresh keeps the rows on screen until the answer lands.
    private func load(refresh: Bool) {
        loadTask?.cancel()
        guard SeerrAccount.shared.isConnected else {
            state = nil
            failure = nil
            render()
            presentState(nil)
            return
        }
        failure = nil
        let hadState = state != nil
        if state == nil {
            presentState(.loading(title: nil))
        } else {
            render()
        }
        let item = item
        loadTask = Task { [weak self] in
            let tmdb: Int?
            if let known = item.ids.tmdb {
                tmdb = known
            } else {
                let hits = await SeerrTitles.shared.search(item.title)
                tmdb = hits.first { $0.kind == item.seerrKind && (item.year == nil || $0.year == item.year) }?.tmdbID
            }
            guard !Task.isCancelled, let self else { return }
            guard let tmdb else {
                self.state = nil
                self.failure = SeerrCopy.notIdentified
                self.render()
                self.presentState(nil)
                self.restoreFocus()
                return
            }
            do {
                let found = try await SeerrTitles.shared.state(tmdbID: tmdb, kind: item.seerrKind, refresh: refresh)
                guard !Task.isCancelled else { return }
                self.state = found
                self.failure = nil
                self.selected = Set(found.requestableSeasons)
                self.render()
                self.presentState(nil)
                if !hadState { self.restoreFocus() }
                let checked = await SeerrTitles.shared.checked(found, api: self.api).state
                guard !Task.isCancelled, checked != self.state, self.state?.requestableSeasons == found.requestableSeasons else { return }
                self.state = checked
                self.render()
            } catch {
                guard !Task.isCancelled else { return }
                self.fail(error)
            }
        }
    }

    /// A load that failed with a state on screen keeps it and says so; without one the error state carries the retry.
    private func fail(_ error: Error) {
        if state != nil {
            render()
            alert(String(localized: "Couldn’t Load", comment: "Title of the alert when a Discover title's request state could not be read"),
                  error.localizedDescription)
            return
        }
        presentState(.error(title: String(localized: "Couldn’t Load", comment: "Title of the alert when a Discover title's request state could not be read"),
                            message: error.localizedDescription,
                            retryTitle: String(localized: "Try Again", comment: "Button that tries reading a Discover title's request state again"),
                            retry: { [weak self] in self?.load(refresh: true) }))
    }

    private func restoreFocus() {
        guard containsFocus || window?.focusedView == nil, let target = preferredFocusView else { return }
        window?.focus.focus(target, animated: false)
    }

    private var primaryRowID: String? {
        if !SeerrAccount.shared.isConnected {
            return rows.items.contains { $0.id == RowID.setup } ? RowID.setup : RowID.watchlist
        }
        if failure != nil { return RowID.retry }
        guard let state else { return nil }
        let permissions = SeerrAccount.shared.permissions
        if state.canRequest(with: permissions) { return RowID.submit }
        if state.ownPendingRequest != nil { return RowID.withdraw }
        if state.kind == .tv, partial, !state.requestableSeasons.isEmpty { return RowID.selectAll }
        return RowID.watchlist
    }

    // MARK: - Rows

    private func render() {
        updatePoster()
        renderPanel()
        setRows(rowItems())
    }

    private func rowItems() -> [RowItem] {
        guard SeerrAccount.shared.isConnected else { return disconnectedRows() }
        var items: [RowItem] = []
        if let failure {
            items.append(RowItem(id: RowID.message, title: failure, symbol: "info.circle", isStatic: true))
            items.append(RowItem(id: RowID.retry, title: String(localized: "Retry", comment: "Button that asks Seerr for a Discover title again"),
                                 symbol: "arrow.clockwise"))
            items.append(watchlistRow())
            return items
        }
        guard let state else { return [] }
        let permissions = SeerrAccount.shared.permissions
        if state.canRequest(with: permissions) {
            items.append(RowItem(id: RowID.submit, title: isWorking ? SeerrCopy.requesting : requestTitle, symbol: "plus.circle",
                                 isEnabled: canSubmit))
        } else if !permissions.canRequest(state.kind), needsRequest(state) {
            items.append(RowItem(id: RowID.message, title: SeerrError.notAllowed.localizedDescription, symbol: "info.circle", isStatic: true))
        }
        if state.ownPendingRequest != nil {
            items.append(RowItem(id: RowID.withdraw, title: SeerrCopy.withdraw, symbol: "xmark.circle", isDestructive: true,
                                 isEnabled: !isWorking))
        }
        if state.kind == .tv, !state.seasons.isEmpty {
            if partial, !state.requestableSeasons.isEmpty {
                items.append(RowItem(id: RowID.selectAll, title: selectAllTitle, symbol: "checkmark.circle",
                                     accessory: allMissingSelected ? .checkmark : .none, isEnabled: !isWorking))
            }
            items += state.seasons.map(seasonRow)
            if !partial, !state.requestableSeasons.isEmpty {
                items.append(RowItem(id: RowID.onlyAllSeasons, title: SeerrCopy.onlyAllSeasons, symbol: "info.circle", isStatic: true))
            }
            if !state.partlyAvailableSeasons.isEmpty {
                items.append(RowItem(id: RowID.missingNote, title: SeerrCopy.missingNote, symbol: "info.circle", isStatic: true))
            }
        }
        if state.availability != .notRequested {
            items.append(RowItem(id: RowID.state, title: SeerrCopy.label(state.availability), subtitle: SeerrCopy.detail(state.availability),
                                 symbol: Symbol(SeerrCopy.symbol(state.availability)), isStatic: true))
        }
        items.append(watchlistRow())
        return items
    }

    /// Without Seerr: why requests are off and where to turn them on, beside the watchlist that works either way.
    private func disconnectedRows() -> [RowItem] {
        var items: [RowItem] = []
        switch SeerrAccount.shared.status {
        case .restricted:
            items.append(RowItem(id: RowID.message, title: SeerrCopy.restricted, symbol: "info.circle", isStatic: true))
        case .needsReconnect:
            items.append(RowItem(id: RowID.message, title: SeerrCopy.needsReconnect, symbol: "info.circle", isStatic: true))
            items.append(setupRow())
        default:
            items.append(RowItem(id: RowID.message, title: SeerrCopy.notConnectedTitle, symbol: "info.circle", isStatic: true))
            items.append(setupRow())
        }
        items.append(watchlistRow())
        return items
    }

    private func setupRow() -> RowItem {
        RowItem(id: RowID.setup, title: SeerrCopy.setUp, subtitle: SeerrCopy.tagline, symbol: "gearshape", accessory: .chevron)
    }

    /// The Trakt watchlist as it stands, a switch while Trakt is connected and an explanation when it is not.
    private func watchlistRow() -> RowItem {
        let connected = TraktAccount.shared.isConnected && item.ids.trakt != nil
        return RowItem.onOff(id: RowID.watchlist, title: DiscoveryCopy.addToTraktWatchlist,
                             subtitle: connected ? DiscoveryCopy.traktWatchlistNote : DiscoveryCopy.noTraktWatchlist,
                             isOn: watchlisted, symbol: watchlisted ? "bookmark.fill" : "bookmark", isEnabled: connected)
    }

    private func seasonRow(_ season: SeerrSeasonState) -> RowItem {
        let requestable = season.status == .missing
        let chosen = requestable && partial && selected.contains(season.number)
        let episodes = season.episodeCount.map {
            String(localized: "\($0) episodes", comment: "Number of episodes in a season")
        }
        return RowItem(id: RowID.seasonPrefix + String(season.number), title: SeerrCopy.seasonName(season),
                       subtitle: [SeerrCopy.seasonStatus(season.status), episodes].compactMap { $0 }.joined(separator: " · "),
                       symbol: seasonSymbol(season.status), accessory: chosen ? .checkmark : .none,
                       isEnabled: !isWorking, isStatic: !requestable || !partial)
    }

    private func seasonSymbol(_ status: SeerrSeasonState.Status) -> Symbol {
        switch status {
        case .missing: return "circle"
        case .requested: return "hourglass"
        case .processing: return "arrow.down.circle"
        case .partiallyAvailable: return "circle.lefthalf.filled"
        case .available: return "play.circle"
        }
    }

    private var selectAllTitle: String {
        String(localized: "Select All Missing", comment: "Row in the Discover request sheet that picks every season the server lacks")
    }

    // MARK: - The panel

    /// What the title is about, left out while the viewer has it blurred, since the panel cannot blur a part of its words.
    private var plainOverview: String? {
        guard !CoverBook.shared.covers(.synopses, of: CoverSubject(item)) else { return nil }
        return (state?.overview ?? item.overview)?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func renderPanel() {
        let year = state?.year ?? item.year
        let subtitle = [item.kind.singularTitle, year.map(String.init)].compactMap { $0 }.joined(separator: " · ")
        let notice: String? = switch SeerrAccount.shared.status {
        case .disconnected: SeerrCopy.notConnectedMessage
        case .needsReconnect: SeerrCopy.needsReconnect
        case .restricted: SeerrCopy.restricted
        default: nil
        }
        let body = [notice, plainOverview].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: "\n\n")
        panel.content = .init(symbol: "plus.circle", title: state?.title ?? item.title, subtitle: subtitle,
                              status: availabilityText, statusColor: availabilityColor,
                              body: body.isEmpty ? nil : body)
    }

    private var availabilityText: String? {
        if let state { return SeerrCopy.cardLabel(state.availability) }
        guard let known = DiscoveryAvailabilityBook.shared.cached(for: item) else { return nil }
        return DiscoveryCopy.badge(known)
    }

    private var availabilityColor: Color? {
        let palette = Theme.current.palette
        guard let availability = state?.availability ?? DiscoveryAvailabilityBook.shared.cached(for: item)?.seerr else { return nil }
        switch availability {
        case .notRequested: return nil
        case .available: return palette.accent
        case .partiallyAvailable: return palette.statusOK
        case .pending, .approved, .downloading: return Brand.trakt
        case .declined, .failed, .blocklisted: return palette.destructive
        }
    }

    /// Seerr's own poster stands in when Trakt sent none for the title.
    private func updatePoster() {
        guard item.posterURL == nil, let base = SeerrAccount.shared.connection?.address,
              let url = SeerrImage.poster(state?.posterPath, base: base) else { return }
        poster.source = ArtworkSource.url(url)
    }

    // MARK: - Requesting

    private var partial: Bool {
        SeerrAccount.shared.connection?.partialRequests ?? true
    }

    private var canSubmit: Bool {
        guard let state, !isWorking, state.canRequest(with: SeerrAccount.shared.permissions) else { return false }
        if state.kind == .tv, partial { return !selected.isEmpty }
        return true
    }

    private var requestTitle: String {
        guard let state, state.kind == .tv else { return SeerrCopy.request }
        let count = partial ? selected.count : state.requestableSeasons.count
        guard count > 0, count != state.seasons.count else { return SeerrCopy.request }
        return SeerrCopy.requestSeasons(count)
    }

    private var allMissingSelected: Bool {
        guard let state else { return false }
        let missing = Set(state.requestableSeasons)
        return !missing.isEmpty && missing.isSubset(of: selected)
    }

    /// Whether the title still has to be asked for: a movie nobody asked for or that was declined, or a show with a season
    /// the server lacks.
    private func needsRequest(_ state: SeerrTitleState) -> Bool {
        switch state.kind {
        case .movie: return state.availability == .notRequested || state.availability == .declined
        case .tv: return !state.requestableSeasons.isEmpty
        }
    }

    private func submit() {
        guard let state, canSubmit else { return }
        isWorking = true
        render()
        let seasons = state.kind == .tv && partial ? Array(selected).sorted() : nil
        submitTask?.cancel()
        submitTask = Task { [weak self] in
            do {
                let updated = try await SeerrTitles.shared.request(state, seasons: seasons)
                guard !Task.isCancelled, let self else { return }
                self.finish(updated)
                guard self.watchlisted, TraktAccount.shared.isConnected, self.item.ids.trakt != nil else { return }
                do {
                    try await DiscoveryStore.shared.setWatchlist(true, for: self.item)
                } catch {
                    MidgarLog.notice("Requested title not added to the Trakt watchlist: \(error.localizedDescription)", category: .trakt)
                }
            } catch SeerrError.alreadyRequested {
                guard !Task.isCancelled, let self else { return }
                self.isWorking = false
                self.render()
                self.load(refresh: true)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isWorking = false
                self.render()
                self.alert(DiscoveryCopy.requestFailed, error.localizedDescription)
            }
        }
    }

    private func withdraw() {
        guard let state, let request = state.ownPendingRequest, !isWorking else { return }
        isWorking = true
        render()
        submitTask?.cancel()
        submitTask = Task { [weak self] in
            do {
                let updated = try await SeerrTitles.shared.withdraw(request, of: state)
                guard !Task.isCancelled, let self else { return }
                self.finish(updated)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isWorking = false
                self.render()
                self.alert(String(localized: "Couldn’t Update", comment: "Title of the alert when a Seerr request could not be withdrawn"),
                           error.localizedDescription)
            }
        }
    }

    /// Adopts where the title stands after a request or a withdrawal, keeps the sheet open, forgets the badge's older
    /// answer and selects whatever is left to ask for next.
    private func finish(_ updated: SeerrTitleState) {
        isWorking = false
        state = updated
        selected = Set(updated.requestableSeasons)
        DiscoveryAvailabilityBook.shared.invalidate(item)
        render()
        presentState(nil)
        restoreFocus()
    }

    // MARK: - Seasons

    private func toggleSeason(_ number: Int) {
        guard !isWorking else { return }
        if selected.contains(number) {
            selected.remove(number)
        } else {
            selected.insert(number)
        }
        render()
    }

    private func toggleAllMissing() {
        guard let state, !isWorking else { return }
        let missing = Set(state.requestableSeasons)
        if missing.isSubset(of: selected) {
            selected.subtract(missing)
        } else {
            selected.formUnion(missing)
        }
        render()
    }

    // MARK: - Watchlist

    private func refreshWatchlist() {
        guard TraktAccount.shared.isConnected, item.ids.trakt != nil else {
            watchlisted = false
            render()
            return
        }
        watchlistTask?.cancel()
        let item = item
        watchlistTask = Task { [weak self] in
            let listed = await DiscoveryStore.shared.watchlistContains(item)
            guard !Task.isCancelled, let self, !self.isTogglingWatchlist, listed != self.watchlisted else { return }
            self.watchlisted = listed
            self.render()
        }
    }

    private func toggleWatchlist() {
        guard !isTogglingWatchlist, TraktAccount.shared.isConnected, item.ids.trakt != nil else { return }
        watchlistTask?.cancel()
        let wanted = !watchlisted
        watchlisted = wanted
        isTogglingWatchlist = true
        render()
        let item = item
        toggleTask?.cancel()
        toggleTask = Task { [weak self] in
            do {
                try await DiscoveryStore.shared.setWatchlist(wanted, for: item)
                guard !Task.isCancelled, let self else { return }
                self.isTogglingWatchlist = false
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.isTogglingWatchlist = false
                self.watchlisted = !wanted
                self.render()
                self.alert(String(localized: "Couldn’t Update", comment: "Title of the alert when a Trakt watchlist change failed"),
                           error.localizedDescription)
            }
        }
    }

    // MARK: - Observing

    private func startObserving() {
        guard observers.isEmpty else { return }
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in
                    guard let self, !self.isWorking else { return }
                    self.load(refresh: true)
                }
            },
            center.addObserver(forName: .traktWatchlistChanged, object: nil, queue: .main) { [weak self] note in
                let changed = (note.object as? DiscoveryItem)?.id
                Task { @MainActor [weak self] in
                    guard let self, !self.isTogglingWatchlist, changed == nil || changed == self.item.id else { return }
                    self.refreshWatchlist()
                }
            },
        ]
    }

    private func observeAccounts() {
        if seerrObserver == nil {
            seerrObserver = SeerrAccount.shared.observe { [weak self] in self?.seerrChanged() }
        }
        if traktObserver == nil {
            traktObserver = TraktAccount.shared.observe { [weak self] in self?.traktChanged() }
        }
    }

    private func seerrChanged() {
        if SeerrAccount.shared.isConnected {
            load(refresh: true)
        } else {
            state = nil
            failure = nil
            isWorking = false
            render()
            presentState(nil)
            restoreFocus()
        }
    }

    private func traktChanged() {
        refreshWatchlist()
        render()
    }

    // MARK: - Actions

    override func rowSelected(_ id: String) {
        switch id {
        case RowID.submit: submit()
        case RowID.withdraw: withdraw()
        case RowID.selectAll: toggleAllMissing()
        case RowID.watchlist: toggleWatchlist()
        case RowID.setup: navigation?.push(SeerrSettingsScreen(api: api))
        case RowID.retry: load(refresh: true)
        default:
            guard id.hasPrefix(RowID.seasonPrefix), partial, let number = Int(id.dropFirst(RowID.seasonPrefix.count)),
                  state?.requestableSeasons.contains(number) == true else { return }
            toggleSeason(number)
        }
    }

    private func alert(_ title: String, _ message: String?) {
        guard let window else { return }
        AlertView.notice(title: title, message: message, in: window)
    }
}

/// A title's poster in the request sheet's icon well: a portrait picture centred in the square, cropped to fill its own
/// frame rather than the well's, with the panel's surface showing beside it.
@MainActor
final class DiscoverRequestPoster: View {
    private let artwork = ArtworkView()

    var source: ArtworkSource? {
        didSet { artwork.source = source }
    }

    init(source: ArtworkSource?) {
        self.source = source
        super.init()
        artwork.source = source
        artwork.cornerRadius = Theme.current.metrics.cardCornerRadius
        addSubview(artwork)
    }

    override func layoutSubviews() {
        let width = min(frame.width, (frame.height * 2 / 3).rounded())
        artwork.frame = Rect(x: ((frame.width - width) / 2).rounded(), y: 0, width: width, height: frame.height)
    }
}
