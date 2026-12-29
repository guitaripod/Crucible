import Foundation

/// Eye Comfort: a warm, dimmer light over everything the app shows, the video included. Each app multiplies its finished
/// picture by `Light`, so black stays black and nothing is veiled, and lets a change spread from the control that made it.
/// There are two lights to go between, a mild one for the evening and a very heavy one for bed, each with a warmth and a
/// brightness of its own.
package enum EyeComfort {
    /// What the picture's red, green and blue are multiplied by, in sRGB's own encoding.
    package struct Light: Equatable, Sendable {
        package let red: Double
        package let green: Double
        package let blue: Double

        package init(red: Double, green: Double, blue: Double) {
            self.red = red
            self.green = green
            self.blue = blue
        }

        /// The light that changes nothing.
        package static let none = Light(red: 1, green: 1, blue: 1)

        /// How much of the picture's light is left, to tell the heavier of two.
        package var strength: Double { red + green + blue }

        /// The same light for a renderer that multiplies linear values.
        package var linear: Light {
            Light(red: Self.decoded(red), green: Self.decoded(green), blue: Self.decoded(blue))
        }

        private static func decoded(_ value: Double) -> Double {
            value <= 0.04045 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
    }

    /// The three places of the switch, from the untouched picture to the heaviest light.
    package enum Level: Int, CaseIterable, Sendable {
        case off
        case evening
        case bedtime

        package static let lit: [Level] = [.evening, .bedtime]

        package var title: String {
            switch self {
            case .off: return String(localized: "Off", comment: "Eye Comfort is off: the picture as it is")
            case .evening: return String(localized: "Evening", comment: "Eye Comfort's mild warm light, the first of Evening and Bedtime")
            case .bedtime: return String(localized: "Bedtime", comment: "Eye Comfort's very warm and dark light for falling asleep, the heavier of Evening and Bedtime")
            }
        }

        package var symbol: String {
            switch self {
            case .off: return "sun.max"
            case .evening: return "sunset"
            case .bedtime: return "bed.double"
            }
        }
    }

    /// One light's own settings, in percent.
    package struct Mix: Equatable, Sendable {
        package var warmth: Int
        package var brightness: Int

        package init(warmth: Int, brightness: Int) {
            self.warmth = warmth
            self.brightness = brightness
        }

        /// Warmth goes from white to a deep amber with next to no blue in it; brightness takes what is left down evenly.
        package var light: Light {
            let warm = Double(warmth) / 100
            let bright = Double(brightness) / 100
            return Light(red: bright, green: bright * (1 - 0.45 * warm - 0.15 * warm * warm), blue: bright * (1 - 0.94 * warm))
        }

        package static func standard(_ level: Level) -> Mix {
            switch level {
            case .off: return Mix(warmth: 0, brightness: 100)
            case .evening: return Mix(warmth: 40, brightness: 95)
            case .bedtime: return Mix(warmth: 100, brightness: 40)
            }
        }
    }

    /// A light's two sliders.
    package enum Part: CaseIterable, Sendable {
        case warmth
        case brightness

        /// Brightness stops where words can still be read on a dark screen.
        package var range: ClosedRange<Int> { self == .warmth ? 0...100 : 15...100 }
        package static let step = 5
    }

    /// What one press of the switch goes between.
    package enum Press: Int, CaseIterable, Sendable {
        case betweenLights
        case throughOff

        package var title: String {
            switch self {
            case .betweenLights: return String(localized: "Evening and Bedtime", comment: "Eye Comfort: one press goes back and forth between the two lights")
            case .throughOff: return String(localized: "Off, Evening and Bedtime", comment: "Eye Comfort: each press goes on to the next of the three")
            }
        }
    }

    /// How a change of the light is shown: a switch spreads from what was pressed, a slider is followed at once.
    package enum Change: Sendable {
        case switched
        case adjusted

        package var duration: Double { self == .switched ? 0.5 : 0.12 }
    }

    /// How wide the soft edge of the spreading light is, as a share of the distance it travels.
    package static let sweepEdge = 0.35
    /// How long a light stays up for a look while its sliders move and another one is on.
    package static let glimpseDuration: Duration = .seconds(2)

    @MainActor package private(set) static var lastChange = Change.switched
    @MainActor private static var glimpsed: Level?
    @MainActor private static var glimpse: Task<Void, Never>?

    /// The light over the app now: the chosen one, or for a moment the one whose sliders are moving.
    @MainActor
    package static var light: Light { mix(of: glimpsed ?? Preferences.eyeComfort).light }

    package static func mix(of level: Level) -> Mix {
        level == .off ? .standard(.off) : Preferences.eyeComfortMix(level)
    }

    @MainActor
    package static func set(_ level: Level) {
        endGlimpse()
        guard level != Preferences.eyeComfort else { return announce(.switched) }
        Preferences.eyeComfort = level
        announce(.switched)
    }

    /// One press of the button, the shortcut or the held Play/Pause: to the other light, and from Off to Evening.
    @MainActor
    package static func press() {
        set(next(after: Preferences.eyeComfort, by: Preferences.eyeComfortPress))
    }

    package static func next(after level: Level, by press: Press) -> Level {
        switch level {
        case .off: return .evening
        case .evening: return .bedtime
        case .bedtime: return press == .betweenLights ? .evening : .off
        }
    }

    /// One place along the switch, stopping at its ends.
    @MainActor
    package static func step(_ by: Int) {
        guard let level = Level(rawValue: Preferences.eyeComfort.rawValue + by) else { return }
        set(level)
    }

    package static func value(_ part: Part, of level: Level) -> Int {
        let mix = mix(of: level)
        return part == .warmth ? mix.warmth : mix.brightness
    }

    /// Moves one of a light's sliders and shows that light while it moves, whichever one is on.
    @MainActor
    package static func set(_ part: Part, to value: Int, of level: Level) {
        guard level != .off else { return }
        var mix = mix(of: level)
        let value = min(max(value, part.range.lowerBound), part.range.upperBound)
        if part == .warmth { mix.warmth = value } else { mix.brightness = value }
        Preferences.setEyeComfortMix(mix, of: level)
        if level != Preferences.eyeComfort { show(level) }
        announce(.adjusted)
    }

    /// How far along its track a slider stands, from 0 to 1.
    package static func fraction(_ part: Part, of level: Level) -> Double {
        let range = part.range
        return Double(value(part, of: level) - range.lowerBound) / Double(range.upperBound - range.lowerBound)
    }

    /// Moves a slider to the nearest step at `fraction` of its track.
    @MainActor
    package static func set(_ part: Part, toFraction fraction: Double, of level: Level) {
        let range = part.range
        let steps = (fraction * Double(range.upperBound - range.lowerBound) / Double(Part.step)).rounded()
        let value = range.lowerBound + Int(steps) * Part.step
        guard value != self.value(part, of: level) else { return }
        set(part, to: value, of: level)
    }

    @MainActor
    package static func adjust(_ part: Part, of level: Level, by steps: Int) {
        set(part, to: value(part, of: level) + steps * Part.step, of: level)
    }

    /// Someone set a sleep timer: Bedtime comes on with it for a viewer who asked for that.
    @MainActor
    package static func sleepTimerWasSet() {
        guard Preferences.eyeComfortFollowsSleepTimer else { return }
        set(.bedtime)
    }

    /// Both lights as they came; whichever is on stays on.
    @MainActor
    package static func restoreMixes() {
        Level.lit.forEach { Preferences.setEyeComfortMix(nil, of: $0) }
        endGlimpse()
        announce(.adjusted)
    }

    /// Off, with everything as on a new install.
    @MainActor
    package static func forget() {
        Preferences.forgetEyeComfort()
        endGlimpse()
        announce(.switched)
    }

    @MainActor
    private static func show(_ level: Level) {
        glimpsed = level
        glimpse?.cancel()
        glimpse = Task {
            try? await Task.sleep(for: glimpseDuration)
            guard !Task.isCancelled else { return }
            endGlimpse()
            announce(.switched)
        }
    }

    @MainActor
    private static func endGlimpse() {
        glimpse?.cancel()
        glimpse = nil
        glimpsed = nil
    }

    @MainActor
    private static func announce(_ change: Change) {
        lastChange = change
        NotificationCenter.default.post(name: Preferences.eyeComfortChanged, object: nil)
    }
}

/// The words of Eye Comfort, in Settings, the menus and the players.
package enum EyeComfortCopy {
    package static var title: String {
        String(localized: "Eye Comfort", comment: "Name of the mode that puts a warm, dimmer light over the whole app and its video, for the evening. A setting, a menu and a player button")
    }

    package static var explanation: String {
        String(localized: "A warm, dimmer light over the whole app and its video: a mild one for the evening, and a very heavy one for falling asleep.", comment: "Explanation of the Eye Comfort setting")
    }

    package static var pressTitle: String {
        String(localized: "One Press Goes Between", comment: "Eye Comfort setting: what a press of its button switches between. The value is Evening and Bedtime, or Off, Evening and Bedtime")
    }

    package static var pressExplanation: String {
        String(localized: "What Eye Comfort's button and shortcut switch between.", comment: "Explanation of the Eye Comfort setting One Press Goes Between")
    }

    package static var followsSleepTimerTitle: String {
        String(localized: "Bedtime with the Sleep Timer", comment: "Eye Comfort setting: setting a sleep timer switches the Bedtime light on")
    }

    package static var followsSleepTimerExplanation: String {
        String(localized: "Setting a sleep timer switches to Bedtime.", comment: "Explanation of the Eye Comfort setting Bedtime with the Sleep Timer")
    }

    package static var holdTitle: String {
        String(localized: "Hold Play/Pause to Switch", comment: "Apple TV setting: holding the remote's Play/Pause button switches Eye Comfort")
    }

    package static var holdExplanation: String {
        String(localized: "Hold Play/Pause on the remote anywhere in Crucible. While the switch shows, left and right change the light, and up and down its brightness.", comment: "Apple TV: explanation of holding Play/Pause for Eye Comfort")
    }

    package static var restoreTitle: String {
        String(localized: "Restore Both Lights", comment: "Eye Comfort: puts the warmth and brightness of Evening and Bedtime back as they came")
    }

    package static var hint: String {
        String(localized: "Left and right change the light, up and down its brightness", comment: "Apple TV: hint under the Eye Comfort switch that shows after holding Play/Pause")
    }

    package static var mixExplanation: String {
        String(localized: "Each light keeps its own warmth and brightness. The one you change shows while you change it.", comment: "Explanation of the Eye Comfort sliders")
    }

    package static func title(_ part: EyeComfort.Part) -> String {
        switch part {
        case .warmth: return String(localized: "Warmth", comment: "Eye Comfort slider: how amber the light is")
        case .brightness: return String(localized: "Brightness", comment: "Eye Comfort slider: how much light the screen keeps")
        }
    }

    /// The slider with its light's name, for a list that has no headings: "Bedtime Warmth".
    package static func title(_ part: EyeComfort.Part, of level: EyeComfort.Level) -> String {
        switch (level, part) {
        case (.bedtime, .warmth): return String(localized: "Bedtime Warmth", comment: "Eye Comfort setting: how amber the Bedtime light is")
        case (.bedtime, .brightness): return String(localized: "Bedtime Brightness", comment: "Eye Comfort setting: how much light the screen keeps at Bedtime")
        case (_, .warmth): return String(localized: "Evening Warmth", comment: "Eye Comfort setting: how amber the Evening light is")
        case (_, .brightness): return String(localized: "Evening Brightness", comment: "Eye Comfort setting: how much light the screen keeps in the Evening")
        }
    }

    package static func symbol(_ part: EyeComfort.Part) -> String {
        part == .warmth ? "thermometer.medium" : "sun.max"
    }

    package static func percent(_ value: Int) -> String {
        (Double(value) / 100).formatted(.percent.precision(.fractionLength(0)))
    }

    package static var keywords: String {
        String(localized: "night, night shift, warm, blue light, dim, dark, eyes, tired, sleep, bed, orange, brightness", comment: "Search keywords for the Eye Comfort settings, comma separated")
    }

    /// The button's symbol: filled while a light is on, with the bed for Bedtime.
    package static var symbol: String {
        switch Preferences.eyeComfort {
        case .off: return "sunset"
        case .evening: return "sunset.fill"
        case .bedtime: return "bed.double.fill"
        }
    }
}

extension Preferences {
    private static let eyeComfortKey = "eyeComfort.level"
    private static let eyeComfortPressKey = "eyeComfort.press"
    private static let eyeComfortSleepTimerKey = "eyeComfort.followsSleepTimer"
    private static let eyeComfortHoldKey = "eyeComfort.holdPlayPause"

    /// Posted after Eye Comfort's light or its settings changed.
    package static let eyeComfortChanged = Notification.Name("com.guitaripod.crucible.eyeComfortChanged")

    package fileprivate(set) static var eyeComfort: EyeComfort.Level {
        get { EyeComfort.Level(rawValue: UserDefaults.standard.integer(forKey: eyeComfortKey)) ?? .off }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: eyeComfortKey) }
    }

    package static var eyeComfortPress: EyeComfort.Press {
        get { EyeComfort.Press(rawValue: UserDefaults.standard.integer(forKey: eyeComfortPressKey)) ?? .betweenLights }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: eyeComfortPressKey) }
    }

    package static var eyeComfortFollowsSleepTimer: Bool {
        get { UserDefaults.standard.bool(forKey: eyeComfortSleepTimerKey) }
        set { UserDefaults.standard.set(newValue, forKey: eyeComfortSleepTimerKey) }
    }

    /// Whether holding the remote's Play/Pause switches the light on Apple TV.
    package static var eyeComfortHold: Bool {
        get { UserDefaults.standard.object(forKey: eyeComfortHoldKey) as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: eyeComfortHoldKey) }
    }

    fileprivate static func eyeComfortMix(_ level: EyeComfort.Level) -> EyeComfort.Mix {
        let standard = EyeComfort.Mix.standard(level)
        func read(_ part: EyeComfort.Part, _ fallback: Int) -> Int {
            guard let value = UserDefaults.standard.object(forKey: mixKey(part, level)) as? Int else { return fallback }
            return min(max(value, part.range.lowerBound), part.range.upperBound)
        }
        return EyeComfort.Mix(warmth: read(.warmth, standard.warmth), brightness: read(.brightness, standard.brightness))
    }

    fileprivate static func setEyeComfortMix(_ mix: EyeComfort.Mix?, of level: EyeComfort.Level) {
        UserDefaults.standard.set(mix?.warmth, forKey: mixKey(.warmth, level))
        UserDefaults.standard.set(mix?.brightness, forKey: mixKey(.brightness, level))
    }

    fileprivate static func forgetEyeComfort() {
        let mixes = EyeComfort.Level.lit.flatMap { level in EyeComfort.Part.allCases.map { mixKey($0, level) } }
        ([eyeComfortKey, eyeComfortPressKey, eyeComfortSleepTimerKey, eyeComfortHoldKey] + mixes).forEach(UserDefaults.standard.removeObject)
    }

    private static func mixKey(_ part: EyeComfort.Part, _ level: EyeComfort.Level) -> String {
        "eyeComfort.\(level == .bedtime ? "bedtime" : "evening").\(part == .warmth ? "warmth" : "brightness")"
    }
}

/// Runs its closure on the main thread whenever Eye Comfort's light or its settings changed, for as long as a screen keeps it.
@MainActor
package final class EyeComfortWatch {
    /// Removed in deinit, which runs off the main actor; NotificationCenter takes removals from any thread.
    nonisolated(unsafe) private let observer: any NSObjectProtocol

    package init(_ changed: @escaping @MainActor @Sendable () -> Void) {
        observer = NotificationCenter.default.addObserver(forName: Preferences.eyeComfortChanged, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { changed() }
        }
    }

    deinit { NotificationCenter.default.removeObserver(observer) }
}
