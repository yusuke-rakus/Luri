import CoreImage
import Foundation
import Testing
@testable import LURI
@testable import LURICore

private actor DeferredReply: AssistantClient {
    private var waiting: CheckedContinuation<AssistantReply, any Error>?
    private(set) var requests: [AssistantRequest] = []
    private(set) var modelReads = 0
    private(set) var shutdowns = 0
    var isWaiting: Bool { waiting != nil }
    func models() -> [AssistantModel] {
        modelReads += 1
        return [AssistantModel(exampleModel("example", efforts: ["low", "high"]))!]
    }

    func send(_ request: AssistantRequest, conversation: UUID,
              progress: @escaping @Sendable (AssistantProgress) async -> Void) async throws -> AssistantReply {
        try await withCheckedThrowingContinuation {
            waiting = $0
            requests.append(request)
        }
    }

    func finish(_ error: AssistantFailure? = nil) {
        defer { waiting = nil }
        if let error { waiting?.resume(throwing: error) }
        else { waiting?.resume(returning: .init(kind: .edit, message: "明るく", changes: [.exposure: 0.3])) }
    }

    func answer(_ changes: [Adjustment: Double], kind: AssistantReply.Kind = .edit, candidate: Int? = nil) {
        waiting?.resume(returning: .init(kind: kind,
                                         message: "仕上がりを確認", changes: changes, candidate: candidate))
        waiting = nil
    }

    func shutdown() {
        shutdowns += 1
        finish(.connection)
    }
}

@Test @MainActor func assistantConnectionRequiresOptInAndStopsInFlightWork() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let photo = folder.appending(path: "photo.jpg")
    try makeFixture(photo, type: .jpeg)
    let client = DeferredReply()
    let editor = Editor(defaults: defaults, repository: EditRepository(directory: folder.appending(path: "edits")),
                        assistant: client)
    #expect(!editor.assistantEnabled)
    #expect(defaults.object(forKey: "assistantEnabled") as? Bool == false)
    editor.add([photo])
    try await waitUntil { editor.store != nil }
    let chat = try #require(editor.chat)
    chat.draft = "明るく"
    await editor.loadModels()
    editor.send()
    #expect(await client.modelReads == 0)
    #expect(await client.requests.isEmpty)

    editor.assistantEnabled = true
    editor.showAssistant = true
    #expect(defaults.persistentDomain(forName: suite)?["assistantEnabled"] as? Bool == true)
    #expect(Editor(defaults: defaults).assistantEnabled)
    #expect(await client.modelReads == 0)
    await editor.loadModels()
    editor.send()
    try await waitUntil { await client.isWaiting }
    editor.assistantEnabled = false
    #expect(!editor.showAssistant)
    #expect(defaults.persistentDomain(forName: suite)?["assistantEnabled"] as? Bool == false)
    #expect(!chat.busy)
    #expect(editor.resolvedInference == nil)
    #expect(!Editor(defaults: defaults).assistantEnabled)
    try await waitUntil { await client.shutdowns == 1 }
    #expect(editor.store?.current.layers.count == 1)
    #expect(chat.messages.last?.text == "停止しました。")
    await editor.loadModels()
    #expect(await client.modelReads == 1)

    editor.assistantEnabled = true
    await editor.loadModels()
    #expect(editor.resolvedInference != nil)
    #expect(await client.modelReads == 2)
}

private actor DeferredReference {
    private var waiting: CheckedContinuation<ReferenceResult, Never>?
    var isWaiting: Bool { waiting != nil }

    func load() async -> ReferenceResult {
        await withCheckedContinuation { waiting = $0 }
    }

    func finish(_ value: ReferenceResult) {
        waiting?.resume(returning: value)
        waiting = nil
    }
}

@Test @MainActor func stoppingReferenceFetchDoesNotSendLateImage() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let photo = folder.appending(path: "photo.jpg")
    try makeFixture(photo, type: .jpeg)
    let reference = try await ReferenceLoader.file(photo)
    let fetch = DeferredReference()
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = DeferredReply()
    let editor = Editor(defaults: defaults, repository: EditRepository(directory: folder.appending(path: "settings")),
                        assistant: client, loadReference: { _, _ in await fetch.load() })
    editor.assistantEnabled = true
    await editor.loadModels()
    editor.add([photo])
    try await waitUntil { editor.store != nil }
    let chat = try #require(editor.chat)
    chat.draft = "https://reference.example/warm.jpg"
    editor.send()
    try await waitUntil { await fetch.isWaiting }
    chat.stop()
    await fetch.finish(.image(reference))
    await Task.yield()
    #expect(!chat.busy && chat.messages.compactMap(\.reference).isEmpty)
    #expect(chat.messages.last?.text == "停止しました。")
    #expect(await client.requests.isEmpty)
}

@Test @MainActor func pageReferenceQuestionAndResumeAfterRestore() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let photo = folder.appending(path: "subject.jpg")
    try makeFixture(photo, type: .jpeg)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = DeferredReply()
    let database = LibraryRepository(file: folder.appending(path: "Library.sqlite"))
    let editor = Editor(defaults: defaults, repository: EditRepository(directory: folder.appending(path: "settings")),
                        assistant: client, libraryRepository: database, loadReference: UITestAssistant.loadReference)
    editor.assistantEnabled = true
    await editor.loadModels()
    editor.showAssistant = true
    editor.add([photo])
    try await waitUntil { editor.store != nil }
    let store = try #require(editor.store)
    let chat = try #require(editor.chat)
    await chat.restore()

    let page = "https://reference.example/gallery?private=123"
    chat.draft = "見本の影に合わせて \(page)"
    editor.send()
    try await waitUntil { await client.requests.count == 1 }
    let comparison = try #require(await client.requests.first)
    #expect(comparison.referenceCandidates.count == 2)
    #expect(!comparison.text.contains("private"))
    #expect(!(try comparison.inputText(newThread: false)).contains("reference.example"))
    await client.answer([:], kind: .question)
    try await waitUntil { !chat.busy }
    #expect(store.current.layers.count == 1)
    #expect(chat.followUp?.choices.count == 2)

    editor.showAssistant = false
    editor.showAssistant = true
    await chat.restore()
    #expect(chat.followUp?.choices.count == 2)
    #expect(await client.requests.count == 1)
    editor.send(choice: 1)
    try await waitUntil { await client.requests.count == 2 }
    let development = try #require(await client.requests.last)
    #expect(development.reference == comparison.referenceCandidates[1])
    #expect(development.referenceCandidates.isEmpty)
    #expect(development.text.contains("見本の影に合わせて"))
    await client.answer([:], kind: .question)
    try await waitUntil { !chat.busy }
    #expect(store.current.layers.count == 1)
    chat.draft = "影だけ、肌はそのまま"
    editor.send()
    try await waitUntil { await client.requests.count == 3 }
    let resumed = try #require(await client.requests.last)
    #expect(resumed.reference == development.reference)
    #expect(resumed.text.contains("影だけ、肌はそのまま"))
    await client.answer([.exposure: -0.25])
    try await waitUntil { await client.requests.count == 4 }
    await client.answer([:], kind: .accept)
    try await waitUntil { !chat.busy }
    let result = try #require(chat.messages.last?.result)
    #expect(result.state == .applied && chat.followUp == nil)
    #expect(chat.referenceImage(result.reference) == development.reference)
    #expect(store.current.layers.last?.values[.exposure] == -0.25)
    #expect(try ConversationHistory(repository: database, photo: store.photo).load() == chat.messages)

    chat.draft = "https://reference.example/warm.jpg"
    editor.send()
    try await waitUntil { await client.requests.count == 5 }
    let direct = try #require(await client.requests.last)
    #expect(direct.reference == comparison.referenceCandidates[0])
    #expect(direct.text.contains("この参考画像に近づけて"))
    await client.answer([:], kind: .explanation)
    try await waitUntil { !chat.busy }

    chat.draft = page
    editor.send()
    try await waitUntil { await client.requests.count == 6 }
    await client.answer([:], kind: .reference, candidate: 2)
    try await waitUntil { await client.requests.count == 7 }
    #expect(await client.requests.last?.reference == comparison.referenceCandidates[1])
    #expect(chat.agentActivities.values.contains { $0.referenceReason != nil })
    await client.answer([:], kind: .explanation)
    try await waitUntil { !chat.busy }
}

@MainActor private func waitUntil(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(8)
    while !(await condition()) {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(10))
    }
}

@Test @MainActor func assistantConversation() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let a = folder.appending(path: "one.jpg"), b = folder.appending(path: "two.jpg")
    try makeFixture(a, type: .jpeg)
    try makeFixture(b, type: .jpeg)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = DeferredReply()
    let repo = EditRepository(directory: folder.appending(path: "settings"))
    let database = LibraryRepository(file: folder.appending(path: "Library.sqlite"))
    let editor = Editor(defaults: defaults, repository: repo, assistant: client, libraryRepository: database)
    editor.assistantEnabled = true
    await editor.loadModels()
    editor.showAssistant = true
    editor.add([a, b])
    try await waitUntil { editor.store != nil && editor.histogram != nil }
    let store = try #require(editor.store)
    let chat = try #require(editor.chat)
    await chat.restore()
    chat.draft = "明るく"
    editor.send()
    try await waitUntil { await client.isWaiting }
    #expect(await client.requests.first?.text.contains("histogram") == true)
    editor.edit(.set(store.selected, .exposure, 0.2, .ev))
    editor.history(redo: false)
    await client.finish()
    try await waitUntil { await client.requests.count == 2 }
    await client.answer([:], kind: .accept)
    try await waitUntil { !chat.busy }
    #expect(store.current.layers.count == 1)
    let proposal = try #require(chat.proposal)
    chat.apply(proposal, editor: editor, store: store)
    #expect(store.current.layers.last?.source == .ai)
    editor.edit(.set(store.selected, .exposure, 0.45, .ev))
    chat.draft = "明るく"
    editor.send()
    try await waitUntil { await client.isWaiting }
    let next = await client.requests.last?.text ?? ""
    #expect(next.contains("0.45") && next.contains("histogram"))
    await client.finish()
    try await waitUntil { await client.requests.count == 4 }
    await client.answer([:], kind: .accept)
    try await waitUntil { !chat.busy }
    #expect(store.current.layers.count == 3)
    #expect(Set(chat.agentActivities.keys) == Set(chat.messages.filter { $0.role == .user }.map(\.id)))
    #expect(chat.agentActivities.count == 2 && chat.agentActivities.values.allSatisfy { $0.stage == nil })
    await editor.saves.flush()
    #expect(try await repo.load(store.photo)?.layers == store.current.layers)
    chat.draft = "未送信"
    let secondClient = DeferredReply()
    let reopened = Editor(defaults: defaults, repository: repo, assistant: secondClient, libraryRepository: database)
    await reopened.loadModels()
    reopened.showAssistant = true
    await reopened.restoration?.value
    reopened.moveTile(.rightArrow, columns: 1)
    reopened.openTile()
    try await waitUntil { reopened.store != nil }
    #expect(reopened.store?.current.layers == store.current.layers)
    let restored = try #require(reopened.chat)
    #expect(!restored.ready && restored.messages.isEmpty)
    await restored.restore()
    #expect(restored.messages == chat.messages)
    #expect(restored.agentActivities.isEmpty)
    #expect(restored.draft.isEmpty && restored.proposal == nil && !restored.busy)
    #expect(await secondClient.requests.isEmpty)
    restored.draft = "もう少し"
    reopened.send()
    try await waitUntil { await secondClient.isWaiting }
    let sent = try #require(await secondClient.requests.first)
    #expect(sent.context.count == 2)
    #expect(sent.context.last?["user"] == "明るく")
    #expect(sent.context.last?["assistant"]?.contains("0.3") == true)
    #expect(!sent.context.description.contains("未送信"))
    await secondClient.finish(.connection)
    try await waitUntil { !restored.busy }
    let oldID = restored.id
    let other = Photo(store.photo.url == a ? b : a)
    let otherHistory = try ConversationHistory(repository: database, photo: other)
    #expect(try otherHistory.load().isEmpty)
    let otherMessage = ChatMessage("別の写真", role: .user)
    try otherHistory.append(otherMessage)
    restored.clearHistory()
    #expect(restored.id != oldID && restored.messages.isEmpty && restored.retry == nil)
    #expect(restored.agentActivities.isEmpty)
    #expect(try ConversationHistory(repository: database, photo: store.photo).load().isEmpty)
    #expect(try otherHistory.load() == [otherMessage])
    #expect(try await repo.load(store.photo)?.layers == store.current.layers)
    try otherHistory.clear()
    let expected = store.current
    for failure in [AssistantFailure.login, .limit, .invalid, .isolation, .timeout, .version, .connection] {
        chat.draft = "調整"
        editor.send()
        try await waitUntil { await client.isWaiting }
        await client.finish(failure)
        try await waitUntil { !chat.busy }
        #expect(chat.error != nil && store.current == expected)
    }
    editor.send(retry: true)
    try await waitUntil { await client.isWaiting }
    chat.stop()
    await client.finish()
    #expect(store.current == expected)
    chat.draft = "調整"
    editor.send()
    try await waitUntil { await client.isWaiting }
    chat.draft = "次の下書き"
    editor.select(Photo(store.photo.url == a ? b : a))
    await client.finish()
    try await waitUntil { editor.store != nil }
    #expect(editor.chat?.messages.isEmpty == true && editor.chat?.draft == "")
    #expect(store.current == expected && !chat.busy)
    editor.select(store.photo)
    try await waitUntil { editor.store === store }
    #expect(editor.chat?.draft == "次の下書き")
}

@Test @MainActor func comparisonDoesNotChangeExportOrAssistantPixels() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "input.jpg")
    try makeFixture(url, type: .jpeg)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = DeferredReply()
    let editor = Editor(defaults: defaults, repository: EditRepository(directory: folder.appending(path: "settings")), assistant: client)
    editor.assistantEnabled = true
    await editor.loadModels()
    editor.add([url])
    try await waitUntil { editor.histogram != nil }
    let store = try #require(editor.store)
    editor.edit(.set(store.selected, .saturation, -100, .relative))
    editor.edit(.set(store.selected, .exposure, 5, .ev))
    try await waitUntil { editor.histogram != nil }
    let stats = try #require(editor.histogram)
    #expect(stats.whites == stats.count && stats.count > 0)
    let state = store.committed
    var reference: [Data]?
    for mode in [ComparisonState.Mode.normal, .before, .split] {
        editor.comparison.toggle(mode)
        editor.comparison.move(to: 0.7)
        editor.showWhites = mode != .normal
        editor.zoom(1)
        editor.chat?.draft = "確認"
        editor.send()
        try await waitUntil { await client.isWaiting }
        let request = try #require(await client.requests.last)
        editor.chat?.stop()
        await client.finish()
        let output = folder.appending(path: mode.rawValue + ".jpg")
        try await JPEGExport(photo: store.photo, state: store.committed, destination: output, quality: 90).write()
        let data = [request.jpeg, try Data(contentsOf: output)]
        if let reference {
            #expect(data == reference)
        } else {
            for bytes in data {
                let image = try #require(CIImage(data: bytes))
                #expect(image.extent.size == CGSize(width: 120, height: 240))
                #expect(sample(image).prefix(3).allSatisfy { $0 > 0.95 })
            }
            reference = data
        }
        #expect(store.current == state)
    }
    editor.history(redo: false)
    #expect(store.current.layers.first?.values == [.saturation: -100])
    await editor.saves.flush()
}

@Test func historyIncludesOnlyRecentCompleteExchanges() throws {
    var messages: [ChatMessage] = []
    for i in 1...4 {
        messages.append(ChatMessage("質問\(i)", role: .user))
        messages.append(ChatMessage("返答\(i)", role: .assistant, layer: UUID()))
    }
    messages.append(ChatMessage("停止した指示", role: .user))
    messages.append(ChatMessage("停止しました。", role: .notice))
    messages.append(ChatMessage("未完了", role: .user))
    let context = AssistantRequest.recentContext(messages)
    #expect(context == (2...4).map { ["user": "質問\($0)", "assistant": "返答\($0)"] })
}

@Test func historySurvivesRenameAndLibraryRemoval() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "one.jpg")
    let moved = folder.appending(path: "two.jpg")
    try makeFixture(file, type: .jpeg)
    let database = LibraryRepository(file: folder.appending(path: "Library.sqlite"))
    try database.save([.init(url: file, folder: false, expanded: true)])
    let history = try ConversationHistory(repository: database, photo: Photo(file))
    let message = ChatMessage("青みを抑えて '空' を自然に。", role: .user)
    try history.append(message)
    try database.save([])
    try FileManager.default.moveItem(at: file, to: moved)
    try makeFixture(file, type: .jpeg)
    #expect(try ConversationHistory(repository: database, photo: Photo(moved)).load() == [message])
    #expect(try ConversationHistory(repository: database, photo: Photo(file)).load().isEmpty)
}

@Test @MainActor func failedHistoryDeletionKeepsMessagesAndThread() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = folder.appending(path: "one.jpg")
    try makeFixture(file, type: .jpeg)
    let photo = Photo(file)
    let sqlite = folder.appending(path: "Library.sqlite")
    let database = LibraryRepository(file: sqlite)
    let history = try ConversationHistory(repository: database, photo: photo)
    let message = ChatMessage("残す会話", role: .user)
    try history.append(message)
    let chat = Conversation(photo: photo, repository: database)
    await chat.restore()
    let id = chat.id
    let bytes = try Data(contentsOf: sqlite)
    try Data("broken".utf8).write(to: sqlite)
    chat.clearHistory()
    #expect(chat.storageError != nil && chat.id == id && chat.messages == [message])
    chat.declineProposal()
    chat.releaseHistory()
    #expect(chat.canRetrySave && chat.messages.count == 2 && chat.ready)
    let broken = Conversation(photo: photo, repository: database)
    await broken.restore()
    #expect(broken.storageError != nil)
    try bytes.write(to: sqlite)
    chat.clearHistory()
    #expect(chat.storageError == nil && chat.id != id)
    #expect(try history.load().isEmpty)
}

@Test @MainActor func agentRendersReviewsAndCommitsOnce() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "photo.jpg")
    try makeFixture(file, type: .jpeg)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = DeferredReply()
    let repo = EditRepository(directory: dir.appending(path: "edits"))
    let editor = Editor(defaults: defaults, repository: repo, assistant: client)
    editor.assistantEnabled = true
    await editor.loadModels()
    #expect(editor.agentLimit == 5)
    defaults.set(3, forKey: "agentLimit")
    #expect(Editor(defaults: defaults).agentLimit == 5)
    editor.agentLimit = 20
    #expect(Editor(defaults: defaults).agentLimit == 20)
    editor.add([file])
    try await waitUntil { editor.store != nil }
    let store = try #require(editor.store)
    let chat = try #require(editor.chat)
    let initial = store.current
    editor.send()
    #expect(!chat.busy && chat.messages.isEmpty)
    chat.draft = "  空の明るさを抑えて  "
    editor.send()
    try await waitUntil { await client.requests.count == 1 }
    editor.agentLimit = 5
    editor.inference = InferenceSettings(model: "example", effort: "high")
    #expect(Editor(defaults: defaults).inference == editor.inference)
    await client.answer([.exposure: -1])
    try await waitUntil { await client.requests.count == 2 }
    #expect(store.current == initial && !store.canUndo)
    let requests = await client.requests
    #expect(requests.allSatisfy { $0.inference == InferenceSettings(model: "example", effort: "low") })
    #expect(requests[0].jpeg != requests[1].jpeg)
    let inputs = try requests.map { try #require(JSONSerialization.jsonObject(with: Data($0.text.utf8)) as? [String: Any]) }
    #expect(inputs.allSatisfy { $0["instruction"] as? String == "空の明るさを抑えて" })
    #expect(inputs[0]["autoDevelop"] as? [String: Int] == ["pass": 1, "limit": 20])
    #expect(inputs[1]["autoDevelop"] as? [String: Int] == ["pass": 2, "limit": 20])
    #expect((inputs[1]["layers"] as? [[String: Double]])?.last == ["露出": -1])
    let before = try #require(inputs[0]["histogram"] as? [String: Any])
    let after = try #require(inputs[1]["histogram"] as? [String: Any])
    #expect(before["red"] as? [Int] != after["red"] as? [Int])
    let instruction = try #require(chat.messages.first)
    let activity = try #require(chat.agentActivities[instruction.id])
    #expect(activity.stage == .reviewing)
    #expect(activity.steps.first?.adjustments.contains("露出") == true)
    await client.answer([.exposure: -0.7, .contrast: 5])
    try await waitUntil { await client.requests.count == 3 }
    let finalTrial = try #require(await client.requests.last)
    let finalInput = try #require(JSONSerialization.jsonObject(with: Data(finalTrial.text.utf8)) as? [String: Any])
    #expect((finalInput["layers"] as? [[String: Double]])?.last == ["露出": -0.7, "コントラスト": 5])
    #expect(finalTrial.jpeg != requests[1].jpeg && store.current == initial)
    await client.answer([:], kind: .accept)
    try await waitUntil { !chat.busy }
    #expect(await client.requests.count == 3)
    #expect(store.current.layers.count == initial.layers.count + 1)
    #expect(store.current.layers.last?.values == [.exposure: -0.7, .contrast: 5])
    #expect(chat.messages.count == 2 && chat.messages.last?.layer == store.selected)
    #expect(chat.agentActivities[instruction.id]?.stage == nil)
    await editor.saves.flush()
    #expect(try await repo.load(store.photo)?.layers == store.current.layers)
    editor.history(redo: false)
    #expect(store.current.layers == initial.layers && !store.canUndo)
    await editor.saves.flush()
}

@Test @MainActor func agentStopsAndHandlesConflict() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "photo.jpg")
    try makeFixture(file, type: .jpeg)
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let client = DeferredReply()
    let editor = Editor(defaults: defaults, repository: EditRepository(directory: dir.appending(path: "edits")), assistant: client)
    editor.assistantEnabled = true
    await editor.loadModels()
    editor.add([file])
    try await waitUntil { editor.store != nil }
    let store = try #require(editor.store)
    let chat = try #require(editor.chat)
    let initial = store.current
    for pass in 0..<3 {
        chat.draft = "落ち着いたトーンで"
        editor.send()
        try await waitUntil { await client.requests.count == pass * 2 + 1 }
        await client.answer([.exposure: -0.2])
        try await waitUntil { await client.requests.count == pass * 2 + 2 }
        switch pass {
        case 0:
            chat.stop()
            await client.answer([.contrast: 6])
            #expect(!chat.busy && store.current == initial)
        case 1:
            await client.finish(.limit)
            try await waitUntil { !chat.busy }
            #expect(chat.error != nil && chat.retry == "落ち着いたトーンで" && store.current == initial)
        default:
            editor.edit(.set(store.selected, .exposure, 0.1, .ev))
            await client.answer([:], kind: .accept)
            try await waitUntil { !chat.busy }
            #expect(chat.proposal?.changes == [.exposure: -0.2])
            #expect(store.current.layers.count == 1 && store.current.layers[0].values[.exposure] == 0.1)
        }
    }
    await editor.saves.flush()
}

@Test func agentEarlyCompletionAndValidation() throws {
    let state = Development(initialKelvin: nil, layers: [AdjustmentLayer()])
    var agent = DevelopmentAgent(original: state, limit: 10)
    let trial = AssistantReply(kind: .edit, message: "試作", changes: [.contrast: 5])
    #expect(try agent.evaluate(trial) == nil)
    #expect(try agent.evaluate(.init(kind: .accept, message: "完了", changes: [:]))?.changes == trial.changes)
    #expect(agent.pass == 2)
    #expect(throws: AssistantFailure.invalid) {
        try agent.evaluate(.init(kind: .edit, message: "不正", changes: [.exposure: 8]))
    }
}

@Test @MainActor func referenceSurvivesRetryReviewsAndRestart() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let photo = dir.appending(path: "subject.jpg")
    let sample = dir.appending(path: "private-reference.jpg")
    try makeFixture(photo, type: .jpeg)
    try makeFixture(sample, type: .jpeg)
    let reference = try await ReferenceLoader.file(sample)
    let database = LibraryRepository(file: dir.appending(path: "Library.sqlite"))
    let repo = EditRepository(directory: dir.appending(path: "settings"))
    let client = DeferredReply()
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let editor = Editor(defaults: defaults, repository: repo, assistant: client, libraryRepository: database)
    editor.assistantEnabled = true
    await editor.loadModels()
    editor.showAssistant = true
    editor.add([photo])
    try await waitUntil { editor.store != nil }
    let chat = try #require(editor.chat)
    await chat.restore()
    chat.reference = reference
    chat.draft = " \n\t "
    editor.send()
    #expect(!chat.busy && chat.messages.isEmpty && chat.reference == reference)
    #expect(await client.requests.isEmpty)
    chat.draft = "参考画像の色合いに近づけて"
    editor.send()
    try await waitUntil { await client.requests.count == 1 }
    #expect(chat.reference == nil)
    await client.finish(.connection)
    try await waitUntil { !chat.busy }
    editor.inference.effort = "unsupported"
    editor.send(retry: true)
    #expect(!chat.busy && chat.retry != nil)
    editor.inference.effort = "high"
    editor.send(retry: true)
    try await waitUntil { await client.requests.count == 2 }
    editor.inference = InferenceSettings()
    await client.answer([.exposure: -0.3])
    try await waitUntil { await client.requests.count == 3 }
    await client.answer([:], kind: .accept)
    try await waitUntil { !chat.busy }
    let requests = await client.requests
    #expect(requests.map { $0.inference.effort } == ["low", "high", "high"])
    #expect(requests.allSatisfy { $0.reference == reference && $0.text.contains("referenceImage") && !$0.text.contains(sample.lastPathComponent) })
    #expect(chat.messages.compactMap(\.reference) == [reference, reference])
    let thread = chat.id
    chat.draft = "再開"
    editor.showAssistant = false
    #expect(!chat.ready && chat.messages.isEmpty)
    editor.showAssistant = true
    await chat.restore()
    #expect(chat.id == thread && chat.draft == "再開")
    #expect(chat.messages.compactMap(\.reference) == [reference, reference])
    await editor.saves.flush()
    let reopened = Editor(defaults: defaults, repository: repo, assistant: client, libraryRepository: database)
    await reopened.loadModels()
    reopened.showAssistant = true
    await reopened.restoration?.value
    reopened.moveTile(.rightArrow, columns: 1)
    reopened.openTile()
    try await waitUntil { reopened.store != nil }
    let restored = try #require(reopened.chat)
    #expect(!restored.ready && restored.messages.isEmpty)
    await restored.restore()
    #expect(restored.messages == chat.messages && restored.reference == nil)
    restored.draft = "別の指示"
    reopened.send()
    try await waitUntil { await client.requests.count == 4 }
    #expect(await client.requests.last?.reference == nil)
    await client.answer([:], kind: .explanation)
    try await waitUntil { !restored.busy }
    restored.clearHistory()
    #expect(try ConversationHistory(repository: database, photo: Photo(photo)).load().isEmpty)
}


@Test(arguments: [0, 5, 10, 15, 20])
func agentRequiresExplicitAcceptanceAndHonorsLimit(requestedLimit: Int) throws {
    let state = Development(initialKelvin: nil, layers: [AdjustmentLayer()])
    var agent = DevelopmentAgent(original: state, limit: requestedLimit)
    let trial = AssistantReply(kind: .edit, message: "明るくして確認します", changes: [.exposure: 0.3])
    let accept = AssistantReply(kind: .accept, message: "確認済み", changes: [:])
    let expectedLimit = requestedLimit == 0 ? 5 : requestedLimit
    #expect(agent.limit == expectedLimit)
    #expect(throws: AssistantFailure.invalid) { try agent.evaluate(accept) }
    let finish = AssistantReply(kind: .explanation, message: "変更不要", changes: [:])
    #expect(try agent.evaluate(finish)?.isEmpty == true)
    #expect(agent.pass == 1)
    for pass in 2...expectedLimit {
        #expect(try agent.evaluate(trial) == nil)
        #expect(agent.pass == pass)
    }
    #expect(throws: AssistantFailure.reviewLimit) { try agent.evaluate(trial) }
    #expect(try agent.evaluate(finish)?.isEmpty == true)
    #expect(try agent.evaluate(accept)?.changes == trial.changes)
}
