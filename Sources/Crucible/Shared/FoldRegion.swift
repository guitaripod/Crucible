import UIKit

/// Where the device is folded across the screen. A laptop pose divides the screen with a crease running across it,
/// a book pose down the middle, and the crease is the one place content may not sit: it is a physical gap in the
/// display, not a margin.
@MainActor
enum FoldRegion {
    /// Where the crease crosses `view`, in its own coordinates, or nil when the view is not divided.
    static func division(in view: UIView) -> CGRect? {
        #if DEBUG
        if let forced = forcedDivision(in: view) { return forced }
        #endif
        #if canImport(UIKit, _version: 9127.0.85)
        guard #available(iOS 27.1, *) else { return nil }
        let regions = view.reservedRegions(kind: .division, options: .includeInactive).filter { $0.isActive }
        return regions.map(\.frame).max { $0.width * $0.height < $1.width * $1.height }
        #else
        return nil
        #endif
    }

    /// Whether a crease runs across the view, which is the laptop pose, rather than down it, which is the book pose.
    static func isHorizontal(_ crease: CGRect) -> Bool {
        crease.width >= crease.height
    }

    #if DEBUG
    /// The crease the app is told to believe in, for a pose no simulator reports: `CRUCIBLE_FOLD=laptop`, as an
    /// environment variable or as the launch argument `-CRUCIBLE_FOLD laptop`, puts a horizontal crease across the
    /// middle of the view.
    private static func forcedDivision(in view: UIView) -> CGRect? {
        let value = ProcessInfo.processInfo.environment["CRUCIBLE_FOLD"] ?? UserDefaults.standard.string(forKey: "CRUCIBLE_FOLD")
        guard value?.lowercased().hasPrefix("laptop") == true else { return nil }
        let band: CGFloat = 20
        return CGRect(x: 0, y: view.bounds.midY - band / 2, width: view.bounds.width, height: band)
    }
    #endif
}
