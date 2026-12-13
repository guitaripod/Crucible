import CrucibleUI
import Foundation
import Kiln

extension PlayerToast {
    private static weak var current: PlayerToast?

    /// Shows `message` on the glass capsule near the top of `window` for a moment, over whatever screen is up, taking
    /// neither focus nor input; a newer message replaces the one showing.
    static func flash(_ message: String, symbol: Symbol?, in window: Window) {
        let toast = current ?? PlayerToast()
        current = toast
        if toast.superview == nil { window.contentView.addSubview(toast) }
        let bounds = window.contentView.bounds
        let height = toast.preferredSize(scale: window.scale).height
        toast.frame = Rect(x: 0, y: Theme.current.metrics.tv(48), width: bounds.width, height: height)
        toast.show(message, symbol: symbol)
        Task { [weak toast] in
            try? await Task.sleep(for: .milliseconds(2100))
            guard let toast, current === toast, !toast.isShowing else { return }
            toast.removeFromSuperview()
            current = nil
        }
    }
}
