import Foundation

package enum AppPlatform {
    package static var isTV: Bool {
        #if os(tvOS)
        return true
        #else
        return false
        #endif
    }

    package static var isLinux: Bool {
        #if os(Linux)
        return true
        #else
        return false
        #endif
    }

    /// Whether there is a Home Screen an app can put a widget on.
    package static var hasWidgets: Bool { !isLinux && !isTV }

    /// Whether the system has calls an app can share a title in.
    package static var hasCalls: Bool { !isLinux }

    package static var plexName: String {
        isLinux ? "Linux" : isTV ? "tvOS" : "iOS"
    }

    /// The server's own client profile a converted stream starts from where it has none for `plexName`: Plex Media Server
    /// refuses a stream for platform Linux with 400 (no matching profile), so Linux names the empty Generic profile, which the
    /// stream's `X-Plex-Client-Profile-Extra` fills with everything it takes.
    package static var plexProfileName: String? {
        isLinux ? "Generic" : nil
    }

    package static var fallbackDeviceName: String {
        isLinux ? "Linux" : isTV ? "Apple TV" : "iPhone"
    }

    /// The maker's name for the model, such as `iPhone17,1`.
    static var deviceModel: String {
        ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"] ?? systemName(\.machine) ?? fallbackDeviceName
    }

    /// What the viewer calls this device among their own: the kind of it, and on a computer its name on the network.
    package static let deviceName: String = {
        #if os(Linux)
        return systemName(\.nodename)?.split(separator: ".").first.map(String.init) ?? fallbackDeviceName
        #else
        if ProcessInfo.processInfo.isMacCatalystApp || ProcessInfo.processInfo.isiOSAppOnMac { return "Mac" }
        return deviceModel.hasPrefix("iPad") ? "iPad" : fallbackDeviceName
        #endif
    }()

    /// One of the texts the system keeps about itself.
    private static func systemName<Text>(_ field: KeyPath<utsname, Text>) -> String? {
        var system = utsname()
        uname(&system)
        return withUnsafeBytes(of: system[keyPath: field]) { bytes in
            let text = String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self)
            return text.isEmpty ? nil : text
        }
    }

    package static var persistentDirectory: URL {
        #if os(Linux)
        return xdgDirectory("XDG_DATA_HOME", fallback: ".local/share")
        #else
        let domain: FileManager.SearchPathDirectory = isTV ? .cachesDirectory : .applicationSupportDirectory
        return (try? FileManager.default.url(for: domain, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        #endif
    }

    /// Where re-fetchable data goes (artwork): `$XDG_CACHE_HOME/crucible` on Linux, Caches on Apple platforms.
    package static var cachesDirectory: URL {
        #if os(Linux)
        return xdgDirectory("XDG_CACHE_HOME", fallback: ".cache")
        #else
        return (try? FileManager.default.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true))
            ?? FileManager.default.temporaryDirectory
        #endif
    }

    package static var logsDirectory: URL {
        #if os(Linux)
        return xdgDirectory("XDG_STATE_HOME", fallback: ".local/state")
        #else
        let domain: FileManager.SearchPathDirectory = isTV ? .cachesDirectory : .libraryDirectory
        guard let base = try? FileManager.default.url(for: domain, in: .userDomainMask, appropriateFor: nil, create: true) else {
            return FileManager.default.temporaryDirectory
        }
        return base.appendingPathComponent("Logs", isDirectory: true)
        #endif
    }

    #if os(Linux)
    /// `$variable/crucible`, or `~/fallback/crucible` when the variable is unset, created on first use.
    private static func xdgDirectory(_ variable: String, fallback: String) -> URL {
        let environment = ProcessInfo.processInfo.environment
        let base = environment[variable].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(fallback, isDirectory: true)
        let directory = base.appendingPathComponent("crucible", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }
    #endif
}
