@testable import CrucibleCore
import Foundation
import Testing
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@Suite("Ways to read an address")
struct ServerWaysTests {
    private func urls(_ text: String) -> [String] { ServerWays.of(text).map(\.url.absoluteString) }

    @Test func aNameIsTriedBehindACertificateFirstAndOnItsOwnPortsAfter() {
        #expect(urls("media.example.com") == [
            "https://media.example.com", "http://media.example.com", "http://media.example.com:8096", "https://media.example.com:8920",
            "https://media.example.com:32400", "http://media.example.com:32400",
        ])
    }

    @Test func aPortOrASchemeIsTakenAtItsWord() {
        #expect(urls("192.168.1.20:8097") == ["https://192.168.1.20:8097", "http://192.168.1.20:8097"])
        #expect(urls("http://192.168.1.20:8096") == ["http://192.168.1.20:8096"])
        #expect(urls("https://media.example.com/") == ["https://media.example.com", "https://media.example.com:8920", "https://media.example.com:32400"])
    }

    @Test func aFolderBehindAProxyIsKept() {
        #expect(urls("https://example.com:443/jellyfin/") == ["https://example.com:443/jellyfin"])
        #expect(ServerWays.of("example.com/jellyfin").first?.kinds == [.jellyfin, .plex])
    }

    @Test(arguments: ["", "  ", "two words", "ftp://example.com", "http://", "300.1.1.1", "1.2.3", "a..b", "-a.com", "me@example.com", "host:99999"])
    func whatIsNoAddressHasNoWay(_ text: String) {
        #expect(ServerWays.of(text).isEmpty)
    }
}

@Suite("Who a server says it is")
struct ServerGreetingTests {
    @Test func jellyfinNamesItselfAndEmbyDoesNot() {
        let jellyfin = ServerGreeting(Data(#"{"ServerName":"Den","Version":"12.4.0","ProductName":"Jellyfin Server","Id":"a1"}"#.utf8), asked: .jellyfin)
        #expect(jellyfin == ServerGreeting(kind: .jellyfin, id: "a1", name: "Den", version: "12.4.0"))
        let unnamed = ServerGreeting(Data(#"{"ServerName":"5fe7e2305641","ProductName":"Jellyfin Server","Id":"a1"}"#.utf8), asked: .jellyfin)
        #expect(unnamed?.name == "Jellyfin", "a container's id is no name")
        let emby = ServerGreeting(Data(#"{"ServerName":"Den","Version":"4.9.1.0","Id":"b2"}"#.utf8), asked: .jellyfin)
        #expect(emby?.kind == .emby)
    }

    @Test func aPageThatIsNoServerSaysNothing() {
        #expect(ServerGreeting(Data("<html></html>".utf8), asked: .jellyfin) == nil)
        #expect(ServerGreeting(Data("{}".utf8), asked: .plex) == nil)
    }

    @Test func plexTellsItsMachine() {
        let plex = ServerGreeting(Data(#"{"MediaContainer":{"machineIdentifier":"m","version":"1.43"}}"#.utf8), asked: .plex)
        #expect(plex == ServerGreeting(kind: .plex, id: "m", name: nil, version: "1.43"))
    }
}

@Suite("A server's door")
struct ServerDoorTests {
    private static let address = URL(string: "http://den:8096")!

    private func door(_ kind: ServerKind = .jellyfin, _ answer: @escaping @Sendable (URLRequest) -> (String, Int)) -> ServerDoor {
        ServerDoor(server: ServerGreeting(kind: kind, id: "a1", name: "Den", version: nil), address: Self.address) { request in
            let (text, status) = answer(request)
            return (Data(text.utf8), status)
        }
    }

    private static let entry = #"{"User":{"Id":"u1","Name":"Ada","HasPassword":true,"Policy":{"IsAdministrator":true}},"AccessToken":"t"}"#

    @Test func aPasswordOpensIt() async throws {
        let door = door { request in
            let body = request.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: String]
            guard request.value(forHTTPHeaderField: "Authorization")?.contains("Token") == false, body?["Username"] == "Ada", body?["Pw"] == "p" else { return ("", 401) }
            return (Self.entry, 200)
        }
        let pass = try await door.enter(name: "Ada", password: "p")
        #expect(pass.account == JellyfinAccount(id: "u1", name: "Ada", isOwner: true))
        #expect(pass.token == "t" && pass.name == "Den")
        await #expect(throws: ServerDoor.Refusal.wrongPassword) { try await door.enter(name: "Ada", password: "q") }
    }

    @Test(arguments: [(403, ServerDoor.Refusal.notAllowed), (503, .unreachable)])
    func eachRefusalIsToldApart(status: Int, refusal: ServerDoor.Refusal) async {
        let door = door { _ in ("", status) }
        await #expect(throws: refusal) { try await door.enter(name: "Ada", password: "p") }
    }

    @Test func aCodeApprovedElsewhereOpensIt() async {
        let asked = #"{"Secret":"s","Code":"123456","Authenticated":false}"#
        let door = door { request in
            switch request.url?.path {
            case "/QuickConnect/Enabled": ("true", 200)
            case "/QuickConnect/Initiate": (asked, 200)
            case "/QuickConnect/Connect": (asked.replacingOccurrences(of: "false", with: "true"), 200)
            default: (Self.entry, 200)
            }
        }
        var heard: [ServerDoor.Code] = []
        for await code in door.code() { heard.append(code) }
        #expect(heard.first == .waiting("123456"))
        guard case .approved(let pass) = heard.last else { Issue.record("not approved: \(heard)"); return }
        #expect(pass.account.name == "Ada")
    }

    @Test func aCodeNobodyKnowsAnyMoreHasExpired() async {
        let door = door { request in
            switch request.url?.path {
            case "/QuickConnect/Enabled": ("true", 200)
            case "/QuickConnect/Initiate": (#"{"Secret":"s","Code":"1","Authenticated":false}"#, 200)
            default: ("", 404)
            }
        }
        var last: ServerDoor.Code?
        for await code in door.code() { last = code }
        #expect(last == .expired)
    }

    @Test(arguments: [(ServerKind.jellyfin, "false"), (.emby, "true")])
    func aServerWithoutCodesOffersNone(kind: ServerKind, enabled: String) async {
        let door = door(kind) { _ in (enabled, 200) }
        for await code in door.code() { Issue.record("said \(code)") }
    }

    @Test func theAccountsItShowsAreRead() async {
        let door = door { _ in (#"[{"Name":"Ada","Id":"u1","HasPassword":false,"PrimaryImageTag":"p"},{"Name":"Bo","Id":"u2","HasPassword":true}]"#, 200) }
        let accounts = await door.accounts()
        #expect(accounts.map(\.name) == ["Ada", "Bo"] && accounts.map(\.hasPassword) == [false, true])
        #expect(accounts[0].picture(on: .jellyfin, at: Self.address)?.absoluteString == "http://den:8096/UserImage?tag=p&userId=u1")
        #expect(accounts[1].picture(on: .jellyfin, at: Self.address) == nil)
    }
}

@Suite("Servers at home")
struct LocalServerSearchTests {
    @Test func whatAServerSaysOfItselfComesFirst() {
        let server = LocalServerSearch.server(#"{"Address":"http://10.0.0.5:8097","Id":"a1","Name":"Den","EndpointAddress":null}"#, from: "10.0.0.6")
        #expect(server == NearbyServer(id: "a1", name: "Den", addresses: ["http://10.0.0.5:8097", "http://10.0.0.6:8097"].compactMap(URL.init(string:))))
    }

    @Test func anAddressInsideAContainerIsNotBelieved() {
        let server = LocalServerSearch.server(#"{"Address":"http://172.18.0.2:8096","Id":"a1","Name":"Den"}"#, from: "10.0.0.6")
        #expect(server?.addresses.map(\.absoluteString) == ["http://10.0.0.6:8096"])
    }

    @Test(arguments: ["", "hello", "{}", #"{"Id":""}"#])
    func whatIsNoServerIsNotListed(_ answer: String) {
        #expect(LocalServerSearch.server(answer, from: "10.0.0.6") == nil)
    }

    @Test func aHomeIsTheAddressesAroundThisOne() {
        let hosts = LocalSocket.around(0xC0A8_01C5)
        #expect(hosts.count == 254 && hosts.first == "192.168.1.1" && hosts.last == "192.168.1.254")
        #expect(LocalSocket.around(0xAC12_0001).isEmpty)
    }
}

@MainActor
@Suite("Signing in to a server")
struct ServerSignInModelTests {
    private nonisolated static let entry = #"{"User":{"Id":"u1","Name":"Ada"},"AccessToken":"t"}"#

    private nonisolated static func door(_ status: Int = 200) -> ServerDoor {
        ServerDoor(server: ServerGreeting(kind: .emby, id: "a1", name: "Den", version: nil), address: URL(string: "http://den:8096")!) { request in
            request.url?.path == "/Users/Public" ? (Data(#"[{"Id":"u1","Name":"Ada"}]"#.utf8), 200) : (Data(entry.utf8), status)
        }
    }

    private func until(_ model: ServerSignInModel, _ holds: @escaping @MainActor () -> Bool) async {
        for _ in 0..<200 where !holds() { try? await Task.sleep(for: .milliseconds(5)) }
    }

    @Test func fromAServerAtHomeToTheLibrary() async throws {
        var passes: [ServerPass] = []
        let home = NearbyServer(id: "a1", name: "Den", addresses: ["http://gone:1", "http://den:8096"].compactMap(URL.init(string:)))
        let model = ServerSignInModel(
            search: { AsyncStream { $0.yield(home); $0.finish() } },
            find: { $0.contains("den") ? .open(Self.door()) : .nobody },
            onSignedIn: { passes.append($0) }
        )
        model.start()
        await until(model) { !model.nearby.isEmpty }
        model.open(try #require(model.nearby.first))
        await until(model) { !model.isBusy }
        guard case .viewer(let door, let accounts) = model.step else { Issue.record("still at the servers: \(model.message ?? "")"); return }
        #expect(door.name == "Den" && accounts.map(\.name) == ["Ada"])
        model.signIn(name: " Ada ", password: "p")
        await until(model) { !passes.isEmpty }
        #expect(passes.map(\.account.id) == ["u1"])
    }

    @Test func aRefusalIsSaidAndCanBeTriedAgain() async {
        let model = ServerSignInModel(search: { AsyncStream { $0.finish() } }, find: { _ in .open(Self.door(401)) }, onSignedIn: { _ in Issue.record("let in") })
        model.open("den")
        await until(model) { !model.isBusy }
        model.signIn(name: "Ada", password: "wrong")
        await until(model) { !model.isBusy }
        #expect(model.message == "The name or the password is wrong.")
        model.back()
        guard case .server = model.step else { Issue.record("not back"); return }
        #expect(model.message == nil && model.code == nil)
    }

    @Test(arguments: [("plex", "That's a Plex server. Go back and sign in with Plex."), ("x", "No Jellyfin or Emby server answered at x. Check the address and that the server is on.")])
    func whoIsNotThereIsSaid(address: String, message: String) async {
        let model = ServerSignInModel(
            search: { AsyncStream { $0.finish() } }, find: { $0 == "plex" ? .plex(URL(string: "http://plex")!) : .nobody }, onSignedIn: { _ in }
        )
        model.open(address)
        await until(model) { !model.isBusy }
        #expect(model.message == message)
    }
}

@Suite("Server list", .serialized)
@MainActor
struct ServerListTests {
    private let roster: ServerRoster

    init() {
        let suite = "list-\(UUID().uuidString)"
        roster = ServerRoster { UserDefaults(suiteName: suite)! }
    }

    private nonisolated static let home = PlexConnection(
        serverURI: URL(string: "http://a:32400")!, serverName: "Den", machineIdentifier: "den", authToken: "t", plexTVToken: "t",
        clientIdentifier: "c", candidateURIs: []
    )

    private func model(answering: Set<String>) -> ServerListModel {
        var environment = ServerListModel.Environment()
        environment.first = { Self.home }
        environment.roster = roster
        environment.find = { answering.contains($0.id) ? $0.addresses.first : nil }
        return ServerListModel(environment: environment)
    }

    @Test func everyServerIsListedWithTheStateItIsInAndOnlyAJoinedOneMayLeave() async {
        roster.join(kind: .jellyfin, id: "attic", name: "Attic", addresses: [URL(string: "http://b:8096")!], userID: "u", token: "t")
        let list = model(answering: ["den"])
        #expect(list.rows.map(\.name) == ["Den", "Attic"])
        #expect(list.rows.map(\.tone) == [.neutral, .neutral])
        await started(list) { list.rows.allSatisfy { $0.tone != .neutral } }
        #expect(list.rows.map(\.tone) == [.ok, .failure])
        #expect(list.rows.map(\.canLeave) == [false, true])
        #expect(list.rows[1].detail.hasPrefix("Jellyfin"))
    }

    /// Starts the list and waits until `isThere` holds after one of its changes.
    private func started(_ list: ServerListModel, until isThere: @escaping @MainActor () -> Bool) async {
        await withCheckedContinuation { done in
            list.onChange = {
                guard isThere() else { return }
                list.onChange = nil
                done.resume()
            }
            list.start()
        }
    }

    #if DEBUG
    @Test func aListOnScreenHearsThatTheServerTurnedOutToBeTheViewers() async {
        let mine = "door-\(UUID().uuidString)"
        let list = model(answering: ["den"])
        await started(list) { list.rows.allSatisfy { $0.tone != .neutral } }
        await withCheckedContinuation { done in
            list.onChange = {
                guard ServerOwnership.isOwner(machineIdentifier: mine) else { return }
                list.onChange = nil
                done.resume()
            }
            ServerOwnership.setForTesting(true, machineIdentifier: mine)
        }
        list.stop()
    }
    #endif

    @Test func aGuestIsListedAsOneUntilItIsKept() {
        roster.join(kind: .emby, id: "shed", name: "Shed", addresses: [URL(string: "http://c:8096")!], userID: "u", token: "t", asGuest: true)
        let list = model(answering: [])
        #expect(list.rows.map(\.isGuest) == [false, true] && list.rows[1].detail == "Emby · Only for Move House")
        roster.join(kind: .emby, id: "shed", name: "Shed", addresses: [URL(string: "http://c:8096")!], userID: "u", token: "t2", asGuest: true)
        var changed = 0
        list.onRoster = { changed += 1 }
        list.keep("shed")
        #expect(list.rows.map(\.isGuest) == [false, false] && changed == 1)
        roster.join(kind: .emby, id: "shed", name: "Shed", addresses: [URL(string: "http://c:8096")!], userID: "u", token: "t3", asGuest: true)
        #expect(roster.members.map(\.isGuest) == [false], "a server that stays is never made a guest again")
        roster.clear()
    }

    @Test func aServerThatLeavesIsGoneWithItsProof() throws {
        let member = try #require(roster.join(kind: .plex, id: "attic", name: "Attic", addresses: [URL(string: "http://b:32400")!], userID: nil, token: "t"))
        let list = model(answering: [])
        var left = 0
        list.onRoster = { left += 1 }
        list.leave("den")
        #expect(left == 0, "the first server never leaves from under the others")
        list.leave("attic")
        #expect(left == 1)
        #expect(list.rows.map(\.name) == ["Den"])
        #expect(roster.token(of: member) == nil)
    }
}
