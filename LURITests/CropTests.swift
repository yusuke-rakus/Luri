import CoreImage
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import LURICore
@testable import LURI

@Test func cropBoundsAndRatio() {
    let source = CGSize(width: 601, height: 401)
    let full = CropRect(source: source)
    #expect(full.selection == nil)
    let square = full.fitting(1)
    #expect(square.x == 100 && square.width == 401)
    let moved = square.dragging(.zero, by: CGSize(width: -500, height: 500), ratio: 1)
    #expect(moved.x == 0 && moved.y == 0)
    for x in -1...1 {
        for y in -1...1 {
            let handle = CGPoint(x: x, y: y)
            for delta in [-1000, -27, 0, 33, 1000] {
                let box = square.dragging(handle, by: CGSize(width: delta, height: -delta), ratio: 1)
                #expect(box.valid && box.width == box.height)
            }
        }
    }
    let tiny = full.dragging(CGPoint(x: -1, y: -1), by: CGSize(width: 700, height: 700), ratio: nil)
    #expect(tiny.width == 1 && tiny.height == 1 && tiny.x == 600 && tiny.y == 400)
}

@Test @MainActor func cropHistoryAndStorage() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "portrait.jpg")
    try makeFixture(url, type: .jpeg)
    let photo = Photo(url)
    let folder = dir.appending(path: "settings")
    let repo = EditRepository(directory: folder)
    let store = EditorStore(photo: photo, initialKelvin: nil)
    let crop = CropRect(source: CGSize(width: 120, height: 240)).fitting(1)
    try await repo.save(photo, state: store.current, baseline: nil)
    #expect(try await repo.load(photo)?.crop == nil)
    #expect(store.apply(.setCrop(crop)))
    #expect(!store.apply(.setCrop(crop)))
    #expect(store.current.adjusted)
    store.undo()
    #expect(store.current.crop == nil && !store.canUndo)
    store.redo()
    store.apply(.add)
    #expect(store.current.crop == crop)
    #expect(store.apply(.setCrop(nil)))
    #expect(store.current.layers.count == 2 && store.current.crop == nil)
    store.undo()
    #expect(store.current.layers.count == 2 && store.current.crop == crop)
    try await repo.save(photo, state: store.committed, baseline: nil)
    #expect(try await EditRepository(directory: folder).load(photo)?.crop == crop)
    let file = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
    var json = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
    let fields = try #require(json["crop"] as? [String: Int])
    for (key, value) in [("sourceWidth", 130), ("width", 0), ("x", -1), ("y", Int.max), ("missing", 0)] {
        var bad = fields
        bad[key] = value
        json["crop"] = key == "missing" ? nil : bad
        let data = try JSONSerialization.data(withJSONObject: json)
        try data.write(to: file)
        await #expect(throws: EditFileError.self) { try await repo.load(photo) }
        await #expect(throws: EditFileError.self) { try await repo.save(photo, state: store.current, baseline: nil) }
        #expect(try Data(contentsOf: file) == data)
    }
}

@Test func cropOriginAndWarnings() throws {
    let bounds = CGRect(x: 10, y: 20, width: 100, height: 80)
    let top = CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5)).cropped(to: CGRect(x: 10, y: 60, width: 50, height: 40))
    let photo = top.composited(over: CIImage(color: .white).cropped(to: bounds))
    let crop = CropRect(source: bounds.size, rect: CGRect(x: 0, y: 0, width: 50, height: 40))
    let result = photo.applyingCrop(crop)
    #expect(result.extent == CGRect(origin: .zero, size: crop.size))
    #expect(try Histogram(photo, quick: false).whites == 6000)
    #expect(try Histogram(result, quick: false).whites == 0)
}

@Test(arguments: [UTType.jpeg, .heic])
func cropOutputs(_ type: UTType) async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("portrait").appendingPathExtension(for: type)
    try makeFixture(url, type: type)
    try await verifyCropOutputs(url, dir)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LURI_TEST_ARW"] != nil))
func cropRaw() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LURI_TEST_ARW"]))
    try await verifyCropOutputs(url, dir)
}

private func verifyCropOutputs(_ url: URL, _ dir: URL) async throws {
    let original = try Data(contentsOf: url)
    let frame = try Imaging.decode(url)
    let photo = Photo(url)
    let crop = CropRect(source: frame.metadata.size, rect: CGRect(x: 20, y: 41, width: 80, height: 110))
    let state = Development(initialKelvin: frame.metadata.baseline?.temperature, layers: [AdjustmentLayer()], crop: crop, revision: 1)
    let repo = EditRepository(directory: dir.appending(path: "edits"))
    try await repo.save(photo, state: state, baseline: frame.metadata.baseline)
    #expect(try await repo.load(photo, thumbnail: true)?.crop == crop)
    let preview = try await PreviewRenderer(frame).render(state)
    #expect(preview.extent.size == crop.size)
    let thumb = try await Thumbnails().image(photo, edge: 110, edits: state)
    #expect(thumb.width == 80 && thumb.height == 110)
    let request = try await AssistantRequest.make(image: preview, state: state, histogram: nil, instruction: "test",
                                                      agent: DevelopmentAgent(original: state, limit: 3))
    let source = try #require(CGImageSourceCreateWithData(request.jpeg as CFData, nil))
    let image = try #require(CGImageSourceCreateImageAtIndex(source, 0, nil))
    #expect(image.width == 80 && image.height == 110)
    let output = dir.appending(path: "result.jpg")
    try await JPEGExport(photo: photo, state: state, destination: output, quality: 95).write()
    #expect(try Imaging.decode(output).metadata.size == crop.size)
    #expect(try Data(contentsOf: url) == original)
}

@Test @MainActor func cropDraftAndReopen() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "landscape.jpg")
    try makeFixture(url, type: .jpeg, orientation: 1)
    let repo = EditRepository(directory: dir.appending(path: "edits"))
    let editor = Editor(repository: repo)
    editor.add([url])
    let end = ContinuousClock.now + .seconds(10)
    while !editor.canCrop {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(15))
    }
    editor.inspector = false
    editor.beginCrop()
    let draft = try #require(editor.crop)
    draft.choose("4:5")
    let expected = draft.rect
    draft.swap()
    #expect(draft.rect.width == 120 && draft.rect.height == 96)
    draft.swap()
    #expect(draft.rect == expected)
    #expect(!editor.canExport && editor.store?.canUndo == false)
    editor.applyCrop()
    #expect(editor.displaySize == expected.size && editor.canExport && !editor.inspector)
    editor.beginCrop()
    editor.crop?.reset()
    editor.cancelCrop()
    #expect(editor.store?.committed.crop == expected)
    await editor.saves.flush()
    let reopened = Editor(repository: repo)
    reopened.add([url])
    while !reopened.canCrop {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(15))
    }
    #expect(reopened.developed?.extent.size == expected.size)
    reopened.beginCrop()
    #expect(reopened.crop?.rect == expected)
    #expect(reopened.developed?.extent.size == expected.source)
}

@Test func cropQuadrants() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "quadrants.jpg")
    var source = CIImage.empty()
    let colors: [CIColor] = [.red, .green, .blue, .white]
    for (i, color) in colors.enumerated() {
        let rect = CGRect(x: i % 2 * 64, y: (1 - i / 2) * 64, width: 64, height: 64)
        source = CIImage(color: color).cropped(to: rect).composited(over: source)
    }
    try Imaging.context.writeJPEGRepresentation(of: source, to: url, colorSpace: Imaging.sRGB)
    let frame = try Imaging.decode(url)
    let photo = Photo(url)
    let renderer = PreviewRenderer(frame)
    let thumbs = Thumbnails()
    for i in 0..<4 {
        let box = CGRect(x: i % 2 * 64 + 9, y: i / 2 * 64 + 7, width: 40, height: 42)
        let crop = CropRect(source: frame.metadata.size, rect: box)
        let state = Development(initialKelvin: nil, layers: [AdjustmentLayer()], crop: crop, revision: i + 1)
        let preview = try await renderer.render(state)
        let thumb = try await thumbs.image(photo, edge: 42, edits: state)
        let output = dir.appending(path: "q\(i).jpg")
        try await JPEGExport(photo: photo, state: state, destination: output, quality: 95).write()
        let request = try await AssistantRequest.make(image: preview, state: state, histogram: nil, instruction: "test",
                                                      agent: DevelopmentAgent(original: state, limit: 3))
        let ai = try #require(CIImage(data: request.jpeg))
        let before = CIImage(cgImage: frame.image).applyingCrop(crop)
        for image in [before, preview, CIImage(cgImage: thumb), CIImage(cgImage: try Imaging.decode(output).image), ai] {
            let pixel = sample(image)
            for channel in 0..<3 {
                #expect(abs(pixel[channel] - (channel == i || i == 3 ? 1 : 0)) < 0.08)
            }
        }
    }
}
