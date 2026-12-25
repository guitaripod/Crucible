import CrucibleCore
import CrucibleUI
import Foundation
import Kiln
import MidgarCore

/// The viewer's Seerr requests (`TVSeerrRequestsViewController`); whoever approves requests also sees everyone's and
/// decides on them here: approve, decline, retry, withdraw or remove, and open what has arrived.
@MainActor
final class SeerrRequestsScreen: SettingsScaffold {
    private enum Filter: Int, CaseIterable {
        case mine, everyone, awaiting

        var title: String {
            switch self {
            case .mine: return SeerrCopy.myRequests
            case .everyone: return SeerrCopy.everyone
            case .awaiting: return SeerrCopy.awaiting
            }
        }
    }

    private static let filterID = "seerr.requests.filter"
    private static let prefix = "seerr.requests."
    private static let reportPrefix = "seerr.reports."

    private let api: APIClient
    private let panel = ContextPanel(content: .init(symbol: "tray.full", title: SeerrCopy.requests))
    private var entries: [SeerrRequestEntry] = []
    /// Seasons reported missing that are still open, listed after the requests.
    private var reports: [SeerrMissingReportEntry] = []
    private var filter = ViewChoices.load("seerr.requests.filter", fallback: Filter.mine) {
        didSet { ViewChoices.save(filter, key: "seerr.requests.filter") }
    }
    private var loaded = false
    private var loadTask: Task<Void, Never>?
    private var changeObserver: (any NSObjectProtocol)?
    private var arrivalsObserver: (any NSObjectProtocol)?

    init(api: APIClient) {
        self.api = api
        super.init(title: SeerrCopy.requests)
        panel.wellView = BrandMarkView("seerr")
        installContext(panel)
        render()
    }

    override func screenDidAppear() {
        if changeObserver == nil {
            changeObserver = NotificationCenter.default.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.reload() }
            }
        }
        if arrivalsObserver == nil {
            arrivalsObserver = NotificationCenter.default.addObserver(forName: .seerrArrivalsChanged, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.downloadsMoved() }
            }
        }
        reload()
    }

    override func screenWillDisappear() {
        loadTask?.cancel()
        for observer in [changeObserver, arrivalsObserver].compactMap({ $0 }) { NotificationCenter.default.removeObserver(observer) }
        changeObserver = nil
        arrivalsObserver = nil
    }

    /// Redraws the list with each request's downloads as the torrent client says now.
    private func downloadsMoved() {
        guard loaded else { return }
        entries = entries.map { $0.fused() }
        render()
    }

    /// Loads the list for the current filter; a newer load cancels an older one, so a slow answer never replaces a newer list.
    private func reload() {
        let scope: SeerrRequests.Scope = filter == .mine ? .mine : .everyone
        let pendingOnly = filter == .awaiting
        if !loaded { presentState(.loading(title: nil)) }
        loadTask?.cancel()
        loadTask = Task { [weak self] in
            do {
                async let reports = pendingOnly ? [] : SeerrRequests.shared.missingReports()
                let entries = try await SeerrRequests.shared.load(scope: scope, pendingOnly: pendingOnly)
                let found = await reports
                guard !Task.isCancelled, let self else { return }
                self.entries = entries
                self.reports = found
                self.loaded = true
                self.render()
                self.presentState(nil)
            } catch {
                guard !Task.isCancelled, let self else { return }
                self.entries = []
                self.loaded = true
                self.presentState(.error(title: String(localized: "Couldn’t Load"), message: error.localizedDescription,
                                         retryTitle: String(localized: "Try Again"), retry: { [weak self] in self?.reload() }))
            }
        }
    }

    private func render() {
        let connection = SeerrAccount.shared.connection?.displayName
        panel.content = .init(symbol: "tray.full", title: SeerrCopy.requests, subtitle: connection)
        var items: [RowItem] = []
        let sortable = SortableList.requests
        SortMenu.show(sortable.menu(for: entries), on: heading) { [weak self] key in
            sortable.select(key: key)
            self?.render()
        }
        if SeerrAccount.shared.managesRequests {
            items.append(RowItem(id: Self.filterID, title: String(localized: "Show", comment: "Apple TV row that switches which Seerr requests are listed"),
                                 value: filter.title, symbol: "line.3.horizontal.decrease.circle", accessory: .chevron))
        }
        if loaded, entries.isEmpty, reports.isEmpty {
            items.append(RowItem(id: "seerr.requests.empty", title: SeerrCopy.noRequestsTitle, subtitle: SeerrCopy.noRequestsText, symbol: "tray", isStatic: true))
        }
        for entry in sortable.sorted(entries) {
            var lines = [[SeerrCopy.label(entry.availability), entry.seasonsLabel].compactMap { $0 }.joined(separator: " · ")]
            if let detail = SeerrCopy.detail(entry.availability) { lines.append(detail) }
            let unfetched = entry.unfetchedSince()
            if let unfetched { lines.append(SeerrCopy.notFetched(since: unfetched)) }
            if !entry.isMine, let name = entry.request.requestedBy?.name { lines.append(SeerrCopy.requestedBy(name)) }
            let hasActions = entry.ratingKey != nil || !actions(for: entry).isEmpty
            items.append(RowItem(id: Self.prefix + String(entry.id), title: [entry.title, entry.year.map(String.init)].compactMap { $0 }.joined(separator: " · "),
                                 subtitle: lines.joined(separator: " · "),
                                 symbol: unfetched != nil ? "exclamationmark.triangle" : Symbol(SeerrCopy.symbol(entry.availability)),
                                 accessory: hasActions ? .chevron : .none, isStatic: !hasActions))
        }
        for report in reports {
            items.append(RowItem(id: Self.reportPrefix + report.id, title: [report.title, report.year.map(String.init)].compactMap { $0 }.joined(separator: " · "),
                                 subtitle: ([SeerrCopy.reportedMissing, report.detail] + [report.unfetchedSince().map { SeerrCopy.notFetched(since: $0) }].compactMap { $0 })
                                    .joined(separator: " · "),
                                 symbol: report.unfetchedSince() != nil ? "exclamationmark.triangle" : "exclamationmark.bubble",
                                 accessory: report.ratingKey != nil ? .chevron : .none, isStatic: report.ratingKey == nil))
        }
        setRows(items)
    }

    /// What can be done with `entry`: a manager approves or declines what waits and retries what failed; the viewer
    /// withdraws their own request while it waits, and a manager removes any.
    private func actions(for entry: SeerrRequestEntry) -> [AlertView.Action] {
        var actions: [AlertView.Action] = []
        let manages = SeerrAccount.shared.managesRequests
        let status = entry.request.requestStatus
        if manages, status == .pending {
            actions.append(AlertView.Action(SeerrCopy.approve) { [weak self] in self?.run { try await SeerrRequests.shared.decide(entry, approve: true) } })
            actions.append(AlertView.Action(SeerrCopy.decline, role: .destructive) { [weak self] in
                self?.run { try await SeerrRequests.shared.decide(entry, approve: false) }
            })
        } else if manages, status == .failed {
            actions.append(AlertView.Action(SeerrCopy.retry) { [weak self] in self?.run { try await SeerrRequests.shared.retry(entry) } })
        }
        if (entry.isMine && status == .pending) || manages {
            let title = entry.isMine && status == .pending ? SeerrCopy.withdraw : SeerrCopy.remove
            actions.append(AlertView.Action(title, role: .destructive) { [weak self] in self?.run { try await SeerrRequests.shared.remove(entry) } })
        }
        return actions
    }

    override func rowSelected(_ id: String) {
        if id == Self.filterID {
            filter = Filter(rawValue: (filter.rawValue + 1) % Filter.allCases.count) ?? .mine
            entries = []
            loaded = false
            render()
            reload()
            return
        }
        if id.hasPrefix(Self.reportPrefix) {
            if let report = reports.first(where: { Self.reportPrefix + $0.id == id }), let ratingKey = report.ratingKey { open(ratingKey) }
            return
        }
        guard id.hasPrefix(Self.prefix), let number = Int(id.dropFirst(Self.prefix.count)),
              let entry = entries.first(where: { $0.id == number }), let window else { return }
        var choices: [AlertView.Action] = []
        if let ratingKey = entry.ratingKey {
            choices.append(AlertView.Action(SeerrCopy.play) { [weak self] in self?.open(ratingKey) })
        }
        choices += actions(for: entry)
        choices.append(AlertView.Action(String(localized: "Cancel"), role: .cancel))
        AlertView(title: entry.title, message: SeerrCopy.label(entry.availability), actions: choices).present(in: window)
    }

    private func open(_ ratingKey: String) {
        let api = api
        Task { [weak self] in
            do {
                guard let item = try await api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else { return }
                self?.rootView?.push(DetailScreen.make(api: api, item: item))
            } catch {
                self?.alert(String(localized: "Couldn’t Load"), message: ConnectionError.message(for: error))
            }
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        Task { [weak self] in
            do {
                try await work()
            } catch {
                MidgarLog.error("Seerr request action failed: \(error)", category: .seerr)
                self?.alert(SeerrCopy.connectFailed, message: error.localizedDescription)
            }
        }
    }

    private func alert(_ title: String, message: String?) {
        guard let window else { return }
        AlertView.notice(title: title, message: message, in: window)
    }
}

/// Request, the plus on a title the server lacks or a show missing episodes: sent the moment it is pressed, with no sheet.
/// Every missing season goes in, a title the server does not have also joins the Plex watchlist, and when nothing is left to
/// ask for the missing episodes are reported as Seerr issues instead. A short toast says what happened; only a failure, or
/// Seerr not set up, asks anything of the viewer.
@MainActor
enum SeerrQuickRequest {
    private static var sending = Set<String>()

    /// Asks Seerr for `item` at once, or says how to set requests up when Seerr is not connected; `missing` names the
    /// episodes the server lacks, reported for a season Seerr takes no request for.
    static func send(_ item: PlexMetadata, api: APIClient, isOnServer: Bool, missing: [SeerrMissingEpisode] = [], from screen: ScreenView) {
        guard SeerrAccount.shared.isConnected else {
            presentSetUp(isOnServer: isOnServer, api: api, from: screen)
            return
        }
        let key = item.guid ?? item.ratingKey ?? item.title
        guard sending.insert(key).inserted else { return }
        Task { [weak screen] in
            defer { sending.remove(key) }
            do {
                let outcome = try await perform(item, api: api, isOnServer: isOnServer, missing: missing)
                guard let window = screen?.window else { return }
                PlayerToast.flash(outcome.message, symbol: outcome.symbol, in: window)
            } catch SeerrError.alreadyRequested {
                guard let window = screen?.window else { return }
                PlayerToast.flash(SeerrCopy.requested, symbol: "checkmark.circle", in: window)
            } catch {
                MidgarLog.error("Seerr request failed: \(error)", category: .seerr)
                guard let window = screen?.window else { return }
                AlertView.notice(title: SeerrCopy.connectFailed, message: error.localizedDescription, in: window)
            }
        }
    }

    private struct Outcome {
        var message: String
        var symbol: Symbol
    }

    /// Requests what can be requested, else reports what is missing, else says where the title already stands.
    private static func perform(_ item: PlexMetadata, api: APIClient, isOnServer: Bool, missing: [SeerrMissingEpisode]) async throws -> Outcome {
        guard let state = try await SeerrTitles.shared.state(for: item, api: isOnServer ? api : nil, refresh: true) else {
            return Outcome(message: SeerrCopy.notIdentified, symbol: "info.circle")
        }
        let permissions = SeerrAccount.shared.permissions
        if state.canRequest(with: permissions) {
            _ = try await SeerrTitles.shared.request(state)
            if !isOnServer, let guid = item.guid { await addToWatchlist(guid, token: api.token) }
            return Outcome(message: SeerrCopy.requested, symbol: "checkmark.circle")
        }
        if offersReport(state, missing: missing) {
            let requestable = Set(state.requestableSeasons)
            try await SeerrTitles.shared.reportMissing(state, episodes: missing.filter { !requestable.contains($0.season) })
            return Outcome(message: SeerrCopy.reported, symbol: "checkmark.circle")
        }
        if !permissions.canRequest(state.kind), state.availability == .notRequested {
            return Outcome(message: SeerrError.notAllowed.localizedDescription, symbol: "info.circle")
        }
        return Outcome(message: SeerrCopy.label(state.availability), symbol: "info.circle")
    }

    /// Whether missing episodes can be reported: nothing is left to request, yet the server lacks episodes of a season
    /// Seerr has seen (the page named them, or Seerr has the season only in part).
    private static func offersReport(_ state: SeerrTitleState, missing: [SeerrMissingEpisode]) -> Bool {
        guard state.canReportMissing(with: SeerrAccount.shared.permissions) else { return false }
        let requestable = Set(state.requestableSeasons)
        return missing.contains { !requestable.contains($0.season) } || !state.partlyAvailableSeasons.isEmpty
    }

    private static func addToWatchlist(_ guid: String, token: String) async {
        if let listed = try? await WatchlistService.items(token: token), WatchlistService.contains(guid: guid, in: listed) { return }
        do {
            try await WatchlistService.add(guid: guid, token: token)
        } catch {
            MidgarLog.notice("Requested title not added to the watchlist: \(error.localizedDescription)", category: .seerr)
        }
    }

    private static func presentSetUp(isOnServer: Bool, api: APIClient, from screen: ScreenView) {
        guard let window = screen.window else { return }
        let message = isOnServer ? SeerrCopy.notConnectedMessage : WatchlistService.notInLibraryText + "\n\n" + SeerrCopy.notConnectedMessage
        AlertView(title: isOnServer ? SeerrCopy.notConnectedTitle : WatchlistService.notInLibraryTitle, message: message, actions: [
            AlertView.Action(SeerrCopy.setUp) { [weak screen] in screen?.rootView?.push(SeerrSettingsScreen(api: api)) },
            AlertView.Action(String(localized: "OK"), role: .cancel),
        ]).present(in: window)
    }
}
