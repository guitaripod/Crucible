@testable import CrucibleDemo
import CrucibleCore
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Answers what the Plex mock hands it (`MOCK_JELLYFIN`) from a real Jellyfin or Emby server, through the translator the app would use.
///
///     JellyfinRelay http://SERVER:8096 http://SERVER-AS-THE-DEVICES-SEE-IT:8096 TOKEN-FILE LOG
///
/// Prints its own address once it listens. What the translator could not answer is a line in LOG.
struct Relay {
    let translator: JellyfinTranslator
    let files: String
    let proof: String
    let log: FileHandle

    func answer(_ request: DemoRequest) async -> DemoResponse {
        let question = JellyfinQuestion(method: request.method, path: request.path, query: request.query.compactMapValues(\.first))
        let began = Date()
        do {
            switch try await translator.answer(question) {
            case .json(let data):
                note("ok", request, began)
                return DemoResponse(contentType: "application/json", body: data)
            case .file(let path):
                return DemoResponse(status: 302, headers: ["Location": files + path + (path.contains("?") ? "&" : "?") + proof])
            case .done:
                note("done", request, began)
                return .empty()
            case .unavailable:
                note("MISSING", request, began)
                return .notFound()
            }
        } catch {
            note("FAILED \(error)", request, began)
            return .json(["error": "\(error)"], status: 502)
        }
    }

    private func note(_ outcome: String, _ request: DemoRequest, _ began: Date) {
        let asked = request.query.filter { !$0.key.hasPrefix("X-Plex") }.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value.first ?? "")" }.joined(separator: "&")
        let line = "\(outcome)\t\(Int(Date().timeIntervalSince(began) * 1000)) ms\t\(request.method) \(request.path)?\(asked)\n"
        try? log.write(contentsOf: Data(line.utf8))
    }
}

let arguments = CommandLine.arguments
guard arguments.count == 5, let server = URL(string: arguments[1]),
      let token = try? String(contentsOfFile: arguments[3], encoding: .utf8).trimmingCharacters(in: .whitespacesAndNewlines) else {
    print("usage: JellyfinRelay SERVER SERVER-FOR-DEVICES TOKEN-FILE LOG")
    exit(64)
}
let transport: JellyfinServer.Transport = { request in
    let (data, response) = try await URLSession.shared.data(for: request)
    return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
}
guard let greeting = await ServerGreeting.from(server, as: [.jellyfin]) else { exit(69) }
let asker = JellyfinServer(kind: greeting.kind, address: server, token: token, userID: "", deviceID: "crucible-relay", transport: transport)
guard let me = try await asker.ask([JellyfinAccount].self, "/Users").first(where: \.isOwner) else { exit(77) }
_ = FileManager.default.createFile(atPath: arguments[4], contents: nil)
guard let log = FileHandle(forWritingAtPath: arguments[4]) else { exit(73) }
let relay = Relay(
    translator: JellyfinTranslator(server: JellyfinServer(kind: greeting.kind, address: server, token: token, userID: me.id, deviceID: "crucible-relay", transport: transport)),
    files: arguments[2], proof: (greeting.kind == .emby ? "api_key=" : "ApiKey=") + token, log: log)
let listener = DemoHTTPServer { await relay.answer($0) }
let port = try await listener.start()
try FileHandle.standardOutput.write(contentsOf: Data("http://127.0.0.1:\(port)\n".utf8))
while true { try await Task.sleep(for: .seconds(3600)) }
