import AILink
import AppKit
import PhotoCore
import SwiftUI

/// The ways to connect an AI. A person picks one.
enum Service: String, CaseIterable, Identifiable {
    case chatgpt, openai, claude
    var id: Self { self }
    var name: String {
        switch self {
        case .chatgpt: tr("ChatGPT account", "ChatGPT 계정")
        case .openai: tr("OpenAI API key", "OpenAI API 키")
        case .claude: tr("Claude API key", "Claude API 키")
        }
    }
    var company: String { self == .claude ? "Anthropic" : "OpenAI" }
    var usesKey: Bool { self != .chatgpt }
    var about: String {
        switch self {
        case .chatgpt: tr("Needs a paid ChatGPT plan and uses a little of its allowance. You sign in on OpenAI's own page, so this app never sees your password.",
                          "유료 ChatGPT 계정이 필요하고, 구독 사용량을 조금 써요. 로그인은 OpenAI 페이지에서 하므로 이 앱은 비밀번호를 볼 수 없어요.")
        case .openai: tr("Paid per use through your OpenAI API account. This is separate from a ChatGPT plan.",
                         "OpenAI API 계정으로 쓴 만큼 돈을 내요. ChatGPT 구독과는 별개예요.")
        case .claude: tr("Paid per use through your Claude Console account. A Claude Pro or Max plan cannot be used here, because Anthropic does not allow it in other apps.",
                         "Claude Console 계정으로 쓴 만큼 돈을 내요. Claude Pro나 Max 구독은 Anthropic이 다른 앱에서 쓰는 것을 허용하지 않아 쓸 수 없어요.")
        }
    }
    var keyPage: URL { URL(string: self == .claude ? "https://platform.claude.com/settings/keys" : "https://platform.openai.com/api-keys")! }
}

protocol ChatBackend: Sendable {
    func ready() async -> Bool
    func connect(key: String) async throws
    /// False if the sign-in is gone from this Mac but the provider could not be told.
    func disconnect() async throws -> Bool
    func models() async throws -> [AIModel]
    func answer(model: String, instructions: String, turns: [Turn]) async throws -> String
}

struct ChatGPTBackend: ChatBackend {
    let session = Session()
    func ready() async -> Bool { await session.isSignedIn }
    func connect(key: String) async throws { try await session.signIn { u in Task { @MainActor in NSWorkspace.shared.open(u) } } }
    func disconnect() async throws -> Bool { try await session.signOut() }
    func models() async throws -> [AIModel] { try await ChatGPTProvider(session: session).models() }
    func answer(model: String, instructions: String, turns: [Turn]) async throws -> String {
        try await ChatGPTProvider(session: session).answer(model: model, instructions: instructions, turns: turns)
    }
}

struct KeyBackend: ChatBackend {
    let kind: KeyKind
    var keys = Keys()
    func ready() async -> Bool { keys.has(kind) }
    func connect(key: String) async throws { try await keys.save(key, for: kind) }
    func disconnect() async throws -> Bool { try keys.remove(kind); return true }
    func models() async throws -> [AIModel] { try await keys.provider(kind).models() }
    func answer(model: String, instructions: String, turns: [Turn]) async throws -> String {
        try await keys.provider(kind).answer(model: model, instructions: instructions, turns: turns)
    }
}

/// Plain words for a problem. Never includes what the provider sent back, which could repeat private text.
func explain(_ e: Error, _ s: Service) -> String {
    let still = tr(" You can keep tidying photos without it.", " 사진 정리는 그대로 할 수 있습니다.")
    if e is Keychain.Failure {
        return tr("macOS did not let the app use its saved sign-in. Try again and choose Always Allow, or connect again.", "macOS가 저장된 로그인 정보를 쓰지 못하게 했습니다. 다시 하면서 '항상 허용'을 누르거나 새로 연결해 주세요.")
    }
    switch e as? LinkError {
    case .denied: return tr("Sign-in was cancelled.", "로그인을 취소했습니다.")
    case .planNotShared: return tr("Using your ChatGPT plan was not allowed. Connect again and turn that permission on.", "ChatGPT 구독 사용이 허용되지 않았습니다. 다시 연결하면서 '사용 허용'을 켜 주세요.")
    case .signInAgain, .badIDToken, .badCallback: return tr("Please sign in to ChatGPT again.", "ChatGPT에 다시 로그인해 주세요.")
    case .notEligible: return s == .chatgpt ? tr("This ChatGPT account cannot be used here. Please check that it has a paid plan.", "이 ChatGPT 계정으로는 연결할 수 없습니다. 유료 구독 계정인지 확인해 주세요.") + still
        : tr("This key is not allowed to do that. Please check its permissions at \(s.company).", "이 키에는 권한이 없습니다. \(s.company)에서 키의 권한을 확인해 주세요.") + still
    case .limitReached: return tr("The usage limit has been reached. Please try again later.", "사용 한도가 찼습니다. 나중에 다시 해 주세요.") + still
    case .noCredit: return tr("Your \(s.company) API account has no credit left. Please check its billing page.", "\(s.company) API 계정에 남은 금액이 없습니다. 결제 화면을 확인해 주세요.") + still
    case .keyRefused: return tr("\(s.company) did not accept this key. Please check it or make a new one.", "\(s.company)에서 이 키를 받아들이지 않았습니다. 키를 확인하거나 새로 만들어 주세요.")
    case .refused: return tr("The AI declined to answer that. Please say it another way.", "AI가 이 말에는 답하지 않았습니다. 다르게 말씀해 주세요.")
    case .badKey(.empty): return tr("Please paste your key first.", "먼저 키를 붙여 넣어 주세요.")
    case .badKey(.shape): return tr("That is not a complete key. The full key is shown only once, when you create it. If you no longer have it, please make a new one.", "키 전체가 아닙니다. 전체 키는 만들 때 한 번만 보입니다. 복사해 두지 않았다면 새로 만들어 주세요.")
    case .badKey(.otherProvider): return tr("That key is from a different company. It was not sent anywhere.", "다른 회사의 키입니다. 어디에도 보내지 않았습니다.")
    case .badKey(.subscriptionToken): return tr("That is a Claude subscription token, which other apps may not use. Please make an API key in the Claude Console.", "Claude 구독용 토큰이라 다른 앱에서 쓸 수 없습니다. Claude Console에서 API 키를 만들어 주세요.")
    case .badKey(.adminKey): return tr("That is an admin key, which is far too powerful for this app. Please make an ordinary API key.", "관리자 키는 권한이 너무 큽니다. 일반 API 키를 만들어 주세요.")
    default: return tr("Could not reach \(s.company). Please check your internet connection and try again.", "\(s.company)에 연결하지 못했습니다. 인터넷을 확인하고 다시 해 주세요.") + still
    }
}

@MainActor @Observable final class Chat {
    struct Line: Identifiable {
        let id = UUID()
        var mine: Bool
        var text: String
        var proposal: Proposal?
        var preview: Preview?
        var closed = false              // its buttons no longer apply
    }
    struct Preview {
        var criterion: Criterion
        var ids: [String]
        var count: Int
        var share: Double
    }
    let model: Model
    let backends: [Service: any ChatBackend]
    private let memory: UserDefaults
    private(set) var service: Service
    private(set) var models: [AIModel] = []
    var lines: [Line] = []
    var turns: [Turn] = []
    var connected = false
    var busy = false
    var trouble: String?
    private let subjects = knownSubjects()
    private var job: Task<Void, Never>?
    private var generation = 0          // raised when the conversation starts over

    init(model: Model, backends: [Service: any ChatBackend], memory: UserDefaults = .standard) {
        (self.model, self.backends, self.memory) = (model, backends, memory)
        service = memory.string(forKey: "service").flatMap(Service.init) ?? .chatgpt
    }
    private var backend: any ChatBackend { backends[service]! }

    /// The AI model in use: the person's choice, or the provider's first.
    var chosen: AIModel? { models.first { $0.id == memory.string(forKey: "model-" + service.rawValue) } ?? models.first }
    func choose(_ m: AIModel) { memory.set(m.id, forKey: "model-" + service.rawValue); models = models }

    func check() async {
        if lines.isEmpty { greet() }
        let g = generation, ok = await backend.ready()
        guard g == generation else { return }
        connected = ok
        guard ok, models.isEmpty, let m = try? await backend.models(), g == generation else { return }
        models = m
    }
    /// Starts a new conversation, so words said to one company are never passed on to another.
    func use(_ s: Service) {
        guard s != service else { return }
        reset()
        service = s; memory.set(s.rawValue, forKey: "service")
        connected = false; models = []
        Task { await check() }
    }
    private func greet() { lines = [Line(mine: false, text: tr("Which photos are you looking for? You can make a new criterion, or make an existing one stricter or wider.", "어떤 사진을 찾고 싶으세요? 새 기준을 만들거나, 지금 있는 기준을 더 엄격하거나 넓게 바꿀 수 있어요."))] }
    func reset() { job?.cancel(); generation += 1; busy = false; turns = []; trouble = nil; greet() }

    func connect(key: String = "") {
        guard !busy else { return }
        busy = true; trouble = nil
        let g = generation, s = service, b = backend
        job = Task {
            defer { if g == generation { busy = false } }
            do {
                try await b.connect(key: key)
                guard g == generation else { return }
                await check()
            } catch { if g == generation, !Task.isCancelled { trouble = explain(error, s) } }
        }
    }
    func cancel() { job?.cancel() }
    func disconnect() async {
        reset()
        let s = service
        do {
            let told = try await backend.disconnect()
            guard s == service else { return }
            connected = false; models = []
            if !told { trouble = tr("Signed out on this Mac, but OpenAI could not be told. To be sure, also remove this app in your ChatGPT settings.", "이 Mac에서는 로그아웃했지만 OpenAI에 알리지 못했습니다. ChatGPT 설정에서도 이 앱을 없애 주세요.") }
        } catch { if s == service { trouble = tr("Could not remove it. Please try again.", "없애지 못했습니다. 다시 해 주세요.") } }
    }

    func say(_ text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !busy else { return }
        close()
        lines.append(Line(mine: true, text: t))
        turns.append(Turn(mine: true, text: t))
        start()
    }
    private func close() { for i in lines.indices { lines[i].closed = true } }

    func retry() { if !busy, turns.last?.mine == true { start() } }
    /// Busy from this moment on, so a quick second message cannot start a second answer.
    private func start() { busy = true; job = Task { await reply() } }

    private func reply() async {
        let mine = generation, s = service, b = backend
        trouble = nil
        defer { if mine == generation { busy = false } }
        let how = ChatContract.instructions(criteria: model.criteria, subjects: subjects)
        var ask = turns
        do {
            if models.isEmpty {
                let m = try await b.models()
                guard mine == generation else { return }
                models = m
            }
            guard let ai = chosen else { throw LinkError.notEligible("no model") }
            for attempt in 0..<2 {
                let raw = try await b.answer(model: ai.id, instructions: how, turns: ask)
                try Task.checkCancellation()
                guard mine == generation else { return }
                let a = ChatContract.read(raw, criteria: model.criteria, subjects: Set(subjects))
                if let p = a.problem, attempt == 0 {
                    ask += [Turn(mine: false, text: raw), Turn(mine: true, text: "[App notice] Your proposal could not be read: \(p) Correct it, keep the same meaning, and write the whole answer again.")]
                    continue
                }
                let text = a.problem != nil ? tr("I could not turn that into a criterion. Could you say it a little differently?", "말씀하신 기준을 정리하지 못했어요. 조금 다르게 말씀해 주시겠어요?") : a.text.isEmpty ? tr("Shall I use this?", "이렇게 할까요?") : a.text
                turns.append(Turn(mine: false, text: a.problem == nil && !raw.isEmpty ? raw : text))
                lines.append(Line(mine: false, text: text, proposal: a.proposal))
                return
            }
        } catch {
            if Task.isCancelled || mine != generation { return }
            trouble = explain(error, s)
            if let e = error as? LinkError, [.signInAgain, .planNotShared, .keyRefused].contains(e) { connected = false }
        }
    }

    /// Looks through the photos on this Mac and shows a sample. Nothing here is sent to the AI.
    func accept(_ line: Line) async {
        guard let p = line.proposal, !busy else { return }
        busy = true
        defer { busy = false }
        close()
        let c = ChatContract.apply(p, to: model.criteria, newID: "c" + UUID().uuidString.prefix(8))
        let ids = await model.compute([c]).first?.suggested ?? []
        let n = min(12, ids.count)
        let sample = (0..<n).map { ids[$0 * ids.count / n] }
        lines.append(Line(mine: false, text: ids.isEmpty ? tr("No photos match. Shall we change it a little?", "맞는 사진이 없어요. 기준을 조금 바꿔 볼까요?") : tr("I found \(nPhotos(ids.count)) like these. Is this right?", "이런 사진 \(ids.count.formatted())장을 찾았어요. 맞나요?"),
                          preview: Preview(criterion: c, ids: sample, count: ids.count, share: Double(ids.count) / Double(max(1, model.total)))))
    }

    func confirm(_ line: Line) async {
        guard let v = line.preview else { return }
        close()
        let new = !model.criteria.contains { $0.id == v.criterion.id }
        await model.add(v.criterion)
        lines.append(Line(mine: false, text: new ? tr("Added '\(v.criterion.name)'. Tell me if you need anything else.", "'\(v.criterion.name)' 분류를 추가했어요. 더 필요한 기준이 있으면 말씀해 주세요.") : tr("Changed '\(v.criterion.name)'.", "'\(v.criterion.name)' 기준을 바꿨어요.")))
        turns.append(Turn(mine: true, text: "[App notice] The person confirmed this criterion."))
        turns.append(Turn(mine: false, text: tr("Confirmed.", "확정했습니다.")))
    }
}
