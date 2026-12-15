import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import MidgarCore

/// The instructions and reply shapes of the hosted aliases (`tools/ai/aliases.json` and its prompts), so a model the
/// person runs answers as Midgar's would.
package struct OpenAICompatiblePrompts: Sendable {
    package struct Alias: Sendable, Equatable {
        package let instructions: String
        package let maxTokens: Int
        package let schema: Data?
        /// Whether the hosted alias reasons before answering; one that does not is asked of a local model with its
        /// thinking off, which answers a quick request in a second instead of ten.
        package var reasons = false
    }

    package let aliases: [String: Alias]

    /// Reads `aliases.json`, taking each alias's instructions from `instructions(alias)`; an alias without them is left out.
    package init?(aliasesJSON: Data, instructions: (String) -> String?) {
        guard let root = try? JSONSerialization.jsonObject(with: aliasesJSON) as? [String: Any],
              let entries = root["aliases"] as? [[String: Any]] else { return nil }
        var aliases: [String: Alias] = [:]
        for entry in entries {
            guard let name = entry["alias"] as? String, let text = instructions(name) else { continue }
            let schema = (entry["response_schema"] as? [String: Any]).flatMap { try? JSONSerialization.data(withJSONObject: $0, options: .sortedKeys) }
            aliases[name] = Alias(instructions: text, maxTokens: entry["max_tokens"] as? Int ?? 400, schema: schema, reasons: entry["reasoning"] is String)
        }
        self.aliases = aliases
    }
}

/// One model an OpenAI-compatible server lists, with what llama-swap says about it when it says anything: the name it
/// shows, the description (`Qwen3.8-27B-Uncensored · SGLang · FP8 · 256K`), its window, and whether it is loaded now.
package struct OpenAICompatibleModel: Sendable, Equatable {
    package let id: String
    package let name: String?
    package let detail: String?
    package let context: Int?
    package let isLoaded: Bool
    package let isAgent: Bool

    package init(id: String, name: String? = nil, detail: String? = nil, context: Int? = nil, isLoaded: Bool = false, isAgent: Bool = false) {
        self.id = id
        self.name = name
        self.detail = detail
        self.context = context
        self.isLoaded = isLoaded
        self.isAgent = isAgent
    }

    /// The name people see, the server's own when it gives one and the id otherwise.
    package var displayName: String { name ?? id }
}

/// A hosted brain on any OpenAI-compatible chat completions server (llama.cpp, Ollama, LM Studio, vLLM or a hosted
/// service): each alias's instructions in the language the app is shown in, the request as the message, and the reply
/// held to the alias's JSON shape where the server supports it, and found in the text where it does not. A brain made
/// with `followsWarmed` asks whichever model the server has loaded at the moment of each request.
package struct OpenAICompatibleBrain: HostedBrainProviding {
    package let endpoint: URL
    package let model: String
    package let key: String?
    package let prompts: OpenAICompatiblePrompts
    private let followsWarmed: Bool
    private let modelsEndpoint: URL

    /// How long a local model may think before the request counts as failed.
    private static let timeout: TimeInterval = 120

    package init(address: URL, model: String, key: String?, prompts: OpenAICompatiblePrompts) {
        self.endpoint = Self.endpoint(for: address)
        self.model = model
        self.key = key
        self.prompts = prompts
        followsWarmed = false
        modelsEndpoint = Self.modelsEndpoint(for: address)
    }

    /// A brain that uses whichever model the server lists as loaded when each request is made, so the one kept warm runs.
    package init(address: URL, key: String?, prompts: OpenAICompatiblePrompts) {
        self.endpoint = Self.endpoint(for: address)
        model = ""
        self.key = key
        self.prompts = prompts
        followsWarmed = true
        modelsEndpoint = Self.modelsEndpoint(for: address)
    }

    /// `/v1/chat/completions` under `address`, whether the person typed the base, the `/v1` path or the full endpoint.
    package static func endpoint(for address: URL) -> URL {
        let path = address.path
        if path.hasSuffix("/chat/completions") { return address }
        if path.hasSuffix("/v1") || path.hasSuffix("/v1/") { return address.appendingPathComponent("chat/completions") }
        return address.appendingPathComponent("v1").appendingPathComponent("chat/completions")
    }

    /// `/v1/models` beside the chat completions endpoint.
    package static func modelsEndpoint(for address: URL) -> URL {
        endpoint(for: address).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("models")
    }

    /// The models `address` lists, with llama-swap's names, windows and loaded state when it gives them.
    package static func listing(at address: URL, key: String?) async throws(HostedBrainError) -> [OpenAICompatibleModel] {
        try await listing(endpoint: modelsEndpoint(for: address), key: key)
    }

    private static func listing(endpoint: URL, key: String?) async throws(HostedBrainError) -> [OpenAICompatibleModel] {
        var request = URLRequest(url: endpoint, timeoutInterval: 10)
        request.httpMethod = "GET"
        if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await HTTPSession.current.data(for: request)
        } catch {
            throw .offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        switch status {
        case 200..<300: break
        case 429, 503: throw .busy
        default: throw .failed
        }
        guard let models = listed(from: data) else { throw .failed }
        return models
    }

    /// The models in a `/v1/models` reply: llama-swap's extra fields when present, a plain id list otherwise.
    package static func listed(from data: Data) -> [OpenAICompatibleModel]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let entries = root["data"] as? [[String: Any]] else { return nil }
        return entries.compactMap { entry in
            guard let id = (entry["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !id.isEmpty else { return nil }
            let shown = (entry["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let name = shown.flatMap { $0.isEmpty || $0 == id ? nil : $0 }
            let description = (entry["description"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let detail = description.flatMap { $0.isEmpty ? nil : $0 }
            let agent = entry["meta"] as? [String: Any]
            let llama = agent?["llamaswap"] as? [String: Any]
            let agentMeta = llama?["agent"] as? [String: Any]
            let context = detail.flatMap(contextIn)
                ?? (agentMeta?["context"] as? Int)
                ?? (entry["context_length"] as? Int)
            let status = (entry["status"] as? [String: Any])?["value"] as? String
            let loaded = status == "loaded" || entry["state"] as? String == "loaded" || entry["loaded"] as? Bool == true
            return OpenAICompatibleModel(id: id, name: name, detail: detail, context: context, isLoaded: loaded, isAgent: agentMeta != nil)
        }
    }

    /// The window a model description names, such as "Gemma 4 26B · llama.cpp · UD-Q4_K_M · 8K": the last `<n>K` word.
    package static func contextIn(_ description: String) -> Int? {
        var found: Int?
        for word in description.split(whereSeparator: { !$0.isLetter && !$0.isNumber }) {
            let text = String(word)
            guard text.count >= 2, text.last == "K" || text.last == "k", let thousands = Int(text.dropLast()) else { continue }
            found = thousands * 1024
        }
        return found
    }

    /// The models in the order a person picks from: loaded first, the assistant model kept warm ahead of helpers, then
    /// the larger window, and the rest as the server listed them.
    package static func offered(_ models: [OpenAICompatibleModel]) -> [OpenAICompatibleModel] {
        models.enumerated().sorted { left, right in
            let a = left.element
            let b = right.element
            if a.isLoaded != b.isLoaded { return a.isLoaded }
            if a.isLoaded {
                if a.isAgent != b.isAgent { return a.isAgent }
                if (a.context ?? 0) != (b.context ?? 0) { return (a.context ?? 0) > (b.context ?? 0) }
            }
            return left.offset < right.offset
        }.map(\.element)
    }

    /// The model to ask when no model was named: the loaded one best suited to writing, nil when none is loaded.
    package static func warmed(in models: [OpenAICompatibleModel]) -> OpenAICompatibleModel? {
        offered(models).first { $0.isLoaded }
    }

    package func ask(alias: String, input: String, language: String) async throws(HostedBrainError) -> String {
        guard let entry = prompts.aliases[alias] else { throw .unavailable }
        let chosen = try await chosenModel()
        do {
            return try await send(request(for: entry, alias: alias, input: input, language: language, shaped: true, model: chosen), alias: alias)
        } catch HostedBrainError.declined where entry.schema != nil || !entry.reasons {
            return try await send(request(for: entry, alias: alias, input: input, language: language, shaped: false, plain: true, model: chosen), alias: alias)
        }
    }

    private func chosenModel() async throws(HostedBrainError) -> String {
        guard followsWarmed else { return model }
        let models = try await Self.listing(endpoint: modelsEndpoint, key: key)
        guard let warmed = Self.warmed(in: models) else { throw .failed }
        return warmed.id
    }

    /// The chat completions request for one alias; `shaped` asks the server to hold the reply to the alias's JSON
    /// schema, which not every server takes, and `plain` leaves out the switch that turns a model's thinking off, which a
    /// server that knows no such switch may refuse. The token cap leaves room for a thinking model's reasoning.
    package func request(for entry: OpenAICompatiblePrompts.Alias, alias: String, input: String, language: String, shaped: Bool,
                         plain: Bool = false, model chosen: String? = nil) -> URLRequest {
        var body: [String: Any] = [
            "model": chosen ?? model,
            "messages": [
                ["role": "system", "content": entry.instructions.replacingOccurrences(of: "{language}", with: language)],
                ["role": "user", "content": input],
            ],
            "max_tokens": max(entry.maxTokens * 4, 1200),
            "temperature": 0.3,
            "stream": false,
        ]
        if !entry.reasons, !plain { body["chat_template_kwargs"] = ["enable_thinking": false] }
        if shaped, let schema = entry.schema, let object = try? JSONSerialization.jsonObject(with: schema) {
            body["response_format"] = ["type": "json_schema", "json_schema": ["name": alias.replacingOccurrences(of: ".", with: "_"), "schema": object]]
        }
        var request = URLRequest(url: endpoint, timeoutInterval: Self.timeout)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let key, !key.isEmpty { request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body, options: .sortedKeys)
        return request
    }

    private func send(_ request: URLRequest, alias: String) async throws(HostedBrainError) -> String {
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await HTTPSession.current.data(for: request)
        } catch {
            MidgarLog.notice("Own model unreachable at \(endpoint.host ?? "?"): \(error.localizedDescription)", category: .networking)
            throw .offline
        }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        do {
            return try Self.reply(status: status, data: data)
        } catch {
            if error == .failed { MidgarLog.notice("Own model answered HTTP \(status) for \(alias)", category: .networking) }
            throw error
        }
    }

    /// The answer in a server's reply: the JSON object in the message, or the message itself when it holds none.
    package static func reply(status: Int, data: Data) throws(HostedBrainError) -> String {
        switch status {
        case 200..<300: break
        case 429, 503: throw .busy
        case 400, 422: throw .declined
        default: throw .failed
        }
        guard let text = content(of: data) else { throw .failed }
        return json(in: text) ?? text
    }

    /// The message text of an OpenAI-compatible reply.
    package static func content(of data: Data) -> String? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let choices = root["choices"] as? [[String: Any]],
              let message = choices.first?["message"] as? [String: Any] else { return nil }
        return message["content"] as? String
    }

    /// The JSON object in a reply, past any reasoning a thinking model wrote first and any code fence around it.
    package static func json(in text: String) -> String? {
        var body = text
        if let close = body.range(of: "</think>", options: .backwards) { body = String(body[close.upperBound...]) }
        guard let start = body.firstIndex(of: "{"), let end = body.lastIndex(of: "}"), start < end else { return nil }
        return String(body[start...end])
    }
}
