import Foundation

/// The links a widget and its button open, which the extension has to know without the rest of the app.
package enum OutsideLinks {
    /// Goes on with what was watched last.
    package static let resume = URL(string: "crucible://resume")!
    /// Says what the widget is part of.
    package static let widgets = URL(string: "crucible://pro/widgets")!
}

/// Where what somebody asks of Crucible from outside waits for a window that can do it. Siri, a shortcut and a button in the
/// Control Center speak before the app has connected to its server, so the newest of what they ask is kept until it is taken.
@MainActor
package final class OutsideDesk {
    package static let shared = OutsideDesk()

    /// Takes a link as it comes; false when no window is there to do it yet.
    package var onOpen: ((URL) -> Bool)?
    private var waiting: URL?

    package init() {}

    package func open(_ url: URL) {
        waiting = onOpen?(url) == true ? nil : url
    }

    /// What was asked before anything could do it, once.
    package func take() -> URL? {
        defer { waiting = nil }
        return waiting
    }
}
