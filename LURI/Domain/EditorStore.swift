import Foundation
import Observation

/// One session per original. Only the committed snapshot drives thumbnails.
@Observable @MainActor
package final class EditorStore {
    package let photo: Photo
    package private(set) var current: Development
    package private(set) var committed: Development
    package private(set) var selected: UUID
    package private(set) var dragging = false

    @ObservationIgnored private let history = UndoManager()
    @ObservationIgnored package var onCommit: ((Development) -> Void)?
    package private(set) var undoLayer: UUID?
    package private(set) var canUndo = false
    package private(set) var canRedo = false

    package init(photo: Photo, initialKelvin: Double?, restored: Development? = nil) {
        let state = restored ?? Development(initialKelvin: initialKelvin, layers: [AdjustmentLayer()])
        let first = state.layers[0]
        self.photo = photo
        current = state
        committed = state
        selected = first.id
        history.groupsByEvent = false
    }

    // Register the inverse during undo/redo so UndoManager owns both stacks.
    private func register(_ state: Development, selection: UUID, inverse: UUID, undoLayer: UUID?) {
        history.registerUndo(withTarget: self) { store in
            store.register(store.current, selection: inverse, inverse: selection, undoLayer: store.undoLayer)
            store.undoLayer = undoLayer
            store.current.layers = state.layers
            store.current.crop = state.crop
            store.current.revision += 1
            store.selected = selection
            store.committed = store.current
            store.onCommit?(store.committed)
        }
    }

    private func updateHistory() {
        canUndo = history.canUndo
        canRedo = history.canRedo
    }

    private func commit(previous: UUID, added: UUID? = nil) {
        history.beginUndoGrouping()
        register(committed, selection: previous, inverse: selected, undoLayer: undoLayer)
        undoLayer = added
        history.endUndoGrouping()
        committed = current
        updateHistory()
        onCommit?(committed)
    }

    package func undo() {
        guard !dragging, canUndo else { return }
        history.undo()
        updateHistory()
    }

    package func redo() {
        guard !dragging, canRedo else { return }
        history.redo()
        updateHistory()
    }

    package var index: Int { current.layers.firstIndex { $0.id == selected }! }

    package func select(_ id: UUID) {
        guard current.layers.contains(where: { $0.id == id }) else { return }
        selected = id
    }

    package func beginDrag() { dragging = true }

    /// A round trip has no committed delta, even though previews advanced.
    @discardableResult
    package func finishDrag() -> Bool {
        guard dragging else { return false }
        dragging = false
        guard current.layers != committed.layers else { return false }
        commit(previous: selected)
        return true
    }

    @discardableResult
    package func apply(_ edit: Edit) -> Bool {
        switch edit {
        case .style, .set, .wheel, .curve, .addAI: break
        default: finishDrag()
        }
        let previous = selected
        var layers = current.layers
        var crop = current.crop
        func index(_ id: UUID, requireEnabled: Bool = false) -> Int? {
            layers.firstIndex { $0.id == id && (!requireEnabled || $0.enabled) }
        }
        switch edit {
        case .importCube(let id, let cube):
            guard let i = index(id, requireEnabled: true) else { return false }
            layers[i].cube = cube
            layers[i].values[.lut] = 3
        case .style(let id, let style):
            guard let i = index(id, requireEnabled: true), style.valid else { return false }
            layers[i].style = style
        case .duplicate(let id):
            guard let i = index(id) else { return false }
            let original = layers[i]
            let copy = AdjustmentLayer(enabled: original.enabled, values: original.values,
                                       curves: original.curves, style: original.style, cube: original.cube)
            layers.insert(copy, at: i + 1)
            selected = copy.id
        case .paste(let id, let copy):
            guard let i = index(id, requireEnabled: true), copy.isValid(raw: current.isRaw) else { return false }
            layers[i].cube = copy.cube
            layers[i].values = copy.values
            layers[i].curves = copy.curves
            layers[i].style = copy.style
        case .addAI(let values, let curves, let style):
            guard !dragging, var layer = current.aiLayer(values: values, curves: curves, style: style) else { return false }
            layer.values = values.filter { $0.value != $0.key.defaultValue }
            guard !layer.isEmpty else { return false }
            layers.append(layer)
            selected = layer.id
        case .add:
            let layer = AdjustmentLayer()
            layers.append(layer)
            selected = layer.id
        case .setCrop(let rect):
            guard rect?.valid != false else { return false }
            crop = rect?.selection
        case .delete(let id):
            guard let i = index(id) else { return false }
            layers.remove(at: i)
            if layers.isEmpty { layers.append(AdjustmentLayer()) }
            if selected == id { selected = layers[min(i, layers.count - 1)].id }
        case .move(let id, let target):
            guard let i = index(id), layers.indices.contains(target) else { return false }
            let layer = layers.remove(at: i)
            layers.insert(layer, at: target)
        case .toggle(let id):
            guard let i = index(id) else { return false }
            layers[i].enabled.toggle()
        case .reset(let id, let key):
            guard let i = index(id) else { return false }
            if key == nil || key == .lut { layers[i].cube = nil }
            if let key { layers[i].values[key] = nil } else {
                layers[i].values = [:]
                layers[i].style = .init()
                layers[i].curves = [:]
            }
        case .resetCategory(let id, let keys):
            guard let i = index(id, requireEnabled: true) else { return false }
            if keys.contains(.lut) { layers[i].cube = nil }
            for key in keys { layers[i].values[key] = nil }
        case .curve(let id, let channel, let points):
            guard let i = index(id, requireEnabled: true),
                  CurvePoint.valid(points) else { return false }
            layers[i].curves[channel] = points.isEmpty ? nil : points
        case .resetCurves(let id):
            guard let i = index(id, requireEnabled: true) else { return false }
            layers[i].curves = [:]
            for key in Adjustment.regions { layers[i].values[key] = nil }
        case .wheel(let id, let zone, let hue, let saturation):
            guard let i = index(id, requireEnabled: true),
                  zone.keys[0].accepts(hue, unit: .degrees, raw: current.isRaw),
                  zone.keys[1].accepts(saturation, unit: .relative, raw: current.isRaw) else { return false }
            layers[i].values[zone.keys[0]] = hue == 0 ? nil : hue
            layers[i].values[zone.keys[1]] = saturation == 0 ? nil : saturation
        case .set(let id, let key, let value, let unit):
            guard let i = index(id, requireEnabled: true),
                  key.accepts(value, unit: unit, raw: current.isRaw) else { return false }
            if key == .lut {
                guard value != 3 || layers[i].cube != nil else { return false }
                if value != 3 { layers[i].cube = nil }
            }
            layers[i].values[key] = value == key.defaultValue ? nil : value
        }
        guard layers != current.layers || crop != current.crop else { return false }
        current = Development(initialKelvin: current.initialKelvin, layers: layers, crop: crop, revision: current.revision + 1)
        if case .addAI = edit { commit(previous: previous, added: selected) }
        else if !dragging { commit(previous: previous) }
        return true
    }
}
