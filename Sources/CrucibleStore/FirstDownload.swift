import CrucibleCore
import Foundation
import MidgarCore
import StoreKit

/// Apple's record of the version of Crucible this Apple Account downloaded first, which says whether the copy keeps the early price
/// (`EarlyCopy`). It is asked for once and remembered, since it never changes. A copy Apple says nothing about is taken as an early
/// one: charging someone the usual price who was promised the lower one is the worse mistake.
package actor FirstDownload {
    package static let shared = FirstDownload()

    private static let key = "store.firstDownloadedVersion"
    /// The longest a screen with prices waits for Apple's answer.
    private static let patience: Duration = .seconds(3)

    private var lookup: Task<String?, Never>?

    package var isEarly: Bool {
        get async {
            if let known = UserDefaults.standard.string(forKey: Self.key) { return EarlyCopy.isEarly(originalAppVersion: known) }
            guard let answer = await answer() else { return true }
            return EarlyCopy.isEarly(originalAppVersion: answer)
        }
    }

    /// The version, or nil when Apple has not said within `patience`.
    private func answer() async -> String? {
        let (answers, continuation) = AsyncStream<String?>.makeStream()
        Task { continuation.yield(await version()) }
        Task {
            try? await Task.sleep(for: Self.patience)
            continuation.yield(nil)
        }
        return await answers.first { _ in true } ?? nil
    }

    /// One question at a time, which every caller joins; one Apple did not answer is asked again by the next.
    private func version() async -> String? {
        let current = lookup ?? Task { await Self.ask() }
        lookup = current
        let version = await current.value
        if version == nil { lookup = nil }
        return version
    }

    /// Only the App Store's own answer is remembered: the sandbox and TestFlight always say "1.0".
    private static func ask() async -> String? {
        do {
            guard case .verified(let download) = try await AppTransaction.shared else { return nil }
            if download.environment == .production { UserDefaults.standard.set(download.originalAppVersion, forKey: key) }
            MidgarLog.info("First downloaded as \(download.originalAppVersion) (\(download.environment.rawValue))", category: .store)
            return download.originalAppVersion
        } catch {
            MidgarLog.notice("The first download is not known: \(error)", category: .store)
            return nil
        }
    }
}
