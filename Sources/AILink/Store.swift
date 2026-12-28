import Foundation

struct Credentials: Codable, Equatable {
    var hostID: String
    var clientID: String?
    var subject: String?
    var idToken: String?
    var accessToken: String?
    var refreshToken: String?
    var scopes: [String] = []
    var expiresAt: Date?
}

/// The ChatGPT sign-in, kept as one secret so that its parts always belong together.
public struct Store: Sendable {
    static let name = "chatgpt"
    let secrets: any Secrets
    public init(_ secrets: any Secrets = Keychain()) { self.secrets = secrets }

    func load() throws -> Credentials {
        guard let d = try secrets.read(Self.name), let saved = try? JSONDecoder().decode(Credentials.self, from: d) else {
            let new = Credentials(hostID: "urn:uuid:" + UUID().uuidString.lowercased())
            try save(new)
            return new
        }
        return saved
    }
    func save(_ c: Credentials) throws { try secrets.write(Self.name, JSONEncoder().encode(c)) }
}
