import CrucibleCore
import Foundation

/// The one scene the demo finds, an episode of its own library, in the shape the hosted model answers in.
enum DemoScene {
    static let show = "The Salt Road"
    static let episode = "Low Tide"

    static var named: String? {
        json(["guesses": [["title": show, "kind": "show", "episode": episode, "sure": "yes", "reason": SearchCopy.demoSceneReason]], "words": []])
    }

    /// The pick among the numbered episodes of `input`, whose lines read "12. The Salt Road 2x4 Low Tide: what happens".
    static func picked(among input: String) -> String? {
        let line = input.components(separatedBy: "\n").first { $0.contains(" \(episode)") && $0.contains(show) }
        guard let number = line?.prefix(while: \.isNumber), let number = Int(number) else { return nil }
        return json(["matches": [["number": number, "sure": "yes", "reason": SearchCopy.demoSceneReason]]])
    }

    private static func json(_ object: [String: Any]) -> String? {
        (try? JSONSerialization.data(withJSONObject: object)).flatMap { String(data: $0, encoding: .utf8) }
    }
}
