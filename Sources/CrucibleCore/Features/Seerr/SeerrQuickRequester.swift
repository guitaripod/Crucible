import Foundation
import MidgarCore

/// What pressing a Request plus did: asked Seerr for the title, reported episodes Seerr will not take a request for, or
/// found nothing left to ask, with the title's state in Seerr's own words.
package enum SeerrQuickOutcome: Equatable, Sendable {
    case requested
    case reported
    case state(SeerrAvailability)
    case notIdentified
    case notAllowed

    package var message: String {
        switch self {
        case .requested: return SeerrCopy.requested
        case .reported: return SeerrCopy.reported
        case .state(let availability): return SeerrCopy.label(availability)
        case .notIdentified: return SeerrCopy.notIdentified
        case .notAllowed: return SeerrError.notAllowed.localizedDescription
        }
    }

    package var symbol: String {
        switch self {
        case .requested, .reported: return "checkmark.circle"
        case .state, .notIdentified, .notAllowed: return "info.circle"
        }
    }
}

/// The one tap quick request shared by iPhone, iPad and Apple TV, matching the Linux client: a movie or every missing season
/// goes to Seerr at once, a title the server does not have joins the Plex watchlist, and when no season can be requested the
/// missing episodes are reported as a Seerr issue instead.
@MainActor
package enum SeerrQuickRequester {
    /// Asks Seerr for `item` at once, with the episodes the page knows the server lacks for a report when nothing is left to
    /// request. A duplicate request counts as requested.
    package static func request(
        _ item: PlexMetadata,
        api: APIClient,
        isOnServer: Bool,
        missing: [SeerrMissingEpisode] = []
    ) async throws -> SeerrQuickOutcome {
        guard let state = try await SeerrTitles.shared.state(for: item, api: isOnServer ? api : nil, refresh: true) else {
            return .notIdentified
        }
        let permissions = SeerrAccount.shared.permissions
        if state.canRequest(with: permissions) {
            _ = try await send(state)
            if !isOnServer, let guid = item.guid { await addToWatchlist(guid, token: api.token) }
            return .requested
        }
        if offersReport(state, missing: missing) {
            let requestable = Set(state.requestableSeasons)
            try await SeerrTitles.shared.reportMissing(state, episodes: missing.filter { !requestable.contains($0.season) })
            return .reported
        }
        if !permissions.canRequest(state.kind), state.availability == .notRequested { return .notAllowed }
        return .state(state.availability)
    }

    /// Asks Seerr for a Discover title at once, or returns where it stands when there is nothing left to request.
    package static func request(tmdbID: Int, kind: SeerrMediaKind) async throws -> SeerrQuickOutcome {
        let state = try await SeerrTitles.shared.state(tmdbID: tmdbID, kind: kind, refresh: true)
        let permissions = SeerrAccount.shared.permissions
        guard state.canRequest(with: permissions) else {
            if !permissions.canRequest(state.kind), state.availability == .notRequested { return .notAllowed }
            return .state(state.availability)
        }
        _ = try await send(state)
        return .requested
    }

    /// Sends the request; a duplicate is the outcome the viewer wants, so it reads as requested.
    private static func send(_ state: SeerrTitleState) async throws -> SeerrTitleState {
        do {
            return try await SeerrTitles.shared.request(state)
        } catch SeerrError.alreadyRequested {
            return state
        }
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
}

extension MissingNext {
    /// The episode as a report of missing episodes names it.
    package var seerrMissing: SeerrMissingEpisode { SeerrMissingEpisode(season: season, episode: episode, title: title) }
}
