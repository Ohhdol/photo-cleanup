import PhotoCore
import SwiftUI

struct ReviewView: View {
    @Environment(Model.self) private var model
    var body: some View {
        @Bindable var model = model
        let list = model.reviewList
        VStack(spacing: 0) {
            HStack {
                Button { model.reviewing = false } label: { Label(tr("Back", "더 고르기"), systemImage: "chevron.left") }
                Spacer()
                VStack(spacing: 2) {
                    Text(tr("\(nPhotos(list.count)) to delete", "버리기로 고른 사진 \(list.count.formatted())장")).font(.title2.bold()).monospacedDigit()
                    Text(tr("Take one last look. Click a photo to keep it.", "마지막으로 훑어보세요. 남기고 싶은 사진은 누르면 빠져요.")).foregroundStyle(.secondary)
                }
                Spacer()
                Button(role: .destructive) { Task { await model.delete(sure: false) } } label: { Label(tr("Delete \(nPhotos(list.count))", "\(list.count.formatted())장 지우기"), systemImage: "trash") }
                    .buttonStyle(.borderedProminent).tint(.red).disabled(list.isEmpty || model.deleting)
            }.controlSize(.large).padding(16)
            Divider()
            if list.isEmpty { Message(icon: "photo", title: tr("No photos chosen", "고른 사진이 없어요"), text: tr("Press Back to choose some.", "'더 고르기'를 눌러 돌아가세요.")) {} } else {
                PhotoGrid(lists: [list], grouped: false)
            }
            Divider()
            Text(tr("Deleted photos stay in Recently Deleted in the Photos app for about 30 days. With iCloud Photos, they are also deleted on your iPhone and iPad.", "지운 사진은 사진 앱의 '최근 삭제된 항목'에 30일 정도 남아 있어 되돌릴 수 있어요. iCloud를 쓰면 iPhone과 iPad에서도 지워져요."))
                .foregroundStyle(.secondary).padding(10)
        }
        .confirmationDialog(tr("\(nGroups(model.askEmptied)) will lose every photo. Delete anyway?", "\(model.askEmptied.formatted())묶음은 한 장도 남지 않아요. 그래도 지울까요?"),
                            isPresented: .init(get: { model.askEmptied > 0 }, set: { if !$0 { model.askEmptied = 0 } })) {
            Button(tr("Delete Anyway", "그래도 지우기"), role: .destructive) { Task { await model.delete(sure: true) } }
            Button(tr("Go Back", "돌아가기"), role: .cancel) {}
        } message: { Text(tr("You chose every photo in at least one group of identical or similar photos.", "똑같거나 비슷한 사진을 모두 고른 묶음이 있어요.")) }
    }
}
