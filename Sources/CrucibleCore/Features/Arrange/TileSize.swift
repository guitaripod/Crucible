import Foundation

/// How big the Apple TV draws its cards: how many posters and how many 16:9 stills stand side by side across the screen.
/// Every shelf and grid of the app takes its sizes from the choice, so a shelf always lines up with a grid under it.
package enum TileSize: String, CaseIterable, Sendable {
    case compact
    case small
    case standard
    case large

    package static let storageKey = "tileSize.v1"
    /// The width the cards have between the overscan margins of a 1920-point screen, and the space between two of them.
    package static let contentWidth = 1760.0
    package static let gutter = 40.0

    @MainActor private static var observers = [UUID: @MainActor () -> Void]()

    package var title: String {
        switch self {
        case .compact: return String(localized: "Compact", comment: "Tile size: the smallest cards, most titles on the screen")
        case .small: return String(localized: "Small")
        case .standard: return String(localized: "Standard")
        case .large: return String(localized: "Large")
        }
    }

    package var posterColumns: Int {
        switch self {
        case .compact: return 8
        case .small: return 7
        case .standard: return 6
        case .large: return 5
        }
    }

    package var stillColumns: Int {
        switch self {
        case .compact: return 6
        case .small: return 5
        case .standard: return 4
        case .large: return 3
        }
    }

    /// What the choice means in numbers: "8 posters across".
    package var detail: String {
        String(localized: "\(posterColumns) posters across", comment: "Under a tile size: how many posters stand side by side, e.g. 8 posters across")
    }

    /// The width of one of `columns` cards that fill the screen from margin to margin, in whole points.
    package static func width(columns: Int) -> Double {
        ((contentWidth - gutter * Double(columns - 1)) / Double(columns)).rounded(.down)
    }

    package var posterWidth: Double { Self.width(columns: posterColumns) }
    package var stillWidth: Double { Self.width(columns: stillColumns) }

    /// How much bigger or smaller than Standard the posters are, for the art and type that go with them.
    package var scale: Double { posterWidth / TileSize.standard.posterWidth }

    package static func saved(in defaults: UserDefaults = .standard) -> TileSize {
        defaults.string(forKey: storageKey).flatMap(TileSize.init) ?? .standard
    }

    @MainActor
    package static func select(_ size: TileSize, in defaults: UserDefaults = .standard) {
        guard size != saved(in: defaults) else { return }
        if size == .standard {
            defaults.removeObject(forKey: storageKey)
        } else {
            defaults.set(size.rawValue, forKey: storageKey)
        }
        observers.values.forEach { $0() }
    }

    @MainActor
    @discardableResult
    package static func addObserver(_ handler: @escaping @MainActor () -> Void) -> UUID {
        let token = UUID()
        observers[token] = handler
        return token
    }

    @MainActor
    package static func removeObserver(_ token: UUID) {
        observers[token] = nil
    }
}
