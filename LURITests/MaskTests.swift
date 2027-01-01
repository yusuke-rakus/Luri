import CoreImage
import Testing
@testable import LURICore

private func red(_ image: CIImage, _ x: Int, _ y: Int) -> Float {
    sample(image, x, y)[0]
}

private func field(_ color: CIColor = .red) -> CIImage {
    CIImage(color: color).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100))
}

@Test func maskCompositionAndProfile() {
    let input = patch(0.2)
    var pipeline = DevelopPipeline(input, alternate: patch(0.4))
    var layer = AdjustmentLayer(values: [.exposure: 1])
    layer.style.opacity = 50
    #expect(abs(sample(pipeline.render([layer]))[0]-0.3) < 0.002)
    layer.style.opacity = 0
    #expect(sample(pipeline.render([layer])) == sample(input))
    layer.style.opacity = 100
    #expect(abs(sample(pipeline.render([layer]))[0]-0.4) < 0.002)
    layer.style.masks = [LayerMask(.linear)]
    layer.values = [.lensProfile: 1]
    let output = pipeline.render([layer])
    #expect(abs(red(output, 2, 15)-0.4) < 0.002)
    #expect(abs(red(output, 2, 0)-0.2) < 0.002)
    layer.values = [.exposure: 1, .gamma: 15, .fade: 10, .falloff: 50]
    let local = pipeline.render([layer])
    layer.style.masks = []
    let global = pipeline.render([layer])
    #expect(abs(red(local, 2, 15)-red(global, 2, 15)) < 0.002)
    #expect(abs(red(local, 2, 0)-0.2) < 0.002)
}

@Test @MainActor func maskHistoryAndReview() async throws {
    let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/test")), initialKelvin: nil)
    let initial = store.current
    var agent = DevelopmentAgent(original: initial, limit: 3)
    let json = """
    {"kind":"edit","message":"空","changes":[
    {"name":"マスク","unit":"","value":{"kind":"空","operation":"追加","inverted":false,"blur":1,"arguments":[]}},
    {"name":"マスク","unit":"","value":{"kind":"人物","operation":"減算","inverted":false,"blur":0,"arguments":[]}},
    {"name":"適用量","unit":"%","value":80},
    {"name":"露出","unit":"EV","value":-1}]}
    """
    for (from, to) in [("減算","不明"),("80","101"),("[]","[10]"),("false","0"),("空","未対応")] {
        #expect(throws: AssistantFailure.self) {
            try AssistantReply.parse(json.replacingOccurrences(of: from, with: to), raw: false)
        }
    }
    let reply = try AssistantReply.parse(json, raw: false)
    #expect(try agent.evaluate(reply) == nil)
    let trial = agent.preview
    #expect(trial.layers.last?.style == reply.style)
    let request = try await AssistantRequest.make(image: patch(0.2), state: trial, histogram: nil,
                                                   instruction: "空", agent: agent)
    #expect(request.text.contains("減算") && !request.text.contains(store.selected.uuidString))
    #expect(reply.style.summary.contains("適用量 80%"))
    #expect(request.text.contains("適用量"))
    var revised = reply
    revised.style.opacity = 90
    #expect(try agent.evaluate(revised) == nil)
    let final = try #require(try agent.evaluate(.init(kind: .accept, message: "試作を確認済み", changes: [:])))
    #expect(store.apply(.addAI(final.changes, style: final.style)))
    let id = store.selected
    let original = store.current.layers[1]
    #expect(original.style == revised.style)
    #expect(store.apply(.duplicate(id)))
    let copy = store.selected
    #expect(copy != id)
    var style = original.style
    store.beginDrag()
    for opacity in [60.0, 40.0] {
        style.opacity = opacity
        #expect(store.apply(.style(copy, style)))
    }
    store.finishDrag()
    #expect(store.current.layers[1] == original)
    store.undo()
    #expect(store.current.layers[2].style == original.style)
    store.redo()
    #expect(store.current.layers[2].style == style)
    #expect(store.apply(.paste(copy, original)))
    #expect(store.current.layers[2].id == copy)
    #expect(store.apply(.reset(copy, nil)))
    #expect(store.current.layers[2].style == LayerStyle())
    style.opacity = .nan
    #expect(!store.apply(.style(id, style)))
    #expect(store.apply(.style(id, .init())))
    #expect(!store.current.hasSameRendering(as: trial))
    for kind in MaskKind.allCases {
        let mask = LayerMask(kind)
        #expect(try MaskProposal(mask).validated() == mask)
    }
}

@Test func maskPersistenceAndExport() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    for suffix in ["jpg", "heic"] {
        let url = folder.appending(path: "input." + suffix)
        try makeFixture(url, type: suffix == "jpg" ? .jpeg : .heic)
        let data = try Data(contentsOf: url)
        let photo = Photo(url)
        let frame = try Imaging.decode(url)
        var layer = AdjustmentLayer(values: [.exposure: -2])
        layer.style.masks = [LayerMask(.linear)]
        let crop = CropRect(source: frame.metadata.size, rect: CGRect(x: 10, y: 30, width: 80, height: 180))
        let state = Development(initialKelvin: nil, layers: [layer], crop: crop)
        let directory = folder.appending(path: "settings")
        try await EditRepository(directory: directory).save(photo, state: state, baseline: nil)
        let restored = try #require(try await EditRepository(directory: directory).load(photo))
        #expect(restored.layers == state.layers && restored.crop == crop)
        let renderer = PreviewRenderer(frame)
        let preview = try await renderer.render(restored)
        let full = try await renderer.render(restored, includeMargins: true)
        #expect(abs(red(preview, 20, 105)-red(full, 30, 135)) < 0.002)
        #expect(red(preview, 20, 12) > 0.95)
        #expect(abs(red(preview, 20, 165)-0.25) < 0.02)
        let stats = try Histogram(preview, quick: false)
        #expect(stats.red != (try Histogram(CIImage(cgImage: frame.image).applyingCrop(crop), quick: false)).red)
        let thumbnail = try await Thumbnails().image(photo, edge: 90, edits: restored)
        let output = folder.appending(path: suffix + "-export.jpg")
        try await JPEGExport(photo: photo, state: restored, destination: output, quality: 100).write()
        let jpeg = CIImage(cgImage: try Imaging.decode(output).image)
        for y in [12, 105, 165] {
            let expected = red(preview, 20, y)
            #expect(abs(red(jpeg, 20, y)-expected) < 0.04)
            #expect(abs(red(CIImage(cgImage: thumbnail), 10, y/2)-expected) < 0.04)
        }
        #expect(try Data(contentsOf: url) == data)
        let json = directory.appending(path: try Original(photo).id + ".json")
        let text = try String(contentsOf: json, encoding: .utf8)
        let broken = text.replacingOccurrences(of: "\"opacity\":100", with: "\"opacity\":110")
        try Data(broken.utf8).write(to: json)
        await #expect(throws: EditFileError.self) { try await EditRepository(directory: directory).load(photo) }
    }
}

@Test @MainActor func maskScaledPreviewAndCache() async throws {
    let extent = CGRect(x: 0, y: 0, width: 3840, height: 1920)
    let source = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.2, colorSpace: Imaging.linear)!)
        .cropped(to: extent)
    let image = try #require(Imaging.context.createCGImage(source, from: extent, format: .RGBAh, colorSpace: Imaging.linear))
    let frame = Frame(image: image, metadata: Metadata([kCGImagePropertyPixelWidth: image.width,
                                                        kCGImagePropertyPixelHeight: image.height], isRaw: false))
    var brush = LayerMask(.brush)
    brush.points = [CGPoint(x: 25, y: 25), CGPoint(x: 75, y: 25)]
    brush.blur = 0.5
    var layer = AdjustmentLayer(values: [.exposure: 1])
    layer.style.masks = [brush]
    let preview = PreviewRenderer(frame)
    let drag = DragPreview(frame)
    let initial = Development(initialKelvin: nil, layers: [layer])
    let coverage = try await frame.canvasCoverage([brush], state: initial, quick: true)
    let area = try #require(coverage)
    let overlay = source.showingMask(area, in: area.extent)
    #expect(red(overlay, 960, 720) > 0.55)
    #expect(abs(red(overlay, 960, 240)-0.2) < 0.01)
    for opacity in [100.0, 50.0] {
        layer.style.opacity = opacity
        let state = Development(initialKelvin: nil, layers: [layer])
        let full = try await preview.render(state)
        let quick = drag.render(state)
        #expect(abs(red(full, 1920, 1440)-Float(0.2+opacity*0.002)) < 0.004)
        for y in [360, 610, 624, 640, 720] {
            #expect(abs(red(full, 1920, y*2)-red(quick, 960, y)) < 0.012)
        }
    }
    layer.style.masks[0].inverted = true
    let inverted = try await preview.render(Development(initialKelvin: nil, layers: [layer]))
    #expect(abs(red(inverted, 1920, 1440)-0.2) < 0.004)
    #expect(abs(red(inverted, 1920, 720)-0.3) < 0.004)
}

@Test func localLensReplayTracksPrefixAndProfile() {
    let source = patch(0.2), alternate = patch(0.4)
    var pipeline = DevelopPipeline(source, alternate: alternate)
    var base = AdjustmentLayer(values: [.exposure: 0.5, .vignetteAmount: -70])
    var local = AdjustmentLayer(values: [.lensProfile: 1])
    local.style.opacity = 60
    let crop = CropRect(source: source.extent.size, rect: CGRect(x: 0, y: 0, width: 8, height: 8))
    func compare(_ layers: [AdjustmentLayer], crop: CropRect? = nil) {
        var fresh = DevelopPipeline(source, alternate: alternate)
        let expected = fresh.render(layers, crop: crop)
        let actual = pipeline.render(layers, crop: crop)
        for y in [1, 8, 14] {
            #expect(sample(actual, 4, y) == sample(expected, 4, y))
        }
    }
    compare([base, local])
    local.style.opacity = 30
    compare([base, local])
    local.style.masks = [LayerMask(.linear)]
    compare([base, local])
    compare([base, local], crop: crop)
    base.values[.exposure] = -1
    compare([base, local], crop: crop)
    local.values[.lensProfile] = -1
    compare([base, local], crop: crop)
    compare([local, base])
    compare([base, local])
}
