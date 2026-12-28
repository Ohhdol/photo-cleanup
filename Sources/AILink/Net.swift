import Foundation

/// The only way out of the app. Keeps nothing on disk, talks to three hosts, and never follows a redirect,
/// so a key cannot be carried to another address.
enum Net {
    static let hosts: Set = ["auth.openai.com", "api.openai.com", "api.anthropic.com"]

    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ s: URLSession, task: URLSessionTask, willPerformHTTPRedirection r: HTTPURLResponse,
                        newRequest: URLRequest) async -> URLRequest? { nil }
    }
    static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.urlCache = nil
        c.httpCookieStorage = nil
        c.urlCredentialStorage = nil
        c.tlsMinimumSupportedProtocolVersion = .TLSv12
        return URLSession(configuration: c, delegate: NoRedirect(), delegateQueue: nil)
    }()

    static func check(_ r: URLRequest) throws {
        guard let u = r.url, u.scheme == "https", let h = u.host(), hosts.contains(h), u.port == nil, u.user() == nil else { throw LinkError.blockedAddress }
    }
    static func send(_ r: URLRequest) async throws -> (Data, Int) {
        try check(r)
        let (d, res) = try await session.data(for: r)
        return (d, (res as! HTTPURLResponse).statusCode)
    }
    /// Sends a streaming request and hands each line to `line`.
    static func stream(_ r: URLRequest, failed: (Int, Data) -> LinkError, line: (String) throws -> Void) async throws {
        try check(r)
        let (bytes, res) = try await session.bytes(for: r)
        let status = (res as! HTTPURLResponse).statusCode
        guard status == 200 else {
            var d = Data()
            for try await x in bytes.prefix(65536) { d.append(x) }
            throw failed(status, d)
        }
        for try await l in bytes.lines { try line(l) }
    }
}
