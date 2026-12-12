import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Crucible Server as the demo shows it. Nobody trying the demo has a computer to put one on, so the demo's library stands in
/// for one: on every platform its fight night has its fight card, and on iPhone and iPad the sidebar and Settings show a
/// server that is set up, saying of itself what a real one says. Apple TV and Linux keep their server pages out of the
/// demo, as they keep Server & Connection out. Nothing there can be changed, and none of it is ever kept as a pairing.
@MainActor
package enum DemoCrucibleServer {
    /// Whether the demo's stand-in is the Crucible Server the app shows now.
    package static var isShown: Bool { DemoMode.shared.isActive }

    /// The rating key of the demo library's fight night, whose page carries its fight card.
    package static var fightNight: String? { isShown ? DemoMode.shared.endpoint?.fightNight : nil }

    /// What the server's page says under everything else, in place of the ways to change a real server.
    package static var note: String {
        String(
            localized: "This is the demo’s Crucible Server. With your own Plex server it is free, and one scan sets it up.",
            comment: "Shown in the demo under the made-up Crucible Server's details"
        )
    }

    /// The name the stand-in answers to: the demo library's own.
    package static var name: String { DemoMode.shared.endpoint?.serverName ?? CompanionCopy.title }

    /// That name while the stand-in is shown, for a row that names the server set up.
    package static var shownName: String? { isShown ? name : nil }

    /// The demo's torrent client: every title the stand-in Seerr has downloading moves at a steady speed toward its finish.
    nonisolated package static let arrivals: SeerrArrivals.Fetch = { titles in
        var found: [String: CompanionArrival] = [:]
        for title in titles {
            guard let tmdbID = title.id.split(separator: "/").last.flatMap({ Int($0) }),
                  let details = try? await SeerrTitles.shared.details(tmdbID: tmdbID, kind: title.kind),
                  let download = details.mediaInfo?.downloadStatus?.first, let size = download.size, size > 0 else { continue }
            let left = Int64(max(0, min(size, download.sizeLeft ?? 0)))
            let speed = Int64(11_400_000 + (tmdbID % 7) * 900_000)
            found[title.id] = CompanionArrival(
                progress: 1 - Double(left) / size, size: Int64(size), left: left, speed: speed, eta: Int(left / speed), phase: .moving, torrents: 1
            )
        }
        return found
    }

    /// The fight card the demo keeps for `ratingKey`, read where the real server answers it.
    package static func card(ratingKey: String) async -> SportsCardAnswer? {
        guard isShown, let base = DemoMode.shared.endpoint?.serverURL else { return nil }
        let source = base.appendingPathComponent("crucible/v1/sports/items/\(ratingKey)/card")
        guard let (data, response) = try? await URLSession.shared.data(from: source), (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }
        return try? JSONDecoder().decode(SportsCardAnswer.self, from: data)
    }

    /// Everything the server's page shows, as a server that has run for three days beside the demo's library would answer:
    /// its model, what it keeps, Library Research on the Sports library, and this device among the paired ones.
    /// `platform` is this device's as the server names platforms: `ios` or `ipados`.
    package static func overview(deviceName: String, platform: String, now: Date = Date()) -> CrucibleServerOverview {
        let time = Int(now.timeIntervalSince1970)
        let server = CompanionServer(name: name, hosts: [], fingerprint: fingerprint, token: "", deviceID: thisDevice,
                                     plexMachineIdentifier: DemoMode.shared.endpoint?.machineIdentifier)
        let hello = CompanionHello(protocolVersion: 1, name: name, version: version, fingerprint: fingerprint, brain: true,
                                   plexMachineIdentifier: server.plexMachineIdentifier, sports: true, addresses: nil, awaitingOwner: nil)
        let devices = [
            CompanionDevice(id: thisDevice, name: deviceName, platform: platform, created: time - running, lastSeen: time),
            CompanionDevice(id: "living-room", name: "Living Room", platform: "tvos", created: time - running, lastSeen: time - 2 * 3600),
            CompanionDevice(id: "study", name: "Study", platform: "linux", created: time - 86_400, lastSeen: time - 20 * 3600),
        ]
        let research = SportsReport(
            owner: false, ready: true, checks: [], settings: SportsSettings(on: true, agreed: true),
            libraries: [SportsLibrary(key: "sports", title: "Sports", chosen: true, researched: fightCards)],
            status: SportsStatus(phase: "idle"), counts: [:], items: []
        )
        return CrucibleServerOverview(
            server: server, hello: hello, brain: CompanionBrain(model: model, reachable: true),
            overview: CompanionOverview(started: time - running, owner: false, device: thisDevice, recaps: recaps, events: fightCards, cards: fightCards,
                                        downloads: CompanionDownloads(state: .on, client: "qBittorrent v5.3.1")),
            devices: devices, sports: research
        )
    }

    /// The stand-in at a glance, as the sidebar's card shows a paired server.
    package static func card(deviceName: String, platform: String) -> ServerCard {
        ServerCard(overview(deviceName: deviceName, platform: platform))
    }

    private static let thisDevice = "this-device"
    private static let version = "0.12.0"
    private static let model = "gemma4-12b"
    private static let fingerprint = "5c0de7a94b1f3e826d70a1c4f9e2b853d6471a0c9e3f5b28a7d4c61e0f93b2a8"
    private static let running = 3 * 86_400 + 5 * 3600
    /// One recap for each show the demo's library starts with watched episodes of, and its one fight night.
    private static let recaps = 7
    private static let fightCards = 1
}
