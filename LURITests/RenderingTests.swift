import CoreImage
import Testing
@testable import LURICore

@Test @MainActor func thumbnailRevision() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("A.jpg")
    try makeFixture(url, type: .jpeg)
    let photo = Photo(url)
    let cache = Thumbnails()
    let store = EditorStore(photo: photo, initialKelvin: nil)
    let source = try await cache.image(photo, edge: 48)
    let adjustedLayer = store.selected
    store.apply(.set(adjustedLayer, .exposure, -3, .ev))
    let dark = try await cache.image(photo, edge: 48, edits: store.committed)
    #expect(sample(CIImage(cgImage: dark))[0] < 0.2)
    let large = try await cache.image(photo, edge: 384, edits: store.committed)
    #expect(large.height == 240)
    store.apply(.add)
    let same = try await cache.image(photo, edge: 48, edits: store.committed)
    #expect(same === large)
    store.apply(.reset(adjustedLayer, nil))
    let restored = try await cache.image(photo, edge: 48, edits: store.committed)
    #expect(sample(CIImage(cgImage: restored)) == sample(CIImage(cgImage: source)))
}
