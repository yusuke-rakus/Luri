import Foundation
import Testing
import LURICore

@Test func viewportInterpolation() {
    let image = CGSize(width: 1000, height: 500)
    let view = CGSize(width: 500, height: 500)
    let start = Viewport()
    var end = start
    end.magnify(to: 1, at: CGPoint(x: 250, y: 250), image: image, view: view)

    let middle = start.interpolated(to: end, progress: 0.5, image: image, view: view)
    #expect(abs(middle.scale(image, in: view) - 0.75) < 0.0001)
    #expect(start.interpolated(to: end, progress: 0, image: image, view: view) == start)
    #expect(start.interpolated(to: end, progress: 1, image: image, view: view) == end)
}
