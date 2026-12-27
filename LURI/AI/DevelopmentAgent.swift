import Foundation

/// Each review replaces a single trial layer above the immutable starting edits.
package struct DevelopmentAgent: Sendable {
    package static let limits = 2...10
    package static let defaultLimit = 3
    package static let defaultGoal = "写真を分析して被写体の魅力を引き出す自然な仕上がりを決め、自動で現像してください。"

    private let original: Development
    package let limit: Int
    package private(set) var pass = 1
    private var candidate: [Adjustment: Double] = [:]

    package init(original: Development, limit: Int) {
        self.original = original
        self.limit = Self.limits.contains(limit) ? limit : Self.defaultLimit
    }

    package var preview: Development {
        var state = original
        if !candidate.isEmpty {
            state.layers.append(AdjustmentLayer(source: .ai, values: candidate))
        }
        return state
    }

    /// A nil result requests another rendered review. No trial is committed to the editor.
    package mutating func evaluate(_ reply: AssistantReply) throws -> AssistantReply? {
        guard reply.changes.allSatisfy({ key, value in
            key.accepts(value, unit: key.unit(raw: original.isRaw), raw: original.isRaw)
        }) else { throw AssistantFailure.invalid }
        if reply.kind == .question { return reply }
        let finished = reply.changes.isEmpty || reply.changes == candidate || pass == limit
        if !reply.changes.isEmpty { candidate = reply.changes }
        if finished {
            return AssistantReply(kind: candidate.isEmpty ? .explanation : .edit,
                                  message: reply.message, changes: candidate)
        }
        pass += 1
        return nil
    }
}
