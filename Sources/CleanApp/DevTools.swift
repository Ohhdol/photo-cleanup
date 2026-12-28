import AILink
import AppKit
import PhotoCore
import SwiftUI

/// Stands in for an AI with --demo. Never used with the real library, and never goes online.
struct DemoBackend: ChatBackend {
    var connected = true
    func ready() async -> Bool { connected }
    func connect(key: String) async throws {}
    func disconnect() async throws -> Bool { true }
    func models() async throws -> [AIModel] { [AIModel(id: "demo", name: "Demo")] }
    func answer(model: String, instructions: String, turns: [Turn]) async throws -> String {
        if turns.count < 2 { return tr("Sure. Which summer do you mean?", "좋아요. 어느 해 여름인가요?") }
        let name = tr("Summer 2022", "2022년 여름"), sentence = tr("Photos from June to August 2022", "2022년 6월부터 8월까지 찍은 사진")
        return tr("Here is what I will look for. Is this right?", "이렇게 정리했어요. 이대로 할까요?")
            + "\n```criterion\n{\"target\":null,\"name\":\"\(name)\",\"sentence\":\"\(sentence)\",\"filter\":{\"from\":\"2022-06-01\",\"to\":\"2022-08-31\"}}\n```"
    }
}

/// Presses real keys in an off-screen window and prints what happened.
@MainActor func keyCheck(_ model: Model, _ chat: Chat, _ dir: URL) async {
    let w = KeyWindow(contentRect: NSRect(x: -5000, y: -5000, width: 1280, height: 820), styleMask: [.titled], backing: .buffered, defer: false)
    model.unpick(Array(model.picks)); model.tab = "same"; model.cursor = nil
    w.contentView = NSHostingView(rootView: RootView().environment(model).environment(chat))
    w.makeKeyAndOrderFront(nil)
    func press(_ s: String, _ code: UInt16) async {
        for t in [NSEvent.EventType.keyDown, .keyUp] {
            NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: s, charactersIgnoringModifiers: s, isARepeat: false, keyCode: code).map(w.sendEvent)
        }
        try? await Task.sleep(for: .milliseconds(150))
    }
    try? await Task.sleep(for: .milliseconds(600))
    let g = model.category?.groups ?? []
    await press("\u{F703}", 124); let first = model.cursor
    await press("\u{F703}", 124); let second = model.cursor
    await press(" ", 49); let marked = model.picks
    await press("\u{F701}", 125); let below = model.cursor
    await press("\r", 36); let large = model.big
    await press("\r", 36)
    model.reviewing = false; model.cursor = below
    if let v = w.contentView, let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
        v.cacheDisplay(in: v.bounds, to: r)
        try? r.representation(using: .png, properties: [:])?.write(to: dir.appending(path: "9-keys.png"))
    }
    print("keys: right \(first == g[0][0]) right \(second == g[0][1]) space \(marked == [g[0][1]]) down \(below == g[1][1]) return \(large == below) closes \(model.big == nil)")
    w.orderOut(nil)
}

/// Walks through long made-up lists with the arrow keys and checks that the highlighted photo is always fully on screen.
@MainActor func scrollCheck(_ model: Model, _ only: String) async {
    let groups = (0..<30).map { g in (0..<[2, 3, 14, 1, 5][g % 5]).map { "g\(g)-\($0)" } }
    for (name, lists, grouped) in [("groups", groups, true), ("list", [(0..<200).map { "p\($0)" }], false)] where name == only {
        let w = KeyWindow(contentRect: NSRect(x: -5000, y: -5000, width: 800, height: 520), styleMask: [.titled], backing: .buffered, defer: false)
        model.cursor = nil
        let v = NSHostingView(rootView: PhotoGrid(lists: lists, grouped: grouped).environment(model).frame(width: 800, height: 520))
        w.contentView = v
        w.makeKeyAndOrderFront(nil)
        try? await Task.sleep(for: .milliseconds(600))
        func draw() -> NSBitmapImageRep? { v.bitmapImageRepForCachingDisplay(in: v.bounds).map { v.cacheDisplay(in: v.bounds, to: $0); return $0 } }
        /// Height of the highlight on screen, found by drawing with and without it.
        func ring() async -> Double {
            let at = model.cursor, on = draw()
            model.cursor = nil; try? await Task.sleep(for: .milliseconds(60))
            let off = draw()
            model.cursor = at; try? await Task.sleep(for: .milliseconds(60))
            guard let on, let off, let a = on.bitmapData, let b = off.bitmapData else { return 0 }
            let rows = (0..<on.pixelsHigh).filter { memcmp(a + $0 * on.bytesPerRow, b + $0 * on.bytesPerRow, on.bytesPerRow) != 0 }
            return Double((rows.last ?? 0) - (rows.first ?? 0)) * v.bounds.height / Double(on.pixelsHigh)
        }
        var seen = 0, steps = 0, missed: [String] = []
        for (key, code, times) in [("\u{F701}", UInt16(125), 30), ("\u{F700}", 126, 12), ("\u{F703}", 124, 18), ("\u{F702}", 123, 18)] {
            for _ in 0..<times {
                NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code).map(w.sendEvent)
                try? await Task.sleep(for: .milliseconds(200))
                steps += 1
                let h = await ring()
                if h > 215 { seen += 1 } else { missed.append("\(model.cursor ?? "-"): \(Int(h))") }
            }
        }
        print("scroll \(name): highlighted photo fully on screen \(seen) of \(steps)", missed.prefix(8))
        w.orderOut(nil)
    }
    model.cursor = nil
}
private final class KeyWindow: NSWindow {
    override var canBecomeKey: Bool { true }
    override var isKeyWindow: Bool { true }
}

/// Draws the screens to PNG files without showing a window.
@MainActor func snapshots(_ model: Model, _ chat: Chat, to dir: URL) async {
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    func shot(_ name: String, chatOpen: Bool = false) async {
        let v = NSHostingView(rootView: RootView(showChat: chatOpen).environment(model).environment(chat))
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 820), styleMask: [.titled], backing: .buffered, defer: false)
        w.appearance = NSAppearance(named: .aqua)
        w.contentView = v
        v.frame = NSRect(x: 0, y: 0, width: 1280, height: 820)
        for _ in 0..<12 { v.layoutSubtreeIfNeeded(); try? await Task.sleep(for: .milliseconds(150)) }
        guard let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) else { return }
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: dir.appending(path: name + ".png"))
        w.contentView = nil
    }
    func ready() async { while model.phase != .ready { if case .failed = model.phase { return }; try? await Task.sleep(for: .milliseconds(100)) } }
    model.begin(ask: true)
    await ready()
    await shot("1-duplicates")
    for t in ["similar", "blur"] { model.tab = t; await shot("2-\(t)") }
    await chat.check()
    guard chat.connected else {
        for s in Service.allCases { chat.use(s); await shot("connect-" + s.rawValue, chatOpen: true) }
        chat.use(.chatgpt)
        return
    }
    chat.say(tr("Photos from the summer", "여름에 찍은 사진")); while chat.busy { try? await Task.sleep(for: .milliseconds(50)) }
    chat.say(tr("2022", "2022년")); while chat.busy { try? await Task.sleep(for: .milliseconds(50)) }
    await shot("3-proposal", chatOpen: true)
    if let l = chat.lines.last { await chat.accept(l) }
    await shot("4-sample", chatOpen: true)
    if let l = chat.lines.last { await chat.confirm(l) }
    await shot("5-added", chatOpen: true)
    model.tab = "same"
    if let c = model.category { model.pick(c.suggested); model.pick(Array(c.groups.first ?? [])) }
    await shot("6-marked")
    model.bigList = model.category?.groups.first ?? []; model.big = model.bigList.first
    await shot("7-large"); model.big = nil
    await keyCheck(model, chat, dir)
    model.reviewing = true
    await shot("8-review")
}
