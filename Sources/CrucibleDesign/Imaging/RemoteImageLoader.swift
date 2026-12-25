import CrucibleCore
import UIKit

/// Artwork from a full URL that is not on the Plex server, such as the posters a viewer's own Seerr hands out, kept in memory
/// while the app runs.
package actor RemoteImageLoader {
    package static let shared = RemoteImageLoader()

    private nonisolated(unsafe) let cache = NSCache<NSURL, UIImage>()
    private var inFlight: [URL: Task<UIImage?, Never>] = [:]

    init() {
        cache.countLimit = 200
        cache.totalCostLimit = 64 * 1024 * 1024
    }

    /// The picture `image(at:)` would answer with, when it is already in memory: a card shows it in the same frame it comes on
    /// screen, with no placeholder and no fade.
    package nonisolated func cachedImage(at url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    package func image(at url: URL) async -> UIImage? {
        if let cached = cache.object(forKey: url as NSURL) { return cached }
        if let running = inFlight[url] { return await running.value }
        let task = Task<UIImage?, Never> {
            var request = URLRequest(url: url, cachePolicy: .returnCacheDataElseLoad, timeoutInterval: 30)
            request.setValue(TraktConfig.userAgent, forHTTPHeaderField: "User-Agent")
            request.setValue("image/*", forHTTPHeaderField: "Accept")
            guard let (data, response) = try? await URLSession.shared.data(for: request),
                  (response as? HTTPURLResponse)?.statusCode == 200,
                  let image = UIImage(data: data) else { return nil }
            return await image.byPreparingForDisplay() ?? image
        }
        inFlight[url] = task
        let image = await task.value
        inFlight[url] = nil
        if let image { cache.setObject(image, forKey: url as NSURL, cost: Self.cost(of: image)) }
        return image
    }

    private static func cost(of image: UIImage) -> Int {
        let scale = image.scale
        return max(1, Int(image.size.width * scale) * Int(image.size.height * scale) * 4)
    }
}
