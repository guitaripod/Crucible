import CrucibleCore
import CrucibleDesign
import MidgarCore
import UIKit

/// Settings' Eye Comfort on Apple TV: the three places of the switch, a warmth and a brightness for each light, and what
/// switches between them. Left and right on a slider's row move it, held they keep moving it, and the whole screen shows the
/// light being changed.
final class TVEyeComfortViewController: TVSettingsScaffold {
    private enum RowID {
        static let level = "eyeComfort.level."
        static let setting = "eyeComfort.setting."
        static let restore = "eyeComfort.restore"
    }

    private static let sliders: [PreferenceSetting] = [
        .eyeComfortEveningWarmth, .eyeComfortEveningBrightness, .eyeComfortBedtimeWarmth, .eyeComfortBedtimeBrightness,
    ]
    private static let settings = sliders + [.eyeComfortHold, .eyeComfortPress, .eyeComfortSleepTimer]

    private let heading = TVSettingsHeading(title: EyeComfortCopy.title, body: EyeComfortCopy.explanation)
    private var watch: EyeComfortWatch?
    private var pad: TVRemotePad?
    private var focusedID: String?

    override init() {
        super.init()
        title = EyeComfortCopy.title
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    override var preferredFocusRowID: String? { Self.rowID(Preferences.eyeComfort) }

    override func viewDidLoad() {
        super.viewDidLoad()
        installHeading(heading)
        watch = EyeComfortWatch { [weak self] in self?.refreshRows() }
        pad = TVRemotePad(on: collectionView, takes: { [weak self] in self?.takes($0) ?? false }, onStep: { [weak self] in self?.step($0) })
        refreshRows()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        MidgarSignals.noteScreen("settings")
    }

    private static func rowID(_ level: EyeComfort.Level) -> String { RowID.level + String(level.rawValue) }
    private static func rowID(_ setting: PreferenceSetting) -> String { RowID.setting + "\(setting)" }
    private static func setting(_ id: String?) -> PreferenceSetting? { settings.first { rowID($0) == id } }

    private func takes(_ direction: TVRemotePad.Direction) -> Bool {
        (direction == .left || direction == .right) && Self.setting(focusedID)?.eyeComfortSlider != nil
    }

    private func step(_ direction: TVRemotePad.Direction) {
        guard let slider = Self.setting(focusedID)?.eyeComfortSlider else { return }
        EyeComfort.adjust(slider.part, of: slider.level, by: direction == .left ? -1 : 1)
    }

    /// The focus stays on a slider's row while left and right move it.
    override func shouldUpdateFocus(in context: UIFocusUpdateContext) -> Bool {
        let sideways: UIFocusHeading = [.left, .right]
        if !context.focusHeading.isDisjoint(with: sideways), Self.setting(focusedID)?.eyeComfortSlider != nil { return false }
        return super.shouldUpdateFocus(in: context)
    }

    override func rowDidFocus(_ id: String?) {
        focusedID = id
        heading.setBody(Self.setting(id)?.explanation ?? EyeComfortCopy.explanation)
    }

    override func rowDidSelect(_ id: String) {
        if let level = EyeComfort.Level.allCases.first(where: { Self.rowID($0) == id }) { return EyeComfort.set(level) }
        if id == RowID.restore { return EyeComfort.restoreMixes() }
        guard let setting = Self.setting(id) else { return }
        switch setting.control {
        case .toggle(let isOn): setting.setOn(!isOn)
        case .choice(let choices): selectNext(of: choices, in: setting)
        }
        refreshRows()
    }

    /// Select goes on to the next choice and from the last to the first, so every row works with nothing but Select.
    private func selectNext(of choices: [SettingChoice], in setting: PreferenceSetting) {
        guard let index = choices.firstIndex(where: \.isSelected) else { return }
        setting.select(choices[(index + 1) % choices.count])
    }

    private func refreshRows() {
        var rows = EyeComfort.Level.allCases.map { level in
            TVRowItem(id: Self.rowID(level), title: level.title, symbol: level.symbol, accessory: level == Preferences.eyeComfort ? .checkmark : .none)
        }
        rows += Self.settings.map { setting in
            var row = TVRowItem(id: Self.rowID(setting), title: setting.title, value: setting.valueLabel, symbol: setting.symbol)
            row.gauge = setting.eyeComfortSlider.map { EyeComfort.fraction($0.part, of: $0.level) }
            return row
        }
        if EyeComfort.Level.lit.contains(where: { EyeComfort.mix(of: $0) != .standard($0) }) {
            rows.append(TVRowItem(id: RowID.restore, title: EyeComfortCopy.restoreTitle, symbol: "arrow.counterclockwise"))
        }
        setRows(rows)
    }
}
