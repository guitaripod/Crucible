import AetherEngine
import Foundation
import MidgarCore
import os

/// The engine's own last lines, kept in memory and written to the app's log only when a file fails: it says far too much to log as it
/// plays, and what it said just before is what explains a failure.
final class EngineDiary: Sendable {
    static let shared = EngineDiary()

    private static let length = 80

    private let lines = OSAllocatedUnfairLock(initialState: [String]())

    func start() {
        #if DEBUG
        if ProcessInfo.processInfo.environment["CRUCIBLE_ENGINE"] == "talk" {
            EngineLog.handler = { MidgarLog.notice("Engine: \($0)", category: .playback) }
            return
        }
        #endif
        EngineLog.handler = { [lines] line in
            lines.withLock { lines in
                if lines.count >= Self.length { lines.removeFirst(lines.count - Self.length + 1) }
                lines.append(line)
            }
        }
    }

    /// Writes down what the engine said before `event`, and forgets it.
    func tell(because event: String) {
        let said = lines.withLock { lines in
            defer { lines.removeAll() }
            return lines
        }
        guard !said.isEmpty else { return }
        MidgarLog.notice("The engine before \(event):\n\(said.joined(separator: "\n"))", category: .playback)
    }

    /// Keeps the keys in the address of a file out of everything the engine says.
    func hideKeys(of url: URL) {
        let keys = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        for item in keys where ["x-plex-token", "api_key", "apikey", "token"].contains(item.name.lowercased()) {
            item.value.map { _ = EngineLog.registerSecret($0) }
        }
    }
}
