import Foundation
import LURICore
import Observation

@MainActor @Observable
final class Conversation {
    private(set) var id = UUID()
    var draft = ""
    var reference: ReferenceImage?
    private var retryReference: ReferenceImage?
    private(set) var messages: [ChatMessage] = []
    private(set) var storageError: String?
    private var history: ConversationHistory?
    private var savedCount = 0

    private let photo: Photo
    private let repository: LibraryRepository?
    private(set) var ready: Bool

    init(photo: Photo, repository: LibraryRepository?) {
        self.photo = photo
        self.repository = repository
        ready = repository == nil
    }

    func restore() async {
        guard !ready, let repository else { return }
        do {
            let (history, saved) = try await ConversationHistory.restore(repository: repository, photo: photo)
            guard !Task.isCancelled, !ready else { return }
            messages = saved
            savedCount = saved.count
            self.history = history
            storageError = nil
        } catch {
            guard !Task.isCancelled, !ready else { return }
            storageError = "会話を復元できません。今回はこの写真の会話を保存しません。"
        }
        ready = true
    }

    // Drafts, proposals, retries and the live thread survive switching photos.
    func releaseHistory() {
        guard history != nil, !busy, savedCount == messages.count else { return }
        messages = []
        savedCount = 0
        history = nil
        ready = false
    }

    private func record(_ text: String, role: ChatMessage.Role, layer: UUID? = nil, reference: ReferenceImage? = nil) {
        messages.append(ChatMessage(text, role: role, layer: layer, reference: reference))
        savePending()
    }

    func savePending() {
        guard let history else { return }
        do {
            while savedCount < messages.count {
                try history.append(messages[savedCount])
                savedCount += 1
            }
            storageError = nil
        } catch {
            storageError = "会話を保存できませんでした。"
        }
    }

    var canRetrySave: Bool { history != nil && savedCount < messages.count }

    func clearHistory() {
        guard ready, !busy else { return }
        do {
            try history?.clear()
            messages.removeAll()
            agentSteps.removeAll()
            savedCount = 0
            if history != nil { storageError = nil }
            proposal = nil
            retry = nil
            reference = nil
            retryReference = nil
            error = nil
            highlighted = nil
            // A subsequent instruction must never reuse the previous Codex thread.
            id = UUID()
        } catch {
            storageError = "会話を削除できませんでした。もう一度お試しください。"
        }
    }

    func declineProposal() {
        proposal = nil
        record("提案を見送りました。", role: .notice)
    }

    var proposal: AssistantReply?
    var error: String?
    var retry: String?
    struct AgentStep: Identifiable {
        let id: Int
        var summary = ""
        var reason = ""
        var next = ""
    }

    private(set) var agentSteps: [AgentStep] = []
    private(set) var agentProgress: String?
    var receiving = false
    var highlighted: UUID?
    private var token: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    var busy: Bool { token != nil }

    func stop() {
        guard busy else { return }
        token = nil
        agentProgress = nil
        task?.cancel()
        task = nil
        record("停止しました。", role: .notice)
    }

    func start(_ text: String, editor: Editor, store: EditorStore, renderer: PreviewRenderer,
               histogram: Histogram?, client: any AssistantClient,
               inference: InferenceSettings, agentLimit: Int) {
        let instruction = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ready, !busy, !store.dragging, proposal == nil, !instruction.isEmpty else { return }
        let state = store.current
        let requestID = UUID()
        token = requestID
        agentSteps.removeAll()
        error = nil
        receiving = false
        let attachment = retry == nil ? reference : retryReference
        if retry == nil {
            draft = ""
            reference = nil
        }
        retryReference = nil
        retry = nil
        let context = AssistantRequest.recentContext(messages)
        record(instruction, role: .user, reference: attachment)
        task = Task { [self, weak editor] in
            defer {
                if token == requestID {
                    token = nil
                    task = nil
                    agentProgress = nil
                    if editor?.showAssistant == false { releaseHistory() }
                }
            }
            do {
                var agent = DevelopmentAgent(original: state, limit: agentLimit,
                                             supportsProfile: editor?.frame?.alternateLensImage != nil)
                let analyzer = Analyzer()
                while true {
                    try Task.checkCancellation()
                    receiving = false
                    let pass = agent.pass
                    let step = agentSteps.count
                    agentSteps.append(AgentStep(id: pass))
                    let count = "  \(pass) / \(agent.limit)"
                    agentProgress = (pass == 1 ? "分析中" : "試作画像を作成中") + count
                    let preview = agent.preview
                    let image = try await renderer.render(preview)
                    var stats = histogram
                    if agent.pass > 1 || stats == nil {
                        stats = try await analyzer.analyze(image, quick: false)
                    }
                    var input = try await AssistantRequest.make(image: image, state: preview, histogram: stats,
                                                                instruction: instruction, context: context, agent: agent, reference: attachment)
                    try Task.checkCancellation()
                    guard editor?.store === store, token == requestID else { return }
                    input.inference = inference
                    let timer = QualityMetrics.Timer()
                    timer?.mark("ai.connect")
                    if pass > 1 { agentProgress = "再評価中" + count }
                    let response = try await client.send(input, conversation: id) { [weak self] event in
                        if case .receiving = event { timer?.mark("ai.first") }
                        await MainActor.run {
                            guard let self, self.token == requestID else { return }
                            switch event {
                            case .receiving: self.receiving = true
                            case .reasoningSummary(let summary): self.agentSteps[step].summary = summary
                            }
                        }
                    }
                    guard let editor, editor.store === store, token == requestID, !Task.isCancelled else { return }
                    timer?.mark("ai.result")
                    agentSteps[step].reason = response.message
                    guard let reply = try agent.evaluate(response) else {
                        let values = Self.summary(response.changes, curves: response.curves, style: response.style, raw: state.isRaw)
                        agentSteps[step].next = "試作して再評価します。\n" + values
                        continue
                    }
                    if !reply.isEmpty { agentSteps[step].next = "確認済みの試作を採用します。" }
                    if reply.isEmpty {
                        record(reply.message, role: .assistant)
                    } else if store.dragging || store.current.revision != state.revision {
                        record(reply.message + "\n提案： " + Self.summary(reply.changes, curves: reply.curves, style: reply.style, raw: state.isRaw), role: .assistant)
                        proposal = reply
                    } else {
                        apply(reply, editor: editor, store: store, timer: timer)
                    }
                    return
                }
            } catch {
                guard token == requestID, !Task.isCancelled else { return }
                if error as? AssistantFailure == .reviewLimit {
                    record(AssistantFailure.reviewLimit.localizedDescription, role: .notice)
                    return
                }
                if let failure = error as? AssistantFailure, failure == .selection || failure == .unavailable {
                    editor?.invalidateModels()
                }
                self.error = (error as? AssistantFailure ?? .connection).localizedDescription
                record("送信に失敗しました。", role: .notice)
                retryReference = attachment
                retry = instruction
            }
        }
    }

    func apply(_ reply: AssistantReply, editor: Editor, store: EditorStore, timer: QualityMetrics.Timer? = nil) {
        guard editor.store === store, !store.dragging else { return }
        let before = store.current.revision
        editor.edit(.addAI(reply.changes, curves: reply.curves, style: reply.style), aiTimer: timer)
        guard store.current.revision != before else { return }
        let wasProposal = proposal != nil
        proposal = nil
        let layer = store.selected
        highlighted = layer
        let summary = Self.summary(reply.changes, curves: reply.curves, style: reply.style, raw: store.current.isRaw) + " を追加"
        record(wasProposal ? summary : reply.message + "\n" + summary,
               role: wasProposal ? .notice : .assistant, layer: layer)
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if highlighted == layer { highlighted = nil }
        }
    }

    static func summary(_ values: [Adjustment: Double], curves: Curves = [:], style: LayerStyle = .init(), raw: Bool) -> String {
        let numbers = Adjustment.allCases.compactMap { key -> String? in
            guard let value = values[key] else { return nil }
            let unit = key.unit(raw: raw)
            let sign = value > 0 && key.limits(raw: raw).lowerBound < 0 ? "+" : ""
            let suffix = unit == .relative ? "" : " " + unit.rawValue
            return key.rawValue + " " + sign + value.formatted() + suffix
        }
        let lines = CurveChannel.allCases.compactMap { channel -> String? in
            guard let points = curves[channel] else { return nil }
            return channel.name + " " + points.map { "\($0.x)→\($0.y)" }.joined(separator: " ")
        }
        return (numbers + lines + [style.summary]).filter { !$0.isEmpty }.joined(separator: "、")
    }
}
