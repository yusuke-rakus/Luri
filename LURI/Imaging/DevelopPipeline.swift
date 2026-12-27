import CoreImage

/// Immutable image recipes. Keep an unchanged prefix when a later layer changes.
struct DevelopPipeline {
    private struct Step {
        let layer: AdjustmentLayer
        let image: CIImage
        let temperature: Double
        let tint: Double
    }

    private let source: CIImage
    private let baseline: RawBaseline?
    private var steps: [Step] = []

    init(_ source: CIImage, baseline: RawBaseline? = nil) {
        self.source = source
        self.baseline = baseline
    }

    mutating func render(_ layers: [AdjustmentLayer]) -> CIImage {
        let active = layers.filter { $0.enabled && !$0.values.isEmpty }
        let common = zip(steps, active).prefix { $0.layer == $1 }.count
        steps.removeLast(steps.count - common)
        var image = steps.last?.image ?? source
        var temperature = steps.last?.temperature ?? baseline?.temperature ?? 6500
        var tint = steps.last?.tint ?? baseline?.tint ?? 0
        for layer in active.dropFirst(common) {
            let v = layer.values
            if v[.temperature] != nil || v[.tint] != nil {
                let target = baseline == nil
                    ? min(50000, max(2000, temperature * exp2((v[.temperature] ?? 0) / 100)))
                    : v[.temperature] ?? temperature
                let nextTint = tint + (v[.tint] ?? 0)
                // Convert the new illuminant to the white point already in the input.
                if target != temperature || nextTint != tint {
                    image = image.applyingFilter("CITemperatureAndTint", parameters: [
                        "inputNeutral": CIVector(x: target, y: nextTint),
                        "inputTargetNeutral": CIVector(x: temperature, y: tint)
                    ])
                }
                temperature = target
                tint = nextTint
            }
            if let value = v[.exposure] {
                image = image.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: value])
            }
            image = image.tone(v)
            if let value = v[.saturation] {
                image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 + value / 100])
            }
            if let value = v[.vibrance] {
                image = image.applyingFilter("CIVibrance", parameters: [kCIInputAmountKey: value / 100])
            }
            steps.append(Step(layer: layer, image: image, temperature: temperature, tint: tint))
        }
        return image
    }
}
