/// Why onboarding is on screen.
enum TVOnboardingMode: Sendable {
    /// No account is saved: the root of the app until a server is connected.
    case signIn

    /// The user is already signed in and chose Switch Server: presented full screen over the
    /// current UI, dismissed by Back without changes, relaunches the app once a server is chosen.
    case switchServer

    /// One more server beside the ones here: presented like Switch Server, on the choice between Plex and Jellyfin or Emby.
    case addServer

    /// The server to move house to: like Add a Server, but it takes part in the move only.
    case moveHouse

    /// The saved account's token is no longer accepted: presented full screen straight on the
    /// link code, then the server list for the new token. Back dismisses it without changes.
    case reauthenticate
}
