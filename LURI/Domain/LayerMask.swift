import Foundation

package enum LayerBlend: String, Codable, CaseIterable, Sendable {
    case normal = "通常", multiply = "乗算", screen = "スクリーン", overlay = "オーバーレイ"
}

package enum MaskKind: String, Codable, CaseIterable, Sendable {
    case brush = "ブラシ", linear = "線形グラデーション", radial = "円形グラデーション"
    case color = "色範囲", luminance = "輝度範囲", depth = "奥行き範囲"
    case subject = "被写体", background = "背景", sky = "空", person = "人物", face = "顔", skin = "肌"

    var needsAnalysis: Bool {
        switch self {
        case .subject, .background, .sky, .person, .face, .skin, .depth: true
        default: false
        }
    }
}

package enum MaskOperation: String, Codable, CaseIterable, Sendable {
    case add = "追加", subtract = "減算", intersect = "交差"
}

/// Points are percentages of the upright, uncropped image, measured from the top left.
package struct LayerMask: Codable, Equatable, Sendable {
    package let kind: MaskKind
    package var operation: MaskOperation = .add
    package var inverted = false
    package var blur = 0.0
    package var points: [CGPoint] = []
    package var radius = 5.0
    package var lower = 25.0
    package var upper = 75.0
    package var hue = 210.0
    package var tolerance = 30.0

    package init(_ kind: MaskKind) {
        self.kind = kind
        switch kind {
        case .linear: points = [.init(x: 50, y: 25), .init(x: 50, y: 75)]
        case .radial: points = [.init(x: 50, y: 50), .init(x: 75, y: 50)]
        case .brush: points = [.init(x: 50, y: 50)]
        default: break
        }
    }

    var valid: Bool {
        guard (0...10).contains(blur), (0.1...50).contains(radius),
              (0...100).contains(lower), (lower...100).contains(upper),
              (0...359).contains(hue), (1...180).contains(tolerance),
              points.allSatisfy({ (0...100).contains($0.x) && (0...100).contains($0.y) }) else { return false }
        switch kind {
        case .linear, .radial: return points.count == 2 && points[0] != points[1]
        case .brush: return (1...4096).contains(points.count)
        default: return points.isEmpty
        }
    }
}

package struct LayerStyle: Codable, Equatable, Sendable {
    package var opacity = 100.0
    package var blend = LayerBlend.normal
    package var masks: [LayerMask] = []

    package init() {}
    package var valid: Bool {
        (0...100).contains(opacity) && masks.count <= 64 && masks.allSatisfy(\.valid)
    }
    var global: Bool { masks.isEmpty && opacity == 100 && blend == .normal }
    package var summary: String {
        var parts = masks.map { $0.operation.rawValue + ($0.inverted ? "・反転" : "") + " " + $0.kind.rawValue }
        if opacity != 100 { parts.append("不透明度 \(opacity.formatted())%") }
        if blend != .normal { parts.append(blend.rawValue) }
        return parts.joined(separator: "、")
    }
}
