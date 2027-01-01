import SwiftUI
import LURICore

@MainActor
enum MaskCursor {
    static func cursor(for mask: LayerMask?) -> NSCursor {
        guard let mask else { return .arrow }
        return mask.kind == .brush ? brushCursors[mask.operation] ?? .crosshair : .crosshair
    }

    static let brushCursors = Dictionary(uniqueKeysWithValues: MaskOperation.allCases.map { operation in
        let image = NSImage(size: NSSize(width: 17, height: 17))
        image.lockFocus()
        let path = NSBezierPath()
        if operation == .intersect {
            path.move(to: CGPoint(x: 4, y: 4))
            path.line(to: CGPoint(x: 13, y: 13))
            path.move(to: CGPoint(x: 4, y: 13))
            path.line(to: CGPoint(x: 13, y: 4))
        } else {
            path.move(to: CGPoint(x: 3, y: 8.5))
            path.line(to: CGPoint(x: 14, y: 8.5))
            if operation == .add {
                path.move(to: CGPoint(x: 8.5, y: 3))
                path.line(to: CGPoint(x: 8.5, y: 14))
            }
        }
        NSColor.black.setStroke()
        path.lineWidth = 3
        path.stroke()
        NSColor.white.setStroke()
        path.lineWidth = 1
        path.stroke()
        image.unlockFocus()
        return (operation, NSCursor(image: image, hotSpot: CGPoint(x: 8.5, y: 8.5)))
    })
}

struct MaskGuides: View {
    let mask: LayerMask
    let pointer: CGPoint?
    let projection: MaskProjection
    let rect: CGRect

    var body: some View {
        Canvas { context, _ in
            let size = projection.size
            func project(_ p: CGPoint) -> CGPoint { projection.guide(p, in: rect) }
            func pixels(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x*size.width/100, y: p.y*size.height/100) }
            let length = max(size.width, size.height)
            func draw(_ path: Path, dashed: Bool = false) {
                let dash: [CGFloat] = dashed ? [4, 4] : []
                context.stroke(path, with: .color(.black.opacity(0.75)), style: StrokeStyle(lineWidth: 3, dash: dash))
                context.stroke(path, with: .color(.white), style: StrokeStyle(lineWidth: 1, dash: dash))
            }
            func ring(_ point: CGPoint, _ radius: CGFloat, dashed: Bool = false) {
                let circle = (0...96).map { i in
                    let angle = CGFloat(i) * .pi / 48
                    return project(CGPoint(x: point.x + radius*cos(angle), y: point.y + radius*sin(angle)))
                }
                draw(Path { $0.addLines(circle) }, dashed: dashed)
            }
            if mask.kind == .brush, let pointer {
                let radius = length * mask.radius / 100
                ring(pixels(pointer), radius)
                let inner = radius - length * mask.blur / 100
                if mask.blur > 0, inner > 0 { ring(pixels(pointer), inner, dashed: true) }
            } else if mask.kind == .linear || mask.kind == .radial {
                let points = mask.points.map(pixels)
                let a = points[0], b = points[1]
                let dx = b.x-a.x, dy = b.y-a.y
                let radius = hypot(dx, dy)
                guard radius > 0 else { return }
                draw(Path { $0.addLines(points.map(project)) })
                if mask.kind == .radial {
                    ring(a, radius)
                } else {
                    let x = -dy/radius * length*2, y = dx/radius * length*2
                    for t in [0.0, 0.5, 1.0] {
                        let p = CGPoint(x: a.x+dx*t, y: a.y+dy*t)
                        draw(Path { $0.addLines([CGPoint(x: p.x-x, y: p.y-y), CGPoint(x: p.x+x, y: p.y+y)].map(project)) },
                             dashed: t == 0.5)
                    }
                }
                for (p, r) in [(project(a), CGFloat(5)), (project(b), CGFloat(3))] {
                    draw(Path(ellipseIn: CGRect(x: p.x-r, y: p.y-r, width: 2*r, height: 2*r)))
                }
            }
        }.clipped().allowsHitTesting(false)
    }
}
