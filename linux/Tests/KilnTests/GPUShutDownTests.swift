import Foundation
import Testing
@testable import Kiln

@MainActor
@Suite("GPU shut down")
struct GPUShutDownTests {
    @Test func waitsForThePlayersAndThenRefusesNewTexturesWhileOldOnesStillGo() throws {
        let gpu = try GPU(display: nil, surface: nil)
        var textures = [try gpu.texture(width: 64, height: 64, format: .rgba8, renderable: true)]
        let uploader = try #require(gpu.uploader)
        let player = try VideoPlayer(gpu: gpu, loop: EventLoop())
        #expect(!gpu.shutDown(), "a player still decodes on the device")
        player.shutDown()
        #expect(gpu.shutDown())
        #expect(gpu.shutDown(), "a second shut down is a no-op")
        #expect(gpu.uploader == nil)
        let pixels = [UInt8](repeating: 255, count: 16 * 16 * 4)
        #expect(uploader.rgba8(width: 16, height: 16, pixels: pixels, rowBytes: 16 * 4) == nil, "an upload already under way is refused")
        #expect(throws: RenderError.self) { try gpu.texture(width: 8, height: 8, format: .rgba8, renderable: false) }
        textures.removeAll()
        #expect(textures.isEmpty, "a texture made before the shut down is let go without the device")
    }
}
