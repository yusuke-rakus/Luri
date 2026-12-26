import Foundation
import Testing
@testable import LumeCore

@Test func deduplicateAndRefresh() throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let nested = folder.appendingPathComponent("nested")
    try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: false)
    let urls = [folder.appendingPathComponent("10.jpg"), folder.appendingPathComponent("2.jpg"), nested.appendingPathComponent("2.jpg")]
    for url in urls { try Data().write(to: url) }
    let alias = folder.appendingPathComponent("link.jpg")
    try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: urls[0])
    let photos = urls.map(Photo.init)
    var library = Library()
    let i = library.prepare(PhotoGroup(folder: folder))
    library.append([photos[0], photos[1], Photo(alias)], to: i)
    library.finish(i, contents: Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) }))
    #expect(library.groups[i].photos.map(\.name) == ["2.jpg", "10.jpg"])
    let first = library.select(photos[0])
    let j = library.prepare(PhotoGroup(folder: nested))
    library.append([photos[2]], to: j)
    #expect(library.request == first)
    #expect(library.groups[j].photos == [photos[2]])
    library.select(photos[1])
    library.select(photos[0])
    #expect(library.request != first)
    #expect(library.prepare(PhotoGroup(folder: folder)) == i)
    library.finish(i, contents: [photos[1].id: photos[1]])
    #expect(library.selected == nil)
    library.remove(j)
    #expect(FileManager.default.fileExists(atPath: urls[2].path))
}

@Test func viewport() {
    var viewport = Viewport()
    let view = CGSize(width: 1600, height: 1200), image = CGSize(width: 6000, height: 4000)
    #expect(viewport.rect(image, in: view).width == 1600)
    viewport.magnify(to: 1, at: CGPoint(x: 800, y: 600), image: image, view: view)
    #expect(viewport.rect(image, in: view) == CGRect(x: -2200, y: -1400, width: 6000, height: 4000))
    viewport.pan(CGSize(width: 10000, height: -10000), image: image, view: view)
    #expect(viewport.rect(image, in: view).origin == CGPoint(x: 0, y: -2800))
}

@Test @MainActor func settingsPersist() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let appearance = Appearance(defaults)
    appearance.mode = .dark
    appearance.palette = .forest
    let restored = Appearance(defaults)
    #expect(restored.mode == .dark && restored.palette == .forest)
    restored.reset()
    #expect(Appearance(defaults).mode == .system && Appearance(defaults).palette == .system)
}

@Test func placement() {
    #expect(UpdatePolicy.action(exists: false, isMatchingBundle: false, running: false, expected: "new", current: "new") == .create)
    #expect(UpdatePolicy.action(exists: true, isMatchingBundle: true, running: false, expected: "old", current: "old") == .replace)
    for (match, running, current) in [(true, true, "old"), (false, false, "old"), (true, false, "other")] {
        #expect(UpdatePolicy.action(exists: true, isMatchingBundle: match, running: running, expected: "old", current: current) == .refuse)
    }
}
