import CoreGraphics
import Foundation
import PhotoCore

struct Progress: Sendable, Equatable {
    enum Step: Sendable { case reading, measuring, comparing }
    var step = Step.reading
    var done = 0
    var total = 0
}
struct Analysis: Sendable {
    var engine: Engine
    var unseen: Int        // no preview could be loaded; tried again next time
}

struct Analyzer: Sendable {
    let source: any PhotoSource

    /// Vision blocks its thread while waiting for its own workers. On Swift's shared threads that can
    /// stop everything, so it gets a queue of its own.
    private static let eyes: OperationQueue = { let q = OperationQueue(); q.maxConcurrentOperationCount = 4; q.qualityOfService = .userInitiated; return q }()
    private static func look(_ im: CGImage) async -> Measure? {
        await withCheckedContinuation { k in eyes.addOperation { k.resume(returning: autoreleasepool { try? measure(im) }) } }
    }

    /// Runs `work` over `list`, a few at a time, handing results over in batches.
    private func each<R: Sendable>(_ list: [Photo], _ work: @escaping @Sendable (Photo) async -> R?, save: ([(Photo, R)]) -> Void,
                                   progress: @Sendable (Int) -> Void) async throws -> Int {
        var missing = 0, finished = 0, batch: [(Photo, R)] = [], next = list.makeIterator()
        try await withThrowingTaskGroup(of: (Photo, R?).self) { g in
            func add() { if let p = next.next() { g.addTask { (p, await work(p)) } } }
            // More than `eyes` can take, so that a few slow iCloud downloads do not hold up the rest.
            for _ in 0..<12 { add() }
            while let (p, r) = try await g.next() {
                if Task.isCancelled { g.cancelAll(); break }
                if let r { batch.append((p, r)) } else { missing += 1 }
                finished += 1
                if batch.count >= 40 { save(batch); batch = [] }
                progress(finished)
                add()
            }
        }
        save(batch)
        try Task.checkCancellation()
        return missing
    }

    func run(_ progress: @escaping @Sendable (Progress) -> Void) async throws -> Analysis {
        progress(Progress())
        let source = source, cache = try Cache(source.folder.appending(path: "measure.db"))
        let photos = await source.photos()
        var known = cache.measures(photos)
        let todo = photos.filter { known[$0.id] == nil }, had = photos.count - todo.count
        progress(Progress(step: .measuring, done: had, total: photos.count))
        let unseen = try await each(todo, { p -> Measure? in
            if let im = await source.preview(p.id), let m = await Self.look(im) {
                guard m.doubtful, let larger = await source.image(p.id, side: 640) else { return m }
                return await Self.look(larger) ?? m
            }
            guard let im = await source.image(p.id, side: 640) else { return nil }
            return await Self.look(im)
        }, save: { rows in cache.save(rows); for (p, m) in rows { known[p.id] = m } },
           progress: { progress(Progress(step: .measuring, done: had + $0, total: photos.count)) })

        progress(Progress(step: .comparing))
        var items = photos.compactMap { p in known[p.id].map { Item(p, $0) } }
        let likely = likelyPairs(items) { Task.isCancelled }
        try Task.checkCancellation()
        let need = Set(likely.flatMap { [items[$0.0].id, items[$0.1].id] })
        var fine = cache.fines(photos)
        let look = photos.filter { need.contains($0.id) && fine[$0.id] == nil }
        _ = try await each(look, { p -> Fine? in
                                 if let im = await source.preview(p.id) { return Fine(im) }
                                 return await source.image(p.id, side: 640).map { Fine($0) }
                             },
                           save: { rows in cache.save(fine: rows); for (p, f) in rows { fine[p.id] = f } },
                           progress: { progress(Progress(step: .comparing, done: $0, total: look.count)) })

        var big = cache.fines(photos, large: true)
        let suspects = Set(closePairs(items, likely) { fine[$0] }.filter(\.mayBeSame).flatMap { [$0.a, $0.b] })
        let closer = photos.filter { suspects.contains($0.id) && big[$0.id] == nil }
        _ = try await each(closer, { p -> (Measure, Fine)? in
            guard let im = await source.image(p.id, side: 640), let m = await Self.look(im) else { return nil }
            return (m, Fine(im))
        }, save: { rows in
            cache.save(rows.map { ($0.0, $0.1.0) })
            cache.save(fine: rows.map { ($0.0, $0.1.1) }, large: true)
            for (p, r) in rows { known[p.id] = r.0; big[p.id] = r.1 }
        }, progress: { progress(Progress(step: .comparing, done: $0, total: closer.count)) })

        let names = await source.names(Array(need))
        for i in items.indices {
            let id = items[i].id
            if let n = names[id] { items[i].photo.name = n }
            if let m = known[id] { items[i].measure = m }
        }
        // Only pictures of the same size are compared with each other.
        let first = closePairs(items, likely) { fine[$0] }
        let second = Dictionary(closePairs(items, likely) { big[$0] }.map { ([$0.a, $0.b], $0) }, uniquingKeysWith: { a, _ in a })
        return Analysis(engine: Engine(items: items, pairs: first.map { second[[$0.a, $0.b]] ?? $0 }), unseen: unseen)
    }
}
