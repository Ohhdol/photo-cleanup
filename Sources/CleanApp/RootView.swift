import PhotoCore
import SwiftUI

struct RootView: View {
    @Environment(Model.self) private var model
    @State var showChat = false

    var body: some View {
        @Bindable var model = model
        ZStack {
            switch model.phase {
            case .start: StartView()
            case .noAccess(let limited): AccessView(limited: limited)
            case .analysing: ProgressPage()
            case .failed(let why): Message(icon: "pause.circle", title: tr("Paused for now", "잠시 멈췄어요"), text: why) {
                Button(tr("Continue", "이어서 하기")) { model.begin(ask: true) }.buttonStyle(.borderedProminent)
            }
            case .ready:
                if model.reviewing { ReviewView() } else {
                    HStack(spacing: 0) {
                        PickView(showChat: $showChat)
                        if showChat { Divider(); ChatPanel(show: $showChat).frame(width: 340) }
                    }
                }
            }
            if model.big != nil { BigView() }
        }
        .background(Color(nsColor: .windowBackgroundColor))
        .task { if model.phase == .start { model.begin(ask: false) } }
        .alert(tr("Notice", "알림"), isPresented: .init(get: { model.notice != nil }, set: { if !$0 { model.notice = nil } })) {
            Button(tr("OK", "확인")) {}
        } message: { Text(model.notice ?? "") }
    }
}

struct Message<Actions: View>: View {
    var icon: String, title: String, text: String
    @ViewBuilder var actions: Actions
    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: icon).font(.system(size: 52)).foregroundStyle(.tint).accessibilityHidden(true)
            Text(title).font(.largeTitle.bold())
            Text(text).font(.title3).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 520)
            actions.controlSize(.large).padding(.top, 8)
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

struct StartView: View {
    @Environment(Model.self) private var model
    var body: some View {
        Message(icon: "photo.stack", title: tr("Ready to tidy up your photos?", "사진을 정리해 볼까요?"),
                text: tr("Finds duplicate, similar and blurry photos and shows them to you.\nYou choose what goes. The app never deletes anything by itself.\nThis app never uploads your photos.", "똑같은 사진, 비슷한 사진, 흔들린 사진을 찾아 보여드려요.\n무엇을 버릴지는 직접 고르고, 앱이 알아서 지우는 일은 없어요.\n이 앱은 사진을 어디에도 올리지 않아요.")) {
            Button(tr("Start", "시작하기")) { model.begin(ask: true) }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
        }
    }
}

struct AccessView: View {
    @Environment(Model.self) private var model
    var limited: Bool
    var body: some View {
        Message(icon: "lock", title: limited ? tr("The app needs access to all photos", "모든 사진을 볼 수 있어야 해요") : tr("Please allow access to your photos", "사진을 볼 수 있게 허용해 주세요"),
                text: tr("In System Settings > Privacy & Security > Photos, give Photo Cleanup full access. Then come back here and press Check Again.", "시스템 설정의 '개인정보 보호 및 보안 > 사진'에서 '사진 정리'를 '전체 접근'으로 바꿔 주세요. 바꾼 뒤 이 화면으로 돌아와 다시 확인을 누르세요.")) {
            HStack {
                Button(tr("Open Settings", "설정 열기")) { NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Photos")!) }.buttonStyle(.borderedProminent)
                Button(tr("Check Again", "다시 확인")) { model.begin(ask: true) }
            }
        }
    }
}

struct ProgressPage: View {
    @Environment(Model.self) private var model
    var body: some View {
        let p = model.progress
        Message(icon: "sparkle.magnifyingglass", title: tr("Looking through your photos", "사진을 살펴보는 중이에요"),
                text: tr("The first time can take a while. You can do other things,\nand if you close the app it will carry on next time.", "처음에는 오래 걸릴 수 있어요. 다른 일을 하셔도 괜찮고,\n앱을 닫아도 다음에 이어서 해요.")) {
            VStack(spacing: 8) {
                if p.total > 0 { ProgressView(value: Double(p.done), total: Double(p.total)) } else { ProgressView().controlSize(.small) }
                Text(p.step == .reading ? tr("Reading the photo list", "사진 목록을 읽고 있어요") : p.step == .comparing ? tr("Comparing similar photos", "비슷한 사진끼리 비교하고 있어요") : tr("\(p.done.formatted()) of \(nPhotos(p.total))", "\(p.done.formatted()) / \(p.total.formatted())장"))
                    .monospacedDigit().foregroundStyle(.secondary)
            }.frame(width: 380)
        }
    }
}
