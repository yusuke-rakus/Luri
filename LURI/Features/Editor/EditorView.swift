import SwiftUI
import LURICore

struct EditorView: View {
    @Bindable var editor: Editor
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var dropTitle: String?
    @ViewState private var folderDrag: FolderDrag?

    @ViewState private var panelHeight: CGFloat = 285
    @ViewState private var availableHeight: CGFloat = 600
    @ViewState private var dragStart: CGFloat?
    @ViewState private var hoveringAssistantResize = false

    private var assistantIsVisible: Bool {
        editor.assistantEnabled && editor.showAssistant && editor.gridGroup == nil && editor.chat != nil && editor.store != nil
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        Group {
            if editor.showSettings {
                SettingsView(appearance: appearance, assistantEnabled: $editor.assistantEnabled,
                             agentLimit: $editor.agentLimit) {
                    editor.showSettings = false
                }
                .navigationTitle("設定")
                .navigationSubtitle("")
            } else {
                NavigationSplitView(columnVisibility: $editor.sidebar) {
            LibraryView(editor: editor, dropTitle: assistantIsVisible ? nil : dropTitle, drag: $folderDrag)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 380)
                .toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
                .sidebarToggleStyle()
        } detail: {
            VStack(spacing: 0) {
                if let error = editor.saves.errors.values.first {
                    HStack {
                        Text(error).font(.callout)
                        Spacer()
                        Button("再試行", action: editor.saves.retry)
                    }.padding(12).background(.regularMaterial)
                }
                if let task = editor.exportTask {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("書き出し中…")
                        Spacer()
                        Button("キャンセル") { task.cancel() }
                    }.padding(12)
                } else if let result = editor.exported {
                    HStack {
                        Text(result.lastPathComponent).lineLimit(1)
                        Spacer()
                        Button("Finder で表示") { NSWorkspace.shared.activateFileViewerSelecting([result]) }
                        Button("閉じる", systemImage: "xmark") { editor.exported = nil }.labelStyle(.iconOnly).buttonStyle(IconButtonStyle())
                    }.padding(12)
                }
                if let notice = editor.notice {
                    HStack {
                        Text(notice).font(.callout)
                        Spacer()
                        Button("閉じる", systemImage: "xmark") { editor.notice = nil }.labelStyle(.iconOnly).buttonStyle(IconButtonStyle())
                    }.padding(12).background(.regularMaterial)
                }
                if let group = editor.gridGroup {
                    PhotoGrid(editor: editor, group: group).id(group.id)
                } else if editor.library.selected == nil {
                    canvas
                } else {
                    canvas
                        .inspector(isPresented: $editor.inspector) {
                            Group {
                                if let crop = editor.crop { CropInspector(editor: editor, session: crop) }
                                else { DevelopInspector(editor: editor) }
                            }.inspectorColumnWidth(min: 250, ideal: 280, max: 380)
                        }
                }
            }
            .background {
                if editor.gridGroup != nil {
                    appearance.resolvedBackgroundColor(for: colorScheme)
                        .ignoresSafeArea(.container, edges: .top)
                }
            }
            .overlay {
                BrowsingSwipeIndicator(swipe: editor.browsingSwipe)
            }
            .toolbarBackgroundVisibility(editor.gridGroup == nil ? .automatic : .hidden, for: .windowToolbar)
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    HStack(spacing: 2) {
                        Button("戻る", systemImage: "chevron.left", action: editor.goBack)
                            .disabled(!editor.canGoBack)
                            .help("戻る（⌘[）")
                        Button("進む", systemImage: "chevron.right", action: editor.goForward)
                            .disabled(!editor.canGoForward)
                            .help("進む（⌘]）")
                    }
                    .buttonStyle(HistoryButtonStyle())
                }
                .sharedBackgroundVisibility(.hidden)
                if editor.gridID != nil || editor.library.selected != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Picker("表示モード", selection: Binding(
                            get: { editor.gridID != nil },
                            set: { grid in
                                if grid { editor.returnToGrid() } else { editor.openTile() }
                            }
                        )) {
                            Label("一覧", systemImage: "square.grid.2x2").tag(true)
                            Label("1枚", systemImage: "photo").tag(false)
                        }
                        .pickerStyle(.segmented).labelsHidden().fixedSize()
                        .disabled(editor.library.selected == nil)
                        .help("一覧と1枚表示を切り替え")
                    }
                }
                if editor.gridID != nil {
                    ToolbarItem(placement: .primaryAction) {
                        Picker("タイルサイズ", selection: $editor.tileSize) {
                            ForEach(TileSize.allCases, id: \.self) { size in
                                Text(size.title).tag(size)
                            }
                        }.pickerStyle(.segmented).labelsHidden().fixedSize().help("タイルサイズ")
                    }
                } else {
                    if editor.store != nil {
                        ToolbarItemGroup(placement: .primaryAction) {
                            Button(action: editor.exportJPEG) {
                                Label("書き出し", systemImage: "square.and.arrow.up")
                                    .labelStyle(.iconOnly)
                            }
                            .disabled(!editor.canExport)
                            .help("JPEG に書き出し（⇧⌘E）")
                        }
                    }
                    if editor.library.selected != nil {
                        ToolbarItem(placement: .primaryAction) {
                            InspectorToggleButton(isVisible: editor.inspector) {
                                editor.inspector.toggle()
                            }
                            .disabled(editor.crop != nil)
                        }
                    }
                }
            }
        }
        .navigationTitle(editor.gridGroup?.name ?? editor.library.selected?.name ?? "LURI")
        .navigationSubtitle(editor.gridGroup.map { "\($0.photos.count)枚" } ?? "")
        .onExitCommand {
            if editor.crop != nil { editor.cancelCrop() }
            else if editor.gridID == nil && !editor.inputActive { editor.returnToGrid() }
        }
        .frame(minWidth: 600, minHeight: 400)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { editor.resize($0) }
        .overlay {
            if !assistantIsVisible, dropTitle != nil {
                RoundedRectangle(cornerRadius: 16).strokeBorder(appearance.accentColor(for: colorScheme), lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .overlay {
            if let drag = folderDrag {
                GeometryReader { geometry in
                    let bounds = geometry.frame(in: .global)
                    Label(drag.name, systemImage: drag.loose ? "photo.stack" : "folder.fill")
                        .font(.body.weight(.medium)).lineLimit(1).truncationMode(.middle)
                        .frame(maxWidth: 200).fixedSize()
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .foregroundStyle(.white)
                        .background(Color.blue, in: .rect(cornerRadius: 7))
                        .shadow(color: .black.opacity(0.18), radius: 4, y: 2)
                        .offset(x: drag.location.x - bounds.minX + 16, y: drag.location.y - bounds.minY + 8)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
        .dropDestination(for: URL.self, isEnabled: !assistantIsVisible) { urls, _ in
            guard !assistantIsVisible else { return }
            editor.add(urls)
            dropTitle = nil
        }
        .onChange(of: assistantIsVisible) { dropTitle = nil }
        .onDropSessionUpdated { session in
            guard !assistantIsVisible else { return }
            if session.phase == .entering {
                let files = NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
                if files.contains(where: \.hasDirectoryPath) { dropTitle = "フォルダを追加" }
                else if files.contains(where: PhotoFiles.accepts) { dropTitle = "写真を追加" }
            } else if session.phase != .active { dropTitle = nil }
        }
            }
        }
    }

    private var beforeHoldButton: some View {
        let active = editor.comparison.temporary
        let accent = appearance.accentColor(for: colorScheme)
        return Label("編集前", systemImage: active ? "eye.slash" : "eye")
            .labelStyle(.iconOnly)
            .frame(width: 22, height: 18)
            .foregroundStyle(active ? accent : .primary)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(active ? accent.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
            .contentShape(Rectangle())
            .controlHover()
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { _ in
                        if !editor.comparison.temporary { editor.comparison.temporary = true }
                    }
                    .onEnded { _ in
                        editor.comparison.temporary = false
                    }
            )
            .onDisappear { editor.comparison.temporary = false }
            .accessibilityElement()
            .accessibilityLabel("編集前")
            .accessibilityAddTraits(.isButton)
            .help("押している間、編集前を表示")
    }

    private func comparisonButton(_ mode: ComparisonState.Mode, _ symbol: String, help: String) -> some View {
        let active = editor.comparison.mode == mode
        let accent = appearance.accentColor(for: colorScheme)
        return Toggle(isOn: Binding(get: { active }, set: { _ in editor.comparison.toggle(mode) })) {
            Label(mode.rawValue, systemImage: symbol).labelStyle(.iconOnly)
                .frame(width: 34, height: 24)
                .contentShape(Rectangle())
        }
        .toggleStyle(.button)
        .buttonStyle(.plain)
        .background(active ? accent.opacity(0.18) : .clear, in: .rect(cornerRadius: 5))
        .controlHover()
        .foregroundStyle(active ? accent : .primary)
        .help(help)
    }

    private func zoomMenu(for size: CGSize) -> some View {
        let zoom = editor.viewport.zoom
        let percentage = Double(editor.viewport.scale(size, in: editor.pixels))
            .formatted(.percent.precision(.fractionLength(0)))
        return Menu {
            Button {
                editor.fit(animated: !reduceMotion)
            } label: {
                zoomOption("全体表示", selected: zoom == nil)
            }
            Divider()
            ForEach([25, 50, 100, 200], id: \.self) { percent in
                let scale = CGFloat(percent) / 100
                Button {
                    editor.zoom(scale, animated: !reduceMotion)
                } label: {
                    zoomOption(percent == 100 ? "100%（等倍）" : "\(percent)%", selected: zoom == scale)
                }
            }
        } label: {
            Text(percentage).monospacedDigit()
                .padding(.leading, 6)
                .frame(minHeight: 24)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.visible)
        .fixedSize()
        .controlHover()
        .accessibilityLabel("表示倍率")
        .accessibilityValue(percentage)
        .accessibilityIdentifier("canvas-zoom")
    }

    @ViewBuilder
    private func zoomOption(_ title: String, selected: Bool) -> some View {
        if selected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private var emptyState: some View {
        let accent = appearance.accentColor(for: colorScheme)
        let background = appearance.resolvedBackgroundColor(for: colorScheme)
        let targeted = dropTitle != nil
        return VStack(spacing: 20) {
            Image(systemName: "photo.on.rectangle.angled")
                .font(.system(size: 54, weight: .regular))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(accent)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(dropTitle ?? "写真またはフォルダをドロップ")
                    .font(.title2.weight(.semibold))
                Text("JPEG・HEIF・RAW")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Button(action: editor.open) {
                HStack(spacing: 12) {
                    Text("開く…")
                    Text("⌘O").opacity(0.8).accessibilityHidden(true)
                }
                .padding(.horizontal, 6)
            }
            .buttonStyle(.glassProminent)
            .controlSize(.large)
            .help("写真またはフォルダを開く（⌘O）")
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 20)
        .frame(maxWidth: 460)
        .padding(.vertical, 40)
        .background(accent.opacity(targeted ? 0.10 : 0.035), in: .rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20)
                .strokeBorder(accent.opacity(targeted ? 1 : 0.4), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5]))
        }
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(background)
    }

    private var canvas: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(white: 0.12)
                if let frame = editor.frame {
                    MetalCanvas(editor: editor, frame: frame, developed: editor.developed,
                                viewport: editor.crop == nil ? editor.viewport : Viewport(),
                                animationsEnabled: !reduceMotion && editor.maskSession == nil)
                        .overlay {
                            if let crop = editor.crop { CropOverlay(session: crop) }
                            else if let session = editor.maskSession {
                                MaskOverlay(editor: editor, session: session)
                                    .id(ObjectIdentifier(session))
                                    .onChange(of: session.active) {
                                        if !session.active { editor.maskSession = nil }
                                    }
                            }
                            else if editor.comparison.visible != .normal { ComparisonHandle(editor: editor) }
                        }
                        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                            editor.comparison.temporary = false
                            editor.maskSession?.stroke = []
                        }
                } else if let failure = editor.failure {
                    VStack(spacing: 16) {
                        Text(failure).foregroundStyle(.white)
                        if let selected = editor.library.selected { Button("再試行") { editor.select(selected) } }
                        Button("開く…", action: editor.open)
                    }.padding()
                } else if editor.restoration != nil || editor.loading || editor.library.groups.contains(where: \.scanning) {
                    ProgressView().colorScheme(.dark)
                } else {
                    emptyState
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if editor.crop == nil, let size = editor.displaySize {
                HStack(spacing: 6) {
                    if editor.assistantEnabled, editor.store != nil {
                        Button {
                            withAnimation(.snappy(duration: 0.25)) {
                                editor.showAssistant.toggle()
                            }
                        } label: {
                            ViewThatFits {
                                Label("AI現像", systemImage: "sparkle").labelStyle(.titleAndIcon).fixedSize()
                                Image(systemName: "sparkle")
                            }
                        }.accessibilityLabel("AI現像").help("AI現像")
                    }
                    if editor.loading { ProgressView().controlSize(.small) }
                    Spacer(minLength: 0)
                    zoomMenu(for: size)
                    if editor.store != nil {
                        Divider().frame(height: 16).accessibilityHidden(true)
                        comparisonButton(.split, "rectangle.split.2x1", help: ComparisonState.Mode.split.rawValue)
                            .disabled(editor.maskSession != nil)
                        beforeHoldButton
                    }
                }.buttonStyle(IconButtonStyle()).padding(.horizontal, 14).padding(.vertical, 10)
                if assistantIsVisible, let chat = editor.chat, let store = editor.store {
                    let limit = max(205, availableHeight - 160)
                    let height = min(panelHeight, limit)
                    VStack(spacing: 0) {
                        ZStack {
                            Divider()
                            Capsule().fill(.secondary).frame(width: 36, height: 3)
                        }.frame(height: 12).contentShape(Rectangle())
                        .onHover(perform: updateAssistantResizeCursor)
                        .onDisappear { updateAssistantResizeCursor(false) }
                        .gesture(DragGesture(coordinateSpace: .global).onChanged { drag in
                            if dragStart == nil { dragStart = height }
                            panelHeight = min(limit, max(205, (dragStart ?? height) - drag.translation.height))
                        }.onEnded { _ in dragStart = nil })
                        AssistantPanel(editor: editor, store: store, chat: chat)
                            .id(chat.id).frame(height: height)
                    }
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
        }.clipped()
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        .background {
            if let bg = appearance.backgroundColor(for: colorScheme) {
                bg
            }
        }
    }

    private func updateAssistantResizeCursor(_ inside: Bool) {
        guard hoveringAssistantResize != inside else { return }
        hoveringAssistantResize = inside
        if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() }
    }
}
