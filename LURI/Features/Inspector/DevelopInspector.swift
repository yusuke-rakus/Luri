import SwiftUI
import LURICore

struct DevelopInspector: View {
    let editor: Editor
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var layers = true
    @ViewState private var light = true
    @ViewState private var color = true
    @ViewState private var info = false

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let store = editor.store {
                    HistogramView(editor: editor)
                    Button(action: editor.beginCrop) {
                        Label("クロップ", systemImage: "crop")
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(IconButtonStyle())
                    .disabled(!editor.canCrop)
                    .help("トリミング（R）")
                    Divider()
                    DisclosureGroup(isExpanded: $layers) {
                        LayerList(editor: editor, store: store)
                    } label: {
                        HStack {
                            Button {
                                withAnimation { layers.toggle() }
                            } label: {
                                Text("レイヤー").fontWeight(.semibold)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button("レイヤーを追加", systemImage: "plus") { editor.edit(.add) }
                                .labelStyle(.iconOnly).buttonStyle(IconButtonStyle()).help("レイヤーを追加")
                        }
                    }
                    Divider()
                    adjustments("ライト", Array(Adjustment.allCases.prefix(6)), store, $light)
                    Divider()
                    adjustments("カラー", Array(Adjustment.allCases.dropFirst(6).prefix(4)), store, $color)
                    Divider()
                }
                if editor.library.selected != nil {
                    DisclosureGroup(isExpanded: $info) { PhotoInfo(editor: editor) } label: {
                        Button {
                            withAnimation { info.toggle() }
                        } label: {
                            Text("写真情報").fontWeight(.semibold)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(14)
        }.background(appearance.resolvedBackgroundColor(for: colorScheme))
    }

    private func adjustments(_ title: String, _ keys: [Adjustment], _ store: EditorStore,
                             _ expanded: Binding<Bool>) -> some View {
        DisclosureGroup(isExpanded: expanded) {
            VStack(spacing: 9) {
                ForEach(keys, id: \.self) { key in
                    AdjustmentControl(editor: editor, store: store, key: key)
                }
            }
            .id(store.selected)
            .disabled(!store.current.layers[store.index].enabled)
            .padding(.top, 6)
        } label: {
            Button {
                withAnimation { expanded.wrappedValue.toggle() }
            } label: {
                Text(title).fontWeight(.semibold)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
        }
    }
}
