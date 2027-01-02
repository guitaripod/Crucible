import UIKit

extension UISearchController {
    /// Keeps the page's bar while someone searches on an iPad, and with it the tabs and the way back. UIKit otherwise puts the
    /// field in their place and, on an iPad, draws no Cancel beside it, so with the sidebar closed nothing leads out of the search.
    func keepBarsOnPad() {
        guard UIDevice.current.userInterfaceIdiom == .pad else { return }
        hidesNavigationBarDuringPresentation = false
    }
}
