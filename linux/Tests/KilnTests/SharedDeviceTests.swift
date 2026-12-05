import Foundation
import Testing
@testable import Kiln

@MainActor
@Suite("Windows on one device")
struct SharedDeviceTests {
    @Test func anOffscreenDeviceTakesNoSwapchain() throws {
        let gpu = try GPU()
        #expect(Swapchain.make(on: gpu, display: nil, surface: nil) == nil)
        #expect(Swapchain.make(on: gpu, xcbConnection: nil, window: 0) == nil)
    }

    @Test func windowsOnOneDeviceShareOneImageStoreAndAWindowOnAnotherKeepsItsOwn() throws {
        let gpu = TestGPU.shared
        let store = ImageStore(gpu: gpu, diskDirectory: nil) { _ in Data() }
        let first = try Window(offscreen: Size(width: 200, height: 100), gpu: gpu)
        let second = try Window(offscreen: Size(width: 200, height: 100), gpu: gpu)
        #expect(first.useImages(store))
        #expect(second.useImages(store))
        #expect(first.images === second.images)
        let elsewhere = try Window(offscreen: Size(width: 200, height: 100))
        #expect(!elsewhere.useImages(store), "textures on another device cannot be sampled there")
        #expect(elsewhere.images == nil)
    }

    @Test func aSecondWindowOnTheDeviceDrawsWithoutADeviceOfItsOwn() throws {
        let gpu = TestGPU.shared
        let first = try Window(offscreen: Size(width: 320, height: 180), gpu: gpu)
        first.background = Color(hex: 0xFF0000)
        first.render()
        let second = try Window(offscreen: Size(width: 320, height: 180), gpu: gpu)
        second.background = Color(hex: 0x0000FF)
        second.render()
        let red = first.capture().pixels
        let blue = second.capture().pixels
        #expect(red[0] > 0.9 && red[2] < 0.1)
        #expect(blue[2] > 0.9 && blue[0] < 0.1)
        #expect(first.gpu === second.gpu)
    }
}
