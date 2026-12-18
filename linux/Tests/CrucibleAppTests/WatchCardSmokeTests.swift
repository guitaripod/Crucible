import CrucibleCore
import Foundation
import Kiln
import XCTest

@testable import CrucibleApp

/// The watch card drawn offscreen in every format and look, and the composer screen laid out: a card that draws blank,
/// a control that never gets a frame, or a capture of the wrong size fails here.
@MainActor
final class WatchCardSmokeTests: XCTestCase {
    /// The three format chips, the look chips, the four option chips, rate, words, the two exports
    /// and the card.
    private static let leastControls = 12

    private static let movieJSON = """
    {"title": "Blade Runner 2049", "type": "movie", "ratingKey": "12", "year": 2017, "userRating": 9.0,
     "contentRating": "R", "duration": 9900000, "lastViewedAt": 1765000000, "viewCount": 2,
     "Genre": [{"tag": "Sci-Fi"}, {"tag": "Thriller"}, {"tag": "Drama"}],
     "Director": [{"tag": "Denis Villeneuve"}],
     "originalTitle": "Blade Runner 2049"}
    """

    func testRenderAllFormats() throws {
        let item = try JSONDecoder().decode(PlexMetadata.self, from: Data(Self.movieJSON.utf8))
        let facts = WatchCardFacts(subject: WatchCardSubject(scope: .movie, item: item))
        let content = WatchCardContent(facts: facts, poster: nil, wash: nil, tone: nil,
                                       qr: WatchCardQR.modules(for: WatchCardQR.url(subject: WatchCardSubject(scope: .movie, item: item))))
        let gpu = try GPU()
        let variants: [(name: String, draft: WatchCardDraft)] = [
            ("card", WatchCardDraft(facts: facts, rating: UserRating(halfStars: 9), take: "A masterpiece of a sequel.", options: WatchCardOptions(), content: content)),
            ("story", WatchCardDraft(facts: facts, rating: UserRating(halfStars: 9), take: nil, options: WatchCardOptions(format: .story), content: content)),
            ("square", WatchCardDraft(facts: facts, rating: nil, take: nil, options: WatchCardOptions(format: .square), content: content)),
            ("paper", WatchCardDraft(facts: facts, rating: UserRating(halfStars: 8), take: nil, options: WatchCardOptions(style: .paper), content: content)),
            ("noir", WatchCardDraft(facts: facts, rating: nil, take: nil, options: WatchCardOptions(style: .noir, showsDetails: false), content: content)),
            ("ember", WatchCardDraft(facts: facts, rating: UserRating(halfStars: 7), take: nil, options: WatchCardOptions(style: .ember), content: content)),
        ]
        for (name, draft) in variants {
            let pixels = draft.options.format.pixelSize
            guard let capture = WatchCardScreen.render(draft: draft, format: draft.options.format, gpu: gpu) else {
                XCTFail("\(name): no capture")
                continue
            }
            XCTAssertEqual(capture.width, pixels.width, "\(name): width")
            XCTAssertEqual(capture.height, pixels.height, "\(name): height")
            XCTAssertNotNil(PNGWriter.encode(linear: capture.pixels, width: capture.width, height: capture.height), "\(name): PNG")
            let ground = (capture.pixels[0], capture.pixels[1], capture.pixels[2])
            let ink = stride(from: 0, to: capture.pixels.count, by: 4).count { index in
                abs(capture.pixels[index] - ground.0) + abs(capture.pixels[index + 1] - ground.1) + abs(capture.pixels[index + 2] - ground.2) > 0.2
            }
            XCTAssertGreaterThan(ink, capture.pixels.count / 4 / 200, "\(name): drew almost nothing")
        }
    }

    func testScreenLaysOut() throws {
        let item = try JSONDecoder().decode(PlexMetadata.self, from: Data(#"{"title": "Severance", "type": "show", "ratingKey": "40", "year": 2022}"#.utf8))
        guard let origin = WatchCardOrigin(item: item) else { return XCTFail("no origin for a show") }
        let screen = WatchCardScreen(api: APIClient(baseURL: URL(string: "http://127.0.0.1:1")!, token: "t"), origin: origin)
        let gpu = try GPU()
        let window = try Window(offscreen: Size(width: 1280, height: 800), scale: 1, gpu: gpu, contentView: screen)
        window.render()
        XCTAssertGreaterThanOrEqual(screen.subviews.count, Self.leastControls, "controls missing from the screen")
        XCTAssertTrue(screen.subviews.contains { $0 is WatchCardView && $0.isHidden }, "the card must stay hidden until it loads")
        for sub in screen.subviews where sub !== window.contentView {
            XCTAssertGreaterThanOrEqual(sub.frame.width, 0)
            XCTAssertLessThanOrEqual(sub.frame.maxY, 800, "\(type(of: sub)) laid out past the window")
        }
        XCTAssertNotNil(PNGWriter.encode(linear: window.capture().pixels, width: 1280, height: 800))
    }
}