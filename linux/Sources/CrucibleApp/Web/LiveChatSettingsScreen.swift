import CrucibleCore
import CrucibleUI
import CrucibleWeb
import Foundation
import Kiln

/// Settings › Web Video › Live Chat: whether a broadcast's chat shows, where it docks, the side and the share of the
/// window it starts with each way, whether a picture above or below the chat keeps its own shape, and the side each
/// screen keeps of its own. A change saves at once and shows in the rows again, so the player behind the page opens the
/// chat the way the viewer just arranged it.
@MainActor
final class LiveChatSettingsScreen: SettingsScaffold {
    private enum RowID {
        static let shown = "web.liveChat.shown"
        static let placement = "web.liveChat.placement"
        static let side = "web.liveChat.side"
        static let width = "web.liveChat.width"
        static let height = "web.liveChat.height"
        static let pins = "web.liveChat.pins"
        static let screens = "web.liveChat.screens"
        static let noScreens = "web.liveChat.noScreens"
        static let reset = "web.liveChat.reset"
        static let displayPrefix = "web.liveChat.display."

        static func display(_ id: String) -> String { displayPrefix + id }
    }

    /// The shares of the window the chat may start with, in the order the width and height menus offer them.
    private static let shares: [Float] = [0.20, 0.25, 0.30, 0.35, 0.40, 0.45, 0.50]

    private let panel = ContextPanel(content: .init(symbol: "bubble.left", title: LiveChatSettingsCopy.title,
                                                    body: LiveChatSettingsCopy.explanation))

    init() {
        super.init(title: LiveChatSettingsCopy.title)
        installContext(panel)
        render()
    }

    /// Shows the rows, and records the screen the window is on so it can be given a side at once.
    override func screenDidAppear() {
        guard let window, let id = window.outputName, !id.isEmpty else {
            render()
            return
        }
        let described = window.outputDescription ?? ""
        let name = described.isEmpty ? id : described
        guard !WebSettings.liveChatSettings.displays.contains(where: { $0.id == id && $0.name == name }) else {
            render()
            return
        }
        change { $0.noteDisplay(id, name: name) }
    }

    private func render() {
        let settings = WebSettings.liveChatSettings
        var items = [
            RowItem.onOff(id: RowID.shown, title: LiveChatSettingsCopy.show, isOn: WebSettings.liveChatShown, symbol: "bubble.left"),
            RowItem(id: RowID.placement, title: LiveChatSettingsCopy.placement, value: LiveChatSettingsCopy.title(of: settings.placement),
                    symbol: "sidebar.left", accessory: .chevron),
            RowItem(id: RowID.side, title: LiveChatSettingsCopy.side, subtitle: LiveChatSettingsCopy.sideHint,
                    value: LiveChatSettingsCopy.title(of: settings.side), symbol: "square.split.2x1", accessory: .chevron),
            RowItem(id: RowID.width, title: LiveChatSettingsCopy.width, subtitle: LiveChatSettingsCopy.widthHint,
                    value: LiveChatSettingsCopy.percent(settings.sideShare), symbol: "arrow.left.arrow.right", accessory: .chevron),
            RowItem(id: RowID.height, title: LiveChatSettingsCopy.height, subtitle: LiveChatSettingsCopy.heightHint,
                    value: LiveChatSettingsCopy.percent(settings.stackShare), symbol: "arrow.up.arrow.down", accessory: .chevron),
            RowItem.onOff(id: RowID.pins, title: LiveChatSettingsCopy.pins, subtitle: LiveChatSettingsCopy.pinsHint,
                          isOn: settings.pinsPicture, symbol: "rectangle.grid.1x2"),
            RowItem(id: RowID.screens, title: LiveChatSettingsCopy.screens, isStatic: true),
        ]
        if settings.displays.isEmpty {
            items.append(RowItem(id: RowID.noScreens, title: LiveChatSettingsCopy.noScreens, symbol: "desktopcomputer", isStatic: true))
        } else {
            items += settings.displays.map { display in
                RowItem(id: RowID.display(display.id), title: display.name, subtitle: display.id, value: Self.sideValue(of: settings, for: display.id),
                        symbol: "desktopcomputer", accessory: .chevron)
            }
        }
        items.append(RowItem(id: RowID.reset, title: LiveChatSettingsCopy.reset, symbol: "arrow.counterclockwise", isDestructive: true))
        setRows(items)
    }

    override func rowSelected(_ id: String) {
        if id == RowID.shown {
            WebSettings.liveChatShown.toggle()
            render()
            return
        }
        if id == RowID.pins {
            change { $0.pinsPicture.toggle() }
            return
        }
        if id == RowID.reset {
            confirmReset()
            return
        }
        if let display = display(forRow: id) {
            chooseSide(for: display)
            return
        }
        switch id {
        case RowID.placement:
            choose(LiveChatSettingsCopy.placement, among: WebLiveChatSettings.Placement.allCases.map {
                ($0.rawValue, LiveChatSettingsCopy.title(of: $0), $0 == WebSettings.liveChatSettings.placement)
            }) { [weak self] raw in
                guard let placement = WebLiveChatSettings.Placement(rawValue: raw) else { return }
                self?.change { $0.placement = placement }
            }
        case RowID.side:
            choose(LiveChatSettingsCopy.side, among: WebLiveChatSettings.Side.allCases.map {
                ($0.rawValue, LiveChatSettingsCopy.title(of: $0), $0 == WebSettings.liveChatSettings.side)
            }) { [weak self] raw in
                guard let side = WebLiveChatSettings.Side(rawValue: raw) else { return }
                self?.change { $0.side = side }
            }
        case RowID.width:
            chooseShare(LiveChatSettingsCopy.width, from: WebSettings.liveChatSettings.sideShare) { [weak self] share in
                self?.change { $0.sideShare = share }
            }
        case RowID.height:
            chooseShare(LiveChatSettingsCopy.height, from: WebSettings.liveChatSettings.stackShare) { [weak self] share in
                self?.change { $0.stackShare = share }
            }
        default:
            break
        }
    }

    /// The screen a row stands for, from the row's id.
    private func display(forRow id: String) -> WebLiveChatSettings.Display? {
        guard id.hasPrefix(RowID.displayPrefix) else { return nil }
        let displayID = String(id.dropFirst(RowID.displayPrefix.count))
        return WebSettings.liveChatSettings.displays.first { $0.id == displayID }
    }

    /// A screen's side as its row reads it: the one it keeps, or Default while it follows the rest.
    private static func sideValue(of settings: WebLiveChatSettings, for display: String) -> String {
        guard let side = settings.displaySides[display] else { return LiveChatSettingsCopy.defaultValue }
        return LiveChatSettingsCopy.title(of: side)
    }

    /// A screen's side: its own left or right, or following the side chosen for every screen without one.
    private func chooseSide(for display: WebLiveChatSettings.Display) {
        let current = WebSettings.liveChatSettings.displaySides[display.id]
        choose(LiveChatSettingsCopy.side, among: [
            ("default", LiveChatSettingsCopy.followDefault, current == nil),
            (WebLiveChatSettings.Side.left.rawValue, LiveChatSettingsCopy.title(of: .left), current == .left),
            (WebLiveChatSettings.Side.right.rawValue, LiveChatSettingsCopy.title(of: .right), current == .right),
        ]) { [weak self] raw in
            self?.change { settings in
                guard let side = WebLiveChatSettings.Side(rawValue: raw) else {
                    settings.useDefaultSide(for: display.id)
                    return
                }
                settings.setSide(side, for: display.id)
            }
        }
    }

    /// The share of the window the row offers beside the one already chosen, which a drag of the divider may have left
    /// between two of them.
    private func chooseShare(_ title: String, from share: Float, then set: @escaping (Float) -> Void) {
        let chosen = Self.nearestShare(share)
        choose(title, among: Self.shares.enumerated().map { (String($0.offset), LiveChatSettingsCopy.percent($0.element), $0.offset == chosen) }) { raw in
            guard let index = Int(raw), Self.shares.indices.contains(index) else { return }
            set(Self.shares[index])
        }
    }

    /// The offered share closest to `share`.
    private static func nearestShare(_ share: Float) -> Int {
        let wanted = share.isFinite ? share : WebLiveChatSettings.defaultSideShare
        return shares.indices.min { abs(shares[$0] - wanted) < abs(shares[$1] - wanted) } ?? shares.count / 2
    }

    /// A menu of `options` hanging from the row, with the one set now checked.
    private func choose(_ title: String, among options: [(id: String, title: String, isChosen: Bool)], then set: @escaping (String) -> Void) {
        guard let window else { return }
        let anchor = window.focusedView?.frameInWindow ?? frameInWindow
        let menu = MenuView(title: title, items: options.map { MenuView.Item(id: $0.id, title: $0.title, isChecked: $0.isChosen) }, anchor: anchor)
        menu.onSelect = { [weak self] item in
            set(item.id)
            self?.render()
        }
        menu.present(in: window)
    }

    /// Saves the arrangement the viewer just made and shows the rows again.
    private func change(_ mutate: (inout WebLiveChatSettings) -> Void) {
        var settings = WebSettings.liveChatSettings
        mutate(&settings)
        WebSettings.liveChatSettings = settings
        render()
    }

    /// Puts the placement, sides, sizes, No Black Bars and screens back to how Crucible starts out, leaving the chat on
    /// or off as it is.
    private func confirmReset() {
        guard let window else { return }
        AlertView.confirm(title: LiveChatSettingsCopy.reset, message: LiveChatSettingsCopy.resetHint, confirm: LiveChatSettingsCopy.reset,
                          in: window) { [weak self] in
            WebSettings.liveChatSettings = .standard
            self?.render()
        }
    }

    /// The value line Settings › Web Video shows for the live chat: where it docks, its side and the share of the window
    /// it starts with the way it docks.
    static func summary(_ settings: WebLiveChatSettings) -> String {
        let stacked = settings.placement == .above || settings.placement == .below
        let share = stacked ? settings.stackShare : settings.sideShare
        return [LiveChatSettingsCopy.title(of: settings.placement), LiveChatSettingsCopy.title(of: settings.side),
                LiveChatSettingsCopy.percent(share)].joined(separator: " · ")
    }
}

/// The words of Settings › Web Video › Live Chat.
private enum LiveChatSettingsCopy {
    static let title = String(localized: "Live Chat", comment: "Settings screen: where a live broadcast's chat docks, which side it takes and how large it starts")
    static let explanation = String(localized: "Drag the divider between the picture and the chat to resize the chat while it plays. These settings choose where it starts, and Shift+C hides it.",
                                    comment: "Settings › Live Chat: the divider resizes the chat live, these settings choose where it starts and Shift+C hides it")
    static let show = String(localized: "Show Live Chat", comment: "Live Chat setting: draw the chat beside a live broadcast")
    static let placement = String(localized: "Placement", comment: "Live Chat setting: where the chat stands against the picture")
    static let side = String(localized: "Side", comment: "Live Chat setting: which side of the picture the chat docks on")
    static let sideHint = String(localized: "The default for screens without their own choice.",
                                 comment: "Live Chat setting: the side applies to every screen that has no choice of its own")
    static let width = String(localized: "Width", comment: "Live Chat setting: how much of the window's width the chat starts with beside the picture")
    static let widthHint = String(localized: "Beside the picture. The picture always keeps its room.",
                                  comment: "Live Chat setting: the width applies when the chat stands beside the picture, which always keeps its room")
    static let height = String(localized: "Height", comment: "Live Chat setting: how much of the window's height the chat starts with above or below the picture")
    static let heightHint = String(localized: "Above or below the picture while No Black Bars is off. The picture always keeps its room.",
                                   comment: "Live Chat setting: the height applies when the chat stands above or below the picture with No Black Bars off, and the picture always keeps its room")
    static let pins = String(localized: "No Black Bars", comment: "Live Chat setting: above or below the picture, keep the picture's shape and give the rest of the window to the chat")
    static let pinsHint = String(localized: "Above or below the picture, keep the picture's shape and give the rest of the window to the chat.",
                                 comment: "Live Chat setting: the picture keeps its own shape above or below the chat, so no black bars show")
    static let screens = String(localized: "Screens", comment: "Live Chat settings heading: the screens a side has been chosen on")
    static let noScreens = String(localized: "Opening a broadcast on a screen records it here.", comment: "Live Chat setting: no screen has been recorded yet")
    static let defaultValue = String(localized: "Default", comment: "Live Chat setting: a screen follows the side chosen for screens without one")
    static let followDefault = String(localized: "Follow Default", comment: "Live Chat menu: a screen takes the side chosen for screens without one")
    static let reset = String(localized: "Reset Live Chat Layout", comment: "Live Chat setting: put the placement, sides, sizes and screens back as they started")
    static let resetHint = String(localized: "Placement, sides, sizes and screens go back to how Crucible starts out, with No Black Bars on. The chat stays on or off as it is.",
                                  comment: "Confirmation before resetting the live chat layout: what goes back, that No Black Bars comes back on and that the on or off choice stays")

    static func title(of placement: WebLiveChatSettings.Placement) -> String {
        switch placement {
        case .automatic: String(localized: "Automatic", comment: "Live Chat placement: Crucible picks the side or the top by the picture each leaves")
        case .beside: String(localized: "Beside the Picture", comment: "Live Chat placement: the chat docks down the side of the picture")
        case .above: String(localized: "Above the Picture", comment: "Live Chat placement: the chat runs across the top of the picture")
        case .below: String(localized: "Below the Picture", comment: "Live Chat placement: the chat runs across the bottom of the picture")
        }
    }

    static func title(of side: WebLiveChatSettings.Side) -> String {
        switch side {
        case .left: String(localized: "Left", comment: "Live Chat side: the chat docks on the left of the picture")
        case .right: String(localized: "Right", comment: "Live Chat side: the chat docks on the right of the picture")
        }
    }

    /// A share of the window as the menus and the summary write it, as in "30%".
    static func percent(_ share: Float) -> String {
        let value = share.isFinite ? share : WebLiveChatSettings.defaultSideShare
        return "\(Int((value * 100).rounded()))%"
    }
}
