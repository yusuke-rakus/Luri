import SwiftUI
import CoreImage
import UniformTypeIdentifiers
import LURICore

@Observable @MainActor
final class Editor {
    private static let assistantEnabledKey = "assistantEnabled"

    var copiedLayer: AdjustmentLayer?
    let saves: SaveQueue
    let assistant: any AssistantClient
    private let loadReference: Conversation.LoadReference
    var showAssistant = false {
        didSet { if !showAssistant { chat?.releaseHistory() } }
    }
    var showSettings = false
    var browsingSwipe: BrowsingSwipe?
    var disclosed = false
    private var conversations: [FileID: Conversation] = [:]
    @ObservationIgnored private var analyzedState: Development?
    var chat: Conversation? {
        guard let store else { return nil }
        return conversations[store.photo.id]
    }

    var inference: InferenceSettings {
        didSet {
            defaults.set(inference.model, forKey: "assistantModel")
            defaults.set(inference.effort, forKey: "assistantEffort")
        }
    }
    private(set) var models: [AssistantModel] = []
    private(set) var modelError: String?
    private(set) var loadingModels = false
    @ObservationIgnored private var modelLoad: Task<Void, Never>?
    @ObservationIgnored private var assistantShutdown: Task<Void, Never>?

    var assistantEnabled: Bool {
        didSet {
            guard assistantEnabled != oldValue else { return }
            defaults.set(assistantEnabled, forKey: Self.assistantEnabledKey)
            if !assistantEnabled { disconnectAssistant() }
        }
    }

    var resolvedInference: InferenceSettings? {
        guard assistantEnabled, !loadingModels, let value = inference.resolved(in: models) else { return nil }
        return InferenceSettings(model: value.model, effort: value.effort)
    }

    func loadModels() async {
        guard assistantEnabled, chat?.busy != true || models.isEmpty else { return }
        if let modelLoad {
            await modelLoad.value
            return
        }
        loadingModels = true
        models = []
        modelError = nil
        let load = Task { [weak self, assistant, assistantShutdown] in
            await assistantShutdown?.value
            guard !Task.isCancelled else { return }
            let result: Result<[AssistantModel], any Error>
            do { result = .success(try await assistant.models()) }
            catch { result = .failure(error) }
            guard !Task.isCancelled, let self else { return }
            switch result {
            case .success(let models): self.models = models
            case .failure(let error): modelError = error.localizedDescription
            }
            loadingModels = false
            modelLoad = nil
        }
        modelLoad = load
        await load.value
    }

    private func disconnectAssistant() {
        for conversation in conversations.values { conversation.stop() }
        if showAssistant { showAssistant = false }
        let load = modelLoad
        load?.cancel()
        modelLoad = nil
        loadingModels = false
        models = []
        modelError = nil
        assistantShutdown = Task { [assistant, previousShutdown = assistantShutdown] in
            await previousShutdown?.value
            await assistant.shutdown()
            await load?.value
        }
    }

    func invalidateModels() {
        models = []
        Task { await loadModels() }
    }

    var agentLimit: Int {
        didSet { defaults.set(agentLimit, forKey: "agentLimit") }
    }

    func send(retry: Bool = false, choice: Int? = nil) {
        guard crop == nil, let store, let chat, chat.ready, let renderer, let resolvedInference else { return }
        let stats = analyzedState?.revision == store.current.revision ? histogram : nil
        let text: String
        if let choice, let followUp = chat.followUp, followUp.choices.indices.contains(choice) {
            text = followUp.choices[choice].title
        } else {
            text = (retry ? chat.retry ?? "" : chat.draft).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !text.isEmpty else { return }
        if !retry { chat.retry = nil }
        disclosed = true
        chat.start(text, editor: self, store: store, renderer: renderer, histogram: stats, client: assistant,
                   inference: resolvedInference, agentLimit: agentLimit, choice: choice, loadReference: loadReference)
    }
    var exportTask: Task<Void, Never>?
    var exported: URL?
    var library = Library()
    var frame: Frame?
    private(set) var stores: [FileID: EditorStore] = [:]
    var maskSession: MaskSession?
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
        maskSession?.stroke = []
        if redo { store.redo() } else { store.undo() }
        if let session = maskSession, session.index != nil, session.selected == nil {
            session.index = session.style.masks.indices.last
        }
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
                await restoration?.value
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
        maskSession = nil
        if let session = activeSession, let chat = conversations[session.photo.id] {
            chat.stop()
            chat.releaseHistory()
        }
        presentation = nil
        dragSeries = nil
        analyzedState = nil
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
        let state = store.current
        if !store.dragging, let analyzedState, state.hasSameRendering(as: analyzedState) {
            self.analyzedState = state
            return
        }
        preview?.cancel()
        analysis?.cancel()
        analyzedState = nil
        histogram = nil
        let drag = store.dragging ? dragPreview : nil
        func present(_ result: CIImage) {
            presentation = sample
            fullPreview = result
            quickPreview = nil
            analyze(result, state: state, store: store, quick: drag != nil)
        }
        if let result = drag?.renderImmediately(state) {
            present(result)
            return
        }
        preview = Task {
            do {
                let result: CIImage
                if let drag {
                    result = try await drag.renderAnalyzed(state)
                } else {
                    result = try await renderer.render(state, includeMargins: true)
                }
                guard !Task.isCancelled, library.request == request, self.store === store,
                      store.current.revision == state.revision, store.dragging == (drag != nil) else { return }
                present(result)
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
            if !quick, stats != nil { analyzedState = state }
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
    private(set) var restoration: Task<Void, Never>?
    @ObservationIgnored private var pendingURLs: [URL] = []
    private let defaults: UserDefaults
    private static let groupExpansionKey = "libraryGroupExpansion"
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

    private struct Visit {
        let row: Row
        let tile: FileID?
    }

    private var backVisits: [Visit] = []
    private var forwardVisits: [Visit] = []

    // The sidebar cursor can move independently of the displayed photo.
    private var currentVisit: Visit? {
        if let gridID { return Visit(row: .group(gridID), tile: library.selected?.id) }
        return library.selected.map { Visit(row: .photo($0.id), tile: nil) }
    }

    private func recordDeparture(to row: Row) {
        guard let currentVisit, currentVisit.row != row else { return }
        backVisits.append(currentVisit)
        if backVisits.count > 100 { backVisits.removeFirst() }
        forwardVisits.removeAll()
    }

    private func photo(for id: FileID) -> Photo? {
        for group in library.groups {
            if let index = group.position(of: id) { return group.photos[index] }
        }
        return nil
    }

    private func pruneVisits() {
        func missing(_ visit: Visit) -> Bool {
            switch visit.row {
            case .group(let id): return library.index(of: id) == nil
            case .photo(let id): return photo(for: id) == nil
            }
        }
        backVisits.removeAll { missing($0) }
        forwardVisits.removeAll { missing($0) }
    }

    private func destination(in visits: [Visit]) -> Int? {
        guard !showSettings, let currentVisit else { return nil }
        return visits.lastIndex { $0.row != currentVisit.row }
    }

    var canGoBack: Bool { destination(in: backVisits) != nil }
    var canGoForward: Bool { destination(in: forwardVisits) != nil }

    func goBack() { revisit(forward: false) }
    func goForward() { revisit(forward: true) }

    private func revisit(forward: Bool) {
        let visits = forward ? forwardVisits : backVisits
        guard let index = destination(in: visits), let currentVisit, resolveCrop() else { return }
        let visit = visits[index]
        switch visit.row {
        case .group(let id):
            guard let i = library.index(of: id) else { return }
            let group = library.groups[i]
            let tile = visit.tile.flatMap { group.position(of: $0) }.map { group.photos[$0] }
            displayGrid(id, selection: tile)
        case .photo(let id):
            guard let photo = photo(for: id) else { return }
            loadPhoto(photo, automatically: false, preserveZoom: false)
        }
        if forward {
            forwardVisits.removeSubrange(index...)
            backVisits.append(currentVisit)
        } else {
            backVisits.removeSubrange(index...)
            forwardVisits.append(currentVisit)
        }
    }

    init(defaults: UserDefaults = .standard, repository: EditRepository = EditRepository(),
         assistant: any AssistantClient = CodexClient(), libraryRepository: LibraryRepository? = nil,
         loadReference: @escaping Conversation.LoadReference = { try await ReferenceLoader.link($0, imageOnly: $1) }) {
        inference = InferenceSettings(model: defaults.string(forKey: "assistantModel"),
                                      effort: defaults.string(forKey: "assistantEffort"))
        self.assistant = assistant
        self.loadReference = loadReference
        self.libraryRepository = libraryRepository
        saves = SaveQueue(repository)
        self.defaults = defaults
        defaults.register(defaults: [Self.assistantEnabledKey: false])
        assistantEnabled = defaults.bool(forKey: Self.assistantEnabledKey)
        let limit = defaults.integer(forKey: "agentLimit")
        agentLimit = DevelopmentAgent.limits.contains(limit) ? limit : DevelopmentAgent.defaultLimit
        tileSize = defaults.string(forKey: "tileSize").flatMap(TileSize.init) ?? .medium
        if let libraryRepository { restoreLibrary(from: libraryRepository) }
    }

    var gridGroup: PhotoGroup? {
        guard let gridID, let index = library.index(of: gridID) else { return nil }
        return library.groups[index]
    }

    func showGrid(_ id: GroupID, selection: Photo? = nil) {
        guard library.index(of: id) != nil, resolveCrop() else { return }
        recordDeparture(to: .group(id))
        displayGrid(id, selection: selection)
    }

    private func displayGrid(_ id: GroupID, selection: Photo?) {
        clearPreview()
        render?.cancel()
        gridID = id
        cursor = .group(id)
        frame = nil
        loading = false
        failure = nil
        library.selectTile(selection)
    }

    func returnToGrid() {
        guard let selected = library.selected,
              let group = library.groups.first(where: { $0.position(of: selected.id) != nil }) else { return }
        showGrid(group.id, selection: selected)
    }

    func openTile() {
        guard gridID != nil, let photo = library.selected else { return }
        select(photo)
    }

    func moveTile(_ direction: KeyEquivalent, columns: Int) {
        guard let group = gridGroup, !group.photos.isEmpty, columns > 0 else { return }
        let photos = group.photos
        guard let current = library.selected.flatMap({ group.position(of: $0.id) }) else {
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
        guard restoration == nil else {
            pendingURLs.append(contentsOf: urls)
            return
        }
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
            library.sortLoosePhotos(i)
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

    private func startScan(_ folder: URL, replacing oldID: GroupID? = nil) {
        let folder = folder.standardizedFileURL.resolvingSymlinksInPath()
        let group = PhotoGroup(folder: folder)
        let id = group.id
        let initial = library.groups.isEmpty
        let previous = oldID ?? library.groups.first { $0.folder?.path == folder.path }?.id
        var position: Int?
        var expanded: Bool?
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
            pruneVisits()
            if cursor == .group(previous) { cursor = .group(id) }
            if gridID == previous { gridID = id }
        }
        stop(id)
        let inserted = library.prepare(group)
        if let position {
            library.moveGroup(id, to: position)
        }
        let i = position ?? inserted
        if let expanded { library.groups[i].expanded = expanded }
        if initial { showGrid(id) }
        emphasize(id)
        scanContents(folder, at: i)
    }

    private func scanContents(_ folder: URL, at i: Int) {
        let id = library.groups[i].id
        if !failures.isEmpty { failures.subtract(library.groups[i].photos.lazy.map(\.id)) }
        library.groups[i].scanning = true
        contents[id] = [:]
        scans[id] = Task {
            do {
                try await PhotoFiles.scan(folder) { [weak self] photos in
                    await self?.receive(photos, id: id)
                }
                try Task.checkCancellation()
                guard let originalIndex = library.index(of: id) else { return }
                let batch = contents.removeValue(forKey: id) ?? [:]
                let listing = try await library.groups[originalIndex].scanResult(contents: batch)
                try Task.checkCancellation()
                guard let index = library.index(of: id) else { return }
                let before = library.selected
                // A different folder can contain a link to the selected original.
                let ownsSelection = before.map { selected in
                    library.groups[index].position(of: selected.id) != nil
                } ?? false
                if ownsSelection, let before, batch[before.id] != before, !resolveCrop() {
                    library.groups[index].scanning = false
                    scans[id] = nil
                    return
                }
                library.finish(index, listing: listing)
                pruneVisits()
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
        if !failures.isEmpty { failures.subtract(library.groups[i].photos.lazy.map(\.id)) }
        library.remove(i)
        pruneVisits()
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
            if let selected = library.selected, let position = group.position(of: selected.id) {
                let current = group.photos[position]
                if current != selected { library.selectTile(current) }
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
        if !automatically { recordDeparture(to: .photo(photo.id)) }
        loadPhoto(photo, automatically: automatically, preserveZoom: preserveZoom)
    }

    private func loadPhoto(_ photo: Photo, automatically: Bool, preserveZoom: Bool) {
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
        let groups = library.groups
        guard !groups.isEmpty else { return }
        var section = 0
        var position = -1  // The header precedes the first photo.
        switch cursor {
        case .group(let id):
            section = library.index(of: id) ?? 0
        case .photo(let id):
            for i in groups.indices where groups[i].expanded {
                if let row = groups[i].position(of: id) {
                    section = i
                    position = row
                    break
                }
            }
        case nil: break
        }
        if direction == .leftArrow || direction == .rightArrow {
            let id = groups[section].id
            cursor = .group(id)
            withAnimation(.easeInOut(duration: 0.18)) { setExpanded(id, direction == .rightArrow) }
            return
        }
        if direction == .upArrow {
            if position >= 0 {
                position -= 1
            } else if section > 0 {
                section -= 1
                if groups[section].expanded { position = groups[section].photos.count - 1 }
            }
        } else if groups[section].expanded && position + 1 < groups[section].photos.count {
            position += 1
        } else if section + 1 < groups.count {
            section += 1
            position = -1
        } else {
            return
        }
        if position < 0 { cursor = .group(groups[section].id) }
        else { select(groups[section].photos[position]) }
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
        restoration = Task { [weak self] in
            let restored = try? await repository.restore()
            guard let self else { return }
            if let restored {
                library = restored
                let savedExpansion = groupExpansion
                for index in library.groups.indices {
                    let key = expansionKey(for: library.groups[index])
                    if let expanded = savedExpansion[key] { library.groups[index].expanded = expanded }
                }
                saveGroupExpansion()
                libraryLoaded = true
                if let first = library.groups.first { showGrid(first.id) }
                for index in library.groups.indices {
                    if let folder = library.groups[index].folder { scanContents(folder, at: index) }
                }
            }
            restoration = nil
            let urls = pendingURLs
            pendingURLs.removeAll()
            if !urls.isEmpty { add(urls) }
            if !libraryLoaded {
                // Never replace a damaged library with a partial snapshot.
                notice = "写真一覧を復元できませんでした。今回は一覧の変更を保存しません。"
            }
        }
    }

    private func saveLibrary() {
        guard libraryLoaded, let libraryRepository else { return }
        let entries = library.groups.flatMap { group -> [LibraryRepository.Entry] in
            if let folder = group.folder {
                return [.init(url: folder, folder: true)]
            }
            return (group.photos.map(\.url) + group.missing).map {
                .init(url: $0, folder: false)
            }
        }
        do {
            try libraryRepository.save(entries)
            saveGroupExpansion()
        } catch {
            notice = "写真一覧の変更を保存できませんでした。保存先の空き容量とアクセス権を確認してください。"
        }
    }

    private var groupExpansion: [String: Bool] {
        defaults.dictionary(forKey: Self.groupExpansionKey) as? [String: Bool] ?? [:]
    }

    private func expansionKey(for group: PhotoGroup) -> String {
        group.folder?.path ?? "loose"
    }

    private func saveGroupExpansion() {
        let states = Dictionary(uniqueKeysWithValues: library.groups.map {
            (expansionKey(for: $0), $0.expanded)
        })
        if states != groupExpansion { defaults.set(states, forKey: Self.groupExpansionKey) }
    }

    func setExpanded(_ id: GroupID, _ expanded: Bool) {
        guard let index = library.index(of: id), library.groups[index].expanded != expanded else { return }
        library.groups[index].expanded = expanded
        guard libraryLoaded else { return }
        var states = groupExpansion
        states[expansionKey(for: library.groups[index])] = expanded
        defaults.set(states, forKey: Self.groupExpansionKey)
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
            guard !library.groups.contains(where: { $0.position(of: item.id) != nil }) else {
                notice = "この写真はすでに一覧にあります。"
                return
            }
            library.append([item], to: i)
            library.sortLoosePhotos(i)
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
