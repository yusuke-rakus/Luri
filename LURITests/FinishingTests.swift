import CoreImage
import Foundation
import Testing
@testable import LURICore

private func gray(_ level: CGFloat, width: Int = 1920) -> CIImage {
    CIImage(color: CIColor(red: level, green: level, blue: level, colorSpace: Imaging.linear)!)
        .cropped(to: CGRect(x: 0, y: 0, width: width, height: width / 2))
}

@Test func finishingCropAndShape() {
    let crop = CropRect(source: CGSize(width: 1920, height: 960), rect: CGRect(x: 920, y: 40, width: 800, height: 400))
    let values: [Adjustment: Double] = [.vignetteAmount: -100, .vignetteX: 25, .vignetteY: 25]
    let layers = [AdjustmentLayer(values: values)]
    var pipeline = DevelopPipeline(gray(0.5))
    let before = pipeline.render(layers)
    let after = pipeline.render(layers, crop: crop).applyingCrop(crop)
    #expect(pixels(before, x: 1120, y: 820)[0] < 0.49)
    #expect(abs(pixels(after, x: 200, y: 300)[0] - 0.5) < 0.001)
    #expect(pixels(after, x: 200, y: 100)[0] < 0.2)
    let reduced = gray(0.5, width: 960).finish(values, crop: crop).applyingCrop(crop)
    for x in stride(from: 0, to: 800, by: 20) {
        #expect(abs(pixels(after, x: x, y: 300)[0] - pixels(reduced, x: x/2, y: 150)[0]) < 0.005)
    }
    func intensity(_ key: Adjustment, _ value: Double) -> Float {
        pixels(gray(1).finish([.vignetteAmount: -100, key: value], crop: nil), x: 1500, y: 720)[0]
    }
    for key in [Adjustment.vignetteMidpoint, .vignetteFeather, .vignetteRoundness, .vignetteProtection] {
        #expect(abs(intensity(key, 0) - intensity(key, 100)) > 0.01, "\(key)")
    }
}

@Test func finishingFilm() {
    let settings: [Adjustment: Double] = [.grain: 90, .grainSize: 65, .roughness: 80]
    let image = gray(0.4)
    let row = pixels(image.finish(settings, crop: nil), x: 0, y: 120, count: 512)
    #expect(row == pixels(gray(0.4).finish(settings, crop: nil), x: 0, y: 120, count: 512))
    #expect(Set(row).count > 50)
    for key in [Adjustment.grainSize, .roughness, .grain] {
        var changed = settings
        changed[key] = 0
        #expect(row != pixels(image.finish(changed, crop: nil), x: 0, y: 120, count: 512))
    }
    let large = pixels(gray(0.4, width: 5760).finish(settings, crop: nil), x: 1, y: 361, count: 1536)
    let errors = (0..<512).map { abs(row[4*$0] - large[12*$0]) }
    #expect(errors.max()! < 0.002)
    #expect(sample(gray(0).finish([.fade: 100], crop: nil))[0] > 0.05)
    for scale in [1, 2] {
        let input = gray(1, width: 1920*scale).cropped(to: CGRect(x: 0, y: 0, width: 500*scale, height: 960*scale))
            .composited(over: gray(0, width: 1920*scale))
        let red = pixels(input.finish([.halation: 100], crop: nil), x: 504*scale, y: 200)
        let white = pixels(input.finish([.bloom: 100], crop: nil), x: 520*scale, y: 200)
        #expect(red[0] > 0.05 && red[0] > 4*red[1])
        #expect(white[0] > 0.02 && abs(white[2]-white[0]) < 0.001)
    }
}

@Test @MainActor func finishingReviewAndWheel() async throws {
    let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/test")), initialKelvin: nil)
    let initial = store.current
    var agent = DevelopmentAgent(original: initial, limit: 3)
    func parse(_ center: String) throws -> AssistantReply {
        try AssistantReply.parse("""
            {"kind":"edit","message":"フィルム","changes":[
                {"name":"グレーディング・シャドウ・色相","value":240,"unit":"°"},
                {"name":"グレーディング・シャドウ・彩度","value":40,"unit":""},
                {"name":"ビネット・適用量","value":-30,"unit":""},
                {"name":"ビネット・中心X","value":\(center),"unit":"%"},
                {"name":"フィルム・粒子量","value":25,"unit":""}]}
            """, raw: false)
    }
    for invalid in ["-1","0.5","101","true"] {
        #expect(throws: AssistantFailure.self) { try parse(invalid) }
    }
    #expect(!store.apply(.addAI([.shadowHue: 360, .grain: 10])))
    #expect(!store.apply(.wheel(store.selected, .mid, hue: 15, saturation: 101)))
    #expect(store.current == initial && !store.canUndo)
    let proposal = try parse("0")
    #expect(try agent.evaluate(proposal) == nil)
    let trial = agent.preview
    var pipeline = DevelopPipeline(gray(0.07, width: 128))
    let request = try await AssistantRequest.make(image: pipeline.render(trial.layers), state: trial,
                                                  histogram: nil, instruction: "映画風", agent: agent)
    let payload = try #require(JSONSerialization.jsonObject(with: Data(request.text.utf8)) as? [String: Any])
    let layers = try #require(payload["layers"] as? [[String: Double]])
    #expect(layers.last?["ビネット・中心X"] == 0)
    let specs = try #require(payload["parameters"] as? [[String: Any]])
    #expect(specs.first { $0["name"] as? String == "ビネット・中心X" }?["default"] as? Int == 50)
    #expect(try agent.evaluate(parse("35")) == nil)
    let final = try #require(try agent.evaluate(.init(kind: .accept, message: "試作を確認済み", changes: [:])))
    #expect(store.apply(.addAI(final.changes)))
    let id = store.selected
    #expect(store.current.value(.vignetteX, at: store.index) == 35)
    store.beginDrag()
    for h in 215...220 { store.apply(.wheel(id, .shadow, hue: Double(h), saturation: 55)) }
    store.finishDrag()
    store.undo()
    #expect(store.current.layers.last?.values == final.changes)
    store.redo()
    #expect(store.current.layers.last?.values[.shadowHue] == 220)
    #expect(store.current.layers.last?.values[.shadowSaturation] == 55)
    store.apply(.set(id, .vignetteX, 0, .percent))
    #expect(store.current.value(.vignetteX, at: store.index) == 0)
    store.apply(.reset(id, .vignetteX))
    #expect(store.current.value(.vignetteX, at: store.index) == 50)
    store.apply(.toggle(id))
    #expect(store.current.hasSameRendering(as: initial))
}

@Test func finishingRoundTrip() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    for suffix in ["jpg", "heic"] {
        let file = dir.appending(path: "source." + suffix)
        try makeFixture(file, type: suffix == "jpg" ? .jpeg : .heic)
        let original = try Data(contentsOf: file)
        let photo = Photo(file)
        let frame = try Imaging.decode(file)
        let renderer = PreviewRenderer(frame)
        let folder = dir.appending(path: "settings")
        let repo = EditRepository(directory: folder)
        let crop = CropRect(source: frame.metadata.size, rect: CGRect(x: 10, y: 40, width: 80, height: 120))
        var state = Development(initialKelvin: nil, layers: [AdjustmentLayer(values: [.gamma: 20])], crop: crop)
        try await repo.save(photo, state: state, baseline: nil)
        let old = try #require(try await EditRepository(directory: folder).load(photo))
        let legacy = try await renderer.render(old)
        #expect(sample(legacy)[0] > 0.95)
        let values: [Adjustment: Double] = [.globalToneHue: 220, .globalToneSaturation: 40, .vignetteAmount: -90,
                                           .vignetteFeather: 0, .grain: 10, .fade: 30, .roughness: 0]
        state.layers.append(AdjustmentLayer(source: .ai, values: values))
        try await repo.save(photo, state: state, baseline: nil)
        let restored = try #require(try await EditRepository(directory: folder).load(photo, thumbnail: true))
        #expect(restored.layers == state.layers && restored.crop == crop)
        let preview = try await renderer.render(restored)
        let full = try await renderer.render(restored, includeMargins: true)
        #expect(sample(preview) == sample(full.applyingCrop(crop)))
        let histogram = try Histogram(preview, quick: false)
        #expect(histogram.count == 80*120)
        #expect(histogram.red != (try Histogram(legacy, quick: false)).red)
        let thumb = try await Thumbnails().image(photo, edge: 60, edits: restored)
        let output = dir.appending(path: suffix + "-export.jpg")
        try await JPEGExport(photo: photo, state: restored, destination: output, quality: 100).write()
        let exported = try Imaging.decode(output)
        #expect(exported.metadata.size == crop.size)
        for (x,y) in [(8,8),(40,60)] {
            let expected = pixels(preview, x: x, y: y)
            #expect(x == 8 ? expected[0] < 0.4 : expected[0] > 0.75)
            let small = pixels(CIImage(cgImage: thumb), x: x/2, y: y/2)
            let jpeg = pixels(CIImage(cgImage: exported.image), x: x, y: y)
            #expect(zip(expected, small).allSatisfy { abs($0 - $1) < 0.05 })
            #expect(zip(expected, jpeg).allSatisfy { abs($0 - $1) < 0.04 })
        }
        #expect(try Data(contentsOf: file) == original)
    }
}

@Test @MainActor func finishingDragPreview() async throws {
    let bounds = CGRect(x: 0, y: 0, width: 5760, height: 960)
    let image = try #require(Imaging.context.createCGImage(gray(0.65, width: 5760), from: bounds))
    let frame = Frame(image: image, metadata: Metadata([kCGImagePropertyPixelWidth: bounds.width,
                                                        kCGImagePropertyPixelHeight: bounds.height], isRaw: false))
    let crop = CropRect(source: bounds.size, rect: CGRect(x: 900, y: 120, width: 3600, height: 600))
    let layer = AdjustmentLayer(values: [.highlightHue: 35, .highlightSaturation: 50, .grain: 60,
                                         .vignetteAmount: -75, .vignetteX: 35, .fade: 20, .bloom: 15])
    let state = Development(initialKelvin: nil, layers: [layer], crop: crop)
    let drag = DragPreview(frame).render(state).applyingCrop(crop)
    let preview = try await PreviewRenderer(frame).render(state)
    #expect(drag.extent.width == 1200 && preview.extent.width == 3600)
    let small = pixels(drag, x: 0, y: 100, count: 1200)
    let large = pixels(preview, x: 1, y: 301, count: 3599)
    for c in 0...2 {
        let errors = (0..<1200).map { abs(small[$0*4+c] - large[$0*12+c]) }
        #expect(errors.max()! < 0.01)
    }
}
