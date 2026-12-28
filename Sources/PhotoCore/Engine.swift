import Foundation

/// The candidates of one criterion. In grouped ones, the photo suggested for keeping comes first.
public struct Category: Sendable, Identifiable, Equatable {
    public var criterion: Criterion
    public var groups: [[String]] = []
    public var flat: [String] = []
    public var id: String { criterion.id }
    /// Photos the app would suggest discarding; never includes the one suggested for keeping.
    public var suggested: [String] { criterion.isGrouped ? groups.flatMap { $0.dropFirst() } : flat }
    public var count: Int { suggested.count }
}

public struct Engine: Sendable {
    public let items: [String: Item]
    public let pairs: [Pair]
    public init(items: [Item], pairs: [Pair]) {
        self.items = Dictionary(items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        self.pairs = pairs
    }

    public func without(_ ids: Set<String>) -> Engine {
        Engine(items: items.values.filter { !ids.contains($0.id) }, pairs: pairs.filter { !ids.contains($0.a) && !ids.contains($0.b) })
    }

    // MARK: Groups

    private func stem(_ n: String) -> Substring { (n.split(separator: ".").first ?? "").split(separator: "(").first ?? "" }

    func isSame(_ p: Pair) -> Bool {
        guard !p.added, let a = items[p.a], let b = items[p.b] else { return false }
        if a.textHeavy || b.textHeavy { return p.block < 0.3 }
        if p.seconds > 60 { return p.block < 12 && p.likeness >= 0.994 }
        let hi = max(a.photo.pixels, b.photo.pixels), lo = min(a.photo.pixels, b.photo.pixels)
        if p.seconds < 1, !stem(a.photo.name).isEmpty, stem(a.photo.name) == stem(b.photo.name), hi > 1.2 * lo, p.block < 10 { return true }
        return p.block < 0.7 || (p.block < 2 && p.seconds < 0.01 && hi != lo)
    }

    func isSimilar(_ p: Pair, _ c: Criterion) -> Bool {
        guard let a = items[p.a], let b = items[p.b], !a.textHeavy, !b.textHeavy else { return false }
        return p.seconds <= c.maxSeconds && p.block < 30 * (1 + 0.25 * Double(c.strength))
            && p.likeness >= 0.95 - 0.01 * Double(c.strength)
    }

    /// Best first. The best of each group is what the app recommends keeping.
    private func grouped(_ edges: [Pair], skip: Set<String> = [], better: (Item, Item) -> Bool) -> [[String]] {
        var next: [String: Set<String>] = [:]
        for e in edges where !skip.contains(e.a) && !skip.contains(e.b) {
            next[e.a, default: []].insert(e.b)
            next[e.b, default: []].insert(e.a)
        }
        var seen = Set<String>(), out: [[String]] = []
        for i in next.keys.compactMap({ items[$0] }).sorted(by: better) where !seen.contains(i.id) {
            let rest = next[i.id]!.filter { !seen.contains($0) && !items[$0]!.photo.favourite }
            seen.insert(i.id)
            guard !rest.isEmpty else { continue }
            seen.formUnion(rest)
            out.append([i.id] + rest.sorted { (items[$0]!.photo.date, $0) < (items[$1]!.photo.date, $1) })
        }
        return out
    }

    private static func order(_ a: [Double], _ b: [Double], _ x: Item, _ y: Item) -> Bool {
        for (p, q) in zip(a, b) where p != q { return p > q }
        return x.id < y.id
    }
    private func sameKey(_ i: Item) -> [Double] {
        let p = i.photo
        return [p.favourite ? 1 : 0, p.edited ? 1 : 0, p.albums.isEmpty ? 0 : 1, p.pixels, -p.date]
    }
    private func similarKey(_ i: Item) -> [Double] {
        let p = i.photo, m = i.measure
        return [p.favourite ? 1 : 0, p.edited ? 1 : 0, p.albums.isEmpty ? 0 : 1, p.pixels >= 6e6 ? 1 : 0,
                m.score + 0.5 * min(max(m.crete, 0), 0.7), p.pixels]
    }

    private func sameGroups() -> [[String]] {
        grouped(pairs.filter(isSame)) { Self.order(sameKey($0), sameKey($1), $0, $1) }
    }

    private func infoDiffers(_ g: [String]) -> Bool {
        let k = items[g[0]]!.photo
        return g.dropFirst().contains {
            let x = items[$0]!.photo
            return abs(x.date - k.date) > 3600 || (x.lat != nil && k.lat == nil) || !Set(x.albums).isSubset(of: k.albums)
        }
    }

    // MARK: Categories

    public func categories(_ criteria: [Criterion], now: Date = Date()) -> [Category] {
        let same = sameGroups(), extras = Set(same.flatMap { $0.dropFirst() })
        let single = items.values.filter { !$0.photo.favourite }
        return criteria.map { c in
            var r = Category(criterion: c)
            func ok(_ i: Item) -> Bool { c.filter.passes(i, now: now) }
            // A filter on a grouped criterion must hold for the photos offered, not for the one kept.
            func trimmed(_ g: [[String]]) -> [[String]] {
                g.map { [$0[0]] + $0.dropFirst().filter { ok(items[$0]!) } }.filter { $0.count > 1 }
            }
            let newest = { (a: [String], b: [String]) in (items[a[0]]!.photo.date, a[0]) > (items[b[0]]!.photo.date, b[0]) }
            func by(_ key: (Item) -> Double, _ keep: (Item) -> Bool) -> [String] {
                single.filter { keep($0) && ok($0) }.sorted { (key($0), $0.id) < (key($1), $1.id) }.map(\.id)
            }
            func plain(_ i: Item) -> Bool { !extras.contains(i.id) && !i.photo.screenshot }
            func readable(_ i: Item) -> Bool { i.textHeavy || (i.measure.utility && i.measure.score > -0.3) }
            let s = Double(c.strength)
            func blurry(_ i: Item) -> Bool {
                let m = i.measure
                return !isDark(m, 0) && !readable(i)
                    && ((isBlurry(m, c.kind == .blur ? c.strength : 0) && m.score < 0.1) || (m.faces > 0 && m.score < -0.4 + (c.kind == .blur ? 0.1 * s : 0)))
            }
            switch c.kind {
            case .same: r.groups = trimmed(same.filter { !infoDiffers($0) }).sorted(by: newest)
            case .sameButDifferent: r.groups = trimmed(same.filter(infoDiffers)).sorted(by: newest)
            case .similar:
                r.groups = trimmed(grouped(pairs.filter { isSimilar($0, c) }, skip: extras) { Self.order(similarKey($0), similarKey($1), $0, $1) })
                    .sorted { ($1.count, $0[0]) < ($0.count, $1[0]) }
            case .blur: r.flat = by({ $0.measure.score }) { plain($0) && blurry($0) }
            case .unclear:
                r.flat = by({ $0.measure.score }) {
                    plain($0) && !isDark($0.measure, 0) && !readable($0) && !blurry($0)
                        && $0.measure.faces == 0 && $0.measure.score < -0.2 + 0.1 * s
                }
            case .dark: r.flat = by({ $0.measure.sd }) { plain($0) && isDark($0.measure, c.strength) }
            case .screenshot: r.flat = by({ $0.photo.date }) { $0.photo.screenshot }
            case .custom: r.flat = c.filter.isEmpty ? [] : by({ $0.photo.date }) { _ in true }
            }
            return r
        }
    }

    /// Groups that would lose every photo if these picks were deleted.
    public func emptied(_ categories: [Category], picks: Set<String>) -> [[String]] {
        var seen = Set<Set<String>>()
        return categories.flatMap(\.groups).filter { $0.allSatisfy(picks.contains) && seen.insert(Set($0)).inserted }
    }
}
