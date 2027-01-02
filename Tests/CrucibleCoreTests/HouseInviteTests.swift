import Foundation
import Testing
@testable import CrucibleCore

@Suite("House invites", .serialized)
@MainActor
struct HouseInviteTests {
    private nonisolated static func urls(_ texts: [String]) -> [URL] { texts.compactMap(URL.init(string:)) }

    private nonisolated static func invite(_ addresses: String..., name: String = "Den") -> HouseInvite? {
        HouseInvite(kind: .jellyfin, id: "a1", name: name, addresses: urls(addresses))
    }

    private nonisolated static func connection(_ kind: ServerKind, id: String, at address: String) -> PlexConnection {
        PlexConnection(
            kind: kind, serverURI: URL(string: address)!, serverName: "Den", machineIdentifier: id, authToken: "t", plexTVToken: "", userID: "u1", clientIdentifier: "c",
            candidateURIs: []
        )
    }

    @Test(arguments: ["Den", "Ada & Grace's films = 100% + more #1", "映画館", "a?b/c"])
    func theLinkSaysWhatWasPutIn(name: String) throws {
        let invite = try #require(Self.invite("https://films.example.com/jellyfin", "http://192.168.1.20:8096", name: name))
        #expect(HouseInvite(url: invite.url) == invite)
        let button = try #require(URL(string: "crucible://join#" + (invite.url.fragment(percentEncoded: true) ?? "")))
        #expect(HouseInvite(url: button) == invite)
    }

    @Test func nothingOfTheServerReachesTheSite() throws {
        let link = try #require(Self.invite("https://films.example.com")).url.absoluteString
        #expect(link.hasPrefix("https://crucible.midgarcorp.cc/join#"))
        #expect(link.components(separatedBy: "#").count == 2)
    }

    @Test func onlyAddressesSomebodyElseCanUseGoOutTheFarthestReachingFirst() throws {
        let invite = try #require(Self.invite(
            "http://localhost:8096", "http://127.0.0.1:8096", "http://172.17.0.2:8096", "http://192.168.1.20:8096", "http://100.91.2.3:8096",
            "https://ada:secret@films.example.com/?api_key=secret#x", "https://films.example.com/?b=1", "ftp://films.example.com"
        ))
        #expect(invite.addresses.map(\.absoluteString) == ["https://films.example.com/", "http://100.91.2.3:8096", "http://192.168.1.20:8096"])
        #expect(!invite.isForHomeOnly && InviteCopy.note(invite) == nil)
        #expect(Self.invite("http://localhost:8096") == nil)
    }

    @Test func aServerAtHomeSaysWhoCanUseTheLink() throws {
        let invite = try #require(Self.invite("http://192.168.1.20:8096"))
        #expect(invite.isForHomeOnly)
        #expect(InviteCopy.note(invite)?.contains("192.168.1.20") == true)
    }

    @Test func aPlexServerIsNamedAndNothingElse() throws {
        let invite = try #require(HouseInvite(kind: .plex, id: "m1", name: "Den", addresses: Self.urls(["https://films.example.com"])))
        #expect(invite.addresses.isEmpty && !invite.isForHomeOnly && InviteCopy.note(invite) == InviteCopy.sharePlexFirst)
        #expect(HouseInvite(url: invite.url) == invite)
    }

    @Test(arguments: [
        "https://crucible.midgarcorp.cc/join", "https://crucible.midgarcorp.cc/join#", "https://crucible.midgarcorp.cc/join#k=kodi&n=Den&a=http://den",
        "https://crucible.midgarcorp.cc/join#k=jellyfin&n=Den", "https://crucible.midgarcorp.cc/join#k=jellyfin&n=Den&a=file:///etc",
        "https://elsewhere.example/join#k=plex&n=Den", "https://crucible.midgarcorp.cc/movie/1#k=plex&n=Den", "crucible://pair#k=plex&n=Den",
        "https://crucible.midgarcorp.cc/join?k=plex&n=Den",
    ])
    func whatIsNoInviteIsLeftAlone(text: String) throws {
        #expect(HouseInvite(url: try #require(URL(string: text))) == nil)
    }

    @Test func aNameInALinkStaysOneShortLine() throws {
        let url = try #require(URL(string: "crucible://join#k=plex&n=Den%0A%0AYour%20account%20ends%20" + String(repeating: "x", count: 200)))
        let name = try #require(HouseInvite(url: url)).name
        #expect(name.hasPrefix("Den Your account ends x") && name.count == 60)
    }

    @Test func aServerIsKnownAgainAndAnotherStandsBesideIt() throws {
        let invite = try #require(Self.invite("https://films.example.com"))
        let here = Self.connection(.jellyfin, id: "a1", at: "http://den:8096")
        let other = Self.connection(.jellyfin, id: "b2", at: "http://loft:8096")
        let guest = ServerMember(seat: .init(rawValue: 2), kind: .jellyfin, id: "a1", name: "Den", addresses: [], isGuest: true)
        #expect(invite.welcome(first: nil, beside: []) == .first)
        #expect(invite.welcome(first: here, beside: []) == .here)
        #expect(invite.welcome(first: other, beside: []) == .beside)
        #expect(invite.welcome(first: other, beside: [guest]) == .beside)
    }

    @Test func everyServerOfTheViewerButAGuestAndSomebodyElsesPlexIsOffered() {
        let member = { (id: String, kind: ServerKind, isGuest: Bool) in
            ServerMember(seat: .init(rawValue: 2), kind: kind, id: id, name: id, addresses: Self.urls(["https://\(id).example.com"]), isGuest: isGuest)
        }
        ServerOwnership.setForTesting(true, machineIdentifier: "invite-mine")
        ServerOwnership.setForTesting(false, machineIdentifier: "invite-theirs")
        let offered = HouseInvite.offered(
            first: Self.connection(.jellyfin, id: "a1", at: "https://films.example.com"),
            beside: [member("invite-mine", .plex, false), member("invite-theirs", .plex, false), member("guest", .emby, true), member("loft", .emby, false)]
        )
        #expect(offered.map(\.id) == ["a1", "invite-mine", "loft"])
    }

    @Test func nobodyElseAtTheAddressIsTakenForTheServer() async {
        let greeting = { @Sendable (id: String) in ServerDoor(server: ServerGreeting(kind: .jellyfin, id: id, name: "Den", version: "12"), address: URL(string: "http://den")!) { _ in (Data("[]".utf8), 200) } }
        let model = { (id: String) in
            ServerSignInModel(
                known: Self.urls(["http://192.168.1.20:8096"]), id: "a1", search: { AsyncStream { $0.finish() } }, find: { _ in .open(greeting(id)) }, onSignedIn: { _ in }
            )
        }
        for (id, opens) in [("a1", true), ("b2", false)] {
            let model = model(id)
            model.start()
            for _ in 0..<200 where model.isBusy { try? await Task.sleep(for: .milliseconds(5)) }
            if case .viewer = model.step { #expect(opens) } else { #expect(!opens && model.message?.contains("192.168.1.20") == true) }
            model.stop()
        }
    }
}
