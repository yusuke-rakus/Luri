import os
import CoreImage
import Foundation
import ImageIO
import Testing
@testable import LURICore

@Test @MainActor func assistantLayerHistory() {
    let store = EditorStore(photo: Photo(URL(filePath: "/a")), initialKelvin: 5000)
    let manual = store.selected
    store.apply(.set(manual, .exposure, 0.5, .ev))
    #expect(!store.apply(.addAI([.contrast: 0])))
    #expect(!store.apply(.addAI([.temperature: 10, .exposure: 1])))
    #expect(store.apply(.addAI([.exposure: 0.3, .temperature: 5500])))
    let first = store.selected
    #expect(store.undoLayer == first)
    #expect(store.current.layers.map { $0.values[.exposure] } == [0.5, 0.3])
    store.apply(.set(first, .exposure, 0.2, .ev))
    #expect(store.undoLayer == nil)
    store.apply(.addAI([.vibrance: 10]))
    let expected = store.current.layers
    store.undo()
    #expect(store.current.layers == Array(expected.prefix(2)))
    #expect(store.selected == first)
    store.redo()
    #expect(store.current.layers == expected)
    #expect(store.selected == store.undoLayer)
    store.undo()
    store.undo()
    #expect(store.undoLayer == first)
}

@Test func assistantValidation() throws {
    let exposure = #"{"name":"露出","unit":"EV","value":0.3}"#
    func parse(_ items: String, _ kind: String = "edit") throws -> AssistantReply {
        try AssistantReply.parse(#"{"kind":"\#(kind)","message":"調整","changes":[\#(items)]}"#, raw: false)
    }
    #expect(try parse(exposure).changes == [.exposure: 0.3])
    #expect(try parse("", "question").changes.isEmpty)
    #expect(throws: AssistantFailure.invalid) { try parse(exposure, "explanation") }
    #expect(throws: AssistantFailure.invalid) { try parse(exposure, "accept") }
    #expect(throws: AssistantFailure.invalid) { try parse("") }
    #expect(try parse("", "accept").kind == .accept)
    for invalid in [exposure, #"{"name":"白","unit":"","value":5}"#, #"{"name":"色温度","unit":"K","value":5100}"#,
                    #"{"name":"彩度","unit":"","value":101}"#, #"{"name":"彩度","unit":"","value":true}"#,
                    #"{"name":"彩度","unit":"","value":1,"id":1}"#] {
        #expect(throws: AssistantFailure.invalid) { try parse(exposure + "," + invalid) }
    }
    #expect(throws: AssistantFailure.isolation) { try CodexClient.isolatedThread(["isolatedDynamicTools": false]) }
}

private func chart() -> CIImage {
    CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 2048, height: 512))
}

@Test func assistantPayload() async throws {
    let image = chart().settingProperties([kCGImagePropertyExifDictionary as String: ["UserComment": "private"]])
    let state = Development(initialKelvin: nil, layers: [AdjustmentLayer(source: .ai, values: [.exposure: 0.1]),
                                                        AdjustmentLayer(enabled: false, values: [.contrast: 73])])
    let request = try await AssistantRequest.make(image: image, state: state, histogram: Histogram(image, quick: false),
                                                   instruction: "明るく", agent: DevelopmentAgent(original: state, limit: 3))
    let src = try #require(CGImageSourceCreateWithData(request.jpeg as CFData, nil))
    let props = try #require(CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any])
    #expect(props[kCGImagePropertyPixelWidth as String] as? Int == 1536)
    #expect(props[kCGImagePropertyGPSDictionary as String] == nil)
    #expect(props[kCGImagePropertyExifDictionary as String] == nil)
    #expect((props[kCGImagePropertyProfileName as String] as? String)?.contains("sRGB") == true)
    let payload = try #require(try JSONSerialization.jsonObject(with: Data(request.text.utf8)) as? [String: Any])
    #expect(Set(payload.keys) == ["layers", "parameters", "instruction", "histogram", "autoDevelop"])
    #expect(payload["layers"] as? [[String: Double]] == [["露出": 0.1]])
    let stats = try #require(payload["histogram"] as? [String: Any])
    #expect((stats["red"] as? [Int])?.last == 2048 * 512)
    let quick = try await AssistantRequest.make(image: image, state: state, histogram: Histogram(image, quick: true),
                                                instruction: "明るく", agent: DevelopmentAgent(original: state, limit: 3))
    #expect(!quick.text.contains("histogram"))
}

@Test func assistantSandbox() throws {
    let fm = FileManager.default
    let root = URL(filePath: "/private/tmp", directoryHint: .isDirectory).appending(path: UUID().uuidString)
    let work = root.appending(path: "work")
    try fm.createDirectory(at: work, withIntermediateDirectories: true)
    defer { try? fm.removeItem(at: root) }
    let outside = root.appending(path: "original"), inside = work.appending(path: "allowed")
    let login = root.appending(path: "login"), linkedLogin = work.appending(path: "auth.json")
    try Data("original".utf8).write(to: outside)
    try Data("test".utf8).write(to: inside)
    let loginFixture = Data("fake login".utf8)
    try loginFixture.write(to: login)
    try fm.createSymbolicLink(at: linkedLogin, withDestinationURL: login)
    func probe(_ command: String, _ url: URL) throws -> Int32 {
        let task = CodexProcess.restricted(URL(filePath: command), directory: work,
                                          login: login,
                                          arguments: command == "/bin/dd" ? ["if=/dev/null", "of=" + url.path] : [url.path])
        task.standardOutput = FileHandle.nullDevice
        try task.run()
        task.waitUntilExit()
        return task.terminationStatus
    }
    #expect(try probe("/bin/cat", inside) == 0)
    #expect(try probe("/bin/cat", outside) != 0)
    #expect(try probe("/bin/dd", inside) == 0)
    #expect(try probe("/bin/dd", outside) != 0)
    #expect(try probe("/bin/cat", linkedLogin) == 0)
    #expect(try probe("/bin/dd", linkedLogin) != 0)
    #expect(try Data(contentsOf: login) == loginFixture)
    #expect(try Data(contentsOf: outside) == Data("original".utf8))
}

@Test func assistantRequiresBundledAppServer() {
    let missingBundle = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    #expect(throws: AssistantFailure.version) { try CodexProcess(bundleURL: missingBundle) }
}

private func bundledAssistant() throws -> CodexClient {
    let app = try #require(ProcessInfo.processInfo.environment["LURI_TEST_APP"],
                           "Run live Codex tests through mise run check.")
    let bundleURL = URL(filePath: app, directoryHint: .isDirectory)
    return CodexClient { try CodexProcess(bundleURL: bundleURL) }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LURI_TEST_CODEX"] == "1"))
func assistantLive() async throws {
    let client = try bundledAssistant()
    #expect(try await !client.models().isEmpty)
    let conversation = UUID()
    let state = Development(initialKelvin: nil, layers: [AdjustmentLayer()])
    var agent = DevelopmentAgent(original: state, limit: 2)
    let instruction = "1回目は露出だけ -2 EV の試作を提案してください。再評価では、赤い画像が初回より暗くなっていることを画像で確認できた場合だけ採用し、確認できた変化を日本語で説明してください。"
    let source = chart()
    let request = try await AssistantRequest.make(image: source, state: state, histogram: nil,
                                                  instruction: instruction, agent: agent)
    let observedSummary = OSAllocatedUnfairLock(initialState: false)
    let progress: @Sendable (AssistantProgress) async -> Void = { event in
        if case .reasoningSummary = event { observedSummary.withLock { $0 = true } }
    }
    let reply = try await client.send(request, conversation: conversation, progress: progress)
    #expect(reply.changes == [.exposure: -2])
    try #require(try agent.evaluate(reply) == nil)
    let preview = agent.preview
    var pipeline = DevelopPipeline(source)
    let rendered = pipeline.render(preview.layers)
    let next = try await AssistantRequest.make(image: rendered, state: preview, histogram: nil,
                                               instruction: instruction, agent: agent)
    #expect(next.jpeg != request.jpeg)
    let again = try await client.send(next, conversation: conversation, progress: progress)
    #expect(again.kind == .accept)
    #expect(again.message.contains("暗"))
    #expect(try agent.evaluate(again)?.changes == [.exposure: -2])
    print("LURI live reasoning summary received: \(observedSummary.withLock { $0 })")
    await client.shutdown()
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LURI_TEST_CODEX_URL"] != nil))
func assistantReferenceLive() async throws {
    let address = try #require(ProcessInfo.processInfo.environment["LURI_TEST_CODEX_URL"])
    let url = try #require(URL(string: address))
    guard case .page(let candidates) = try await ReferenceLoader.link(url), let candidate = candidates.first,
          case .image(let reference) = try await ReferenceLoader.link(candidate, imageOnly: true) else {
        Issue.record("Expected a public page with an image candidate")
        return
    }
    let client = try bundledAssistant()
    let conversation = UUID()
    let state = Development(initialKelvin: nil, layers: [AdjustmentLayer()])
    var agent = DevelopmentAgent(original: state, limit: 2)
    let source = chart()
    let comparisonGoal = "候補1は透過PNGの作例、候補2は赤い合成画像です。見本には透過PNGの作例を選んでください。"
    var comparison = try await AssistantRequest.make(image: source, state: state, histogram: nil,
                                                      instruction: comparisonGoal, agent: agent)
    comparison.referenceCandidates = [reference, try ReferenceImage(data: comparison.jpeg)]
    let choice = try await client.send(comparison, conversation: conversation) { _ in }
    #expect(choice.kind == .reference && choice.candidate == 1)
    let instruction = "選んだ見本を参考にする現像の動作確認です。露出だけ -2 EV の試作を提案し、再評価で暗くなったことを確認できたら採用してください。"
    let request = try await AssistantRequest.make(image: source, state: state, histogram: nil,
                                                  instruction: instruction, agent: agent, reference: reference)
    let trial = try await client.send(request, conversation: conversation) { _ in }
    guard try agent.evaluate(trial) == nil else {
        Issue.record("Expected a trial after selecting the reference")
        return
    }
    let preview = agent.preview
    var pipeline = DevelopPipeline(source)
    let review = try await AssistantRequest.make(image: pipeline.render(preview.layers), state: preview, histogram: nil,
                                                 instruction: instruction, agent: agent, reference: reference)
    let adopted = try await client.send(review, conversation: conversation) { _ in }
    #expect(adopted.kind == .accept)
    #expect(try agent.evaluate(adopted)?.changes == [.exposure: -2])
    await client.shutdown()
}

/// In-memory JSON-RPC peer. Exercise the real preflight and wire format without starting the App Server.
private final class Peer: CodexTransport {
    let directory = URL(filePath: "/mock")
    private let stream = AsyncStream<Data>.makeStream()
    var lines: AsyncStream<Data> { stream.stream }
    let isolated: Bool
    let hooked: Bool
    let acceptsTurn: Bool
    let reportsSummary: Bool
    let sent = OSAllocatedUnfairLock(initialState: [Data]())

    init(isolated: Bool, hooked: Bool, acceptsTurn: Bool = false, reportsSummary: Bool = false) {
        self.acceptsTurn = acceptsTurn
        self.reportsSummary = reportsSummary
        self.isolated = isolated
        self.hooked = hooked
    }

    func stop() { stream.continuation.finish() }

    func enqueue(_ data: Data) {
        sent.withLock { $0.append(data) }
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = obj["id"] as? Int else { return }
        let result: [String: Any]
        switch obj["method"] as? String {
        case "account/read": result = ["account": ["type": "chatgpt"]]
        case "model/list":
            result = ["data": [exampleModel("other", efforts: ["high"]),
                               exampleModel("example", efforts: ["low", "high"], preferred: true)]]
        case "thread/start":
            result = ["isolatedDynamicTools": isolated, "approvalPolicy": "never", "modelProvider": "openai",
                      "instructionSources": [], "thread": ["ephemeral": true, "cliVersion": CodexProcess.version,
                                                           "environments": [], "id": "thread"] as [String: Any]]
        case "hooks/list": result = ["data": [["hooks": hooked ? ["managed"] : [], "warnings": [], "errors": []]]]
        case "turn/start":
            guard acceptsTurn else { stop(); return }
            result = ["turn": ["id": "pending"]]
        case "turn/interrupt": result = [:]
        default: result = [:]
        }
        stream.continuation.yield(try! JSONSerialization.data(withJSONObject: ["id": id, "result": result]))
        if reportsSummary, obj["method"] as? String == "turn/start" {
            func notify(_ method: String, _ details: [String: Any], turn: String = "pending") {
                var params = details
                params["threadId"] = "thread"
                params["turnId"] = turn
                stream.continuation.yield(try! JSONSerialization.data(withJSONObject: ["method": method, "params": params]))
            }
            notify("item/reasoning/summaryTextDelta", ["itemId": "r", "summaryIndex": 0, "delta": "別の送信"], turn: "stale")
            notify("item/reasoning/summaryTextDelta", ["itemId": "r", "summaryIndex": 0, "delta": "明るさを"])
            notify("item/reasoning/summaryTextDelta", ["itemId": "r", "summaryIndex": 0, "delta": "確認"])
            notify("item/completed", ["item": ["type": "reasoning", "id": "r", "summary": ["明るさを確認した"]]])
            notify("item/agentMessage/delta", ["delta": "{"])
            notify("item/completed", ["item": ["type": "agentMessage", "text": #"{"kind":"explanation","message":"補正不要","changes":[]}"#]])
            notify("turn/completed", ["turn": ["id": "pending", "status": "completed"]])
        }

    }
}

@Test func assistantStreamsPublicSummary() async throws {
    let peer = Peer(isolated: true, hooked: false, acceptsTurn: true, reportsSummary: true)
    let client = CodexClient { peer }
    let summaries = OSAllocatedUnfairLock(initialState: [String]())
    let request = AssistantRequest(jpeg: Data(), text: "{}", raw: false)
    let reply = try await client.send(request, conversation: UUID()) { event in
        if case .reasoningSummary(let summary) = event { summaries.withLock { $0.append(summary) } }
    }
    #expect(reply.kind == .explanation)
    #expect(summaries.withLock { $0 } == ["明るさを", "明るさを確認", "明るさを確認した"])
    await client.shutdown()
}

@Test func assistantIsolationGate() async throws {
    let state = Development(initialKelvin: nil, layers: [])
    let agent = DevelopmentAgent(original: state, limit: 3)
    let source = try await AssistantRequest.make(image: chart(), state: state, histogram: nil,
                                                 instruction: "source", agent: agent)
    let reference = try ReferenceImage(data: source.jpeg)
    let request = try await AssistantRequest.make(image: chart(), state: state, histogram: nil,
                                                  instruction: "probe-secret", agent: agent, reference: reference)
    for (isolated, hooked) in [(false, false), (true, true), (true, false)] {
        let peer = Peer(isolated: isolated, hooked: hooked)
        let client = CodexClient { peer }
        let allowed = isolated && !hooked
        do {
            _ = try await client.send(request, conversation: UUID()) { _ in }
            Issue.record("Expected a closed mock transport or denied preflight")
        } catch {
            #expect(error as? AssistantFailure == (allowed ? .connection : .isolation))
        }
        let packets = peer.sent.withLock { $0 }
        let messages = packets.map { String(decoding: $0, as: UTF8.self) }
        #expect(messages.filter { $0.contains("probe-secret") }.count == (allowed ? 1 : 0))
        #expect(messages.filter { $0.contains("base64") }.count == (allowed ? 1 : 0))
        if allowed {
            let last = try #require(packets.last)
            let turn = try #require(try JSONSerialization.jsonObject(with: last) as? [String: Any])
            let params = try #require(turn["params"] as? [String: Any])
            #expect(Set(params.keys) == ["input", "outputSchema", "threadId", "environments", "model", "effort", "summary"])
            #expect(params["model"] as? String == "example")
            #expect(params["effort"] as? String == "low")
            #expect(params["summary"] as? String == "auto")
            let input = try #require(params["input"] as? [[String: String]])
            #expect(input == [["type": "text", "text": request.text],
                              ["type": "image", "url": "data:image/jpeg;base64," + request.jpeg.base64EncodedString()],
                              ["type": "image", "url": "data:image/jpeg;base64," + reference.jpeg.base64EncodedString()]])
        }
    }
}

@Test func assistantInterrupt() async throws {
    let peer = Peer(isolated: true, hooked: false, acceptsTurn: true)
    let client = CodexClient { peer }
    let request = AssistantRequest(jpeg: Data(), text: "{}", raw: false,
                                   context: [["user": "prior-input", "assistant": "prior-answer"]])
    let id = UUID()
    func count(_ method: String) -> Int {
        peer.sent.withLock { packets in
            packets.filter {
                let obj = try? JSONSerialization.jsonObject(with: $0) as? [String: Any]
                return obj?["method"] as? String == method
            }.count
        }
    }
    for index in 1...3 {
        var input = request
        if index == 2 { input.inference = InferenceSettings(model: "other", effort: "high") }
        let task = Task { [input] in try await client.send(input, conversation: id) { _ in } }
        let deadline = ContinuousClock.now + .seconds(4)
        while count("turn/start") < index {
            try #require(ContinuousClock.now < deadline)
            try await Task.sleep(for: .milliseconds(10))
        }
        try await Task.sleep(for: .milliseconds(30))
        task.cancel()
        _ = await task.result
        #expect(count("turn/interrupt") == index)
    }
    #expect(count("thread/start") == 1)
    let packets = peer.sent.withLock { $0 }
    let turns = try packets.compactMap { data -> String? in
        let packet = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        guard packet?["method"] as? String == "turn/start",
              let params = packet?["params"] as? [String: Any],
              params["input"] is [[String: Any]] else { return nil }
        let repeated = (params["model"] as? String == "other")
        #expect(params["effort"] as? String == (repeated ? "high" : "low"))
        return params["model"] as? String
    }
    #expect(turns == ["example", "other", "example"])
    #expect(packets.filter { String(decoding: $0, as: UTF8.self).contains("prior-input") }.count == 1)
    await client.shutdown()
}

func exampleModel(_ id: String, efforts: [String], preferred: Bool = false) -> [String: Any] {
    ["model": id, "inputModalities": ["image"], "isDefault": preferred,
     "defaultReasoningEffort": efforts[0], "supportedReasoningEfforts": efforts.map { ["reasoningEffort": $0] }]
}

@Test func unavailableSelectionStopsBeforeSending() async throws {
    for selection in [InferenceSettings(model: "gone"), InferenceSettings(model: "other", effort: "low")] {
        let peer = Peer(isolated: true, hooked: false)
        let client = CodexClient { peer }
        let request = AssistantRequest(jpeg: Data(), text: "{}", raw: false, inference: selection)
        await #expect(throws: AssistantFailure.selection) {
            _ = try await client.send(request, conversation: UUID()) { _ in }
        }
        #expect(!peer.sent.withLock { $0 }.contains { String(decoding: $0, as: UTF8.self).contains("base64") })
    }
}
