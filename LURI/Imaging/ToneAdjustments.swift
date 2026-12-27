import CoreImage

extension CIImage {
    /// A ramp in linear luminance. Clamp the weight only, never the photo.
    private func ramp(from start: CGFloat, to end: CGFloat) -> CIImage {
        let m = 1 / (end - start)
        let luma = CIVector(x: 0.2126 * m, y: 0.7152 * m, z: 0.0722 * m, w: -start * m)
        return applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": luma, "inputGVector": luma, "inputBVector": luma
        ]).applyingFilter("CIColorClamp")
    }

    private func affineRGB(gain: CGFloat = 1, lift: CGFloat = 0) -> CIImage {
        applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: gain, y: 0, z: 0, w: 0),
            "inputGVector": CIVector(x: 0, y: gain, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: gain, w: 0),
            "inputBiasVector": CIVector(x: lift, y: lift, z: lift, w: 0)
        ])
    }

    private func blend(_ adjusted: CIImage, from start: CGFloat, to end: CGFloat) -> CIImage {
        adjusted.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: self, kCIInputMaskImageKey: ramp(from: start, to: end)
        ])
    }

    func tone(_ values: [Adjustment: Double]) -> CIImage {
        var result = self
        if let v = values[.highlights] {
            result = result.blend(result.affineRGB(lift: v * 0.0028), from: 0.22, to: 0.84)
        }
        if let v = values[.shadows] {
            // Multiplicative, so lifting shadows preserves a true black.
            result = result.blend(result.affineRGB(gain: exp2(v / 100)), from: 0.36, to: 0)
        }
        if let v = values[.whites] {
            result = result.blend(result.affineRGB(lift: v * 0.0026), from: 0.63, to: 1)
        }
        if let v = values[.blacks] {
            result = result.blend(result.affineRGB(lift: v * 0.00045), from: 0.12, to: 0)
        }
        if let v = values[.contrast] {
            let gain = exp2(v / 100)
            result = result.affineRGB(gain: gain, lift: 0.18 * (1 - gain))
        }
        return result
    }
}
