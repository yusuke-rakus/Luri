import SwiftUI
import LumeCore

struct DevelopInspector: View {
    let editor: Editor
    @ViewState private var layers = true
    @ViewState private var light = true
    @ViewState private var color = true
    @ViewState private var info = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let store = editor.store {
                    HistogramView(editor: editor)
                    Divider()
                    DisclosureGroup(isExpanded: $layers) {
                        LayerList(editor: editor, store: store)
                    } label: {
                        HStack {
                            Text("レイヤー").fontWeight(.semibold)
                            Spacer()
                            Button("レイヤーを追加", systemImage: "plus") { editor.edit(.add) }
                                .labelStyle(.iconOnly).buttonStyle(.borderless).help("レイヤーを追加")
                        }
                    }
                    Divider()
                    adjustments("ライト", Array(Adjustment.allCases.prefix(6)), store, $light)
                    Divider()
                    adjustments("カラー", Array(Adjustment.allCases.dropFirst(6)), store, $color)
                    Divider()
                    Button("すべてリセット", systemImage: "arrow.counterclockwise") { editor.edit(.resetAll) }
                        .buttonStyle(.borderless).frame(maxWidth: .infinity, alignment: .trailing)
                    Divider()
                }
                if editor.library.selected != nil {
                    DisclosureGroup(isExpanded: $info) { PhotoInfo(editor: editor) } label: {
                        Text("写真情報").fontWeight(.semibold)
                    }
                }
            }.padding(14)
        }.background(Color(nsColor: .windowBackgroundColor))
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
            Text(title).fontWeight(.semibold)
        }
    }
}
