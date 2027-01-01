import CoreImage
import Testing
@testable import LURICore

private let swap = """
    TITLE "Swap red and blue"
    DOMAIN_MIN 0 0 0
    DOMAIN_MAX 1 1 1
    LUT_3D_SIZE 2
    0 0 0
    0 0 1 # red
    0 1 0
    0 1 1
    1 0 0
    1 0 1
    1 1 0
    1 1 1
    """

@Test func creativeColors() {
    let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.8,0.2,0.2), (0.8,0.5,0.2), (0.8,0.8,0.2), (0.2,0.8,0.2),
                                                (0.2,0.8,0.8), (0.2,0.2,0.8), (0.5,0.2,0.8), (0.8,0.2,0.65)]
    for (key, rgb) in zip(Adjustment.mono.dropFirst(), colors) {
        let image = CIImage(color: CIColor(red: rgb.0, green: rgb.1, blue: rgb.2, colorSpace: Imaging.sRGB)!)
            .cropped(to: patch(1).extent)
        var pipeline = DevelopPipeline(image)
        let before = sample(pipeline.render([AdjustmentLayer(values: [.monoMode: 1])]))
        #expect(abs(before[0]-before[2]) < 0.001)
        let after = sample(pipeline.render([AdjustmentLayer(values: [.monoMode: 1, key: 50])]))
        #expect(after[0] > before[0]+0.02)
        let tone = sample(pipeline.render([AdjustmentLayer(values: [.monoMode: 1, .monoHue: 240, .monoStrength: 80])]))
        let red = sample(pipeline.render([AdjustmentLayer(values: [.monoMode: 1, .monoStrength: 80])]))
        #expect(red[0] > red[2]+0.02)
        #expect(tone[2] > tone[0]+0.02)
    }
    let input = patch(0.18)
    var pipeline = DevelopPipeline(input)
    for key in Adjustment.calibration + [.lookContrast, .lookSaturation, .orton] {
        let after = sample(pipeline.render([AdjustmentLayer(values: [key: 55])]))
        #expect(zip(sample(input),after).contains { abs($0-$1) > 0.0005 }, "unchanged \(key)")
    }
    let warm = sample(pipeline.render([AdjustmentLayer(values: [.lut: 1])]))
    let cool = sample(pipeline.render([AdjustmentLayer(values: [.lut: 2])]))
    let half = sample(pipeline.render([AdjustmentLayer(values: [.lut: 1, .lutAmount: 50])]))
    #expect(abs(half[0]-(warm[0]+sample(input)[0])/2) < 0.002)
    #expect(warm[0] > cool[0] && warm[2] < cool[2])
    #expect(sample(pipeline.render([AdjustmentLayer(values: [.lut: 2, .lutAmount: 0])])) == sample(input))
}

@Test func creativeGlow() {
    func color(_ scale: Int, _ key: Adjustment? = nil, _ value: Double = 0) -> Float {
        let light = patch(0.8).clampedToExtent().cropped(to: CGRect(x: 0, y: 0, width: 960*scale, height: 200*scale))
        let background = patch(0.05).clampedToExtent().cropped(to: CGRect(x: 0, y: 0, width: 1920*scale, height: 200*scale))
        var pipeline = DevelopPipeline(light.composited(over: background))
        var values: [Adjustment: Double] = [.glowAmount: 70]
        if let key { values[key] = value }
        return sample(pipeline.render([AdjustmentLayer(values: values)]), 980*scale, 100*scale)[0]
    }
    let v = color(1)
    #expect(abs(v-color(2)) < 0.01)
    for (key, value) in [(Adjustment.glowAmount,0.0),(.glowRadius,5),(.glowThreshold,100),(.glowSoftness,100),(.glowWarmth,80)] {
        #expect(abs(color(1,key,value)-v) > 0.005, "unchanged \(key)")
    }
}

@Test @MainActor func creativeReviewAndHistory() async throws {
    let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/test")), initialKelvin: nil)
    let entries = Adjustment.creative.map { key -> [String: Any] in
        let value = key == .lut ? 3 : key == .monoMode ? 1 : 40
        return ["name": key.rawValue, "unit": key.unit(raw: false).rawValue, "value": value]
    }
    let data = try JSONSerialization.data(withJSONObject: ["kind": "edit", "message": "試作", "changes": entries])
    let json = String(decoding: data, as: UTF8.self)
    let reply = try AssistantReply.parse(json, raw: false)
    #expect(reply.changes.count == 35)
    for invalid in [json.replacingOccurrences(of: "px", with: "%"), json.replacingOccurrences(of: ":40", with: ":501")] {
        #expect(throws: AssistantFailure.self) { try AssistantReply.parse(invalid, raw: false) }
    }
    var missing = DevelopmentAgent(original: store.current, limit: 3)
    #expect(throws: AssistantFailure.self) { try missing.evaluate(reply) }
    #expect(!store.apply(.addAI(reply.changes)))
    let cube = try ColorCube(swap, name: "private.cube")
    #expect(store.apply(.importCube(store.selected, cube)))
    var agent = DevelopmentAgent(original: store.current, limit: 3)
    #expect(try agent.evaluate(reply) == nil)
    #expect(agent.preview.layers.last?.cube == cube)
    let request = try await AssistantRequest.make(image: patch(0.2), state: agent.preview, histogram: nil,
                                                  instruction: "試作", agent: agent)
    #expect(!request.text.contains(cube.name) && !request.text.contains(cube.rgba.base64EncodedString()))
    let revised = try AssistantReply.parse(json.replacingOccurrences(of: ":40", with: ":35"), raw: false)
    #expect(try agent.evaluate(revised) == nil)
    let final = try #require(try agent.evaluate(.init(kind: .accept, message: "試作を確認済み", changes: [:])))
    #expect(store.apply(.addAI(final.changes)))
    let id = store.selected
    #expect(!store.apply(.set(id, .rotation, -1.25, .degrees)))
    store.beginDrag()
    #expect(store.apply(.set(id, .rotation, -1.1, .degrees)))
    #expect(store.apply(.set(id, .rotation, -1.2, .degrees)))
    store.finishDrag()
    store.undo()
    #expect(store.current.layers.last?.values[.rotation] == 35)
    store.redo()
    #expect(store.current.layers.last?.values[.rotation] == -1.2)
    #expect(store.apply(.duplicate(id)))
    #expect(store.apply(.resetCategory(store.selected, Adjustment.look)))
    #expect(store.current.layers.last?.cube == nil)
    #expect(store.current.layers.last?.values[.lut] == nil)
    store.undo()
    #expect(store.current.layers.last?.cube == cube)
    #expect(store.apply(.reset(store.selected, .lut)))
    #expect(store.current.layers.last?.cube == nil)
    store.undo()
    #expect(store.current.layers.last?.cube == cube)
    store.redo()
    #expect(store.current.layers.last?.cube == nil)
    #expect(store.apply(.paste(store.selected, store.current.layers[1])))
    #expect(store.current.layers.last?.cube == cube)
    #expect(store.apply(.reset(store.selected, nil)))
    #expect(store.current.layers.last?.cube == nil)
}

@Test func creativeGeometry() {
    func render(_ scale: Int, _ values: [Adjustment: Double]) -> CIImage {
        let canvas = CGRect(x: 0, y: 0, width: 400*scale, height: 200*scale)
        let gradient = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: 0), "inputPoint1": CIVector(x: canvas.width, y: canvas.height),
            "inputColor0": CIColor.black, "inputColor1": CIColor.white])!.outputImage!.cropped(to: canvas)
        var pipeline = DevelopPipeline(gradient)
        let result = pipeline.render([AdjustmentLayer(values: [.distortion: 30]), AdjustmentLayer(values: values)])
        #expect(result.extent == canvas)
        return result
    }
    let initial = sample(render(1, [:]), 280, 140)[0]
    for key in Adjustment.geometry {
        let values = [key: key == .scale ? 150.0 : 20.0]
        let a = sample(render(1, values), 280, 140)[0]
        let b = sample(render(2, values), 560, 280)[0]
        #expect(abs(initial-a) > 0.001, "unchanged \(key)")
        #expect(abs(a-b) < 0.005)
    }
    var local = AdjustmentLayer(values: [.offsetX: 50])
    local.style.masks = [LayerMask(.linear)]
    local.style.opacity = 50
    var pipeline = DevelopPipeline(CIImage(color: .white).cropped(to: CGRect(x: 0, y: 0, width: 200, height: 100)))
    let result = pipeline.render([AdjustmentLayer(values: [.offsetX: 10]), local])
    #expect(abs(sample(result, 50, 90)[0]-0.5) < 0.01)
    #expect(sample(result, 50, 10)[0] > 0.99)
}

@Test func creativeRestoreAndOutput() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    for suffix in ["jpg", "heic"] {
        let url = folder.appending(path: "original." + suffix)
        try makeFixture(url, type: suffix == "jpg" ? .jpeg : .heic)
        let photo = Photo(url), original = try Data(contentsOf: url)
        let frame = try Imaging.decode(url)
        let directory = folder.appending(path: "settings")
        let json = directory.appending(path: try Original(photo).id + ".json")
        let cubeURL = folder.appending(path: "swap.cube")
        try swap.write(to: cubeURL, atomically: true, encoding: .utf8)
        let cube = try await ColorCube.read(cubeURL)
        var brush = LayerMask(.brush)
        brush.points = [CGPoint(x: 25, y: 25)]
        brush.radius = 6
        var masked = AdjustmentLayer(values: [.exposure: -2])
        masked.style.masks = [brush]
        let crop = CropRect(source: frame.metadata.size, rect: CGRect(x: 10, y: 30, width: 80, height: 180))
        var state = Development(initialKelvin: nil, layers: [masked], crop: crop)
        let renderer = PreviewRenderer(frame)
        let before = try await renderer.render(state)
        try await EditRepository(directory: directory).save(photo, state: state, baseline: nil)
        let legacy = try #require(try await EditRepository(directory: directory).load(photo))
        #expect(legacy.hasSameRendering(as: state))
        #expect(try String(contentsOf: json, encoding: .utf8).contains("\"pipelineVersion\":5"))
        state.layers.insert(AdjustmentLayer(values: [.distortion: 15, .offsetX: 25, .offsetY: 25, .lut: 3], cube: cube), at: 0)
        try await EditRepository(directory: directory).save(photo, state: state, baseline: nil)
        try FileManager.default.removeItem(at: cubeURL)
        #expect(try String(contentsOf: json, encoding: .utf8).contains("\"pipelineVersion\":6"))
        let restored = try #require(try await EditRepository(directory: directory).load(photo))
        #expect(restored.hasSameRendering(as: state))
        let preview = try await renderer.render(restored)
        #expect(preview.extent.size == crop.size)
        #expect(abs(sample(preview, 50, 90)[2]-0.25) < 0.02)
        #expect(sample(preview, 50, 50)[2] > 0.96)
        #expect(sample(preview, 5, 90)[2] < 0.01)
        #expect(try Histogram(preview, quick: false).blue != Histogram(before, quick: false).blue)
        let thumb = CIImage(cgImage: try await Thumbnails().image(photo, edge: 90, edits: restored))
        let output = folder.appending(path: suffix + "-result.jpg")
        try await JPEGExport(photo: photo, state: restored, destination: output, quality: 100).write()
        let jpeg = CIImage(cgImage: try Imaging.decode(output).image)
        for y in [50, 90, 165] {
            let expected = sample(preview, 50, y)[2]
            #expect(abs(sample(jpeg, 50, y)[2]-expected) < 0.05)
            #expect(abs(sample(thumb, 25, y/2)[2]-expected) < 0.05)
        }
        #expect(try Data(contentsOf: url) == original)
    }
}
