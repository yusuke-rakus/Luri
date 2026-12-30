import Foundation

/// Used by the isolated XCUITest bundle when explicitly requested by the test runner.
package actor UITestAssistant: AssistantClient {
    private var awaitingReview: Set<UUID> = []

    package init() {}

    package func models() -> [AssistantModel] {
        let model = AssistantModel([
            "model": "fixture", "displayName": "UI Test", "inputModalities": ["image"],
            "defaultReasoningEffort": "low", "supportedReasoningEfforts": [["reasoningEffort": "low"]]
        ])
        return model.map { [$0] } ?? []
    }

    package func send(_ request: AssistantRequest, conversation: UUID,
                      progress: @escaping @Sendable (AssistantProgress) async -> Void) async throws -> AssistantReply {
        if awaitingReview.remove(conversation) != nil {
            await progress(.reasoningSummary("試作画像の明るさを確認しました。"))
            return AssistantReply(kind: .accept, message: "明るさを確認したので採用します。", changes: [:])
        }
        awaitingReview.insert(conversation)
        return AssistantReply(kind: .edit, message: "暗部を明るくして確認します。", changes: [.exposure: 0.5])
    }

    package func shutdown() { awaitingReview.removeAll() }
}
