import Foundation
import MidgarCore

/// One request as the Requests screen lists it: the request, the title it is for and where that title stands.
package struct SeerrRequestEntry: Equatable, Sendable, Identifiable {
    package let request: SeerrRequest
    package let title: String
    package let year: Int?
    package let posterPath: String?
    /// Where the title stands, with the torrent client's downloads laid over Seerr's word once `fused()` ran.
    package private(set) var availability: SeerrAvailability
    /// Where the title stands as Seerr alone says.
    package let seerrAvailability: SeerrAvailability
    /// Where the title stands by Seerr's word, or by what the server has once `checked(against:)` ran.
    private var standing: SeerrAvailability
    /// What the server lacks of the seasons asked for.
    package private(set) var lacking = SeerrLacking()
    /// The download bringing what is lacking, while one runs.
    package private(set) var arriving: SeerrAvailability?
    /// Whether the server is still being asked what it has of the show.
    package private(set) var isChecking = false
    package let isMine: Bool

    package var id: Int { request.id }

    package init(request: SeerrRequest, title: String, year: Int?, posterPath: String?, availability: SeerrAvailability, isMine: Bool) {
        self.request = request
        self.title = title
        self.year = year
        self.posterPath = posterPath
        self.availability = availability
        seerrAvailability = availability
        standing = availability
        self.isMine = isMine
    }

    /// The entry with the downloads that bring its title, as the torrent client says now.
    @MainActor
    package func fused(with arrivals: SeerrArrivals = .shared) -> SeerrRequestEntry {
        guard let kind = request.kind, let tmdbID = request.media?.tmdbId else { return self }
        var copy = self
        let seasons = (request.seasons ?? []).map(\.seasonNumber)
        copy.availability = arrivals.fuse(standing, kind: kind, tmdbID: tmdbID, title: title, year: year, seasons: seasons)
        copy.arriving = lacking.isEmpty ? nil : arrivals.underWay(tmdbID: tmdbID, title: title, year: year, seasons: lacking.affectedSeasons)
        return copy
    }

    /// The show on the server whose episodes decide where this request stands, or nil for a movie, a request nobody approved
    /// or a show the server has nothing of.
    package var heldShow: SeerrHeldShow? {
        guard request.kind == .tv, let tmdbID = request.media?.tmdbId, let ratingKey = request.media?.ratingKey else { return nil }
        switch seerrAvailability {
        case .approved, .partiallyAvailable, .available: return SeerrHeldShow(tmdbID: tmdbID, ratingKey: ratingKey)
        default: return nil
        }
    }

    /// The entry by what the server really has of the seasons asked for, or as Seerr says when that cannot be told.
    package func checked(against holdings: SeerrHoldings) -> SeerrRequestEntry {
        var copy = self
        copy.isChecking = false
        guard let verdict = holdings.verdict(on: (request.seasons ?? []).map(\.seasonNumber)) else { return copy }
        copy.standing = verdict.availability
        copy.availability = verdict.availability
        copy.lacking = verdict.lacking
        return copy
    }

    /// The entry while the server is asked what it has of the show.
    package func awaitingCheck() -> SeerrRequestEntry {
        var copy = self
        copy.isChecking = true
        return copy
    }

    /// The lines under the title: where it stands and for which seasons, what is missing, how a download moves or that none
    /// does, and who asked when it was someone else.
    package func statusLines(now: Date = Date()) -> [String] {
        var lines = [[isChecking ? SeerrCopy.checking : SeerrCopy.label(availability), seasonsLabel].compactMap { $0 }.joined(separator: " · ")]
        if !isChecking {
            lines += [
                SeerrCopy.detail(availability, now: now),
                lacking.detail.map(SeerrCopy.missingEpisodesMessage),
                arriving.map { SeerrCopy.arriving($0, now: now) },
                unfetchedSince(now: now).map { SeerrCopy.notFetched(since: $0, now: now) },
            ].compactMap { $0 }
        }
        if !isMine, let name = request.requestedBy?.name { lines.append(SeerrCopy.requestedBy(name)) }
        return lines
    }

    /// The Plex rating key to play once the title arrived.
    package var ratingKey: String? {
        switch availability {
        case .available, .partiallyAvailable: return request.media?.ratingKey
        default: return nil
        }
    }

    /// When a request approved over an hour ago, with no download under way and nothing on the server, was approved: the
    /// moment to warn that nothing is fetching it. Nil while it waits, downloads or has arrived.
    package func unfetchedSince(now: Date = Date()) -> Date? {
        guard !isChecking, availability == .approved, let stamp = request.updatedAt ?? request.createdAt, let since = SeerrDate.parse(stamp),
              now.timeIntervalSince(since) >= SeerrFetchWatch.grace else { return nil }
        return since
    }

    /// The seasons a show's request asked for, as "Seasons 1–3" or "Season 2", nil for a movie.
    package var seasonsLabel: String? {
        request.kind == .tv ? SeerrCopy.seasons((request.seasons ?? []).map(\.seasonNumber)) : nil
    }
}

/// The requests screen's data: the viewer's own requests, or everyone's for whoever approves them, and the decisions on them.
@MainActor
package final class SeerrRequests {
    package static let shared = SeerrRequests()

    package enum Scope: Sendable {
        case mine
        case everyone
    }

    private let client: SeerrClient
    private let account: SeerrAccount
    private let titles: SeerrTitles
    /// What was last read of each show on the server, shown at once while it is read again.
    private var holdings: [String: SeerrHoldings] = [:]
    static let pageSize = 40
    private static let mostHoldings = 100

    package init(client: SeerrClient = .shared, account: SeerrAccount = .shared, titles: SeerrTitles = .shared) {
        self.client = client
        self.account = account
        self.titles = titles
    }

    /// The newest requests first. `pending` keeps only those waiting for approval.
    package func load(scope: Scope, pendingOnly: Bool = false) async throws -> [SeerrRequestEntry] {
        guard let user = account.connection?.user, account.isConnected else { throw SeerrError.notConnected }
        let everyone = scope == .everyone && user.rights.managesRequests
        let page = try await client.send(
            .requests(take: Self.pageSize, skip: 0, filter: pendingOnly ? "pending" : "all", requestedBy: everyone ? nil : user.id),
            as: SeerrPage<SeerrRequest>.self
        )
        return await entries(for: page.results, viewerID: user.id)
    }

    /// What was last read of `show` on `api`'s server.
    func known(_ show: SeerrHeldShow, api: APIClient) -> SeerrHoldings? {
        holdings[Self.key(show, api: api)]
    }

    func remember(_ found: SeerrHoldings, of show: SeerrHeldShow, api: APIClient) {
        if holdings.count >= Self.mostHoldings { holdings = [:] }
        holdings[Self.key(show, api: api)] = found
    }

    /// A show read with another server's or viewer's token is another answer.
    private static func key(_ show: SeerrHeldShow, api: APIClient) -> String {
        "\(api.token.hashValue)/\(show.tmdbID)/\(show.ratingKey)"
    }

    /// How many requests wait for approval, for the badge on the managers' row.
    package func pendingCount() async -> Int {
        guard account.managesRequests else { return 0 }
        return (try? await client.send(.requests(take: 1, skip: 0, filter: "pending", requestedBy: nil), as: SeerrPage<SeerrRequest>.self))?.pageInfo?.results ?? 0
    }

    /// Each title the page names is looked up once, all of them at the same time.
    private func entries(for requests: [SeerrRequest], viewerID: Int) async -> [SeerrRequestEntry] {
        let keys = Set(requests.compactMap { request in request.kind.flatMap { kind in request.media?.tmdbId.map { TitleKey(kind: kind, tmdbID: $0) } } })
        let lookups = Dictionary(uniqueKeysWithValues: keys.map { key in
            (key, Task { try? await titles.details(tmdbID: key.tmdbID, kind: key.kind) })
        })
        var found: [TitleKey: SeerrTitleDetails] = [:]
        for (key, lookup) in lookups { found[key] = await lookup.value }
        var result: [SeerrRequestEntry] = []
        for request in requests {
            guard let kind = request.kind, let tmdbID = request.media?.tmdbId else { continue }
            let details = found[TitleKey(kind: kind, tmdbID: tmdbID)]
            result.append(SeerrRequestEntry(
                request: request,
                title: details?.displayTitle ?? String(localized: "Untitled", comment: "A Seerr request whose title could not be loaded"),
                year: details?.year,
                posterPath: details?.posterPath,
                availability: Self.availability(of: request),
                isMine: request.requestedBy?.id == viewerID
            ).fused())
        }
        return result
    }

    private struct TitleKey: Hashable, Sendable {
        let kind: SeerrMediaKind
        let tmdbID: Int
    }

    /// Where a request's title stands: the request's own refusal or failure first, then the title's availability.
    nonisolated static func availability(of request: SeerrRequest) -> SeerrAvailability {
        switch request.requestStatus {
        case .declined: return .declined
        case .failed: return .failed
        case .pending: return .pending
        case .approved, .completed:
            let state = SeerrAvailability(media: request.media)
            return state == .notRequested || state == .pending ? .approved : state
        }
    }

    /// Withdraws a request; anyone may withdraw their own while it waits, whoever approves requests may remove any.
    package func remove(_ entry: SeerrRequestEntry) async throws {
        try await client.sendVoid(.cancelRequest(id: entry.request.id))
        MidgarLog.notice("Seerr request \(entry.request.id) removed", category: .seerr)
        NotificationCenter.default.post(name: .seerrRequestsChanged, object: nil)
    }

    /// Approves or declines a request waiting for approval.
    package func decide(_ entry: SeerrRequestEntry, approve: Bool) async throws {
        try await client.sendVoid(.moderate(id: entry.request.id, approve: approve))
        MidgarLog.notice("Seerr request \(entry.request.id) \(approve ? "approved" : "declined")", category: .seerr)
        NotificationCenter.default.post(name: .seerrRequestsChanged, object: nil)
    }

    /// Sends a failed request to Sonarr or Radarr again.
    package func retry(_ entry: SeerrRequestEntry) async throws {
        try await client.sendVoid(.retry(id: entry.request.id))
        MidgarLog.notice("Seerr request \(entry.request.id) retried", category: .seerr)
        NotificationCenter.default.post(name: .seerrRequestsChanged, object: nil)
    }
}
