import CKilnGPU
import Foundation

/// One window's FP16 scRGB swapchain on a shared `GPU`, with its own output light, HDR hint and frame timing.
@MainActor
public final class Swapchain {
    let handle: OpaquePointer
    public let gpu: GPU

    init(handle: OpaquePointer, gpu: GPU) {
        self.handle = handle
        self.gpu = gpu
    }

    /// A swapchain on a Wayland surface over `gpu`; nil when the device was made for X11 or cannot present there.
    public static func make(on gpu: GPU, display: OpaquePointer?, surface: OpaquePointer?) -> Swapchain? {
        var error = [CChar](repeating: 0, count: 256)
        return kiln_surface_create(gpu.handle, display, surface, &error, error.count).map { Swapchain(handle: $0, gpu: gpu) }
    }

    /// A swapchain on an X11 window over `gpu`; nil when the device was made for Wayland or cannot present there.
    public static func make(on gpu: GPU, xcbConnection: UnsafeMutableRawPointer?, window: UInt32) -> Swapchain? {
        var error = [CChar](repeating: 0, count: 256)
        return kiln_surface_create_xcb(gpu.handle, xcbConnection, window, &error, error.count).map { Swapchain(handle: $0, gpu: gpu) }
    }

    /// Multiplies the light the swapchain shows by `gain`, and presents SDR instead of scRGB when `sdr` (the compositor's
    /// output is SDR and it wants SDR buffers).
    public func setOutput(gain: Float, sdr: Bool) {
        kiln_surface_set_output(handle, gain, sdr)
    }

    /// Shines `shine` on every picture presented from now on; nil puts the light out.
    func setLight(_ shine: ScreenLight.Shine?) {
        guard let shine else { return kiln_surface_set_light(handle, nil) }
        var light = kiln_light(inner: (shine.inner.red, shine.inner.green, shine.inner.blue),
                               outer: (shine.outer.red, shine.outer.green, shine.outer.blue), x: shine.x, y: shine.y, reach: shine.reach,
                               front: shine.front, edge: shine.edge)
        kiln_surface_set_light(handle, &light)
    }

    public func resize(width: Int, height: Int) -> (width: Int, height: Int)? {
        var w = Int32(width)
        var h = Int32(height)
        guard kiln_surface_resize(handle, &w, &h) else { return nil }
        return (Int(w), Int(h))
    }

    /// Presents the top-left `width` by `height` pixels of `source`.
    @discardableResult
    public func present(_ source: Texture, width: Int, height: Int) -> Bool {
        kiln_surface_present(gpu.handle, handle, source.handle, Int32(width), Int32(height))
    }

    /// Tells the compositor the brightest the window's content gets, in cd/m² on the scRGB scale.
    public func setContentPeak(nits: Float) {
        kiln_surface_set_content_peak(handle, nits)
    }

    /// GPU time of the window's passes since the last call.
    public func takeGPUMilliseconds() -> Double {
        kiln_surface_take_gpu_ms(gpu.handle, handle)
    }

    /// Lets go of the window surface before its connection closes; the device stays for the other windows.
    public func release() {
        kiln_surface_release(gpu.handle, handle)
    }

    isolated deinit {
        kiln_surface_destroy(gpu.handle, handle)
    }
}
