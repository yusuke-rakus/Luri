import SwiftUI
import LumeCore

struct EditorView: View {
    @Bindable var editor: Editor
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var dropTitle: String?

    @ViewState private var panelHeight: CGFloat = 245
    @ViewState private var availableHeight: CGFloat = 600
    @ViewState private var dragStart: CGFloat?

    var body: some View {
        Group {
            if editor.showSettings {
                SettingsView(appearance: appearance) {
                    editor.showSettings = false
                }
                .navigationTitle("設定")
                .navigationSubtitle("")
            } else {
                NavigationSplitView(columnVisibility: $editor.sidebar) {
            LibraryView(editor: editor, dropTitle: dropTitle)
                .navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 380)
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
                        Button("閉じる", systemImage: "xmark") { editor.exported = nil }.labelStyle(.iconOnly)
                    }.padding(12)
                }
                if let notice = editor.notice {
                    HStack {
                        Text(notice).font(.callout)
                        Spacer()
                        Button("閉じる", systemImage: "xmark") { editor.notice = nil }.labelStyle(.iconOnly).buttonStyle(.plain)
                    }.padding(12).background(.regularMaterial)
                }
                if let group = editor.gridGroup {
                    PhotoGrid(editor: editor, group: group).id(group.id)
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
            .toolbar {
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
                            Button("書き出し", action: editor.exportJPEG).disabled(!editor.canExport)
                                .help("JPEG に書き出し（⇧⌘E）")
                        }
                    }
                    ToolbarItem(placement: .primaryAction) {
                        Button("調整", systemImage: "sidebar.right") { editor.inspector.toggle() }
                            .disabled(editor.crop != nil).help("調整パネルを表示・非表示")
                    }
                }
            }
        }
        .navigationTitle(editor.gridGroup?.name ?? editor.library.selected?.name ?? "Lume")
        .navigationSubtitle(editor.gridGroup.map { "\($0.photos.count)枚" } ?? "")
        .onExitCommand {
            if editor.crop != nil { editor.cancelCrop() }
            else if editor.gridID == nil && !editor.inputActive { editor.returnToGrid() }
        }
        .frame(minWidth: 600, minHeight: 400)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { editor.resize($0) }
        .overlay {
            if dropTitle != nil {
                RoundedRectangle(cornerRadius: 16).strokeBorder(appearance.accentColor(for: colorScheme), lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in editor.add(urls); dropTitle = nil }
        .onDropSessionUpdated { session in
            if session.phase == .entering {
                let files = NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
                if files.contains(where: \.hasDirectoryPath) { dropTitle = "フォルダを追加" }
                else if files.contains(where: PhotoFiles.accepts) { dropTitle = "写真を追加" }
            } else if session.phase != .active { dropTitle = nil }
        }
            }
        }
    }

    private func comparisonButton(_ mode: ComparisonState.Mode, _ symbol: String, help: String) -> some View {
        let active = editor.comparison.mode == mode
        let accent = appearance.accentColor(for: colorScheme)
        return Toggle(isOn: Binding(get: { active }, set: { _ in editor.comparison.toggle(mode) })) {
            Label(mode.rawValue, systemImage: symbol).labelStyle(.iconOnly)
        }
        .toggleStyle(.button)
        .tint(active ? accent : nil)
        .foregroundStyle(active ? accent : .primary)
        .help(help)
    }

    private var canvas: some View {
        VStack(spacing: 0) {
            ZStack {
                Color(white: 0.12)
                if let frame = editor.frame {
                    MetalCanvas(editor: editor, frame: frame, developed: editor.developed,
                                viewport: editor.crop == nil ? editor.viewport : Viewport())
                        .overlay {
                            if let crop = editor.crop { CropOverlay(session: crop) }
                            else if editor.comparison.visible != .normal { ComparisonHandle(editor: editor) }
                        }
                        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in
                            editor.comparison.temporary = false
                        }
                } else if let failure = editor.failure {
                    VStack(spacing: 16) {
                        Text(failure).foregroundStyle(.white)
                        if let selected = editor.library.selected { Button("再試行") { editor.select(selected) } }
                        Button("開く…", action: editor.open)
                    }.padding()
                } else if editor.loading || editor.library.groups.contains(where: \.scanning) {
                    ProgressView().colorScheme(.dark)
                } else {
                    VStack(spacing: 18) {
                        Image(systemName: "photo.stack").font(.system(size: 44, weight: .light)).foregroundStyle(.white.secondary)
                        Text("写真またはフォルダをドロップ").font(.title3.weight(.medium)).foregroundStyle(.white)
                        Button("開く…", action: editor.open).buttonStyle(.glassProminent).controlSize(.large)
                    }
                }
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
            if editor.crop == nil, let size = editor.displaySize {
                HStack(spacing: 10) {
                    Spacer(minLength: 0)
                    if editor.loading { ProgressView().controlSize(.small) }
                    Button("縮小", systemImage: "minus") { editor.step(0.8) }.labelStyle(.iconOnly).help("縮小")
                    Button("全体表示", action: editor.fit).help("全体表示（⌘0）")
                    Button("拡大", systemImage: "plus") { editor.step(1.25) }.labelStyle(.iconOnly).help("拡大")
                    Divider().frame(height: 16)
                    Button("100%") { editor.zoom(1) }.help("等倍表示（⌘1）")
                    Text(editor.viewport.scale(size, in: editor.pixels), format: .percent.precision(.fractionLength(0)))
                        .monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 48)
                    if editor.store != nil {
                        Button { editor.showAssistant.toggle() } label: {
                            ViewThatFits {
                                Label("AI に相談", systemImage: "sparkles").labelStyle(.titleAndIcon).fixedSize()
                                Image(systemName: "sparkles")
                            }
                        }.accessibilityLabel("AI に相談").help("AI に相談")
                    }
                    Spacer(minLength: 0)
                    if editor.store != nil {
                        HStack(spacing: 6) {
                            comparisonButton(.before, editor.comparison.mode == .before ? "eye.slash" : "eye",
                                             help: editor.comparison.mode == .before ? "設定を有効化" : "設定を無効化")
                            comparisonButton(.split, "rectangle.split.2x1", help: ComparisonState.Mode.split.rawValue)
                        }
                    }
                }.buttonStyle(.borderless).padding(.horizontal, 14).padding(.vertical, 10)
                if editor.showAssistant, let chat = editor.chat, let store = editor.store {
                    let limit = max(155, availableHeight - 160)
                    let height = min(panelHeight, limit)
                    ZStack {
                        Divider()
                        Capsule().fill(.secondary).frame(width: 36, height: 3)
                    }.frame(height: 12).contentShape(Rectangle())
                    .gesture(DragGesture(coordinateSpace: .global).onChanged { drag in
                        if dragStart == nil { dragStart = height }
                        panelHeight = min(limit, max(155, (dragStart ?? height) - drag.translation.height))
                    }.onEnded { _ in dragStart = nil })
                    AssistantPanel(editor: editor, store: store, chat: chat)
                        .id(chat.id).frame(height: height)
                }
            }
        }.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { availableHeight = $0 }
        .background {
            if let bg = appearance.backgroundColor(for: colorScheme) {
                bg
            }
        }
    }
}
