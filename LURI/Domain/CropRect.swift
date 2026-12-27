import Foundation

/// Pixel boundaries in the oriented source, measured from the top left.
package struct CropRect: Codable, Equatable, Sendable {
    package let x, y, width, height, sourceWidth, sourceHeight: Int
    package var size: CGSize { CGSize(width: width, height: height) }
    package var source: CGSize { CGSize(width: sourceWidth, height: sourceHeight) }
    package var valid: Bool {
        sourceWidth > 0 && sourceHeight > 0 && width > 0 && height > 0 &&
        x >= 0 && y >= 0 && x <= sourceWidth - width && y <= sourceHeight - height
    }
    package var selection: CropRect? { size == source ? nil : self }

    package init(source: CGSize, rect: CGRect? = nil) {
        let r = rect ?? CGRect(origin: .zero, size: source)
        sourceWidth = Int(source.width)
        sourceHeight = Int(source.height)
        x = Int(r.origin.x.rounded())
        y = Int(r.origin.y.rounded())
        width = Int(r.size.width.rounded())
        height = Int(r.size.height.rounded())
    }

    package func fitting(_ ratio: CGFloat) -> Self {
        let w = min(CGFloat(width), CGFloat(height) * ratio).rounded()
        let h = min(CGFloat(height), CGFloat(width) / ratio).rounded()
        guard w >= 1, h >= 1 else { return self }
        return Self(source: source, rect: CGRect(x: CGFloat(x) + (CGFloat(width) - w) / 2,
            y: CGFloat(y) + (CGFloat(height) - h) / 2, width: w, height: h))
    }

    /// Keep the center and swap dimensions, scaling down only if the source is too small.
    package func swappingAxes() -> Self {
        let factor = min(1, source.width / size.height, source.height / size.width)
        let w = (size.height * factor).rounded(), h = (size.width * factor).rounded()
        guard w >= 1, h >= 1 else { return self }
        let left = min(source.width - w, max(0, CGFloat(x) + (size.width - w) / 2))
        let top = min(source.height - h, max(0, CGFloat(y) + (size.height - h) / 2))
        return Self(source: source, rect: CGRect(x: left, y: top, width: w, height: h))
    }

    /// Handle coordinates are -1, 0, 1 along each axis. The center translates.
    package func dragging(_ handle: CGPoint, by delta: CGSize, ratio: CGFloat?) -> Self {
        let dx = delta.width.rounded(), dy = delta.height.rounded()
        if handle == .zero {
            let origin = CGPoint(x: min(CGFloat(sourceWidth - width), max(0, CGFloat(x) + dx)),
                                 y: min(CGFloat(sourceHeight - height), max(0, CGFloat(y) + dy)))
            return Self(source: source, rect: CGRect(origin: origin, size: size))
        }
        guard dx * handle.x != 0 || dy * handle.y != 0 else { return self }
        let a = (1 - handle.x) / 2, b = (1 - handle.y) / 2
        let fixedX = CGFloat(x) + a * size.width, fixedY = CGFloat(y) + b * size.height
        func limit(_ anchor: CGFloat, _ fraction: CGFloat, _ total: CGFloat) -> CGFloat {
            if fraction == 1 { return anchor }
            if fraction == 0 { return total - anchor }
            return 2 * min(anchor, total - anchor)
        }
        let maxW = limit(fixedX, a, source.width), maxH = limit(fixedY, b, source.height)
        var w = min(maxW, max(1, size.width + dx * handle.x))
        var h = min(maxH, max(1, size.height + dy * handle.y))
        if let ratio {
            if handle.y == 0 || (handle.x != 0 && abs(dx) >= abs(dy)) {
                w = min(w, maxH * ratio)
                h = w / ratio
            } else {
                h = min(h, maxW / ratio)
                w = h * ratio
            }
            guard w >= 1, h >= 1 else { return self }
        }
        w = w.rounded()
        h = h.rounded()
        return Self(source: source, rect: CGRect(x: fixedX - a * w, y: fixedY - b * h, width: w, height: h))
    }
}
