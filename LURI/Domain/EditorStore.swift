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
        case .set, .addAI: break
        default: finishDrag()
        }
        let previous = selected
        var layers = current.layers
        var crop = current.crop
        switch edit {
        case .addAI(let values):
            guard !dragging, values.allSatisfy({ key, value in
                key.accepts(value, unit: key.unit(raw: current.isRaw), raw: current.isRaw)
            }) else { return false }
            let changes = values.filter { $0.value != 0 }
            guard !changes.isEmpty else { return false }
            let layer = AdjustmentLayer(source: .ai, values: changes)
            layers.append(layer)
            selected = layer.id
        case .add:
            let layer = AdjustmentLayer()
            layers.append(layer)
            selected = layer.id
        case .setCrop(let rect):
            guard rect?.valid != false else { return false }
            crop = rect?.selection
        case .resetAll:
            crop = nil
            let layer = AdjustmentLayer()
            layers = [layer]
            selected = layer.id
        case .delete(let id):
            guard let i = layers.firstIndex(where: { $0.id == id }) else { return false }
            layers.remove(at: i)
            if layers.isEmpty { layers.append(AdjustmentLayer()) }
            if selected == id { selected = layers[min(i, layers.count - 1)].id }
        case .move(let id, let target):
            guard let i = layers.firstIndex(where: { $0.id == id }), layers.indices.contains(target) else { return false }
            let layer = layers.remove(at: i)
            layers.insert(layer, at: target)
        case .toggle(let id):
            guard let i = layers.firstIndex(where: { $0.id == id }) else { return false }
            layers[i].enabled.toggle()
        case .reset(let id, let key):
            guard let i = layers.firstIndex(where: { $0.id == id }) else { return false }
            if let key { layers[i].values[key] = nil } else { layers[i].values = [:] }
        case .set(let id, let key, let value, let unit):
            guard let i = layers.firstIndex(where: { $0.id == id }), layers[i].enabled,
                  key.accepts(value, unit: unit, raw: current.isRaw) else { return false }
            layers[i].values[key] = value == 0 ? nil : value
        }
        guard layers != current.layers || crop != current.crop else { return false }
        current = Development(initialKelvin: current.initialKelvin, layers: layers, crop: crop, revision: current.revision + 1)
        if case .addAI = edit { commit(previous: previous, added: selected) }
        else if !dragging { commit(previous: previous) }
        return true
    }
}
