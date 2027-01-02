import Foundation

/// The words of the Seerr integration, shared by iPhone, iPad and Apple TV.
package enum SeerrCopy {
    package static let name = "Seerr"
    package static let tagline = String(localized: "Ask for what isn't on your server", comment: "Subtitle of the Seerr integration")
    package static let worksWith = String(localized: "Works with Seerr, Overseerr and Jellyseerr.", comment: "Which request apps the Seerr integration supports")

    /// Why connect Seerr: "it's not on Plex" stops being a dead end.
    package static let pitch = IntegrationPitch(
        headline: String(localized: "Want something? Ask for it", comment: "Headline of the Seerr pitch in Settings"),
        story: String(localized: "Seerr runs beside your server and turns “we don’t have that” into one tap. Request a film or a missing season in Crucible, and Seerr has it added to your server, ready to play.", comment: "Story under the Seerr pitch headline"),
        benefits: [
            .init(
                symbol: "plus.circle",
                title: String(localized: "Request it where you find it", comment: "Seerr benefit title: request anywhere"),
                detail: String(localized: "Search, your watchlist and a show's page offer Request for anything that isn't on the server.", comment: "Seerr benefit detail: request anywhere")
            ),
            .init(
                symbol: "arrow.down.circle",
                title: String(localized: "See it on its way", comment: "Seerr benefit title: request progress"),
                detail: String(localized: "Follow each request from requested to approved to downloading, with how far along it is.", comment: "Seerr benefit detail: request progress")
            ),
            .init(
                symbol: "bell.badge",
                title: String(localized: "Know when it lands", comment: "Seerr benefit title: arrival notification"),
                detail: String(localized: "Requests join your watchlist, so Watchlist Arrivals tells you the moment they're ready.", comment: "Seerr benefit detail: arrival notification")
            ),
            .init(
                symbol: "person.2.badge.gearshape",
                title: String(localized: "Run the requests", comment: "Seerr benefit title: managing requests"),
                detail: String(localized: "If you run the server, Crucible Pro lets you approve, decline and retry everyone's requests from your phone or the couch.", comment: "Seerr benefit detail: managing requests"),
                needsPro: true
            ),
        ]
    )
    package static let privacy = String(localized: "Seerr runs on your own server. Crucible talks to it directly and signs in with your own account; nothing goes anywhere else.", comment: "Privacy note in Seerr settings")

    package static let searching = String(localized: "Looking for Seerr on your network…", comment: "Status while Crucible looks for Seerr next to the media server")
    package static let found = String(localized: "Found Seerr", comment: "Section title when Crucible found Seerr on the network")
    package static let notFound = String(localized: "Crucible didn't find Seerr next to your server. Enter its address.", comment: "Status when discovery found nothing")
    package static var connect: String {
        ServerKind.ofFirst == .plex
            ? String(localized: "Connect with Plex", comment: "Button that signs in to Seerr with the viewer's Plex account")
            : String(localized: "Connect with \(ServerKind.ofFirst.name)", comment: "Button that signs in to Seerr with the viewer's account on their own server; the placeholder is Jellyfin or Emby")
    }
    package static let enterAddress = String(localized: "Enter Address", comment: "Button that lets the viewer type the Seerr address")
    package static let guideSubtitle = String(localized: "Step by step, with the commands for your server", comment: "Subtitle of the row that opens the Seerr setup guide")
    package static let addressTitle = String(localized: "Seerr Address", comment: "Title of the prompt for the Seerr address")
    package static let addressMessage = String(localized: "The address you open Seerr at, such as 192.168.1.20:5055 or requests.example.com.", comment: "Message of the prompt for the Seerr address")
    package static let addressPlaceholder = String(localized: "Address", comment: "Placeholder of the Seerr address field")
    package static let useAPIKey = String(localized: "Use an API Key Instead", comment: "Button for connecting to Seerr with an API key")
    package static let apiKeyTitle = String(localized: "Seerr API Key", comment: "Title of the prompt for the Seerr API key")
    package static let apiKeyMessage = String(localized: "Find it in Seerr under Settings › General. Requests made with it are made as Seerr's administrator.", comment: "Message of the prompt for the Seerr API key")
    package static let apiKeyPlaceholder = String(localized: "API Key", comment: "Placeholder of the Seerr API key field")
    package static var passwordTitle: String { String(localized: "\(ServerKind.ofFirst.name) Password", comment: "Title of the prompt for the viewer's password when connecting Seerr; the placeholder is Emby") }
    package static var passwordMessage: String {
        String(localized: "Seerr checks it with \(ServerKind.ofFirst.name) and lets you in as yourself. Crucible doesn't keep it.", comment: "Message of the prompt for the viewer's password when connecting Seerr; the placeholder is Emby")
    }
    package static let connecting = String(localized: "Connecting…", comment: "Status while Crucible signs in to Seerr")
    package static let requesting = String(localized: "Requesting…", comment: "Request button while the request is being sent to Seerr")
    package static let connectFailed = String(localized: "Couldn't Connect", comment: "Title of the alert when connecting to Seerr failed")
    package static let disconnect = String(localized: "Disconnect", comment: "Button that disconnects Seerr")
    package static let disconnectTitle = String(localized: "Disconnect Seerr?", comment: "Confirmation title for disconnecting Seerr")
    package static let disconnectMessage = String(localized: "Crucible signs out of Seerr on this device. Your requests stay in Seerr.", comment: "Confirmation message for disconnecting Seerr")
    package static let reconnect = String(localized: "Connect Again", comment: "Button that reconnects Seerr after it signed Crucible out")
    package static let needsReconnect = String(localized: "Seerr signed Crucible out. Connect again to keep requesting.", comment: "Shown when Seerr refused the session")
    package static let restricted = String(localized: "This Plex Home profile can't request titles. The account owner can, on their own profile.", comment: "Shown on a restricted Home profile instead of Connect")
    package static let signedInAs = String(localized: "Signed In As", comment: "Seerr settings row naming the Seerr user")
    package static let apiKeyAccount = String(localized: "Seerr Administrator (API key)", comment: "Seerr settings value when connected with an API key")
    package static let canRequest = String(localized: "Can Request", comment: "Seerr settings row saying what the viewer may request")
    package static let autoApproved = String(localized: "Approved automatically", comment: "Seerr settings value: the viewer's requests need no approval")
    package static let needsApproval = String(localized: "Needs approval", comment: "Seerr settings value: the viewer's requests wait for approval")
    package static let cannotRequest = String(localized: "Not allowed", comment: "Seerr settings value: the viewer may not request")

    package static let request = String(localized: "Request", comment: "Button that asks Seerr for a title")
    package static let requestMore = String(localized: "Request More Seasons", comment: "Menu item that asks Seerr for seasons a show is missing")
    package static let requestTitle = String(localized: "Request", comment: "Title of the Request sheet")
    package static let chooseSeasons = String(localized: "Seasons", comment: "Section title for picking seasons to request")
    package static let allMissing = String(localized: "All Missing Seasons", comment: "Choice that requests every season the server lacks")
    package static let onlyAllSeasons = String(localized: "This Seerr takes whole shows only, so every missing season is requested.", comment: "Note when Seerr does not allow requesting single seasons")
    package static let withdraw = String(localized: "Withdraw Request", comment: "Button that withdraws the viewer's pending request")
    package static let reportMissing = String(localized: "Report Missing Episodes", comment: "Button that files a Seerr issue for episodes the server lacks")
    package static let reporting = String(localized: "Reporting…", comment: "Report Missing Episodes button while the issue is being sent to Seerr")
    package static let reported = String(localized: "Reported to Seerr", comment: "Shown once the missing episodes were reported as a Seerr issue")
    package static let reportedMissing = String(localized: "Reported missing", comment: "Requests list: a season whose missing episodes were reported to Seerr and are not on the server yet")
    package static let missingNote = String(localized: "Seerr won't take a request for a season it already has some of.",
                                            comment: "Request sheet, under Report Missing Episodes: why a season the server has part of cannot be requested")

    /// "S1 E2 “Open Ocean”", or "S1 E2" without a title.
    package static func missingEpisodeName(_ episode: SeerrMissingEpisode) -> String {
        let code = Formatters.episodeCode(episode.season, episode.episode) ?? "S\(episode.season) E\(episode.episode)"
        guard let title = episode.title, !title.isEmpty else { return code }
        return String(localized: "\(code) “\(title)”", comment: "An episode in a Seerr issue, its code and title, as in S01E02 “Open Ocean”")
    }

    package static func missingEpisodesMessage(_ names: String) -> String {
        String(localized: "Missing from the server: \(names).", comment: "Message of a Seerr issue reported from Crucible, listing the missing episodes")
    }

    package static func missingSeasonMessage(_ season: Int) -> String {
        String(localized: "Season \(season) is missing episodes on the server.", comment: "Message of a Seerr issue reported from Crucible for a season")
    }
    package static let play = String(localized: "Play", comment: "Button that opens a requested title once it arrived")
    package static let alsoWatchlist = String(localized: "Added to your Watchlist, so you'll hear when it arrives.", comment: "Note after requesting: the title was saved to the watchlist")
    package static let requested = String(localized: "Requested", comment: "Toast after a request was sent")
    package static let seeRequests = String(localized: "See Your Requests", comment: "Button after requesting that opens the requests screen")

    /// The Request button when only some seasons are chosen, e.g. Request 2 Seasons.
    package static func requestSeasons(_ count: Int) -> String {
        String(localized: "Request \(count) Seasons", comment: "Button that requests the chosen seasons, e.g. Request 2 Seasons")
    }
    package static let notConnectedTitle = String(localized: "Not on Your Server", comment: "Title when a title is not on the server and Seerr is not connected")
    package static let notConnectedMessage = String(localized: "Connect Seerr, Overseerr or Jellyseerr in Settings › Integrations and you can request it right here; Crucible tells you when it's ready to play.", comment: "Message when a title is not on the server and Seerr is not connected")
    package static let setUp = String(localized: "Set Up Requests", comment: "Button that opens the Seerr settings")
    /// For an alert whose two buttons stand side by side, where the whole name of it is cut.
    package static let setUpShort = String(localized: "Set Up", comment: "Button that starts setting something up")
    package static let notIdentified = String(localized: "Seerr couldn't identify this title.", comment: "Shown when Crucible finds no TMDB id for a title")

    package static let requests = String(localized: "Requests", comment: "Title of the Seerr requests screen and its row")
    package static let myRequests = String(localized: "Mine", comment: "Requests screen filter: the viewer's own requests")
    package static let everyone = String(localized: "Everyone", comment: "Requests screen filter: every request, for whoever approves them")
    package static let awaiting = String(localized: "Awaiting Approval", comment: "Requests screen filter: requests waiting for approval")
    /// For a filter as narrow as an iPhone's bar, where the whole of it is cut.
    package static let awaitingShort = String(localized: "Pending", comment: "Requests screen filter on an iPhone, one short word: requests waiting for approval")
    package static let noRequestsTitle = String(localized: "No Requests Yet", comment: "Empty requests screen title")
    package static let noRequestsText = String(localized: "Titles you request from your watchlist or a show's page appear here.", comment: "Empty requests screen message")
    package static let approve = String(localized: "Approve", comment: "Button that approves a Seerr request")
    package static let decline = String(localized: "Decline", comment: "Button that declines a Seerr request")
    package static let retry = String(localized: "Retry", comment: "Button that retries a failed Seerr request")
    package static let remove = String(localized: "Remove Request", comment: "Button that removes a Seerr request")

    package static let checking = String(localized: "Checking…")

    /// "Season 2", "Seasons 1–3" or "2 seasons", or nil for none.
    package static func seasons(_ seasons: [Int]) -> String? {
        let numbers = seasons.sorted()
        guard let first = numbers.first, let last = numbers.last else { return nil }
        if numbers.count == 1 { return String(localized: "Season \(first)", comment: "A show request for one season, e.g. Season 2") }
        if numbers == Array(first...last) { return String(localized: "Seasons \(first)–\(last)", comment: "A show request for a run of seasons, e.g. Seasons 1–3") }
        return String(localized: "\(numbers.count) seasons", comment: "A show request for several seasons that are not a run")
    }

    /// "Season 1 · Episode 10" or "Season 1 · 3 episodes", or the season alone when no episode is named.
    package static func missing(season: Int, episodes: [Int]) -> String {
        let season = String(localized: "Season \(season)", comment: "A show request for one season, e.g. Season 2")
        switch episodes.count {
        case 0: return season
        case 1: return season + " · " + String(localized: "Episode \(episodes[0])", comment: "One missing episode, e.g. Episode 10")
        default: return season + " · " + String(localized: "\(episodes.count) episodes", comment: "Number of episodes in a season")
        }
    }

    /// A download bringing what is missing, on one line: "Downloading · 3 MB/s · Ready in 5 minutes".
    package static func arriving(_ availability: SeerrAvailability, now: Date = Date()) -> String {
        [label(availability), detail(availability, now: now)].compactMap { $0 }.joined(separator: " · ")
    }

    package static func requestedBy(_ name: String) -> String {
        String(localized: "Requested by \(name)", comment: "Under a request on the requests screen, naming who asked")
    }

    package static func pendingCount(_ count: Int) -> String {
        String(localized: "\(count) awaiting approval", comment: "Seerr settings and You row: how many requests wait for approval")
    }

    /// A short label for where a title stands, for a badge or a button.
    package static func label(_ availability: SeerrAvailability) -> String {
        switch availability {
        case .notRequested: return String(localized: "Not Requested", comment: "Seerr state: nobody asked for it")
        case .pending: return String(localized: "Awaiting Approval", comment: "Seerr state: asked for, waiting for approval")
        case .approved: return String(localized: "Approved", comment: "Seerr state: approved, not downloading yet")
        case .downloading(let progress, _, let transfer):
            if let transfer, let phased = phaseLabel(transfer.phase, progress: progress) { return phased }
            guard let progress else { return String(localized: "Downloading", comment: "Seerr state: downloading, size unknown") }
            return String(localized: "Downloading \(Int((progress * 100).rounded()))%", comment: "Seerr state: downloading, with percent done")
        case .partiallyAvailable: return String(localized: "Partly on Your Server", comment: "Seerr state: some seasons arrived")
        case .available: return String(localized: "On Your Server", comment: "Seerr state: arrived and ready to play")
        case .declined: return String(localized: "Declined", comment: "Seerr state: the request was declined")
        case .failed: return String(localized: "Failed", comment: "Seerr state: Sonarr or Radarr could not add it")
        case .blocklisted: return String(localized: "Blocklisted", comment: "Seerr state: on Seerr's blocklist")
        }
    }

    /// The warning under a request or report that nothing has started fetching an hour after it went in.
    package static func notFetched(since: Date, now: Date = Date()) -> String {
        String(localized: "Nothing is downloading it yet · asked \(PortableFormat.relative(since, to: now, width: .full))",
               comment: "Warning under a Seerr request or missing-episode report that no download has started for, e.g. Nothing is downloading it yet · asked 2 days ago")
    }

    /// A line under the state, when there is more to say: how fast a download moves and when it should finish, or why it
    /// does not move.
    package static func detail(_ availability: SeerrAvailability, now: Date = Date()) -> String? {
        guard case .downloading(_, let eta, let transfer) = availability else { return nil }
        let ready = eta.flatMap { $0 > now ? String(localized: "Ready \(PortableFormat.relative($0, to: now, width: .full))", comment: "When a download should finish, e.g. Ready in 2 hours") : nil }
        guard let transfer else { return ready }
        switch transfer.phase {
        case .moving:
            let parts = [transfer.speed > 0 ? speed(transfer.speed) : nil, ready].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        case .done: return String(localized: "Waiting for your server to add it", comment: "Under a request whose download finished, before the media server added the file")
        case .stalled: return String(localized: "Nobody is sending it right now", comment: "Under a request whose download has no peers sending data")
        case .metadata: return String(localized: "Looking for peers", comment: "Under a request whose download is still fetching its file list")
        case .queued: return String(localized: "Waiting its turn to download", comment: "Under a request whose download is queued in the download client")
        case .paused: return String(localized: "Paused in your download client", comment: "Under a request whose download the owner paused")
        case .checking: return String(localized: "Checking what is already downloaded", comment: "Under a request whose download is verifying its files")
        case .error: return String(localized: "Your download client reports a problem", comment: "Under a request whose download stopped with an error")
        }
    }

    /// The label for a download that is not simply moving, or nil for one that is.
    private static func phaseLabel(_ phase: SeerrTransfer.Phase, progress: Double?) -> String? {
        let percent = progress.map { Int(($0 * 100).rounded()) }
        switch phase {
        case .moving: return nil
        case .done: return String(localized: "Downloaded", comment: "Seerr state: the download finished, the media server has not added it yet")
        case .stalled:
            guard let percent else { return String(localized: "Stalled", comment: "Seerr state: the download is not moving") }
            return String(localized: "Stalled at \(percent)%", comment: "Seerr state: the download is not moving, with percent done")
        case .paused:
            guard let percent else { return String(localized: "Paused", comment: "Seerr state: the download is paused") }
            return String(localized: "Paused at \(percent)%", comment: "Seerr state: the download is paused, with percent done")
        case .queued: return String(localized: "Queued", comment: "Seerr state: the download waits its turn")
        case .metadata: return String(localized: "Finding Peers", comment: "Seerr state: the download is fetching its file list")
        case .checking: return String(localized: "Checking Files", comment: "Seerr state: the download is verifying what it has")
        case .error: return String(localized: "Download Problem", comment: "Seerr state: the download stopped with an error")
        }
    }

    /// A download speed, such as 13.6 MB/s.
    package static func speed(_ bytesPerSecond: Int64) -> String {
        let size = ByteCountFormatter.string(fromByteCount: bytesPerSecond, countStyle: .decimal)
        return String(localized: "\(size)/s", comment: "A download speed: an amount of data per second, e.g. 13.6 MB/s")
    }

    /// Where a title stands, short and in sentence case for the line under its poster.
    package static func cardLabel(_ availability: SeerrAvailability) -> String {
        switch availability {
        case .available: return seasonStatus(.available)
        case .notRequested: return seasonStatus(.missing)
        case .partiallyAvailable: return String(localized: "Partly on your server", comment: "Under a poster: some seasons of the show arrived")
        case .pending: return String(localized: "Awaiting approval", comment: "Under a poster: requested, waiting for approval")
        default: return label(availability)
        }
    }

    package static func symbol(_ availability: SeerrAvailability) -> String {
        switch availability {
        case .notRequested: return "plus.circle"
        case .pending: return "hourglass"
        case .approved: return "checkmark.circle"
        case .downloading: return "arrow.down.circle"
        case .partiallyAvailable: return "circle.lefthalf.filled"
        case .available: return "play.circle"
        case .declined: return "xmark.circle"
        case .failed: return "exclamationmark.triangle"
        case .blocklisted: return "nosign"
        }
    }

    package static func seasonStatus(_ status: SeerrSeasonState.Status) -> String {
        switch status {
        case .missing: return String(localized: "Not on your server", comment: "Season state: missing")
        case .requested: return String(localized: "Requested", comment: "Season state: asked for")
        case .processing: return String(localized: "On its way", comment: "Season state: approved or downloading")
        case .partiallyAvailable: return String(localized: "Some episodes", comment: "Season state: some episodes arrived")
        case .available: return String(localized: "On your server", comment: "Season state: arrived")
        }
    }

    package static func seasonName(_ season: SeerrSeasonState) -> String {
        if let name = season.name, !name.isEmpty { return name }
        return String(localized: "Season \(season.number)", comment: "A season of a show, e.g. Season 2")
    }
}
