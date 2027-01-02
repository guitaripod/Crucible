import UIKit
@testable import Crucible
@testable import CrucibleCore

/// Seeds the app with a mock Plex connection and drives it through the screens used for marketing
/// captures. Each `capture(_:)` raises a `<name>.ready` file and waits for the outer script to take
/// the simulator screenshot and answer with `<name>.ack`.
@MainActor
enum ShotHarness {
    static var signalDirectory: String {
        ProcessInfo.processInfo.environment["CRUCIBLE_SIGNAL_DIR"] ?? "/tmp/crucible-shots"
    }

    static func bootstrap() {
        let environment = ProcessInfo.processInfo.environment
        let base = URL(string: environment["CRUCIBLE_MOCK"] ?? "http://127.0.0.1:32400")!
        if let script = environment["CRUCIBLE_SHOT_SCRIPT"], script.hasPrefix("demo") {
            bootstrapDemo(script: script, mock: base, environment: environment)
            return
        }
        ServerBootstrap.clear()
        ServerBootstrap.saveToken("mock-token")
        ServerBootstrap.saveServer(uri: base, name: "Nimbus", machineIdentifier: "9c1f0e2a7b3d4e5f8a6b1c2d3e4f5a6b")
        UserDefaults.standard.set("Marcus", forKey: "plex_account_name")
        joinServers(environment["CRUCIBLE_SHOT_SERVERS"])
        if environment["CRUCIBLE_LIGHT"] == "1" {
            Preferences.appearance = .light
        } else {
            Preferences.appearance = .dark
        }

        DownloadSeeder.seed(base: base, specs: [
            .init(ratingKey: "4009", state: .completed, progress: 1, watched: 1.0, gigabytes: 1.3, ageDays: 6),
            .init(ratingKey: "4010", state: .completed, progress: 1, watched: 1.0, gigabytes: 1.2, ageDays: 6),
            .init(ratingKey: "4011", state: .completed, progress: 1, watched: 0, gigabytes: 1.4, ageDays: 5),
            .init(ratingKey: "4012", state: .completed, progress: 1, watched: 0.58, gigabytes: 1.3, ageDays: 5),
            .init(ratingKey: "4036", state: .completed, progress: 1, watched: 0, gigabytes: 1.1, ageDays: 3),
            .init(ratingKey: "4037", state: .completed, progress: 1, watched: 0, gigabytes: 1.2, ageDays: 3),
            .init(ratingKey: "1002", state: .completed, progress: 1, watched: 0.42, gigabytes: 6.4, ageDays: 2),
            .init(ratingKey: "1017", state: .completed, progress: 1, watched: 1.0, gigabytes: 5.9, ageDays: 9),
            .init(ratingKey: "4013", state: .paused, progress: 0.64, watched: 0, gigabytes: 1.3, ageDays: 0.1),
        ])

        if ["watch", "store", "three"].contains(environment["CRUCIBLE_SHOT_SCRIPT"] ?? "") { WatchShotScript.prepare() }

        if environment["CRUCIBLE_PROBE"] == "1" {
            NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated { LayoutProbe.run() }
            }
            return
        }

        var started = false
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard !started else { return }
                started = true
                Task {
                    await ShotIntegrations.connect()
                    if environment["CRUCIBLE_SHOT_SCRIPT"] == "pro" {
                        await ProShotScript.run()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "flow" {
                        await EpisodeFlowProbe.run()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "subtitles" {
                        await SubtitleProbe.run()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "essentials" {
                        await ShotScript.runEssentials()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "integrations" {
                        await ShotScript.runIntegrations()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "companion" {
                        await ShotScript.runCompanion()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "watchcard" {
                        await WatchCardShotScript.run()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "watch" {
                        await WatchShotScript.run()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "store" {
                        await StoreShotScript.run()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "words" {
                        await StoreShotScript.runWords()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "eyecomfort" {
                        await StoreShotScript.runEyeComfort()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "livetv" {
                        await StoreShotScript.runLiveTV()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "community" {
                        await StoreShotScript.runCommunity()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "fightcard" {
                        await StoreShotScript.runFightCard()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "three" {
                        await StoreShotScript.runThree()
                    } else if environment["CRUCIBLE_SHOT_SCRIPT"] == "fresh" {
                        await StoreShotScript.runFresh()
                    } else {
                        await ShotScript.run()
                    }
                }
            }
        }
    }

    /// Seats real Jellyfin and Emby servers beside the mock Plex server, each given as `kind|name|address|id|user id|token` and
    /// parted by a semicolon (`marketing/shots/three.sh` makes the line).
    private static func joinServers(_ servers: String?) {
        for server in (servers ?? "").split(separator: ";") {
            let parts = server.split(separator: "|").map(String.init)
            guard parts.count == 6, let kind = ServerKind(rawValue: parts[0]), let address = URL(string: parts[2]) else { continue }
            ServerRoster().join(kind: kind, id: parts[3], name: parts[1], addresses: [address], userID: parts[4], token: parts[5])
        }
    }

    /// The demo starts from the Welcome screen with nothing saved, unless a relaunch is being tested, which keeps what the first run left.
    private static func bootstrapDemo(script: String, mock: URL, environment: [String: String]) {
        if script != "demo-resume" {
            ServerBootstrap.clear()
            UserDefaults.standard.set(false, forKey: DemoMode.activeKey)
        }
        Preferences.appearance = environment["CRUCIBLE_LIGHT"] == "1" ? .light : .dark
        DemoShotScript.prepare(mock: mock)
        var started = false
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                guard !started else { return }
                started = true
                Task { await DemoShotScript.run() }
            }
        }
    }

    static func capture(_ name: String) async {
        let fileManager = FileManager.default
        try? fileManager.createDirectory(atPath: signalDirectory, withIntermediateDirectories: true)
        let ready = "\(signalDirectory)/\(name).ready"
        let ack = "\(signalDirectory)/\(name).ack"
        try? fileManager.removeItem(atPath: ack)
        fileManager.createFile(atPath: ready, contents: nil)
        for _ in 0..<300 {
            if fileManager.fileExists(atPath: ack) { return }
            try? await Task.sleep(for: .milliseconds(100))
        }
    }

    static func settle(_ seconds: Double) async {
        try? await Task.sleep(for: .seconds(seconds))
    }

    static var rootWindow: UIWindow? {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
            if let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first { return window }
        }
        return nil
    }

    static func waitForTabBar() async -> TabBarController? {
        for _ in 0..<300 {
            if let tabBar = rootWindow?.rootViewController as? TabBarController { return tabBar }
            try? await Task.sleep(for: .milliseconds(200))
        }
        return nil
    }
}
