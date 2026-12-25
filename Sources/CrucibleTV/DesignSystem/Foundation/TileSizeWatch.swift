import CrucibleCore
import Foundation

/// Runs its closure whenever the viewer picks another tile size, for as long as a screen keeps it.
@MainActor
final class TileSizeWatch {
    private let token: UUID

    init(_ changed: @escaping @MainActor () -> Void) {
        token = TileSize.addObserver(changed)
    }

    deinit {
        Task { @MainActor [token] in TileSize.removeObserver(token) }
    }
}
