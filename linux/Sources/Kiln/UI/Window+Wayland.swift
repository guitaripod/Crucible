import Foundation

extension Window {
    /// Receives the toplevel's events on the main actor.
    @MainActor
    final class SurfaceListener: PlatformWindowDelegate {
        weak var window: Window?

        func windowConfigured(_ surface: PlatformWindow, width: Int, height: Int, fullscreen: Bool) {
            guard let window else { return }
            window.isFullscreen = fullscreen
            if !fullscreen { window.isLeavingFullscreen = false }
            window.resize(width: width, height: height, scale: Float(surface.scale))
            window.applyLaunchSize()
        }

        func windowClosed(_ surface: PlatformWindow) {
            guard let window else { return }
            window.delegate?.windowShouldClose(window)
        }

        func windowScaleChanged(_ surface: PlatformWindow, scale: Double) {
            guard let window else { return }
            window.resize(width: Int(window.surfaceSize.width), height: Int(window.surfaceSize.height), scale: Float(scale))
            window.applyLaunchSize()
        }

        func windowPresented(_ surface: PlatformWindow, nanoseconds: UInt64, refreshNanoseconds: UInt32, sequence: UInt64) {
            guard let window else { return }
            if nanoseconds > 0 { window.trace.presented(at: Double(nanoseconds) / 1e9) }
            guard refreshNanoseconds > 1_000_000 else { return }
            window.refreshInterval = Double(refreshNanoseconds) / 1e9
        }

        func windowFrameDone(_ surface: PlatformWindow) {
            guard let window else { return }
            window.waitingForFrame = false
            window.trace.frameCallbackArrived()
        }

        func windowPointerMoved(_ surface: PlatformWindow, x: Double, y: Double) {
            guard let window else { return }
            window.handlePointerMoved(to: Point(x: Float(x) / window.canvasZoom, y: Float(y) / window.canvasZoom))
        }

        func windowPointerLeft(_ surface: PlatformWindow) {
            window?.handlePointerLeft()
        }

        func windowPointerButton(_ surface: PlatformWindow, button: UInt32, pressed: Bool) {
            window?.handlePointerButton(MouseButton(code: button), pressed: pressed)
        }

        func windowScrolled(_ surface: PlatformWindow, event: ScrollEvent) {
            window?.handleScroll(event)
        }

        func windowKey(_ surface: PlatformWindow, event: KeyEvent, pressed: Bool, repeats: Bool) {
            window?.keyFromSurface(event, pressed: pressed, repeats: repeats)
        }

        func windowModifiersChanged(_ surface: PlatformWindow, modifiers: Modifiers) {
            window?.modifiers = modifiers
        }

        func windowRepeatInfo(_ surface: PlatformWindow, rate: Int32, delay: Int32) {
            window?.repeatRate = rate
            window?.repeatDelay = delay
        }

        func windowTextInput(_ surface: PlatformWindow, event: TextInputEvent) {
            window?.textInputClient?.applyTextInput(event)
        }

        func windowKeyboardFocusChanged(_ surface: PlatformWindow, focused: Bool) {
            guard let window else { return }
            let changed = window.hasKeyboardFocus != focused
            window.hasKeyboardFocus = focused
            window.accessibility?.windowFocusChanged(focused)
            if changed {
                window.delegate?.window(window, keyboardFocusChanged: focused)
                if focused && window.isAnimating { window.setNeedsDisplay() }
            }
            if !focused {
                window.repeatTask?.cancel()
                window.repeatTask = nil
            }
        }
    }
}
