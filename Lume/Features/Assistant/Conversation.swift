import Foundation
import LumeCore
import Observation

@MainActor @Observable
final class Conversation {
    struct Message: Identifiable {
        let id = UUID()
        let text: String
        var user = false
        var layer: UUID?
    }

    let id = UUID()
    var draft = ""
    var messages: [Message] = []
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
        messages.append(Message(text: "停止しました。"))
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
        if retry == nil { draft = "" }
        retry = nil
        messages.append(Message(text: instruction, user: true))
        task = Task { [self, weak editor] in
            defer {
                if token == requestID { token = nil; task = nil }
            }
            do {
                let image = try await renderer.render(state)
                let input = try await AssistantRequest.make(image: image, state: state,
                                                            histogram: histogram, instruction: instruction)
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
                    messages.append(Message(text: reply.message))
                } else if store.dragging || store.current.revision != state.revision {
                    proposal = reply
                } else {
                    apply(reply, editor: editor, store: store, timer: timer)
                }
            } catch {
                guard token == requestID, !Task.isCancelled else { return }
                self.error = (error as? AssistantFailure ?? .connection).localizedDescription
                retry = instruction
            }
        }
    }

    func apply(_ reply: AssistantReply, editor: Editor, store: EditorStore, timer: QualityMetrics.Timer? = nil) {
        guard editor.store === store, !store.dragging else { return }
        let before = store.current.revision
        editor.edit(.addAI(reply.changes), aiTimer: timer)
        guard store.current.revision != before else { return }
        proposal = nil
        let layer = store.selected
        highlighted = layer
        messages.append(Message(text: reply.message + "\n" + Self.summary(reply.changes, raw: store.current.isRaw)
                                + " を追加", layer: layer))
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
