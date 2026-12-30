import CoreImage
import Testing
@testable import LURICore

private func field(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, size: Int = 512) -> CIImage {
    CIImage(color: CIColor(red: r, green: g, blue: b, colorSpace: Imaging.linear)!)
        .cropped(to: CGRect(x: 0, y: 0, width: size, height: size))
}

@Test func sceneLandscape() {
    for (key, input, y) in [(Adjustment.golden, patch(0.4), 4), (.foliage, field(0.1,0.5,0.2), 200),
                            (.foliageHue, field(0.1,0.5,0.2), 200), (.skyBoost, field(0.1,0.3,0.8), 420),
                            (.clouds, field(0.8,0.8,0.8), 420), (.water, field(0.1,0.3,0.8), 50)] {
        var pipeline = DevelopPipeline(input)
        let result = pipeline.render([AdjustmentLayer(values: [key: 50])])
        #expect(sample(result, 4, y) != sample(input, 4, y), "no change for \(key)")
        if key == .water || key == .skyBoost {
            #expect(sample(result, 4, 500-y) == sample(input, 4, 500-y))
        }
    }
}

@Test func scenePortrait() {
    let rect = CGRect(x: 0, y: 0, width: 256, height: 512)
    let input = field(0.75,0.625,0.5625).cropped(to: rect).composited(over: field(0.65625,0.5625,0.5))
    let regions = RegionAnalysis(input)
    let left = CIImage(color: .white).cropped(to: rect).composited(over: CIImage(color: .black).cropped(to: input.extent))
    regions.targets.withLock { maps in
        for key in [SceneTarget.skin, .face, .eyes, .whites, .teeth, .depth] { maps[key] = left }
        maps[.person] = CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 120, height: 512))
            .composited(over: CIImage(color: .black).cropped(to: input.extent))
    }
    var pipeline = DevelopPipeline(input, regions: regions)
    for key in Adjustment.portrait + [.distant] {
        let image = pipeline.render([AdjustmentLayer(values: [key: 80])])
        #expect(sample(image, 255, 50) != sample(input, 255, 50), "no change for \(key)")
        let outside = key == .backgroundBlur ? 50 : 300
        #expect(sample(image, outside, 50) == sample(input, outside, 50))
    }
}

@Test func sceneAbsent() {
    let input = field(0.5,0.2,0.1)
    let regions = RegionAnalysis(input)
    var pipeline = DevelopPipeline(input, regions: regions)
    let keys = Adjustment.portrait + [.foliage, .foliageHue, .skyBoost, .clouds, .water, .boundary, .splitDepth,
                                      .sunX, .sunY, .sunWarm, .rayLength, .rayCount, .airDepth]
    let layer = AdjustmentLayer(values: Dictionary(uniqueKeysWithValues: keys.map { ($0, 30.0) }))
    let image = pipeline.render([layer])
    for y in [20, 250, 460] { #expect(sample(image, 40, y) == sample(input, 40, y)) }
    #expect(regions.target(.person, in: input.extent) == nil)
    #expect(regions.target(.eyes, in: input.extent) == nil)
}

@Test func sceneLighting() {
    let input = field(0.3,0.2,0.1)
    var pipeline = DevelopPipeline(input)
    func render(_ values: [Adjustment: Double]) -> CIImage {
        pipeline.render([AdjustmentLayer(values: values)])
    }
    for key in [Adjustment.nearLight, .nearWarm, .farLight, .farWarm] {
        let image = render([key: 60])
        let near = key == .nearLight || key == .nearWarm
        #expect(sample(image, 40, near ? 20 : 490)[0] > 0.33)
        #expect(sample(image, 40, near ? 490 : 20) == sample(input))
    }
    let base = render([.nearLight: 80])
    for key in [Adjustment.splitDepth, .boundary] {
        #expect(sample(render([.nearLight: 80, key: 90]), 10, 290) != sample(base, 10, 290))
    }
    for key in [Adjustment.fog, .mist] {
        let air = render([key: 80, .airDepth: 100])
        #expect(sample(air, 40, 490)[2] > sample(air, 40, 20)[2])
        #expect(sample(render([key: 80, .airDepth: 0])) != sample(air))
    }
    let sun = render([.rays: 80])
    #expect(sample(sun, 256, 384)[0] > 0.8)
    for key in [Adjustment.sunX, .sunY, .sunWarm, .rayLength, .rayCount] {
        #expect(sample(render([.rays: 80, key: 41]), 370, 401) != sample(sun, 370, 401), "\(key)")
    }
}

@Test @MainActor func sceneReviewAndHistory() async throws {
    let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/test")), initialKelvin: nil)
    func parse(_ count: Double, unit: String = "本") throws -> AssistantReply {
        let entries = Adjustment.sceneControls.map { key -> [String: Any] in
            ["name": key.rawValue, "unit": key == .rayCount ? unit : key.unit(raw: false).rawValue,
             "value": key == .rayCount ? count : 30.0]
        }
        let data = try JSONSerialization.data(withJSONObject: ["kind": "edit", "changes": entries, "message": "試作"])
        return try AssistantReply.parse(String(decoding: data, as: UTF8.self), raw: false)
    }
    var agent = DevelopmentAgent(original: store.current, limit: 3)
    let reply = try parse(20)
    #expect(reply.changes.count == 32)
    #expect(try agent.evaluate(reply) == nil)
    var pipeline = DevelopPipeline(field(0.2,0.3,0.5))
    let image = pipeline.render(agent.preview.layers)
    let request = try await AssistantRequest.make(image: image, state: agent.preview, histogram: nil, instruction: "調整", agent: agent)
    for key in Adjustment.sceneControls { #expect(request.text.contains(key.rawValue)) }
    let revised = try parse(18)
    #expect(try agent.evaluate(revised) == nil)
    let result = try #require(try agent.evaluate(.init(kind: .accept, message: "試作を確認済み", changes: [:])))
    #expect(throws: AssistantFailure.self) { try parse(65) }
    #expect(throws: AssistantFailure.self) { try parse(3.5) }
    #expect(throws: AssistantFailure.self) { try parse(20, unit: "%") }
    #expect(!store.current.adjusted)
    #expect(store.apply(.addAI(result.changes)))
    let id = store.selected
    store.beginDrag()
    #expect(store.apply(.set(id, .rayCount, 13, .count)))
    #expect(store.apply(.set(id, .rayCount, 16, .count)))
    store.finishDrag()
    store.undo()
    #expect(store.current.layers.last?.values == revised.changes)
    store.redo()
    #expect(store.current.layers.last?.values[.rayCount] == 16)
    #expect(store.apply(.reset(id, .rayCount)))
    #expect(store.current.value(.rayCount, at: store.index) == 12)
}

@Test func sceneRestoreAndOutput() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    for suffix in ["jpg", "heic"] {
        let url = folder.appending(path: "original." + suffix)
        try makeFixture(url, type: suffix == "jpg" ? .jpeg : .heic)
        let photo = Photo(url), original = try Data(contentsOf: url)
        let frame = try Imaging.decode(url)
        let directory = folder.appending(path: "settings")
        let json = directory.appending(path: try Original(photo).id + ".json")
        let crop = CropRect(source: frame.metadata.size, rect: CGRect(x: 10, y: 30, width: 80, height: 180))
        let renderer = PreviewRenderer(frame)
        var state = Development(initialKelvin: nil, layers: [AdjustmentLayer(values: [.exposure: -1, .offsetX: 5])], crop: crop)
        let before = try await renderer.render(state)
        try await EditRepository(directory: directory).save(photo, state: state, baseline: nil)
        #expect(try String(contentsOf: json, encoding: .utf8).contains("\"pipelineVersion\":6"))
        let legacy = try #require(try await EditRepository(directory: directory).load(photo))
        #expect(sample(try await renderer.render(legacy), 50, 90) == sample(before, 50, 90))
        var layer = AdjustmentLayer(values: [.rays: 85, .sunY: 50, .fog: 30, .airDepth: 0])
        var brush = LayerMask(.brush)
        brush.radius = 12
        layer.style.masks = [brush]
        layer.style.opacity = 75
        state.layers.append(layer)
        let all = Adjustment.allCases.filter { $0 != .lensProfile }
        #expect(all.count == 159)
        let settings = Dictionary(uniqueKeysWithValues: all.map { key in
            let range = key.limits(raw: false)
            return (key, max(range.lowerBound, min(2.0, range.upperBound)))
        })
        state.layers.append(AdjustmentLayer(enabled: false, values: settings, style: layer.style))
        try await EditRepository(directory: directory).save(photo, state: state, baseline: nil)
        let data = try String(contentsOf: json, encoding: .utf8)
        #expect(data.contains("\"pipelineVersion\":7"))
        let restored = try #require(try await EditRepository(directory: directory).load(photo))
        #expect(restored.layers == state.layers)
        var combined = restored
        combined.layers[2].enabled = true
        let allCategories = try await renderer.render(combined)
        #expect(sample(allCategories, 52, 90).allSatisfy { $0.isFinite })
        let preview = try await renderer.render(restored)
        #expect(sample(preview, 55, 90)[2] > 0.4)
        #expect(sample(preview, 55, 40) == sample(before, 55, 40))
        #expect(try Histogram(preview, quick: false).blue != Histogram(before, quick: false).blue)
        let thumb = CIImage(cgImage: try await Thumbnails().image(photo, edge: 90, edits: restored))
        let output = folder.appending(path: suffix + "-result.jpg")
        try await JPEGExport(photo: photo, state: restored, destination: output, quality: 100).write()
        let jpeg = CIImage(cgImage: try Imaging.decode(output).image)
        for y in [40, 90, 160] {
            let expected = sample(preview, 54, y)[2]
            #expect(abs(sample(jpeg, 54, y)[2]-expected) < 0.05)
            #expect(abs(sample(thumb, 27, y/2)[2]-expected) < 0.05)
        }
        try data.replacingOccurrences(of: "\"pipelineVersion\":7", with: "\"pipelineVersion\":6")
            .write(to: json, atomically: true, encoding: .utf8)
        await #expect(throws: EditFileError.self) { try await EditRepository(directory: directory).load(photo) }
        #expect(try Data(contentsOf: url) == original)
    }
}

@Test func sceneScale() {
    let large = field(0.25, 0.375, 0.625, size: 3840)
    let regions = RegionAnalysis(large)
    var full = DevelopPipeline(large, regions: regions)
    var drag = DevelopPipeline(large.transformed(by: .init(scaleX: 0.5, y: 0.5)), regions: regions)
    let layers = [AdjustmentLayer(values: [.skyBoost: 25, .farLight: -30, .fog: 25, .rays: 60, .rayCount: 9])]
    let a = full.render(layers), b = drag.render(layers)
    for (x, y) in [(1400, 1480), (650, 1200), (930, 460)] {
        #expect(abs(sample(a, 2*x, 2*y)[0] - sample(b, x, y)[0]) < 0.01)
    }
}
