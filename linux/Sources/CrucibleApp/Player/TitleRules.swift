import CrucibleCore
import Foundation

/// What the mouse does over the playing picture in the Desktop layout, where it brings the player's controls up, and how long the player's controls stay after the
/// pointer rests.
@MainActor
enum PlayerMouse {
    enum Click: String, CaseIterable {
        case playPause, showControls, nothing
    }

    enum DoubleClick: String, CaseIterable {
        case fullScreen, nothing
    }

    enum Wheel: String, CaseIterable {
        case seekFive, seekTen, volume, nothing

        /// How far one notch seeks, for the two that seek.
        var seconds: Double? {
            switch self {
            case .seekFive: 5
            case .seekTen: 10
            case .volume, .nothing: nil
            }
        }
    }

    enum MiddleClick: String, CaseIterable {
        case nothing, mute, playPause, fullScreen
    }

    private static let clickKey = "player.mouse.click"
    private static let doubleClickKey = "player.mouse.doubleClick"
    private static let wheelKey = "player.mouse.wheel"
    private static let middleKey = "player.mouse.middle"
    private static let restKey = "player.controlsRest"
    private static let reachKey = "player.mouse.controlsReach"

    static var click: Click {
        get { UserDefaults.standard.string(forKey: clickKey).flatMap(Click.init) ?? .playPause }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: clickKey) }
    }

    static var doubleClick: DoubleClick {
        get { UserDefaults.standard.string(forKey: doubleClickKey).flatMap(DoubleClick.init) ?? .fullScreen }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: doubleClickKey) }
    }

    static var wheel: Wheel {
        get { UserDefaults.standard.string(forKey: wheelKey).flatMap(Wheel.init) ?? .seekFive }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: wheelKey) }
    }

    static var middleClick: MiddleClick {
        get { UserDefaults.standard.string(forKey: middleKey).flatMap(MiddleClick.init) ?? .nothing }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: middleKey) }
    }

    /// From how far up the picture the pointer brings the controls.
    static var reach: ControlsReach {
        get { (UserDefaults.standard.object(forKey: reachKey) as? Int).flatMap(ControlsReach.init) ?? .standard }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: reachKey) }
    }

    /// The rests the controls can be given, in seconds.
    static let rests: [Double] = [1, 1.5, 2, 2.5, 4, 6]

    /// How long the controls stay after the last movement inside the window, a short rest over the playing picture: the
    /// viewer's choice, else the desk or couch default.
    static var rest: Double {
        get { (UserDefaults.standard.object(forKey: restKey) as? Double).flatMap { rests.contains($0) ? $0 : nil } ?? defaultRest }
        set { UserDefaults.standard.set(newValue, forKey: restKey) }
    }

    /// The rest until the viewer chooses one: brief at a desk, longer across the room.
    static var defaultRest: Double { LinuxDisplay.isCouch ? 2.0 : 1.0 }
}
