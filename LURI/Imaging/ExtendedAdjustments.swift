import CoreImage

extension CIImage {
    func extraLight(_ v: [Adjustment: Double]) -> CIImage {
        var result = self
        if let amount = v[.midtones] {
            result = result.blend(result.blend(result.affineRGB(gain: exp2(amount / 100)), from: 0.9, to: 0.18),
                                  from: 0, to: 0.18)
        }
        if let amount = v[.gamma] {
            result = result.applyingFilter("CIGammaAdjust", parameters: ["inputPower": exp2(-amount / 150)])
        }
        return result
    }

    func removeCast(_ v: [Adjustment: Double]) -> CIImage {
        guard let amount = v[.castRemoval] else { return self }
        let mean = applyingFilter("CIAreaAverage", parameters: [kCIInputExtentKey: CIVector(cgRect: extent)])
            .clampedToExtent()
        return Correction.cast.apply(extent: extent, arguments: [self, mean, amount / 100])!
    }

    func mixColors(_ v: [Adjustment: Double]) -> CIImage {
        guard v[.hue] != nil || MixerBand.allCases.contains(where: { $0.keys.contains { v[$0] != nil } })
        else { return self }
        let bands = MixerBand.allCases.map { band in
            let keys = band.keys
            return CIVector(x: v[keys[0]] ?? 0, y: (v[keys[1]] ?? 0) / 100, z: (v[keys[2]] ?? 0) / 125)
        }
        let input = applyingFilter("CILinearToSRGBToneCurve")
        return Correction.mixer.apply(extent: extent, arguments: [input, v[.hue] ?? 0] + bands)!
            .applyingFilter("CISRGBToneCurveToLinear")
    }

    func detail(_ v: [Adjustment: Double]) -> CIImage {
        var result = self
        let scale = max(extent.width, extent.height) / 1920
        func local(_ key: Adjustment, radius: Double, strength: Double) {
            guard let amount = v[key] else { return }
            let soft = result.blurred(sigma: radius * scale)
            result = Correction.detail.apply(extent: extent, arguments: [result, soft, amount * strength / 100])!
        }
        local(.texture, radius: 1.6, strength: 1.3)
        local(.clarity, radius: 20, strength: 0.85)
        if let amount = v[.dehaze] {
            let gain = exp2(amount / 180)
            result = result.affineRGB(gain: gain, lift: (1 - gain) * 0.32)
                .applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 + amount / 400])
        }
        local(.structure, radius: 6, strength: 1)
        local(.softness, radius: 4, strength: -1)
        return result
    }

    func toneCurves(_ table: Data?) -> CIImage {
        guard let table else { return self }
        // A zero delta at both ends keeps extended-range values intact.
        let delta = applyingFilter("CIColorCurves", parameters: [
            "inputCurvesData": table,
            "inputCurvesDomain": CIVector(x: 0, y: 1), "inputColorSpace": Imaging.linear
        ])
        return Correction.applyDelta.apply(extent: extent, arguments: [self, delta])!
    }
}

extension AdjustmentLayer {
    func curveTable() -> Data? {
        guard !curves.isEmpty || Adjustment.regions.contains(where: { values.value($0) != 0 }) else { return nil }
        let regions = Adjustment.regions.reversed().map { values.value($0) }
        let master = ToneCurve(curves[.rgb] ?? [])
        let channels = [CurveChannel.red, .green, .blue].map { ToneCurve(curves[$0] ?? []) }
        var table = [Float]()
        table.reserveCapacity(1025 * 3)
        for i in 0...1024 {
            let x = Double(i) / 1024
            var level = x
            for (index, amount) in regions.enumerated() where amount != 0 {
                let t = max(0, 1 - abs(x * 4 - Double(index) - 0.5))
                level += amount * 0.001 * t * t * (3 - 2 * t) * min(1, 8 * min(x, 1 - x))
            }
            let y = master.output(level)
            for channel in channels { table.append(Float(channel.output(y) - x)) }
        }
        return table.withUnsafeBytes { Data($0) }
    }
}
