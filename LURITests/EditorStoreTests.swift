import Foundation
import Testing
@testable import LURICore

@Test @MainActor func editLayers() {
    let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/a")), initialKelvin: 5100)
    let a = store.selected
    store.apply(.set(a, .exposure, 0.5, .ev))
    store.apply(.set(a, .exposure, 0.3, .ev))
    store.apply(.set(a, .temperature, 5200, .kelvin))
    store.apply(.add)
    let b = store.selected
    store.apply(.set(b, .exposure, 0.5, .ev))
    #expect(store.current.layers.map { $0.values[.exposure] } == [0.3, 0.5])
    #expect(store.current.value(.temperature, at: 1) == 5200)
    store.apply(.toggle(a))
    #expect(store.current.value(.temperature, at: 1) == 5100)
    let before = store.current
    store.select(a)
    store.select(UUID())
    #expect(store.selected == a)
    for invalid in [Edit.set(a, .contrast, 2, .relative), .set(b, .temperature, 0, .relative),
                    .set(b, .exposure, .nan, .ev), .set(b, .tint, .infinity, .relative),
                    .set(b, .saturation, 101, .relative), .set(b, .temperature, 50001, .kelvin),
                    .set(UUID(), .contrast, 10, .relative), .move(a, -1), .delete(UUID())] {
        #expect(!store.apply(invalid))
    }
    #expect(store.current == before)
    store.apply(.toggle(a))
    store.apply(.reset(a, .temperature))
    #expect(store.current.layers[0].values == [.exposure: 0.3])
    store.apply(.move(a, 1))
    #expect(store.index == 1)
    store.apply(.reset(a, nil))
    #expect(store.current.layers[0].values[.exposure] == 0.5)
    store.apply(.delete(a))
    #expect(store.selected == b)
    store.apply(.delete(b))
    #expect(store.index == 0 && !store.current.adjusted)
}

@Test @MainActor func resetCategoryPreservesOtherEditsAndRestoresInheritedTemperature() {
    let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/a")), initialKelvin: 5100)
    store.apply(.set(store.selected, .temperature, 5200, .kelvin))
    store.apply(.add)
    let id = store.selected
    store.apply(.set(id, .exposure, 0.5, .ev))
    store.apply(.set(id, .temperature, 6000, .kelvin))
    store.apply(.set(id, .saturation, 30, .relative))
    let before = store.current.layers
    let reset = Edit.resetCategory(id, [.temperature, .saturation])
    #expect(store.apply(reset))
    #expect(store.current.layers[0] == before[0])
    #expect(store.current.layers[1].values == [.exposure: 0.5])
    #expect(store.current.value(.temperature, at: 1) == 5200)
    #expect(!store.apply(reset))
    store.undo()
    #expect(store.current.layers == before)
    store.redo()
    #expect(store.current.layers[1].values == [.exposure: 0.5])
    store.undo()
    store.apply(.toggle(id))
    #expect(!store.apply(reset))
}

@Test @MainActor func dragCommit() {
    let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/a")), initialKelvin: nil)
    let id = store.selected
    store.beginDrag()
    store.apply(.set(id, .contrast, 20, .relative))
    #expect(!store.committed.adjusted)
    store.apply(.set(id, .contrast, 0, .relative))
    #expect(!store.finishDrag())
    store.beginDrag()
    store.apply(.set(id, .temperature, 10, .relative))
    store.apply(.set(id, .temperature, 20, .relative))
    #expect(store.finishDrag())
    #expect(store.committed == store.current)
}

@Test @MainActor func numericAndDragHaveTheSameResult() {
    for temperature in [nil, 5670.0] as [Double?] {
        let store = EditorStore(photo: Photo(URL(fileURLWithPath: "/a")), initialKelvin: temperature)
        let id = store.selected
        for key in Adjustment.allCases {
            let unit = key.unit(raw: store.current.isRaw)
            let limits = key.limits(raw: store.current.isRaw)
            store.apply(.set(id, key, limits.upperBound, unit))
            let direct = store.current.layers
            #expect(!store.apply(.set(id, key, limits.upperBound + 1, unit)))
            store.apply(.reset(id, key))
            #expect(!store.current.adjusted)
            store.beginDrag()
            store.apply(.set(id, key, limits.lowerBound, unit))
            store.apply(.set(id, key, limits.upperBound, unit))
            store.finishDrag()
            #expect(store.committed.layers == direct)
            store.apply(.reset(id, key))
        }
    }
}
