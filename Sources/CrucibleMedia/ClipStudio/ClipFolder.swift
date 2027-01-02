import Foundation
import MidgarCore

/// Where a clip's pieces and the finished files stand while the editor is open: a temporary folder for each editor, emptied when it
/// closes, and every folder an editor left behind by ending with the app swept when the next one opens.
package final class ClipFolder: Sendable {
    private static let root = FileManager.default.temporaryDirectory.appendingPathComponent("ClipStudio", isDirectory: true)
    /// How old a folder nobody closed has to be before it goes; a younger one may belong to an editor in another window.
    private static let abandoned: TimeInterval = 60 * 60

    package let url: URL

    package init() throws {
        url = Self.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        Self.sweep()
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    deinit {
        let url = url
        DispatchQueue.global(qos: .utility).async { try? FileManager.default.removeItem(at: url) }
    }

    package func file(_ name: String) -> URL { url.appendingPathComponent(name) }

    /// A folder of its own for one stretch of the title.
    func scene() throws -> URL {
        let scene = url.appendingPathComponent("scene-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scene, withIntermediateDirectories: true)
        return scene
    }

    /// Lets go of every stretch but the one in `scene`, so moving along a title never keeps more than one of them.
    func keepOnly(_ scene: URL) {
        let others = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? []
        for other in others where other.lastPathComponent.hasPrefix("scene-") && other.lastPathComponent != scene.lastPathComponent {
            try? FileManager.default.removeItem(at: other)
        }
    }

    private static func sweep() {
        let folders = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for folder in folders {
            let touched = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if Date().timeIntervalSince(touched) > abandoned { try? FileManager.default.removeItem(at: folder) }
        }
    }
}
