import Foundation
import Security

struct JWKS: Decodable {
    struct Key: Decodable { var kty: String; var kid: String?; var n: String?; var e: String? }
    var keys: [Key]
}

struct IDClaims: Decodable, Equatable {
    var iss: String
    var sub: String
    var exp: Double
    var nonce: String?
    var aud: [String]

    enum K: String, CodingKey { case iss, sub, exp, nonce, aud }
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: K.self)
        iss = try c.decode(String.self, forKey: .iss)
        sub = try c.decode(String.self, forKey: .sub)
        exp = try c.decode(Double.self, forKey: .exp)
        nonce = try c.decodeIfPresent(String.self, forKey: .nonce)
        aud = try (try? c.decode([String].self, forKey: .aud)) ?? [c.decode(String.self, forKey: .aud)]
    }
}

func verifyIDToken(_ token: String, keys: JWKS, issuer: String, clientID: String, nonce: String,
                   now: Date = Date()) throws -> IDClaims {
    struct Header: Decodable { var alg: String; var kid: String? }
    let parts = token.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
    guard parts.count == 3, let h = Data(base64URL: parts[0]), let body = Data(base64URL: parts[1]),
          let sig = Data(base64URL: parts[2]), let head = try? JSONDecoder().decode(Header.self, from: h)
    else { throw LinkError.badIDToken("format") }
    guard head.alg == "RS256" else { throw LinkError.badIDToken("alg \(head.alg)") }
    guard let jwk = keys.keys.first(where: { $0.kty == "RSA" && $0.kid == head.kid }),
          let n = jwk.n.flatMap(Data.init(base64URL:)), let e = jwk.e.flatMap(Data.init(base64URL:)),
          let key = rsaKey(n: n, e: e) else { throw LinkError.badIDToken("key") }
    guard SecKeyVerifySignature(key, .rsaSignatureMessagePKCS1v15SHA256,
                                Data("\(parts[0]).\(parts[1])".utf8) as CFData, sig as CFData, nil)
    else { throw LinkError.badIDToken("signature") }
    guard let c = try? JSONDecoder().decode(IDClaims.self, from: body) else { throw LinkError.badIDToken("claims") }
    guard c.iss == issuer else { throw LinkError.badIDToken("issuer") }
    guard c.aud.contains(clientID) else { throw LinkError.badIDToken("audience") }
    guard c.exp > now.timeIntervalSince1970 - 60 else { throw LinkError.badIDToken("expired") }
    guard c.nonce == nonce else { throw LinkError.badIDToken("nonce") }
    return c
}

private func rsaKey(n: Data, e: Data) -> SecKey? {
    func tlv(_ tag: UInt8, _ v: Data) -> Data {
        var len = Data()
        if v.count < 128 { len.append(UInt8(v.count)) } else {
            var c = v.count, b = [UInt8]()
            while c > 0 { b.insert(UInt8(c & 255), at: 0); c >>= 8 }
            len.append(0x80 | UInt8(b.count)); len.append(contentsOf: b)
        }
        return Data([tag]) + len + v
    }
    func int(_ v: Data) -> Data {
        let t = Data(v.drop { $0 == 0 })
        return tlv(2, (t.first ?? 0) >= 0x80 ? Data([0]) + t : t)
    }
    let der = tlv(0x30, int(n) + int(e))
    return SecKeyCreateWithData(der as CFData, [kSecAttrKeyType: kSecAttrKeyTypeRSA,
                                                kSecAttrKeyClass: kSecAttrKeyClassPublic] as CFDictionary, nil)
}
