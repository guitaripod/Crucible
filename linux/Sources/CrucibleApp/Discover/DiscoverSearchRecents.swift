import Foundation

/// The searches kept on this computer for Discover search's idle state: newest first, at most eight, each term once however
/// it is capitalised. They live in the app's one place for what survives a relaunch, and clearing them forgets the key
/// rather than storing an empty list.
enum DiscoverSearchRecents {
    static let limit = 8

    private static let key = "discover.recentSearches"

    /// The kept terms, in the order they are offered, with empty and repeated terms dropped.
    static func load() -> [String] {
        let stored = UserDefaults.standard.stringArray(forKey: key) ?? []
        var seen = Set<String>()
        let unique = stored.filter { term in
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return false }
            return seen.insert(trimmed.lowercased()).inserted
        }
        return Array(unique.prefix(limit))
    }

    /// Puts `term` in front, taking out the same search however it was capitalised, and keeps the newest `limit`.
    static func remember(_ term: String) {
        let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        var list = load()
        list.removeAll { $0.caseInsensitiveCompare(trimmed) == .orderedSame }
        list.insert(trimmed, at: 0)
        UserDefaults.standard.set(Array(list.prefix(limit)), forKey: key)
    }

    /// Forgets every kept search.
    static func clear() {
        UserDefaults.standard.removeObject(forKey: key)
    }
}
