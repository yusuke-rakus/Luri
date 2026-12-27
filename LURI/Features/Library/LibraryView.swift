import AppKit
import LURICore
import SwiftUI

private let folderDragDistance: CGFloat = 5

struct LibraryView: View {
    @Bindable var editor: Editor
    let dropTitle: String?
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    @Binding var drag: FolderDrag?
    @GestureState private var dragging = false
    @ViewState private var headers: [GroupID: CGRect] = [:]
    @ViewState private var contentBottom: CGFloat = 0
    @ViewState private var viewport: CGRect = .zero
    @ViewState private var lastFolderClick: (id: GroupID, wasExpanded: Bool, timestamp: TimeInterval)?

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("フォルダ").font(.headline)
                Spacer()
                Button("追加", systemImage: "plus", action: editor.open)
                    .labelStyle(.iconOnly).buttonStyle(IconButtonStyle()).foregroundStyle(.primary)
                    .help("写真またはフォルダを追加（⌘O）")
            }.padding(.horizontal, 16).padding(.vertical, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(editor.library.groups) { group in
                            header(group)
                                .id(Editor.Row.group(group.id))
                                .background {
                                    GeometryReader { geometry in
                                        Color.clear.preference(key: HeaderFrames.self,
                                            value: [group.id: geometry.frame(in: .global)])
                                    }
                                }
                            if group.expanded && (!group.photos.isEmpty || !group.missing.isEmpty) {
                                LazyVStack(spacing: 2) {
                                    ForEach(group.photos) { photo in
                                        photoRow(photo).id(Editor.Row.photo(photo.id))
                                    }
                                    ForEach(group.missing, id: \.self) { url in
                                        HStack {
                                            Label(url.lastPathComponent, systemImage: "exclamationmark.triangle")
                                                .lineLimit(1).truncationMode(.middle)
                                            Spacer()
                                            Menu {
                                                Button("選び直す…") { editor.chooseReplacement(photo: url) }
                                                Button("一覧から外す") { editor.replaceMissing(url, with: nil) }
                                            } label: { Image(systemName: "ellipsis") }
                                            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                                        }
                                        .foregroundStyle(.secondary).padding(.leading, 27).padding(.trailing, 8)
                                        .help("開けません。選び直してください。\n\(url.path)")
                                    }
                                }
                            }
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { contentBottom = $0 }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                }
                .onPreferenceChange(HeaderFrames.self) { headers = $0 }
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { viewport = $0 }
                .onChange(of: dragging) { _, active in
                    if !active { drag = nil }
                }
                .onDisappear { drag = nil }
                .overlay(alignment: .topLeading) {
                    if let drag, let gap = target(at: drag.location),
                       gap.y >= viewport.minY, gap.y <= viewport.maxY {
                        Capsule().frame(height: 2)
                            .overlay(alignment: .leading) { Circle().frame(width: 6, height: 6) }
                            .foregroundStyle(.blue)
                            .padding(.horizontal, 8)
                            .offset(y: gap.y - viewport.minY - 1)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                }
                .focusable().focused($focused).focusEffectDisabled()
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
                    editor.navigate(key.key)
                    return .handled
                }
                .onChange(of: editor.cursor) { _, row in
                    if let row { proxy.scrollTo(row) }
                }
                .onChange(of: editor.highlight) { _, group in
                    if let group { proxy.scrollTo(Editor.Row.group(group)) }
                }
                .onAppear { focused = editor.gridID == nil }
                .onChange(of: editor.gridID) { _, id in
                    focused = id == nil
                }
            }
            if let dropTitle {
                Label(dropTitle, systemImage: "plus.circle").foregroundStyle(appearance.accentColor(for: colorScheme))
                    .frame(maxWidth: .infinity).padding(12).background(appearance.selectionColor(for: colorScheme), in: .rect(cornerRadius: 9))
                    .padding(10)
            }
            Divider()
            Button {
                editor.showSettings = true
            } label: {
                Label("設定", systemImage: "gearshape")
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .controlHover()
            .help("設定（⌘,）")
            .padding(.horizontal, 8)
            .padding(.vertical, 12)
        }
        .background {
            if let bg = appearance.backgroundColor(for: colorScheme) {
                bg.ignoresSafeArea(.container, edges: .top)
            }
        }
    }

    private func header(_ group: PhotoGroup) -> some View {
        let count = editor.failures.isEmpty ? 0 : group.photos.lazy.filter { editor.failures.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    setExpanded(!group.expanded, for: group)
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                        .rotationEffect(.degrees(group.expanded ? 90 : 0))
                        .frame(width: 14, height: 18)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .controlHover()
                .accessibilityLabel(group.expanded ? "フォルダを閉じる" : "フォルダを展開")
                HStack(spacing: 6) {
                    Image(systemName: group.folder == nil ? "photo.stack" : (group.expanded ? "folder.fill" : "folder"))
                        .frame(width: 24, height: 20)
                    Text(group.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("\(group.photos.count)").monospacedDigit().foregroundStyle(.secondary).font(.caption)
                }
                .contentShape(Rectangle())
                .gesture(FolderLabelClick { event in clickFolderLabel(group.id, event: event) })
                .help("クリックでサイドバーの写真を開閉、ダブルクリックでタイル一覧を表示")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(group.name)
                .accessibilityValue(group.expanded ? "\(group.photos.count)枚、展開中" : "\(group.photos.count)枚、折りたたみ中")
                .accessibilityAddTraits(editor.gridID == group.id ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { setExpanded(!group.expanded, for: group) }
                .accessibilityAction(named: Text("タイル一覧を表示")) { editor.showGrid(group.id) }
                if group.scanning {
                    ProgressView().controlSize(.small)
                    Button("中止", systemImage: "xmark.circle") { editor.stop(group.id); editor.firstAvailable() }
                        .buttonStyle(.plain).labelStyle(.iconOnly).controlHover().help("読み込みを中止")
                } else {
                    Menu {
                        if let folder = group.folder { Button("再読み込み") { editor.scan(folder, replacing: group.id) } }
                        Button("一覧から外す") { editor.remove(group.id) }
                    } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().controlHover().help("フォルダの操作")
                }
            }
            if let message = group.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
                HStack {
                    if let folder = group.folder { Button("再試行") { editor.scan(folder, replacing: group.id) } }
                    Button("選び直す") { editor.chooseReplacement(folder: group.id) }
                }.controlSize(.small)
            }
            if count > 0 {
                Text("\(count) 枚を開けません").foregroundStyle(.secondary).font(.caption)
            }
        }.padding(8)
            .background(editor.gridID == group.id || editor.highlight == group.id || (focused && editor.cursor == .group(group.id)) ? appearance.selectionColor(for: colorScheme) : .clear,
                        in: .rect(cornerRadius: 8))
            .simultaneousGesture(
                DragGesture(minimumDistance: folderDragDistance, coordinateSpace: .global)
                    .updating($dragging) { _, active, _ in active = true }
                    .onChanged { value in
                        drag = FolderDrag(name: group.name, loose: group.folder == nil, location: value.location)
                    }
                    .onEnded { value in
                        drag = nil
                        guard let gap = target(at: value.location) else { return }
                        withAnimation(.snappy(duration: 0.2)) {
                            editor.moveGroup(group.id, to: gap.id, placement: gap.placement)
                        }
                    }
            )
    }

    private func clickFolderLabel(_ id: GroupID, event: NSEvent) {
        guard let index = editor.library.index(of: id) else { return }
        let group = editor.library.groups[index]
        switch event.clickCount {
        case 1:
            lastFolderClick = (id, group.expanded, event.timestamp)
            setExpanded(!group.expanded, for: group)
        case 2:
            // Restore the sidebar after handling the first click immediately.
            if let lastFolderClick, lastFolderClick.id == id,
               event.timestamp - lastFolderClick.timestamp <= NSEvent.doubleClickInterval {
                setExpanded(lastFolderClick.wasExpanded, for: group)
            }
            lastFolderClick = nil
            editor.showGrid(id)
        default:
            break
        }
    }

    private func setExpanded(_ expanded: Bool, for group: PhotoGroup) {
        editor.cursor = .group(group.id)
        if expanded != group.expanded {
            withAnimation(.easeInOut(duration: 0.18)) {
                editor.setExpanded(group.id, expanded)
            }
        }
        focused = true
    }

    private func target(at point: CGPoint) -> (id: GroupID, placement: GroupInsertion, y: CGFloat)? {
        guard viewport.contains(point) else { return nil }
        for group in editor.library.groups {
            guard let frame = headers[group.id] else { continue }
            if point.y < frame.midY {
                return (group.id, .before, frame.minY - 1)
            }
        }
        guard let last = editor.library.groups.last else { return nil }
        return (last.id, .after, contentBottom + 1)
    }

    private func photoRow(_ photo: Photo) -> some View {
        let selected = editor.library.selected?.id == photo.id
        return Button {
            editor.select(photo)
            focused = true
        } label: {
            HStack(spacing: 7) {
                Thumbnail(photo: photo, editor: editor, width: 20, mode: .fill)
                    .frame(width: 20, height: 20).clipShape(.rect(cornerRadius: 3))
                Text(photo.name).lineLimit(1).truncationMode(.middle).fontWeight(selected ? .medium : .regular)
                Spacer(minLength: 0)
                if editor.failures.contains(photo.id) {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange).help("開けません。クリックで再試行")
                }
            }.padding(.vertical, 4).padding(.leading, 27).padding(.trailing, 6).contentShape(Rectangle())
                .background(selected ? appearance.selectionColor(for: colorScheme) : .clear, in: .rect(cornerRadius: 6))
        }.buttonStyle(.plain).help(photo.url.path)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct FolderLabelClick: NSGestureRecognizerRepresentable {
    let action: (NSEvent) -> Void

    func makeNSGestureRecognizer(context: Context) -> Recognizer {
        Recognizer()
    }

    func handleNSGestureRecognizerAction(_ recognizer: Recognizer, context: Context) {
        if recognizer.state == .recognized, let event = recognizer.press {
            action(event)
        }
    }

    final class Recognizer: NSGestureRecognizer {
        private(set) var press: NSEvent?

        override func mouseDown(with event: NSEvent) {
            super.mouseDown(with: event)
            press = event
        }

        override func mouseDragged(with event: NSEvent) {
            super.mouseDragged(with: event)
            if !isClickLocation(event.locationInWindow) { state = .failed }
        }

        override func mouseUp(with event: NSEvent) {
            super.mouseUp(with: event)
            state = isClickLocation(event.locationInWindow) ? .recognized : .failed
        }

        override func mouseCancelled(with event: NSEvent) {
            super.mouseCancelled(with: event)
            state = .failed
        }

        override func reset() {
            super.reset()
            press = nil
        }

        private func isClickLocation(_ location: CGPoint) -> Bool {
            guard let start = press?.locationInWindow else { return false }
            return hypot(location.x - start.x, location.y - start.y) < folderDragDistance
        }
    }
}

private struct HeaderFrames: PreferenceKey {
    static let defaultValue: [GroupID: CGRect] = [:]
    static func reduce(value: inout [GroupID: CGRect], nextValue: () -> [GroupID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}

struct FolderDrag: Equatable {
    let name: String
    let loose: Bool
    let location: CGPoint
}
