import Foundation
import Testing
@testable import CrucibleUI
@testable import Kiln

/// The Desktop's context menu: values stepped in place, submenus beside their row, the pointer and keyboard sharing one
/// highlight, and the dropdown that hangs below its button.
@MainActor
@Suite(.serialized) struct ContextMenuTests {
    let window: Window

    init() throws {
        Theme.current.density = .desk
        window = try Window(offscreen: Size(width: 1280, height: 720), scale: 1, gpu: SharedGPU.gpu)
    }

    /// A menu with an action, a stepper, a submenu with choices and a closing action, values held in `state`.
    private final class MenuState {
        var value = 0
        var choice = "a"
        var ran: [String] = []
    }

    private func contextMenu(_ state: MenuState) -> ContextMenuView {
        ContextMenuView(at: Point(x: 100, y: 100)) {
            [
                .action(ContextMenuView.Action("Play") { state.ran.append("play") }),
                .separator,
                .stepper(ContextMenuView.Stepper("Sync", value: "\(state.value)", decrease: { state.value -= 1 }, increase: { state.value += 1 },
                                                 reset: { state.value = 0 })),
                .submenu("Shape", detail: state.choice) {
                    ["a", "b", "c"].map { name in
                        .action(ContextMenuView.Action(name, isChecked: state.choice == name) { state.choice = name })
                    }
                },
                .action(ContextMenuView.Action("Close") { state.ran.append("close") }),
            ]
        }
    }

    @Test func aContextMenuStepsAValueInPlaceAndStaysOpen() {
        let state = MenuState()
        let menu = contextMenu(state)
        menu.present(in: window)
        window.settle()
        #expect((window.focusedView as? ContextMenuRow)?.accessibilityLabel == "Play")
        window.handleKey(KeyEvent(key: .down))
        #expect((window.focusedView as? ContextMenuRow)?.accessibilityLabel == "Sync")
        window.handleKey(KeyEvent(key: .right))
        window.handleKey(KeyEvent(key: .right))
        window.handleKey(KeyEvent(key: .left))
        #expect(state.value == 1)
        #expect(menu.superview != nil)
        #expect((window.focusedView as? ContextMenuRow)?.accessibilityValue == "1")
        window.handleKey(KeyEvent(key: .return))
        #expect(state.value == 0)
        menu.dismiss()
    }

    @Test func aContextMenuSubmenuOpensBesideItsRowAndKeepsItsPlaceWhenValuesChange() {
        let state = MenuState()
        let menu = contextMenu(state)
        menu.present(in: window)
        window.settle()
        window.handleKey(KeyEvent(key: .down))
        window.handleKey(KeyEvent(key: .right))
        window.handleKey(KeyEvent(key: .down))
        #expect((window.focusedView as? ContextMenuRow)?.accessibilityLabel == "Shape")
        window.handleKey(KeyEvent(key: .right))
        window.settle()
        let panels = menu.subviews.compactMap { $0 as? ContextMenuPanel }
        #expect(panels.count == 2)
        #expect((window.focusedView as? ContextMenuRow)?.accessibilityLabel == "a")
        let shapeRow = panels[0].rows.first { $0.accessibilityLabel == "Shape" }
        #expect(panels[1].frame.minX >= (shapeRow?.frameInWindow.maxX ?? 0) - 20)
        menu.reloadAll()
        let rebuiltShape = menu.subviews.compactMap { $0 as? ContextMenuPanel }[0].rows.first { $0.accessibilityLabel == "Shape" }
        #expect(panels[1].opener === rebuiltShape)
        window.handleKey(KeyEvent(key: .down))
        window.handleKey(KeyEvent(key: .return))
        #expect(state.choice == "b")
        #expect(menu.superview == nil)
    }

    @Test func leftAndEscapeCloseASubmenuBeforeTheMenu() {
        let state = MenuState()
        let menu = contextMenu(state)
        menu.present(in: window)
        window.settle()
        window.handleKey(KeyEvent(key: .down))
        window.handleKey(KeyEvent(key: .down))
        window.handleKey(KeyEvent(key: .right))
        #expect(menu.subviews.compactMap { $0 as? ContextMenuPanel }.count == 2)
        window.handleKey(KeyEvent(key: .left))
        #expect(menu.subviews.compactMap { $0 as? ContextMenuPanel }.count == 1)
        #expect((window.focusedView as? ContextMenuRow)?.accessibilityLabel == "Shape")
        window.handleKey(KeyEvent(key: .right))
        window.handleKey(KeyEvent(key: .escape))
        #expect(menu.subviews.compactMap { $0 as? ContextMenuPanel }.count == 1)
        window.handleKey(KeyEvent(key: .escape))
        #expect(menu.superview == nil)
        #expect(state.ran.isEmpty)
    }

    private func lit(_ panel: ContextMenuPanel) -> [String] {
        panel.rows.filter { panel.highlighted === $0 }.compactMap(\.accessibilityLabel)
    }

    private func wait(_ seconds: Double) async {
        try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
    }

    private func centre(_ label: String, in menu: ContextMenuView, panel index: Int = 0) -> Point {
        let row = menu.panels[index].rows.first { $0.accessibilityLabel == label }!
        let frame = row.frameInWindow
        return Point(x: frame.midX, y: frame.midY)
    }

    @Test func aPanelHighlightsOneRowWhereverThePointerAndKeyboardWent() async throws {
        let state = MenuState()
        let menu = contextMenu(state)
        menu.present(in: window)
        window.settle()
        window.handlePointerMoved(to: centre("Shape", in: menu))
        await wait(ContextMenuView.hoverDelay + 0.15)
        try #require(menu.panels.count == 2)
        #expect(lit(menu.panels[0]) == ["Shape"])
        window.handlePointerMoved(to: centre("Sync", in: menu))
        #expect(lit(menu.panels[0]) == ["Sync"])
        await wait(ContextMenuView.hoverDelay + 0.15)
        #expect(menu.panels.count == 1)
        window.handlePointerMoved(to: centre("Play", in: menu))
        window.handleKey(KeyEvent(key: .down))
        #expect(lit(menu.panels[0]) == ["Sync"])
        window.handleKey(KeyEvent(key: .down))
        window.handleKey(KeyEvent(key: .right))
        #expect(menu.panels.count == 2)
        #expect(lit(menu.panels[0]) == ["Shape"])
        window.handleKey(KeyEvent(key: .left))
        window.handleKey(KeyEvent(key: .down))
        #expect(lit(menu.panels[0]) == ["Close"])
        menu.dismiss()
    }

    @Test func aPointerHeadingIntoASubmenuMayCrossTheRowsOnItsWay() async throws {
        let state = MenuState()
        let menu = contextMenu(state)
        menu.present(in: window)
        window.settle()
        let shape = centre("Shape", in: menu)
        window.handlePointerMoved(to: shape)
        await wait(ContextMenuView.hoverDelay + 0.15)
        #expect(menu.panels.count == 2)
        let close = centre("Close", in: menu)
        let edge = menu.panels[1].frame.minX
        let target = Point(x: edge - 6, y: close.y)
        for step in 1...4 {
            let t = Float(step) / 4
            window.handlePointerMoved(to: Point(x: shape.x + (target.x - shape.x) * t, y: shape.y + (target.y - shape.y) * t))
        }
        #expect(lit(menu.panels[0]) == ["Shape"])
        await wait(0.1)
        #expect(menu.panels.count == 2)
        await wait(ContextMenuView.aimDelay + ContextMenuView.hoverDelay + 0.15)
        #expect(lit(menu.panels[0]) == ["Close"])
        #expect(menu.panels.count == 1)
        menu.dismiss()
    }

    @Test func theKeyboardWrapsJumpsAndTypesAhead() {
        let state = MenuState()
        let menu = contextMenu(state)
        menu.present(in: window)
        window.settle()
        window.handleKey(KeyEvent(key: .up))
        #expect(lit(menu.panels[0]) == ["Close"])
        window.handleKey(KeyEvent(key: .down))
        #expect(lit(menu.panels[0]) == ["Play"])
        window.handleKey(KeyEvent(key: .end))
        #expect(lit(menu.panels[0]) == ["Close"])
        window.handleKey(KeyEvent(key: .home))
        window.handleKey(KeyEvent(key: .character("s"), text: "s"))
        #expect(lit(menu.panels[0]) == ["Sync"])
        window.handleKey(KeyEvent(key: .character("h"), text: "h"))
        #expect(lit(menu.panels[0]) == ["Shape"])
        menu.dismiss()
    }

    @Test func spaceChoosesAfterTypeAheadEndsAndADisabledRowKeepsTheHighlight() async {
        var ran: [String] = []
        let menu = ContextMenuView(at: Point(x: 100, y: 100)) {
            [.action(ContextMenuView.Action("Play") { ran.append("play") }),
             .action(ContextMenuView.Action("Locked", isEnabled: false) {}),
             .action(ContextMenuView.Action("Stop") { ran.append("stop") })]
        }
        menu.present(in: window)
        window.settle()
        window.handleKey(KeyEvent(key: .character("s"), text: "s"))
        #expect(lit(menu.panels[0]) == ["Stop"])
        await wait(1.1)
        let locked = centre("Locked", in: menu)
        window.handlePointerMoved(to: locked)
        #expect(lit(menu.panels[0]) == ["Stop"], "a disabled row under the pointer leaves the keyboard's row lit")
        window.handleKey(KeyEvent(key: .space, text: " "))
        #expect(ran == ["stop"], "Space chooses once type-ahead has ended")
    }

    @Test func aMenuThePointerOpenedStartsUnlitAndDownLandsOnTheFirstRow() {
        let state = MenuState()
        let menu = ContextMenuView(at: Point(x: 100, y: 100), highlightingFirstRow: false) {
            [.action(ContextMenuView.Action("Play") { state.ran.append("play") }), .action(ContextMenuView.Action("Close") { state.ran.append("close") })]
        }
        menu.present(in: window)
        window.settle()
        #expect(lit(menu.panels[0]).isEmpty)
        window.handleKey(KeyEvent(key: .return))
        #expect(state.ran.isEmpty)
        window.handleKey(KeyEvent(key: .down))
        #expect(lit(menu.panels[0]) == ["Play"])
        window.handleKey(KeyEvent(key: .return))
        #expect(state.ran == ["play"])
        #expect(menu.superview == nil)
    }

    @Test func aDropdownNobodyHoldsStillReportsTheChoice() {
        var chosen: String?
        do {
            let menu = MenuView(title: "Ask", items: [MenuView.Item(id: "off", title: "Off"), MenuView.Item(id: "two", title: "After 2", isChecked: true)],
                                anchor: Rect(x: 300, y: 200, width: 260, height: 40))
            menu.onSelect = { chosen = $0.id }
            menu.present(in: window)
        }
        window.settle()
        window.handleKey(KeyEvent(key: .up))
        window.handleKey(KeyEvent(key: .return))
        #expect(chosen == "off", "the choice reaches the screen though only the window held the menu")
    }

    @Test func aDropdownOnADeskHangsBelowItsButtonWithTheChosenRowLit() {
        var chosen: String?
        let button = Rect(x: 300, y: 200, width: 260, height: 40)
        let menu = MenuView(title: "Sort", items: [MenuView.Item(id: "title", title: "Title"), MenuView.Item(id: "year", title: "Year", isChecked: true)],
                            anchor: button)
        menu.onSelect = { chosen = $0.id }
        menu.present(in: window)
        window.settle()
        let desk = window.contentView.subviews.compactMap { $0 as? ContextMenuView }.first
        #expect(desk != nil)
        let panel = desk?.panels.first
        #expect(panel.map { $0.frame.minY >= button.maxY && $0.frame.width >= button.width } == true)
        #expect(panel.map(lit) == ["Year"])
        window.handleKey(KeyEvent(key: .up))
        window.handleKey(KeyEvent(key: .return))
        #expect(chosen == "title")
        #expect(menu.superview == nil)
    }
}
