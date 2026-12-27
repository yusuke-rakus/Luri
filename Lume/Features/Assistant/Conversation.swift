import Foundation
import LumeCore
import Observation

@MainActor @Observable
final class Conversation {
    private(set) var id = UUID()
    var draft = ""
    private(set) var messages: [ChatMessage] = []
    private(set) var storageError: String?
    private var history: ConversationHistory?
    private var savedCount = 0

    init(photo: Photo, repository: LibraryRepository?) {
        guard let repository else { return }
        do {
            let history = try ConversationHistory(repository: repository, photo: photo)
            messages = try history.load()
            savedCount = messages.count
            self.history = history
        } catch {
            storageError = "会話を復元できません。今回はこの写真の会話を保存しません。"
        }
    }

    private func record(_ text: String, role: ChatMessage.Role, layer: UUID? = nil) {
        messages.append(ChatMessage(text, role: role, layer: layer))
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
        guard !busy else { return }
        do {
            try history?.clear()
            messages.removeAll()
            savedCount = 0
            if history != nil { storageError = nil }
            proposal = nil
            retry = nil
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
    var receiving = false
    var highlighted: UUID?
    private var token: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    var busy: Bool { token != nil }

    func stop() {
        guard busy else { return }
        token = nil
        task?.cancel()
        task = nil
        record("停止しました。", role: .notice)
    }

    func start(_ text: String, editor: Editor, store: EditorStore, renderer: PreviewRenderer,
               histogram: Histogram?, client: any AssistantClient) {
        let instruction = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy, !store.dragging, proposal == nil, !instruction.isEmpty else { return }
        let state = store.current
        let requestID = UUID()
        token = requestID
        error = nil
        receiving = false
        if retry == nil {
            draft = ""
        }
        retry = nil
        let context = AssistantRequest.recentContext(messages)
        record(instruction, role: .user)
        task = Task { [self, weak editor] in
            defer {
                if token == requestID { token = nil; task = nil }
            }
            do {
                try Task.checkCancellation()
                receiving = false
                let image = try await renderer.render(state)
                let stats = histogram
                let input = try await AssistantRequest.make(image: image, state: state, histogram: stats,
                                                            instruction: instruction, context: context)
                try Task.checkCancellation()
                guard editor?.store === store, token == requestID else { return }
                let timer = QualityMetrics.Timer()
                timer?.mark("ai.connect")
                let reply = try await client.send(input, conversation: id) { [weak self] in
                    timer?.mark("ai.first")
                    Task { @MainActor in
                        if self?.token == requestID { self?.receiving = true }
                    }
                }
                guard let editor, editor.store === store, token == requestID, !Task.isCancelled else { return }
                timer?.mark("ai.result")
                if reply.changes.isEmpty {
                    record(reply.message, role: .assistant)
                } else if store.dragging || store.current.revision != state.revision {
                    record(reply.message + "\n提案： " + Self.summary(reply.changes, raw: state.isRaw), role: .assistant)
                    proposal = reply
                } else {
                    apply(reply, editor: editor, store: store, timer: timer)
                }
            } catch {
                guard token == requestID, !Task.isCancelled else { return }
                self.error = (error as? AssistantFailure ?? .connection).localizedDescription
                record("送信に失敗しました。", role: .notice)
                retry = instruction
            }
        }
    }

    func apply(_ reply: AssistantReply, editor: Editor, store: EditorStore, timer: QualityMetrics.Timer? = nil) {
        guard editor.store === store, !store.dragging else { return }
        let before = store.current.revision
        editor.edit(.addAI(reply.changes), aiTimer: timer)
        guard store.current.revision != before else { return }
        let wasProposal = proposal != nil
        proposal = nil
        let layer = store.selected
        highlighted = layer
        let summary = Self.summary(reply.changes, raw: store.current.isRaw) + " を追加"
        record(wasProposal ? summary : reply.message + "\n" + summary,
               role: wasProposal ? .notice : .assistant, layer: layer)
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            if highlighted == layer { highlighted = nil }
        }
    }

    static func summary(_ values: [Adjustment: Double], raw: Bool) -> String {
        Adjustment.allCases.compactMap { key -> String? in
            guard let value = values[key] else { return nil }
            let unit = key.unit(raw: raw)
            let sign = value > 0 && unit != .kelvin ? "+" : ""
            let suffix = unit == .relative ? "" : " " + unit.rawValue
            return key.rawValue + " " + sign + value.formatted() + suffix
        }.joined(separator: "、")
    }
}
