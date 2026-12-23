import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// Everything one card draws from (WatchCardArtwork on Apple), prepared once per scope: the title's facts, the poster,
/// the poster blurred for the wash behind everything, the tone the Artwork look takes from the poster, and the code
/// that points at the title's page on Crucible's site.
@MainActor
struct WatchCardContent {
    let facts: WatchCardFacts
    let poster: Texture?
    let wash: Texture?
    let tone: WatchCardTone?
    let qr: WatchCardQR?

    static func load(scope: WatchCardScope, origin: WatchCardOrigin, api: APIClient, window: Window) async -> WatchCardContent? {
        guard let subject = try? await WatchCardLoader.load(scope, origin: origin, api: api) else { return nil }
        let facts = WatchCardFacts(subject: subject)
        var poster: Texture?
        if let path = facts.posterPath, let url = Artwork.pipeline?.url(path: path, kind: .poster, pixelWidth: 720), let images = window.images {
            poster = await images.load(ImageRequest(url: url, pixelWidth: 720, pixelHeight: 1080))
        }
        let wash = poster.flatMap { window.gpu.blurred($0) }
        async let address = WatchCardQR.url(subject: subject, api: api)
        let tone = await Self.tone(path: facts.posterPath ?? facts.backdropPath, api: api)
        return await WatchCardContent(facts: facts, poster: poster, wash: wash, tone: tone, qr: WatchCardQR.modules(for: address))
    }

    /// The tone of a small fetch of the artwork: the poster decoded small enough that the hue histogram costs nothing.
    private static func tone(path: String?, api: APIClient) async -> WatchCardTone? {
        guard let path, let url = Artwork.pipeline?.url(path: path, kind: .poster, pixelWidth: 64) else { return nil }
        guard let data = try? await PlexArtworkPipeline.fetcher(token: api.token)(url) else { return nil }
        guard let decoded = try? ImageDecoder.decode(data, minimumWidth: 48, minimumHeight: 72) else { return nil }
        return WatchCardTone(pixels: decoded.pixels)
    }
}