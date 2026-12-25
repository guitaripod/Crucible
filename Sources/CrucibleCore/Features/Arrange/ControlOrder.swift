import Foundation

/// The order the viewer gave a row of buttons, such as the filters, Collections and Sort above a library's posters. A row
/// names its buttons in their default order and draws them as `arranged(_:)` returns them; one order is kept per `scope`, so
/// every library shares its own, and a button the saved order has never seen joins behind its default neighbour.
@MainActor
package struct ControlOrder {
    package let scope: String
    private let defaults: UserDefaults

    private static var observers = [UUID: @MainActor (String) -> Void]()

    package init(scope: String, defaults: UserDefaults = .standard) {
        self.scope = scope
        self.defaults = defaults
    }

    /// The row above a library's posters, shared by every library on the device.
    package static var library: ControlOrder { ControlOrder(scope: "library") }

    package var storageKey: String { "controlOrder.\(scope).v1" }

    package var saved: [String] { defaults.stringArray(forKey: storageKey) ?? [] }

    package var isCustomized: Bool { !saved.isEmpty }

    /// `ids`, given in their default order, as the viewer arranged them.
    package func arranged(_ ids: [String]) -> [String] {
        Self.arranged(ids, by: saved)
    }

    /// Keeps `ids` as the order of the buttons on screen. A button that is not on screen now, as a filter the library has no
    /// values for, keeps the place it had among them; the default order is stored as no order at all.
    package func save(_ ids: [String], defaultOrder: [String]) {
        let next = Self.merged(ids, into: saved)
        let isDefault = Self.arranged(defaultOrder, by: next) == defaultOrder && Set(next).isSubset(of: defaultOrder)
        guard next != saved || (isDefault && isCustomized) else { return }
        if isDefault {
            defaults.removeObject(forKey: storageKey)
        } else {
            defaults.set(next, forKey: storageKey)
        }
        notify()
    }

    package func reset() {
        guard isCustomized else { return }
        defaults.removeObject(forKey: storageKey)
        notify()
    }

    /// Calls `handler` with the scope of every order that changes.
    @discardableResult
    package static func addObserver(_ handler: @escaping @MainActor (String) -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    package static func removeObserver(_ token: UUID) {
        observers[token] = nil
    }

    private func notify() {
        Self.observers.values.forEach { $0(scope) }
    }

    nonisolated static func arranged(_ ids: [String], by saved: [String]) -> [String] {
        let present = Set(ids)
        var seen = Set<String>()
        var result = saved.filter { present.contains($0) && seen.insert($0).inserted }
        for (index, id) in ids.enumerated() where !seen.contains(id) {
            let neighbour = ids[..<index].last.flatMap { result.firstIndex(of: $0) }
            result.insert(id, at: neighbour.map { $0 + 1 } ?? 0)
            seen.insert(id)
        }
        return result
    }

    nonisolated static func merged(_ ids: [String], into saved: [String]) -> [String] {
        let moved = Set(ids)
        var known = Set<String>()
        let base = saved.filter { known.insert($0).inserted }
        var next = ids[...]
        var result = base.map { moved.contains($0) ? next.removeFirst() : $0 }
        result.append(contentsOf: next)
        return result
    }
}
