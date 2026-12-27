import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// The viewer's Seerr requests on Apple TV; whoever approves requests also sees everyone's and decides on them from the
/// couch, which is part of Crucible Pro.
final class TVSeerrRequestsViewController: TVSettingsScaffold {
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

    private static let reportPrefix = "seerr.reports."

    private let env: TVAppEnvironment
    private let heading = TVSettingsHeading(title: SeerrCopy.requests)
    private var board = SeerrRequestBoard()
    private var filter = Filter.mine
    private var loaded = false
    private lazy var loadSlot = makeTaskSlot()
    nonisolated(unsafe) private var changeObserver: (any NSObjectProtocol)?
    nonisolated(unsafe) private var arrivalsObserver: (any NSObjectProtocol)?

    init(env: TVAppEnvironment) {
        self.env = env
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        for observer in [changeObserver, arrivalsObserver].compactMap({ $0 }) { NotificationCenter.default.removeObserver(observer) }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        heading.setBody(SeerrAccount.shared.connection?.displayName)
        render()
        reload()
        changeObserver = NotificationCenter.default.addObserver(forName: .seerrRequestsChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
        arrivalsObserver = NotificationCenter.default.addObserver(forName: .seerrArrivalsChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.downloadsMoved() }
        }
    }

    /// Redraws the list with each request's downloads as the torrent client says now, while the list is on screen.
    private func downloadsMoved() {
        guard loaded, viewIfLoaded?.window != nil else { return }
        let before = board
        board.fuse()
        if board != before { render() }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("seerr", feature: true)
    }

    override var preferredFocusRowID: String? {
        SortableList.requests.sorted(board.entries).first.map { "seerr.requests.\($0.id)" }
    }

    /// Loads the list for the current filter; a newer load cancels an older one, so a slow answer never replaces a newer list.
    private func reload() {
        let scope: SeerrRequests.Scope = filter == .mine ? .mine : .everyone
        let pendingOnly = filter == .awaiting
        if !loaded { presentState(.loading(title: nil)) }
        loadSlot.run { [weak self, api = env.api] in
            do {
                try await SeerrRequests.shared.board(scope: scope, pendingOnly: pendingOnly, api: api) { board in
                    guard let self else { return }
                    self.board = board
                    guard !board.isEmpty || !board.isChecking else { return }
                    self.loaded = true
                    self.presentState(nil)
                    self.render()
                }
            } catch {
                guard !Task.isCancelled, let self else { return }
                guard board.isEmpty else {
                    presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
                    return
                }
                loaded = true
                presentState(.error(
                    title: String(localized: "Couldn\u{2019}t Load"),
                    message: error.localizedDescription,
                    retryTitle: String(localized: "Try Again"),
                    retry: { [weak self] in self?.reload() }
                ))
            }
        }
    }

    private func render() {
        var rows: [TVRowItem] = []
        if SeerrAccount.shared.managesRequests {
            rows.append(TVRowItem(id: "seerr.requests.filter", title: String(localized: "Show", comment: "Apple TV row that switches which Seerr requests are listed"), value: filter.title, symbol: "line.3.horizontal.decrease.circle", accessory: .chevron))
        }
        if let sort = sortRow(.requests, items: board.entries) { rows.append(sort) }
        if loaded, board.isEmpty {
            rows.append(TVRowItem(id: "seerr.requests.empty", title: SeerrCopy.noRequestsTitle, subtitle: SeerrCopy.noRequestsText, symbol: "tray", isStatic: true))
        }
        for entry in SortableList.requests.sorted(board.entries) {
            let hasActions = entry.ratingKey != nil || !actions(for: entry).isEmpty
            rows.append(TVRowItem(
                id: "seerr.requests.\(entry.id)",
                title: [entry.title, entry.year.map(String.init)].compactMap { $0 }.joined(separator: " · "),
                subtitle: entry.statusLines().joined(separator: " · "),
                symbol: entry.unfetchedSince() != nil ? "exclamationmark.triangle" : entry.isChecking ? "hourglass" : SeerrCopy.symbol(entry.availability),
                accessory: hasActions ? .chevron : .none,
                isStatic: !hasActions
            ))
        }
        for report in board.reports {
            rows.append(TVRowItem(
                id: Self.reportPrefix + report.id,
                title: [report.title, report.year.map(String.init)].compactMap { $0 }.joined(separator: " · "),
                subtitle: report.statusLines().joined(separator: " · "),
                symbol: report.unfetchedSince() != nil ? "exclamationmark.triangle" : report.arriving.map(SeerrCopy.symbol) ?? "exclamationmark.bubble",
                accessory: report.ratingKey != nil ? .chevron : .none,
                isStatic: report.ratingKey == nil
            ))
        }
        setRows(rows)
    }

    private struct RequestAction {
        let title: String
        let isDestructive: Bool
        let run: @MainActor () -> Void
    }

    private func actions(for entry: SeerrRequestEntry) -> [RequestAction] {
        var actions: [RequestAction] = []
        let manages = SeerrAccount.shared.managesRequests
        if manages, entry.request.requestStatus == .pending {
            actions.append(RequestAction(title: SeerrCopy.approve, isDestructive: false) { [weak self] in self?.decide(entry, approve: true) })
            actions.append(RequestAction(title: SeerrCopy.decline, isDestructive: true) { [weak self] in self?.decide(entry, approve: false) })
        } else if manages, entry.request.requestStatus == .failed {
            actions.append(RequestAction(title: SeerrCopy.retry, isDestructive: false) { [weak self] in self?.retry(entry) })
        }
        if (entry.isMine && entry.request.requestStatus == .pending) || manages {
            let title = entry.isMine && entry.request.requestStatus == .pending ? SeerrCopy.withdraw : SeerrCopy.remove
            actions.append(RequestAction(title: title, isDestructive: true) { [weak self] in self?.run { try await SeerrRequests.shared.remove(entry) } })
        }
        return actions
    }

    override func rowDidSelect(_ id: String) {
        if id == Self.sortRowID {
            openSort(.requests, named: SeerrCopy.requests, items: { [weak self] in self?.board.entries ?? [] }) { [weak self] in self?.render() }
            return
        }
        if id == "seerr.requests.filter" {
            filter = Filter(rawValue: (filter.rawValue + 1) % Filter.allCases.count) ?? .mine
            board = SeerrRequestBoard()
            loaded = false
            render()
            reload()
            return
        }
        if id.hasPrefix(Self.reportPrefix) {
            if let ratingKey = board.reports.first(where: { Self.reportPrefix + $0.id == id })?.ratingKey { open(ratingKey) }
            return
        }
        guard id.hasPrefix("seerr.requests."), let number = Int(id.dropFirst("seerr.requests.".count)),
              let entry = board.entries.first(where: { $0.id == number }), presentedViewController == nil else { return }
        let alert = UIAlertController(title: entry.title, message: SeerrCopy.label(entry.availability), preferredStyle: .alert)
        if let ratingKey = entry.ratingKey {
            alert.addAction(UIAlertAction(title: SeerrCopy.play, style: .default) { [weak self] _ in self?.open(ratingKey) })
        }
        for action in actions(for: entry) {
            alert.addAction(UIAlertAction(title: action.title, style: action.isDestructive ? .destructive : .default) { _ in action.run() })
        }
        alert.addAction(UIAlertAction(title: String(localized: "Cancel"), style: .cancel))
        present(alert, animated: TVMotion.animationsEnabled)
    }

    private func open(_ ratingKey: String) {
        Task { [weak self] in
            guard let self else { return }
            do {
                guard let item = try await env.api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else { return }
                TVHomeActions(env: env, onChange: {}).openDetail(item, from: self)
            } catch {
                presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }

    private func decide(_ entry: SeerrRequestEntry, approve: Bool) {
        ProAccess.shared.requestUnlock(.manageRequests) { [weak self] unlocked in
            guard unlocked else { return }
            self?.run { try await SeerrRequests.shared.decide(entry, approve: approve) }
        }
    }

    private func retry(_ entry: SeerrRequestEntry) {
        ProAccess.shared.requestUnlock(.manageRequests) { [weak self] unlocked in
            guard unlocked else { return }
            self?.run { try await SeerrRequests.shared.retry(entry) }
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        Task { [weak self] in
            do {
                try await work()
            } catch {
                self?.presentAlert(title: SeerrCopy.connectFailed, message: error.localizedDescription)
            }
        }
    }
}
