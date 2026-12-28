import Foundation
import PhotoCore
import SQLite3

/// Measurements already made, so a stopped analysis continues where it was.
final class Cache: @unchecked Sendable {
    private var db: OpaquePointer?
    private let lock = NSLock()
    private static let copy = unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    private static let version = 1      // raise when measuring changes

    init(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw CocoaError(.fileReadCorruptFile) }
        run("pragma journal_mode=wal; pragma synchronous=normal; create table if not exists v\(Self.version)(id text, kind int, modified real, data blob, primary key(id, kind)) without rowid;")
    }
    deinit { sqlite3_close(db) }
    private func run(_ s: String) { sqlite3_exec(db, s, nil, nil, nil) }

    private func save(_ rows: [(String, Double, Data)], kind: Int32) {
        lock.lock(); defer { lock.unlock() }
        run("begin")
        var st: OpaquePointer?
        sqlite3_prepare_v2(db, "insert or replace into v\(Self.version) values(?,?,?,?)", -1, &st, nil)
        for (id, mod, d) in rows {
            sqlite3_bind_text(st, 1, id, -1, Self.copy); sqlite3_bind_int(st, 2, kind); sqlite3_bind_double(st, 3, mod)
            _ = d.withUnsafeBytes { sqlite3_bind_blob(st, 4, $0.baseAddress, Int32(d.count), Self.copy) }
            sqlite3_step(st); sqlite3_reset(st)
        }
        sqlite3_finalize(st)
        run("commit")
    }

    private func load(kind: Int32, _ each: (String, Double, Data) -> Void) {
        lock.lock(); defer { lock.unlock() }
        var st: OpaquePointer?
        sqlite3_prepare_v2(db, "select id, modified, data from v\(Self.version) where kind=\(kind)", -1, &st, nil)
        while sqlite3_step(st) == SQLITE_ROW {
            let n = Int(sqlite3_column_bytes(st, 2))
            each(String(cString: sqlite3_column_text(st, 0)), sqlite3_column_double(st, 1), n == 0 ? Data() : Data(bytes: sqlite3_column_blob(st, 2), count: n))
        }
        sqlite3_finalize(st)
    }

    func save(_ rows: [(Photo, Measure)]) {
        let e = PropertyListEncoder(); e.outputFormat = .binary
        save(rows.compactMap { p, m in
            var m = m; let sig = Data(m.signature); m.signature = []
            return (try? e.encode(m)).map { (p.id, p.modified, sig + $0) }
        }, kind: 0)
    }
    func measures(_ photos: [Photo]) -> [String: Measure] {
        let mod = Dictionary(photos.map { ($0.id, $0.modified) }, uniquingKeysWith: { a, _ in a })
        var r: [String: Measure] = [:]
        load(kind: 0) { id, t, d in
            guard mod[id] == t, d.count > 1024, var m = try? PropertyListDecoder().decode(Measure.self, from: Data(d.dropFirst(1024))) else { return }
            m.signature = [UInt8](d.prefix(1024)); r[id] = m
        }
        return r
    }

    /// `large` ones come from a larger picture than the preview on this Mac.
    func save(fine rows: [(Photo, Fine)], large: Bool = false) {
        save(rows.map { p, f in (p.id, p.modified, withUnsafeBytes(of: f.aspect) { Data($0) } + Data(f.grey)) }, kind: large ? 2 : 1)
    }
    func fines(_ photos: [Photo], large: Bool = false) -> [String: Fine] {
        let mod = Dictionary(photos.map { ($0.id, $0.modified) }, uniquingKeysWith: { a, _ in a })
        var r: [String: Fine] = [:]
        load(kind: large ? 2 : 1) { id, t, d in
            guard mod[id] == t, d.count == 16392 else { return }
            r[id] = Fine(grey: [UInt8](d.dropFirst(8)), aspect: d.withUnsafeBytes { $0.loadUnaligned(as: Double.self) })
        }
        return r
    }
}
