import Foundation

/// The folder in the App Group container where the app leaves the widget's titles and their pictures. It holds one shelf and
/// the pictures that shelf names, never more: saving a shelf removes every other picture.
package struct WidgetShelfStore: Sendable {
    package static let appGroup = "group.com.guitaripod.crucible"
    private static let shelfName = "shelf.json"
    private static let maxShelfBytes = 64 * 1024

    private let directory: URL?

    package init(directory: URL?) {
        self.directory = directory
    }

    package static var shared: WidgetShelfStore {
        #if canImport(Darwin)
        WidgetShelfStore(directory: FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)?.appendingPathComponent("Widgets", isDirectory: true))
        #else
        WidgetShelfStore(directory: nil)
        #endif
    }

    /// Nil when there is none, or when another version of the app wrote it in a form this one does not know.
    package func load() -> WidgetShelf? {
        guard let url = directory?.appendingPathComponent(Self.shelfName),
              let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size <= Self.maxShelfBytes,
              let data = try? Data(contentsOf: url), let shelf = try? JSONDecoder().decode(WidgetShelf.self, from: data),
              shelf.schema == WidgetShelf.schemaVersion else { return nil }
        return shelf
    }

    /// Writes the shelf and removes the pictures it does not name. False when there is no shared container.
    @discardableResult
    package func save(_ shelf: WidgetShelf) -> Bool {
        guard let directory = prepared(), let data = try? JSONEncoder().encode(shelf),
              (try? data.write(to: directory.appendingPathComponent(Self.shelfName), options: .atomic)) != nil else { return false }
        removePictures(except: Set(shelf.titles.compactMap(\.picture)))
        return true
    }

    package func clear() {
        guard let directory else { return }
        try? FileManager.default.removeItem(at: directory)
    }

    /// Where the picture is, when the store has it.
    package func picture(named name: String) -> URL? {
        guard let url = address(ofPicture: name), FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    @discardableResult
    package func savePicture(_ data: Data, named name: String) -> Bool {
        guard prepared() != nil, let url = address(ofPicture: name) else { return false }
        return (try? data.write(to: url, options: .atomic)) != nil
    }

    private func address(ofPicture name: String) -> URL? {
        guard !name.isEmpty, name != Self.shelfName, !name.contains("/") else { return nil }
        return directory?.appendingPathComponent(name)
    }

    private func removePictures(except kept: Set<String>) {
        guard let directory, let names = try? FileManager.default.contentsOfDirectory(atPath: directory.path) else { return }
        for name in names where name != Self.shelfName && !kept.contains(name) {
            try? FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private func prepared() -> URL? {
        guard let directory, (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil else { return nil }
        return directory
    }
}
