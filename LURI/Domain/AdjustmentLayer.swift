import Foundation

package enum Adjustment: String, CaseIterable, Sendable {
    case exposure = "露出", contrast = "コントラスト", highlights = "ハイライト"
    case shadows = "シャドウ", whites = "白レベル", blacks = "黒レベル"
    case temperature = "色温度", tint = "色かぶり補正", saturation = "彩度", vibrance = "自然な彩度"

    package enum Unit: String, Sendable { case ev = "EV", relative = "", kelvin = "K" }

    package func unit(raw: Bool) -> Unit {
        if self == .temperature && raw { return .kelvin }
        return self == .exposure ? .ev : .relative
    }

    package func accepts(_ value: Double, unit: Unit, raw: Bool) -> Bool {
        self.unit(raw: raw) == unit && value.isFinite && limits(raw: raw).contains(value)
    }

    package func limits(raw: Bool) -> ClosedRange<Double> {
        switch self {
        case .exposure: -5...5
        case .temperature where raw: 2000...50000
        case .tint: -150...150
        default: -100...100
        }
    }
}

package struct AdjustmentLayer: Identifiable, Equatable, Sendable {
    package enum Source: String, Codable, Sendable { case manual, ai }
    package let id: UUID
    package let source: Source

    package init(id: UUID = UUID(), source: Source = .manual, enabled: Bool = true, values: [Adjustment: Double] = [:]) {
        self.id = id
        self.source = source
        self.enabled = enabled
        self.values = values
    }
    package var enabled = true
    package var values: [Adjustment: Double] = [:]
}

package enum Edit: Sendable {
    case setCrop(CropRect?)
    case addAI([Adjustment: Double])
    case add, delete(UUID), move(UUID, Int), toggle(UUID)
    case set(UUID, Adjustment, Double, Adjustment.Unit)
    case reset(UUID, Adjustment?), resetAll
}

package struct Development: Equatable, Sendable {
    package let initialKelvin: Double?
    package var layers: [AdjustmentLayer]
    package var crop: CropRect? = nil
    package var revision = 0

    package var isRaw: Bool { initialKelvin != nil }
    // Only enabled corrections in application order can change the pixels of one source.
    package func hasSameRendering(as other: Development) -> Bool {
        guard crop == other.crop, initialKelvin == other.initialKelvin else { return false }
        func corrections(_ layers: [AdjustmentLayer]) -> some Sequence<[Adjustment: Double]> {
            layers.lazy.filter { $0.enabled && !$0.values.isEmpty }.map(\.values)
        }
        return corrections(layers).elementsEqual(corrections(other.layers))
    }

    package var adjusted: Bool { crop != nil || layers.contains { $0.enabled && !$0.values.isEmpty } }

    package func value(_ key: Adjustment, at index: Int) -> Double {
        layers[index].values[key] ?? inheritedValue(key, at: index)
    }

    package func inheritedValue(_ key: Adjustment, at index: Int) -> Double {
        guard key == .temperature, let initialKelvin else { return 0 }
        for layer in layers[..<index].reversed() where layer.enabled {
            if let value = layer.values[key] { return value }
        }
        return initialKelvin
    }
}
