import LURICore
import SwiftUI

extension TileSize {
    var title: String {
        switch self { case .small: "小"; case .medium: "中"; case .large: "大" }
    }

    var minimumWidth: CGFloat {
        switch self { case .small: 96; case .medium: 144; case .large: 224 }
    }
}

struct PhotoGrid: View {
    let editor: Editor
    let group: PhotoGroup
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    @ViewState private var tileFrames: [FileID: CGRect] = [:]
    private let gap: CGFloat = 12
    private let margin: CGFloat = 16

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        GeometryReader { geometry in
            let available = max(1, geometry.size.width - 2 * margin)
            let columns = max(1, Int((available + gap) / (editor.tileSize.minimumWidth + gap)))
            let cellWidth = (available + gap) / CGFloat(columns) - gap
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: gap), count: columns),
                              spacing: 16) {
                        ForEach(group.photos) { photo in
                            tile(photo, width: cellWidth).id(photo.id)
                        }
                    }
                    .padding(margin)
                }
                .accessibilityIdentifier("photo-grid")
                .focusable().focused($focused).focusEffectDisabled()
                .onPreferenceChange(TileFramesKey.self) { tileFrames = $0 }
                .simultaneousGesture(
                    SpatialTapGesture(coordinateSpace: .global)
                        .onEnded { tap in
                            guard !tileFrames.values.contains(where: { $0.contains(tap.location) }) else { return }
                            deselectTile()
                        }
                )
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
                    editor.moveTile(key.key, columns: columns)
                    return .handled
                }
                .onKeyPress(.return) {
                    editor.openTile()
                    return .handled
                }
                .onAppear {
                    focused = true
                    if let id = editor.library.selected?.id { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: editor.library.selected?.id) { _, id in
                    if let id { proxy.scrollTo(id) }
                }
                .onChange(of: columns) { _, _ in
                    if let id = editor.library.selected?.id { proxy.scrollTo(id, anchor: .center) }
                }
                .onChange(of: editor.tileSize) { focused = true }
                .overlay {
                    if group.photos.isEmpty {
                        if group.scanning {
                            ProgressView()
                        } else {
                            ContentUnavailableView {
                                Label(group.message ?? "写真がありません", systemImage: "folder")
                            } actions: {
                                if let folder = group.folder {
                                    Button("再読み込み") { editor.scan(folder, replacing: group.id) }
                                }
                                Button("開く…", action: editor.open)
                            }
                        }
                    }
                }
            }
        }
    }

    private func deselectTile() {
        focused = true
        editor.library.selectTile(nil)
    }

    private func tile(_ photo: Photo, width: CGFloat) -> some View {
        let selected = editor.library.selected?.id == photo.id
        let accent = appearance.accentColor(for: colorScheme)
        let selection = appearance.selectionColor(for: colorScheme)
        return VStack(spacing: 6) {
            Thumbnail(photo: photo, editor: editor, width: width, mode: .fit)
                .frame(maxWidth: .infinity).frame(height: width * 0.75)
                .background(Color(white: 0.12))
                .clipShape(.rect(cornerRadius: 6))
                .overlay {
                    if selected {
                        RoundedRectangle(cornerRadius: 6).strokeBorder(accent, lineWidth: 3)
                    }
                }
            Text(photo.name)
                .font(.callout).fontWeight(selected ? .medium : .regular)
                .lineLimit(1).truncationMode(.middle)
                .padding(.horizontal, 5).padding(.vertical, 2)
                .background(selected ? selection : .clear, in: .rect(cornerRadius: 4))
        }
        .contentShape(Rectangle())
        .background {
            GeometryReader { geometry in
                Color.clear.preference(key: TileFramesKey.self,
                                       value: [photo.id: geometry.frame(in: .global)])
            }
        }
        .onTapGesture(count: 2) { editor.select(photo) }
        .onTapGesture {
            focused = true
            editor.library.selectTile(photo)
        }
        .help(photo.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(photo.name)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
        .accessibilityAction { editor.select(photo) }
    }
}

private struct TileFramesKey: PreferenceKey {
    static let defaultValue: [FileID: CGRect] = [:]
    static func reduce(value: inout [FileID: CGRect], nextValue: () -> [FileID: CGRect]) {
        value.merge(nextValue(), uniquingKeysWith: { _, new in new })
    }
}
