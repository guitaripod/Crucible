import XCTest

/// A title's scenes on its own card, against the built-in demo: held on iPhone, where they play in the lifted card over its menu,
/// and under the pointer on iPad, where the artwork comes back once the pointer leaves.
@MainActor
final class MontageTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    private var onPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }

    func testAHomeCardPlaysScenesFromItsTitle() {
        let app = IPadDemo.enter()
        let card = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH 'home.card.continueWatching.'"))
            .firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 60), "Home shows no Continue Watching card")
        IOSTest.settle(2)
        let artwork = MontageLook(onPad ? card.screenshot() : XCUIScreen.main.screenshot())
        IOSTest.capture("00-rest", in: self)
        if onPad {
            card.hover()
        } else {
            card.press(forDuration: 1.2)
            XCTAssertTrue(app.buttons["View Details"].waitForExistence(timeout: 20), "the card's menu never opened")
        }
        var looks: [MontageLook] = []
        for index in 1...6 {
            IOSTest.settle(1.1)
            looks.append(onPad ? MontageLook(card.screenshot()) : MontageLook(XCUIScreen.main.screenshot()))
            IOSTest.capture("0\(index)-scenes", in: self)
        }
        XCTAssertGreaterThan(artwork.distance(to: looks[0]), 0.02, "the artwork never gave way")
        let changes = zip(looks, looks.dropFirst()).filter { $0.distance(to: $1) > 0.00002 }.count
        XCTAssertGreaterThanOrEqual(changes, 2, "the scenes stand still")
        guard onPad else { return }
        app.navigationBars.firstMatch.hover()
        IOSTest.settle(2)
        IOSTest.capture("07-left", in: self)
        XCTAssertLessThan(artwork.distance(to: MontageLook(card.screenshot())), 0.02, "the artwork never came back")
    }
}

/// A screenshot reduced to a small grid of colours, so two of them compare by how much of the picture changed. The demo's clip
/// is one long shot, so its scenes differ by their drift alone.
private struct MontageLook {
    private static let side = 240
    private let samples: [UInt8]

    init(_ screenshot: XCUIScreenshot) {
        var bytes = [UInt8](repeating: 0, count: Self.side * Self.side * 4)
        if let image = screenshot.image.cgImage {
            CGContext(
                data: &bytes, width: Self.side, height: Self.side, bitsPerComponent: 8, bytesPerRow: Self.side * 4,
                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            )?.draw(image, in: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        }
        samples = bytes
    }

    /// The mean difference per channel, 0 for the same picture and 1 for black against white.
    func distance(to other: MontageLook) -> Double {
        let total = zip(samples, other.samples).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return Double(total) / Double(samples.count * 255)
    }
}
