import Foundation

/// How to rearrange buttons and rows with a mouse, a keyboard or a gamepad, shown while they jiggle.
enum DesktopArrangeCopy {
    static let buttons = String(localized: "Drag a button to its new place, or carry the picked one with the arrows. Enter or A puts it down or picks up another.",
                                comment: "Linux, under a library's title while its buttons are being rearranged; A is the gamepad button")
    static let rows = String(localized: "Drag a row to its new place, or carry the picked one with the arrows. Enter or A puts it down or picks up another.",
                             comment: "Linux, under the title while Home's rows are being rearranged; A is the gamepad button")
}
