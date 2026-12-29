import CoreImage
import Synchronization
import Vision

/// Per-photo analysis in upright source coordinates. Never analyze a previous layer's output.
final class RegionAnalysis: Sendable {
    private let maps = Mutex<[MaskKind: CIImage]>([:])
    let original: CIImage
    let targets = Mutex<[SceneTarget: CIImage]>([:])

    init(_ image: CIImage) {
        let scale = min(1, 1024 / max(image.extent.width, image.extent.height))
        original = image.transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
    }

    func map(_ kind: MaskKind, in bounds: CGRect) -> CIImage {
        let result = maps.withLock { cache in
            if let existing = cache[kind] { return existing }
            let image = detect(kind)
            cache[kind] = image
            return image
        }
        return result.scaledMask(to: bounds)
    }

    private func detect(_ kind: MaskKind) -> CIImage {
        let bounds = original.extent
        let empty = CIImage(color: .black).cropped(to: bounds)
        let handler = VNImageRequestHandler(ciImage: original)
        do {
            switch kind {
            case .subject:
                let request = VNGenerateForegroundInstanceMaskRequest()
                try handler.perform([request])
                guard let observation = request.results?.first, !observation.allInstances.isEmpty else { return empty }
                let buffer = try observation.generateScaledMaskForImage(forInstances: observation.allInstances, from: handler)
                return scale(buffer)
            case .person:
                let request = VNGeneratePersonSegmentationRequest()
                request.qualityLevel = .balanced
                request.outputPixelFormat = kCVPixelFormatType_OneComponent8
                try handler.perform([request])
                guard let observation = request.results?.first else { return empty }
                return scale(observation.pixelBuffer)
            case .face:
                let request = VNDetectFaceRectanglesRequest()
                try handler.perform([request])
                return (request.results ?? []).reduce(empty) { image, face in
                    let rect = face.boundingBox
                    let ellipse = CIVector(x: rect.midX * bounds.width, y: rect.midY * bounds.height,
                                           z: max(1, rect.width * bounds.width / 2), w: max(1, rect.height * bounds.height / 2))
                    return Self.face.apply(extent: bounds, arguments: [image, ellipse])!
                }
            default: return empty
            }
        } catch {
            return empty
        }
    }

    private static let monochrome = Correction.kernel("""
        kernel vec4 monochromeMask(__sample p) {
            return vec4(vec3(clamp(p.r,0.0,1.0)),1.0);
        }
        """)

    private func scale(_ buffer: CVPixelBuffer) -> CIImage {
        let image = CIImage(cvPixelBuffer: buffer, options: [.colorSpace: NSNull()])
        let mask = Self.monochrome.apply(extent: image.extent, arguments: [image])!
        return mask.scaledMask(to: original.extent)
    }

    private static let face = Correction.kernel("""
        kernel vec4 faceArea(__sample p, vec4 ellipse) {
            float d = length((destCoord()-ellipse.xy)/ellipse.zw);
            return vec4(vec3(max(p.r,1.0-smoothstep(0.9,1.0,d))),1.0);
        }
        """)

    static let skin = Correction.kernel("""
        kernel vec4 skinArea(__sample p, __sample person, __sample face) {
            vec3 c = max(p.rgb,vec3(0.0));
            c /= max(0.001,c.r+c.g+c.b);
            float warm = smoothstep(0.01,0.075,c.r-c.b)*(1.0-smoothstep(0.64,0.8,c.r));
            float green = smoothstep(0.12,0.23,c.g)*(1.0-smoothstep(0.35,0.4,c.g));
            return vec4(vec3(warm*green*max(face.r,person.r)),1.0);
        }
        """)

    // Relative distance prior: elevated blue or bright neutral areas, foreground and ground plane.
    static let scene = Correction.kernel("""
        kernel vec4 sceneArea(__sample p, __sample foreground, __sample localMean, float height, float depth) {
            float y = destCoord().y/height;
            float blue = smoothstep(0.015,0.15,p.b-p.r)*smoothstep(0.0,0.07,p.b-p.g);
            float cloud = smoothstep(0.45,0.85,min(p.r,min(p.g,p.b)));
            float sky = max(blue,cloud)*smoothstep(0.28,0.62,y)*(1.0-foreground.r);
            float detail = smoothstep(0.01,0.25,length(p.rgb-localMean.rgb));
            float haze = smoothstep(0.08,0.55,min(p.r,min(p.g,p.b)));
            float plane = clamp(0.15+0.7*y+0.12*haze-0.18*detail,0.0,1.0);
            float far = mix(plane,1.0,sky)*(1.0-0.82*foreground.r);
            return vec4(vec3(mix(sky,far,depth)),1.0);
        }
        """)
}
