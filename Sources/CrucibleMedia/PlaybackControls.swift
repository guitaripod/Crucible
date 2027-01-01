/// Who may drive a playback besides the screen that shows it.
package enum PlaybackControls: Sendable {
    /// The system's own controls (the Lock Screen, headphones, Control Center) and the viewer's other devices.
    case everything
    /// The viewer's other devices alone: the Apple TV's player answers the remote by itself, and a second set of handlers would
    /// pause and play again at one press.
    case orders
    /// Nobody: whoever made the session listens for it.
    case nothing
}
