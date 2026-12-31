import CoreImage
import Foundation
import Testing
import LURICore
@testable import LURI

@MainActor
private func settle(_ editor: Editor) async throws {
    await editor.restoration?.value
    let end = ContinuousClock.now + .seconds(8)
    while editor.library.groups.contains(where: { $0.scanning }) || editor.loading {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(15))
    }
}

@Test @MainActor func selectionAndRecovery() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let empty = dir.appendingPathComponent("empty", isDirectory: true)
    try FileManager.default.createDirectory(at: empty, withIntermediateDirectories: false)
    let bad = dir.appendingPathComponent("0.ARW")
    try Data("invalid".utf8).write(to: bad)
    try makeFixture(dir.appendingPathComponent("1.jpg"), type: .jpeg)
    try makeFixture(dir.appendingPathComponent("2.heic"), type: .heic, orientation: 1)
    let editor = Editor(repository: EditRepository(directory: dir.appending(path: "settings")))
    editor.add([dir])
    try await settle(editor)
    let photos = try #require(editor.library.groups.first?.photos)
    try #require(photos.count == 3)
    #expect(editor.gridID == .folder(FileID(dir)))
    #expect(editor.library.selected == nil)
    #expect(editor.frame == nil && editor.library.request == nil)
    editor.moveTile(.rightArrow, columns: 2)
    #expect(editor.library.selected?.name == "0.ARW")
    editor.moveTile(.rightArrow, columns: 2)
    #expect(editor.library.selected?.name == "1.jpg")
    editor.openTile()
    try await settle(editor)
    #expect(editor.gridID == nil && editor.frame != nil)
    editor.pixels = CGSize(width: 80, height: 80)
    editor.zoom(1)
    let request = editor.library.request
    editor.add([empty, dir])
    try await settle(editor)
    #expect(editor.library.groups.count == 2)
    #expect(editor.library.groups.last?.photos.isEmpty == true)
    #expect(editor.library.request == request)
    #expect(editor.viewport.zoom == 1)
    editor.select(photos[0])
    try await settle(editor)
    #expect(editor.failure != nil && editor.frame == nil)
    for _ in 0..<10 {
        editor.select(photos[1])
        editor.select(photos[2])
    }
    try await settle(editor)
    #expect(editor.failure == nil)
    #expect(editor.library.selected == photos[2])
    #expect(editor.frame?.image.width == 240)
    editor.remove(editor.library.groups[0].id)
    #expect(editor.frame == nil && editor.library.selected == nil)
    #expect(try Data(contentsOf: bad) == Data("invalid".utf8))
}

@Test @MainActor func browsingFolders() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let second = dir.appendingPathComponent("another", isDirectory: true)
    try FileManager.default.createDirectory(at: second, withIntermediateDirectories: false)
    for i in 1...5 { try makeFixture(dir.appendingPathComponent("\(i).jpg"), type: .jpeg) }
    try makeFixture(second.appendingPathComponent("1.jpg"), type: .jpeg)
    let editor = Editor(repository: EditRepository(directory: dir.appending(path: "settings")))
    editor.add([dir, second])
    try await settle(editor)
    let firstID = GroupID.folder(FileID(dir))
    let secondID = GroupID.folder(FileID(second))
    #expect(editor.gridID == firstID)
    #expect(editor.gridGroup?.photos.count == 5)
    #expect(editor.library.selected == nil)
    editor.moveTile(.rightArrow, columns: 3)
    editor.moveTile(.rightArrow, columns: 3)
    editor.moveTile(.rightArrow, columns: 3)
    editor.moveTile(.downArrow, columns: 3)
    #expect(editor.library.selected?.name == "5.jpg")
    editor.moveTile(.upArrow, columns: 3)
    #expect(editor.library.selected?.name == "2.jpg")
    let id = try #require(editor.library.selected?.id)
    editor.scan(dir)
    try await settle(editor)
    #expect(editor.library.selected?.id == id)
    editor.openTile()
    editor.returnToGrid()
    #expect(editor.gridID == firstID && editor.library.selected?.id == id)
    #expect(editor.frame == nil && !editor.loading && editor.library.request == nil)
    editor.showGrid(secondID)
    #expect(editor.gridGroup?.photos.count == 1)
    #expect(editor.library.selected == nil)
    editor.openTile()
    #expect(editor.gridID == secondID && editor.library.selected == nil)
    editor.remove(secondID)
    #expect(editor.gridID == firstID && editor.library.selected == nil)
    editor.remove(firstID)
    #expect(editor.gridID == nil && editor.library.selected == nil)
}

@Test func browsingInputDirections() {
    #expect(BrowsingDirection(mouseButton: 3) == .back)
    #expect(BrowsingDirection(mouseButton: 4) == .forward)
    #expect(BrowsingDirection(mouseButton: 2) == nil)
    #expect(BrowsingDirection(mouseButton: 5) == nil)
    #expect(BrowsingDirection(scrollX: 20, scrollY: 2) == .back)
    #expect(BrowsingDirection(scrollX: -20, scrollY: -2) == .forward)
    #expect(BrowsingDirection(scrollX: 2, scrollY: -20) == nil)
    #expect(BrowsingDirection(scrollX: -10, scrollY: 10) == nil)
    #expect(BrowsingDirection(scrollX: 0, scrollY: 0) == nil)
}

@Test func browsingSwipeReadinessFollowsDistanceAndReversal() {
    var back = BrowsingSwipe(direction: .back)
    back.advance(by: 28)
    #expect(back.progress == 0.5 && !back.isReady)
    back.advance(by: 27)
    #expect(back.progress < 1 && !back.isReady)
    back.advance(by: 1)
    #expect(back.progress == 1 && back.isReady)
    back.advance(by: 20)
    #expect(back.progress == 1 && back.isReady)
    back.advance(by: -21)
    #expect(back.progress < 1 && !back.isReady)

    var forward = BrowsingSwipe(direction: .forward)
    forward.advance(by: 56)
    #expect(forward.progress == 0 && !forward.isReady)
    forward.advance(by: -112)
    #expect(forward.progress == 1 && forward.isReady)
    #expect(BrowsingSwipe(direction: .forward, completed: true).isReady)
}

@Test @MainActor func browsingHistory() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let other = dir.appendingPathComponent("other", isDirectory: true)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
    for i in 1...3 { try makeFixture(dir.appending(path: "\(i).jpg"), type: .jpeg) }
    try makeFixture(other.appending(path: "4.jpg"), type: .jpeg)
    let editor = Editor(repository: EditRepository(directory: dir.appending(path: "settings")))
    editor.add([dir, other])
    try await settle(editor)
    let first = try #require(editor.gridGroup)
    let second = GroupID.folder(FileID(other))
    editor.moveTile(.rightArrow, columns: 3)
    editor.moveTile(.rightArrow, columns: 3)
    #expect(!editor.canGoBack && !editor.canGoForward)
    editor.openTile()
    editor.navigate(.downArrow)
    #expect(editor.library.selected?.name == "3.jpg")
    editor.showGrid(second)
    editor.showGrid(second)
    #expect(editor.library.selected == nil)
    editor.goBack()
    #expect(editor.gridID == nil && editor.library.selected?.name == "3.jpg")
    editor.goBack()
    #expect(editor.gridID == nil && editor.library.selected?.name == "2.jpg")
    editor.goBack()
    #expect(editor.gridID == first.id && editor.library.selected?.name == "2.jpg")
    #expect(!editor.canGoBack)
    editor.goForward()
    editor.goForward()
    editor.goForward()
    #expect(editor.gridID == second && editor.library.selected == nil)
    #expect(!editor.canGoForward)
    editor.goBack()
    editor.goBack()
    try await settle(editor)
    #expect(editor.store?.photo.name == "2.jpg")
    editor.edit(.add)
    editor.history(redo: false)
    #expect(editor.store?.canRedo == true && editor.canGoForward)
    editor.returnToGrid()
    #expect(!editor.canGoForward)
    editor.goBack()
    try await settle(editor)
    #expect(editor.store?.canRedo == true)
    editor.showGrid(second)
    editor.moveTile(.rightArrow, columns: 3)
    editor.openTile()
    editor.showGrid(first.id)
    editor.remove(second)
    editor.goBack()
    try await settle(editor)
    #expect(editor.store?.photo.name == "2.jpg")
}

@Test @MainActor func browsingHistoryLimit() {
    let editor = Editor()
    for i in 0...100 {
        let group = PhotoGroup(folder: URL(filePath: "/tmp/\(UUID())-\(i)"))
        _ = editor.library.prepare(group)
        editor.showGrid(group.id)
    }
    editor.showGrid(.loose) // Unregistered groups cannot become destinations.
    editor.showGrid(editor.library.groups[0].id)
    for _ in 0..<100 { editor.goBack() }
    #expect(!editor.canGoBack && editor.gridID == editor.library.groups[1].id)
}

@Test @MainActor func tileSizePreference() throws {
    let suite = UUID().uuidString
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let editor = Editor(defaults: defaults)
    #expect(editor.tileSize == .medium)
    for size in TileSize.allCases {
        editor.tileSize = size
        #expect(Editor(defaults: defaults).tileSize == size)
    }
}

@Test @MainActor func individualFilesStillOpenFirstReadablePhoto() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let bad = dir.appendingPathComponent("0.ARW")
    let good = dir.appendingPathComponent("1.jpg")
    try Data("invalid".utf8).write(to: bad)
    try makeFixture(good, type: .jpeg)
    let editor = Editor(repository: EditRepository(directory: dir.appending(path: "settings")))
    editor.add([bad, good])
    try await settle(editor)
    #expect(editor.gridID == nil && editor.library.selected?.url == good)
    #expect(editor.failures.contains(FileID(bad)))
    editor.returnToGrid()
    #expect(editor.gridID == .loose && editor.gridGroup?.photos.count == 2)
}

@Test func thumbnailResolution() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("thumb.jpg")
    try makeFixture(url, type: .jpeg, orientation: 1)
    let thumbnails = Thumbnails()
    let small = try await thumbnails.image(Photo(url), edge: 48)
    let large = try await thumbnails.image(Photo(url), edge: 384)
    #expect(small.width == 48)
    #expect(large.width == 240)
}

@Test @MainActor func editAndSwitchPhotos() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = dir.appendingPathComponent("A.jpg")
    let b = dir.appendingPathComponent("B.heic")
    try makeFixture(a, type: .jpeg)
    try makeFixture(b, type: .heic)
    let original = try Data(contentsOf: a)
    let editor = Editor(repository: EditRepository(directory: dir.appending(path: "settings")))
    editor.add([a, b])
    try await settle(editor)
    editor.edit(.add)
    let store = try #require(editor.store)
    let id = store.selected
    editor.adjusting(true)
    for i in 1...40 {
        editor.edit(.set(id, .exposure, -Double(i) / 10, .ev))
    }
    editor.adjusting(false)
    editor.returnToGrid()
    #expect(editor.developed == nil)
    editor.select(Photo(b))
    try await settle(editor)
    #expect(editor.store?.current.adjusted == false)
    editor.select(Photo(a))
    try await settle(editor)
    #expect(editor.store?.selected == id)
    #expect(store.current.layers[1].values[.exposure] == -4)
    #expect(store.current == store.committed)
    #expect(try Data(contentsOf: a) == original)
}

@Test @MainActor func latestPreviewAndAnalysis() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let first = dir.appendingPathComponent("A.jpg")
    let second = dir.appendingPathComponent("B.heic")
    try makeFixture(first, type: .jpeg)
    try makeFixture(second, type: .heic)
    let editor = Editor(repository: EditRepository(directory: dir.appending(path: "settings")))
    editor.add([first, second])
    try await settle(editor)
    let store = try #require(editor.store)
    editor.adjusting(true)
    for n in 1...15 {
        editor.edit(.set(store.selected, .contrast, Double(n), .relative))
        await Task.yield()
    }
    editor.adjusting(false)
    let revision = store.current.revision
    editor.comparison.toggle(.split)
    editor.comparison.move(to: 0.7)
    editor.showWhites = true
    #expect(store.current.revision == revision)
    editor.select(Photo(second))
    try await settle(editor)
    #expect(editor.comparison == ComparisonState())
    let other = try #require(editor.store)
    editor.comparison.toggle(.before)
    editor.edit(.set(other.selected, .saturation, -100, .relative))
    #expect(editor.histogram == nil)
    #expect(editor.comparison.visible == .normal)
    let end = ContinuousClock.now + .seconds(4)
    while editor.histogram == nil || editor.histogram?.quick == true {
        try #require(ContinuousClock.now < end)
        try await Task.sleep(for: .milliseconds(10))
    }
    let stats = try #require(editor.histogram)
    #expect(stats.count == 240 * 120)
    #expect(stats.red == stats.green && stats.green == stats.blue)
    #expect(editor.store?.current.layers[0].values == [.saturation: -100])
}

@Test @MainActor func restartAfterUndo() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let a = dir.appending(path: "a.jpg")
    let b = dir.appending(path: "b.jpg")
    try makeFixture(a, type: .jpeg)
    try makeFixture(b, type: .jpeg)
    let folder = dir.appending(path: "Edits")
    let editor = Editor(repository: EditRepository(directory: folder))
    editor.add([a, b])
    try await settle(editor)
    let store = try #require(editor.store)
    editor.adjusting(true)
    for i in 1...40 { editor.edit(.set(store.selected, .contrast, Double(i), .relative)) }
    editor.adjusting(false)
    editor.history(redo: false)
    #expect(!store.canUndo && store.canRedo && !store.current.adjusted)
    editor.history(redo: true)
    #expect(store.current.layers.first?.values[.contrast] == 40)
    editor.edit(.toggle(store.selected))
    editor.edit(.add)
    editor.edit(.move(store.selected, 0))
    let saved = store.current.layers
    editor.edit(.delete(store.selected))
    editor.select(Photo(b))
    try await settle(editor)
    #expect(editor.store?.canUndo == false)
    editor.select(Photo(a))
    try await settle(editor)
    editor.history(redo: false)
    #expect(store.current.layers == saved)
    editor.history(redo: false)
    #expect(store.current.layers == Array(saved.reversed()))
    editor.history(redo: true)
    await editor.saves.flush()
    #expect(editor.saves.errors.isEmpty)
    let restarted = Editor(repository: EditRepository(directory: folder))
    restarted.add([a])
    try await settle(restarted)
    let session = try #require(restarted.store)
    #expect(session.current.layers == saved)
    #expect(!session.canUndo && !session.canRedo)
    session.apply(.add)
    session.undo()
    session.apply(.toggle(session.selected))
    #expect(!session.canRedo)
    await restarted.saves.flush()
}

@Test @MainActor func developReopenAndExport() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let folder = dir.appending(path: "settings")
    let other = dir.appending(path: "other")
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
    let url = dir.appending(path: "same.jpg")
    let second = other.appending(path: "same.jpg")
    try makeFixture(url, type: .jpeg)
    try makeFixture(second, type: .jpeg)
    let bytes = try Data(contentsOf: url)
    let photo = Photo(url)
    do {
        let editor = Editor(repository: EditRepository(directory: folder))
        editor.add([url, second])
        editor.select(photo)
        try await settle(editor)
        let store = try #require(editor.store)
        editor.edit(.set(store.selected, .exposure, -1, .ev))
        editor.edit(.add)
        editor.edit(.toggle(store.selected))
        editor.history(redo: false)
        editor.history(redo: true)
        await editor.saves.flush()
        #expect(editor.saves.errors.isEmpty)
    }
    let restarted = Editor(repository: EditRepository(directory: folder))
    restarted.add([second])
    try await settle(restarted)
    #expect(restarted.store?.current.adjusted == false)
    restarted.add([url])
    restarted.select(photo)
    try await settle(restarted)
    let store = try #require(restarted.store)
    #expect(store.current.layers.first?.values[.exposure] == -1)
    #expect(store.current.layers.last?.enabled == false)
    #expect(!store.canUndo && !store.canRedo)
    restarted.comparison.toggle(.before)
    restarted.showWhites = true
    let output = dir.appending(path: "export.jpg")
    let snapshot = JPEGExport(photo: photo, state: store.committed, destination: output, quality: 90)
    restarted.edit(.reset(store.current.layers[0].id, nil))
    try await snapshot.write()
    await restarted.saves.flush()
    let frame = try await Decoder().load(Photo(output), quick: false)
    #expect(frame.image.width == 120 && frame.image.height == 240)
    var pixel = [UInt8](repeating: 0, count: 4)
    Imaging.context.render(CIImage(cgImage: frame.image), toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 5, y: 5, width: 1, height: 1), format: .RGBA8, colorSpace: Imaging.sRGB)
    #expect((170...205).contains(Int(pixel[0])) && pixel[1] < 10 && pixel[2] < 10)
    #expect(try Data(contentsOf: url) == bytes)
}

@Test @MainActor func duplicateLinksKeepActiveEdit() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let original = dir.appending(path: "original.jpg")
    let other = dir.appending(path: "other", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: other, withIntermediateDirectories: false)
    try makeFixture(original, type: .jpeg)
    try FileManager.default.createSymbolicLink(at: other.appending(path: "alias.jpg"), withDestinationURL: original)
    let editor = Editor(repository: EditRepository(directory: dir.appending(path: "settings")))
    editor.add([original])
    try await settle(editor)
    let store = try #require(editor.store)
    editor.edit(.set(store.selected, .exposure, -1, .ev))
    editor.pixels = CGSize(width: 80, height: 80)
    editor.zoom(1)
    let request = editor.library.request
    editor.add([other, original])
    try await settle(editor)
    #expect(editor.library.groups.flatMap(\.photos).count == 1)
    #expect(editor.library.request == request)
    #expect(editor.library.selected?.url == original)
    #expect(editor.viewport.zoom == 1)
    #expect(editor.store === store && store.canUndo)
    await editor.saves.flush()
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LURI_TEST_UNSUPPORTED_RAW"] != nil))
@MainActor func unsupportedCameraRecovery() async throws {
    let path = try #require(ProcessInfo.processInfo.environment["LURI_TEST_UNSUPPORTED_RAW"])
    let raw = URL(fileURLWithPath: path)
    try #require(FileManager.default.isReadableFile(atPath: path) && PhotoFiles.accepts(raw))
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let good = dir.appending(path: "good.jpg")
    try makeFixture(good, type: .jpeg)
    let editor = Editor(repository: EditRepository(directory: dir.appending(path: "settings")))
    editor.add([good, raw])
    try await settle(editor)
    editor.select(Photo(raw))
    try await settle(editor)
    #expect(editor.failure != nil && editor.frame == nil && editor.store == nil)
    #expect(!editor.canExport)
    editor.select(Photo(good))
    try await settle(editor)
    #expect(editor.failure == nil && editor.frame != nil && editor.canExport)
}

@Test @MainActor func libraryRestoresRegistrationsAndRescans() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let album = dir.appending(path: "写真's", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: album, withIntermediateDirectories: false)
    let single = dir.appending(path: "1.jpg")
    try makeFixture(single, type: .jpeg)
    try makeFixture(album.appending(path: "1.jpg"), type: .jpeg)
    let db = LibraryRepository(file: dir.appending(path: "Library.sqlite"))
    let suite = "library-restoration-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let editor = Editor(defaults: defaults, libraryRepository: db)
    editor.add([album, single, single])
    try await settle(editor)
    let id = GroupID.folder(FileID(album))
    editor.setExpanded(id, false)
    editor.moveGroup(.loose, to: id, placement: .before)
    #expect(try db.load().map { $0.url.lastPathComponent } == ["1.jpg", "写真's"])

    try makeFixture(album.appending(path: "2.jpg"), type: .jpeg)
    let restored = Editor(defaults: defaults, libraryRepository: db)
    try await settle(restored)
    try #require(restored.library.groups.map(\.id) == [.loose, id])
    #expect(restored.gridID == .loose)
    #expect(restored.library.groups[0].photos.map(\.name) == ["1.jpg"])
    #expect(restored.library.groups[1].photos.map(\.name) == ["1.jpg", "2.jpg"])
    #expect(!restored.library.groups[1].expanded)
    restored.scan(album)
    try await settle(restored)
    #expect(!restored.library.groups[1].expanded)
    restored.remove(id)
    restored.remove(.loose)
    let empty = Editor(defaults: defaults, libraryRepository: db)
    try await settle(empty)
    #expect(empty.library.groups.isEmpty)
    empty.add([album])
    try await settle(empty)
    #expect(empty.library.groups.first?.expanded == true)
    #expect(FileManager.default.fileExists(atPath: single.path))
    #expect(FileManager.default.fileExists(atPath: album.appending(path: "1.jpg").path))
}

@Test @MainActor func missingRegistrationsCanBeReplaced() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let db = LibraryRepository(file: dir.appending(path: "Library.sqlite"))
    let album = dir.appending(path: "old", directoryHint: .isDirectory)
    let photo = dir.appending(path: "old.jpg")
    try FileManager.default.createDirectory(at: album, withIntermediateDirectories: false)
    try makeFixture(photo, type: .jpeg)
    let suite = "library-replacement-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let first = Editor(defaults: defaults, libraryRepository: db)
    first.add([album, photo])
    try await settle(first)
    let moved = dir.appending(path: "new", directoryHint: .isDirectory)
    let newPhoto = dir.appending(path: "new.jpg")
    try FileManager.default.moveItem(at: album, to: moved)
    try FileManager.default.moveItem(at: photo, to: newPhoto)
    let editor = Editor(defaults: defaults, libraryRepository: db)
    try await settle(editor)
    try #require(editor.library.groups.count == 2)
    #expect(editor.library.groups[0].message != nil)
    let missing = try #require(editor.library.groups[1].missing.first)
    editor.setExpanded(.loose, false)
    editor.setExpanded(editor.library.groups[0].id, false)
    #expect(try db.load().count == 2)
    editor.scan(moved, replacing: editor.library.groups[0].id)
    editor.replaceMissing(missing, with: newPhoto)
    try await settle(editor)
    let restored = Editor(defaults: defaults, libraryRepository: db)
    try await settle(restored)
    try #require(restored.library.groups.map(\.id) == [.folder(FileID(moved)), .loose])
    #expect(restored.library.groups[1].photos.map(\.name) == ["new.jpg"])
    #expect(restored.library.groups[1].missing.isEmpty)
    #expect(restored.library.groups.map(\.expanded) == [false, false])
}

@Test @MainActor func unreadableLibraryIsNotOverwritten() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let file = dir.appending(path: "Library.sqlite")
    let data = Data("invalid database".utf8)
    try data.write(to: file)
    let editor = Editor(libraryRepository: LibraryRepository(file: file))
    await editor.restoration?.value
    #expect(editor.notice != nil)
    editor.add([dir])
    #expect(try Data(contentsOf: file) == data)
}

@Test @MainActor func openingDuringRestoreKeepsRegistrationsAndNavigation() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let album = folder.appending(path: "album", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: album, withIntermediateDirectories: false)
    let first = folder.appending(path: "2.jpg")
    let second = folder.appending(path: "10.jpg")
    for url in [first, second, album.appending(path: "3.jpg")] { try makeFixture(url, type: .jpeg) }
    let db = LibraryRepository(file: folder.appending(path: "Library.sqlite"))
    try db.save([.init(url: first, folder: false, expanded: true),
                 .init(url: album, folder: true, expanded: false)])
    let suite = "library-expansion-migration-\(UUID())"
    let defaults = try #require(UserDefaults(suiteName: suite))
    defer { defaults.removePersistentDomain(forName: suite) }
    let editor = Editor(defaults: defaults, libraryRepository: db)
    editor.add([second, first])
    try await settle(editor)
    #expect(editor.library.groups.map(\.expanded) == [true, false])
    #expect(editor.gridGroup?.photos.map(\.name) == ["2.jpg", "10.jpg"])
    #expect(editor.library.selected == nil)
    let group = GroupID.folder(FileID(album))
    #expect(try db.load().allSatisfy(\.expanded))
    editor.navigate(.downArrow)
    #expect(editor.library.selected?.id == FileID(first))
    editor.navigate(.downArrow)
    #expect(editor.library.selected?.id == FileID(second))
    editor.navigate(.downArrow)
    #expect(editor.cursor == .group(group))
    editor.navigate(.rightArrow)
    editor.navigate(.downArrow)
    #expect(editor.library.selected?.name == "3.jpg")
    editor.navigate(.leftArrow)
    editor.navigate(.upArrow)
    #expect(editor.library.selected?.id == FileID(second))
    editor.setExpanded(.loose, false)
    try await settle(editor)
    let saved = try db.load()
    #expect(saved.map(\.url) == [first, second, album])
    #expect(saved.allSatisfy { $0.expanded })
    let restored = Editor(defaults: defaults, libraryRepository: db)
    try await settle(restored)
    #expect(restored.library.groups.map(\.expanded) == [false, false])
}

@Test @MainActor func stoppedScanDoesNotReplaceNewResults() async throws {
    let folder = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: folder) }
    let editor = Editor()
    for i in 0..<100 { try Data().write(to: folder.appending(path: "\(i).jpg")) }
    let id = GroupID.folder(FileID(folder))
    editor.scan(folder)
    editor.stop(id)
    editor.scan(folder)
    editor.setExpanded(id, false)
    try await settle(editor)
    let group = try #require(editor.gridGroup)
    #expect(group.photos.count == 100 && group.photos[10].name == "10.jpg")
    #expect(group.position(of: group.photos[10].id) == 10)
    #expect(!group.expanded && group.message == nil)
}
