import SwiftUI
import LURICore

struct PhotoInfo: View {
    let editor: Editor

    private func detail(_ name: String, value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 15) {
            if let photo = editor.library.selected {
                Text(photo.name).foregroundStyle(.secondary).textSelection(.enabled)
                if let info = editor.frame?.metadata {
                    detail("サイズ", value: "\(Int(info.size.width)) × \(Int(info.size.height))")
                    if let rect = editor.store?.current.crop {
                        detail("出力サイズ", value: "\(rect.width) × \(rect.height)")
                    }
                    detail("形式", value: photo.url.pathExtension.uppercased())
                    detail("色空間", value: info.profile)
                    if let model = info.model {
                        Divider()
                        Label(model, systemImage: "camera").font(.headline)
                    }
                    if let focal = info.focalLength { detail("焦点距離", value: "\(focal.formatted()) mm") }
                    if let aperture = info.aperture { detail("絞り", value: "ƒ/\(aperture.formatted())") }
                    if let time = info.exposure, time > 0 {
                        detail("シャッター速度", value: time < 1 ? "1/\(Int((1 / time).rounded())) 秒" : "\(time.formatted()) 秒")
                    }
                    if let iso = info.iso { detail("ISO", value: String(iso)) }
                }
            } else {
                Text("写真が選択されていません").foregroundStyle(.secondary)
            }
        }.monospacedDigit().frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 6)
    }
}
