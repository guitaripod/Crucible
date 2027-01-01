import Foundation

/// The stars a viewer gave titles on a server that keeps none, as Emby does not: they stay on this device, by server and account.
struct KeptStars: Sendable {
    private let key: String

    init(server: JellyfinServer) {
        key = "stars.\(server.kind.rawValue).\(server.userID)"
    }

    /// The stars given to `title`, in halves; nil or 0 for none.
    subscript(title: String) -> Int? {
        get { all[title] }
        nonmutating set {
            var all = all
            all[title] = newValue == 0 ? nil : newValue
            UserDefaults.standard.set(all, forKey: key)
        }
    }

    private var all: [String: Int] { UserDefaults.standard.dictionary(forKey: key) as? [String: Int] ?? [:] }
}
