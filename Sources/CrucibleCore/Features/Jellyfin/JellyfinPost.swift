import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MidgarCore

/// A Jellyfin or Emby server as one of the viewer's: asked in Plex's words, answering in them, at whichever of its addresses answers.
actor JellyfinPost: FleetServer {
    private let member: ServerMember
    private let onMove: @Sendable (URL) -> Void
    private var address: URL
    private lazy var translator = JellyfinTranslator(server: JellyfinServer(
        kind: member.kind, address: member.addresses[0], token: token, userID: member.userID ?? "", deviceID: PlexHeaders.clientIdentifier
    ) { [unowned self] in try await self.send($0) })
    private let token: String

    init(member: ServerMember, token: String, onMove: @escaping @Sendable (URL) -> Void) {
        self.member = member
        self.token = token
        self.onMove = onMove
        address = member.addresses[0]
    }

    func ask(_ question: ServerQuestion) async throws -> (Data, HTTPURLResponse) {
        let words = Dictionary(question.query.compactMap { item in item.value.map { (item.name, $0) } }) { _, last in last }
        do {
            switch try await translator.answer(JellyfinQuestion(method: question.method, path: question.path, query: words)) {
            case .json(let data): return (data, try said(200))
            case .done: return (Data(), try said(200))
            case .file, .unavailable: return (Data(), try said(404))
            }
        } catch JellyfinServer.Failure.status(let status) {
            return (Data(), try said(status))
        }
    }

    func use(_ address: URL) { self.address = address }

    func listen(connected: @escaping @Sendable () async -> Void, deliver: @escaping @Sendable (ServerEvent) async -> Void) async -> ServerEventStream.Outcome {
        guard let request = JellyfinEventLine.request(to: member.kind, at: address, token: token, deviceID: PlexHeaders.clientIdentifier) else { return .refused }
        let translator = translator
        return await JellyfinEventLine.listen(request, playing: { await translator.titlesPlaying }, opened: { isFirst in
            await translator.takeOrders()
            if isFirst { await connected() }
        }, deliver: deliver)
    }

    private func said(_ status: Int) throws -> HTTPURLResponse {
        guard let response = HTTPURLResponse(url: address, statusCode: status, httpVersion: nil, headerFields: nil) else { throw APIError.invalidURL }
        return response
    }

    /// Sends a request made for the first address to the one in use, and to another that answers when that one went silent.
    private func send(_ request: URLRequest) async throws -> (Data, Int) {
        let used = address
        do {
            return try await Self.sent(request, from: member.addresses[0], to: used)
        } catch {
            guard APIClient.isTransportFailure(error), member.addresses.count > 1 else { throw error }
            if address == used {
                guard let other = await member.otherAddress(than: used) else { throw APIError.serverUnavailable }
                address = other
                onMove(other)
                MidgarLog.notice("\(member.name) moved to another of its addresses", category: .networking)
            }
            return try await Self.sent(request, from: member.addresses[0], to: address)
        }
    }

    private static func sent(_ request: URLRequest, from first: URL, to address: URL) async throws -> (Data, Int) {
        var request = request
        if address != first, let url = request.url?.absoluteString {
            request.url = URL(string: trimmed(address) + url.dropFirst(trimmed(first).count))
        }
        let (data, response) = try await APIClient.performWithRetry { [request] in try await APIClient.send(request) }
        return (data, response.statusCode)
    }

    private static func trimmed(_ url: URL) -> String { url.absoluteString.trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
}
