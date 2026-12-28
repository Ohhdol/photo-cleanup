import CryptoKit
import Foundation

public enum LinkError: Error, Equatable {
    case denied                 // the user pressed cancel in the browser
    case badCallback(String)
    case planNotShared          // signed in, but plan usage was not allowed
    case signInAgain
    case notEligible(String)
    case limitReached
    case temporary(String)
    case server(Int, String)
    case badIDToken(String)
    case interrupted
    case badKey(KeyProblem)      // the pasted key cannot be right
    case keyRefused             // the provider does not accept this key
    case noCredit
    case refused                // the model declined to answer
    case blockedAddress

    public enum KeyProblem: Sendable { case empty, shape, otherProvider, subscriptionToken, adminKey }
}

extension Data {
    var base64URL: String {
        base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    init?(base64URL s: String) {
        var t = s.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        while t.count % 4 != 0 { t += "=" }
        self.init(base64Encoded: t)
    }
}

func randomToken() -> String {
    var g = SystemRandomNumberGenerator()
    return Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &g) }).base64URL
}

func form(_ items: [(String, String)]) -> String {
    var ok = CharacterSet.alphanumerics.intersection(CharacterSet(charactersIn: Unicode.Scalar(0)..<Unicode.Scalar(128)))
    ok.insert(charactersIn: "-._~")
    return items.map { "\($0)=\($1.addingPercentEncoding(withAllowedCharacters: ok)!)" }.joined(separator: "&")
}

/// One attempt to sign in. Values are fresh for every attempt.
struct Attempt {
    static let firstTimeClient = "dynamic_agent_client"
    static let planScope = "chatgpt.tokens.use.direct"
    static let scopes = "openid profile email offline_access resource.invoke \(planScope)"
    static let resource = "https://api.openai.com/v1"
    static let path = "/auth/callback"

    var clientID: String? = nil      // nil on first registration
    var hostID: String
    var idTokenHint: String? = nil
    var redirectURI: String
    var state = randomToken()
    var nonce = randomToken()
    var verifier = randomToken()

    static func challenge(_ verifier: String) -> String {
        Data(SHA256.hash(data: Data(verifier.utf8))).base64URL
    }

    func authorizeURL(appName: String) -> URL {
        var q = [("client_id", clientID ?? Self.firstTimeClient), ("ext_agent_host_id", hostID)]
        if clientID == nil { q.append(("agent_name_hint", appName)) }
        if clientID != nil, let idTokenHint { q.append(("id_token_hint", idTokenHint)) }
        q += [("response_type", "code"), ("redirect_uri", redirectURI), ("scope", Self.scopes),
              ("resource", Self.resource), ("state", state), ("nonce", nonce),
              ("code_challenge_method", "S256"), ("code_challenge", Self.challenge(verifier))]
        return URL(string: "https://auth.openai.com/api/accounts/authorize?" + form(q))!
    }

    /// Checks the browser's answer and returns the code with the client ID to exchange it with.
    func accept(callback: URL) throws -> (code: String, clientID: String) {
        guard callback.path == Self.path else { throw LinkError.badCallback("path") }
        let raw = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        let q = Dictionary(raw.map { ($0.name, $0.value ?? "") }, uniquingKeysWith: { a, _ in a })
        guard q["state"] == state else { throw LinkError.badCallback("state") }
        if let e = q["error"] { throw e == "access_denied" ? LinkError.denied : LinkError.badCallback(e) }
        guard let code = q["code"], !code.isEmpty else { throw LinkError.badCallback("code") }
        if let clientID {
            if let other = q["client_id"], other != clientID { throw LinkError.badCallback("client_id changed") }
            return (code, clientID)
        }
        guard let issued = q["client_id"], !issued.isEmpty, issued != Self.firstTimeClient
        else { throw LinkError.badCallback("no client_id issued") }
        return (code, issued)
    }
}
