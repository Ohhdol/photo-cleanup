import Foundation
import Network

/// Waits on 127.0.0.1 for the browser to come back after sign-in.
final class Loopback: @unchecked Sendable {
    private let queue = DispatchQueue(label: "loopback")
    private let listener: NWListener
    private let state: String
    private var waiter: CheckedContinuation<URL, Error>?
    private var result: Result<URL, Error>?

    /// Requests without this one-time `state` are ignored, so another web page cannot end or fake a sign-in.
    init(state: String) throws {
        self.state = state
        let p = NWParameters.tcp
        p.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: .any)
        listener = try NWListener(using: p)
    }

    func start() async throws -> String {
        listener.newConnectionHandler = { [weak self] in self?.serve($0) }
        let once = Once()
        try await withCheckedThrowingContinuation { (k: CheckedContinuation<Void, Error>) in
            listener.stateUpdateHandler = { s in
                switch s {
                case .ready: once.run { k.resume() }
                case .failed(let e): once.run { k.resume(throwing: e) }
                default: break
                }
            }
            listener.start(queue: queue)
        }
        return "http://127.0.0.1:\(listener.port!.rawValue)\(Attempt.path)"
    }

    func wait(timeout: Double = 600) async throws -> URL {
        defer { listener.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { k in
                queue.async {
                    if let r = self.result { k.resume(with: r); return }
                    self.waiter = k
                    self.queue.asyncAfter(deadline: .now() + timeout) { self.finish(.failure(LinkError.interrupted)) }
                }
            }
        } onCancel: { queue.async { self.finish(.failure(CancellationError())) } }
    }

    private func finish(_ r: Result<URL, Error>) {
        guard result == nil else { return }
        result = r
        waiter?.resume(with: r)
        waiter = nil
    }

    private func serve(_ c: NWConnection) {
        c.start(queue: queue)
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ got: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] d, _, done, e in
            guard let self else { return }
            let all = got + (d ?? Data())
            guard all.range(of: Data("\r\n\r\n".utf8)) != nil else {
                if done || e != nil || all.count > 65536 { c.cancel() } else { self.read(c, all) }
                return
            }
            let line = String(decoding: all.prefix { $0 != 13 }, as: UTF8.self).split(separator: " ")
            let url = line.count > 1 && line[0] == "GET" ? URL(string: "http://127.0.0.1" + line[1]) : nil
            let hit = url?.path == Attempt.path && url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first { $0.name == "state" }?.value == self.state
            let body = hit ? "<!doctype html><meta charset=utf-8><title>Photo Cleanup</title><body style='font:18px -apple-system;text-align:center;margin-top:20vh'>You can close this window and go back to Photo Cleanup.<br>이 창을 닫고 사진 정리 앱으로 돌아가세요." : ""
            let head = "HTTP/1.1 \(hit ? "200 OK" : "404 Not Found")\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.utf8.count)\r\nConnection: close\r\n\r\n"
            c.send(content: Data((head + body).utf8), completion: .contentProcessed { _ in
                c.cancel()
                if hit, let url { self.finish(.success(url)) }
            })
        }
    }
}

private final class Once: @unchecked Sendable {
    private var done = false
    private let lock = NSLock()
    func run(_ f: () -> Void) {
        lock.lock(); let first = !done; done = true; lock.unlock()
        if first { f() }
    }
}
