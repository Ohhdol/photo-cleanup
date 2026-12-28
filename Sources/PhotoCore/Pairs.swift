import Accelerate
import Foundation

public struct Pair: Codable, Sendable, Equatable {
    public var a: String, b: String
    public var seconds: Double, likeness: Double, block: Double
    public var added: Bool              // a caption or sticker on only one of them
    public init(a: String, b: String, seconds: Double, likeness: Double, block: Double, added: Bool = false) {
        (self.a, self.b, self.seconds, self.likeness, self.block, self.added) = (a, b, seconds, likeness, block, added)
    }

    /// Might be the same photo. Small previews of one photo differ slightly from each other, enough to hide
    /// most duplicates, so these pairs must be compared again with larger pictures.
    public var mayBeSame: Bool {
        block < (seconds < 1 ? 25 : 8) || (seconds > 60 && likeness > 0.985)
    }
}

/// The longest gap a "similar" criterion may be set to.
public let longestGap = 600.0

/// Every pair of photos that looks alike at 32 x 32. Compares all photos with all photos.
public func likelyPairs(_ items: [Item], isCancelled: () -> Bool = { false }) -> [(Int, Int)] {
    let D = 1024, use = items.indices.filter { items[$0].measure.sd > 6 && items[$0].measure.signature.count == D }
    let n = use.count
    guard n > 1 else { return [] }
    var X = [Float](repeating: 0, count: n * D)
    for (r, i) in use.enumerated() {
        let s = items[i].measure.signature
        let mean = Float(s.reduce(0) { $0 + Int($1) }) / Float(D)
        var norm: Float = 0
        for k in 0..<D { let v = Float(s[k]) - mean; X[r * D + k] = v; norm += v * v }
        norm = max(norm.squareRoot(), 1e-3)
        for k in 0..<D { X[r * D + k] /= norm }
    }
    var XT = [Float](repeating: 0, count: n * D)
    vDSP_mtrans(X, 1, &XT, 1, vDSP_Length(D), vDSP_Length(n))
    var out: [(Int, Int)] = []
    let B = 1000
    var M = [Float](repeating: 0, count: B * n)
    for s in stride(from: 0, to: n, by: B) {
        if isCancelled() { return [] }
        let b = min(B, n - s)
        X.withUnsafeBufferPointer { vDSP_mmul($0.baseAddress! + s * D, 1, XT, 1, &M, 1, vDSP_Length(b), vDSP_Length(n), vDSP_Length(D)) }
        M.withUnsafeBufferPointer { p in
            for r in 0..<b { for c in (s + r + 1)..<max(n, s + r + 1) {
                let v = p[r * n + c]
                if v >= 0.96, v >= 0.985 || abs(items[use[s + r]].photo.date - items[use[c]].photo.date) <= longestGap {
                    out.append((use[s + r], use[c]))
                }
            } }
        }
    }
    return out
}

public func closePairs(_ items: [Item], _ likely: [(Int, Int)], fine: (String) -> Fine?) -> [Pair] {
    likely.compactMap { i, j in
        guard let a = fine(items[i].id), let b = fine(items[j].id), let c = compare(a, b) else { return nil }
        return Pair(a: items[i].id, b: items[j].id, seconds: abs(items[i].photo.date - items[j].photo.date),
                    likeness: c.likeness, block: c.block, added: c.added)
    }
}
