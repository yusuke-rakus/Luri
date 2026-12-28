import Foundation
import Testing
@testable import LURICore
@testable import LURI

@Test func restoreAndProtect() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let folder = dir.appending(path: "settings")
    let url = dir.appending(path: "a.jpg")
    try makeFixture(url, type: .jpeg)
    let repo = EditRepository(directory: folder)
    let photo = Photo(url)
    let layer = AdjustmentLayer(source: .ai, enabled: false, values: [.exposure: 0.5])
    let state = Development(initialKelvin: nil, layers: [layer, AdjustmentLayer()])
    try await repo.save(photo, state: state, baseline: nil)
    let file = try #require(FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first)
    let original = try Data(contentsOf: file)
    let moved = dir.appending(path: "b.jpg")
    try FileManager.default.moveItem(at: url, to: moved)
    #expect(try await repo.load(Photo(moved))?.layers == state.layers)
    let duplicate = dir.appending(path: "c.jpg")
    try FileManager.default.copyItem(at: moved, to: duplicate)
    #expect(try await repo.load(Photo(duplicate)) == nil)
    try await repo.relink(Photo(duplicate), baseline: nil)
    #expect(try await repo.load(Photo(duplicate))?.layers == state.layers)
    var object = try #require(JSONSerialization.jsonObject(with: original) as? [String: Any])
    let layers = try #require(object["layers"] as? [[String: Any]])
    var invalid = layers[0]
    invalid["adjustments"] = ["exposure": 99]
    for bad in [[layers[0], layers[0]], [invalid], []] {
        object["layers"] = bad
        try JSONSerialization.data(withJSONObject: object).write(to: file)
        await #expect(throws: EditFileError.self) { try await repo.load(Photo(moved)) }
    }
    let corrupted = Data("bad".utf8)
    try corrupted.write(to: file)
    await #expect(throws: EditFileError.self) { try await repo.save(Photo(moved), state: state, baseline: nil) }
    #expect(try Data(contentsOf: file) == corrupted)
    try original.write(to: file)
    try Data("modified".utf8).write(to: moved)
    await #expect(throws: EditFileError.self) { try await repo.load(Photo(moved)) }
    #expect(try Data(contentsOf: file) == original)
}

@Test @MainActor func retrySave() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let folder = dir.appending(path: "Edits")
    try Data().write(to: folder)
    let url = dir.appending(path: "photo.jpg")
    try makeFixture(url, type: .jpeg)
    let queue = SaveQueue(EditRepository(directory: folder))
    let state = Development(initialKelvin: nil, layers: [AdjustmentLayer()])
    queue.enqueue(.init(photo: Photo(url), state: state, baseline: nil))
    await queue.flush()
    #expect(!queue.errors.isEmpty)
    try FileManager.default.removeItem(at: folder)
    queue.retry()
    await queue.flush()
    #expect(queue.errors.isEmpty)
    #expect(try await queue.repository.load(Photo(url))?.layers == state.layers)
}

@Test @MainActor func retryCannotOverwriteNewerEdit() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let folder = dir.appending(path: "settings")
    let url = dir.appending(path: "photo.jpg")
    try makeFixture(url, type: .jpeg)
    let photo = Photo(url)
    try Data().write(to: folder)
    let queue = SaveQueue(EditRepository(directory: folder))
    var state = Development(initialKelvin: nil, layers: [AdjustmentLayer()])
    queue.enqueue(.init(photo: photo, state: state, baseline: nil))
    await queue.flush()
    try FileManager.default.removeItem(at: folder)
    for i in 1...50 {
        state.layers[0].values[.contrast] = Double(i)
        queue.enqueue(.init(photo: photo, state: state, baseline: nil))
    }
    queue.retry()
    await queue.flush()
    #expect(try await queue.repository.load(photo)?.layers.first?.values[.contrast] == 50)
}

@Test func thumbnailSettingsFollowSavesAndRelinks() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let repo = EditRepository(directory: folder.appending(path: "settings"))
    let source = folder.appending(path: "source.jpg")
    try makeFixture(source, type: .jpeg)
    let alias = folder.appending(path: "alias.jpg")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: source)
    let photo = Photo(source)
    let linked = Photo(alias)
    #expect(try await repo.load(linked, thumbnail: true) == nil)
    let state = Development(initialKelvin: nil, layers: [AdjustmentLayer(values: [.contrast: 30])])
    try await repo.save(photo, state: state, baseline: nil)
    #expect(try await repo.load(linked, thumbnail: true)?.layers == state.layers)
    let copy = folder.appending(path: "copy.jpg")
    try FileManager.default.copyItem(at: source, to: copy)
    let moved = Photo(copy)
    #expect(try await repo.load(moved, thumbnail: true) == nil)
    try FileManager.default.removeItem(at: source)
    try await repo.relink(moved, baseline: nil)
    #expect(try await repo.load(moved, thumbnail: true)?.layers == state.layers)
}
