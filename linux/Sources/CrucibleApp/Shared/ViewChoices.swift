import Foundation

/// What the viewer last picked in a screen's sort, filter or scope control, kept so the screen opens the same way next time.
enum ViewChoices {
    private static var defaults: UserDefaults { .standard }

    /// The saved value under `key`, or `fallback` when none was saved or this build no longer knows it.
    static func load<Value: RawRepresentable>(_ key: String, fallback: Value) -> Value {
        (defaults.object(forKey: namespaced(key)) as? Value.RawValue).flatMap(Value.init) ?? fallback
    }

    static func save<Value: RawRepresentable>(_ value: Value, key: String) {
        defaults.set(value.rawValue, forKey: namespaced(key))
    }

    static func loadJSON<Value: Decodable>(_ key: String, fallback: Value) -> Value {
        defaults.data(forKey: namespaced(key)).flatMap { try? JSONDecoder().decode(Value.self, from: $0) } ?? fallback
    }

    static func saveJSON<Value: Encodable>(_ value: Value, key: String) {
        defaults.set(try? JSONEncoder().encode(value), forKey: namespaced(key))
    }

    private static func namespaced(_ key: String) -> String { "view.\(key)" }
}
