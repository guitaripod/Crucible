import CrucibleCore
import CrucibleUI
import Foundation
import Kiln

/// The logos Home draws instead of its titles' names, read ahead for the cards on the page so focus finds them there.
@MainActor
final class TitleLogos {
    private var ahead: Task<Void, Never>?

    isolated deinit { ahead?.cancel() }

    /// The logo at `path` if it is at hand.
    func ready(_ path: String, in window: Window) -> HeroLogo? {
        guard let request = Self.request(path, in: window), let texture = window.images?.cached(request) else { return nil }
        return Self.fitted(texture)
    }

    /// The logo at `path`, fetched if it has to be; nil where the server has none to give.
    func load(_ path: String, in window: Window) async -> HeroLogo? {
        guard let request = Self.request(path, in: window) else { return nil }
        return await window.images?.load(request).flatMap(Self.fitted)
    }

    /// Fetches `paths` one after the other, in the order given.
    func prepare(_ paths: [String], in window: Window) {
        ahead?.cancel()
        ahead = Task { [weak self, weak window] in
            for path in paths {
                guard !Task.isCancelled, let self, let window else { return }
                _ = await self.load(path, in: window)
            }
        }
    }

    private static var box: Size {
        let metrics = Theme.current.metrics
        return Size(width: metrics.tv(620), height: metrics.tv(170))
    }

    private static func request(_ path: String, in window: Window) -> ImageRequest? {
        let width = min(Int((box.width * window.scale * 1.25).rounded(.up)), TitleLogo.pixelWidth)
        return ArtworkSource.path(path, .logo).request(pixelWidth: width, pixelHeight: width / 2, treatment: StageTreatment.logo)
    }

    private static func fitted(_ texture: Texture) -> HeroLogo? {
        guard texture.height > 0 else { return nil }
        let size = TitleLogo.size(aspect: Double(texture.width) / Double(texture.height), boxWidth: Double(box.width), boxHeight: Double(box.height))
        return HeroLogo(texture: texture, size: Size(width: Float(size.width).rounded(), height: Float(size.height).rounded()))
    }
}
