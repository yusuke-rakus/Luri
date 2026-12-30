package enum MixerBand: String, CaseIterable, Sendable {
    case red = "レッド"
    case orange = "オレンジ"
    case yellow = "イエロー"
    case green = "グリーン"
    case aqua = "アクア"
    case blue = "ブルー"
    case purple = "パープル"
    case magenta = "マゼンタ"

    package var keys: [Adjustment] {
        switch self {
        case .red: [.redHue, .redSaturation, .redLightness]
        case .orange: [.orangeHue, .orangeSaturation, .orangeLightness]
        case .yellow: [.yellowHue, .yellowSaturation, .yellowLightness]
        case .green: [.greenHue, .greenSaturation, .greenLightness]
        case .aqua: [.aquaHue, .aquaSaturation, .aquaLightness]
        case .blue: [.blueHue, .blueSaturation, .blueLightness]
        case .purple: [.purpleHue, .purpleSaturation, .purpleLightness]
        case .magenta: [.magentaHue, .magentaSaturation, .magentaLightness]
        }
    }
}

package enum MixerComponent: Int, CaseIterable {
    case hue, saturation, lightness

    package var title: String {
        switch self {
        case .hue: "色相"
        case .saturation: "彩度"
        case .lightness: "輝度"
        }
    }

    package var keys: [Adjustment] {
        MixerBand.allCases.map { $0.keys[rawValue] }
    }
}

package enum CurveChannel: String, CaseIterable, Sendable, Codable {
    case rgb = "RGB", red = "レッド", green = "グリーン", blue = "ブルー"

    package var name: String { rawValue + "カーブ" }
}

package typealias Curves = [CurveChannel: [CurvePoint]]

package struct CurvePoint: Codable, Equatable, Sendable {
    package let x: Int
    package let y: Int
    package init(_ x: Int, _ y: Int) { self.x = x; self.y = y }

    package static let limit = 12
    package static func valid(_ points: [Self]) -> Bool {
        points.count <= limit && points.allSatisfy { (1...99).contains($0.x) && (0...100).contains($0.y) }
            && zip(points, points.dropFirst()).allSatisfy { $0.x < $1.x }
    }
}

/// Shape-preserving cubic interpolation. The graph and the render table share the same slopes.
package struct ToneCurve {
    private let points: [CurvePoint]
    private let slopes: [Double]

    package init(_ controls: [CurvePoint]) {
        let knots = [CurvePoint(0, 0)] + controls + [CurvePoint(100, 100)]
        let secants = zip(knots, knots.dropFirst()).map { a, b in Double(b.y - a.y) / Double(b.x - a.x) }
        var tangents = [secants[0]]
        for (a, b) in zip(secants, secants.dropFirst()) {
            tangents.append(a * b > 0 ? 2 * a * b / (a + b) : 0)
        }
        points = knots
        slopes = tangents + [secants.last!]
    }

    package func output(_ input: Double) -> Double {
        let x = input * 100
        guard input > 0, input < 1, let i = points.firstIndex(where: { Double($0.x) >= x }) else { return input }
        let a = points[i - 1], b = points[i]
        let width = Double(b.x - a.x)
        let t = (x - Double(a.x)) / width
        let u = 1 - t
        let base = Double(a.y) + Double(b.y - a.y) * t * t * (3 - 2 * t)
        return (base + width * t * u * (u * slopes[i - 1] - t * slopes[i])) / 100
    }
}

package enum GradeZone: String, CaseIterable, Sendable {
    case shadow = "シャドウ"
    case mid = "中間調"
    case highlight = "ハイライト"
    case globalTone = "全体"

    package var keys: [Adjustment] {
        switch self {
        case .shadow: [.shadowHue, .shadowSaturation, .shadowLuminance]
        case .mid: [.midHue, .midSaturation, .midLuminance]
        case .highlight: [.highlightHue, .highlightSaturation, .highlightLuminance]
        case .globalTone: [.globalToneHue, .globalToneSaturation, .globalToneLuminance]
        }
    }
}
