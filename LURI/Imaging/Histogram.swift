import CoreImage

package struct Histogram: Sendable {
    package let quick: Bool
    package private(set) var red = [Int](repeating: 0, count: 256)
    package private(set) var green = [Int](repeating: 0, count: 256)
    package private(set) var blue = [Int](repeating: 0, count: 256)
    package private(set) var blacks = 0
    package private(set) var whites = 0
    package let count: Int
    package let mask: CIImage

    // Read strips to bound peak memory and permit cancellation between GPU submissions.
    init(_ image: CIImage, quick: Bool) throws {
        self.quick = quick
        let bounds = image.extent.integral
        let w = Int(bounds.width), h = Int(bounds.height)
        count = w * h
        let rows = min(512, h)
        var bytes = [UInt8](repeating: 0, count: w * rows * 4)
        var labels = Data(repeating: 128, count: count)
        var r = red, g = green, b = blue
        var black = 0, white = 0
        try labels.withUnsafeMutableBytes { (out: UnsafeMutableRawBufferPointer) in
            for y in stride(from: 0, to: h, by: rows) {
                try Task.checkCancellation()
                let n = min(rows, h - y)
                let strip = CGRect(x: Int(bounds.minX), y: Int(bounds.minY) + y, width: w, height: n)
                Imaging.context.render(image, toBitmap: &bytes, rowBytes: w * 4, bounds: strip,
                                       format: .RGBA8, colorSpace: Imaging.sRGB)
                // CI coordinates start at the bottom. Bitmap rows start at the top.
                let offset = (h - y - n) * w
                bytes.withUnsafeBufferPointer { pixels in
                    for i in 0..<(w * n) {
                        let p = 4 * i
                        let rv = Int(pixels[p]), gv = Int(pixels[p + 1]), bv = Int(pixels[p + 2])
                        r[rv] += 1
                        g[gv] += 1
                        b[bv] += 1
                        if (rv | gv | bv) == 0 {
                            black += 1
                            out[offset + i] = 0
                        } else if (rv & gv & bv) == 255 {
                            white += 1
                            out[offset + i] = 255
                        }
                    }
                }
            }
        }
        red = r
        green = g
        blue = b
        blacks = black
        whites = white
        mask = CIImage(bitmapData: labels, bytesPerRow: w, size: bounds.size, format: .R8, colorSpace: nil)
    }

    /// Select the exact label before resizing so that a blended edge cannot become a warning.
    package func warning(white: Bool) -> CIImage {
        let slope: CGFloat = white ? 4 : -4
        let weight = CIVector(x: slope, y: 0, z: 0, w: white ? -3 : 1)
        return mask.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": weight, "inputGVector": weight, "inputBVector": weight
        ]).applyingFilter("CIColorClamp")
    }
}

package actor Analyzer {
    package init() {}
    package func analyze(_ image: CIImage, quick: Bool) throws -> Histogram {
        try Task.checkCancellation()
        let scale = min(1, 640 / max(image.extent.width, image.extent.height))
        let input = quick ? image.transformed(by: .init(scaleX: scale, y: scale)) : image
        return try Histogram(input, quick: quick)
    }
}
