import CrucibleCore
@preconcurrency import UIKit

/// The real shapes of the artwork the app has loaded, height over width by image path, remembered on disk per server so a grid
/// lays out in the shape its artwork really has from the first frame of its next visit. `ImageLoader` records every image it
/// decodes; grids read the shapes through `ArtworkShapeTracker`, which re-lays them out when new ones arrive.
@MainActor
package final class ArtworkShapes {
    package static let shared = ArtworkShapes()

    /// Enough for every poster of a large server; past it the oldest half of what is remembered is dropped.
    private static let capacity = 20_000
    private static let notifyDelay = Duration.milliseconds(150)
    private static let saveDelay = Duration.seconds(2)

    private var shapes: [String: Double] = [:]
    private var order: [String] = []
    private var namespace: String?
    private let trackers = NSHashTable<ArtworkShapeTracker>.weakObjects()
    private var notifyTask: Task<Void, Never>?
    private var saveTask: Task<Void, Never>?

    private init() {}

    package func shape(of path: String) -> Double? {
        shapes[path]
    }

    /// Switches to the shapes remembered for the server `namespace` names, saving the previous server's first.
    package func use(namespace: String) {
        guard namespace != self.namespace else { return }
        if self.namespace != nil { saveNow() }
        self.namespace = namespace
        let loaded = Self.fileURL(namespace: namespace).flatMap { try? Data(contentsOf: $0) }
            .flatMap { try? JSONDecoder().decode([String: Double].self, from: $0) } ?? [:]
        shapes = loaded
        order = Array(loaded.keys)
        notifySoon()
    }

    /// Remembers `shape` for `path`; trackers hear about it once a burst of loads has settled.
    package func record(_ shape: Double, for path: String) {
        guard shape.isFinite, shape > 0, shapes[path] != shape else { return }
        if shapes[path] == nil { order.append(path) }
        shapes[path] = shape
        if order.count > Self.capacity { forgetOldestHalf() }
        notifySoon()
        saveSoon()
    }

    func register(_ tracker: ArtworkShapeTracker) {
        trackers.add(tracker)
    }

    private func forgetOldestHalf() {
        let dropped = order.prefix(order.count / 2)
        dropped.forEach { shapes[$0] = nil }
        order.removeFirst(dropped.count)
    }

    private func notifySoon() {
        guard notifyTask == nil else { return }
        notifyTask = Task { [weak self] in
            try? await Task.sleep(for: Self.notifyDelay)
            guard let self else { return }
            notifyTask = nil
            trackers.allObjects.forEach { $0.shapesDidChange() }
        }
    }

    private func saveSoon() {
        guard saveTask == nil else { return }
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: Self.saveDelay)
            self?.saveNow()
        }
    }

    private func saveNow() {
        saveTask?.cancel()
        saveTask = nil
        guard let namespace, let url = Self.fileURL(namespace: namespace), let data = try? JSONEncoder().encode(shapes) else { return }
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    private static func fileURL(namespace: String) -> URL? {
        let name = namespace.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(String.init).joined()
        guard !name.isEmpty else { return nil }
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("ArtworkShapes", isDirectory: true)
            .appendingPathComponent("\(name).json")
    }
}

/// Keeps one grid in the shape most of its artwork has: `samples` names the image of each of the grid's first cards, as many as
/// it is asked for, and the shape its kind of item has, `aspect` is the shape `ArtworkAspect` settles on with every measurement
/// known so far, and `onChange` runs when images that load later change it, so the grid can re-lay itself out. A new shape moves
/// every card, so it never comes while the viewer is down in the grid (`isScrolled`): they keep the shape they are browsing in.
@MainActor
package final class ArtworkShapeTracker {
    package private(set) var aspect = ArtworkAspect.poster
    private let samples: @MainActor (_ limit: Int) -> [ArtworkAspect.Sample]
    private let isScrolled: @MainActor () -> Bool
    private let onChange: @MainActor () -> Void
    private var hasShape = false

    package init(
        samples: @escaping @MainActor (_ limit: Int) -> [ArtworkAspect.Sample],
        isScrolled: @escaping @MainActor () -> Bool,
        onChange: @escaping @MainActor () -> Void
    ) {
        self.samples = samples
        self.isScrolled = isScrolled
        self.onChange = onChange
        ArtworkShapes.shared.register(self)
    }

    /// Recomputes the shape from the grid's first cards; true when it changed.
    @discardableResult
    package func update() -> Bool {
        if hasShape, isScrolled() { return false }
        let deciding = samples(ArtworkAspect.deciding)
        let next = ArtworkAspect.dominant(deciding, measured: ArtworkShapes.shared.shape(of:), keeping: hasShape ? aspect : nil)
        hasShape = !deciding.isEmpty
        guard next != aspect else { return false }
        aspect = next
        return true
    }

    func shapesDidChange() {
        if update() { onChange() }
    }
}

extension UIScrollView {
    /// Whether the viewer has moved down from the top of the list.
    package var isScrolledDown: Bool {
        contentOffset.y > -adjustedContentInset.top + 1
    }
}
