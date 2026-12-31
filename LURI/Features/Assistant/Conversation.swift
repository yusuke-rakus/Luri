import Foundation
import LURICore
import Observation

@MainActor @Observable
final class Conversation {
    private(set) var id = UUID()
    var draft = ""
    var reference: ReferenceImage?
    private var retryReference: ReferenceImage?
    private var retryChoice: Int?
    private var retryResolved: (goal: String, reference: UUID?)?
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

    @discardableResult
    private func record(_ text: String, role: ChatMessage.Role, layer: UUID? = nil, reference: ReferenceImage? = nil,
                        followUp: DevelopmentFollowUp? = nil, result: DevelopmentResult? = nil) -> UUID {
        let message = ChatMessage(text, role: role, layer: layer, reference: reference, followUp: followUp, result: result)
        messages.append(message)
        savePending()
        return message.id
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
            agentActivities.removeAll()
            savedCount = 0
            if history != nil { storageError = nil }
            proposal = nil
            retry = nil
            reference = nil
            retryReference = nil
            retryChoice = nil
            retryResolved = nil
            proposalReference = nil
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
        record("提案を見送りました。", role: .notice, result: .init(.unchanged, reference: proposalReference))
        proposalReference = nil
    }

    var followUp: DevelopmentFollowUp? {
        messages.last { $0.followUp != nil || $0.result != nil || $0.role == .assistant }?.followUp
    }

    func referenceImage(_ id: UUID?) -> ReferenceImage? {
        guard let id else { return nil }
        return messages.first { $0.id == id }?.reference
    }

    func dismissFollowUp() {
        guard !busy, followUp != nil else { return }
        retry = nil
        retryReference = nil
        retryChoice = nil
        retryResolved = nil
        record("新しい依頼を開始できます。", role: .notice, result: .init(.unchanged, reference: nil))
    }

    private func ask(_ question: String, goal: String, reference: UUID?, choices: [DevelopmentFollowUp.Choice] = []) {
        let followUp = DevelopmentFollowUp(goal: goal, reference: reference, question: question, choices: choices)
        record(question, role: .assistant, followUp: followUp, result: .init(.awaitingAnswer, reference: reference))
    }

    var proposal: AssistantReply?
    private var proposalReference: UUID?
    var error: String?
    var retry: String?
    struct AgentStep: Identifiable {
        let id: Int
        var summary = ""
        var reason = ""
        var adjustments = ""
    }

    struct AgentActivity {
        enum Stage: String {
            case fetching = "参考画像を取得中"
            case comparing = "見本を比較中"
            case analyzing = "写真を分析中"
            case preparing = "試作画像を作成中"
            case reviewing = "試作を確認中"
        }

        let limit: Int
        var stage: Stage? = .analyzing
        var steps: [AgentStep] = []
        var referenceReason: String?
    }

    private(set) var agentActivities: [UUID: AgentActivity] = [:]
    var highlighted: UUID?
    private var token: UUID?
    @ObservationIgnored private var task: Task<Void, Never>?
    var busy: Bool { token != nil }

    typealias LoadReference = @Sendable (URL, Bool) async throws -> ReferenceResult

    private static func loadImages(_ link: URL, loadReference: LoadReference) async throws -> [ReferenceImage] {
        switch try await loadReference(link, false) {
        case .image(let image):
            return [image]
        case .page(let urls):
            var images: [ReferenceImage] = []
            for url in urls.prefix(3) {
                try Task.checkCancellation()
                if case .image(let image) = try? await loadReference(url, true), !images.contains(image) {
                    images.append(image)
                }
            }
            try Task.checkCancellation()
            guard !images.isEmpty else { throw ReferenceError.page }
            return images
        }
    }

    private static func choiceNumber(_ instruction: String) -> Int? {
        let text = instruction.replacingOccurrences(of: "候補", with: "")
            .replacingOccurrences(of: "番", with: "").trimmingCharacters(in: .whitespaces)
        guard let index = Int(text), index > 0 else { return nil }
        return index - 1
    }

    private struct ReferencePlan {
        var goal: String
        var reference: UUID?
        var link: URL?
        var choices: [DevelopmentFollowUp.Choice] = []
    }

    private func referencePlan(_ instruction: String, attachment: UUID?, previous: DevelopmentFollowUp?,
                               selectedChoice: Int?) throws -> ReferencePlan? {
        let links = ReferenceLoader.messageLinks(instruction)
        guard links.count <= 1 else { throw ReferenceError.multipleLinks }
        let goal = ReferenceLoader.instruction(instruction)
        if let link = links.first {
            guard ReferenceLoader.allowed(link) else { throw ReferenceError.link }
            if let attachment {
                ask("添付画像とリンク先のどちらを見本にしますか？", goal: goal, reference: nil,
                    choices: [.init(title: "添付画像", reference: attachment), .init(title: "リンク先", url: link)])
                return nil
            }
            return ReferencePlan(goal: goal, link: link)
        }
        guard attachment == nil, let previous else { return ReferencePlan(goal: goal, reference: attachment) }
        if previous.choices.isEmpty {
            return ReferencePlan(goal: "現像目標：\(previous.goal)\n確認質問：\(ReferenceLoader.instruction(previous.question))\n回答：\(goal)",
                                 reference: previous.reference)
        }
        let selection = selectedChoice ?? Self.choiceNumber(instruction) ?? previous.choices.firstIndex { $0.title == instruction }
        if let selection, previous.choices.indices.contains(selection) {
            let answer = previous.choices[selection]
            return ReferencePlan(goal: previous.goal, reference: answer.reference, link: answer.url)
        }
        if previous.choices.allSatisfy({ $0.reference != nil }) {
            return ReferencePlan(goal: "現像目標：\(previous.goal)\n見本の選び方：\(goal)", choices: previous.choices)
        }
        ask("「添付画像」か「リンク先」を選んでください。", goal: previous.goal, reference: nil, choices: previous.choices)
        return nil
    }

    func stop() {
        guard let token else { return }
        agentActivities[token]?.stage = nil
        self.token = nil
        task?.cancel()
        task = nil
        record("停止しました。", role: .notice)
    }

    func start(_ text: String, editor: Editor, store: EditorStore, renderer: PreviewRenderer,
               histogram: Histogram?, client: any AssistantClient,
               inference: InferenceSettings, agentLimit: Int, choice: Int? = nil,
               loadReference: @escaping LoadReference) {
        let instruction = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard ready, !busy, !store.dragging, proposal == nil, !instruction.isEmpty else { return }
        let state = store.current
        var agent = DevelopmentAgent(original: state, limit: agentLimit,
                                     supportsProfile: editor.frame?.alternateLensImage != nil)
        error = nil
        let isRetry = retry != nil
        let attachment = isRetry ? retryReference : reference
        let selectedChoice = isRetry ? retryChoice : choice
        let resolved = isRetry ? retryResolved : nil
        if !isRetry, choice == nil {
            draft = ""
            reference = nil
        }
        retryReference = nil
        retryChoice = nil
        retryResolved = nil
        retry = nil
        let previous = followUp
        let context = AssistantRequest.recentContext(messages)
        let requestID = record(instruction, role: .user, reference: attachment)
        token = requestID
        agentActivities[requestID] = AgentActivity(limit: agent.limit)
        task = Task { [self, weak editor] in
            defer {
                if token == requestID {
                    token = nil
                    task = nil
                    agentActivities[requestID]?.stage = nil
                    if editor?.showAssistant == false { releaseHistory() }
                }
            }
            var finalReference = resolved?.reference ?? (attachment == nil ? nil : requestID)
            var reusableResolution = resolved
            do {
                let goal: String
                if let resolved {
                    goal = resolved.goal
                } else {
                    guard let plan = try referencePlan(instruction, attachment: finalReference, previous: previous,
                                                       selectedChoice: selectedChoice) else { return }
                    goal = plan.goal
                    finalReference = plan.reference
                    var choices = plan.choices
                    if let link = plan.link {
                        agentActivities[requestID]?.stage = .fetching
                        let images = try await Self.loadImages(link, loadReference: loadReference)
                        try Task.checkCancellation()
                        guard editor?.store === store, token == requestID else { return }
                        let source = link.host ?? "リンク先"
                        if images.count == 1, let image = images.first {
                            finalReference = record("参考画像を取得しました（\(source)）", role: .notice, reference: image)
                        } else {
                            choices = images.enumerated().map { index, image in
                                let title = "候補 \(index + 1)"
                                let imageID = record("\(title)（\(source)）", role: .notice, reference: image)
                                return .init(title: title, reference: imageID)
                            }
                        }
                    }
                    if !choices.isEmpty {
                        agentActivities[requestID]?.stage = .comparing
                        let image = try await renderer.render(state)
                        var input = try await AssistantRequest.make(image: image, state: state, histogram: nil,
                                                                    instruction: goal, context: context, agent: agent)
                        input.referenceCandidates = choices.compactMap { referenceImage($0.reference) }
                        guard input.referenceCandidates.count == choices.count else { throw AssistantFailure.invalid }
                        try Task.checkCancellation()
                        guard editor?.store === store, token == requestID else { return }
                        input.inference = inference
                        let selection = try await client.send(input, conversation: id) { _ in }
                        try Task.checkCancellation()
                        guard editor?.store === store, token == requestID else { return }
                        guard selection.isEmpty else { throw AssistantFailure.invalid }
                        if selection.kind == .question, selection.candidate == nil {
                            ask(selection.message, goal: goal, reference: nil, choices: choices)
                            return
                        }
                        guard selection.kind == .reference, let candidate = selection.candidate,
                              (1...choices.count).contains(candidate) else { throw AssistantFailure.invalid }
                        finalReference = choices[candidate - 1].reference
                        agentActivities[requestID]?.referenceReason = selection.message
                    }
                    if attachment == nil, plan.link != nil || previous != nil {
                        reusableResolution = (goal, finalReference)
                    }
                }
                let analyzer = Analyzer()
                while true {
                    try Task.checkCancellation()
                    let pass = agent.pass
                    let step = pass - 1
                    agentActivities[requestID]?.steps.append(AgentStep(id: pass))
                    agentActivities[requestID]?.stage = pass == 1 ? .analyzing : .preparing
                    let preview = agent.preview
                    let image = try await renderer.render(preview)
                    var stats = histogram
                    if agent.pass > 1 || stats == nil {
                        stats = try await analyzer.analyze(image, quick: false)
                    }
                    var input = try await AssistantRequest.make(image: image, state: preview, histogram: stats,
                                                                instruction: goal, context: context, agent: agent,
                                                                reference: referenceImage(finalReference))
                    try Task.checkCancellation()
                    guard editor?.store === store, token == requestID else { return }
                    input.inference = inference
                    let timer = QualityMetrics.Timer()
                    timer?.mark("ai.connect")
                    if pass > 1 { agentActivities[requestID]?.stage = .reviewing }
                    let response = try await client.send(input, conversation: id) { [weak self] event in
                        switch event {
                        case .receiving:
                            timer?.mark("ai.first")
                        case .reasoningSummary(let summary):
                            await MainActor.run {
                                guard let self, self.token == requestID else { return }
                                self.agentActivities[requestID]?.steps[step].summary = summary
                            }
                        }
                    }
                    guard let editor, editor.store === store, token == requestID, !Task.isCancelled else { return }
                    timer?.mark("ai.result")
                    guard let reply = try agent.evaluate(response) else {
                        let values = Self.summary(response.changes, curves: response.curves, style: response.style, raw: state.isRaw)
                        agentActivities[requestID]?.steps[step].reason = response.message
                        agentActivities[requestID]?.steps[step].adjustments = values
                        continue
                    }
                    if reply.kind == .question {
                        ask(reply.message, goal: goal, reference: finalReference)
                    } else if reply.isEmpty {
                        record(reply.message, role: .assistant, result: .init(.unchanged, reference: finalReference))
                    } else if store.dragging || store.current.revision != state.revision {
                        record(reply.message + "\n提案： " + Self.summary(reply.changes, curves: reply.curves, style: reply.style, raw: state.isRaw),
                               role: .assistant, result: .init(.held, reference: finalReference))
                        proposalReference = finalReference
                        proposal = reply
                    } else {
                        apply(reply, editor: editor, store: store, timer: timer, reference: finalReference)
                    }
                    return
                }
            } catch {
                guard token == requestID, !Task.isCancelled else { return }
                if error as? AssistantFailure == .reviewLimit {
                    record(AssistantFailure.reviewLimit.localizedDescription, role: .notice,
                           result: .init(.unchanged, reference: finalReference))
                    return
                }
                if let failure = error as? AssistantFailure, failure == .selection || failure == .unavailable {
                    editor?.invalidateModels()
                }
                if let error = error as? ReferenceError {
                    let message = error.localizedDescription + " 画像ファイルを添付して続けることもできます。"
                    self.error = message
                    record(message, role: .notice)
                } else {
                    self.error = (error as? AssistantFailure ?? .connection).localizedDescription
                    record("送信に失敗しました。", role: .notice)
                }
                retryReference = attachment
                retryChoice = selectedChoice
                retryResolved = reusableResolution
                retry = instruction
            }
        }
    }

    func apply(_ reply: AssistantReply, editor: Editor, store: EditorStore, timer: QualityMetrics.Timer? = nil,
               reference: UUID? = nil) {
        guard editor.store === store, !store.dragging else { return }
        let before = store.current.revision
        editor.edit(.addAI(reply.changes, curves: reply.curves, style: reply.style), aiTimer: timer)
        guard store.current.revision != before else { return }
        let wasProposal = proposal != nil
        let usedReference = wasProposal ? proposalReference : reference
        proposal = nil
        proposalReference = nil
        let layer = store.selected
        highlighted = layer
        let summary = Self.summary(reply.changes, curves: reply.curves, style: reply.style, raw: store.current.isRaw) + " を追加"
        record(wasProposal ? summary : reply.message + "\n" + summary,
               role: wasProposal ? .notice : .assistant, layer: layer, result: .init(.applied, reference: usedReference))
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
