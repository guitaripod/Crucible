import Foundation

/// Which libraries count toward Home and Statistics. Plex's own "hide from Home" flag sets the
/// default for each library; an explicit choice overrides it either way. Reads are safe from any
/// thread so the statistics queries can consult the current choice; changes are made on the main
/// actor and announced to observers.
package enum LibraryVisibility {
    package struct Library: Codable, Hashable, Sendable {
        package let id: Int
        package let title: String
        package let type: String
        package let hiddenOnPlex: Bool

        package var symbol: String {
            switch type {
            case "movie": return "film"
            case "show": return "tv"
            case "artist": return "music.note"
            case "photo": return "photo"
            default: return "rectangle.stack"
            }
        }
    }

    private static let librariesKey = "knownLibraries"
    private static let overridesKey = "libraryOverrides"

    @MainActor private static var observers = [UUID: @MainActor () -> Void]()
    @MainActor private static var bridgesMarked = false

    package static var libraries: [Library] {
        guard let data = UserDefaults.standard.data(forKey: librariesKey) else { return [] }
        return (try? JSONDecoder().decode([Library].self, from: data)) ?? []
    }

    private static var overrides: [Int: Bool] {
        let stored = UserDefaults.standard.dictionary(forKey: overridesKey) as? [String: Bool] ?? [:]
        return Dictionary(uniqueKeysWithValues: stored.compactMap { key, value in Int(key).map { ($0, value) } })
    }

    package static var hasOverrides: Bool { !overrides.isEmpty }

    package static func isIncluded(_ id: Int) -> Bool {
        if let choice = overrides[id] { return choice }
        return !(libraries.first { $0.id == id }?.hiddenOnPlex ?? false)
    }

    /// Library ids whose titles Crucible never brings up on its own: Home, search, suggestions, rating reminders,
    /// notifications, Top Shelf and Statistics. The Library tab still lists every library.
    package static var excluded: Set<Int> {
        let choices = overrides
        var result = Set(choices.filter { !$0.value }.keys)
        for library in libraries where library.hiddenOnPlex && choices[library.id] == nil {
            result.insert(library.id)
        }
        return result
    }

    package static var isCustomized: Bool { !excluded.isEmpty }

    /// Whether a title from library `section` may be brought up; one whose library is unknown is.
    package static func shows(section: Int?, excluding excluded: Set<Int> = LibraryVisibility.excluded) -> Bool {
        section.map { !excluded.contains($0) } ?? true
    }

    /// `items` without the titles of the libraries left out, and without the titles the app marked as unable to play
    /// here (`IncompatibleTitles`), which every device agrees on.
    package static func shown(_ items: [PlexMetadata], excluding excluded: Set<Int> = LibraryVisibility.excluded) -> [PlexMetadata] {
        IncompatibleTitles.shown(excluded.isEmpty ? items : items.filter { shows(section: $0.librarySectionID, excluding: excluded) })
    }

    /// Remembers the server's library list and its hide-from-Home flags.
    @MainActor
    package static func record(directories: [PlexDirectory]) {
        let fresh = directories.compactMap { directory -> Library? in
            guard let key = directory.key, let id = Int(key), let title = directory.title else { return nil }
            return Library(id: id, title: title, type: directory.type ?? "", hiddenOnPlex: directory.isHiddenFromHome)
        }
        guard !fresh.isEmpty, fresh != libraries, let data = try? JSONEncoder().encode(fresh) else { return }
        UserDefaults.standard.set(data, forKey: librariesKey)
        notify()
    }

    /// Returns false, and changes nothing, when it would leave no library included.
    @MainActor
    @discardableResult
    package static func setIncluded(_ id: Int, _ included: Bool) -> Bool {
        if !included, isIncluded(id), libraries.filter({ isIncluded($0.id) }).count <= 1 { return false }
        var choices = overrides
        let plexDefault = !(libraries.first { $0.id == id }?.hiddenOnPlex ?? false)
        if included == plexDefault {
            choices[id] = nil
        } else {
            choices[id] = included
        }
        store(choices)
        notify()
        return true
    }

    /// Forgets the remembered library list and every choice: section ids belong to one server, so
    /// they mean nothing against another.
    @MainActor
    package static func forgetServerLibraries() {
        UserDefaults.standard.removeObject(forKey: librariesKey)
        UserDefaults.standard.removeObject(forKey: overridesKey)
        notify()
    }

    @MainActor
    package static func resetToPlexDefaults() {
        store([:])
        notify()
    }

    @MainActor
    package static func addObserver(_ handler: @escaping @MainActor () -> Void) -> UUID {
        installMarkBridge()
        let token = UUID()
        observers[token] = handler
        return token
    }

    /// A title marked as unable to play here changes what Home, search and the libraries may bring up as much as a
    /// library left out does, so every observer of the libraries hears about it too (`IncompatibleTitles`). Marks change on the main
    /// actor alone, so they are heard where they are made: on Linux a notification sent over to the main queue is waited for, which
    /// never ends when the sender is the main actor and not the main thread.
    @MainActor
    private static func installMarkBridge() {
        guard !bridgesMarked else { return }
        bridgesMarked = true
        _ = NotificationCenter.default.addObserver(forName: IncompatibleTitles.changed, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { notify() }
        }
    }

    @MainActor
    package static func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    private static func store(_ choices: [Int: Bool]) {
        let stored = Dictionary(uniqueKeysWithValues: choices.map { (String($0.key), $0.value) })
        UserDefaults.standard.set(stored, forKey: overridesKey)
    }

    @MainActor
    private static func notify() {
        observers.values.forEach { $0() }
    }
}
