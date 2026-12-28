import CoreGraphics
import Foundation
import ImageIO
import PhotoCore
import Testing
import UniformTypeIdentifiers
@testable import CleanApp
import AILink

/// Textured test picture; the same seed gives the same picture.
private func draw(_ seed: Int, to url: URL) {
    let c = CGContext(data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    var n = UInt64(seed) &* 6364136223846793005 &+ 1442695040888963407
    for y in 0..<24 { for x in 0..<32 {
        n = n &* 6364136223846793005 &+ 1442695040888963407
        c.setFillColor(red: CGFloat(n >> 56) / 255, green: CGFloat(n >> 48 & 255) / 255, blue: CGFloat(n >> 40 & 255) / 255, alpha: 1)
        c.fill(CGRect(x: x * 20, y: y * 20, width: 20, height: 20))
    } }
    let d = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(d, c.makeImage()!, nil); CGImageDestinationFinalize(d)
}

private final class Folder {
    let url = FileManager.default.temporaryDirectory.appending(path: "cleanapp-" + UUID().uuidString)
    var photos: [Photo]
    /// a1, a2 are the same picture; b, c are others; s is a screenshot; f is a favourite screenshot.
    init() throws {
        photos = [Photo(id: "a1", date: 1000, width: 5000), Photo(id: "a2", date: 1500), Photo(id: "b", date: 1e6), Photo(id: "c", date: 2e6),
                  Photo(id: "s", date: 3e6, screenshot: true), Photo(id: "f", date: 4e6, favourite: true, screenshot: true)]
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        for (p, s) in zip(photos, [1, 1, 2, 3, 4, 5]) { draw(s, to: file(p.id)) }
        try write()
    }
    deinit { try? FileManager.default.removeItem(at: url) }
    func file(_ id: String) -> URL { url.appending(path: id + ".jpg") }
    func write() throws { try JSONEncoder().encode(photos).write(to: url.appending(path: "photos.json")) }
    var source: FolderSource { FolderSource(url) }
}

@MainActor private func opened(_ s: any PhotoSource) async -> Model {
    let m = Model(source: s)
    m.begin(ask: true)
    for _ in 0..<600 { if m.phase == .ready { break }; try? await Task.sleep(for: .milliseconds(50)) }
    return m
}

@MainActor @Test func wholeFlow() async throws {
    let d = try Folder(), m = await opened(d.source)
    #expect(m.phase == .ready && m.unseen == 0 && m.total == 6)
    #expect(m.categories.first { $0.id == "same" }?.groups == [["a1", "a2"]])
    #expect(m.categories.first { $0.id == "screenshot" }?.flat == ["s"])
    #expect(m.picks.isEmpty)                                   // nothing is pre-marked
    m.toggle("f"); #expect(m.picks.isEmpty && m.notice != nil)  // favourites cannot be marked
    m.toggle("a2"); m.toggle("s")

    let again = await opened(d.source)                         // marks survive a restart
    #expect(again.picks == ["a2", "s"])
    await again.delete(sure: false)
    #expect(again.askEmptied == 0 && again.picks.isEmpty && again.total == 4)
    #expect(!FileManager.default.fileExists(atPath: d.file("a2").path) && FileManager.default.fileExists(atPath: d.file("a1").path))
    #expect(again.categories.allSatisfy { $0.count == 0 })
}

@MainActor @Test func asksBeforeAGroupDisappears() async throws {
    let d = try Folder(), m = await opened(d.source)
    m.pick(["a1", "a2"])
    await m.delete(sure: false)
    #expect(m.askEmptied == 1 && FileManager.default.fileExists(atPath: d.file("a1").path))
    await m.delete(sure: true)
    #expect(!FileManager.default.fileExists(atPath: d.file("a1").path))
}

@MainActor @Test func changesMadeElsewhereStopTheDeletion() async throws {
    let d = try Folder(), m = await opened(d.source)
    m.pick(["b", "c", "s"])
    try FileManager.default.removeItem(at: d.file("b"))
    d.photos[3].favourite = true; try d.write()
    await m.delete(sure: false)
    #expect(m.picks == ["s"] && m.notice != nil && FileManager.default.fileExists(atPath: d.file("s").path))
    await m.delete(sure: true)      // nothing is pending, so nothing may go
    #expect(FileManager.default.fileExists(atPath: d.file("s").path))
}

@MainActor @Test func missingPreviewIsNotJudged() async throws {
    let d = try Folder()
    try Data("x".utf8).write(to: d.file("s"))
    let m = await opened(d.source)
    #expect(m.unseen == 1 && m.photo("s") == nil && m.categories.first { $0.id == "screenshot" }?.count == 0)
    draw(4, to: d.file("s"))
    let n = await opened(d.source)
    #expect(n.unseen == 0 && n.photo("s") != nil)
}

/// Counts how often pictures are asked for.
private struct Counting: PhotoSource {
    actor N { var n = 0; func add() { n += 1 } }
    let base: FolderSource, n = N()
    var folder: URL { base.folder }
    func access(ask: Bool) async -> Access { .allowed }
    func photos() async -> [Photo] { await base.photos() }
    func image(_ id: String, side: Int) async -> CGImage? { await n.add(); return await base.image(id, side: side) }
    func current(_ ids: [String]) async -> [String: Bool] { await base.current(ids) }
    func delete(_ ids: [String]) async throws -> Bool { false }
}

@MainActor @Test func secondRunReusesTheFirstAndCancelledDeletionKeepsMarks() async throws {
    let d = try Folder(); _ = await opened(d.source)
    let c = Counting(base: d.source), m = await opened(c)
    #expect(await c.n.n == 0)
    m.pick(["b"]); await m.delete(sure: false)
    #expect(m.picks == ["b"] && m.photo("b") != nil)
}

@MainActor @Test func unreadableRecordIsKeptAside() async throws {
    let d = try Folder(), f = d.source.folder
    try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
    try Data("{".utf8).write(to: f.appending(path: "choices.json"))
    let m = Model(source: d.source)
    #expect(m.notice != nil && m.picks.isEmpty)
    #expect(try FileManager.default.contentsOfDirectory(atPath: f.path).contains { $0.contains("json.") })
}

private actor Script: ChatBackend {
    var answers: [Result<String, LinkError>]; var seen: [String] = []
    init(_ a: [Result<String, LinkError>]) { answers = a }
    func ready() async -> Bool { true }
    func connect(key: String) async throws {}
    func disconnect() async throws -> Bool { true }
    func models() async throws -> [AIModel] { [AIModel(id: "a", name: "A"), AIModel(id: "b", name: "B")] }
    func answer(model: String, instructions: String, turns: [Turn]) async throws -> String {
        seen.append(instructions + turns.map(\.text).joined(separator: "\n"))
        return try answers.removeFirst().get()
    }
}
@MainActor private func idle(_ c: Chat) async { repeat { try? await Task.sleep(for: .milliseconds(20)) } while c.busy }

@MainActor @Test func chatAddsACriterionAndSendsNoPhotoFacts() async throws {
    let d = try Folder()
    d.photos[2].name = "SECRETNAME.HEIC"; d.photos[2].albums = ["SECRETALBUM"]; d.photos[2].lat = 37.123456; d.photos[2].lon = 127.654321; try d.write()
    let m = await opened(d.source), good = "할까요?\n```criterion\n{\"name\":\"스크린샷 아닌 것\",\"sentence\":\"스크린샷이 아닌 사진\",\"filter\":{\"screenshot\":false}}\n```"
    let s = Script([.success("```criterion\n{bad}\n```"), .success(good), .success("네"), .failure(.limitReached), .success("됐어요")])
    let c = Chat(model: m, backends: [.chatgpt: s], memory: scratch())
    await c.check(); c.say("스크린샷 말고"); await idle(c)
    #expect(c.lines.last?.text == "할까요?" && c.lines.last?.proposal != nil)     // a broken proposal is fixed quietly
    await c.accept(c.lines.last!)
    #expect(c.lines.last?.preview?.count == 4 && m.criteria.count == 7)          // shown first, not added yet
    await c.confirm(c.lines.last!)
    #expect(m.criteria.count == 8 && m.category?.criterion.name == "스크린샷 아닌 것" && m.category?.count == 4)
    c.say("고마워요"); c.say("겹쳐 보낸 말"); await idle(c)
    #expect(!c.turns.contains { $0.text == "겹쳐 보낸 말" })
    c.say("또"); await idle(c)
    #expect(c.trouble == explain(LinkError.limitReached, .chatgpt) && m.phase == .ready)
    c.retry(); await idle(c)
    #expect(c.lines.last?.text == "됐어요" && c.trouble == nil)
    let sent = await s.seen.joined()
    #expect(!sent.contains("SECRET") && !sent.contains("37.12") && !sent.contains("4장"))
    #expect(Model(source: d.source).criteria.count == 8)                         // saved
    await m.remove(m.category!.criterion)
    #expect(m.criteria.count == 7 && m.total == 6)
}

private func scratch() -> UserDefaults { UserDefaults(suiteName: "test-" + UUID().uuidString)! }

@MainActor @Test func switchingCompanyStartsAFreshConversation() async throws {
    let d = try Folder(), m = await opened(d.source), a = Script([.success("ok")]), b = Script([.success("hi")]), u = scratch()
    let c = Chat(model: m, backends: [.chatgpt: a, .claude: b], memory: u)
    await c.check(); c.say("PRIVATEWORDS"); await idle(c)
    c.choose(c.models[1]); #expect(c.chosen?.id == "b")
    c.use(.claude); await c.check()
    #expect(c.turns.isEmpty && c.lines.count == 1 && c.chosen?.id == "a")
    c.say("hello"); await idle(c)
    #expect(await !b.seen.joined().contains("PRIVATEWORDS"))
    #expect(Chat(model: m, backends: [:], memory: u).service == .claude)
}

@MainActor @Test func aRefusedKeyAsksForANewOne() async throws {
    let d = try Folder(), m = await opened(d.source)
    let c = Chat(model: m, backends: [.claude: Script([.failure(.keyRefused)])], memory: { let u = scratch(); u.set("claude", forKey: "service"); return u }())
    await c.check(); #expect(c.connected)
    c.say("x"); await idle(c)
    #expect(!c.connected && c.trouble != nil)
}

/// Has a small preview of every photo but c, and notes when a larger picture is asked for.
private struct Small: PhotoSource {
    actor N { var ids: [String] = []; func add(_ i: String) { ids.append(i) } }
    let base: FolderSource, asked = N()
    var rough = 640                 // size of the preview of a2
    var folder: URL { base.folder }
    func access(ask: Bool) async -> Access { .allowed }
    func photos() async -> [Photo] { await base.photos() }
    func image(_ id: String, side: Int) async -> CGImage? { await asked.add(id); return await base.image(id, side: side) }
    func preview(_ id: String) async -> CGImage? { id == "c" ? nil : await base.image(id, side: id == "a2" ? rough : 640) }
    func names(_ ids: [String]) async -> [String: String] { Dictionary(uniqueKeysWithValues: ids.map { ($0, "NAME-" + $0) }) }
    func current(_ ids: [String]) async -> [String: Bool] { await base.current(ids) }
    func delete(_ ids: [String]) async throws -> Bool { false }
}

@MainActor @Test func smallPreviewsSaveDownloads() async throws {
    let d = try Folder(), s = Small(base: d.source), m = await opened(s)
    let asked = await s.asked.ids
    #expect(m.unseen == 0 && m.total == 6 && asked.contains("c"))              // no preview: the larger one is fetched
    #expect(asked.contains("a1") && asked.contains("a2"))                      // possible duplicates: compared at the larger size
    for i in ["b", "s", "f"] {                                                 // otherwise once, and only when in doubt
        #expect(asked.filter { $0 == i }.count == (m.engine.items[i]!.measure.doubtful ? 1 : 0))
    }
    #expect(m.categories.first { $0.id == "same" }?.groups == [["a1", "a2"]])
    #expect(m.photo("a1")?.name == "NAME-a1" && m.photo("b")?.name == "")        // names only where needed
}

@MainActor @Test func poorPreviewsDoNotHideDuplicates() async throws {
    let d = try Folder(), one = await d.source.image("a1", side: 640)!, two = await d.source.image("a2", side: 90)!
    #expect(compare(Fine(one), Fine(two))!.block > 0.7)                        // the previews alone look different
    let m = await opened(Small(base: d.source, rough: 90))
    #expect(m.categories.first { $0.id == "same" }?.groups == [["a1", "a2"]])
    let again = Small(base: d.source, rough: 90), n = await opened(again)      // and the answer is remembered
    #expect(await again.asked.ids.isEmpty && n.categories.first { $0.id == "same" }?.groups == [["a1", "a2"]])
}

@Test func arrowKeysMoveThroughRowsAndGroups() {
    #expect(photoColumns(100) == 1 && photoColumns(350) == 2 && photoColumns(349) == 1 && photoColumns(890) == 5)
    let r = photoRows([["a", "b", "c", "d", "e"], ["x"], ["y", "z"]], columns: 3)
    #expect(r == [["a", "b", "c"], ["d", "e"], ["x"], ["y", "z"]])
    #expect(nextPhoto(r, from: nil, .rightArrow) == "a" && nextPhoto(r, from: "gone", .downArrow) == "a" && nextPhoto([], from: "a", .upArrow) == nil)
    #expect(nextPhoto(r, from: "c", .rightArrow) == "d" && nextPhoto(r, from: "x", .leftArrow) == "e")
    #expect(nextPhoto(r, from: "c", .downArrow) == "e" && nextPhoto(r, from: "x", .upArrow) == "d")
    #expect(nextPhoto(r, from: "a", .leftArrow) == "a" && nextPhoto(r, from: "z", .rightArrow) == "z" && nextPhoto(r, from: "b", .upArrow) == "b")
}
