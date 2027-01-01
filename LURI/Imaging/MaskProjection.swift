import CoreImage
import simd

/// The temporary rendering and pointer mapping must use exactly the same projections.
package struct MaskProjection {
    package let size: CGSize
    package let crop: CropRect
    package let preview: Development
    package let paused: Bool
    private let transforms: [simd_double3x3]

    package init(_ state: Development, size: CGSize) {
        self.size = size
        crop = state.crop ?? CropRect(source: size)
        var copy = state
        var matrices: [simd_double3x3] = []
        var skipped = false
        for (i, layer) in state.layers.enumerated() where layer.isActive {
            guard let geometry = Geometry(layer, bounds: CGRect(origin: .zero, size: size), coverage: nil) else { continue }
            if layer.style.global {
                matrices.append(geometry.transform)
            } else {
                // Mixed pixels do not have a unique source coordinate.
                for key in Adjustment.geometry { copy.layers[i].values.removeValue(forKey: key) }
                skipped = true
            }
        }
        transforms = matrices
        paused = skipped
        preview = copy
    }

    /// Input is in bottom-left viewport pixels. Stored points are top-left percentages.
    package func source(_ point: CGPoint, in rect: CGRect) -> CGPoint? {
        guard rect.contains(point) else { return nil }
        let x = CGFloat(crop.x) + (point.x-rect.minX)/rect.width * crop.size.width
        let y = CGFloat(crop.y) + (rect.maxY-point.y)/rect.height * crop.size.height
        var p = SIMD3<Double>(x, size.height-y, 1)
        for matrix in transforms.reversed() {
            p = matrix.inverse * p
            guard p.z > 0, p.x >= 0, p.y >= 0, p.x <= size.width*p.z, p.y <= size.height*p.z else { return nil }
        }
        return CGPoint(x: 100*(p.x/p.z/size.width), y: 100*(1-p.y/p.z/size.height))
    }

    /// For SwiftUI guides, both source pixels and the destination rect use top-left origins.
    package func guide(_ point: CGPoint, in rect: CGRect) -> CGPoint {
        var p = SIMD3<Double>(point.x, size.height-point.y, 1)
        for matrix in transforms { p = matrix * p }
        let x = p.x/p.z - CGFloat(crop.x)
        let y = size.height - p.y/p.z - CGFloat(crop.y)
        return CGPoint(x: rect.minX + x*rect.width/crop.size.width, y: rect.minY + y*rect.height/crop.size.height)
    }
}

extension Frame {
    /// Display-only coverage. Never passed to export, analysis or the edit repository.
    @concurrent
    package func canvasCoverage(_ masks: [LayerMask], state: Development, quick: Bool = false) async throws -> CIImage? {
        guard !masks.isEmpty else { return nil }
        try Task.checkCancellation()
        let source = CIImage(cgImage: image)
        let scale = 1920 / max(source.extent.width, source.extent.height)
        let input = quick && scale < 1
            ? source.transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
            : source
        var area = MaskRenderer(source: input, regions: regions).coverage(masks)
        for layer in state.layers where layer.isActive {
            try Task.checkCancellation()
            if let geometry = Geometry(layer, bounds: input.extent, coverage: nil) {
                area = geometry.warp(area)
            }
        }
        return area.applyingCrop(state.crop)
    }
}
