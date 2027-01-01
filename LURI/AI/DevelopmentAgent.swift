import Foundation

/// Each review replaces a single trial layer above the immutable starting edits.
package struct DevelopmentAgent: Sendable {
    package static let defaultLimit = 5
    package static let limits = [defaultLimit, 10, 15, 20]

    private let original: Development
    let supportsProfile: Bool
    package let limit: Int
    package private(set) var pass = 1
    private var candidate = AdjustmentLayer(source: .ai)

    package init(original: Development, limit: Int, supportsProfile: Bool = false) {
        self.supportsProfile = original.isRaw && supportsProfile
        self.original = original
        self.limit = Self.limits.contains(limit) ? limit : Self.defaultLimit
    }

    package var preview: Development {
        var state = original
        if !candidate.isEmpty {
            state.layers.append(candidate)
        }
        return state
    }

    /// A nil result requests another rendered review. No trial is committed to the editor.
    package mutating func evaluate(_ reply: AssistantReply) throws -> AssistantReply? {
        switch reply.kind {
        case .edit:
            guard !reply.isEmpty,
                  supportsProfile || reply.changes[.lensProfile] == nil,
                  let layer = original.aiLayer(id: candidate.id, values: reply.changes, curves: reply.curves, style: reply.style)
            else { throw AssistantFailure.invalid }
            guard pass < limit else { throw AssistantFailure.reviewLimit }
            candidate = layer
            pass += 1
            return nil
        case .accept:
            guard reply.isEmpty, reply.style.global, !candidate.isEmpty else { throw AssistantFailure.invalid }
            return AssistantReply(kind: .accept, message: reply.message, changes: candidate.values,
                                  style: candidate.style, curves: candidate.curves)
        case .explanation, .question:
            guard reply.isEmpty, reply.style.global else { throw AssistantFailure.invalid }
            return reply
        case .reference:
            throw AssistantFailure.invalid
        }
    }
}
