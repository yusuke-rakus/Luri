import Foundation
import Testing
@testable import LURICore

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
    let listing = library.groups[i].listing(contents: Dictionary(uniqueKeysWithValues: photos.map { ($0.id, $0) }))
    library.finish(i, listing: listing)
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
    let refreshed = library.groups[i].listing(contents: [photos[1].id: photos[1]])
    library.finish(i, listing: refreshed)
    #expect(library.selected == nil)
    library.remove(j)
    #expect(FileManager.default.fileExists(atPath: urls[2].path))
}

@Test func moveGroupsAndDeselectTile() throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = dir.appendingPathComponent("a", isDirectory: true)
    let b = dir.appendingPathComponent("b", isDirectory: true)
    try FileManager.default.createDirectory(at: a, withIntermediateDirectories: false)
    try FileManager.default.createDirectory(at: b, withIntermediateDirectories: false)
    let photoURL = a.appendingPathComponent("1.jpg")
    try Data().write(to: photoURL)

    var library = Library()
    let ga = PhotoGroup(folder: a)
    let gb = PhotoGroup(folder: b)
    let gl = PhotoGroup(folder: nil)
    let ia = library.prepare(ga)
    library.append([Photo(photoURL)], to: ia)
    _ = library.prepare(gb)
    _ = library.prepare(gl)
    #expect(library.groups.map(\.id) == [ga.id, gb.id, gl.id])

    library.moveGroup(gl.id, to: 0)
    #expect(library.groups.map(\.id) == [gl.id, ga.id, gb.id])
    library.moveGroup(ga.id, to: 2)
    #expect(library.groups.map(\.id) == [gl.id, gb.id, ga.id])

    library.selectTile(Photo(photoURL))
    #expect(library.selected != nil)
    library.selectTile(nil)
    #expect(library.selected == nil)
}

@Test func insertGroupAtVisibleGap() throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    var library = Library()
    let a = PhotoGroup(folder: dir.appending(path: "a"))
    let b = PhotoGroup(folder: dir.appending(path: "b"))
    let c = PhotoGroup(folder: nil)
    library.groups = [a, b, c]
    func move(_ placement: GroupInsertion, _ target: PhotoGroup) -> Bool {
        library.moveGroup(a.id, relativeTo: target.id, placement: placement)
    }

    #expect(move(.before, c))
    #expect(library.groups.map(\.id) == [b.id, a.id, c.id])
    #expect(!move(.after, b))
    #expect(!move(.after, a))
    #expect(move(.after, c))
    #expect(library.groups.map(\.id) == [b.id, c.id, a.id])
    #expect(move(.after, b))
    #expect(library.groups.map(\.id) == [b.id, a.id, c.id])
    #expect(move(.before, b))
    #expect(library.groups.map(\.id) == [a.id, b.id, c.id])
}

@Test func viewport() {
    var viewport = Viewport()
    let view = CGSize(width: 1600, height: 1200), image = CGSize(width: 6000, height: 4000)
    #expect(viewport.rect(image, in: view).width == 1600)
    viewport.magnify(to: 1, at: CGPoint(x: 800, y: 600), image: image, view: view)
    #expect(viewport.rect(image, in: view) == CGRect(x: -2200, y: -1400, width: 6000, height: 4000))

    // Sub-pixel pan deltas accumulate across events instead of being snapped back to zero.
    for _ in 0..<10 {
        viewport.pan(CGSize(width: 0.4, height: -0.4), image: image, view: view)
    }
    #expect(viewport.rect(image, in: view).origin == CGPoint(x: -2196, y: -1404))

    viewport.pan(CGSize(width: 10000, height: -10000), image: image, view: view)
    #expect(viewport.rect(image, in: view).origin == CGPoint(x: 0, y: -2800))
}

@Test @MainActor func settingsPersist() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let appearance = Appearance(defaults)
    appearance.mode = .dark
    appearance.selectTheme(.forest)
    let customBg = try #require(ThemeColor(hex: "#112233"))
    let customFg = try #require(ThemeColor(hex: "AABBCC"))
    appearance.setBackground(customBg, isDark: true)
    appearance.setForeground(customFg, isDark: false)

    let restored = Appearance(defaults)
    #expect(restored.mode == .dark && restored.theme == .forest)
    #expect(restored.isCustom)
    #expect(restored.colors(isDark: true).background == customBg)
    #expect(restored.colors(isDark: false).foreground == customFg)
    #expect(restored.colors(isDark: true).background.hex == "#112233")
    #expect(ThemeColor(hex: "invalid") == nil)

    restored.selectTheme(.paper)
    #expect(!restored.isCustom && restored.theme == .paper)

    restored.reset()
    let afterReset = Appearance(defaults)
    #expect(afterReset.mode == .system && afterReset.theme == .system && !afterReset.isCustom)
}

@Test func placement() {
    #expect(UpdatePolicy.action(exists: false, isMatchingBundle: false, running: false, expected: "new", current: "new") == .create)
    #expect(UpdatePolicy.action(exists: true, isMatchingBundle: true, running: false, expected: "old", current: "old") == .replace)
    for (match, running, current) in [(true, true, "old"), (false, false, "old"), (true, false, "other")] {
        #expect(UpdatePolicy.action(exists: true, isMatchingBundle: match, running: running, expected: "old", current: current) == .refuse)
    }
}

@Test func parallelRestorePreservesRegistrationPriorityAndMissingPaths() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let repo = LibraryRepository(file: dir.appending(path: "Library.sqlite"))
    let urls = (0..<132).map { dir.appending(path: "\($0).jpg") }
    for i in [0, 2, 10, 65] { try Data().write(to: urls[i]) }
    try FileManager.default.linkItem(at: urls[0], to: urls[131])
    let album = dir.appending(path: "album", directoryHint: .isDirectory)
    var rows = urls.map { LibraryRepository.Entry(url: $0, folder: false, expanded: false) }
    rows.insert(.init(url: album, folder: true, expanded: true), at: 0)
    try repo.save(rows)
    let library = try await repo.restore()
    try #require(library.groups.map(\.id) == [.folder(FileID(album)), .loose])
    let group = library.groups[1]
    #expect(group.photos.map(\.name) == ["0.jpg", "2.jpg", "10.jpg", "65.jpg"])
    #expect(group.missing.count == 127 && group.missing.first == urls[1] && group.missing.last == urls[130])
    #expect(library.groups.map(\.expanded) == [true, false])
}
