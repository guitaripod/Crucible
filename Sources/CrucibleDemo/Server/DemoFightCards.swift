import Foundation

/// The fight cards the demo's stand-in Crucible Server keeps, answered where and how the real server answers them, with the
/// fighters' pictures beside them. The catalogue's exporter writes them (`marketing/mock/export_demo.py`).
struct DemoFightCards: Sendable {
    /// The first path part of everything the stand-in Crucible Server answers.
    static let prefix = "crucible"
    /// What a card's picture addresses carry where the address this server answers at goes.
    private static let basePlaceholder = "{base}"

    /// Every card as the JSON it is answered with, by the rating key of its video.
    private let cards: [String: String]
    private let assets: DemoAssets

    init(assets: DemoAssets) {
        self.assets = assets
        let root = (try? Data(contentsOf: assets.cards)).flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
        cards = root.compactMapValues { card in
            (try? JSONSerialization.data(withJSONObject: card, options: [.withoutEscapingSlashes])).flatMap { String(data: $0, encoding: .utf8) }
        }
    }

    /// The rating keys of the videos that have a card, in order.
    var ratingKeys: [String] { cards.keys.sorted() }

    /// `GET crucible/v1/sports/items/{key}/card` and `GET crucible/fighters/{name}.webp`; anything else the real server
    /// answers is not there.
    func respond(_ parts: [String], _ request: DemoRequest) -> DemoResponse {
        guard request.method == "GET" else { return .notFound() }
        if parts.count == 6, parts[1] == "v1", parts[2] == "sports", parts[3] == "items", parts[5] == "card", let card = cards[parts[4]] {
            let base = "http://\(request.headers["host"] ?? "127.0.0.1")"
            return .text(card.replacingOccurrences(of: Self.basePlaceholder, with: base), contentType: "application/json")
        }
        if parts.count == 3, parts[1] == "fighters", Self.isPictureName(parts[2]) {
            var response = DemoFiles.respond(assets.image("fighter_\(parts[2])"), contentType: DemoAssets.contentType(forFile: parts[2]), request: nil)
            response.headers["Cache-Control"] = "public, max-age=3600"
            return response
        }
        return .notFound()
    }

    /// Whether `name` is a picture's own name, such as `varga.webp`, and not a way out of the pictures' folder.
    private static func isPictureName(_ name: String) -> Bool {
        name.hasSuffix(".webp") && name.dropLast(5).allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") } && name.count > 5
    }
}
