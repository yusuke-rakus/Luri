import CoreImage

struct MaskRenderer {
    let source: CIImage
    let regions: RegionAnalysis
    private var bounds: CGRect { source.extent }
    private var longSide: CGFloat { max(bounds.width, bounds.height) }

    private static let gradient = Correction.kernel("""
        kernel vec4 gradientMask(vec4 line, float radial) {
            vec2 v = line.zw-line.xy;
            vec2 d = destCoord()-line.xy;
            float l = max(0.000001,dot(v,v));
            float a = mix(1.0-dot(d,v)/l,1.0-length(d)/sqrt(l),radial);
            return vec4(vec3(clamp(a,0.0,1.0)),1.0);
        }
        """)

    private static let range = Correction.kernel("""
        kernel vec4 rangeMask(__sample p, vec4 limits, float color) {
            float y = dot(p.rgb,vec3(0.2126,0.7152,0.0722));
            float a = step(limits.x,y)*step(y,limits.y);
            float hi = max(p.r,max(p.g,p.b));
            float delta = hi-min(p.r,min(p.g,p.b));
            float diff = max(0.00001,delta);
            float h = hi==p.r ? (p.g-p.b)/diff : (hi==p.g ? 2.0+(p.b-p.r)/diff : 4.0+(p.r-p.g)/diff);
            float distance = abs(fract(h/6.0-limits.z+0.5)-0.5);
            float match = step(distance,limits.w)*step(0.01,delta);
            return vec4(vec3(mix(a,match,color)),1.0);
        }
        """)

    private func brush(_ mask: LayerMask) -> CIImage {
        let factor = min(1, 4096 / longSide)
        let w = max(1, Int((bounds.width * factor).rounded()))
        let h = max(1, Int((bounds.height * factor).rounded()))
        guard let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                  space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else {
            return CIImage(color: .black).cropped(to: bounds)
        }
        let points = mask.points.map { CGPoint(x: $0.x * CGFloat(w)/100, y: (100-$0.y) * CGFloat(h)/100) }
        let r = longSide * factor * mask.radius / 100
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        ctx.setLineWidth(2*r)
        ctx.setStrokeColor(gray: 1, alpha: 1)
        ctx.setFillColor(gray: 1, alpha: 1)
        ctx.fillEllipse(in: CGRect(x: points[0].x-r, y: points[0].y-r, width: 2*r, height: 2*r))
        ctx.addLines(between: points)
        ctx.strokePath()
        return CIImage(cgImage: ctx.makeImage()!, options: [.colorSpace: NSNull()])
            .transformed(by: .init(scaleX: bounds.width/CGFloat(w), y: bounds.height/CGFloat(h))).cropped(to: bounds)
    }

    private func component(_ mask: LayerMask) -> CIImage {
        switch mask.kind {
        case .brush: return brush(mask)
        case .linear, .radial:
            let p = mask.points.map { CGPoint(x: $0.x*bounds.width/100, y: (100-$0.y)*bounds.height/100) }
            let line = CIVector(x: p[0].x, y: p[0].y, z: p[1].x, w: p[1].y)
            return Self.gradient.apply(extent: bounds, arguments: [line, mask.kind == .linear ? 0 : 1])!
        case .subject, .person, .face: return regions.map(mask.kind, in: bounds)
        case .background: return regions.map(.subject, in: bounds).applyingFilter("CIColorInvert")
        case .skin:
            return RegionAnalysis.skin.apply(extent: bounds, arguments: [
                source, regions.map(.person, in: bounds), regions.map(.face, in: bounds)])!
        case .sky: return scene(depth: false)
        case .luminance, .color, .depth:
            let limits = CIVector(x: mask.lower/100, y: mask.upper/100, z: mask.hue/360, w: mask.tolerance/360)
            return Self.range.apply(extent: bounds, arguments: [
                mask.kind == .depth ? scene(depth: true) : source, limits, mask.kind == .color ? 1 : 0])!
        }
    }

    func scene(depth: Bool) -> CIImage {
        let mean = depth ? source.clampedToExtent().applyingGaussianBlur(sigma: longSide/200) : source
        return RegionAnalysis.scene.apply(extent: bounds, arguments: [
            source, regions.map(.subject, in: bounds), mean, bounds.height, depth ? 1 : 0])!
    }

    func coverage(_ masks: [LayerMask]) -> CIImage {
        let white = CIImage(color: .white).cropped(to: bounds)
        var result: CIImage?
        for mask in masks {
            var area = component(mask)
            if mask.inverted { area = area.applyingFilter("CIColorInvert") }
            if mask.blur > 0 {
                area = area.blurred(sigma: mask.blur*longSide/100)
            }
            switch mask.operation {
            case .add:
                result = result.map { area.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: $0]) } ?? area
            case .subtract, .intersect:
                if mask.operation == .subtract { area = area.applyingFilter("CIColorInvert") }
                result = area.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: result ?? white])
            }
        }
        return result ?? white
    }

    func composite(_ output: CIImage, over input: CIImage, style: LayerStyle, coverage: CIImage) -> CIImage {
        if style.global { return output }
        let filter: String?
        switch style.blend {
        case .normal: filter = nil
        case .multiply: filter = "CIMultiplyBlendMode"
        case .screen: filter = "CIScreenBlendMode"
        case .overlay: filter = "CIOverlayBlendMode"
        }
        let blended = filter.map { output.applyingFilter($0, parameters: [kCIInputBackgroundImageKey: input]) } ?? output
        let area = coverage.applyingFilter("CIExposureAdjust",
            parameters: [kCIInputEVKey: log2(max(0.000001, style.opacity/100))])
        return blended.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: input, kCIInputMaskImageKey: area]).cropped(to: bounds)
    }
}

extension Frame {
    @concurrent
    package func maskPreview(_ masks: [LayerMask]) async throws -> CGImage {
        try Task.checkCancellation()
        let scale = min(1, 1200 / CGFloat(max(image.width, image.height)))
        let input = CIImage(cgImage: image).transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
        let renderer = MaskRenderer(source: input, regions: RegionAnalysis(input))
        let tint = CIImage(color: CIColor(red: 1, green: 0, blue: 0.15, alpha: 0.55))
            .cropped(to: input.extent).composited(over: input)
        let overlay = masks.isEmpty ? input : tint.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputMaskImageKey: renderer.coverage(masks), kCIInputBackgroundImageKey: input])
        try Task.checkCancellation()
        guard let result = Imaging.context.createCGImage(overlay, from: input.extent, format: .RGBA8,
                                                         colorSpace: Imaging.sRGB, deferred: false)
        else { throw ImageFailure.unreadable }
        return result
    }
}
