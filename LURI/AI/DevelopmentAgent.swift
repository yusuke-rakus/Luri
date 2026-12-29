import Foundation

/// Each review replaces a single trial layer above the immutable starting edits.
package struct DevelopmentAgent: Sendable {
    package static let limits = 2...10
    package static let defaultLimit = 3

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
        guard reply.style.global || !reply.isEmpty,
              supportsProfile || reply.changes[.lensProfile] == nil,
              reply.kind == .edit || reply.isEmpty,
              let layer = original.aiLayer(id: candidate.id, values: reply.changes, curves: reply.curves, style: reply.style)
        else { throw AssistantFailure.invalid }
        if reply.kind == .question { return reply }
        let finished = reply.isEmpty || pass == limit
            || (reply.changes == candidate.values && reply.curves == candidate.curves && reply.style == candidate.style)
        if !reply.isEmpty {
            candidate = layer
        }
        if finished {
            return AssistantReply(kind: candidate.isEmpty ? .explanation : .edit,
                                  message: reply.message, changes: candidate.values, style: candidate.style, curves: candidate.curves)
        }
        pass += 1
        return nil
    }
}
