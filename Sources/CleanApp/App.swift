import AppKit
import PhotoCore
import SwiftUI

@main struct CleanApp: App {
    @NSApplicationDelegateAdaptor(Delegate.self) private var delegate
    @State private var model: Model
    @State private var chat: Chat

    init() {
        let a = CommandLine.arguments
        func value(_ k: String) -> String? { a.firstIndex(of: k).flatMap { $0 + 1 < a.count ? a[$0 + 1] : nil } }
        // For trying the app without the real library: --demo <folder>
        let demo = value("--demo").map { URL(fileURLWithPath: $0) }
        let m = Model(source: demo.map { FolderSource($0) as any PhotoSource } ?? PhotoKitSource())
        let c = Chat(model: m, backends: demo == nil ? [.chatgpt: ChatGPTBackend(), .openai: KeyBackend(kind: .openai), .claude: KeyBackend(kind: .claude)]
            : Dictionary(uniqueKeysWithValues: Service.allCases.map { ($0, DemoBackend(connected: !a.contains("--signed-out"))) }), memory: demo == nil ? .standard : UserDefaults(suiteName: "photocleanup-demo")!)
        _model = State(initialValue: m)
        _chat = State(initialValue: c)
        if let kind = value("--scroll"), demo != nil { Task { @MainActor in await scrollCheck(m, kind); exit(0) } }
        if let out = value("--snapshot"), demo != nil {
            Task { @MainActor in await snapshots(m, c, to: URL(fileURLWithPath: out)); exit(0) }
        }
    }

    var body: some Scene {
        Window(tr("Photo Cleanup", "사진 정리"), id: "main") {
            RootView().environment(model).environment(chat)
                .frame(minWidth: 900, minHeight: 600)
        }
        .defaultSize(width: 1280, height: 820)
        .commands { CommandGroup(replacing: .newItem) {} }
    }
}

final class Delegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}
