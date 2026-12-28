import PhotoCore
import SwiftUI

struct ChatPanel: View {
    @Environment(Chat.self) private var chat
    @Binding var show: Bool
    @State private var text = ""
    @State private var key = ""
    @FocusState private var typing: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(tr("Add Criterion", "기준 추가")).font(.headline)
                Spacer()
                Menu {
                    Button(tr("Start a new conversation", "대화 새로 시작")) { chat.reset() }
                    if chat.connected, chat.models.count > 1 {
                        Picker(tr("AI model", "AI 모델"), selection: .init(get: { chat.chosen?.id ?? "" }, set: { id in chat.models.first { $0.id == id }.map(chat.choose) })) {
                            ForEach(chat.models) { Text($0.name).tag($0.id) }
                        }.pickerStyle(.menu)
                    }
                    if chat.connected { Button(chat.service.usesKey ? tr("Delete saved key", "저장한 키 지우기") : tr("Sign out of ChatGPT", "ChatGPT 로그아웃")) { Task { await chat.disconnect() } } }
                } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel(tr("More", "더 보기"))
                Button { show = false } label: { Image(systemName: "xmark") }.buttonStyle(.borderless).accessibilityLabel(tr("Close chat", "채팅 닫기"))
            }.padding(14)
            Divider()
            if chat.connected { talk } else { connect }
        }
        .background(.background)
        .task { await chat.check() }
    }

    private var connect: some View {
        ScrollView {
            VStack(spacing: 14) {
                Image(systemName: "bubble.left.and.text.bubble.right").font(.system(size: 38)).foregroundStyle(.tint).padding(.top, 30).accessibilityHidden(true)
                Text(tr("Describe what to look for,\nin your own words", "AI와 대화하며\n나만의 기준을 만들 수 있어요")).font(.title3.bold()).multilineTextAlignment(.center)
                Text(tr("Only this chat and your criteria are sent to the AI. Photos never are.", "AI에는 대화 글과 기준만 보내고 사진은 보내지 않아요.")).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Picker(tr("Connect with", "연결 방법"), selection: .init(get: { chat.service }, set: { key = ""; chat.use($0) })) {
                    ForEach(Service.allCases) { Text($0.name).tag($0) }
                }.pickerStyle(.radioGroup).disabled(chat.busy).frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
                Text(chat.service.about).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                if chat.service.usesKey {
                    SecureField(tr("Paste your key", "키 붙여 넣기"), text: $key).textFieldStyle(.roundedBorder).onSubmit(save).disabled(chat.busy)
                    Text(tr("Saved in this Mac's Keychain and sent only to \(chat.service.company).", "이 Mac의 키체인에 저장하고 \(chat.service.company)에만 보내요.")).font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                if chat.busy {
                    ProgressView(chat.service.usesKey ? tr("Checking the key", "키를 확인하고 있어요") : tr("Please sign in in your browser", "브라우저에서 로그인해 주세요")).multilineTextAlignment(.center)
                    Button(tr("Cancel", "취소")) { chat.cancel() }
                } else if chat.service.usesKey {
                    Button(tr("Connect", "연결하기"), action: save).buttonStyle(.borderedProminent).controlSize(.large).disabled(key.isEmpty)
                    Link(tr("Get a key from \(chat.service.company)", "\(chat.service.company)에서 키 만들기"), destination: chat.service.keyPage)
                } else {
                    Button(tr("Continue with ChatGPT", "ChatGPT로 계속하기")) { chat.connect() }.buttonStyle(.borderedProminent).controlSize(.large)
                }
                if let t = chat.trouble { Text(t).foregroundStyle(.red).multilineTextAlignment(.center) }
            }.padding(22).frame(maxWidth: .infinity)
        }
    }
    private func save() {
        guard !chat.busy, !key.isEmpty else { return }
        chat.connect(key: key); key = ""
    }

    private var talk: some View {
        VStack(spacing: 0) {
            ScrollViewReader { r in
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(chat.lines) { LineView(line: $0, edit: { typing = true }).id($0.id) }
                        if chat.busy { ProgressView().controlSize(.small).padding(.leading, 4) }
                        if let t = chat.trouble {
                            Text(t).foregroundStyle(.red)
                            Button(tr("Send again", "다시 보내기")) { chat.retry() }
                        }
                        Color.clear.frame(height: 1).id("end")
                    }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                }
                .onChange(of: chat.lines.count) { withAnimation { r.scrollTo("end") } }
            }
            Divider()
            HStack(alignment: .bottom, spacing: 8) {
                TextField(tr("e.g. food photos over 2 years old", "예: 2년 넘은 음식 사진"), text: $text, axis: .vertical).lineLimit(1...4).textFieldStyle(.plain).focused($typing).onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }.buttonStyle(.plain).foregroundStyle(.tint)
                    .disabled(chat.busy || text.trimmingCharacters(in: .whitespaces).isEmpty).accessibilityLabel(tr("Send", "보내기"))
            }.padding(12)
        }.onAppear { typing = true }
    }
    private func send() {
        guard !chat.busy else { return }
        chat.say(text); text = ""
    }
}

private struct LineView: View {
    @Environment(Chat.self) private var chat
    var line: Chat.Line
    var edit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(line.text).textSelection(.enabled)
            if let p = line.proposal {
                Text(p.sentence).fontWeight(.semibold).padding(10).frame(maxWidth: .infinity, alignment: .leading)
                    .background(.tint.opacity(0.14), in: .rect(cornerRadius: 8))
                if !line.closed { buttons(tr("Yes", "예"), { Task { await chat.accept(line) } }) }
            }
            if let v = line.preview, v.count > 0 {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                    ForEach(v.ids, id: \.self) { id in
                        Color.clear.aspectRatio(1, contentMode: .fit).overlay { Picture(id: id, side: 240, fill: true) }.clipShape(.rect(cornerRadius: 5))
                    }
                }
                if v.share > 0.3 { Label(tr("That is \(Int(v.share * 100))% of all your photos. A narrower criterion would be better.", "전체 사진의 \(Int(v.share * 100))%나 돼요. 기준을 더 좁히는 게 좋아요."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
                if !line.closed { buttons(tr("That's right", "맞아요"), { Task { await chat.confirm(line) } }) }
            }
        }
        .padding(line.mine ? 10 : 0)
        .background(line.mine ? AnyShapeStyle(.quaternary) : AnyShapeStyle(.clear), in: .rect(cornerRadius: 12))
        .frame(maxWidth: .infinity, alignment: line.mine ? .trailing : .leading)
    }
    private func buttons(_ yes: String, _ go: @escaping () -> Void) -> some View {
        HStack {
            Button(yes, action: go).buttonStyle(.borderedProminent)
            Button(tr("Change it", "고치기"), action: edit)
        }.disabled(chat.busy)
    }
}
