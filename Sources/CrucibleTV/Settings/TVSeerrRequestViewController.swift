import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Request on Apple TV: a title the server does not have, or a show missing seasons, where it stands in Seerr, the seasons
/// to ask for and the Request button. Requesting a Plex title the server does not have also puts it on the Plex watchlist;
/// requesting a Discover title can also save it to the viewer's Trakt watchlist.
final class TVSeerrRequestViewController: TVSettingsScaffold {
    private let env: TVAppEnvironment
    private let item: PlexMetadata?
    private let discovery: DiscoveryItem?
    private let isOnServer: Bool
    private let heading: TVSettingsHeading
    private let onChange: (@MainActor () -> Void)?
    private var state: SeerrTitleState?
    private var failure: String?
    private var selected = Set<Int>()
    private var isWorking = false
    private var addedToWatchlist = false
    private var addedToTraktWatchlist = false
    private var hasRequested = false
    private var isReporting = false
    private var hasReported = false
    private var missingEpisodes: [SeerrMissingEpisode] = []
    private var traktObserver: UUID?

    init(env: TVAppEnvironment, item: PlexMetadata, isOnServer: Bool) {
        self.env = env
        self.item = item
        discovery = nil
        self.isOnServer = isOnServer
        onChange = nil
        heading = TVSettingsHeading(title: item.title)
        super.init()
    }

    init(env: TVAppEnvironment, discovery: DiscoveryItem, onChange: (@MainActor () -> Void)? = nil) {
        self.env = env
        item = nil
        self.discovery = discovery
        isOnServer = false
        self.onChange = onChange
        heading = TVSettingsHeading(title: discovery.title)
        super.init()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let traktObserver { Task { @MainActor in TraktAccount.shared.stopObserving(traktObserver) } }
    }

    /// Opens Request for `item`, or says how to set requests up when Seerr is not connected.
    static func open(_ item: PlexMetadata, env: TVAppEnvironment, isOnServer: Bool, from screen: UIViewController) {
        guard SeerrAccount.shared.isConnected else {
            let message = isOnServer ? SeerrCopy.notConnectedMessage : WatchlistService.notInLibraryText + "\n\n" + SeerrCopy.notConnectedMessage
            guard screen.presentedViewController == nil else { return }
            let alert = UIAlertController(title: isOnServer ? SeerrCopy.notConnectedTitle : WatchlistService.notInLibraryTitle, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: SeerrCopy.setUpShort, style: .default) { [weak screen] _ in
                guard let screen else { return }
                TVNavigation.push(TVSeerrSettingsViewController(env: env), from: screen)
            })
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
            screen.present(alert, animated: TVMotion.animationsEnabled)
            return
        }
        TVNavigation.push(TVSeerrRequestViewController(env: env, item: item, isOnServer: isOnServer), from: screen)
    }

    /// Opens Request for a Discover title, or says how to set requests up when Seerr is not connected.
    static func openDiscovery(
        _ item: DiscoveryItem,
        env: TVAppEnvironment,
        from screen: UIViewController,
        onChange: (@MainActor () -> Void)? = nil
    ) {
        guard SeerrAccount.shared.isConnected else {
            guard screen.presentedViewController == nil else { return }
            let alert = UIAlertController(title: SeerrCopy.notConnectedTitle, message: SeerrCopy.notConnectedMessage, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: SeerrCopy.setUpShort, style: .default) { [weak screen] _ in
                guard let screen else { return }
                TVNavigation.push(TVSeerrSettingsViewController(env: env), from: screen)
            })
            alert.addAction(UIAlertAction(title: String(localized: "OK"), style: .cancel))
            screen.present(alert, animated: TVMotion.animationsEnabled)
            return
        }
        TVNavigation.push(TVSeerrRequestViewController(env: env, discovery: item, onChange: onChange), from: screen)
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        render()
        load()
        if discovery != nil {
            traktObserver = TraktAccount.shared.observe { [weak self] in self?.render() }
        }
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("seerr", feature: true)
    }

    override var preferredFocusRowID: String? {
        guard let state else { return nil }
        if hasRequested { return showsPlay ? "seerr.request.play" : "seerr.request.requests" }
        if state.canRequest(with: SeerrAccount.shared.permissions) { return "seerr.request.submit" }
        if state.ownPendingRequest != nil { return "seerr.request.withdraw" }
        if offersReport(state) { return "seerr.request.report" }
        return showsPlay ? "seerr.request.play" : nil
    }

    private func load(refresh: Bool = false) {
        if state == nil { presentState(.loading(title: nil)) }
        Task { [weak self] in
            guard let self else { return }
            do {
                let found: SeerrTitleState?
                if let item {
                    found = try await SeerrTitles.shared.state(for: item, api: isOnServer ? env.api : nil, refresh: refresh)
                } else if let discovery {
                    guard let tmdb = await tmdbID(for: discovery) else {
                        failure = SeerrCopy.notIdentified
                        presentState(nil)
                        return render()
                    }
                    found = try await SeerrTitles.shared.state(tmdbID: tmdb, kind: discovery.seerrKind, refresh: refresh)
                } else {
                    found = nil
                }
                guard let found else {
                    failure = SeerrCopy.notIdentified
                    presentState(nil)
                    return render()
                }
                state = found
                failure = nil
                selected = Set(found.requestableSeasons)
                presentState(nil)
                render()
                let (checked, missing) = await SeerrTitles.shared.checked(found, api: env.api)
                if !Task.isCancelled, state?.seerrAvailability == found.seerrAvailability, state?.requestableSeasons == found.requestableSeasons,
                   checked != state || missing != missingEpisodes {
                    state = checked
                    missingEpisodes = missing
                    render()
                }
            } catch {
                guard state == nil else {
                    presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
                    return
                }
                presentState(.error(
                    title: String(localized: "Couldn\u{2019}t Load"),
                    message: error.localizedDescription,
                    retryTitle: String(localized: "Try Again"),
                    retry: { [weak self] in self?.load(refresh: true) }
                ))
            }
        }
    }

    private func tmdbID(for item: DiscoveryItem) async -> Int? {
        if let tmdb = item.ids.tmdb { return tmdb }
        let hits = await SeerrTitles.shared.search(item.title, limit: 12)
        return hits.first { hit in
            hit.kind == item.seerrKind && (item.year == nil || hit.year == item.year)
        }?.tmdbID
    }

    /// Whether the screen offers Report Missing Episodes, for what the server lacks that Seerr takes no request for.
    private func offersReport(_ state: SeerrTitleState) -> Bool {
        state.offersReport(missing: missingEpisodes, permissions: SeerrAccount.shared.permissions)
    }

    private var partial: Bool { SeerrAccount.shared.connection?.partialRequests ?? true }

    private var showsPlay: Bool {
        guard let state, let ratingKey = state.ratingKey, ratingKey != item?.ratingKey else { return false }
        return state.availability == .available || state.availability == .partiallyAvailable
    }

    /// What the title is about, left out while the viewer has it blurred, since the heading cannot blur a part of its words.
    private var plainOverview: String? {
        let subject = discovery.map { CoverSubject($0) } ?? item?.coverSubject
        if let subject, CoverBook.shared.covers(subject.synopsisTopic, of: subject) { return nil }
        return (state?.overview ?? discovery?.overview ?? item?.summary).flatMap { $0.isEmpty ? nil : $0 }
    }

    private func render() {
        var bodyParts: [String] = []
        let year = state?.year ?? discovery?.year ?? item?.year
        if let state {
            bodyParts.append([year.map(String.init), SeerrCopy.label(state.availability), SeerrCopy.detail(state.availability)].compactMap { $0 }.joined(separator: " · "))
        } else if let year {
            bodyParts.append(String(year))
        }
        if let overview = plainOverview { bodyParts.append(overview) }
        heading.setBody(bodyParts.joined(separator: "\n\n"))

        var rows: [TVRowItem] = []
        if let failure {
            rows.append(TVRowItem(id: "seerr.request.message", title: failure, symbol: "info.circle", isStatic: true))
        } else if let state {
            if showsPlay { rows.append(TVRowItem(id: "seerr.request.play", title: SeerrCopy.play, symbol: "play.fill", accessory: .chevron)) }
            if state.canRequest(with: SeerrAccount.shared.permissions) {
                rows.append(TVRowItem(id: "seerr.request.submit", title: isWorking ? SeerrCopy.requesting : requestTitle, symbol: "plus.circle", isEnabled: canSubmit))
            } else if !SeerrAccount.shared.permissions.canRequest(state.kind), state.availability == .notRequested {
                rows.append(TVRowItem(id: "seerr.request.message", title: SeerrError.notAllowed.localizedDescription, symbol: "info.circle", isStatic: true))
            }
            if state.ownPendingRequest != nil {
                rows.append(TVRowItem(id: "seerr.request.withdraw", title: SeerrCopy.withdraw, symbol: "xmark.circle", isDestructive: true))
            }
            if hasReported {
                rows.append(TVRowItem(id: "seerr.request.reported", title: SeerrCopy.reported, symbol: "checkmark.circle", isStatic: true))
            } else if offersReport(state) {
                rows.append(TVRowItem(id: "seerr.request.report", title: isReporting ? SeerrCopy.reporting : SeerrCopy.reportMissing, subtitle: SeerrCopy.missingNote,
                                      symbol: "exclamationmark.bubble", isEnabled: !isReporting))
            }
            if hasRequested {
                rows.append(TVRowItem(id: "seerr.request.requests", title: SeerrCopy.seeRequests, symbol: "tray.full", accessory: .chevron))
            }
            if addedToWatchlist, discovery == nil {
                rows.append(TVRowItem(id: "seerr.request.watchlisted", title: SeerrCopy.alsoWatchlist, symbol: "bookmark", isStatic: true))
            }
            if state.kind == .tv, !partial, !state.requestableSeasons.isEmpty {
                rows.append(TVRowItem(id: "seerr.request.allSeasons", title: SeerrCopy.onlyAllSeasons, symbol: "info.circle", isStatic: true))
            }
            for season in state.seasons {
                let requestable = season.status == .missing
                let chosen = requestable && (selected.contains(season.number) || !partial)
                rows.append(TVRowItem(
                    id: "seerr.season.\(season.number)",
                    title: SeerrCopy.seasonName(season),
                    subtitle: [SeerrCopy.seasonStatus(season.status), season.episodeCount.map { String(localized: "\($0) episodes", comment: "Number of episodes in a season") }].compactMap { $0 }.joined(separator: " · "),
                    symbol: requestable ? (chosen ? "checkmark.circle.fill" : "circle") : (season.status == .available ? "play.circle" : "arrow.down.circle"),
                    accessory: chosen ? .checkmark : .none,
                    isStatic: !requestable || !partial
                ))
            }
        }
        if discovery != nil {
            appendTraktWatchlistRows(to: &rows)
        }
        setRows(rows)
    }

    private func appendTraktWatchlistRows(to rows: inout [TVRowItem]) {
        let on = String(localized: "On")
        let off = String(localized: "Off")
        if TraktAccount.shared.isConnected {
            rows.append(TVRowItem(
                id: "seerr.request.watchlist",
                title: DiscoveryCopy.addToTraktWatchlist,
                subtitle: DiscoveryCopy.traktWatchlistNote,
                value: addedToTraktWatchlist ? on : off,
                symbol: addedToTraktWatchlist ? "bookmark.fill" : "bookmark",
                accessory: addedToTraktWatchlist ? .checkmark : .none
            ))
        } else {
            rows.append(TVRowItem(
                id: "seerr.request.watchlist",
                title: DiscoveryCopy.addToTraktWatchlist,
                subtitle: DiscoveryCopy.noTraktWatchlist,
                symbol: "bookmark",
                isStatic: true
            ))
        }
        if addedToWatchlist {
            rows.append(TVRowItem(id: "seerr.request.watchlisted", title: SeerrCopy.alsoWatchlist, symbol: "bookmark", isStatic: true))
        }
    }

    private var requestTitle: String {
        guard let state, state.kind == .tv else { return SeerrCopy.request }
        let count = partial ? selected.count : state.requestableSeasons.count
        guard count > 0, count != state.seasons.count else { return SeerrCopy.request }
        return SeerrCopy.requestSeasons(count)
    }

    private var canSubmit: Bool {
        guard let state, !isWorking else { return false }
        if state.kind == .tv, partial { return !selected.isEmpty }
        return true
    }

    override func rowDidSelect(_ id: String) {
        switch id {
        case "seerr.request.submit": submit()
        case "seerr.request.withdraw": withdraw()
        case "seerr.request.play": play()
        case "seerr.request.report": reportMissing()
        case "seerr.request.requests": TVNavigation.push(TVSeerrRequestsViewController(env: env), from: self)
        case "seerr.request.watchlist":
            guard discovery != nil, TraktAccount.shared.isConnected else { return }
            addedToTraktWatchlist.toggle()
            render()
        default:
            guard id.hasPrefix("seerr.season."), partial, let number = Int(id.dropFirst("seerr.season.".count)),
                  state?.requestableSeasons.contains(number) == true else { return }
            if selected.contains(number) { selected.remove(number) } else { selected.insert(number) }
            render()
        }
    }

    private func submit() {
        guard let state, canSubmit else { return }
        isWorking = true
        render()
        let seasons = state.kind == .tv ? Array(selected).sorted() : nil
        let wantsTraktWatchlist = addedToTraktWatchlist
        Task { [weak self] in
            guard let self else { return }
            do {
                self.state = try await SeerrTitles.shared.request(state, seasons: seasons)
                selected = Set(self.state?.requestableSeasons ?? [])
                hasRequested = true
                isWorking = false
                render()
                if let discovery {
                    await finishDiscoveryRequest(discovery, wantsTraktWatchlist: wantsTraktWatchlist)
                } else if !isOnServer, let guid = item?.guid {
                    await addToWatchlist(guid)
                    render()
                }
            } catch {
                isWorking = false
                render()
                presentAlert(title: SeerrCopy.connectFailed, message: error.localizedDescription)
            }
        }
    }

    private func finishDiscoveryRequest(_ discovery: DiscoveryItem, wantsTraktWatchlist: Bool) async {
        if wantsTraktWatchlist, TraktAccount.shared.isConnected {
            do {
                try await DiscoveryStore.shared.setWatchlist(true, for: discovery)
                addedToWatchlist = true
            } catch {
                presentAlert(title: TraktCopy.name, message: error.localizedDescription)
            }
        }
        render()
        DiscoveryAvailabilityBook.shared.invalidate(discovery)
        await DiscoveryAvailabilityBook.shared.refresh()
        onChange?()
    }

    private func addToWatchlist(_ guid: String) async {
        let token = env.api.token
        if let listed = try? await WatchlistService.items(token: token), WatchlistService.contains(guid: guid, in: listed) {
            addedToWatchlist = true
            return
        }
        do {
            try await WatchlistService.add(guid: guid, token: token)
            addedToWatchlist = true
        } catch {
            MidgarLog.notice("Requested title not added to the watchlist: \(error.localizedDescription)", category: .seerr)
        }
    }

    private func withdraw() {
        guard let state, let request = state.ownPendingRequest else { return }
        isWorking = true
        render()
        Task { [weak self] in
            guard let self else { return }
            do {
                self.state = try await SeerrTitles.shared.withdraw(request, of: state)
                selected = Set(self.state?.requestableSeasons ?? [])
                if let discovery {
                    DiscoveryAvailabilityBook.shared.invalidate(discovery)
                    await DiscoveryAvailabilityBook.shared.refresh()
                    onChange?()
                }
            } catch {
                presentAlert(title: SeerrCopy.connectFailed, message: error.localizedDescription)
            }
            isWorking = false
            render()
        }
    }

    /// Files a Seerr issue for each season Seerr has only in part, naming the aired episodes the server lacks when they
    /// are known.
    private func reportMissing() {
        guard let state, !isReporting, !hasReported, offersReport(state) else { return }
        let episodes = state.reportable(missingEpisodes)
        isReporting = true
        render()
        Task { [weak self] in
            guard let self else { return }
            do {
                try await SeerrTitles.shared.reportMissing(state, episodes: episodes)
                hasReported = true
                NotificationCenter.default.post(name: .seerrRequestsChanged, object: nil)
            } catch {
                presentAlert(title: SeerrCopy.connectFailed, message: error.localizedDescription)
            }
            isReporting = false
            render()
        }
    }

    private func play() {
        guard let ratingKey = state?.ratingKey else { return }
        Task { [weak self] in
            guard let self else { return }
            do {
                guard let local = try await env.api.requestContainer(.metadata(ratingKey: ratingKey)).Metadata?.first else { return }
                TVHomeActions(env: env, onChange: {}).openDetail(local, from: self)
            } catch {
                presentAlert(title: String(localized: "Couldn\u{2019}t Load"), message: error.localizedDescription)
            }
        }
    }
}
