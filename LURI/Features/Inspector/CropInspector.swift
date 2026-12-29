import SwiftUI
import LURICore

struct CropInspector: View {
    let editor: Editor
    let session: CropSession
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Label("トリミング", systemImage: "crop").font(.headline)
            Divider()
            HStack {
                Picker("比率", selection: Binding(get: { session.preset }, set: { session.choose($0) })) {
                    ForEach(CropSession.presets, id: \.self) { value in
                        Text(value == session.preset && session.swapped && value.contains(":")
                             ? value.split(separator: ":").reversed().joined(separator: ":") : value).tag(value)
                    }
                }
                Button("縦横を入れ替える", systemImage: "arrow.left.arrow.right") {
                    session.swap()
                }
                .labelStyle(.iconOnly).buttonStyle(IconButtonStyle()).help("縦横を入れ替える")
                .disabled(session.ratio == nil || session.ratio == 1)
            }
            LabeledContent("出力サイズ") {
                Text("\(session.rect.width) × \(session.rect.height) px").monospacedDigit()
            }
            Button("全範囲に戻す", systemImage: "arrow.counterclockwise", action: session.reset)
                .buttonStyle(.borderless)
            Spacer()
            Divider()
            HStack {
                Spacer()
                Button("キャンセル", action: editor.cancelCrop)
                Button("適用", action: editor.applyCrop).buttonStyle(.borderedProminent)
            }
        }.padding(16)
        .background {
            if let bg = appearance.backgroundColor(for: colorScheme) {
                bg
            }
        }
    }
}
