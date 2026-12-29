import Testing
@testable import Kiln

struct ScreenLightTests {
    private let size = Size(width: 300, height: 400)
    private let evening = LightColor(red: 0.8, green: 0.6, blue: 0.4)
    private let bedtime = LightColor(red: 0.2, green: 0.05, blue: 0.01)
    private let sweep = Animation.timed(duration: 0.5, curve: .easeInOut)

    private func rest(_ light: inout ScreenLight) {
        for _ in 0..<60 { light.advance(1.0 / 60) }
    }

    private func shine(_ light: ScreenLight, scale: Float = 1) -> ScreenLight.Shine? {
        light.shine(size: size, scale: scale, edge: 0.35)
    }

    @Test func aPlainWhiteLightIsNotMultiplied() {
        var light = ScreenLight()
        #expect(shine(light) == nil)
        let changed = light.set(.white, from: Point(x: 0, y: 0), spreads: true, animation: sweep)
        #expect(!changed)
    }

    @Test func aHeavierLightSpreadsOverTheOneBeforeItToTheFarthestCorner() throws {
        var light = ScreenLight()
        _ = light.set(evening, from: Point(x: 0, y: 0), spreads: true, animation: nil)
        #expect(try #require(shine(light)).outer == evening)
        #expect(!light.isAnimating)
        _ = light.set(bedtime, from: Point(x: 0, y: 0), spreads: true, animation: sweep)
        let start = try #require(shine(light, scale: 2))
        #expect(start.outer == evening && start.inner == bedtime && start.front == 0 && start.reach == 1000)
        rest(&light)
        let end = try #require(shine(light))
        #expect(end.inner == bedtime && end.front - end.edge >= 0.999)
        #expect(!light.isAnimating)
    }

    @Test func aLighterOneLetsItDrawBackAndOffLeavesNothing() throws {
        var light = ScreenLight()
        _ = light.set(bedtime, from: Point(x: 0, y: 0), spreads: true, animation: nil)
        _ = light.set(.white, from: Point(x: 10, y: 20), spreads: true, animation: sweep)
        let start = try #require(shine(light))
        #expect(start.inner == bedtime && start.outer == .white && start.front > 1.3)
        rest(&light)
        #expect(shine(light) == nil)
    }

    @Test func aSecondPressTurnsItAroundWhereItIs() throws {
        var light = ScreenLight()
        _ = light.set(evening, from: Point(x: 10, y: 20), spreads: true, animation: sweep)
        light.advance(0.25)
        let out = try #require(shine(light))
        _ = light.set(.white, from: Point(x: 290, y: 390), spreads: true, animation: sweep)
        let turned = try #require(shine(light))
        #expect(abs(turned.front - out.front) < 0.001)
        #expect(turned.x == 10 && turned.y == 20)
        rest(&light)
        #expect(shine(light) == nil)
    }

    @Test func aSliderTurnsTheLightIntoItsNewColourWithoutSpreading() throws {
        var light = ScreenLight()
        _ = light.set(evening, from: Point(x: 0, y: 0), spreads: true, animation: nil)
        _ = light.set(bedtime, from: Point(x: 0, y: 0), spreads: false, animation: sweep)
        let start = try #require(shine(light))
        #expect(start.outer == evening && start.front == 0)
        rest(&light)
        #expect(try #require(shine(light)).outer == bedtime)
    }
}
