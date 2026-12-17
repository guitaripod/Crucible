import CLinuxLibs
import CrucibleCore
import Foundation
import Kiln

/// The colours a card takes from its artwork (ArtworkTone on Apple): the hue that carries the most colour in the poster,
/// laid deep for the ground and bright for the accent. A poster with no colour to speak of gives none.
struct WatchCardTone: Sendable {
    let ground: Color
    let groundDeep: Color
    let accent: Color

    static let neutral = WatchCardTone(ground: Color(hex: 0x1A1816), groundDeep: Color(hex: 0x0E0D0C), accent: Color(hex: 0xFFB340))

    private static let buckets = 24

    init(ground: Color, groundDeep: Color, accent: Color) {
        self.ground = ground
        self.groundDeep = groundDeep
        self.accent = accent
    }

    init?(pixels: [UInt8]) {
        var weights = [Double](repeating: 0, count: Self.buckets)
        var saturation = [Double](repeating: 0, count: Self.buckets)
        var hueX = [Double](repeating: 0, count: Self.buckets)
        var hueY = [Double](repeating: 0, count: Self.buckets)
        var counted = 0
        for index in stride(from: 0, to: pixels.count - pixels.count % 4, by: 4) {
            counted += 1
            let (hue, sat, bright) = Self.hsv(red: Double(pixels[index]) / 255, green: Double(pixels[index + 1]) / 255, blue: Double(pixels[index + 2]) / 255)
            guard sat > 0.22, bright > 0.18, bright < 0.98 else { continue }
            let bucket = min(Self.buckets - 1, Int(hue * Double(Self.buckets)))
            let weight = Double(sat * sat) * Double(min(bright, 0.85))
            weights[bucket] += weight
            saturation[bucket] += Double(sat) * weight
            hueX[bucket] += cos(hue * 2 * .pi) * weight
            hueY[bucket] += sin(hue * 2 * .pi) * weight
        }
        let total = weights.reduce(0, +)
        guard let best = weights.indices.max(by: { weights[$0] < weights[$1] }), total > 0,
              Double(weights[best]) / Double(counted * 3 / 2) > 0.004 else { return nil }
        var hue = atan2(hueY[best], hueX[best]) / (2 * .pi)
        if hue < 0 { hue += 1 }
        let sat = min(1, saturation[best] / weights[best])
        self.init(
            ground: Self.hue(hue, saturation: min(0.72, sat * 0.85), brightness: 0.20),
            groundDeep: Self.hue(hue, saturation: min(0.8, sat * 0.9), brightness: 0.08),
            accent: Self.hue(hue, saturation: min(0.62, max(0.38, sat * 0.7)), brightness: 1)
        )
    }

    /// The RGB components of a hue at a saturation and brightness in sRGB space, as UIKit's `UIColor(hue:…)` gives them.
    private static func hue(_ hue: Double, saturation: Double, brightness: Double) -> Color {
        let sector = hue * 6
        let index = Int(sector) % 6
        let fraction = sector - Double(Int(sector))
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - fraction * saturation)
        let t = brightness * (1 - (1 - fraction) * saturation)
        let components: (Double, Double, Double)
        switch index {
        case 0: components = (brightness, t, p)
        case 1: components = (q, brightness, p)
        case 2: components = (p, brightness, t)
        case 3: components = (p, q, brightness)
        case 4: components = (t, p, brightness)
        default: components = (brightness, p, q)
        }
        return Color(srgbRed: Float(components.0), green: Float(components.1), blue: Float(components.2), alpha: 1)
    }

    private static func hsv(red: Double, green: Double, blue: Double) -> (hue: Double, saturation: Double, brightness: Double) {
        let maximum = max(red, green, blue)
        let minimum = min(red, green, blue)
        let delta = maximum - minimum
        guard delta > 0 else { return (0, 0, maximum) }
        var hue: Double
        if maximum == red {
            hue = ((green - blue) / delta).truncatingRemainder(dividingBy: 6)
        } else if maximum == green {
            hue = (blue - red) / delta + 2
        } else {
            hue = (red - green) / delta + 4
        }
        if hue < 0 { hue += 6 }
        return (hue / 6, maximum == 0 ? 0 : delta / maximum, maximum)
    }
}

/// A scannable code beside the title, drawn on the card as a sticker on the poster's corner (libqrencode, as the
/// credits list).
struct WatchCardQR {
    let width: Int
    /// Row-major, one entry per module, `width` per row.
    let bits: [Bool]

    static func modules(for url: String) -> WatchCardQR? {
        url.withCString { cString -> WatchCardQR? in
            guard let code = QRcode_encodeString8bit(cString, 0, QRecLevel(rawValue: 1)) else { return nil }
            defer { QRcode_free(code) }
            let width = Int(code.pointee.width)
            guard width > 0, let data = code.pointee.data else { return nil }
            var bits = [Bool](repeating: false, count: width * width)
            for row in 0..<width {
                for column in 0..<width {
                    bits[row * width + column] = (data[row * width + column] & 1) != 0
                }
            }
            return WatchCardQR(width: width, bits: bits)
        }
    }

    /// Where the code points: the title's page on Trakt, through whichever external id the server holds, or a search
    /// for the title when it holds none.
    static func url(subject: WatchCardSubject) -> String {
        let item = subject.item
        let kind = subject.scope == .movie ? "movie" : "show"
        let query = [item.title, item.year.map(String.init)].compactMap { $0 }.joined(separator: " ")
            .addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
        for guid in item.externalGuids ?? [] {
            let parts = guid.id.split(separator: ":", maxSplits: 1)
            guard parts.count == 2 else { continue }
            let agent = String(parts[0]).lowercased()
            let id = String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: ":/"))
            guard !id.isEmpty else { continue }
            switch agent {
            case "imdb": return "https://trakt.tv/search/imdb/\(id)"
            case "tvdb": return "https://trakt.tv/search/tvdb/\(id)?query=\(query)"
            case "tmdb": return "https://trakt.tv/search/tmdb/\(id)?type=\(kind)"
            default: break
            }
        }
        return "https://trakt.tv/search?query=\(query)"
    }
}