/// How a live broadcast's chat is arranged against its picture: where the viewer would rather it went, the side it docks
/// on, the share of the window it asks for each way, whether a stacked picture keeps its own shape, and the displays
/// that keep a side of their own. The window a broadcast plays in may have no room for the choice, so
/// `WebLiveChatLayout` settles each arrangement from it.
package struct WebLiveChatSettings: Codable, Equatable, Sendable {
    /// Where the viewer would rather the chat stood. `automatic` weighs the side and the top by the picture each leaves;
    /// the rest are tried in the order they name, falling back to the others when the window has no room for one.
    package enum Placement: String, Codable, CaseIterable, Sendable {
        case automatic, beside, above, below
    }

    /// The side of the picture the chat docks on.
    package enum Side: String, Codable, CaseIterable, Sendable {
        case left, right
    }

    /// A display a side has been chosen on, by the id the window system gives it and the name it is shown under.
    package struct Display: Codable, Equatable, Sendable, Identifiable {
        package var id: String
        package var name: String

        package init(id: String, name: String) {
            self.id = id
            self.name = name
        }

        private enum CodingKeys: String, CodingKey {
            case id, name
        }

        /// A display read back with whatever the blob kept: one with no name takes its id as one, and one with no id is
        /// left for sanitizing to drop.
        package init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            id = (try? container.decodeIfPresent(String.self, forKey: .id)) ?? ""
            let kept = (try? container.decodeIfPresent(String.self, forKey: .name)) ?? ""
            name = kept.isEmpty ? id : kept
        }
    }

    /// One display's side as a blob has it, or nothing for an entry written by a version this one cannot read.
    private struct SavedSide: Decodable {
        let side: Side?

        init(from decoder: Decoder) throws {
            side = try? Side(from: decoder)
        }
    }

    /// The share of the window's width the chat may take beside the picture, and of its height above or below it.
    package static let sideShareRange: ClosedRange<Float> = 0.20...0.50
    package static let stackShareRange: ClosedRange<Float> = 0.18...0.52
    package static let defaultSideShare: Float = 0.30
    package static let defaultStackShare: Float = 0.36

    /// The least room a dock leaves the chat and the picture, and the least window each dock fits in.
    package static let leastChatWidth: Float = 300
    package static let leastChatHeight: Float = 200
    package static let leastVideoWidth: Float = 720
    package static let leastVideoHeight: Float = 220
    package static let leastWindowWidth: Float = 1_180
    package static let leastWindowHeight: Float = 600

    /// The most displays a settings value keeps.
    package static let mostDisplays = 16

    package var placement: Placement
    package var side: Side
    package var sideShare: Float
    package var stackShare: Float
    /// Above or below the picture, keep the picture's own shape and give the rest of the window to the chat, so no
    /// black bars show.
    package var pinsPicture: Bool
    /// The side a display keeps where it differs from the default, by display id.
    package var displaySides: [String: Side]
    /// The displays a side has been chosen on, oldest first.
    package var displays: [Display]

    package init(placement: Placement = .automatic, side: Side = .right,
                 sideShare: Float = WebLiveChatSettings.defaultSideShare,
                 stackShare: Float = WebLiveChatSettings.defaultStackShare,
                 pinsPicture: Bool = true,
                 displaySides: [String: Side] = [:], displays: [Display] = []) {
        self.placement = placement
        self.side = side
        self.sideShare = sideShare
        self.stackShare = stackShare
        self.pinsPicture = pinsPicture
        self.displaySides = displaySides
        self.displays = displays
    }

    private enum CodingKeys: String, CodingKey {
        case placement, side, sideShare, stackShare, pinsPicture, displaySides, displays
    }

    /// Settings read from a blob of any age: a field it is missing or cannot read takes its default, and what it does
    /// carry is sanitized, so an old or partial arrangement still loads.
    package init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        placement = (try? container.decode(Placement.self, forKey: .placement)) ?? .automatic
        side = (try? container.decode(Side.self, forKey: .side)) ?? .right
        sideShare = (try? container.decodeIfPresent(Float.self, forKey: .sideShare)) ?? Self.defaultSideShare
        stackShare = (try? container.decodeIfPresent(Float.self, forKey: .stackShare)) ?? Self.defaultStackShare
        pinsPicture = (try? container.decodeIfPresent(Bool.self, forKey: .pinsPicture)) ?? true
        displaySides = ((try? container.decodeIfPresent([String: SavedSide].self, forKey: .displaySides)) ?? [:])
            .compactMapValues(\.side)
        displays = (try? container.decodeIfPresent([Display].self, forKey: .displays)) ?? []
        self = sanitized()
    }

    /// The settings a viewer starts with: automatic placement, the chat on the right, the picture kept at its own shape
    /// above or below it, and no display remembered yet.
    package static let standard = WebLiveChatSettings()

    /// The side the chat docks on: the display's own where it keeps one, the default side otherwise.
    package func side(for display: String?) -> Side {
        guard let display, !display.isEmpty else { return self.side }
        return displaySides[display] ?? self.side
    }

    /// Keeps `side` for `display` alone; a display that is missing or empty changes the default side instead.
    package mutating func setSide(_ side: Side, for display: String?) {
        guard let display, !display.isEmpty else {
            self.side = side
            return
        }
        displaySides[display] = side
    }

    /// Gives `display` back the default side, forgetting the one it kept.
    package mutating func useDefaultSide(for display: String) {
        displaySides.removeValue(forKey: display)
    }

    /// Records a display the chat has been arranged on, renaming one already known and dropping the oldest once the list
    /// is full, so the settings stay the size of the desk rather than of its history.
    package mutating func noteDisplay(_ id: String, name: String) {
        guard !id.isEmpty else { return }
        if let index = displays.firstIndex(where: { $0.id == id }) {
            displays[index].name = name
            return
        }
        displays.append(Display(id: id, name: name))
        if displays.count > Self.mostDisplays {
            displays.removeFirst(displays.count - Self.mostDisplays)
        }
    }

    /// The settings with both shares held to their ranges and rounded to the thousandth, one display record per id and
    /// at most `mostDisplays` of them, and the display records and sides that have no id dropped.
    package func sanitized() -> WebLiveChatSettings {
        var clean = self
        clean.sideShare = Self.share(sideShare, in: Self.sideShareRange, fallback: Self.defaultSideShare)
        clean.stackShare = Self.share(stackShare, in: Self.stackShareRange, fallback: Self.defaultStackShare)
        var seen: Set<String> = []
        var kept: [Display] = []
        for display in displays where !display.id.isEmpty && seen.insert(display.id).inserted {
            kept.append(display)
        }
        clean.displays = Array(kept.prefix(Self.mostDisplays))
        clean.displaySides = displaySides.filter { !$0.key.isEmpty }
        return clean
    }

    /// A share held to `range` and rounded to the thousandth, or `fallback` when it is not a number.
    private static func share(_ value: Float, in range: ClosedRange<Float>, fallback: Float) -> Float {
        guard value.isFinite else { return fallback }
        return min(max((value * 1_000).rounded() / 1_000, range.lowerBound), range.upperBound)
    }
}
