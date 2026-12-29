import Foundation

/// Compact wire representation. No photo or layer identifiers leave the editor.
struct MaskProposal: Codable {
    let kind: MaskKind
    let operation: MaskOperation
    let inverted: Bool
    let blur: Double
    let arguments: [Double]

    static var schema: [String: Any] { [
        "type": "object", "additionalProperties": false,
        "required": ["kind", "operation", "inverted", "blur", "arguments"],
        "properties": [
            "kind": ["type": "string", "enum": MaskKind.allCases.map(\.rawValue)],
            "operation": ["type": "string", "enum": MaskOperation.allCases.map(\.rawValue)],
            "inverted": ["type": "boolean"], "blur": ["type": "number"],
            "arguments": ["type": "array", "items": ["type": "number"]]
        ]
    ] }

    init(_ mask: LayerMask) {
        kind = mask.kind
        operation = mask.operation
        inverted = mask.inverted
        blur = mask.blur
        switch kind {
        case .brush, .linear, .radial:
            arguments = (kind == .brush ? [mask.radius] : []) + mask.points.flatMap { [Double($0.x), Double($0.y)] }
        case .luminance, .depth: arguments = [mask.lower, mask.upper]
        case .color: arguments = [mask.hue, mask.tolerance]
        default: arguments = []
        }
    }

    func validated() throws -> LayerMask {
        var mask = LayerMask(kind)
        mask.operation = operation
        mask.inverted = inverted
        mask.blur = blur
        switch kind {
        case .linear, .radial, .brush:
            var numbers = arguments[...]
            if kind == .brush, let radius = numbers.popFirst() { mask.radius = radius }
            guard numbers.count <= 8192, numbers.count.isMultiple(of: 2) else { throw AssistantFailure.invalid }
            mask.points = []
            while let x = numbers.popFirst(), let y = numbers.popFirst() {
                mask.points.append(CGPoint(x: x, y: y))
            }
        case .luminance, .depth, .color:
            guard arguments.count == 2 else { throw AssistantFailure.invalid }
            if kind == .color { mask.hue = arguments[0]; mask.tolerance = arguments[1] }
            else { mask.lower = arguments[0]; mask.upper = arguments[1] }
        default: guard arguments.isEmpty else { throw AssistantFailure.invalid }
        }
        guard mask.valid else { throw AssistantFailure.invalid }
        return mask
    }
}
