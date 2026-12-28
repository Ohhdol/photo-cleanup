import CoreGraphics
import Foundation
import Testing
@testable import PhotoCore

private func item(_ id: String, date: Double = 0, _ edit: (inout Photo, inout Measure) -> Void = { _, _ in }) -> Item {
    var p = Photo(id: id, date: date), m = Measure()
    edit(&p, &m)
    return Item(p, m)
}
private func pair(_ a: String, _ b: String, seconds: Double = 0, likeness: Double = 1, block: Double = 0) -> Pair {
    Pair(a: a, b: b, seconds: seconds, likeness: likeness, block: block)
}
private func cat(_ e: Engine, _ id: String, _ cs: [Criterion] = Criterion.defaults, now: Date = Date()) -> PhotoCore.Category {
    e.categories(cs, now: now).first { $0.id == id }!
}
/// Black and white checks, optionally blurred by drawing small and enlarging.
private func picture(blur: Bool = false, level: CGFloat = 1, shift: Int = 0) -> CGImage {
    func ctx(_ w: Int, _ h: Int) -> CGContext {
        CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    }
    let c = ctx(640, 480)
    c.setFillColor(gray: 0, alpha: 1); c.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
    c.setFillColor(gray: level, alpha: 1)
    for y in 0..<12 { for x in 0..<16 where (x * 7 + y * 5 + shift) % 3 == 0 { c.fill(CGRect(x: x * 40, y: y * 40, width: 37, height: 33)) } }
    // fine texture, like leaves or fabric
    c.setFillColor(gray: level * 0.5, alpha: 1)
    for y in 0..<160 { for x in 0..<213 where (x * x + y * 3 + x * y) % 4 == 0 { c.fill(CGRect(x: x * 3, y: y * 3, width: 2, height: 2)) } }
    guard blur else { return c.makeImage()! }
    let s = ctx(40, 30); s.interpolationQuality = .high; s.draw(c.makeImage()!, in: CGRect(x: 0, y: 0, width: 40, height: 30))
    let b = ctx(640, 480); b.interpolationQuality = .high; b.draw(s.makeImage()!, in: CGRect(x: 0, y: 0, width: 640, height: 480))
    return b.makeImage()!
}

@Test func sharpBlurredAndDark() {
    let sharp = measurePixels(picture()), soft = measurePixels(picture(blur: true)), black = measurePixels(picture(level: 0))
    #expect(!isBlurry(sharp, 0) && !isDark(sharp, 0))
    #expect(isBlurry(soft, 0) && soft.crete < sharp.crete)
    #expect(isDark(black, 0) && black.crete == -1)
}

@Test func samePictureIsFoundAndDifferentIsNot() {
    var items = [item("a"), item("b"), item("c")]
    let pics = ["a": picture(), "b": picture(), "c": picture(shift: 1)]
    for i in items.indices { items[i].measure = measurePixels(pics[items[i].id]!) }
    let likely = likelyPairs(items)
    #expect(likely.map { [items[$0.0].id, items[$0.1].id] } == [["a", "b"]])
    let p = closePairs(items, likely) { Fine(pics[$0]!) }
    #expect(p.count == 1 && p[0].block < 0.1 && p[0].likeness > 0.999)
}

@Test func burstIsSimilarNotSame() {
    let e = Engine(items: [item("a"), item("b", date: 5)], pairs: [pair("a", "b", seconds: 5, likeness: 0.97, block: 12)])
    #expect(cat(e, "same").groups.isEmpty && cat(e, "similar").groups.count == 1)
    let far = Engine(items: [item("a"), item("b", date: 90)], pairs: [pair("a", "b", seconds: 90, likeness: 0.97, block: 12)])
    #expect(cat(far, "similar").groups.isEmpty)
    var c = Criterion.defaults[2]; c.maxSeconds = 120
    #expect(cat(far, "similar", [c]).groups.count == 1)
}

@Test func recommendationOrder() {
    let small = item("small") { p, _ in p.width = 100; p.favourite = true }
    let edited = item("edited") { p, _ in p.edited = true }
    let album = item("album") { p, _ in p.albums = ["여행"] }
    let big = item("big") { p, _ in p.width = 9000 }
    func keep(_ a: Item, _ b: Item) -> String {
        Engine(items: [a, b], pairs: [pair(a.id, b.id)]).categories(Criterion.defaults).flatMap(\.groups).first![0]
    }
    #expect(keep(small, edited) == "small" && keep(edited, album) == "edited" && keep(album, big) == "album" && keep(big, item("z")) == "big")
}

@Test func favouritesAreNeverCandidates() {
    let bad = { (p: inout Photo, m: inout Measure) in p.favourite = true; p.screenshot = true; m.score = -1; m.mean = 0 }
    let e = Engine(items: [item("a", bad), item("b", bad), item("c")], pairs: [pair("a", "b"), pair("a", "c"), pair("b", "c")])
    var all = Filter(); all.max_faces = 100
    let cs = Criterion.defaults + [Criterion(id: "x", kind: .custom, name: "모두", sentence: "모두", filter: all)]
    let s = Set(e.categories(cs).flatMap(\.suggested))
    #expect(s == ["c"])
}

@Test func differentInfoGoesToItsOwnCategory() {
    let e = Engine(items: [item("a") { p, _ in p.width = 9000 }, item("b", date: 9999)], pairs: [pair("a", "b", seconds: 9999)])
    #expect(cat(e, "same").groups.isEmpty && cat(e, "sameButDifferent").groups == [["a", "b"]])
}

@Test func textIsNotBlurOrUnclear() {
    let soft = { (p: inout Photo, m: inout Measure) in m.crete = 0.2; m.lap95 = 5; m.score = -0.5 }
    let e = Engine(items: [item("plain", soft), item("receipt") { p, m in soft(&p, &m); m.letters = 80 }], pairs: [])
    #expect(cat(e, "blur").flat == ["plain"] && cat(e, "unclear").flat.isEmpty)
}

@Test func strengthWidensAndOriginalComesBack() {
    let e = Engine(items: [item("x") { _, m in m.crete = 0.46; m.lap95 = 20; m.score = 0 }], pairs: [])
    var c = Criterion.defaults.first { $0.id == "blur" }!
    #expect(cat(e, "blur", [c]).flat.isEmpty)
    c.strength = 2
    #expect(cat(e, "blur", [c]).flat == ["x"])
    #expect(c.original!.strength == 0)
}

@Test func screenshotsOldestFirstAndFilters() {
    let day = 86400.0, now = Date(timeIntervalSince1970: 4000 * day)
    let e = Engine(items: [item("new", date: 3990 * day) { p, _ in p.screenshot = true }, item("old", date: 10 * day) { p, _ in p.screenshot = true },
                           item("food", date: 100 * day) { p, m in m.labels = ["food": 0.8]; p.lat = 33.4; p.lon = 126.5 }], pairs: [])
    #expect(cat(e, "screenshot", now: now).flat == ["old", "new"])
    func run(_ set: (inout Filter) -> Void) -> [String] {
        var f = Filter(); set(&f)
        return cat(e, "c", [Criterion(id: "c", kind: .custom, name: "n", sentence: "s", filter: f)], now: now).flat
    }
    #expect(run { $0.subjects_any = ["food"]; $0.older_than_years = 2 } == ["food"])
    #expect(run { $0.subjects_any = ["food"]; $0.newer_than_years = 2 }.isEmpty)
    #expect(run { $0.regions = [Region(south: 33, north: 34, west: 126, east: 127)] } == ["food"])
    #expect(run { $0.to = "1970-02-01" } == ["old"])
    #expect(run { _ in }.isEmpty)
}

@Test func warnsWhenAGroupWouldBeEmpty() {
    let e = Engine(items: [item("a"), item("b")], pairs: [pair("a", "b")]), c = e.categories(Criterion.defaults)
    #expect(e.emptied(c, picks: ["b"]).isEmpty && e.emptied(c, picks: ["a", "b"]).count == 1)
    #expect(e.without(["b"]).categories(Criterion.defaults).allSatisfy { $0.count == 0 })
}

@Test func chatAnswersAreRead() {
    let cs = Criterion.defaults, sub: Set = ["food", "people"]
    #expect(ChatContract.read("어떤 음식인가요?", criteria: cs, subjects: sub) == .init(text: "어떤 음식인가요?"))
    let a = ChatContract.read("이대로 할까요?\n```criterion\n{\"target\":null,\"name\":\"음식\",\"sentence\":\"2년 넘은 음식\",\"filter\":{\"older_than_years\":2,\"subjects_any\":[\"food\"]}}\n```", criteria: cs, subjects: sub)
    #expect(a.text == "이대로 할까요?" && a.proposal?.filter?.older_than_years == 2 && a.problem == nil)
    let c = ChatContract.apply(a.proposal!, to: cs, newID: "c1")
    #expect(c.id == "c1" && c.kind == .custom && c.name == "음식")
    func bad(_ j: String) -> Bool { let r = ChatContract.read("```criterion\n\(j)\n```", criteria: cs, subjects: sub); return r.proposal == nil && r.problem != nil }
    #expect(bad("{oops") && bad(#"{"name":"n","sentence":"s","filter":{}}"#) && bad(#"{"name":"n","sentence":"s","filter":{"subjects_any":["ex"]}}"#))
    #expect(bad(#"{"target":"nope","name":"n","sentence":"s"}"#) && bad(#"{"name":"n","sentence":"s","filter":{"from":"어제"}}"#))
    let adj = ChatContract.read("```criterion\n{\"target\":\"blur\",\"name\":\"x\",\"sentence\":\"심한 것만\",\"strength\":-9}\n```", criteria: cs, subjects: sub).proposal!
    let b = ChatContract.apply(adj, to: cs, newID: "z")
    #expect(b.id == "blur" && b.kind == .blur && b.strength == -2 && b.name == tr("Blurry", "흔들림"))
}

@Test func instructionsCarryOnlyDefinitions() {
    let s = ChatContract.instructions(criteria: Criterion.defaults, subjects: ["food"])
    #expect(s.contains("id blur") && s.contains("food") && s.contains("max_seconds 60"))
}

@Test func builtInNamesFollowTheLanguage() {
    #expect(Criterion.defaults.map(\.id) == ["same", "sameButDifferent", "similar", "blur", "unclear", "dark", "screenshot"])
    let ko = Criterion(id: "blur", kind: .blur, name: "흔들림", sentence: "흔들렸거나 초점이 안 맞는 사진"), en = Criterion(id: "blur", kind: .blur, name: "Blurry", sentence: "Shaky or out-of-focus photos")
    #expect(ko.inThisLanguage == en.inThisLanguage && ko.inThisLanguage == ko.original)
    let mine = Criterion(id: "c1", kind: .custom, name: "바다", sentence: "s")
    #expect(mine.inThisLanguage == mine)
}

@Test func onlyDoubtfulPhotosGetASecondLook() {
    var m = Measure()
    #expect(!m.doubtful)                                        // sharp and pleasant
    m.score = -0.5; #expect(m.doubtful)
    m.letters = 40; #expect(!m.doubtful)                        // text is judged differently
    m = Measure(); m.crete = 0.3; m.lap95 = 5; #expect(m.doubtful)
    m.mean = 3; #expect(!m.doubtful)                            // dark stays dark at any size
}

@Test func aCaptionedCopyIsNotADuplicate() {
    var n: UInt64 = 7
    let photo = (0..<16384).map { i -> UInt8 in n = n &* 6364136223846793005 &+ 1442695040888963407; return UInt8(60 + (i % 128) / 2 + (i / 128) / 3 + Int(n >> 60)) }
    var caption = photo, saved = photo
    for y in 107..<115 { for x in 10..<50 where (x / 2 + y / 3) % 2 == 0 { caption[y * 128 + x] = 250 } }
    for i in saved.indices { saved[i] = UInt8(clamping: Int(photo[i]) + (i * 31 % 9) - 4) }
    let a = Fine(grey: photo, aspect: 1.3), withText = compare(a, Fine(grey: caption, aspect: 1.3))!, again = compare(a, Fine(grey: saved, aspect: 1.3))!
    #expect(withText.added && !again.added)
    func same(_ added: Bool) -> Int {
        let items = [Item(Photo(id: "a", date: 0), Measure()), Item(Photo(id: "b", date: 1e6), Measure())]
        return Engine(items: items, pairs: [Pair(a: "a", b: "b", seconds: 1e6, likeness: 0.998, block: 8, added: added)]).categories(Criterion.defaults).filter { $0.id.hasPrefix("same") }.map(\.count).reduce(0, +)
    }
    #expect(same(false) == 1 && same(true) == 0)
}
