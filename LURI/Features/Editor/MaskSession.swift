import Foundation
import Observation
import CoreImage
import LURICore

enum MaskDisplay: String, CaseIterable {
    case combined = "補正範囲", selected = "選択した範囲", hidden = "非表示"
}

@Observable @MainActor
final class MaskSession {
    let store: EditorStore
    let layerID: UUID
    let frame: Frame
    private let renderer: PreviewRenderer
    private let drag: DragPreview
    var display = MaskDisplay.combined
    var hand = false { didSet { pointer = nil } }
    var pointer: CGPoint?
    var index: Int?
    var brush = LayerMask(.brush)
    var stroke: [CGPoint] = []
    var coverage: CIImage?
    var temporaryImage: CIImage?
    var failed = false

    init(store: EditorStore, frame: Frame) {
        self.store = store
        self.frame = frame
        renderer = PreviewRenderer(frame)
        drag = DragPreview(frame)
        layerID = store.selected
        index = store.current.layers[store.index].style.masks.indices.last
    }

    var active: Bool { store.selected == layerID && store.current.layers[store.index].enabled }
    var style: LayerStyle { store.current.layers[store.index].style }
    var selected: Int? {
        guard let index, style.masks.indices.contains(index) else { return nil }
        return index
    }
    var mask: LayerMask { selected.map { style.masks[$0] } ?? brush }
    var full: Bool { style.masks.count >= 64 }
    var tool: LayerMask? {
        guard !hand else { return nil }
        var value = mask
        switch value.kind {
        case .brush: if full { return nil }
        case .linear, .radial: break
        default: return nil
        }
        if !stroke.isEmpty { value.points = stroke }
        return value
    }

    func useBrush(erase: Bool) {
        if mask.kind == .brush { brush = mask }
        brush.points = []
        brush.operation = erase ? .subtract : .add
        brush.inverted = false
        index = nil
        hand = false
    }

    static let objects: [MaskKind] = [.subject, .background, .sky, .person, .face, .skin]

    func toggleObject(_ kind: MaskKind, editor: Editor) {
        guard active else { return }
        var next = style
        guard next.masks.contains(where: { $0.kind == kind }) else {
            add(kind, editor: editor)
            return
        }
        if let selected, next.masks[selected].kind != kind {
            index = next.masks.prefix(selected).count { $0.kind != kind }
        } else {
            index = nil
        }
        next.masks.removeAll { $0.kind == kind }
        editor.edit(.style(layerID, next))
    }

    func add(_ kind: MaskKind, editor: Editor) {
        guard active, !full else { return }
        if kind == .brush { useBrush(erase: false); return }
        hand = false
        var next = style
        index = next.masks.count
        next.masks.append(LayerMask(kind))
        editor.edit(.style(layerID, next))
    }

    func update(_ value: LayerMask?, editor: Editor) {
        guard active else { return }
        guard let i = selected else {
            if let value { brush = value }
            return
        }
        var next = style
        if let value { next.masks[i] = value }
        else {
            next.masks.remove(at: i)
            index = next.masks.indices.last
        }
        editor.edit(.style(layerID, next))
    }

    var projection: MaskProjection { MaskProjection(store.current, size: frame.metadata.size) }

    func move(_ point: CGPoint?, begin: Bool = false) {
        pointer = point
        guard let point, let tool, begin || !stroke.isEmpty else { return }
        if tool.kind == .brush {
            if stroke.count < 4096, stroke.last != point { stroke.append(point) }
        } else {
            stroke = [stroke.first ?? point, point]
        }
    }

    var draft: LayerStyle? {
        guard !stroke.isEmpty, let tool else { return nil }
        var next = style
        if tool.kind == .brush { next.masks.append(tool) }
        else if let selected { next.masks[selected] = tool }
        return next.valid ? next : nil
    }

    func finish(_ editor: Editor) {
        defer { stroke = [] }
        guard active, editor.maskSession === self, let draft else { return }
        if mask.kind == .brush {
            brush = mask
            brush.points = []
            index = nil
        }
        editor.edit(.style(layerID, draft))
    }

    func visibleMasks(_ masks: [LayerMask]) -> [LayerMask] {
        switch display {
        case .hidden: return []
        case .combined: return masks
        case .selected:
            guard !masks.isEmpty else { return [] }
            let i = !stroke.isEmpty && mask.kind == .brush ? masks.count-1 : selected ?? masks.count-1
            var area = masks[i]
            area.operation = .add
            return [area]
        }
    }

    struct Request: Equatable {
        let revision: Int
        let display: MaskDisplay
        let index: Int?
        let drawing: Bool
    }
    var request: Request {
        Request(revision: store.current.revision, display: display, index: index, drawing: !stroke.isEmpty)
    }

    // Keep one preview in flight. Input events arriving during a render share the next frame.
    func render() async {
        var last: [CGPoint]?
        do {
            repeat {
                try Task.checkCancellation()
                if last != stroke {
                    last = stroke
                    let mapping = projection
                    var state = mapping.preview
                    let pending = draft
                    if let pending { state.layers[store.index].style = pending }
                    let masks = visibleMasks((pending ?? style).masks)
                    let quick = pending != nil || store.dragging
                    let area = try await frame.canvasCoverage(masks, state: state, quick: quick)
                    let image: CIImage?
                    if quick && (pending != nil || mapping.paused) {
                        image = try await drag.renderAnalyzed(state).applyingCrop(state.crop)
                    } else if mapping.paused {
                        image = try await renderer.render(state)
                    } else { image = nil }
                    try Task.checkCancellation()
                    coverage = area
                    temporaryImage = image
                    failed = false
                }
                if stroke.isEmpty { break }
                try await Task.sleep(for: .milliseconds(16))
            } while !Task.isCancelled
        } catch {
            if !Task.isCancelled { failed = true; coverage = nil; temporaryImage = nil }
        }
    }
}
