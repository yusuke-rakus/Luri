import SwiftUI
import LURICore

struct LayerList: View {
    let editor: Editor
    let store: EditorStore
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        VStack(spacing: 2) {
            ForEach(Array(store.current.layers.enumerated()), id: \.element.id) { i, layer in
                row(layer, at: i)
            }
            LayerOptions(editor: editor, layer: store.current.layers[store.index])
                .id(store.selected)
        }.padding(.top, 4)
    }

    private var canPaste: Bool {
        guard let copy = editor.copiedLayer else { return false }
        if copy.values[.lensProfile] != nil && editor.frame?.alternateLensImage == nil { return false }
        return copy.values.allSatisfy { key, value in
            key.accepts(value, unit: key.unit(raw: store.current.isRaw), raw: store.current.isRaw)
        }
    }

    private func row(_ layer: AdjustmentLayer, at i: Int) -> some View {
        let selected = layer.id == store.selected
        let title = "\(i + 1)  \(layer.source == .manual ? "手動" : "AI")"
        return HStack(spacing: 8) {
            Toggle(title, isOn: Binding(get: { layer.enabled }, set: { _ in editor.edit(.toggle(layer.id)) }))
                .toggleStyle(.checkbox).labelsHidden().help("レイヤーを有効化・無効化")
            Button {
                store.select(layer.id)
            } label: {
                HStack {
                    Text(title).fontWeight(selected ? .medium : .regular)
                    Spacer()
                    if !layer.style.masks.isEmpty {
                        Image(systemName: "circle.lefthalf.filled").help(layer.style.summary)
                    }
                    if !layer.isEmpty {
                        Image(systemName: "slider.horizontal.3").imageScale(.small).foregroundStyle(.secondary)
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            Menu {
                Button("上へ") { editor.edit(.move(layer.id, i - 1)) }.disabled(i == 0)
                Button("下へ") { editor.edit(.move(layer.id, i + 1)) }.disabled(i + 1 == store.current.layers.count)
                Divider()
                Button("複製") { editor.edit(.duplicate(layer.id)) }
                Button("設定をコピー") { editor.copiedLayer = layer }
                Button("設定を貼り付け") {
                    if let copy = editor.copiedLayer { editor.edit(.paste(layer.id, copy)) }
                }.disabled(!layer.enabled || !canPaste)
                Divider()
                Button("レイヤーをリセット") { editor.edit(.reset(layer.id, nil)) }
                    .disabled(layer.isEmpty && layer.style == LayerStyle())
                Button("削除", role: .destructive) { editor.edit(.delete(layer.id)) }
            } label: { Image(systemName: "ellipsis") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().controlHover().help("レイヤーの操作")
            .accessibilityLabel("\(title) の操作")
        }
        .padding(.horizontal, 8).frame(height: 29)
        .background(selected ? appearance.selectionColor(for: colorScheme) : .clear, in: .rect(cornerRadius: 6))
        .overlay {
            if editor.chat?.highlighted == layer.id {
                RoundedRectangle(cornerRadius: 6).stroke(appearance.accentColor(for: colorScheme), lineWidth: 1.5)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityAction(named: "上へ") { editor.edit(.move(layer.id, i - 1)) }
        .accessibilityAction(named: "下へ") { editor.edit(.move(layer.id, i + 1)) }
        .draggable(layer.id.uuidString)
        .dropDestination(for: String.self) { items, _ in
            guard let text = items.first, let id = UUID(uuidString: text),
                  store.current.layers.contains(where: { $0.id == id }) else { return false }
            editor.edit(.move(id, i))
            return true
        }
    }
}
