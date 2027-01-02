#if DEBUG
import CrucibleCore
import Foundation
import MidgarCore

/// The walk's hand on Downloads.
extension PhoneDebugWalk {
    /// `download=<key>` downloads that title anew, and `download=<key>:<fraction>` stops it there for three seconds first, as a pause or a
    /// lost connection does, which makes the server start it over in the middle.
    static func download(_ argument: String?, on tabBar: TabBarController) -> Bool {
        guard let parts = argument?.split(separator: ":"), let key = parts.first.map(String.init) else { return false }
        let pause = parts.count > 1 ? Double(parts[1]) : nil
        Task { @MainActor in
            guard let title = try? await tabBar.api.requestContainer(.metadata(ratingKey: key)).Metadata?.first else { return }
            let downloads = DownloadManager.shared
            downloads.delete(key)
            try? await Task.sleep(for: .seconds(1))
            let began = ContinuousClock.now
            downloads.enqueue(metadata: title)
            if let pause { await hold(key, at: pause) }
            while downloads.item(for: key)?.state.isActive == true { try? await Task.sleep(for: .milliseconds(100)) }
            MidgarLog.notice("Debug walk: download of \(key) is \(downloads.item(for: key)?.state.rawValue ?? "gone") after \(began.duration(to: .now))", category: .lifecycle)
        }
        return true
    }

    private static func hold(_ key: String, at fraction: Double) async {
        let downloads = DownloadManager.shared
        while let item = downloads.item(for: key), item.state.isActive, item.progress < fraction { try? await Task.sleep(for: .milliseconds(20)) }
        guard let item = downloads.item(for: key), item.state.isActive else { return }
        downloads.pause(key)
        MidgarLog.notice("Debug walk: download of \(key) held at \(item.progress)", category: .lifecycle)
        try? await Task.sleep(for: .seconds(3))
        downloads.resume(key)
    }
}
#endif
