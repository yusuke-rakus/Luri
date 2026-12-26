import Foundation
@testable import Lume
import Testing
import LumeCore

@Test func dragRateUsesDistinctPresentationsAndIncludesStalls() throws {
    let series = DragSeries()
    #expect(series.record(0) == nil)
    #expect(series.record(10) == nil)
    #expect(series.record(10) == nil)
    #expect(series.record(9) == nil)
    let smooth = try #require(series.record(10 + 1.0 / 60))
    #expect(abs(smooth.fps - 60) < 0.001)
    let stalled = try #require(series.record(10.1))
    #expect(abs(stalled.fps - 20) < 0.001)
    #expect(stalled.interval > 0.08)
    #expect(DragSeries().record(12) == nil)
}

@MainActor private func waitForPreview(_ condition: () async -> Bool) async throws {
    let deadline = ContinuousClock.now + .seconds(8)
    while !(await condition()) {
        try #require(ContinuousClock.now < deadline)
        try await Task.sleep(for: .milliseconds(10))
    }
}

@Test @MainActor func uninterruptedDragUpdatesPreviewBeforeCommit() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "drag.jpg")
    try makeFixture(url, type: .jpeg)
    let editor = Editor(repository: EditRepository(directory: folder.appending(path: "settings")))
    editor.add([url])
    try await waitForPreview { editor.histogram != nil }
    let store = try #require(editor.store)
    let original = sample(try #require(editor.developed))
    editor.adjusting(true)
    for value in [-1.0, -2, -3] {
        editor.edit(.set(store.selected, .exposure, value, .ev))
        let pixel = sample(try #require(editor.developed))
        #expect(abs(pixel[0] - original[0] * Float(exp2(value))) < 0.01)
        #expect(!store.canUndo)
    }
    let last = sample(try #require(editor.developed))
    editor.adjusting(false)
    try await waitForPreview { editor.histogram?.quick == false }
    let committed = sample(try #require(editor.developed))
    for (a, b) in zip(committed, last) { #expect(abs(a - b) < 0.001) }
    editor.history(redo: false)
    try await waitForPreview { editor.histogram?.quick == false }
    #expect(sample(try #require(editor.developed)) == original)
    await editor.saves.flush()
}
