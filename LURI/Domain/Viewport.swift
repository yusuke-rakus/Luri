import Foundation

// Both image and viewport sizes are in pixels. Origin is at the bottom left like Core Image.
package struct Viewport: Equatable {
    package private(set) var zoom: CGFloat?
    package private(set) var focus = CGPoint(x: 0.5, y: 0.5)

    package init() {}

    package func scale(_ image: CGSize, in view: CGSize) -> CGFloat {
        zoom ?? min(view.width / image.width, view.height / image.height)
    }

    package func interpolated(to target: Self, progress: CGFloat, image: CGSize, view: CGSize) -> Self {
        let amount = min(1, max(0, progress))
        if amount == 0 { return self }
        if amount == 1 { return target }
        let startScale = scale(image, in: view)
        let endScale = target.scale(image, in: view)
        var result = Self()
        result.zoom = startScale + (endScale - startScale) * amount
        result.focus = CGPoint(x: focus.x + (target.focus.x - focus.x) * amount,
                               y: focus.y + (target.focus.y - focus.y) * amount)
        return result
    }

    private func rawRect(_ image: CGSize, in view: CGSize) -> CGRect {
        let factor = scale(image, in: view)
        func offset(_ length: CGFloat, _ space: CGFloat, _ center: CGFloat) -> CGFloat {
            if length <= space { return (space - length) / 2 }
            return max(space - length, min(0, space / 2 - center * length))
        }
        let width = image.width * factor, height = image.height * factor
        return CGRect(x: offset(width, view.width, focus.x), y: offset(height, view.height, focus.y),
                      width: width, height: height)
    }

    package func rect(_ image: CGSize, in view: CGSize) -> CGRect {
        let raw = rawRect(image, in: view)
        let factor = scale(image, in: view)
        func snap(_ value: CGFloat, _ length: CGFloat, _ space: CGFloat) -> CGFloat {
            if length <= space && factor < 1 { return value }
            return value.rounded()
        }
        return CGRect(x: snap(raw.minX, raw.width, view.width),
                      y: snap(raw.minY, raw.height, view.height),
                      width: raw.width, height: raw.height)
    }

    package mutating func magnify(to value: CGFloat, at point: CGPoint, image: CGSize, view: CGSize) {
        let old = rawRect(image, in: view)
        guard old.width > 0, old.height > 0 else { return }
        let factor = min(16, max(0.01, value))
        zoom = factor
        focus = CGPoint(x: (point.x - old.minX) / old.width + (view.width / 2 - point.x) / (image.width * factor),
                        y: (point.y - old.minY) / old.height + (view.height / 2 - point.y) / (image.height * factor))
        pan(.zero, image: image, view: view)
    }

    package mutating func pan(_ delta: CGSize, image: CGSize, view: CGSize) {
        let frame = rawRect(image, in: view)
        guard frame.width > 0, frame.height > 0 else { return }
        func center(_ start: CGFloat, _ length: CGFloat, _ space: CGFloat, _ shift: CGFloat) -> CGFloat {
            guard length > space else { return 0.5 }
            return (space / 2 - min(0, max(space - length, start + shift))) / length
        }
        focus = CGPoint(x: center(frame.minX, frame.width, view.width, delta.width),
                        y: center(frame.minY, frame.height, view.height, delta.height))
    }
}
