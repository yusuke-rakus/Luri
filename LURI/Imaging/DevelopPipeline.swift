import CoreImage

/// Immutable image recipes. Keep an unchanged prefix when a later layer changes.
struct DevelopPipeline {
    private struct Step {
        let layer: AdjustmentLayer
        let image: CIImage
        let coverage: CIImage?
        // Input before this local correction, with earlier profile switches stripped.
        let replay: CIImage?
        let curveTable: Data?
        let temperature: Double
        let tint: Double
    }

    private let masks: MaskRenderer
    private let source: CIImage
    private let baseline: RawBaseline?
    private let alternate: CIImage?
    private var usingAlternate = false
    private var previousCrop: CropRect?
    private var steps: [Step] = []

    init(_ source: CIImage, baseline: RawBaseline? = nil, alternate: CIImage? = nil, regions: RegionAnalysis? = nil) {
        masks = MaskRenderer(source: source, regions: regions ?? RegionAnalysis(source))
        self.alternate = alternate
        self.source = source
        self.baseline = baseline
    }

    mutating func render(_ layers: [AdjustmentLayer], crop: CropRect? = nil, project: Bool = true) -> CIImage {
        // The last global profile setting selects one decode before all layer processing.
        let profile = layers.reversed().first { $0.enabled && $0.style.global && ($0.values[.lensProfile] ?? 0) != 0 }
        let enabled = profile?.values[.lensProfile].map { $0 > 0 }
        let useAlternate = alternate != nil && enabled != nil && enabled != (baseline?.lensEnabled ?? false)
        let cropChanged = previousCrop != crop
        previousCrop = crop
        let active = layers.filter(\.isActive)
        // Only vignetting uses the crop before the final projection and cut.
        let common = usingAlternate == useAlternate ? zip(steps, active).prefix {
            $0.layer == $1 && !(cropChanged && $1.values[.vignetteAmount] != nil)
        }.count : 0
        usingAlternate = useAlternate
        let replaced = steps.dropFirst(common)
        steps.removeLast(steps.count - common)
        var image = steps.last?.image ?? (usingAlternate ? alternate! : source)
        var temperature = steps.last?.temperature ?? baseline?.temperature ?? 6500
        var tint = steps.last?.tint ?? baseline?.tint ?? 0
        for layer in active.dropFirst(common) {
            let v = layer.values
            let input = image
            let previousTemperature = temperature, previousTint = tint
            let previous = replaced.indices.contains(steps.count) ? replaced[steps.count] : nil
            var replay: CIImage?
            if !layer.style.global, let profile = v[.lensProfile], profile != 0, let alternate {
                // Only the first changed step can still have the same complete prefix.
                // Crop and decode changes already invalidate any affected prefix above.
                if steps.count == common, previous?.layer.values[.lensProfile] == profile,
                   let cached = previous?.replay {
                    image = cached
                } else {
                    let decode = (profile > 0) == (baseline?.lensEnabled ?? false) ? source : alternate
                    var branch = DevelopPipeline(decode, baseline: baseline, regions: masks.regions)
                    image = branch.render(steps.map {
                        var previous = $0.layer
                        previous.values[.lensProfile] = nil
                        return previous
                    }, crop: crop, project: false)
                }
                replay = image
            }
            image = image.correctLens(v).reduceNoise(v).calibrated(v)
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
            image = image.extraLight(v)
            if let value = v[.saturation] {
                image = image.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 + value / 100])
            }
            if let value = v[.vibrance] {
                image = image.applyingFilter("CIVibrance", parameters: [kCIInputAmountKey: value / 100])
            }
            let table: Data?
            if let previous, previous.layer.curves == layer.curves,
               Adjustment.regions.allSatisfy({ previous.layer.values[$0] == v[$0] }) {
                table = previous.curveTable
            } else {
                table = layer.curveTable()
            }
            image = image.removeCast(v).mixColors(v).detail(v).toneCurves(table)
            image = image.sharpen(v).adjustScene(v, regions: masks.regions).creative(layer).finish(v, crop: crop)
            var coverage: CIImage?
            if !layer.style.global {
                // Sliders change the correction, not the rasterized brush strokes.
                let reuse = previous?.layer.style.masks == layer.style.masks ? previous?.coverage : nil
                let area = reuse ?? masks.coverage(layer.style.masks)
                coverage = area
                if !layer.curves.isEmpty || v.keys.contains(where: { !Adjustment.geometry.contains($0) }) {
                    image = masks.composite(image, over: input, style: layer.style, coverage: area)
                }
                temperature = previousTemperature
                tint = previousTint
            }
            steps.append(Step(layer: layer, image: image, coverage: coverage, replay: replay, curveTable: table,
                              temperature: temperature, tint: tint))
        }
        guard project else { return image }
        // Project once, after all color and mask work (including partial RAW profile replay).
        var previous: [(Geometry, CIImage?)] = []
        for step in steps {
            guard let geometry = Geometry(step.layer, bounds: source.extent, coverage: step.coverage) else { continue }
            let transformed = geometry.warp(image)
            var area = geometry.coverage
            if var mask = area {
                // Local transforms select destination pixels in the preceding canvas.
                if !geometry.style.masks.isEmpty {
                    for (prior, selection) in previous {
                        let moved = prior.warp(mask)
                        if let selection {
                            var style = prior.style
                            style.blend = .normal
                            mask = masks.composite(moved, over: mask, style: style, coverage: selection)
                        } else { mask = moved }
                    }
                    area = mask
                }
                image = masks.composite(transformed, over: image, style: geometry.style, coverage: mask)
            } else { image = transformed }
            previous.append((geometry, area))
        }
        return image
    }
}
