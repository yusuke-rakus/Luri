import LURICore
import SwiftUI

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

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    private static let appIcon: NSImage = {
        #if DEBUG
        // Xcode runs the SwiftPM executable without the app bundle.
        let source = URL(filePath: #filePath).deletingLastPathComponent()
        if let icon = NSImage(contentsOf: source.appending(path: "../../../Resources/LuriAppIcon.png")) {
            return icon
        }
        #endif
        return NSApp.applicationIconImage
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(nsImage: Self.appIcon)
                    .resizable()
                    .frame(width: 24, height: 24)
                    .accessibilityHidden(true)
                Text("Luri")
                    .font(.custom("HelveticaNeue-Bold", size: 20, relativeTo: .title3))
                    .foregroundStyle(.primary.opacity(0.8))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 12)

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
                .onKeyPress(.escape) {
                    guard editor.gridID == nil, editor.library.selected != nil,
                          editor.crop == nil, !editor.inputActive else { return .ignored }
                    editor.returnToGrid()
                    return .handled
                }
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
                    toggleExpansion(of: group.id)
                } label: {
                    Group {
                        if group.folder == nil {
                            Image(systemName: "photo.stack")
                        } else if group.expanded {
                            OpenFolderShape()
                                .stroke(style: StrokeStyle(lineWidth: 1.2, lineCap: .round, lineJoin: .round))
                                .frame(width: 16, height: 16)
                        } else {
                            Image(systemName: "folder")
                        }
                    }
                    .frame(width: 24, height: 20)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .controlHover()
                .help(group.expanded ? "サイドバーの写真を閉じる" : "サイドバーの写真を展開")
                .accessibilityLabel(group.expanded ? "\(group.name)の写真を閉じる" : "\(group.name)の写真を展開")
                HStack(spacing: 6) {
                    Text(group.name).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text("\(group.photos.count)").monospacedDigit().foregroundStyle(.secondary).font(.caption)
                }
                .frame(minHeight: 20)
                .contentShape(Rectangle())
                .onTapGesture { editor.showGrid(group.id) }
                .focusable(interactions: .activate)
                .onKeyPress(keys: [.return, .space], phases: .down) { _ in
                    editor.showGrid(group.id)
                    return .handled
                }
                .help("写真を一覧表示")
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(group.name)
                .accessibilityValue("\(group.photos.count)枚")
                .accessibilityAddTraits(editor.gridID == group.id ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { editor.showGrid(group.id) }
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
                DragGesture(minimumDistance: 5, coordinateSpace: .global)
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

    private func toggleExpansion(of id: GroupID) {
        guard let index = editor.library.index(of: id) else { return }
        editor.cursor = .group(id)
        withAnimation(.easeInOut(duration: 0.18)) {
            editor.setExpanded(id, !editor.library.groups[index].expanded)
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

private struct OpenFolderShape: Shape {
    func path(in rect: CGRect) -> Path {
        var outline = Path()
        outline.addLines([
            CGPoint(x: 1.5, y: 13.5),
            CGPoint(x: 1.5, y: 3),
            CGPoint(x: 6, y: 3),
            CGPoint(x: 8, y: 5),
            CGPoint(x: 13.5, y: 5),
            CGPoint(x: 13.5, y: 7.5),
        ])
        outline.addLines([
            CGPoint(x: 1.5, y: 13.5),
            CGPoint(x: 4.5, y: 7.5),
            CGPoint(x: 15, y: 7.5),
            CGPoint(x: 12.5, y: 13.5),
        ])
        outline.closeSubpath()
        return outline.applying(CGAffineTransform(scaleX: rect.width / 16, y: rect.height / 16))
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
