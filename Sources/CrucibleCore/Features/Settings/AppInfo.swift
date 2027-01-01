import Foundation

/// Version, licence and credits shown by the About screens and the diagnostics report.
package enum AppInfo {
    package struct Acknowledgement: Equatable, Sendable {
        package let name: String
        package let license: String
        /// Where its source is, in the version the app was built with where its licence asks for that.
        package let url: URL
        /// The files in `Resources/Licenses` its licence asks the app to carry.
        package let texts: [String]

        package var text: String { texts.compactMap { Self.read("\($0).txt", in: "Licenses") }.joined(separator: "\n\n\n") }

        static func read(_ name: String, in folder: String? = nil) -> String? {
            Bundle.main.url(forResource: name, withExtension: nil, subdirectory: folder).flatMap { try? String(contentsOf: $0, encoding: .utf8) }
        }
    }

    package static let sourceURL = URL(string: "https://github.com/guitaripod/Crucible")
    package static let appStoreID = "6822066419"
    package static let licenseName = "GPL-3.0"
    /// Where a build without the bug board takes questions.
    package static let issuesURL = URL(string: "https://github.com/guitaripod/Crucible/issues")
    package static let licenseSummary = String(localized: "Crucible is free software, released under the GNU General Public License v3.0. You can read, change and share the source.")

    /// The app's own licence in full.
    package static var licenseText: String { Acknowledgement.read("LICENSE") ?? licenseSummary }

    /// What the App Store apps are built with. All but the first come with the engine behind Original Files.
    package static let acknowledgements = [
        Acknowledgement(name: "GRDB.swift", license: "MIT", url: URL(string: "https://github.com/groue/GRDB.swift")!, texts: ["GRDB"]),
        Acknowledgement(name: "AetherEngine", license: "LGPL-3.0", url: URL(string: "https://github.com/superuser404notfound/AetherEngine/tree/8.0.0")!, texts: ["AetherEngine"]),
        Acknowledgement(name: "FFmpeg", license: "LGPL-2.1", url: URL(string: "https://github.com/superuser404notfound/FFmpegBuild/tree/4.5.0")!, texts: ["LGPL-2.1"]),
        Acknowledgement(name: "libzvbi", license: "LGPL-2.1", url: URL(string: "https://github.com/superuser404notfound/FFmpegBuild/tree/4.5.0")!, texts: ["libzvbi-ure", "LGPL-2.1"]),
        Acknowledgement(name: "dav1d", license: "BSD-2-Clause", url: URL(string: "https://code.videolan.org/videolan/dav1d")!, texts: ["dav1d"]),
        Acknowledgement(name: "zimg", license: "WTFPL", url: URL(string: "https://github.com/sekrit-twc/zimg")!, texts: ["zimg"]),
        Acknowledgement(name: "libdovi", license: "MIT", url: URL(string: "https://github.com/quietvoid/dovi_tool")!, texts: ["libdovi"]),
        Acknowledgement(name: "Anime4K", license: "MIT", url: URL(string: "https://github.com/bloc97/Anime4K")!, texts: ["Anime4K"]),
    ]

    /// The version and build an app without an Info.plist (the Linux client) reports in place of the bundle's.
    nonisolated(unsafe) package static var override: (version: String, build: String)?

    package static var versionText: String { override?.version ?? versionText(from: Bundle.main.infoDictionary) }

    package static var buildText: String { override?.build ?? buildText(from: Bundle.main.infoDictionary) }

    /// "2.0.1 (7)", the form the You tab and the Settings footer print.
    package static var versionSummary: String { "\(versionText) (\(buildText))" }

    static func versionText(from info: [String: Any]?) -> String {
        info?["CFBundleShortVersionString"] as? String ?? "1.0"
    }

    static func buildText(from info: [String: Any]?) -> String {
        info?["CFBundleVersion"] as? String ?? "1"
    }
}
