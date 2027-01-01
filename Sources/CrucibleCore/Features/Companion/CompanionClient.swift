#if canImport(CryptoKit)
import CryptoKit
#else
import Crypto
#endif
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
#if canImport(os)
import os
#endif

/// A paired Crucible Server, as this device keeps it in the Keychain: the token it was given and the fingerprint of
/// the certificate it pinned.
package struct CompanionServer: Codable, Equatable, Sendable {
    package var name: String
    package var hosts: [String]
    package var fingerprint: String
    package var token: String
    package var deviceID: String
    package var plexMachineIdentifier: String?
}

/// What a Crucible Server says about its model: its name, whether it answers right now, and the host it is at when
/// the owner chose a hosted service outside their own network. A server from before hosted models says no host.
package struct CompanionBrain: Decodable, Equatable, Sendable {
    package var model: String?
    package var reachable: Bool
    package var outside: String?

    package init(model: String?, reachable: Bool, outside: String? = nil) {
        self.model = model
        self.reachable = reachable
        self.outside = outside
    }
}

/// Where the pairing is kept, one per device, tied to the Plex server it was made for.
package enum CompanionStore {
    private static let key = "crucible_server"

    package static func load() -> CompanionServer? {
        guard let json = KeychainHelper.load(key: key) else { return nil }
        return try? JSONDecoder().decode(CompanionServer.self, from: Data(json.utf8))
    }

    /// Whether a Crucible Server has anything to do here: it works beside a Plex server.
    package static var isOffered: Bool { ServerKind.ofFirst == .plex }

    /// The pairing, when it belongs to the Plex server Crucible is connected to.
    package static func current(machineIdentifier: String? = ServerBootstrap.plexConnection?.machineIdentifier) -> CompanionServer? {
        guard let server = load() else { return nil }
        guard let paired = server.plexMachineIdentifier, let machineIdentifier else { return server }
        return paired == machineIdentifier ? server : nil
    }

    package static func save(_ server: CompanionServer) {
        guard let data = try? JSONEncoder().encode(server), let json = String(data: data, encoding: .utf8) else { return }
        KeychainHelper.save(key: key, value: json)
        NotificationCenter.default.post(name: .companionChanged, object: nil)
    }

    package static func forget() {
        KeychainHelper.delete(key: key)
        NotificationCenter.default.post(name: .companionChanged, object: nil)
    }
}

extension Notification.Name {
    /// Posted when this device pairs with a Crucible Server or forgets one, so screens showing the pairing show the new one.
    package static let companionChanged = Notification.Name("crucible.companionChanged")
}

/// Why talking to Crucible Server failed, in words a person can act on.
package enum CompanionError: Error, Equatable, Sendable {
    case unreachable
    case wrongServer
    case codeRefused
    case notPaired
    case noModel
    case busy
    case otherPlexServer
    case pairingUnconfirmed
    case notNearby
    case ownerNeeded
    case refused(String)
    case failed(String)

    /// How much an error says about why pairing failed, so trying several addresses reports the most telling one.
    var weight: Int {
        switch self {
        case .unreachable: 0
        case .wrongServer: 1
        default: 2
        }
    }

    package var message: String {
        switch self {
        case .unreachable: String(localized: "Crucible Server isn't answering. Check that the computer with Plex is on and on this network or your tailnet.", comment: "Crucible Server error")
        case .wrongServer: String(localized: "Another computer answered at that address, so Crucible didn't pair with it.", comment: "Crucible Server error when the certificate or proof does not match")
        case .codeRefused: String(localized: "That pairing code is wrong or has expired. Run crucible-server pair for a new one.", comment: "Crucible Server error")
        case .notPaired: String(localized: "This device isn't paired with Crucible Server any more. Pair it again.", comment: "Crucible Server error")
        case .noModel: String(localized: "Crucible Server has no model set up yet.", comment: "Crucible Server error")
        case .busy: String(localized: "Crucible Server is still writing your last request.", comment: "Crucible Server error")
        case .otherPlexServer: String(localized: "That Crucible Server runs beside a different Plex server than the one Crucible is using.", comment: "Crucible Server error when the server belongs to another Plex server")
        case .pairingUnconfirmed: String(localized: "Crucible Server may have paired this device without answering. Run crucible-server devices on the computer with Plex, unpair any extra entry, then pair again with a new code.", comment: "Crucible Server error when the last pairing step got no answer")
        case .notNearby: String(localized: "Crucible Server isn't at an address on your home network or tailnet, so an Apple TV can't pair through this iPhone. Enter a code from crucible-server pair on the Apple TV instead.", comment: "Crucible Server error when an iPhone cannot hand a pairing to a nearby Apple TV")
        case .ownerNeeded: String(localized: "Crucible Server on that computer isn't signed in to Plex yet. Scan its code with the iPhone or iPad of the Plex server's owner, or use the browser code it shows.", comment: "Crucible Server error when a device that is not the Plex server owner's scans the code of a server nobody has signed in yet")
        case .refused(let message), .failed(let message): message
        }
    }
}

/// Accepts the server's self-made certificate only by its SHA-256 fingerprint: the one pinned at pairing, or, while
/// pairing, the first one this connection sees, recorded so the HMAC proofs are bound to it and every later request of
/// the pairing goes to the same certificate.
private final class FingerprintTrust: NSObject, URLSessionDelegate, Sendable {
    let expected: String?
    private let seen = OSAllocatedUnfairLock<String?>(initialState: nil)
    private let rejection = OSAllocatedUnfairLock(initialState: false)

    init(expected: String?) {
        self.expected = expected
    }

    var fingerprint: String? { seen.withLock { $0 } }

    /// Whether a certificate other than the pinned or first one answered.
    var rejected: Bool { rejection.withLock { $0 } }

    /// Whether a leaf certificate with this SHA-256 fingerprint (lowercase hex) may answer: the pinned one, or the first
    /// one this connection meets while pairing.
    func accept(fingerprint: String) -> Bool {
        let first = seen.withLock { seen in
            if seen == nil { seen = fingerprint }
            return seen
        }
        guard (expected ?? first) == fingerprint else {
            rejection.withLock { $0 = true }
            return false
        }
        return true
    }

    #if canImport(Security)
    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge) async -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else { return (.cancelAuthenticationChallenge, nil) }
        let fingerprint = SHA256.hash(data: SecCertificateCopyData(leaf) as Data).map { String(format: "%02x", $0) }.joined()
        guard accept(fingerprint: fingerprint) else { return (.cancelAuthenticationChallenge, nil) }
        return (.useCredential, URLCredential(trust: trust))
    }
    #endif
}

/// Sends one HTTPS request to a server with a self-made certificate, accepting it only when `verify` approves the leaf's
/// SHA-256 fingerprint (lowercase hex). Apple platforms answer URLSession's trust challenge instead; a Linux client installs
/// one of these, because swift-corelibs-foundation cannot inspect a server's certificate.
package protocol FingerprintPinnedTransport: Sendable {
    func send(_ request: URLRequest, timeout: TimeInterval, verify: @escaping @Sendable (String) -> Bool) async throws -> (Data, URLResponse)
}

package enum CompanionTransport {
    private static let installed = OSAllocatedUnfairLock<(any FingerprintPinnedTransport)?>(initialState: nil)

    package static func install(_ transport: any FingerprintPinnedTransport) {
        installed.withLock { $0 = transport }
    }

    static var current: (any FingerprintPinnedTransport)? {
        installed.withLock { $0 }
    }
}

private struct ErrorBody: Decodable {
    struct Detail: Decodable {
        let code: String
        let message: String
    }

    let error: Detail
}

/// One HTTPS session to one host of the server.
private struct Connection {
    let base: URL
    let session: URLSession
    let trust: FingerprintTrust
    let timeout: TimeInterval

    init?(host: String, expected: String?, timeout: TimeInterval) {
        guard let base = URL(string: "https://\(host)/crucible/v1/") else { return nil }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        #if canImport(Darwin)
        configuration.waitsForConnectivity = false
        #endif
        let trust = FingerprintTrust(expected: expected)
        self.base = base
        self.trust = trust
        self.timeout = timeout
        session = URLSession(configuration: configuration, delegate: trust, delegateQueue: nil)
    }

    /// The request through URLSession's trust challenge, or on Linux through the installed pinned transport.
    func fetch(_ request: URLRequest) async throws -> (Data, URLResponse) {
        #if canImport(Security)
        return try await session.data(for: request)
        #else
        guard let transport = CompanionTransport.current else { throw URLError(.secureConnectionFailed) }
        return try await transport.send(request, timeout: timeout, verify: { [trust] in trust.accept(fingerprint: $0) })
        #endif
    }

    /// `Answer` as `Data` is the body itself, for an answer that is a file.
    func send<Body: Encodable, Answer: Decodable>(_ method: String, _ path: String, body: Body?, headers: [String: String] = [:]) async throws(CompanionError) -> Answer {
        var request = URLRequest(url: URL(string: path, relativeTo: base)?.absoluteURL ?? base)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Bundle.main.preferredLocalizations.first ?? "en", forHTTPHeaderField: "Accept-Language")
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if let body { request.httpBody = try? JSONEncoder().encode(body) }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await fetch(request)
        } catch {
            throw trust.rejected ? .wrongServer : .unreachable
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let detail = try? JSONDecoder().decode(ErrorBody.self, from: data).error
            switch (status, detail?.code) {
            case (_, "pairing_refused"): throw .codeRefused
            case (_, "not_owner"): throw .ownerNeeded
            case (_, "no_plex_token"), (_, "too_many_pairings"): throw .refused(detail?.message ?? HTTPURLResponse.localizedString(forStatusCode: status))
            case (401, _): throw .notPaired
            case (503, "no_model"): throw .noModel
            case (429, _): throw .busy
            default: throw .refused(detail?.message ?? HTTPURLResponse.localizedString(forStatusCode: status))
            }
        }
        if let file = data as? Answer { return file }
        do {
            return try JSONDecoder().decode(Answer.self, from: data)
        } catch {
            throw .failed(String(localized: "Crucible Server sent an answer this version of Crucible doesn't understand. Update both.", comment: "Crucible Server error"))
        }
    }
}

private struct Nothing: Codable {}

private extension Connection {
    /// A request whose success carries no body, such as `202 Accepted`.
    func sendExpectingNothing(_ method: String, _ path: String, headers: [String: String]) async throws(CompanionError) {
        var request = URLRequest(url: URL(string: path, relativeTo: base)?.absoluteURL ?? base)
        request.httpMethod = method
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        let data: Data, response: URLResponse
        do {
            (data, response) = try await fetch(request)
        } catch {
            throw trust.rejected ? .wrongServer : .unreachable
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let detail = try? JSONDecoder().decode(ErrorBody.self, from: data).error
            throw status == 401 ? .notPaired : .refused(detail?.message ?? HTTPURLResponse.localizedString(forStatusCode: status))
        }
    }
}

/// One skippable stretch the server reports, in milliseconds.
package struct CompanionSegment: Decodable, Sendable, Equatable {
    package let kind: String
    package let startMs: Int
    package let endMs: Int
    package let source: String
}

struct CompanionSegments: Decodable, Sendable {
    let segments: [CompanionSegment]
}

/// What `/hello` says about the server.
package struct CompanionHello: Decodable, Equatable, Sendable {
    package let protocolVersion: Int
    package let name: String
    package let version: String
    package let fingerprint: String
    package let brain: Bool
    package let plexMachineIdentifier: String?
    /// Whether the server can research sports files; a server from before Sports Research says nothing.
    package let sports: Bool?
    /// Whether the server makes subtitles on demand; a server from before 0.14.0 says nothing.
    package var subtitles: Bool? = nil
    /// Whether the server keeps a person's choices for all of their devices; a server from before 0.15.0 says nothing.
    package var choices: Bool? = nil
    /// Whether the server finds titles from a description; a server from before 0.17.0 says nothing.
    package var find: Bool? = nil
    /// Whether the server cuts montages; a server from before 0.18.0 says nothing.
    package var montage: Bool? = nil
    /// Where the server answers now, as `host:port` on its home network and tailnet; a server from before 0.6.4 says
    /// nothing.
    package let addresses: [String]?
    /// True while `crucible-server setup` waits to learn whose Plex server it runs beside: the owner's device signs
    /// it in by pairing. A server that is set up, or from before 0.12.0, says nothing.
    package let awaitingOwner: Bool?

    enum CodingKeys: String, CodingKey {
        case protocolVersion = "protocol", name, version, fingerprint, brain, plexMachineIdentifier, sports, choices, find, montage, addresses, awaitingOwner
    }
}

/// What the owner's device may tell a Crucible Server that is not signed in to Plex yet: their Plex token, and the
/// one computer it may go to, the one their Plex server runs on.
package struct CompanionOwner: Sendable {
    package let plexToken: String
    package let host: String

    package init(plexToken: String, host: String) {
        self.plexToken = plexToken
        self.host = host
    }
}

/// Which of a server's hosts answered last, by the server's certificate fingerprint, so the next request goes there
/// first instead of waiting out a host that only answers at home.
private enum CompanionRoutes {
    private static let answered = OSAllocatedUnfairLock<[String: String]>(initialState: [:])

    static func remembered(for fingerprint: String) -> String? {
        answered.withLock { $0[fingerprint] }
    }

    static func remember(_ host: String, for fingerprint: String) {
        answered.withLock { $0[fingerprint] = host }
    }

    static func forget(_ fingerprint: String) {
        answered.withLock { $0[fingerprint] = nil }
    }
}

/// Pairing this device with a Crucible Server from an invite.
package enum CompanionPairing {
    private struct Begin: Encodable {
        let id: String
        let deviceNonce: String
    }

    private struct Began: Decodable {
        let serverNonce: String
        let proof: String
    }

    private struct Finish: Encodable {
        let id: String
        let proof: String
        let name: String
        let platform: String
    }

    private struct Finished: Decodable {
        let deviceId: String
        let token: String
        let name: String
    }

    /// Tries each of the invite's hosts until one answers, checks that the server says it runs beside this Plex server
    /// and proves it saw the same secret over the certificate this device sees, proves it back, and returns the pairing
    /// to keep. Pass `plexToken` only for a secret another device handed on, which the server admits by its owner's
    /// policy; a secret from the owner's terminal needs no Plex token, so a link that names someone else's computer
    /// never receives one while pairing. The one exception is a server that says it is not signed in to Plex yet:
    /// `owner`, passed only on the owner's device, lets it learn who they are, after it proved it saw the secret and
    /// only at the computer the owner's Plex server runs on. The pairing is returned once the set-up server answers
    /// in its place.
    package static func pair(_ invite: CompanionInvite, deviceName: String, platform: String, machineIdentifier: String?, plexToken: String? = nil, owner: CompanionOwner? = nil) async throws(CompanionError) -> CompanionServer {
        var failure = CompanionError.unreachable
        for host in invite.hosts {
            guard let connection = Connection(host: host, expected: invite.fingerprint, timeout: 8) else { continue }
            defer { connection.session.invalidateAndCancel() }
            do throws(CompanionError) {
                let hello: CompanionHello = try await connection.send("GET", "hello", body: Nothing?.none)
                guard let seen = connection.trust.fingerprint else { throw CompanionError.wrongServer }
                if let machineIdentifier, hello.plexMachineIdentifier != machineIdentifier {
                    throw CompanionError.otherPlexServer
                }
                var plexToken = plexToken
                if hello.awaitingOwner == true {
                    guard let owner, sameComputer(host, owner.host) else { throw CompanionError.ownerNeeded }
                    plexToken = owner.plexToken
                }
                let finished = try await exchange(invite, on: connection, fingerprint: seen, deviceName: deviceName, platform: platform, plexToken: plexToken)
                if hello.awaitingOwner == true { await untilSetUp(at: host, fingerprint: seen) }
                let others: [String] = invite.hosts.filter { $0 != host }
                return CompanionServer(
                    name: finished.name,
                    hosts: [host] + others,
                    fingerprint: seen,
                    token: finished.token,
                    deviceID: finished.deviceId,
                    plexMachineIdentifier: machineIdentifier
                )
            } catch {
                if error == .codeRefused || error == .pairingUnconfirmed || error == .otherPlexServer { throw error }
                if error.weight > failure.weight { failure = error }
            }
        }
        throw failure
    }

    /// Whether two `host:port` addresses name one computer: the same address, whatever the port, with a plex.direct
    /// name read as the address it spells.
    package static func sameComputer(_ one: String, _ other: String) -> Bool {
        let (first, second) = (address(of: one), address(of: other))
        return !first.isEmpty && first == second
    }

    /// The bare address in a `host:port`: without the port and the brackets of an IPv6 address, in lower case, and for
    /// a plex.direct name (`192-168-1-20.<hash>.plex.direct`) the IPv4 address its first label spells.
    private static func address(of host: String) -> String {
        var bare = host.lowercased()
        if bare.hasPrefix("["), let end = bare.firstIndex(of: "]") {
            bare = String(bare[bare.index(after: bare.startIndex)..<end])
        } else if bare.filter({ $0 == ":" }).count == 1, let colon = bare.lastIndex(of: ":") {
            bare = String(bare[..<colon])
        }
        guard bare.hasSuffix(".plex.direct"), let label = bare.split(separator: ".").first else { return bare }
        let spelled = label.split(separator: "-")
        return spelled.count == 4 && spelled.allSatisfy({ UInt8($0) != nil }) ? spelled.joined(separator: ".") : bare
    }

    /// Waits, for at most a minute, until the server `setup` starts answers where its first-scan listener did, so the
    /// pairing is handed back when it can be used.
    private static func untilSetUp(at host: String, fingerprint: String) async {
        let deadline = Date().addingTimeInterval(60)
        while Date() < deadline, !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            guard let connection = Connection(host: host, expected: fingerprint, timeout: 3) else { return }
            defer { connection.session.invalidateAndCancel() }
            let hello: CompanionHello? = try? await connection.send("GET", "hello", body: Nothing?.none)
            if let hello, hello.awaitingOwner != true { return }
        }
    }

    /// The two proofs over `connection`. When the last step goes unanswered, or its answer cannot be read, the server
    /// is asked once more: a secret it still holds means the step never landed, so the exchange simply runs again; a
    /// secret it no longer knows may have paired this device, which is reported rather than retried as a wrong code.
    private static func exchange(_ invite: CompanionInvite, on connection: Connection, fingerprint: String, deviceName: String, platform: String, plexToken: String?) async throws(CompanionError) -> Finished {
        var unanswered = false
        while true {
            let deviceNonce = (0..<16).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
            let began: Began
            do throws(CompanionError) {
                began = try await connection.send("POST", "pair", body: Begin(id: invite.secretID, deviceNonce: deviceNonce))
            } catch {
                throw unanswered ? .pairingUnconfirmed : error
            }
            let expected = CompanionProof.server(secret: invite.secret, fingerprint: fingerprint, deviceNonce: deviceNonce, serverNonce: began.serverNonce)
            guard CompanionProof.matches(expected, began.proof) else { throw .wrongServer }
            let proof = CompanionProof.device(secret: invite.secret, fingerprint: fingerprint, deviceNonce: deviceNonce, serverNonce: began.serverNonce)
            do throws(CompanionError) {
                return try await connection.send("POST", "pair/confirm", body: Finish(id: invite.secretID, proof: proof, name: deviceName, platform: platform),
                                                 headers: plexToken.map { ["Crucible-Plex-Token": $0] } ?? [:])
            } catch {
                guard Self.mayHavePaired(error) else { throw error }
                guard !unanswered else { throw .pairingUnconfirmed }
                unanswered = true
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// Whether a failed last step may have reached the server: it went unanswered, or its answer could not be read.
    private static func mayHavePaired(_ error: CompanionError) -> Bool {
        switch error {
        case .unreachable, .failed: true
        default: false
        }
    }

    /// Pairs with a secret this device made and showed (the Apple TV's QR code) once a paired device has handed it to the
    /// server, trying every two seconds until then. The server's proof stands in for a fingerprint: the real server
    /// learns the secret from the paired device over its pinned connection. Anyone else who saw the code and can answer
    /// at the Plex machine's address could prove it too, which is why the code is shown only while the Apple TV waits.
    package static func waitForHandOff(_ invite: CompanionInvite, deviceName: String, platform: String, machineIdentifier: String?, plexToken: String?, until deadline: Date) async throws(CompanionError) -> CompanionServer {
        var lastFailure = CompanionError.codeRefused
        while Date() < deadline, !Task.isCancelled {
            do throws(CompanionError) {
                return try await pair(invite, deviceName: deviceName, platform: platform, machineIdentifier: machineIdentifier, plexToken: plexToken)
            } catch {
                if error == .otherPlexServer || error == .pairingUnconfirmed { throw error }
                lastFailure = error
            }
            try? await Task.sleep(for: .seconds(2))
        }
        throw lastFailure
    }

    /// Whether a Crucible Server answers at `host` yet, and beside the Plex server with `machineIdentifier` when one is
    /// given. Nothing secret is sent: it reads the hello the server gives anyone, and trusts nothing it says until a
    /// pairing proves the server.
    package static func look(at host: String, machineIdentifier: String?) async -> CompanionHello? {
        guard let connection = Connection(host: host, expected: nil, timeout: 4) else { return nil }
        defer { connection.session.invalidateAndCancel() }
        let hello: CompanionHello
        do throws(CompanionError) {
            hello = try await connection.send("GET", "hello", body: Nothing?.none)
        } catch {
            return nil
        }
        if let machineIdentifier, hello.plexMachineIdentifier != machineIdentifier { return nil }
        return hello
    }

    /// Where Crucible Server listens when it runs beside Plex: the Plex server's own host (a plex.direct name resolves
    /// to the same address) at the companion's port. The certificate is pinned, so the name it is reached by never matters.
    package static func hostBesidePlex(_ plexURL: URL?) -> String? {
        guard let host = plexURL?.host(percentEncoded: false), !host.isEmpty else { return nil }
        return host.contains(":") ? "[\(host)]:\(CompanionInvite.defaultPort)" : "\(host):\(CompanionInvite.defaultPort)"
    }
}

/// A Previously On, as the server wrote it.
package struct CompanionRecap: Decodable, Equatable, Sendable {
    package let text: String
    package let basedOn: [String]
    package let grounded: Bool
    package let model: String
}

/// An answer to a question asked while watching.
package struct CompanionAnswer: Decodable, Equatable, Sendable {
    package let text: String
    package let grounded: Bool
}

/// Requests to the paired server, made as the person signed in to Plex on this device.
package struct CompanionClient: Sendable {
    package let server: CompanionServer
    package let plexToken: String

    package init(server: CompanionServer, plexToken: String) {
        self.server = server
        self.plexToken = plexToken
    }

    private var headers: [String: String] {
        ["Authorization": "Bearer \(server.token)", "Crucible-Plex-Token": plexToken]
    }

    private struct Started: Decodable {
        let id: String
    }

    private struct Collected<Result: Decodable & Sendable>: Decodable, Sendable {
        let status: String
        let result: Result?
        let message: String?
        var revision: Int? = nil
        var progress: SubtitleStep? = nil
    }

    private struct RecapRequest: Encodable {
        let finished: [String]
        let language: String?
    }

    private struct QuestionRequest: Encodable {
        let item: String
        let playheadMs: Int
        let finished: [String]
        let question: String
        let language: String?
    }

    /// Runs `work` against the host that answered last, or else the first of the server's hosts to answer when all are
    /// asked at once. Away from home a host on the home network never answers, and asking the hosts in turn waited out
    /// its whole timeout on every request before the tailnet was tried.
    private func onFirstHost<Answer: Sendable>(timeout: TimeInterval, _ work: (Connection) async throws(CompanionError) -> Answer) async throws(CompanionError) -> Answer {
        var failure = CompanionError.unreachable
        if let host = CompanionRoutes.remembered(for: server.fingerprint), server.hosts.contains(host) {
            do throws(CompanionError) {
                return try await run(on: host, timeout: timeout, work)
            } catch {
                if error.weight == 2 { throw error }
                failure = error
                CompanionRoutes.forget(server.fingerprint)
            }
        }
        let (answering, refused) = await Self.answering(server)
        guard let host = answering else { throw refused ? .wrongServer : failure }
        CompanionRoutes.remember(host, for: server.fingerprint)
        return try await run(on: host, timeout: timeout, work)
    }

    /// `work` over a connection to `host` that ends with it.
    private func run<Answer: Sendable>(on host: String, timeout: TimeInterval, _ work: (Connection) async throws(CompanionError) -> Answer) async throws(CompanionError) -> Answer {
        guard let connection = Connection(host: host, expected: server.fingerprint, timeout: timeout) else { throw .unreachable }
        defer { connection.session.invalidateAndCancel() }
        return try await work(connection)
    }

    /// How long a host has to answer `hello` when all of a server's hosts are asked at once: a tailnet relay and a phone
    /// network both answer well within it, and a host that does not exist from here never answers at all.
    private static let probeTimeout: TimeInterval = 6

    /// The first of the server's hosts to answer `hello` over the pinned certificate, all asked at once, and whether
    /// any answered with another certificate. The server's own list of where it answers now joins the pairing, so a
    /// tailnet or a new home address it gained since pairing is tried next time.
    private static func answering(_ server: CompanionServer) async -> (host: String?, refused: Bool) {
        await withTaskGroup(of: (String?, Bool, [String]).self) { group in
            for host in server.hosts {
                group.addTask {
                    guard let connection = Connection(host: host, expected: server.fingerprint, timeout: probeTimeout) else { return (nil, false, []) }
                    defer { connection.session.invalidateAndCancel() }
                    do throws(CompanionError) {
                        let hello: CompanionHello = try await connection.send("GET", "hello", body: Nothing?.none)
                        return (host, false, hello.addresses ?? [])
                    } catch {
                        return (nil, error == .wrongServer, [])
                    }
                }
            }
            var refused = false
            for await (host, wrong, addresses) in group {
                refused = refused || wrong
                if let host {
                    group.cancelAll()
                    learn(addresses, for: server)
                    return (host, false)
                }
            }
            return (nil, refused)
        }
    }

    /// Adds the home-network and tailnet addresses a server says it answers at to its kept pairing, after the ones it
    /// already had; an address outside those networks is never kept, so the token is never sent there.
    private static func learn(_ addresses: [String], for server: CompanionServer) {
        let new = addresses.filter { CompanionInvite.isHost($0) && CompanionInvite.isNearby($0) && !server.hosts.contains($0) }
        guard !new.isEmpty, var kept = CompanionStore.load(), kept.fingerprint == server.fingerprint else { return }
        kept.hosts += new.filter { !kept.hosts.contains($0) }
        CompanionStore.save(kept)
    }

    /// The model the server writes with, whether it answers right now, and where it is.
    package func brain() async throws(CompanionError) -> CompanionBrain {
        try await onFirstHost(timeout: 15) { connection throws(CompanionError) in
            try await connection.send("GET", "brain", body: Nothing?.none, headers: headers)
        }
    }

    private struct HandedCode: Encodable {
        let secret: String
    }

    private struct Opened: Decodable {
        let expiresIn: Int
    }

    /// Hands the server a secret another device made, so that device can pair by proving it knows it.
    package func addDevice(secret: Data) async throws(CompanionError) {
        let _: Opened = try await onFirstHost(timeout: 10) { connection throws(CompanionError) in
            try await connection.send("POST", "pair/code", body: HandedCode(secret: Base32.encode(secret)), headers: headers)
        }
    }

    /// An invite for a nearby device: a fresh secret handed to the server, with where the server answers on the home
    /// network or tailnet and the fingerprint this device pinned, so the other device pins the same certificate.
    package func inviteForNearbyDevice() async throws(CompanionError) -> CompanionInvite {
        let hosts = server.hosts.filter { CompanionInvite.isNearby($0) }
        guard !hosts.isEmpty else { throw .notNearby }
        let secret = CompanionInvite.newSecret()
        try await addDevice(secret: secret)
        return CompanionInvite(name: server.name, hosts: hosts, secret: secret, fingerprint: server.fingerprint)
    }

    /// Closes a pairing this device handed on, because the device it was for left before using it.
    package func withdraw(_ invite: CompanionInvite) async throws(CompanionError) {
        let _: Withdrawn = try await onFirstHost(timeout: 10) { connection throws(CompanionError) in
            try await connection.send("DELETE", "pair/code/\(invite.secretID)", body: Nothing?.none, headers: headers)
        }
    }

    private struct Withdrawn: Decodable {
        let withdrawn: Bool
    }

    /// The item's skippable stretches as the server sees them, its intro moved onto the picture's own edges.
    package func segments(ratingKey: String) async throws(CompanionError) -> [CompanionSegment] {
        let answer: CompanionSegments = try await onFirstHost(timeout: 20) { connection throws(CompanionError) in
            try await connection.send("GET", "segments/\(ratingKey)", body: Nothing?.none, headers: headers)
        }
        return answer.segments
    }

    private struct MontageAsk: Encodable {
        struct Scene: Encodable {
            let item: String
            let atMs: Int
        }

        let scenes: [Scene]
    }

    /// A silent MP4 of `scenes`, one after the other. The server cuts the ones it has not cut before, which takes a few
    /// seconds. A server from before 0.18.0 refuses.
    package func montage(_ scenes: [MontageScene]) async throws(CompanionError) -> Data {
        let body = MontageAsk(scenes: scenes.map { MontageAsk.Scene(item: $0.item, atMs: Int(($0.seconds * 1000).rounded())) })
        return try await ask("POST", "montage", body: body, timeout: 40)
    }

    private struct ArrivalsAsk: Encodable {
        let titles: [SeerrArrivalTitle]
    }

    private struct Arrivals: Decodable {
        let arrivals: [String: CompanionArrival]
    }

    /// How the downloads stand for requested titles, by their ids; a title no torrent brings is left out. A server without a
    /// torrent client, or from before 0.13.0, refuses.
    package func arrivals(for titles: [SeerrArrivalTitle]) async throws(CompanionError) -> [String: CompanionArrival] {
        let answer: Arrivals = try await onFirstHost(timeout: 10) { connection throws(CompanionError) in
            try await connection.send("POST", "arrivals", body: ArrivalsAsk(titles: titles), headers: headers)
        }
        return answer.arrivals
    }

    /// One request as this device and this person, for the features that keep their own.
    func ask<Body: Encodable & Sendable, Answer: Decodable & Sendable>(_ method: String, _ path: String, body: Body?, timeout: TimeInterval) async throws(CompanionError) -> Answer {
        try await onFirstHost(timeout: timeout) { connection throws(CompanionError) in
            try await connection.send(method, path, body: body, headers: headers)
        }
    }

    package func hello() async throws(CompanionError) -> CompanionHello {
        try await onFirstHost(timeout: 6) { connection throws(CompanionError) in
            try await connection.send("GET", "hello", body: Nothing?.none)
        }
    }

    /// A Previously On from the episodes `finished` lists (oldest first), waiting up to two minutes for it.
    package func recap(finished: [String]) async throws(CompanionError) -> CompanionRecap {
        let language = Bundle.main.preferredLocalizations.first
        return try await onFirstHost(timeout: 35) { connection throws(CompanionError) in
            let started: Started = try await connection.send("POST", "recaps", body: RecapRequest(finished: finished, language: language), headers: headers)
            return try await collect(connection, path: "recaps/\(started.id)")
        }
    }

    private struct SubtitlesRequest: Encodable {
        let item: String
        let language: String?
    }

    /// Subtitles for `item` in this device's language, made by the server from the video's own subtitles in another
    /// language or from its speech, written beside the video and chosen for this person; waits up to ten minutes, as a
    /// long film takes a few. `onStep` hears each step as the server reaches it; a server from before 0.19.0 names none.
    /// The server works on whether or not this device can hear it, so a connection lost on the way (the device slept,
    /// the Wi-Fi changed) is taken up again instead of failing.
    package func makeSubtitles(item: String, onStep: @Sendable @MainActor (SubtitleStep) -> Void) async throws(CompanionError) -> CompanionSubtitles {
        let request = SubtitlesRequest(item: item, language: Bundle.main.preferredLocalizations.first)
        let started: Started = try await ask("POST", "subtitles", body: request, timeout: 35)
        let deadline = ContinuousClock.now.advanced(by: .seconds(600))
        var revision = 0
        var losses = 0
        while ContinuousClock.now < deadline, !Task.isCancelled {
            let collected: Collected<CompanionSubtitles>
            do throws(CompanionError) {
                collected = try await ask("GET", "subtitles/\(started.id)?wait=25&after=\(revision)", body: Nothing?.none, timeout: 35)
            } catch {
                losses += 1
                guard error == .unreachable, losses < Self.lossesAllowed else { throw error }
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            losses = 0
            switch collected.status {
            case "ready":
                if let result = collected.result { return result }
            case "failed":
                throw .failed(collected.message ?? "")
            default:
                revision = collected.revision ?? revision
                if let step = collected.progress { await onStep(step) }
            }
        }
        throw Self.tookTooLong
    }

    /// How many times in a row the server may not answer before making subtitles is given up.
    private static let lossesAllowed = 6

    /// An answer about `item` from what has been seen up to `playheadMs`.
    package func ask(item: String, playheadMs: Int, finished: [String], question: String) async throws(CompanionError) -> CompanionAnswer {
        let language = Bundle.main.preferredLocalizations.first
        return try await onFirstHost(timeout: 35) { connection throws(CompanionError) in
            let body = QuestionRequest(item: item, playheadMs: playheadMs, finished: finished, question: question, language: language)
            let started: Started = try await connection.send("POST", "questions", body: body, headers: headers)
            return try await collect(connection, path: "questions/\(started.id)")
        }
    }

    /// Where Sports Research stands on the server.
    package func sports() async throws(CompanionError) -> SportsReport {
        try await onFirstHost(timeout: 30) { connection throws(CompanionError) in
            try await connection.send("GET", "sports", body: Nothing?.none, headers: headers)
        }
    }

    /// What the server has been doing and keeps; a server from before 0.9.0 answers 404.
    package func overview() async throws(CompanionError) -> CompanionOverview {
        try await onFirstHost(timeout: 10) { connection throws(CompanionError) in
            try await connection.send("GET", "overview", body: Nothing?.none, headers: headers)
        }
    }

    /// The devices paired with the server, oldest first.
    package func devices() async throws(CompanionError) -> [CompanionDevice] {
        let answer: CompanionDevices = try await onFirstHost(timeout: 10) { connection throws(CompanionError) in
            try await connection.send("GET", "devices", body: Nothing?.none, headers: headers)
        }
        return answer.devices
    }

    /// Unpairs a device: this one, or another when the person owns the server.
    package func removeDevice(id: String) async throws(CompanionError) {
        try await onFirstHost(timeout: 10) { connection throws(CompanionError) in
            try await connection.sendExpectingNothing("DELETE", "devices/\(id)", headers: headers)
        }
    }

    /// The fight card of a researched sports file, with the part of it the file holds.
    package func sportsCard(ratingKey: String) async throws(CompanionError) -> SportsCardAnswer {
        try await onFirstHost(timeout: 20) { connection throws(CompanionError) in
            try await connection.send("GET", "sports/items/\(ratingKey)/card", body: Nothing?.none, headers: headers)
        }
    }

    private struct SportsChange: Encodable {
        let on: Bool?
        let libraries: [String]?
        let kinds: [String: String]?
        let agree: Bool?
    }

    private struct SportsChanged: Decodable {
        let on: Bool
    }

    /// The owner turns research on or off, chooses its libraries, or agrees to where searches go.
    package func changeSports(on: Bool? = nil, libraries: [String]? = nil, kinds: [String: SportsKind] = [:], agree: Bool? = nil) async throws(CompanionError) {
        let change = SportsChange(on: on, libraries: libraries, kinds: kinds.isEmpty ? nil : kinds.mapValues(\.rawValue), agree: agree)
        let _: SportsChanged = try await onFirstHost(timeout: 15) { connection throws(CompanionError) in
            try await connection.send("PUT", "sports", body: change, headers: headers)
        }
    }

    private struct SportsScheduleChange: Encodable {
        let schedule: [UInt32]
    }

    /// The owner sets the hours research may run on the server's clock, or any time for nil.
    package func scheduleSports(_ schedule: SportsSchedule?) async throws(CompanionError) {
        let change = SportsScheduleChange(schedule: schedule.flatMap { $0.isAlways ? nil : $0.days } ?? [])
        let _: SportsChanged = try await onFirstHost(timeout: 15) { connection throws(CompanionError) in
            try await connection.send("PUT", "sports", body: change, headers: headers)
        }
    }

    private struct SportsRechecked: Decodable {
        let ready: Bool
    }

    /// The owner has every requirement checked again now, the model probed afresh.
    package func recheckSports() async throws(CompanionError) {
        let _: SportsRechecked = try await onFirstHost(timeout: 90) { connection throws(CompanionError) in
            try await connection.send("POST", "sports/checks", body: Nothing?.none, headers: headers)
        }
    }

    /// The owner asks the server to look at the libraries now.
    package func runSports() async throws(CompanionError) {
        try await onFirstHost(timeout: 15) { connection throws(CompanionError) in
            try await connection.sendExpectingNothing("POST", "sports/run", headers: headers)
        }
    }

    /// The owner asks for one file to be researched again from scratch.
    package func redoSports(ratingKey: String) async throws(CompanionError) {
        try await onFirstHost(timeout: 15) { connection throws(CompanionError) in
            try await connection.sendExpectingNothing("POST", "sports/items/\(ratingKey)/redo", headers: headers)
        }
    }

    /// The owner takes research back from one file: Plex shows it as it was.
    package func undoSports(ratingKey: String) async throws(CompanionError) {
        try await onFirstHost(timeout: 30) { connection throws(CompanionError) in
            try await connection.sendExpectingNothing("POST", "sports/items/\(ratingKey)/undo", headers: headers)
        }
    }

    /// The paired Crucible Server's client, as the person signed in to Plex on this device, or nil when none is paired.
    package static func paired() -> CompanionClient? {
        guard let server = CompanionStore.current(), let token = ServerBootstrap.plexConnection?.authToken else { return nil }
        return CompanionClient(server: server, plexToken: token)
    }

    private struct ResearchStates: Decodable {
        let items: [ResearchState]
    }

    /// What research made of every file of one library, for the owner's clean-up; a server from before 0.11.0 answers 404.
    package func researchStates(library: String) async throws(CompanionError) -> [ResearchState] {
        let answer: ResearchStates = try await onFirstHost(timeout: 30) { connection throws(CompanionError) in
            try await connection.send("GET", "sports/libraries/\(library)/items", body: Nothing?.none, headers: headers)
        }
        return answer.items
    }

    /// The owner takes research back from every file of a library; the server goes on after answering.
    package func undoSports(library: String) async throws(CompanionError) {
        try await onFirstHost(timeout: 15) { connection throws(CompanionError) in
            try await connection.sendExpectingNothing("POST", "sports/libraries/\(library)/undo", headers: headers)
        }
    }

    private struct SportsCatalogKey: Encodable {
        let key: String
    }

    /// The owner gives research their ThePornDB API key, which the server checks with the catalog before it keeps it,
    /// or forgets the kept one for nil.
    package func setSportsCatalogKey(_ key: String?) async throws(CompanionError) {
        if let key {
            let body = SportsCatalogKey(key: key)
            let _: SportsCatalog = try await onFirstHost(timeout: 30) { connection throws(CompanionError) in
                try await connection.send("PUT", "sports/catalog", body: body, headers: headers)
            }
        } else {
            let _: SportsCatalog = try await onFirstHost(timeout: 15) { connection throws(CompanionError) in
                try await connection.send("DELETE", "sports/catalog", body: Nothing?.none, headers: headers)
            }
        }
    }

    private func collect<Result: Decodable & Sendable>(_ connection: Connection, path: String, rounds: Int = 5) async throws(CompanionError) -> Result {
        for _ in 0..<rounds {
            let collected: Collected<Result> = try await connection.send("GET", "\(path)?wait=25", body: Nothing?.none, headers: headers)
            switch collected.status {
            case "ready":
                if let result = collected.result { return result }
            case "failed":
                throw .failed(collected.message ?? "")
            default:
                continue
            }
        }
        throw Self.tookTooLong
    }

    private static var tookTooLong: CompanionError {
        .failed(String(localized: "Crucible Server took too long. Try again in a moment.", comment: "Crucible Server error"))
    }
}

/// The episodes a Previously On may draw on: the ones watched before the episode about to play, oldest first.
package enum PreviouslyOn {
    package static func finished(in episodes: [PlexMetadata], before next: PlexMetadata?) -> [String] {
        let ordered = EpisodeOrder.sorted(episodes)
        let cutoff = next.flatMap { next in ordered.firstIndex { $0.id == next.id } } ?? ordered.count
        return ordered.prefix(cutoff).filter(\.isWatched).map(\.id)
    }
}
