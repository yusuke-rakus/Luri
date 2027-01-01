import CoreImage
import Testing
@testable import LURICore
@testable import LURI

@Test func maskCoordinatesFollowCropPanAndProjection() throws {
    for size in [CGSize(width: 600, height: 400), CGSize(width: 400, height: 600)] {
        let crop = CropRect(source: size, rect: CGRect(x: 90, y: 60, width: 300, height: 320))
        let state = Development(initialKelvin: nil, layers: [
            AdjustmentLayer(values: [.rotation: 9, .horizontal: 18]),
            AdjustmentLayer(values: [.vertical: -10, .offsetY: 2])
        ], crop: crop)
        let mapping = MaskProjection(state, size: size)
        #expect(!mapping.paused)
        let view = CGSize(width: 440, height: 320)
        var viewport = Viewport()
        viewport.magnify(to: 2, at: CGPoint(x: 200, y: 170), image: crop.size, view: view)
        viewport.pan(CGSize(width: -15, height: 8), image: crop.size, view: view)
        let rect = viewport.rect(crop.size, in: view)
        let flipped = CGRect(x: rect.minX, y: view.height-rect.maxY, width: rect.width, height: rect.height)
        for point in [CGPoint(x: 100, y: 140), CGPoint(x: 210, y: 210)] {
            let source = try #require(mapping.source(point, in: rect))
            let back = mapping.guide(CGPoint(x: source.x*size.width/100, y: source.y*size.height/100), in: flipped)
            #expect(abs(back.x-point.x) < 0.001)
            #expect(abs(back.y-(view.height-point.y)) < 0.001)
        }
        #expect(mapping.source(CGPoint(x: rect.maxX+1, y: rect.midY), in: rect) == nil)
        let plain = MaskProjection(Development(initialKelvin: nil, layers: [], crop: crop), size: size)
        for x in [0.01, 0.99] {
            for y in [0.01, 0.99] {
                let p = try #require(plain.source(CGPoint(x: rect.minX+x*rect.width, y: rect.minY+y*rect.height), in: rect))
                #expect(abs(p.x*size.width/100-(90+x*300)) < 0.001)
                #expect(abs(p.y*size.height/100-(60+(1-y)*320)) < 0.001)
            }
        }
    }
}

@Test func maskPreviewSuspendsOnlyMixedTransforms() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "mask.jpg")
    try makeFixture(url, type: .jpeg, orientation: 1)
    let frame = try Imaging.decode(url)
    let size = frame.metadata.size
    var mixed = AdjustmentLayer(values: [.rotation: 12, .exposure: 1])
    mixed.style.opacity = 50
    var local = AdjustmentLayer(values: [.vertical: 8])
    local.style.masks = [LayerMask(.linear)]
    let state = Development(initialKelvin: nil, layers: [
        mixed, local, AdjustmentLayer(values: [.offsetX: 10])
    ])
    let map = MaskProjection(state, size: size)
    #expect(map.paused)
    #expect(map.preview.layers[0].values == [.exposure: 1])
    #expect(map.preview.layers[1].values.isEmpty)
    #expect(map.preview.layers[2].values == [.offsetX: 10])
    #expect(state.layers[0] == mixed && state.layers[1] == local)
    let rect = CGRect(origin: .zero, size: size)
    #expect(map.source(CGPoint(x: 1, y: size.height/2), in: rect) == nil)
    let point = CGPoint(x: size.width*0.6, y: size.height*0.5)
    var brush = LayerMask(.brush)
    brush.points = [try #require(map.source(point, in: rect))]
    let result = try await frame.canvasCoverage([brush], state: map.preview)
    let area = try #require(result)
    #expect(sample(area, Int(point.x), Int(point.y))[0] > 0.95)
    #expect(sample(area, Int(size.width*0.4), Int(point.y))[0] < 0.01)
}

@Test @MainActor func maskCanvasHistoryAndSelection() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appending(path: "canvas.jpg")
    try makeFixture(url, type: .jpeg, orientation: 1)
    let repo = EditRepository(directory: dir.appending(path: "edits"))
    let editor = Editor(repository: repo)
    editor.add([url])
    let end = ContinuousClock.now + .seconds(10)
    while !editor.canCrop {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(15))
    }
    let store = try #require(editor.store)
    let session = MaskSession(store: store, frame: try #require(editor.frame))
    editor.maskSession = session
    #expect(!editor.canCrop)
    for kind in MaskSession.objects { session.toggleObject(kind, editor: editor) }
    session.add(.person, editor: editor)
    session.index = session.style.masks.firstIndex { $0.kind == .skin }
    session.hand = true
    session.toggleObject(.person, editor: editor)
    #expect(session.mask.kind == .skin && session.hand)
    #expect(session.style.masks.map(\.kind) == MaskSession.objects.filter { $0 != .person })
    editor.history(redo: false)
    #expect(session.style.masks.map(\.kind) == MaskSession.objects + [.person])
    editor.history(redo: false)
    #expect(session.style.masks.map(\.kind) == MaskSession.objects)
    for _ in MaskSession.objects { editor.history(redo: false) }
    #expect(session.style.masks.isEmpty)
    session.useBrush(erase: false)
    for x in [20, 40, 60] {
        session.move(CGPoint(x: x, y: 50), begin: true)
        #expect(store.committed.layers[0].style.masks.count == x/20-1)
        session.finish(editor)
    }
    let lines = session.style.masks
    try #require(lines.count == 3)
    session.display = .selected
    #expect(session.visibleMasks(lines) == [lines[2]])
    session.index = 0
    #expect(session.visibleMasks(lines) == [lines[0]])
    session.useBrush(erase: true)
    session.move(CGPoint(x: 20, y: 50), begin: true)
    session.finish(editor)
    #expect(session.style.masks.last?.operation == .subtract)
    #expect(session.visibleMasks(session.style.masks) == [lines[0]])
    session.display = .hidden
    #expect(session.visibleMasks(lines).isEmpty)
    session.hand = true
    session.move(CGPoint(x: 15, y: 30), begin: true)
    #expect(session.draft == nil)
    editor.edit(.set(store.selected, .exposure, 1, .ev))
    editor.maskSession = nil
    editor.history(redo: false)
    #expect(session.style.masks.count == 4 && store.current.layers[0].values.isEmpty)
    editor.history(redo: false)
    #expect(session.style.masks == lines)
    editor.history(redo: true)
    #expect(session.style.masks.count == 4)
    await editor.saves.flush()
    let restored = try await repo.load(store.photo)
    #expect(restored?.layers[0].style == session.style)
}
