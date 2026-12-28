import CrucibleCore
import os
@preconcurrency import UIKit

package actor ImageLoader {
    package static let shared = ImageLoader()

    private struct Config: Sendable {
        let baseURL: URL
        let token: String
        let machineIdentifier: String
    }

    private let config = OSAllocatedUnfairLock<Config?>(initialState: nil)
    private let logger = Logger(subsystem: "com.guitaripod.crucible", category: "image")

    /// `NSCache` locks itself, so a card asks it from the main thread without waiting for the actor.
    private nonisolated(unsafe) let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.totalCostLimit = memoryBudget
        return c
    }()
    private nonisolated(unsafe) let logos: NSCache<NSString, TitleLogoImage> = {
        let logos = NSCache<NSString, TitleLogoImage>()
        logos.totalCostLimit = 24 * 1024 * 1024
        return logos
    }()
    private let inFlight = InFlightCoalescer<String, UIImage>()
    private var disk: DiskImageCache?
    private var diskNamespace: String?

    /// What the decoded pictures may take: a share of the device's memory, enough for the last screens of a grid scrolled back
    /// through. The system empties the cache when memory runs short.
    private static let memoryBudget = min(max(Int(ProcessInfo.processInfo.physicalMemory / 24), 100 * 1024 * 1024), 320 * 1024 * 1024)

    package nonisolated func configure(baseURL: URL, token: String, machineIdentifier: String) {
        config.withLock { $0 = Config(baseURL: baseURL, token: token, machineIdentifier: machineIdentifier) }
        Task { await self.cancelInFlight() }
        Task { @MainActor in ArtworkShapes.shared.use(namespace: machineIdentifier) }
    }

    private func cancelInFlight() async {
        await inFlight.cancelAll()
    }

    /// Returns the disk tier for the active server, rebuilding it when the server changes.
    private func diskCache(namespace: String) -> DiskImageCache {
        if diskNamespace != namespace || disk == nil {
            disk = DiskImageCache(namespace: namespace)
            diskNamespace = namespace
        }
        return disk!
    }

    package func purgeMemoryCache() {
        cache.removeAllObjects()
        logos.removeAllObjects()
    }

    package func clearCache() {
        cache.removeAllObjects()
        logos.removeAllObjects()
        disk?.clear()
    }

    package func loadImage(path: String, width: Int) async -> UIImage? {
        await load(path: path, width: width, height: Int(Double(width) * 1.5), prefix: "p")
    }

    /// The picture `loadImage` would answer with, when it is already decoded in memory: a card shows it in the same frame it
    /// comes on screen, with no placeholder and no fade.
    package nonisolated func cachedImage(path: String, width: Int) -> UIImage? {
        cached(path: path, width: width, prefix: "p")
    }

    /// As `cachedImage`, for `loadBackdrop`.
    package nonisolated func cachedBackdrop(path: String, width: Int) -> UIImage? {
        cached(path: path, width: width, prefix: "b")
    }

    /// The server the pictures come from, which tells one server's paths from another's in a cache kept elsewhere.
    package nonisolated var server: String { config.withLock { $0?.machineIdentifier } ?? "" }

    private nonisolated func cached(path: String, width: Int, prefix: String) -> UIImage? {
        guard let config = config.withLock({ $0 }) else { return nil }
        return cache.object(forKey: "\(config.machineIdentifier)/\(prefix)\(width)/\(path)" as NSString)
    }

    package func loadBackdrop(path: String, width: Int) async -> UIImage? {
        await load(path: path, width: width, height: Int(Double(width) * 0.56), prefix: "b")
    }

    /// A square mark, as a sidebar draws a library's own picture where it draws a row's symbol.
    package func loadIcon(path: String, width: Int) async -> UIImage? {
        await load(path: path, width: width, height: width, prefix: "i")
    }

    /// A title's logo, cut to its ink. The server keeps a picture's clear ground only in a PNG.
    package func loadLogo(path: String) async -> TitleLogoImage? {
        guard let config = config.withLock({ $0 }) else { return nil }
        let diskKey = "logo/\(path)"
        let cacheKey = "\(config.machineIdentifier)/\(diskKey)" as NSString
        if let known = logos.object(forKey: cacheKey) { return known }
        let disk = diskCache(namespace: config.machineIdentifier)
        if let data = await disk.read(key: diskKey), let logo = UIImage(data: data).flatMap(TitleLogoImage.init) {
            logos.setObject(logo, forKey: cacheKey, cost: logo.cost)
            return logo
        }
        guard let request = imageRequest(config: config, path: path, width: TitleLogo.pixelWidth, height: TitleLogo.pixelHeight, keepsClear: true),
              let (data, response) = try? await URLSession.shared.data(for: request), (response as? HTTPURLResponse)?.statusCode == 200,
              let logo = UIImage(data: data).flatMap(TitleLogoImage.init) else {
            logger.error("Logo request \(path, privacy: .public) returned nothing to draw")
            return nil
        }
        disk.write(data, key: diskKey)
        logos.setObject(logo, forKey: cacheKey, cost: logo.cost)
        return logo
    }

    /// The logo `loadLogo` would answer with, when it is in memory.
    package nonisolated func cachedLogo(path: String) -> TitleLogoImage? {
        guard let config = config.withLock({ $0 }) else { return nil }
        return logos.object(forKey: "\(config.machineIdentifier)/logo/\(path)" as NSString)
    }

    /// The picture at `path`, out of focus when the path is marked as one the viewer has covered (`CoveredPicture`).
    private func load(path: String, width: Int, height: Int, prefix: String) async -> UIImage? {
        guard let config = config.withLock({ $0 }) else { return nil }
        let diskKey = "\(prefix)\(width)/\(path)"
        let cacheKey = "\(config.machineIdentifier)/\(diskKey)"

        if let cached = cache.object(forKey: cacheKey as NSString) {
            return cached
        }

        let picture = CoveredPicture.resolve(path)
        if picture.isCovered {
            guard let clear = await load(path: picture.path, width: width, height: height, prefix: prefix) else { return nil }
            let blurred = SoftFocus.outOfFocus(clear)
            cache.setObject(blurred, forKey: cacheKey as NSString, cost: Self.cost(of: blurred))
            return blurred
        }

        return await inFlight.value(for: cacheKey) { [self] in
            await fetch(config: config, path: path, width: width, height: height, diskKey: diskKey, cacheKey: cacheKey)
        }
    }

    /// Reads the disk tier, then the server, and stores the result in both caches. Runs once per key
    /// while requests overlap; it is cancelled when the last caller waiting for it is cancelled.
    private func fetch(config: Config, path: String, width: Int, height: Int, diskKey: String, cacheKey: String) async -> UIImage? {
        let disk = diskCache(namespace: config.machineIdentifier)
        let nsKey = cacheKey as NSString

        if let cached = await disk.read(key: diskKey), let image = await Self.prepare(cached) {
            cache.setObject(image, forKey: nsKey, cost: Self.cost(of: image))
            remember(image, for: path)
            return image
        }

        guard let request = imageRequest(config: config, path: path, width: width, height: height) else {
            return nil
        }
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse else { return nil }
            guard http.statusCode == 200 else {
                logger.error("Image request \(path, privacy: .public) returned HTTP \(http.statusCode)")
                return nil
            }
            guard let image = await Self.prepare(data) else {
                logger.error("Image request \(path, privacy: .public) returned undecodable data")
                return nil
            }
            disk.write(data, key: diskKey)
            cache.setObject(image, forKey: nsKey, cost: Self.cost(of: image))
            remember(image, for: path)
            return image
        } catch {
            logger.debug("Image request \(path, privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    /// Hands the image's real shape to `ArtworkShapes`; the transcoder never crops, so it is the shape of the artwork at `path`.
    private func remember(_ image: UIImage, for path: String) {
        guard image.size.width > 0 else { return }
        let shape = Double(image.size.height / image.size.width)
        Task { @MainActor in ArtworkShapes.shared.record(shape, for: path) }
    }

    private static func prepare(_ data: Data) async -> UIImage? {
        guard let decoded = UIImage(data: data) else { return nil }
        return await decoded.byPreparingForDisplay() ?? decoded
    }

    private static func cost(of image: UIImage) -> Int {
        image.cgImage.map { $0.bytesPerRow * $0.height }
            ?? Int(image.size.width * image.scale) * Int(image.size.height * image.scale) * 4
    }

    private func imageRequest(config: Config, path: String, width: Int, height: Int, keepsClear: Bool = false) -> URLRequest? {
        let baseString = config.baseURL.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard var components = URLComponents(string: baseString + "/photo/:/transcode") else { return nil }
        components.queryItems = [
            URLQueryItem(name: "url", value: path),
            URLQueryItem(name: "width", value: "\(width)"),
            URLQueryItem(name: "height", value: "\(height)"),
            keepsClear ? URLQueryItem(name: "format", value: "png") : URLQueryItem(name: "minSize", value: "1"),
        ]
        guard let url = components.url else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 12
        for (key, value) in PlexHeaders.allHeaders(token: config.token) {
            request.setValue(value, forHTTPHeaderField: key)
        }
        return request
    }
}
