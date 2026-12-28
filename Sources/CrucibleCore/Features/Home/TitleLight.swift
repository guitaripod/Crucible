import Foundation

/// The light a title throws on the page it leads: the colours of its picture's four corners, which Plex works out for each
/// title (UltraBlur) and a screen works out for itself where the server is too old to. `wash` turns them into a background
/// dark or light enough for text to stay readable on, whatever the picture was.
package struct TitleLight: Hashable, Sendable, Codable {
    package struct Shade: Hashable, Sendable, Codable {
        package var red: Double
        package var green: Double
        package var blue: Double

        package init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        /// A colour as Plex writes it, `a1b2c3` with or without its `#`.
        package init?(hex: String) {
            let digits = hex.hasPrefix("#") ? hex.dropFirst() : hex[...]
            guard digits.count == 6, let value = UInt32(digits, radix: 16) else { return nil }
            self.init(red: Double(value >> 16 & 0xFF) / 255, green: Double(value >> 8 & 0xFF) / 255, blue: Double(value & 0xFF) / 255)
        }

        /// How bright the eye finds it, 0 to 1 (WCAG relative luminance).
        package var luminance: Double {
            func linear(_ value: Double) -> Double { value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4) }
            return 0.2126 * linear(red) + 0.7152 * linear(green) + 0.0722 * linear(blue)
        }

        package func mixed(with other: Shade, _ amount: Double) -> Shade {
            Shade(
                red: red + (other.red - red) * amount,
                green: green + (other.green - green) * amount,
                blue: blue + (other.blue - blue) * amount
            )
        }

        /// This colour's hue at a luminance of `target`: darkened towards black or paled towards white until it is there.
        fileprivate func at(luminance target: Double) -> Shade {
            let end = luminance > target ? Shade(red: 0, green: 0, blue: 0) : Shade(red: 1, green: 1, blue: 1)
            var near = 0.0
            var far = 1.0
            for _ in 0..<14 {
                let middle = (near + far) / 2
                if (mixed(with: end, middle).luminance > target) == (luminance > target) { near = middle } else { far = middle }
            }
            return mixed(with: end, far)
        }
    }

    package var topLeft: Shade
    package var topRight: Shade
    package var bottomRight: Shade
    package var bottomLeft: Shade

    package init(topLeft: Shade, topRight: Shade, bottomRight: Shade, bottomLeft: Shade) {
        self.topLeft = topLeft
        self.topRight = topRight
        self.bottomRight = bottomRight
        self.bottomLeft = bottomLeft
    }

    /// The brightest a corner may be on a dark page, and the darkest on a light one: secondary text keeps 4.5:1 on either.
    package static let darkCeiling = 0.036
    package static let lightFloor = 0.8
    /// A corner darker than this on a dark page is lifted to it, so a black picture still leaves a page and not a hole.
    private static let darkFloor = 0.009
    private static let lightCeiling = 0.9

    /// The corners as the background of a page: the title's hues, held inside the range its text needs.
    package func wash(dark: Bool) -> TitleLight {
        map { shade in
            let range = dark ? Self.darkFloor...Self.darkCeiling : Self.lightFloor...Self.lightCeiling
            let luminance = shade.luminance
            return range.contains(luminance) ? shade : shade.at(luminance: min(max(luminance, range.lowerBound), range.upperBound))
        }
    }

    /// The colour at a place on the page, `x` and `y` from 0 to 1.
    package func shade(x: Double, y: Double) -> Shade {
        topLeft.mixed(with: topRight, x).mixed(with: bottomLeft.mixed(with: bottomRight, x), y)
    }

    /// Part of the way from this light to another, for a page that is being turned from one title to the next.
    package func mixed(with other: TitleLight, _ amount: Double) -> TitleLight {
        TitleLight(
            topLeft: topLeft.mixed(with: other.topLeft, amount),
            topRight: topRight.mixed(with: other.topRight, amount),
            bottomRight: bottomRight.mixed(with: other.bottomRight, amount),
            bottomLeft: bottomLeft.mixed(with: other.bottomLeft, amount)
        )
    }

    /// One colour everywhere, for a page no title lights.
    package static func plain(_ shade: Shade) -> TitleLight {
        TitleLight(topLeft: shade, topRight: shade, bottomRight: shade, bottomLeft: shade)
    }

    private func map(_ change: (Shade) -> Shade) -> TitleLight {
        TitleLight(topLeft: change(topLeft), topRight: change(topRight), bottomRight: change(bottomRight), bottomLeft: change(bottomLeft))
    }
}

/// What a server knows about how a title looks beyond its poster and backdrop: its logo, a backdrop cut square for an
/// upright screen, and its colours. Servers before 1.41 send none of it.
package struct TitleArtKit: Hashable, Sendable, Codable {
    package var logo: String?
    package var square: String?
    package var light: TitleLight?

    package init(logo: String? = nil, square: String? = nil, light: TitleLight? = nil) {
        self.logo = logo
        self.square = square
        self.light = light
    }
}

extension TitleArtKit {
    private struct Picture: Decodable {
        let type: String?
        let url: String?
    }

    private struct Corners: Decodable {
        let topLeft: String?
        let topRight: String?
        let bottomRight: String?
        let bottomLeft: String?

        var light: TitleLight? {
            guard let topLeft = topLeft.flatMap(TitleLight.Shade.init(hex:)), let topRight = topRight.flatMap(TitleLight.Shade.init(hex:)),
                  let bottomRight = bottomRight.flatMap(TitleLight.Shade.init(hex:)),
                  let bottomLeft = bottomLeft.flatMap(TitleLight.Shade.init(hex:)) else { return nil }
            return TitleLight(topLeft: topLeft, topRight: topRight, bottomRight: bottomRight, bottomLeft: bottomLeft)
        }
    }

    /// Reads the kit off a title. Plex sends the colours as an object in some answers and as a list of one in others.
    init?<Key: CodingKey>(from container: KeyedDecodingContainer<Key>, pictures: Key, colours: Key) {
        let images = ((try? container.decodeIfPresent([Picture].self, forKey: pictures)) ?? nil) ?? []
        let corners = ((try? container.decodeIfPresent(Corners.self, forKey: colours)) ?? nil)
            ?? ((try? container.decodeIfPresent([Corners].self, forKey: colours)) ?? nil)?.first
        func url(_ type: String) -> String? { images.first { $0.type == type }?.url.flatMap { $0.isEmpty ? nil : $0 } }
        self.init(logo: url("clearLogo"), square: url("backgroundSquare"), light: corners?.light)
        guard logo != nil || square != nil || light != nil else { return nil }
    }
}
