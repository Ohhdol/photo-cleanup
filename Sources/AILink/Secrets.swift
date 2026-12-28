import Foundation
import Security

/// Where sign-ins and API keys are kept. The app uses `Keychain`; tests use `MemorySecrets`.
public protocol Secrets: Sendable {
    func exists(_ name: String) -> Bool
    func read(_ name: String) throws -> Data?
    func write(_ name: String, _ value: Data) throws
    func remove(_ name: String) throws
}

/// The Mac's own encrypted password store. Items stay on this Mac: they are not marked for iCloud Keychain.
public struct Keychain: Secrets {
    public struct Failure: Error { public let status: OSStatus }
    let service: String
    public init(service: String = "io.github.ohhdol.photocleanup") { self.service = service }

    private func query(_ name: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: service, kSecAttrAccount: name, kSecAttrSynchronizable: false]
    }
    /// Looks without reading the secret, so macOS has nothing to ask about.
    public func exists(_ name: String) -> Bool {
        var q = query(name); q[kSecReturnAttributes] = true
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess
    }
    public func read(_ name: String) throws -> Data? {
        var q = query(name); q[kSecReturnData] = true; q[kSecMatchLimit] = kSecMatchLimitOne
        var out: CFTypeRef?
        let s = SecItemCopyMatching(q as CFDictionary, &out)
        if s == errSecItemNotFound { return nil }
        guard s == errSecSuccess else { throw Failure(status: s) }
        return out as? Data
    }
    public func write(_ name: String, _ value: Data) throws {
        var s = SecItemUpdate(query(name) as CFDictionary, [kSecValueData: value] as CFDictionary)
        if s == errSecItemNotFound {
            var q = query(name)
            q[kSecValueData] = value
            q[kSecAttrLabel] = "Photo Cleanup"
            q[kSecAttrAccessible] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            s = SecItemAdd(q as CFDictionary, nil)
        }
        guard s == errSecSuccess else { throw Failure(status: s) }
    }
    public func remove(_ name: String) throws {
        let s = SecItemDelete(query(name) as CFDictionary)
        guard s == errSecSuccess || s == errSecItemNotFound else { throw Failure(status: s) }
    }
}

public final class MemorySecrets: Secrets, @unchecked Sendable {
    private let lock = NSLock()
    private var all: [String: Data] = [:]
    public init() {}
    public func exists(_ name: String) -> Bool { read(name) != nil }
    public func read(_ name: String) -> Data? { lock.withLock { all[name] } }
    public func write(_ name: String, _ value: Data) { lock.withLock { all[name] = value } }
    public func remove(_ name: String) { lock.withLock { all[name] = nil } }
}
