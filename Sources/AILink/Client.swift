import Foundation

private struct TokenReply: Decodable {
    var access_token: String
    var refresh_token: String?
    var id_token: String?
    var expires_in: Double?
    var scope: String?
}

public actor Session {
    static let tokenURL = URL(string: "https://auth.openai.com/api/accounts/oauth/token")!
    static let discovery = URL(string: "https://auth.openai.com/.well-known/openid-configuration")!
    struct Discovery: Decodable { var issuer: String; var jwks_uri: URL; var revocation_endpoint: URL? }

    private let store: Store
    private var refreshing: Task<String, Error>?

    public init(store: Store = Store()) { self.store = store }

    public var isSignedIn: Bool { (try? store.load())?.refreshToken != nil }

    /// Opens the sign-in page through `open` and waits for the user to finish.
    public func signIn(appName: String = "Photo Cleanup", open: @Sendable (URL) -> Void) async throws {
        var saved = try store.load()
        let state = randomToken(), loop = try Loopback(state: state)
        let attempt = Attempt(clientID: saved.clientID, hostID: saved.hostID, idTokenHint: saved.idToken,
                              redirectURI: try await loop.start(), state: state)
        open(attempt.authorizeURL(appName: appName))
        let answer = try await loop.wait()
        do { try await finish(attempt, answer, &saved) } catch let e as LinkError {
            // A registration belongs to one ChatGPT account. Forget it, so that the next try can use another account.
            switch e {
            case .badCallback, .badIDToken, .signInAgain, .server:
                saved = Credentials(hostID: saved.hostID)
                try store.save(saved)
            default: break
            }
            throw e
        }
        guard saved.scopes.contains(Attempt.planScope) else { throw LinkError.planNotShared }
    }

    private func finish(_ attempt: Attempt, _ answer: URL, _ saved: inout Credentials) async throws {
        let (code, client) = try attempt.accept(callback: answer)
        // Keep the issued registration even if a later step fails, so a retry does not register twice.
        saved.clientID = client
        try store.save(saved)

        let t = try await token([("grant_type", "authorization_code"), ("client_id", client), ("code", code),
                                 ("code_verifier", attempt.verifier), ("redirect_uri", attempt.redirectURI),
                                 ("resource", Attempt.resource)])
        guard let id = t.id_token else { throw LinkError.badIDToken("missing") }
        let conf = try JSONDecoder().decode(Discovery.self, from: try await Net.send(URLRequest(url: Self.discovery)).0)
        let keys = try JSONDecoder().decode(JWKS.self, from: try await Net.send(URLRequest(url: conf.jwks_uri)).0)
        let claims = try verifyIDToken(id, keys: keys, issuer: conf.issuer, clientID: client, nonce: attempt.nonce)
        if let old = saved.subject, old != claims.sub { throw LinkError.badIDToken("different account") }
        saved.subject = claims.sub
        saved.idToken = id
        apply(t, to: &saved)
        try store.save(saved)
    }

    public func accessToken() async throws -> String {
        let c = try store.load()
        guard c.scopes.contains(Attempt.planScope) else { throw c.refreshToken == nil ? LinkError.signInAgain : .planNotShared }
        if let a = c.accessToken, let e = c.expiresAt, e > Date().addingTimeInterval(120) { return a }
        if let refreshing { return try await refreshing.value }
        let task = Task { try await refresh() }
        refreshing = task
        defer { refreshing = nil }
        return try await task.value
    }

    /// Forgets the tokens here and tells OpenAI. Returns false if OpenAI could not be told.
    @discardableResult
    public func signOut() async throws -> Bool {
        var c = try store.load()
        var told = c.refreshToken == nil
        if let r = c.refreshToken, let id = c.clientID,
           let conf = try? JSONDecoder().decode(Discovery.self, from: try await Net.send(URLRequest(url: Self.discovery)).0),
           let url = conf.revocation_endpoint {
            let reply = try? await Net.send(post(url, [("token", r), ("token_type_hint", "refresh_token"), ("client_id", id)]))
            told = reply?.1 == 200
        }
        clear(&c)
        c.idToken = nil
        try store.save(c)
        return told
    }

    private func refresh() async throws -> String {
        var c = try store.load()
        guard let r = c.refreshToken, let id = c.clientID else { throw LinkError.signInAgain }
        do {
            let t = try await token([("grant_type", "refresh_token"), ("client_id", id), ("refresh_token", r),
                                     ("resource", Attempt.resource)])
            apply(t, to: &c)
            try store.save(c)
            return t.access_token
        } catch LinkError.signInAgain {
            clear(&c)
            try store.save(c)
            throw LinkError.signInAgain
        }
    }

    private func clear(_ c: inout Credentials) {
        c.accessToken = nil; c.refreshToken = nil; c.expiresAt = nil; c.scopes = []
    }

    private func apply(_ t: TokenReply, to c: inout Credentials) {
        c.accessToken = t.access_token
        if let r = t.refresh_token { c.refreshToken = r }
        if let s = t.scope { c.scopes = s.split(separator: " ").map(String.init) }
        c.expiresAt = Date().addingTimeInterval(t.expires_in ?? 3600)
    }

    private func post(_ url: URL, _ items: [(String, String)]) -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = "POST"
        r.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data(form(items).utf8)
        return r
    }

    private func token(_ items: [(String, String)]) async throws -> TokenReply {
        let (d, status) = try await Net.send(post(Self.tokenURL, items))
        guard status == 200 else { throw tokenError(status, d) }
        return try JSONDecoder().decode(TokenReply.self, from: d)
    }
}

func errorCode(_ d: Data) -> String {
    let j = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any]
    if let e = j?["error"] as? String { return e }
    let e = j?["error"] as? [String: Any]
    return e?["code"] as? String ?? e?["message"] as? String ?? j?["detail"] as? String ?? "unknown"
}

func tokenError(_ status: Int, _ d: Data) -> LinkError {
    let code = errorCode(d)
    let dead: Set = ["invalid_grant", "invalid_refresh_token", "token_expired", "refresh_token_expired",
                     "refresh_token_invalidated", "refresh_token_reused"]
    if dead.contains(code) { return .signInAgain }
    return status >= 500 ? .temporary(code) : .server(status, code)
}

func chatError(_ status: Int, _ code: String) -> LinkError {
    switch code {
    case "subscription_sharing_usage_limit_exceeded": return .limitReached
    case "subscription_sharing_user_not_eligible": return .notEligible(code)
    case "subscription_sharing_invalid_user": return .signInAgain
    default: break
    }
    switch status {
    case 401: return .signInAgain
    case 403: return .notEligible(code)
    case 429: return .limitReached
    case 500...: return .temporary(code)
    default: return .server(status, code)
    }
}


/// Collects a streamed answer. Only `response.completed` counts as finished.
struct StreamReader {
    var failure: (Int, String) -> LinkError = chatError
    private(set) var text = ""
    private(set) var done = false

    mutating func line(_ s: String) throws {
        guard s.hasPrefix("data:"),
              let j = try? JSONSerialization.jsonObject(with: Data(s.dropFirst(5).utf8)) as? [String: Any]
        else { return }
        switch j["type"] as? String {
        case "response.output_text.delta": text += j["delta"] as? String ?? ""
        case "response.completed": done = true
        case "response.failed":
            let e = (j["response"] as? [String: Any])?["error"] as? [String: Any]
            throw failure(500, e?["code"] as? String ?? "unknown")
        case "response.incomplete": throw LinkError.interrupted
        case "error": throw failure(500, j["code"] as? String ?? "unknown")
        default: break
        }
    }

    func finish() throws -> String {
        guard done else { throw LinkError.interrupted }
        return text
    }
}

