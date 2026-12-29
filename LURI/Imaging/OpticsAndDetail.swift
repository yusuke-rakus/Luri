import CoreImage

private enum Optics {
    // Inverse radial mapping. For pincushion correction zoom in to cover all four corners.
    static let radial = Correction.warp("""
        kernel vec2 radial(vec3 frame, float k, float zoom) {
            vec2 d = destCoord() - frame.xy;
            float r2 = dot(d,d)*frame.z;
            return frame.xy + d*((1.0+k*r2)/zoom);
        }
        """)

    static let channels = Correction.kernel("""
        kernel vec4 channels(__sample p, __sample red, __sample blue) {
            return vec4(red.r,p.g,blue.b,p.a);
        }
        """)

    static let illumination = Correction.kernel("""
        kernel vec4 illumination(__sample p, vec3 frame, float gain) {
            vec2 d = destCoord() - frame.xy;
            return vec4(p.rgb*exp2(gain*dot(d,d)*frame.z),p.a);
        }
        """)

    static let fringe = Correction.kernel("""
        kernel vec4 fringe(__sample p, __sample mean, float purple, float green) {
            vec3 weights = vec3(0.2126,0.7152,0.0722);
            float y = dot(p.rgb,weights);
            float edge = smoothstep(0.005,0.09,abs(y-dot(mean.rgb,weights)));
            float violet = min(p.r,p.b)-p.g;
            float lime = p.g-max(p.r,p.b);
            float amount = purple*smoothstep(0.01,0.12,violet)+green*smoothstep(0.01,0.12,lime);
            return vec4(mix(p.rgb,vec3(y),edge*amount),p.a);
        }
        """)

    static let noise = Correction.kernel("""
        kernel vec4 noise(__sample p, __sample nearBlur, __sample farBlur, vec3 luma, vec2 color) {
            vec3 weights = vec3(0.2126,0.7152,0.0722);
            float y = dot(p.rgb,weights);
            float dy = dot(nearBlur.rgb,weights)-y;
            float edge = smoothstep(0.002,0.1,abs(dy));
            float smoothY = dy*luma.x*(1.0-luma.y*edge)*(1.0-luma.z*sqrt(edge));
            vec3 delta = farBlur.rgb-p.rgb;
            vec3 chroma = delta-dot(delta,weights);
            float chromaEdge = smoothstep(0.005,0.18,length(chroma));
            return vec4(p.rgb+smoothY+chroma*color.x*(1.0-color.y*chromaEdge),p.a);
        }
        """)

    static let sharpen = Correction.kernel("""
        kernel vec4 sharpen(__sample p, __sample radius, __sample fine, __sample mid,
                            __sample broad, vec3 mainGain, vec3 bands) {
            vec3 weights = vec3(0.2126,0.7152,0.0722);
            float high = dot(p.rgb-radius.rgb,weights);
            float small = dot(p.rgb-fine.rgb,weights);
            float mask = mix(1.0,smoothstep(0.005,0.08,abs(high)),mainGain.z);
            float boost = mainGain.x*mask*(high+mainGain.y*small);
            vec3 detail = vec3(small,dot(fine.rgb-mid.rgb,weights),dot(mid.rgb-broad.rgb,weights));
            return vec4(p.rgb+clamp(boost+dot(detail,bands),-0.25,0.25),p.a);
        }
        """)
}

extension CIImage {
    // Reference pixels are measured before the crop, at a 1920 px long edge.
    private func detailBlur(_ radius: Double) -> CIImage {
        let sigma = radius * max(extent.width, extent.height) / 1920
        return blurred(sigma: sigma)
    }

    func correctLens(_ v: [Adjustment: Double]) -> CIImage {
        guard Adjustment.lens.contains(where: { v[$0] != nil && $0 != .lensProfile }) else { return self }
        let diagonal = hypot(extent.width, extent.height)
        let frame = CIVector(x: extent.midX, y: extent.midY, z: 4 / (diagonal*diagonal))
        let k = -(v[.distortion] ?? 0) * 0.002
        let shift = (v[.aberration] ?? 0) * 0.00004
        func warped(_ offset: Double) -> CIImage {
            // Channel offsets must share the same zoom to retain a differential at the corners.
            let factor = k + offset
            let padding = ceil(diagonal * (abs(k) + abs(offset)) / 2) + 2
            return Optics.radial.apply(extent: extent, roiCallback: { _, rect in
                rect.insetBy(dx: -padding, dy: -padding)
            }, image: clampedToExtent(), arguments: [frame, factor, 1 + max(k, 0)])!
        }
        var image = k == 0 ? self : warped(0)
        if shift != 0 {
            image = Optics.channels.apply(extent: extent, arguments: [image, warped(shift), warped(-shift)])!
        }
        if let gain = v[.falloff] {
            image = Optics.illumination.apply(extent: extent, arguments: [image, frame, gain / 50])!
        }
        if v[.purpleFringe] != nil || v[.greenFringe] != nil {
            image = Optics.fringe.apply(extent: extent, arguments: [image, image.detailBlur(2),
                (v[.purpleFringe] ?? 0)/100, (v[.greenFringe] ?? 0)/100])!
        }
        return image
    }

    func reduceNoise(_ v: [Adjustment: Double]) -> CIImage {
        guard v[.lumaNoise] != nil || v[.colorNoise] != nil else { return self }
        let luma = CIVector(x: v.fraction(.lumaNoise), y: v.fraction(.lumaDetail), z: v.fraction(.lumaContrast))
        let color = CIVector(x: v.fraction(.colorNoise), y: v.fraction(.colorDetail))
        return Optics.noise.apply(extent: extent, arguments: [self, luma.x > 0 ? detailBlur(1) : self,
            color.x > 0 ? detailBlur(0.8 + 3*v.fraction(.smoothness)) : self, luma, color])!
    }

    func sharpen(_ v: [Adjustment: Double]) -> CIImage {
        let main = CIVector(x: v.fraction(.sharpAmount), y: v.fraction(.sharpDetail), z: v.fraction(.sharpMask))
        let bands = CIVector(x: v.fraction(.fineDetail), y: v.fraction(.mediumDetail), z: v.fraction(.largeDetail))
        guard main.x != 0 || bands.x != 0 || bands.y != 0 || bands.z != 0 else { return self }
        let fine = bands.x != 0 || bands.y != 0 || (main.x > 0 && main.y != 0) ? detailBlur(0.8) : self
        let mid = bands.y != 0 || bands.z != 0 ? detailBlur(2.5) : self
        return Optics.sharpen.apply(extent: extent, arguments: [self,
            main.x > 0 ? detailBlur(v.value(.sharpRadius)) : self,
            fine, mid, bands.z != 0 ? detailBlur(8) : self, main, bands])!
    }
}
