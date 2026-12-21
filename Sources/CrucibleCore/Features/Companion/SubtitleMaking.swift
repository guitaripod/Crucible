import Foundation
import MidgarCore

/// Subtitles Crucible Server made: written beside the video in `language`, from the video's own subtitles in another
/// language (`origin` "subtitles") or from its speech, with the stream Plex lists them as once it has looked.
package struct CompanionSubtitles: Decodable, Equatable, Sendable {
    package let language: String
    package let origin: String
    package let cues: Int
    package let file: String
    package let streamId: Int?
    package let seconds: Int
}

/// Subtitles made on demand by the paired Crucible Server, for every player: which titles are being made now, so a menu
/// opened meanwhile says so instead of offering it twice.
@MainActor
package final class SubtitleMaking {
    package static let shared = SubtitleMaking()

    private var making = Set<String>()
    private var observers = [UUID: @MainActor () -> Void]()

    /// Whether this device can ask: a Crucible Server is paired. A server too old to make subtitles says so when asked.
    package var canOffer: Bool { CompanionClient.paired() != nil }

    package func isMaking(_ ratingKey: String) -> Bool {
        making.contains(ratingKey)
    }

    /// Asks the server for subtitles of `ratingKey` in this device's language and waits for them.
    package func make(ratingKey: String) async throws(CompanionError) -> CompanionSubtitles {
        guard let client = CompanionClient.paired() else { throw .notPaired }
        guard making.insert(ratingKey).inserted else { throw .busy }
        notify()
        defer {
            making.remove(ratingKey)
            notify()
        }
        MidgarLog.notice("Asking Crucible Server for subtitles ratingKey=\(ratingKey)", category: .playback)
        let made = try await client.makeSubtitles(item: ratingKey)
        MidgarLog.notice("Crucible Server made subtitles ratingKey=\(ratingKey) cues=\(made.cues) stream=\(made.streamId.map(String.init) ?? "none") in \(made.seconds) s", category: .playback)
        return made
    }

    @discardableResult
    package func addObserver(_ handler: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    package func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    private func notify() {
        observers.values.forEach { $0() }
    }
}

/// The words every player uses to offer subtitles from Crucible Server.
package enum SubtitleMakingCopy {
    /// This device's language by name, in that language's own words where the interface uses it.
    package static var languageName: String {
        let code = Bundle.main.preferredLocalizations.first ?? "en"
        return Formatters.interfaceLocale.localizedString(forLanguageCode: code) ?? code
    }

    package static var offer: String {
        String(localized: "Make Subtitles in \(languageName)", comment: "Player subtitle menu: ask Crucible Server to translate subtitles into the device's language, e.g. Make Subtitles in English")
    }

    package static var offerDetail: String {
        String(localized: "Crucible Server translates them in about a minute", comment: "Player subtitle menu: under Make Subtitles in English")
    }

    package static var making: String {
        String(localized: "Making Subtitles in \(languageName)…", comment: "Player subtitle menu and message while Crucible Server makes subtitles, e.g. Making Subtitles in English…")
    }

    package static var ready: String {
        String(localized: "Subtitles in \(languageName) are on", comment: "Player message once Crucible Server made subtitles and they show, e.g. Subtitles in English are on")
    }

    package static var failedTitle: String {
        String(localized: "Couldn't Make Subtitles", comment: "Alert title when Crucible Server could not make subtitles")
    }

    package static func failure(_ error: CompanionError) -> String {
        if case .refused(let message) = error, message.contains("404") || message.lowercased().contains("not found") {
            return String(localized: "Update Crucible Server to make subtitles.", comment: "Crucible Server error when the server is too old to make subtitles")
        }
        return error.message
    }
}
