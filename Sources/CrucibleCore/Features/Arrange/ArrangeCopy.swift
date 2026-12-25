import Foundation

/// The words of arranging a row of buttons or Home's rows in place, the same on every platform.
package enum ArrangeCopy {
    package static var arrangeButtons: String {
        String(localized: "Arrange Buttons", comment: "Action that starts moving the buttons above a library's posters into another order")
    }

    package static var arrangeRows: String {
        String(localized: "Arrange Rows", comment: "Action that starts moving Home's rows into another order")
    }

    package static var done: String { String(localized: "Done") }
    package static var reset: String { String(localized: "Reset Order") }

    package static var moveEarlier: String {
        String(localized: "Move Earlier", comment: "Accessibility action that moves a button one place towards the start of its row")
    }

    package static var moveLater: String {
        String(localized: "Move Later", comment: "Accessibility action that moves a button one place towards the end of its row")
    }

    package static var remoteButtons: String {
        String(localized: "Select picks a button up or puts it down. Left and Right move it.", comment: "Apple TV, beside the title while the buttons above a library are being rearranged with the remote")
    }

    package static var remoteRows: String {
        String(localized: "Select picks a row up or puts it down. Up and Down move it.", comment: "Apple TV, under the title while Home's rows are being rearranged with the remote")
    }

    /// What VoiceOver says once a button has moved: its name and its new place, counted from one.
    package static func moved(_ title: String, to place: Int, of count: Int) -> String {
        String(localized: "\(title), \(place) of \(count)", comment: "VoiceOver announcement after moving a button or row: its name, its new place, and how many there are, e.g. Genre, 2 of 8")
    }
}
