import Foundation

/// What `/overview` says the server has been doing: since when it runs, whether the asking person owns it, which paired
/// device asked, and how much it keeps. A server from before 0.9.0 has no overview.
package struct CompanionOverview: Decodable, Equatable, Sendable {
    package var started: Int
    package var owner: Bool
    package var device: String
    package var recaps: Int
    package var events: Int
    package var cards: Int
    package var port: Int?
    /// Whether requests show their downloads, and from which client; a server from before 0.13.0 says nothing.
    package var downloads: CompanionDownloads?

    package init(started: Int, owner: Bool, device: String, recaps: Int = 0, events: Int = 0, cards: Int = 0, port: Int? = nil, downloads: CompanionDownloads? = nil) {
        self.started = started
        self.owner = owner
        self.device = device
        self.recaps = recaps
        self.events = events
        self.cards = cards
        self.port = port
        self.downloads = downloads
    }
}

/// Where request downloads stand on the server: read live from a torrent client, waiting for a sign-in, off, or with no
/// client found.
package struct CompanionDownloads: Decodable, Equatable, Sendable {
    package enum State: String, Decodable, Sendable {
        case on
        case off
        case signIn
        case missing
    }

    package var state: State
    /// The client and its version, such as "qBittorrent v5.3.1", while on.
    package var client: String?

    package init(state: State, client: String? = nil) {
        self.state = state
        self.client = client
    }

    package init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        state = (try? container.decode(State.self, forKey: .state)) ?? .missing
        client = try container.decodeIfPresent(String.self, forKey: .client)
    }

    private enum CodingKeys: String, CodingKey {
        case state, client
    }
}

/// A device paired with the server, as `/devices` lists it.
package struct CompanionDevice: Decodable, Equatable, Hashable, Sendable, Identifiable {
    package var id: String
    package var name: String
    package var platform: String
    package var created: Int
    package var lastSeen: Int

    package init(id: String, name: String, platform: String, created: Int, lastSeen: Int) {
        self.id = id
        self.name = name
        self.platform = platform
        self.created = created
        self.lastSeen = lastSeen
    }

    /// The SF Symbol of the kind of device that paired.
    package var symbol: String {
        switch platform {
        case "ios": "iphone"
        case "ipados": "ipad"
        case "tvos": "appletv"
        case "macos": "laptopcomputer"
        case "linux": "desktopcomputer"
        default: "app.connected.to.app.below.fill"
        }
    }

    /// The kind of device in words: iPhone, iPad, Apple TV, Mac, Linux.
    package var platformName: String {
        switch platform {
        case "ios": "iPhone"
        case "ipados": "iPad"
        case "tvos": "Apple TV"
        case "macos": "Mac"
        case "linux": "Linux"
        default: platform
        }
    }
}

struct CompanionDevices: Decodable, Sendable {
    let devices: [CompanionDevice]
}

/// Everything Crucible Server's page shows about the paired server, gathered at once: who it is and where it answers,
/// its model, what it keeps, Library Research, and the devices paired with it. Each part is asked for on its own, so a
/// server from before an endpoint existed still shows the rest.
package struct CrucibleServerOverview: Equatable, Sendable {
    package var server: CompanionServer
    package var hello: CompanionHello?
    package var brain: CompanionBrain?
    package var overview: CompanionOverview?
    package var devices: [CompanionDevice]
    package var sports: SportsReport?
    /// Why the server could not be asked, when it could not.
    package var failure: CompanionError?

    package init(server: CompanionServer, hello: CompanionHello? = nil, brain: CompanionBrain? = nil, overview: CompanionOverview? = nil,
                 devices: [CompanionDevice] = [], sports: SportsReport? = nil, failure: CompanionError? = nil) {
        self.server = server
        self.hello = hello
        self.brain = brain
        self.overview = overview
        self.devices = devices
        self.sports = sports
        self.failure = failure
    }

    /// Asks the server for every part at once; the brain's answer decides whether it answers at all.
    package static func load(_ client: CompanionClient) async -> CrucibleServerOverview {
        async let hello = Self.attempt { () async throws(CompanionError) in try await client.hello() }
        async let brain = Self.attempt { () async throws(CompanionError) in try await client.brain() }
        async let overview = Self.attempt { () async throws(CompanionError) in try await client.overview() }
        async let devices = Self.attempt { () async throws(CompanionError) in try await client.devices() }
        async let sports = Self.attempt { () async throws(CompanionError) in try await client.sports() }
        let brainResult = await brain
        var result = CrucibleServerOverview(server: client.server)
        result.hello = try? (await hello).get()
        result.overview = try? (await overview).get()
        result.devices = (try? (await devices).get()) ?? []
        result.sports = try? (await sports).get()
        switch brainResult {
        case .success(let answer): result.brain = answer
        case .failure(let error): result.failure = error
        }
        return result
    }

    private static func attempt<Answer: Sendable>(_ work: () async throws(CompanionError) -> Answer) async -> Result<Answer, CompanionError> {
        do throws(CompanionError) {
            return .success(try await work())
        } catch {
            return .failure(error)
        }
    }

    package var answers: Bool { failure == nil }

    /// The id the server knows this device by.
    package var thisDevice: String { overview?.device ?? server.deviceID }

    package var isOwner: Bool { overview?.owner ?? false }

    /// This device first, then the others by when they were last seen, newest first.
    package var sortedDevices: [CompanionDevice] {
        devices.sorted { left, right in
            if (left.id == thisDevice) != (right.id == thisDevice) { return left.id == thisDevice }
            return left.lastSeen > right.lastSeen
        }
    }

    /// Whether this person may unpair `device`: their own device always, another only when they own the server.
    package func canRemove(_ device: CompanionDevice) -> Bool {
        device.id == thisDevice || isOwner
    }

    /// The server's tallies, the ones a server keeps at all: recaps written, fight cards, researched events, and the
    /// files Library Research named. The devices are a list of their own, so they are not a tally.
    package var stats: [Stat] {
        var stats: [Stat] = []
        if let overview {
            stats.append(Stat(id: "recaps", value: overview.recaps, label: ServerOverviewCopy.recapsWritten, symbol: "text.book.closed"))
            if sports != nil || overview.cards > 0 {
                stats.append(Stat(id: "cards", value: overview.cards, label: ServerOverviewCopy.fightCards, symbol: "figure.boxing"))
                stats.append(Stat(id: "events", value: overview.events, label: ServerOverviewCopy.eventsResearched, symbol: "magnifyingglass"))
            }
        }
        if let sports {
            let researched = sports.libraries.reduce(0) { $0 + $1.researched }
            stats.append(Stat(id: "files", value: researched, label: ServerOverviewCopy.filesNamed, symbol: "film.stack"))
        }
        return stats
    }

    package struct Stat: Equatable, Hashable, Sendable, Identifiable {
        package var id: String
        package var value: Int
        package var label: String
        package var symbol: String

        /// The tally as a tile shows it: whole below ten thousand, compact above ("12K", "1.2M").
        package var formattedValue: String {
            value < 10_000 ? value.formatted() : value.formatted(.number.notation(.compactName).precision(.significantDigits(2...3)))
        }
    }

    /// One line of what the server is: its name, version, uptime, model and where it answers.
    package struct Detail: Equatable, Hashable, Sendable, Identifiable {
        package var id: String
        package var label: String
        package var value: String
        package var symbol: String
    }

    package func details(now: Date = Date()) -> [Detail] {
        var details: [Detail] = []
        if let hello {
            details.append(Detail(id: "version", label: ServerOverviewCopy.version, value: hello.version, symbol: "number"))
        }
        if let overview, overview.started > 0 {
            let since = Date(timeIntervalSince1970: TimeInterval(overview.started))
            details.append(Detail(id: "uptime", label: ServerOverviewCopy.running, value: ServerOverviewCopy.runningFor(since: since, now: now), symbol: "clock"))
        }
        if let brain {
            details.append(Detail(id: "model", label: ServerOverviewCopy.model, value: brain.model ?? ServerOverviewCopy.noModel, symbol: "cpu"))
            if brain.model != nil {
                details.append(Detail(id: "modelPlace", label: ServerOverviewCopy.writesOn,
                                      value: brain.outside ?? ServerOverviewCopy.ownHardware, symbol: brain.outside == nil ? "house" : "cloud"))
            }
        }
        if let downloads = overview?.downloads {
            details.append(Detail(id: "downloads", label: ServerOverviewCopy.downloadsFrom, value: ServerOverviewCopy.downloads(downloads), symbol: "arrow.down.circle"))
        }
        let addresses = hello?.addresses ?? []
        if !addresses.isEmpty {
            details.append(Detail(id: "addresses", label: ServerOverviewCopy.addresses, value: addresses.joined(separator: "\n"), symbol: "network"))
        }
        if let hello {
            details.append(Detail(id: "fingerprint", label: ServerOverviewCopy.fingerprint, value: ServerOverviewCopy.shortFingerprint(hello.fingerprint), symbol: "lock.shield"))
        }
        return details
    }

    /// What the server can do for this device, each on or off.
    package struct Feature: Equatable, Hashable, Sendable, Identifiable {
        package var id: String
        package var title: String
        package var isOn: Bool
        package var symbol: String
    }

    package var features: [Feature] {
        guard let hello else { return [] }
        return [
            Feature(id: "skips", title: ServerOverviewCopy.exactSkips, isOn: true, symbol: "forward.end"),
            Feature(id: "recaps", title: CompanionCopy.previouslyOn, isOn: hello.brain && brain?.model != nil, symbol: "text.book.closed"),
            Feature(id: "sports", title: SportsCopy.title, isOn: sports?.settings.on ?? false, symbol: "sportscourt"),
        ] + (overview?.downloads.map { [Feature(id: "downloads", title: ServerOverviewCopy.requestDownloads, isOn: $0.state == .on, symbol: "arrow.down.circle")] } ?? [])
    }

    /// Library Research in one line: what it is doing now and what waits, or that it is off.
    package var sportsSummary: String? {
        guard let sports else { return nil }
        guard sports.settings.on else { return ServerOverviewCopy.off }
        var parts = [sports.status.current.map { ServerOverviewCopy.researching($0.name) } ?? SportsCopy.phase(sports.status)]
        if sports.status.queued > 0 { parts.append(SportsCopy.queued(sports.status.queued)) }
        return parts.joined(separator: " · ")
    }

    /// The status line: ready with its model, why it does not answer, or that it is being asked.
    package var status: String {
        if let failure { return failure.message }
        return brain.map(CompanionCopy.status) ?? CompanionCopy.checking
    }

    /// "Linux · seen 5 minutes ago", or "Linux · this device".
    package func deviceDetail(_ device: CompanionDevice, now: Date = Date()) -> String {
        if device.id == thisDevice { return "\(device.platformName) · \(ServerOverviewCopy.thisDevice)" }
        let seen = PortableFormat.relative(Date(timeIntervalSince1970: TimeInterval(device.lastSeen)), to: now, width: .full)
        return "\(device.platformName) · \(ServerOverviewCopy.seen(seen))"
    }
}

/// The words of Crucible Server's overview, shared by every platform.
package enum ServerOverviewCopy {
    package static let recapsWritten = String(localized: "Recaps Written", comment: "Crucible Server overview tally: Previously On recaps the server wrote and keeps")
    package static let fightCards = String(localized: "Fight Cards", comment: "Crucible Server overview tally: fight cards the server keeps")
    package static let eventsResearched = String(localized: "Events Researched", comment: "Crucible Server overview tally: sports events Library Research looked up")
    package static let filesNamed = String(localized: "Files Named", comment: "Crucible Server overview tally: files Library Research named in Plex")
    package static let version = String(localized: "Version", comment: "Crucible Server overview: the server's version")
    package static let running = String(localized: "Running", comment: "Crucible Server overview: how long the server has been running")
    package static let model = String(localized: "Model", comment: "Crucible Server overview: the model the server writes with")
    package static let noModel = String(localized: "None yet", comment: "Crucible Server overview: the server has no model set up")
    package static let writesOn = String(localized: "Writes On", comment: "Crucible Server overview: where the model runs, this computer or a hosted service")
    package static let ownHardware = String(localized: "The computer with Plex", comment: "Crucible Server overview: the model runs on the owner's own computer")
    package static let addresses = String(localized: "Addresses", comment: "Crucible Server overview: where the server answers on the home network and tailnet")
    package static let fingerprint = String(localized: "Certificate", comment: "Crucible Server overview: the fingerprint of the certificate this device pinned")
    package static let requestDownloads = String(localized: "Request Downloads", comment: "Crucible Server feature: requested titles show their live download progress")
    package static let downloadsFrom = String(localized: "Downloads From", comment: "Crucible Server overview: the torrent client request downloads are read from")

    /// Where request downloads come from, or what the owner does to turn them on.
    package static func downloads(_ downloads: CompanionDownloads) -> String {
        switch downloads.state {
        case .on: return downloads.client ?? "qBittorrent"
        case .off: return String(localized: "Off · turn on with crucible-server downloads --on", comment: "Crucible Server overview: request downloads were turned off; the command turns them on")
        case .signIn: return String(localized: "qBittorrent asks for a sign-in · run crucible-server downloads --username NAME", comment: "Crucible Server overview: the torrent client needs a user and password; the command gives them")
        case .missing: return String(localized: "No qBittorrent found · turn on its Web UI, or run crucible-server downloads", comment: "Crucible Server overview: no torrent client found; what to do")
        }
    }

    package static let exactSkips = String(localized: "Exact Skips", comment: "Crucible Server feature: skips that land on the intro's real cuts")
    package static let features = String(localized: "Features", comment: "Crucible Server overview section of what the server does")
    package static let devices = String(localized: "Paired Devices", comment: "Crucible Server overview section listing the devices paired with it")
    package static let details = String(localized: "Server", comment: "Crucible Server overview section of the server's details")
    package static let thisDevice = String(localized: "this device", comment: "Crucible Server overview: marks the device the list is shown on, e.g. Linux · this device")
    package static let on = String(localized: "On", comment: "A feature is on")
    package static let off = String(localized: "Off", comment: "A feature is off")
    package static let online = String(localized: "Online", comment: "Crucible Server overview: the server answers")
    package static let offline = String(localized: "Not Answering", comment: "Crucible Server overview: the server does not answer")
    package static let unpairDevice = String(localized: "Unpair", comment: "Button that unpairs another device from Crucible Server")
    package static let copyAddress = String(localized: "Copy Address", comment: "Copies the address Crucible Server answers at")
    package static let ownerOnly = String(localized: "Only the person who owns the Plex server can unpair other devices.", comment: "Crucible Server overview: why another device cannot be unpaired")

    package static func seen(_ relative: String) -> String {
        String(localized: "seen \(relative)", comment: "Crucible Server overview: when a paired device last asked, e.g. seen 5 minutes ago")
    }

    package static func researching(_ name: String) -> String {
        String(localized: "Researching \(name)", comment: "Crucible Server overview: what Library Research works on, e.g. Researching UFC 334")
    }

    package static func unpairQuestion(_ device: String) -> String {
        String(localized: "Unpair \(device)?", comment: "Confirmation before unpairing another device from Crucible Server, e.g. Unpair Living Room?")
    }

    package static func unpairOtherMessage(_ device: String) -> String {
        String(localized: "\(device) stops using Crucible Server until it pairs again.", comment: "Confirmation message before unpairing another device, e.g. Living Room stops using Crucible Server until it pairs again.")
    }

    /// "for 3 days", "for 5 hours": how long the server has run, never less than a minute.
    package static func runningFor(since: Date, now: Date) -> String {
        let seconds = max(60, now.timeIntervalSince(since))
        let days = Int(seconds / 86_400)
        if days == 1 {
            return String(localized: "For a day", comment: "Crucible Server overview: the server has run for one to two days")
        }
        if days > 1 {
            return String(localized: "For \(days) days", comment: "Crucible Server overview: how long the server has run, two days or more, e.g. For 3 days")
        }
        let length = PortableFormat.duration(seconds, width: .full, dropZeros: true) ?? ""
        return String(localized: "For \(length)", comment: "Crucible Server overview: how long the server has run, e.g. For 2 hours, 5 minutes")
    }

    /// The first 8 pairs of a SHA-256 fingerprint, grouped as the terminal prints them: "3f:a1:…".
    package static func shortFingerprint(_ fingerprint: String) -> String {
        let hex = Array(fingerprint.lowercased().filter(\.isHexDigit))
        let pairs = stride(from: 0, to: min(hex.count, 16), by: 2).map { String(hex[$0..<min($0 + 2, hex.count)]) }
        return pairs.joined(separator: ":") + (hex.count > 16 ? "…" : "")
    }
}
