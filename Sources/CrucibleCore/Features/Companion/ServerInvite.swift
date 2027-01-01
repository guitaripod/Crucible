import Foundation

/// An invitation to set up Crucible Server, shown where what it adds would be: on Home, on a show's page where its
/// Previously On would be, and on a video from an Other Videos library where its real title and fight card would be.
/// It is for the person who owns the Plex server and so has the computer to put Crucible Server on, never in the demo
/// and never once a server is paired. Not Now puts the card of that place away on this device for good; the sidebar
/// and Settings keep the way in.
package struct ServerInvite: Hashable, Sendable {
    package enum Place: String, CaseIterable, Sendable {
        case home, show, video
    }

    /// One thing Crucible Server adds, as a chip on the card: a symbol and two or three words.
    package struct Benefit: Hashable, Sendable {
        package let symbol: String
        package let title: String

        package static let skips = Benefit(symbol: "forward.end.fill", title: String(localized: "Exact skips", comment: "What Crucible Server adds, as a chip: skips that land on the exact frame"))
        package static let recaps = Benefit(symbol: "text.quote", title: String(localized: "Previously On", comment: "What Crucible Server adds, as a chip: a recap before an episode"))
        package static let fightCards = Benefit(symbol: "figure.boxing", title: String(localized: "Fight cards", comment: "What Crucible Server adds, as a chip: the fight card of a sports event"))
        package static let research = Benefit(symbol: "sparkle.magnifyingglass", title: String(localized: "Real titles", comment: "What Crucible Server adds, as a chip: real titles and posters for unnamed videos"))
    }

    package let place: Place
    package let title: String
    package let message: String
    package let action: String
    package let benefits: [Benefit]

    package init(_ place: Place) {
        self.place = place
        action = ServerCardCopy.invitationAction
        switch place {
        case .home:
            title = ServerCardCopy.invitationTitle
            message = ServerCardCopy.invitationBody
            benefits = [.skips, .recaps, .fightCards, .research]
        case .show:
            title = String(localized: "A Previously On, written for you", comment: "Headline of the card on a show's page that invites setting up Crucible Server")
            message = String(
                localized: "Crucible Server catches you up before you press play and lands every skip on the exact frame. It is free and runs on the computer with Plex.",
                comment: "Body of the card on a show's page that invites setting up Crucible Server"
            )
            benefits = [.recaps, .skips]
        case .video:
            title = String(localized: "Give this video its real title", comment: "Headline of the card on an unnamed video's page that invites setting up Crucible Server")
            message = String(
                localized: "Crucible Server looks up the videos in this library and gives them real titles, dates, people and posters. A fight night gets its whole fight card. It is free and runs on the computer with Plex.",
                comment: "Body of the card on an unnamed video's page that invites setting up Crucible Server"
            )
            benefits = [.research, .fightCards]
        }
    }

    /// How long after its first chance Home shows its card: a new viewer meets their library first.
    package static let homeWait: TimeInterval = 2 * 24 * 3600

    /// The invitation due at `place`, or nil where none is.
    package static func due(_ place: Place, isPaired: Bool, isOwner: Bool, isDemo: Bool, dismissed: Bool, firstChance: Date?, now: Date = Date()) -> ServerInvite? {
        guard !isPaired, isOwner, !isDemo, !dismissed else { return nil }
        if place == .home {
            guard let firstChance, now.timeIntervalSince(firstChance) >= homeWait else { return nil }
        }
        return ServerInvite(place)
    }

    /// The invitation for the viewer watching now. Asking about Home starts the wait before its card shows.
    @MainActor
    package static func current(_ place: Place, ledger: ServerInviteLedger = .shared) -> ServerInvite? {
        #if DEBUG
        if let staged = staged { return staged && !ledger.isDismissed(place) ? ServerInvite(place) : nil }
        #endif
        let isOwner = ServerOwnership.allows(.crucibleServer)
        if place == .home, isOwner { ledger.noteFirstChance() }
        return due(place, isPaired: CompanionStore.current() != nil, isOwner: isOwner, isDemo: DemoMode.shared.isActive, dismissed: ledger.isDismissed(place),
                   firstChance: ledger.firstChance)
    }

    /// Whether `item` is a video whose page has room for the invitation: one from an Other Videos library, where
    /// Plex itself knows nothing about the file.
    package static func suits(_ item: PlexMetadata) -> Bool {
        guard item.mediaType == "movie", let guid = item.guid else { return false }
        return guid.hasPrefix("tv.plex.agents.none://") || guid.hasPrefix("com.plexapp.agents.none://") || guid.hasPrefix("local://")
    }

    #if DEBUG
    /// A staged session shows every invitation it has not put away (`true`) or none (`false`), whoever owns the
    /// server and however new the install.
    @MainActor package static var staged: Bool?
    #endif
}

/// Which invitations to Crucible Server the viewer put away, and when Home first had the chance to show its own.
package final class ServerInviteLedger: @unchecked Sendable {
    package static let shared = ServerInviteLedger()

    private static let firstChanceKey = "serverInvite.v1.firstChance"
    private let defaults: UserDefaults

    package init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    private static func key(_ place: ServerInvite.Place) -> String { "serverInvite.v1.dismissed.\(place.rawValue)" }

    package func isDismissed(_ place: ServerInvite.Place) -> Bool {
        defaults.bool(forKey: Self.key(place))
    }

    package func dismiss(_ place: ServerInvite.Place) {
        defaults.set(true, forKey: Self.key(place))
    }

    package var firstChance: Date? {
        defaults.object(forKey: Self.firstChanceKey) as? Date
    }

    /// Forgets every answer, so each invitation is due again.
    package func forget() {
        for place in ServerInvite.Place.allCases { defaults.removeObject(forKey: Self.key(place)) }
        defaults.removeObject(forKey: Self.firstChanceKey)
    }

    package func noteFirstChance(now: Date = Date()) {
        guard firstChance == nil else { return }
        defaults.set(now, forKey: Self.firstChanceKey)
    }
}

#if DEBUG
/// What a staged session shows of Crucible Server with none paired, read from the launch environment:
/// `CRUCIBLE_FIGHT_CARD=<url>` reads every sports video's fight card from that address (the mock's `/crucible/card`), and
/// `CRUCIBLE_SERVER_INVITE=1` shows every invitation to Crucible Server as if none was ever put away, `0` shows none.
@MainActor
package enum CompanionStaging {
    package static func apply(_ environment: [String: String]) {
        if let source = environment["CRUCIBLE_FIGHT_CARD"].flatMap(URL.init(string:)) {
            SportsCards.stagedSource = source
        }
        if let invite = environment["CRUCIBLE_SERVER_INVITE"] {
            ServerInvite.staged = invite == "1"
            if invite == "1" { ServerInviteLedger.shared.forget() }
        }
    }
}
#endif
