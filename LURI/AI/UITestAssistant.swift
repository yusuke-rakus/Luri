import Foundation
import CoreImage

/// Used by the isolated XCUITest bundle when explicitly requested by the test runner.
package actor UITestAssistant: AssistantClient {
    private var awaitingReview: Set<UUID> = []

    package init() {}

    package static func loadReference(_ url: URL, imageOnly: Bool) async throws -> ReferenceResult {
        guard url.host == "reference.example" else { throw ReferenceError.response }
        let paths = ["/warm.jpg", "/cool.jpg"]
        if !imageOnly, url.path == "/gallery" {
            return .page(try paths.map { path in
                guard let candidate = URL(string: path, relativeTo: url)?.absoluteURL else { throw ReferenceError.link }
                return candidate
            })
        }
        guard let index = paths.firstIndex(of: url.path) else { throw ReferenceError.image }
        let color: CIColor = index == 0 ? .red : .blue
        let image = CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 64, height: 64))
        guard let jpeg = Imaging.context.jpegRepresentation(of: image, colorSpace: Imaging.sRGB) else {
            throw ReferenceError.image
        }
        return .image(try ReferenceImage(data: jpeg))
    }

    package func models() -> [AssistantModel] {
        let model = AssistantModel([
            "model": "fixture", "displayName": "UI Test", "inputModalities": ["image"],
            "defaultReasoningEffort": "low", "supportedReasoningEfforts": [["reasoningEffort": "low"]]
        ])
        return model.map { [$0] } ?? []
    }

    package func send(_ request: AssistantRequest, conversation: UUID,
                      progress: @escaping @Sendable (AssistantProgress) async -> Void) async throws -> AssistantReply {
        if !request.referenceCandidates.isEmpty {
            return AssistantReply(kind: .question, message: "暖色と寒色のどちらを見本にしますか？", changes: [:])
        }
        if awaitingReview.remove(conversation) != nil {
            await progress(.reasoningSummary("試作画像の明るさを確認しました。"))
            // Keep the review in flight so the test can open its progress and read the summary.
            try await Task.sleep(for: .seconds(6))
            return AssistantReply(kind: .accept, message: "明るさを確認したので採用します。", changes: [:])
        }
        awaitingReview.insert(conversation)
        return AssistantReply(kind: .edit, message: "暗部を明るくして確認します。", changes: [.exposure: 0.5])
    }

    package func shutdown() { awaitingReview.removeAll() }
}
