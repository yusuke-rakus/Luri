import SwiftUI
import LumeCore

struct LibraryView: View {
    @Bindable var editor: Editor
    let dropTitle: String?
    @Environment(Appearance.self) private var appearance
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("フォルダ").font(.headline)
                Spacer()
                Button("追加", systemImage: "plus", action: editor.open)
                    .labelStyle(.iconOnly).buttonStyle(.borderless).foregroundStyle(.primary)
                    .help("写真またはフォルダを追加（⌘O）")
            }.padding(.horizontal, 16).padding(.vertical, 12)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(editor.library.groups) { group in
                            header(group).id(Editor.Row.group(group.id))
                            if group.expanded {
                                ForEach(group.photos) { photo in
                                    photoRow(photo).id(Editor.Row.photo(photo.id))
                                }
                            }
                        }
                    }.padding(.horizontal, 8)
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
                Label(dropTitle, systemImage: "plus.circle").foregroundStyle(appearance.palette.accent)
                    .frame(maxWidth: .infinity).padding(12).background(appearance.palette.selection, in: .rect(cornerRadius: 9))
                    .padding(10)
            }
            Divider()
            SettingsLink { Label("設定", systemImage: "gearshape").frame(maxWidth: .infinity, alignment: .leading) }
                .buttonStyle(.plain).padding(16).help("設定（⌘,）")
        }
    }

    private func header(_ group: PhotoGroup) -> some View {
        let count = editor.failures.isEmpty ? 0 : group.photos.lazy.filter { editor.failures.contains($0.id) }.count
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Button {
                    guard let i = editor.library.index(of: group.id) else { return }
                    editor.cursor = .group(group.id)
                    editor.library.groups[i].expanded.toggle()
                    focused = true
                } label: {
                    Image(systemName: group.expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.bold()).frame(width: 14, height: 18).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(group.expanded ? "フォルダを閉じる" : "フォルダを展開")
                Button {
                    editor.showGrid(group.id)
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: group.folder == nil ? "photo.stack" : "folder")
                        Text(group.name).lineLimit(1).truncationMode(.middle)
                        Spacer()
                        Text("\(group.photos.count)").monospacedDigit().foregroundStyle(.secondary).font(.caption)
                    }.contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityAddTraits(editor.gridID == group.id ? .isSelected : [])
                .help("写真を一覧表示")
                if group.scanning {
                    ProgressView().controlSize(.small)
                    Button("中止", systemImage: "xmark.circle") { editor.stop(group.id); editor.firstAvailable() }
                        .buttonStyle(.plain).labelStyle(.iconOnly).help("読み込みを中止")
                } else {
                    Menu {
                        if let folder = group.folder { Button("再読み込み") { editor.scan(folder) } }
                        Button("一覧から外す") { editor.remove(group.id) }
                    } label: { Image(systemName: "ellipsis") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().help("フォルダの操作")
                }
            }
            if let message = group.message {
                Text(message).font(.caption).foregroundStyle(.secondary)
                HStack {
                    if let folder = group.folder { Button("再試行") { editor.scan(folder) } }
                    Button("選び直す", action: editor.open)
                }.controlSize(.small)
            }
            if count > 0 {
                Text("\(count) 枚を開けません").foregroundStyle(.secondary).font(.caption)
            }
        }.padding(8)
            .background(editor.gridID == group.id || editor.highlight == group.id || (focused && editor.cursor == .group(group.id)) ? appearance.palette.selection : .clear,
                        in: .rect(cornerRadius: 8))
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
                .background(selected ? appearance.palette.selection : .clear, in: .rect(cornerRadius: 6))
        }.buttonStyle(.plain).help(photo.url.path)
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
