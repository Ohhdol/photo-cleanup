import PhotoCore
import SwiftUI

struct PickView: View {
    @Environment(Model.self) private var model
    @Binding var showChat: Bool
    @State private var askAll = false

    var body: some View {
        VStack(spacing: 0) {
            tabs
            Divider()
            if let c = model.category {
                header(c)
                if c.count == 0 { Message(icon: "checkmark.circle", title: tr("Nothing to tidy up here", "정리할 사진이 없어요"), text: tr("No photos match this criterion.", "이 기준에 맞는 사진이 없습니다.")) {} } else { photos(c) }
            } else { Spacer() }
            Divider()
            bottom
        }
    }

    private var tabs: some View {
        HStack(spacing: 8) {
            ScrollViewReader { r in ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(model.categories) { c in
                        let on = c.id == model.tab
                        Button { model.tab = c.id } label: {
                            HStack(spacing: 5) {
                                Text(c.criterion.name).fontWeight(on ? .semibold : .regular)
                                Text(c.count.formatted()).font(.callout).monospacedDigit().opacity(0.7)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 7)
                            .background(on ? AnyShapeStyle(.tint) : AnyShapeStyle(.quaternary.opacity(0.5)), in: .capsule)
                            .foregroundStyle(on ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                        }
                        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                    }
                }.padding(.horizontal, 16)
            }.onChange(of: model.tab) { withAnimation { r.scrollTo(model.tab) } } }
            Button { showChat.toggle() } label: { Label(tr("Add Criterion", "기준 추가"), systemImage: "plus") }.padding(.trailing, 16)
        }.padding(.vertical, 10)
    }

    private func header(_ c: PhotoCore.Category) -> some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(c.criterion.sentence).font(.headline)
                Text(c.criterion.isGrouped ? tr("\(nGroups(c.groups.count)) · Click photos to discard, or use the arrow keys and Space. Return shows one larger.", "\(c.groups.count.formatted())묶음 · 버릴 사진을 누르거나 화살표와 스페이스로 고르세요. Return을 누르면 크게 보여요.") : tr("\(nPhotos(c.flat.count)) · Click photos to discard, or use the arrow keys and Space. Return shows one larger.", "\(c.flat.count.formatted())장 · 버릴 사진을 누르거나 화살표와 스페이스로 고르세요. Return을 누르면 크게 보여요."))
                    .foregroundStyle(.secondary)
            }
            Spacer()
            let marked = (c.criterion.isGrouped ? c.groups.flatMap { $0 } : c.flat).filter(model.picks.contains)
            let open = c.suggested.filter { !model.picks.contains($0) }
            if c.count > 0 {
                if open.isEmpty { Button(tr("Clear all marks", "표시 모두 취소")) { model.unpick(marked) } } else {
                    Button(c.criterion.isGrouped ? tr("Mark all but the suggested one", "추천 1장만 남기고 모두 고르기") : tr("Mark all", "모두 고르기")) { askAll = true }
                        .confirmationDialog(tr("Mark \(nPhotos(open.count)) to discard?", "\(open.count.formatted())장을 버리기로 표시할까요?"), isPresented: $askAll) {
                            Button(tr("Mark", "표시하기")) { model.pick(open) }
                            Button(tr("Cancel", "취소"), role: .cancel) {}
                        } message: { Text(caution(c) + tr("This only marks them. Nothing is deleted yet.", "표시만 하고 아직 지우지는 않아요.")) }
                }
            }
            Menu {
                Button(tr("Clear all marks in this category", "이 분류의 버리기 표시 모두 취소")) { model.unpick(marked) }.disabled(marked.isEmpty)
                if let o = c.criterion.original, o != c.criterion { Button(tr("Restore the original criterion", "처음 기준으로 되돌리기")) { Task { await model.restore(c.criterion) } } }
                if c.criterion.kind == .custom { Button(tr("Remove this criterion (photos stay)", "이 기준 없애기 (사진은 그대로)")) { Task { await model.remove(c.criterion) } } }
            } label: { Image(systemName: "ellipsis.circle") }.menuStyle(.borderlessButton).fixedSize().accessibilityLabel(tr("More", "더 보기"))
        }.padding(.horizontal, 16).padding(.vertical, 12)
    }

    private func caution(_ c: PhotoCore.Category) -> String {
        switch c.criterion.kind {
        case .same: ""
        case .sameButDifferent: tr("The copies have a different date, place or album, which you may want to keep. ", "날짜, 위치 또는 앨범이 서로 다르니 남길 것이 없는지 확인해 주세요. ")
        case .similar: tr("These are different shots of the same scene, not copies. Look through them before deleting. ", "똑같은 사진이 아니라 비슷하게 여러 번 찍은 사진이에요. 지우기 전에 꼭 훑어보세요. ")
        default: tr("The app can be wrong, so look through them before deleting. ", "앱이 잘못 찾은 사진도 있을 수 있으니 지우기 전에 훑어보세요. ")
        }
    }

    private func photos(_ c: PhotoCore.Category) -> some View {
        PhotoGrid(lists: c.criterion.isGrouped ? c.groups : [c.flat], grouped: c.criterion.isGrouped).id(c.id)
    }

    private var bottom: some View {
        HStack {
            Text(tr("To discard: \(nPhotos(model.reviewList.count))", "버리기 \(model.reviewList.count.formatted())장")).font(.title3.bold()).monospacedDigit()
            if model.unseen > 0 { Text(tr("\(nPhotos(model.unseen)) not checked yet (could not be loaded from iCloud)", "아직 못 본 사진 \(model.unseen.formatted())장 (iCloud에서 받지 못함)")).foregroundStyle(.secondary)
                Button(tr("Check Again", "다시 살펴보기")) { model.begin(ask: false) } }
            Spacer()
            Button(tr("Review and Delete", "훑어보고 지우기")) { model.reviewing = true }.buttonStyle(.borderedProminent).controlSize(.large).disabled(model.reviewList.isEmpty)
        }.padding(.horizontal, 16).padding(.vertical, 10)
    }
}

/// Photos in rows, in one list or in groups. Arrow keys move, Space marks and Return shows the photo larger.
struct PhotoGrid: View {
    @Environment(Model.self) private var model
    var lists: [[String]]
    var grouped: Bool
    @State private var width = 0.0
    @State private var drawn = Drawn()
    @FocusState private var focus: Bool

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                Group {
                    if grouped {
                        LazyVStack(alignment: .leading, spacing: 12) { ForEach(lists, id: \.self) { l in
                            GroupRow(ids: l).onAppear { drawn.groups.insert(l[0]) }.onDisappear { drawn.groups.remove(l[0]) }
                        } }
                    } else {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 170), spacing: 10)], spacing: 10) {
                            ForEach(lists[0], id: \.self) { PhotoCell(id: $0, list: lists[0]) }
                        }
                    }
                }
                .onGeometryChange(for: Double.self) { $0.size.width } action: { width = $0 }
                .padding(16)
            }
            .focusable().focused($focus).focusEffectDisabled()
            .onAppear { focus = true }
            .onChange(of: model.clicks) { focus = true }
            .onChange(of: model.big) { if model.big == nil { focus = true; show(reader) } }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { k in
                let rows = photoRows(lists, columns: photoColumns(grouped ? width - 20 : width))
                model.cursor = nextPhoto(rows, from: model.cursor, k.key)
                show(reader)
                return .handled
            }
            .onKeyPress(.space, phases: .down) { _ in mark(); return .handled }
            .onKeyPress(.return, phases: .down) { _ in
                guard let id = model.cursor, let l = lists.first(where: { $0.contains(id) }) else { return .ignored }
                model.bigList = l; model.big = id
                return .handled
            }
        }
    }
    private func show(_ r: ScrollViewProxy) {
        guard let id = model.cursor, let l = lists.first(where: { $0.contains(id) }) else { return }
        // A photo in a group that is far away does not exist yet, so go to its group first.
        guard grouped, !drawn.groups.contains(l[0]) else { return r.scrollTo(id, anchor: .center) }
        r.scrollTo(l, anchor: .top)
        Task { r.scrollTo(id, anchor: .center) }
    }
    private func mark() {
        guard let id = model.cursor, let l = lists.first(where: { $0.contains(id) }), let i = l.firstIndex(of: id) else { return }
        model.toggle(id)
        // On the review page an unmarked photo leaves the list, so step to its neighbour.
        if model.reviewing, !model.picks.contains(id) { model.cursor = i + 1 < l.count ? l[i + 1] : i > 0 ? l[i - 1] : nil }
    }
}

/// The groups that are on or near the screen.
private final class Drawn { var groups: Set<String> = [] }

/// How many photos fit side by side: at least 170 wide, 10 apart, as in the grids.
func photoColumns(_ width: Double) -> Int { max(1, Int((width + 10) / 180)) }
func photoRows(_ lists: [[String]], columns: Int) -> [[String]] {
    lists.flatMap { l in stride(from: 0, to: l.count, by: columns).map { Array(l[$0..<min($0 + columns, l.count)]) } }
}
func nextPhoto(_ rows: [[String]], from: String?, _ key: KeyEquivalent) -> String? {
    guard let from, let r = rows.firstIndex(where: { $0.contains(from) }), let c = rows[r].firstIndex(of: from) else { return rows.first?.first }
    switch key {
    case .leftArrow: return c > 0 ? rows[r][c - 1] : r > 0 ? rows[r - 1].last : from
    case .rightArrow: return c + 1 < rows[r].count ? rows[r][c + 1] : r + 1 < rows.count ? rows[r + 1].first : from
    case .upArrow, .downArrow:
        let n = key == .upArrow ? r - 1 : r + 1
        return rows.indices.contains(n) ? rows[n][min(c, rows[n].count - 1)] : from
    default: return from
    }
}

struct GroupRow: View {
    @Environment(Model.self) private var model
    var ids: [String]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 170, maximum: 230), spacing: 10)], alignment: .leading, spacing: 10) {
                ForEach(ids, id: \.self) { PhotoCell(id: $0, list: ids, best: $0 == ids[0]) }
            }
            if ids.allSatisfy(model.picks.contains) {
                Label(tr("No photo in this group will be left", "이 묶음은 한 장도 남지 않아요"), systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red).fontWeight(.semibold)
            }
        }
        .padding(10).background(.quaternary.opacity(0.35), in: .rect(cornerRadius: 12))
    }
}

struct PhotoCell: View {
    @Environment(Model.self) private var model
    var id: String
    var list: [String]
    var best = false
    @State private var hover = false

    var body: some View {
        let out = model.picks.contains(id), p = model.photo(id)
        VStack(alignment: .leading, spacing: 4) {
            Picture(id: id, side: 460, fill: false)
                .frame(maxWidth: .infinity).frame(height: 170)
                .background(.quaternary.opacity(0.4)).opacity(out ? 0.4 : 1)
                .clipShape(.rect(cornerRadius: 7))
                .overlay(alignment: .topTrailing) {
                    Button { model.bigList = list; model.big = id } label: { Image(systemName: "arrow.up.left.and.arrow.down.right").padding(6).background(.regularMaterial, in: .circle) }
                        .buttonStyle(.plain).padding(6).opacity(hover ? 1 : 0.001).accessibilityLabel(tr("View larger", "크게 보기"))
                }
                .overlay(alignment: .topLeading) { if p?.favourite == true { Image(systemName: "heart.fill").foregroundStyle(.pink).padding(8).accessibilityLabel(tr("Favourite", "즐겨찾기")) } }
            HStack(spacing: 4) {
                Image(systemName: out ? "trash.fill" : best ? "checkmark.circle.fill" : "circle").accessibilityHidden(true)
                Text(out ? tr("Discard", "버리기") : best ? tr("Suggested: keep", "추천: 남기기") : tr("Kept", "남김")).fontWeight(.semibold)
            }.font(.callout).foregroundStyle(out ? .red : best ? .green : .secondary)
            Text(p.map { Date(timeIntervalSince1970: $0.date).formatted(.dateTime.year().month().day().hour().minute()) } ?? "")
                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(5)
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(out ? .red : .clear, lineWidth: 3) }
        .overlay { if model.cursor == id { RoundedRectangle(cornerRadius: 13).strokeBorder(.tint, lineWidth: 3).padding(-4) } }
        .contentShape(.rect).onHover { hover = $0 }
        .onTapGesture { model.cursor = id; model.toggle(id); model.clicks += 1 }
        .accessibilityElement(children: .combine).accessibilityAddTraits(.isButton)
        .accessibilityAction { model.toggle(id) }
        .accessibilityAction(named: tr("View larger", "크게 보기")) { model.bigList = list; model.big = id }
    }
}

/// Loads a photo for display. `nil` while loading, then the picture or a quiet placeholder.
struct Picture: View {
    @Environment(Model.self) private var model
    var id: String, side: Int, fill: Bool
    @State private var image: CGImage?
    @State private var failed = false
    @MainActor private static let kept: NSCache<NSString, CGImage> = { let c = NSCache<NSString, CGImage>(); c.countLimit = 600; return c }()

    var body: some View {
        ZStack {
            if let image { Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: fill ? .fill : .fit) }
            else if failed { Image(systemName: "icloud.slash").foregroundStyle(.secondary) }
            else { ProgressView().controlSize(.small) }
        }
        .task(id: id) {
            let key = "\(id)|\(side)" as NSString
            if let k = Self.kept.object(forKey: key) { image = k; return }
            image = nil; failed = false
            let got = await model.source.image(id, side: side)
            guard !Task.isCancelled else { return }
            if let got { Self.kept.setObject(got, forKey: key) }
            image = got; failed = got == nil
        }
    }
}

struct BigView: View {
    @Environment(Model.self) private var model
    @FocusState private var focus: Bool

    var body: some View {
        if let id = model.big {
            let list = model.bigList, at = list.firstIndex(of: id) ?? 0, out = model.picks.contains(id)
            ZStack {
                Color.black.opacity(0.94).ignoresSafeArea().onTapGesture { model.big = nil }
                VStack(spacing: 12) {
                    Picture(id: id, side: 2000, fill: false).frame(maxWidth: .infinity, maxHeight: .infinity)
                    HStack(spacing: 14) {
                        Button { go(-1) } label: { Label(tr("Previous", "이전"), systemImage: "chevron.left") }.disabled(at == 0)
                        Text("\(at + 1) / \(list.count)").monospacedDigit().foregroundStyle(.white)
                        Button { go(1) } label: { Label(tr("Next", "다음"), systemImage: "chevron.right") }.disabled(at + 1 >= list.count)
                        Button(out ? tr("Keep", "남기기") : tr("Discard", "버리기")) { model.toggle(id) }.buttonStyle(.borderedProminent).tint(out ? .green : .red)
                        Button(tr("Close", "닫기")) { model.big = nil }.keyboardShortcut(.cancelAction)
                    }.controlSize(.large)
                }.padding(20)
            }
            .environment(\.colorScheme, .dark)
            .focusable().focused($focus).focusEffectDisabled().onAppear { focus = true }
            .onKeyPress(.leftArrow) { go(-1); return .handled }
            .onKeyPress(.rightArrow) { go(1); return .handled }
            .onKeyPress(.space, phases: .down) { _ in model.toggle(id); return .handled }
            .onKeyPress(.return, phases: .down) { _ in model.big = nil; return .handled }
        }
    }
    private func go(_ n: Int) {
        guard let id = model.big, let i = model.bigList.firstIndex(of: id), model.bigList.indices.contains(i + n) else { return }
        model.big = model.bigList[i + n]
    }
}
