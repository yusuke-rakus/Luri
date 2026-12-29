import CoreImage

private enum Creative {
    static let calibrate = Correction.kernel("""
        kernel vec4 calibrate(__sample p, vec3 red, vec3 green, vec3 blue, float cast) {
            float y = dot(p.rgb,vec3(0.2126,0.7152,0.0722));
            vec3 c = p.rgb - y;
            vec3 shadow = vec3(0.5,-0.5,0.5)*cast*max(y,0.0)*(1.0-smoothstep(0.0,0.5,y));
            return vec4(p.rgb + red*c.r + green*c.g + blue*c.b + shadow,p.a);
        }
        """)
    static let monochrome = Correction.kernel("""
        kernel vec4 monochrome(__sample p, float hue, float strength) {
            vec3 weights = vec3(0.2126,0.7152,0.0722);
            float y = dot(p.rgb,weights);
            vec3 wheel = abs(fract(hue + vec3(0.0,0.6666667,0.3333333))*6.0-3.0);
            vec3 tone = clamp(wheel-1.0,0.0,1.0);
            return vec4(vec3(y)+(tone-dot(tone,weights))*strength*max(0.0,min(y,1.0-y)),p.a);
        }
        """)
    static let isolate = Correction.kernel("""
        kernel vec4 isolate(__sample p, float threshold, float width) {
            float y = dot(p.rgb,vec3(0.2126,0.7152,0.0722));
            return vec4(p.rgb*smoothstep(threshold-width,threshold+width,y),p.a);
        }
        """)
    static let diffuse = Correction.kernel("""
        kernel vec4 diffuse(__sample p, __sample light, __sample soft, float amount, float warmth, float orton) {
            vec3 screen = light.rgb*vec3(1.0+warmth,1.0,1.0-warmth)*amount;
            vec3 base = p.rgb + screen*max(vec3(0.0),1.0-p.rgb);
            vec3 dreamy = soft.rgb*(1.0+base-soft.rgb*0.5);
            return vec4(mix(base,dreamy,orton),p.a);
        }
        """)
    static let interpolate = Correction.kernel("""
        kernel vec4 interpolateLook(__sample p, __sample mapped, float amount) {
            return vec4(mix(p.rgb,mapped.rgb,amount),p.a);
        }
        """)
    static let warm = try! ColorCube("""
        LUT_3D_SIZE 2
        0.03 0.01 0
        1 0.04 0
        0.08 1 0
        1 1 0
        0.03 0.01 0.9
        1 0.04 0.9
        0.08 1 0.9
        1 1 0.9
        """, name: "暖色")
    static let cool = try! ColorCube("""
        LUT_3D_SIZE 2
        0 0.01 0.04
        0.9 0.01 0.04
        0 1 0.08
        0.9 1 0.08
        0 0.04 1
        0.9 0.04 1
        0 1 1
        0.9 1 1
        """, name: "寒色")
}

extension CIImage {
    func calibrated(_ v: [Adjustment: Double]) -> CIImage {
        guard Adjustment.calibration.contains(where: { v[$0] != nil }) else { return self }
        // Rotate the chromatic component of each RGB basis vector about the neutral axis.
        func delta(_ angle: Adjustment, _ saturation: Adjustment, _ index: Int) -> CIVector {
            let a = (v[angle] ?? 0) * .pi / 180
            let gain = 1 + (v[saturation] ?? 0)/100
            let x = (gain*cos(a)-1)/3, y = gain*sin(a)/sqrt(3)
            let d = [2*x, -x+y, -x-y]
            return CIVector(x: d[(3-index)%3], y: d[(4-index)%3], z: d[(5-index)%3])
        }
        return Creative.calibrate.apply(extent: extent, arguments: [self, delta(.redAngle,.redChroma,0),
            delta(.greenAngle,.greenChroma,1), delta(.blueAngle,.blueChroma,2), (v[.shadowCast] ?? 0)/100])!
    }

    func creative(_ layer: AdjustmentLayer) -> CIImage {
        let v = layer.values
        var image = self
        if v.value(.monoMode) == 1 {
            var bands: [Adjustment: Double] = [:]
            for (band, key) in zip(MixerBand.allCases, Adjustment.mono.dropFirst()) {
                bands[band.keys[2]] = v[key]
            }
            image = Creative.monochrome.apply(extent: extent, arguments: [
                image.mixColors(bands), v.value(.monoHue)/360, v.fraction(.monoStrength)])!
        }
        let cube = v.value(.lut) == 1 ? Creative.warm : v.value(.lut) == 2 ? Creative.cool : layer.cube
        if let cube, v.value(.lutAmount) > 0 {
            let min = cube.minimum.map(Double.init), max = cube.maximum.map(Double.init)
            let gain = zip(min,max).map { 1/($1-$0) }
            let mapped = image.applyingFilter("CILinearToSRGBToneCurve").applyingFilter("CIColorMatrix", parameters: [
                "inputRVector": CIVector(x: gain[0], y: 0, z: 0, w: 0),
                "inputGVector": CIVector(x: 0, y: gain[1], z: 0, w: 0),
                "inputBVector": CIVector(x: 0, y: 0, z: gain[2], w: 0),
                "inputBiasVector": CIVector(x: -min[0]*gain[0], y: -min[1]*gain[1], z: -min[2]*gain[2], w: 0)
            ]).applyingFilter("CIColorCube", parameters: ["inputCubeDimension": cube.size, "inputCubeData": cube.rgba])
                .applyingFilter("CISRGBToneCurveToLinear")
            image = Creative.interpolate.apply(extent: extent, arguments: [image, mapped, v.fraction(.lutAmount)])!
        }
        if v[.lookContrast] != nil || v[.lookSaturation] != nil {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputContrastKey: 1 + v.fraction(.lookContrast), kCIInputSaturationKey: 1 + v.fraction(.lookSaturation)])
        }
        if v.value(.glowAmount) > 0 || v.value(.orton) > 0 {
            let radius = v.value(.glowRadius)*max(extent.width,extent.height)/1920
            let light = Creative.isolate.apply(extent: extent, arguments: [image, v.fraction(.glowThreshold),
                0.001 + v.value(.glowSoftness)/200])!
            image = Creative.diffuse.apply(extent: extent, arguments: [image, v.value(.glowAmount) > 0 ? light.blurred(sigma: radius) : image,
                v.value(.orton) > 0 ? image.blurred(sigma: radius) : image, v.fraction(.glowAmount), v.value(.glowWarmth)/150, v.fraction(.orton)])!
        }
        return image
    }
}
