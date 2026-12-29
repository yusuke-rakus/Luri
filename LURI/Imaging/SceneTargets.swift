import CoreImage
import Vision

enum SceneTarget: String, CaseIterable {
    case green = "緑", sky = "空", cloud = "雲", water = "水面", depth = "奥行き"
    case person = "人物", skin = "肌", face = "顔", eyes = "目", whites = "白目", teeth = "歯"

    func needed(for values: [Adjustment: Double]) -> Bool {
        switch self {
        case .green: return values.hasChanges(.foliage, .foliageHue)
        case .sky: return values.hasChanges(.skyBoost)
        case .cloud: return values.hasChanges(.skyBoost, .clouds)
        case .water: return values.hasChanges(.water)
        case .depth:
            return values.hasChanges(.distant, .nearLight, .nearWarm, .farLight, .farWarm)
                || (values.hasChanges(.fog, .mist) && values.fraction(.airDepth) > 0)
        case .skin: return values.hasChanges(.skinSmooth, .skinLight, .skinRed, .skinWarm, .shine)
        case .face: return values.hasChanges(.faceLight)
        case .eyes: return values.hasChanges(.eyeClarity)
        case .whites: return values.hasChanges(.sclera)
        case .teeth: return values.hasChanges(.teeth)
        case .person: return values.hasChanges(.backgroundBlur)
        }
    }
}

extension AdjustmentLayer {
    var needsAnalysis: Bool {
        isActive && (style.masks.contains { $0.kind.needsAnalysis }
            || (!Adjustment.sceneControls.isDisjoint(with: values.keys)
                && SceneTarget.allCases.contains { $0.needed(for: values) }))
    }
}

extension RegionAnalysis {
    // Separate lock from the Vision maps used by layer masks. Cache misses as empty images, too.
    func target(_ kind: SceneTarget, in bounds: CGRect) -> CIImage? {
        let result = targets.withLock { cache in
            if cache[kind] == nil { identify(kind, into: &cache) }
            return cache[kind]
        }
        guard let result, !result.extent.isEmpty else { return nil }
        return result.scaledMask(to: bounds)
    }

    private func identify(_ kind: SceneTarget, into cache: inout [SceneTarget: CIImage]) {
        let bounds = original.extent
        let renderer = MaskRenderer(source: original, regions: self)
        func save(_ key: SceneTarget, _ mask: CIImage) {
            let maximum = mask.applyingFilter("CIAreaMaximum", parameters: [kCIInputExtentKey: CIVector(cgRect: bounds)])
            var peak = [Float](repeating: 0, count: 4)
            Imaging.context.render(maximum, toBitmap: &peak, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                                   format: .RGBAf, colorSpace: Imaging.linear)
            cache[key] = peak[0] > 0.05 ? mask : CIImage.empty()
        }
        switch kind {
        case .face: save(kind, map(.face, in: bounds))
        case .person, .skin:
            // Segmentation alone can label a featureless warm field as a person.
            if cache[.face] == nil { save(.face, map(.face, in: bounds)) }
            let face = cache[.face]!
            let black = CIImage(color: .black).cropped(to: bounds)
            if cache[.person] == nil {
                if !face.extent.isEmpty || detectsHuman() {
                    save(.person, map(.person, in: bounds))
                } else {
                    cache[.person] = CIImage.empty()
                }
            }
            if kind == .skin {
                let person = cache[.person]!
                save(.skin, Self.skin.apply(extent: bounds, arguments: [
                    original, person.extent.isEmpty ? black : person, face.extent.isEmpty ? black : face])!)
            }
        case .depth: cache[kind] = renderer.scene(depth: true)
        case .green, .water, .sky, .cloud:
            let sky = renderer.scene(depth: false)
            save(.sky, sky)
            let subject = map(.subject, in: bounds)
            for (index, key) in [SceneTarget.green, .cloud, .water].enumerated() {
                save(key, Self.land.apply(extent: bounds, arguments: [
                    original, sky, subject, bounds.height, index])!)
            }
        case .eyes, .whites, .teeth:
            let request = VNDetectFaceLandmarksRequest()
            let handler = VNImageRequestHandler(ciImage: original)
            do { try handler.perform([request]) } catch {
                for key in [SceneTarget.eyes, .whites, .teeth] { cache[key] = CIImage.empty() }
                return
            }
            let faces = (request.results ?? []).compactMap(\.landmarks)
            let eyes = faces.flatMap { [$0.leftEye, $0.rightEye].compactMap { $0 } }
            let eyeMask = polygons(eyes)
            let mouth = polygons(faces.compactMap(\.innerLips))
            save(.eyes, eyeMask)
            save(.whites, Self.pale.apply(extent: bounds, arguments: [original, eyeMask])!)
            save(.teeth, Self.pale.apply(extent: bounds, arguments: [original, mouth])!)
        }
    }

    private func detectsHuman() -> Bool {
        let request = VNDetectHumanRectanglesRequest()
        do {
            try VNImageRequestHandler(ciImage: original).perform([request])
            return request.results?.contains { $0.confidence >= 0.5 } == true
        } catch { return false }
    }

    private func polygons(_ shapes: [VNFaceLandmarkRegion2D]) -> CIImage {
        let bounds = original.extent
        let width = Int(ceil(bounds.width)), height = Int(ceil(bounds.height))
        guard let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                  bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)
        else { return CIImage(color: .black).cropped(to: bounds) }
        ctx.setFillColor(gray: 1, alpha: 1)
        for shape in shapes where shape.pointCount >= 3 {
            ctx.addLines(between: shape.pointsInImage(imageSize: bounds.size))
            ctx.closePath()
            ctx.fillPath()
        }
        guard let image = ctx.makeImage() else { return CIImage(color: .black).cropped(to: bounds) }
        return CIImage(cgImage: image, options: [.colorSpace: NSNull()]).cropped(to: bounds)
    }

    private static let pale = Correction.kernel("""
        kernel vec4 paleArea(__sample p, __sample area) {
            float low = min(p.r,min(p.g,p.b));
            float high = max(p.r,max(p.g,p.b));
            float pale = smoothstep(0.08,0.32,low)*smoothstep(0.38,0.76,low/max(0.001,high));
            return vec4(vec3(pale*area.r),1.0);
        }
        """)

    private static let land = Correction.kernel("""
        kernel vec4 landscapeArea(__sample p, __sample sky, __sample subject, float height, float mode) {
            float green = smoothstep(0.01,0.09,p.g-max(p.r,p.b));
            float low = min(p.r,min(p.g,p.b));
            float spread = max(p.r,max(p.g,p.b))-low;
            float cloud = sky.r*smoothstep(0.38,0.72,low)*(1.0-smoothstep(0.06,0.26,spread));
            float water = smoothstep(0.02,0.14,min(p.b,p.g)-p.r)*smoothstep(-0.08,0.02,p.b-p.g);
            water *= (1.0-smoothstep(0.28,0.55,destCoord().y/height))*(1.0-subject.r);
            return vec4(vec3(mode<0.5 ? green : (mode<1.5 ? cloud : water)),1.0);
        }
        """)
}

extension Frame {
    package var analysisID: ObjectIdentifier { ObjectIdentifier(regions) }

    @concurrent package func missingTargets(portrait: Bool) async -> [String] {
        let keys: [SceneTarget] = portrait ? [.person, .skin, .face, .eyes, .whites, .teeth] : [.green, .sky, .cloud, .water]
        return keys.filter { !Task.isCancelled && regions.target($0, in: regions.original.extent) == nil }.map(\.rawValue)
    }
}
