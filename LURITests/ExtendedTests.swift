import CoreImage
import Foundation
import Testing
@testable import LURICore

private func renderSample(_ image: CIImage, _ values: [Adjustment: Double], _ curves: Curves = [:]) -> [Float] {
    var pipeline = DevelopPipeline(image)
    return sample(pipeline.render([AdjustmentLayer(values: values, curves: curves)]))
}

@Test func mixerComponents() {
    #expect(MixerComponent.hue.keys == [
        .redHue, .orangeHue, .yellowHue, .greenHue,
        .aquaHue, .blueHue, .purpleHue, .magentaHue
    ])
    #expect(MixerComponent.saturation.keys == [
        .redSaturation, .orangeSaturation, .yellowSaturation, .greenSaturation,
        .aquaSaturation, .blueSaturation, .purpleSaturation, .magentaSaturation
    ])
    #expect(MixerComponent.lightness.keys == [
        .redLightness, .orangeLightness, .yellowLightness, .greenLightness,
        .aquaLightness, .blueLightness, .purpleLightness, .magentaLightness
    ])
}

@Test func selectiveMixer() {
    let colors: [(CGFloat, CGFloat, CGFloat)] = [(0.8,0.2,0.2), (0.8,0.5,0.2), (0.8,0.8,0.2), (0.2,0.8,0.2),
                                                (0.2,0.8,0.8), (0.2,0.2,0.8), (0.5,0.2,0.8), (0.8,0.2,0.65)]
    for (band, rgb) in zip(MixerBand.allCases, colors) {
        let image = CIImage(color: CIColor(red: rgb.0, green: rgb.1, blue: rgb.2, colorSpace: Imaging.sRGB)!)
            .cropped(to: patch(1).extent)
        let before = sample(image)
        for key in band.keys {
            let result = renderSample(image, [key: 40])
            #expect(zip(before, result).contains { abs($0 - $1) > 0.03 }, "unchanged \(key)")
        }
        if band == .green || band == .blue {
            let after = renderSample(image, [.blueLightness: -50])
            if band == .blue { #expect(after[2] < before[2] - 0.1) }
            else { #expect(zip(before, after).allSatisfy { abs($0 - $1) < 0.002 }) }
        }
    }
}

@Test func detailAtTwoResolutions() {
    for width in [960, 1920] {
        let bounds = CGRect(x: 0, y: 0, width: width, height: 64)
        let input = CIImage(color: CIColor(red: 0.6, green: 0.6, blue: 0.6))
            .cropped(to: CGRect(x: 0, y: 0, width: 5, height: 64))
            .composited(over: CIImage(color: CIColor(red: 0.5, green: 0.5, blue: 0.5))).cropped(to: bounds)
        let before = sample(input)[0]
        for key in [Adjustment.texture, .structure, .clarity, .softness] {
            let after = renderSample(input, [key: 80])[0]
            #expect(key == .softness ? after < before - 0.005 : after > before + 0.005, "\(key) \(before) → \(after)")
        }
    }
}

@Test func curvesAndRegions() {
    for (index, channel) in CurveChannel.allCases.enumerated() {
        let image = patch(0.5)
        let before = sample(image)
        let points = [CurvePoint(25, 15), CurvePoint(50, 65), CurvePoint(75, 85)]
        let after = renderSample(image, [:], [channel: points])
        #expect(after[3] == before[3])
        for i in 0...2 {
            let expected = index == 0 || i == index - 1 ? ToneCurve(points).output(Double(before[i])) : Double(before[i])
            #expect(abs(Double(after[i]) - expected) < 0.002, "\(channel) \(after) \(expected)")
        }
        #expect(abs(renderSample(patch(1.3), [:], [channel: points])[0] - 1.3) < 0.002)
    }
    for (i, key) in Adjustment.regions.reversed().enumerated() {
        let level = (Double(i) + 0.5) / 4
        let result = renderSample(patch(level), [key: -75])
        #expect(abs(Double(result[0]) - level + 0.075) < 0.002)
    }
}

@Test @MainActor func curveReviewAndHistory() async throws {
    let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/test")), initialKelvin: nil)
    let initial = store.current
    var agent = DevelopmentAgent(original: initial, limit: 3)
    func parse(_ rows: String) throws -> AssistantReply {
        try AssistantReply.parse(#"{"kind":"edit","message":"青空","changes":[{"name":"ブルー・色相","unit":"°","value":10},{"name":"RGBカーブ","unit":"%","value":[\#(rows)]}]}"#, raw: false)
    }
    for invalid in ["", #"{"x":0,"y":50}"#, #"{"x":2,"y":101}"#, #"{"x":true,"y":0}"#,
                    #"{"x":80,"y":5},{"x":20,"y":1}"#, #"{"x":20,"y":5},{"x":20,"y":0}"#] {
        #expect(throws: AssistantFailure.self) { try parse(invalid) }
    }
    #expect(!store.apply(.addAI([.gamma: 5], curves: [.red: [CurvePoint(100, 50)]])))
    #expect(!store.canUndo)
    let proposal = try parse(#"{"x":25,"y":20},{"x":75,"y":80}"#)
    #expect(try agent.evaluate(proposal) == nil)
    let trial = agent.preview
    let request = try await AssistantRequest.make(image: patch(0.5), state: trial, histogram: nil,
                                                  instruction: "青空", agent: agent)
    let payload = try #require(JSONSerialization.jsonObject(with: Data(request.text.utf8)) as? [String: Any])
    let layers = try #require(payload["layers"] as? [[String: Any]])
    #expect(layers.last?["RGBカーブ"] as? [[String: Int]] == [["x":25,"y":20],["x":75,"y":80]])
    #expect(layers.last?["ブルー・色相"] as? Int == 10)
    let onlyCurve = AssistantReply(kind: .edit, message: "再評価", changes: [:], curves: proposal.curves)
    #expect(try agent.evaluate(onlyCurve) == nil)
    let final = try #require(try agent.evaluate(AssistantReply(kind: .explanation, message: "完了", changes: [:])))
    #expect(final.changes.isEmpty && final.curves == proposal.curves)
    #expect(store.apply(.addAI(final.changes, curves: final.curves)))
    let id = store.selected
    #expect(!store.current.hasSameRendering(as: initial))
    store.apply(.toggle(id))
    #expect(store.current.hasSameRendering(as: initial))
    store.apply(.toggle(id))
    store.apply(.set(id, .dehaze, 30, .relative))
    store.apply(.set(id, .blueSaturation, 30, .relative))
    store.apply(.set(id, .curveDarks, -20, .relative))
    let saved = store.current.layers
    store.beginDrag()
    for y in 10...15 { store.apply(.curve(id, .red, [CurvePoint(20, y)])) }
    store.finishDrag()
    store.undo()
    #expect(store.current.layers == saved)
    store.redo()
    #expect(store.current.layers.last?.curves[.red] == [CurvePoint(20, 15)])
    store.apply(.curve(id, .red, []))
    #expect(store.current.layers == saved)
    store.apply(.resetCurves(id))
    #expect(store.current.layers.last?.curves == [:])
    #expect(store.current.layers.last?.values == [.dehaze: 30, .blueSaturation: 30])
    store.undo()
    #expect(store.current.layers == saved)
}

@Test func extendedRoundTrip() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    for suffix in ["jpg", "heic"] {
        let file = dir.appending(path: "source." + suffix)
        try makeFixture(file, type: suffix == "jpg" ? .jpeg : .heic)
        let original = try Data(contentsOf: file)
        let photo = Photo(file)
        let folder = dir.appending(path: "settings")
        let repo = EditRepository(directory: folder)
        let old = Development(initialKelvin: nil, layers: [AdjustmentLayer(values: [.exposure: -1])])
        try await repo.save(photo, state: old, baseline: nil)
        let loaded = try #require(try await repo.load(photo))
        let frame = try Imaging.decode(file)
        let renderer = PreviewRenderer(frame)
        let before = try await renderer.render(loaded)
        #expect(loaded.layers == old.layers)
        #expect(abs(sample(before)[0] - 0.5) < 0.03)
        var state = loaded
        state.layers.append(AdjustmentLayer(source: .ai, values: [.hue: 120, .greenLightness: -20, .gamma: 5],
                                            curves: [.green: [CurvePoint(40, 48)]]))
        try await repo.save(photo, state: state, baseline: nil)
        let restored = try #require(try await EditRepository(directory: folder).load(photo, thumbnail: true))
        #expect(restored.layers == state.layers)
        let preview = try await renderer.render(restored)
        let expected = sample(preview)[1]
        #expect(expected > 0.2 && sample(preview)[0] < 0.05)
        let histogram = try Histogram(preview, quick: false)
        #expect(histogram.green[120...].reduce(0,+) == histogram.count)
        let thumb = try await Thumbnails().image(photo, edge: 120, edits: restored)
        #expect(abs(sample(CIImage(cgImage: thumb))[1] - expected) < 0.03)
        let output = dir.appending(path: suffix + "-export.jpg")
        try await JPEGExport(photo: photo, state: restored, destination: output, quality: 98).write()
        let exported = try Imaging.decode(output)
        #expect(exported.metadata.size == frame.metadata.size)
        #expect(abs(sample(CIImage(cgImage: exported.image))[1] - expected) < 0.03)
        #expect(try Data(contentsOf: file) == original)
    }
}

@Test func extendedValuesShareValidation() throws {
    let keys = Adjustment.allCases.filter { !$0.isOriginal && !Adjustment.opticsAndDetail.contains($0) && !Adjustment.creative.contains($0) && !Adjustment.sceneControls.contains($0) }
    #expect(keys.count == 64)
    let entries = keys.map { key -> [String: Any] in
        ["name": key.rawValue, "value": 20, "unit": key.unit(raw: false).rawValue]
    }
    func parse(_ list: [[String: Any]]) throws -> AssistantReply {
        let data = try JSONSerialization.data(withJSONObject: ["kind": "edit", "message": "調整", "changes": list])
        return try AssistantReply.parse(String(decoding: data, as: UTF8.self), raw: false)
    }
    #expect(try parse(entries).changes == Dictionary(uniqueKeysWithValues: keys.map { ($0, 20.0) }))
    for invalid: [String: Any] in [
        ["name": "ブルー・色相", "unit": "°", "value": 61],
        ["name": "全体の色相", "unit": "", "value": 10],
        ["name": "ソフトネス", "unit": "", "value": -1],
        ["name": "ガンマ", "unit": "", "value": 0.5]
    ] {
        #expect(throws: AssistantFailure.self) { try parse([["name": "露出", "value": 1, "unit": "EV"], invalid]) }
    }
}
