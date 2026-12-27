import SwiftUI
import CoreImage
import UniformTypeIdentifiers
import LURICore

@Observable @MainActor
final class Editor {
    let saves: SaveQueue
    let assistant: any AssistantClient
    var showAssistant = false
    var showSettings = false
    var disclosed = false
    private var conversations: [FileID: Conversation] = [:]
    private var statsKey: (FileID, Int)?
    var chat: Conversation? {
        guard let store else { return nil }
        return conversations[store.photo.id]
    }

    var agentLimit: Int {
        didSet { defaults.set(agentLimit, forKey: "agentLimit") }
    }

    func send(retry: Bool = false, automatic: Bool = false) {
        guard crop == nil, let store, let chat, let renderer else { return }
        let stats = statsKey?.0 == store.photo.id && statsKey?.1 == store.current.revision ? histogram : nil
        let auto = retry ? chat.retryAutomatic : automatic
        var text = retry ? chat.retry ?? "" : chat.draft
        if !retry && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            if chat.reference != nil { text = ReferenceImage.defaultGoal }
            else if auto { text = DevelopmentAgent.defaultGoal }
        }
        if !retry { chat.retry = nil }
        disclosed = true
        chat.start(text, editor: self, store: store, renderer: renderer, histogram: stats, client: assistant, agentLimit: auto ? agentLimit : nil)
    }
    var exportTask: Task<Void, Never>?
    var exported: URL?
    var library = Library()
    var frame: Frame?
    private(set) var stores: [FileID: EditorStore] = [:]
    var crop: CropSession?
    private(set) var fullPreview: CIImage?
    private var quickPreview: CIImage?
    private var quickCrop: CropRect?
    var displayCrop: CropRect? {
        if crop != nil { return nil }
        if loading { return quickCrop }
        return store?.current.crop
    }
    var displaySize: CGSize? { displayCrop?.size ?? frame?.metadata.size }
    var developed: CIImage? { fullPreview?.applyingCrop(displayCrop) ?? quickPreview }
    var comparison = ComparisonState()
    var showBlacks = false
    var showWhites = false
    private(set) var histogram: Histogram?
    private let analyzer = Analyzer()
    @ObservationIgnored private var analysis: Task<Void, Never>?
    @ObservationIgnored private weak var activeSession: EditorStore?
    var inputActive = false
    @ObservationIgnored private var dragPreview: DragPreview?
    @ObservationIgnored private var renderer: PreviewRenderer?
    @ObservationIgnored private var preview: Task<Void, Never>?

    var store: EditorStore? {
        guard !loading, frame != nil, let photo = library.selected else { return nil }
        return stores[photo.id]
    }

    func history(redo: Bool) {
        guard crop == nil, let store, !store.dragging else { return }
        let previous = store.current.crop
        if redo { store.redo() } else { store.undo() }
        if previous != store.current.crop { fit() }
        comparison.edited()
        refreshPreview(store)
    }

    func relink() {
        let panel = NSOpenPanel()
        panel.title = "移動した原本を選択"
        panel.allowedContentTypes = [.jpeg, .heic, .heif, .rawImage]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let photo = Photo(url)
        Task {
            do {
                let full = try await decoder.load(photo, quick: false)
                await saves.flush()
                guard stores[photo.id]?.canUndo != true, saves.errors[photo.id] == nil else {
                    notice = "編集中の写真には再指定できません。"
                    return
                }
                try await saves.repository.relink(photo, baseline: full.metadata.baseline)
                stores[photo.id] = nil
                add([url])
                select(photo)
            } catch { notice = error.localizedDescription }
        }
    }

    @ObservationIgnored private var dragSeries: DragSeries?
    @ObservationIgnored private(set) var presentation: PresentationSample?

    func edit(_ action: Edit, aiTimer: QualityMetrics.Timer? = nil) {
        guard crop == nil, let store else { return }
        let previous = store.current.crop
        let timer = store.dragging ? QualityMetrics.Timer() : aiTimer
        guard store.apply(action) else { return }
        if previous != store.current.crop { fit() }
        comparison.edited()
        refreshPreview(store, sample: timer.map { PresentationSample($0, series: dragSeries) })
    }

    func adjusting(_ active: Bool) {
        guard let store else { return }
        if active {
            if QualityMetrics.enabled && !store.dragging {
                dragSeries = DragSeries()
                print("LURI drag layers=\(store.current.layers.filter(\.enabled).count) index=\(store.index)")
            }
            store.beginDrag()
        } else if store.dragging {
            dragSeries = nil
            store.finishDrag()
            refreshPreview(store)
        }
    }

    private func clearPreview() {
        if let session = activeSession { conversations[session.photo.id]?.stop() }
        presentation = nil
        dragSeries = nil
        statsKey = nil
        comparison = ComparisonState()
        activeSession?.finishDrag()
        activeSession = nil
        preview?.cancel()
        preview = nil
        analysis?.cancel()
        analysis = nil
        histogram = nil
        renderer = nil
        dragPreview = nil
        fullPreview = nil
        quickPreview = nil
        quickCrop = nil
        inputActive = false
    }

    private func refreshPreview(_ store: EditorStore, sample: PresentationSample? = nil) {
        guard let renderer, let request = library.request else { return }
        preview?.cancel()
        analysis?.cancel()
        histogram = nil
        let state = store.current
        if store.dragging, let dragPreview {
            presentation = sample
            let result = dragPreview.render(state)
            fullPreview = result
            quickPreview = nil
            analyze(result, state: state, store: store, quick: true)
            return
        }
        preview = Task {
            do {
                var uncropped = state
                uncropped.crop = nil
                let result = try await renderer.render(uncropped)
                guard !Task.isCancelled, library.request == request,
                      store.current.revision == state.revision, !store.dragging else { return }
                presentation = sample
                fullPreview = result
                quickPreview = nil
                analyze(result, state: state, store: store, quick: false)
            } catch {
                if !Task.isCancelled { notice = "プレビューを更新できませんでした。" }
            }
        }
    }

    private func analyze(_ result: CIImage, state: Development, store: EditorStore, quick: Bool) {
        analysis = Task(priority: .utility) {
            let stats = try? await analyzer.analyze(result.applyingCrop(state.crop), quick: quick)
            guard !Task.isCancelled else { return }
            analysis = nil
            guard self.store === store, store.dragging == quick,
                  store.current.revision == state.revision else { return }
            statsKey = (store.photo.id, state.revision)
            histogram = stats
        }
    }

    var viewport = Viewport()
    private(set) var viewportAnimationID: UInt64 = 0
    var pixels = CGSize.zero
    var loading = false
    var failure: String?
    var failures: Set<FileID> = []
    var highlight: GroupID?
    var cursor: Row?
    var notice: String?
    var sidebar: NavigationSplitViewVisibility = .all
    var inspector = true
    private(set) var gridID: GroupID?
    private let libraryRepository: LibraryRepository?
    private var libraryLoaded = false
    private let defaults: UserDefaults
    var tileSize: TileSize {
        didSet { defaults.set(tileSize.rawValue, forKey: "tileSize") }
    }
    let thumbnails = Thumbnails()
    private let decoder = Decoder()
    @ObservationIgnored private(set) var selectionTime: CFTimeInterval = 0
    @ObservationIgnored private var render: Task<Void, Never>?
    @ObservationIgnored private var scans: [GroupID: Task<Void, Never>] = [:]
    @ObservationIgnored private var contents: [GroupID: [FileID: Photo]] = [:]
    @ObservationIgnored private var emphasis: Task<Void, Never>?
    private var autoCollapsed = false

    enum Row: Hashable { case group(GroupID), photo(FileID) }

    init(defaults: UserDefaults = .standard, repository: EditRepository = EditRepository(),
         assistant: any AssistantClient = CodexClient(), libraryRepository: LibraryRepository? = nil) {
        self.assistant = assistant
        self.libraryRepository = libraryRepository
        saves = SaveQueue(repository)
        self.defaults = defaults
        let limit = defaults.integer(forKey: "agentLimit")
        agentLimit = DevelopmentAgent.limits.contains(limit) ? limit : DevelopmentAgent.defaultLimit
        tileSize = defaults.string(forKey: "tileSize").flatMap(TileSize.init) ?? .medium
        if let libraryRepository { restoreLibrary(from: libraryRepository) }
    }

    var gridGroup: PhotoGroup? {
        guard let gridID, let index = library.index(of: gridID) else { return nil }
        return library.groups[index]
    }

    func showGrid(_ id: GroupID) {
        guard let index = library.index(of: id), resolveCrop() else { return }
        clearPreview()
        render?.cancel()
        gridID = id
        cursor = .group(id)
        frame = nil
        loading = false
        failure = nil
        let photos = library.groups[index].photos
        library.selectTile(photos.first { $0.id == library.selected?.id } ?? photos.first)
    }

    func returnToGrid() {
        guard let selected = library.selected,
              let group = library.groups.first(where: { $0.photos.contains { $0.id == selected.id } }) else { return }
        showGrid(group.id)
    }

    func openTile() {
        guard gridID != nil, let photo = library.selected else { return }
        select(photo)
    }

    func moveTile(_ direction: KeyEquivalent, columns: Int) {
        guard let photos = gridGroup?.photos, !photos.isEmpty, columns > 0 else { return }
        guard let current = photos.firstIndex(where: { $0.id == library.selected?.id }) else {
            library.selectTile(photos.first)
            return
        }
        let next: Int
        switch direction {
        case .leftArrow: next = current - 1
        case .rightArrow: next = current + 1
        case .upArrow: next = current - columns
        case .downArrow:
            guard (current / columns + 1) * columns < photos.count else { return }
            next = min(current + columns, photos.count - 1)
        default: return
        }
        if photos.indices.contains(next) { library.selectTile(photos[next]) }
    }

    func open() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.folder] + PhotoFiles.inputTypes
        panel.begin { [weak self] result in
            if result == .OK { self?.add(panel.urls) }
        }
    }

    func add(_ urls: [URL]) {
        notice = nil
        var loose: [Photo] = []
        var addedFolder = false
        for url in urls where url.isFileURL {
            if url.hasDirectoryPath || (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                startScan(url)
                addedFolder = true
            } else if PhotoFiles.accepts(url) {
                loose.append(Photo(url))
            } else {
                notice = "JPEG・HEIF・RAW またはフォルダを選んでください。"
            }
        }
        if !loose.isEmpty {
            let i = library.prepare(PhotoGroup(folder: nil))
            let added = Set(loose.map { $0.url.path })
            library.groups[i].missing.removeAll { added.contains($0.path) }
            library.append(loose, to: i)
            library.finish(i, contents: [:])
            if library.groups[i].photos.isEmpty && library.groups[i].missing.isEmpty {
                library.remove(i)
                notice = "この写真はすでに一覧にあります。"
            } else {
                emphasize(.loose)
            }
        }
        if addedFolder || !loose.isEmpty { saveLibrary() }
        firstAvailable()
    }

    private func emphasize(_ id: GroupID) {
        emphasis?.cancel()
        highlight = id
        emphasis = Task {
            try? await Task.sleep(for: .seconds(1.4))
            if !Task.isCancelled { highlight = nil }
        }
    }

    func scan(_ folder: URL, replacing oldID: GroupID? = nil) {
        startScan(folder, replacing: oldID)
        saveLibrary()
    }

    private func startScan(_ folder: URL, replacing oldID: GroupID? = nil, restoredExpansion: Bool? = nil) {
        let folder = folder.standardizedFileURL.resolvingSymlinksInPath()
        let group = PhotoGroup(folder: folder)
        let id = group.id
        let initial = library.groups.isEmpty
        let previous = oldID ?? library.groups.first { $0.folder?.path == folder.path }?.id
        var position: Int?
        var expanded = restoredExpansion ?? true
        if let previous, previous != id, let index = library.index(of: previous) {
            guard library.index(of: id) == nil else {
                notice = "このフォルダはすでに一覧にあります。"
                return
            }
            guard resolveCrop() else { return }
            stop(previous)
            position = index
            expanded = library.groups[index].expanded
            failures.subtract(library.groups[index].photos.map(\.id))
            library.remove(index)
            if cursor == .group(previous) { cursor = .group(id) }
            if gridID == previous { gridID = id }
        }
        stop(id)
        let inserted = library.prepare(group)
        if let position {
            library.moveGroup(id, to: position)
        }
        let i = position ?? inserted
        library.groups[i].expanded = expanded
        if initial && restoredExpansion == nil { showGrid(id) }
        failures.subtract(library.groups[i].photos.map(\.id))
        library.groups[i].scanning = true
        contents[id] = [:]
        if restoredExpansion == nil { emphasize(id) }
        scans[id] = Task {
            do {
                try await PhotoFiles.scan(folder) { [weak self] photos in
                    await self?.receive(photos, id: id)
                }
                try Task.checkCancellation()
                guard let index = library.index(of: id) else { return }
                let batch = contents.removeValue(forKey: id) ?? [:]
                let before = library.selected
                // A different folder can contain a link to the selected original.
                let ownsSelection = before.map { selected in
                    library.groups[index].photos.contains { $0.id == selected.id }
                } ?? false
                if ownsSelection, let before, batch[before.id] != before, !resolveCrop() {
                    library.groups[index].scanning = false
                    scans[id] = nil
                    return
                }
                library.finish(index, contents: batch)
                if library.groups[index].photos.isEmpty {
                    library.groups[index].message = batch.isEmpty ? "直下に対応写真がありません" : "すべて追加済みです"
                }
                if let before, batch[before.id] == nil, library.selected == nil {
                    failures.remove(before.id)
                }
                if ownsSelection, gridID == nil, let before, let updated = batch[before.id], before != updated || failure != nil {
                    select(updated, preserveZoom: true)
                }
            } catch {
                guard !Task.isCancelled, let index = library.index(of: id) else { return }
                library.groups[index].scanning = false
                library.groups[index].message = "読み込めません。アクセス権を確認してください。"
                contents[id] = nil
            }
            scans[id] = nil
            firstAvailable()
        }
    }

    private func receive(_ photos: [Photo], id: GroupID) {
        guard !Task.isCancelled, let i = library.index(of: id) else { return }
        for photo in photos {
            if let selected = library.selected, selected.id == photo.id,
               contents[id]?[photo.id]?.url == selected.url { continue }
            contents[id, default: [:]][photo.id] = photo
        }
        library.append(photos, to: i)
    }

    func stop(_ id: GroupID) {
        scans.removeValue(forKey: id)?.cancel()
        contents[id] = nil
        if let i = library.index(of: id) {
            library.groups[i].scanning = false
            library.groups[i].message = "読み込みを中止しました"
        }
    }

    func remove(_ id: GroupID) {
        guard let i = library.index(of: id), resolveCrop() else { return }
        stop(id)
        failures.subtract(library.groups[i].photos.map(\.id))
        library.remove(i)
        saveLibrary()
        if gridID == id {
            gridID = nil
            cursor = nil
            if let next = library.groups.first { showGrid(next.id) }
        }
        firstAvailable()
    }

    func firstAvailable() {
        if let group = gridGroup {
            let photos = group.photos
            if let selected = library.selected, let current = photos.first(where: { $0.id == selected.id }) {
                if current != selected { library.selectTile(current) }
            } else if !group.scanning {
                library.selectTile(photos.first)
            }
            return
        }
        guard library.selected == nil else { return }
        clearPreview()
        render?.cancel()
        frame = nil
        failure = nil
        loading = false
        for group in library.groups {
            if group.scanning { return }
            if let photo = group.photos.first(where: { !failures.contains($0.id) }) {
                select(photo, automatically: true)
                return
            }
        }
        if !failures.isEmpty { failure = "開ける写真がありません。別の写真を選んでください。" }
    }

    func select(_ photo: Photo, automatically: Bool = false, preserveZoom: Bool = false) {
        guard resolveCrop() else { return }
        clearPreview()
        render?.cancel()
        gridID = nil
        selectionTime = CACurrentMediaTime()
        let ticket = library.select(photo)
        cursor = .photo(photo.id)
        if !preserveZoom { fit(animated: false) }
        frame = nil
        failure = nil
        loading = true
        render = Task {
            // Reopening an edited photo must not flash the camera preview.
            let previous = stores[photo.id]
            let cachedState: Development?
            if previous?.photo == photo { cachedState = previous?.committed }
            else { cachedState = try? await saves.repository.load(photo, thumbnail: true) }
            guard !Task.isCancelled, library.request == ticket else { return }
            if let edits = cachedState, edits.adjusted {
                if let cached = try? await thumbnails.image(photo, edge: 768, edits: edits),
                   let quick = try? await decoder.load(photo, quick: true) {
                    guard !Task.isCancelled, library.request == ticket else { return }
                    quickCrop = edits.crop
                    quickPreview = CIImage(cgImage: cached)
                    frame = quick
                }
            } else if let quick = try? await decoder.load(photo, quick: true) {
                guard !Task.isCancelled, library.request == ticket else { return }
                frame = quick
            }
            do {
                let full = try await decoder.load(photo, quick: false)
                guard !Task.isCancelled, library.request == ticket else { return }
                frame = full
                if stores[photo.id]?.photo != photo {
                    let baseline = full.metadata.baseline
                    let restored: Development?
                    do {
                        restored = try await saves.repository.load(photo, baseline: baseline)
                    } catch {
                        guard !Task.isCancelled, library.request == ticket else { return }
                        notice = "編集設定を復元できません。\(error.localizedDescription)"
                        loading = false
                        stores[photo.id] = nil
                        return
                    }
                    guard !Task.isCancelled, library.request == ticket else { return }
                    let session = EditorStore(photo: photo, initialKelvin: baseline?.temperature, restored: restored)
                    session.onCommit = { [saves] state in
                        saves.enqueue(.init(photo: photo, state: state, baseline: baseline))
                    }
                    conversations[photo.id] = Conversation(photo: photo, repository: libraryRepository)
                    stores[photo.id] = session
                }
                activeSession = stores[photo.id]
                renderer = PreviewRenderer(full)
                dragPreview = DragPreview(full)
                failures.remove(photo.id)
                loading = false
                if let store { refreshPreview(store) }
            } catch {
                guard !Task.isCancelled, library.request == ticket else { return }
                failures.insert(photo.id)
                quickPreview = nil
                frame = nil
                loading = false
                failure = error.localizedDescription
                if automatically {
                    library.select(nil)
                    firstAvailable()
                }
            }
        }
    }

    func navigate(_ direction: KeyEquivalent) {
        let rows: [Row] = library.groups.flatMap { group in
            [.group(group.id)] + (group.expanded ? group.photos.map { .photo($0.id) } : [])
        }
        guard !rows.isEmpty else { return }
        let current = cursor.flatMap { rows.firstIndex(of: $0) } ?? 0
        if direction == .leftArrow || direction == .rightArrow {
            for group in library.groups
            where rows[current] == .group(group.id) || group.photos.contains(where: { rows[current] == .photo($0.id) }) {
                cursor = .group(group.id)
                withAnimation(.easeInOut(duration: 0.18)) {
                    setExpanded(group.id, direction == .rightArrow)
                }
                return
            }
        }
        let next = min(rows.count - 1, max(0, current + (direction == .upArrow ? -1 : 1)))
        if case let .photo(id) = rows[next],
           let photo = library.groups.lazy.flatMap(\.photos).first(where: { $0.id == id }) { select(photo) }
        else { cursor = rows[next] }
    }

    func moveGroup(_ id: GroupID, to target: GroupID, placement: GroupInsertion) {
        guard library.moveGroup(id, relativeTo: target, placement: placement) else { return }
        saveLibrary()
    }

    func resize(_ width: CGFloat) {
        if width < 860 && sidebar != .detailOnly {
            sidebar = .detailOnly
            autoCollapsed = true
        } else if width >= 860 && autoCollapsed {
            sidebar = .all
            autoCollapsed = false
        }
    }

    func fit(animated: Bool = true) {
        let next = Viewport()
        guard next != viewport else { return }
        viewport = next
        if animated { viewportAnimationID &+= 1 }
    }
    func step(_ factor: CGFloat, animated: Bool = true) {
        guard crop == nil, let displaySize else { return }
        zoom(viewport.scale(displaySize, in: pixels) * factor, animated: animated)
    }
    func zoom(_ value: CGFloat, at point: CGPoint? = nil, animated: Bool = true) {
        guard crop == nil, let displaySize, pixels.width > 0, pixels.height > 0 else { return }
        let previous = viewport
        viewport.magnify(to: value, at: point ?? CGPoint(x: pixels.width / 2, y: pixels.height / 2),
                         image: displaySize, view: pixels)
        if animated && viewport != previous { viewportAnimationID &+= 1 }
    }
}

extension Editor {
    private func restoreLibrary(from repository: LibraryRepository) {
        do {
            let entries = try repository.load()
            let loose = entries.filter { !$0.folder }
            for entry in entries {
                if entry.folder {
                    startScan(entry.url, restoredExpansion: entry.expanded)
                } else if library.index(of: .loose) == nil {
                    let index = library.prepare(PhotoGroup(folder: nil))
                    for photo in loose {
                        if FileManager.default.isReadableFile(atPath: photo.url.path),
                           (try? photo.url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                            library.append([Photo(photo.url)], to: index)
                        } else {
                            library.groups[index].missing.append(photo.url)
                        }
                    }
                    library.finish(index, contents: [:])
                    library.groups[index].expanded = entry.expanded
                }
            }
            if let first = library.groups.first { showGrid(first.id) }
            libraryLoaded = true
        } catch {
            // Do not replace an unreadable library with an empty snapshot.
            notice = "写真一覧を復元できませんでした。今回は一覧の変更を保存しません。"
        }
    }

    private func saveLibrary() {
        guard libraryLoaded, let libraryRepository else { return }
        let entries = library.groups.flatMap { group -> [LibraryRepository.Entry] in
            if let folder = group.folder {
                return [.init(url: folder, folder: true, expanded: group.expanded)]
            }
            return (group.photos.map(\.url) + group.missing).map {
                .init(url: $0, folder: false, expanded: group.expanded)
            }
        }
        do {
            try libraryRepository.save(entries)
        } catch {
            notice = "写真一覧の変更を保存できませんでした。保存先の空き容量とアクセス権を確認してください。"
        }
    }

    func setExpanded(_ id: GroupID, _ expanded: Bool) {
        guard let index = library.index(of: id) else { return }
        library.groups[index].expanded = expanded
        saveLibrary()
    }

    func chooseReplacement(folder: GroupID? = nil, photo: URL? = nil) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = folder != nil
        panel.canChooseFiles = photo != nil
        panel.allowedContentTypes = folder != nil ? [.folder] : PhotoFiles.inputTypes
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url, let self else { return }
            if let folder, library.index(of: folder) != nil {
                scan(url, replacing: folder)
            } else if let photo {
                replaceMissing(photo, with: url)
            }
        }
    }

    func replaceMissing(_ photo: URL, with replacement: URL?) {
        guard let i = library.index(of: .loose), library.groups[i].missing.contains(photo) else { return }
        if let replacement {
            let item = Photo(replacement)
            guard !library.groups.contains(where: { $0.photos.contains(where: { $0.id == item.id }) }) else {
                notice = "この写真はすでに一覧にあります。"
                return
            }
            library.append([item], to: i)
            library.finish(i, contents: [:])
        }
        library.groups[i].missing.removeAll { $0 == photo }
        if library.groups[i].photos.isEmpty && library.groups[i].missing.isEmpty {
            remove(.loose)
        } else {
            saveLibrary()
            firstAvailable()
        }
    }
}
