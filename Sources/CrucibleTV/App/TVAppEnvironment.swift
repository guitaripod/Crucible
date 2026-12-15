import CrucibleCore

/// The immutable context handed to every screen factory: the API client bound to the validated
/// route, the launch payload, and the two seams back into the app (navigation and the session).
struct TVAppEnvironment {
    let payload: LaunchPayload
    let router: TVRouter
    let session: any TVSessionActions

    var api: APIClient { payload.api }
    var connection: PlexConnection { payload.connection }
    var hubs: PlexMediaContainer { payload.hubs }
    var sections: PlexMediaContainer { payload.sections }

    /// The tab and More split of the server's movie and show libraries.
    var libraryLayout: LibraryTabLayout {
        LibraryTabLayout(directories: sections.Directory ?? [], limit: Self.libraryTabLimit)
    }

    /// Home, Discover, Search and You take four tabs of their own. tvOS 26 packs seven tabs into its bar; tvOS
    /// 18.6 clips the seventh (You vanished from the bar), so older systems get one library tab fewer. Discover's
    /// fixed tab and Live TV's tab each take one library tab's place, so the bar never grows past what it holds.
    private static var libraryTabLimit: Int {
        let discover = 1
        let live = LiveTVPreferences.showsDestination ? 1 : 0
        if #available(tvOS 26.0, *) { return LibraryTabLayout.defaultLimit - discover - live }
        return LibraryTabLayout.defaultLimit - 1 - discover - live
    }
}
