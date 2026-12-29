import CoreImage

/// Project the four corners of the full, oriented canvas. Crop coordinates stay in output space.
struct Geometry {
    let parameters: [String: CIVector]
    let style: LayerStyle
    let coverage: CIImage?

    init?(_ layer: AdjustmentLayer, bounds: CGRect, coverage: CIImage?) {
        guard Adjustment.geometry.contains(where: { layer.values.value($0) != $0.defaultValue }) else { return nil }
        style = layer.style
        self.coverage = coverage
        let angle = -layer.values.value(.rotation) * .pi / 180
        let scale = layer.values.value(.scale)/100
        let ratio = exp2(layer.values.value(.aspect)/200)
        func point(_ x: Double, _ y: Double) -> CIVector {
            // Denominator is at least 0.3 even when both perspective sliders are at their limits.
            let z = 1 + 0.0035*(x*layer.values.value(.horizontal) + y*layer.values.value(.vertical))
            let dx = x*bounds.width*scale*ratio/(2*z)
            let dy = y*bounds.height*scale/(2*z*ratio)
            return CIVector(x: bounds.midX + bounds.width*layer.values.value(.offsetX)/100 + dx*cos(angle)-dy*sin(angle),
                            y: bounds.midY - bounds.height*layer.values.value(.offsetY)/100 + dx*sin(angle)+dy*cos(angle))
        }
        parameters = ["inputTopLeft": point(-1,1), "inputTopRight": point(1,1),
                      "inputBottomLeft": point(-1,-1), "inputBottomRight": point(1,-1)]
    }

    // A lens warp can sample a clamped source beyond its extent. Explicitly test the
    // projected edges so tiled rendering and a one-pixel request agree on the margins.
    private static let clip = Correction.kernel("""
        kernel vec4 clipProjection(__sample p, vec2 a, vec2 b, vec2 c, vec2 d) {
            vec2 q = destCoord();
            vec4 dx = vec4(b.x-a.x,c.x-b.x,d.x-c.x,a.x-d.x);
            vec4 dy = vec4(b.y-a.y,c.y-b.y,d.y-c.y,a.y-d.y);
            vec4 edge = dx*(q.y-vec4(a.y,b.y,c.y,d.y))-dy*(q.x-vec4(a.x,b.x,c.x,d.x));
            float inside = step(0.0,min(min(edge.x,edge.y),min(edge.z,edge.w)));
            return vec4(p.rgb*inside,1.0);
        }
        """)

    func warp(_ image: CIImage) -> CIImage {
        let projected = image.applyingFilter("CIPerspectiveTransform", parameters: parameters)
        return Self.clip.apply(extent: image.extent, arguments: [projected,
            parameters["inputBottomLeft"]!, parameters["inputBottomRight"]!,
            parameters["inputTopRight"]!, parameters["inputTopLeft"]!])!
    }
}
