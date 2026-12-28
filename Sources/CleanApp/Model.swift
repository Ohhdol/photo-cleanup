import AppKit
import PhotoCore
import SwiftUI

/// What the person decided, saved after every change.
struct Saved: Codable, Equatable {
    var picks: Set<String> = []
    var criteria: [Criterion] = Criterion.defaults
}

@MainActor @Observable final class Model {
    enum Phase: Equatable { case start, noAccess(limited: Bool), analysing, ready, failed(String) }
    let source: any PhotoSource
    var phase = Phase.start
    var progress = Progress()
    var unseen = 0
    var total = 0
    var categories: [PhotoCore.Category] = []
    var tab = "same"
    var reviewing = false
    var big: String? { didSet { if let big { cursor = big } } }     // photo shown large
    var cursor: String?                 // photo the keyboard is on
    var clicks = 0                      // raised by a click, so that the keyboard follows the mouse
    var bigList: [String] = []
    var notice: String?
    var askEmptied = 0                  // groups that would lose every photo
    var deleting = false
    private(set) var saved = Saved()
    private(set) var engine = Engine(items: [], pairs: [])
    private var job: Task<Void, Never>?
    private var pending: [String] = []
    private var file: URL { source.folder.appending(path: "choices.json") }

    init(source: any PhotoSource) {
        self.source = source
        guard FileManager.default.fileExists(atPath: file.path) else { return }
        if let d = try? Data(contentsOf: file), let s = try? JSONDecoder().decode(Saved.self, from: d) { saved = s; saved.criteria = s.criteria.map(\.inThisLanguage) } else {
            // Never overwrite a record that could not be read.
            try? FileManager.default.moveItem(at: file, to: file.appendingPathExtension("unreadable-\(Int(Date().timeIntervalSince1970))"))
            notice = tr("Your earlier choices could not be read, so you are starting fresh. Your photos are untouched.", "전에 고른 내용을 읽지 못해 처음부터 시작합니다. 사진은 그대로 있습니다.")
        }
    }

    var picks: Set<String> { saved.picks }
    var criteria: [Criterion] { saved.criteria }
    var category: PhotoCore.Category? { categories.first { $0.id == tab } }
    func photo(_ id: String) -> Photo? { engine.items[id]?.photo }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: source.folder, withIntermediateDirectories: true)
            try JSONEncoder().encode(saved).write(to: file, options: .atomic)
        } catch { notice = tr("Your choices could not be saved. Please check the free space on your Mac.", "고른 내용을 저장하지 못했습니다. Mac의 남은 공간을 확인해 주세요.") }
    }

    // MARK: Scan

    func begin(ask: Bool) {
        guard job == nil else { return }
        job = Task {
            defer { job = nil }
            switch await source.access(ask: ask) {
            case .notAsked: phase = .start; return
            case .denied: phase = .noAccess(limited: false); return
            case .limited: phase = .noAccess(limited: true); return
            case .allowed: break
            }
            phase = .analysing
            let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: tr("Looking through photos", "사진 분석"))
            defer { ProcessInfo.processInfo.endActivity(awake) }
            do {
                let analyzer = Analyzer(source: source)
                let r = try await Task.detached(priority: .userInitiated) {
                    try await analyzer.run { p in Task { @MainActor [weak self] in self?.show(p) } }
                }.value
                engine = r.engine
                unseen = r.unseen
                await refresh()
                phase = .ready
            } catch { phase = .failed(tr("The scan stopped. Everything seen so far is saved, so you can continue.", "분석하다가 멈췄습니다. 지금까지 본 내용은 저장되어 있어 이어서 할 수 있습니다.")) }
        }
    }

    private func show(_ p: Progress) {
        if p.step == progress.step, p.done < progress.done { return }     // late arrivals
        progress = p
    }

    func compute(_ c: [Criterion]) async -> [PhotoCore.Category] {
        let e = engine
        return await Task.detached(priority: .userInitiated) { e.categories(c) }.value
    }

    func refresh() async {
        // Drop marks on photos that are gone or became favourites.
        let kept = saved.picks.filter { engine.items[$0].map { !$0.photo.favourite } ?? false }
        if kept != saved.picks, unseen == 0 { saved.picks = kept; save() }
        categories = await compute(criteria)
        total = engine.items.count
        if category == nil { tab = categories.first?.id ?? "same" }
    }

    // MARK: Marks

    func toggle(_ id: String) {
        guard photo(id)?.favourite != true else { notice = tr("Favourites cannot be marked for deletion.", "즐겨찾기한 사진은 버리기로 고를 수 없습니다."); return }
        if saved.picks.remove(id) == nil { saved.picks.insert(id) }
        save()
    }
    func pick(_ ids: [String]) { saved.picks.formUnion(ids.filter { photo($0)?.favourite == false }); save() }
    func unpick(_ ids: [String]) { saved.picks.subtract(ids); save() }

    // MARK: Criteria

    func add(_ c: Criterion) async {
        if let i = saved.criteria.firstIndex(where: { $0.id == c.id }) { saved.criteria[i] = c } else { saved.criteria.append(c) }
        save()
        await refresh()
        tab = c.id
    }
    func remove(_ c: Criterion) async {
        saved.criteria.removeAll { $0.id == c.id && $0.kind == .custom }
        save()
        await refresh()
    }
    func restore(_ c: Criterion) async { if let o = c.original { await add(o) } }

    // MARK: Delete

    var reviewList: [String] { picks.filter { photo($0) != nil }.sorted { (photo($0)!.date, $0) < (photo($1)!.date, $1) } }

    /// `sure` is true after the person confirmed that some groups will lose every photo.
    func delete(sure: Bool) async {
        guard !deleting else { return }
        deleting = true
        defer { deleting = false }
        if !sure {
            let want = reviewList, now = await source.current(want)
            pending = want.filter { now[$0] == false }
            let dropped = want.filter { now[$0] != false }
            if !dropped.isEmpty {
                pending = []
                saved.picks.subtract(dropped); save()
                notice = tr("\(nPhotos(dropped.count)) disappeared or became a favourite in the meantime and will be left out. Please check again.", "그 사이 없어졌거나 즐겨찾기한 사진 \(dropped.count)장은 뺐습니다. 다시 확인하고 눌러 주세요.")
                return
            }
            guard !pending.isEmpty else { return }
            let gone = engine.emptied(categories, picks: Set(pending)).count
            if gone > 0 { askEmptied = gone; return }
        }
        let ids = pending
        pending = []
        do {
            guard !ids.isEmpty, try await source.delete(ids) else { return }
            saved.picks.subtract(ids); save()
            engine = engine.without(Set(ids))
            await refresh()
            reviewing = false
            notice = tr("Deleted \(nPhotos(ids.count)). You can bring them back from Recently Deleted in the Photos app.", "\(ids.count.formatted())장을 지웠습니다. 사진 앱의 '최근 삭제된 항목'에서 되돌릴 수 있습니다.")
        } catch { notice = tr("Nothing was deleted. Your photos are untouched. Please try again in a moment.", "지우지 못했습니다. 사진은 그대로 있습니다. 잠시 뒤 다시 눌러 주세요.") }
    }
}
