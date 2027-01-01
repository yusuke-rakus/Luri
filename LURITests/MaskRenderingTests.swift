import CoreImage
import Testing
@testable import LURICore

private func red(_ image: CIImage, _ x: Int, _ y: Int) -> Float {
    var pixel = [Float](repeating: 0, count: 4)
    Imaging.context.render(image, toBitmap: &pixel, rowBytes: 16,
                           bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: Imaging.linear)
    return pixel[0]
}

private func field(_ color: CIColor = .red) -> CIImage {
    CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))
}

@Test func maskShapesAndOperations() {
    let input = field()
    let renderer = MaskRenderer(source: input, regions: RegionAnalysis(input))
    var brush = LayerMask(.brush)
    brush.points = [CGPoint(x: 25, y: 25), CGPoint(x: 75, y: 25)]
    var radial = LayerMask(.radial)
    let linear = LayerMask(.linear)
    func value(_ masks: [LayerMask], _ x: Int, _ y: Int) -> Float {
        red(renderer.coverage(masks), x, y)
    }
    #expect(value([brush], 60, 75) > 0.95)
    #expect(value([brush], 60, 25) < 0.01)
    #expect(value([linear], 60, 75) > 0.98)
    #expect(value([linear], 60, 24) < 0.01)
    #expect(abs(value([radial], 125, 50)-0.5) < 0.03)
    #expect(value([brush, radial], 100, 50) > 0.97)
    radial.operation = .subtract
    #expect(abs(value([brush, radial], 100, 75)-0.5) < 0.03)
    radial.operation = .intersect
    #expect(value([brush, radial], 100, 50) < 0.01)
    radial.inverted = true
    #expect(value([radial], 10, 50) > 0.98)
    brush.blur = 5
    #expect(value([brush], 100, 60) > 0.03)
    var hue = LayerMask(.color)
    #expect(value([hue], 10, 10) < 0.01)
    hue.hue = 355
    #expect(value([hue], 10, 10) > 0.99)
    var luma = LayerMask(.luminance)
    #expect(value([luma], 10, 10) < 0.01)
    luma.lower = 20
    #expect(value([luma], 10, 10) > 0.99)
}

@Test func maskAutomaticScene() {
    let input = field(.blue)
    let renderer = MaskRenderer(source: input, regions: RegionAnalysis(input))
    let sky = renderer.coverage([LayerMask(.sky)])
    #expect(red(sky, 100, 90) > 0.9)
    #expect(red(sky, 100, 10) < 0.01)
    var depth = LayerMask(.depth)
    depth.lower = 90
    depth.upper = 100
    let far = renderer.coverage([depth])
    #expect(red(far, 100, 90) > 0.9)
    #expect(red(far, 100, 10) < 0.01)
    let subject = renderer.coverage([LayerMask(.subject)])
    let background = renderer.coverage([LayerMask(.background)])
    #expect(abs(red(subject, 50, 50)+red(background, 50, 50)-1) < 0.01)
    for kind in [MaskKind.person, .face, .skin] {
        #expect(red(renderer.coverage([LayerMask(kind)]), 50, 50) < 0.01)
    }
}

@Test func separateBrushStrokesAndEraserSurviveRoundTrip() throws {
    let input = field()
    let renderer = MaskRenderer(source: input, regions: RegionAnalysis(input))
    var line = LayerMask(.brush)
    line.points = [CGPoint(x: 20, y: 25), CGPoint(x: 80, y: 25)]
    var dot = LayerMask(.brush)
    dot.points = [CGPoint(x: 50, y: 75)]
    var eraser = LayerMask(.brush)
    eraser.operation = .subtract
    eraser.radius = 3
    eraser.points = [CGPoint(x: 50, y: 25)]
    var style = LayerStyle()
    style.masks = [line, dot, eraser]
    let restored = try JSONDecoder().decode(LayerStyle.self, from: JSONEncoder().encode(style))
    #expect(restored.valid && restored == style)
    let area = renderer.coverage(restored.masks)
    #expect(red(area, 50, 75) > 0.95)
    #expect(red(area, 100, 75) < 0.01)
    #expect(red(area, 108, 75) > 0.95)
    #expect(red(area, 130, 50) < 0.01)
    #expect(red(area, 100, 25) > 0.95)
}
