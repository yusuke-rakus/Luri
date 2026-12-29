import Testing
import CoreImage
@testable import LURICore

func patch(_ level: CGFloat) -> CIImage {
    CIImage(color: CIColor(red: level, green: level * 0.9, blue: level * 0.8, colorSpace: Imaging.linear)!)
        .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
}

func pixels(_ image: CIImage, x: Int, y: Int, count: Int = 1) -> [Float] {
    var data = [Float](repeating: 0, count: count * 4)
    Imaging.context.render(image, toBitmap: &data, rowBytes: count * 16,
                           bounds: CGRect(x: x, y: y, width: count, height: 1),
                           format: .RGBAf, colorSpace: Imaging.linear)
    return data
}

func sample(_ image: CIImage, _ x: Int = 4, _ y: Int = 4) -> [Float] {
    pixels(image, x: x, y: y)
}

@Test func sequentialRendering() {
    let input = patch(0.4)
    var pipeline = DevelopPipeline(input)
    let ev = AdjustmentLayer(values: [.exposure: 1])
    let contrast = AdjustmentLayer(values: [.contrast: 100])
    let first = sample(pipeline.render([ev, contrast]))[0]
    let second = sample(pipeline.render([contrast, ev]))[0]
    #expect(abs(first - 1.42) < 0.005)
    #expect(abs(second - 1.24) < 0.005)
    #expect(abs(sample(pipeline.render([ev, contrast, AdjustmentLayer(values: [.exposure: -1])]))[0] - 0.71) < 0.005)
    var muted = ev
    muted.enabled = false
    #expect(sample(pipeline.render([muted, AdjustmentLayer()])) == sample(input))
    #expect(sample(pipeline.render([])) == sample(input))
}

@Test func controlsAffectPixels() {
    // Spatial and dependent controls use dedicated fixtures, including CreativeTests.
    let separate = MixerBand.allCases.flatMap(\.keys) + Adjustment.regions + [.texture, .structure, .clarity, .softness]
    for key in Adjustment.allCases where !separate.contains(key) && !Adjustment.finishing.contains(key)
        && !Adjustment.opticsAndDetail.contains(key) && !Adjustment.creative.contains(key) && !Adjustment.sceneControls.contains(key) {
        let input = patch(key == .blacks || key == .shadows ? 0.055 : 0.8)
        var pipeline = DevelopPipeline(input)
        let result = sample(pipeline.render([AdjustmentLayer(values: [key: key == .exposure ? 1 : 50])]))
        let before = sample(input)
        #expect(result != before, "unchanged \(key)")
        #expect(result.allSatisfy { $0.isFinite })
        if key == .temperature { #expect(result[0] / result[2] > before[0] / before[2]) }
        if key == .tint { #expect(result[0] / result[1] > before[0] / before[1]) }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LURI_TEST_ARW"] != nil))
func realWhiteBalance() throws {
    let path = try #require(ProcessInfo.processInfo.environment["LURI_TEST_ARW"])
    let raw = try Imaging.decode(URL(fileURLWithPath: path), rawScale: 0.25)
    let baseline = try #require(raw.metadata.baseline)
    #expect(Adjustment.temperature.limits(raw: true).contains(baseline.temperature))
    print("RAW initial K=\(baseline.temperature), tint=\(baseline.tint), exposure=\(baseline.exposure), boost=\(baseline.boost), local=\(baseline.localTone)")
    let input = patch(0.36)
    var pipeline = DevelopPipeline(input, baseline: baseline)
    let warm = AdjustmentLayer(values: [.temperature: 7400, .tint: 10])
    let extra = AdjustmentLayer(values: [.tint: 5])
    let once = sample(pipeline.render([warm]))
    let twice = sample(pipeline.render([warm, extra]))
    let explicit = sample(pipeline.render([warm, AdjustmentLayer(values: [.temperature: 7400, .tint: 5])]))
    #expect(once != twice && twice == explicit)
    var disabled = warm
    disabled.enabled = false
    #expect(sample(pipeline.render([disabled, extra])) == sample(pipeline.render([extra])))
    #expect(sample(pipeline.render([])) == sample(input))
}

@Test func toneEndpoints() {
    func value(_ level: CGFloat, _ key: Adjustment) -> Float {
        var pipeline = DevelopPipeline(patch(level))
        return sample(pipeline.render([AdjustmentLayer(values: [key: 75])]))[0]
    }
    #expect(value(0, .blacks) > value(0, .shadows))
    #expect(value(0.16, .shadows) > value(0.16, .blacks))
    #expect(value(0.5, .highlights) > value(0.5, .whites))
    #expect(value(1, .whites) > 1)
}

@Test func inactiveLayersDoNotTriggerRendering() {
    var layer = AdjustmentLayer(values: [.faceLight: 40])
    layer.style.opacity = 0
    let state = Development(initialKelvin: nil, layers: [layer])
    #expect(!state.adjusted)
    #expect(state.hasSameRendering(as: Development(initialKelvin: nil, layers: [])))
    #expect(!layer.needsAnalysis)
    #expect(state.requiredPipelineVersion == 7)
    layer.style.opacity = 1
    #expect(layer.needsAnalysis)
    layer.enabled = false
    #expect(!layer.needsAnalysis)
}

@Test func thumbnailAnalysisRequirements() {
    var layer = AdjustmentLayer(values: [.golden: 40, .rays: 30, .fog: 10, .airDepth: 0])
    #expect(!layer.needsAnalysis)
    layer.values[.airDepth] = nil
    #expect(layer.needsAnalysis)
    layer.values = [.splitDepth: 20, .boundary: 10]
    #expect(!layer.needsAnalysis)
    layer.style.masks = [LayerMask(.subject)]
    #expect(layer.needsAnalysis)
}

@Test func cachedCurveAndCropMatchFreshRendering() {
    let input = patch(0.4)
    var pipeline = DevelopPipeline(input)
    let crop = CropRect(source: input.extent.size, rect: CGRect(x: 0, y: 0, width: 8, height: 8))
    var layer = AdjustmentLayer(values: [.exposure: 0.1], curves: [.red: [CurvePoint(50, 60)]])
    let first = pipeline.render([layer])
    let cropped = pipeline.render([layer], crop: crop)
    #expect(first === cropped)
    func compare(_ layer: AdjustmentLayer) {
        var fresh = DevelopPipeline(input)
        let cached = sample(pipeline.render([layer], crop: crop))
        #expect(cached == sample(fresh.render([layer], crop: crop)))
    }
    layer.values[.exposure] = 0.2
    compare(layer)
    layer.values[.curveLights] = 40
    compare(layer)
    layer.curves[.red] = [CurvePoint(50, 25)]
    compare(layer)
    layer.curves = [:]
    layer.values[.curveLights] = nil
    compare(layer)
}
