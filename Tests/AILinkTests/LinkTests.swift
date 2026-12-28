import Foundation
import Security
import Testing
@testable import AILink

private func attempt(client: String? = nil) -> Attempt {
    Attempt(clientID: client, hostID: "urn:uuid:h", idTokenHint: "old", redirectURI: "http://127.0.0.1:5000/auth/callback", state: "S", nonce: "N")
}
private func query(_ u: URL) -> [String: String] {
    Dictionary(uniqueKeysWithValues: URLComponents(url: u, resolvingAgainstBaseURL: false)!.queryItems!.map { ($0.name, $0.value!) })
}
private func cb(_ q: String) -> URL { URL(string: "http://127.0.0.1/auth/callback?" + q)! }

@Test func pkceMatchesRFC7636() {
    #expect(Attempt.challenge("dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk") == "E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM")
}

@Test func firstSignInRegisters() {
    let q = query(attempt().authorizeURL(appName: "Photo Cleanup"))
    #expect(q["client_id"] == "dynamic_agent_client" && q["agent_name_hint"] == "Photo Cleanup")
    #expect(q["id_token_hint"] == nil && q["code_challenge_method"] == "S256" && q["resource"] == "https://api.openai.com/v1")
    #expect(q["scope"]!.contains("chatgpt.tokens.use.direct") && q["redirect_uri"] == "http://127.0.0.1:5000/auth/callback")
}

@Test func laterSignInReusesRegistration() {
    let q = query(attempt(client: "oaiapp_1").authorizeURL(appName: "Photo Cleanup"))
    #expect(q["client_id"] == "oaiapp_1" && q["agent_name_hint"] == nil && q["id_token_hint"] == "old")
}

@Test func callbackChecks() throws {
    let ok = try attempt().accept(callback: cb("code=C&state=S&client_id=oaiapp_1"))
    #expect(ok.code == "C" && ok.clientID == "oaiapp_1")
    #expect(try attempt(client: "oaiapp_1").accept(callback: cb("code=C&state=S")).clientID == "oaiapp_1")
    #expect(throws: LinkError.denied) { try attempt().accept(callback: cb("error=access_denied&state=S")) }
    #expect(throws: LinkError.badCallback("state")) { try attempt().accept(callback: cb("error=access_denied&state=X")) }
    #expect(throws: LinkError.self) { try attempt().accept(callback: cb("code=C&state=S")) }
    #expect(throws: LinkError.self) { try attempt().accept(callback: cb("code=C&state=S&client_id=dynamic_agent_client")) }
    #expect(throws: LinkError.self) { try attempt(client: "oaiapp_1").accept(callback: cb("code=C&state=S&client_id=oaiapp_2")) }
}

@Test func signInIsKeptAndHostIDStays() throws {
    let s = Store(MemorySecrets())
    var c = try s.load()
    #expect(try s.load().hostID == c.hostID)
    c.accessToken = "x"
    try s.save(c)
    #expect(try s.load() == c)
}

@Test func keychainRoundTrip() throws {
    let k = Keychain(service: "photocleanup-test-" + UUID().uuidString)
    defer { try? k.remove("a") }
    #expect(try k.read("a") == nil)
    try k.write("a", Data("one".utf8)); try k.write("a", Data("two".utf8))
    #expect(try k.read("a") == Data("two".utf8))
    try k.remove("a"); try k.remove("a")
    #expect(try k.read("a") == nil)
}

@Test func wrongKeysAreStoppedBeforeSending() throws {
    let tail = String(repeating: "a", count: 40)
    #expect(try KeyKind.claude.check("  sk-ant-api03-\(tail)\n") == "sk-ant-api03-\(tail)")
    #expect(try KeyKind.openai.check("sk-proj-\(tail)") == "sk-proj-\(tail)")
    #expect(throws: LinkError.badKey(.empty)) { try KeyKind.openai.check("  ") }
    #expect(throws: LinkError.badKey(.otherProvider)) { try KeyKind.openai.check("sk-ant-api03-\(tail)") }
    #expect(throws: LinkError.badKey(.otherProvider)) { try KeyKind.claude.check("sk-proj-\(tail)") }
    #expect(throws: LinkError.badKey(.subscriptionToken)) { try KeyKind.claude.check("sk-ant-oat01-\(tail)") }
    #expect(throws: LinkError.badKey(.adminKey)) { try KeyKind.claude.check("sk-ant-admin01-\(tail)") }
    #expect(throws: LinkError.badKey(.shape)) { try KeyKind.openai.check("sk-\(tail)\r\nX-Other: 1") }
}

@Test func onlyKnownAddressesAreAllowed() {
    func ok(_ u: String) -> Bool { (try? Net.check(URLRequest(url: URL(string: u)!))) != nil }
    #expect(ok("https://api.anthropic.com/v1/messages") && ok("https://api.openai.com/v1/models"))
    #expect(!ok("http://api.openai.com/v1/models") && !ok("https://api.openai.com.evil.com/") && !ok("https://x@api.openai.com/") && !ok("https://api.openai.com:444/"))
    #expect(Net.session.configuration.urlCache == nil && Net.session.configuration.httpCookieStorage == nil)
}

@Test func claudeStreamAndErrors() throws {
    var r = ClaudeReader()
    try r.line(#"data: {"type":"content_block_delta","delta":{"type":"thinking_delta","thinking":"hidden"}}"#)
    try r.line(#"data: {"type":"content_block_delta","delta":{"type":"text_delta","text":"Hi"}}"#)
    #expect(throws: LinkError.interrupted) { try r.finish() }
    try r.line(#"data: {"type":"message_delta","delta":{"stop_reason":"end_turn"}}"#); try r.line(#"data: {"type":"message_stop"}"#)
    #expect(try r.finish() == "Hi")
    var no = ClaudeReader()
    try no.line(#"data: {"type":"message_delta","delta":{"stop_reason":"refusal"}}"#); try no.line(#"data: {"type":"message_stop"}"#)
    #expect(throws: LinkError.refused) { try no.finish() }
    #expect(claudeError(401, "x") == .keyRefused && claudeError(402, "x") == .noCredit && claudeError(529, "overloaded_error") == .temporary("overloaded_error"))
    #expect(openAIKeyError(429, "insufficient_quota") == .noCredit && openAIKeyError(429, "x") == .limitReached)
}

@Test func modelListsPutTheDefaultFirst() throws {
    let c = #"{"data":[{"id":"old","capabilities":{"thinking":{"types":{"adaptive":{"supported":false}}}}},{"id":"b","display_name":"B","capabilities":{"thinking":{"types":{"adaptive":{"supported":true}}}}},{"id":"claude-opus-5-6","capabilities":{"thinking":{"types":{"adaptive":{"supported":true}}}}}]}"#
    #expect(try ClaudeProvider.parse(Data(c.utf8)).map(\.id) == ["claude-opus-5-6", "b"])
    let o = #"{"data":[{"id":"gpt-6-luna"},{"id":"gpt-6.3-astra"},{"id":"gpt-image-3"},{"id":"whisper-1"}]}"#
    #expect(try OpenAIKeyProvider.parse(Data(o.utf8)).map(\.id) == ["gpt-6.3-astra", "gpt-6-luna"])
}

@Test func streamNeedsCompleted() throws {
    var r = StreamReader()
    try r.line("event: x"); try r.line(#"data: {"type":"response.output_text.delta","delta":"안녕"}"#)
    #expect(throws: LinkError.interrupted) { try r.finish() }
    try r.line(#"data: {"type":"response.completed"}"#)
    #expect(try r.finish() == "안녕")
}

@Test func errorsAreNamed() {
    var r = StreamReader()
    #expect(throws: LinkError.limitReached) {
        try r.line(#"data: {"type":"response.failed","response":{"error":{"code":"subscription_sharing_usage_limit_exceeded"}}}"#)
    }
    #expect(chatError(403, errorCode(Data(#"{"detail":"region"}"#.utf8))) == .notEligible("region"))
    #expect(tokenError(400, Data(#"{"error":"invalid_grant"}"#.utf8)) == .signInAgain)
    #expect(tokenError(503, Data()) == .temporary("unknown"))
}

@Test func idTokenIsVerified() throws {
    let priv = SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeRSA, kSecAttrKeySizeInBits: 2048] as CFDictionary, nil)!
    let der = SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(priv)!, nil)! as Data
    // PKCS#1 for a 2048-bit key: 30 82 .. .. 02 82 01 01 00 <256 bytes> 02 03 01 00 01
    let n = der.subdata(in: 9..<265)
    let keys = JWKS(keys: [.init(kty: "RSA", kid: "k", n: n.base64URL, e: "AQAB")])
    func make(_ body: String, alg: String = "RS256") -> String {
        let s = Data(#"{"alg":"\#(alg)","kid":"k"}"#.utf8).base64URL + "." + Data(body.utf8).base64URL
        return s + "." + (SecKeyCreateSignature(priv, .rsaSignatureMessagePKCS1v15SHA256, Data(s.utf8) as CFData, nil)! as Data).base64URL
    }
    func check(_ t: String) throws -> IDClaims {
        try verifyIDToken(t, keys: keys, issuer: "I", clientID: "oaiapp_1", nonce: "N", now: Date(timeIntervalSince1970: 1000))
    }
    let good = make(#"{"iss":"I","sub":"u","aud":"oaiapp_1","exp":2000,"nonce":"N"}"#)
    #expect(try check(good).sub == "u")
    var p = good.split(separator: ".").map(String.init)
    p[1] = Data(#"{"iss":"I","sub":"evil","aud":"oaiapp_1","exp":2000,"nonce":"N"}"#.utf8).base64URL
    #expect(throws: LinkError.badIDToken("signature")) { try check(p.joined(separator: ".")) }
    #expect(throws: LinkError.badIDToken("expired")) { try check(make(#"{"iss":"I","sub":"u","aud":"oaiapp_1","exp":900,"nonce":"N"}"#)) }
    #expect(throws: LinkError.badIDToken("nonce")) { try check(make(#"{"iss":"I","sub":"u","aud":["oaiapp_1"],"exp":2000,"nonce":"X"}"#)) }
    #expect(throws: LinkError.badIDToken("audience")) { try check(make(#"{"iss":"I","sub":"u","aud":"other","exp":2000,"nonce":"N"}"#)) }
    #expect(throws: LinkError.badIDToken("alg none")) { try check(make("{}", alg: "none")) }
}

@Test func loopbackReceivesCallback() async throws {
    let l = try Loopback(state: "S")
    let uri = try await l.start()
    async let got = l.wait(timeout: 10)
    let miss = try await URLSession.shared.data(from: URL(string: uri.replacingOccurrences(of: "/auth/callback", with: "/favicon.ico"))!)
    #expect((miss.1 as! HTTPURLResponse).statusCode == 404)
    let forged = try await URLSession.shared.data(from: URL(string: uri + "?code=X&state=guess")!)
    #expect((forged.1 as! HTTPURLResponse).statusCode == 404)
    let page = try await URLSession.shared.data(from: URL(string: uri + "?code=C&state=S")!)
    #expect((page.1 as! HTTPURLResponse).statusCode == 200)
    #expect(try await got.query() == "code=C&state=S")
}

/// Goes online with made-up keys: LIVE=1 ./test.sh
@Test(.enabled(if: ProcessInfo.processInfo.environment["LIVE"] != nil), arguments: KeyKind.allCases)
func aRefusedKeyIsNotSaved(_ k: KeyKind) async throws {
    let keys = Keys(MemorySecrets()), fake = (k == .claude ? "sk-ant-api03-" : "sk-proj-") + String(repeating: "0", count: 40)
    await #expect(throws: LinkError.keyRefused) { try await keys.save(fake, for: k) }
    #expect(!keys.has(k))
}
