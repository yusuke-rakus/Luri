import CoreImage
import Testing
@testable import LURICore

private func stripe(_ rgb: [CGFloat], scale: Int = 1) -> CIImage {
    let bounds = CGRect(x: 0, y: 0, width: 1920*scale, height: 480*scale)
    let color = CIColor(red: rgb[0], green: rgb[1], blue: rgb[2], colorSpace: Imaging.linear)!
    let gray = CIColor(red: 0.2, green: 0.2, blue: 0.2, colorSpace: Imaging.linear)!
    return CIImage(color: color).cropped(to: CGRect(x: 1600*scale, y: 0, width: 3*scale, height: 480*scale))
        .composited(over: CIImage(color: gray).cropped(to: bounds))
}

private func pixel(_ image: CIImage, _ x: Int, _ y: Int = 240) -> [Float] {
    sample(image, x, y)
}

@Test func opticsProfileSwitchInvalidatesEarlierLayers() {
    let first = AdjustmentLayer(values: [.exposure: 1])
    let on = AdjustmentLayer(values: [.lensProfile: 1])
    var off = AdjustmentLayer(values: [.lensProfile: -1])
    var pipeline = DevelopPipeline(patch(0.1), alternate: patch(0.3))
    #expect(abs(sample(pipeline.render([first]))[0]-0.2) < 0.001)
    #expect(abs(sample(pipeline.render([first,on]))[0]-0.6) < 0.001)
    #expect(abs(sample(pipeline.render([first,on,off]))[0]-0.2) < 0.001)
    off.enabled = false
    #expect(abs(sample(pipeline.render([first,on,off]))[0]-0.6) < 0.001)
    var missing = DevelopPipeline(patch(0.1))
    #expect(sample(missing.render([on])) == sample(patch(0.1)))
}

@Test @MainActor func opticsReviewAndHistory() async throws {
    let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/test")), initialKelvin: 5200)
    let initial = store.current
    var agent = DevelopmentAgent(original: initial, limit: 3, supportsProfile: true)
    func proposal(radius: Double, unit: String = "px") throws -> AssistantReply {
        let items = Adjustment.opticsAndDetail.map { key -> [String: Any] in
            let value = key == .sharpRadius ? radius : key == .lensProfile ? 1.0 : 30.0
            return ["name": key.rawValue, "unit": key == .sharpRadius ? unit : "", "value": value]
        }
        let data = try JSONSerialization.data(withJSONObject: ["kind":"edit", "message":"調整", "changes":items])
        return try AssistantReply.parse(String(decoding: data, as: UTF8.self), raw: true)
    }
    for radius in [0, 1.5, 6] {
        #expect(throws: AssistantFailure.self) { try proposal(radius: radius) }
    }
    #expect(throws: AssistantFailure.self) { try proposal(radius: 2, unit: "") }
    var unsupported = DevelopmentAgent(original: initial, limit: 2)
    #expect(throws: AssistantFailure.self) { try unsupported.evaluate(proposal(radius: 2)) }
    #expect(!store.apply(.addAI([.lensProfile: 2, .sharpAmount: 50])))
    #expect(try agent.evaluate(proposal(radius: 2)) == nil)
    #expect(store.current == initial && !store.canUndo)
    var pipeline = DevelopPipeline(stripe([0.4,0.5,0.6]))
    let trial = agent.preview
    let request = try await AssistantRequest.make(image: pipeline.render(trial.layers), state: trial,
                                                  histogram: nil, instruction: "補正", agent: agent)
    let payload = try #require(JSONSerialization.jsonObject(with: Data(request.text.utf8)) as? [String: Any])
    let layers = try #require(payload["layers"] as? [[String: Double]])
    #expect(layers.last?.count == 19)
    #expect(layers.last?["シャープネス・半径"] == 2)
    #expect(try agent.evaluate(proposal(radius: 3)) == nil)
    let final = try #require(try agent.evaluate(.init(kind: .accept, message: "試作を確認済み", changes: [:])))
    #expect(store.apply(.addAI(final.changes)))
    let id = store.selected
    #expect(store.apply(.set(id, .sharpRadius, 4, .pixels)))
    store.undo()
    #expect(store.current.layers.last?.values == final.changes)
    store.redo()
    #expect(store.current.value(.sharpRadius, at: store.index) == 4)
    #expect(store.apply(.reset(id, .sharpRadius)))
    #expect(store.current.value(.sharpRadius, at: store.index) == 1)
    #expect(store.apply(.toggle(id)))
    #expect(store.current.hasSameRendering(as: initial))
}

@Test func opticsRoundTrip() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let settings = folder.appending(path: "settings")
    let repo = EditRepository(directory: settings)
    for suffix in ["jpg", "heic"] {
        let file = folder.appending(path: "source." + suffix)
        try makeFixture(file, type: suffix == "jpg" ? .jpeg : .heic)
        let original = try Data(contentsOf: file)
        let photo = Photo(file)
        let frame = try Imaging.decode(file)
        #expect(frame.alternateLensImage == nil)
        let renderer = PreviewRenderer(frame)
        let crop = CropRect(source: frame.metadata.size, rect: CGRect(x: 10, y: 40, width: 80, height: 120))
        var state = Development(initialKelvin: nil, layers: [AdjustmentLayer(values: [.fade: 20])], crop: crop)
        let json = settings.appending(path: try Original(photo).id + ".json")
        func version() throws -> Int? {
            (try JSONSerialization.jsonObject(with: Data(contentsOf: json)) as? [String: Any])?["pipelineVersion"] as? Int
        }
        try await repo.save(photo, state: state, baseline: nil)
        #expect(try version() == 3)
        let old = try #require(try await EditRepository(directory: settings).load(photo))
        let legacy = try await renderer.render(old)
        let previous = CIImage(cgImage: frame.image).finish([.fade: 20], crop: crop).applyingCrop(crop)
        #expect(sample(legacy) == sample(previous.insertingIntermediate(cache: true)))
        var values = Dictionary(uniqueKeysWithValues: Adjustment.opticsAndDetail.map { ($0, 20.0) })
        values[.lensProfile] = nil
        values[.sharpRadius] = 2
        values[.colorDetail] = 0
        values[.falloff] = -90
        state.layers.append(AdjustmentLayer(source: .ai, values: values))
        try await repo.save(photo, state: state, baseline: nil)
        #expect(try version() == 4)
        let restored = try #require(try await EditRepository(directory: settings).load(photo, thumbnail: true))
        #expect(restored.layers == state.layers && restored.crop == crop)
        let preview = try await renderer.render(restored)
        let histogram = try Histogram(preview, quick: false)
        #expect(histogram.red != (try Histogram(legacy, quick: false)).red)
        let thumb = try await Thumbnails().image(photo, edge: 60, edits: restored)
        let output = folder.appending(path: suffix + "-export.jpg")
        try await JPEGExport(photo: photo, state: restored, destination: output, quality: 100).write()
        let exported = try Imaging.decode(output)
        #expect(exported.metadata.size == crop.size)
        let expected = pixel(preview, 8, 8)
        #expect(expected[0] < 0.85)
        let small = pixel(CIImage(cgImage: thumb), 4, 4)
        let jpeg = pixel(CIImage(cgImage: exported.image), 8, 8)
        #expect(zip(expected, small).allSatisfy { abs($0 - $1) < 0.05 })
        #expect(zip(expected, jpeg).allSatisfy { abs($0 - $1) < 0.04 })
        #expect(try Data(contentsOf: file) == original)
    }
}

@Test @MainActor func opticsDragAndFullResolution() async throws {
    let input = stripe([0.32,0.28,0.3], scale: 3)
    let cg = try #require(Imaging.context.createCGImage(input, from: input.extent, format: .RGBAh,
                                                        colorSpace: Imaging.linear))
    let frame = Frame(image: cg, metadata: Metadata([kCGImagePropertyPixelWidth: cg.width,
                                                     kCGImagePropertyPixelHeight: cg.height], isRaw: false))
    let layer = AdjustmentLayer(values: [.sharpAmount: 45, .sharpRadius: 2, .mediumDetail: 25,
                                         .lumaNoise: 30, .colorNoise: 40, .falloff: 20, .distortion: 50])
    let state = Development(initialKelvin: nil, layers: [layer])
    let drag = DragPreview(frame).render(state)
    let full = try await PreviewRenderer(frame).render(state)
    for x in [40, 960, 1626, 1632, 1640] {
        let pair = zip(pixel(drag,x), pixel(full,3*x+1,721))
        #expect(pair.allSatisfy { abs($0-$1) < 0.025 }, "x=\(x)")
    }
}
