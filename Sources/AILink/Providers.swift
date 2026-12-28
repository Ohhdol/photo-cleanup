import Foundation

public struct Turn: Sendable, Equatable {
    public var mine: Bool
    public var text: String
    public init(mine: Bool, text: String) { self.mine = mine; self.text = text }
}
public struct AIModel: Sendable, Equatable, Identifiable {
    public var id: String
    public var name: String
    public init(id: String, name: String) { self.id = id; self.name = name }
}

/// One way to reach an AI. Sends text only.
public protocol Provider: Sendable {
    func models() async throws -> [AIModel]
    func answer(model: String, instructions: String, turns: [Turn]) async throws -> String
}

public enum KeyKind: String, Sendable, CaseIterable {
    case openai, claude
    var secret: String { "key-" + rawValue }

    /// Catches a wrong paste before anything is sent.
    public func check(_ raw: String) throws -> String {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { throw LinkError.badKey(.empty) }
        guard k.count >= 20, k.count <= 400, k.hasPrefix("sk-"),
              k.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95 })
        else { throw LinkError.badKey(.shape) }
        guard k.hasPrefix("sk-ant-") == (self == .claude) else { throw LinkError.badKey(.otherProvider) }
        // Anthropic does not allow other apps to use a Claude subscription sign-in.
        if k.hasPrefix("sk-ant-oat") || k.hasPrefix("sk-ant-ort") || k.hasPrefix("sk-ant-sid") { throw LinkError.badKey(.subscriptionToken) }
        if k.hasPrefix("sk-ant-admin") || k.hasPrefix("sk-admin-") { throw LinkError.badKey(.adminKey) }
        return k
    }
}

/// API keys. A key is saved only after its provider accepts it, and is never handed back to the screen.
public struct Keys: Sendable {
    let secrets: any Secrets
    public init(_ secrets: any Secrets = Keychain()) { self.secrets = secrets }
    public func has(_ k: KeyKind) -> Bool { secrets.exists(k.secret) }
    func read(_ k: KeyKind) throws -> String {
        guard let d = try secrets.read(k.secret), let s = String(data: d, encoding: .utf8) else { throw LinkError.keyRefused }
        return s
    }
    public func remove(_ k: KeyKind) throws { try secrets.remove(k.secret) }
    public func save(_ raw: String, for k: KeyKind) async throws {
        let key = try k.check(raw)
        _ = try await k.provider { key }.models()
        try secrets.write(k.secret, Data(key.utf8))
    }
    public func provider(_ k: KeyKind) -> any Provider { k.provider { try read(k) } }
}

extension KeyKind {
    func provider(_ key: @escaping @Sendable () throws -> String) -> any Provider {
        switch self {
        case .openai: OpenAIKeyProvider(key: key)
        case .claude: ClaudeProvider(key: key)
        }
    }
}

// MARK: OpenAI

private func responses(_ token: String, _ model: String, _ instructions: String, _ turns: [Turn]) throws -> URLRequest {
    var r = URLRequest(url: URL(string: "https://api.openai.com/v1/responses")!, timeoutInterval: 180)
    r.httpMethod = "POST"
    r.setValue("Bearer " + token, forHTTPHeaderField: "Authorization")
    r.setValue("application/json", forHTTPHeaderField: "Content-Type")
    r.httpBody = try JSONSerialization.data(withJSONObject: [
        "model": model, "instructions": instructions, "store": false, "stream": true,
        "input": turns.map { ["role": $0.mine ? "user" : "assistant", "content": $0.text] }])
    return r
}
private func run(_ r: URLRequest, _ failure: @escaping (Int, String) -> LinkError) async throws -> String {
    var reader = StreamReader(failure: failure)
    try await Net.stream(r, failed: { failure($0, errorCode($1)) }) { try reader.line($0) }
    return try reader.finish()
}
private func get(_ url: String, _ headers: [String: String]) async throws -> (Data, Int) {
    var r = URLRequest(url: URL(string: url)!, timeoutInterval: 60)
    for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
    return try await Net.send(r)
}

/// Uses the person's ChatGPT plan through "Sign in with ChatGPT".
public struct ChatGPTProvider: Provider {
    let session: Session
    public init(session: Session) { self.session = session }
    public func models() async throws -> [AIModel] {
        struct R: Decodable { struct M: Decodable { var slug: String; var display_name: String?; var visibility: String? }; var models: [M] }
        let (d, s) = try await get("https://api.openai.com/v1/models", ["Authorization": "Bearer " + session.accessToken()])
        guard s == 200 else { throw chatError(s, errorCode(d)) }
        return try JSONDecoder().decode(R.self, from: d).models.filter { $0.visibility == "list" }.map { AIModel(id: $0.slug, name: $0.display_name ?? $0.slug) }
    }
    public func answer(model: String, instructions: String, turns: [Turn]) async throws -> String {
        try await run(responses(session.accessToken(), model, instructions, turns), chatError)
    }
}

func openAIKeyError(_ status: Int, _ code: String) -> LinkError {
    if code == "insufficient_quota" || code == "billing_hard_limit_reached" { return .noCredit }
    if status == 401 || code == "invalid_api_key" { return .keyRefused }
    if status == 429 || code == "rate_limit_exceeded" { return .limitReached }
    return status >= 500 ? .temporary(code) : .server(status, code)
}

struct OpenAIKeyProvider: Provider {
    static let preferred = "gpt-6.3-astra"
    let key: @Sendable () throws -> String
    static func parse(_ d: Data) throws -> [AIModel] {
        struct R: Decodable { struct M: Decodable { var id: String }; var data: [M] }
        let notChat = ["audio", "image", "realtime", "transcribe", "tts", "search", "instruct", "live"]
        let ids = try JSONDecoder().decode(R.self, from: d).data.map(\.id).filter { i in i.hasPrefix("gpt-") && !i.hasPrefix("gpt-3") && !i.hasPrefix("gpt-4") && !notChat.contains(where: i.contains) }
        return ids.sorted { ($0 == preferred ? 0 : 1, $1) < ($1 == preferred ? 0 : 1, $0) }.map { AIModel(id: $0, name: $0) }
    }
    func models() async throws -> [AIModel] {
        let (d, s) = try await get("https://api.openai.com/v1/models", ["Authorization": "Bearer " + key()])
        guard s == 200 else { throw openAIKeyError(s, errorCode(d)) }
        return try Self.parse(d)
    }
    func answer(model: String, instructions: String, turns: [Turn]) async throws -> String {
        try await run(responses(key(), model, instructions, turns), openAIKeyError)
    }
}

// MARK: Claude

func claudeError(_ status: Int, _ type: String) -> LinkError {
    switch (status, type) {
    case (_, "authentication_error"), (401, _): .keyRefused
    case (_, "billing_error"), (402, _): .noCredit
    case (_, "rate_limit_error"), (429, _): .limitReached
    case (_, "permission_error"), (403, _): .notEligible(type)
    case (500..., _): .temporary(type)
    default: .server(status, type)
    }
}
func claudeErrorType(_ d: Data) -> String {
    let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    return (j?["error"] as? [String: Any])?["type"] as? String ?? "unknown"
}

/// Collects a streamed Claude answer. Only a normal end counts as finished.
struct ClaudeReader {
    private(set) var text = ""
    private var stop: String?
    private var done = false
    mutating func line(_ s: String) throws {
        guard s.hasPrefix("data:"), let j = try? JSONSerialization.jsonObject(with: Data(s.dropFirst(5).utf8)) as? [String: Any] else { return }
        let delta = j["delta"] as? [String: Any]
        switch j["type"] as? String {
        case "content_block_delta": if delta?["type"] as? String == "text_delta" { text += delta?["text"] as? String ?? "" }
        case "message_delta": if let r = delta?["stop_reason"] as? String { stop = r }
        case "message_stop": done = true
        case "error": throw claudeError(500, (j["error"] as? [String: Any])?["type"] as? String ?? "unknown")
        default: break
        }
    }
    func finish() throws -> String {
        guard done else { throw LinkError.interrupted }
        if stop == "refusal" { throw LinkError.refused }
        guard stop == "end_turn" else { throw LinkError.interrupted }
        return text
    }
}

struct ClaudeProvider: Provider {
    static let preferred = "claude-opus-5-6"
    /// Models that may pass a declined request to another model.
    static let canFallBack: Set = ["claude-fable-5-2", "claude-fable-5-1", "claude-opus-5-6", "claude-opus-5-5", "claude-opus-5", "claude-sonnet-5-6", "claude-sonnet-5-5"]
    let key: @Sendable () throws -> String
    private func headers() throws -> [String: String] { ["x-api-key": try key(), "anthropic-version": "2026-10-21"] }

    /// Only models with adaptive thinking, because every request below uses it.
    static func parse(_ d: Data) throws -> [AIModel] {
        let j = try JSONSerialization.jsonObject(with: d) as? [String: Any]
        let all = (j?["data"] as? [[String: Any]] ?? []).compactMap { m -> AIModel? in
            let think = (m["capabilities"] as? [String: Any])?["thinking"] as? [String: Any]
            let adaptive = (think?["types"] as? [String: Any])?["adaptive"] as? [String: Any]
            guard let id = m["id"] as? String, adaptive?["supported"] as? Bool == true else { return nil }
            return AIModel(id: id, name: m["display_name"] as? String ?? id)
        }
        return all.filter { $0.id == preferred } + all.filter { $0.id != preferred }
    }
    func models() async throws -> [AIModel] {
        let (d, s) = try await get("https://api.anthropic.com/v1/models?limit=100", headers())
        guard s == 200 else { throw claudeError(s, claudeErrorType(d)) }
        return try Self.parse(d)
    }
    static func body(model: String, instructions: String, turns: [Turn]) -> [String: Any] {
        var b: [String: Any] = ["model": model, "max_tokens": 64000, "stream": true, "system": instructions,
                                "thinking": ["type": "adaptive"], "output_config": ["effort": "medium"], "cache_control": ["type": "ephemeral"],
                                "messages": turns.map { ["role": $0.mine ? "user" : "assistant", "content": $0.text] }]
        if canFallBack.contains(model) { b["fallbacks"] = "default" }
        return b
    }
    func answer(model: String, instructions: String, turns: [Turn]) async throws -> String {
        var r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!, timeoutInterval: 180)
        r.httpMethod = "POST"
        for (k, v) in try headers() { r.setValue(v, forHTTPHeaderField: k) }
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if Self.canFallBack.contains(model) { r.setValue("server-side-fallback-2026-07-01", forHTTPHeaderField: "anthropic-beta") }
        r.httpBody = try JSONSerialization.data(withJSONObject: Self.body(model: model, instructions: instructions, turns: turns))
        var reader = ClaudeReader()
        try await Net.stream(r, failed: { claudeError($0, claudeErrorType($1)) }) { try reader.line($0) }
        return try reader.finish()
    }
}
