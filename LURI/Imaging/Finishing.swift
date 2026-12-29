import CoreImage

private enum Finish {
    static let grade = Correction.kernel("""
        kernel vec4 grade(__sample p, vec4 low, vec4 mid, vec4 high, vec4 whole, float width, float balance) {
            float y = max(0.0, dot(p.rgb, vec3(0.2126,0.7152,0.0722)));
            float t = sqrt(y) + balance;
            float a = 1.0 - smoothstep(0.34-width,0.34+width,t);
            float b = smoothstep(0.68-width,0.68+width,t);
            vec4 correction = whole + a*low + (1.0-a-b)*mid + b*high;
            float strength = min(y+0.015, max(0.0,1.0-y)*0.5);
            return vec4((p.rgb + strength*correction.rgb)*exp2(correction.a),p.a);
        }
        """)

    static let vignette = Correction.kernel("""
        kernel vec4 vignette(__sample p, vec4 frame, vec4 shape, float protection) {
            vec2 q = abs(destCoord() - frame.xy) * frame.zw;
            float d = mix(max(q.x,q.y),length(q),min(1.0,1.0+shape.z));
            float edge = smoothstep(shape.x-shape.y,shape.x+shape.y,d);
            float y = dot(p.rgb, vec3(0.2126,0.7152,0.0722));
            float mask = edge * (1.0-protection*smoothstep(0.35,0.95,y));
            return vec4(p.rgb*exp2(shape.w*mask),p.a);
        }
        """)

    static let bright = Correction.kernel("""
        kernel vec4 bright(__sample p) {
            float y = dot(p.rgb, vec3(0.2126,0.7152,0.0722));
            return vec4(p.rgb*smoothstep(0.4,0.95,y),p.a);
        }
        """)

    static let scatter = Correction.kernel("""
        kernel vec4 scatter(__sample p, __sample light, __sample halo, __sample haze, float red, float white) {
            float rim = max(0.0,dot(halo.rgb-light.rgb,vec3(0.2126,0.7152,0.0722)));
            return vec4(p.rgb + red*rim*vec3(1.0,0.18,0.04) + white*haze.rgb,p.a);
        }
        """)

    // Four neighboring lattice values from the same photo coordinates at every resolution.
    // Keep the hash in small integer ranges to avoid sin/precision differences between GPUs.
    static let grain = Correction.kernel("""
        kernel vec4 filmGrain(__sample p, vec3 grid, float amount, float roughness) {
            vec2 pos = (destCoord()-grid.xy)*grid.z;
            vec2 base = floor(pos);
            vec4 x = base.x + vec4(0.0,1.0,0.0,1.0);
            vec4 y = base.y + vec4(0.0,0.0,1.0,1.0);
            vec4 h = fract((x*1877.0+y*1327.0+x*y)/4096.0)*4096.0;
            h = fract((h*h+x*71.0+y*157.0)/4096.0)*4096.0;
            h = fract((h*h+x*377.0+y*211.0)/4096.0)-0.5;
            vec2 f = fract(pos);
            vec2 w = mix(f, smoothstep(vec2(0.35),vec2(0.65),f),roughness);
            vec2 row = mix(h.xz,h.yw,w.x);
            float noise = mix(row.x,row.y,w.y);
            float level = dot(p.rgb, vec3(0.2126,0.7152,0.0722));
            return vec4(p.rgb + noise*amount*sqrt(clamp(level,0.01,1.0)),p.a);
        }
        """)
}

extension CIImage {
    func finish(_ values: [Adjustment: Double], crop: CropRect?) -> CIImage {
        guard !Adjustment.finishing.isDisjoint(with: values.keys) else { return self }
        var image = self
        if GradeZone.allCases.contains(where: { values.value($0.keys[1]) != 0 || values.value($0.keys[2]) != 0 }) {
            func tint(_ zone: GradeZone) -> CIVector {
                let keys = zone.keys
                let angle = values.value(keys[0]) / 60
                func channel(_ offset: Double) -> Double {
                    min(1, max(0, abs((angle + offset).truncatingRemainder(dividingBy: 6) - 3) - 1))
                }
                let r = channel(0), g = channel(4), b = channel(2)
                let y = r * 0.2126 + g * 0.7152 + b * 0.0722
                let s = values.fraction(keys[1])
                return CIVector(x: (r-y)*s, y: (g-y)*s, z: (b-y)*s, w: values.fraction(keys[2]))
            }
            image = Finish.grade.apply(extent: extent, arguments: [image, tint(.shadow), tint(.mid),
                tint(.highlight), tint(.globalTone), 0.02 + values.fraction(.gradeBlend)*0.34, values.fraction(.gradeBalance)*0.26])!
        }
        if let amount = values[.vignetteAmount] {
            // Use fractional boundaries here. Only the final crop rounds to pixel edges.
            var box = extent
            if let crop {
                let sx = extent.width / crop.source.width, sy = extent.height / crop.source.height
                box = CGRect(x: extent.minX + CGFloat(crop.x)*sx,
                             y: extent.minY + CGFloat(crop.sourceHeight-crop.y-crop.height)*sy,
                             width: crop.size.width*sx, height: crop.size.height*sy)
            }
            let round = values.fraction(.vignetteRoundness)
            let diameter = min(box.width, box.height)
            let frame = CIVector(x: box.minX + box.width*values.fraction(.vignetteX),
                                 y: box.maxY - box.height*values.fraction(.vignetteY),
                                 z: 2 / (box.width + max(0,round)*(diameter-box.width)),
                                 w: 2 / (box.height + max(0,round)*(diameter-box.height)))
            let shape = CIVector(x: 0.25 + values.fraction(.vignetteMidpoint)*0.95,
                                 y: 0.005 + values.fraction(.vignetteFeather)*0.8, z: round, w: amount/50)
            image = Finish.vignette.apply(extent: extent, arguments: [image, frame, shape, values.fraction(.vignetteProtection)])!
        }
        let scale = max(extent.width, extent.height) / 1920
        if let fade = values[.fade] {
            image = image.affineRGB(gain: 1-fade*0.002, lift: fade*0.00065)
        }
        if values[.halation] != nil || values[.bloom] != nil {
            let light = Finish.bright.apply(extent: extent, arguments: [image])!
            func blur(_ key: Adjustment, _ radius: Double) -> CIImage {
                guard values[key] != nil else { return light }
                return light.blurred(sigma: radius*scale)
            }
            image = Finish.scatter.apply(extent: extent, arguments: [image, light, blur(.halation, 7),
                blur(.bloom, 24), values.fraction(.halation)*0.55, values.fraction(.bloom)*0.35])!
        }
        if let grain = values[.grain] {
            let spacing = (1 + values.fraction(.grainSize)*5)*scale
            let grid = CIVector(x: extent.minX, y: extent.minY, z: 1/spacing)
            image = Finish.grain.apply(extent: extent, arguments: [image, grid, grain*0.0028, values.fraction(.roughness)])!
        }
        return image
    }
}
